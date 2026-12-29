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
