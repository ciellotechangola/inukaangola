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
