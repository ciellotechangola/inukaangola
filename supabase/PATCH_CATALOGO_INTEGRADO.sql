-- =============================================================================
--  0062 — CATÁLOGO INTEGRADO, STOCK ÚNICO E ESCOLHA DE REFERÊNCIAS DO KIT
-- =============================================================================
--  O QUE ESTAVA MAL
--    1. **O catálogo de clientes e o de revenda não estavam ligados.** São a
--       mesma tabela `products`, mas o catálogo de revenda só mostrava quem
--       tinha linha em `precos_revenda`. Um produto novo criado no catálogo
--       dos clientes (ex.: a família Signature) ficava invisível ao revendedor
--       até alguém o inscrever à mão no grosso.
--    2. **O stock público somava mal.** `stock_produtos()` devolvia uma linha
--       por cada linha de `inventory` (loja/província), não a soma nacional —
--       com stock em duas lojas, o cartão podia mostrar só uma parte (ou 0).
--    3. **O catálogo de revenda filtrava o stock pela província do revendedor**,
--       enquanto a loja, os kits e `place_order` já usam stock nacional
--       (0057). O mesmo produto aparecia disponível num canal e esgotado
--       noutro.
--    4. **No kit só havia «Sortear outras».** O revendedor não podia escolher
--       outra referência da mesma categoria — nem ver quais estavam
--       disponíveis, com imagem, SKU e stock real.
--
--  O QUE PASSA A ACONTECER
--    1. **Um produto criado no catálogo dos clientes entra sozinho no catálogo
--       de revenda.** Um gatilho em `products` (AFTER INSERT) cria a linha em
--       `precos_revenda` com o preço de aquisição do revendedor calculado pelo
--       desconto de revenda da empresa (`revenda_desconto`, 35% por omissão).
--       O preço continua separado do preço de cliente (`official_price`) e
--       pode ser substituído pela gestão a qualquer momento. O produto é o
--       mesmo — mesmo `id`, mesmo SKU —, não há cópias.
--    2. **Nome, imagem, descrição, categoria, SKU e estado actualizam-se
--       sozinhos**: todos os canais lêem a mesma linha de `products`.
--       Desactivar o produto retira-o da loja, do grosso e das selecções de
--       kits; as encomendas já registadas ficam como estão.
--    3. **Stock único e nacional**: `stock_produtos()` soma todo o inventário
--       disponível do produto e `revendedor_catalogo()` passa a devolver o
--       mesmo número — a mesma fonte que `place_order`, `update_order_status`
--       e os kits já usam.
--    4. **Nova RPC `revenda_kit_referencias(p_kit_id, p_categoria)`**: lista
--       as referências reais daquela categoria do kit, activas e com stock
--       disponível, com imagem, nome, SKU e quantidade. A composição, as
--       quantidades e o preço fixo do kit não mudam.
--    5. **Os cinco kits e os seus preços/margens ficam exactamente iguais.**
--       O gatilho só toca em `precos_revenda`, nunca em `revenda_kits`.
--
--  Idempotente. Pode correr mais do que uma vez.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. STOCK ÚNICO: `stock_produtos` DEVOLVE A SOMA NACIONAL DISPONÍVEL
-- -----------------------------------------------------------------------------
-- Uma linha por produto (não por inventário). Sem linha de inventário devolve
-- `NULL` (= produto sem controlo de stock), exactamente como antes.
CREATE OR REPLACE FUNCTION public.stock_produtos(p_ids uuid[])
RETURNS TABLE (product_id uuid, disponivel int)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT t.pid AS product_id,
         CASE
           WHEN count(i.id) = 0 THEN NULL
           ELSE GREATEST(0, COALESCE(SUM(i.quantity - i.reserved_quantity), 0))::int
         END AS disponivel
  FROM unnest(COALESCE(p_ids, '{}'::uuid[])) AS t(pid)
  LEFT JOIN public.inventory i ON i.product_id = t.pid
  GROUP BY t.pid;
$$;

GRANT EXECUTE ON FUNCTION public.stock_produtos(uuid[]) TO anon, authenticated;

