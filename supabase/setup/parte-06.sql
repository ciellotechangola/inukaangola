-- =============================================================================
--  INUKA ANGOLA — BASE DE DADOS · PARTE 06 DE 06
-- =============================================================================
--  COMO USAR
--  1. Supabase -> SQL Editor -> New query
--  2. Cole TODO este ficheiro
--  3. RUN
--  4. Só depois de terminar sem erros, avance para a parte seguinte.
--
--  APLICAR POR ORDEM. Este ficheiro cobre:
--     SIMULAÇÃO DE PERFIS: BLOQUEIO DE ESCRITAS REAIS
--     … até …
--     RENOVAÇÃO DO CICLO COMERCIAL 2027 (1 DE JANEIRO) E MENSAL (DIA 1)
--
--  É idempotente: repetir uma parte não estraga nada.
--
--  Gerado por supabase/build-setup.mjs — não editar à mão.
-- =============================================================================


-- ###########################################################################
-- ##  SIMULAÇÃO DE PERFIS: BLOQUEIO DE ESCRITAS REAIS
-- ###########################################################################

-- =============================================================================
-- 0061 — SIMULAÇÃO DE PERFIS: BLOQUEIO DE ESCRITAS REAIS
-- =============================================================================
-- O gestor pode entrar na aplicação como qualquer perfil (cliente, colaborador,
-- vendedor de loja, revendedor ou gestor) para testar a interface e os fluxos
-- de compra/venda. Tudo o que fizer nesse modo tem de ser fictício.
--
-- A aplicação já resolve isto no browser (cliente Supabase embrulhado: escritas
-- devolvem respostas fictícias e nunca saem do dispositivo). Esta migração é a
-- segunda barreira, no próprio PostgreSQL:
--
--   * o cliente do browser em modo de simulação envia o cabeçalho HTTP
--     `x-inuka-simulacao: 1` em todos os pedidos ao PostgREST/Supabase;
--   * o PostgREST expõe os cabeçalhos do pedido em `request.headers`;
--   * um gatilho BEFORE INSERT/UPDATE/DELETE (e BEFORE TRUNCATE) em todas as
--     tabelas de `public` recusa a operação quando esse cabeçalho está presente.
--
-- Resultado: mesmo que algum componente ou chamada RPC tente escrever durante
-- uma simulação, stock, vendas, encomendas, pagamentos, comissões, mensagens,
-- notificações e definições reais ficam intactos. Fora do modo de simulação
-- (sem o cabeçalho) nada muda: os gatilhos deixam passar tudo.
-- =============================================================================

-- O pedido traz o cabeçalho de simulação?
CREATE OR REPLACE FUNCTION public.em_simulacao_de_perfil()
RETURNS boolean
LANGUAGE plpgsql
STABLE
SET search_path = public, pg_temp
AS $$
DECLARE
  v_cabecalhos text;
  v_valor text;
BEGIN
  BEGIN
    v_cabecalhos := current_setting('request.headers', true);
  EXCEPTION WHEN OTHERS THEN
    RETURN false;
  END;

  IF v_cabecalhos IS NULL OR v_cabecalhos = '' THEN
    RETURN false;
  END IF;

  BEGIN
    v_valor := lower(COALESCE(v_cabecalhos::jsonb ->> 'x-inuka-simulacao', ''));
  EXCEPTION WHEN OTHERS THEN
    RETURN false;
  END;

  RETURN v_valor IN ('1', 'true', 'sim', 'on', 'yes');
END;
$$;

COMMENT ON FUNCTION public.em_simulacao_de_perfil() IS
  'Verdadeiro quando o pedido HTTP traz o cabeçalho x-inuka-simulacao (modo de simulação de perfil).';

-- Recusa qualquer INSERT/UPDATE/DELETE durante uma simulação.
CREATE OR REPLACE FUNCTION public.bloquear_escrita_em_simulacao()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $$
BEGIN
  IF public.em_simulacao_de_perfil() THEN
    RAISE EXCEPTION 'Modo de simulação de perfil: escrita bloqueada — nenhum dado real pode ser alterado.'
      USING ERRCODE = '42501';
  END IF;
  IF TG_OP = 'DELETE' THEN
    RETURN OLD;
  END IF;
  RETURN NEW;
END;
$$;

-- Recusa TRUNCATE durante uma simulação (gatilho de instrução).
CREATE OR REPLACE FUNCTION public.bloquear_truncate_em_simulacao()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $$
BEGIN
  IF public.em_simulacao_de_perfil() THEN
    RAISE EXCEPTION 'Modo de simulação de perfil: TRUNCATE bloqueado — nenhum dado real pode ser alterado.'
      USING ERRCODE = '42501';
  END IF;
  RETURN NULL;
END;
$$;

-- Instala os gatilhos em todas as tabelas de public (idempotente).
DO $$
DECLARE
  t record;
BEGIN
  FOR t IN
    SELECT c.relname
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public'
      AND c.relkind IN ('r', 'p')
  LOOP
    EXECUTE format(
      'DROP TRIGGER IF EXISTS trg_inuka_simulacao_bloqueio ON public.%I',
      t.relname
    );
    EXECUTE format(
      'CREATE TRIGGER trg_inuka_simulacao_bloqueio
         BEFORE INSERT OR UPDATE OR DELETE ON public.%I
         FOR EACH ROW EXECUTE FUNCTION public.bloquear_escrita_em_simulacao()',
      t.relname
    );

    EXECUTE format(
      'DROP TRIGGER IF EXISTS trg_inuka_simulacao_truncate ON public.%I',
      t.relname
    );
    EXECUTE format(
      'CREATE TRIGGER trg_inuka_simulacao_truncate
         BEFORE TRUNCATE ON public.%I
         FOR EACH STATEMENT EXECUTE FUNCTION public.bloquear_truncate_em_simulacao()',
      t.relname
    );
  END LOOP;
END;
$$;


-- ###########################################################################
-- ##  CATÁLOGO INTEGRADO: PRODUTOS, STOCK NACIONAL E REFERÊNCIAS DOS KITS
-- ###########################################################################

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


