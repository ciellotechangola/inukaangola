-- =============================================================================
--  0060 — KITS DE REVENDA INUKA BUSINESS PARTNERS 2027
-- =============================================================================
--  O QUE ENTRA
--    1. `revenda_kits` — os cinco kits oficiais, com os valores da tabela
--       comercial 2027 (custo INUKA, preço ao revendedor, venda final
--       potencial e lucros). Valores internos só para a gestão.
--    2. `revenda_kit_componentes` — composição de cada kit por categoria
--       (creme, classic, exclusive, signature, óleo capilar, óleo de estrias,
--       miniaturas) e quantidade.
--    3. Selecção aleatória de referências reais, activas e com stock, dentro
--       da categoria certa, sem repetir enquanto houver alternativas.
--    4. Encomenda do kit pela mesma `orders` / `place_order`: o preço do kit
--       fica congelado, as referências escolhidas ficam em `order_items`, o
--       stock é reservado como em qualquer encomenda e libertado/baixado pelo
--       fluxo logístico existente.
--    5. RPCs de leitura: catálogo e selecção (sem custos internos) para o
--       revendedor; gestão completa (custos, margens, vendas, stock para
--       montagem e referências por encomenda) apenas para a gestão.
--
--  NÃO CRIA UM CATÁLOGO PARALELO: os kits são uma secção nova por cima do
--  catálogo individual existente, que continua intacto.
--
--  Idempotente. Pode correr mais do que uma vez.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. OS CINCO KITS OFICIAIS
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.revenda_kits (
  id                uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  slug              text NOT NULL UNIQUE,
  ordem             int  NOT NULL,
  nome              text NOT NULL,
  nivel             text NOT NULL,
  total_unidades    int  NOT NULL CHECK (total_unidades > 0),
  custo_inukha      numeric(14,2) NOT NULL CHECK (custo_inukha >= 0),
  preco_revendedor  numeric(14,2) NOT NULL CHECK (preco_revendedor >= 0),
  venda_final       numeric(14,2) NOT NULL CHECK (venda_final >= 0),
  lucro_inukha      numeric(14,2) NOT NULL,
  lucro_revendedor  numeric(14,2) NOT NULL,
  ativo             boolean NOT NULL DEFAULT true,
  created_at        timestamptz NOT NULL DEFAULT now(),
  updated_at        timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT revenda_kits_lucro_inukha_ok CHECK (lucro_inukha = preco_revendedor - custo_inukha),
  CONSTRAINT revenda_kits_lucro_revendedor_ok CHECK (lucro_revendedor = venda_final - preco_revendedor)
);

CREATE INDEX IF NOT EXISTS revenda_kits_ordem_idx ON public.revenda_kits (ordem);

CREATE TABLE IF NOT EXISTS public.revenda_kit_componentes (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  kit_id         uuid NOT NULL REFERENCES public.revenda_kits(id) ON DELETE CASCADE,
  ordem          int  NOT NULL,
  categoria      text NOT NULL CHECK (categoria IN (
                   'creme', 'classic', 'exclusive', 'signature',
                   'oleo_capilar', 'oleo_estrias', 'miniaturas'
                 )),
  rotulo         text NOT NULL,
  rotulo_plural  text NOT NULL,
  quantidade     int  NOT NULL CHECK (quantidade > 0),
  UNIQUE (kit_id, categoria)
);

CREATE INDEX IF NOT EXISTS revenda_kit_componentes_kit_idx
  ON public.revenda_kit_componentes (kit_id, ordem);

-- Os valores são actualizados a cada execução para a tabela oficial 2027.
INSERT INTO public.revenda_kits
  (slug, ordem, nome, nivel, total_unidades, custo_inukha, preco_revendedor,
   venda_final, lucro_inukha, lucro_revendedor, ativo)
VALUES
  ('small-partner',          1, 'SMALL PARTNER',          'Nível 1',  5,  28656,  45828,  63000,  17172,  17172, true),
  ('medium-partner',         2, 'MEDIUM PARTNER',         'Nível 2', 12,  79369, 120686, 162000,  41317,  41314, true),
  ('large-partner',          3, 'LARGE PARTNER',          'Nível 3', 20, 139082, 210044, 281000,  70962,  70956, true),
  ('junior-online-partner',  4, 'JUNIOR ONLINE PARTNER',  'Nível 4', 26, 193263, 292632, 392000,  99369,  99368, true),
  ('senior-online-partner',  5, 'SENIOR ONLINE PARTNER',  'Nível 5', 41, 323094, 484048, 645000, 160954, 160952, true)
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

-- Composição oficial. Apaga e repõe apenas as linhas dos cinco kits.
DELETE FROM public.revenda_kit_componentes
 WHERE kit_id IN (
   SELECT id FROM public.revenda_kits
    WHERE slug IN ('small-partner', 'medium-partner', 'large-partner',
                   'junior-online-partner', 'senior-online-partner')
 );

INSERT INTO public.revenda_kit_componentes
  (kit_id, ordem, categoria, rotulo, rotulo_plural, quantidade)
