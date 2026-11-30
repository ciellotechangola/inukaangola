-- =============================================================================
--  INUKA ANGOLA — PATCH: APOIO INUKA BUSINESS
-- =============================================================================
--  Supabase -> SQL Editor -> New query -> colar tudo -> RUN
--  Idempotente. Pode ser executado mais do que uma vez sem perder dados.
--  Equivale à migração 0037_apoio_inuka_business.sql (mesmo conteúdo).
--  Requer a 0001 a 0036 já aplicadas.
--
--  O QUE FAZ
--    · «Gestor» e «Gestor Máximo» passam a «Apoio Inuka Business <Província>»
--      (ex.: Apoio Inuka Business Luanda, Apoio Inuka Business Uíge).
--    · Quem não tem província fica «Apoio Inuka Business Nacional».
--    · O rótulo vem de `public.nome_apoio_inuka(provincia_id)`, para poder ser
--      recalculado quando alguém muda de província.
--
--  O QUE NÃO MUDA
--    · Preços, produtos, stock, carrinho, pedidos, conversas e mensagens.
--    · Contas com nome de pessoa ficam como estão.
--    · Nenhuma conta é criada, apagada ou desactivada.
-- =============================================================================

-- ------------------------------- 1. O RÓTULO, NUM SÓ SÍTIO -------------------
CREATE OR REPLACE FUNCTION public.nome_apoio_inuka(p_provincia_id uuid)
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT 'Apoio Inuka Business ' ||
         COALESCE(
           (SELECT pr.nome FROM public.provincias pr WHERE pr.id = p_provincia_id),
           'Nacional'
         );
$$;

COMMENT ON FUNCTION public.nome_apoio_inuka(uuid) IS
  'Nome de balcão da gestão: «Apoio Inuka Business <Província>», ou «... Nacional» quando não há província.';

GRANT EXECUTE ON FUNCTION public.nome_apoio_inuka(uuid) TO authenticated;

-- ------------------------- 2. RENOMEAR QUEM TEM O RÓTULO ANTIGO --------------
-- `translate(...)` dobra os acentos para a comparação, sem depender da extensão
-- `unaccent` (que este projecto não tem instalada).
WITH genericos AS (
  SELECT p.id,
         public.nome_apoio_inuka(p.provincia_id) AS nome
  FROM public.profiles p
  WHERE p.role = 'manager'
    AND translate(
          lower(btrim(p.full_name)),
          'áàâãäéèêëíìîïóòôõöúùûüçñ',
          'aaaaaeeeeiiiiooooouuuucn'
        ) ~ '^(gestor|gerente|maximo|admin|administracao|apoio inuka)'
)
UPDATE public.profiles p
SET full_name  = g.nome,
    updated_at = now()
FROM genericos g
WHERE p.id = g.id
  AND p.full_name IS DISTINCT FROM g.nome;

-- ----------------------------- 3. CONTAS NOVAS -------------------------------
-- A criação de gestores continua a pedir o nome no formulário. Quando se quer
-- o rótulo automático, basta:
--
--   UPDATE public.profiles
--      SET full_name = public.nome_apoio_inuka(provincia_id)
--    WHERE id = '<uuid do gestor>';
--
-- E, para corrigir todos de uma vez depois de mudar alguém de província:
--
--   UPDATE public.profiles
--      SET full_name = public.nome_apoio_inuka(provincia_id)
--    WHERE role = 'manager'
--      AND lower(full_name) LIKE 'apoio inuka business%';