-- -----------------------------------------------------------------------------
-- 2. CATÁLOGO DO REVENDEDOR: MESMO STOCK NACIONAL QUE A LOJA E OS KITS
-- -----------------------------------------------------------------------------
-- Mesma função da 0035, só muda a coluna `stock`: soma todo o inventário do
-- produto (já disponível, isto é, sem o que está reservado), sem filtro por
-- província — a regra da 0057 é stock nacional para todos os canais.
CREATE OR REPLACE FUNCTION public.revendedor_catalogo(p_provincia uuid DEFAULT NULL)
RETURNS TABLE (
  product_id     uuid,
  nome           text,
  sku            text,
  categoria      text,
  imagem         text,
  preco_loja     numeric,
  preco_grosso   numeric,
  reducao        numeric,
  lucro_unidade  numeric,
  margem_pct     numeric,
  desconto_pct   numeric,
  minimo         int,
  stock          int
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_rev     uuid := public.meu_revendedor();
  v_minimo  int;
BEGIN
  IF NOT (public.is_reseller() OR public.is_manager()) THEN
    RAISE EXCEPTION 'Catálogo de grosso reservado a revendedores.'
      USING ERRCODE = '42501';
  END IF;

  SELECT COALESCE(
           (SELECT r.minimo_unidades FROM public.revendedores r WHERE r.id = v_rev),
           public.config_revenda('revenda_minimo_unidades',
             public.config_revenda('revenda_minimo', 4))
         )::int
  INTO v_minimo;

  RETURN QUERY
  SELECT p.id,
         p.name,
         p.sku,
         c.name,
         (SELECT pi.url FROM public.product_images pi
          WHERE pi.product_id = p.id AND pi.url IS NOT NULL
          ORDER BY pi.is_primary DESC, pi.sort_order LIMIT 1),
         b.loja,
         pr.preco,
         b.loja - pr.preco,
         b.loja - pr.preco,
         round(100 * (b.loja - pr.preco) / NULLIF(pr.preco, 0), 1),
         round(100 * (b.loja - pr.preco) / NULLIF(b.loja, 0), 1),
         v_minimo,
         (SELECT CASE WHEN count(*) = 0 THEN NULL
                      ELSE GREATEST(0, sum(i.quantity - i.reserved_quantity))::int
                 END
          FROM public.inventory i
          WHERE i.product_id = p.id)
  FROM public.products p
  JOIN public.precos_revenda pr ON pr.product_id = p.id
  LEFT JOIN public.categories c ON c.id = p.category_id
  CROSS JOIN LATERAL (
    SELECT COALESCE(p.promotional_price, p.official_price)::numeric AS loja
  ) b
  WHERE p.is_active
    AND pr.preco IS NOT NULL
    AND pr.preco > 0
  ORDER BY GREATEST(pr.updated_at, COALESCE(p.updated_at, pr.updated_at)) DESC,
           c.name NULLS LAST,
           p.name;
END;
$$;

GRANT EXECUTE ON FUNCTION public.revendedor_catalogo(uuid) TO authenticated;

-- -----------------------------------------------------------------------------
-- 3. INTEGRAÇÃO AUTOMÁTICA: PRODUTO CRIADO NA LOJA ENTRA NO CATÁLOGO DE REVENDA
-- -----------------------------------------------------------------------------
-- O preço de aquisição do revendedor é uma coluna à parte (`precos_revenda`):
--   · é calculado uma vez, na criação, pelo desconto de revenda da empresa
--     (`revenda_desconto`, 35% por omissão);
--   · nunca substitui um preço já escrito pela gestão (`ON CONFLICT DO NOTHING`);
--   · a gestão continua a poder alterá-lo ou retirar o produto do grosso;
--   · actualizar o produto (nome, imagem, categoria, SKU, preço de loja) ou o
--     stock não lhe toca — os preços aprovados ficam como estão.
CREATE OR REPLACE FUNCTION public.produtos_sincronizar_catalogo_revenda()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_desc  numeric;
  v_preco numeric;
BEGIN
  IF TG_OP <> 'INSERT' THEN
    RETURN NEW;
  END IF;

  -- Um preço já existente (caso raro de inserção com linha prévia) manda.
  IF EXISTS (SELECT 1 FROM public.precos_revenda pr WHERE pr.product_id = NEW.id) THEN
    RETURN NEW;
  END IF;

  SELECT COALESCE(
           (SELECT NULLIF(ps.value ->> 'value', '')::numeric
              FROM public.platform_settings ps
             WHERE ps.key = 'revenda_desconto'),
           0.35
         )
    INTO v_desc;
  v_desc := LEAST(0.9, GREATEST(0, COALESCE(v_desc, 0.35)));

  v_preco := round(COALESCE(NEW.official_price, 0) * (1 - v_desc), 2);
  IF v_preco <= 0 THEN
    v_preco := NULL;
  END IF;

  INSERT INTO public.precos_revenda (product_id, preco, nota, updated_at)
  VALUES (
    NEW.id,
    v_preco,
    'Preço automático — desconto de revenda da empresa',
    now()
  )
  ON CONFLICT (product_id) DO NOTHING;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_produtos_catalogo_revenda ON public.products;
CREATE TRIGGER trg_produtos_catalogo_revenda
  AFTER INSERT ON public.products
  FOR EACH ROW
  EXECUTE FUNCTION public.produtos_sincronizar_catalogo_revenda();

-- Uma vez só: os produtos activos que já existiam sem linha no grosso (foram
-- criados depois da tabela de preços de 2026) passam a estar disponíveis,
-- com o mesmo preço automático. A marca impede que uma segunda execução
-- reponha produtos que a gestão tenha retirado entretanto.
DO $$
DECLARE
  v_desc numeric;
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.platform_settings WHERE key = 'revenda_catalogo_integrado'
  ) THEN
    SELECT COALESCE(
             (SELECT NULLIF(ps.value ->> 'value', '')::numeric
                FROM public.platform_settings ps
               WHERE ps.key = 'revenda_desconto'),
             0.35
           )
      INTO v_desc;
    v_desc := LEAST(0.9, GREATEST(0, COALESCE(v_desc, 0.35)));

    INSERT INTO public.precos_revenda (product_id, preco, nota, updated_at)
    SELECT p.id,
           CASE WHEN round(COALESCE(p.official_price, 0) * (1 - v_desc), 2) > 0
                THEN round(COALESCE(p.official_price, 0) * (1 - v_desc), 2)
                ELSE NULL END,
           'Preço automático — desconto de revenda da empresa',
           now()
      FROM public.products p
     WHERE p.is_active
       AND NOT EXISTS (
         SELECT 1 FROM public.precos_revenda pr WHERE pr.product_id = p.id
       )
    ON CONFLICT (product_id) DO NOTHING;

    INSERT INTO public.platform_settings (key, value)
    VALUES ('revenda_catalogo_integrado', '{"value": 1}'::jsonb)
    ON CONFLICT (key) DO NOTHING;
  END IF;
