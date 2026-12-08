-- =============================================================================
--  0045 — DIAGNÓSTICO DE VISIBILIDADE
-- =============================================================================
--  PORQUÊ
--  Uma tabela com RLS ligado e sem políticas devolve zero linhas a toda a
--  gente. Na interface isso é indistinguível de «não há dados»: a lista de
--  pedidos de revendedor apareceu a zero durante dias, com o pedido lá dentro.
--  Os dados nunca se perderam — estavam escondidos.
--
--  Esta função dá à gestão uma forma de saber, sem sair da aplicação, se há
--  alguma tabela nessa situação.
--
--  O QUE FAZ
--  Lista as tabelas com RLS ligado, quantas linhas têm de facto e quantas
--  políticas têm. `sem_politica` é a lista de alarme: tem linhas e não tem
--  política nenhuma, ou seja, ninguém a vê (só a `service_role`).
--
--  É só de leitura: não escreve, não apaga, não altera nada.
--
--  COMO APLICAR
--  SQL Editor do Supabase, colar este ficheiro. Se o RLS estiver partido,
--  correr primeiro `supabase/REPARAR_RLS.sql`.
-- =============================================================================

CREATE OR REPLACE FUNCTION public.diagnostico_rls()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_linhas   jsonb := '[]'::jsonb;
  v_alarme   jsonb := '[]'::jsonb;
  v_total    int   := 0;
  v_r        record;
  v_n        bigint;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão pode ver o diagnóstico de visibilidade.';
  END IF;

  FOR v_r IN
    SELECT c.relname AS tabela
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public'
      AND c.relkind = 'r'
      AND c.relrowsecurity
      -- Tabelas trancadas de propósito: só a `service_role` e as funções
      -- SECURITY DEFINER lhes chegam. Não são alarme, são o desenho.
      --   · referencia_contadores — contadores de numeração (RV-…, EMP-…);
      --     a gestão recebe 403 e está certo ser assim.
      AND c.relname <> 'referencia_contadores'
    ORDER BY c.relname
  LOOP
    v_total := v_total + 1;

    -- A função é SECURITY DEFINER e corre como dona das tabelas, por isso vê
    -- as linhas todas: é a contagem real, não a que o RLS deixa passar.
    EXECUTE format('SELECT count(*) FROM public.%I', v_r.tabela) INTO v_n;

    v_linhas := v_linhas || jsonb_build_array(
      jsonb_build_object(
        'tabela',   v_r.tabela,
        'linhas',   v_n,
        'politicas', (
          SELECT count(*)::int
          FROM pg_policies p
          WHERE p.schemaname = 'public' AND p.tablename = v_r.tabela
        )
      )
    );

    -- Tem dados e não tem política: está tudo escondido.
    IF v_n > 0 AND NOT EXISTS (
      SELECT 1 FROM pg_policies p
      WHERE p.schemaname = 'public' AND p.tablename = v_r.tabela
    ) THEN
      v_alarme := v_alarme || jsonb_build_array(
        jsonb_build_object('tabela', v_r.tabela, 'linhas', v_n)
      );
    END IF;
  END LOOP;

  RETURN jsonb_build_object(
    'tabelas_com_rls',  v_total,
    'tabelas',          v_linhas,
    'sem_politica',     v_alarme,
    'ocultas',          jsonb_array_length(v_alarme),
    'verificado_em',    now()
  );
END;
$$;

REVOKE ALL ON FUNCTION public.diagnostico_rls() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.diagnostico_rls() TO authenticated;

COMMENT ON FUNCTION public.diagnostico_rls() IS
  'Tabelas com RLS, linhas reais e nº de políticas. sem_politica = tem dados e ninguém as vê.';
