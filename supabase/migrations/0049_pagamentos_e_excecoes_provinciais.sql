-- =============================================================================
-- 0049 — PAGAMENTOS, EXCEPÇÕES PROVINCIAIS E VALIDAÇÃO MANUAL
-- =============================================================================
-- Evolui a 0048 sem apagar nada.
--
-- Regras implementadas:
--   1. Luanda e Uíge: PAGAMENTO_COMBINADO; o representante contacta o cliente.
--      Nunca se escreve «pago» só porque a encomenda foi entregue.
--   2. Outras províncias: pagamento antecipado. A encomenda só avança para
--      preparação depois de PAGO_CONFIRMADO pela gestão, com valor validado.
--   3. Clientes autorizados: dispensa individual, com responsável, validade,
--      histórico e província opcional — nunca é o simples facto de ter conta.
--   4. Comprovativos privados, validados no servidor e revistos manualmente.
--   5. Financeiro e logístico são estados independentes.
--
-- Idempotente. Não altera preços, produtos nem stock.
-- =============================================================================

-- ------------------------------------------------------------ 1. ESTADOS
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'financial_status') THEN
    CREATE TYPE public.financial_status AS ENUM (
      'AGUARDA_PAGAMENTO',
      'COMPROVATIVO_ENVIADO',
      'EM_VALIDACAO',
      'PAGO_CONFIRMADO',
      'PAGAMENTO_REJEITADO',
      'PAGAMENTO_DISPENSADO',
      'PAGAMENTO_COMBINADO'
    );
  END IF;
END $$;

-- ------------------------------------------------- 2. POLÍTICA PROVINCIAL
CREATE TABLE IF NOT EXISTS public.politicas_pagamento_provincia (
  provincia_id uuid PRIMARY KEY REFERENCES public.provincias(id) ON DELETE CASCADE,
  politica text NOT NULL DEFAULT 'antecipado'
    CHECK (politica IN ('antecipado', 'combinado')),
  updated_by uuid REFERENCES auth.users(id),
  updated_at timestamptz NOT NULL DEFAULT now()
);

-- Semente apenas uma vez: uma alteração feita pela gestão não é apagada por
-- voltar a correr a migração.
INSERT INTO public.politicas_pagamento_provincia (provincia_id, politica)
SELECT p.id, CASE WHEN p.codigo IN ('LDA', 'UIG') THEN 'combinado' ELSE 'antecipado' END
FROM public.provincias p
ON CONFLICT (provincia_id) DO NOTHING;

-- ------------------------------------------------- 3. AUTORIZAÇÕES
CREATE TABLE IF NOT EXISTS public.cliente_pagamento_autorizacoes (
  id                    uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  customer_id           uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  is_active             boolean NOT NULL DEFAULT true,
  modalidade_permitida  text NOT NULL DEFAULT 'pagamento_combinado'
    CHECK (modalidade_permitida = 'pagamento_combinado'),
  provincia_id          uuid REFERENCES public.provincias(id),
  valida_ate            timestamptz,
  observacao            text,
  concedida_por         uuid REFERENCES auth.users(id),
  concedida_em          timestamptz NOT NULL DEFAULT now(),
  revogada_por          uuid REFERENCES auth.users(id),
  revogada_em           timestamptz,
  motivo_revogacao      text,
  created_at            timestamptz NOT NULL DEFAULT now(),
  updated_at            timestamptz NOT NULL DEFAULT now()
);

CREATE UNIQUE INDEX IF NOT EXISTS cliente_pagamento_autorizacoes_activa_unica
  ON public.cliente_pagamento_autorizacoes (customer_id) WHERE is_active;
CREATE INDEX IF NOT EXISTS idx_cliente_pagamento_autorizacoes_cliente
  ON public.cliente_pagamento_autorizacoes (customer_id, concedida_em DESC);

COMMENT ON TABLE public.cliente_pagamento_autorizacoes IS
  'Dispensa individual de pagamento antecipado. Uma conta de cliente NÃO é autorização.';

-- ------------------------------------------------- 4. COLUNAS DA ENCOMENDA
ALTER TABLE public.orders
  ADD COLUMN IF NOT EXISTS financial_status public.financial_status
    NOT NULL DEFAULT 'AGUARDA_PAGAMENTO',
  ADD COLUMN IF NOT EXISTS payment_policy text NOT NULL DEFAULT 'pagamento_antecipado'
    CHECK (payment_policy IN ('pagamento_antecipado', 'pagamento_combinado')),
  ADD COLUMN IF NOT EXISTS payment_mode text NOT NULL DEFAULT 'TRANSFERENCIA_BANCARIA_EXPRESS'
    CHECK (payment_mode IN ('TRANSFERENCIA_BANCARIA_EXPRESS', 'PAGAMENTO_COM_REPRESENTANTE')),
  ADD COLUMN IF NOT EXISTS payment_exception_source text
    CHECK (payment_exception_source IN ('territorio', 'autorizacao_individual', 'historico')),
  ADD COLUMN IF NOT EXISTS payment_authorization_id uuid,
  ADD COLUMN IF NOT EXISTS payment_authorized_by uuid REFERENCES auth.users(id),
  ADD COLUMN IF NOT EXISTS payment_authorized_at timestamptz,
  ADD COLUMN IF NOT EXISTS assigned_representative_id uuid REFERENCES auth.users(id),
  ADD COLUMN IF NOT EXISTS financial_updated_by uuid REFERENCES auth.users(id),
  ADD COLUMN IF NOT EXISTS financial_updated_at timestamptz,
  ADD COLUMN IF NOT EXISTS payment_validated_amount numeric(12,2),
  ADD COLUMN IF NOT EXISTS payment_validated_by uuid REFERENCES auth.users(id),
  ADD COLUMN IF NOT EXISTS payment_validated_at timestamptz,
  ADD COLUMN IF NOT EXISTS payment_rejection_reason text,
  ADD COLUMN IF NOT EXISTS total_confirmacao_pendente boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS total_confirmado_por uuid REFERENCES auth.users(id),
  ADD COLUMN IF NOT EXISTS total_confirmado_em timestamptz,
  ADD COLUMN IF NOT EXISTS total_no_segundo_confirmado numeric(12,2);