-- ###########################################################################
-- ##  KITS DE REVENDA INUKA 2027: ESCADA DE NOVE NÍVEIS
-- ###########################################################################

-- =============================================================================
--  0063 — KITS INUKA BUSINESS PARTNERS 2027: ESCADA DE NOVE NÍVEIS
-- =============================================================================
--  O QUE ENTRA
--    Quatro kits novos, inseridos na escada comercial entre os cinco já
--    existentes, que ficam exactamente com os mesmos preços, composições,
--    lucros e margens aprovados:
--
--      Nível 2 — STARTER PARTNER        (7 un.)   79 978 / 106 000 Kz
--      Nível 3 — GROWTH PARTNER         (9 un.)   99 918 / 134 000 Kz
--      Nível 8 — ELITE ONLINE PARTNER  (50 un.)  618 502 / 825 000 Kz
--      Nível 9 — PREMIUM ONLINE PARTNER(60 un.)  766 636 / 1 023 000 Kz
--
--  ORDEM FINAL (1 a 9)
--    1 SMALL · 2 STARTER · 3 GROWTH · 4 MEDIUM · 5 LARGE ·
--    6 JUNIOR ONLINE · 7 SENIOR ONLINE · 8 ELITE ONLINE · 9 PREMIUM ONLINE
--
--  MATEMÁTICA
--    · Venda final = soma dos preços oficiais das unidades (valor potencial).
--    · Lucro do revendedor = venda final − investimento.
--    · Custo interno INUKA = investimento − lucro INUKA.
--    · Divisão do lucro bruto ~50/50: lucro INUKA = lucro do revendedor
--      (o lucro bruto = venda final − custo interno = 2 × lucro).
--    · ROI = lucro do revendedor ÷ investimento × 100 (a RPC devolve em
--      `margem_revendedor_pct`, arredondado a 1 casa decimal).
--
--  Os cinco kits existentes não são recalculados: só sobem de ordem e de
--  nível para abrir espaço aos novos. Nada é apagado; o stock, a selecção de
--  referências, a substituição por categoria e o preço fixo continuam a ser
--  os mesmos.
--
--  Idempotente. Pode correr mais do que uma vez.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. OS QUATRO KITS NOVOS (OS CINCO EXISTENTES FICAM COM OS MESMOS VALORES)
-- -----------------------------------------------------------------------------
INSERT INTO public.revenda_kits
  (slug, ordem, nome, nivel, total_unidades, custo_inukha, preco_revendedor,
   venda_final, lucro_inukha, lucro_revendedor, ativo)
VALUES
  ('starter-partner',          2, 'STARTER PARTNER',         'Nível 2',  7,  53956,  79978,  106000,  26022,  26022, true),
  ('growth-partner',           3, 'GROWTH PARTNER',          'Nível 3',  9,  65836,  99918,  134000,  34082,  34082, true),
  ('elite-online-partner',     8, 'ELITE ONLINE PARTNER',    'Nível 8', 50, 412004, 618502,  825000, 206498, 206498, true),
  ('premium-online-partner',   9, 'PREMIUM ONLINE PARTNER',  'Nível 9', 60, 510272, 766636, 1023000, 256364, 256364, true)
ON CONFLICT (slug) DO UPDATE SET
  ordem            = EXCLUDED.ordem,
  nome             = EXCLUDED.nome,
  nivel            = EXCLUDED.nivel,
  total_unidades   = EXCLUDED.total_unidades,
  custo_inukha     = EXCLUDED.custo_inukha,
  preco_revendedor = EXCLUDED.preco_revendedor,
  venda_final      = EXCLUDED.venda_final,
  lucro_inukha     = EXCLUDED.lucro_inukha,
  lucro_revendedor = EXCLUDED.lucro_revendedor,
  ativo            = EXCLUDED.ativo,
  updated_at       = now();

-- Os cinco kits existentes: mesmos preços, mesma composição — só a posição
-- na escada e o rótulo do nível mudam (2→4, 3→5, 4→6, 5→7).
UPDATE public.revenda_kits SET ordem = 4, nivel = 'Nível 4', updated_at = now() WHERE slug = 'medium-partner';
UPDATE public.revenda_kits SET ordem = 5, nivel = 'Nível 5', updated_at = now() WHERE slug = 'large-partner';
UPDATE public.revenda_kits SET ordem = 6, nivel = 'Nível 6', updated_at = now() WHERE slug = 'junior-online-partner';
UPDATE public.revenda_kits SET ordem = 7, nivel = 'Nível 7', updated_at = now() WHERE slug = 'senior-online-partner';
UPDATE public.revenda_kits SET ordem = 1, nivel = 'Nível 1', updated_at = now() WHERE slug = 'small-partner';

-- -----------------------------------------------------------------------------
-- 2. COMPOSIÇÃO OFICIAL DOS QUATRO KITS NOVOS
-- -----------------------------------------------------------------------------
DELETE FROM public.revenda_kit_componentes
 WHERE kit_id IN (
   SELECT id FROM public.revenda_kits
    WHERE slug IN ('starter-partner', 'growth-partner',
                   'elite-online-partner', 'premium-online-partner')
 );

INSERT INTO public.revenda_kit_componentes
  (kit_id, ordem, categoria, rotulo, rotulo_plural, quantidade)
