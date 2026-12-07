-- =============================================================================
-- 0038 — ÁREA DO COLABORADOR: O DINHEIRO À FRENTE, ELEGIBILIDADE AUTOMÁTICA
--        E PRÉMIOS DA MARCA
-- =============================================================================
--  O QUE FALTAVA
--    1. `levantamento_resumo()` só desbloqueava o levantamento com vendas
--       **pagas**. Quem já tinha vendido 8 produtos e tinha 2 clientes a dever
--       ficava preso nas mesmas 5 — e ainda via as comissões dessas 2 vendas
--       como se fossem dinheiro levantável.
--    2. Não havia onde a marca reconhecer alguém. Um prémio mensal vivia numa
--       conversa de WhatsApp, sem histórico, sem estado e sem prova.
--    3. O colaborador via valores soltos («comissão acumulada», «comissão
--       paga») sem uma hierarquia que respondesse à pergunta que ele faz
--       primeiro: **quanto é que eu já ganhei e quanto é que posso levantar?**
--
--  O QUE PASSA A ACONTECER
--    1. `levantamento_resumo()` distingue cinco valores, encadeados:
--         total_ganho          todas as comissões geradas (confirmadas + por
--                              confirmar) — o que a pessoa conquistou;
--         saldo_contabilistico comissões confirmadas ainda na conta
--                              (ganho − pago) — o que está escriturado;
--         disponivel           o que se pode levantar
--                              (contabilístico − reservado);
--         comissoes_pendentes  o que ainda depende do cliente pagar;
--         total_pago           o que já saiu para a mão ou para uma despesa.
--       A elegibilidade passa a contar **vendas válidas** (concluídas e não
--       anuladas), não apenas as pagas: quem já ultrapassou as 5 não recomeça.
--       As vendas por liquidar continuam a **não** entrar no disponível — o que
--       evita bloquear dinheiro confirmado por causa de uma venda pendente.
--       `solicitar_levantamento()` passa a dizer «faltam X vendas válidas» em
--       vez de «vendas confirmadas e pagas», que já não era a regra.
--    2. `colaborador_premios` guarda os prémios mensais: nome, valor ou
--       benefício, mês de referência, motivo, mensagem do gestor, autor, estado
--       (atribuído → disponível → entregue → pago) e quando o colaborador o viu.
--    3. RPCs: `meus_premios`, `premios_gestao`, `atribuir_premio`,
--       `mudar_estado_premio`, `eliminar_premio`, `marcar_premios_vistos`.
--       Só a gestão escreve; o colaborador só lê o que é dele.
--
--  O QUE NÃO MUDA
--    · Nenhum valor é recalculado nem apagado. `comissoes_ganhas`,
--      `comissoes_pendentes`, `total_pago`, `reservado`, `disponivel` e
--      `pago_em_despesas` continuam a ser devolvidos com o mesmo nome e o mesmo
--      significado — a área de levantamentos e a gestão continuam a ler o que
--      já liam.
--    · A fórmula do disponível é a mesma de sempre: ganho − pago − reservado.
--    · A comissão continua a ser calculada por `fill_commission()`.
--
--  Idempotente. Pode correr mais do que uma vez.
-- =============================================================================


-- -----------------------------------------------------------------------------
-- 1. O RESUMO DO LEVANTAMENTO, COM OS CINCO VALORES
-- -----------------------------------------------------------------------------
--  A leitura, de cima para baixo (cada linha só desce por dinheiro que ainda
--  não é líquido):
--
--    total_ganho            = confirmadas + por confirmar
--    saldo_contabilistico   = confirmadas − já pago
--    disponivel             = saldo_contabilistico − reservado
--
--  Assim a hierarquia nunca se contradiz: o total é sempre maior ou igual ao
--  contabilístico, e o contabilístico maior ou igual ao disponível.
CREATE OR REPLACE FUNCTION public.levantamento_resumo(p_seller uuid DEFAULT auth.uid())
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_minimo      int := 5;
  -- Vendas = unidades de produto. Uma operação com dois produtos são duas.
  v_validas     int := 0;   -- concluídas e não anuladas (pagas ou não)
  v_pagas       int := 0;   -- concluídas, não anuladas e pagas
  v_operacoes   int := 0;   -- registos de venda válidos
  v_pendentes   int := 0;   -- validas − pagas
  v_valor_pend  numeric(12,2) := 0;  -- valor de venda por receber
  v_ganho       numeric(12,2) := 0;  -- comissões confirmadas
  v_por_pagar   numeric(12,2) := 0;  -- comissões de vendas por confirmar
  v_pago        numeric(12,2) := 0;
  v_despesas    numeric(12,2) := 0;
  v_reservado   numeric(12,2) := 0;
  v_total       numeric(12,2) := 0;
  v_contab      numeric(12,2) := 0;
  v_disponivel  numeric(12,2) := 0;
  v_situacao    text;
  v_cfg         jsonb;
