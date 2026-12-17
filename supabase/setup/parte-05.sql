-- =============================================================================
--  INUKA ANGOLA — BASE DE DADOS · PARTE 05 DE 05
-- =============================================================================
--  COMO USAR
--  1. Supabase -> SQL Editor -> New query
--  2. Cole TODO este ficheiro
--  3. RUN
--  4. Só depois de terminar sem erros, avance para a parte seguinte.
--
--  APLICAR POR ORDEM. Este ficheiro cobre:
--     LOGÍSTICA NACIONAL: RASTREIO, TAXAS E DOIS FLUXOS DE ENTREGA
--     … até …
--     RESPOSTA AO SOLICITANTE SEM MUDAR DE ESTADO E TEMPO REAL DO GROSSO
--
--  É idempotente: repetir uma parte não estraga nada.
--
--  Gerado por supabase/build-setup.mjs — não editar à mão.
-- =============================================================================


-- ###########################################################################
-- ##  LOGÍSTICA NACIONAL: RASTREIO, TAXAS E DOIS FLUXOS DE ENTREGA
-- ###########################################################################

-- =============================================================================
--  0048 — LOGÍSTICA NACIONAL DE ENCOMENDAS
-- =============================================================================
--  Evolui (não substitui) o que já existe: `orders`, `order_items`,
--  `order_status_history`, `platform_settings`, `notifications` e `audit_logs`.
--
--  O que muda:
--    1. Modalidades: levantamento na delegação de Luanda (sem taxa) e entrega
--       ao domicílio nas 21 províncias, com província, município, bairro, rua
--       e ponto de referência obrigatórios no registo.
--    2. Taxa: continua PENDENTE quando não há valor definido; `delivery_fee`
--       fica 0 e **não entra no total**. Só `definir_taxa_encomenda()` a
--       confirma, com autor, observação, auditoria e notificação ao cliente.
--       Sem taxa confirmada a encomenda não pode ser embarcada.
--    3. Rastreio: código único INK-ANO-NNNNNN (sequência por ano, sem
--       reutilizar números), preenchido também nas encomendas antigas.
--    4. Estados: acrescentam-se retirado da loja, embarcado, a caminho,
--       chegada ao destino e entregue. Dois fluxos distintos: a entrega usa
--       transporte; o levantamento vai de preparação → pronto → entregue.
--    5. Segurança: o cliente lê só as suas encomendas e só pode cancelar ou
--       confirmar a recepção no passo final; a equipa abre o histórico todo e
--       cada alteração fica com responsável, hora e auditoria.
--
--  Idempotente. Não apaga nem reescreve dados existentes.
-- =============================================================================

-- ---------------------------------------------------------------- 1. ESTADOS
-- `ALTER TYPE ... ADD VALUE` fica isolado: o valor novo só é usado dentro de
-- funções (avaliadas em execução) e nunca numa CONSTRAINT do mesmo script.
ALTER TYPE public.order_status ADD VALUE IF NOT EXISTS 'picked_up';
ALTER TYPE public.order_status ADD VALUE IF NOT EXISTS 'shipped';
ALTER TYPE public.order_status ADD VALUE IF NOT EXISTS 'in_transit';
ALTER TYPE public.order_status ADD VALUE IF NOT EXISTS 'arrived';
ALTER TYPE public.order_status ADD VALUE IF NOT EXISTS 'delivered';

-- ------------------------------------------------------------ 2. COLUNAS
ALTER TABLE public.orders
  ADD COLUMN IF NOT EXISTS tracking_code             text,
  ADD COLUMN IF NOT EXISTS delivery_provincia_id     uuid REFERENCES public.provincias(id),
  ADD COLUMN IF NOT EXISTS delivery_municipio        text,
  ADD COLUMN IF NOT EXISTS delivery_bairro           text,
  ADD COLUMN IF NOT EXISTS delivery_rua              text,
  ADD COLUMN IF NOT EXISTS delivery_ponto_referencia text,
  ADD COLUMN IF NOT EXISTS pickup_store_id           uuid REFERENCES public.lojas(id),
  ADD COLUMN IF NOT EXISTS shipping_carrier          text,
  ADD COLUMN IF NOT EXISTS shipping_reference        text,
  ADD COLUMN IF NOT EXISTS internal_notes            text,
  ADD COLUMN IF NOT EXISTS taxa_confirmada_por       uuid REFERENCES auth.users(id),
  ADD COLUMN IF NOT EXISTS taxa_confirmada_em        timestamptz,
  ADD COLUMN IF NOT EXISTS taxa_observacao           text,
  ADD COLUMN IF NOT EXISTS delivered_at              timestamptz,
  ADD COLUMN IF NOT EXISTS delivered_by              uuid REFERENCES auth.users(id);

CREATE UNIQUE INDEX IF NOT EXISTS orders_tracking_code_unico
  ON public.orders (tracking_code) WHERE tracking_code IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_orders_destino
  ON public.orders (delivery_provincia_id, status);
CREATE INDEX IF NOT EXISTS idx_orders_pickup_loja
  ON public.orders (pickup_store_id) WHERE pickup_store_id IS NOT NULL;

ALTER TABLE public.order_status_history
  ADD COLUMN IF NOT EXISTS publico  boolean NOT NULL DEFAULT true,
  ADD COLUMN IF NOT EXISTS detalhe  jsonb   NOT NULL DEFAULT '{}'::jsonb;

COMMENT ON COLUMN public.orders.tracking_code IS
  'Código público de rastreio INK-ANO-NNNNNN. A referência ENC-… continua para compatibilidade.';
COMMENT ON COLUMN public.orders.delivery_fee_pendente IS
  'true = taxa ainda não confirmada. delivery_fee fica 0 e não entra em total_amount.';
COMMENT ON COLUMN public.order_status_history.publico IS
  'false = nota interna da equipa; o cliente não vê esta linha do histórico.';

-- ------------------------------------------------------ 3. RASTREIO ÚNICO
CREATE TABLE IF NOT EXISTS public.sequencias_rastreio (
  ano    int    PRIMARY KEY,
  ultimo bigint NOT NULL DEFAULT 0
);
ALTER TABLE public.sequencias_rastreio ENABLE ROW LEVEL SECURITY;

CREATE OR REPLACE FUNCTION public.gerar_codigo_rastreio()
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_ano int := extract(year from now())::int;
  v_n   bigint;
  v_cod text;
BEGIN
  INSERT INTO public.sequencias_rastreio (ano, ultimo)
  VALUES (v_ano, 1)
  ON CONFLICT (ano) DO UPDATE SET ultimo = public.sequencias_rastreio.ultimo + 1
  RETURNING ultimo INTO v_n;

  LOOP
    v_cod := format('INK-%s-%s', v_ano, lpad(v_n::text, 6, '0'));
    EXIT WHEN NOT EXISTS (SELECT 1 FROM public.orders o WHERE o.tracking_code = v_cod);
    INSERT INTO public.sequencias_rastreio (ano, ultimo)
    VALUES (v_ano, v_n + 1)
    ON CONFLICT (ano) DO UPDATE SET ultimo = GREATEST(public.sequencias_rastreio.ultimo, v_n + 1)
    RETURNING ultimo INTO v_n;
  END LOOP;
  RETURN v_cod;
END;
$$;

-- Encomendas anteriores não ficam sem rastreio: são códigos reais, não dados
-- inventados. A ordem é a cronológica, para o número seguir a história.
DO $$
DECLARE r record;
BEGIN
  FOR r IN SELECT o.id FROM public.orders o
           WHERE o.tracking_code IS NULL ORDER BY o.created_at, o.id
  LOOP
    UPDATE public.orders o
       SET tracking_code = public.gerar_codigo_rastreio()
     WHERE o.id = r.id;
  END LOOP;
END $$;