SELECT k.id, c.ordem, c.categoria, c.rotulo, c.rotulo_plural, c.quantidade
FROM (VALUES
  -- STARTER PARTNER: 7 unidades
  ('starter-partner', 1, 'creme',        'Creme',            'Cremes',             1),
  ('starter-partner', 2, 'classic',      'Perfume Classic',  'Perfumes Classic',   3),
  ('starter-partner', 3, 'exclusive',    'Perfume Exclusive','Perfumes Exclusive', 1),
  ('starter-partner', 4, 'miniaturas',   'Miniatura',        'Miniaturas',         2),
  -- GROWTH PARTNER: 9 unidades
  ('growth-partner', 1, 'creme',         'Creme',            'Cremes',             2),
  ('growth-partner', 2, 'classic',       'Perfume Classic',  'Perfumes Classic',   3),
  ('growth-partner', 3, 'exclusive',     'Perfume Exclusive','Perfumes Exclusive', 1),
  ('growth-partner', 4, 'oleo_capilar',  'Óleo capilar',     'Óleos capilares',    1),
  ('growth-partner', 5, 'miniaturas',    'Miniatura',        'Miniaturas',         2),
  -- ELITE ONLINE PARTNER: 50 unidades
  ('elite-online-partner', 1, 'creme',        'Creme',            'Cremes',             8),
  ('elite-online-partner', 2, 'classic',      'Perfume Classic',  'Perfumes Classic',  15),
  ('elite-online-partner', 3, 'exclusive',    'Perfume Exclusive','Perfumes Exclusive', 5),
  ('elite-online-partner', 4, 'signature',    'Perfume Signature','Perfumes Signature', 3),
  ('elite-online-partner', 5, 'oleo_capilar', 'Óleo capilar',     'Óleos capilares',    4),
  ('elite-online-partner', 6, 'oleo_estrias', 'Óleo de estrias',  'Óleos de estrias',   2),
  ('elite-online-partner', 7, 'miniaturas',   'Miniatura',        'Miniaturas',        13),
  -- PREMIUM ONLINE PARTNER: 60 unidades
  ('premium-online-partner', 1, 'creme',        'Creme',            'Cremes',            10),
  ('premium-online-partner', 2, 'classic',      'Perfume Classic',  'Perfumes Classic',  18),
  ('premium-online-partner', 3, 'exclusive',    'Perfume Exclusive','Perfumes Exclusive', 6),
  ('premium-online-partner', 4, 'signature',    'Perfume Signature','Perfumes Signature', 4),
  ('premium-online-partner', 5, 'oleo_capilar', 'Óleo capilar',     'Óleos capilares',    5),
  ('premium-online-partner', 6, 'oleo_estrias', 'Óleo de estrias',  'Óleos de estrias',   3),
  ('premium-online-partner', 7, 'miniaturas',   'Miniatura',        'Miniaturas',        14)
) AS c(slug, ordem, categoria, rotulo, rotulo_plural, quantidade)
JOIN public.revenda_kits k ON k.slug = c.slug;

-- Índice da ordem continua a servir a escada inteira; nada mais a alterar:
-- RPCs de catálogo, selecção, gestão, encomenda e stock lêem a tabela.


-- ###########################################################################
-- ##  MÍNIMO DO PEDIDO DE REVENDA: 5 UNIDADES
-- ###########################################################################

-- =============================================================================
--  0064 — MÍNIMO DO PEDIDO DE REVENDA: 5 UNIDADES
-- =============================================================================
--  Os acordos antigos com mínimo de 4 unidades passam a exigir 5 unidades
--  no total do pedido, no catálogo a grosso, na selecção de kits e no checkout.
--
--  Não baixa a regra global (10 unidades, fixada na 0044) nem altera acordos
--  já mais exigentes: só corrige fichas abaixo de 5.
--  Idempotente.
-- =============================================================================

UPDATE public.revendedores
   SET minimo_unidades = 5,
       updated_at = now()
 WHERE minimo_unidades < 5;


-- ###########################################################################
-- ##  AQUISIÇÃO REVENDEDOR: MINIATURAS 3 500 KZ
-- ###########################################################################

-- =============================================================================
-- 0065 — AQUISIÇÃO DO REVENDEDOR: MINIATURAS 3 000 → 3 500 KZ
-- =============================================================================
--  O preço de aquisição do revendedor para o produto «Miniaturas» passa de
--  3 000 Kz para 3 500 Kz em `precos_revenda.preco`.
--  Só este produto é alterado: não toca em `official_price` nem em
--  `promotional_price` (preço de cliente), não cria nem apaga produtos e não
--  altera os preços fixos, composições nem margens dos nove kits oficiais.
--  Identifica o produto pelo nome (não por UUID), para funcionar em qualquer
--  instalação. Idempotente.
-- =============================================================================

INSERT INTO public.precos_revenda (product_id, preco, nota, updated_at)
SELECT p.id, 3500, 'Aquisição revendedor — Miniaturas (3 500 Kz)', now()
FROM public.products p
WHERE lower(btrim(p.name)) = 'miniaturas'
  AND p.is_active
ON CONFLICT (product_id) DO UPDATE
  SET preco = 3500,
      updated_at = now()
WHERE public.precos_revenda.preco IS DISTINCT FROM 3500;


-- ###########################################################################
-- ##  RENOVAÇÃO DO CICLO COMERCIAL 2027 (1 DE JANEIRO) E MENSAL (DIA 1)
-- ###########################################################################

-- =============================================================================
-- 0066 — RENOVAÇÃO DO CICLO COMERCIAL 2027 (1 DE JANEIRO) E MENSAL (DIA 1)
-- =============================================================================
--  O QUE MUDA
--    1. O novo ano comercial começa a **2027-01-01** e o ciclo mensal passa a
--       começar sempre ao **dia 1** de cada mês. Antes de 2027-01-01 mantém-se
--       a regra antiga (dia 8), para que todo o histórico de 2026 continue a
--       ser lido exactamente como foi registado.
--    2. Níveis, escalões, percentagens, metas, rankings, produtividade e
--       premiações são *derivados do ciclo corrente*: no dia 1 de cada mês a
--       contagem recomeça no primeiro escalão sem apagar nem reescrever nada.
--    3. Histórico anual e mensal consultável e comparável (2026 vs 2027 e
--       meses anteriores), separado dos saldos financeiros acumulados.
--
--  PRESERVAÇÃO FINANCEIRA (GARANTIDA POR CONSTRUÇÃO)
--    Esta migração **não faz DELETE, TRUNCATE nem UPDATE** em nenhuma tabela
--    de vendas, comissões, metas, prémios, saldos, caixa, banco, stock,
--    movimentos, pagamentos, levantamentos, encomendas ou histórico.
--    A única escrita é a configuração do ciclo em `platform_settings`.
--    Os saldos financeiros são acumulados e nunca são reiniciados.
--
--  Idempotente. Pode correr mais do que uma vez.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. A CONFIGURAÇÃO DO NOVO CICLO COMERCIAL
-- -----------------------------------------------------------------------------
DO $$
DECLARE
  v jsonb;