SELECT k.id, c.ordem, c.categoria, c.rotulo, c.rotulo_plural, c.quantidade
FROM (VALUES
  -- SMALL PARTNER: 5 unidades
  ('small-partner', 1, 'creme',        'Creme',          'Cremes',            1),
  ('small-partner', 2, 'classic',      'Perfume Classic','Perfumes Classic',  2),
  ('small-partner', 3, 'miniaturas',   'Miniatura',      'Miniaturas',        2),
  -- MEDIUM PARTNER: 12 unidades
  ('medium-partner', 1, 'creme',       'Creme',          'Cremes',            2),
  ('medium-partner', 2, 'classic',     'Perfume Classic','Perfumes Classic',  4),
  ('medium-partner', 3, 'exclusive',   'Perfume Exclusive','Perfumes Exclusive',1),
  ('medium-partner', 4, 'oleo_capilar','Óleo capilar',   'Óleos capilares',   1),
  ('medium-partner', 5, 'miniaturas',  'Miniatura',      'Miniaturas',        4),
  -- LARGE PARTNER: 20 unidades
  ('large-partner', 1, 'creme',        'Creme',          'Cremes',            4),
  ('large-partner', 2, 'classic',      'Perfume Classic','Perfumes Classic',  6),
  ('large-partner', 3, 'exclusive',    'Perfume Exclusive','Perfumes Exclusive',2),
  ('large-partner', 4, 'oleo_capilar', 'Óleo capilar',   'Óleos capilares',   1),
  ('large-partner', 5, 'oleo_estrias', 'Óleo de estrias','Óleos de estrias',  1),
  ('large-partner', 6, 'miniaturas',   'Miniatura',      'Miniaturas',        6),
  -- JUNIOR ONLINE PARTNER: 26 unidades
  ('junior-online-partner', 1, 'creme',        'Creme',          'Cremes',            4),
  ('junior-online-partner', 2, 'classic',      'Perfume Classic','Perfumes Classic',  8),
  ('junior-online-partner', 3, 'exclusive',    'Perfume Exclusive','Perfumes Exclusive',2),
  ('junior-online-partner', 4, 'signature',    'Perfume Signature','Perfumes Signature',1),
  ('junior-online-partner', 5, 'oleo_capilar', 'Óleo capilar',   'Óleos capilares',   2),
  ('junior-online-partner', 6, 'oleo_estrias', 'Óleo de estrias','Óleos de estrias',  1),
  ('junior-online-partner', 7, 'miniaturas',   'Miniatura',      'Miniaturas',        8),
  -- SENIOR ONLINE PARTNER: 41 unidades
  ('senior-online-partner', 1, 'creme',        'Creme',          'Cremes',            6),
  ('senior-online-partner', 2, 'classic',      'Perfume Classic','Perfumes Classic', 12),
  ('senior-online-partner', 3, 'exclusive',    'Perfume Exclusive','Perfumes Exclusive',4),
  ('senior-online-partner', 4, 'signature',    'Perfume Signature','Perfumes Signature',2),
  ('senior-online-partner', 5, 'oleo_capilar', 'Óleo capilar',   'Óleos capilares',   3),
  ('senior-online-partner', 6, 'oleo_estrias', 'Óleo de estrias','Óleos de estrias',  2),
  ('senior-online-partner', 7, 'miniaturas',   'Miniatura',      'Miniaturas',       12)
) AS c(slug, ordem, categoria, rotulo, rotulo_plural, quantidade)
JOIN public.revenda_kits k ON k.slug = c.slug;

