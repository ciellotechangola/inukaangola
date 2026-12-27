-- =============================================================================
-- 0059 — ESTATÍSTICAS E VISITAS DO SITE (analytics interno, sem dados pessoais)
-- =============================================================================
-- O QUE ESTA MIGRAÇÃO FAZ
-- 1. Cria `public.site_visits`: uma linha por visualização efectiva de página
--    (site normal, ecrã Feliz Natal ou ecrã Feliz Ano Novo 2027). Guarda só
--    identificadores anónimos (UUID aleatórios do visitante e da sessão), o
--    caminho, a origem, o dispositivo, o navegador e a localização aproximada
--    que o alojamento (Vercel) indica por cabeçalho. NUNCA guarda IP, e-mail,
--    telefone nem qualquer dado pessoal.
-- 2. Fecha a tabela: RLS ligada e SEM políticas — `anon` e `authenticated` não
--    lêem nem escrevem nada. Só a chave de serviço (usada pelo servidor Next)
--    chega aos dados, através das funções abaixo.
-- 3. Cria as funções (SECURITY DEFINER, executáveis só por `service_role`):
--      · registar_visita_site(...)  — regista uma visita, ignorando repetições
--        da mesma sessão no mesmo caminho em menos de 5 s (recarregamentos e
--        eventos duplicados);
--      · estatisticas_visitas(inicio, fim) — devolve um JSON com todos os
--        indicadores reais do período (totais, por dia, por ecrã, por
--        dispositivo, navegador, país, localização, origem, páginas e
--        actividade recente anonimizada);
--      · visitas_site_exportar(inicio, fim, limite) — linhas para o CSV;
--      · limpar_visitas_antigas(dias) — retenção (por omissão 730 dias).
-- 4. O dia estatístico é o dia de Luanda (UTC+1, sem horário de verão):
--    `((criado_em AT TIME ZONE 'UTC') + interval '1 hour')`.
--
-- É idempotente: pode ser corrida mais de uma vez sem estragar nada.
-- =============================================================================

CREATE TABLE IF NOT EXISTS public.site_visits (
  id            bigserial PRIMARY KEY,
  criado_em     timestamptz NOT NULL DEFAULT now(),
  visitante_id  uuid        NOT NULL,
  sessao_id     uuid        NOT NULL,
  caminho       text        NOT NULL,
  ecra          text        NOT NULL DEFAULT 'site',
  referenciador text,
  origem        text        NOT NULL DEFAULT 'Direto',
  dispositivo   text        NOT NULL DEFAULT 'Computador',
  navegador     text        NOT NULL DEFAULT 'Outro',
  pais          text,
  regiao        text,
  cidade        text,
  CONSTRAINT site_visits_caminho_check CHECK (left(caminho, 1) = '/'),
  CONSTRAINT site_visits_ecra_check CHECK (ecra IN ('site', 'natal', 'ano_novo'))
);

CREATE INDEX IF NOT EXISTS site_visits_criado_em_idx
  ON public.site_visits (criado_em DESC);

-- Pesquisa do anti-duplicado: mesma sessão + mesmo caminho nos últimos segundos.
CREATE INDEX IF NOT EXISTS site_visits_dedupe_idx
  ON public.site_visits (sessao_id, caminho, criado_em DESC);

CREATE INDEX IF NOT EXISTS site_visits_visitante_idx
  ON public.site_visits (visitante_id, criado_em);

CREATE INDEX IF NOT EXISTS site_visits_ecra_idx
  ON public.site_visits (ecra, criado_em DESC);

-- -----------------------------------------------------------------------------
-- Segurança: ninguém entra por PostgREST directo. A tabela fica com RLS ligada
-- e sem políticas (nem `anon` nem `authenticated` vêem uma única linha) e os
-- privilégios de tabela são retirados. A `service_role` continua a poder ler e
-- escrever (bypass de RLS) para as funções e para o servidor Next.
-- -----------------------------------------------------------------------------
ALTER TABLE public.site_visits ENABLE ROW LEVEL SECURITY;

REVOKE ALL ON TABLE public.site_visits FROM PUBLIC, anon, authenticated;
REVOKE ALL ON SEQUENCE public.site_visits_id_seq FROM PUBLIC, anon, authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON TABLE public.site_visits TO service_role;
GRANT USAGE, SELECT ON SEQUENCE public.site_visits_id_seq TO service_role;

