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
