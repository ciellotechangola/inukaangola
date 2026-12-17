-- =============================================================================
--  0051 — CENTRAL DE PEDIDOS: POLÍTICAS EM FALTA E CONTAGENS REAIS
-- =============================================================================
--  PORQUÊ
--  A Central de Pedidos mostrava zero em sítios onde havia registos. Duas
--  causas distintas, ambas reais:
--
--   1. `sequencias_rastreio` (0048) ficou com RLS ligado e **nenhuma**
--      política. Uma tabela nessa situação devolve zero linhas a toda a gente
--      — incluindo à gestão — e o diagnóstico da 0045 assinala-a, com razão.
--      O contador é interno: quem escreve é `gerar_codigo_rastreio()`, que é
--      SECURITY DEFINER. A política que faltava é de leitura, só para o
--      proprietário; escrita directa não existe para ninguém.
--
--   2. Os contadores da Central eram o `length` das listas que o browser
--      recebia, e essas listas têm um limite (60). A partir da 61.ª encomenda
--      o número deixava de ser o da base. Um contador que não vem da base não
--      é um contador: é uma estimativa. `central_resumo()` conta na base, com
--      o RLS do utilizador, e é isso que a página passa a mostrar.
--
--  O QUE NÃO FAZ
--  Não apaga, não move e não reescreve um único registo. Não cria tabelas.
--  Não altera o desenho nem as regras de negócio. Só acrescenta políticas em
--  falta e uma função de leitura.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. `sequencias_rastreio` — a política que faltava
-- -----------------------------------------------------------------------------
-- A tabela guarda `ano → último número` para os códigos INK-ANO-NNNNNN.
-- Ninguém precisa de a ler para trabalhar; o dono precisa de a poder conferir
-- quando um código sai errado. Escrita: só a função SECURITY DEFINER.
ALTER TABLE public.sequencias_rastreio ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS sequencias_rastreio_select_dono ON public.sequencias_rastreio;
CREATE POLICY sequencias_rastreio_select_dono ON public.sequencias_rastreio
  FOR SELECT TO authenticated
  USING (public.is_owner());

-- Sem INSERT/UPDATE/DELETE para `authenticated`: a política acima é só de
-- leitura, e os privilégios também. Quem gera códigos é a função, que corre
-- como dona da tabela.
REVOKE INSERT, UPDATE, DELETE, TRUNCATE ON public.sequencias_rastreio FROM anon, authenticated;

COMMENT ON TABLE public.sequencias_rastreio IS
  'Contador anual dos códigos de rastreio. Escrita só por gerar_codigo_rastreio(); leitura só do proprietário.';

-- -----------------------------------------------------------------------------
-- 2. Âmbito do utilizador — uma resposta, não três palpites
-- -----------------------------------------------------------------------------
-- A página precisa de dizer «a ver Luanda» ou «a ver todo o país». Isto é o
-- que o RLS já aplica; aqui só se escreve por extenso, para o zero deixar de
-- ser ambíguo.
CREATE OR REPLACE FUNCTION public.central_ambito()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_role  text;
  v_prov  uuid;
  v_nome  text;
BEGIN
  SELECT p.role::text, p.provincia_id INTO v_role, v_prov
    FROM public.profiles p
   WHERE p.id = auth.uid();

  SELECT pr.nome INTO v_nome FROM public.provincias pr WHERE pr.id = v_prov;

  RETURN jsonb_build_object(
    'papel',      COALESCE(v_role, 'anonimo'),
    'gestor',     public.is_manager(),
    'nacional',   public.is_national(),
    'provincia_id', v_prov,
    'provincia',  v_nome,
    'rotulo',     CASE
                    WHEN public.is_national() THEN 'Todo o país'
                    WHEN v_nome IS NOT NULL  THEN v_nome || ' (a sua província)'
                    ELSE 'Sem província atribuída'
                  END
  );
END;
$$;

REVOKE ALL ON FUNCTION public.central_ambito() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.central_ambito() TO authenticated;