CREATE INDEX IF NOT EXISTS idx_orders_financeiro
  ON public.orders (financial_status, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_orders_autorizacao
  ON public.orders (payment_authorization_id) WHERE payment_authorization_id IS NOT NULL;

-- ------------------------------------------------- 5. COMPROVATIVOS
CREATE TABLE IF NOT EXISTS public.order_payment_proofs (
  id                uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  order_id          uuid NOT NULL REFERENCES public.orders(id) ON DELETE CASCADE,
  customer_id       uuid NOT NULL REFERENCES auth.users(id),
  storage_path      text NOT NULL UNIQUE,
  file_name         text NOT NULL,
  file_type         text NOT NULL,
  file_size         bigint NOT NULL CHECK (file_size > 0 AND file_size <= 10485760),
  sha256            text,
  status            text NOT NULL DEFAULT 'enviado'
    CHECK (status IN ('enviado', 'em_validacao', 'aprovado', 'rejeitado', 'substituido')),
  rejection_reason  text,
  submitted_at      timestamptz NOT NULL DEFAULT now(),
  reviewed_by       uuid REFERENCES auth.users(id),
  reviewed_at       timestamptz,
  validated_amount  numeric(12,2),
  created_at        timestamptz NOT NULL DEFAULT now(),
  updated_at        timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_order_payment_proofs_order
  ON public.order_payment_proofs (order_id, submitted_at DESC);

ALTER TABLE public.orders
  ADD COLUMN IF NOT EXISTS payment_proof_id uuid REFERENCES public.order_payment_proofs(id);

COMMENT ON COLUMN public.orders.financial_status IS
  'Estado financeiro, independente de orders.status (logística). Nunca é inferido da entrega.';
COMMENT ON COLUMN public.orders.total_confirmacao_pendente IS
  'true quando a taxa alterou o total depois da encomenda; bloqueia a preparação até o cliente confirmar.';

-- ------------------------------------------------- 6. DADOS BANCÁRIOS
INSERT INTO public.platform_settings (key, value)
VALUES
  ('pagamento_express', '"927 991 441"'::jsonb),
  ('pagamento_iban', '"0055.0000.2788.5146.1014.5"'::jsonb),
  ('pagamento_titular', '"Embaixador Wilson dos Santos Alvaro Tomás"'::jsonb)
ON CONFLICT (key) DO NOTHING;

CREATE OR REPLACE FUNCTION public.dados_pagamento_inuka()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_express text;
  v_iban    text;
  v_titular text;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'É necessário iniciar sessão' USING ERRCODE = '28000';
  END IF;

  SELECT value #>> '{}' INTO v_express
    FROM public.platform_settings WHERE key = 'pagamento_express';
  SELECT value #>> '{}' INTO v_iban
    FROM public.platform_settings WHERE key = 'pagamento_iban';
  SELECT value #>> '{}' INTO v_titular
    FROM public.platform_settings WHERE key = 'pagamento_titular';

  RETURN jsonb_build_object(
    'express', COALESCE(v_express, '927 991 441'),
    'iban', COALESCE(v_iban, '0055.0000.2788.5146.1014.5'),
    'titular', COALESCE(v_titular, 'Embaixador Wilson dos Santos Alvaro Tomás'),
    'instrucoes',
      'Após efectuar a transferência, carregue o comprovativo e clique em JÁ EFECTUEI O PAGAMENTO. ' ||
      'A equipa INUKA verificará manualmente a operação. A encomenda só avançará para preparação após validação.'
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.definir_dados_pagamento(
  p_express text,
  p_iban text,
  p_titular text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
BEGIN
  IF NOT public.is_owner() THEN
    RAISE EXCEPTION 'Só o Gestor Máximo altera os dados bancários' USING ERRCODE = '42501';
  END IF;
  IF COALESCE(btrim(p_express), '') = '' OR COALESCE(btrim(p_iban), '') = ''
     OR COALESCE(btrim(p_titular), '') = '' THEN
    RAISE EXCEPTION 'Express, IBAN e titular são obrigatórios' USING ERRCODE = '22023';
  END IF;

  INSERT INTO public.platform_settings (key, value, updated_by, updated_at)
  VALUES
    ('pagamento_express', to_jsonb(btrim(p_express)), auth.uid(), now()),
    ('pagamento_iban', to_jsonb(btrim(p_iban)), auth.uid(), now()),
    ('pagamento_titular', to_jsonb(btrim(p_titular)), auth.uid(), now())
  ON CONFLICT (key) DO UPDATE
    SET value = EXCLUDED.value, updated_by = EXCLUDED.updated_by, updated_at = now();

  INSERT INTO public.audit_logs (user_id, action, entity, entity_id, new_data)
  VALUES (auth.uid(), 'pagamento.dados', 'platform_settings', NULL,
          jsonb_build_object('express', btrim(p_express), 'iban', btrim(p_iban), 'titular', btrim(p_titular)));

  RETURN public.dados_pagamento_inuka();
END;
$$;

-- ------------------------------------------------- 7. POLÍTICA EFETIVA
CREATE OR REPLACE FUNCTION public.politica_pagamento(p_cliente uuid, p_provincia uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_politica text;
  v_aut      public.cliente_pagamento_autorizacoes;
BEGIN
  SELECT pp.politica INTO v_politica
    FROM public.politicas_pagamento_provincia pp
   WHERE pp.provincia_id = p_provincia;
  v_politica := COALESCE(v_politica, 'antecipado');

  -- Excepção territorial: Luanda e Uíge. É automática e não depende de conta.
  IF v_politica = 'combinado' THEN
    RETURN jsonb_build_object(
      'politica', 'pagamento_combinado',
      'modalidade', 'PAGAMENTO_COM_REPRESENTANTE',
      'financeiro', 'PAGAMENTO_COMBINADO',
      'origem', 'territorio',
      'autorizacao_id', NULL,
      'concedida_por', NULL,
      'concedida_em', NULL
    );
  END IF;

  -- Excepção individual: apenas autorização explícita, activa e não expirada.
  SELECT a.* INTO v_aut
    FROM public.cliente_pagamento_autorizacoes a
   WHERE a.customer_id = p_cliente
     AND a.is_active
     AND a.modalidade_permitida = 'pagamento_combinado'
     AND (a.valida_ate IS NULL OR a.valida_ate > now())
     AND (a.provincia_id IS NULL OR a.provincia_id = p_provincia)
   ORDER BY a.concedida_em DESC
   LIMIT 1;

  IF FOUND THEN
    RETURN jsonb_build_object(
      'politica', 'pagamento_combinado',
      'modalidade', 'PAGAMENTO_COM_REPRESENTANTE',
      'financeiro', 'PAGAMENTO_DISPENSADO',
      'origem', 'autorizacao_individual',
      'autorizacao_id', v_aut.id,
      'concedida_por', v_aut.concedida_por,
      'concedida_em', v_aut.concedida_em,
      'valida_ate', v_aut.valida_ate
    );
  END IF;

  RETURN jsonb_build_object(
    'politica', 'pagamento_antecipado',
    'modalidade', 'TRANSFERENCIA_BANCARIA_EXPRESS',
    'financeiro', 'AGUARDA_PAGAMENTO',
    'origem', NULL,
    'autorizacao_id', NULL,
    'concedida_por', NULL,
    'concedida_em', NULL
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.definir_politica_pagamento_provincia(
  p_provincia_id uuid,
  p_politica text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE v_antes text;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'É necessário iniciar sessão' USING ERRCODE = '28000';
  END IF;
  IF NOT public.can_manage_province(p_provincia_id) THEN
    RAISE EXCEPTION 'Sem permissão para alterar esta província' USING ERRCODE = '42501';
  END IF;
  IF p_politica NOT IN ('antecipado', 'combinado') THEN
    RAISE EXCEPTION 'Política inválida' USING ERRCODE = '22023';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.provincias WHERE id = p_provincia_id) THEN
    RAISE EXCEPTION 'Província inexistente' USING ERRCODE = '22023';
  END IF;

  SELECT politica INTO v_antes FROM public.politicas_pagamento_provincia
   WHERE provincia_id = p_provincia_id;

  INSERT INTO public.politicas_pagamento_provincia (provincia_id, politica, updated_by, updated_at)
  VALUES (p_provincia_id, p_politica, auth.uid(), now())
  ON CONFLICT (provincia_id) DO UPDATE
    SET politica = EXCLUDED.politica, updated_by = EXCLUDED.updated_by, updated_at = now();

  INSERT INTO public.audit_logs (user_id, action, entity, entity_id, old_data, new_data)
  VALUES (auth.uid(), 'pagamento.politica', 'provincias', p_provincia_id,
          jsonb_build_object('politica', v_antes), jsonb_build_object('politica', p_politica));

  RETURN jsonb_build_object('provincia_id', p_provincia_id, 'politica', p_politica);
END;
$$;

-- ------------------------------------------------- 8. AUTORIZAÇÃO INDIVIDUAL
CREATE OR REPLACE FUNCTION public.autorizar_pagamento_combinado(
  p_customer_id uuid,
  p_valida_ate timestamptz DEFAULT NULL,
  p_provincia_id uuid DEFAULT NULL,
  p_observacao text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_cliente public.profiles;
  v_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'É necessário iniciar sessão' USING ERRCODE = '28000';
  END IF;
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Só a gestão concede autorizações comerciais' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_cliente FROM public.profiles WHERE id = p_customer_id AND role = 'customer';
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Cliente inexistente' USING ERRCODE = '22023';
  END IF;
  IF NOT public.can_manage_province(v_cliente.provincia_id)
     AND NOT public.is_owner() THEN
    RAISE EXCEPTION 'Cliente de outra província' USING ERRCODE = '42501';
  END IF;
  IF p_provincia_id IS NOT NULL AND NOT public.can_manage_province(p_provincia_id) THEN
    RAISE EXCEPTION 'Sem permissão sobre a província da autorização' USING ERRCODE = '42501';
  END IF;
  IF p_valida_ate IS NOT NULL AND p_valida_ate <= now() THEN
    RAISE EXCEPTION 'A validade tem de ser futura' USING ERRCODE = '22023';
  END IF;

  UPDATE public.cliente_pagamento_autorizacoes a
     SET is_active = false,
         revogada_por = auth.uid(),
         revogada_em = now(),
         motivo_revogacao = 'Substituída por nova autorização',
         updated_at = now()
   WHERE a.customer_id = p_customer_id AND a.is_active;

  INSERT INTO public.cliente_pagamento_autorizacoes (
    customer_id, is_active, modalidade_permitida, provincia_id, valida_ate,
    observacao, concedida_por, concedida_em
  ) VALUES (
    p_customer_id, true, 'pagamento_combinado', p_provincia_id, p_valida_ate,
    NULLIF(btrim(p_observacao), ''), auth.uid(), now()
  ) RETURNING id INTO v_id;

  INSERT INTO public.audit_logs (user_id, action, entity, entity_id, new_data)
  VALUES (auth.uid(), 'pagamento.autorizacao.concedida', 'cliente_pagamento_autorizacoes', v_id,
          jsonb_build_object('cliente_id', p_customer_id, 'valida_ate', p_valida_ate,
                             'provincia_id', p_provincia_id, 'observacao', p_observacao));

  INSERT INTO public.notifications (user_id, type, title, body, data)
  VALUES (p_customer_id, 'pagamento', 'Pagamento combinado autorizado',
          'A gestão INUKA autorizou o pagamento combinado nas suas encomendas.',
          jsonb_build_object('autorizacao_id', v_id, 'concedida_por', auth.uid()));

  RETURN jsonb_build_object('id', v_id, 'customer_id', p_customer_id, 'activa', true);
END;
$$;

CREATE OR REPLACE FUNCTION public.revogar_autorizacao_pagamento(
  p_customer_id uuid,
  p_motivo text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE v_cliente public.profiles; v_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'É necessário iniciar sessão' USING ERRCODE = '28000';
  END IF;
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Só a gestão revoga autorizações comerciais' USING ERRCODE = '42501';
  END IF;
  IF COALESCE(btrim(p_motivo), '') = '' THEN
    RAISE EXCEPTION 'Indique o motivo da revogação' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_cliente FROM public.profiles WHERE id = p_customer_id;
  IF NOT FOUND OR (NOT public.can_manage_province(v_cliente.provincia_id) AND NOT public.is_owner()) THEN
    RAISE EXCEPTION 'Cliente de outra província' USING ERRCODE = '42501';
  END IF;

  UPDATE public.cliente_pagamento_autorizacoes a
     SET is_active = false,
         revogada_por = auth.uid(),
         revogada_em = now(),
         motivo_revogacao = btrim(p_motivo),
         updated_at = now()
   WHERE a.customer_id = p_customer_id AND a.is_active
  RETURNING id INTO v_id;

  IF v_id IS NULL THEN
    RETURN jsonb_build_object('alterado', false);
  END IF;

  INSERT INTO public.audit_logs (user_id, action, entity, entity_id, new_data)
  VALUES (auth.uid(), 'pagamento.autorizacao.revogada', 'cliente_pagamento_autorizacoes', v_id,
          jsonb_build_object('cliente_id', p_customer_id, 'motivo', btrim(p_motivo)));

  INSERT INTO public.notifications (user_id, type, title, body, data)
  VALUES (p_customer_id, 'pagamento', 'Autorização de pagamento revogada',
          'A autorização de pagamento combinado foi revogada. Confirme os dados antes de encomendar.',
          jsonb_build_object('autorizacao_id', v_id, 'motivo', btrim(p_motivo)));

  RETURN jsonb_build_object('alterado', true, 'id', v_id);
END;
$$;

-- ------------------------------------------------- 9. APLICAR POLÍTICA AO INSERT
CREATE OR REPLACE FUNCTION public.aplicar_politica_pagamento_orders()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE v_pol jsonb;
BEGIN
  IF TG_OP = 'INSERT' THEN
    v_pol := public.politica_pagamento(
      NEW.customer_id,
      COALESCE(NEW.delivery_provincia_id, NEW.provincia_id)
    );

    NEW.payment_policy := v_pol->>'politica';
    NEW.payment_mode := v_pol->>'modalidade';
    NEW.financial_status := (v_pol->>'financeiro')::public.financial_status;
    NEW.payment_exception_source := v_pol->>'origem';
    NEW.payment_authorization_id := NULLIF(v_pol->>'autorizacao_id', '')::uuid;
    NEW.payment_authorized_by := NULLIF(v_pol->>'concedida_por', '')::uuid;
    NEW.payment_authorized_at := NULLIF(v_pol->>'concedida_em', '')::timestamptz;
    NEW.financial_updated_at := now();

    -- Pagamento combinado/dispensado NÃO é pagamento recebido.
    IF NEW.financial_status IN ('PAGAMENTO_COMBINADO', 'PAGAMENTO_DISPENSADO') THEN
      NEW.payment_status := 'pending'::public.payment_status;
    END IF;
  ELSE
    -- Uma encomenda antiga ou de outra via continua a ter política definida.
    IF NEW.payment_policy IS DISTINCT FROM OLD.payment_policy
       OR NEW.financial_status IS DISTINCT FROM OLD.financial_status THEN
      NEW.financial_updated_at := now();
      NEW.financial_updated_by := auth.uid();
    END IF;

    IF NEW.status IS DISTINCT FROM OLD.status
       AND NEW.status NOT IN ('cancelled', 'pending', 'confirmed') THEN
      IF OLD.financial_status = 'PAGAMENTO_REJEITADO' THEN
        RAISE EXCEPTION 'O pagamento foi rejeitado. Submeta um novo comprovativo antes de avançar.'
          USING ERRCODE = '22023';
      END IF;
      IF OLD.payment_policy = 'pagamento_antecipado'
         AND OLD.financial_status <> 'PAGO_CONFIRMADO' THEN
        RAISE EXCEPTION 'Confirme o pagamento antes de avançar para preparação'
          USING ERRCODE = '22023';
      END IF;
      IF OLD.total_confirmacao_pendente THEN
        RAISE EXCEPTION 'O cliente tem de confirmar o novo total antes de avançar'
          USING ERRCODE = '22023';
      END IF;
    END IF;

    -- A entrega nunca inventa dinheiro recebido numa política combinada.
    IF NEW.payment_status = 'paid'::public.payment_status
       AND OLD.financial_status IN ('PAGAMENTO_COMBINADO', 'PAGAMENTO_DISPENSADO') THEN
      NEW.payment_status := OLD.payment_status;
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_politica_pagamento_orders ON public.orders;
CREATE TRIGGER trg_politica_pagamento_orders
BEFORE INSERT OR UPDATE ON public.orders
FOR EACH ROW EXECUTE FUNCTION public.aplicar_politica_pagamento_orders();

-- Backfill histórico: só linhas ainda por classificar. Um pagamento antigo
-- registado como `paid` passa a PAGO_CONFIRMADO sem inventar novo responsável.
UPDATE public.orders o
   SET financial_status = 'PAGO_CONFIRMADO'::public.financial_status,
       payment_policy = 'pagamento_antecipado',
       payment_exception_source = 'historico',
       payment_validated_amount = o.total_amount,
       payment_validated_at = o.updated_at,
       financial_updated_at = now()
 WHERE o.financial_status = 'AGUARDA_PAGAMENTO'
   AND o.payment_status = 'paid'::public.payment_status
   AND o.payment_exception_source IS NULL;

UPDATE public.orders o
   SET financial_status = 'PAGAMENTO_COMBINADO'::public.financial_status,
       payment_policy = 'pagamento_combinado',
       payment_mode = 'PAGAMENTO_COM_REPRESENTANTE',
       payment_exception_source = 'territorio',
       financial_updated_at = now()
 WHERE o.financial_status = 'AGUARDA_PAGAMENTO'
   AND o.payment_exception_source IS NULL
   AND COALESCE(o.delivery_provincia_id, o.provincia_id) IN (
     SELECT id FROM public.provincias WHERE codigo IN ('LDA', 'UIG')
   );

-- ------------------------------------------------- 10. SUBMISSÃO DE PROVA
CREATE OR REPLACE FUNCTION public.notificar_gestores_pagamento(
  p_order uuid,
  p_titulo text,
  p_corpo text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE v_prov uuid;
BEGIN
  SELECT COALESCE(o.delivery_provincia_id, o.provincia_id) INTO v_prov
    FROM public.orders o WHERE o.id = p_order;
  IF NOT FOUND THEN RETURN; END IF;

  INSERT INTO public.notifications (user_id, type, title, body, data)
  SELECT p.id, 'pagamento', p_titulo, p_corpo,
         jsonb_build_object(
           'order_id', p_order,
           'reference', (SELECT reference FROM public.orders WHERE id = p_order),
           'tracking_code', (SELECT tracking_code FROM public.orders WHERE id = p_order)
         )
    FROM public.profiles p
   WHERE p.role = 'manager' AND p.is_active
     AND (public.telefone_e_dono(p.phone) OR p.provincia_id = v_prov);
END;
$$;

CREATE OR REPLACE FUNCTION public.submeter_comprovativo(
  p_order_id uuid,
  p_storage_path text,
  p_file_name text,
  p_file_type text,
  p_file_size bigint,
  p_sha256 text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_order public.orders;
  v_ext text;
  v_tipo text;
  v_id uuid;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'É necessário iniciar sessão' USING ERRCODE = '28000';
  END IF;

  SELECT * INTO v_order FROM public.orders WHERE id = p_order_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Encomenda inexistente' USING ERRCODE = '22023';
  END IF;
  IF v_order.customer_id <> auth.uid() THEN
    RAISE EXCEPTION 'Só o cliente da encomenda pode enviar o comprovativo' USING ERRCODE = '42501';
  END IF;
  IF v_order.payment_policy <> 'pagamento_antecipado' THEN
    RAISE EXCEPTION 'Esta encomenda não exige comprovativo' USING ERRCODE = '22023';
  END IF;
  IF v_order.financial_status = 'PAGO_CONFIRMADO' THEN
    RAISE EXCEPTION 'O pagamento desta encomenda já foi confirmado' USING ERRCODE = '22023';
  END IF;
  IF v_order.status IN ('cancelled', 'delivered', 'completed') THEN
    RAISE EXCEPTION 'Esta encomenda já não aceita comprovativos' USING ERRCODE = '22023';
  END IF;

  v_tipo := lower(COALESCE(p_file_type, ''));
  v_ext := lower(COALESCE(p_file_name, ''));
  v_ext := CASE WHEN v_ext LIKE '%.jpeg' THEN 'jpeg'
                WHEN v_ext LIKE '%.jpg' THEN 'jpg'
                WHEN v_ext LIKE '%.png' THEN 'png'
                WHEN v_ext LIKE '%.pdf' THEN 'pdf'
                ELSE '' END;

  IF v_tipo NOT IN ('image/jpeg', 'image/png', 'application/pdf') OR v_ext = '' THEN
    RAISE EXCEPTION 'Aceitamos apenas JPG, JPEG, PNG ou PDF' USING ERRCODE = '22023';
  END IF;
  IF (v_tipo = 'image/png' AND v_ext <> 'png')
     OR (v_tipo = 'application/pdf' AND v_ext <> 'pdf')
     OR (v_tipo = 'image/jpeg' AND v_ext NOT IN ('jpg', 'jpeg')) THEN
    RAISE EXCEPTION 'O tipo do ficheiro não corresponde à extensão' USING ERRCODE = '22023';
  END IF;
  IF p_file_size IS NULL OR p_file_size <= 0 OR p_file_size > 10485760 THEN
    RAISE EXCEPTION 'O comprovativo tem de ter até 10 MB' USING ERRCODE = '22023';
  END IF;
  IF COALESCE(p_storage_path, '') = '' OR split_part(p_storage_path, '/', 1) <> p_order_id::text THEN
    RAISE EXCEPTION 'Caminho do comprovativo inválido' USING ERRCODE = '22023';
  END IF;

  UPDATE public.order_payment_proofs p
     SET status = 'substituido', updated_at = now()
   WHERE p.order_id = p_order_id AND p.status IN ('enviado', 'em_validacao', 'rejeitado');

  INSERT INTO public.order_payment_proofs (
    order_id, customer_id, storage_path, file_name, file_type, file_size, sha256, status
  ) VALUES (
    p_order_id, auth.uid(), p_storage_path, btrim(p_file_name), v_tipo, p_file_size, p_sha256, 'enviado'
  ) RETURNING id INTO v_id;

  UPDATE public.orders o
     SET financial_status = 'COMPROVATIVO_ENVIADO'::public.financial_status,
         payment_proof_id = v_id,
         payment_rejection_reason = NULL,
         financial_updated_by = auth.uid(),
         financial_updated_at = now()
   WHERE o.id = p_order_id;

  INSERT INTO public.audit_logs (user_id, action, entity, entity_id, old_data, new_data)
  VALUES (auth.uid(), 'pagamento.comprovativo.enviado', 'orders', p_order_id,
          jsonb_build_object('financeiro', v_order.financial_status),
          jsonb_build_object('financeiro', 'COMPROVATIVO_ENVIADO', 'comprovativo_id', v_id,
                             'ficheiro', btrim(p_file_name), 'bytes', p_file_size));

  INSERT INTO public.notifications (user_id, type, title, body, data)
  VALUES (v_order.customer_id, 'pagamento', 'Comprovativo recebido',
          format('Recebemos o comprovativo da encomenda %s. A equipa INUKA vai verificar a operação.',
                 COALESCE(v_order.tracking_code, v_order.reference)),
          jsonb_build_object('order_id', p_order_id, 'comprovativo_id', v_id,
                             'financeiro', 'COMPROVATIVO_ENVIADO'));

  PERFORM public.notificar_gestores_pagamento(
    p_order_id, 'Comprovativo para validar',
    format('O cliente %s enviou o comprovativo da encomenda %s.',
           (SELECT full_name FROM public.profiles WHERE id = v_order.customer_id),
           COALESCE(v_order.tracking_code, v_order.reference)));

  RETURN jsonb_build_object('id', v_id, 'status', 'enviado', 'order_id', p_order_id);
END;
$$;

-- ------------------------------------------------- 11. VALIDAÇÃO MANUAL
CREATE OR REPLACE FUNCTION public.iniciar_validacao_pagamento(p_order_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE v_order public.orders;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'É necessário iniciar sessão' USING ERRCODE = '28000'; END IF;
  SELECT * INTO v_order FROM public.orders WHERE id = p_order_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Encomenda inexistente' USING ERRCODE = '22023'; END IF;
  IF NOT public.can_manage_province(v_order.provincia_id) AND NOT public.is_owner() THEN
    RAISE EXCEPTION 'Sem permissão para validar pagamentos desta província' USING ERRCODE = '42501';
  END IF;
  IF v_order.financial_status NOT IN ('COMPROVATIVO_ENVIADO', 'EM_VALIDACAO') THEN
    RAISE EXCEPTION 'Não há comprovativo por validar' USING ERRCODE = '22023';
  END IF;

  UPDATE public.orders o
     SET financial_status = 'EM_VALIDACAO'::public.financial_status,
         financial_updated_by = auth.uid(), financial_updated_at = now()
   WHERE o.id = p_order_id;
  UPDATE public.order_payment_proofs p
     SET status = 'em_validacao', reviewed_by = auth.uid(), reviewed_at = now()
   WHERE p.id = v_order.payment_proof_id;

  INSERT INTO public.audit_logs (user_id, action, entity, entity_id, old_data, new_data)
  VALUES (auth.uid(), 'pagamento.validacao.iniciada', 'orders', p_order_id,
          jsonb_build_object('financeiro', v_order.financial_status),
          jsonb_build_object('financeiro', 'EM_VALIDACAO'));

  RETURN jsonb_build_object('order_id', p_order_id, 'financeiro', 'EM_VALIDACAO');
END;
$$;

CREATE OR REPLACE FUNCTION public.confirmar_pagamento_encomenda(
  p_order_id uuid,
  p_valor numeric,
  p_nota text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE v_order public.orders; v_prova public.order_payment_proofs;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'É necessário iniciar sessão' USING ERRCODE = '28000'; END IF;
  SELECT * INTO v_order FROM public.orders WHERE id = p_order_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Encomenda inexistente' USING ERRCODE = '22023'; END IF;
  IF NOT public.can_manage_province(v_order.provincia_id) AND NOT public.is_owner() THEN
    RAISE EXCEPTION 'Sem permissão para validar pagamentos desta província' USING ERRCODE = '42501';
  END IF;
  IF v_order.financial_status NOT IN ('COMPROVATIVO_ENVIADO', 'EM_VALIDACAO') THEN
    RAISE EXCEPTION 'Este pagamento não está por validar' USING ERRCODE = '22023';
  END IF;
  IF v_order.financial_status = 'PAGO_CONFIRMADO' THEN
    RAISE EXCEPTION 'Pagamento já confirmado' USING ERRCODE = '22023';
  END IF;
  IF p_valor IS NULL OR p_valor <= 0 THEN
    RAISE EXCEPTION 'Indique o valor efectivamente recebido' USING ERRCODE = '22023';
  END IF;
  IF abs(p_valor - v_order.total_amount) > 0.01
     AND COALESCE(btrim(p_nota), '') = '' THEN
    RAISE EXCEPTION 'O valor difere do total. Indique o motivo no campo de validação.'
      USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_prova FROM public.order_payment_proofs
   WHERE id = v_order.payment_proof_id AND status IN ('enviado', 'em_validacao');
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Comprovativo indisponível para validação' USING ERRCODE = '22023';
  END IF;

  UPDATE public.orders o
     SET financial_status = 'PAGO_CONFIRMADO'::public.financial_status,
         payment_status = 'paid'::public.payment_status,
         payment_validated_amount = p_valor,
         payment_validated_by = auth.uid(),
         payment_validated_at = now(),
         financial_updated_by = auth.uid(),
         financial_updated_at = now(),
         payment_rejection_reason = NULL
   WHERE o.id = p_order_id;

  UPDATE public.order_payment_proofs p
     SET status = 'aprovado', reviewed_by = auth.uid(), reviewed_at = now(),
         validated_amount = p_valor
   WHERE p.id = v_prova.id;

  INSERT INTO public.audit_logs (user_id, action, entity, entity_id, old_data, new_data)
  VALUES (auth.uid(), 'pagamento.confirmado', 'orders', p_order_id,
          jsonb_build_object('financeiro', v_order.financial_status),
          jsonb_build_object('financeiro', 'PAGO_CONFIRMADO', 'valor', p_valor,
                             'responsavel', auth.uid(), 'nota', p_nota));

  INSERT INTO public.notifications (user_id, type, title, body, data)
  VALUES (v_order.customer_id, 'pagamento', 'Pagamento confirmado',
          format('Confirmámos o pagamento de %s Kz da encomenda %s. A preparação já pode avançar.',
                 p_valor, COALESCE(v_order.tracking_code, v_order.reference)),
          jsonb_build_object('order_id', p_order_id, 'valor', p_valor,
                             'financeiro', 'PAGO_CONFIRMADO'));

  RETURN jsonb_build_object('order_id', p_order_id, 'financeiro', 'PAGO_CONFIRMADO', 'valor', p_valor);
END;
$$;

CREATE OR REPLACE FUNCTION public.rejeitar_pagamento_encomenda(
  p_order_id uuid,
  p_motivo text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE v_order public.orders;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'É necessário iniciar sessão' USING ERRCODE = '28000'; END IF;
  IF COALESCE(btrim(p_motivo), '') = '' THEN
    RAISE EXCEPTION 'Indique o motivo da rejeição' USING ERRCODE = '22023';
  END IF;
  SELECT * INTO v_order FROM public.orders WHERE id = p_order_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Encomenda inexistente' USING ERRCODE = '22023'; END IF;
  IF NOT public.can_manage_province(v_order.provincia_id) AND NOT public.is_owner() THEN
    RAISE EXCEPTION 'Sem permissão para validar pagamentos desta província' USING ERRCODE = '42501';
  END IF;
  IF v_order.financial_status NOT IN ('COMPROVATIVO_ENVIADO', 'EM_VALIDACAO') THEN
    RAISE EXCEPTION 'Este pagamento não está por validar' USING ERRCODE = '22023';
  END IF;

  UPDATE public.orders o
     SET financial_status = 'PAGAMENTO_REJEITADO'::public.financial_status,
         payment_rejection_reason = btrim(p_motivo),
         financial_updated_by = auth.uid(), financial_updated_at = now()
   WHERE o.id = p_order_id;

  UPDATE public.order_payment_proofs p
     SET status = 'rejeitado', rejection_reason = btrim(p_motivo),
         reviewed_by = auth.uid(), reviewed_at = now()
   WHERE p.id = v_order.payment_proof_id;

  INSERT INTO public.audit_logs (user_id, action, entity, entity_id, old_data, new_data)
  VALUES (auth.uid(), 'pagamento.rejeitado', 'orders', p_order_id,
          jsonb_build_object('financeiro', v_order.financial_status),
          jsonb_build_object('financeiro', 'PAGAMENTO_REJEITADO', 'motivo', btrim(p_motivo)));

  INSERT INTO public.notifications (user_id, type, title, body, data)
  VALUES (v_order.customer_id, 'pagamento', 'Comprovativo rejeitado',
          format('O comprovativo da encomenda %s foi rejeitado: %s. Pode enviar outro.',
                 COALESCE(v_order.tracking_code, v_order.reference), btrim(p_motivo)),
          jsonb_build_object('order_id', p_order_id, 'motivo', btrim(p_motivo),
                             'financeiro', 'PAGAMENTO_REJEITADO'));

  RETURN jsonb_build_object('order_id', p_order_id, 'financeiro', 'PAGAMENTO_REJEITADO', 'motivo', btrim(p_motivo));
END;
$$;

CREATE OR REPLACE FUNCTION public.solicitar_novo_comprovativo(
  p_order_id uuid,
  p_motivo text
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE v_order public.orders;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'É necessário iniciar sessão' USING ERRCODE = '28000'; END IF;
  IF COALESCE(btrim(p_motivo), '') = '' THEN
    RAISE EXCEPTION 'Indique o que falta no comprovativo' USING ERRCODE = '22023';
  END IF;
  SELECT * INTO v_order FROM public.orders WHERE id = p_order_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Encomenda inexistente' USING ERRCODE = '22023'; END IF;
  IF NOT public.can_manage_province(v_order.provincia_id) AND NOT public.is_owner() THEN
    RAISE EXCEPTION 'Sem permissão para validar pagamentos desta província' USING ERRCODE = '42501';
  END IF;
  IF v_order.financial_status NOT IN ('COMPROVATIVO_ENVIADO', 'EM_VALIDACAO', 'PAGAMENTO_REJEITADO') THEN
    RAISE EXCEPTION 'Não há comprovativo para solicitar' USING ERRCODE = '22023';
  END IF;

  UPDATE public.orders o
     SET financial_status = 'AGUARDA_PAGAMENTO'::public.financial_status,
         payment_rejection_reason = btrim(p_motivo),
         financial_updated_by = auth.uid(), financial_updated_at = now()
   WHERE o.id = p_order_id;

  INSERT INTO public.audit_logs (user_id, action, entity, entity_id, old_data, new_data)
  VALUES (auth.uid(), 'pagamento.comprovativo.solicitado', 'orders', p_order_id,
          jsonb_build_object('financeiro', v_order.financial_status),
          jsonb_build_object('financeiro', 'AGUARDA_PAGAMENTO', 'motivo', btrim(p_motivo)));

  INSERT INTO public.notifications (user_id, type, title, body, data)
  VALUES (v_order.customer_id, 'pagamento', 'Novo comprovativo solicitado',
          format('A equipa INUKA pediu um novo comprovativo para a encomenda %s: %s',
                 COALESCE(v_order.tracking_code, v_order.reference), btrim(p_motivo)),
          jsonb_build_object('order_id', p_order_id, 'motivo', btrim(p_motivo)));

  RETURN jsonb_build_object('order_id', p_order_id, 'financeiro', 'AGUARDA_PAGAMENTO');
END;
$$;

-- ------------------------------------------------- 12. REPRESENTANTE / TOTAL
CREATE OR REPLACE FUNCTION public.associar_representante_encomenda(
  p_order_id uuid,
  p_representante_id uuid
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE v_order public.orders; v_nome text;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'É necessário iniciar sessão' USING ERRCODE = '28000'; END IF;
  SELECT * INTO v_order FROM public.orders WHERE id = p_order_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Encomenda inexistente' USING ERRCODE = '22023'; END IF;
  IF NOT public.can_manage_province(v_order.provincia_id) AND NOT public.is_owner() THEN
    RAISE EXCEPTION 'Sem permissão sobre esta encomenda' USING ERRCODE = '42501';
  END IF;
  IF v_order.payment_policy <> 'pagamento_combinado' THEN
    RAISE EXCEPTION 'Esta encomenda não usa pagamento com representante' USING ERRCODE = '22023';
  END IF;

  SELECT full_name INTO v_nome FROM public.profiles
   WHERE id = p_representante_id AND is_active
     AND role IN ('seller', 'store_seller', 'manager');
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Representante inválido' USING ERRCODE = '22023';
  END IF;

  UPDATE public.orders o SET assigned_representative_id = p_representante_id, updated_at = now()
   WHERE o.id = p_order_id;

  INSERT INTO public.audit_logs (user_id, action, entity, entity_id, old_data, new_data)
  VALUES (auth.uid(), 'pagamento.representante', 'orders', p_order_id,
          jsonb_build_object('representante', v_order.assigned_representative_id),
          jsonb_build_object('representante', p_representante_id, 'nome', v_nome));

  INSERT INTO public.notifications (user_id, type, title, body, data)
  VALUES (v_order.customer_id, 'pagamento', 'Representante INUKA associado',
          format('%s vai entrar em contacto consigo sobre a encomenda %s.', v_nome,
                 COALESCE(v_order.tracking_code, v_order.reference)),
          jsonb_build_object('order_id', p_order_id, 'representante', p_representante_id));

  RETURN jsonb_build_object('order_id', p_order_id, 'representante', p_representante_id, 'nome', v_nome);
END;
$$;

CREATE OR REPLACE FUNCTION public.confirmar_total_encomenda(p_order_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE v_order public.orders;
BEGIN
  IF auth.uid() IS NULL THEN RAISE EXCEPTION 'É necessário iniciar sessão' USING ERRCODE = '28000'; END IF;
  SELECT * INTO v_order FROM public.orders WHERE id = p_order_id FOR UPDATE;
  IF NOT FOUND THEN RAISE EXCEPTION 'Encomenda inexistente' USING ERRCODE = '22023'; END IF;
  IF v_order.customer_id <> auth.uid() THEN
    RAISE EXCEPTION 'Só o cliente pode confirmar o total' USING ERRCODE = '42501';
  END IF;
  IF NOT v_order.total_confirmacao_pendente THEN
    RETURN jsonb_build_object('order_id', p_order_id, 'alterado', false);
  END IF;

  UPDATE public.orders o
     SET total_confirmacao_pendente = false,
         total_confirmado_por = auth.uid(),
         total_confirmado_em = now(),
         total_no_segundo_confirmado = o.total_amount
   WHERE o.id = p_order_id;

  INSERT INTO public.audit_logs (user_id, action, entity, entity_id, old_data, new_data)
  VALUES (auth.uid(), 'pagamento.total.confirmado', 'orders', p_order_id,
          jsonb_build_object('pendente', true),
          jsonb_build_object('pendente', false, 'total', v_order.total_amount));

  RETURN jsonb_build_object('order_id', p_order_id, 'alterado', true, 'total', v_order.total_amount);
END;
$$;

-- ------------------------------------------------- 13. TAXA COM CONFIRMAÇÃO
-- A 0048 atualizava o total mas não avisava que o cliente tinha de aceitar o
-- novo valor. Mesma função, mesma assinatura — acrescenta só a bandeira.
DROP FUNCTION IF EXISTS public.definir_taxa_encomenda(uuid, numeric, text);
CREATE OR REPLACE FUNCTION public.definir_taxa_encomenda(
  p_order_id uuid,
  p_taxa numeric,
  p_observacao text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_order public.orders;
  v_total numeric(12,2);
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'É necessário iniciar sessão' USING ERRCODE = '28000';
  END IF;
  SELECT * INTO v_order FROM public.orders WHERE id = p_order_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Encomenda inexistente' USING ERRCODE = '22023';
  END IF;

  IF NOT (
    public.is_manager()
    OR (public.is_store_seller() AND v_order.loja_id = public.minha_loja())
    OR v_order.seller_id = auth.uid()
  ) THEN
    RAISE EXCEPTION 'Sem permissão para definir taxas desta encomenda' USING ERRCODE = '42501';
  END IF;
  IF v_order.provincia_id IS NOT NULL AND NOT public.can_see_province(v_order.provincia_id) THEN
    RAISE EXCEPTION 'Encomenda de outra província' USING ERRCODE = '42501';
  END IF;
  IF v_order.delivery_method <> 'delivery' THEN
    RAISE EXCEPTION 'Levantamento na delegação não tem taxa de transporte' USING ERRCODE = '22023';
  END IF;
  IF p_taxa IS NULL OR p_taxa < 0 THEN
    RAISE EXCEPTION 'A taxa tem de ser um valor maior ou igual a zero' USING ERRCODE = '22023';
  END IF;

  UPDATE public.orders o
     SET delivery_fee = p_taxa,
         delivery_fee_pendente = false,
         taxa_confirmada_por = auth.uid(),
         taxa_confirmada_em = now(),
         taxa_observacao = NULLIF(btrim(p_observacao), ''),
         total_amount = (SELECT COALESCE(sum(oi.total_price), 0)
                           FROM public.order_items oi WHERE oi.order_id = o.id) + p_taxa,
         total_confirmacao_pendente = true,
         total_confirmado_por = NULL,
         total_confirmado_em = NULL,
         updated_at = now()
   WHERE o.id = v_order.id
  RETURNING total_amount INTO v_total;

  INSERT INTO public.order_status_history
    (order_id, status, previous_status, changed_by, notes, detalhe)
  VALUES
    (v_order.id, v_order.status, v_order.status, auth.uid(),
     format('Taxa de entrega confirmada: %s Kz. O cliente deve confirmar o novo total.', p_taxa),
     jsonb_build_object('taxa', p_taxa, 'observacao', p_observacao, 'tipo', 'taxa',
                        'confirmacao_total_pendente', true));

  PERFORM public.auditar_encomenda(
    v_order.id, 'encomenda.taxa',
    jsonb_build_object('taxa', v_order.delivery_fee, 'pendente', v_order.delivery_fee_pendente),
    jsonb_build_object('taxa', p_taxa, 'pendente', false, 'observacao', p_observacao,
                       'confirmacao_total_pendente', true));

  PERFORM public.notificar_encomenda(
    v_order.id, 'Taxa de entrega definida',
    format('A taxa da encomenda %s é %s Kz. O total passa a %s Kz. Confirme o novo total na sua área de cliente.',
           v_order.tracking_code, p_taxa, v_total));

  RETURN jsonb_build_object(
    'order_id', v_order.id, 'tracking_code', v_order.tracking_code,
    'delivery_fee', p_taxa, 'total', v_total, 'confirmada', true,
    'confirmacao_total_pendente', true);
END;
$$;

GRANT EXECUTE ON FUNCTION public.definir_taxa_encomenda(uuid, numeric, text) TO authenticated;

-- ------------------------------------------------- 14. RLS
ALTER TABLE public.politicas_pagamento_provincia ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.cliente_pagamento_autorizacoes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.order_payment_proofs ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS pagamento_provincia_select ON public.politicas_pagamento_provincia;
CREATE POLICY pagamento_provincia_select ON public.politicas_pagamento_provincia
  FOR SELECT TO authenticated USING (public.can_see_province(provincia_id));

DROP POLICY IF EXISTS pagamento_autorizacao_select ON public.cliente_pagamento_autorizacoes;
CREATE POLICY pagamento_autorizacao_select ON public.cliente_pagamento_autorizacoes
  FOR SELECT TO authenticated
  USING (
    customer_id = auth.uid()
    OR EXISTS (
      SELECT 1 FROM public.profiles p
       WHERE p.id = cliente_pagamento_autorizacoes.customer_id
         AND public.can_manage_province(p.provincia_id)
    )
  );

DROP POLICY IF EXISTS pagamento_comprovativo_select ON public.order_payment_proofs;
CREATE POLICY pagamento_comprovativo_select ON public.order_payment_proofs
  FOR SELECT TO authenticated
  USING (
    customer_id = auth.uid()
    OR EXISTS (
      SELECT 1 FROM public.orders o
       WHERE o.id = order_payment_proofs.order_id
         AND public.can_manage_province(o.provincia_id)
    )
  );

-- Storage privado: payment-proofs/{order_id}/{uuid}.ext
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM information_schema.schemata WHERE schema_name = 'storage') THEN
    INSERT INTO storage.buckets (id, name, public)
    VALUES ('payment-proofs', 'payment-proofs', false)
    ON CONFLICT (id) DO NOTHING;

    DROP POLICY IF EXISTS "inuka_payment_proofs_read" ON storage.objects;
    CREATE POLICY "inuka_payment_proofs_read" ON storage.objects
      FOR SELECT TO authenticated
      USING (
        bucket_id = 'payment-proofs'
        AND EXISTS (
          SELECT 1 FROM public.order_payment_proofs p
           WHERE p.storage_path = storage.objects.name
             AND (
               p.customer_id = auth.uid()
               OR EXISTS (
                 SELECT 1 FROM public.orders o
                  WHERE o.id = p.order_id AND public.can_manage_province(o.provincia_id)
               )
             )
        )
      );

    DROP POLICY IF EXISTS "inuka_payment_proofs_write" ON storage.objects;
    CREATE POLICY "inuka_payment_proofs_write" ON storage.objects
      FOR INSERT TO authenticated
      WITH CHECK (
        bucket_id = 'payment-proofs'
        AND EXISTS (
          SELECT 1 FROM public.orders o
           WHERE o.id::text = (storage.foldername(storage.objects.name))[1]
             AND o.customer_id = auth.uid()
        )
      );
  END IF;
END $$;

-- ------------------------------------------------- 15. PERMISSÕES
REVOKE ALL ON public.cliente_pagamento_autorizacoes FROM PUBLIC;
REVOKE ALL ON public.order_payment_proofs FROM PUBLIC;
REVOKE ALL ON public.politicas_pagamento_provincia FROM PUBLIC;

GRANT SELECT ON public.cliente_pagamento_autorizacoes TO authenticated;
GRANT SELECT ON public.order_payment_proofs TO authenticated;
GRANT SELECT ON public.politicas_pagamento_provincia TO authenticated;

GRANT EXECUTE ON FUNCTION public.dados_pagamento_inuka() TO authenticated;
GRANT EXECUTE ON FUNCTION public.definir_dados_pagamento(text, text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.politica_pagamento(uuid, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.definir_politica_pagamento_provincia(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.autorizar_pagamento_combinado(uuid, timestamptz, uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.revogar_autorizacao_pagamento(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.submeter_comprovativo(uuid, text, text, text, bigint, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.iniciar_validacao_pagamento(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.confirmar_pagamento_encomenda(uuid, numeric, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.rejeitar_pagamento_encomenda(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.solicitar_novo_comprovativo(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.associar_representante_encomenda(uuid, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.confirmar_total_encomenda(uuid) TO authenticated;