-- --------------------------------------------- 4. NOTIFICAÇÃO E AUDITORIA
CREATE OR REPLACE FUNCTION public.notificar_encomenda(
  p_order uuid,
  p_titulo text,
  p_corpo text,
  p_tipo text DEFAULT 'encomenda'
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE v_order public.orders;
BEGIN
  SELECT * INTO v_order FROM public.orders WHERE id = p_order;
  IF NOT FOUND THEN RETURN; END IF;

  INSERT INTO public.notifications (user_id, type, title, body, data)
  VALUES (
    v_order.customer_id, p_tipo, p_titulo, p_corpo,
    jsonb_build_object(
      'order_id', v_order.id,
      'reference', v_order.reference,
      'tracking_code', v_order.tracking_code,
      'status', v_order.status::text
    )
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.auditar_encomenda(
  p_order uuid,
  p_action text,
  p_old jsonb,
  p_new jsonb
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  INSERT INTO public.audit_logs (user_id, action, entity, entity_id, old_data, new_data)
  VALUES (auth.uid(), p_action, 'orders', p_order, p_old, p_new);
END;
$$;

-- --------------------------------------------- 5. CRIAR ENCOMENDA (place_order)
-- A assinatura antiga (6 argumentos) é substituída, não deixada em paralelo:
-- se ficassem duas, o browser continuaria a chamar a antiga e os campos novos
-- nunca chegavam à base. Os argumentos novos têm DEFAULT — o mobile antigo
-- continua a funcionar, mas passes structured da entrega ficam obrigatórios.
DROP FUNCTION IF EXISTS public.place_order(jsonb, text, text, text, text, text);

CREATE OR REPLACE FUNCTION public.place_order(
  p_items                  jsonb,
  p_delivery_method        text DEFAULT 'pickup',
  p_delivery_address       text DEFAULT NULL,
  p_contact_phone          text DEFAULT NULL,
  p_notes                  text DEFAULT NULL,
  p_client_ref             text DEFAULT NULL,
  p_delivery_provincia_id  uuid DEFAULT NULL,
  p_delivery_municipio     text DEFAULT NULL,
  p_delivery_bairro        text DEFAULT NULL,
  p_delivery_rua           text DEFAULT NULL,
  p_delivery_ponto_referencia text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_uid       uuid := auth.uid();
  v_order_id  uuid;
  v_ref       text;
  v_codigo    text;
  v_item      jsonb;
  v_prod      record;
  v_inv       record;
  v_prov      uuid;             -- província operacional (stock/preço)
  v_destino   uuid;             -- província de entrega ou de levantamento
  v_loja      uuid;
  v_qty       int;
  v_price     numeric(12,2);
  v_total     numeric(12,2) := 0;
  v_taxa      numeric(12,2) := 0;
  v_pendente  boolean := false;
  v_endereco  text;
  v_existing  public.orders;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'É necessário iniciar sessão' USING ERRCODE = '28000';
  END IF;
  IF NOT public.is_customer() THEN
    RAISE EXCEPTION 'Apenas clientes podem criar encomendas' USING ERRCODE = '42501';
  END IF;
  IF p_items IS NULL OR jsonb_typeof(p_items) <> 'array' OR jsonb_array_length(p_items) = 0 THEN
    RAISE EXCEPTION 'O carrinho está vazio' USING ERRCODE = '22023';
  END IF;
  IF p_delivery_method NOT IN ('pickup', 'delivery') THEN
    RAISE EXCEPTION 'Modalidade de entrega inválida' USING ERRCODE = '22023';
  END IF;

  v_prov := public.my_province();

  IF p_delivery_method = 'delivery' THEN
    -- Entrega ao domicílio: o destino é escolhido no checkout e tem de ser
    -- uma das 21 províncias activas. Não se confia na província do perfil
    -- para saber para onde vai o cliente — ele pode mudar de província.
    IF p_delivery_provincia_id IS NULL OR NOT EXISTS (
      SELECT 1 FROM public.provincias pr
      WHERE pr.id = p_delivery_provincia_id AND pr.is_active
    ) THEN
      RAISE EXCEPTION 'Indique uma província de entrega válida' USING ERRCODE = '22023';
    END IF;
    IF COALESCE(btrim(p_delivery_municipio), '') = '' THEN
      RAISE EXCEPTION 'Indique o município de entrega' USING ERRCODE = '22023';
    END IF;
    IF COALESCE(btrim(p_delivery_bairro), '') = '' THEN
      RAISE EXCEPTION 'Indique o bairro de entrega' USING ERRCODE = '22023';
    END IF;
    IF COALESCE(btrim(p_delivery_rua), '') = '' THEN
      RAISE EXCEPTION 'Indique a rua de entrega' USING ERRCODE = '22023';
    END IF;
    IF COALESCE(btrim(p_delivery_ponto_referencia), '') = '' THEN
      RAISE EXCEPTION 'Indique o ponto de referência de entrega' USING ERRCODE = '22023';
    END IF;

    v_destino := p_delivery_provincia_id;
    v_prov    := p_delivery_provincia_id;
    v_endereco := concat_ws(', ',
      'Município ' || btrim(p_delivery_municipio),
      'Bairro ' || btrim(p_delivery_bairro),
      'Rua ' || btrim(p_delivery_rua),
      'Ponto de referência: ' || btrim(p_delivery_ponto_referencia));

    v_taxa := public.taxa_entrega(v_destino);
    IF v_taxa IS NULL THEN
      -- NULL nunca vira 0 cobrado: fica 0 apenas como place-holder e a
      -- bandeira impede que esse zero entre no total e no envio.
      v_taxa := 0;
      v_pendente := true;
    END IF;
  ELSE
    -- Levantamento na delegação de Luanda (província-sede). Grava-se a loja
    -- para o painel saber onde levantar; o stock/preço continuam na província
    -- do cliente, como antes, para não mudar catálogos nem comissões.
    SELECT pr.id INTO v_destino FROM public.provincias pr WHERE pr.slug = 'luanda';
    SELECT l.id INTO v_loja
      FROM public.lojas l JOIN public.provincias pr ON pr.id = l.provincia_id
     WHERE pr.slug = 'luanda' AND l.is_default AND l.is_active
     LIMIT 1;
    IF v_loja IS NULL THEN
      SELECT l.id INTO v_loja
        FROM public.lojas l JOIN public.provincias pr ON pr.id = l.provincia_id
       WHERE pr.slug = 'luanda' AND l.is_active
       LIMIT 1;
    END IF;
    v_taxa := 0;
    v_pendente := false;
  END IF;

  IF p_client_ref IS NOT NULL THEN
    SELECT * INTO v_existing
    FROM public.orders o
    WHERE o.customer_id = v_uid AND o.client_ref = p_client_ref;
    IF FOUND THEN
      RETURN jsonb_build_object(
        'order_id', v_existing.id,
        'reference', v_existing.reference,
        'tracking_code', v_existing.tracking_code,
        'total', v_existing.total_amount,
        'delivery_fee', v_existing.delivery_fee,
        'delivery_fee_pendente', v_existing.delivery_fee_pendente,
        'duplicated', true
      );
    END IF;
  END IF;

  v_ref := public.generate_order_reference();
  v_codigo := public.gerar_codigo_rastreio();

  INSERT INTO public.orders (
    reference, tracking_code, client_ref, customer_id, status, total_amount,
    delivery_method, delivery_address, contact_phone, notes, payment_status,
    provincia_id, delivery_fee, delivery_fee_pendente, loja_id,
    delivery_provincia_id, delivery_municipio, delivery_bairro, delivery_rua,
    delivery_ponto_referencia, pickup_store_id
  )
  VALUES (
    v_ref, v_codigo, p_client_ref, v_uid, 'pending', 0,
    p_delivery_method, NULLIF(v_endereco, ''), NULLIF(btrim(p_contact_phone), ''),
    NULLIF(btrim(p_notes), ''), 'pending', v_prov, v_taxa, v_pendente, v_loja,
    v_destino, NULLIF(btrim(p_delivery_municipio), ''),
    NULLIF(btrim(p_delivery_bairro), ''), NULLIF(btrim(p_delivery_rua), ''),
    NULLIF(btrim(p_delivery_ponto_referencia), ''), v_loja
  )
  RETURNING id INTO v_order_id;

  FOR v_item IN SELECT * FROM jsonb_array_elements(p_items) LOOP
    v_qty := COALESCE((v_item->>'quantity')::int, 0);
    IF v_qty <= 0 THEN
      RAISE EXCEPTION 'Quantidade inválida' USING ERRCODE = '22023';
    END IF;

    SELECT p.id, p.name, p.is_active, p.provincia_id INTO v_prod
    FROM public.products p WHERE p.id = (v_item->>'product_id')::uuid;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Produto inexistente' USING ERRCODE = '22023';
    END IF;
    IF NOT v_prod.is_active THEN
      RAISE EXCEPTION 'Produto indisponível: %', v_prod.name USING ERRCODE = '22023';
    END IF;
    IF v_prod.provincia_id IS NOT NULL AND v_prod.provincia_id IS DISTINCT FROM v_prov THEN
      RAISE EXCEPTION 'O produto % não está disponível na sua província', v_prod.name
        USING ERRCODE = '42501';
    END IF;

    v_price := public.preco_efetivo(v_prod.id, v_prov);

    SELECT i.id INTO v_inv
    FROM public.inventory i
    WHERE i.product_id = v_prod.id AND i.provincia_id IS NOT DISTINCT FROM v_prov
    LIMIT 1;
    IF NOT FOUND AND v_prov IS NOT NULL THEN
      SELECT i.id INTO v_inv
      FROM public.inventory i
      WHERE i.product_id = v_prod.id AND i.provincia_id IS NULL LIMIT 1;
    END IF;
    IF v_inv.id IS NULL THEN
      SELECT i.id INTO v_inv
      FROM public.inventory i JOIN public.provincias pr ON pr.id = i.provincia_id
      WHERE i.product_id = v_prod.id AND pr.is_default
      ORDER BY i.updated_at DESC LIMIT 1;
    END IF;

    IF v_inv.id IS NOT NULL THEN
      UPDATE public.inventory i
         SET reserved_quantity = i.reserved_quantity + v_qty, updated_at = now()
       WHERE i.id = v_inv.id AND (i.quantity - i.reserved_quantity) >= v_qty;
      IF NOT FOUND THEN
        RAISE EXCEPTION 'Stock insuficiente para %', v_prod.name USING ERRCODE = '22023';
      END IF;
    END IF;

    INSERT INTO public.order_items (order_id, product_id, quantity, unit_price, total_price)
    VALUES (v_order_id, v_prod.id, v_qty, v_price, v_price * v_qty);
  END LOOP;

  SELECT COALESCE(o.total_amount, 0) INTO v_total
  FROM public.orders o WHERE o.id = v_order_id;

  INSERT INTO public.order_status_history (order_id, status, previous_status, changed_by, notes, detalhe)
  VALUES (
    v_order_id, 'pending', NULL, v_uid, 'Encomenda criada',
    jsonb_build_object('modalidade', p_delivery_method, 'tracking_code', v_codigo,
                       'taxa_pendente', v_pendente)
  );

  PERFORM public.notificar_encomenda(
    v_order_id, 'Encomenda registada',
    format('A encomenda %s foi registada. Código de rastreio: %s.', v_codigo, v_codigo)
  );

  RETURN jsonb_build_object(
    'order_id', v_order_id,
    'reference', v_ref,
    'tracking_code', v_codigo,
    'total', v_total,
    'delivery_fee', v_taxa,
    'delivery_fee_pendente', v_pendente,
    'modalidade', p_delivery_method,
    'duplicated', false
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.place_order(
  jsonb, text, text, text, text, text, uuid, text, text, text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.gerar_codigo_rastreio() TO authenticated;

-- ------------------------------------------------ 6. CONFIRMAR TAXA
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
         updated_at = now()
   WHERE o.id = v_order.id
  RETURNING total_amount INTO v_total;

  INSERT INTO public.order_status_history
    (order_id, status, previous_status, changed_by, notes, detalhe)
  VALUES
    (v_order.id, v_order.status, v_order.status, auth.uid(),
     format('Taxa de entrega confirmada: %s Kz.', p_taxa),
     jsonb_build_object('taxa', p_taxa, 'observacao', p_observacao, 'tipo', 'taxa'));

  PERFORM public.auditar_encomenda(
    v_order.id, 'encomenda.taxa',
    jsonb_build_object('taxa', v_order.delivery_fee, 'pendente', v_order.delivery_fee_pendente),
    jsonb_build_object('taxa', p_taxa, 'pendente', false, 'observacao', p_observacao));

  PERFORM public.notificar_encomenda(
    v_order.id, 'Taxa de entrega definida',
    format('A taxa da encomenda %s é %s Kz. O total passa a %s Kz.',
           v_order.tracking_code, p_taxa, v_total));

  RETURN jsonb_build_object(
    'order_id', v_order.id, 'tracking_code', v_order.tracking_code,
    'delivery_fee', p_taxa, 'total', v_total, 'confirmada', true);
END;
$$;

GRANT EXECUTE ON FUNCTION public.definir_taxa_encomenda(uuid, numeric, text) TO authenticated;

-- ------------------------------------- 7. ESTADO / TRANSPORTE / ENTREGA
-- Mesma RPC de sempre, com argumentos novos no fim. O cliente continua a
-- chamar com três; a gestão passa transportadora, embarque e nota interna.
DROP FUNCTION IF EXISTS public.update_order_status(uuid, public.order_status, text);
CREATE OR REPLACE FUNCTION public.update_order_status(
  p_order_id          uuid,
  p_status            public.order_status,
  p_notes             text DEFAULT NULL,
  p_carrier           text DEFAULT NULL,
  p_shipping_reference text DEFAULT NULL,
  p_internal_notes    text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_order       public.orders;
  v_item        record;
  v_alvo        record;
  v_sou_cliente boolean;
  v_from        text;
  v_to          text;
  v_transicao   text;
  v_permitido   text[];
  v_nota        text;
  v_detalhe     jsonb;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'É necessário iniciar sessão' USING ERRCODE = '28000';
  END IF;

  SELECT * INTO v_order FROM public.orders WHERE id = p_order_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Encomenda inexistente' USING ERRCODE = '22023';
  END IF;

  v_from := v_order.status::text;
  v_to   := p_status::text;
  v_transicao := v_from || '>' || v_to;

  v_sou_cliente := COALESCE(v_order.customer_id = auth.uid(), false)
                   AND NOT public.is_manager()
                   AND NOT public.is_store_seller()
                   AND NOT COALESCE(v_order.seller_id = auth.uid(), false);

  -- ------------------------------------------------------- autorização
  IF v_sou_cliente THEN
    -- O cliente nunca escolhe estados de preparação/transporte. Só cancela
    -- enquanto ainda dá tempo, ou confirma a recepção no último passo.
    IF v_to NOT IN ('cancelled', 'delivered') THEN
      RAISE EXCEPTION 'O cliente apenas pode cancelar ou confirmar a recepção'
        USING ERRCODE = '42501';
    END IF;
    IF v_to = 'delivered' AND v_from NOT IN ('arrived', 'ready_pickup', 'in_delivery') THEN
      RAISE EXCEPTION 'A encomenda ainda não chegou ao destino' USING ERRCODE = '42501';
    END IF;
    IF v_to = 'cancelled' AND v_from NOT IN ('pending', 'confirmed', 'preparing') THEN
      RAISE EXCEPTION 'Esta encomenda já não pode ser cancelada pelo cliente'
        USING ERRCODE = '42501';
    END IF;
    -- Campos internos nunca são escritos pelo cliente, mesmo que os envie.
    p_carrier := NULL;
    p_shipping_reference := NULL;
    p_internal_notes := NULL;
  ELSE
    IF NOT (
      public.is_manager()
      OR (public.is_store_seller() AND v_order.loja_id = public.minha_loja())
      OR v_order.seller_id = auth.uid()
    ) THEN
      RAISE EXCEPTION 'Sem permissão para alterar esta encomenda' USING ERRCODE = '42501';
    END IF;
    IF v_order.provincia_id IS NOT NULL AND NOT public.can_see_province(v_order.provincia_id) THEN
      RAISE EXCEPTION 'Encomenda de outra província' USING ERRCODE = '42501';
    END IF;
  END IF;

  IF v_from IN ('completed', 'delivered', 'cancelled') THEN
    RAISE EXCEPTION 'Encomenda já fechada não pode ser alterada' USING ERRCODE = '22023';
  END IF;
  IF v_from = v_to THEN
    RETURN jsonb_build_object('order_id', v_order.id, 'status', v_order.status, 'changed', false);
  END IF;

  -- ------------------------------------------------------- dois fluxos
  IF v_order.delivery_method = 'pickup' THEN
    IF v_to IN ('picked_up', 'shipped', 'in_transit', 'in_delivery', 'arrived') THEN
      RAISE EXCEPTION 'Levantamento na delegação não usa estados de transporte'
        USING ERRCODE = '22023';
    END IF;
    v_permitido := ARRAY[
      'pending>confirmed', 'confirmed>preparing', 'preparing>ready_pickup',
      'ready_pickup>delivered', 'pending>cancelled', 'confirmed>cancelled',
      'preparing>cancelled', 'ready_pickup>cancelled'
    ];
  ELSE
    IF v_to = 'ready_pickup' THEN
      RAISE EXCEPTION 'Entrega ao domicílio não usa «disponível para levantamento»'
        USING ERRCODE = '22023';
    END IF;
    -- `in_delivery` e `completed` são valores antigos: continuam aceites como
    -- equivalentes a «a caminho» e «entregue» para não partir histórios.
    v_permitido := ARRAY[
      'pending>confirmed', 'confirmed>preparing', 'preparing>picked_up',
      'picked_up>shipped', 'shipped>in_transit', 'preparing>in_delivery',
      'in_delivery>in_transit', 'in_transit>arrived', 'arrived>delivered',
      'in_delivery>delivered', 'pending>cancelled', 'confirmed>cancelled',
      'preparing>cancelled', 'picked_up>cancelled'
    ];
  END IF;

  -- Nunca se envia sem saber quanto custa o transporte. O total já não inclui
  -- a taxa enquanto ela estiver pendente; confirmá-la antes do embarque é o
  -- que garante que o cliente foi informado. Esta guarda vem **antes** da
  -- transição para a mensagem dizer exactamente o que falta fazer.
  IF v_order.delivery_method = 'delivery'
     AND v_order.delivery_fee_pendente
     AND v_to IN ('shipped', 'in_transit', 'arrived', 'delivered') THEN
    RAISE EXCEPTION 'Defina e confirme a taxa de entrega antes de expedir a encomenda'
      USING ERRCODE = '22023';
  END IF;

  IF NOT (v_transicao = ANY(v_permitido)) THEN
    RAISE EXCEPTION 'Transição de estado inválida: % → %', v_from, v_to
      USING ERRCODE = '22023';
  END IF;

  -- ------------------------------------------------------- stock
  IF v_to = 'delivered' OR v_to = 'completed' THEN
    FOR v_item IN
      SELECT oi.product_id, oi.quantity FROM public.order_items oi WHERE oi.order_id = v_order.id
    LOOP
      FOR v_alvo IN
        SELECT DISTINCT prov FROM unnest(ARRAY[v_order.provincia_id, NULL::uuid]) AS prov
      LOOP
        UPDATE public.inventory i
           SET quantity = GREATEST(i.quantity - v_item.quantity, 0),
               reserved_quantity = GREATEST(i.reserved_quantity - v_item.quantity, 0),
               updated_at = now()
         WHERE i.product_id = v_item.product_id
           AND i.provincia_id IS NOT DISTINCT FROM v_alvo.prov;
        IF FOUND THEN
          INSERT INTO public.inventory_movements (
            product_id, provincia_id, type, quantity, previous_quantity,
            new_quantity, reference, notes, created_by
          )
          SELECT v_item.product_id, i.provincia_id, 'out', v_item.quantity,
                 i.quantity + v_item.quantity, i.quantity, v_order.reference,
                 CASE WHEN v_sou_cliente THEN 'Entrega confirmada pelo cliente'
                      ELSE 'Encomenda entregue' END, auth.uid()
            FROM public.inventory i
           WHERE i.product_id = v_item.product_id
             AND i.provincia_id IS NOT DISTINCT FROM v_alvo.prov;
          EXIT;
        END IF;
      END LOOP;
    END LOOP;
  ELSIF v_to = 'cancelled' THEN
    FOR v_item IN
      SELECT oi.product_id, oi.quantity FROM public.order_items oi WHERE oi.order_id = v_order.id
    LOOP
      FOR v_alvo IN
        SELECT DISTINCT prov FROM unnest(ARRAY[v_order.provincia_id, NULL::uuid]) AS prov
      LOOP
        UPDATE public.inventory i
           SET reserved_quantity = GREATEST(i.reserved_quantity - v_item.quantity, 0),
               updated_at = now()
         WHERE i.product_id = v_item.product_id
           AND i.provincia_id IS NOT DISTINCT FROM v_alvo.prov;
        IF FOUND THEN EXIT; END IF;
      END LOOP;
    END LOOP;
  END IF;

  -- ------------------------------------------------------- gravação
  UPDATE public.orders o
     SET status = p_status,
         notes = COALESCE(p_notes, o.notes),
         shipping_carrier = COALESCE(NULLIF(btrim(p_carrier), ''), o.shipping_carrier),
         shipping_reference = COALESCE(NULLIF(btrim(p_shipping_reference), ''), o.shipping_reference),
         internal_notes = CASE WHEN v_sou_cliente THEN o.internal_notes
                               ELSE COALESCE(NULLIF(btrim(p_internal_notes), ''), o.internal_notes) END,
         payment_status = CASE WHEN v_to IN ('delivered', 'completed')
                               THEN 'paid'::public.payment_status ELSE o.payment_status END,
         delivered_at = CASE WHEN v_to IN ('delivered', 'completed') THEN now() ELSE o.delivered_at END,
         delivered_by = CASE WHEN v_to IN ('delivered', 'completed') THEN auth.uid() ELSE o.delivered_by END,
         updated_at = now()
   WHERE o.id = v_order.id;

  v_nota := NULLIF(btrim(p_notes), '');
  v_detalhe := jsonb_build_object(
    'modalidade', v_order.delivery_method,
    'tracking_code', v_order.tracking_code,
    'pelo_cliente', v_sou_cliente
  );
  IF NOT v_sou_cliente AND COALESCE(btrim(p_carrier), '') <> '' THEN
    v_detalhe := v_detalhe || jsonb_build_object('transportadora', btrim(p_carrier));
  END IF;
  IF NOT v_sou_cliente AND COALESCE(btrim(p_shipping_reference), '') <> '' THEN
    v_detalhe := v_detalhe || jsonb_build_object('referencia_embarque', btrim(p_shipping_reference));
  END IF;

  INSERT INTO public.order_status_history
    (order_id, status, previous_status, changed_by, notes, detalhe, publico)
  VALUES
    (v_order.id, p_status, v_order.status, auth.uid(), v_nota, v_detalhe, true);

  IF NOT v_sou_cliente AND COALESCE(btrim(p_internal_notes), '') <> '' THEN
    INSERT INTO public.order_status_history
      (order_id, status, previous_status, changed_by, notes, detalhe, publico)
    VALUES
      (v_order.id, p_status, v_order.status, auth.uid(), btrim(p_internal_notes),
       jsonb_build_object('interno', true), false);
  END IF;

  IF NOT v_sou_cliente THEN
    PERFORM public.auditar_encomenda(
      v_order.id, 'encomenda.estado',
      jsonb_build_object('status', v_from, 'transportadora', v_order.shipping_carrier,
                         'embarque', v_order.shipping_reference),
      jsonb_build_object('status', v_to, 'transportadora', p_carrier,
                         'embarque', p_shipping_reference, 'nota_interna', p_internal_notes));
  END IF;

  PERFORM public.notificar_encomenda(
    v_order.id,
    CASE v_to
      WHEN 'delivered' THEN 'Encomenda entregue'
      WHEN 'cancelled' THEN 'Encomenda cancelada'
      ELSE format('Encomenda: %s', replace(initcap(v_to), '_', ' '))
    END,
    format('A encomenda %s passou a (%s).', v_order.tracking_code, v_to));

  RETURN jsonb_build_object(
    'order_id', v_order.id, 'reference', v_order.reference,
    'tracking_code', v_order.tracking_code,
    'status', p_status, 'changed', true, 'pelo_cliente', v_sou_cliente);
END;
$$;

GRANT EXECUTE ON FUNCTION public.update_order_status(
  uuid, public.order_status, text, text, text, text) TO authenticated;

-- ------------------------------------------------------------- 8. RLS
-- O cliente não actualiza a tabela directamente: todas as mudanças passam
-- pela RPC, que valida transição, taxa e autor. Assim não há UPDATE à mão
-- que mude estado, total ou transportadora.
DROP POLICY IF EXISTS orders_update_manager_seller ON public.orders;
CREATE POLICY orders_update_manager_seller ON public.orders
  FOR UPDATE TO authenticated
  USING (
    (
      public.can_manage_province(orders.provincia_id)
      OR (public.is_store_seller() AND orders.loja_id = public.minha_loja())
      OR orders.seller_id = auth.uid()
    )
    AND public.can_see_province(orders.provincia_id)
  )
  WITH CHECK (
    (
      public.can_manage_province(orders.provincia_id)
      OR (public.is_store_seller() AND orders.loja_id = public.minha_loja())
      OR orders.seller_id = auth.uid()
    )
    AND public.can_see_province(orders.provincia_id)
  );

-- O histórico público mostra o estado e a hora; notas internas da equipa
-- (publico = false) ficam só para a equipa da província.
DROP POLICY IF EXISTS order_status_history_select ON public.order_status_history;
CREATE POLICY order_status_history_select ON public.order_status_history
  FOR SELECT TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.orders o
      WHERE o.id = order_status_history.order_id
        AND public.can_see_province(o.provincia_id)
        AND (
          (
            o.customer_id = auth.uid()
            AND order_status_history.publico
          )
          OR o.seller_id = auth.uid()
          OR public.is_manager()
          OR public.is_store_seller()
        )
    )
  );

DROP POLICY IF EXISTS order_status_history_insert ON public.order_status_history;
CREATE POLICY order_status_history_insert ON public.order_status_history
  FOR INSERT TO authenticated
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.orders o
      WHERE o.id = order_status_history.order_id
        AND (
          public.can_manage_province(o.provincia_id)
          OR (public.is_store_seller() AND o.loja_id = public.minha_loja())
        )
    )
  );


-- ###########################################################################
-- ##  PAGAMENTOS, EXCEPÇÕES PROVINCIAIS E VALIDAÇÃO MANUAL
-- ###########################################################################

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


-- ###########################################################################
-- ##  CHECKOUT, PAGAMENTO E RASTREIO TAMBÉM PARA REVENDEDORES
-- ###########################################################################

-- =============================================================================
-- 0050 — CHECKOUT, PAGAMENTO E RASTREAMENTO TAMBÉM PARA REVENDEDORES
-- =============================================================================
-- Evolui 0048/0049 sem criar uma segunda tabela de encomendas.
--
-- Um revendedor passa a comprar pela MESMA `orders` que o cliente final:
--   · `orders.tipo_conta` identifica `cliente` ou `revendedor`;
--   · `order_items.unit_price` fica com o PREÇO DE REVENDA congelado;
--   · a política financeira (0049), o rastreio, a taxa, o histórico, o RLS e
--     a auditoria são exactamente os mesmos;
--   · o mínimo de unidades do revendedor é o acordo da casa (10 por defeito).
--
-- A autorização comercial individual passa a poder ser dada à conta do
-- revendedor, tal como à conta do cliente. O simples papel `reseller` não
-- concede dispensa de pagamento antecipado.
--
-- Idempotente. Não altera catálogo, comissões, stock nem preços escritos.
-- =============================================================================

-- ------------------------------------------------------------ 1. IDENTIDADE
ALTER TABLE public.orders
  ADD COLUMN IF NOT EXISTS tipo_conta text NOT NULL DEFAULT 'cliente'
    CHECK (tipo_conta IN ('cliente', 'revendedor'));

CREATE INDEX IF NOT EXISTS idx_orders_tipo_conta
  ON public.orders (tipo_conta, created_at DESC);

COMMENT ON COLUMN public.orders.tipo_conta IS
  'Identifica se a encomenda foi feita por cliente final ou por revendedor. Não muda preço nem RLS.';

-- Encomendas antigas: a identidade vem do perfil real, nunca do texto livre.
UPDATE public.orders o
   SET tipo_conta = 'revendedor'
  FROM public.profiles p
 WHERE p.id = o.customer_id
   AND p.role = 'reseller'
   AND o.tipo_conta <> 'revendedor';

-- ------------------------------------------------- 2. PLACE_ORDER PARTILHADO
-- A assinatura antiga (11 argumentos) é substituída. O argumento novo tem
-- DEFAULT: o checkout de cliente continua a funcionar sem alteração e o
-- checkout de revendedor envia `p_tipo_conta => 'revendedor'`.
DROP FUNCTION IF EXISTS public.place_order(
  jsonb, text, text, text, text, text, uuid, text, text, text, text
);

CREATE OR REPLACE FUNCTION public.place_order(
  p_items                    jsonb,
  p_delivery_method          text DEFAULT 'pickup',
  p_delivery_address         text DEFAULT NULL,
  p_contact_phone            text DEFAULT NULL,
  p_notes                    text DEFAULT NULL,
  p_client_ref               text DEFAULT NULL,
  p_delivery_provincia_id    uuid DEFAULT NULL,
  p_delivery_municipio       text DEFAULT NULL,
  p_delivery_bairro          text DEFAULT NULL,
  p_delivery_rua             text DEFAULT NULL,
  p_delivery_ponto_referencia text DEFAULT NULL,
  p_tipo_conta               text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_uid         uuid := auth.uid();
  v_order_id    uuid;
  v_ref         text;
  v_codigo      text;
  v_item        jsonb;
  v_prod        record;
  v_inv         record;
  v_prov        uuid;             -- província operacional (stock)
  v_destino     uuid;             -- província de entrega ou levantamento
  v_loja        uuid;
  v_qty         int;
  v_price       numeric(12,2);
  v_total       numeric(12,2) := 0;
  v_taxa        numeric(12,2) := 0;
  v_pendente    boolean := false;
  v_endereco    text;
  v_existing    public.orders;
  v_tipo        text;
  v_rev         uuid;
  v_min_unidades int := 10;
  v_unidades    int := 0;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'É necessário iniciar sessão' USING ERRCODE = '28000';
  END IF;

  -- Cliente final e revendedor partilham o mesmo caminho de encomenda.
  IF NOT (public.is_customer() OR public.is_reseller()) THEN
    RAISE EXCEPTION 'Apenas clientes e revendedores podem criar encomendas'
      USING ERRCODE = '42501';
  END IF;
  IF p_items IS NULL OR jsonb_typeof(p_items) <> 'array' OR jsonb_array_length(p_items) = 0 THEN
    RAISE EXCEPTION 'O carrinho está vazio' USING ERRCODE = '22023';
  END IF;
  IF p_delivery_method NOT IN ('pickup', 'delivery') THEN
    RAISE EXCEPTION 'Modalidade de entrega inválida' USING ERRCODE = '22023';
  END IF;

  -- O tipo nunca é inventado a partir de um campo gravado pelo browser: quem
  -- decide é o papel autenticado. O revendedor não pode pedir preço de cliente.
  IF public.is_reseller() THEN
    v_tipo := 'revendedor';
    IF COALESCE(p_tipo_conta, 'revendedor') <> 'revendedor' THEN
      RAISE EXCEPTION 'Revendedores só podem criar encomendas de revenda'
        USING ERRCODE = '42501';
    END IF;
    IF NOT public.revendedor_activo() THEN
      RAISE EXCEPTION 'A sua ficha de revendedor não está activa'
        USING ERRCODE = '42501';
    END IF;
    v_rev := public.meu_revendedor();
    SELECT COALESCE(NULLIF(r.minimo_unidades, 0),
                    public.config_revenda('revenda_minimo_unidades', 10)::int)
      INTO v_min_unidades
      FROM public.revendedores r
     WHERE r.id = v_rev;
    v_min_unidades := COALESCE(v_min_unidades, 10);
  ELSE
    v_tipo := 'cliente';
    IF p_tipo_conta IS NOT NULL AND p_tipo_conta <> 'cliente' THEN
      RAISE EXCEPTION 'Sem permissão para criar encomendas de revenda'
        USING ERRCODE = '42501';
    END IF;
  END IF;

  v_prov := public.my_province();

  IF p_delivery_method = 'delivery' THEN
    IF p_delivery_provincia_id IS NULL OR NOT EXISTS (
      SELECT 1 FROM public.provincias pr
      WHERE pr.id = p_delivery_provincia_id AND pr.is_active
    ) THEN
      RAISE EXCEPTION 'Indique uma província de entrega válida' USING ERRCODE = '22023';
    END IF;
    IF COALESCE(btrim(p_delivery_municipio), '') = '' THEN
      RAISE EXCEPTION 'Indique o município de entrega' USING ERRCODE = '22023';
    END IF;
    IF COALESCE(btrim(p_delivery_bairro), '') = '' THEN
      RAISE EXCEPTION 'Indique o bairro de entrega' USING ERRCODE = '22023';
    END IF;
    IF COALESCE(btrim(p_delivery_rua), '') = '' THEN
      RAISE EXCEPTION 'Indique a rua de entrega' USING ERRCODE = '22023';
    END IF;
    IF COALESCE(btrim(p_delivery_ponto_referencia), '') = '' THEN
      RAISE EXCEPTION 'Indique o ponto de referência de entrega' USING ERRCODE = '22023';
    END IF;

    v_destino := p_delivery_provincia_id;
    v_prov    := p_delivery_provincia_id;
    v_endereco := concat_ws(', ',
      'Município ' || btrim(p_delivery_municipio),
      'Bairro ' || btrim(p_delivery_bairro),
      'Rua ' || btrim(p_delivery_rua),
      'Ponto de referência: ' || btrim(p_delivery_ponto_referencia));

    v_taxa := public.taxa_entrega(v_destino);
    IF v_taxa IS NULL THEN
      v_taxa := 0;
      v_pendente := true;
    END IF;
  ELSE
    -- Levantamento na delegação de Luanda, para clientes e revendedores.
    SELECT pr.id INTO v_destino FROM public.provincias pr WHERE pr.slug = 'luanda';
    SELECT l.id INTO v_loja
      FROM public.lojas l JOIN public.provincias pr ON pr.id = l.provincia_id
     WHERE pr.slug = 'luanda' AND l.is_default AND l.is_active
     LIMIT 1;
    IF v_loja IS NULL THEN
      SELECT l.id INTO v_loja
        FROM public.lojas l JOIN public.provincias pr ON pr.id = l.provincia_id
       WHERE pr.slug = 'luanda' AND l.is_active
       LIMIT 1;
    END IF;
    v_taxa := 0;
    v_pendente := false;
  END IF;

  IF p_client_ref IS NOT NULL THEN
    SELECT * INTO v_existing
    FROM public.orders o
    WHERE o.customer_id = v_uid AND o.client_ref = p_client_ref;
    IF FOUND THEN
      RETURN jsonb_build_object(
        'order_id', v_existing.id,
        'reference', v_existing.reference,
        'tracking_code', v_existing.tracking_code,
        'total', v_existing.total_amount,
        'delivery_fee', v_existing.delivery_fee,
        'delivery_fee_pendente', v_existing.delivery_fee_pendente,
        'tipo_conta', v_existing.tipo_conta,
        'duplicated', true
      );
    END IF;
  END IF;

  v_ref := public.generate_order_reference();
  v_codigo := public.gerar_codigo_rastreio();

  INSERT INTO public.orders (
    reference, tracking_code, client_ref, customer_id, status, total_amount,
    delivery_method, delivery_address, contact_phone, notes, payment_status,
    provincia_id, delivery_fee, delivery_fee_pendente, loja_id,
    delivery_provincia_id, delivery_municipio, delivery_bairro, delivery_rua,
    delivery_ponto_referencia, pickup_store_id, tipo_conta
  )
  VALUES (
    v_ref, v_codigo, p_client_ref, v_uid, 'pending', 0,
    p_delivery_method, NULLIF(v_endereco, ''), NULLIF(btrim(p_contact_phone), ''),
    NULLIF(btrim(p_notes), ''), 'pending', v_prov, v_taxa, v_pendente, v_loja,
    v_destino, NULLIF(btrim(p_delivery_municipio), ''),
    NULLIF(btrim(p_delivery_bairro), ''), NULLIF(btrim(p_delivery_rua), ''),
    NULLIF(btrim(p_delivery_ponto_referencia), ''), v_loja, v_tipo
  )
  RETURNING id INTO v_order_id;

  FOR v_item IN SELECT * FROM jsonb_array_elements(p_items) LOOP
    v_qty := COALESCE((v_item->>'quantity')::int, 0);
    IF v_qty <= 0 THEN
      RAISE EXCEPTION 'Quantidade inválida' USING ERRCODE = '22023';
    END IF;
    v_unidades := v_unidades + v_qty;

    SELECT p.id, p.name, p.is_active, p.provincia_id INTO v_prod
    FROM public.products p WHERE p.id = (v_item->>'product_id')::uuid;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Produto inexistente' USING ERRCODE = '22023';
    END IF;
    IF NOT v_prod.is_active THEN
      RAISE EXCEPTION 'Produto indisponível: %', v_prod.name USING ERRCODE = '22023';
    END IF;
    IF v_prod.provincia_id IS NOT NULL AND v_prod.provincia_id IS DISTINCT FROM v_prov THEN
      RAISE EXCEPTION 'O produto % não está disponível na sua província', v_prod.name
        USING ERRCODE = '42501';
    END IF;

    IF v_tipo = 'revendedor' THEN
      -- Nunca se cobra preço de cliente final a um revendedor. O preço escrito
      -- na tabela 2026 é o único preço de aquisição aceite; `NULL` não vira 0.
      v_price := public.preco_revenda_escrito(v_prod.id);
      IF v_price IS NULL THEN
        RAISE EXCEPTION 'O produto % não tem preço de revenda definido', v_prod.name
          USING ERRCODE = '22023';
      END IF;
    ELSE
      v_price := public.preco_efetivo(v_prod.id, v_prov);
    END IF;

    SELECT i.id INTO v_inv
    FROM public.inventory i
    WHERE i.product_id = v_prod.id AND i.provincia_id IS NOT DISTINCT FROM v_prov
    LIMIT 1;
    IF NOT FOUND AND v_prov IS NOT NULL THEN
      SELECT i.id INTO v_inv
      FROM public.inventory i
      WHERE i.product_id = v_prod.id AND i.provincia_id IS NULL LIMIT 1;
    END IF;
    IF v_inv.id IS NULL THEN
      SELECT i.id INTO v_inv
      FROM public.inventory i JOIN public.provincias pr ON pr.id = i.provincia_id
      WHERE i.product_id = v_prod.id AND pr.is_default
      ORDER BY i.updated_at DESC LIMIT 1;
    END IF;

    IF v_inv.id IS NOT NULL THEN
      UPDATE public.inventory i
         SET reserved_quantity = i.reserved_quantity + v_qty, updated_at = now()
       WHERE i.id = v_inv.id AND (i.quantity - i.reserved_quantity) >= v_qty;
      IF NOT FOUND THEN
        RAISE EXCEPTION 'Stock insuficiente para %', v_prod.name USING ERRCODE = '22023';
      END IF;
    END IF;

    INSERT INTO public.order_items (order_id, product_id, quantity, unit_price, total_price)
    VALUES (v_order_id, v_prod.id, v_qty, v_price, v_price * v_qty);
  END LOOP;

  IF v_tipo = 'revendedor' AND v_unidades < v_min_unidades THEN
    RAISE EXCEPTION
      'Encomendas de revenda exigem pelo menos % unidades. Esta tem %.',
      v_min_unidades, v_unidades
      USING ERRCODE = '22023';
  END IF;

  SELECT COALESCE(o.total_amount, 0) INTO v_total
  FROM public.orders o WHERE o.id = v_order_id;

  INSERT INTO public.order_status_history (order_id, status, previous_status, changed_by, notes, detalhe)
  VALUES (
    v_order_id, 'pending', NULL, v_uid,
    CASE WHEN v_tipo = 'revendedor' THEN 'Encomenda de revenda criada' ELSE 'Encomenda criada' END,
    jsonb_build_object(
      'modalidade', p_delivery_method,
      'tracking_code', v_codigo,
      'taxa_pendente', v_pendente,
      'tipo_conta', v_tipo,
      'preco_base', CASE WHEN v_tipo = 'revendedor' THEN 'precos_revenda' ELSE 'catalogo' END
    )
  );

  PERFORM public.notificar_encomenda(
    v_order_id, 'Encomenda registada',
    format('A encomenda %s foi registada. Código de rastreio: %s.', v_codigo, v_codigo)
  );

  RETURN jsonb_build_object(
    'order_id', v_order_id,
    'reference', v_ref,
    'tracking_code', v_codigo,
    'total', v_total,
    'delivery_fee', v_taxa,
    'delivery_fee_pendente', v_pendente,
    'modalidade', p_delivery_method,
    'tipo_conta', v_tipo,
    'duplicated', false
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.place_order(
  jsonb, text, text, text, text, text, uuid, text, text, text, text, text
) TO authenticated;

-- ------------------------------------------- 3. AUTORIZAÇÃO POR CONTA
-- A dispensa é da PESSOA (cliente ou revendedor), não do papel. O resto da
-- função — responsável, validade, província, histórico, auditoria, notificação
-- — mantém-se exactamente como na 0049.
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

  SELECT * INTO v_cliente
    FROM public.profiles
   WHERE id = p_customer_id
     AND role IN ('customer'::public.user_role, 'reseller'::public.user_role);
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Conta de cliente ou revendedor inexistente' USING ERRCODE = '22023';
  END IF;
  IF NOT public.can_manage_province(v_cliente.provincia_id) AND NOT public.is_owner() THEN
    RAISE EXCEPTION 'Conta de outra província' USING ERRCODE = '42501';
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
          jsonb_build_object('conta_id', p_customer_id, 'papel', v_cliente.role::text,
                             'valida_ate', p_valida_ate, 'provincia_id', p_provincia_id,
                             'observacao', p_observacao));

  INSERT INTO public.notifications (user_id, type, title, body, data)
  VALUES (p_customer_id, 'pagamento', 'Pagamento combinado autorizado',
          'A gestão INUKA autorizou o pagamento combinado nas suas encomendas.',
          jsonb_build_object('autorizacao_id', v_id, 'concedida_por', auth.uid()));

  RETURN jsonb_build_object('id', v_id, 'customer_id', p_customer_id, 'activa', true);
END;
$$;

GRANT EXECUTE ON FUNCTION public.autorizar_pagamento_combinado(
  uuid, timestamptz, uuid, text
) TO authenticated;


-- ###########################################################################
-- ##  CENTRAL DE PEDIDOS: POLÍTICAS EM FALTA E CONTAGENS REAIS
-- ###########################################################################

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


-- ###########################################################################
-- ##  FLUXO ÚNICO DE ESTADOS DA ENCOMENDA E CONFIRMAÇÃO DE RECEBIMENTO
-- ###########################################################################

-- =============================================================================
--  0052 — FLUXO ÚNICO E SINCRONIZADO DE ESTADOS DO PEDIDO
-- =============================================================================
--  PORQUÊ
--  Havia dois conjuntos de estados para a mesma encomenda: o do cliente
--  (pendente → confirmado → preparação → …) e o da gestão/logística, com
--  estados intermédios que ninguém usava (`picked_up`, `shipped`, `in_transit`,
--  `arrived`) e estados contraditórios entre modalidades (um levantamento em
--  «em entrega», uma entrega em «pronto para retirada»). O painel do gestor
--  mostrava todos os estados como botões e a base recusava quase todos.
--
--  AGORA HÁ UM SÓ FLUXO, IGUAL PARA CLIENTE, REVENDEDOR E GESTÃO:
--
--    pending ──▶ confirmed ──▶ preparing ──┬─▶ ready_pickup ──▶ delivered ──▶ completed
--                                          └─▶ in_delivery ───▶ delivered ──▶ completed
--
--  * `ready_pickup` só existe na RETIRADA NA LOJA.
--  * `in_delivery` só existe na ENTREGA AO CLIENTE.
--  * `cancelled` é possível só antes de sair para entrega/levantamento.
--  * A gestão avança o processo; o cliente acompanha em tempo real e, quando
--    a encomenda fica CONCLUÍDA, pode marcar «Confirmo que recebi o pedido»
--    (opcional, comprovativo de recebimento, não altera o estado).
--
--  NADA SE APAGA: os estados antigos são normalizados para o estado
--  equivalente do fluxo único e cada normalização fica no histórico.
-- =============================================================================

-- ------------------------------------------------ 1. CONFIRMAÇÃO DE RECEBIMENTO
ALTER TABLE public.orders
  ADD COLUMN IF NOT EXISTS receipt_confirmed_at timestamptz,
  ADD COLUMN IF NOT EXISTS receipt_confirmed_by uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS completed_at timestamptz;

COMMENT ON COLUMN public.orders.receipt_confirmed_at IS
  '0052: quando o destinatário confirmou «Confirmo que recebi o pedido» (opcional).';
COMMENT ON COLUMN public.orders.completed_at IS
  '0052: quando a gestão marcou a encomenda como CONCLUÍDO.';

-- ------------------------------------------ 2. NORMALIZAR ESTADOS ANTIGOS
-- A trava financeira da 0049 não se aplica a uma correcção de vocabulário:
-- não é um avanço operacional, é a mesma situação com o nome do fluxo único.
ALTER TABLE public.orders DISABLE TRIGGER trg_politica_pagamento_orders;

INSERT INTO public.order_status_history
  (order_id, status, previous_status, changed_by, notes, detalhe, publico)
SELECT o.id,
       CASE
         WHEN o.status::text IN ('picked_up', 'shipped', 'in_transit', 'arrived') THEN
           CASE WHEN o.delivery_method = 'pickup'
                THEN 'ready_pickup'::public.order_status
                ELSE 'in_delivery'::public.order_status END
         WHEN o.status = 'ready_pickup' AND o.delivery_method = 'delivery'
           THEN 'in_delivery'::public.order_status
         WHEN o.status = 'in_delivery' AND o.delivery_method = 'pickup'
           THEN 'ready_pickup'::public.order_status
       END,
       o.status,
       NULL,
       'Estado normalizado para o fluxo único de pedidos (0052).',
       jsonb_build_object('normalizacao', true, 'estado_anterior', o.status::text),
       true
  FROM public.orders o
 WHERE o.status::text IN ('picked_up', 'shipped', 'in_transit', 'arrived')
    OR (o.status = 'ready_pickup' AND o.delivery_method = 'delivery')
    OR (o.status = 'in_delivery' AND o.delivery_method = 'pickup');

UPDATE public.orders o
   SET status = CASE
         WHEN o.status::text IN ('picked_up', 'shipped', 'in_transit', 'arrived') THEN
           CASE WHEN o.delivery_method = 'pickup'
                THEN 'ready_pickup'::public.order_status
                ELSE 'in_delivery'::public.order_status END
         WHEN o.status = 'ready_pickup' AND o.delivery_method = 'delivery'
           THEN 'in_delivery'::public.order_status
         WHEN o.status = 'in_delivery' AND o.delivery_method = 'pickup'
           THEN 'ready_pickup'::public.order_status
       END,
       updated_at = now()
 WHERE o.status::text IN ('picked_up', 'shipped', 'in_transit', 'arrived')
    OR (o.status = 'ready_pickup' AND o.delivery_method = 'delivery')
    OR (o.status = 'in_delivery' AND o.delivery_method = 'pickup');

UPDATE public.orders o
   SET completed_at = COALESCE(o.delivered_at, o.updated_at, now())
 WHERE o.status = 'completed' AND o.completed_at IS NULL;

ALTER TABLE public.orders ENABLE TRIGGER trg_politica_pagamento_orders;

-- ------------------------------------------ 3. MÁQUINA DE ESTADOS ÚNICA
CREATE OR REPLACE FUNCTION public.update_order_status(
  p_order_id          uuid,
  p_status            public.order_status,
  p_notes             text DEFAULT NULL,
  p_carrier           text DEFAULT NULL,
  p_shipping_reference text DEFAULT NULL,
  p_internal_notes    text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_order       public.orders;
  v_item        record;
  v_alvo        record;
  v_sou_cliente boolean;
  v_from        text;
  v_to          text;
  v_transicao   text;
  v_permitido   text[];
  v_nota        text;
  v_detalhe     jsonb;
  v_rotulo      text;
  v_titulo      text;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'É necessário iniciar sessão' USING ERRCODE = '28000';
  END IF;

  SELECT * INTO v_order FROM public.orders WHERE id = p_order_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Encomenda inexistente' USING ERRCODE = '22023';
  END IF;

  v_from := v_order.status::text;
  v_to   := p_status::text;
  v_transicao := v_from || '>' || v_to;

  v_sou_cliente := COALESCE(v_order.customer_id = auth.uid(), false)
                   AND NOT public.is_manager()
                   AND NOT public.is_store_seller()
                   AND NOT COALESCE(v_order.seller_id = auth.uid(), false);

  -- ------------------------------------------------------- autorização
  IF v_sou_cliente THEN
    -- O cliente acompanha e pode cancelar cedo; não conduz a logística.
    -- A confirmação de recebimento é à parte (`confirmar_recebimento_encomenda`).
    IF v_to <> 'cancelled' THEN
      RAISE EXCEPTION
        'O estado da encomenda é controlado pela gestão INUKA. Use «Confirmo que recebi o pedido» quando a encomenda estiver concluída.'
        USING ERRCODE = '42501';
    END IF;
    IF v_from NOT IN ('pending', 'confirmed', 'preparing', 'ready_pickup') THEN
      RAISE EXCEPTION 'Esta encomenda já não pode ser cancelada pelo cliente'
        USING ERRCODE = '42501';
    END IF;
    -- Campos internos nunca são escritos pelo cliente, mesmo que os envie.
    p_carrier := NULL;
    p_shipping_reference := NULL;
    p_internal_notes := NULL;
  ELSE
    IF NOT (
      public.is_manager()
      OR (public.is_store_seller() AND v_order.loja_id = public.minha_loja())
      OR v_order.seller_id = auth.uid()
    ) THEN
      RAISE EXCEPTION 'Sem permissão para alterar esta encomenda' USING ERRCODE = '42501';
    END IF;
    IF v_order.provincia_id IS NOT NULL AND NOT public.can_see_province(v_order.provincia_id) THEN
      RAISE EXCEPTION 'Encomenda de outra província' USING ERRCODE = '42501';
    END IF;
  END IF;

  IF v_from IN ('completed', 'cancelled') THEN
    IF v_from = v_to THEN
      RETURN jsonb_build_object('order_id', v_order.id, 'status', v_order.status, 'changed', false);
    END IF;
    RAISE EXCEPTION 'Encomenda já fechada não pode ser alterada' USING ERRCODE = '22023';
  END IF;
  IF v_from = v_to THEN
    RETURN jsonb_build_object('order_id', v_order.id, 'status', v_order.status, 'changed', false);
  END IF;

  -- Estados que deixaram de existir no fluxo único.
  IF v_to IN ('picked_up', 'shipped', 'in_transit', 'arrived') THEN
    RAISE EXCEPTION 'O estado «%» foi descontinuado. Use «Em entrega» ou «Entregue».', v_to
      USING ERRCODE = '22023';
  END IF;

  -- ------------------------------------------------------- dois fluxos
  IF v_order.delivery_method = 'pickup' THEN
    IF v_to = 'in_delivery' THEN
      RAISE EXCEPTION 'A retirada na loja não usa o estado «Em entrega».' USING ERRCODE = '22023';
    END IF;
    v_permitido := ARRAY[
      'pending>confirmed', 'pending>cancelled',
      'confirmed>preparing', 'confirmed>cancelled',
      'preparing>ready_pickup', 'preparing>cancelled',
      'ready_pickup>delivered', 'ready_pickup>cancelled',
      'delivered>completed'
    ];
  ELSE
    IF v_to = 'ready_pickup' THEN
      RAISE EXCEPTION 'A entrega ao cliente não usa o estado «Pronto para retirada».'
        USING ERRCODE = '22023';
    END IF;
    v_permitido := ARRAY[
      'pending>confirmed', 'pending>cancelled',
      'confirmed>preparing', 'confirmed>cancelled',
      'preparing>in_delivery', 'preparing>cancelled',
      'in_delivery>delivered',
      'delivered>completed'
    ];
  END IF;

  -- Nunca se sai para entrega sem saber quanto custa o transporte.
  IF v_order.delivery_method = 'delivery'
     AND v_order.delivery_fee_pendente
     AND v_to IN ('in_delivery', 'delivered', 'completed') THEN
    RAISE EXCEPTION 'Defina e confirme a taxa de entrega antes de expedir a encomenda'
      USING ERRCODE = '22023';
  END IF;

  IF NOT (v_transicao = ANY(v_permitido)) THEN
    RAISE EXCEPTION 'Transição de estado inválida: % → %', v_from, v_to
      USING ERRCODE = '22023';
  END IF;

  -- ------------------------------------------------------- stock
  -- A saída de stock acontece uma só vez: na ENTREGA (delivered). `completed`
  -- é apenas o fecho administrativo e já não volta a baixar stock.
  IF v_to = 'delivered' THEN
    FOR v_item IN
      SELECT oi.product_id, oi.quantity FROM public.order_items oi WHERE oi.order_id = v_order.id
    LOOP
      FOR v_alvo IN
        SELECT DISTINCT prov FROM unnest(ARRAY[v_order.provincia_id, NULL::uuid]) AS prov
      LOOP
        UPDATE public.inventory i
           SET quantity = GREATEST(i.quantity - v_item.quantity, 0),
               reserved_quantity = GREATEST(i.reserved_quantity - v_item.quantity, 0),
               updated_at = now()
         WHERE i.product_id = v_item.product_id
           AND i.provincia_id IS NOT DISTINCT FROM v_alvo.prov;
        IF FOUND THEN
          INSERT INTO public.inventory_movements (
            product_id, provincia_id, type, quantity, previous_quantity,
            new_quantity, reference, notes, created_by
          )
          SELECT v_item.product_id, i.provincia_id, 'out', v_item.quantity,
                 i.quantity + v_item.quantity, i.quantity, v_order.reference,
                 'Encomenda entregue', auth.uid()
            FROM public.inventory i
           WHERE i.product_id = v_item.product_id
             AND i.provincia_id IS NOT DISTINCT FROM v_alvo.prov;
          EXIT;
        END IF;
      END LOOP;
    END LOOP;
  ELSIF v_to = 'cancelled' THEN
    FOR v_item IN
      SELECT oi.product_id, oi.quantity FROM public.order_items oi WHERE oi.order_id = v_order.id
    LOOP
      FOR v_alvo IN
        SELECT DISTINCT prov FROM unnest(ARRAY[v_order.provincia_id, NULL::uuid]) AS prov
      LOOP
        UPDATE public.inventory i
           SET reserved_quantity = GREATEST(i.reserved_quantity - v_item.quantity, 0),
               updated_at = now()
         WHERE i.product_id = v_item.product_id
           AND i.provincia_id IS NOT DISTINCT FROM v_alvo.prov;
        IF FOUND THEN EXIT; END IF;
      END LOOP;
    END LOOP;
  END IF;

  -- ------------------------------------------------------- gravação
  UPDATE public.orders o
     SET status = p_status,
         notes = COALESCE(p_notes, o.notes),
         shipping_carrier = COALESCE(NULLIF(btrim(p_carrier), ''), o.shipping_carrier),
         shipping_reference = COALESCE(NULLIF(btrim(p_shipping_reference), ''), o.shipping_reference),
         internal_notes = CASE WHEN v_sou_cliente THEN o.internal_notes
                               ELSE COALESCE(NULLIF(btrim(p_internal_notes), ''), o.internal_notes) END,
         payment_status = CASE WHEN v_to = 'delivered'
                               THEN 'paid'::public.payment_status ELSE o.payment_status END,
         delivered_at = CASE WHEN v_to = 'delivered' THEN now() ELSE o.delivered_at END,
         delivered_by = CASE WHEN v_to = 'delivered' THEN auth.uid() ELSE o.delivered_by END,
         completed_at = CASE WHEN v_to = 'completed' THEN now() ELSE o.completed_at END,
         updated_at = now()
   WHERE o.id = v_order.id;

  v_rotulo := CASE v_to
    WHEN 'confirmed'    THEN 'Confirmado'
    WHEN 'preparing'    THEN 'Em preparação'
    WHEN 'ready_pickup' THEN 'Pronto para retirada'
    WHEN 'in_delivery'  THEN 'Em entrega'
    WHEN 'delivered'    THEN 'Entregue'
    WHEN 'completed'    THEN 'Concluído'
    WHEN 'cancelled'    THEN 'Cancelado'
    ELSE initcap(replace(v_to, '_', ' '))
  END;

  v_nota := NULLIF(btrim(p_notes), '');
  v_detalhe := jsonb_build_object(
    'modalidade', v_order.delivery_method,
    'tracking_code', v_order.tracking_code,
    'pelo_cliente', v_sou_cliente
  );
  IF NOT v_sou_cliente AND COALESCE(btrim(p_carrier), '') <> '' THEN
    v_detalhe := v_detalhe || jsonb_build_object('transportadora', btrim(p_carrier));
  END IF;
  IF NOT v_sou_cliente AND COALESCE(btrim(p_shipping_reference), '') <> '' THEN
    v_detalhe := v_detalhe || jsonb_build_object('referencia_embarque', btrim(p_shipping_reference));
  END IF;

  INSERT INTO public.order_status_history
    (order_id, status, previous_status, changed_by, notes, detalhe, publico)
  VALUES
    (v_order.id, p_status, v_order.status, auth.uid(), v_nota, v_detalhe, true);

  IF NOT v_sou_cliente AND COALESCE(btrim(p_internal_notes), '') <> '' THEN
    INSERT INTO public.order_status_history
      (order_id, status, previous_status, changed_by, notes, detalhe, publico)
    VALUES
      (v_order.id, p_status, v_order.status, auth.uid(), btrim(p_internal_notes),
       jsonb_build_object('interno', true), false);
  END IF;

  IF NOT v_sou_cliente THEN
    PERFORM public.auditar_encomenda(
      v_order.id, 'encomenda.estado',
      jsonb_build_object('status', v_from, 'transportadora', v_order.shipping_carrier,
                         'embarque', v_order.shipping_reference),
      jsonb_build_object('status', v_to, 'transportadora', p_carrier,
                         'embarque', p_shipping_reference, 'nota_interna', p_internal_notes));
  END IF;

  v_titulo := CASE v_to
    WHEN 'confirmed'    THEN 'Encomenda confirmada'
    WHEN 'preparing'    THEN 'Encomenda em preparação'
    WHEN 'ready_pickup' THEN 'Pronto para retirada'
    WHEN 'in_delivery'  THEN 'Encomenda em entrega'
    WHEN 'delivered'    THEN 'Encomenda entregue'
    WHEN 'completed'    THEN 'Encomenda concluída'
    WHEN 'cancelled'    THEN 'Encomenda cancelada'
    ELSE 'Encomenda actualizada'
  END;

  PERFORM public.notificar_encomenda(
    v_order.id,
    v_titulo,
    format('A encomenda %s está agora em «%s».',
           COALESCE(v_order.tracking_code, v_order.reference), v_rotulo));

  RETURN jsonb_build_object(
    'order_id', v_order.id, 'reference', v_order.reference,
    'tracking_code', v_order.tracking_code,
    'status', p_status, 'rotulo', v_rotulo,
    'changed', true, 'pelo_cliente', v_sou_cliente);
END;
$$;

GRANT EXECUTE ON FUNCTION public.update_order_status(
  uuid, public.order_status, text, text, text, text) TO authenticated;

-- --------------------------- 4. CONFIRMAÇÃO DE RECEBIMENTO (OPCIONAL)
-- Só o destinatário, só depois de CONCLUÍDO. Não muda o estado nem bloqueia
-- a conclusão: é um comprovativo com data, autor e registo no histórico.
CREATE OR REPLACE FUNCTION public.confirmar_recebimento_encomenda(p_order_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_order public.orders;
  v_agora timestamptz := now();
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'É necessário iniciar sessão' USING ERRCODE = '28000';
  END IF;

  SELECT * INTO v_order FROM public.orders WHERE id = p_order_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Encomenda inexistente' USING ERRCODE = '22023';
  END IF;

  IF v_order.customer_id <> auth.uid() THEN
    RAISE EXCEPTION 'Só o destinatário pode confirmar o recebimento desta encomenda'
      USING ERRCODE = '42501';
  END IF;

  IF v_order.status::text <> 'completed' THEN
    RAISE EXCEPTION 'A confirmação de recebimento só fica disponível quando a encomenda estiver concluída'
      USING ERRCODE = '22023';
  END IF;

  IF v_order.receipt_confirmed_at IS NOT NULL THEN
    RETURN jsonb_build_object(
      'order_id', v_order.id, 'confirmado', true, 'ja_confirmado', true,
      'receipt_confirmed_at', v_order.receipt_confirmed_at);
  END IF;

  UPDATE public.orders o
     SET receipt_confirmed_at = v_agora,
         receipt_confirmed_by = auth.uid(),
         updated_at = now()
   WHERE o.id = v_order.id;

  INSERT INTO public.order_status_history
    (order_id, status, previous_status, changed_by, notes, detalhe, publico)
  VALUES
    (v_order.id, v_order.status, v_order.status, auth.uid(),
     'O destinatário confirmou o recebimento do pedido.',
     jsonb_build_object('tipo', 'recebimento', 'pelo_cliente', true), true);

  INSERT INTO public.audit_logs (user_id, action, entity, entity_id, new_data)
  VALUES (auth.uid(), 'encomenda.recebimento_confirmado', 'orders', v_order.id,
          jsonb_build_object('confirmado_em', v_agora));

  PERFORM public.notificar_encomenda(
    v_order.id, 'Recebimento confirmado',
    format('O destinatário confirmou o recebimento da encomenda %s. Obrigado!',
           COALESCE(v_order.tracking_code, v_order.reference)));

  RETURN jsonb_build_object(
    'order_id', v_order.id, 'confirmado', true, 'ja_confirmado', false,
    'receipt_confirmed_at', v_agora);
END;
$$;

GRANT EXECUTE ON FUNCTION public.confirmar_recebimento_encomenda(uuid) TO authenticated;


-- ###########################################################################
-- ##  TODOS OS ESTADOS FUNCIONAIS DO PEDIDO (AVANÇO PERMITIDO)
-- ###########################################################################

-- =============================================================================
--  0053 — TODOS OS ESTADOS FUNCIONAIS DO PEDIDO (AVANÇO PERMITIDO)
-- =============================================================================
--  PORQUÊ
--  A 0052 fechou o fluxo único, mas `update_order_status()` só aceitava o
--  passo imediato. Numa encomenda PENDENTE o gestor só via «Confirmado» e
--  «Cancelado», e não conseguia pôr a encomenda em preparação, pronta, em
--  entrega, entregue ou concluída sem clicar passo a passo.
--
--  AGORA
--  O gestor escolhe QUALQUER estado à frente no fluxo da modalidade — pode
--  saltar passos (ex.: pendente → em preparação) — e a base grava o estado,
--  o histórico, a saída de stock (uma só vez, ao cruzar «Entregue») e as
--  datas. Continua proibido:
--    * voltar atrás (regressão de estado);
--    * usar estados da outra modalidade (pronto para retirada numa entrega,
--      em entrega numa retirada);
--    * usar os estados antigos descontinuados (picked_up/shipped/…);
--    * sair para entrega sem taxa confirmada ou com pagamento/total em falta;
--    * cancelar depois de expedido; alterar encomenda concluída/cancelada.
--
--  CONFIRMAÇÃO DE RECEBIMENTO
--  O cliente (ou revendedor) pode marcar «Confirmo que recebi» a partir de
--  ENTREGUE (e também em CONCLUÍDO). É opcional, não muda o estado e fica
--  com data/hora, autor, histórico e auditoria.
--
--  ENUMERAÇÃO
--  `public.order_status` já contém os oito estados funcionais:
--    pending, confirmed, preparing, ready_pickup, in_delivery, delivered,
--    completed, cancelled
--  (os quatro estados de transporte antigos continuam no tipo por causa das
--  linhas históricas, mas são recusados como destino).
--
--  NADA SE APAGA. Idempotente: pode voltar a correr.
-- =============================================================================

-- ------------------------------------------------ 1. COLUNAS (se faltarem)
ALTER TABLE public.orders
  ADD COLUMN IF NOT EXISTS receipt_confirmed_at timestamptz,
  ADD COLUMN IF NOT EXISTS receipt_confirmed_by uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS completed_at timestamptz;

-- ------------------------------------------ 2. NORMALIZAR ESTADOS ANTIGOS
-- (na base onde a 0052 já correu não encontra nada; numa base atrasada põe
-- as linhas antigas no vocabulário do fluxo único, com registo no histórico)
ALTER TABLE public.orders DISABLE TRIGGER trg_politica_pagamento_orders;

INSERT INTO public.order_status_history
  (order_id, status, previous_status, changed_by, notes, detalhe, publico)
SELECT o.id,
       CASE
         WHEN o.status::text IN ('picked_up', 'shipped', 'in_transit', 'arrived') THEN
           CASE WHEN o.delivery_method = 'pickup'
                THEN 'ready_pickup'::public.order_status
                ELSE 'in_delivery'::public.order_status END
         WHEN o.status = 'ready_pickup' AND o.delivery_method = 'delivery'
           THEN 'in_delivery'::public.order_status
         WHEN o.status = 'in_delivery' AND o.delivery_method = 'pickup'
           THEN 'ready_pickup'::public.order_status
       END,
       o.status,
       NULL,
       'Estado normalizado para o fluxo único de pedidos (0053).',
       jsonb_build_object('normalizacao', true, 'estado_anterior', o.status::text),
       true
  FROM public.orders o
 WHERE o.status::text IN ('picked_up', 'shipped', 'in_transit', 'arrived')
    OR (o.status = 'ready_pickup' AND o.delivery_method = 'delivery')
    OR (o.status = 'in_delivery' AND o.delivery_method = 'pickup');

UPDATE public.orders o
   SET status = CASE
         WHEN o.status::text IN ('picked_up', 'shipped', 'in_transit', 'arrived') THEN
           CASE WHEN o.delivery_method = 'pickup'
                THEN 'ready_pickup'::public.order_status
                ELSE 'in_delivery'::public.order_status END
         WHEN o.status = 'ready_pickup' AND o.delivery_method = 'delivery'
           THEN 'in_delivery'::public.order_status
         WHEN o.status = 'in_delivery' AND o.delivery_method = 'pickup'
           THEN 'ready_pickup'::public.order_status
       END,
       updated_at = now()
 WHERE o.status::text IN ('picked_up', 'shipped', 'in_transit', 'arrived')
    OR (o.status = 'ready_pickup' AND o.delivery_method = 'delivery')
    OR (o.status = 'in_delivery' AND o.delivery_method = 'pickup');

UPDATE public.orders o
   SET completed_at = COALESCE(o.delivered_at, o.updated_at, now())
 WHERE o.status = 'completed' AND o.completed_at IS NULL;

ALTER TABLE public.orders ENABLE TRIGGER trg_politica_pagamento_orders;

-- ------------------------------- 2b. UMA SÓ LINHA DE HISTÓRICO POR MUDANÇA
-- O gatilho antigo `trg_on_order_status_change` (0003) duplicava cada linha
-- do histórico e enviava uma segunda notificação com o estado técnico em
-- inglês (`in_delivery`, …). O histórico e as notificações passam a ser
-- escritos exclusivamente por `update_order_status` (0053) e
-- `confirmar_recebimento_encomenda` (0052/0053).
DROP TRIGGER IF EXISTS trg_on_order_status_change ON public.orders;

-- ------------------------------------------ 3. MÁQUINA DE ESTADOS (0053)
CREATE OR REPLACE FUNCTION public.update_order_status(
  p_order_id          uuid,
  p_status            public.order_status,
  p_notes             text DEFAULT NULL,
  p_carrier           text DEFAULT NULL,
  p_shipping_reference text DEFAULT NULL,
  p_internal_notes    text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_order            public.orders;
  v_item             record;
  v_alvo             record;
  v_sou_cliente      boolean;
  v_from             text;
  v_to               text;
  v_fluxo            text[];
  v_rank_from        integer;
  v_rank_to          integer;
  v_rank_entrega     integer;
  v_atravessa_entrega boolean;
  v_salto            boolean;
  v_nota             text;
  v_detalhe          jsonb;
  v_rotulo           text;
  v_titulo           text;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'É necessário iniciar sessão' USING ERRCODE = '28000';
  END IF;

  SELECT * INTO v_order FROM public.orders WHERE id = p_order_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Encomenda inexistente' USING ERRCODE = '22023';
  END IF;

  v_from := v_order.status::text;
  v_to   := p_status::text;

  v_sou_cliente := COALESCE(v_order.customer_id = auth.uid(), false)
                   AND NOT public.is_manager()
                   AND NOT public.is_store_seller()
                   AND NOT COALESCE(v_order.seller_id = auth.uid(), false);

  -- ------------------------------------------------------- autorização
  IF v_sou_cliente THEN
    -- O cliente acompanha e pode cancelar cedo; não conduz a logística.
    -- A confirmação de recebimento é à parte (`confirmar_recebimento_encomenda`).
    IF v_to <> 'cancelled' THEN
      RAISE EXCEPTION
        'O estado da encomenda é controlado pela gestão INUKA. Use «Confirmo que recebi» quando a encomenda estiver entregue.'
        USING ERRCODE = '42501';
    END IF;
    IF v_from NOT IN ('pending', 'confirmed', 'preparing', 'ready_pickup') THEN
      RAISE EXCEPTION 'Esta encomenda já não pode ser cancelada pelo cliente'
        USING ERRCODE = '42501';
    END IF;
    -- Campos internos nunca são escritos pelo cliente, mesmo que os envie.
    p_carrier := NULL;
    p_shipping_reference := NULL;
    p_internal_notes := NULL;
  ELSE
    IF NOT (
      public.is_manager()
      OR (public.is_store_seller() AND v_order.loja_id = public.minha_loja())
      OR v_order.seller_id = auth.uid()
    ) THEN
      RAISE EXCEPTION 'Sem permissão para alterar esta encomenda' USING ERRCODE = '42501';
    END IF;
    IF v_order.provincia_id IS NOT NULL AND NOT public.can_see_province(v_order.provincia_id) THEN
      RAISE EXCEPTION 'Encomenda de outra província' USING ERRCODE = '42501';
    END IF;
  END IF;

  IF v_from IN ('completed', 'cancelled') THEN
    IF v_from = v_to THEN
      RETURN jsonb_build_object('order_id', v_order.id, 'status', v_order.status, 'changed', false);
    END IF;
    RAISE EXCEPTION 'Encomenda já fechada não pode ser alterada' USING ERRCODE = '22023';
  END IF;
  IF v_from = v_to THEN
    RETURN jsonb_build_object('order_id', v_order.id, 'status', v_order.status, 'changed', false);
  END IF;

  -- Estados que deixaram de existir no fluxo único.
  IF v_to IN ('picked_up', 'shipped', 'in_transit', 'arrived') THEN
    RAISE EXCEPTION 'O estado «%» foi descontinuado. Use «Em entrega» ou «Entregue».', v_to
      USING ERRCODE = '22023';
  END IF;

  -- ------------------------------------------------------- dois fluxos
  IF v_order.delivery_method = 'pickup' THEN
    IF v_to = 'in_delivery' THEN
      RAISE EXCEPTION 'A retirada na loja não usa o estado «Em entrega».' USING ERRCODE = '22023';
    END IF;
    v_fluxo := ARRAY[
      'pending', 'confirmed', 'preparing', 'ready_pickup', 'delivered', 'completed'
    ];
  ELSE
    IF v_to = 'ready_pickup' THEN
      RAISE EXCEPTION 'A entrega ao cliente não usa o estado «Pronto para retirada».'
        USING ERRCODE = '22023';
    END IF;
    v_fluxo := ARRAY[
      'pending', 'confirmed', 'preparing', 'in_delivery', 'delivered', 'completed'
    ];
  END IF;

  v_rank_entrega := array_position(v_fluxo, 'delivered');
  v_atravessa_entrega := false;
  v_salto := false;

  IF v_to = 'cancelled' THEN
    -- Cancelar só antes de sair para entrega/levantamento.
    IF v_from NOT IN ('pending', 'confirmed', 'preparing', 'ready_pickup') THEN
      RAISE EXCEPTION 'A encomenda já saiu e não pode ser cancelada' USING ERRCODE = '22023';
    END IF;
  ELSE
    v_rank_from := array_position(v_fluxo, v_from);
    v_rank_to   := array_position(v_fluxo, v_to);

    IF v_rank_from IS NULL OR v_rank_to IS NULL OR v_rank_to <= v_rank_from THEN
      RAISE EXCEPTION 'Transição de estado inválida: % → %', v_from, v_to
        USING ERRCODE = '22023';
    END IF;

    -- Nunca se sai para entrega sem saber quanto custa o transporte.
    IF v_order.delivery_method = 'delivery'
       AND v_order.delivery_fee_pendente
       AND v_to IN ('in_delivery', 'delivered', 'completed') THEN
      RAISE EXCEPTION 'Defina e confirme a taxa de entrega antes de expedir a encomenda'
        USING ERRCODE = '22023';
    END IF;

    v_atravessa_entrega := v_rank_to >= v_rank_entrega AND v_rank_from < v_rank_entrega;
    v_salto := v_rank_to > v_rank_from + 1;
  END IF;

  -- ------------------------------------------------------- stock
  -- A saída de stock acontece uma só vez: ao cruzar «Entregue» (quer o
  -- destino seja Entregue, quer seja um salto directo a Concluído).
  IF v_atravessa_entrega THEN
    FOR v_item IN
      SELECT oi.product_id, oi.quantity FROM public.order_items oi WHERE oi.order_id = v_order.id
    LOOP
      FOR v_alvo IN
        SELECT DISTINCT prov FROM unnest(ARRAY[v_order.provincia_id, NULL::uuid]) AS prov
      LOOP
        UPDATE public.inventory i
           SET quantity = GREATEST(i.quantity - v_item.quantity, 0),
               reserved_quantity = GREATEST(i.reserved_quantity - v_item.quantity, 0),
               updated_at = now()
         WHERE i.product_id = v_item.product_id
           AND i.provincia_id IS NOT DISTINCT FROM v_alvo.prov;
        IF FOUND THEN
          INSERT INTO public.inventory_movements (
            product_id, provincia_id, type, quantity, previous_quantity,
            new_quantity, reference, notes, created_by
          )
          SELECT v_item.product_id, i.provincia_id, 'out', v_item.quantity,
                 i.quantity + v_item.quantity, i.quantity, v_order.reference,
                 'Encomenda entregue', auth.uid()
            FROM public.inventory i
           WHERE i.product_id = v_item.product_id
             AND i.provincia_id IS NOT DISTINCT FROM v_alvo.prov;
          EXIT;
        END IF;
      END LOOP;
    END LOOP;
  ELSIF v_to = 'cancelled' THEN
    FOR v_item IN
      SELECT oi.product_id, oi.quantity FROM public.order_items oi WHERE oi.order_id = v_order.id
    LOOP
      FOR v_alvo IN
        SELECT DISTINCT prov FROM unnest(ARRAY[v_order.provincia_id, NULL::uuid]) AS prov
      LOOP
        UPDATE public.inventory i
           SET reserved_quantity = GREATEST(i.reserved_quantity - v_item.quantity, 0),
               updated_at = now()
         WHERE i.product_id = v_item.product_id
           AND i.provincia_id IS NOT DISTINCT FROM v_alvo.prov;
        IF FOUND THEN EXIT; END IF;
      END LOOP;
    END LOOP;
  END IF;

  -- ------------------------------------------------------- gravação
  UPDATE public.orders o
     SET status = p_status,
         notes = COALESCE(p_notes, o.notes),
         shipping_carrier = COALESCE(NULLIF(btrim(p_carrier), ''), o.shipping_carrier),
         shipping_reference = COALESCE(NULLIF(btrim(p_shipping_reference), ''), o.shipping_reference),
         internal_notes = CASE WHEN v_sou_cliente THEN o.internal_notes
                               ELSE COALESCE(NULLIF(btrim(p_internal_notes), ''), o.internal_notes) END,
         payment_status = CASE WHEN v_atravessa_entrega
                               THEN 'paid'::public.payment_status ELSE o.payment_status END,
         delivered_at = CASE WHEN v_atravessa_entrega
                             THEN COALESCE(o.delivered_at, now()) ELSE o.delivered_at END,
         delivered_by = CASE WHEN v_atravessa_entrega
                             THEN COALESCE(o.delivered_by, auth.uid()) ELSE o.delivered_by END,
         completed_at = CASE WHEN v_to = 'completed' THEN now() ELSE o.completed_at END,
         updated_at = now()
   WHERE o.id = v_order.id;

  v_rotulo := CASE v_to
    WHEN 'confirmed'    THEN 'Confirmado'
    WHEN 'preparing'    THEN 'Em preparação'
    WHEN 'ready_pickup' THEN 'Pronto para retirada'
    WHEN 'in_delivery'  THEN 'Em entrega'
    WHEN 'delivered'    THEN 'Entregue'
    WHEN 'completed'    THEN 'Concluído'
    WHEN 'cancelled'    THEN 'Cancelado'
    ELSE initcap(replace(v_to, '_', ' '))
  END;

  v_nota := NULLIF(btrim(p_notes), '');
  v_detalhe := jsonb_build_object(
    'modalidade', v_order.delivery_method,
    'tracking_code', v_order.tracking_code,
    'pelo_cliente', v_sou_cliente,
    'salto', v_salto
  );
  IF NOT v_sou_cliente AND COALESCE(btrim(p_carrier), '') <> '' THEN
    v_detalhe := v_detalhe || jsonb_build_object('transportadora', btrim(p_carrier));
  END IF;
  IF NOT v_sou_cliente AND COALESCE(btrim(p_shipping_reference), '') <> '' THEN
    v_detalhe := v_detalhe || jsonb_build_object('referencia_embarque', btrim(p_shipping_reference));
  END IF;

  INSERT INTO public.order_status_history
    (order_id, status, previous_status, changed_by, notes, detalhe, publico)
  VALUES
    (v_order.id, p_status, v_order.status, auth.uid(), v_nota, v_detalhe, true);

  IF NOT v_sou_cliente AND COALESCE(btrim(p_internal_notes), '') <> '' THEN
    INSERT INTO public.order_status_history
      (order_id, status, previous_status, changed_by, notes, detalhe, publico)
    VALUES
      (v_order.id, p_status, v_order.status, auth.uid(), btrim(p_internal_notes),
       jsonb_build_object('interno', true), false);
  END IF;

  IF NOT v_sou_cliente THEN
    PERFORM public.auditar_encomenda(
      v_order.id, 'encomenda.estado',
      jsonb_build_object('status', v_from, 'transportadora', v_order.shipping_carrier,
                         'embarque', v_order.shipping_reference),
      jsonb_build_object('status', v_to, 'transportadora', p_carrier,
                         'embarque', p_shipping_reference, 'nota_interna', p_internal_notes,
                         'salto', v_salto));
  END IF;

  v_titulo := CASE v_to
    WHEN 'confirmed'    THEN 'Encomenda confirmada'
    WHEN 'preparing'    THEN 'Encomenda em preparação'
    WHEN 'ready_pickup' THEN 'Pronto para retirada'
    WHEN 'in_delivery'  THEN 'Encomenda em entrega'
    WHEN 'delivered'    THEN 'Encomenda entregue'
    WHEN 'completed'    THEN 'Encomenda concluída'
    WHEN 'cancelled'    THEN 'Encomenda cancelada'
    ELSE 'Encomenda actualizada'
  END;

  PERFORM public.notificar_encomenda(
    v_order.id,
    v_titulo,
    format('A encomenda %s está agora em «%s».',
           COALESCE(v_order.tracking_code, v_order.reference), v_rotulo));

  RETURN jsonb_build_object(
    'order_id', v_order.id, 'reference', v_order.reference,
    'tracking_code', v_order.tracking_code,
    'status', p_status, 'rotulo', v_rotulo,
    'changed', true, 'pelo_cliente', v_sou_cliente,
    'salto', v_salto);
END;
$$;

GRANT EXECUTE ON FUNCTION public.update_order_status(
  uuid, public.order_status, text, text, text, text) TO authenticated;

-- --------------------------- 4. CONFIRMAÇÃO DE RECEBIMENTO (OPCIONAL)
-- A partir de ENTREGUE (e também em CONCLUÍDO). Só o destinatário, uma vez;
-- não muda o estado nem bloqueia a conclusão: é o comprovativo de recebimento.
CREATE OR REPLACE FUNCTION public.confirmar_recebimento_encomenda(p_order_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_order public.orders;
  v_agora timestamptz := now();
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'É necessário iniciar sessão' USING ERRCODE = '28000';
  END IF;

  SELECT * INTO v_order FROM public.orders WHERE id = p_order_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Encomenda inexistente' USING ERRCODE = '22023';
  END IF;

  IF v_order.customer_id <> auth.uid() THEN
    RAISE EXCEPTION 'Só o destinatário pode confirmar o recebimento desta encomenda'
      USING ERRCODE = '42501';
  END IF;

  IF v_order.status::text NOT IN ('delivered', 'completed') THEN
    RAISE EXCEPTION 'A confirmação de recebimento só fica disponível quando a encomenda estiver entregue'
      USING ERRCODE = '22023';
  END IF;

  IF v_order.receipt_confirmed_at IS NOT NULL THEN
    RETURN jsonb_build_object(
      'order_id', v_order.id, 'confirmado', true, 'ja_confirmado', true,
      'receipt_confirmed_at', v_order.receipt_confirmed_at);
  END IF;

  UPDATE public.orders o
     SET receipt_confirmed_at = v_agora,
         receipt_confirmed_by = auth.uid(),
         updated_at = now()
   WHERE o.id = v_order.id;

  INSERT INTO public.order_status_history
    (order_id, status, previous_status, changed_by, notes, detalhe, publico)
  VALUES
    (v_order.id, v_order.status, v_order.status, auth.uid(),
     'O destinatário confirmou o recebimento do pedido.',
     jsonb_build_object('tipo', 'recebimento', 'pelo_cliente', true), true);

  INSERT INTO public.audit_logs (user_id, action, entity, entity_id, new_data)
  VALUES (auth.uid(), 'encomenda.recebimento_confirmado', 'orders', v_order.id,
          jsonb_build_object('confirmado_em', v_agora));

  PERFORM public.notificar_encomenda(
    v_order.id, 'Recebimento confirmado',
    format('O destinatário confirmou o recebimento da encomenda %s. Obrigado!',
           COALESCE(v_order.tracking_code, v_order.reference)));

  RETURN jsonb_build_object(
    'order_id', v_order.id, 'confirmado', true, 'ja_confirmado', false,
    'receipt_confirmed_at', v_agora);
END;
$$;

GRANT EXECUTE ON FUNCTION public.confirmar_recebimento_encomenda(uuid) TO authenticated;


-- ###########################################################################
-- ##  RESPOSTA AO SOLICITANTE SEM MUDAR DE ESTADO E TEMPO REAL DO GROSSO
-- ###########################################################################

-- =============================================================================
--  0054 — RESPOSTA AO SOLICITANTE SEM MUDAR DE ESTADO
-- =============================================================================
--  PORQUÊ
--  Na Central de Pedidos a gestão escreve uma «Resposta ao solicitante» e
--  carrega em «Responder». Se o estado já tiver sido aplicado (o dropdown
--  aplica de imediato, 0053), `update_order_status` devolvia cedo por o
--  estado ser igual ao actual — e a resposta era perdida em silêncio.
--
--  AGORA
--  Chamar `update_order_status` com o MESMO estado e uma nota da gestão
--  grava a nota no histórico (`detalhe.tipo = 'resposta'`), notifica o
--  cliente («Resposta da gestão INUKA») e audita — sem alterar o estado.
--  Devolve `changed: false, nota_guardada: true`.
--  Cliente nunca escreve notas por esta via; o resto da máquina de estados
--  é exactamente a da 0053.
--
--  REALTIME
--  `revendedor_pedidos` passa a estar na publicação `supabase_realtime` para
--  a Central de Pedidos se actualizar sozinha nos pedidos de grosso.
--
--  Idempotente: pode voltar a correr. Nada se apaga.
-- =============================================================================

DROP TRIGGER IF EXISTS trg_on_order_status_change ON public.orders;

CREATE OR REPLACE FUNCTION public.update_order_status(
  p_order_id          uuid,
  p_status            public.order_status,
  p_notes             text DEFAULT NULL,
  p_carrier           text DEFAULT NULL,
  p_shipping_reference text DEFAULT NULL,
  p_internal_notes    text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_order            public.orders;
  v_item             record;
  v_alvo             record;
  v_sou_cliente      boolean;
  v_from             text;
  v_to               text;
  v_fluxo            text[];
  v_rank_from        integer;
  v_rank_to          integer;
  v_rank_entrega     integer;
  v_atravessa_entrega boolean;
  v_salto            boolean;
  v_nota             text;
  v_detalhe          jsonb;
  v_rotulo           text;
  v_titulo           text;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'É necessário iniciar sessão' USING ERRCODE = '28000';
  END IF;

  SELECT * INTO v_order FROM public.orders WHERE id = p_order_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Encomenda inexistente' USING ERRCODE = '22023';
  END IF;

  v_from := v_order.status::text;
  v_to   := p_status::text;

  v_sou_cliente := COALESCE(v_order.customer_id = auth.uid(), false)
                   AND NOT public.is_manager()
                   AND NOT public.is_store_seller()
                   AND NOT COALESCE(v_order.seller_id = auth.uid(), false);

  -- ------------------------------------------------------- autorização
  IF v_sou_cliente THEN
    -- O cliente acompanha e pode cancelar cedo; não conduz a logística.
    -- A confirmação de recebimento é à parte (`confirmar_recebimento_encomenda`).
    IF v_to <> 'cancelled' THEN
      RAISE EXCEPTION
        'O estado da encomenda é controlado pela gestão INUKA. Use «Confirmo que recebi» quando a encomenda estiver entregue.'
        USING ERRCODE = '42501';
    END IF;
    IF v_from NOT IN ('pending', 'confirmed', 'preparing', 'ready_pickup') THEN
      RAISE EXCEPTION 'Esta encomenda já não pode ser cancelada pelo cliente'
        USING ERRCODE = '42501';
    END IF;
    -- Campos internos nunca são escritos pelo cliente, mesmo que os envie.
    p_carrier := NULL;
    p_shipping_reference := NULL;
    p_internal_notes := NULL;
  ELSE
    IF NOT (
      public.is_manager()
      OR (public.is_store_seller() AND v_order.loja_id = public.minha_loja())
      OR v_order.seller_id = auth.uid()
    ) THEN
      RAISE EXCEPTION 'Sem permissão para alterar esta encomenda' USING ERRCODE = '42501';
    END IF;
    IF v_order.provincia_id IS NOT NULL AND NOT public.can_see_province(v_order.provincia_id) THEN
      RAISE EXCEPTION 'Encomenda de outra província' USING ERRCODE = '42501';
    END IF;
  END IF;

  -- Mesmo estado: não é transição. Serve para a gestão enviar uma resposta
  -- ao solicitante (nota no histórico + notificação ao cliente) sem mexer no
  -- estado logístico. O cliente nunca escreve notas por aqui.
  IF v_from = v_to THEN
    v_nota := NULLIF(btrim(p_notes), '');
    IF NOT v_sou_cliente AND v_nota IS NOT NULL THEN
      INSERT INTO public.order_status_history
        (order_id, status, previous_status, changed_by, notes, detalhe, publico)
      VALUES
        (v_order.id, v_order.status, v_order.status, auth.uid(), v_nota,
         jsonb_build_object('tipo', 'resposta', 'modalidade', v_order.delivery_method), true);

      PERFORM public.auditar_encomenda(
        v_order.id, 'encomenda.resposta',
        jsonb_build_object('status', v_from),
        jsonb_build_object('resposta', v_nota));

      PERFORM public.notificar_encomenda(
        v_order.id, 'Resposta da gestão INUKA', v_nota);

      RETURN jsonb_build_object(
        'order_id', v_order.id, 'status', v_order.status,
        'changed', false, 'nota_guardada', true);
    END IF;
    RETURN jsonb_build_object('order_id', v_order.id, 'status', v_order.status, 'changed', false);
  END IF;

  IF v_from IN ('completed', 'cancelled') THEN
    RAISE EXCEPTION 'Encomenda já fechada não pode ser alterada' USING ERRCODE = '22023';
  END IF;

  -- Estados que deixaram de existir no fluxo único.
  IF v_to IN ('picked_up', 'shipped', 'in_transit', 'arrived') THEN
    RAISE EXCEPTION 'O estado «%» foi descontinuado. Use «Em entrega» ou «Entregue».', v_to
      USING ERRCODE = '22023';
  END IF;

  -- ------------------------------------------------------- dois fluxos
  IF v_order.delivery_method = 'pickup' THEN
    IF v_to = 'in_delivery' THEN
      RAISE EXCEPTION 'A retirada na loja não usa o estado «Em entrega».' USING ERRCODE = '22023';
    END IF;
    v_fluxo := ARRAY[
      'pending', 'confirmed', 'preparing', 'ready_pickup', 'delivered', 'completed'
    ];
  ELSE
    IF v_to = 'ready_pickup' THEN
      RAISE EXCEPTION 'A entrega ao cliente não usa o estado «Pronto para retirada».'
        USING ERRCODE = '22023';
    END IF;
    v_fluxo := ARRAY[
      'pending', 'confirmed', 'preparing', 'in_delivery', 'delivered', 'completed'
    ];
  END IF;

  v_rank_entrega := array_position(v_fluxo, 'delivered');
  v_atravessa_entrega := false;
  v_salto := false;

  IF v_to = 'cancelled' THEN
    -- Cancelar só antes de sair para entrega/levantamento.
    IF v_from NOT IN ('pending', 'confirmed', 'preparing', 'ready_pickup') THEN
      RAISE EXCEPTION 'A encomenda já saiu e não pode ser cancelada' USING ERRCODE = '22023';
    END IF;
  ELSE
    v_rank_from := array_position(v_fluxo, v_from);
    v_rank_to   := array_position(v_fluxo, v_to);

    IF v_rank_from IS NULL OR v_rank_to IS NULL OR v_rank_to <= v_rank_from THEN
      RAISE EXCEPTION 'Transição de estado inválida: % → %', v_from, v_to
        USING ERRCODE = '22023';
    END IF;

    -- Nunca se sai para entrega sem saber quanto custa o transporte.
    IF v_order.delivery_method = 'delivery'
       AND v_order.delivery_fee_pendente
       AND v_to IN ('in_delivery', 'delivered', 'completed') THEN
      RAISE EXCEPTION 'Defina e confirme a taxa de entrega antes de expedir a encomenda'
        USING ERRCODE = '22023';
    END IF;

    v_atravessa_entrega := v_rank_to >= v_rank_entrega AND v_rank_from < v_rank_entrega;
    v_salto := v_rank_to > v_rank_from + 1;
  END IF;

  -- ------------------------------------------------------- stock
  -- A saída de stock acontece uma só vez: ao cruzar «Entregue» (quer o
  -- destino seja Entregue, quer seja um salto directo a Concluído).
  IF v_atravessa_entrega THEN
    FOR v_item IN
      SELECT oi.product_id, oi.quantity FROM public.order_items oi WHERE oi.order_id = v_order.id
    LOOP
      FOR v_alvo IN
        SELECT DISTINCT prov FROM unnest(ARRAY[v_order.provincia_id, NULL::uuid]) AS prov
      LOOP
        UPDATE public.inventory i
           SET quantity = GREATEST(i.quantity - v_item.quantity, 0),
               reserved_quantity = GREATEST(i.reserved_quantity - v_item.quantity, 0),
               updated_at = now()
         WHERE i.product_id = v_item.product_id
           AND i.provincia_id IS NOT DISTINCT FROM v_alvo.prov;
        IF FOUND THEN
          INSERT INTO public.inventory_movements (
            product_id, provincia_id, type, quantity, previous_quantity,
            new_quantity, reference, notes, created_by
          )
          SELECT v_item.product_id, i.provincia_id, 'out', v_item.quantity,
                 i.quantity + v_item.quantity, i.quantity, v_order.reference,
                 'Encomenda entregue', auth.uid()
            FROM public.inventory i
           WHERE i.product_id = v_item.product_id
             AND i.provincia_id IS NOT DISTINCT FROM v_alvo.prov;
          EXIT;
        END IF;
      END LOOP;
    END LOOP;
  ELSIF v_to = 'cancelled' THEN
    FOR v_item IN
      SELECT oi.product_id, oi.quantity FROM public.order_items oi WHERE oi.order_id = v_order.id
    LOOP
      FOR v_alvo IN
        SELECT DISTINCT prov FROM unnest(ARRAY[v_order.provincia_id, NULL::uuid]) AS prov
      LOOP
        UPDATE public.inventory i
           SET reserved_quantity = GREATEST(i.reserved_quantity - v_item.quantity, 0),
               updated_at = now()
         WHERE i.product_id = v_item.product_id
           AND i.provincia_id IS NOT DISTINCT FROM v_alvo.prov;
        IF FOUND THEN EXIT; END IF;
      END LOOP;
    END LOOP;
  END IF;

  -- ------------------------------------------------------- gravação
  UPDATE public.orders o
     SET status = p_status,
         notes = COALESCE(p_notes, o.notes),
         shipping_carrier = COALESCE(NULLIF(btrim(p_carrier), ''), o.shipping_carrier),
         shipping_reference = COALESCE(NULLIF(btrim(p_shipping_reference), ''), o.shipping_reference),
         internal_notes = CASE WHEN v_sou_cliente THEN o.internal_notes
                               ELSE COALESCE(NULLIF(btrim(p_internal_notes), ''), o.internal_notes) END,
         payment_status = CASE WHEN v_atravessa_entrega
                               THEN 'paid'::public.payment_status ELSE o.payment_status END,
         delivered_at = CASE WHEN v_atravessa_entrega
                             THEN COALESCE(o.delivered_at, now()) ELSE o.delivered_at END,
         delivered_by = CASE WHEN v_atravessa_entrega
                             THEN COALESCE(o.delivered_by, auth.uid()) ELSE o.delivered_by END,
         completed_at = CASE WHEN v_to = 'completed' THEN now() ELSE o.completed_at END,
         updated_at = now()
   WHERE o.id = v_order.id;

  v_rotulo := CASE v_to
    WHEN 'confirmed'    THEN 'Confirmado'
    WHEN 'preparing'    THEN 'Em preparação'
    WHEN 'ready_pickup' THEN 'Pronto para retirada'
    WHEN 'in_delivery'  THEN 'Em entrega'
    WHEN 'delivered'    THEN 'Entregue'
    WHEN 'completed'    THEN 'Concluído'
    WHEN 'cancelled'    THEN 'Cancelado'
    ELSE initcap(replace(v_to, '_', ' '))
  END;

  v_nota := NULLIF(btrim(p_notes), '');
  v_detalhe := jsonb_build_object(
    'modalidade', v_order.delivery_method,
    'tracking_code', v_order.tracking_code,
    'pelo_cliente', v_sou_cliente,
    'salto', v_salto
  );
  IF NOT v_sou_cliente AND COALESCE(btrim(p_carrier), '') <> '' THEN
    v_detalhe := v_detalhe || jsonb_build_object('transportadora', btrim(p_carrier));
  END IF;
  IF NOT v_sou_cliente AND COALESCE(btrim(p_shipping_reference), '') <> '' THEN
    v_detalhe := v_detalhe || jsonb_build_object('referencia_embarque', btrim(p_shipping_reference));
  END IF;

  INSERT INTO public.order_status_history
    (order_id, status, previous_status, changed_by, notes, detalhe, publico)
  VALUES
    (v_order.id, p_status, v_order.status, auth.uid(), v_nota, v_detalhe, true);

  IF NOT v_sou_cliente AND COALESCE(btrim(p_internal_notes), '') <> '' THEN
    INSERT INTO public.order_status_history
      (order_id, status, previous_status, changed_by, notes, detalhe, publico)
    VALUES
      (v_order.id, p_status, v_order.status, auth.uid(), btrim(p_internal_notes),
       jsonb_build_object('interno', true), false);
  END IF;

  IF NOT v_sou_cliente THEN
    PERFORM public.auditar_encomenda(
      v_order.id, 'encomenda.estado',
      jsonb_build_object('status', v_from, 'transportadora', v_order.shipping_carrier,
                         'embarque', v_order.shipping_reference),
      jsonb_build_object('status', v_to, 'transportadora', p_carrier,
                         'embarque', p_shipping_reference, 'nota_interna', p_internal_notes,
                         'salto', v_salto));
  END IF;

  v_titulo := CASE v_to
    WHEN 'confirmed'    THEN 'Encomenda confirmada'
    WHEN 'preparing'    THEN 'Encomenda em preparação'
    WHEN 'ready_pickup' THEN 'Pronto para retirada'
    WHEN 'in_delivery'  THEN 'Encomenda em entrega'
    WHEN 'delivered'    THEN 'Encomenda entregue'
    WHEN 'completed'    THEN 'Encomenda concluída'
    WHEN 'cancelled'    THEN 'Encomenda cancelada'
    ELSE 'Encomenda actualizada'
  END;

  PERFORM public.notificar_encomenda(
    v_order.id,
    v_titulo,
    format('A encomenda %s está agora em «%s».',
           COALESCE(v_order.tracking_code, v_order.reference), v_rotulo));

  RETURN jsonb_build_object(
    'order_id', v_order.id, 'reference', v_order.reference,
    'tracking_code', v_order.tracking_code,
    'status', p_status, 'rotulo', v_rotulo,
    'changed', true, 'pelo_cliente', v_sou_cliente,
    'salto', v_salto);
END;
$$;

GRANT EXECUTE ON FUNCTION public.update_order_status(
  uuid, public.order_status, text, text, text, text) TO authenticated;

-- ------------------------------------------- 2. TEMPO REAL DOS PEDIDOS DE GROSSO
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_publication WHERE pubname = 'supabase_realtime')
     AND NOT EXISTS (
       SELECT 1 FROM pg_publication_tables
        WHERE pubname = 'supabase_realtime'
          AND schemaname = 'public'
          AND tablename = 'revendedor_pedidos'
     ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.revendedor_pedidos;
  END IF;
EXCEPTION WHEN OTHERS THEN
  -- Sem permissão ou sem publicação: o tempo real fica só nas encomendas.
  NULL;
END;
$$;