BEGIN
  IF p_seller IS DISTINCT FROM auth.uid() AND NOT public.is_manager() THEN
    RAISE EXCEPTION 'Sem permissão para ver o saldo de outra pessoa' USING ERRCODE = '42501';
  END IF;

  SELECT value INTO v_cfg FROM public.platform_settings WHERE key = 'levantamento';
  IF v_cfg IS NOT NULL AND jsonb_typeof(v_cfg->'vendas_minimas') = 'number' THEN
    v_minimo := GREATEST((v_cfg->>'vendas_minimas')::int, 0);
  END IF;

  -- 1.1 VENDAS VÁLIDAS — o que conta para desbloquear.
  -- Anulada não é venda: sai da conta. Por liquidar é venda: conta para o
  -- desbloqueio, mas o dinheiro dela não entra no disponível (ver 1.3).
  SELECT COALESCE(SUM(GREATEST(COALESCE(it.unidades, 0), 1)), 0)::int
    INTO v_validas
  FROM public.sales s
  LEFT JOIN LATERAL (
    SELECT SUM(si.quantity)::int AS unidades
    FROM public.sale_items si
    WHERE si.sale_id = s.id
  ) it ON TRUE
  WHERE s.seller_id = p_seller
    AND s.status = 'completed';

  SELECT COALESCE(SUM(GREATEST(COALESCE(it.unidades, 0), 1)), 0)::int
    INTO v_pagas
  FROM public.sales s
  LEFT JOIN LATERAL (
    SELECT SUM(si.quantity)::int AS unidades
    FROM public.sale_items si
    WHERE si.sale_id = s.id
  ) it ON TRUE
  WHERE s.seller_id = p_seller
    AND s.status = 'completed'
    AND s.payment_status = 'paid';

  SELECT COUNT(*)::int INTO v_operacoes
  FROM public.sales s
  WHERE s.seller_id = p_seller
    AND s.status = 'completed';

  v_pendentes := GREATEST(v_validas - v_pagas, 0);

  -- Valor de venda que ainda está na mão do cliente. Não é comissão: serve só
  -- para explicar porque é que o disponível é menor do que a pessoa esperava.
  SELECT COALESCE(SUM(s.total_amount), 0)::numeric(12,2)
    INTO v_valor_pend
  FROM public.sales s
  WHERE s.seller_id = p_seller
    AND s.status = 'completed'
    AND s.payment_status <> 'paid';

  -- 1.2 COMISSÕES — confirmadas e por confirmar, como sempre.
  SELECT COALESCE(SUM(c.amount), 0)::numeric(12,2) INTO v_ganho
  FROM public.sale_commissions c
  JOIN public.sales s ON s.id = c.sale_id
  WHERE c.seller_id = p_seller
    AND c.status <> 'cancelled'
    AND s.status = 'completed'
    AND s.payment_status = 'paid';

  SELECT COALESCE(SUM(c.amount), 0)::numeric(12,2) INTO v_por_pagar
  FROM public.sale_commissions c
  JOIN public.sales s ON s.id = c.sale_id
  WHERE c.seller_id = p_seller
    AND c.status <> 'cancelled'
    AND NOT (s.status = 'completed' AND s.payment_status = 'paid');

  SELECT COALESCE(SUM(p.amount), 0)::numeric(12,2) INTO v_pago
  FROM public.commission_payouts p
  WHERE p.seller_id = p_seller;

  SELECT COALESCE(SUM(p.amount), 0)::numeric(12,2) INTO v_despesas
  FROM public.commission_payouts p
  WHERE p.seller_id = p_seller
    AND p.method = 'despesa_empresa';

  SELECT COALESCE(SUM(l.valor), 0)::numeric(12,2) INTO v_reservado
  FROM public.levantamentos l
  WHERE l.seller_id = p_seller
    AND l.estado IN ('pendente', 'aprovado', 'em_processamento');

  -- 1.3 OS TRÊS NÍVEIS. A conta é a mesma de sempre; o que muda é passar a
  -- haver nome para o que fica pelo caminho.
  v_total      := v_ganho + v_por_pagar;
  v_contab     := GREATEST(v_ganho - v_pago, 0);
  v_disponivel := GREATEST(v_contab - v_reservado, 0);

  -- 1.4 A SITUAÇÃO, em quatro frases que a interface sabe mostrar.
  -- `faltam_vendas`      ainda não chegou às 5 vendas válidas;
  -- `pagamentos_pendentes` já chegou, mas o que está confirmado está reservado
  --                      e o resto depende de clientes que ainda não pagaram;
  -- `sem_saldo`          elegível, sem nada para levantar;
  -- `elegivel`           pode pedir.
  IF v_validas < v_minimo THEN
    v_situacao := 'faltam_vendas';
  ELSIF v_disponivel <= 0 THEN
    v_situacao := CASE WHEN v_por_pagar > 0 THEN 'pagamentos_pendentes' ELSE 'sem_saldo' END;
  ELSE
    v_situacao := 'elegivel';
  END IF;

  RETURN jsonb_build_object(
    'seller_id',           p_seller,
    -- Vendas
    'vendas_validas',      v_validas,
    'vendas_pagas',        v_pagas,
    'vendas_pendentes',    v_pendentes,
    'vendas_registadas',   v_operacoes,
    'vendas_minimas',      v_minimo,
    'vendas_faltam',       GREATEST(v_minimo - v_validas, 0),
    'valor_pendente',      v_valor_pend,
    -- Elegibilidade
    'habilitado',          v_validas >= v_minimo,
    'pode_levantar',       (v_validas >= v_minimo AND v_disponivel > 0),
    'situacao',            v_situacao,
    'tem_pendentes',       (v_por_pagar > 0),
    -- Dinheiro
    'total_ganho',         v_total,
    'saldo_contabilistico', v_contab,
    'comissoes_ganhas',    v_ganho,
    'comissoes_pendentes', v_por_pagar,
    'total_pago',          v_pago,
    'pago_em_despesas',    v_despesas,
    'reservado',           v_reservado,
    'disponivel',          v_disponivel,
    'taxa',                public.taxa_comissao_efetiva(p_seller)
  );
