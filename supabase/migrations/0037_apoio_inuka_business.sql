-- =============================================================================
--  0037 — APOIO INUKA BUSINESS
-- =============================================================================
--  A gestão deixa de se apresentar como «Gestor» ou «Gestor Máximo» e passa a
--  usar o nome de balcão:
--
--      Apoio Inuka Business Luanda
--      Apoio Inuka Business Uíge
--      Apoio Inuka Business Nacional      (administração nacional, sem província)
--
--  PORQUE É QUE SE MUDA NA BASE E NÃO NA INTERFACE
--  O nome do gestor não aparece só num componente nosso: está na lista de
--  contactos do chat, no cabeçalho das conversas já abertas, no «tratado por»
--  da central de pedidos, na ficha do colaborador e no histórico das vendas.
--  Mudar o perfil resolve todos esses sítios de uma vez e não toca no desenho,
--  nas cores nem na navegação.
--
--  A província manda sobre o cargo: quem está afecto a Luanda apresenta-se como
--  «Apoio Inuka Business Luanda» mesmo sendo administração nacional. Só quem não
--  tem província nenhuma fica «... Nacional».
--
--  O QUE NÃO SE TOCA
--  Só se renomeia quem ainda tem o nome genérico (Gestor, Gerente, Máximo,
--  Administração, Apoio Inuka). Um gestor registado com nome de pessoa — «Ana
--  Silva» — fica como está: isso não é um rótulo, é uma pessoa.
--  Nenhuma conta, conversa, pedido ou mensagem é criada ou apagada.
--
--  Idempotente: pode ser executada várias vezes.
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