END $$;

-- -----------------------------------------------------------------------------
-- 4. REFERÊNCIAS DISPONÍVEIS PARA SUBSTITUIR NUM KIT
-- -----------------------------------------------------------------------------
-- Devolve apenas produtos reais, activos e com stock disponível (> 0) da
-- categoria pedida — a mesma regra de `revenda_kit_produtos`, agora exposta
-- ao ecrã de selecção do kit com o rótulo oficial da categoria e a garantia
-- de que a categoria pertence à composição do kit.
CREATE OR REPLACE FUNCTION public.revenda_kit_referencias(
  p_kit_id   uuid,
  p_categoria text
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_kit  public.revenda_kits;
  v_comp record;
  v_itens jsonb;
BEGIN
  IF auth.uid() IS NULL OR NOT (public.is_reseller() OR public.is_manager()) THEN
    RAISE EXCEPTION 'Referências de kits reservadas a revendedores.' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_kit
    FROM public.revenda_kits k
   WHERE k.id = p_kit_id AND k.ativo;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Kit de revenda inexistente ou indisponível.' USING ERRCODE = '22023';
  END IF;

  SELECT kc.categoria, kc.rotulo, kc.rotulo_plural, kc.quantidade
    INTO v_comp
    FROM public.revenda_kit_componentes kc
   WHERE kc.kit_id = p_kit_id AND kc.categoria = p_categoria;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Categoria fora da composição do kit.' USING ERRCODE = '22023';
  END IF;

  SELECT COALESCE(jsonb_agg(
           jsonb_build_object(
             'product_id', kp.product_id,
             'nome', kp.nome,
             'sku', kp.sku,
             'categoria', kp.categoria,
             'categoria_kit', p_categoria,
             'categoria_rotulo', v_comp.rotulo,
             'categoria_rotulo_plural', v_comp.rotulo_plural,
             'imagem', kp.imagem,
             'stock', kp.stock,
             'preco_loja', kp.preco_loja,
             'preco_revenda', kp.preco_revenda
           ) ORDER BY kp.nome
         ), '[]'::jsonb)
    INTO v_itens
    FROM public.revenda_kit_produtos(p_categoria) kp;

  RETURN jsonb_build_object(
    'ok', true,
    'kit_id', v_kit.id,
    'kit_slug', v_kit.slug,
    'categoria', p_categoria,
    'rotulo', v_comp.rotulo,
    'rotulo_plural', v_comp.rotulo_plural,
    'quantidade', v_comp.quantidade,
    'itens', v_itens
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.revenda_kit_referencias(uuid, text) TO authenticated;