END;
$$;

COMMENT ON FUNCTION public.levantamento_resumo(uuid) IS
  'Cinco valores encadeados (total → contabilístico → disponível) e a situação de elegibilidade. Conta vendas válidas, não só as pagas.';


-- -----------------------------------------------------------------------------
-- 1b. PEDIR O LEVANTAMENTO — A MENSAGEM CERTA
-- -----------------------------------------------------------------------------
--  O corpo é o da 0021 (destino «receber» ou «empresa», despesa, reserva de um
--  pedido de cada vez). Só muda a frase do desbloqueio: já não são «vendas
--  confirmadas e pagas», são «vendas válidas». Sem isto, quem tem 7 vendas e 2
--  clientes em falta ouvia «faltam 0 vendas confirmadas e pagas» — uma frase
--  que não explica nada e parece um erro do sistema.
CREATE OR REPLACE FUNCTION public.solicitar_levantamento(
  p_valor      numeric,
  p_metodo     text,
  p_dados      jsonb DEFAULT NULL,
  p_notas      text  DEFAULT NULL,
  p_destino    text  DEFAULT 'receber',
  p_despesa_id uuid  DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_uid        uuid := auth.uid();
  v_destino    text := COALESCE(NULLIF(btrim(COALESCE(p_destino, '')), ''), 'receber');
  v_metodo     text := p_metodo;
  v_resumo     jsonb;
  v_disponivel numeric;
  v_dados      jsonb;
  v_prov       uuid;
  v_id         uuid;
  v_ref        text;
  v_abertos    int;
  v_des        public.despesas;
  v_restante   numeric(12,2);
  v_nota       text := NULLIF(btrim(COALESCE(p_notas, '')), '');
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'É necessário iniciar sessão' USING ERRCODE = '28000';
  END IF;

  -- Um pedido de cada vez por colaborador: dois cliques ao mesmo tempo não
  -- podem reservar o mesmo saldo duas vezes.
  PERFORM pg_advisory_xact_lock(hashtext('levantamento:' || v_uid::text));

  IF NOT public.is_seller() THEN
    RAISE EXCEPTION 'Apenas colaboradores com comissões podem levantar' USING ERRCODE = '42501';
  END IF;

  IF v_destino NOT IN ('receber', 'empresa') THEN
    RAISE EXCEPTION 'Destino inválido: use receber ou empresa' USING ERRCODE = '22023';
  END IF;

  IF p_valor IS NULL OR p_valor <= 0 THEN
    RAISE EXCEPTION 'Indique um valor válido';
  END IF;

  -- ---------------------------------------------------------------- destino
  IF v_destino = 'empresa' THEN
    -- O dinheiro não vai para o colaborador: não há dados de recebimento.
    v_metodo := 'empresa';
    v_dados  := '{}'::jsonb;

    IF p_despesa_id IS NOT NULL THEN
      SELECT * INTO v_des FROM public.despesas d WHERE d.id = p_despesa_id;
      IF NOT FOUND THEN
        RAISE EXCEPTION 'Essa despesa não existe' USING ERRCODE = '22023';
      END IF;
      IF v_des.estado <> 'pendente' THEN
        RAISE EXCEPTION 'Essa despesa já não está por pagar' USING ERRCODE = '23514';
      END IF;
      IF NOT public.can_see_province(v_des.provincia_id) THEN
        RAISE EXCEPTION 'Essa despesa não é da sua província' USING ERRCODE = '42501';
      END IF;

      v_restante := GREATEST(v_des.valor - public.despesa_coberto(p_despesa_id), 0);
      IF p_valor > v_restante THEN
        RAISE EXCEPTION 'Faltam só % Kz nesta despesa', round(v_restante)
          USING ERRCODE = '42501';
      END IF;
    ELSIF v_nota IS NULL THEN
      -- Sem despesa escolhida, a nota é o único registo do destino do dinheiro.
      RAISE EXCEPTION 'Indique em que foi aplicado o dinheiro ou escolha uma despesa'
        USING ERRCODE = '22023';
    END IF;
  ELSE
    IF p_metodo NOT IN ('xpress', 'transferencia') THEN
      RAISE EXCEPTION 'Escolha o método de recebimento';
    END IF;
    IF p_despesa_id IS NOT NULL THEN
      RAISE EXCEPTION 'Uma despesa só se paga com destino «empresa»' USING ERRCODE = '22023';
    END IF;
  END IF;

  v_resumo := public.levantamento_resumo(v_uid);

  IF NOT (v_resumo->>'habilitado')::boolean THEN
    RAISE EXCEPTION 'Faltam % vendas válidas para poder levantar',
      (v_resumo->>'vendas_faltam')::int USING ERRCODE = '42501';
  END IF;

  -- ------------------------------------------------ dados de recebimento
  -- Só fazem falta quando o dinheiro vai para o colaborador.
  IF v_destino = 'receber' THEN
    v_dados := NULLIF(p_dados, 'null'::jsonb);
    IF v_dados IS NULL OR jsonb_typeof(v_dados) <> 'object' OR v_dados = '{}'::jsonb THEN
      SELECT CASE WHEN v_metodo = 'xpress' THEN sp.xpress_dados ELSE sp.banco_dados END
        INTO v_dados
      FROM public.seller_profiles sp WHERE sp.id = v_uid;
    END IF;

    IF v_dados IS NULL OR jsonb_typeof(v_dados) <> 'object' OR v_dados = '{}'::jsonb THEN
      RAISE EXCEPTION 'Indique os dados de recebimento';
    END IF;

    -- Validação mínima do destino, para não mandar dinheiro para o vazio.
    IF v_metodo = 'xpress' THEN
      IF COALESCE(btrim(v_dados->>'conta'), '') = ''
         AND COALESCE(btrim(v_dados->>'telefone'), '') = '' THEN
        RAISE EXCEPTION 'Indique a conta ou o telefone XPRESS';
      END IF;
    ELSE
      IF COALESCE(btrim(v_dados->>'titular'), '') = ''
         OR COALESCE(btrim(v_dados->>'banco'), '') = ''
         OR COALESCE(btrim(v_dados->>'conta'), '') = '' THEN
        RAISE EXCEPTION 'Indique o titular, o banco e o número de conta';
      END IF;
    END IF;
  END IF;

  v_disponivel := (v_resumo->>'disponivel')::numeric;

  IF p_valor > v_disponivel THEN
    RAISE EXCEPTION 'O valor pedido (%,00 Kz) é superior ao disponível (% Kz)',
      round(p_valor), round(v_disponivel) USING ERRCODE = '42501';
  END IF;

  SELECT COUNT(*)::int INTO v_abertos
  FROM public.levantamentos l
  WHERE l.seller_id = v_uid AND l.estado IN ('pendente', 'aprovado', 'em_processamento');

  IF v_abertos > 0 THEN
    RAISE EXCEPTION 'Já tem um levantamento em curso. Aguarde a decisão da gestão.';
  END IF;

  SELECT p.provincia_id INTO v_prov FROM public.profiles p WHERE p.id = v_uid;

  v_ref := 'LEV-' || to_char(now(), 'YYYY') || '-' || lpad(nextval('public.levantamento_seq')::text, 5, '0');

  INSERT INTO public.levantamentos (
    referencia, seller_id, provincia_id, valor, metodo, dados, notas, despesa_id
  )
  VALUES (
    v_ref, v_uid, v_prov, round(p_valor, 2), v_metodo, v_dados, v_nota, p_despesa_id
  )
  RETURNING id INTO v_id;

  -- Guarda os dados para a próxima vez (o colaborador não os escreve duas vezes).
  IF v_destino = 'receber' THEN
    IF v_metodo = 'xpress' THEN
      UPDATE public.seller_profiles SET xpress_dados = v_dados, updated_at = now() WHERE id = v_uid;
    ELSE
      UPDATE public.seller_profiles SET banco_dados = v_dados, updated_at = now() WHERE id = v_uid;
    END IF;
  END IF;

  INSERT INTO public.audit_logs (user_id, action, entity, entity_id, new_data)
  VALUES (v_uid, 'levantamento_pedido', 'levantamentos', v_id,
          jsonb_build_object('valor', round(p_valor, 2), 'metodo', v_metodo,
                             'destino', v_destino, 'despesa_id', p_despesa_id,
                             'referencia', v_ref));

  RETURN jsonb_build_object(
    'id', v_id,
    'referencia', v_ref,
    'valor', round(p_valor, 2),
    'metodo', v_metodo,
    'destino', v_destino,
    'despesa_id', p_despesa_id,
    'estado', 'pendente',
    'resumo', public.levantamento_resumo(v_uid)
  );
END;
$$;


-- -----------------------------------------------------------------------------
-- 2. OS PRÉMIOS
-- -----------------------------------------------------------------------------
-- Um prémio é um reconhecimento da marca, não uma linha de comissão. Por isso
-- vive em tabela própria: não entra no saldo, não mexe no disponível e não
-- aparece no histórico de levantamentos. É uma conquista, e é assim que a
-- interface o apresenta.
CREATE TABLE IF NOT EXISTS public.colaborador_premios (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  referencia     text UNIQUE,
  seller_id      uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  -- Guardada no momento da atribuição: o colaborador muda de província e o
  -- prémio não pode mudar de dono nem sair do âmbito de quem o atribuiu.
  provincia_id   uuid REFERENCES public.provincias(id) ON DELETE SET NULL,
  nome           text NOT NULL,
  -- Primeiro dia do mês de referência. Uma data completa dava a ilusão de que
  -- o prémio é de um dia específico.
  mes            date NOT NULL,
  valor          numeric(12,2) NOT NULL DEFAULT 0,
  beneficio      text,
  motivo         text NOT NULL,
  mensagem       text,
  estado         text NOT NULL DEFAULT 'atribuido',
  atribuido_por  uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  atribuido_em   timestamptz NOT NULL DEFAULT now(),
  disponivel_em  timestamptz,
  entregue_em    timestamptz,
  pago_em        timestamptz,
  -- Quando o colaborador abriu a aba e viu o prémio. Serve para o selo «novo».
  visto_em       timestamptz,
  created_at     timestamptz NOT NULL DEFAULT now(),
  updated_at     timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT premio_estado_valido
    CHECK (estado IN ('atribuido', 'disponivel', 'entregue', 'pago')),
  CONSTRAINT premio_nome_preenchido   CHECK (btrim(nome) <> ''),
  CONSTRAINT premio_motivo_preenchido CHECK (btrim(motivo) <> ''),
  CONSTRAINT premio_valor_nao_negativo CHECK (valor >= 0),
  -- Ou há dinheiro, ou há um benefício descrito. Um prémio vazio não é prémio.
  CONSTRAINT premio_tem_conteudo CHECK (valor > 0 OR btrim(COALESCE(beneficio, '')) <> ''),
  -- O mês de referência é sempre o primeiro dia do mês.
  CONSTRAINT premio_mes_normalizado CHECK (EXTRACT(DAY FROM mes) = 1)
);

-- Referências `PRM-2026-00001`, como as despesas (`DES-`).
CREATE SEQUENCE IF NOT EXISTS public.premio_seq START 1;

CREATE INDEX IF NOT EXISTS idx_premios_seller
  ON public.colaborador_premios (seller_id, mes DESC, atribuido_em DESC);
CREATE INDEX IF NOT EXISTS idx_premios_prov_estado
  ON public.colaborador_premios (provincia_id, estado);

-- Um prémio com o mesmo nome duas vezes no mesmo mês para a mesma pessoa é
-- engano de quem lançou, não dois prémios.
CREATE UNIQUE INDEX IF NOT EXISTS uq_premios_seller_mes_nome
  ON public.colaborador_premios (seller_id, mes, lower(btrim(nome)));

COMMENT ON TABLE public.colaborador_premios IS
  'Prémios e bónus mensais atribuídos pela marca. Não entram no saldo de comissões.';
COMMENT ON COLUMN public.colaborador_premios.mes IS
  'Mês de referência do prémio (sempre o dia 1).';
COMMENT ON COLUMN public.colaborador_premios.visto_em IS
  'Quando o colaborador abriu a aba de prémios e viu este. NULL = ainda novo.';

-- -----------------------------------------------------------------------------
-- 3. QUEM VÊ O QUÊ
-- -----------------------------------------------------------------------------
ALTER TABLE public.colaborador_premios ENABLE ROW LEVEL SECURITY;

-- O colaborador vê os seus; a gestão vê os da província que gere.
DROP POLICY IF EXISTS premios_read ON public.colaborador_premios;
CREATE POLICY premios_read ON public.colaborador_premios
  FOR SELECT TO authenticated
  USING (
    seller_id = auth.uid()
    OR (public.is_manager() AND public.can_see_province(provincia_id))
  );

-- Sem políticas de INSERT/UPDATE/DELETE: só as RPCs (SECURITY DEFINER)
-- escrevem. Um prémio que o próprio pode editar não é um reconhecimento.


-- -----------------------------------------------------------------------------
-- 4. O COLABORADOR: LER OS SEUS PRÉMIOS
-- -----------------------------------------------------------------------------
-- Devolve tudo o que o cartão precisa — incluindo quem atribuiu e o mês já
-- formatado — para a interface não ter de fazer joins nem adivinhar fusos.
CREATE OR REPLACE FUNCTION public.meus_premios()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_uid   uuid := auth.uid();
  v_lista jsonb;
  v_novos int := 0;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Sem sessão' USING ERRCODE = '42501';
  END IF;

  SELECT COALESCE(jsonb_agg(t ORDER BY t.mes DESC, t.atribuido_em DESC), '[]'::jsonb)
    INTO v_lista
  FROM (
    SELECT p.id,
           p.referencia,
           p.nome,
           p.mes,
           to_char(p.mes, 'YYYY-MM')      AS mes_chave,
           to_char(p.mes, 'TMMonth YYYY') AS mes_nome,
           p.valor,
           p.beneficio,
           p.motivo,
           p.mensagem,
           p.estado,
           p.atribuido_em,
           p.disponivel_em,
           p.entregue_em,
           p.pago_em,
           p.visto_em,
           COALESCE(g.full_name, 'INUKA Angola') AS atribuido_por,
           COALESCE(sf.job_title, 'Gestão INUKA Angola') AS atribuido_por_funcao
    FROM public.colaborador_premios p
    LEFT JOIN public.profiles g ON g.id = p.atribuido_por
    LEFT JOIN public.seller_profiles sf ON sf.id = p.atribuido_por
    WHERE p.seller_id = v_uid
  ) t;

  SELECT COUNT(*)::int INTO v_novos
  FROM public.colaborador_premios p
  WHERE p.seller_id = v_uid AND p.visto_em IS NULL;

  RETURN jsonb_build_object(
    'premios', v_lista,
    'nao_vistos', v_novos,
    'total', (SELECT COALESCE(SUM(p.valor), 0) FROM public.colaborador_premios p WHERE p.seller_id = v_uid),
    'quantidade', (SELECT COUNT(*) FROM public.colaborador_premios p WHERE p.seller_id = v_uid)
  );
END;
$$;

-- Abrir a aba marca os prémios como vistos. Chamado pelo browser depois de a
-- lista estar no ecrã — marcar no servidor zerava o selo mesmo que a pessoa
-- saísse antes de ver o primeiro cartão.
CREATE OR REPLACE FUNCTION public.marcar_premios_vistos()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_n int := 0;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Sem sessão' USING ERRCODE = '42501';
  END IF;

  WITH mudados AS (
    UPDATE public.colaborador_premios
    SET visto_em = now()
    WHERE seller_id = auth.uid() AND visto_em IS NULL
    RETURNING 1
  )
  SELECT COUNT(*)::int INTO v_n FROM mudados;

  RETURN v_n;
END;
$$;


-- -----------------------------------------------------------------------------
-- 5. A GESTÃO: ATRIBUIR E ACOMPANHAR
-- -----------------------------------------------------------------------------
-- A lista da gestão: todos os prémios do âmbito, com o nome de quem recebeu e
-- de quem atribuiu. Filtros opcionais por colaborador, estado e mês.
CREATE OR REPLACE FUNCTION public.premios_gestao(
  p_seller uuid DEFAULT NULL,
  p_estado text DEFAULT NULL,
  p_mes    date DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_estado text := CASE WHEN p_estado IN ('atribuido', 'disponivel', 'entregue', 'pago')
                        THEN p_estado ELSE NULL END;
  v_mes    date := CASE WHEN p_mes IS NOT NULL THEN date_trunc('month', p_mes)::date END;
  v_linhas jsonb;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão vê os prémios da equipa' USING ERRCODE = '42501';
  END IF;

  SELECT COALESCE(jsonb_agg(t ORDER BY t.mes DESC, t.atribuido_em DESC), '[]'::jsonb)
    INTO v_linhas
  FROM (
    SELECT p.id,
           p.referencia,
           p.seller_id,
           s.full_name  AS seller_nome,
           s.phone      AS seller_telefone,
           sf.code      AS seller_referencia,
           pr.nome      AS provincia_nome,
           p.nome,
           p.mes,
           to_char(p.mes, 'YYYY-MM') AS mes_chave,
           p.valor,
           p.beneficio,
           p.motivo,
           p.mensagem,
           p.estado,
           p.atribuido_em,
           p.entregue_em,
           p.pago_em,
           p.visto_em,
           COALESCE(g.full_name, 'INUKA Angola') AS atribuido_por
    FROM public.colaborador_premios p
    JOIN public.profiles s        ON s.id = p.seller_id
    LEFT JOIN public.seller_profiles sf ON sf.id = p.seller_id
    LEFT JOIN public.provincias pr ON pr.id = p.provincia_id
    LEFT JOIN public.profiles g   ON g.id = p.atribuido_por
    WHERE public.can_see_province(p.provincia_id)
      AND (p_seller IS NULL OR p.seller_id = p_seller)
      AND (v_estado IS NULL OR p.estado = v_estado)
      AND (v_mes IS NULL OR p.mes = v_mes)
  ) t;

  RETURN jsonb_build_object(
    'scope', CASE WHEN public.is_national() THEN 'nacional' ELSE 'provincial' END,
    'totais', jsonb_build_object(
      'premios',    (SELECT COUNT(*) FROM public.colaborador_premios p WHERE public.can_see_province(p.provincia_id)),
      'valor',      (SELECT COALESCE(SUM(p.valor), 0) FROM public.colaborador_premios p WHERE public.can_see_province(p.provincia_id)),
      'entregues',  (SELECT COUNT(*) FROM public.colaborador_premios p WHERE p.estado IN ('entregue', 'pago') AND public.can_see_province(p.provincia_id)),
      'por_entregar', (SELECT COUNT(*) FROM public.colaborador_premios p WHERE p.estado IN ('atribuido', 'disponivel') AND public.can_see_province(p.provincia_id))
    ),
    'linhas', v_linhas
  );
END;
$$;

-- Atribuir. A validação toda fica aqui: nome, motivo, mês, valor ou benefício,
-- âmbito provincial e duplicados. O browser não decide nada.
CREATE OR REPLACE FUNCTION public.atribuir_premio(
  p_seller    uuid,
  p_mes       date,
  p_nome      text,
  p_valor     numeric DEFAULT 0,
  p_beneficio text DEFAULT NULL,
  p_motivo    text DEFAULT NULL,
  p_mensagem  text DEFAULT NULL,
  p_estado    text DEFAULT 'atribuido'
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_nome    text := btrim(COALESCE(p_nome, ''));
  v_motivo  text := btrim(COALESCE(p_motivo, ''));
  v_benef   text := NULLIF(btrim(COALESCE(p_beneficio, '')), '');
  v_msg     text := NULLIF(btrim(COALESCE(p_mensagem, '')), '');
  v_valor   numeric(12,2) := ROUND(COALESCE(p_valor, 0), 2);
  v_mes     date;
  v_estado  text := COALESCE(NULLIF(btrim(COALESCE(p_estado, '')), ''), 'atribuido');
  v_prov    uuid;
  v_ref     text;
  v_id      uuid;
  v_nome_g  text;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão atribui prémios' USING ERRCODE = '42501';
  END IF;

  IF p_seller IS NULL THEN
    RAISE EXCEPTION 'Escolha o colaborador' USING ERRCODE = '22023';
  END IF;

  IF p_mes IS NULL THEN
    RAISE EXCEPTION 'Indique o mês de referência' USING ERRCODE = '22023';
  END IF;

  IF v_nome = '' THEN
    RAISE EXCEPTION 'Dê um nome ao prémio' USING ERRCODE = '22023';
  END IF;

  IF v_motivo = '' THEN
    RAISE EXCEPTION 'Explique o motivo da atribuição' USING ERRCODE = '22023';
  END IF;

  IF v_valor < 0 THEN
    RAISE EXCEPTION 'O valor do prémio não pode ser negativo' USING ERRCODE = '22023';
  END IF;

  IF v_valor = 0 AND v_benef IS NULL THEN
    RAISE EXCEPTION 'Indique um valor ou descreva o benefício' USING ERRCODE = '22023';
  END IF;

  IF v_estado NOT IN ('atribuido', 'disponivel', 'entregue', 'pago') THEN
    RAISE EXCEPTION 'Estado inválido: %', v_estado USING ERRCODE = '22023';
  END IF;

  SELECT p.provincia_id, p.full_name INTO v_prov, v_nome_g
  FROM public.profiles p WHERE p.id = p_seller;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Colaborador inexistente' USING ERRCODE = '22023';
  END IF;

  IF NOT public.can_manage_province(v_prov) THEN
    RAISE EXCEPTION 'Só pode premiar colaboradores da província que gere'
      USING ERRCODE = '42501';
  END IF;

  -- Mês de referência normalizado ao dia 1.
  v_mes := date_trunc('month', p_mes)::date;

  IF EXISTS (
    SELECT 1 FROM public.colaborador_premios p
    WHERE p.seller_id = p_seller
      AND p.mes = v_mes
      AND lower(btrim(p.nome)) = lower(v_nome)
  ) THEN
    RAISE EXCEPTION 'Já existe um prémio «%» para % neste mês', v_nome, v_nome_g
      USING ERRCODE = '23505';
  END IF;

  v_ref := 'PRM-' || to_char(now(), 'YYYY') || '-' ||
           lpad(nextval('public.premio_seq')::text, 5, '0');

  INSERT INTO public.colaborador_premios (
    referencia, seller_id, provincia_id, nome, mes, valor, beneficio,
    motivo, mensagem, estado, atribuido_por,
    disponivel_em, entregue_em, pago_em
  )
  VALUES (
    v_ref, p_seller, v_prov, v_nome, v_mes, v_valor, v_benef,
    v_motivo, v_msg, v_estado, auth.uid(),
    CASE WHEN v_estado IN ('disponivel', 'entregue', 'pago') THEN now() END,
    CASE WHEN v_estado IN ('entregue', 'pago') THEN now() END,
    CASE WHEN v_estado = 'pago' THEN now() END
  )
  RETURNING id INTO v_id;

  -- O colaborador sabe que foi premiado. A notificação é o canal; a aba é o
  -- detalhe (nome, motivo, mensagem e estado).
  INSERT INTO public.notifications (user_id, type, title, body, data)
  VALUES (
    p_seller,
    'premio',
    '🏆 ' || v_nome,
    'Recebeste um prémio da INUKA Angola' ||
      CASE WHEN v_valor > 0 THEN ' (' || round(v_valor)::text || ' Kz)' ELSE '' END ||
      '. Abre «Bónus & Prémios» para veres a mensagem.',
    jsonb_build_object(
      'premio_id', v_id,
      'referencia', v_ref,
      'mes', to_char(v_mes, 'YYYY-MM'),
      'valor', v_valor,
      'estado', v_estado
    )
  );

  INSERT INTO public.audit_logs (user_id, action, entity, entity_id, new_data)
  VALUES (auth.uid(), 'premio_atribuido', 'colaborador_premios', v_id,
          jsonb_build_object('seller_id', p_seller, 'nome', v_nome, 'mes', v_mes,
                             'valor', v_valor, 'estado', v_estado));

  RETURN jsonb_build_object(
    'id', v_id,
    'referencia', v_ref,
    'seller_id', p_seller,
    'seller_nome', v_nome_g,
    'nome', v_nome,
    'mes', v_mes,
    'valor', v_valor,
    'beneficio', v_benef,
    'motivo', v_motivo,
    'mensagem', v_msg,
    'estado', v_estado
  );
END;
$$;

-- Mudar o estado: atribuído → disponível → entregue → pago. Só avança; voltar
-- atrás é permitido apenas enquanto o dinheiro não saiu (o entregue/pago tem
-- data e não se apaga).
CREATE OR REPLACE FUNCTION public.mudar_estado_premio(p_id uuid, p_estado text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_p      public.colaborador_premios;
  v_estado text := btrim(COALESCE(p_estado, ''));
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão altera prémios' USING ERRCODE = '42501';
  END IF;

  IF v_estado NOT IN ('atribuido', 'disponivel', 'entregue', 'pago') THEN
    RAISE EXCEPTION 'Estado inválido: %', v_estado USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_p FROM public.colaborador_premios WHERE id = p_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Prémio inexistente' USING ERRCODE = '22023';
  END IF;

  IF NOT public.can_manage_province(v_p.provincia_id) THEN
    RAISE EXCEPTION 'Só pode gerir prémios da província que gere' USING ERRCODE = '42501';
  END IF;

  IF v_p.estado = 'pago' AND v_estado <> 'pago' THEN
    RAISE EXCEPTION 'Este prémio já foi pago — não pode voltar atrás' USING ERRCODE = '22023';
  END IF;

  UPDATE public.colaborador_premios
  SET estado        = v_estado,
      disponivel_em = CASE WHEN v_estado IN ('disponivel', 'entregue', 'pago')
                           THEN COALESCE(disponivel_em, now()) ELSE disponivel_em END,
      entregue_em   = CASE WHEN v_estado IN ('entregue', 'pago')
                           THEN COALESCE(entregue_em, now()) ELSE entregue_em END,
      pago_em       = CASE WHEN v_estado = 'pago'
                           THEN COALESCE(pago_em, now()) ELSE pago_em END,
      updated_at    = now()
  WHERE id = p_id;

  -- O colaborador é avisado quando o prémio fica disponível ou é pago: são os
  -- dois momentos em que há algo a fazer (ou a receber).
  IF v_estado IN ('disponivel', 'pago') AND v_p.estado <> v_estado THEN
    INSERT INTO public.notifications (user_id, type, title, body, data)
    VALUES (
      v_p.seller_id,
      'premio',
      CASE WHEN v_estado = 'pago' THEN '🏆 Prémio pago' ELSE '🏆 Prémio disponível' END,
      v_p.nome || ' — ' ||
        CASE WHEN v_estado = 'pago' THEN 'o prémio foi pago.'
             ELSE 'o teu prémio está disponível para entrega.' END,
      jsonb_build_object('premio_id', p_id, 'referencia', v_p.referencia, 'estado', v_estado)
    );
  END IF;

  INSERT INTO public.audit_logs (user_id, action, entity, entity_id, old_data, new_data)
  VALUES (auth.uid(), 'premio_estado', 'colaborador_premios', p_id,
          jsonb_build_object('estado', v_p.estado),
          jsonb_build_object('estado', v_estado));

  RETURN jsonb_build_object('id', p_id, 'estado', v_estado);
END;
$$;

-- Apagar só serve para corrigir um lançamento errado. Um prémio entregue ou
-- pago tem história e não se apaga — anula-se com um estado novo, se um dia
-- for preciso.
CREATE OR REPLACE FUNCTION public.eliminar_premio(p_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_p public.colaborador_premios;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão apaga prémios' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_p FROM public.colaborador_premios WHERE id = p_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Prémio inexistente' USING ERRCODE = '22023';
  END IF;

  IF NOT public.can_manage_province(v_p.provincia_id) THEN
    RAISE EXCEPTION 'Só pode gerir prémios da província que gere' USING ERRCODE = '42501';
  END IF;

  IF v_p.estado IN ('entregue', 'pago') THEN
    RAISE EXCEPTION 'Um prémio já entregue ou pago não se apaga — o histórico fica'
      USING ERRCODE = '22023';
  END IF;

  DELETE FROM public.colaborador_premios WHERE id = p_id;

  INSERT INTO public.audit_logs (user_id, action, entity, entity_id, old_data)
  VALUES (auth.uid(), 'premio_eliminado', 'colaborador_premios', p_id,
          to_jsonb(v_p));

  RETURN jsonb_build_object('id', p_id, 'eliminado', true);
END;
$$;


-- -----------------------------------------------------------------------------
-- 6. PERMISSÕES
-- -----------------------------------------------------------------------------
-- A política acima decide *que linhas*; este GRANT decide *se a tabela é
-- legível*. Sem ele o RLS nunca chega a ser avaliado («permission denied»).
GRANT SELECT ON public.colaborador_premios TO authenticated;

GRANT EXECUTE ON FUNCTION public.levantamento_resumo(uuid)             TO authenticated;
GRANT EXECUTE ON FUNCTION public.meus_premios()                        TO authenticated;
GRANT EXECUTE ON FUNCTION public.marcar_premios_vistos()               TO authenticated;
GRANT EXECUTE ON FUNCTION public.premios_gestao(uuid, text, date)      TO authenticated;
GRANT EXECUTE ON FUNCTION public.atribuir_premio(uuid, date, text, numeric, text, text, text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.mudar_estado_premio(uuid, text)       TO authenticated;
GRANT EXECUTE ON FUNCTION public.eliminar_premio(uuid)                 TO authenticated;

-- Realtime: o colaborador com a aba aberta vê o prémio aparecer sem recarregar.
DO $$
BEGIN
  EXECUTE 'ALTER PUBLICATION supabase_realtime ADD TABLE public.colaborador_premios';
EXCEPTION WHEN duplicate_object THEN NULL;
         WHEN undefined_object THEN NULL;
END $$;


-- -----------------------------------------------------------------------------
-- 7. VERIFICAÇÃO
-- -----------------------------------------------------------------------------
--   -- Os cinco valores de uma pessoa
--   SELECT public.levantamento_resumo('<uuid do colaborador>');
--
--   -- Quem já passou as 5 vendas e continua sem poder levantar (deve ser
--   -- apenas quem não tem comissão confirmada)
--   SELECT p.full_name,
--          (r->>'vendas_validas')::int       AS validas,
--          (r->>'vendas_pagas')::int         AS pagas,
--          (r->>'disponivel')::numeric       AS disponivel,
--          r->>'situacao'                    AS situacao
--   FROM public.profiles p,
--        LATERAL public.levantamento_resumo(p.id) r
--   WHERE p.role = 'seller'
--     AND (r->>'vendas_validas')::int >= 5;
--
--   -- Prémios por estado
--   SELECT estado, count(*), COALESCE(SUM(valor), 0)
--   FROM public.colaborador_premios GROUP BY estado;
