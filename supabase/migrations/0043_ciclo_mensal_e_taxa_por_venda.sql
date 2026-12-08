-- =============================================================================
-- 0043 — CICLO MENSAL (DIA 8) E PERCENTAGEM POR VENDA
-- =============================================================================
--  O QUE SE PEDIU
--    · O «mês» da INUKA não é o mês do calendário: começa no dia 8.
--    · No primeiro dia de cada ciclo a percentagem de TODOS os colaboradores
--      volta a 10%, e a meta e o contador de vendas do mês recomeçam.
--    · Aplicar isto agora NÃO mexe em nada do que já está: a renovação só
--      começa no ciclo seguinte ao da instalação (`renovar_a_partir`).
--    · A gestão pode editar a percentagem a pagar NUMA venda, e só nessa.
--
--  COMO A RENOVAÇÃO ACONTECE SEM UM TRABALHO AGENDADO
--    Não há cron, nem botão, nem atualização em massa de linhas. A taxa e o
--    período são *derivados da data*: `taxa_comissao_efetiva_em()` recebe a
--    data da venda e escolhe o ciclo a que ela pertence. Um ciclo novo não
--    tem linha em `comissao_ciclos` ⇒ vale a taxa padrão (10%).
--    Assim, no dia 8, todos «voltam» a 10% sem ninguém escrever na base.
--
--  O CORTE (`renovar_a_partir`)
--    Calculado no momento em que a migração corre: início do ciclo SEGUINTE.
--    Instalada a 2026-12-08, a renovação começa a 2027-01-08. Todo o dado
--    anterior continua a ser lido exatamente como era (taxa pessoal antiga,
--    mês do calendário). Só a partir do corte é que o ciclo manda.
--
--  AS DUAS TAXAS
--    · `comissao_ciclos` — percentagem de uma pessoa NUM ciclo. A gestão pode
--      alterá-la; no ciclo seguinte não existe e volta aos 10%.
--    · `sales.taxa_comissao_manual` — percentagem de UMA venda, para sempre,
--      mesmo depois de mudar de ciclo. Só a gestão a escreve.
--    A ordem é: manual > ciclo > pessoal antiga (antes do corte) > empresa.
--
--  Idempotente. Pode correr mais do que uma vez.
-- =============================================================================


-- -----------------------------------------------------------------------------
-- 1. A CONFIGURAÇÃO DO CICLO
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.ciclo_dia_inicio()
RETURNS int
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT LEAST(GREATEST(COALESCE(
    (SELECT (value ->> 'dia_inicio')::int
       FROM public.platform_settings WHERE key = 'ciclo_mensal'), 8), 1), 28);
$$;

CREATE OR REPLACE FUNCTION public.taxa_ciclo_padrao()
RETURNS numeric
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT COALESCE(
    (SELECT (value ->> 'taxa_padrao')::numeric
       FROM public.platform_settings WHERE key = 'ciclo_mensal'), 0.10);
$$;

/** Dia em que começa o ciclo que contém `p_data`. */
CREATE OR REPLACE FUNCTION public.ciclo_inicio(
  p_data date DEFAULT CURRENT_DATE
)
RETURNS date
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_dia int := public.ciclo_dia_inicio();
BEGIN
  IF extract(day FROM p_data) >= v_dia THEN
    RETURN (date_trunc('month', p_data)::date + (v_dia - 1));
  END IF;
  RETURN ((date_trunc('month', p_data) - interval '1 month')::date + (v_dia - 1));
END;
$$;

/** Último dia do ciclo que começa em `p_inicio`. */
CREATE OR REPLACE FUNCTION public.ciclo_fim(p_inicio date)
RETURNS date
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT (p_inicio + interval '1 month')::date - 1;
$$;

/** O corte: só a partir daqui a regra do ciclo se aplica. */
CREATE OR REPLACE FUNCTION public.ciclo_renovacao_ativa(
  p_data date DEFAULT CURRENT_DATE
)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT p_data >= COALESCE(
    (SELECT (value ->> 'renovar_a_partir')::date
       FROM public.platform_settings WHERE key = 'ciclo_mensal'),
    DATE '9999-12-31'
  );
$$;

/**
 * Início do «mês» usado pelos painéis. Antes do corte é o mês do calendário
 * (comportamento antigo, intacto); depois é o ciclo que começa ao dia 8.
 */
CREATE OR REPLACE FUNCTION public.periodo_inicio(
  p_data timestamptz DEFAULT now()
)
RETURNS timestamptz
LANGUAGE sql
STABLE
AS $$
  SELECT CASE
    WHEN public.ciclo_renovacao_ativa(p_data::date)
      THEN public.ciclo_inicio(p_data::date)::timestamptz
    ELSE date_trunc('month', p_data)
  END;
$$;

/** Fim do período usado pelos painéis (o dia anterior ao período seguinte). */
CREATE OR REPLACE FUNCTION public.periodo_fim(p_inicio date)
RETURNS date
LANGUAGE sql
STABLE
AS $$
  SELECT CASE
    WHEN public.ciclo_renovacao_ativa(p_inicio)
      THEN public.ciclo_fim(p_inicio)
    ELSE (date_trunc('month', p_inicio) + interval '1 month - 1 day')::date
  END;
$$;

/**
 * A configuração que a interface mostra. `renovar_a_partir` é gravado uma vez,
 * na primeira instalação: uma segunda corrida NÃO adia o corte.
 */
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.platform_settings WHERE key = 'ciclo_mensal'
  ) THEN
    INSERT INTO public.platform_settings (key, value)
    VALUES ('ciclo_mensal', jsonb_build_object(
      'dia_inicio',       8,
      'taxa_padrao',      0.10,
      'renovar_a_partir', to_char(
        (public.ciclo_inicio(CURRENT_DATE) + interval '1 month')::date, 'YYYY-MM-DD'
      )
    ));
  END IF;
END $$;

CREATE OR REPLACE FUNCTION public.ciclo_atual()
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT jsonb_build_object(
    'dia_inicio',        public.ciclo_dia_inicio(),
    'inicio',            public.ciclo_inicio(CURRENT_DATE),
    'fim',               public.ciclo_fim(public.ciclo_inicio(CURRENT_DATE)),
    'taxa_padrao',       public.taxa_ciclo_padrao(),
    'renovar_a_partir',  (SELECT value ->> 'renovar_a_partir'
                            FROM public.platform_settings WHERE key = 'ciclo_mensal'),
    'renovada',          public.ciclo_renovacao_ativa(CURRENT_DATE)
  );
$$;


-- -----------------------------------------------------------------------------
-- 2. A TAXA DE CADA COLABORADOR EM CADA CICLO
-- -----------------------------------------------------------------------------
-- Sem linha para um ciclo, a taxa é a padrão. É isto que faz a «renovação»:
-- chega o dia 8, não há linha nova, toda a gente passa a 10% automaticamente.
CREATE TABLE IF NOT EXISTS public.comissao_ciclos (
  seller_id     uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  ciclo_inicio  date NOT NULL,
  taxa          numeric(5,4) NOT NULL CHECK (taxa >= 0 AND taxa <= 1),
  definido_por  uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  definido_em   timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (seller_id, ciclo_inicio)
);

CREATE INDEX IF NOT EXISTS idx_comissao_ciclos_ciclo
  ON public.comissao_ciclos (ciclo_inicio);

ALTER TABLE public.comissao_ciclos ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS comissao_ciclos_leitura ON public.comissao_ciclos;
CREATE POLICY comissao_ciclos_leitura ON public.comissao_ciclos
  FOR SELECT TO authenticated
  USING (seller_id = auth.uid() OR public.is_manager());
-- Sem política de escrita: só as RPC SECURITY DEFINER escrevem aqui.

/** Taxa efetiva de uma pessoa num momento concreto. */
CREATE OR REPLACE FUNCTION public.taxa_comissao_efetiva_em(
  p_seller uuid,
  p_data   timestamptz DEFAULT now()
)
RETURNS numeric
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_papel text;
  v_taxa  numeric(5,4);
BEGIN
  SELECT role::text INTO v_papel FROM public.profiles WHERE id = p_seller;

  -- Venda ao balcão não tem comissão (regra da 0013, preservada).
  IF v_papel = 'store_seller' THEN
    RETURN 0::numeric;
  END IF;

  -- Antes do corte, nada muda: a taxa pessoal antiga continua a valer.
  IF NOT public.ciclo_renovacao_ativa(p_data::date) THEN
    RETURN COALESCE(
      (SELECT sp.commission_rate FROM public.seller_profiles sp WHERE sp.id = p_seller),
      public.taxa_comissao_global()
    );
  END IF;

  SELECT taxa INTO v_taxa
  FROM public.comissao_ciclos
  WHERE seller_id = p_seller
    AND ciclo_inicio = public.ciclo_inicio(p_data::date);

  -- Ciclo novo, sem linha: 10%. Isto é a renovação.
  RETURN COALESCE(v_taxa, public.taxa_ciclo_padrao());
END;
$$;

-- Mantém a assinatura de uma só coluna: dezenas de funções e o GRANT antigo
-- chamam-na assim. O corpo é que passa a ir à data da venda.
CREATE OR REPLACE FUNCTION public.taxa_comissao_efetiva(
  p_seller uuid DEFAULT auth.uid()
)
RETURNS numeric
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT public.taxa_comissao_efetiva_em(p_seller, now());
$$;