-- -----------------------------------------------------------------------------
-- 2. ENCOMENDA DO KIT — CAMPOS NA MESMA TABELA DE ENCOMENDAS
-- -----------------------------------------------------------------------------
ALTER TABLE public.orders
  ADD COLUMN IF NOT EXISTS kit_id   uuid REFERENCES public.revenda_kits(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS kit_nome text,
  ADD COLUMN IF NOT EXISTS kit_slug text;

CREATE INDEX IF NOT EXISTS idx_orders_kit
  ON public.orders (kit_id, created_at DESC) WHERE kit_id IS NOT NULL;

ALTER TABLE public.order_items
  ADD COLUMN IF NOT EXISTS kit_categoria text;

COMMENT ON COLUMN public.orders.kit_id IS
  'Kit de revenda INUKA Business Partners 2027. NULL = encomenda normal.';
COMMENT ON COLUMN public.order_items.kit_categoria IS
  'Categoria do kit a que esta referência pertence (creme, classic, ...).';

-- -----------------------------------------------------------------------------
-- 3. CATEGORIA DO KIT DE UM PRODUTO REAL
-- -----------------------------------------------------------------------------
-- A correspondência é feita por regras sobre os produtos já cadastrados:
--   creme         → Creme LADY DELUXE / PARADISE FOR HER / VISION FOR HIM
--   classic       → Perfume Classic ... (ou categoria Classic *)
--   exclusive     → Perfume Exclusive ...
--   signature     → Perfume Signature ...
--   oleo_capilar  → produtos da categoria Cabelo com «Óleo» no nome
--   oleo_estrias  → Óleo Natural Reparador da Pele (ou nome/descrição «estria»)
--   miniaturas    → Miniaturas / Kit de Miniaturas
CREATE OR REPLACE FUNCTION public.revenda_kit_categoria_do_produto(p_produto uuid)
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT CASE
    WHEN p.name ILIKE 'Creme %'
     AND p.name NOT ILIKE '%Cutículas%'
     AND p.name NOT ILIKE '%Mãos%'
     AND p.name NOT ILIKE '%Maos%' THEN 'creme'
    WHEN p.name ILIKE 'Perfume Classic %'
      OR c.name IN ('Classic Feminino', 'Classic Masculino', 'Classic Gender Neutral') THEN 'classic'
    WHEN p.name ILIKE 'Perfume Exclusive %' THEN 'exclusive'
    WHEN p.name ILIKE 'Perfume Signature %' THEN 'signature'
    WHEN c.name = 'Cabelo' AND p.name ILIKE '%Óleo%' THEN 'oleo_capilar'
    WHEN p.name ILIKE '%Óleo%'
     AND (p.name ILIKE '%Reparador%' OR COALESCE(p.description, '') ILIKE '%estria%') THEN 'oleo_estrias'
    WHEN p.name ILIKE 'Miniaturas%' OR p.name ILIKE '%Kit de Miniaturas%' THEN 'miniaturas'
    ELSE NULL
  END
  FROM public.products p
  LEFT JOIN public.categories c ON c.id = p.category_id
  WHERE p.id = p_produto;
$$;

-- Produtos reais, activos e com stock positivo dentro de uma categoria do kit.
-- O stock é nacional (soma de todo o inventário disponível), a mesma regra
-- que `place_order` usa desde a 0057.
CREATE OR REPLACE FUNCTION public.revenda_kit_produtos(p_categoria text)
RETURNS TABLE (
  product_id    uuid,
  nome          text,
  sku           text,
  categoria     text,
  imagem        text,
  preco_loja    numeric,
  preco_revenda numeric,
  stock         int
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT p.id,
         p.name,
         p.sku,
         c.name,
         (SELECT pi.url FROM public.product_images pi
           WHERE pi.product_id = p.id AND pi.url IS NOT NULL
           ORDER BY pi.is_primary DESC, pi.sort_order LIMIT 1),
         COALESCE(p.promotional_price, p.official_price)::numeric,
         public.preco_revenda_escrito(p.id),
         (SELECT COALESCE(SUM(GREATEST(i.quantity - i.reserved_quantity, 0)), 0)::int
            FROM public.inventory i WHERE i.product_id = p.id)
  FROM public.products p
  LEFT JOIN public.categories c ON c.id = p.category_id
  WHERE p.is_active
    AND public.revenda_kit_categoria_do_produto(p.id) = p_categoria
    AND (SELECT COALESCE(SUM(GREATEST(i.quantity - i.reserved_quantity, 0)), 0)
           FROM public.inventory i WHERE i.product_id = p.id) > 0
  ORDER BY p.name;
$$;

-- -----------------------------------------------------------------------------
-- 4. CATÁLOGO DE KITS PARA O REVENDEDOR (SEM CUSTOS INTERNOS)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.revenda_kits_catalogo()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_out jsonb;
BEGIN
  IF auth.uid() IS NULL OR NOT (public.is_reseller() OR public.is_manager()) THEN
    RAISE EXCEPTION 'Catálogo de kits reservado a revendedores.' USING ERRCODE = '42501';
  END IF;

  SELECT COALESCE(jsonb_agg(
           jsonb_build_object(
             'id',               k.id,
             'slug',             k.slug,
             'ordem',            k.ordem,
             'nome',             k.nome,
             'nivel',            k.nivel,
             'total_unidades',   k.total_unidades,
             'preco_revendedor', k.preco_revendedor,
             'venda_final',      k.venda_final,
             'lucro_revendedor', k.lucro_revendedor,
             'margem_revendedor_pct',
               round(100 * k.lucro_revendedor / NULLIF(k.preco_revendedor, 0), 1),
             'componentes', COALESCE((
               SELECT jsonb_agg(jsonb_build_object(
                        'categoria', kc.categoria,
                        'rotulo', kc.rotulo,
                        'rotulo_plural', kc.rotulo_plural,
                        'quantidade', kc.quantidade
                      ) ORDER BY kc.ordem)
                 FROM public.revenda_kit_componentes kc
                WHERE kc.kit_id = k.id
             ), '[]'::jsonb),
             'imagens', COALESCE((
               SELECT jsonb_agg(x.imagem ORDER BY x.ordem)
                 FROM (
                   SELECT kc.ordem,
                          (SELECT kp.imagem FROM public.revenda_kit_produtos(kc.categoria) kp
                            WHERE kp.imagem IS NOT NULL LIMIT 1) AS imagem
                     FROM public.revenda_kit_componentes kc
                    WHERE kc.kit_id = k.id
                    ORDER BY kc.ordem
                    LIMIT 3
                 ) x
                WHERE x.imagem IS NOT NULL
             ), '[]'::jsonb),
             'stock_ok', NOT EXISTS (
               SELECT 1
                 FROM public.revenda_kit_componentes kc
                WHERE kc.kit_id = k.id
                  AND kc.quantidade > (
                    SELECT COALESCE(SUM(kp.stock), 0)
                      FROM public.revenda_kit_produtos(kc.categoria) kp
                  )
             )
           ) ORDER BY k.ordem
         ), '[]'::jsonb)
    INTO v_out
    FROM public.revenda_kits k
   WHERE k.ativo;

  RETURN v_out;
END;
$$;

-- -----------------------------------------------------------------------------
-- 5. SELECÇÃO ALEATÓRIA DAS REFERÊNCIAS DO KIT
-- -----------------------------------------------------------------------------
-- Não reserva stock: devolve uma proposta. A reserva acontece só quando o
-- revendedor confirma o kit no checkout (`place_order`).
--
-- Regras:
--   · cada categoria só escolhe produtos reais, activos, com stock > 0;
--   · enquanto houver referências diferentes com stock, não repete nenhuma;
--   · só repete uma referência quando as alternativas se esgotam, e nunca
--     acima do stock disponível;
--   · se não houver stock suficiente, devolve `ok=false` e a lista de faltas.
CREATE OR REPLACE FUNCTION public.revenda_kit_selecionar(p_kit_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_kit    public.revenda_kits;
  v_comp   record;
  v_slot   int;
  v_sel    int;
  v_prod   uuid;
  v_faltas jsonb := '[]'::jsonb;
  v_itens  jsonb := '[]'::jsonb;
BEGIN
  IF auth.uid() IS NULL OR NOT (public.is_reseller() OR public.is_manager()) THEN
    RAISE EXCEPTION 'Selecção de kits reservada a revendedores.' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_kit
    FROM public.revenda_kits k
   WHERE k.id = p_kit_id AND k.ativo;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Kit de revenda inexistente ou indisponível.' USING ERRCODE = '22023';
  END IF;

  DROP TABLE IF EXISTS pg_temp._revenda_kit_escolha;
  CREATE TEMP TABLE _revenda_kit_escolha (
    product_id    uuid NOT NULL,
    categoria_kit text NOT NULL,
    quantidade    int  NOT NULL DEFAULT 0,
    PRIMARY KEY (product_id, categoria_kit)
  ) ON COMMIT DROP;

  FOR v_comp IN
    SELECT kc.categoria, kc.rotulo, kc.rotulo_plural, kc.quantidade
      FROM public.revenda_kit_componentes kc
     WHERE kc.kit_id = p_kit_id
     ORDER BY kc.ordem
  LOOP
    v_sel := 0;
    FOR v_slot IN 1..v_comp.quantidade LOOP
      SELECT kp.product_id INTO v_prod
        FROM public.revenda_kit_produtos(v_comp.categoria) kp
        LEFT JOIN pg_temp._revenda_kit_escolha e
               ON e.product_id = kp.product_id
              AND e.categoria_kit = v_comp.categoria
       WHERE kp.stock - COALESCE(e.quantidade, 0) > 0
       -- Reparte por rodadas: escolhe sempre uma referência com menos
       -- unidades atribuídas (empate resolvido ao acaso). Nunca repete
       -- enquanto houver alternativas e o desvio entre referências é no
       -- máximo de uma unidade.
       ORDER BY COALESCE(e.quantidade, 0) ASC, random()
       LIMIT 1;

      IF v_prod IS NULL THEN
        EXIT;
      END IF;

      INSERT INTO pg_temp._revenda_kit_escolha (product_id, categoria_kit, quantidade)
      VALUES (v_prod, v_comp.categoria, 1)
      ON CONFLICT (product_id, categoria_kit) DO UPDATE
        SET quantidade = pg_temp._revenda_kit_escolha.quantidade + 1;

      v_sel := v_sel + 1;
    END LOOP;

    IF v_sel < v_comp.quantidade THEN
      v_faltas := v_faltas || jsonb_build_object(
        'categoria', v_comp.categoria,
        'rotulo', v_comp.rotulo,
        'rotulo_plural', v_comp.rotulo_plural,
        'quantidade_pedida', v_comp.quantidade,
        'quantidade_disponivel', v_sel,
        'em_falta', v_comp.quantidade - v_sel
      );
    END IF;
  END LOOP;

  IF jsonb_array_length(v_faltas) > 0 THEN
    RETURN jsonb_build_object(
      'ok', false,
      'kit_id', v_kit.id,
      'kit_slug', v_kit.slug,
      'kit_nome', v_kit.nome,
      'kit_nivel', v_kit.nivel,
      'total_unidades', v_kit.total_unidades,
      'preco_revendedor', v_kit.preco_revendedor,
      'venda_final', v_kit.venda_final,
      'lucro_revendedor', v_kit.lucro_revendedor,
      'itens', '[]'::jsonb,
      'faltas', v_faltas
    );
  END IF;

  SELECT COALESCE(jsonb_agg(
           jsonb_build_object(
             'product_id', p.id,
             'nome', p.name,
             'sku', p.sku,
             'categoria', c.name,
             'categoria_kit', e.categoria_kit,
             'categoria_rotulo', kc.rotulo,
             'categoria_rotulo_plural', kc.rotulo_plural,
             'quantidade', e.quantidade,
             'stock_disponivel', (
               SELECT COALESCE(SUM(GREATEST(i.quantity - i.reserved_quantity, 0)), 0)::int
                 FROM public.inventory i WHERE i.product_id = p.id
             ),
             'imagem', (
               SELECT pi.url FROM public.product_images pi
                WHERE pi.product_id = p.id AND pi.url IS NOT NULL
                ORDER BY pi.is_primary DESC, pi.sort_order LIMIT 1
             )
           ) ORDER BY kc.ordem, p.name
         ), '[]'::jsonb)
    INTO v_itens
    FROM pg_temp._revenda_kit_escolha e
    JOIN public.revenda_kit_componentes kc
      ON kc.kit_id = p_kit_id AND kc.categoria = e.categoria_kit
    JOIN public.products p ON p.id = e.product_id
    LEFT JOIN public.categories c ON c.id = p.category_id;

  RETURN jsonb_build_object(
    'ok', true,
    'kit_id', v_kit.id,
    'kit_slug', v_kit.slug,
    'kit_nome', v_kit.nome,
    'kit_nivel', v_kit.nivel,
    'total_unidades', v_kit.total_unidades,
    'preco_revendedor', v_kit.preco_revendedor,
    'venda_final', v_kit.venda_final,
    'lucro_revendedor', v_kit.lucro_revendedor,
    'itens', v_itens,
    'faltas', '[]'::jsonb
  );
END;
$$;

-- -----------------------------------------------------------------------------
-- 6. GESTÃO DOS KITS (SÓ GERENTE — INCLUI CUSTOS E MARGENS INTERNAS)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.gestao_kits_revenda()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_kits jsonb;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Só a gestão vê custos e margens dos kits.' USING ERRCODE = '42501';
  END IF;

  SELECT COALESCE(jsonb_agg(
           jsonb_build_object(
             'id',               k.id,
             'slug',             k.slug,
             'ordem',            k.ordem,
             'nome',             k.nome,
             'nivel',            k.nivel,
             'total_unidades',   k.total_unidades,
             'custo_inukha',     k.custo_inukha,
             'preco_revendedor', k.preco_revendedor,
             'venda_final',      k.venda_final,
             'lucro_inukha',     k.lucro_inukha,
             'lucro_revendedor', k.lucro_revendedor,
             'margem_inukha_pct',
               round(100 * k.lucro_inukha / NULLIF(k.preco_revendedor, 0), 1),
             'margem_revendedor_pct',
               round(100 * k.lucro_revendedor / NULLIF(k.preco_revendedor, 0), 1),
             'ativo',            k.ativo,
             'componentes', COALESCE((
               SELECT jsonb_agg(jsonb_build_object(
                        'categoria', kc.categoria,
                        'rotulo', kc.rotulo,
                        'rotulo_plural', kc.rotulo_plural,
                        'quantidade', kc.quantidade
                      ) ORDER BY kc.ordem)
                 FROM public.revenda_kit_componentes kc
                WHERE kc.kit_id = k.id
             ), '[]'::jsonb),
             'imagens', COALESCE((
               SELECT jsonb_agg(x.imagem ORDER BY x.ordem)
                 FROM (
                   SELECT kc.ordem,
                          (SELECT kp.imagem FROM public.revenda_kit_produtos(kc.categoria) kp
                            WHERE kp.imagem IS NOT NULL LIMIT 1) AS imagem
                     FROM public.revenda_kit_componentes kc
                    WHERE kc.kit_id = k.id
                    ORDER BY kc.ordem
                    LIMIT 3
                 ) x
                WHERE x.imagem IS NOT NULL
             ), '[]'::jsonb),
             'montagem', COALESCE((
               SELECT jsonb_agg(jsonb_build_object(
                        'categoria', kc.categoria,
                        'rotulo', kc.rotulo,
                        'rotulo_plural', kc.rotulo_plural,
                        'necessario_por_kit', kc.quantidade,
                        'stock_disponivel', COALESCE((
                          SELECT SUM(kp.stock)::int FROM public.revenda_kit_produtos(kc.categoria) kp
                        ), 0),
                        'referencias_disponiveis', COALESCE((
                          SELECT count(*)::int FROM public.revenda_kit_produtos(kc.categoria) kp
                        ), 0),
                        'kits_possiveis', COALESCE((
                          SELECT (COALESCE(SUM(kp.stock), 0) / kc.quantidade)::int
                            FROM public.revenda_kit_produtos(kc.categoria) kp
                        ), 0)
                      ) ORDER BY kc.ordem)
                 FROM public.revenda_kit_componentes kc
                WHERE kc.kit_id = k.id
             ), '[]'::jsonb),
             'kits_montaveis', COALESCE((
               SELECT MIN(x.stock / x.qtd)::int
                 FROM (
                   SELECT kc.quantidade AS qtd,
                          (SELECT COALESCE(SUM(kp.stock), 0)
                             FROM public.revenda_kit_produtos(kc.categoria) kp) AS stock
                     FROM public.revenda_kit_componentes kc
                    WHERE kc.kit_id = k.id
                 ) x
             ), 0),
             'vendidos', (
               SELECT count(*)::int FROM public.orders o
                WHERE o.kit_id = k.id AND o.status <> 'cancelled'
             ),
             'encomendas', COALESCE((
               SELECT jsonb_agg(jsonb_build_object(
                        'order_id', o.id,
                        'reference', o.reference,
                        'tracking_code', o.tracking_code,
                        'status', o.status,
                        'total_amount', o.total_amount,
                        'created_at', o.created_at,
                        'revendedor', (
                          SELECT r.nome FROM public.revendedores r
                           WHERE r.user_id = o.customer_id LIMIT 1
                        ),
                        'itens', COALESCE((
                          SELECT jsonb_agg(jsonb_build_object(
                                   'nome', p.name,
                                   'sku', p.sku,
                                   'quantidade', oi.quantity,
                                   'total_price', oi.total_price,
                                   'categoria_kit', oi.kit_categoria,
                                   'categoria_rotulo', (
                                     SELECT kc.rotulo FROM public.revenda_kit_componentes kc
                                      WHERE kc.kit_id = k.id AND kc.categoria = oi.kit_categoria
                                   )
                                 ) ORDER BY oi.kit_categoria, p.name)
                            FROM public.order_items oi
                            JOIN public.products p ON p.id = oi.product_id
                           WHERE oi.order_id = o.id
                        ), '[]'::jsonb)
                      ) ORDER BY o.created_at DESC)
                 FROM (
                   SELECT * FROM public.orders
                    WHERE kit_id = k.id
                    ORDER BY created_at DESC
                    LIMIT 100
                 ) o
             ), '[]'::jsonb)
           ) ORDER BY k.ordem
         ), '[]'::jsonb)
    INTO v_kits
    FROM public.revenda_kits k;

  RETURN jsonb_build_object(
    'kits', v_kits,
    'totais', jsonb_build_object(
      'kits', (SELECT count(*)::int FROM public.revenda_kits WHERE ativo),
      'vendidos', (SELECT count(*)::int FROM public.orders WHERE kit_id IS NOT NULL AND status <> 'cancelled'),
      'valor_vendido', (SELECT COALESCE(SUM(total_amount), 0) FROM public.orders WHERE kit_id IS NOT NULL AND status <> 'cancelled')
    )
  );
END;
$$;

-- -----------------------------------------------------------------------------
-- 7. RLS — CUSTOS INTERNOS NUNCA LEGÍVEIS PELO REVENDEDOR
-- -----------------------------------------------------------------------------
ALTER TABLE public.revenda_kits ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.revenda_kit_componentes ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS revenda_kits_gestao_select ON public.revenda_kits;
CREATE POLICY revenda_kits_gestao_select ON public.revenda_kits
  FOR SELECT TO authenticated
  USING (public.is_manager());

DROP POLICY IF EXISTS revenda_kit_componentes_gestao_select ON public.revenda_kit_componentes;
CREATE POLICY revenda_kit_componentes_gestao_select ON public.revenda_kit_componentes
  FOR SELECT TO authenticated
  USING (public.is_manager());

REVOKE ALL ON TABLE public.revenda_kits, public.revenda_kit_componentes FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.revenda_kits, public.revenda_kit_componentes TO authenticated;

-- Funções internas: só o dono (as RPCs SECURITY DEFINER) lhes acede.
REVOKE ALL ON FUNCTION public.revenda_kit_categoria_do_produto(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.revenda_kit_produtos(text) FROM PUBLIC, anon, authenticated;

REVOKE ALL ON FUNCTION public.revenda_kits_catalogo() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.revenda_kit_selecionar(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.gestao_kits_revenda() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.revenda_kits_catalogo() TO authenticated;
GRANT EXECUTE ON FUNCTION public.revenda_kit_selecionar(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.gestao_kits_revenda() TO authenticated;


-- A assinatura de 0057 (13 argumentos) dá lugar à de 0060 (14.º argumento: o kit).
-- `DROP` + `CREATE` porque `CREATE OR REPLACE` não muda a lista de argumentos; o GRANT volta no fim.
DROP FUNCTION IF EXISTS public.place_order(
  jsonb, text, text, text, text, text, uuid, text, text, text, text, text, uuid
);

CREATE OR REPLACE FUNCTION public.place_order(
  p_items                     jsonb,
  p_delivery_method           text DEFAULT 'pickup',
  p_delivery_address          text DEFAULT NULL,
  p_contact_phone             text DEFAULT NULL,
  p_notes                     text DEFAULT NULL,
  p_client_ref                text DEFAULT NULL,
  p_delivery_provincia_id     uuid DEFAULT NULL,
  p_delivery_municipio        text DEFAULT NULL,
  p_delivery_bairro           text DEFAULT NULL,
  p_delivery_rua              text DEFAULT NULL,
  p_delivery_ponto_referencia text DEFAULT NULL,
  p_tipo_conta                text DEFAULT NULL,
  p_pickup_store_id           uuid DEFAULT NULL,
  p_kit_id                    uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_uid          uuid := auth.uid();
  v_order_id     uuid;
  v_ref          text;
  v_codigo       text;
  v_item         jsonb;
  v_prod         record;
  v_inv          record;
  v_prov         uuid;
  v_destino      uuid;
  v_loja         uuid;
  v_loja_nome    text;
  v_qty          int;
  v_usar         int;
  v_falta        int;
  v_price        numeric(12,2);
  v_total        numeric(12,2) := 0;
  v_taxa         numeric(12,2) := 0;
  v_pendente     boolean := false;
  v_endereco     text;
  v_existing     public.orders;
  v_tipo         text;
  v_rev          uuid;
  v_min_unidades int := 10;
  v_unidades     int := 0;
  -- 0060: kit de revenda (preço fixo, composição validada no servidor).
  v_tem_kit      boolean := false;
  v_kit          public.revenda_kits;
  v_kit_categoria text;
  v_kit_contagem jsonb := '{}'::jsonb;
  v_kit_qtd_linhas int := 0;
  v_kit_peso_total numeric := 0;
  v_kit_soma_linhas numeric := 0;
  v_kit_linha_n  int := 0;
  v_kit_linha    record;
  v_comp         record;
  v_cat_qtd      int;
  v_kit_linha_total numeric(14,2);
  v_msg_loja     text := 'De momento, não existe uma loja autorizada com disponibilidade para levantamento nesta localização. Seleccione outra modalidade de entrega.';
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'É necessário iniciar sessão' USING ERRCODE = '28000';
  END IF;

  IF NOT (public.is_customer() OR public.is_reseller()) THEN
    RAISE EXCEPTION 'Apenas clientes e revendedores podem criar encomendas'
      USING ERRCODE = '42501';
  END IF;
  IF p_items IS NULL OR jsonb_typeof(p_items) <> 'array' OR jsonb_array_length(p_items) = 0 THEN
    RAISE EXCEPTION 'O carrinho está vazio' USING ERRCODE = '22023';
  END IF;
  IF p_delivery_method NOT IN ('pickup', 'delivery') THEN
    RAISE EXCEPTION 'Modalidade de entrega inválida' USING ERRCODE = '22023';
  END IF;

  IF public.is_reseller() THEN
    v_tipo := 'revendedor';
    IF COALESCE(p_tipo_conta, 'revendedor') <> 'revendedor' THEN
      RAISE EXCEPTION 'Revendedores só podem criar encomendas de revenda'
        USING ERRCODE = '42501';
    END IF;
    IF NOT public.revendedor_activo() THEN
      RAISE EXCEPTION 'A sua ficha de revendedor não está activa'
        USING ERRCODE = '42501';
    END IF;
    v_rev := public.meu_revendedor();
    SELECT COALESCE(NULLIF(r.minimo_unidades, 0),
                    public.config_revenda('revenda_minimo_unidades', 10)::int)
      INTO v_min_unidades
      FROM public.revendedores r
     WHERE r.id = v_rev;
    v_min_unidades := COALESCE(v_min_unidades, 10);
  ELSE
    v_tipo := 'cliente';
    IF p_tipo_conta IS NOT NULL AND p_tipo_conta <> 'cliente' THEN
      RAISE EXCEPTION 'Sem permissão para criar encomendas de revenda'
        USING ERRCODE = '42501';
    END IF;
  END IF;

  -- 0060: kit de revenda. Só revendedor, kit activo, e a composição é
  -- validada contra a tabela oficial — o browser não escolhe categorias.
  IF p_kit_id IS NOT NULL THEN
    IF v_tipo <> 'revendedor' THEN
      RAISE EXCEPTION 'Só revendedores podem encomendar kits de revenda'
        USING ERRCODE = '42501';
    END IF;
    SELECT * INTO v_kit
      FROM public.revenda_kits k
     WHERE k.id = p_kit_id AND k.ativo;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Kit de revenda inexistente ou indisponível'
        USING ERRCODE = '22023';
    END IF;
    v_tem_kit := true;
    DROP TABLE IF EXISTS pg_temp._place_order_kit_linhas;
    CREATE TEMP TABLE _place_order_kit_linhas (
      ordem       int NOT NULL,
      product_id  uuid NOT NULL,
      quantidade  int NOT NULL,
      categoria   text NOT NULL,
      peso        numeric NOT NULL
    ) ON COMMIT DROP;
  END IF;

  v_prov := public.my_province();

  IF p_delivery_method = 'delivery' THEN
    IF p_delivery_provincia_id IS NULL OR NOT EXISTS (
      SELECT 1 FROM public.provincias pr
      WHERE pr.id = p_delivery_provincia_id AND pr.is_active
    ) THEN
      RAISE EXCEPTION 'Indique uma província de entrega válida' USING ERRCODE = '22023';
    END IF;
    IF COALESCE(btrim(p_delivery_municipio), '') = '' THEN
      RAISE EXCEPTION 'Indique o município de entrega' USING ERRCODE = '22023';
    END IF;
    IF COALESCE(btrim(p_delivery_bairro), '') = '' THEN
      RAISE EXCEPTION 'Indique o bairro de entrega' USING ERRCODE = '22023';
    END IF;
    IF COALESCE(btrim(p_delivery_rua), '') = '' THEN
      RAISE EXCEPTION 'Indique a rua de entrega' USING ERRCODE = '22023';
    END IF;
    IF COALESCE(btrim(p_delivery_ponto_referencia), '') = '' THEN
      RAISE EXCEPTION 'Indique o ponto de referência de entrega' USING ERRCODE = '22023';
    END IF;

    v_destino := p_delivery_provincia_id;
    v_prov    := p_delivery_provincia_id;
    v_endereco := concat_ws(', ',
      'Município ' || btrim(p_delivery_municipio),
      'Bairro ' || btrim(p_delivery_bairro),
      'Rua ' || btrim(p_delivery_rua),
      'Ponto de referência: ' || btrim(p_delivery_ponto_referencia));

    -- A taxa de entrega NUNCA é calculada automaticamente: fica pendente até
    -- o gestor definir o valor e a descrição do que é cobrado.
    v_taxa := 0;
    v_pendente := true;

    -- Loja de apoio à reserva de stock (principal da província de entrega).
    SELECT l.id, l.nome INTO v_loja, v_loja_nome
      FROM public.lojas l
     WHERE l.provincia_id = v_prov AND l.is_active
     ORDER BY l.is_default DESC, l.created_at
     LIMIT 1;
  ELSE
    -- LEVANTAMENTO: província escolhida pelo cliente, loja validada + activa
    -- + com stock. Nunca se confia só no browser: tudo é reconfirmado aqui.
    IF p_pickup_store_id IS NOT NULL THEN
      SELECT l.id, l.nome, l.provincia_id
        INTO v_loja, v_loja_nome, v_prov
        FROM public.lojas l
       WHERE l.id = p_pickup_store_id
         AND l.is_active
         AND l.estado_validacao = 'validada'
       FOR SHARE;
      IF NOT FOUND THEN
        RAISE EXCEPTION '%', v_msg_loja USING ERRCODE = '22023';
      END IF;
    ELSE
      -- Compatibilidade: sem loja indicada, usa a loja principal validada da
      -- província do cliente (se existir e estiver operacional).
      v_prov := public.my_province();
      SELECT l.id, l.nome INTO v_loja, v_loja_nome
        FROM public.lojas l
       WHERE l.provincia_id = v_prov
         AND l.is_active
         AND l.estado_validacao = 'validada'
       ORDER BY l.is_default DESC, l.created_at
       LIMIT 1;
      IF v_loja IS NULL THEN
        RAISE EXCEPTION '%', v_msg_loja USING ERRCODE = '22023';
      END IF;
    END IF;
    v_destino := v_prov;
    v_taxa := 0;
    v_pendente := false;
  END IF;

  IF p_client_ref IS NOT NULL THEN
    SELECT * INTO v_existing
    FROM public.orders o
    WHERE o.customer_id = v_uid AND o.client_ref = p_client_ref;
    IF FOUND THEN
      RETURN jsonb_build_object(
        'order_id', v_existing.id,
        'reference', v_existing.reference,
        'tracking_code', v_existing.tracking_code,
        'total', v_existing.total_amount,
        'delivery_fee', v_existing.delivery_fee,
        'delivery_fee_pendente', v_existing.delivery_fee_pendente,
        'tipo_conta', v_existing.tipo_conta,
        'pickup_store_id', v_existing.pickup_store_id,
        'modalidade', v_existing.delivery_method,
        'kit_id', v_existing.kit_id,
        'kit_nome', v_existing.kit_nome,
        'kit_slug', v_existing.kit_slug,
        'duplicated', true
      );
    END IF;
  END IF;

  v_ref := public.generate_order_reference();
  v_codigo := public.gerar_codigo_rastreio();

  INSERT INTO public.orders (
    reference, tracking_code, client_ref, customer_id, status, total_amount,
    delivery_method, delivery_address, contact_phone, notes, payment_status,
    provincia_id, delivery_fee, delivery_fee_pendente, loja_id,
    delivery_provincia_id, delivery_municipio, delivery_bairro, delivery_rua,
    delivery_ponto_referencia, pickup_store_id, tipo_conta,
    kit_id, kit_nome, kit_slug
  )
  VALUES (
    v_ref, v_codigo, p_client_ref, v_uid, 'pending', 0,
    p_delivery_method, NULLIF(v_endereco, ''), NULLIF(btrim(p_contact_phone), ''),
    NULLIF(btrim(p_notes), ''), 'pending', v_prov, v_taxa, v_pendente, v_loja,
    v_destino, NULLIF(btrim(p_delivery_municipio), ''),
    NULLIF(btrim(p_delivery_bairro), ''), NULLIF(btrim(p_delivery_rua), ''),
    NULLIF(btrim(p_delivery_ponto_referencia), ''),
    CASE WHEN p_delivery_method = 'pickup' THEN v_loja ELSE NULL END,
    v_tipo,
    CASE WHEN v_tem_kit THEN v_kit.id END,
    CASE WHEN v_tem_kit THEN v_kit.nome END,
    CASE WHEN v_tem_kit THEN v_kit.slug END
  )
  RETURNING id INTO v_order_id;

  FOR v_item IN SELECT * FROM jsonb_array_elements(p_items) LOOP
    v_qty := COALESCE((v_item->>'quantity')::int, 0);
    IF v_qty <= 0 THEN
      RAISE EXCEPTION 'Quantidade inválida' USING ERRCODE = '22023';
    END IF;
    v_unidades := v_unidades + v_qty;

    SELECT p.id, p.name, p.is_active, p.provincia_id, p.official_price INTO v_prod
    FROM public.products p WHERE p.id = (v_item->>'product_id')::uuid;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Produto inexistente' USING ERRCODE = '22023';
    END IF;
    IF NOT v_prod.is_active THEN
      RAISE EXCEPTION 'Produto indisponível: %', v_prod.name USING ERRCODE = '22023';
    END IF;
    IF v_prod.provincia_id IS NOT NULL AND v_prod.provincia_id IS DISTINCT FROM v_prov THEN
      RAISE EXCEPTION 'O produto % não está disponível nesta localização', v_prod.name
        USING ERRCODE = '42501';
    END IF;

    IF v_tem_kit THEN
      -- O preço do kit é fixo e é distribuído no fim por todas as linhas.
      -- Aqui só se valida a que categoria do kit a referência pertence.
      v_price := 0;
      v_kit_categoria := public.revenda_kit_categoria_do_produto(v_prod.id);
      IF v_kit_categoria IS NULL OR NOT EXISTS (
        SELECT 1 FROM public.revenda_kit_componentes kc
         WHERE kc.kit_id = v_kit.id AND kc.categoria = v_kit_categoria
      ) THEN
        RAISE EXCEPTION 'O produto % não pertence à composição do kit %',
          v_prod.name, v_kit.nome USING ERRCODE = '22023';
      END IF;
      IF EXISTS (
        SELECT 1 FROM pg_temp._place_order_kit_linhas WHERE product_id = v_prod.id
      ) THEN
        RAISE EXCEPTION 'Há produtos repetidos no kit. Junte as quantidades numa linha só.'
          USING ERRCODE = '22023';
      END IF;
    ELSIF v_tipo = 'revendedor' THEN
      v_price := public.preco_revenda_escrito(v_prod.id);
      IF v_price IS NULL THEN
        RAISE EXCEPTION 'O produto % não tem preço de revenda definido', v_prod.name
          USING ERRCODE = '22023';
      END IF;
    ELSE
      v_price := public.preco_efetivo(v_prod.id, v_prov);
    END IF;

    -- 0057: TODO o stock é nacional. A loja da encomenda (de retirada ou de
    -- apoio à entrega) tem prioridade, mas se não tiver saldo suficiente a
    -- reserva continua nas outras lojas com stock. As linhas são bloqueadas
    -- antes de somar: nunca se reserva mais do que existe.
    PERFORM 1
      FROM public.inventory i
     WHERE i.product_id = v_prod.id
     ORDER BY i.id
     FOR UPDATE;

    v_falta := v_qty;
    FOR v_inv IN
      SELECT i.id, i.loja_id, i.provincia_id, i.quantity, i.reserved_quantity
        FROM public.inventory i
       WHERE i.product_id = v_prod.id
         AND (i.quantity - i.reserved_quantity) > 0
       ORDER BY CASE
         WHEN v_loja IS NOT NULL AND i.loja_id = v_loja THEN 0
         WHEN i.provincia_id IS NOT DISTINCT FROM v_prov THEN 1
         ELSE 2
       END, i.updated_at DESC, i.id
    LOOP
      EXIT WHEN v_falta <= 0;
      v_usar := LEAST(v_falta, v_inv.quantity - v_inv.reserved_quantity);

      UPDATE public.inventory i
         SET reserved_quantity = i.reserved_quantity + v_usar, updated_at = now()
       WHERE i.id = v_inv.id;

      INSERT INTO public.inventory_movements (
        product_id, provincia_id, loja_id, type, quantity, previous_quantity,
        new_quantity, reference, notes, created_by
      )
      VALUES (
        v_prod.id, v_inv.provincia_id, v_inv.loja_id, 'reservation', v_usar,
        v_inv.reserved_quantity, v_inv.reserved_quantity + v_usar, v_ref,
        format('Reserva da encomenda %s', v_codigo), v_uid
      );

      v_falta := v_falta - v_usar;
    END LOOP;

    IF v_falta > 0 THEN
      RAISE EXCEPTION 'Stock insuficiente para %', v_prod.name USING ERRCODE = '22023';
    END IF;

    IF v_tem_kit THEN
      -- Guarda a linha para calcular a distribuição do preço fixo do kit
      -- depois de todas as referências estarem validadas e reservadas.
      INSERT INTO pg_temp._place_order_kit_linhas
        (ordem, product_id, quantidade, categoria, peso)
      VALUES (
        v_kit_qtd_linhas, v_prod.id, v_qty, v_kit_categoria,
        COALESCE(public.preco_revenda_escrito(v_prod.id), v_prod.official_price, 1) * v_qty
      );
      v_kit_qtd_linhas := v_kit_qtd_linhas + 1;
      v_kit_contagem := jsonb_set(
        v_kit_contagem,
        ARRAY[v_kit_categoria],
        to_jsonb(COALESCE((v_kit_contagem ->> v_kit_categoria)::int, 0) + v_qty),
        true
      );
    ELSE
      INSERT INTO public.order_items (order_id, product_id, quantity, unit_price, total_price)
      VALUES (v_order_id, v_prod.id, v_qty, v_price, v_price * v_qty);
    END IF;
  END LOOP;

  -- 0060: composição exacta do kit + distribuição do preço fixo.
  -- A soma de `total_price` das linhas é exactamente `preco_revendedor`.
  IF v_tem_kit THEN
    IF v_unidades <> v_kit.total_unidades THEN
      RAISE EXCEPTION 'O kit % tem % unidades; foram indicadas %.',
        v_kit.nome, v_kit.total_unidades, v_unidades USING ERRCODE = '22023';
    END IF;

    FOR v_comp IN
      SELECT categoria, rotulo, quantidade
        FROM public.revenda_kit_componentes
       WHERE kit_id = v_kit.id
       ORDER BY ordem
    LOOP
      v_cat_qtd := COALESCE((v_kit_contagem ->> v_comp.categoria)::int, 0);
      IF v_cat_qtd <> v_comp.quantidade THEN
        RAISE EXCEPTION 'O kit % exige % un. de % (indicadas %).',
          v_kit.nome, v_comp.quantidade, v_comp.rotulo, v_cat_qtd
          USING ERRCODE = '22023';
      END IF;
    END LOOP;

    SELECT COALESCE(SUM(peso), 0) INTO v_kit_peso_total
      FROM pg_temp._place_order_kit_linhas;
    IF v_kit_peso_total <= 0 THEN
      v_kit_peso_total := 1;
    END IF;

    FOR v_kit_linha IN
      SELECT * FROM pg_temp._place_order_kit_linhas ORDER BY ordem
    LOOP
      v_kit_linha_n := v_kit_linha_n + 1;
      IF v_kit_linha_n = v_kit_qtd_linhas THEN
        -- A última linha absorve o arredondamento: o total fecha sempre.
        v_kit_linha_total := v_kit.preco_revendedor - v_kit_soma_linhas;
      ELSE
        v_kit_linha_total := round(
          v_kit.preco_revendedor * (v_kit_linha.peso / v_kit_peso_total), 2
        );
        v_kit_soma_linhas := v_kit_soma_linhas + v_kit_linha_total;
      END IF;

      INSERT INTO public.order_items
        (order_id, product_id, quantity, unit_price, total_price, kit_categoria)
      VALUES (
        v_order_id, v_kit_linha.product_id, v_kit_linha.quantidade,
        round(v_kit_linha_total / v_kit_linha.quantidade, 2),
        v_kit_linha_total, v_kit_linha.categoria
      );
    END LOOP;
  END IF;

  IF v_tipo = 'revendedor' AND NOT v_tem_kit AND v_unidades < v_min_unidades THEN
    RAISE EXCEPTION
      'Encomendas de revenda exigem pelo menos % unidades. Esta tem %.',
      v_min_unidades, v_unidades
      USING ERRCODE = '22023';
  END IF;

  SELECT COALESCE(o.total_amount, 0) INTO v_total
  FROM public.orders o WHERE o.id = v_order_id;

  INSERT INTO public.order_status_history
    (order_id, status, previous_status, changed_by, notes, detalhe)
  VALUES (
    v_order_id, 'pending', NULL, v_uid,
    CASE WHEN v_tem_kit THEN 'Encomenda de kit de revenda criada'
         WHEN v_tipo = 'revendedor' THEN 'Encomenda de revenda criada'
         ELSE 'Encomenda criada' END,
    jsonb_build_object(
      'modalidade', p_delivery_method,
      'tracking_code', v_codigo,
      'taxa_pendente', v_pendente,
      'tipo_conta', v_tipo,
      'pickup_store_id', CASE WHEN p_delivery_method = 'pickup' THEN v_loja ELSE NULL END,
      'pickup_store_nome', CASE WHEN p_delivery_method = 'pickup' THEN v_loja_nome ELSE NULL END,
      'preco_base', CASE WHEN v_tem_kit THEN 'kit_revenda'
                         WHEN v_tipo = 'revendedor' THEN 'precos_revenda'
                         ELSE 'catalogo' END,
      'kit_id', CASE WHEN v_tem_kit THEN v_kit.id END,
      'kit_nome', CASE WHEN v_tem_kit THEN v_kit.nome END,
      'kit_slug', CASE WHEN v_tem_kit THEN v_kit.slug END
    )
  );

  PERFORM public.notificar_encomenda(
    v_order_id, 'Encomenda registada',
    format('A encomenda %s foi registada. Código de rastreio: %s.', v_codigo, v_codigo)
  );

  RETURN jsonb_build_object(
    'order_id', v_order_id,
    'reference', v_ref,
    'tracking_code', v_codigo,
    'total', v_total,
    'delivery_fee', v_taxa,
    'delivery_fee_pendente', v_pendente,
    'modalidade', p_delivery_method,
    'tipo_conta', v_tipo,
    'kit_id', CASE WHEN v_tem_kit THEN v_kit.id END,
    'kit_nome', CASE WHEN v_tem_kit THEN v_kit.nome END,
    'kit_slug', CASE WHEN v_tem_kit THEN v_kit.slug END,
    'pickup_store_id', CASE WHEN p_delivery_method = 'pickup' THEN v_loja ELSE NULL END,
    'pickup_store_nome', CASE WHEN p_delivery_method = 'pickup' THEN v_loja_nome ELSE NULL END,
    'pickup_provincia_id', CASE WHEN p_delivery_method = 'pickup' THEN v_prov ELSE NULL END,
    'duplicated', false
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.place_order(
  jsonb, text, text, text, text, text, uuid, text, text, text, text, text, uuid, uuid
) TO authenticated;