BEGIN
  SELECT value INTO v FROM public.platform_settings WHERE key = 'ciclo_mensal';
  IF v IS NULL THEN
    v := '{}'::jsonb;
  END IF;

  -- Mantém a taxa padrão e qualquer outra chave já configurada pela gestão.
  v := v || jsonb_build_object(
    'dia_inicio',            1,
    'dia_inicio_antes',      COALESCE(NULLIF(v ->> 'dia_inicio_antes', ''), '8')::int,
    'corte_dia_inicio',      '2027-01-01',
    'renovar_a_partir',      '2027-01-01',
    'renovacao_mensal_dia',  1,
    'ano_comercial_inicio',  '2027-01-01',
    'ano_comercial_base',    2026,
    'taxa_padrao',           COALESCE((v ->> 'taxa_padrao')::numeric, 0.10)
  );

  INSERT INTO public.platform_settings (key, value)
  VALUES ('ciclo_mensal', v)
  ON CONFLICT (key) DO UPDATE
    SET value = EXCLUDED.value,
        updated_at = now();
END $$;

-- -----------------------------------------------------------------------------
-- 2. FIM DO CICLO: O ÚLTIMO CICLO DE 2026 FECHA A 31 DE DEZEMBRO
-- -----------------------------------------------------------------------------
-- Antes, `ciclo_fim('2026-12-08')` devolvia 2027-01-07 e sobrepunha-se ao
-- primeiro ciclo de 2027. Com o corte de 2027-01-01, o ciclo antigo fecha a
-- 2026-12-31 e o novo abre a 2027-01-01, sem sobreposição nem perda.
CREATE OR REPLACE FUNCTION public.ciclo_fim(p_inicio date)
RETURNS date
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT LEAST(
    (p_inicio + interval '1 month')::date - 1,
    CASE
      WHEN p_inicio < COALESCE(
        (SELECT (value ->> 'corte_dia_inicio')::date
           FROM public.platform_settings WHERE key = 'ciclo_mensal'),
        DATE '9999-12-31'
      )
        THEN COALESCE(
          (SELECT (value ->> 'corte_dia_inicio')::date
             FROM public.platform_settings WHERE key = 'ciclo_mensal'),
          DATE '9999-12-31'
        ) - 1
      ELSE DATE '9999-12-31'
    END
  );
$$;

COMMENT ON FUNCTION public.ciclo_fim(date) IS
  'Fim do ciclo: antes do corte de 2027-01-01 fecha a 31/12/2026; depois, último dia do mês.';

-- -----------------------------------------------------------------------------
-- 3. ANO COMERCIAL
-- -----------------------------------------------------------------------------
/** Ano comercial da data indicada (2027 começa a 1 de Janeiro de 2027). */
CREATE OR REPLACE FUNCTION public.ano_comercial(
  p_data date DEFAULT CURRENT_DATE
)
RETURNS int
LANGUAGE sql
STABLE
SET search_path = public, pg_temp
AS $$
  SELECT extract(year FROM p_data)::int;
$$;

/** Primeiro dia do ano comercial indicado (ou do ano corrente). */
CREATE OR REPLACE FUNCTION public.ano_comercial_inicio(
  p_ano int DEFAULT NULL
)
RETURNS date
LANGUAGE sql
STABLE
SET search_path = public, pg_temp
AS $$
  SELECT make_date(COALESCE(p_ano, public.ano_comercial()), 1, 1);
$$;

/** Último dia do ano comercial indicado (ou do ano corrente). */
CREATE OR REPLACE FUNCTION public.ano_comercial_fim(
  p_ano int DEFAULT NULL
)
RETURNS date
LANGUAGE sql
STABLE
SET search_path = public, pg_temp
AS $$
  SELECT make_date(COALESCE(p_ano, public.ano_comercial()), 12, 31);
$$;

/** Configuração do ciclo, agora com o ano comercial e a renovação mensal. */
CREATE OR REPLACE FUNCTION public.ciclo_atual()
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT jsonb_build_object(
    'dia_inicio',           public.ciclo_dia_inicio(CURRENT_DATE),
    'dia_anterior',         (SELECT (value ->> 'dia_inicio_antes')::int
                              FROM public.platform_settings WHERE key = 'ciclo_mensal'),
    'inicio',               public.ciclo_inicio(CURRENT_DATE),
    'fim',                  public.ciclo_fim(public.ciclo_inicio(CURRENT_DATE)),
    'taxa_padrao',          public.taxa_ciclo_padrao(),
    'corte_dia_inicio',     (SELECT value ->> 'corte_dia_inicio'
                              FROM public.platform_settings WHERE key = 'ciclo_mensal'),
    'renovar_a_partir',     (SELECT value ->> 'renovar_a_partir'
                              FROM public.platform_settings WHERE key = 'ciclo_mensal'),
    'renovada',             public.ciclo_renovacao_ativa(CURRENT_DATE),
    'renovacao_mensal_dia', (SELECT COALESCE((value ->> 'renovacao_mensal_dia')::int, 1)
                              FROM public.platform_settings WHERE key = 'ciclo_mensal'),
    'ano_comercial',        public.ano_comercial(),
    'ano_inicio',           public.ano_comercial_inicio(),
    'ano_fim',              public.ano_comercial_fim(),
    'ano_comercial_inicio', (SELECT value ->> 'ano_comercial_inicio'
                              FROM public.platform_settings WHERE key = 'ciclo_mensal'),
    'ano_comercial_base',   (SELECT (value ->> 'ano_comercial_base')::int
                              FROM public.platform_settings WHERE key = 'ciclo_mensal')
  );