-- -----------------------------------------------------------------------------
-- 3. `central_resumo()` — contagens da base, com o RLS de quem pergunta
-- -----------------------------------------------------------------------------
-- SECURITY INVOKER (o contrário do diagnóstico): corre com as políticas do
-- utilizador. O número que devolve é exactamente o número de registos que ele
-- pode abrir — nem mais (não revela outras províncias), nem menos (não fica
-- preso ao limite da lista).
--
-- As colunas da 0050 (`tipo_conta`) e da 0049 (`financial_status`) são lidas
-- por SQL dinâmico: uma base que ainda não tenha essas migrações continua a
-- funcionar, com os campos a zero em vez de um erro.
CREATE OR REPLACE FUNCTION public.central_resumo()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SET search_path = public, pg_temp
AS $$
DECLARE
  v_prod_total   bigint := 0;
  v_prod_pend    bigint := 0;
  v_site         bigint := 0;
  v_grosso       bigint := 0;
  v_rev_total    bigint := 0;
  v_rev_pend     bigint := 0;
  v_colab_total  bigint := 0;
  v_colab_pend   bigint := 0;
  v_msg          bigint := 0;
  v_tem_tipo     boolean := false;
  v_tem_fin      boolean := false;
BEGIN
  IF auth.uid() IS NULL OR NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão pode consultar a central de pedidos.'
      USING ERRCODE = '42501';
  END IF;

  SELECT EXISTS (
    SELECT 1 FROM information_schema.columns
     WHERE table_schema = 'public' AND table_name = 'orders' AND column_name = 'tipo_conta'
  ) INTO v_tem_tipo;

  SELECT EXISTS (
    SELECT 1 FROM information_schema.columns
     WHERE table_schema = 'public' AND table_name = 'orders' AND column_name = 'financial_status'
  ) INTO v_tem_fin;

  -- Encomendas do site (as que o RLS deixa ver).
  SELECT count(*) INTO v_site FROM public.orders;

  -- Pedidos de grosso.
  SELECT count(*) INTO v_grosso FROM public.revendedor_pedidos;

  v_prod_total := v_site + v_grosso;

  -- Pendentes de produtos = encomendas pendentes + grosso por tratar.
  SELECT (
    (SELECT count(*) FROM public.orders o WHERE o.status = 'pending'::public.order_status)
    + (SELECT count(*) FROM public.revendedor_pedidos rp WHERE rp.status IN ('novo', 'em_analise'))
  ) INTO v_prod_pend;

  -- Candidaturas a revenda (adesões).
  SELECT count(*) INTO v_rev_total FROM public.revendedor_candidaturas;
  SELECT count(*) INTO v_rev_pend  FROM public.revendedor_candidaturas c WHERE c.status = 'novo';

  -- Candidaturas a colaborador.
  SELECT count(*) INTO v_colab_total FROM public.reseller_applications;
  SELECT count(*) INTO v_colab_pend  FROM public.reseller_applications a WHERE a.status = 'novo';

  -- Conversas à espera de resposta: a última mensagem não é minha e chegou
  -- depois da última leitura. Mesma regra que a lista usa, contada na base.
  SELECT count(*) INTO v_msg
    FROM public.conversations c
    JOIN public.conversation_members m
      ON m.conversation_id = c.id AND m.user_id = auth.uid()
    JOIN LATERAL (
      SELECT msg.sender_id, msg.created_at
        FROM public.messages msg
       WHERE msg.conversation_id = c.id
       ORDER BY msg.created_at DESC
       LIMIT 1
    ) u ON true
   WHERE u.sender_id <> auth.uid()
     AND (m.last_read_at IS NULL OR u.created_at > m.last_read_at);

  RETURN jsonb_build_object(
    'ambito', public.central_ambito(),
    'produtos', jsonb_build_object(
      'total',     v_prod_total,
      'pendentes', v_prod_pend,
      'site',      v_site,
      'grosso',    v_grosso
    ),
    'mensagens', jsonb_build_object('total', v_msg, 'pendentes', v_msg),
    'revendedores', jsonb_build_object(
      'total', v_rev_total, 'pendentes', v_rev_pend
    ),
    'colaboradores', jsonb_build_object(
      'total', v_colab_total, 'pendentes', v_colab_pend
    ),
    'tem_tipo_conta', v_tem_tipo,
    'tem_financeiro', v_tem_fin,
    'contado_em', now()
  );
END;
$$;

REVOKE ALL ON FUNCTION public.central_resumo() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.central_resumo() TO authenticated;

COMMENT ON FUNCTION public.central_resumo() IS
  'Contagens exactas da Central de Pedidos, já filtradas pelo RLS de quem pergunta.';

-- -----------------------------------------------------------------------------
-- 4. Índices que a central usa (só se ainda não existirem)
-- -----------------------------------------------------------------------------
CREATE INDEX IF NOT EXISTS idx_orders_status_created
  ON public.orders (status, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_revendedor_pedidos_status_created
  ON public.revendedor_pedidos (status, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_revendedor_candidaturas_status_created
  ON public.revendedor_candidaturas (status, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_reseller_applications_status_created
  ON public.reseller_applications (status, created_at DESC);