-- -----------------------------------------------------------------------------
-- Registar uma visita (com anti-duplicado de 5 segundos)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.registar_visita_site(
  p_visitante    uuid,
  p_sessao       uuid,
  p_caminho      text,
  p_ecra         text DEFAULT 'site',
  p_referenciador text DEFAULT NULL,
  p_origem       text DEFAULT 'Direto',
  p_dispositivo  text DEFAULT 'Computador',
  p_navegador    text DEFAULT 'Outro',
  p_pais         text DEFAULT NULL,
  p_regiao       text DEFAULT NULL,
  p_cidade       text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_ecra     text;
  v_caminho  text;
  v_repetida bigint;
BEGIN
  IF p_visitante IS NULL OR p_sessao IS NULL THEN
    RETURN jsonb_build_object('registada', false, 'motivo', 'invalido');
  END IF;

  v_caminho := btrim(coalesce(p_caminho, ''));
  IF v_caminho = '' OR left(v_caminho, 1) <> '/' THEN
    RETURN jsonb_build_object('registada', false, 'motivo', 'invalido');
  END IF;
  v_caminho := left(v_caminho, 300);

  v_ecra := lower(btrim(coalesce(p_ecra, 'site')));
  IF v_ecra NOT IN ('site', 'natal', 'ano_novo') THEN
    v_ecra := 'site';
  END IF;

  -- Recarregar a página ou um evento repetido do mesmo separador não conta
  -- duas vezes: mesma sessão, mesmo caminho, dentro de 5 segundos.
  SELECT id INTO v_repetida
    FROM public.site_visits
   WHERE sessao_id = p_sessao
     AND caminho = v_caminho
     AND criado_em > now() - interval '5 seconds'
   LIMIT 1;

  IF v_repetida IS NOT NULL THEN
    RETURN jsonb_build_object('registada', false, 'motivo', 'duplicada');
  END IF;

  INSERT INTO public.site_visits (
    visitante_id, sessao_id, caminho, ecra, referenciador, origem,
    dispositivo, navegador, pais, regiao, cidade
  ) VALUES (
    p_visitante,
    p_sessao,
    v_caminho,
    v_ecra,
    left(nullif(btrim(coalesce(p_referenciador, '')), ''), 300),
    coalesce(nullif(btrim(coalesce(p_origem, '')), ''), 'Direto'),
    coalesce(nullif(btrim(coalesce(p_dispositivo, '')), ''), 'Computador'),
    coalesce(nullif(btrim(coalesce(p_navegador, '')), ''), 'Outro'),
    nullif(btrim(coalesce(p_pais, '')), ''),
    nullif(btrim(coalesce(p_regiao, '')), ''),
    nullif(btrim(coalesce(p_cidade, '')), '')
  );

  RETURN jsonb_build_object('registada', true);
END;
$$;

-- -----------------------------------------------------------------------------
-- Indicadores do período (tudo calculado a partir das linhas reais)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.estatisticas_visitas(
  p_inicio timestamptz,
  p_fim    timestamptz
)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
WITH base AS (
  SELECT *
    FROM public.site_visits
   WHERE criado_em >= p_inicio
     AND criado_em < p_fim
),
tot AS (
  SELECT count(*)::bigint AS visualizacoes,
         count(DISTINCT visitante_id)::bigint AS visitantes,
         count(DISTINCT sessao_id)::bigint AS sessoes
    FROM base
),
primeira AS (
  SELECT visitante_id, min(criado_em) AS primeiro
    FROM public.site_visits
   GROUP BY visitante_id
),
novos AS (
  SELECT count(*)::bigint AS n
    FROM primeira
   WHERE primeiro >= p_inicio
     AND primeiro < p_fim
),
recorrentes AS (
  SELECT count(DISTINCT b.visitante_id)::bigint AS n
    FROM base b
    JOIN primeira p ON p.visitante_id = b.visitante_id
   WHERE p.primeiro < p_inicio
),
online AS (
  SELECT count(DISTINCT visitante_id)::bigint AS n
    FROM public.site_visits
   WHERE criado_em > now() - interval '5 minutes'
),
dias AS (
  SELECT generate_series(
           ((p_inicio AT TIME ZONE 'UTC') + interval '1 hour')::date,
           (((p_fim - interval '1 millisecond') AT TIME ZONE 'UTC') + interval '1 hour')::date,
           interval '1 day'
         )::date AS dia
),
base_dia AS (
  SELECT ((criado_em AT TIME ZONE 'UTC') + interval '1 hour')::date AS dia,
         count(*)::bigint AS visualizacoes,
         count(DISTINCT visitante_id)::bigint AS visitantes,
         count(DISTINCT sessao_id)::bigint AS sessoes
    FROM base
   GROUP BY 1
),
por_dia AS (
  SELECT coalesce(
           jsonb_agg(
             jsonb_build_object(
               'dia', to_char(d.dia, 'YYYY-MM-DD'),
               'visualizacoes', coalesce(b.visualizacoes, 0),
               'visitantes', coalesce(b.visitantes, 0),
               'sessoes', coalesce(b.sessoes, 0)
             )
             ORDER BY d.dia
           ), '[]'::jsonb
         ) AS itens
    FROM dias d
    LEFT JOIN base_dia b ON b.dia = d.dia
),
por_ecra AS (
  SELECT coalesce(
           jsonb_agg(
             jsonb_build_object(
               'chave', t.ecra,
               'visualizacoes', t.visualizacoes,
               'visitantes', t.visitantes,
               'sessoes', t.sessoes
             )
             ORDER BY t.visualizacoes DESC
           ), '[]'::jsonb
         ) AS itens
    FROM (
      SELECT ecra,
             count(*)::bigint AS visualizacoes,
             count(DISTINCT visitante_id)::bigint AS visitantes,
             count(DISTINCT sessao_id)::bigint AS sessoes
        FROM base
       GROUP BY ecra
    ) t
),
por_dispositivo AS (
  SELECT coalesce(
           jsonb_agg(
             jsonb_build_object('chave', t.chave, 'visualizacoes', t.visualizacoes, 'visitantes', t.visitantes)
             ORDER BY t.visualizacoes DESC
           ), '[]'::jsonb
         ) AS itens
    FROM (
      SELECT dispositivo AS chave,
             count(*)::bigint AS visualizacoes,
             count(DISTINCT visitante_id)::bigint AS visitantes
        FROM base
       GROUP BY dispositivo
    ) t
),
por_navegador AS (
  SELECT coalesce(
           jsonb_agg(
             jsonb_build_object('chave', t.chave, 'visualizacoes', t.visualizacoes, 'visitantes', t.visitantes)
             ORDER BY t.visualizacoes DESC
           ), '[]'::jsonb
         ) AS itens
    FROM (
      SELECT navegador AS chave,
             count(*)::bigint AS visualizacoes,
             count(DISTINCT visitante_id)::bigint AS visitantes
        FROM base
       GROUP BY navegador
    ) t
),
por_pais AS (
  SELECT coalesce(
           jsonb_agg(
             jsonb_build_object('chave', t.chave, 'visualizacoes', t.visualizacoes, 'visitantes', t.visitantes)
             ORDER BY t.visualizacoes DESC
           ), '[]'::jsonb
         ) AS itens
    FROM (
      SELECT coalesce(nullif(pais, ''), 'Desconhecido') AS chave,
             count(*)::bigint AS visualizacoes,
             count(DISTINCT visitante_id)::bigint AS visitantes
        FROM base
       GROUP BY 1
    ) t
),
por_localizacao AS (
  SELECT coalesce(
           jsonb_agg(
             jsonb_build_object('chave', t.chave, 'visualizacoes', t.visualizacoes, 'visitantes', t.visitantes)
             ORDER BY t.visualizacoes DESC
           ), '[]'::jsonb
         ) AS itens
    FROM (
      SELECT coalesce(
               nullif(concat_ws(', ', nullif(cidade, ''), nullif(regiao, ''), nullif(pais, '')), ''),
               'Desconhecido'
             ) AS chave,
             count(*)::bigint AS visualizacoes,
             count(DISTINCT visitante_id)::bigint AS visitantes
        FROM base
       GROUP BY 1
    ) t
),
por_origem AS (
  SELECT coalesce(
           jsonb_agg(
             jsonb_build_object('chave', t.chave, 'visualizacoes', t.visualizacoes, 'visitantes', t.visitantes)
             ORDER BY t.visualizacoes DESC
           ), '[]'::jsonb
         ) AS itens
    FROM (
      SELECT origem AS chave,
             count(*)::bigint AS visualizacoes,
             count(DISTINCT visitante_id)::bigint AS visitantes
        FROM base
       GROUP BY origem
    ) t
),
por_pagina AS (
  SELECT coalesce(
           jsonb_agg(
             jsonb_build_object(
               'caminho', t.caminho,
               'ecra', t.ecra,
               'visualizacoes', t.visualizacoes,
               'visitantes', t.visitantes,
               'percentagem', t.percentagem
             )
             ORDER BY t.visualizacoes DESC
           ), '[]'::jsonb
         ) AS itens
    FROM (
      SELECT caminho,
             ecra,
             count(*)::bigint AS visualizacoes,
             count(DISTINCT visitante_id)::bigint AS visitantes,
             round(100.0 * count(*) / nullif((SELECT count(*) FROM base), 0), 1) AS percentagem
        FROM base
       GROUP BY caminho, ecra
       ORDER BY visualizacoes DESC
       LIMIT 25
    ) t
),
recentes AS (
  SELECT coalesce(
           jsonb_agg(
             jsonb_build_object(
               'quando', to_char((r.criado_em AT TIME ZONE 'UTC') + interval '1 hour', 'YYYY-MM-DD"T"HH24:MI:SS'),
               'visitante', left(r.visitante_id::text, 8),
               'caminho', r.caminho,
               'ecra', r.ecra,
               'dispositivo', r.dispositivo,
               'navegador', r.navegador,
               'origem', r.origem,
               'local', coalesce(
                 nullif(concat_ws(', ', nullif(r.cidade, ''), nullif(r.regiao, ''), nullif(r.pais, '')), ''),
                 '—'
               )
             )
             ORDER BY r.criado_em DESC
           ), '[]'::jsonb
         ) AS itens
    FROM (
      SELECT *
        FROM base
       ORDER BY criado_em DESC
       LIMIT 30
    ) r
)
SELECT jsonb_build_object(
  'gerado_em', to_char((now() AT TIME ZONE 'UTC') + interval '1 hour', 'YYYY-MM-DD"T"HH24:MI:SS'),
  'inicio', p_inicio,
  'fim', p_fim,
  'totais', jsonb_build_object(
    'visualizacoes', (SELECT visualizacoes FROM tot),
    'visitantes', (SELECT visitantes FROM tot),
    'sessoes', (SELECT sessoes FROM tot),
    'online', (SELECT n FROM online),
    'novos', (SELECT n FROM novos),
    'recorrentes', (SELECT n FROM recorrentes)
  ),
  'por_dia', (SELECT itens FROM por_dia),
  'por_ecra', (SELECT itens FROM por_ecra),
  'por_dispositivo', (SELECT itens FROM por_dispositivo),
  'por_navegador', (SELECT itens FROM por_navegador),
  'por_pais', (SELECT itens FROM por_pais),
  'por_localizacao', (SELECT itens FROM por_localizacao),
  'por_origem', (SELECT itens FROM por_origem),
  'por_pagina', (SELECT itens FROM por_pagina),
  'recentes', (SELECT itens FROM recentes)
);
$$;

-- -----------------------------------------------------------------------------
-- Exportação CSV: linhas individuais anonimizadas (visitante/sessão truncados)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.visitas_site_exportar(
  p_inicio  timestamptz,
  p_fim     timestamptz,
  p_limite  integer DEFAULT 5000
)
RETURNS TABLE (
  criado_em     timestamptz,
  ecra          text,
  caminho       text,
  dispositivo   text,
  navegador     text,
  origem        text,
  referenciador text,
  pais          text,
  regiao        text,
  cidade        text,
  visitante     text,
  sessao        text
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT v.criado_em,
         v.ecra,
         v.caminho,
         v.dispositivo,
         v.navegador,
         v.origem,
         v.referenciador,
         v.pais,
         v.regiao,
         v.cidade,
         left(v.visitante_id::text, 8) AS visitante,
         left(v.sessao_id::text, 8) AS sessao
    FROM public.site_visits v
   WHERE v.criado_em >= p_inicio
     AND v.criado_em < p_fim
   ORDER BY v.criado_em DESC
   LIMIT greatest(1, least(coalesce(p_limite, 5000), 20000));
$$;

-- -----------------------------------------------------------------------------
-- Retenção: apaga visitas com mais de N dias (mínimo 30, por omissão 730)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.limpar_visitas_antigas(
  p_dias integer DEFAULT 730
)
RETURNS bigint
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public
AS $$
DECLARE
  v_dias     integer;
  v_apagadas bigint;
BEGIN
  v_dias := coalesce(p_dias, 730);
  IF v_dias < 30 THEN
    v_dias := 30;
  END IF;

  DELETE FROM public.site_visits
   WHERE criado_em < now() - make_interval(days => v_dias);

  GET DIAGNOSTICS v_apagadas = ROW_COUNT;
  RETURN v_apagadas;
END;
$$;

-- -----------------------------------------------------------------------------
-- Permissões: só o servidor (chave de serviço) executa estas funções.
-- -----------------------------------------------------------------------------
REVOKE ALL ON FUNCTION public.registar_visita_site(uuid, uuid, text, text, text, text, text, text, text, text, text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.estatisticas_visitas(timestamptz, timestamptz) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.visitas_site_exportar(timestamptz, timestamptz, integer) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.limpar_visitas_antigas(integer) FROM PUBLIC, anon, authenticated;

GRANT EXECUTE ON FUNCTION public.registar_visita_site(uuid, uuid, text, text, text, text, text, text, text, text, text) TO service_role;
GRANT EXECUTE ON FUNCTION public.estatisticas_visitas(timestamptz, timestamptz) TO service_role;
GRANT EXECUTE ON FUNCTION public.visitas_site_exportar(timestamptz, timestamptz, integer) TO service_role;
GRANT EXECUTE ON FUNCTION public.limpar_visitas_antigas(integer) TO service_role;

-- Diagnóstico rápido: depois de aplicar, o painel em /gerente/estatisticas
-- começa a contar visitas reais. As visitas anteriores a esta migração não
-- existem (não se inventam números).
NOTIFY pgrst, 'reload schema';
