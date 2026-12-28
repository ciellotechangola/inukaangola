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