$$;

-- -----------------------------------------------------------------------------
-- 4. HISTÓRICO COMERCIAL (APENAS LEITURA)
-- -----------------------------------------------------------------------------
-- Totais comerciais de um ano, sem tocar em nenhum saldo financeiro.
CREATE OR REPLACE FUNCTION public.comercial_totais_ano(
  p_ano       int DEFAULT NULL,
  p_provincia uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_ano   int  := COALESCE(p_ano, public.ano_comercial());
  v_ini   date := make_date(v_ano, 1, 1);
  v_fim   date := make_date(v_ano, 12, 31);
  v_prov  uuid := CASE
                    WHEN public.is_national() THEN p_provincia
                    ELSE public.my_province()
                  END;
  v_vendas_valor  numeric(14,2) := 0;
  v_vendas_count  int := 0;
  v_unidades      int := 0;
  v_com_valor     numeric(14,2) := 0;
  v_com_paga      numeric(14,2) := 0;
  v_premios       int := 0;
  v_premios_valor numeric(14,2) := 0;
  v_metas         int := 0;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão pode consultar o histórico comercial' USING ERRCODE = '42501';
  END IF;
  IF v_prov IS NOT NULL AND NOT public.can_manage_province(v_prov) THEN
    RAISE EXCEPTION 'Sem permissão para esta província' USING ERRCODE = '42501';
  END IF;

  SELECT COALESCE(SUM(s.total_amount), 0), COUNT(*)::int,
         COALESCE(SUM(COALESCE(si.unidades, 1)), 0)::int
    INTO v_vendas_valor, v_vendas_count, v_unidades
  FROM public.sales s
  LEFT JOIN (
    SELECT sale_id, SUM(GREATEST(COALESCE(quantity, 0), 0))::int AS unidades
    FROM public.sale_items GROUP BY sale_id
  ) si ON si.sale_id = s.id
  WHERE s.status <> 'cancelled'
    AND s.created_at >= v_ini::timestamptz
    AND s.created_at < (v_fim + 1)::timestamptz
    AND (v_prov IS NULL OR s.provincia_id = v_prov);

  SELECT COALESCE(SUM(c.amount), 0),
         COALESCE(SUM(c.amount) FILTER (WHERE c.status = 'paid'), 0)
    INTO v_com_valor, v_com_paga
  FROM public.sale_commissions c
  JOIN public.sales s ON s.id = c.sale_id
  WHERE c.status <> 'cancelled'
    AND c.created_at >= v_ini::timestamptz
    AND c.created_at < (v_fim + 1)::timestamptz
    AND (v_prov IS NULL OR s.provincia_id = v_prov);

  SELECT COUNT(*)::int, COALESCE(SUM(p.valor), 0)
    INTO v_premios, v_premios_valor
  FROM public.colaborador_premios p
  WHERE p.mes >= v_ini AND p.mes < (v_fim + 1)
    AND (v_prov IS NULL OR p.provincia_id = v_prov);

  SELECT COUNT(*)::int INTO v_metas
  FROM public.sales_goals g
  WHERE g.period_start >= v_ini AND g.period_start <= v_fim
    AND (v_prov IS NULL OR g.provincia_id = v_prov);

  RETURN jsonb_build_object(
    'ano', v_ano,
    'vendas_valor', v_vendas_valor,
    'vendas_count', v_vendas_count,
    'unidades', v_unidades,
    'comissao_valor', v_com_valor,
    'comissao_paga', v_com_paga,
    'premios', v_premios,
    'premios_valor', v_premios_valor,
    'metas', v_metas
  );
END;
$$;

-- Série mensal de um ano comercial (12 meses, incluindo os sem movimento).
CREATE OR REPLACE FUNCTION public.comercial_mensal_ano(
  p_ano       int DEFAULT NULL,
  p_provincia uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_ano  int  := COALESCE(p_ano, public.ano_comercial());
  v_ini  date := make_date(v_ano, 1, 1);
  v_fim  date := make_date(v_ano, 12, 31);
  v_prov uuid := CASE
                   WHEN public.is_national() THEN p_provincia
                   ELSE public.my_province()
                 END;
  v_mensal jsonb;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão pode consultar o histórico comercial' USING ERRCODE = '42501';
  END IF;
  IF v_prov IS NOT NULL AND NOT public.can_manage_province(v_prov) THEN
    RAISE EXCEPTION 'Sem permissão para esta província' USING ERRCODE = '42501';
  END IF;

  WITH meses AS (
    SELECT (v_ini + (i || ' month')::interval)::date AS m
    FROM generate_series(0, 11) i
  ),
  vendas AS (
    SELECT date_trunc('month', s.created_at)::date AS m,
           COUNT(*)::int AS vendas_count,
           COALESCE(SUM(s.total_amount), 0) AS vendas_valor,
           COALESCE(SUM(COALESCE(si.unidades, 1)), 0)::int AS unidades
    FROM public.sales s
    LEFT JOIN (
      SELECT sale_id, SUM(GREATEST(COALESCE(quantity, 0), 0))::int AS unidades
      FROM public.sale_items GROUP BY sale_id
    ) si ON si.sale_id = s.id
    WHERE s.status <> 'cancelled'
      AND s.created_at >= v_ini::timestamptz
      AND s.created_at < (v_fim + 1)::timestamptz
      AND (v_prov IS NULL OR s.provincia_id = v_prov)
    GROUP BY 1
  ),
  comissoes AS (
    SELECT date_trunc('month', c.created_at)::date AS m,
           COALESCE(SUM(c.amount), 0) AS comissao_valor,
           COALESCE(SUM(c.amount) FILTER (WHERE c.status = 'paid'), 0) AS comissao_paga
    FROM public.sale_commissions c
    JOIN public.sales s ON s.id = c.sale_id
    WHERE c.status <> 'cancelled'
      AND c.created_at >= v_ini::timestamptz
      AND c.created_at < (v_fim + 1)::timestamptz
      AND (v_prov IS NULL OR s.provincia_id = v_prov)
    GROUP BY 1
  ),
  premios AS (
    SELECT date_trunc('month', p.mes)::date AS m,
           COUNT(*)::int AS premios,
           COALESCE(SUM(p.valor), 0) AS premios_valor
    FROM public.colaborador_premios p
    WHERE p.mes >= v_ini AND p.mes < (v_fim + 1)
      AND (v_prov IS NULL OR p.provincia_id = v_prov)
    GROUP BY 1
  ),
  metas AS (
    SELECT date_trunc('month', g.period_start)::date AS m,
           COUNT(*)::int AS metas,
           COALESCE(SUM(g.target_amount), 0) AS meta_valor
    FROM public.sales_goals g
    WHERE g.period_start >= v_ini AND g.period_start <= v_fim
      AND (v_prov IS NULL OR g.provincia_id = v_prov)
    GROUP BY 1
  )
  SELECT COALESCE(jsonb_agg(jsonb_build_object(
           'mes', to_char(meses.m, 'YYYY-MM'),
           'vendas_valor', COALESCE(vendas.vendas_valor, 0),
           'vendas_count', COALESCE(vendas.vendas_count, 0),
           'unidades', COALESCE(vendas.unidades, 0),
           'comissao_valor', COALESCE(comissoes.comissao_valor, 0),
           'comissao_paga', COALESCE(comissoes.comissao_paga, 0),
           'premios', COALESCE(premios.premios, 0),
           'premios_valor', COALESCE(premios.premios_valor, 0),
           'metas', COALESCE(metas.metas, 0),
           'meta_valor', COALESCE(metas.meta_valor, 0)
         ) ORDER BY meses.m), '[]'::jsonb)
    INTO v_mensal
  FROM meses
  LEFT JOIN vendas    ON vendas.m = meses.m
  LEFT JOIN comissoes ON comissoes.m = meses.m
  LEFT JOIN premios   ON premios.m = meses.m
  LEFT JOIN metas     ON metas.m = meses.m;

  RETURN v_mensal;
END;
$$;

/** Pct de variação entre dois valores, NULL quando a base é zero. */
CREATE OR REPLACE FUNCTION public._pct_variacao(p_novo numeric, p_antigo numeric)
RETURNS numeric
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT CASE
           WHEN COALESCE(p_antigo, 0) = 0 THEN NULL
           ELSE round(((COALESCE(p_novo, 0) - p_antigo) / p_antigo) * 100, 1)
         END;
$$;

/**
 * Histórico anual comparativo da gestão: desempenho comercial de 2026, 2027 e
 * meses anteriores, com um retrato separado (e apenas de leitura) dos saldos
 * financeiros acumulados, que nunca são reiniciados.
 */
CREATE OR REPLACE FUNCTION public.historico_comercial(
  p_ano       int DEFAULT NULL,
  p_provincia uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_ano   int  := COALESCE(p_ano, public.ano_comercial());
  v_ini   date := make_date(v_ano, 1, 1);
  v_fim   date := make_date(v_ano, 12, 31);
  v_prov  uuid := CASE
                    WHEN public.is_national() THEN p_provincia
                    ELSE public.my_province()
                  END;
  v_atual jsonb;
  v_ant   jsonb;
  v_saldo numeric(14,2);
  v_activo_total numeric(14,2);
  v_activo_liquido numeric(14,2);
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão pode consultar o histórico comercial' USING ERRCODE = '42501';
  END IF;
  IF v_prov IS NOT NULL AND NOT public.can_manage_province(v_prov) THEN
    RAISE EXCEPTION 'Sem permissão para esta província' USING ERRCODE = '42501';
  END IF;

  v_atual := public.comercial_totais_ano(v_ano, v_prov);
  v_ant   := public.comercial_totais_ano(v_ano - 1, v_prov);

  IF v_prov IS NULL THEN
    SELECT valor INTO v_saldo FROM public.saldos_contabilisticos
     WHERE provincia_id IS NULL LIMIT 1;
    SELECT activo_total, activo_liquido INTO v_activo_total, v_activo_liquido
      FROM public.indicadores_financeiros
     WHERE provincia_id IS NULL LIMIT 1;
  ELSE
    SELECT valor INTO v_saldo FROM public.saldos_contabilisticos
     WHERE provincia_id = v_prov LIMIT 1;
    SELECT activo_total, activo_liquido INTO v_activo_total, v_activo_liquido
      FROM public.indicadores_financeiros
     WHERE provincia_id = v_prov LIMIT 1;
  END IF;

  RETURN jsonb_build_object(
    'ano', v_ano,
    'ano_anterior', v_ano - 1,
    'ano_inicio', v_ini,
    'ano_fim', v_fim,
    'provincia_id', v_prov,
    'ciclo', public.ciclo_atual(),
    'mensal', public.comercial_mensal_ano(v_ano, v_prov),
    'totais', v_atual,
    'totais_ano_anterior', v_ant,
    'comparacao', jsonb_build_object(
      'vendas_valor_delta',  (v_atual ->> 'vendas_valor')::numeric - (v_ant ->> 'vendas_valor')::numeric,
      'vendas_valor_pct',    public._pct_variacao((v_atual ->> 'vendas_valor')::numeric, (v_ant ->> 'vendas_valor')::numeric),
      'vendas_count_delta',  (v_atual ->> 'vendas_count')::int - (v_ant ->> 'vendas_count')::int,
      'unidades_delta',      (v_atual ->> 'unidades')::int - (v_ant ->> 'unidades')::int,
      'unidades_pct',        public._pct_variacao((v_atual ->> 'unidades')::numeric, (v_ant ->> 'unidades')::numeric),
      'comissao_valor_delta',(v_atual ->> 'comissao_valor')::numeric - (v_ant ->> 'comissao_valor')::numeric,
      'comissao_valor_pct',  public._pct_variacao((v_atual ->> 'comissao_valor')::numeric, (v_ant ->> 'comissao_valor')::numeric)
    ),
    -- Saldos acumulados: nunca reiniciados nem alterados pela renovação.
    'financeiro_preservado', jsonb_build_object(
      'saldo_contabilistico', COALESCE(v_saldo, 0),
      'activo_total', COALESCE(v_activo_total, 0),
      'activo_liquido', COALESCE(v_activo_liquido, 0),
      'stock_unidades', (
        SELECT COALESCE(SUM(quantity), 0) FROM public.inventory
         WHERE v_prov IS NULL OR provincia_id = v_prov
      ),
      'despesas_acumuladas', (
        SELECT COALESCE(SUM(valor), 0) FROM public.despesas
         WHERE estado <> 'anulada' AND (v_prov IS NULL OR provincia_id = v_prov)
      ),
      'levantamentos_acumulados', (
        SELECT COALESCE(SUM(valor), 0) FROM public.levantamentos
         WHERE v_prov IS NULL OR provincia_id = v_prov
      ),
      'encomendas_acumuladas', (
        SELECT COUNT(*) FROM public.orders
         WHERE v_prov IS NULL OR provincia_id = v_prov
      ),
      'reiniciado', false
    )
  );
END;
$$;

/**
 * Histórico individual de um colaborador, por ano comercial, com comparação
 * ao ano anterior e saldo de comissões acumulado (não reiniciado).
 */
CREATE OR REPLACE FUNCTION public.historico_colaborador(
  p_seller uuid DEFAULT auth.uid(),
  p_ano    int DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_id     uuid := COALESCE(p_seller, auth.uid());
  v_ano    int  := COALESCE(p_ano, public.ano_comercial());
  v_ini    date := make_date(v_ano, 1, 1);
  v_fim    date := make_date(v_ano, 12, 31);
  v_atual  jsonb;
  v_ant    jsonb;
  v_com_acum numeric(14,2) := 0;
  v_lev_acum numeric(14,2) := 0;
BEGIN
  IF v_id IS NULL OR NOT public.can_view_collaborator(v_id) THEN
    RAISE EXCEPTION 'Sem permissão para ver este histórico' USING ERRCODE = '42501';
  END IF;

  -- Totais do ano corrente e do ano anterior, calculados directamente.
  SELECT jsonb_build_object(
           'ano', v_ano,
           'vendas_count', (SELECT COUNT(*)::int FROM public.sales s
                             WHERE s.seller_id = v_id AND s.status <> 'cancelled'
                               AND s.created_at >= v_ini::timestamptz
                               AND s.created_at < (v_fim + 1)::timestamptz),
           'vendas_valor', (SELECT COALESCE(SUM(s.total_amount), 0) FROM public.sales s
                             WHERE s.seller_id = v_id AND s.status <> 'cancelled'
                               AND s.created_at >= v_ini::timestamptz
                               AND s.created_at < (v_fim + 1)::timestamptz),
           'unidades', (SELECT COALESCE(SUM(COALESCE(si.unidades, 1)), 0)::int
                          FROM public.sales s
                          LEFT JOIN (
                            SELECT sale_id, SUM(GREATEST(COALESCE(quantity, 0), 0))::int AS unidades
                            FROM public.sale_items GROUP BY sale_id
                          ) si ON si.sale_id = s.id
                          WHERE s.seller_id = v_id AND s.status <> 'cancelled'
                            AND s.created_at >= v_ini::timestamptz
                            AND s.created_at < (v_fim + 1)::timestamptz),
           'comissao_valor', (SELECT COALESCE(SUM(c.amount), 0)
                                FROM public.sale_commissions c
                                WHERE c.seller_id = v_id AND c.status <> 'cancelled'
                                  AND c.created_at >= v_ini::timestamptz
                                  AND c.created_at < (v_fim + 1)::timestamptz),
           'comissao_paga', (SELECT COALESCE(SUM(c.amount), 0)
                               FROM public.sale_commissions c
                               WHERE c.seller_id = v_id AND c.status = 'paid'
                                 AND c.created_at >= v_ini::timestamptz
                                 AND c.created_at < (v_fim + 1)::timestamptz),
           'premios', (SELECT COUNT(*)::int FROM public.colaborador_premios p
                         WHERE p.seller_id = v_id AND p.mes >= v_ini AND p.mes < (v_fim + 1)),
           'premios_valor', (SELECT COALESCE(SUM(p.valor), 0) FROM public.colaborador_premios p
                               WHERE p.seller_id = v_id AND p.mes >= v_ini AND p.mes < (v_fim + 1))
         ) INTO v_atual;

  SELECT jsonb_build_object(
           'ano', v_ano - 1,
           'vendas_count', (SELECT COUNT(*)::int FROM public.sales s
                             WHERE s.seller_id = v_id AND s.status <> 'cancelled'
                               AND s.created_at >= make_date(v_ano - 1, 1, 1)::timestamptz
                               AND s.created_at < make_date(v_ano, 1, 1)::timestamptz),
           'vendas_valor', (SELECT COALESCE(SUM(s.total_amount), 0) FROM public.sales s
                             WHERE s.seller_id = v_id AND s.status <> 'cancelled'
                               AND s.created_at >= make_date(v_ano - 1, 1, 1)::timestamptz
                               AND s.created_at < make_date(v_ano, 1, 1)::timestamptz),
           'unidades', (SELECT COALESCE(SUM(COALESCE(si.unidades, 1)), 0)::int
                          FROM public.sales s
                          LEFT JOIN (
                            SELECT sale_id, SUM(GREATEST(COALESCE(quantity, 0), 0))::int AS unidades
                            FROM public.sale_items GROUP BY sale_id
                          ) si ON si.sale_id = s.id
                          WHERE s.seller_id = v_id AND s.status <> 'cancelled'
                            AND s.created_at >= make_date(v_ano - 1, 1, 1)::timestamptz
                            AND s.created_at < make_date(v_ano, 1, 1)::timestamptz),
           'comissao_valor', (SELECT COALESCE(SUM(c.amount), 0)
                                FROM public.sale_commissions c
                                WHERE c.seller_id = v_id AND c.status <> 'cancelled'
                                  AND c.created_at >= make_date(v_ano - 1, 1, 1)::timestamptz
                                  AND c.created_at < make_date(v_ano, 1, 1)::timestamptz),
           'comissao_paga', (SELECT COALESCE(SUM(c.amount), 0)
                               FROM public.sale_commissions c
                               WHERE c.seller_id = v_id AND c.status = 'paid'
                                 AND c.created_at >= make_date(v_ano - 1, 1, 1)::timestamptz
                                 AND c.created_at < make_date(v_ano, 1, 1)::timestamptz),
           'premios', (SELECT COUNT(*)::int FROM public.colaborador_premios p
                         WHERE p.seller_id = v_id AND p.mes >= make_date(v_ano - 1, 1, 1)
                           AND p.mes < make_date(v_ano, 1, 1)),
           'premios_valor', (SELECT COALESCE(SUM(p.valor), 0) FROM public.colaborador_premios p
                               WHERE p.seller_id = v_id AND p.mes >= make_date(v_ano - 1, 1, 1)
                                 AND p.mes < make_date(v_ano, 1, 1))
         ) INTO v_ant;

  SELECT COALESCE(SUM(amount), 0) INTO v_com_acum
    FROM public.sale_commissions WHERE seller_id = v_id AND status <> 'cancelled';
  SELECT COALESCE(SUM(valor), 0) INTO v_lev_acum
    FROM public.levantamentos WHERE seller_id = v_id;

  RETURN jsonb_build_object(
    'seller_id', v_id,
    'ano', v_ano,
    'ano_anterior', v_ano - 1,
    'ano_inicio', v_ini,
    'ano_fim', v_fim,
    'ciclo', public.ciclo_atual(),
    'mensal', (
      SELECT COALESCE(jsonb_agg(jsonb_build_object(
               'mes', to_char(mm.m, 'YYYY-MM'),
               'vendas_valor', COALESCE(s.vendas_valor, 0),
               'vendas_count', COALESCE(s.vendas_count, 0),
               'unidades', COALESCE(s.unidades, 0),
               'comissao_valor', COALESCE(c.comissao_valor, 0),
               'comissao_paga', COALESCE(c.comissao_paga, 0),
               'premios', COALESCE(p.premios, 0)
             ) ORDER BY mm.m), '[]'::jsonb)
      FROM generate_series(0, 11) i
      CROSS JOIN LATERAL (SELECT (v_ini + (i || ' month')::interval)::date AS m) mm
      LEFT JOIN LATERAL (
        SELECT COALESCE(SUM(s2.total_amount), 0) AS vendas_valor,
               COUNT(s2.id)::int AS vendas_count,
               COALESCE(SUM(COALESCE(si2.unidades, 1)), 0)::int AS unidades
        FROM public.sales s2
        LEFT JOIN (
          SELECT sale_id, SUM(GREATEST(COALESCE(quantity, 0), 0))::int AS unidades
          FROM public.sale_items GROUP BY sale_id
        ) si2 ON si2.sale_id = s2.id
        WHERE s2.seller_id = v_id AND s2.status <> 'cancelled'
          AND s2.created_at >= mm.m::timestamptz
          AND s2.created_at < (mm.m + interval '1 month')::timestamptz
      ) s ON true
      LEFT JOIN LATERAL (
        SELECT COALESCE(SUM(c.amount), 0) AS comissao_valor,
               COALESCE(SUM(c.amount) FILTER (WHERE c.status = 'paid'), 0) AS comissao_paga
        FROM public.sale_commissions c
        WHERE c.seller_id = v_id AND c.status <> 'cancelled'
          AND c.created_at >= mm.m::timestamptz
          AND c.created_at < (mm.m + interval '1 month')::timestamptz
      ) c ON true
      LEFT JOIN LATERAL (
        SELECT COUNT(*)::int AS premios
        FROM public.colaborador_premios p
        WHERE p.seller_id = v_id AND p.mes >= mm.m
          AND p.mes < (mm.m + interval '1 month')
      ) p ON true
    ),
    'totais', COALESCE(v_atual, jsonb_build_object(
      'ano', v_ano, 'vendas_count', 0, 'vendas_valor', 0, 'unidades', 0,
      'comissao_valor', 0, 'comissao_paga', 0, 'premios', 0, 'premios_valor', 0)),
    'totais_ano_anterior', COALESCE(v_ant, jsonb_build_object(
      'ano', v_ano - 1, 'vendas_count', 0, 'vendas_valor', 0, 'unidades', 0,
      'comissao_valor', 0, 'comissao_paga', 0, 'premios', 0, 'premios_valor', 0)),
    'financeiro_preservado', jsonb_build_object(
      'comissao_acumulada', v_com_acum,
      'levantamentos_acumulados', v_lev_acum,
      'reiniciado', false
    )
  );
END;
$$;

-- -----------------------------------------------------------------------------
-- 5. PERMISSÕES
-- -----------------------------------------------------------------------------
GRANT EXECUTE ON FUNCTION public.ano_comercial(date)                 TO authenticated, anon;
GRANT EXECUTE ON FUNCTION public.ano_comercial_inicio(int)           TO authenticated, anon;
GRANT EXECUTE ON FUNCTION public.ano_comercial_fim(int)              TO authenticated, anon;
GRANT EXECUTE ON FUNCTION public.ciclo_atual()                       TO authenticated, anon;
GRANT EXECUTE ON FUNCTION public.ciclo_fim(date)                     TO authenticated, anon;
GRANT EXECUTE ON FUNCTION public.comercial_totais_ano(int, uuid)     TO authenticated;
GRANT EXECUTE ON FUNCTION public.comercial_mensal_ano(int, uuid)     TO authenticated;
GRANT EXECUTE ON FUNCTION public.historico_comercial(int, uuid)      TO authenticated;
GRANT EXECUTE ON FUNCTION public.historico_colaborador(uuid, int)    TO authenticated;
