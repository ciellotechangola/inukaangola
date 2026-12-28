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
--     SIMULAÇÃO DE PERFIS: BLOQUEIO DE ESCRITAS REAIS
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