CREATE OR REPLACE FUNCTION public.taxa_comissao_de(p_seller uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_global  numeric := public.taxa_comissao_global();
  v_pessoal numeric;
  v_taxa    numeric;
  v_efetiva numeric;
  v_papel   text;
  v_ini     date := public.ciclo_inicio(CURRENT_DATE);
BEGIN
  IF NOT public.is_manager() AND p_seller IS DISTINCT FROM auth.uid() THEN
    RAISE EXCEPTION 'Sem permissão para ver a taxa de outra pessoa' USING ERRCODE = '42501';
  END IF;

  SELECT role::text INTO v_papel FROM public.profiles WHERE id = p_seller;

  IF v_papel = 'store_seller' THEN
    RETURN jsonb_build_object(
      'global', v_global, 'pessoal', NULL, 'efetiva', 0, 'origem', 'loja',
      'ciclo_inicio', v_ini, 'ciclo_fim', public.ciclo_fim(v_ini),
      'taxa_ciclo', NULL, 'renovada', public.ciclo_renovacao_ativa(CURRENT_DATE)
    );
  END IF;

  SELECT sp.commission_rate INTO v_pessoal
  FROM public.seller_profiles sp WHERE sp.id = p_seller;
  SELECT taxa INTO v_taxa
  FROM public.comissao_ciclos
  WHERE seller_id = p_seller AND ciclo_inicio = v_ini;
  v_efetiva := public.taxa_comissao_efetiva(p_seller);

  RETURN jsonb_build_object(
    'global',  v_global,
    'pessoal', v_pessoal,
    'efetiva', v_efetiva,
    'origem',  CASE
                 WHEN public.ciclo_renovacao_ativa(CURRENT_DATE) AND v_taxa IS NOT NULL
                   THEN 'ciclo'
                 WHEN public.ciclo_renovacao_ativa(CURRENT_DATE)
                   THEN 'ciclo_padrao'
                 WHEN v_pessoal IS NULL THEN 'empresa'
                 ELSE 'pessoal'
               END,
    'ciclo_inicio', v_ini,
    'ciclo_fim',    public.ciclo_fim(v_ini),
    'taxa_ciclo',   v_taxa,
    'renovada',     public.ciclo_renovacao_ativa(CURRENT_DATE)
  );
END;
$$;

-- A gestão continua a usar o mesmo RPC. Antes do corte escreve na coluna de
-- sempre; depois escreve no ciclo corrente, que se perde no ciclo seguinte.
CREATE OR REPLACE FUNCTION public.definir_taxa_colaborador(
  p_id   uuid,
  p_rate numeric
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_prov uuid;
  v_ini  date := public.ciclo_inicio(CURRENT_DATE);
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão pode alterar a taxa de um colaborador' USING ERRCODE = '42501';
  END IF;

  SELECT p.provincia_id INTO v_prov FROM public.profiles p WHERE p.id = p_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Colaborador inexistente';
  END IF;
  IF NOT public.can_manage_province(v_prov) THEN
    RAISE EXCEPTION 'Sem permissão sobre colaboradores desta província' USING ERRCODE = '42501';
  END IF;
  IF p_rate IS NOT NULL AND (p_rate < 0 OR p_rate > 1) THEN
    RAISE EXCEPTION 'Taxa inválida: tem de estar entre 0%% e 100%%';
  END IF;

  IF public.ciclo_renovacao_ativa(CURRENT_DATE) THEN
    IF p_rate IS NULL THEN
      DELETE FROM public.comissao_ciclos
      WHERE seller_id = p_id AND ciclo_inicio = v_ini;
    ELSE
      INSERT INTO public.comissao_ciclos AS c (seller_id, ciclo_inicio, taxa, definido_por)
      VALUES (p_id, v_ini, p_rate, auth.uid())
      ON CONFLICT (seller_id, ciclo_inicio)
      DO UPDATE SET taxa = EXCLUDED.taxa, definido_por = EXCLUDED.definido_por,
                    definido_em = now();
    END IF;
  ELSE
    UPDATE public.seller_profiles sp
    SET commission_rate = p_rate, updated_at = now()
    WHERE sp.id = p_id;
  END IF;

  INSERT INTO public.audit_logs (user_id, action, entity, entity_id, new_data)
  VALUES (
    auth.uid(), 'update_seller_commission_rate', 'seller_profiles', p_id,
    jsonb_build_object('rate', p_rate, 'ciclo_inicio', v_ini)
  );

  RETURN public.taxa_comissao_de(p_id);
END;
$$;


-- -----------------------------------------------------------------------------
-- 3. A PERCENTAGEM DE UMA VENDA (SÓ ESSA)
-- -----------------------------------------------------------------------------
ALTER TABLE public.sales
  ADD COLUMN IF NOT EXISTS taxa_comissao_manual  numeric(5,4),
  ADD COLUMN IF NOT EXISTS taxa_manual_por       uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS taxa_manual_em        timestamptz,
  ADD COLUMN IF NOT EXISTS taxa_manual_motivo    text;

ALTER TABLE public.sales DROP CONSTRAINT IF EXISTS sales_taxa_manual_valida;
ALTER TABLE public.sales ADD CONSTRAINT sales_taxa_manual_valida
  CHECK (taxa_comissao_manual IS NULL OR (taxa_comissao_manual >= 0 AND taxa_comissao_manual <= 1));

COMMENT ON COLUMN public.sales.taxa_comissao_manual IS
  'Percentagem definida pela gestão para ESTA venda. NULL = usar a taxa do ciclo.';

-- A 0042 avisa: `vendas_validadas` é SELECT * e tem de ser refeita quando
-- `sales` ganha colunas. Senão as contagens deixam de ver os campos novos.
DROP VIEW IF EXISTS public.vendas_validadas;
CREATE VIEW public.vendas_validadas AS
  SELECT * FROM public.sales WHERE public.venda_conta(estado_venda);
REVOKE ALL ON public.vendas_validadas FROM PUBLIC, anon, authenticated;

-- A guarda da 0042 passa a proteger também a percentagem manual.
CREATE OR REPLACE FUNCTION public.sale_estado_sincroniza()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
BEGIN
  IF TG_OP = 'UPDATE' AND NOT public.is_manager() THEN
    IF NEW.estado_venda       IS DISTINCT FROM OLD.estado_venda
       OR NEW.payment_status  IS DISTINCT FROM OLD.payment_status
       OR NEW.status          IS DISTINCT FROM OLD.status
       OR NEW.taxa_comissao_manual IS DISTINCT FROM OLD.taxa_comissao_manual THEN
      RAISE EXCEPTION 'Só a gestão altera o estado ou a percentagem de uma venda.'
        USING ERRCODE = '42501';
    END IF;
  END IF;

  IF NEW.estado_venda = 'pago' THEN
    NEW.payment_status       := 'paid';
    NEW.payment_confirmed_at := COALESCE(NEW.payment_confirmed_at, now());
    NEW.payment_confirmed_by := COALESCE(NEW.payment_confirmed_by, auth.uid());
  ELSE
    NEW.payment_status       := 'pending';
    NEW.payment_confirmed_at := NULL;
    NEW.payment_confirmed_by := NULL;
  END IF;

  IF TG_OP = 'UPDATE' AND NEW.estado_venda IS DISTINCT FROM OLD.estado_venda THEN
    IF NEW.estado_venda = 'validada' THEN
      NEW.validada_em     := now();
      NEW.validada_por    := auth.uid();
      NEW.rejeitada_em    := NULL;
      NEW.rejeitada_por   := NULL;
      NEW.motivo_rejeicao := NULL;
    ELSIF NEW.estado_venda = 'rejeitada' THEN
      NEW.rejeitada_em    := now();
      NEW.rejeitada_por   := auth.uid();
    ELSIF NEW.estado_venda = 'pendente_validacao' THEN
      NEW.validada_em   := NULL;
      NEW.validada_por  := NULL;
      NEW.rejeitada_em  := NULL;
      NEW.rejeitada_por := NULL;
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

-- `fill_commission` passa a escolher a taxa pela DATA DA VENDA e a respeitar
-- a percentagem manual. Se uma venda antiga for corrigida hoje, não herda a
-- taxa do ciclo novo — usa a do ciclo em que foi feita.
CREATE OR REPLACE FUNCTION public.fill_commission()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_rate numeric(5,4);
BEGIN
  IF TG_OP = 'UPDATE'
     AND NEW.status       IS NOT DISTINCT FROM OLD.status
     AND NEW.total_amount IS NOT DISTINCT FROM OLD.total_amount
     AND NEW.seller_id    IS NOT DISTINCT FROM OLD.seller_id
     AND NEW.estado_venda IS NOT DISTINCT FROM OLD.estado_venda
     AND NEW.taxa_comissao_manual IS NOT DISTINCT FROM OLD.taxa_comissao_manual THEN
    RETURN NEW;
  END IF;

  v_rate := COALESCE(
    NEW.taxa_comissao_manual,
    public.taxa_comissao_efetiva_em(NEW.seller_id, NEW.created_at)
  );

  IF NEW.status = 'cancelled' OR NEW.estado_venda = 'rejeitada' THEN
    INSERT INTO public.sale_commissions AS c
      (sale_id, seller_id, provincia_id, base_amount, rate, amount, status)
    VALUES
      (NEW.id, NEW.seller_id, NEW.provincia_id, NEW.total_amount, v_rate, 0, 'cancelled')
    ON CONFLICT (sale_id) DO UPDATE
      SET status = 'cancelled', amount = 0, base_amount = EXCLUDED.base_amount,
          updated_at = now()
      WHERE c.status <> 'paid';
    RETURN NEW;
  END IF;

  IF NOT public.venda_conta(NEW.estado_venda) THEN
    UPDATE public.sale_commissions c
       SET status = 'cancelled', amount = 0, base_amount = NEW.total_amount,
           updated_at = now()
     WHERE c.sale_id = NEW.id AND c.status <> 'paid';
    RETURN NEW;
  END IF;

  INSERT INTO public.sale_commissions AS c
    (sale_id, seller_id, provincia_id, base_amount, rate, amount, status)
  VALUES
    (NEW.id, NEW.seller_id, NEW.provincia_id, NEW.total_amount, v_rate,
     round(NEW.total_amount * v_rate, 2), 'pending')
  ON CONFLICT (sale_id) DO UPDATE
    SET seller_id = EXCLUDED.seller_id,
        provincia_id = EXCLUDED.provincia_id,
        base_amount = EXCLUDED.base_amount,
        rate = EXCLUDED.rate,
        amount = EXCLUDED.amount,
        status = 'pending',
        updated_at = now()
    WHERE c.status IN ('pending', 'cancelled');

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_fill_commission ON public.sales;
CREATE TRIGGER trg_fill_commission
AFTER INSERT OR UPDATE OF status, total_amount, seller_id, estado_venda, taxa_comissao_manual
ON public.sales
FOR EACH ROW EXECUTE FUNCTION public.fill_commission();

-- O livro de alterações ganha o tipo novo.
ALTER TABLE public.sale_events DROP CONSTRAINT IF EXISTS sale_event_tipo_valido;
ALTER TABLE public.sale_events ADD CONSTRAINT sale_event_tipo_valido
  CHECK (tipo IN (
    'registo', 'validacao', 'rejeicao', 'validacao_reaberta',
    'pagamento_pendente', 'pagamento_confirmado', 'pagamento_reaberto',
    'correcao', 'anulacao', 'reabertura', 'taxa_alterada'
  ));

CREATE OR REPLACE FUNCTION public.sale_regista_evento()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_det  text := NULLIF(current_setting('inuka.evento_detalhe', true), '');
  v_tipo text;
BEGIN
  IF TG_OP = 'INSERT' THEN
    INSERT INTO public.sale_events (sale_id, tipo, de, para, detalhe, por, em)
    VALUES (NEW.id, 'registo', NULL, NEW.estado_venda, v_det,
            COALESCE(auth.uid(), NEW.seller_id), NEW.created_at);
    RETURN NEW;
  END IF;

  IF NEW.estado_venda IS DISTINCT FROM OLD.estado_venda THEN
    v_tipo := CASE NEW.estado_venda
      WHEN 'validada'           THEN 'validacao'
      WHEN 'rejeitada'          THEN 'rejeicao'
      WHEN 'pendente_validacao' THEN 'validacao_reaberta'
      WHEN 'pendente_pagamento' THEN 'pagamento_pendente'
      WHEN 'pago'               THEN 'pagamento_confirmado'
      ELSE 'alteracao'
    END;
    INSERT INTO public.sale_events (sale_id, tipo, de, para, detalhe, por, em)
    VALUES (NEW.id, v_tipo, OLD.estado_venda, NEW.estado_venda, v_det, auth.uid(), now());

  ELSIF NEW.payment_status IS DISTINCT FROM OLD.payment_status THEN
    INSERT INTO public.sale_events (sale_id, tipo, de, para, detalhe, por, em)
    VALUES (
      NEW.id,
      CASE WHEN NEW.payment_status = 'paid' THEN 'pagamento_confirmado'
           ELSE 'pagamento_reaberto' END,
      OLD.payment_status::text, NEW.payment_status::text, v_det, auth.uid(), now()
    );
  END IF;

  IF NEW.status = 'cancelled' AND OLD.status IS DISTINCT FROM 'cancelled' THEN
    INSERT INTO public.sale_events (sale_id, tipo, de, para, detalhe, por, em)
    VALUES (NEW.id, 'anulacao', OLD.status::text, 'cancelled', v_det, auth.uid(), now());
  END IF;

  IF NEW.total_amount IS DISTINCT FROM OLD.total_amount
     AND OLD.total_amount <> 0
     AND NEW.estado_venda IS NOT DISTINCT FROM OLD.estado_venda
     AND NEW.status      IS NOT DISTINCT FROM OLD.status THEN
    INSERT INTO public.sale_events (sale_id, tipo, de, para, detalhe, por, em)
    VALUES (NEW.id, 'correcao', OLD.total_amount::text, NEW.total_amount::text,
            v_det, auth.uid(), now());
  END IF;

  IF NEW.taxa_comissao_manual IS DISTINCT FROM OLD.taxa_comissao_manual THEN
    INSERT INTO public.sale_events (sale_id, tipo, de, para, detalhe, por, em)
    VALUES (
      NEW.id, 'taxa_alterada',
      COALESCE(OLD.taxa_comissao_manual::text, 'automática'),
      COALESCE(NEW.taxa_comissao_manual::text, 'automática'),
      -- O motivo vive na própria venda: não depende de uma variável de
      -- sessão que um gatilho AFTER pode não chegar a ver.
      COALESCE(NEW.taxa_manual_motivo, v_det), auth.uid(), now()
    );
  END IF;

  RETURN NEW;
END;
$$;


-- -----------------------------------------------------------------------------
-- 4. A RPC DA GESTÃO: ALTERAR A PERCENTAGEM DE UMA VENDA
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.definir_taxa_venda(
  p_venda  uuid,
  p_taxa   numeric,
  p_motivo text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_s       public.sales;
  v_c       public.sale_commissions;
  v_mot     text := NULLIF(btrim(COALESCE(p_motivo, '')), '');
  v_efetiva numeric(5,4);
  v_por     text;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Só a gestão altera a percentagem de uma venda.' USING ERRCODE = '42501';
  END IF;

  IF p_taxa IS NOT NULL AND (p_taxa < 0 OR p_taxa > 1) THEN
    RAISE EXCEPTION 'Percentagem inválida: tem de estar entre 0%% e 100%%.' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_s FROM public.sales WHERE id = p_venda FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Venda inexistente.';
  END IF;
  IF NOT public.can_see_province(v_s.provincia_id) THEN
    RAISE EXCEPTION 'Esta venda é de outra província.' USING ERRCODE = '42501';
  END IF;
  IF v_s.status = 'cancelled' OR v_s.estado_venda = 'rejeitada' THEN
    RAISE EXCEPTION 'Não se altera a percentagem de uma venda anulada ou rejeitada.';
  END IF;

  SELECT * INTO v_c FROM public.sale_commissions WHERE sale_id = p_venda;
  IF FOUND AND v_c.status = 'paid' THEN
    RAISE EXCEPTION
      'A comissão desta venda já foi paga ao colaborador. Trate do levantamento antes de a alterar.'
      USING ERRCODE = '42501';
  END IF;

  PERFORM set_config('inuka.evento_detalhe', COALESCE(v_mot, ''), true);

  UPDATE public.sales
  SET taxa_comissao_manual = p_taxa,
      taxa_manual_por      = auth.uid(),
      taxa_manual_em       = now(),
      taxa_manual_motivo   = v_mot,
      updated_at           = now()
  WHERE id = p_venda;

  PERFORM set_config('inuka.evento_detalhe', '', true);

  v_efetiva := COALESCE(p_taxa,
    public.taxa_comissao_efetiva_em(v_s.seller_id, v_s.created_at));

  SELECT p.full_name INTO v_por FROM public.profiles p WHERE p.id = auth.uid();

  INSERT INTO public.audit_logs (user_id, action, entity, entity_id, new_data)
  VALUES (
    auth.uid(), 'update_sale_commission_rate', 'sales', p_venda,
    jsonb_build_object('taxa', p_taxa, 'anterior', v_s.taxa_comissao_manual,
                       'motivo', v_mot)
  );

  INSERT INTO public.notifications (user_id, type, title, body, data)
  VALUES (
    v_s.seller_id, 'venda', 'Percentagem da venda alterada',
    'A gestão alterou a percentagem da venda ' || v_s.reference || ' para ' ||
      round(v_efetiva * 100)::text || '%.',
    jsonb_build_object('sale_id', p_venda, 'reference', v_s.reference,
                       'taxa', v_efetiva)
  );

  SELECT * INTO v_c FROM public.sale_commissions WHERE sale_id = p_venda;

  RETURN jsonb_build_object(
    'venda_id', p_venda,
    'reference', v_s.reference,
    'taxa', v_efetiva,
    'manual', p_taxa IS NOT NULL,
    'base', COALESCE(v_c.base_amount, v_s.total_amount),
    'comissao', COALESCE(v_c.amount, round(v_s.total_amount * v_efetiva, 2)),
    'estado_comissao', COALESCE(v_c.status::text, 'sem comissão'),
    'alterada_por', COALESCE(v_por, 'Gestão'),
    'alterada_em', now()
  );
END;
$$;


-- -----------------------------------------------------------------------------
-- 5. O RESUMO DO COLABORADOR GANHA O CICLO
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.levantamento_resumo(p_seller uuid DEFAULT auth.uid())
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_minimo      int := 5;
  v_validas     int := 0;
  v_pagas       int := 0;
  v_operacoes   int := 0;
  v_pendentes   int := 0;
  v_valor_pend  numeric(12,2) := 0;
  v_por_validar int := 0;
  v_val_validar numeric(12,2) := 0;
  v_rejeitadas  int := 0;
  v_val_rejeit  numeric(12,2) := 0;
  v_ganho       numeric(12,2) := 0;
  v_por_pagar   numeric(12,2) := 0;
  v_pago        numeric(12,2) := 0;
  v_despesas    numeric(12,2) := 0;
  v_reservado   numeric(12,2) := 0;
  v_total       numeric(12,2) := 0;
  v_contab      numeric(12,2) := 0;
  v_disponivel  numeric(12,2) := 0;
  v_situacao    text;
  v_cfg         jsonb;
  v_ini         date := public.ciclo_inicio(CURRENT_DATE);
  v_fim         date := public.ciclo_fim(public.ciclo_inicio(CURRENT_DATE));
  v_ciclo_qtd   int := 0;
  v_ciclo_val   numeric(12,2) := 0;
  v_ciclo_com   numeric(12,2) := 0;
BEGIN
  IF p_seller IS DISTINCT FROM auth.uid() AND NOT public.is_manager() THEN
    RAISE EXCEPTION 'Sem permissão para ver o saldo de outra pessoa' USING ERRCODE = '42501';
  END IF;

  SELECT value INTO v_cfg FROM public.platform_settings WHERE key = 'levantamento';
  IF v_cfg IS NOT NULL AND jsonb_typeof(v_cfg->'vendas_minimas') = 'number' THEN
    v_minimo := GREATEST((v_cfg->>'vendas_minimas')::int, 0);
  END IF;

  SELECT COALESCE(SUM(GREATEST(COALESCE(it.unidades, 0), 1)), 0)::int
    INTO v_validas
  FROM public.vendas_validadas s
  LEFT JOIN LATERAL (
    SELECT SUM(si.quantity)::int AS unidades FROM public.sale_items si WHERE si.sale_id = s.id
  ) it ON TRUE
  WHERE s.seller_id = p_seller AND s.status = 'completed';

  SELECT COALESCE(SUM(GREATEST(COALESCE(it.unidades, 0), 1)), 0)::int
    INTO v_pagas
  FROM public.vendas_validadas s
  LEFT JOIN LATERAL (
    SELECT SUM(si.quantity)::int AS unidades FROM public.sale_items si WHERE si.sale_id = s.id
  ) it ON TRUE
  WHERE s.seller_id = p_seller AND s.status = 'completed' AND s.estado_venda = 'pago';

  SELECT COUNT(*)::int INTO v_operacoes
  FROM public.vendas_validadas s
  WHERE s.seller_id = p_seller AND s.status = 'completed';

  v_pendentes := GREATEST(v_validas - v_pagas, 0);

  SELECT COALESCE(SUM(s.total_amount), 0)::numeric(12,2) INTO v_valor_pend
  FROM public.vendas_validadas s
  WHERE s.seller_id = p_seller AND s.status = 'completed' AND s.estado_venda <> 'pago';

  SELECT COALESCE(SUM(GREATEST(COALESCE(it.unidades, 0), 1)), 0)::int,
         COALESCE(SUM(s.total_amount), 0)::numeric(12,2)
    INTO v_por_validar, v_val_validar
  FROM public.sales s
  LEFT JOIN LATERAL (
    SELECT SUM(si.quantity)::int AS unidades FROM public.sale_items si WHERE si.sale_id = s.id
  ) it ON TRUE
  WHERE s.seller_id = p_seller AND s.status <> 'cancelled'
    AND s.estado_venda = 'pendente_validacao';

  SELECT COALESCE(SUM(GREATEST(COALESCE(it.unidades, 0), 1)), 0)::int,
         COALESCE(SUM(s.total_amount), 0)::numeric(12,2)
    INTO v_rejeitadas, v_val_rejeit
  FROM public.sales s
  LEFT JOIN LATERAL (
    SELECT SUM(si.quantity)::int AS unidades FROM public.sale_items si WHERE si.sale_id = s.id
  ) it ON TRUE
  WHERE s.seller_id = p_seller AND s.estado_venda = 'rejeitada';

  SELECT COALESCE(SUM(c.amount), 0)::numeric(12,2) INTO v_ganho
  FROM public.sale_commissions c
  JOIN public.sales s ON s.id = c.sale_id
  WHERE c.seller_id = p_seller AND c.status <> 'cancelled'
    AND s.status = 'completed' AND s.estado_venda = 'pago';

  SELECT COALESCE(SUM(c.amount), 0)::numeric(12,2) INTO v_por_pagar
  FROM public.sale_commissions c
  JOIN public.vendas_validadas s ON s.id = c.sale_id
  WHERE c.seller_id = p_seller AND c.status <> 'cancelled'
    AND s.status = 'completed' AND s.estado_venda <> 'pago';

  SELECT COALESCE(SUM(p.amount), 0)::numeric(12,2) INTO v_pago
  FROM public.commission_payouts p WHERE p.seller_id = p_seller;

  SELECT COALESCE(SUM(p.amount), 0)::numeric(12,2) INTO v_despesas
  FROM public.commission_payouts p
  WHERE p.seller_id = p_seller AND p.method = 'despesa_empresa';

  SELECT COALESCE(SUM(l.valor), 0)::numeric(12,2) INTO v_reservado
  FROM public.levantamentos l
  WHERE l.seller_id = p_seller AND l.estado IN ('pendente', 'aprovado', 'em_processamento');

  -- O contador DO CICLO. A elegibilidade (5 vendas) continua acumulada; o que
  -- recomeça no dia 8 é este número e a meta do painel.
  SELECT COALESCE(SUM(GREATEST(COALESCE(it.unidades, 0), 1)), 0)::int,
         COALESCE(SUM(s.total_amount), 0)::numeric(12,2)
    INTO v_ciclo_qtd, v_ciclo_val
  FROM public.vendas_validadas s
  LEFT JOIN LATERAL (
    SELECT SUM(si.quantity)::int AS unidades FROM public.sale_items si WHERE si.sale_id = s.id
  ) it ON TRUE
  WHERE s.seller_id = p_seller AND s.status = 'completed'
    AND s.created_at >= public.periodo_inicio() AND s.created_at < public.periodo_inicio() + interval '1 month';

  SELECT COALESCE(SUM(c.amount), 0)::numeric(12,2) INTO v_ciclo_com
  FROM public.sale_commissions c
  JOIN public.vendas_validadas s ON s.id = c.sale_id
  WHERE c.seller_id = p_seller AND c.status <> 'cancelled'
    AND s.created_at >= public.periodo_inicio() AND s.created_at < public.periodo_inicio() + interval '1 month';

  v_total      := v_ganho + v_por_pagar;
  v_contab     := GREATEST(v_ganho - v_pago, 0);
  v_disponivel := GREATEST(v_contab - v_reservado, 0);

  IF v_validas < v_minimo THEN
    v_situacao := 'faltam_vendas';
  ELSIF v_disponivel <= 0 THEN
    v_situacao := CASE WHEN v_por_pagar > 0 THEN 'pagamentos_pendentes' ELSE 'sem_saldo' END;
  ELSE
    v_situacao := 'elegivel';
  END IF;

  RETURN jsonb_build_object(
    'seller_id', p_seller,
    'vendas_validas', v_validas, 'vendas_pagas', v_pagas,
    'vendas_pendentes', v_pendentes, 'vendas_registadas', v_operacoes,
    'vendas_minimas', v_minimo, 'vendas_faltam', GREATEST(v_minimo - v_validas, 0),
    'valor_pendente', v_valor_pend,
    'vendas_por_validar', v_por_validar, 'valor_por_validar', v_val_validar,
    'vendas_rejeitadas', v_rejeitadas, 'valor_rejeitado', v_val_rejeit,
    'habilitado', v_validas >= v_minimo,
    'pode_levantar', (v_validas >= v_minimo AND v_disponivel > 0),
    'situacao', v_situacao, 'tem_pendentes', (v_por_pagar > 0),
    'total_ganho', v_total, 'saldo_contabilistico', v_contab,
    'comissoes_ganhas', v_ganho, 'comissoes_pendentes', v_por_pagar,
    'total_pago', v_pago, 'pago_em_despesas', v_despesas,
    'reservado', v_reservado, 'disponivel', v_disponivel,
    'taxa', public.taxa_comissao_efetiva(p_seller),
    -- ciclo
    'ciclo_inicio', public.periodo_inicio()::date,
    'ciclo_fim', public.periodo_fim(public.periodo_inicio()::date),
    'vendas_ciclo', v_ciclo_qtd, 'valor_ciclo', v_ciclo_val,
    'comissao_ciclo', v_ciclo_com,
    'ciclo_renovado', public.ciclo_renovacao_ativa(CURRENT_DATE)
  );
END;
$$;

-- `definir_meta` passa a usar o período do ciclo (antes do corte, continua a
-- ser o mês do calendário — não há mudança retroativa).
CREATE OR REPLACE FUNCTION public.definir_meta(
  p_seller_id     uuid DEFAULT NULL,
  p_provincia_id  uuid DEFAULT NULL,
  p_inicio        date DEFAULT NULL,
  p_fim           date DEFAULT NULL,
  p_valor         numeric DEFAULT 0,
  p_vendas        int DEFAULT 0
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_inicio date := COALESCE(p_inicio, public.periodo_inicio()::date);
  v_fim    date := COALESCE(p_fim, public.periodo_fim(COALESCE(p_inicio, public.periodo_inicio()::date)));
  v_prov   uuid;
  v_id     uuid;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão pode definir metas' USING ERRCODE = '42501';
  END IF;
  IF (p_seller_id IS NULL) = (p_provincia_id IS NULL) THEN
    RAISE EXCEPTION 'Indique um colaborador OU uma província';
  END IF;

  IF p_seller_id IS NOT NULL THEN
    SELECT p.provincia_id INTO v_prov FROM public.profiles p WHERE p.id = p_seller_id;
    IF NOT FOUND THEN RAISE EXCEPTION 'Colaborador inexistente'; END IF;
  ELSE
    v_prov := p_provincia_id;
  END IF;
  IF NOT public.can_manage_province(v_prov) THEN
    RAISE EXCEPTION 'Só pode definir metas na província que gere' USING ERRCODE = '42501';
  END IF;

  IF p_seller_id IS NOT NULL THEN
    INSERT INTO public.sales_goals AS g
      (seller_id, period_start, period_end, target_amount, target_sales, created_by)
    VALUES (p_seller_id, v_inicio, v_fim, COALESCE(p_valor, 0), COALESCE(p_vendas, 0), auth.uid())
    ON CONFLICT (seller_id, period_start, period_end) WHERE seller_id IS NOT NULL
    DO UPDATE SET target_amount = EXCLUDED.target_amount, target_sales = EXCLUDED.target_sales,
                  updated_at = now()
    RETURNING g.id INTO v_id;
  ELSE
    INSERT INTO public.sales_goals AS g
      (provincia_id, period_start, period_end, target_amount, target_sales, created_by)
    VALUES (p_provincia_id, v_inicio, v_fim, COALESCE(p_valor, 0), COALESCE(p_vendas, 0), auth.uid())
    ON CONFLICT (provincia_id, period_start, period_end) WHERE provincia_id IS NOT NULL
    DO UPDATE SET target_amount = EXCLUDED.target_amount, target_sales = EXCLUDED.target_sales,
                  updated_at = now()
    RETURNING g.id INTO v_id;
  END IF;

  RETURN jsonb_build_object('id', v_id, 'inicio', v_inicio, 'fim', v_fim,
                            'valor', COALESCE(p_valor, 0), 'vendas', COALESCE(p_vendas, 0));
END;
$$;


-- -----------------------------------------------------------------------------
-- 6. AS CONTAGENS: O «MÊS» DOS PAINÉIS PASSA A SER O CICLO
-- -----------------------------------------------------------------------------
-- Re-emissão das contagens de 0042 com a janela mensal trocada pelo ciclo.
-- `periodo_inicio()` devolve o mês do calendário antes do corte, por isso
-- nenhum número muda até 2027-01-08. A partir daí a janela começa ao dia 8.

-- seller_stats (0043)
CREATE OR REPLACE FUNCTION public.seller_stats(
  p_from timestamptz DEFAULT NULL,
  p_to   timestamptz DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_uid   uuid := auth.uid();
  v_from  timestamptz := COALESCE(p_from, public.periodo_inicio());
  v_to    timestamptz := COALESCE(p_to, now());
  v_total numeric(14,2);
  v_count int;
  v_units int;
  v_customers int;
  v_top jsonb;
BEGIN
  SELECT COALESCE(SUM(s.total_amount), 0), COUNT(*)
    INTO v_total, v_count
  FROM public.vendas_validadas s
  WHERE s.seller_id = v_uid AND s.status <> 'cancelled'
    AND s.created_at BETWEEN v_from AND v_to;

  SELECT COALESCE(SUM(si.quantity), 0)
    INTO v_units
  FROM public.sale_items si
  JOIN public.vendas_validadas s ON s.id = si.sale_id
  WHERE s.seller_id = v_uid AND s.status <> 'cancelled'
    AND s.created_at BETWEEN v_from AND v_to;

  SELECT COUNT(*) INTO v_customers
  FROM public.seller_customers sc
  WHERE sc.seller_id = v_uid AND sc.is_active = true;

  SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) INTO v_top
  FROM (
    SELECT si.product_snapshot->>'name' AS name, SUM(si.quantity) AS units, SUM(si.total_price) AS value
    FROM public.sale_items si
    JOIN public.vendas_validadas s ON s.id = si.sale_id
    WHERE s.seller_id = v_uid AND s.status <> 'cancelled'
      AND s.created_at BETWEEN v_from AND v_to
    GROUP BY si.product_snapshot->>'name'
    ORDER BY SUM(si.quantity) DESC
    LIMIT 5
  ) t;

  RETURN jsonb_build_object(
    'period_from', v_from,
    'period_to', v_to,
    'total_sales_value', v_total,
    'sales_count', v_count,
    'units_sold', v_units,
    'customers_count', v_customers,
    'top_products', v_top
  );
END;
$$;

-- dashboard_stats (0043)
CREATE OR REPLACE FUNCTION public.dashboard_stats(
  p_from         timestamptz DEFAULT NULL,
  p_to           timestamptz DEFAULT NULL,
  p_provincia_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_from timestamptz := COALESCE(p_from, public.periodo_inicio());
  v_to   timestamptz := COALESCE(p_to, now());
  v_prov uuid := CASE
                   WHEN public.is_national() THEN p_provincia_id
                   ELSE public.my_province()
                 END;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gerência pode consultar indicadores' USING ERRCODE = '42501';
  END IF;

  RETURN jsonb_build_object(
    'period_from', v_from,
    'period_to', v_to,
    'provincia_id', v_prov,
    'scope', CASE WHEN v_prov IS NULL THEN 'nacional' ELSE 'provincial' END,
    'sales_total_value', (
      SELECT COALESCE(SUM(s.total_amount), 0) FROM public.vendas_validadas s
      WHERE s.created_at BETWEEN v_from AND v_to
        AND s.status <> 'cancelled'
        AND (v_prov IS NULL OR s.provincia_id = v_prov)
    ),
    'sales_count', (
      SELECT COUNT(*) FROM public.vendas_validadas s
      WHERE s.created_at BETWEEN v_from AND v_to
        AND s.status <> 'cancelled'
        AND (v_prov IS NULL OR s.provincia_id = v_prov)
    ),
    'orders_count', (
      SELECT COUNT(*) FROM public.orders o
      WHERE o.created_at BETWEEN v_from AND v_to
        AND (v_prov IS NULL OR o.provincia_id = v_prov)
    ),
    'orders_by_status', (
      SELECT COALESCE(jsonb_object_agg(t.status, t.qty), '{}'::jsonb)
      FROM (
        SELECT o.status::text AS status, COUNT(*) AS qty
        FROM public.orders o
        WHERE o.created_at BETWEEN v_from AND v_to
          AND (v_prov IS NULL OR o.provincia_id = v_prov)
        GROUP BY o.status
      ) t
    ),
    'customers_count', (
      SELECT COUNT(*) FROM public.profiles p
      WHERE p.role = 'customer'
        AND (v_prov IS NULL OR p.provincia_id = v_prov)
    ),
    'sellers_count', (
      SELECT COUNT(*) FROM public.profiles p
      WHERE p.role = 'seller' AND p.is_active = true
        AND (v_prov IS NULL OR p.provincia_id = v_prov)
    ),
    'active_reservations', (
      SELECT COUNT(*) FROM public.reservations r
      WHERE r.status = 'active'
        AND (v_prov IS NULL OR r.provincia_id = v_prov)
    ),
    'pending_discounts', (
      SELECT COUNT(*) FROM public.discount_requests d
      WHERE d.status = 'pending'
        AND (v_prov IS NULL OR EXISTS (
          SELECT 1 FROM public.profiles p
          WHERE p.id = d.customer_id AND p.provincia_id = v_prov
        ))
    ),
    'low_stock_products', (
      SELECT COALESCE(jsonb_agg(t), '[]'::jsonb)
      FROM (
        SELECT p.name, i.quantity, i.low_stock_threshold, pr.nome AS provincia
        FROM public.inventory i
        JOIN public.products p ON p.id = i.product_id
        LEFT JOIN public.provincias pr ON pr.id = i.provincia_id
        WHERE i.quantity <= i.low_stock_threshold
          AND (v_prov IS NULL OR i.provincia_id = v_prov)
        ORDER BY i.quantity ASC
        LIMIT 20
      ) t
    ),
    'sales_by_seller', (
      SELECT COALESCE(jsonb_agg(t), '[]'::jsonb)
      FROM (
        SELECT pr.full_name AS seller, COUNT(*) AS sales, SUM(s.total_amount) AS value
        FROM public.vendas_validadas s
        JOIN public.profiles pr ON pr.id = s.seller_id
        WHERE s.created_at BETWEEN v_from AND v_to
          AND s.status <> 'cancelled'
          AND (v_prov IS NULL OR s.provincia_id = v_prov)
        GROUP BY pr.full_name
        ORDER BY SUM(s.total_amount) DESC
        LIMIT 20
      ) t
    ),
    'top_products', (
      SELECT COALESCE(jsonb_agg(t), '[]'::jsonb)
      FROM (
        SELECT si.product_snapshot->>'name' AS name, SUM(si.quantity) AS units, SUM(si.total_price) AS value
        FROM public.sale_items si
        JOIN public.vendas_validadas s ON s.id = si.sale_id
        WHERE s.created_at BETWEEN v_from AND v_to
          AND s.status <> 'cancelled'
          AND (v_prov IS NULL OR s.provincia_id = v_prov)
        GROUP BY si.product_snapshot->>'name'
        ORDER BY SUM(si.quantity) DESC
        LIMIT 10
      ) t
    )
  );
END;
$$;

-- colaborador_painel (0043)
CREATE OR REPLACE FUNCTION public.colaborador_painel(
  p_id   uuid DEFAULT NULL,
  p_from timestamptz DEFAULT NULL,
  p_to   timestamptz DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_id      uuid := COALESCE(p_id, auth.uid());
  v_from    timestamptz := COALESCE(p_from, public.periodo_inicio());
  v_to      timestamptz := COALESCE(p_to, now());
  v_p       public.profiles;
  v_sp      public.seller_profiles;
  v_prov    public.provincias;
  v_meta    public.sales_goals;
  v_meta_pv public.sales_goals;
  v_valor   numeric(14,2) := 0;
  v_qtd     int := 0;
  v_com_total numeric(14,2) := 0;
  v_com_paga  numeric(14,2) := 0;
  v_com_pend  numeric(14,2) := 0;
  v_clientes  int := 0;
  v_ativos    int := 0;
  v_posicao   int := NULL;
  v_equipa    int := NULL;
  v_alvo      numeric(14,2) := 0;
  v_pct       numeric(6,2) := 0;
  v_meses     text[] := ARRAY[]::text[];
  v_serie_v   numeric[] := ARRAY[]::numeric[];
  v_serie_c   numeric[] := ARRAY[]::numeric[];
  v_mes       date;
  i           int;
BEGIN
  IF v_id IS NULL THEN
    RAISE EXCEPTION 'Sem sessão' USING ERRCODE = '42501';
  END IF;
  IF NOT public.can_view_collaborator(v_id) THEN
    RAISE EXCEPTION 'Sem permissão para ver este painel' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_p FROM public.profiles WHERE id = v_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Colaborador inexistente';
  END IF;
  SELECT * INTO v_sp FROM public.seller_profiles WHERE id = v_id;
  IF v_p.provincia_id IS NOT NULL THEN
    SELECT * INTO v_prov FROM public.provincias WHERE id = v_p.provincia_id;
  END IF;

  -- Vendas válidas do período (canceladas fora).
  SELECT COALESCE(SUM(s.total_amount), 0), COUNT(*)
    INTO v_valor, v_qtd
  FROM public.vendas_validadas s
  WHERE s.seller_id = v_id
    AND s.status <> 'cancelled'
    AND s.created_at BETWEEN v_from AND v_to;

  SELECT COALESCE(SUM(c.amount), 0),
         COALESCE(SUM(c.amount) FILTER (WHERE c.status = 'paid'), 0),
         COALESCE(SUM(c.amount) FILTER (WHERE c.status = 'pending'), 0)
    INTO v_com_total, v_com_paga, v_com_pend
  FROM public.sale_commissions c
  WHERE c.seller_id = v_id;

  SELECT COUNT(*) INTO v_clientes
  FROM public.seller_customers sc WHERE sc.seller_id = v_id;
  SELECT COUNT(*) INTO v_ativos
  FROM public.seller_customers sc WHERE sc.seller_id = v_id AND sc.is_active = true;

  -- Meta individual do mês corrente; se não houver, a meta da província serve
  -- de referência (é o objectivo da equipa, não uma meta inventada).
  SELECT * INTO v_meta
  FROM public.sales_goals g
  WHERE g.seller_id = v_id
    AND CURRENT_DATE BETWEEN g.period_start AND g.period_end
  ORDER BY g.period_start DESC LIMIT 1;

  IF v_meta.id IS NULL AND v_p.provincia_id IS NOT NULL THEN
    SELECT * INTO v_meta_pv
    FROM public.sales_goals g
    WHERE g.provincia_id = v_p.provincia_id
      AND CURRENT_DATE BETWEEN g.period_start AND g.period_end
    ORDER BY g.period_start DESC LIMIT 1;
  END IF;

  v_alvo := COALESCE(NULLIF(v_meta.target_amount, 0), v_meta_pv.target_amount, 0);
  IF v_alvo > 0 THEN
    v_pct := round(LEAST(v_valor / v_alvo * 100, 999), 2);
  END IF;

  -- Posição no ranking da província (só faz sentido para colaboradores).
  IF v_p.provincia_id IS NOT NULL THEN
    SELECT COUNT(*) INTO v_equipa
    FROM public.profiles p
    WHERE p.role = 'seller' AND p.is_active = true AND p.provincia_id = v_p.provincia_id;

    SELECT COUNT(*) + 1 INTO v_posicao
    FROM (
      SELECT p.id, COALESCE(SUM(s.total_amount), 0) AS v
      FROM public.profiles p
      LEFT JOIN public.vendas_validadas s
        ON s.seller_id = p.id AND s.status <> 'cancelled'
       AND s.created_at BETWEEN v_from AND v_to
      WHERE p.role = 'seller' AND p.is_active = true AND p.provincia_id = v_p.provincia_id
      GROUP BY p.id
    ) t
    WHERE t.v > v_valor;
  END IF;

  -- Séries dos últimos 6 meses (inclui o corrente).
  -- `REVERSE` é obrigatório: sem ele, `5..0` não itera nenhuma vez.
  FOR i IN REVERSE 5..0 LOOP
    v_mes := public.periodo_inicio()::date - (i || ' month')::interval;
    v_meses := v_meses || to_char(v_mes, 'YYYY-MM');
    v_serie_v := v_serie_v || COALESCE((
      SELECT SUM(s.total_amount) FROM public.vendas_validadas s
      WHERE s.seller_id = v_id AND s.status <> 'cancelled'
        AND s.created_at >= v_mes AND s.created_at < (v_mes + interval '1 month')
    ), 0);
    v_serie_c := v_serie_c || COALESCE((
      SELECT SUM(c.amount) FROM public.sale_commissions c
      WHERE c.seller_id = v_id AND c.status <> 'cancelled'
        AND c.created_at >= v_mes AND c.created_at < (v_mes + interval '1 month')
    ), 0);
  END LOOP;

  RETURN jsonb_build_object(
    'identidade', jsonb_build_object(
      'id', v_p.id,
      'full_name', v_p.full_name,
      'avatar_url', v_p.avatar_url,
      'phone', v_p.phone,
      'whatsapp', v_sp.whatsapp,
      'email', v_p.email,
      'referencia', v_p.referencia,
      'role', v_p.role,
      'is_active', v_p.is_active,
      'created_at', v_p.created_at,
      'job_title', v_sp.job_title,
      'category', v_sp.category,
      'hired_at', v_sp.hired_at,
      'provincia_id', v_p.provincia_id,
      'provincia_nome', v_prov.nome,
      'provincia_codigo', v_prov.codigo,
      'delegacao_nome', v_prov.delegacao_nome,
      'delegacao_telefone', v_prov.delegacao_telefone
    ),
    'cartoes', jsonb_build_object(
      'clientes_total', v_clientes,
      'clientes_ativos', v_ativos,
      'vendas_count', v_qtd,
      'vendas_valor', v_valor,
      'comissao_total', v_com_total,
      'comissao_paga', v_com_paga,
      'comissao_pendente', v_com_pend,
      'meta_valor', v_alvo,
      'meta_pct', v_pct,
      'meta_origem', CASE WHEN v_meta.id IS NOT NULL THEN 'individual'
                          WHEN v_meta_pv.id IS NOT NULL THEN 'provincia'
                          ELSE NULL END,
      'posicao', v_posicao,
      'equipa', v_equipa
    ),
    'series', jsonb_build_object(
      'meses', to_jsonb(v_meses),
      'vendas', to_jsonb(v_serie_v),
      'comissoes', to_jsonb(v_serie_c)
    ),
    'historico', jsonb_build_object(
      'vendas', (
        SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) FROM (
          SELECT s.id, s.reference, s.total_amount, s.status, s.created_at,
                 COALESCE(c.amount, 0) AS comissao
          FROM public.vendas_validadas s
          LEFT JOIN public.sale_commissions c ON c.sale_id = s.id
          WHERE s.seller_id = v_id
          ORDER BY s.created_at DESC LIMIT 8
        ) t
      ),
      'clientes', (
        SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) FROM (
          SELECT p.full_name, p.phone, sc.is_active, sc.assigned_at
          FROM public.seller_customers sc
          JOIN public.profiles p ON p.id = sc.customer_id
          WHERE sc.seller_id = v_id
          ORDER BY sc.assigned_at DESC LIMIT 8
        ) t
      ),
      'pagamentos', (
        SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) FROM (
          SELECT cp.id, cp.amount, cp.paid_at, cp.method, cp.notes
          FROM public.commission_payouts cp
          WHERE cp.seller_id = v_id
          ORDER BY cp.paid_at DESC LIMIT 8
        ) t
      )
    ),
    'alertas', (
      SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) FROM (
        SELECT 'meta_atingida' AS tipo,
               'Meta mensal atingida: ' || v_pct || '%' AS texto
        WHERE v_alvo > 0 AND v_pct >= 100
        UNION ALL
        SELECT 'meta_perto',
               'Faltam ' || round(v_alvo - v_valor, 2) || ' AOA para a meta'
        WHERE v_alvo > 0 AND v_pct >= 80 AND v_pct < 100
        UNION ALL
        SELECT 'comissao_pendente',
               'Tem ' || v_com_pend || ' AOA de comissão por receber'
        WHERE v_com_pend > 0
      ) t
    )
  );
END;
$$;

-- pesquisar_colaboradores (0043)
CREATE OR REPLACE FUNCTION public.pesquisar_colaboradores(
  p_texto      text DEFAULT NULL,
  p_provincia  uuid DEFAULT NULL,
  p_municipio  text DEFAULT NULL,
  p_estado     text DEFAULT NULL,   -- 'ativos' | 'inativos' | NULL
  p_ordem      text DEFAULT NULL    -- 'nome' | 'vendas' | 'clientes' | 'comissao' | 'meta'
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_texto  text := NULLIF(btrim(COALESCE(p_texto, '')), '');
  v_digitos text := regexp_replace(COALESCE(p_texto, ''), '[^0-9]', '', 'g');
  v_prov   uuid := CASE
                     WHEN public.is_national() THEN p_provincia
                     ELSE public.my_province()
                   END;
  v_mes    date := public.periodo_inicio()::date;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão pode pesquisar colaboradores' USING ERRCODE = '42501';
  END IF;

  RETURN COALESCE((
    SELECT jsonb_agg(t ORDER BY
      CASE p_ordem
        WHEN 'vendas'   THEN t.vendas_valor
        WHEN 'clientes' THEN t.clientes::numeric
        WHEN 'comissao' THEN t.comissao_total
        WHEN 'meta'     THEN t.meta_pct
      END DESC NULLS LAST,
      t.nome ASC
    )
    FROM (
      SELECT
        p.id,
        p.full_name  AS nome,
        p.referencia,
        p.avatar_url,
        p.phone,
        p.is_active,
        p.created_at,
        p.provincia_id,
        pr.nome      AS provincia,
        pr.codigo    AS provincia_codigo,
        sp.municipio,
        sp.bi_number,
        sp.job_title,
        sp.category,
        sp.commission_rate,
        COALESCE(cl.total, 0)  AS clientes,
        COALESCE(cl.ativos, 0) AS clientes_ativos,
        COALESCE(v.qtd, 0)     AS vendas_count,
        COALESCE(v.valor, 0)   AS vendas_valor,
        COALESCE(cm.total, 0)  AS comissao_total,
        COALESCE(cm.pendente, 0) AS comissao_pendente,
        COALESCE(m.alvo, 0)    AS meta_valor,
        CASE WHEN COALESCE(m.alvo, 0) > 0
             THEN round(COALESCE(v.valor, 0) / m.alvo * 100, 2)
             ELSE 0 END        AS meta_pct
      FROM public.profiles p
      LEFT JOIN public.seller_profiles sp ON sp.id = p.id
      LEFT JOIN public.provincias pr      ON pr.id = p.provincia_id
      LEFT JOIN LATERAL (
        SELECT COUNT(*) AS total, COUNT(*) FILTER (WHERE sc.is_active) AS ativos
        FROM public.seller_customers sc WHERE sc.seller_id = p.id
      ) cl ON true
      LEFT JOIN LATERAL (
        SELECT COUNT(*) AS qtd, SUM(s.total_amount) AS valor
        FROM public.vendas_validadas s
        WHERE s.seller_id = p.id AND s.status <> 'cancelled'
      ) v ON true
      LEFT JOIN LATERAL (
        SELECT SUM(c.amount) AS total,
               SUM(c.amount) FILTER (WHERE c.status = 'pending') AS pendente
        FROM public.sale_commissions c
        WHERE c.seller_id = p.id AND c.status <> 'cancelled'
      ) cm ON true
      LEFT JOIN LATERAL (
        SELECT g.target_amount AS alvo
        FROM public.sales_goals g
        WHERE g.seller_id = p.id AND v_mes BETWEEN g.period_start AND g.period_end
        ORDER BY g.period_start DESC LIMIT 1
      ) m ON true
      WHERE p.role = 'seller'
        AND (v_prov IS NULL OR p.provincia_id = v_prov)
        AND (p_municipio IS NULL OR btrim(p_municipio) = '' OR sp.municipio = p_municipio)
        AND (p_estado IS NULL OR p_estado = ''
             OR (p_estado = 'ativos'   AND p.is_active)
             OR (p_estado = 'inativos' AND NOT p.is_active))
        AND (
          v_texto IS NULL
          OR p.referencia ILIKE '%' || v_texto || '%'
          OR p.full_name  ILIKE '%' || v_texto || '%'
          OR sp.bi_number ILIKE '%' || v_texto || '%'
          OR (length(v_digitos) >= 3 AND regexp_replace(COALESCE(p.phone, ''), '[^0-9]', '', 'g') LIKE '%' || v_digitos || '%')
        )
    ) t
  ), '[]'::jsonb);
END;
$$;

-- colaboradores_overview (0043)
CREATE OR REPLACE FUNCTION public.colaboradores_overview(
  p_from timestamptz DEFAULT NULL,
  p_to   timestamptz DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_from timestamptz := COALESCE(p_from, public.periodo_inicio());
  v_to   timestamptz := COALESCE(p_to, now());
  v_prov uuid := CASE WHEN public.is_national() THEN NULL ELSE public.my_province() END;
  v_mes  date := public.periodo_inicio()::date;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão pode ver a rede' USING ERRCODE = '42501';
  END IF;

  RETURN jsonb_build_object(
    'period_from', v_from,
    'period_to', v_to,
    'scope', CASE WHEN v_prov IS NULL THEN 'nacional' ELSE 'provincial' END,
    'totais', jsonb_build_object(
      'colaboradores', (
        SELECT COUNT(*) FROM public.profiles p
        WHERE p.role = 'seller' AND (v_prov IS NULL OR p.provincia_id = v_prov)
      ),
      'colaboradores_ativos', (
        SELECT COUNT(*) FROM public.profiles p
        WHERE p.role = 'seller' AND p.is_active AND (v_prov IS NULL OR p.provincia_id = v_prov)
      ),
      'colaboradores_inativos', (
        SELECT COUNT(*) FROM public.profiles p
        WHERE p.role = 'seller' AND NOT p.is_active AND (v_prov IS NULL OR p.provincia_id = v_prov)
      ),
      'clientes', (
        SELECT COUNT(*) FROM public.profiles p
        WHERE p.role = 'customer' AND (v_prov IS NULL OR p.provincia_id = v_prov)
      ),
      'vendas_count', (
        SELECT COUNT(*) FROM public.vendas_validadas s
        WHERE s.status <> 'cancelled' AND s.created_at BETWEEN v_from AND v_to
          AND (v_prov IS NULL OR s.provincia_id = v_prov)
      ),
      'vendas_valor', (
        SELECT COALESCE(SUM(s.total_amount), 0) FROM public.vendas_validadas s
        WHERE s.status <> 'cancelled' AND s.created_at BETWEEN v_from AND v_to
          AND (v_prov IS NULL OR s.provincia_id = v_prov)
      ),
      'comissao_gerada', (
        SELECT COALESCE(SUM(c.amount), 0) FROM public.sale_commissions c
        WHERE c.status <> 'cancelled' AND c.created_at BETWEEN v_from AND v_to
          AND (v_prov IS NULL OR c.provincia_id = v_prov)
      ),
      'comissao_paga', (
        SELECT COALESCE(SUM(c.amount), 0) FROM public.sale_commissions c
        WHERE c.status = 'paid'
          AND (v_prov IS NULL OR c.provincia_id = v_prov)
      ),
      'comissao_pendente', (
        SELECT COALESCE(SUM(c.amount), 0) FROM public.sale_commissions c
        WHERE c.status = 'pending'
          AND (v_prov IS NULL OR c.provincia_id = v_prov)
      ),
      'metas_atingidas', (
        SELECT COUNT(*) FROM (
          SELECT g.seller_id, g.target_amount
          FROM public.sales_goals g
          WHERE g.seller_id IS NOT NULL
            AND v_mes BETWEEN g.period_start AND g.period_end
            AND (v_prov IS NULL OR EXISTS (
              SELECT 1 FROM public.profiles p
              WHERE p.id = g.seller_id AND p.provincia_id = v_prov))
        ) g
        WHERE g.target_amount > 0 AND COALESCE((
          SELECT SUM(s.total_amount) FROM public.vendas_validadas s
          WHERE s.seller_id = g.seller_id AND s.status <> 'cancelled'
            AND s.created_at BETWEEN v_from AND v_to
        ), 0) >= g.target_amount
      ),
      'metas_em_curso', (
        SELECT COUNT(*) FROM public.sales_goals g
        WHERE g.seller_id IS NOT NULL
          AND v_mes BETWEEN g.period_start AND g.period_end
          AND (v_prov IS NULL OR EXISTS (
            SELECT 1 FROM public.profiles p
            WHERE p.id = g.seller_id AND p.provincia_id = v_prov))
      )
    ),
    'provincias', (
      SELECT COALESCE(jsonb_agg(t ORDER BY t.vendas_valor DESC), '[]'::jsonb)
      FROM (
        SELECT
          pr.id, pr.nome, pr.codigo,
          (SELECT COUNT(*) FROM public.profiles p
           WHERE p.role = 'seller' AND p.provincia_id = pr.id) AS colaboradores,
          (SELECT COUNT(*) FROM public.profiles p
           WHERE p.role = 'seller' AND p.is_active AND p.provincia_id = pr.id) AS colaboradores_ativos,
          (SELECT COUNT(*) FROM public.profiles p
           WHERE p.role = 'customer' AND p.provincia_id = pr.id) AS clientes,
          (SELECT COUNT(*) FROM public.vendas_validadas s
           WHERE s.provincia_id = pr.id AND s.status <> 'cancelled'
             AND s.created_at BETWEEN v_from AND v_to) AS vendas_count,
          COALESCE((SELECT SUM(s.total_amount) FROM public.vendas_validadas s
           WHERE s.provincia_id = pr.id AND s.status <> 'cancelled'
             AND s.created_at BETWEEN v_from AND v_to), 0) AS vendas_valor,
          COALESCE((SELECT SUM(c.amount) FROM public.sale_commissions c
           WHERE c.provincia_id = pr.id AND c.status <> 'cancelled'), 0) AS comissao,
          COALESCE((SELECT SUM(c.amount) FROM public.sale_commissions c
           WHERE c.provincia_id = pr.id AND c.status = 'pending'), 0) AS comissao_pendente
        FROM public.provincias pr
        WHERE pr.is_active AND (v_prov IS NULL OR pr.id = v_prov)
      ) t
    ),
    'ranking', (
      SELECT COALESCE(jsonb_agg(t), '[]'::jsonb)
      FROM (
        SELECT p.id, p.full_name AS nome, p.referencia, p.avatar_url,
               pr.nome AS provincia,
               COALESCE(SUM(s.total_amount), 0) AS vendas_valor,
               COUNT(s.id) AS vendas_count,
               COALESCE(SUM(c.amount) FILTER (WHERE c.status <> 'cancelled'), 0) AS comissao
        FROM public.profiles p
        LEFT JOIN public.provincias pr ON pr.id = p.provincia_id
        LEFT JOIN public.vendas_validadas s
          ON s.seller_id = p.id AND s.status <> 'cancelled'
         AND s.created_at BETWEEN v_from AND v_to
        LEFT JOIN public.sale_commissions c ON c.sale_id = s.id
        WHERE p.role = 'seller' AND p.is_active
          AND (v_prov IS NULL OR p.provincia_id = v_prov)
        GROUP BY p.id, p.full_name, p.referencia, p.avatar_url, pr.nome
        ORDER BY COALESCE(SUM(s.total_amount), 0) DESC, p.full_name
        LIMIT 10
      ) t
    )
  );
END;
$$;


-- -----------------------------------------------------------------------------
-- 7. A FILA DA GESTÃO TAMBÉM MOSTRA A PERCENTAGEM DA VENDA
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.vendas_gestao(
  p_estado  text DEFAULT NULL,
  p_seller  uuid DEFAULT NULL,
  p_limite  int  DEFAULT 200
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_prov uuid := CASE WHEN public.is_national() THEN NULL ELSE public.my_province() END;
  v_lim  int  := LEAST(GREATEST(COALESCE(p_limite, 200), 1), 1000);
  v_est  text := CASE
    WHEN p_estado IN ('por_validar', 'pendente_validacao', 'validada',
                      'pendente_pagamento', 'pago', 'rejeitada',
                      'pendente', 'pagas') THEN p_estado
    ELSE NULL END;
  v_out  jsonb;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão vê as vendas da rede' USING ERRCODE = '42501';
  END IF;

  WITH base AS (
    SELECT s.id, s.reference, s.total_amount, s.payment_status, s.status,
           s.estado_venda, s.created_at, s.payment_method,
           s.payment_confirmed_at, s.validada_em, s.rejeitada_em,
           s.motivo_rejeicao, s.seller_id,
           s.taxa_comissao_manual,
           COALESCE(c.rate, public.taxa_comissao_efetiva_em(s.seller_id, s.created_at)) AS taxa,
           COALESCE(c.amount, 0) AS comissao,
           COALESCE(c.status::text, 'sem comissão') AS comissao_status,
           p.full_name  AS seller_nome,
           p.phone      AS seller_telefone,
           cb.full_name AS confirmado_por,
           vb.full_name AS validada_por,
           rj.full_name AS rejeitada_por,
           COALESCE(s.provincia_id, p.provincia_id) AS prov,
           (SELECT count(*) FROM public.sale_items si WHERE si.sale_id = s.id) AS linhas,
           (SELECT count(*) FROM public.sale_events ev WHERE ev.sale_id = s.id) AS eventos
    FROM public.sales s
    JOIN public.profiles p ON p.id = s.seller_id
    LEFT JOIN public.sale_commissions c ON c.sale_id = s.id
    LEFT JOIN public.profiles cb ON cb.id = s.payment_confirmed_by
    LEFT JOIN public.profiles vb ON vb.id = s.validada_por
    LEFT JOIN public.profiles rj ON rj.id = s.rejeitada_por
    WHERE (v_prov IS NULL OR COALESCE(s.provincia_id, p.provincia_id) = v_prov)
      AND (p_seller IS NULL OR s.seller_id = p_seller)
  ),
  filtrado AS (
    SELECT * FROM base
    WHERE v_est IS NULL
       OR (v_est IN ('por_validar', 'pendente_validacao') AND estado_venda = 'pendente_validacao')
       OR (v_est = 'validada' AND estado_venda = 'validada')
       OR (v_est = 'pendente_pagamento' AND estado_venda = 'pendente_pagamento')
       OR (v_est IN ('pago', 'pagas') AND estado_venda = 'pago')
       OR (v_est = 'rejeitada' AND estado_venda = 'rejeitada')
       OR (v_est = 'pendente' AND estado_venda IN ('validada', 'pendente_pagamento'))
  )
  SELECT jsonb_build_object(
    'scope', CASE WHEN v_prov IS NULL THEN 'nacional' ELSE 'provincial' END,
    'totais', jsonb_build_object(
      'vendas', (SELECT count(*) FROM base),
      'valor', (SELECT COALESCE(SUM(total_amount), 0) FROM base),
      'por_validar', (SELECT count(*) FROM base WHERE estado_venda = 'pendente_validacao'),
      'valor_por_validar', (SELECT COALESCE(SUM(total_amount), 0) FROM base WHERE estado_venda = 'pendente_validacao'),
      'validadas', (SELECT count(*) FROM base WHERE estado_venda = 'validada'),
      'valor_validada', (SELECT COALESCE(SUM(total_amount), 0) FROM base WHERE estado_venda = 'validada'),
      'pendentes', (SELECT count(*) FROM base WHERE estado_venda IN ('validada', 'pendente_pagamento')),
      'valor_pendente', (SELECT COALESCE(SUM(total_amount), 0) FROM base WHERE estado_venda IN ('validada', 'pendente_pagamento')),
      'pagas', (SELECT count(*) FROM base WHERE estado_venda = 'pago'),
      'valor_pago', (SELECT COALESCE(SUM(total_amount), 0) FROM base WHERE estado_venda = 'pago'),
      'rejeitadas', (SELECT count(*) FROM base WHERE estado_venda = 'rejeitada')
    ),
    'linhas', COALESCE((
      SELECT jsonb_agg(t ORDER BY t.created_at DESC)
      FROM (
        SELECT id, reference, total_amount, payment_status::text AS payment_status,
               status::text AS status, estado_venda, created_at, payment_method,
               payment_confirmed_at, validada_em, rejeitada_em, motivo_rejeicao,
               seller_id, seller_nome, seller_telefone,
               confirmado_por, validada_por, rejeitada_por, linhas, eventos,
               taxa_comissao_manual, taxa, comissao, comissao_status
        FROM filtrado ORDER BY created_at DESC LIMIT v_lim
      ) t
    ), '[]'::jsonb)
  ) INTO v_out;

  RETURN v_out;
END;
$$;


-- -----------------------------------------------------------------------------
-- 8. PERMISSÕES
-- -----------------------------------------------------------------------------
GRANT SELECT ON public.comissao_ciclos TO authenticated;
GRANT EXECUTE ON FUNCTION public.ciclo_dia_inicio()                TO authenticated, anon;
GRANT EXECUTE ON FUNCTION public.taxa_ciclo_padrao()               TO authenticated, anon;
GRANT EXECUTE ON FUNCTION public.ciclo_inicio(date)                TO authenticated, anon;
GRANT EXECUTE ON FUNCTION public.ciclo_fim(date)                   TO authenticated, anon;
GRANT EXECUTE ON FUNCTION public.ciclo_renovacao_ativa(date)       TO authenticated, anon;
GRANT EXECUTE ON FUNCTION public.periodo_inicio(timestamptz)       TO authenticated, anon;
GRANT EXECUTE ON FUNCTION public.periodo_fim(date)                 TO authenticated, anon;
GRANT EXECUTE ON FUNCTION public.ciclo_atual()                     TO authenticated, anon;
GRANT EXECUTE ON FUNCTION public.taxa_comissao_efetiva_em(uuid, timestamptz) TO authenticated;
GRANT EXECUTE ON FUNCTION public.definir_taxa_venda(uuid, numeric, text)  TO authenticated;
