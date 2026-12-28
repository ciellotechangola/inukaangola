-- =============================================================================
--  INUKA ANGOLA — BASE DE DADOS · PARTE 05 DE 06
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
--     KITS DE REVENDA INUKA BUSINESS PARTNERS 2027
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


-- ###########################################################################
-- ##  MÉTODOS DE PAGAMENTO DINÂMICOS E TAXA DE ENTREGA DESCRITIVA
-- ###########################################################################

-- =============================================================================
--  0055 — MÉTODOS DE PAGAMENTO DINÂMICOS E TAXA DE ENTREGA DESCRITIVA
-- =============================================================================
--  O QUE MUDA
--   1. Tabela `metodos_pagamento`: BAI, ATLÂNTICO, STANDER BANK,
--      BCI EMBAIXADOR, BCI EMPRESA e EXPRESS deixam de estar no código.
--      O Gestor Máximo cria/edita/desactiva/elimina cada método (nome, banco,
--      titular, IBAN/credencial, imagem, instruções, ordem, activo).
--   2. `dados_pagamento_inuka()` continua a devolver os campos antigos
--      (express/iban/titular) e passa a devolver `metodos` (lista activa) e
--      a mensagem institucional.
--   3. Credenciais iniciais semeadas a partir dos comprovativos fornecidos.
--      BCI EMPRESA fica inactivo e sem IBAN: o comprovativo disponível é de
--      uma conta BCI genérica (EMBAIXADOR). Não se inventam dados.
--   4. Taxa de entrega: `definir_taxa_encomenda` aceita descrição do que é
--      cobrado (entrega ao domicílio, transporte interprovincial, etc.) e
--      passa a ser sempre definida manualmente pelo gestor — nenhuma
--      encomenda de entrega nasce com taxa automática.
--   5. Comprovativo: só é aceite depois de a taxa estar validada e de o
--      cliente confirmar o total; guarda o método escolhido.
--
--  Idempotente. Nada se apaga.
-- =============================================================================

-- ------------------------------------------- 1. MÉTODOS DE PAGAMENTO
CREATE TABLE IF NOT EXISTS public.metodos_pagamento (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  nome        text NOT NULL,
  tipo        text NOT NULL DEFAULT 'banco' CHECK (tipo IN ('banco', 'express')),
  banco       text,
  titular     text,
  iban        text,
  credencial  text,
  imagem_url  text,
  instrucoes  text,
  ordem       int  NOT NULL DEFAULT 0,
  is_active   boolean NOT NULL DEFAULT true,
  created_by  uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at  timestamptz NOT NULL DEFAULT now(),
  updated_by  uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  updated_at  timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT metodos_pagamento_nome_preenchido CHECK (btrim(nome) <> '')
);

CREATE UNIQUE INDEX IF NOT EXISTS metodos_pagamento_nome_unico
  ON public.metodos_pagamento (upper(nome));

DROP TRIGGER IF EXISTS trg_metodos_pagamento_updated ON public.metodos_pagamento;
CREATE TRIGGER trg_metodos_pagamento_updated
  BEFORE UPDATE ON public.metodos_pagamento
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

ALTER TABLE public.metodos_pagamento ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS metodos_pagamento_select ON public.metodos_pagamento;
CREATE POLICY metodos_pagamento_select ON public.metodos_pagamento
  FOR SELECT TO authenticated
  USING (is_active OR public.is_owner());

REVOKE ALL ON public.metodos_pagamento FROM PUBLIC;
GRANT SELECT ON public.metodos_pagamento TO authenticated;

COMMENT ON TABLE public.metodos_pagamento IS
  'Métodos de pagamento apresentados ao cliente (bancos e Express). Só o Gestor Máximo escreve, através das RPCs.';

-- Semente inicial: só numa tabela vazia. Nomes comerciais exactos pedidos.
INSERT INTO public.metodos_pagamento
  (nome, tipo, banco, titular, iban, credencial, instrucoes, ordem, is_active)
SELECT v.nome, v.tipo, v.banco, v.titular, v.iban, v.credencial, v.instrucoes, v.ordem, v.is_active
FROM (VALUES
  ('BAI', 'banco', 'Banco Angolano de Investimentos (BAI)',
   'Wilson Tomás BAI', 'AO06.0040.0000.9606.2839.1010.4', NULL,
   'Transfira o valor total para o IBAN indicado e carregue o comprovativo. A encomenda só é liberada após validação da equipa INUKA.',
   1, true),
  ('ATLÂNTICO', 'banco', 'Banco Millennium Atlântico',
   'Embaixador Wilson dos Santos Alvaro Tomás', 'AO06.0055.0000.2788.5146.1014.5', NULL,
   'Transfira o valor total para o IBAN indicado e carregue o comprovativo. A encomenda só é liberada após validação da equipa INUKA.',
   2, true),
  ('STANDER BANK', 'banco', 'Standard Bank Angola',
   'Wilson Dos Santos Alvaro Tomas', 'AO06.0006.0014.6010.0535.2526.81', NULL,
   'Transfira o valor total para o IBAN indicado e carregue o comprovativo. A encomenda só é liberada após validação da equipa INUKA.',
   3, true),
  ('BCI EMBAIXADOR', 'banco', 'Banco de Comércio e Indústria (BCI) — conta Embaixador',
   'WILSON DOS SANTOS ALVARO TOMAS', 'AO06.0005.0000.2431.4328.1011.5', NULL,
   'Transfira o valor total para o IBAN indicado e carregue o comprovativo. A encomenda só é liberada após validação da equipa INUKA.',
   4, true),
  ('BCI EMPRESA', 'banco', 'Banco de Comércio e Indústria (BCI) — conta Empresa',
   NULL, NULL, NULL,
   'IBAN da conta empresarial BCI por confirmar pela gestão. Método inactivo até o Gestor Máximo introduzir os dados.',
   5, false),
  ('EXPRESS', 'express', 'Express — Agente de pagamentos',
   'Embaixador Wilson dos Santos Alvaro Tomás', NULL, '927 991 441',
   'Pague por Express usando o número indicado e carregue o comprovativo. A encomenda só é liberada após validação da equipa INUKA.',
   6, true)
) AS v(nome, tipo, banco, titular, iban, credencial, instrucoes, ordem, is_active)
WHERE NOT EXISTS (SELECT 1 FROM public.metodos_pagamento);

-- ------------------------------------------- 2. LIGAÇÕES À ENCOMENDA
ALTER TABLE public.orders
  ADD COLUMN IF NOT EXISTS taxa_descricao text,
  ADD COLUMN IF NOT EXISTS payment_method_id uuid REFERENCES public.metodos_pagamento(id) ON DELETE SET NULL;

ALTER TABLE public.order_payment_proofs
  ADD COLUMN IF NOT EXISTS metodo_pagamento_id uuid REFERENCES public.metodos_pagamento(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS metodo_pagamento_nome text;

COMMENT ON COLUMN public.orders.taxa_descricao IS
  'Descrição do que a taxa de entrega cobra (definida manualmente pelo gestor).';
COMMENT ON COLUMN public.order_payment_proofs.metodo_pagamento_nome IS
  'Nome do método de pagamento escolhido pelo cliente no momento do comprovativo.';

-- ------------------------------------------- 3. LEITURA PÚBLICA (CLIENTE)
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
  v_metodos jsonb;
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

  SELECT COALESCE(
           jsonb_agg(
             jsonb_build_object(
               'id', m.id, 'nome', m.nome, 'tipo', m.tipo, 'banco', m.banco,
               'titular', m.titular, 'iban', m.iban, 'credencial', m.credencial,
               'imagem_url', m.imagem_url, 'instrucoes', m.instrucoes,
               'ordem', m.ordem
             ) ORDER BY m.ordem, m.nome
           ),
           '[]'::jsonb
         )
    INTO v_metodos
    FROM public.metodos_pagamento m
   WHERE m.is_active;

  RETURN jsonb_build_object(
    'express', COALESCE(v_express, '927 991 441'),
    'iban', COALESCE(v_iban, '0055.0000.2788.5146.1014.5'),
    'titular', COALESCE(v_titular, 'Embaixador Wilson dos Santos Alvaro Tomás'),
    'instrucoes',
      'Após efectuar a transferência, carregue o comprovativo e clique em JÁ EFECTUEI O PAGAMENTO. ' ||
      'A equipa INUKA verificará manualmente a operação. A encomenda só avançará para preparação após validação.',
    'metodos', v_metodos,
    'mensagem',
      'A INUKA Angola é uma empresa. Após a realização do pagamento e a validação pela nossa equipa, ' ||
      'a sua encomenda será oficialmente liberada para processamento e entrega. ' ||
      'Garantimos transparência e acompanhamento em todas as etapas. Em caso de qualquer ' ||
      'irregularidade devidamente confirmada, serão aplicados os procedimentos de resolução e ' ||
      'reembolso correspondentes.'
  );
END;
$$;

-- ------------------------------------------- 4. CRUD (GESTOR MÁXIMO)
CREATE OR REPLACE FUNCTION public.listar_metodos_pagamento(
  p_incluir_inactivos boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'É necessário iniciar sessão' USING ERRCODE = '28000';
  END IF;
  IF p_incluir_inactivos AND NOT public.is_owner() THEN
    RAISE EXCEPTION 'Só o Gestor Máximo vê métodos inactivos' USING ERRCODE = '42501';
  END IF;

  RETURN COALESCE(
    (SELECT jsonb_agg(
              jsonb_build_object(
                'id', m.id, 'nome', m.nome, 'tipo', m.tipo, 'banco', m.banco,
                'titular', m.titular, 'iban', m.iban, 'credencial', m.credencial,
                'imagem_url', m.imagem_url, 'instrucoes', m.instrucoes,
                'ordem', m.ordem, 'is_active', m.is_active,
                'created_at', m.created_at, 'updated_at', m.updated_at
              ) ORDER BY m.ordem, m.nome)
       FROM public.metodos_pagamento m
      WHERE m.is_active OR (p_incluir_inactivos AND public.is_owner())),
    '[]'::jsonb
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.guardar_metodo_pagamento(
  p_id           uuid DEFAULT NULL,
  p_nome         text DEFAULT NULL,
  p_tipo         text DEFAULT 'banco',
  p_banco        text DEFAULT NULL,
  p_titular      text DEFAULT NULL,
  p_iban         text DEFAULT NULL,
  p_credencial   text DEFAULT NULL,
  p_imagem_url   text DEFAULT NULL,
  p_instrucoes   text DEFAULT NULL,
  p_ordem        int  DEFAULT 0,
  p_is_active    boolean DEFAULT true
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_uid      uuid := auth.uid();
  v_nome     text := btrim(COALESCE(p_nome, ''));
  v_tipo     text := lower(btrim(COALESCE(p_tipo, 'banco')));
  v_iban     text := NULLIF(btrim(COALESCE(p_iban, '')), '');
  v_cred     text := NULLIF(btrim(COALESCE(p_credencial, '')), '');
  v_titular  text := NULLIF(btrim(COALESCE(p_titular, '')), '');
  v_id       uuid := p_id;
  v_antes    public.metodos_pagamento;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'É necessário iniciar sessão' USING ERRCODE = '28000';
  END IF;
  IF NOT public.is_owner() THEN
    RAISE EXCEPTION 'Só o Gestor Máximo administra os métodos de pagamento' USING ERRCODE = '42501';
  END IF;
  IF v_nome = '' THEN
    RAISE EXCEPTION 'Indique o nome do método de pagamento' USING ERRCODE = '22023';
  END IF;
  IF v_tipo NOT IN ('banco', 'express') THEN
    RAISE EXCEPTION 'Tipo inválido: use «banco» ou «express»' USING ERRCODE = '22023';
  END IF;
  IF p_is_active AND v_tipo = 'banco' AND v_iban IS NULL THEN
    RAISE EXCEPTION 'Um método bancário activo tem de ter IBAN' USING ERRCODE = '22023';
  END IF;
  IF p_is_active AND v_tipo = 'express' AND v_cred IS NULL THEN
    RAISE EXCEPTION 'Um método Express activo tem de ter o número/credencial' USING ERRCODE = '22023';
  END IF;
  IF p_is_active AND v_titular IS NULL THEN
    RAISE EXCEPTION 'Indique o nome do titular da conta' USING ERRCODE = '22023';
  END IF;
  IF EXISTS (
    SELECT 1 FROM public.metodos_pagamento m
     WHERE upper(m.nome) = upper(v_nome) AND (p_id IS NULL OR m.id <> p_id)
  ) THEN
    RAISE EXCEPTION 'Já existe um método com o nome %', v_nome USING ERRCODE = '23505';
  END IF;

  IF p_id IS NOT NULL THEN
    SELECT * INTO v_antes FROM public.metodos_pagamento WHERE id = p_id FOR UPDATE;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Método de pagamento inexistente' USING ERRCODE = 'P0002';
    END IF;
    UPDATE public.metodos_pagamento m
       SET nome = v_nome, tipo = v_tipo,
           banco = NULLIF(btrim(COALESCE(p_banco, '')), ''),
           titular = v_titular, iban = v_iban, credencial = v_cred,
           imagem_url = NULLIF(btrim(COALESCE(p_imagem_url, '')), ''),
           instrucoes = NULLIF(btrim(COALESCE(p_instrucoes, '')), ''),
           ordem = COALESCE(p_ordem, 0),
           is_active = COALESCE(p_is_active, true),
           updated_by = v_uid, updated_at = now()
     WHERE m.id = p_id;
  ELSE
    INSERT INTO public.metodos_pagamento
      (nome, tipo, banco, titular, iban, credencial, imagem_url, instrucoes,
       ordem, is_active, created_by, updated_by)
    VALUES
      (v_nome, v_tipo, NULLIF(btrim(COALESCE(p_banco, '')), ''), v_titular,
       v_iban, v_cred, NULLIF(btrim(COALESCE(p_imagem_url, '')), ''),
       NULLIF(btrim(COALESCE(p_instrucoes, '')), ''), COALESCE(p_ordem, 0),
       COALESCE(p_is_active, true), v_uid, v_uid)
    RETURNING id INTO v_id;
  END IF;

  INSERT INTO public.audit_logs (user_id, action, entity, entity_id, old_data, new_data)
  VALUES (v_uid,
          CASE WHEN p_id IS NULL THEN 'pagamento.metodo.criado' ELSE 'pagamento.metodo.editado' END,
          'metodos_pagamento', v_id,
          CASE WHEN p_id IS NULL THEN NULL ELSE to_jsonb(v_antes) END,
          jsonb_build_object('nome', v_nome, 'tipo', v_tipo, 'titular', v_titular,
                             'iban', v_iban, 'credencial', v_cred, 'is_active', p_is_active,
                             'ordem', p_ordem, 'imagem_url', p_imagem_url));

  RETURN (SELECT to_jsonb(m) FROM public.metodos_pagamento m WHERE m.id = v_id);
END;
$$;

CREATE OR REPLACE FUNCTION public.eliminar_metodo_pagamento(p_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE v_uid uuid := auth.uid();
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'É necessário iniciar sessão' USING ERRCODE = '28000';
  END IF;
  IF NOT public.is_owner() THEN
    RAISE EXCEPTION 'Só o Gestor Máximo administra os métodos de pagamento' USING ERRCODE = '42501';
  END IF;
  IF NOT EXISTS (SELECT 1 FROM public.metodos_pagamento WHERE id = p_id) THEN
    RAISE EXCEPTION 'Método de pagamento inexistente' USING ERRCODE = 'P0002';
  END IF;
  IF EXISTS (SELECT 1 FROM public.order_payment_proofs WHERE metodo_pagamento_id = p_id)
     OR EXISTS (SELECT 1 FROM public.orders WHERE payment_method_id = p_id) THEN
    RAISE EXCEPTION 'Este método já foi usado em encomendas. Desactive-o em vez de eliminar.'
      USING ERRCODE = '23503';
  END IF;

  DELETE FROM public.metodos_pagamento WHERE id = p_id;

  INSERT INTO public.audit_logs (user_id, action, entity, entity_id, old_data)
  VALUES (v_uid, 'pagamento.metodo.eliminado', 'metodos_pagamento', p_id, NULL);

  RETURN jsonb_build_object('id', p_id, 'eliminado', true);
END;
$$;

-- ------------------------------------------- 5. TAXA DE ENTREGA DESCRITIVA
-- Substitui a assinatura de 3 argumentos (mantém compatibilidade posicional:
-- o 4.º argumento é opcional).
DROP FUNCTION IF EXISTS public.definir_taxa_encomenda(uuid, numeric, text);
CREATE OR REPLACE FUNCTION public.definir_taxa_encomenda(
  p_order_id uuid,
  p_taxa numeric,
  p_observacao text DEFAULT NULL,
  p_descricao text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_order        public.orders;
  v_total        numeric(12,2);
  v_total_antes  numeric(12,2);
  v_produtos     numeric(12,2);
  v_desc         text := NULLIF(btrim(COALESCE(p_descricao, '')), '');
  v_obs          text := NULLIF(btrim(COALESCE(p_observacao, '')), '');
  v_mudou_total  boolean;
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
    OR COALESCE(v_order.seller_id = auth.uid(), false)
  ) THEN
    RAISE EXCEPTION 'Sem permissão para definir taxas desta encomenda' USING ERRCODE = '42501';
  END IF;
  IF v_order.provincia_id IS NOT NULL AND NOT public.can_see_province(v_order.provincia_id) THEN
    RAISE EXCEPTION 'Encomenda de outra província' USING ERRCODE = '42501';
  END IF;
  IF v_order.delivery_method <> 'delivery' THEN
    RAISE EXCEPTION 'O levantamento na loja não tem taxa de transporte' USING ERRCODE = '22023';
  END IF;
  IF v_order.status IN ('completed', 'cancelled') THEN
    RAISE EXCEPTION 'Encomenda já fechada não pode ter a taxa alterada' USING ERRCODE = '22023';
  END IF;
  IF p_taxa IS NULL OR p_taxa < 0 THEN
    RAISE EXCEPTION 'A taxa tem de ser um valor maior ou igual a zero' USING ERRCODE = '22023';
  END IF;

  SELECT COALESCE(sum(oi.total_price), 0) INTO v_produtos
    FROM public.order_items oi WHERE oi.order_id = v_order.id;
  v_total_antes := v_order.total_amount;
  v_total := v_produtos + p_taxa;
  v_mudou_total := (v_total IS DISTINCT FROM v_total_antes) OR v_order.delivery_fee_pendente;

  UPDATE public.orders o
     SET delivery_fee = p_taxa,
         delivery_fee_pendente = false,
         taxa_confirmada_por = auth.uid(),
         taxa_confirmada_em = now(),
         taxa_observacao = v_obs,
         taxa_descricao = v_desc,
         total_amount = v_total,
         total_confirmacao_pendente = CASE WHEN v_mudou_total THEN true
                                           ELSE o.total_confirmacao_pendente END,
         total_confirmado_por = CASE WHEN v_mudou_total THEN NULL ELSE o.total_confirmado_por END,
         total_confirmado_em = CASE WHEN v_mudou_total THEN NULL ELSE o.total_confirmado_em END,
         updated_at = now()
   WHERE o.id = v_order.id;

  INSERT INTO public.order_status_history
    (order_id, status, previous_status, changed_by, notes, detalhe, publico)
  VALUES
    (v_order.id, v_order.status, v_order.status, auth.uid(),
     format('Taxa de entrega definida: %s Kz%s.%s', p_taxa,
            CASE WHEN v_desc IS NOT NULL THEN ' (' || v_desc || ')' ELSE '' END,
            CASE WHEN v_mudou_total THEN ' O cliente deve confirmar o novo total.' ELSE '' END),
     jsonb_build_object('taxa', p_taxa, 'descricao', v_desc, 'observacao', v_obs,
                        'tipo', 'taxa', 'total_anterior', v_total_antes,
                        'total', v_total, 'confirmacao_total_pendente', v_mudou_total),
     true);

  PERFORM public.auditar_encomenda(
    v_order.id, 'encomenda.taxa',
    jsonb_build_object('taxa', v_order.delivery_fee, 'pendente', v_order.delivery_fee_pendente,
                       'descricao', v_order.taxa_descricao, 'total', v_total_antes),
    jsonb_build_object('taxa', p_taxa, 'pendente', false, 'descricao', v_desc,
                       'observacao', v_obs, 'total', v_total,
                       'confirmacao_total_pendente', v_mudou_total));

  PERFORM public.notificar_encomenda(
    v_order.id, 'Taxa de entrega definida',
    format('A taxa da encomenda %s é %s Kz%s. O total passa a %s Kz.%s',
           v_order.tracking_code, p_taxa,
           CASE WHEN v_desc IS NOT NULL THEN ' (' || v_desc || ')' ELSE '' END,
           v_total,
           CASE WHEN v_mudou_total
                THEN ' Confirme o novo total na sua área de cliente.'
                ELSE '' END));

  RETURN jsonb_build_object(
    'order_id', v_order.id, 'tracking_code', v_order.tracking_code,
    'delivery_fee', p_taxa, 'descricao', v_desc, 'total', v_total,
    'confirmada', true, 'confirmacao_total_pendente', v_mudou_total);
END;
$$;

GRANT EXECUTE ON FUNCTION public.definir_taxa_encomenda(uuid, numeric, text, text) TO authenticated;

-- ------------------------------------------- 6. COMPROVATIVO COM MÉTODO
DROP FUNCTION IF EXISTS public.submeter_comprovativo(uuid, text, text, text, bigint, text);
CREATE OR REPLACE FUNCTION public.submeter_comprovativo(
  p_order_id uuid,
  p_storage_path text,
  p_file_name text,
  p_file_type text,
  p_file_size bigint,
  p_sha256 text DEFAULT NULL,
  p_metodo_pagamento_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_order public.orders;
  v_metodo public.metodos_pagamento;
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

  -- Nunca se paga uma taxa que ainda não foi validada pela gestão.
  IF v_order.delivery_fee_pendente THEN
    RAISE EXCEPTION 'A taxa de entrega ainda está por validar. Aguarde a definição da taxa pela equipa INUKA antes de efectuar o pagamento.'
      USING ERRCODE = '22023';
  END IF;
  IF v_order.total_confirmacao_pendente THEN
    RAISE EXCEPTION 'Confirme primeiro o novo total da encomenda antes de enviar o comprovativo.'
      USING ERRCODE = '22023';
  END IF;

  IF p_metodo_pagamento_id IS NOT NULL THEN
    SELECT * INTO v_metodo FROM public.metodos_pagamento m
     WHERE m.id = p_metodo_pagamento_id AND m.is_active;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Método de pagamento inválido ou inactivo' USING ERRCODE = '22023';
    END IF;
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
    order_id, customer_id, storage_path, file_name, file_type, file_size, sha256, status,
    metodo_pagamento_id, metodo_pagamento_nome
  ) VALUES (
    p_order_id, auth.uid(), p_storage_path, btrim(p_file_name), v_tipo, p_file_size, p_sha256, 'enviado',
    v_metodo.id, v_metodo.nome
  ) RETURNING id INTO v_id;

  UPDATE public.orders o
     SET financial_status = 'COMPROVATIVO_ENVIADO'::public.financial_status,
         payment_proof_id = v_id,
         payment_method_id = COALESCE(v_metodo.id, o.payment_method_id),
         payment_rejection_reason = NULL,
         financial_updated_by = auth.uid(),
         financial_updated_at = now()
   WHERE o.id = p_order_id;

  INSERT INTO public.audit_logs (user_id, action, entity, entity_id, old_data, new_data)
  VALUES (auth.uid(), 'pagamento.comprovativo.enviado', 'orders', p_order_id,
          jsonb_build_object('financeiro', v_order.financial_status),
          jsonb_build_object('financeiro', 'COMPROVATIVO_ENVIADO', 'comprovativo_id', v_id,
                             'ficheiro', btrim(p_file_name), 'bytes', p_file_size,
                             'metodo', v_metodo.nome, 'metodo_id', v_metodo.id));

  INSERT INTO public.notifications (user_id, type, title, body, data)
  VALUES (v_order.customer_id, 'pagamento', 'Comprovativo recebido',
          format('Recebemos o comprovativo da encomenda %s%s. A equipa INUKA vai verificar a operação.',
                 COALESCE(v_order.tracking_code, v_order.reference),
                 CASE WHEN v_metodo.nome IS NOT NULL THEN ' (' || v_metodo.nome || ')' ELSE '' END),
          jsonb_build_object('order_id', p_order_id, 'comprovativo_id', v_id,
                             'financeiro', 'COMPROVATIVO_ENVIADO',
                             'metodo', v_metodo.nome));

  PERFORM public.notificar_gestores_pagamento(
    p_order_id, 'Comprovativo para validar',
    format('O cliente %s enviou o comprovativo da encomenda %s%s.',
           (SELECT full_name FROM public.profiles WHERE id = v_order.customer_id),
           COALESCE(v_order.tracking_code, v_order.reference),
           CASE WHEN v_metodo.nome IS NOT NULL THEN ' (' || v_metodo.nome || ')' ELSE '' END));

  RETURN jsonb_build_object(
    'id', v_id, 'status', 'enviado', 'order_id', p_order_id,
    'metodo_pagamento_id', v_metodo.id, 'metodo_pagamento_nome', v_metodo.nome);
END;
$$;

GRANT EXECUTE ON FUNCTION public.submeter_comprovativo(
  uuid, text, text, text, bigint, text, uuid) TO authenticated;

-- ------------------------------------------- 7. PERMISSÕES
GRANT EXECUTE ON FUNCTION public.listar_metodos_pagamento(boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.guardar_metodo_pagamento(
  uuid, text, text, text, text, text, text, text, text, int, boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.eliminar_metodo_pagamento(uuid) TO authenticated;

-- ------------------------------------------- 8. TEMPO REAL + IMAGENS
DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM pg_publication WHERE pubname = 'supabase_realtime')
     AND NOT EXISTS (
       SELECT 1 FROM pg_publication_tables
        WHERE pubname = 'supabase_realtime'
          AND schemaname = 'public'
          AND tablename = 'metodos_pagamento'
     ) THEN
    ALTER PUBLICATION supabase_realtime ADD TABLE public.metodos_pagamento;
  END IF;
EXCEPTION WHEN OTHERS THEN
  NULL;
END;
$$;

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM information_schema.schemata WHERE schema_name = 'storage') THEN
    INSERT INTO storage.buckets (id, name, public)
    VALUES ('payment-methods', 'payment-methods', true)
    ON CONFLICT (id) DO NOTHING;

    DROP POLICY IF EXISTS "inuka_payment_methods_read" ON storage.objects;
    CREATE POLICY "inuka_payment_methods_read" ON storage.objects
      FOR SELECT USING (bucket_id = 'payment-methods');

    DROP POLICY IF EXISTS "inuka_payment_methods_write" ON storage.objects;
    CREATE POLICY "inuka_payment_methods_write" ON storage.objects
      FOR ALL TO authenticated
      USING (bucket_id = 'payment-methods' AND public.is_owner())
      WITH CHECK (bucket_id = 'payment-methods' AND public.is_owner());
  END IF;
EXCEPTION WHEN OTHERS THEN
  NULL;
END;
$$;


-- ###########################################################################
-- ##  LOJAS VALIDADAS, STOCK POR LOJA, CAIXA/SALDO E LEVANTAMENTO NACIONAL
-- ###########################################################################

-- =============================================================================
--  0056 — LOJAS VALIDADAS, STOCK POR LOJA, CAIXA/SALDO E LEVANTAMENTO NACIONAL
-- =============================================================================
--  O QUE MUDA
--   1. Lojas passam a ter estado de validação institucional:
--      pendente → em_analise → validada | rejeitada, e validada → suspensa.
--      As 21 lojas já existentes (0025) ficam validadas — são a operação real.
--      Lojas novas nascem PENDENTES e não podem receber levantamentos.
--   2. `lojas_para_levantamento(provincia, itens)` devolve apenas lojas
--      validadas, activas, da província e com stock disponível para todos os
--      produtos do carrinho. O cliente escolhe a província (a sua por omissão).
--   3. `place_order` aceita `p_pickup_store_id` e valida no servidor:
--      loja validada + activa + província certa + stock suficiente. Reserva
--      stock na loja escolhida e registra o movimento (`reservation`).
--      A entrega ao domicílio nasce SEMPRE com a taxa pendente — é o gestor
--      que define o valor e a descrição.
--   4. `update_order_status` dá baixa/liberta o stock na loja da encomenda
--      (não apenas na província) e registra o movimento.
--   5. Caixa e saldo por loja: movimentos de caixa (abertura/entrada/saída),
--      fecho de caixa com conferência, e `loja_detalhe` com stock, movimentos,
--      caixa, saldo e histórico financeiro.
--
--  Idempotente. Nada se apaga.
-- =============================================================================

-- ------------------------------------------- 1. VALIDAÇÃO DAS LOJAS
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'estado_validacao_loja') THEN
    CREATE TYPE public.estado_validacao_loja AS ENUM (
      'pendente', 'em_analise', 'validada', 'rejeitada', 'suspensa'
    );
  END IF;
END $$;

ALTER TABLE public.lojas
  ADD COLUMN IF NOT EXISTS estado_validacao      public.estado_validacao_loja NOT NULL DEFAULT 'pendente',
  ADD COLUMN IF NOT EXISTS municipio             text,
  ADD COLUMN IF NOT EXISTS responsavel_nome      text,
  ADD COLUMN IF NOT EXISTS responsavel_contacto  text,
  ADD COLUMN IF NOT EXISTS validada_por          uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS validada_em           timestamptz,
  ADD COLUMN IF NOT EXISTS motivo_rejeicao       text;

-- Lojas que já existiam antes da validação são a operação real: validadas.
UPDATE public.lojas
   SET estado_validacao = 'validada',
       validada_em = COALESCE(validada_em, now())
 WHERE estado_validacao = 'pendente'
   AND (is_default OR created_at < now() - interval '1 minute');

CREATE INDEX IF NOT EXISTS idx_lojas_validacao
  ON public.lojas (provincia_id, estado_validacao, is_active);

COMMENT ON COLUMN public.lojas.estado_validacao IS
  'Validação institucional da loja. Só lojas validadas e activas recebem levantamentos.';

-- A leitura pública das lojas para levantamento faz-se apenas pela RPC
-- `lojas_para_levantamento` (SECURITY DEFINER, devolve só os campos públicos
-- das lojas validadas/activas com stock). Não se abre SELECT directo na tabela
-- para não quebrar o isolamento provincial já existente em `lojas_read`.

-- ------------------------------------------- 2. CRIAR / EDITAR LOJA (0056)
DROP FUNCTION IF EXISTS public.guardar_loja(text, text, uuid, uuid, text, text, text, boolean, uuid);
CREATE OR REPLACE FUNCTION public.guardar_loja(
  p_codigo               text,
  p_nome                 text,
  p_provincia_id         uuid,
  p_manager_id           uuid DEFAULT NULL,
  p_telefone             text DEFAULT NULL,
  p_endereco             text DEFAULT NULL,
  p_nota                 text DEFAULT NULL,
  p_is_active            boolean DEFAULT true,
  p_id                   uuid DEFAULT NULL,
  p_municipio            text DEFAULT NULL,
  p_responsavel_nome     text DEFAULT NULL,
  p_responsavel_contacto text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_uid      uuid := auth.uid();
  v_codigo   text := upper(btrim(COALESCE(p_codigo, '')));
  v_nome     text := btrim(COALESCE(p_nome, ''));
  v_id       uuid := p_id;
  v_default  boolean := false;
  v_antiga   uuid;
  v_existe   uuid;
  v_tem_uso  boolean;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão cria ou edita lojas' USING ERRCODE = '42501';
  END IF;

  IF NOT public.can_manage_province(p_provincia_id) THEN
    RAISE EXCEPTION 'Só pode gerir lojas da província que gere' USING ERRCODE = '42501';
  END IF;

  IF v_codigo !~ '^[A-Z0-9][A-Z0-9-]{1,14}$' THEN
    RAISE EXCEPTION 'Código inválido. Use 2 a 15 letras/números (ex.: UIG-02)'
      USING ERRCODE = '22023';
  END IF;

  IF length(v_nome) < 2 THEN
    RAISE EXCEPTION 'Indique o nome da loja' USING ERRCODE = '22023';
  END IF;

  SELECT l.id INTO v_existe
  FROM public.lojas l
  WHERE upper(l.codigo) = v_codigo
    AND (p_id IS NULL OR l.id <> p_id);

  IF v_existe IS NOT NULL THEN
    RAISE EXCEPTION 'Já existe uma loja com o código %', v_codigo USING ERRCODE = '23505';
  END IF;

  IF p_id IS NOT NULL THEN
    SELECT l.provincia_id INTO v_antiga FROM public.lojas l WHERE l.id = p_id;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Loja inexistente' USING ERRCODE = 'P0002';
    END IF;

    IF v_antiga IS DISTINCT FROM p_provincia_id THEN
      SELECT EXISTS (
        SELECT 1 FROM public.inventory i WHERE i.loja_id = p_id
        UNION ALL
        SELECT 1 FROM public.sales s WHERE s.loja_id = p_id
        UNION ALL
        SELECT 1 FROM public.despesas d WHERE d.loja_id = p_id
      ) INTO v_tem_uso;

      IF v_tem_uso THEN
        RAISE EXCEPTION 'Esta loja já tem movimentos. Não pode mudar de província.'
          USING ERRCODE = '22023';
      END IF;
    END IF;
  ELSE
    SELECT NOT EXISTS (
      SELECT 1 FROM public.lojas l WHERE l.provincia_id = p_provincia_id
    ) INTO v_default;
  END IF;

  IF p_manager_id IS NOT NULL THEN
    IF NOT EXISTS (
      SELECT 1 FROM public.profiles p
      WHERE p.id = p_manager_id
        AND p.role = 'manager'
        AND p.is_active
        AND (p.provincia_id = p_provincia_id OR p.is_national_admin)
    ) THEN
      RAISE EXCEPTION 'O gerente tem de ser um gestor da província da loja'
        USING ERRCODE = '22023';
    END IF;
  END IF;

  IF p_id IS NULL THEN
    INSERT INTO public.lojas
      (codigo, nome, provincia_id, manager_id, telefone, endereco, nota,
       is_default, is_active, municipio, responsavel_nome, responsavel_contacto,
       estado_validacao)
    VALUES
      (v_codigo, v_nome, p_provincia_id, p_manager_id,
       NULLIF(btrim(COALESCE(p_telefone, '')), ''),
       NULLIF(btrim(COALESCE(p_endereco, '')), ''),
       NULLIF(btrim(COALESCE(p_nota, '')), ''),
       v_default, COALESCE(p_is_active, true),
       NULLIF(btrim(COALESCE(p_municipio, '')), ''),
       NULLIF(btrim(COALESCE(p_responsavel_nome, '')), ''),
       NULLIF(btrim(COALESCE(p_responsavel_contacto, '')), ''),
       'pendente')
    RETURNING id INTO v_id;
  ELSE
    UPDATE public.lojas
       SET codigo      = v_codigo,
           nome        = v_nome,
           provincia_id = p_provincia_id,
           manager_id  = p_manager_id,
           telefone    = NULLIF(btrim(COALESCE(p_telefone, '')), ''),
           endereco    = NULLIF(btrim(COALESCE(p_endereco, '')), ''),
           nota        = NULLIF(btrim(COALESCE(p_nota, '')), ''),
           is_active   = COALESCE(p_is_active, true),
           municipio            = NULLIF(btrim(COALESCE(p_municipio, '')), ''),
           responsavel_nome     = NULLIF(btrim(COALESCE(p_responsavel_nome, '')), ''),
           responsavel_contacto = NULLIF(btrim(COALESCE(p_responsavel_contacto, '')), ''),
           updated_at  = now()
     WHERE id = v_id;
  END IF;

  IF p_manager_id IS NOT NULL THEN
    UPDATE public.profiles
       SET loja_id = v_id,
           provincia_id = CASE
                            WHEN is_national_admin THEN provincia_id
                            ELSE p_provincia_id
                          END,
           updated_at = now()
     WHERE id = p_manager_id;
  END IF;

  INSERT INTO public.audit_logs (user_id, action, entity, entity_id, new_data)
  VALUES (v_uid, CASE WHEN p_id IS NULL THEN 'loja_criada' ELSE 'loja_editada' END,
          'lojas', v_id,
          jsonb_build_object('codigo', v_codigo, 'nome', v_nome,
                             'provincia_id', p_provincia_id,
                             'manager_id', p_manager_id,
                             'municipio', p_municipio,
                             'responsavel_nome', p_responsavel_nome,
                             'responsavel_contacto', p_responsavel_contacto));

  RETURN (
    SELECT jsonb_build_object(
             'id', l.id, 'codigo', l.codigo, 'nome', l.nome,
             'provincia_id', l.provincia_id,
             'provincia', pr.nome,
             'manager_id', l.manager_id,
             'manager', p.full_name,
             'is_default', l.is_default,
             'is_active', l.is_active,
             'estado_validacao', l.estado_validacao,
             'municipio', l.municipio,
             'responsavel_nome', l.responsavel_nome,
             'responsavel_contacto', l.responsavel_contacto
           )
    FROM public.lojas l
    LEFT JOIN public.provincias pr ON pr.id = l.provincia_id
    LEFT JOIN public.profiles  p  ON p.id = l.manager_id
    WHERE l.id = v_id
  );
END;
$$;

-- ------------------------------------------- 3. DECIDIR VALIDAÇÃO
CREATE OR REPLACE FUNCTION public.decidir_validacao_loja(
  p_loja_id uuid,
  p_estado  text,
  p_motivo  text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_uid    uuid := auth.uid();
  v_loja   public.lojas;
  v_estado text := lower(btrim(COALESCE(p_estado, '')));
  v_motivo text := NULLIF(btrim(COALESCE(p_motivo, '')), '');
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'É necessário iniciar sessão' USING ERRCODE = '28000';
  END IF;
  IF v_estado NOT IN ('em_analise', 'validada', 'rejeitada', 'suspensa', 'pendente') THEN
    RAISE EXCEPTION 'Estado de validação inválido' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_loja FROM public.lojas WHERE id = p_loja_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Loja inexistente' USING ERRCODE = 'P0002';
  END IF;

  IF NOT (public.is_manager() AND public.can_manage_province(v_loja.provincia_id)) THEN
    RAISE EXCEPTION 'Só a gestão da província valida as suas lojas' USING ERRCODE = '42501';
  END IF;

  IF v_estado IN ('rejeitada', 'suspensa') AND v_motivo IS NULL THEN
    RAISE EXCEPTION 'Indique o motivo para rejeitar ou suspender a loja' USING ERRCODE = '22023';
  END IF;

  UPDATE public.lojas l
     SET estado_validacao = v_estado::public.estado_validacao_loja,
         validada_por     = CASE WHEN v_estado = 'validada' THEN v_uid ELSE l.validada_por END,
         validada_em      = CASE WHEN v_estado = 'validada' THEN now() ELSE l.validada_em END,
         motivo_rejeicao  = CASE WHEN v_estado IN ('rejeitada', 'suspensa') THEN v_motivo ELSE NULL END,
         updated_at       = now()
   WHERE l.id = p_loja_id;

  INSERT INTO public.audit_logs (user_id, action, entity, entity_id, old_data, new_data)
  VALUES (v_uid, 'loja.validacao', 'lojas', p_loja_id,
          jsonb_build_object('estado_validacao', v_loja.estado_validacao),
          jsonb_build_object('estado_validacao', v_estado, 'motivo', v_motivo));

  IF v_loja.manager_id IS NOT NULL THEN
    INSERT INTO public.notifications (user_id, type, title, body, data)
    VALUES (v_loja.manager_id, 'sistema', 'Validação de loja actualizada',
            format('A loja %s (%s) passou a «%s».', v_loja.nome, v_loja.codigo, v_estado),
            jsonb_build_object('loja_id', p_loja_id, 'estado_validacao', v_estado));
  END IF;

  RETURN jsonb_build_object(
    'id', p_loja_id, 'codigo', v_loja.codigo, 'nome', v_loja.nome,
    'estado_validacao', v_estado, 'motivo', v_motivo);
END;
$$;

-- ------------------------------------------- 4. LOJAS PARA LEVANTAMENTO
CREATE OR REPLACE FUNCTION public.lojas_para_levantamento(
  p_provincia_id uuid DEFAULT NULL,
  p_itens        jsonb DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_prov     uuid := COALESCE(p_provincia_id, public.my_province());
  v_prov_nome text;
  v_itens    jsonb := CASE WHEN p_itens IS NULL OR jsonb_typeof(p_itens) <> 'array'
                           THEN '[]'::jsonb ELSE p_itens END;
  v_lojas    jsonb;
  v_msg      text := 'De momento, não existe uma loja autorizada com disponibilidade para levantamento nesta localização. Seleccione outra modalidade de entrega.';
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'É necessário iniciar sessão' USING ERRCODE = '28000';
  END IF;

  IF v_prov IS NULL THEN
    RETURN jsonb_build_object(
      'provincia_id', NULL, 'provincia', NULL, 'disponivel', false,
      'lojas', '[]'::jsonb, 'mensagem', v_msg);
  END IF;

  SELECT pr.nome INTO v_prov_nome FROM public.provincias pr WHERE pr.id = v_prov;

  SELECT COALESCE(jsonb_agg(
           jsonb_build_object(
             'id', l.id, 'codigo', l.codigo, 'nome', l.nome,
             'provincia_id', l.provincia_id, 'provincia', v_prov_nome,
             'municipio', l.municipio, 'endereco', l.endereco,
             'telefone', l.telefone, 'responsavel_nome', l.responsavel_nome,
             'responsavel_contacto', l.responsavel_contacto,
             'is_default', l.is_default
           ) ORDER BY l.is_default DESC, l.nome
         ), '[]'::jsonb)
    INTO v_lojas
    FROM public.lojas l
   WHERE l.provincia_id = v_prov
     AND l.estado_validacao = 'validada'
     AND l.is_active
     AND NOT EXISTS (
       SELECT 1
         FROM jsonb_array_elements(v_itens) it
        WHERE NOT EXISTS (
          SELECT 1
            FROM public.inventory i
            JOIN public.products pd ON pd.id = i.product_id
           WHERE i.loja_id = l.id
             AND i.product_id = (it->>'product_id')::uuid
             AND (i.quantity - i.reserved_quantity) >= COALESCE((it->>'quantity')::int, 0)
             AND (pd.provincia_id IS NULL OR pd.provincia_id = l.provincia_id)
        )
     );

  RETURN jsonb_build_object(
    'provincia_id', v_prov,
    'provincia', v_prov_nome,
    'disponivel', jsonb_array_length(v_lojas) > 0,
    'lojas', v_lojas,
    'mensagem', CASE WHEN jsonb_array_length(v_lojas) = 0 THEN v_msg ELSE NULL END
  );
END;
$$;

-- ------------------------------------------- 5. PLACE_ORDER (0056)
-- Remove também a sobrecarga antiga de 6 argumentos (0015), que ficou viva
-- desde a 0048 e permitia contornar as regras novas (taxa automática,
-- levantamento sem validação de loja).
DROP FUNCTION IF EXISTS public.place_order(
  jsonb, text, text, text, text, text);
DROP FUNCTION IF EXISTS public.place_order(
  jsonb, text, text, text, text, text, uuid, text, text, text, text);
DROP FUNCTION IF EXISTS public.place_order(
  jsonb, text, text, text, text, text, uuid, text, text, text, text, text);

CREATE OR REPLACE FUNCTION public.place_order(
  p_items                     jsonb,
  p_delivery_method           text DEFAULT 'pickup',
  p_delivery_address          text DEFAULT NULL,
  p_contact_phone             text DEFAULT NULL,
  p_notes                     text DEFAULT NULL,
  p_client_ref                text DEFAULT NULL,
  p_delivery_provincia_id     uuid DEFAULT NULL,
  p_delivery_municipio        text DEFAULT NULL,
  p_delivery_bairro           text DEFAULT NULL,
  p_delivery_rua              text DEFAULT NULL,
  p_delivery_ponto_referencia text DEFAULT NULL,
  p_tipo_conta                text DEFAULT NULL,
  p_pickup_store_id           uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_uid          uuid := auth.uid();
  v_order_id     uuid;
  v_ref          text;
  v_codigo       text;
  v_item         jsonb;
  v_prod         record;
  v_inv          record;
  v_prov         uuid;
  v_destino      uuid;
  v_loja         uuid;
  v_loja_nome    text;
  v_qty          int;
  v_price        numeric(12,2);
  v_total        numeric(12,2) := 0;
  v_taxa         numeric(12,2) := 0;
  v_pendente     boolean := false;
  v_endereco     text;
  v_existing     public.orders;
  v_tipo         text;
  v_rev          uuid;
  v_min_unidades int := 10;
  v_unidades     int := 0;
  v_msg_loja     text := 'De momento, não existe uma loja autorizada com disponibilidade para levantamento nesta localização. Seleccione outra modalidade de entrega.';
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'É necessário iniciar sessão' USING ERRCODE = '28000';
  END IF;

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

    -- A taxa de entrega NUNCA é calculada automaticamente: fica pendente até
    -- o gestor definir o valor e a descrição do que é cobrado.
    v_taxa := 0;
    v_pendente := true;

    -- Loja de apoio à reserva de stock (principal da província de entrega).
    SELECT l.id, l.nome INTO v_loja, v_loja_nome
      FROM public.lojas l
     WHERE l.provincia_id = v_prov AND l.is_active
     ORDER BY l.is_default DESC, l.created_at
     LIMIT 1;
  ELSE
    -- LEVANTAMENTO: província escolhida pelo cliente, loja validada + activa
    -- + com stock. Nunca se confia só no browser: tudo é reconfirmado aqui.
    IF p_pickup_store_id IS NOT NULL THEN
      SELECT l.id, l.nome, l.provincia_id
        INTO v_loja, v_loja_nome, v_prov
        FROM public.lojas l
       WHERE l.id = p_pickup_store_id
         AND l.is_active
         AND l.estado_validacao = 'validada'
       FOR SHARE;
      IF NOT FOUND THEN
        RAISE EXCEPTION '%', v_msg_loja USING ERRCODE = '22023';
      END IF;
    ELSE
      -- Compatibilidade: sem loja indicada, usa a loja principal validada da
      -- província do cliente (se existir e estiver operacional).
      v_prov := public.my_province();
      SELECT l.id, l.nome INTO v_loja, v_loja_nome
        FROM public.lojas l
       WHERE l.provincia_id = v_prov
         AND l.is_active
         AND l.estado_validacao = 'validada'
       ORDER BY l.is_default DESC, l.created_at
       LIMIT 1;
      IF v_loja IS NULL THEN
        RAISE EXCEPTION '%', v_msg_loja USING ERRCODE = '22023';
      END IF;
    END IF;
    v_destino := v_prov;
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
        'pickup_store_id', v_existing.pickup_store_id,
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
    NULLIF(btrim(p_delivery_ponto_referencia), ''),
    CASE WHEN p_delivery_method = 'pickup' THEN v_loja ELSE NULL END,
    v_tipo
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
      RAISE EXCEPTION 'O produto % não está disponível nesta localização', v_prod.name
        USING ERRCODE = '42501';
    END IF;

    IF v_tipo = 'revendedor' THEN
      v_price := public.preco_revenda_escrito(v_prod.id);
      IF v_price IS NULL THEN
        RAISE EXCEPTION 'O produto % não tem preço de revenda definido', v_prod.name
          USING ERRCODE = '22023';
      END IF;
    ELSE
      v_price := public.preco_efetivo(v_prod.id, v_prov);
    END IF;

    v_inv := NULL;

    IF p_delivery_method = 'pickup' THEN
      -- A reserva é feita NA LOJA ESCOLHIDA. Sem stock na loja, não há pedido.
      SELECT i.id, i.loja_id, i.provincia_id, i.quantity, i.reserved_quantity
        INTO v_inv
        FROM public.inventory i
       WHERE i.product_id = v_prod.id AND i.loja_id = v_loja
       FOR UPDATE;
      IF NOT FOUND OR (v_inv.quantity - v_inv.reserved_quantity) < v_qty THEN
        RAISE EXCEPTION 'Stock insuficiente para % na loja seleccionada', v_prod.name
          USING ERRCODE = '22023';
      END IF;
    ELSE
      -- Entrega: reserva na loja da encomenda; se não houver linha lá, procura
      -- na mesma província (ou na base antiga sem província), como antes.
      IF v_loja IS NOT NULL THEN
        SELECT i.id, i.loja_id, i.provincia_id, i.quantity, i.reserved_quantity
          INTO v_inv
          FROM public.inventory i
         WHERE i.product_id = v_prod.id AND i.loja_id = v_loja
           AND (i.quantity - i.reserved_quantity) >= v_qty
         FOR UPDATE;
      END IF;
      IF v_inv.id IS NULL THEN
        SELECT i.id, i.loja_id, i.provincia_id, i.quantity, i.reserved_quantity
          INTO v_inv
          FROM public.inventory i
         WHERE i.product_id = v_prod.id
           AND i.provincia_id IS NOT DISTINCT FROM v_prov
           AND (i.quantity - i.reserved_quantity) >= v_qty
         ORDER BY i.updated_at DESC
         LIMIT 1
         FOR UPDATE;
      END IF;
      IF v_inv.id IS NULL THEN
        SELECT i.id, i.loja_id, i.provincia_id, i.quantity, i.reserved_quantity
          INTO v_inv
          FROM public.inventory i
         WHERE i.product_id = v_prod.id
           AND i.provincia_id IS NULL
           AND (i.quantity - i.reserved_quantity) >= v_qty
         LIMIT 1
         FOR UPDATE;
      END IF;
      IF v_inv.id IS NULL THEN
        RAISE EXCEPTION 'Stock insuficiente para %', v_prod.name USING ERRCODE = '22023';
      END IF;
    END IF;

    UPDATE public.inventory i
       SET reserved_quantity = i.reserved_quantity + v_qty, updated_at = now()
     WHERE i.id = v_inv.id;

    INSERT INTO public.inventory_movements (
      product_id, provincia_id, loja_id, type, quantity, previous_quantity,
      new_quantity, reference, notes, created_by
    )
    VALUES (
      v_prod.id, v_inv.provincia_id, v_inv.loja_id, 'reservation', v_qty,
      v_inv.reserved_quantity, v_inv.reserved_quantity + v_qty, v_ref,
      format('Reserva da encomenda %s', v_codigo), v_uid
    );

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

  INSERT INTO public.order_status_history
    (order_id, status, previous_status, changed_by, notes, detalhe)
  VALUES (
    v_order_id, 'pending', NULL, v_uid,
    CASE WHEN v_tipo = 'revendedor' THEN 'Encomenda de revenda criada' ELSE 'Encomenda criada' END,
    jsonb_build_object(
      'modalidade', p_delivery_method,
      'tracking_code', v_codigo,
      'taxa_pendente', v_pendente,
      'tipo_conta', v_tipo,
      'pickup_store_id', CASE WHEN p_delivery_method = 'pickup' THEN v_loja ELSE NULL END,
      'pickup_store_nome', CASE WHEN p_delivery_method = 'pickup' THEN v_loja_nome ELSE NULL END,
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
    'pickup_store_id', CASE WHEN p_delivery_method = 'pickup' THEN v_loja ELSE NULL END,
    'pickup_store_nome', CASE WHEN p_delivery_method = 'pickup' THEN v_loja_nome ELSE NULL END,
    'pickup_provincia_id', CASE WHEN p_delivery_method = 'pickup' THEN v_prov ELSE NULL END,
    'duplicated', false
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.place_order(
  jsonb, text, text, text, text, text, uuid, text, text, text, text, text, uuid
) TO authenticated;

-- ------------------------------------------- 6. UPDATE_ORDER_STATUS (STOCK POR LOJA)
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

  IF v_sou_cliente THEN
    IF v_to <> 'cancelled' THEN
      RAISE EXCEPTION
        'O estado da encomenda é controlado pela gestão INUKA. Use «Confirmo que recebi» quando a encomenda estiver entregue.'
        USING ERRCODE = '42501';
    END IF;
    IF v_from NOT IN ('pending', 'confirmed', 'preparing', 'ready_pickup') THEN
      RAISE EXCEPTION 'Esta encomenda já não pode ser cancelada pelo cliente'
        USING ERRCODE = '42501';
    END IF;
    p_carrier := NULL;
    p_shipping_reference := NULL;
    p_internal_notes := NULL;
  ELSE
    IF NOT (
      public.is_manager()
      OR (public.is_store_seller() AND v_order.loja_id = public.minha_loja())
      OR COALESCE(v_order.seller_id = auth.uid(), false)
    ) THEN
      RAISE EXCEPTION 'Sem permissão para alterar esta encomenda' USING ERRCODE = '42501';
    END IF;
    IF v_order.provincia_id IS NOT NULL AND NOT public.can_see_province(v_order.provincia_id) THEN
      RAISE EXCEPTION 'Encomenda de outra província' USING ERRCODE = '42501';
    END IF;
  END IF;

  -- Mesmo estado: resposta ao solicitante (0054), sem transição.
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

  IF v_to IN ('picked_up', 'shipped', 'in_transit', 'arrived') THEN
    RAISE EXCEPTION 'O estado «%» foi descontinuado. Use «Em entrega» ou «Entregue».', v_to
      USING ERRCODE = '22023';
  END IF;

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
  -- A saída/libertação acontece na loja da encomenda (pickup_store_id ou
  -- loja_id), com recurso à linha da província para encomendas antigas.
  IF v_atravessa_entrega OR v_to = 'cancelled' THEN
    FOR v_item IN
      SELECT oi.product_id, oi.quantity FROM public.order_items oi WHERE oi.order_id = v_order.id
    LOOP
      SELECT i.id, i.loja_id, i.provincia_id, i.quantity, i.reserved_quantity
        INTO v_alvo
        FROM public.inventory i
       WHERE i.product_id = v_item.product_id
         AND (
           (v_order.loja_id IS NOT NULL AND i.loja_id = v_order.loja_id)
           OR (i.provincia_id IS NOT DISTINCT FROM v_order.provincia_id)
           OR (i.provincia_id IS NULL)
         )
       ORDER BY CASE
         WHEN v_order.loja_id IS NOT NULL AND i.loja_id = v_order.loja_id THEN 0
         WHEN i.provincia_id IS NOT DISTINCT FROM v_order.provincia_id THEN 1
         ELSE 2
       END, i.updated_at DESC
       LIMIT 1
       FOR UPDATE;

      IF v_alvo.id IS NULL THEN
        CONTINUE;
      END IF;

      IF v_atravessa_entrega THEN
        UPDATE public.inventory i
           SET quantity = GREATEST(i.quantity - v_item.quantity, 0),
               reserved_quantity = GREATEST(i.reserved_quantity - v_item.quantity, 0),
               updated_at = now()
         WHERE i.id = v_alvo.id;

        INSERT INTO public.inventory_movements (
          product_id, provincia_id, loja_id, type, quantity, previous_quantity,
          new_quantity, reference, notes, created_by
        )
        VALUES (
          v_item.product_id, v_alvo.provincia_id, v_alvo.loja_id, 'out',
          v_item.quantity,
          v_alvo.quantity,
          GREATEST(v_alvo.quantity - v_item.quantity, 0),
          v_order.reference,
          CASE WHEN v_order.delivery_method = 'pickup'
               THEN 'Encomenda levantada na loja'
               ELSE 'Encomenda entregue' END,
          auth.uid()
        );
      ELSE
        UPDATE public.inventory i
           SET reserved_quantity = GREATEST(i.reserved_quantity - v_item.quantity, 0),
               updated_at = now()
         WHERE i.id = v_alvo.id;

        INSERT INTO public.inventory_movements (
          product_id, provincia_id, loja_id, type, quantity, previous_quantity,
          new_quantity, reference, notes, created_by
        )
        VALUES (
          v_item.product_id, v_alvo.provincia_id, v_alvo.loja_id, 'release',
          v_item.quantity,
          v_alvo.reserved_quantity,
          GREATEST(v_alvo.reserved_quantity - v_item.quantity, 0),
          v_order.reference,
          'Reserva libertada — encomenda cancelada',
          auth.uid()
        );
      END IF;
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

-- ------------------------------------------- 7. CAIXA E SALDO POR LOJA
CREATE TABLE IF NOT EXISTS public.loja_caixa_movimentos (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  loja_id     uuid NOT NULL REFERENCES public.lojas(id) ON DELETE CASCADE,
  tipo        text NOT NULL CHECK (tipo IN ('abertura', 'entrada', 'saida')),
  valor       numeric(14,2) NOT NULL CHECK (valor > 0),
  descricao   text,
  created_by  uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at  timestamptz NOT NULL DEFAULT now()
);
CREATE INDEX IF NOT EXISTS idx_loja_caixa_mov ON public.loja_caixa_movimentos (loja_id, created_at DESC);

CREATE TABLE IF NOT EXISTS public.loja_caixa_fechos (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  loja_id         uuid NOT NULL REFERENCES public.lojas(id) ON DELETE CASCADE,
  aberto_em       timestamptz,
  fechado_em      timestamptz NOT NULL DEFAULT now(),
  saldo_inicial   numeric(14,2) NOT NULL DEFAULT 0,
  entradas        numeric(14,2) NOT NULL DEFAULT 0,
  saidas          numeric(14,2) NOT NULL DEFAULT 0,
  vendas          numeric(14,2) NOT NULL DEFAULT 0,
  saldo_esperado  numeric(14,2) NOT NULL DEFAULT 0,
  saldo_contado   numeric(14,2) NOT NULL DEFAULT 0,
  diferenca       numeric(14,2) NOT NULL DEFAULT 0,
  nota            text,
  fechado_por     uuid REFERENCES auth.users(id) ON DELETE SET NULL
);
CREATE INDEX IF NOT EXISTS idx_loja_caixa_fechos ON public.loja_caixa_fechos (loja_id, fechado_em DESC);

ALTER TABLE public.loja_caixa_movimentos ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.loja_caixa_fechos ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS loja_caixa_mov_select ON public.loja_caixa_movimentos;
CREATE POLICY loja_caixa_mov_select ON public.loja_caixa_movimentos
  FOR SELECT TO authenticated
  USING (
    public.can_manage_loja(loja_caixa_movimentos.loja_id)
    OR (public.is_store_seller() AND loja_caixa_movimentos.loja_id = public.minha_loja())
  );

DROP POLICY IF EXISTS loja_caixa_fechos_select ON public.loja_caixa_fechos;
CREATE POLICY loja_caixa_fechos_select ON public.loja_caixa_fechos
  FOR SELECT TO authenticated
  USING (
    public.can_manage_loja(loja_caixa_fechos.loja_id)
    OR (public.is_store_seller() AND loja_caixa_fechos.loja_id = public.minha_loja())
  );

REVOKE ALL ON public.loja_caixa_movimentos FROM PUBLIC;
REVOKE ALL ON public.loja_caixa_fechos FROM PUBLIC;
GRANT SELECT ON public.loja_caixa_movimentos TO authenticated;
GRANT SELECT ON public.loja_caixa_fechos TO authenticated;

-- Quem pode operar o caixa: gestão da província ou vendedor da loja.
CREATE OR REPLACE FUNCTION public.pode_operar_caixa(p_loja_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT public.can_manage_loja(p_loja_id)
      OR (public.is_store_seller() AND p_loja_id = public.minha_loja());
$$;

CREATE OR REPLACE FUNCTION public.registar_movimento_caixa(
  p_loja_id  uuid,
  p_tipo     text,
  p_valor    numeric,
  p_descricao text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_uid  uuid := auth.uid();
  v_tipo text := lower(btrim(COALESCE(p_tipo, '')));
  v_id   uuid;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'É necessário iniciar sessão' USING ERRCODE = '28000';
  END IF;
  IF NOT public.pode_operar_caixa(p_loja_id) THEN
    RAISE EXCEPTION 'Sem permissão para operar o caixa desta loja' USING ERRCODE = '42501';
  END IF;
  IF v_tipo NOT IN ('abertura', 'entrada', 'saida') THEN
    RAISE EXCEPTION 'Tipo de movimento inválido (abertura, entrada ou saida)' USING ERRCODE = '22023';
  END IF;
  IF p_valor IS NULL OR p_valor <= 0 THEN
    RAISE EXCEPTION 'Indique um valor maior que zero' USING ERRCODE = '22023';
  END IF;

  INSERT INTO public.loja_caixa_movimentos (loja_id, tipo, valor, descricao, created_by)
  VALUES (p_loja_id, v_tipo, p_valor, NULLIF(btrim(COALESCE(p_descricao, '')), ''), v_uid)
  RETURNING id INTO v_id;

  INSERT INTO public.audit_logs (user_id, action, entity, entity_id, new_data)
  VALUES (v_uid, 'loja.caixa.movimento', 'loja_caixa_movimentos', v_id,
          jsonb_build_object('loja_id', p_loja_id, 'tipo', v_tipo, 'valor', p_valor,
                             'descricao', p_descricao));

  RETURN (SELECT to_jsonb(m) FROM public.loja_caixa_movimentos m WHERE m.id = v_id);
END;
$$;

CREATE OR REPLACE FUNCTION public.resumo_caixa_loja(p_loja_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_fecho        public.loja_caixa_fechos;
  v_desde        timestamptz;
  v_saldo_inicial numeric(14,2) := 0;
  v_entradas     numeric(14,2) := 0;
  v_saidas       numeric(14,2) := 0;
  v_vendas       numeric(14,2) := 0;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'É necessário iniciar sessão' USING ERRCODE = '28000';
  END IF;
  IF NOT (public.pode_operar_caixa(p_loja_id) OR public.can_manage_loja(p_loja_id)
          OR public.pode_editar_loja(p_loja_id)) THEN
    RAISE EXCEPTION 'Sem permissão para ver o caixa desta loja' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_fecho FROM public.loja_caixa_fechos f
   WHERE f.loja_id = p_loja_id ORDER BY f.fechado_em DESC LIMIT 1;

  IF FOUND THEN
    v_saldo_inicial := v_fecho.saldo_contado;
    v_desde := v_fecho.fechado_em;
  ELSE
    SELECT COALESCE(sum(m.valor) FILTER (WHERE m.tipo = 'abertura'), 0)
      INTO v_saldo_inicial
      FROM public.loja_caixa_movimentos m WHERE m.loja_id = p_loja_id;
    v_desde := '-infinity'::timestamptz;
  END IF;

  SELECT COALESCE(sum(m.valor) FILTER (WHERE m.tipo = 'entrada'), 0),
         COALESCE(sum(m.valor) FILTER (WHERE m.tipo = 'saida'), 0)
    INTO v_entradas, v_saidas
    FROM public.loja_caixa_movimentos m
   WHERE m.loja_id = p_loja_id AND m.created_at > v_desde;

  SELECT COALESCE(sum(s.total_amount), 0) INTO v_vendas
    FROM public.sales s
   WHERE s.loja_id = p_loja_id AND s.status <> 'cancelled' AND s.created_at > v_desde;

  RETURN jsonb_build_object(
    'loja_id', p_loja_id,
    'saldo_inicial', v_saldo_inicial,
    'entradas', v_entradas,
    'saidas', v_saidas,
    'vendas', v_vendas,
    'saldo_esperado', v_saldo_inicial + v_entradas + v_vendas - v_saidas,
    'movimentos', COALESCE((
      SELECT jsonb_agg(jsonb_build_object(
               'id', m.id, 'tipo', m.tipo, 'valor', m.valor, 'descricao', m.descricao,
               'created_at', m.created_at) ORDER BY m.created_at DESC)
        FROM public.loja_caixa_movimentos m WHERE m.loja_id = p_loja_id), '[]'::jsonb),
    'fechos', COALESCE((
      SELECT jsonb_agg(jsonb_build_object(
               'id', f.id, 'fechado_em', f.fechado_em, 'saldo_inicial', f.saldo_inicial,
               'entradas', f.entradas, 'saidas', f.saidas, 'vendas', f.vendas,
               'saldo_esperado', f.saldo_esperado, 'saldo_contado', f.saldo_contado,
               'diferenca', f.diferenca, 'nota', f.nota) ORDER BY f.fechado_em DESC)
        FROM public.loja_caixa_fechos f WHERE f.loja_id = p_loja_id), '[]'::jsonb)
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.fechar_caixa_loja(
  p_loja_id      uuid,
  p_valor_contado numeric,
  p_nota         text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_uid     uuid := auth.uid();
  v_resumo  jsonb;
  v_fecho   public.loja_caixa_fechos;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'É necessário iniciar sessão' USING ERRCODE = '28000';
  END IF;
  IF NOT public.pode_operar_caixa(p_loja_id) THEN
    RAISE EXCEPTION 'Sem permissão para fechar o caixa desta loja' USING ERRCODE = '42501';
  END IF;
  IF p_valor_contado IS NULL OR p_valor_contado < 0 THEN
    RAISE EXCEPTION 'Indique o valor contado em caixa (zero ou superior)' USING ERRCODE = '22023';
  END IF;

  v_resumo := public.resumo_caixa_loja(p_loja_id);

  INSERT INTO public.loja_caixa_fechos (
    loja_id, saldo_inicial, entradas, saidas, vendas, saldo_esperado,
    saldo_contado, diferenca, nota, fechado_por
  ) VALUES (
    p_loja_id,
    (v_resumo->>'saldo_inicial')::numeric,
    (v_resumo->>'entradas')::numeric,
    (v_resumo->>'saidas')::numeric,
    (v_resumo->>'vendas')::numeric,
    (v_resumo->>'saldo_esperado')::numeric,
    p_valor_contado,
    p_valor_contado - (v_resumo->>'saldo_esperado')::numeric,
    NULLIF(btrim(COALESCE(p_nota, '')), ''),
    v_uid
  ) RETURNING * INTO v_fecho;

  INSERT INTO public.audit_logs (user_id, action, entity, entity_id, new_data)
  VALUES (v_uid, 'loja.caixa.fecho', 'loja_caixa_fechos', v_fecho.id,
          jsonb_build_object('loja_id', p_loja_id, 'saldo_esperado', v_fecho.saldo_esperado,
                             'saldo_contado', v_fecho.saldo_contado, 'diferenca', v_fecho.diferenca));

  RETURN to_jsonb(v_fecho);
END;
$$;

-- ------------------------------------------- 8. DETALHE DA LOJA (STOCK/CAIXA/SALDO)
CREATE OR REPLACE FUNCTION public.loja_detalhe(p_loja_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_loja     public.lojas;
  v_prov     text;
  v_gerente  text;
  v_stock    jsonb;
  v_movs     jsonb;
  v_hist     jsonb;
  v_vendas   numeric := 0;
  v_desp     numeric := 0;
  v_inv      numeric := 0;
  v_por_pagar numeric := 0;
  v_comiss   numeric := 0;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'É necessário iniciar sessão' USING ERRCODE = '28000';
  END IF;

  SELECT * INTO v_loja FROM public.lojas WHERE id = p_loja_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Loja inexistente' USING ERRCODE = 'P0002';
  END IF;

  IF NOT (
    public.can_manage_loja(p_loja_id)
    OR (public.is_store_seller() AND p_loja_id = public.minha_loja())
    OR public.pode_editar_loja(p_loja_id)
    OR public.is_owner()
  ) THEN
    RAISE EXCEPTION 'Sem permissão para consultar esta loja' USING ERRCODE = '42501';
  END IF;

  SELECT pr.nome INTO v_prov FROM public.provincias pr WHERE pr.id = v_loja.provincia_id;
  SELECT p.full_name INTO v_gerente FROM public.profiles p WHERE p.id = v_loja.manager_id;

  SELECT COALESCE(jsonb_agg(jsonb_build_object(
           'product_id', i.product_id, 'nome', pd.name, 'sku', pd.sku,
           'quantity', i.quantity, 'reserved_quantity', i.reserved_quantity,
           'disponivel', GREATEST(i.quantity - i.reserved_quantity, 0),
           'low_stock_threshold', i.low_stock_threshold
         ) ORDER BY pd.name), '[]'::jsonb)
    INTO v_stock
    FROM public.inventory i
    JOIN public.products pd ON pd.id = i.product_id
   WHERE i.loja_id = p_loja_id;

  SELECT COALESCE(jsonb_agg(jsonb_build_object(
           'id', m.id, 'tipo', m.type, 'quantity', m.quantity,
           'previous_quantity', m.previous_quantity, 'new_quantity', m.new_quantity,
           'reference', m.reference, 'notes', m.notes, 'created_at', m.created_at,
           'produto', pd.name
         ) ORDER BY m.created_at DESC), '[]'::jsonb)
    INTO v_movs
    FROM (
      SELECT * FROM public.inventory_movements im
       WHERE im.loja_id = p_loja_id
       ORDER BY im.created_at DESC LIMIT 100
    ) m
    LEFT JOIN public.products pd ON pd.id = m.product_id;

  SELECT COALESCE(jsonb_agg(jsonb_build_object(
           'id', h.id, 'campo', h.campo, 'valor_anterior', h.valor_anterior,
           'valor_novo', h.valor_novo, 'nota', h.nota, 'created_at', h.created_at
         ) ORDER BY h.created_at DESC), '[]'::jsonb)
    INTO v_hist
    FROM (
      SELECT * FROM public.lojas_indicadores_hist lh
       WHERE lh.loja_id = p_loja_id
       ORDER BY lh.created_at DESC LIMIT 50
    ) h;

  SELECT COALESCE(sum(s.total_amount), 0) INTO v_vendas
    FROM public.sales s WHERE s.loja_id = p_loja_id AND s.status <> 'cancelled';

  SELECT COALESCE(sum(d.valor) FILTER (WHERE d.estado = 'paga' AND d.tipo = 'despesa'), 0),
         COALESCE(sum(d.valor) FILTER (WHERE d.estado = 'paga' AND d.tipo = 'investimento'), 0),
         COALESCE(sum(GREATEST(d.valor - public.despesa_coberto(d.id), 0))
                  FILTER (WHERE d.estado = 'pendente'), 0)
    INTO v_desp, v_inv, v_por_pagar
    FROM public.despesas d
   WHERE d.loja_id = p_loja_id AND d.estado <> 'anulada';

  SELECT COALESCE(sum(c.amount), 0) INTO v_comiss
    FROM public.sale_commissions c
    JOIN public.sales s ON s.id = c.sale_id
   WHERE s.loja_id = p_loja_id AND c.status = 'pending';

  RETURN jsonb_build_object(
    'loja', jsonb_build_object(
      'id', v_loja.id, 'codigo', v_loja.codigo, 'nome', v_loja.nome,
      'provincia_id', v_loja.provincia_id, 'provincia', v_prov,
      'manager_id', v_loja.manager_id, 'manager', v_gerente,
      'municipio', v_loja.municipio, 'endereco', v_loja.endereco,
      'telefone', v_loja.telefone,
      'responsavel_nome', v_loja.responsavel_nome,
      'responsavel_contacto', v_loja.responsavel_contacto,
      'estado_validacao', v_loja.estado_validacao,
      'motivo_rejeicao', v_loja.motivo_rejeicao,
      'validada_em', v_loja.validada_em,
      'is_active', v_loja.is_active, 'is_default', v_loja.is_default
    ),
    'stock', v_stock,
    'movimentos', v_movs,
    'caixa', public.resumo_caixa_loja(p_loja_id),
    'saldo', jsonb_build_object(
      'receitas', v_vendas,
      'despesas', v_desp,
      'investimento', v_inv,
      'pendentes', v_por_pagar + v_comiss,
      'por_pagar', v_por_pagar,
      'comissoes_pendentes', v_comiss,
      'saldo', v_vendas - (v_desp + v_inv + v_por_pagar + v_comiss)
    ),
    'historico', v_hist
  );
END;
$$;

-- ------------------------------------------- 8.0 FICHA PÚBLICA DA LOJA
-- Só campos institucionais (sem custos, vendas ou stock). Serve para o
-- cliente ver onde levanta a encomenda e para o histórico mostrar a loja.
CREATE OR REPLACE FUNCTION public.loja_publica(p_loja_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_res jsonb;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'É necessário iniciar sessão' USING ERRCODE = '28000';
  END IF;

  SELECT jsonb_build_object(
           'id', l.id, 'codigo', l.codigo, 'nome', l.nome,
           'provincia_id', l.provincia_id, 'provincia', pr.nome,
           'municipio', l.municipio, 'endereco', l.endereco,
           'telefone', l.telefone,
           'estado_validacao', l.estado_validacao,
           'is_active', l.is_active
         )
    INTO v_res
    FROM public.lojas l
    LEFT JOIN public.provincias pr ON pr.id = l.provincia_id
   WHERE l.id = p_loja_id;
  RETURN v_res;
END;
$$;

GRANT EXECUTE ON FUNCTION public.loja_publica(uuid) TO authenticated;

-- ------------------------------------------- 8.1 LISTA PARA GESTÃO DE LOJAS
CREATE OR REPLACE FUNCTION public.lojas_gestao(p_provincia_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_prov uuid;
  v_minha uuid := public.minha_loja();
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'É necessário iniciar sessão' USING ERRCODE = '28000';
  END IF;
  IF NOT (public.is_manager() OR public.is_store_seller()) THEN
    RAISE EXCEPTION 'Apenas a loja e a gestão consultam as lojas' USING ERRCODE = '42501';
  END IF;

  IF public.is_national() THEN
    v_prov := p_provincia_id;
  ELSE
    v_prov := public.my_province();
  END IF;

  RETURN COALESCE((
    SELECT jsonb_agg(jsonb_build_object(
             'id', l.id, 'codigo', l.codigo, 'nome', l.nome,
             'provincia_id', l.provincia_id, 'provincia', pr.nome,
             'manager_id', l.manager_id, 'manager', pf.full_name,
             'municipio', l.municipio, 'endereco', l.endereco,
             'telefone', l.telefone, 'nota', l.nota,
             'responsavel_nome', l.responsavel_nome,
             'responsavel_contacto', l.responsavel_contacto,
             'estado_validacao', l.estado_validacao,
             'motivo_rejeicao', l.motivo_rejeicao,
             'validada_em', l.validada_em,
             'is_default', l.is_default, 'is_active', l.is_active,
             'stock_unidades', COALESCE(st.unidades, 0),
             'vendas', COALESCE(vd.valor, 0),
             'vendas_count', COALESCE(vd.qtd, 0)
           ) ORDER BY pr.nome, l.is_default DESC, l.nome)
      FROM public.lojas l
      LEFT JOIN public.provincias pr ON pr.id = l.provincia_id
      LEFT JOIN public.profiles pf ON pf.id = l.manager_id
      LEFT JOIN (
        SELECT i.loja_id, SUM(i.quantity)::int AS unidades
          FROM public.inventory i WHERE i.loja_id IS NOT NULL GROUP BY 1
      ) st ON st.loja_id = l.id
      LEFT JOIN (
        SELECT s.loja_id, SUM(s.total_amount)::numeric AS valor, COUNT(*) AS qtd
          FROM public.sales s
         WHERE s.loja_id IS NOT NULL AND s.status <> 'cancelled'
         GROUP BY 1
      ) vd ON vd.loja_id = l.id
     WHERE (v_prov IS NULL OR l.provincia_id = v_prov)
       AND (public.is_manager() OR l.id = v_minha)
  ), '[]'::jsonb);
END;
$$;

GRANT EXECUTE ON FUNCTION public.lojas_gestao(uuid) TO authenticated;

-- ------------------------------------------- 9. PERMISSÕES
GRANT EXECUTE ON FUNCTION public.guardar_loja(
  text, text, uuid, uuid, text, text, text, boolean, uuid, text, text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.decidir_validacao_loja(uuid, text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.lojas_para_levantamento(uuid, jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.pode_operar_caixa(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.registar_movimento_caixa(uuid, text, numeric, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.resumo_caixa_loja(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.fechar_caixa_loja(uuid, numeric, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.loja_detalhe(uuid) TO authenticated;


-- ###########################################################################
-- ##  LOJAS: STOCK NACIONAL PARTILHADO E ESTADO ACTUAL DE VALIDAÇÃO
-- ###########################################################################

-- =============================================================================
--  0057 — LOJAS: STOCK NACIONAL PARTILHADO E ESTADO ACTUAL DE VALIDAÇÃO
-- =============================================================================
--  Regra de negócio actualizada:
--    * Só a Loja Luanda (LDA-01) e a Loja Uíge (UIG-01) estão validadas para
--      levantamento neste momento; as restantes lojas ficam «em análise».
--    * Todas as lojas validadas acedem a TODO o stock (stock nacional): a
--      disponibilidade para levantamento e a reserva deixam de depender do
--      inventário local da loja. A loja escolhida tem prioridade na reserva;
--      o restante sai das outras lojas com saldo.
--    * Ao entregar/levantar ou cancelar, a baixa/libertação é feita nas lojas
--      onde a encomenda reservou (movimentos `reservation` da referência).
--    * `loja_detalhe()` passa a devolver também `stock_nacional`.
--
--  Reaplicável: só CREATE OR REPLACE FUNCTION + UPDATE de dados.
-- =============================================================================

-- ------------------------------------------- 0. ESTADO DAS LOJAS
-- Só Luanda e Uíge validadas; as restantes em análise. (As lojas continuam
-- activas; a validação é que controla a oferta de levantamento.)
UPDATE public.lojas
   SET estado_validacao = 'validada',
       motivo_rejeicao = NULL,
       validada_em = COALESCE(validada_em, now())
 WHERE codigo IN ('LDA-01', 'UIG-01');

UPDATE public.lojas
   SET estado_validacao = 'em_analise',
       motivo_rejeicao = NULL
 WHERE codigo NOT IN ('LDA-01', 'UIG-01')
   AND estado_validacao <> 'em_analise';

-- ------------------------------------------- 4. LOJAS PARA LEVANTAMENTO (0057)
CREATE OR REPLACE FUNCTION public.lojas_para_levantamento(
  p_provincia_id uuid DEFAULT NULL,
  p_itens        jsonb DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_prov     uuid := COALESCE(p_provincia_id, public.my_province());
  v_prov_nome text;
  v_itens    jsonb := CASE WHEN p_itens IS NULL OR jsonb_typeof(p_itens) <> 'array'
                           THEN '[]'::jsonb ELSE p_itens END;
  v_lojas    jsonb;
  v_msg      text := 'De momento, não existe uma loja autorizada com disponibilidade para levantamento nesta localização. Seleccione outra modalidade de entrega.';
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'É necessário iniciar sessão' USING ERRCODE = '28000';
  END IF;

  IF v_prov IS NULL THEN
    RETURN jsonb_build_object(
      'provincia_id', NULL, 'provincia', NULL, 'disponivel', false,
      'lojas', '[]'::jsonb, 'mensagem', v_msg);
  END IF;

  SELECT pr.nome INTO v_prov_nome FROM public.provincias pr WHERE pr.id = v_prov;

  SELECT COALESCE(jsonb_agg(
           jsonb_build_object(
             'id', l.id, 'codigo', l.codigo, 'nome', l.nome,
             'provincia_id', l.provincia_id, 'provincia', v_prov_nome,
             'municipio', l.municipio, 'endereco', l.endereco,
             'telefone', l.telefone, 'responsavel_nome', l.responsavel_nome,
             'responsavel_contacto', l.responsavel_contacto,
             'is_default', l.is_default
           ) ORDER BY l.is_default DESC, l.nome
         ), '[]'::jsonb)
    INTO v_lojas
    FROM public.lojas l
   WHERE l.provincia_id = v_prov
     AND l.estado_validacao = 'validada'
     AND l.is_active
     AND NOT EXISTS (
       SELECT 1
         FROM jsonb_array_elements(v_itens) it
        WHERE COALESCE((it->>'quantity')::int, 0) > 0
          AND (
            SELECT COALESCE(SUM(i.quantity - i.reserved_quantity), 0)
              FROM public.inventory i
              JOIN public.products pd ON pd.id = i.product_id
             WHERE i.product_id = (it->>'product_id')::uuid
               AND (pd.provincia_id IS NULL OR pd.provincia_id = l.provincia_id)
          ) < COALESCE((it->>'quantity')::int, 0)
     );

  RETURN jsonb_build_object(
    'provincia_id', v_prov,
    'provincia', v_prov_nome,
    'disponivel', jsonb_array_length(v_lojas) > 0,
    'lojas', v_lojas,
    'mensagem', CASE WHEN jsonb_array_length(v_lojas) = 0 THEN v_msg ELSE NULL END
  );
END;
$$;

-- ------------------------------------------- 5. PLACE_ORDER (0057)
CREATE OR REPLACE FUNCTION public.place_order(
  p_items                     jsonb,
  p_delivery_method           text DEFAULT 'pickup',
  p_delivery_address          text DEFAULT NULL,
  p_contact_phone             text DEFAULT NULL,
  p_notes                     text DEFAULT NULL,
  p_client_ref                text DEFAULT NULL,
  p_delivery_provincia_id     uuid DEFAULT NULL,
  p_delivery_municipio        text DEFAULT NULL,
  p_delivery_bairro           text DEFAULT NULL,
  p_delivery_rua              text DEFAULT NULL,
  p_delivery_ponto_referencia text DEFAULT NULL,
  p_tipo_conta                text DEFAULT NULL,
  p_pickup_store_id           uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_uid          uuid := auth.uid();
  v_order_id     uuid;
  v_ref          text;
  v_codigo       text;
  v_item         jsonb;
  v_prod         record;
  v_inv          record;
  v_prov         uuid;
  v_destino      uuid;
  v_loja         uuid;
  v_loja_nome    text;
  v_qty          int;
  v_usar         int;
  v_falta        int;
  v_price        numeric(12,2);
  v_total        numeric(12,2) := 0;
  v_taxa         numeric(12,2) := 0;
  v_pendente     boolean := false;
  v_endereco     text;
  v_existing     public.orders;
  v_tipo         text;
  v_rev          uuid;
  v_min_unidades int := 10;
  v_unidades     int := 0;
  v_msg_loja     text := 'De momento, não existe uma loja autorizada com disponibilidade para levantamento nesta localização. Seleccione outra modalidade de entrega.';
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'É necessário iniciar sessão' USING ERRCODE = '28000';
  END IF;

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

    -- A taxa de entrega NUNCA é calculada automaticamente: fica pendente até
    -- o gestor definir o valor e a descrição do que é cobrado.
    v_taxa := 0;
    v_pendente := true;

    -- Loja de apoio à reserva de stock (principal da província de entrega).
    SELECT l.id, l.nome INTO v_loja, v_loja_nome
      FROM public.lojas l
     WHERE l.provincia_id = v_prov AND l.is_active
     ORDER BY l.is_default DESC, l.created_at
     LIMIT 1;
  ELSE
    -- LEVANTAMENTO: província escolhida pelo cliente, loja validada + activa
    -- + com stock. Nunca se confia só no browser: tudo é reconfirmado aqui.
    IF p_pickup_store_id IS NOT NULL THEN
      SELECT l.id, l.nome, l.provincia_id
        INTO v_loja, v_loja_nome, v_prov
        FROM public.lojas l
       WHERE l.id = p_pickup_store_id
         AND l.is_active
         AND l.estado_validacao = 'validada'
       FOR SHARE;
      IF NOT FOUND THEN
        RAISE EXCEPTION '%', v_msg_loja USING ERRCODE = '22023';
      END IF;
    ELSE
      -- Compatibilidade: sem loja indicada, usa a loja principal validada da
      -- província do cliente (se existir e estiver operacional).
      v_prov := public.my_province();
      SELECT l.id, l.nome INTO v_loja, v_loja_nome
        FROM public.lojas l
       WHERE l.provincia_id = v_prov
         AND l.is_active
         AND l.estado_validacao = 'validada'
       ORDER BY l.is_default DESC, l.created_at
       LIMIT 1;
      IF v_loja IS NULL THEN
        RAISE EXCEPTION '%', v_msg_loja USING ERRCODE = '22023';
      END IF;
    END IF;
    v_destino := v_prov;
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
        'pickup_store_id', v_existing.pickup_store_id,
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
    NULLIF(btrim(p_delivery_ponto_referencia), ''),
    CASE WHEN p_delivery_method = 'pickup' THEN v_loja ELSE NULL END,
    v_tipo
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
      RAISE EXCEPTION 'O produto % não está disponível nesta localização', v_prod.name
        USING ERRCODE = '42501';
    END IF;

    IF v_tipo = 'revendedor' THEN
      v_price := public.preco_revenda_escrito(v_prod.id);
      IF v_price IS NULL THEN
        RAISE EXCEPTION 'O produto % não tem preço de revenda definido', v_prod.name
          USING ERRCODE = '22023';
      END IF;
    ELSE
      v_price := public.preco_efetivo(v_prod.id, v_prov);
    END IF;

    -- 0057: TODO o stock é nacional. A loja da encomenda (de retirada ou de
    -- apoio à entrega) tem prioridade, mas se não tiver saldo suficiente a
    -- reserva continua nas outras lojas com stock. As linhas são bloqueadas
    -- antes de somar: nunca se reserva mais do que existe.
    PERFORM 1
      FROM public.inventory i
     WHERE i.product_id = v_prod.id
     ORDER BY i.id
     FOR UPDATE;

    v_falta := v_qty;
    FOR v_inv IN
      SELECT i.id, i.loja_id, i.provincia_id, i.quantity, i.reserved_quantity
        FROM public.inventory i
       WHERE i.product_id = v_prod.id
         AND (i.quantity - i.reserved_quantity) > 0
       ORDER BY CASE
         WHEN v_loja IS NOT NULL AND i.loja_id = v_loja THEN 0
         WHEN i.provincia_id IS NOT DISTINCT FROM v_prov THEN 1
         ELSE 2
       END, i.updated_at DESC, i.id
    LOOP
      EXIT WHEN v_falta <= 0;
      v_usar := LEAST(v_falta, v_inv.quantity - v_inv.reserved_quantity);

      UPDATE public.inventory i
         SET reserved_quantity = i.reserved_quantity + v_usar, updated_at = now()
       WHERE i.id = v_inv.id;

      INSERT INTO public.inventory_movements (
        product_id, provincia_id, loja_id, type, quantity, previous_quantity,
        new_quantity, reference, notes, created_by
      )
      VALUES (
        v_prod.id, v_inv.provincia_id, v_inv.loja_id, 'reservation', v_usar,
        v_inv.reserved_quantity, v_inv.reserved_quantity + v_usar, v_ref,
        format('Reserva da encomenda %s', v_codigo), v_uid
      );

      v_falta := v_falta - v_usar;
    END LOOP;

    IF v_falta > 0 THEN
      RAISE EXCEPTION 'Stock insuficiente para %', v_prod.name USING ERRCODE = '22023';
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

  INSERT INTO public.order_status_history
    (order_id, status, previous_status, changed_by, notes, detalhe)
  VALUES (
    v_order_id, 'pending', NULL, v_uid,
    CASE WHEN v_tipo = 'revendedor' THEN 'Encomenda de revenda criada' ELSE 'Encomenda criada' END,
    jsonb_build_object(
      'modalidade', p_delivery_method,
      'tracking_code', v_codigo,
      'taxa_pendente', v_pendente,
      'tipo_conta', v_tipo,
      'pickup_store_id', CASE WHEN p_delivery_method = 'pickup' THEN v_loja ELSE NULL END,
      'pickup_store_nome', CASE WHEN p_delivery_method = 'pickup' THEN v_loja_nome ELSE NULL END,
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
    'pickup_store_id', CASE WHEN p_delivery_method = 'pickup' THEN v_loja ELSE NULL END,
    'pickup_store_nome', CASE WHEN p_delivery_method = 'pickup' THEN v_loja_nome ELSE NULL END,
    'pickup_provincia_id', CASE WHEN p_delivery_method = 'pickup' THEN v_prov ELSE NULL END,
    'duplicated', false
  );
END;
$$;

-- ------------------------------------------- 6. UPDATE_ORDER_STATUS (0057)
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
  v_res              record;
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

  IF v_sou_cliente THEN
    IF v_to <> 'cancelled' THEN
      RAISE EXCEPTION
        'O estado da encomenda é controlado pela gestão INUKA. Use «Confirmo que recebi» quando a encomenda estiver entregue.'
        USING ERRCODE = '42501';
    END IF;
    IF v_from NOT IN ('pending', 'confirmed', 'preparing', 'ready_pickup') THEN
      RAISE EXCEPTION 'Esta encomenda já não pode ser cancelada pelo cliente'
        USING ERRCODE = '42501';
    END IF;
    p_carrier := NULL;
    p_shipping_reference := NULL;
    p_internal_notes := NULL;
  ELSE
    IF NOT (
      public.is_manager()
      OR (public.is_store_seller() AND v_order.loja_id = public.minha_loja())
      OR COALESCE(v_order.seller_id = auth.uid(), false)
    ) THEN
      RAISE EXCEPTION 'Sem permissão para alterar esta encomenda' USING ERRCODE = '42501';
    END IF;
    IF v_order.provincia_id IS NOT NULL AND NOT public.can_see_province(v_order.provincia_id) THEN
      RAISE EXCEPTION 'Encomenda de outra província' USING ERRCODE = '42501';
    END IF;
  END IF;

  -- Mesmo estado: resposta ao solicitante (0054), sem transição.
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

  IF v_to IN ('picked_up', 'shipped', 'in_transit', 'arrived') THEN
    RAISE EXCEPTION 'O estado «%» foi descontinuado. Use «Em entrega» ou «Entregue».', v_to
      USING ERRCODE = '22023';
  END IF;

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
  -- 0057: a reserva pode estar em qualquer loja (stock nacional). A saída ou
  -- a libertação acontece exactamente nas lojas onde esta encomenda reservou,
  -- lidas dos movimentos `reservation` da sua referência. Encomendas antigas
  -- (sem movimento de reserva) mantêm a regra anterior.
  IF v_atravessa_entrega OR v_to = 'cancelled' THEN
    IF EXISTS (
      SELECT 1 FROM public.inventory_movements im
       WHERE im.reference = v_order.reference AND im.type = 'reservation'
    ) THEN
      FOR v_res IN
        SELECT im.product_id, im.loja_id, SUM(im.quantity)::int AS qty
          FROM public.inventory_movements im
         WHERE im.reference = v_order.reference AND im.type = 'reservation'
         GROUP BY im.product_id, im.loja_id
         ORDER BY im.product_id, im.loja_id
      LOOP
        SELECT i.id, i.loja_id, i.provincia_id, i.quantity, i.reserved_quantity
          INTO v_alvo
          FROM public.inventory i
         WHERE i.product_id = v_res.product_id
           AND i.loja_id IS NOT DISTINCT FROM v_res.loja_id
         FOR UPDATE;

        IF v_alvo.id IS NULL THEN
          CONTINUE;
        END IF;

        IF v_atravessa_entrega THEN
          UPDATE public.inventory i
             SET quantity = GREATEST(i.quantity - v_res.qty, 0),
                 reserved_quantity = GREATEST(i.reserved_quantity - v_res.qty, 0),
                 updated_at = now()
           WHERE i.id = v_alvo.id;

          INSERT INTO public.inventory_movements (
            product_id, provincia_id, loja_id, type, quantity, previous_quantity,
            new_quantity, reference, notes, created_by
          )
          VALUES (
            v_res.product_id, v_alvo.provincia_id, v_alvo.loja_id, 'out',
            v_res.qty,
            v_alvo.quantity,
            GREATEST(v_alvo.quantity - v_res.qty, 0),
            v_order.reference,
            CASE WHEN v_order.delivery_method = 'pickup'
                 THEN 'Encomenda levantada na loja'
                 ELSE 'Encomenda entregue' END,
            auth.uid()
          );
        ELSE
          UPDATE public.inventory i
             SET reserved_quantity = GREATEST(i.reserved_quantity - v_res.qty, 0),
                 updated_at = now()
           WHERE i.id = v_alvo.id;

          INSERT INTO public.inventory_movements (
            product_id, provincia_id, loja_id, type, quantity, previous_quantity,
            new_quantity, reference, notes, created_by
          )
          VALUES (
            v_res.product_id, v_alvo.provincia_id, v_alvo.loja_id, 'release',
            v_res.qty,
            v_alvo.reserved_quantity,
            GREATEST(v_alvo.reserved_quantity - v_res.qty, 0),
            v_order.reference,
            'Reserva libertada — encomenda cancelada',
            auth.uid()
          );
        END IF;
      END LOOP;
    ELSE
      FOR v_item IN
        SELECT oi.product_id, oi.quantity FROM public.order_items oi WHERE oi.order_id = v_order.id
      LOOP
        SELECT i.id, i.loja_id, i.provincia_id, i.quantity, i.reserved_quantity
          INTO v_alvo
          FROM public.inventory i
         WHERE i.product_id = v_item.product_id
           AND (
             (v_order.loja_id IS NOT NULL AND i.loja_id = v_order.loja_id)
             OR (i.provincia_id IS NOT DISTINCT FROM v_order.provincia_id)
             OR (i.provincia_id IS NULL)
           )
         ORDER BY CASE
           WHEN v_order.loja_id IS NOT NULL AND i.loja_id = v_order.loja_id THEN 0
           WHEN i.provincia_id IS NOT DISTINCT FROM v_order.provincia_id THEN 1
           ELSE 2
         END, i.updated_at DESC
         LIMIT 1
         FOR UPDATE;

        IF v_alvo.id IS NULL THEN
          CONTINUE;
        END IF;

        IF v_atravessa_entrega THEN
          UPDATE public.inventory i
             SET quantity = GREATEST(i.quantity - v_item.quantity, 0),
                 reserved_quantity = GREATEST(i.reserved_quantity - v_item.quantity, 0),
                 updated_at = now()
           WHERE i.id = v_alvo.id;

          INSERT INTO public.inventory_movements (
            product_id, provincia_id, loja_id, type, quantity, previous_quantity,
            new_quantity, reference, notes, created_by
          )
          VALUES (
            v_item.product_id, v_alvo.provincia_id, v_alvo.loja_id, 'out',
            v_item.quantity,
            v_alvo.quantity,
            GREATEST(v_alvo.quantity - v_item.quantity, 0),
            v_order.reference,
            CASE WHEN v_order.delivery_method = 'pickup'
                 THEN 'Encomenda levantada na loja'
                 ELSE 'Encomenda entregue' END,
            auth.uid()
          );
        ELSE
          UPDATE public.inventory i
             SET reserved_quantity = GREATEST(i.reserved_quantity - v_item.quantity, 0),
                 updated_at = now()
           WHERE i.id = v_alvo.id;

          INSERT INTO public.inventory_movements (
            product_id, provincia_id, loja_id, type, quantity, previous_quantity,
            new_quantity, reference, notes, created_by
          )
          VALUES (
            v_item.product_id, v_alvo.provincia_id, v_alvo.loja_id, 'release',
            v_item.quantity,
            v_alvo.reserved_quantity,
            GREATEST(v_alvo.reserved_quantity - v_item.quantity, 0),
            v_order.reference,
            'Reserva libertada — encomenda cancelada',
            auth.uid()
          );
        END IF;
      END LOOP;
    END IF;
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

-- ------------------------------------------- 8. DETALHE DA LOJA (0057)
CREATE OR REPLACE FUNCTION public.loja_detalhe(p_loja_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_loja     public.lojas;
  v_prov     text;
  v_gerente  text;
  v_stock    jsonb;
  v_stock_nac jsonb;
  v_movs     jsonb;
  v_hist     jsonb;
  v_vendas   numeric := 0;
  v_desp     numeric := 0;
  v_inv      numeric := 0;
  v_por_pagar numeric := 0;
  v_comiss   numeric := 0;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'É necessário iniciar sessão' USING ERRCODE = '28000';
  END IF;

  SELECT * INTO v_loja FROM public.lojas WHERE id = p_loja_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Loja inexistente' USING ERRCODE = 'P0002';
  END IF;

  IF NOT (
    public.can_manage_loja(p_loja_id)
    OR (public.is_store_seller() AND p_loja_id = public.minha_loja())
    OR public.pode_editar_loja(p_loja_id)
    OR public.is_owner()
  ) THEN
    RAISE EXCEPTION 'Sem permissão para consultar esta loja' USING ERRCODE = '42501';
  END IF;

  SELECT pr.nome INTO v_prov FROM public.provincias pr WHERE pr.id = v_loja.provincia_id;
  SELECT p.full_name INTO v_gerente FROM public.profiles p WHERE p.id = v_loja.manager_id;

  SELECT COALESCE(jsonb_agg(jsonb_build_object(
           'product_id', i.product_id, 'nome', pd.name, 'sku', pd.sku,
           'quantity', i.quantity, 'reserved_quantity', i.reserved_quantity,
           'disponivel', GREATEST(i.quantity - i.reserved_quantity, 0),
           'low_stock_threshold', i.low_stock_threshold
         ) ORDER BY pd.name), '[]'::jsonb)
    INTO v_stock
    FROM public.inventory i
    JOIN public.products pd ON pd.id = i.product_id
   WHERE i.loja_id = p_loja_id;

  SELECT COALESCE(jsonb_agg(jsonb_build_object(
           'product_id', t.product_id, 'nome', pd.name, 'sku', pd.sku,
           'quantity', t.quantity, 'reserved_quantity', t.reserved,
           'disponivel', GREATEST(t.quantity - t.reserved, 0),
           'por_loja', t.lojas
         ) ORDER BY pd.name), '[]'::jsonb)
    INTO v_stock_nac
    FROM (
      SELECT i.product_id,
             SUM(i.quantity)::int AS quantity,
             SUM(i.reserved_quantity)::int AS reserved,
             jsonb_agg(jsonb_build_object(
               'loja_id', i.loja_id, 'codigo', l.codigo, 'nome', l.nome,
               'quantity', i.quantity, 'reserved_quantity', i.reserved_quantity,
               'disponivel', GREATEST(i.quantity - i.reserved_quantity, 0)
             ) ORDER BY l.nome) AS lojas
        FROM public.inventory i
        LEFT JOIN public.lojas l ON l.id = i.loja_id
       GROUP BY i.product_id
    ) t
    JOIN public.products pd ON pd.id = t.product_id;

  SELECT COALESCE(jsonb_agg(jsonb_build_object(
           'id', m.id, 'tipo', m.type, 'quantity', m.quantity,
           'previous_quantity', m.previous_quantity, 'new_quantity', m.new_quantity,
           'reference', m.reference, 'notes', m.notes, 'created_at', m.created_at,
           'produto', pd.name
         ) ORDER BY m.created_at DESC), '[]'::jsonb)
    INTO v_movs
    FROM (
      SELECT * FROM public.inventory_movements im
       WHERE im.loja_id = p_loja_id
       ORDER BY im.created_at DESC LIMIT 100
    ) m
    LEFT JOIN public.products pd ON pd.id = m.product_id;

  SELECT COALESCE(jsonb_agg(jsonb_build_object(
           'id', h.id, 'campo', h.campo, 'valor_anterior', h.valor_anterior,
           'valor_novo', h.valor_novo, 'nota', h.nota, 'created_at', h.created_at
         ) ORDER BY h.created_at DESC), '[]'::jsonb)
    INTO v_hist
    FROM (
      SELECT * FROM public.lojas_indicadores_hist lh
       WHERE lh.loja_id = p_loja_id
       ORDER BY lh.created_at DESC LIMIT 50
    ) h;

  SELECT COALESCE(sum(s.total_amount), 0) INTO v_vendas
    FROM public.sales s WHERE s.loja_id = p_loja_id AND s.status <> 'cancelled';

  SELECT COALESCE(sum(d.valor) FILTER (WHERE d.estado = 'paga' AND d.tipo = 'despesa'), 0),
         COALESCE(sum(d.valor) FILTER (WHERE d.estado = 'paga' AND d.tipo = 'investimento'), 0),
         COALESCE(sum(GREATEST(d.valor - public.despesa_coberto(d.id), 0))
                  FILTER (WHERE d.estado = 'pendente'), 0)
    INTO v_desp, v_inv, v_por_pagar
    FROM public.despesas d
   WHERE d.loja_id = p_loja_id AND d.estado <> 'anulada';

  SELECT COALESCE(sum(c.amount), 0) INTO v_comiss
    FROM public.sale_commissions c
    JOIN public.sales s ON s.id = c.sale_id
   WHERE s.loja_id = p_loja_id AND c.status = 'pending';

  RETURN jsonb_build_object(
    'loja', jsonb_build_object(
      'id', v_loja.id, 'codigo', v_loja.codigo, 'nome', v_loja.nome,
      'provincia_id', v_loja.provincia_id, 'provincia', v_prov,
      'manager_id', v_loja.manager_id, 'manager', v_gerente,
      'municipio', v_loja.municipio, 'endereco', v_loja.endereco,
      'telefone', v_loja.telefone,
      'responsavel_nome', v_loja.responsavel_nome,
      'responsavel_contacto', v_loja.responsavel_contacto,
      'estado_validacao', v_loja.estado_validacao,
      'motivo_rejeicao', v_loja.motivo_rejeicao,
      'validada_em', v_loja.validada_em,
      'is_active', v_loja.is_active, 'is_default', v_loja.is_default
    ),
    'stock', v_stock,
    'stock_nacional', v_stock_nac,
    'movimentos', v_movs,
    'caixa', public.resumo_caixa_loja(p_loja_id),
    'saldo', jsonb_build_object(
      'receitas', v_vendas,
      'despesas', v_desp,
      'investimento', v_inv,
      'pendentes', v_por_pagar + v_comiss,
      'por_pagar', v_por_pagar,
      'comissoes_pendentes', v_comiss,
      'saldo', v_vendas - (v_desp + v_inv + v_por_pagar + v_comiss)
    ),
    'historico', v_hist
  );
END;
$$;

-- ------------------------------------------- GRANTs
GRANT EXECUTE ON FUNCTION public.lojas_para_levantamento(uuid, jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.place_order(
  jsonb, text, text, text, text, text, uuid, text, text, text, text, text, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.update_order_status(
  uuid, public.order_status, text, text, text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.loja_detalhe(uuid) TO authenticated;


-- ###########################################################################
-- ##  POLÍTICAS DE STORAGE REPOSTAS (FOTOGRAFIAS, AVATARES, ANEXOS)
-- ###########################################################################

-- =============================================================================
-- 0058 — POLÍTICAS DE STORAGE REPOSTAS (fotografias de produto, avatares, etc.)
-- =============================================================================
-- PROBLEMA
-- A 0002_rls.sql tem os `DROP POLICY` de `storage.objects` FORA do bloco DO e os
-- `CREATE POLICY` DENTRO. O gerador do REPARAR_RLS.sql extrai apenas instruções
-- de topo: apanhava os DROP e não apanhava os CREATE. Quem correu
-- `supabase/REPARAR_RLS.sql` ficou sem políticas de escrita nos buckets
-- `product-images`, `avatars`, `post-attachments` e `message-attachments`.
-- Sintoma na aplicação: ao acrescentar uma fotografia a um produto (Gerente →
-- Produtos e stock → Fotos) aparecia
--   «new row violates row-level security policy»
-- porque a escrita em `storage.objects` passou a ser recusada a todos.
--
-- O QUE ESTA MIGRAÇÃO FAZ
-- Recria, no topo (fora de blocos DO), as políticas dos quatro buckets — iguais
-- às da 0002 — para que fiquem registadas e o REPARAR_RLS.sql as volte a incluir.
-- Não apaga dados nem altera ficheiros já guardados. É idempotente.
-- =============================================================================

INSERT INTO storage.buckets (id, name, public)
VALUES
  ('product-images',      'product-images',      true),
  ('avatars',             'avatars',             true),
  ('post-attachments',    'post-attachments',    true),
  ('message-attachments', 'message-attachments', false)
ON CONFLICT (id) DO NOTHING;

-- -----------------------------------------------------------------------------
-- Fotografias de produto: leitura pública, escrita da gestão
-- -----------------------------------------------------------------------------
DROP POLICY IF EXISTS "inuka_product_images_read" ON storage.objects;
CREATE POLICY "inuka_product_images_read" ON storage.objects
  FOR SELECT TO anon, authenticated
  USING (bucket_id = 'product-images');

DROP POLICY IF EXISTS "inuka_product_images_write" ON storage.objects;
CREATE POLICY "inuka_product_images_write" ON storage.objects
  FOR ALL TO authenticated
  USING (bucket_id = 'product-images' AND public.is_manager())
  WITH CHECK (bucket_id = 'product-images' AND public.is_manager());

-- -----------------------------------------------------------------------------
-- Avatares: leitura pública, escrita na própria pasta ou pela gestão
-- -----------------------------------------------------------------------------
DROP POLICY IF EXISTS "inuka_avatars_read" ON storage.objects;
CREATE POLICY "inuka_avatars_read" ON storage.objects
  FOR SELECT TO anon, authenticated
  USING (bucket_id = 'avatars');

DROP POLICY IF EXISTS "inuka_avatars_write" ON storage.objects;
CREATE POLICY "inuka_avatars_write" ON storage.objects
  FOR ALL TO authenticated
  USING (
    bucket_id = 'avatars'
    AND ((storage.foldername(name))[1] = auth.uid()::text OR public.is_manager())
  )
  WITH CHECK (
    bucket_id = 'avatars'
    AND ((storage.foldername(name))[1] = auth.uid()::text OR public.is_manager())
  );

-- -----------------------------------------------------------------------------
-- Anexos de publicações: leitura pública, escrita da gestão
-- -----------------------------------------------------------------------------
DROP POLICY IF EXISTS "inuka_post_attachments_read" ON storage.objects;
CREATE POLICY "inuka_post_attachments_read" ON storage.objects
  FOR SELECT TO anon, authenticated
  USING (bucket_id = 'post-attachments');

DROP POLICY IF EXISTS "inuka_post_attachments_write" ON storage.objects;
CREATE POLICY "inuka_post_attachments_write" ON storage.objects
  FOR ALL TO authenticated
  USING (bucket_id = 'post-attachments' AND public.is_manager())
  WITH CHECK (bucket_id = 'post-attachments' AND public.is_manager());

-- -----------------------------------------------------------------------------
-- Anexos de conversa: só membros da conversa indicada na pasta
-- -----------------------------------------------------------------------------
DROP POLICY IF EXISTS "inuka_msg_attachments_read" ON storage.objects;
CREATE POLICY "inuka_msg_attachments_read" ON storage.objects
  FOR SELECT TO authenticated
  USING (
    bucket_id = 'message-attachments'
    AND (
      public.is_manager()
      OR public.is_conversation_member(((storage.foldername(name))[1])::uuid)
    )
  );

DROP POLICY IF EXISTS "inuka_msg_attachments_write" ON storage.objects;
CREATE POLICY "inuka_msg_attachments_write" ON storage.objects
  FOR INSERT TO authenticated
  WITH CHECK (
    bucket_id = 'message-attachments'
    AND public.is_conversation_member(((storage.foldername(name))[1])::uuid)
  );


-- ###########################################################################
-- ##  ESTATÍSTICAS E VISITAS DO SITE (ANALYTICS INTERNO ANÓNIMO)
-- ###########################################################################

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


-- ###########################################################################
-- ##  KITS DE REVENDA INUKA BUSINESS PARTNERS 2027
-- ###########################################################################

-- =============================================================================
--  0060 — KITS DE REVENDA INUKA BUSINESS PARTNERS 2027
-- =============================================================================
--  O QUE ENTRA
--    1. `revenda_kits` — os cinco kits oficiais, com os valores da tabela
--       comercial 2027 (custo INUKA, preço ao revendedor, venda final
--       potencial e lucros). Valores internos só para a gestão.
--    2. `revenda_kit_componentes` — composição de cada kit por categoria
--       (creme, classic, exclusive, signature, óleo capilar, óleo de estrias,
--       miniaturas) e quantidade.
--    3. Selecção aleatória de referências reais, activas e com stock, dentro
--       da categoria certa, sem repetir enquanto houver alternativas.
--    4. Encomenda do kit pela mesma `orders` / `place_order`: o preço do kit
--       fica congelado, as referências escolhidas ficam em `order_items`, o
--       stock é reservado como em qualquer encomenda e libertado/baixado pelo
--       fluxo logístico existente.
--    5. RPCs de leitura: catálogo e selecção (sem custos internos) para o
--       revendedor; gestão completa (custos, margens, vendas, stock para
--       montagem e referências por encomenda) apenas para a gestão.
--
--  NÃO CRIA UM CATÁLOGO PARALELO: os kits são uma secção nova por cima do
--  catálogo individual existente, que continua intacto.
--
--  Idempotente. Pode correr mais do que uma vez.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. OS CINCO KITS OFICIAIS
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.revenda_kits (
  id                uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  slug              text NOT NULL UNIQUE,
  ordem             int  NOT NULL,
  nome              text NOT NULL,
  nivel             text NOT NULL,
  total_unidades    int  NOT NULL CHECK (total_unidades > 0),
  custo_inukha      numeric(14,2) NOT NULL CHECK (custo_inukha >= 0),
  preco_revendedor  numeric(14,2) NOT NULL CHECK (preco_revendedor >= 0),
  venda_final       numeric(14,2) NOT NULL CHECK (venda_final >= 0),
  lucro_inukha      numeric(14,2) NOT NULL,
  lucro_revendedor  numeric(14,2) NOT NULL,
  ativo             boolean NOT NULL DEFAULT true,
  created_at        timestamptz NOT NULL DEFAULT now(),
  updated_at        timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT revenda_kits_lucro_inukha_ok CHECK (lucro_inukha = preco_revendedor - custo_inukha),
  CONSTRAINT revenda_kits_lucro_revendedor_ok CHECK (lucro_revendedor = venda_final - preco_revendedor)
);

CREATE INDEX IF NOT EXISTS revenda_kits_ordem_idx ON public.revenda_kits (ordem);

CREATE TABLE IF NOT EXISTS public.revenda_kit_componentes (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  kit_id         uuid NOT NULL REFERENCES public.revenda_kits(id) ON DELETE CASCADE,
  ordem          int  NOT NULL,
  categoria      text NOT NULL CHECK (categoria IN (
                   'creme', 'classic', 'exclusive', 'signature',
                   'oleo_capilar', 'oleo_estrias', 'miniaturas'
                 )),
  rotulo         text NOT NULL,
  rotulo_plural  text NOT NULL,
  quantidade     int  NOT NULL CHECK (quantidade > 0),
  UNIQUE (kit_id, categoria)
);

CREATE INDEX IF NOT EXISTS revenda_kit_componentes_kit_idx
  ON public.revenda_kit_componentes (kit_id, ordem);

-- Os valores são actualizados a cada execução para a tabela oficial 2027.
INSERT INTO public.revenda_kits
  (slug, ordem, nome, nivel, total_unidades, custo_inukha, preco_revendedor,
   venda_final, lucro_inukha, lucro_revendedor, ativo)
VALUES
  ('small-partner',          1, 'SMALL PARTNER',          'Nível 1',  5,  28656,  45828,  63000,  17172,  17172, true),
  ('medium-partner',         2, 'MEDIUM PARTNER',         'Nível 2', 12,  79369, 120686, 162000,  41317,  41314, true),
  ('large-partner',          3, 'LARGE PARTNER',          'Nível 3', 20, 139082, 210044, 281000,  70962,  70956, true),
  ('junior-online-partner',  4, 'JUNIOR ONLINE PARTNER',  'Nível 4', 26, 193263, 292632, 392000,  99369,  99368, true),
  ('senior-online-partner',  5, 'SENIOR ONLINE PARTNER',  'Nível 5', 41, 323094, 484048, 645000, 160954, 160952, true)
ON CONFLICT (slug) DO UPDATE SET
  ordem            = EXCLUDED.ordem,
  nome             = EXCLUDED.nome,
  nivel            = EXCLUDED.nivel,
  total_unidades   = EXCLUDED.total_unidades,
  custo_inukha     = EXCLUDED.custo_inukha,
  preco_revendedor = EXCLUDED.preco_revendedor,
  venda_final      = EXCLUDED.venda_final,
  lucro_inukha     = EXCLUDED.lucro_inukha,
  lucro_revendedor = EXCLUDED.lucro_revendedor,
  ativo            = EXCLUDED.ativo,
  updated_at       = now();

-- Composição oficial. Apaga e repõe apenas as linhas dos cinco kits.
DELETE FROM public.revenda_kit_componentes
 WHERE kit_id IN (
   SELECT id FROM public.revenda_kits
    WHERE slug IN ('small-partner', 'medium-partner', 'large-partner',
                   'junior-online-partner', 'senior-online-partner')
 );

INSERT INTO public.revenda_kit_componentes
  (kit_id, ordem, categoria, rotulo, rotulo_plural, quantidade)
SELECT k.id, c.ordem, c.categoria, c.rotulo, c.rotulo_plural, c.quantidade
FROM (VALUES
  -- SMALL PARTNER: 5 unidades
  ('small-partner', 1, 'creme',        'Creme',          'Cremes',            1),
  ('small-partner', 2, 'classic',      'Perfume Classic','Perfumes Classic',  2),
  ('small-partner', 3, 'miniaturas',   'Miniatura',      'Miniaturas',        2),
  -- MEDIUM PARTNER: 12 unidades
  ('medium-partner', 1, 'creme',       'Creme',          'Cremes',            2),
  ('medium-partner', 2, 'classic',     'Perfume Classic','Perfumes Classic',  4),
  ('medium-partner', 3, 'exclusive',   'Perfume Exclusive','Perfumes Exclusive',1),
  ('medium-partner', 4, 'oleo_capilar','Óleo capilar',   'Óleos capilares',   1),
  ('medium-partner', 5, 'miniaturas',  'Miniatura',      'Miniaturas',        4),
  -- LARGE PARTNER: 20 unidades
  ('large-partner', 1, 'creme',        'Creme',          'Cremes',            4),
  ('large-partner', 2, 'classic',      'Perfume Classic','Perfumes Classic',  6),
  ('large-partner', 3, 'exclusive',    'Perfume Exclusive','Perfumes Exclusive',2),
  ('large-partner', 4, 'oleo_capilar', 'Óleo capilar',   'Óleos capilares',   1),
  ('large-partner', 5, 'oleo_estrias', 'Óleo de estrias','Óleos de estrias',  1),
  ('large-partner', 6, 'miniaturas',   'Miniatura',      'Miniaturas',        6),
  -- JUNIOR ONLINE PARTNER: 26 unidades
  ('junior-online-partner', 1, 'creme',        'Creme',          'Cremes',            4),
  ('junior-online-partner', 2, 'classic',      'Perfume Classic','Perfumes Classic',  8),
  ('junior-online-partner', 3, 'exclusive',    'Perfume Exclusive','Perfumes Exclusive',2),
  ('junior-online-partner', 4, 'signature',    'Perfume Signature','Perfumes Signature',1),
  ('junior-online-partner', 5, 'oleo_capilar', 'Óleo capilar',   'Óleos capilares',   2),
  ('junior-online-partner', 6, 'oleo_estrias', 'Óleo de estrias','Óleos de estrias',  1),
  ('junior-online-partner', 7, 'miniaturas',   'Miniatura',      'Miniaturas',        8),
  -- SENIOR ONLINE PARTNER: 41 unidades
  ('senior-online-partner', 1, 'creme',        'Creme',          'Cremes',            6),
  ('senior-online-partner', 2, 'classic',      'Perfume Classic','Perfumes Classic', 12),
  ('senior-online-partner', 3, 'exclusive',    'Perfume Exclusive','Perfumes Exclusive',4),
  ('senior-online-partner', 4, 'signature',    'Perfume Signature','Perfumes Signature',2),
  ('senior-online-partner', 5, 'oleo_capilar', 'Óleo capilar',   'Óleos capilares',   3),
  ('senior-online-partner', 6, 'oleo_estrias', 'Óleo de estrias','Óleos de estrias',  2),
  ('senior-online-partner', 7, 'miniaturas',   'Miniatura',      'Miniaturas',       12)
) AS c(slug, ordem, categoria, rotulo, rotulo_plural, quantidade)
JOIN public.revenda_kits k ON k.slug = c.slug;

-- -----------------------------------------------------------------------------
-- 2. ENCOMENDA DO KIT — CAMPOS NA MESMA TABELA DE ENCOMENDAS
-- -----------------------------------------------------------------------------
ALTER TABLE public.orders
  ADD COLUMN IF NOT EXISTS kit_id   uuid REFERENCES public.revenda_kits(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS kit_nome text,
  ADD COLUMN IF NOT EXISTS kit_slug text;

CREATE INDEX IF NOT EXISTS idx_orders_kit
  ON public.orders (kit_id, created_at DESC) WHERE kit_id IS NOT NULL;

ALTER TABLE public.order_items
  ADD COLUMN IF NOT EXISTS kit_categoria text;

COMMENT ON COLUMN public.orders.kit_id IS
  'Kit de revenda INUKA Business Partners 2027. NULL = encomenda normal.';
COMMENT ON COLUMN public.order_items.kit_categoria IS
  'Categoria do kit a que esta referência pertence (creme, classic, ...).';

-- -----------------------------------------------------------------------------
-- 3. CATEGORIA DO KIT DE UM PRODUTO REAL
-- -----------------------------------------------------------------------------
-- A correspondência é feita por regras sobre os produtos já cadastrados:
--   creme         → Creme LADY DELUXE / PARADISE FOR HER / VISION FOR HIM
--   classic       → Perfume Classic ... (ou categoria Classic *)
--   exclusive     → Perfume Exclusive ...
--   signature     → Perfume Signature ...
--   oleo_capilar  → produtos da categoria Cabelo com «Óleo» no nome
--   oleo_estrias  → Óleo Natural Reparador da Pele (ou nome/descrição «estria»)
--   miniaturas    → Miniaturas / Kit de Miniaturas
CREATE OR REPLACE FUNCTION public.revenda_kit_categoria_do_produto(p_produto uuid)
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT CASE
    WHEN p.name ILIKE 'Creme %'
     AND p.name NOT ILIKE '%Cutículas%'
     AND p.name NOT ILIKE '%Mãos%'
     AND p.name NOT ILIKE '%Maos%' THEN 'creme'
    WHEN p.name ILIKE 'Perfume Classic %'
      OR c.name IN ('Classic Feminino', 'Classic Masculino', 'Classic Gender Neutral') THEN 'classic'
    WHEN p.name ILIKE 'Perfume Exclusive %' THEN 'exclusive'
    WHEN p.name ILIKE 'Perfume Signature %' THEN 'signature'
    WHEN c.name = 'Cabelo' AND p.name ILIKE '%Óleo%' THEN 'oleo_capilar'
    WHEN p.name ILIKE '%Óleo%'
     AND (p.name ILIKE '%Reparador%' OR COALESCE(p.description, '') ILIKE '%estria%') THEN 'oleo_estrias'
    WHEN p.name ILIKE 'Miniaturas%' OR p.name ILIKE '%Kit de Miniaturas%' THEN 'miniaturas'
    ELSE NULL
  END
  FROM public.products p
  LEFT JOIN public.categories c ON c.id = p.category_id
  WHERE p.id = p_produto;
$$;

-- Produtos reais, activos e com stock positivo dentro de uma categoria do kit.
-- O stock é nacional (soma de todo o inventário disponível), a mesma regra
-- que `place_order` usa desde a 0057.
CREATE OR REPLACE FUNCTION public.revenda_kit_produtos(p_categoria text)
RETURNS TABLE (
  product_id    uuid,
  nome          text,
  sku           text,
  categoria     text,
  imagem        text,
  preco_loja    numeric,
  preco_revenda numeric,
  stock         int
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT p.id,
         p.name,
         p.sku,
         c.name,
         (SELECT pi.url FROM public.product_images pi
           WHERE pi.product_id = p.id AND pi.url IS NOT NULL
           ORDER BY pi.is_primary DESC, pi.sort_order LIMIT 1),
         COALESCE(p.promotional_price, p.official_price)::numeric,
         public.preco_revenda_escrito(p.id),
         (SELECT COALESCE(SUM(GREATEST(i.quantity - i.reserved_quantity, 0)), 0)::int
            FROM public.inventory i WHERE i.product_id = p.id)
  FROM public.products p
  LEFT JOIN public.categories c ON c.id = p.category_id
  WHERE p.is_active
    AND public.revenda_kit_categoria_do_produto(p.id) = p_categoria
    AND (SELECT COALESCE(SUM(GREATEST(i.quantity - i.reserved_quantity, 0)), 0)
           FROM public.inventory i WHERE i.product_id = p.id) > 0
  ORDER BY p.name;
$$;

-- -----------------------------------------------------------------------------
-- 4. CATÁLOGO DE KITS PARA O REVENDEDOR (SEM CUSTOS INTERNOS)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.revenda_kits_catalogo()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_out jsonb;
BEGIN
  IF auth.uid() IS NULL OR NOT (public.is_reseller() OR public.is_manager()) THEN
    RAISE EXCEPTION 'Catálogo de kits reservado a revendedores.' USING ERRCODE = '42501';
  END IF;

  SELECT COALESCE(jsonb_agg(
           jsonb_build_object(
             'id',               k.id,
             'slug',             k.slug,
             'ordem',            k.ordem,
             'nome',             k.nome,
             'nivel',            k.nivel,
             'total_unidades',   k.total_unidades,
             'preco_revendedor', k.preco_revendedor,
             'venda_final',      k.venda_final,
             'lucro_revendedor', k.lucro_revendedor,
             'margem_revendedor_pct',
               round(100 * k.lucro_revendedor / NULLIF(k.preco_revendedor, 0), 1),
             'componentes', COALESCE((
               SELECT jsonb_agg(jsonb_build_object(
                        'categoria', kc.categoria,
                        'rotulo', kc.rotulo,
                        'rotulo_plural', kc.rotulo_plural,
                        'quantidade', kc.quantidade
                      ) ORDER BY kc.ordem)
                 FROM public.revenda_kit_componentes kc
                WHERE kc.kit_id = k.id
             ), '[]'::jsonb),
             'imagens', COALESCE((
               SELECT jsonb_agg(x.imagem ORDER BY x.ordem)
                 FROM (
                   SELECT kc.ordem,
                          (SELECT kp.imagem FROM public.revenda_kit_produtos(kc.categoria) kp
                            WHERE kp.imagem IS NOT NULL LIMIT 1) AS imagem
                     FROM public.revenda_kit_componentes kc
                    WHERE kc.kit_id = k.id
                    ORDER BY kc.ordem
                    LIMIT 3
                 ) x
                WHERE x.imagem IS NOT NULL
             ), '[]'::jsonb),
             'stock_ok', NOT EXISTS (
               SELECT 1
                 FROM public.revenda_kit_componentes kc
                WHERE kc.kit_id = k.id
                  AND kc.quantidade > (
                    SELECT COALESCE(SUM(kp.stock), 0)
                      FROM public.revenda_kit_produtos(kc.categoria) kp
                  )
             )
           ) ORDER BY k.ordem
         ), '[]'::jsonb)
    INTO v_out
    FROM public.revenda_kits k
   WHERE k.ativo;

  RETURN v_out;
END;
$$;

-- -----------------------------------------------------------------------------
-- 5. SELECÇÃO ALEATÓRIA DAS REFERÊNCIAS DO KIT
-- -----------------------------------------------------------------------------
-- Não reserva stock: devolve uma proposta. A reserva acontece só quando o
-- revendedor confirma o kit no checkout (`place_order`).
--
-- Regras:
--   · cada categoria só escolhe produtos reais, activos, com stock > 0;
--   · enquanto houver referências diferentes com stock, não repete nenhuma;
--   · só repete uma referência quando as alternativas se esgotam, e nunca
--     acima do stock disponível;
--   · se não houver stock suficiente, devolve `ok=false` e a lista de faltas.
CREATE OR REPLACE FUNCTION public.revenda_kit_selecionar(p_kit_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_kit    public.revenda_kits;
  v_comp   record;
  v_slot   int;
  v_sel    int;
  v_prod   uuid;
  v_faltas jsonb := '[]'::jsonb;
  v_itens  jsonb := '[]'::jsonb;
BEGIN
  IF auth.uid() IS NULL OR NOT (public.is_reseller() OR public.is_manager()) THEN
    RAISE EXCEPTION 'Selecção de kits reservada a revendedores.' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_kit
    FROM public.revenda_kits k
   WHERE k.id = p_kit_id AND k.ativo;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Kit de revenda inexistente ou indisponível.' USING ERRCODE = '22023';
  END IF;

  DROP TABLE IF EXISTS pg_temp._revenda_kit_escolha;
  CREATE TEMP TABLE _revenda_kit_escolha (
    product_id    uuid NOT NULL,
    categoria_kit text NOT NULL,
    quantidade    int  NOT NULL DEFAULT 0,
    PRIMARY KEY (product_id, categoria_kit)
  ) ON COMMIT DROP;

  FOR v_comp IN
    SELECT kc.categoria, kc.rotulo, kc.rotulo_plural, kc.quantidade
      FROM public.revenda_kit_componentes kc
     WHERE kc.kit_id = p_kit_id
     ORDER BY kc.ordem
  LOOP
    v_sel := 0;
    FOR v_slot IN 1..v_comp.quantidade LOOP
      SELECT kp.product_id INTO v_prod
        FROM public.revenda_kit_produtos(v_comp.categoria) kp
        LEFT JOIN pg_temp._revenda_kit_escolha e
               ON e.product_id = kp.product_id
              AND e.categoria_kit = v_comp.categoria
       WHERE kp.stock - COALESCE(e.quantidade, 0) > 0
       -- Reparte por rodadas: escolhe sempre uma referência com menos
       -- unidades atribuídas (empate resolvido ao acaso). Nunca repete
       -- enquanto houver alternativas e o desvio entre referências é no
       -- máximo de uma unidade.
       ORDER BY COALESCE(e.quantidade, 0) ASC, random()
       LIMIT 1;

      IF v_prod IS NULL THEN
        EXIT;
      END IF;

      INSERT INTO pg_temp._revenda_kit_escolha (product_id, categoria_kit, quantidade)
      VALUES (v_prod, v_comp.categoria, 1)
      ON CONFLICT (product_id, categoria_kit) DO UPDATE
        SET quantidade = pg_temp._revenda_kit_escolha.quantidade + 1;

      v_sel := v_sel + 1;
    END LOOP;

    IF v_sel < v_comp.quantidade THEN
      v_faltas := v_faltas || jsonb_build_object(
        'categoria', v_comp.categoria,
        'rotulo', v_comp.rotulo,
        'rotulo_plural', v_comp.rotulo_plural,
        'quantidade_pedida', v_comp.quantidade,
        'quantidade_disponivel', v_sel,
        'em_falta', v_comp.quantidade - v_sel
      );
    END IF;
  END LOOP;

  IF jsonb_array_length(v_faltas) > 0 THEN
    RETURN jsonb_build_object(
      'ok', false,
      'kit_id', v_kit.id,
      'kit_slug', v_kit.slug,
      'kit_nome', v_kit.nome,
      'kit_nivel', v_kit.nivel,
      'total_unidades', v_kit.total_unidades,
      'preco_revendedor', v_kit.preco_revendedor,
      'venda_final', v_kit.venda_final,
      'lucro_revendedor', v_kit.lucro_revendedor,
      'itens', '[]'::jsonb,
      'faltas', v_faltas
    );
  END IF;

  SELECT COALESCE(jsonb_agg(
           jsonb_build_object(
             'product_id', p.id,
             'nome', p.name,
             'sku', p.sku,
             'categoria', c.name,
             'categoria_kit', e.categoria_kit,
             'categoria_rotulo', kc.rotulo,
             'categoria_rotulo_plural', kc.rotulo_plural,
             'quantidade', e.quantidade,
             'stock_disponivel', (
               SELECT COALESCE(SUM(GREATEST(i.quantity - i.reserved_quantity, 0)), 0)::int
                 FROM public.inventory i WHERE i.product_id = p.id
             ),
             'imagem', (
               SELECT pi.url FROM public.product_images pi
                WHERE pi.product_id = p.id AND pi.url IS NOT NULL
                ORDER BY pi.is_primary DESC, pi.sort_order LIMIT 1
             )
           ) ORDER BY kc.ordem, p.name
         ), '[]'::jsonb)
    INTO v_itens
    FROM pg_temp._revenda_kit_escolha e
    JOIN public.revenda_kit_componentes kc
      ON kc.kit_id = p_kit_id AND kc.categoria = e.categoria_kit
    JOIN public.products p ON p.id = e.product_id
    LEFT JOIN public.categories c ON c.id = p.category_id;

  RETURN jsonb_build_object(
    'ok', true,
    'kit_id', v_kit.id,
    'kit_slug', v_kit.slug,
    'kit_nome', v_kit.nome,
    'kit_nivel', v_kit.nivel,
    'total_unidades', v_kit.total_unidades,
    'preco_revendedor', v_kit.preco_revendedor,
    'venda_final', v_kit.venda_final,
    'lucro_revendedor', v_kit.lucro_revendedor,
    'itens', v_itens,
    'faltas', '[]'::jsonb
  );
END;
$$;

-- -----------------------------------------------------------------------------
-- 6. GESTÃO DOS KITS (SÓ GERENTE — INCLUI CUSTOS E MARGENS INTERNAS)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.gestao_kits_revenda()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_kits jsonb;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Só a gestão vê custos e margens dos kits.' USING ERRCODE = '42501';
  END IF;

  SELECT COALESCE(jsonb_agg(
           jsonb_build_object(
             'id',               k.id,
             'slug',             k.slug,
             'ordem',            k.ordem,
             'nome',             k.nome,
             'nivel',            k.nivel,
             'total_unidades',   k.total_unidades,
             'custo_inukha',     k.custo_inukha,
             'preco_revendedor', k.preco_revendedor,
             'venda_final',      k.venda_final,
             'lucro_inukha',     k.lucro_inukha,
             'lucro_revendedor', k.lucro_revendedor,
             'margem_inukha_pct',
               round(100 * k.lucro_inukha / NULLIF(k.preco_revendedor, 0), 1),
             'margem_revendedor_pct',
               round(100 * k.lucro_revendedor / NULLIF(k.preco_revendedor, 0), 1),
             'ativo',            k.ativo,
             'componentes', COALESCE((
               SELECT jsonb_agg(jsonb_build_object(
                        'categoria', kc.categoria,
                        'rotulo', kc.rotulo,
                        'rotulo_plural', kc.rotulo_plural,
                        'quantidade', kc.quantidade
                      ) ORDER BY kc.ordem)
                 FROM public.revenda_kit_componentes kc
                WHERE kc.kit_id = k.id
             ), '[]'::jsonb),
             'imagens', COALESCE((
               SELECT jsonb_agg(x.imagem ORDER BY x.ordem)
                 FROM (
                   SELECT kc.ordem,
                          (SELECT kp.imagem FROM public.revenda_kit_produtos(kc.categoria) kp
                            WHERE kp.imagem IS NOT NULL LIMIT 1) AS imagem
                     FROM public.revenda_kit_componentes kc
                    WHERE kc.kit_id = k.id
                    ORDER BY kc.ordem
                    LIMIT 3
                 ) x
                WHERE x.imagem IS NOT NULL
             ), '[]'::jsonb),
             'montagem', COALESCE((
               SELECT jsonb_agg(jsonb_build_object(
                        'categoria', kc.categoria,
                        'rotulo', kc.rotulo,
                        'rotulo_plural', kc.rotulo_plural,
                        'necessario_por_kit', kc.quantidade,
                        'stock_disponivel', COALESCE((
                          SELECT SUM(kp.stock)::int FROM public.revenda_kit_produtos(kc.categoria) kp
                        ), 0),
                        'referencias_disponiveis', COALESCE((
                          SELECT count(*)::int FROM public.revenda_kit_produtos(kc.categoria) kp
                        ), 0),
                        'kits_possiveis', COALESCE((
                          SELECT (COALESCE(SUM(kp.stock), 0) / kc.quantidade)::int
                            FROM public.revenda_kit_produtos(kc.categoria) kp
                        ), 0)
                      ) ORDER BY kc.ordem)
                 FROM public.revenda_kit_componentes kc
                WHERE kc.kit_id = k.id
             ), '[]'::jsonb),
             'kits_montaveis', COALESCE((
               SELECT MIN(x.stock / x.qtd)::int
                 FROM (
                   SELECT kc.quantidade AS qtd,
                          (SELECT COALESCE(SUM(kp.stock), 0)
                             FROM public.revenda_kit_produtos(kc.categoria) kp) AS stock
                     FROM public.revenda_kit_componentes kc
                    WHERE kc.kit_id = k.id
                 ) x
             ), 0),
             'vendidos', (
               SELECT count(*)::int FROM public.orders o
                WHERE o.kit_id = k.id AND o.status <> 'cancelled'
             ),
             'encomendas', COALESCE((
               SELECT jsonb_agg(jsonb_build_object(
                        'order_id', o.id,
                        'reference', o.reference,
                        'tracking_code', o.tracking_code,
                        'status', o.status,
                        'total_amount', o.total_amount,
                        'created_at', o.created_at,
                        'revendedor', (
                          SELECT r.nome FROM public.revendedores r
                           WHERE r.user_id = o.customer_id LIMIT 1
                        ),
                        'itens', COALESCE((
                          SELECT jsonb_agg(jsonb_build_object(
                                   'nome', p.name,
                                   'sku', p.sku,
                                   'quantidade', oi.quantity,
                                   'total_price', oi.total_price,
                                   'categoria_kit', oi.kit_categoria,
                                   'categoria_rotulo', (
                                     SELECT kc.rotulo FROM public.revenda_kit_componentes kc
                                      WHERE kc.kit_id = k.id AND kc.categoria = oi.kit_categoria
                                   )
                                 ) ORDER BY oi.kit_categoria, p.name)
                            FROM public.order_items oi
                            JOIN public.products p ON p.id = oi.product_id
                           WHERE oi.order_id = o.id
                        ), '[]'::jsonb)
                      ) ORDER BY o.created_at DESC)
                 FROM (
                   SELECT * FROM public.orders
                    WHERE kit_id = k.id
                    ORDER BY created_at DESC
                    LIMIT 100
                 ) o
             ), '[]'::jsonb)
           ) ORDER BY k.ordem
         ), '[]'::jsonb)
    INTO v_kits
    FROM public.revenda_kits k;

  RETURN jsonb_build_object(
    'kits', v_kits,
    'totais', jsonb_build_object(
      'kits', (SELECT count(*)::int FROM public.revenda_kits WHERE ativo),
      'vendidos', (SELECT count(*)::int FROM public.orders WHERE kit_id IS NOT NULL AND status <> 'cancelled'),
      'valor_vendido', (SELECT COALESCE(SUM(total_amount), 0) FROM public.orders WHERE kit_id IS NOT NULL AND status <> 'cancelled')
    )
  );
END;
$$;

-- -----------------------------------------------------------------------------
-- 7. RLS — CUSTOS INTERNOS NUNCA LEGÍVEIS PELO REVENDEDOR
-- -----------------------------------------------------------------------------
ALTER TABLE public.revenda_kits ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.revenda_kit_componentes ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS revenda_kits_gestao_select ON public.revenda_kits;
CREATE POLICY revenda_kits_gestao_select ON public.revenda_kits
  FOR SELECT TO authenticated
  USING (public.is_manager());

DROP POLICY IF EXISTS revenda_kit_componentes_gestao_select ON public.revenda_kit_componentes;
CREATE POLICY revenda_kit_componentes_gestao_select ON public.revenda_kit_componentes
  FOR SELECT TO authenticated
  USING (public.is_manager());

REVOKE ALL ON TABLE public.revenda_kits, public.revenda_kit_componentes FROM PUBLIC, anon, authenticated;
GRANT SELECT ON TABLE public.revenda_kits, public.revenda_kit_componentes TO authenticated;

-- Funções internas: só o dono (as RPCs SECURITY DEFINER) lhes acede.
REVOKE ALL ON FUNCTION public.revenda_kit_categoria_do_produto(uuid) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.revenda_kit_produtos(text) FROM PUBLIC, anon, authenticated;

REVOKE ALL ON FUNCTION public.revenda_kits_catalogo() FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.revenda_kit_selecionar(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.gestao_kits_revenda() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.revenda_kits_catalogo() TO authenticated;
GRANT EXECUTE ON FUNCTION public.revenda_kit_selecionar(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.gestao_kits_revenda() TO authenticated;


-- A assinatura de 0057 (13 argumentos) dá lugar à de 0060 (14.º argumento: o kit).
-- `DROP` + `CREATE` porque `CREATE OR REPLACE` não muda a lista de argumentos; o GRANT volta no fim.
DROP FUNCTION IF EXISTS public.place_order(
  jsonb, text, text, text, text, text, uuid, text, text, text, text, text, uuid
);

CREATE OR REPLACE FUNCTION public.place_order(
  p_items                     jsonb,
  p_delivery_method           text DEFAULT 'pickup',
  p_delivery_address          text DEFAULT NULL,
  p_contact_phone             text DEFAULT NULL,
  p_notes                     text DEFAULT NULL,
  p_client_ref                text DEFAULT NULL,
  p_delivery_provincia_id     uuid DEFAULT NULL,
  p_delivery_municipio        text DEFAULT NULL,
  p_delivery_bairro           text DEFAULT NULL,
  p_delivery_rua              text DEFAULT NULL,
  p_delivery_ponto_referencia text DEFAULT NULL,
  p_tipo_conta                text DEFAULT NULL,
  p_pickup_store_id           uuid DEFAULT NULL,
  p_kit_id                    uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_uid          uuid := auth.uid();
  v_order_id     uuid;
  v_ref          text;
  v_codigo       text;
  v_item         jsonb;
  v_prod         record;
  v_inv          record;
  v_prov         uuid;
  v_destino      uuid;
  v_loja         uuid;
  v_loja_nome    text;
  v_qty          int;
  v_usar         int;
  v_falta        int;
  v_price        numeric(12,2);
  v_total        numeric(12,2) := 0;
  v_taxa         numeric(12,2) := 0;
  v_pendente     boolean := false;
  v_endereco     text;
  v_existing     public.orders;
  v_tipo         text;
  v_rev          uuid;
  v_min_unidades int := 10;
  v_unidades     int := 0;
  -- 0060: kit de revenda (preço fixo, composição validada no servidor).
  v_tem_kit      boolean := false;
  v_kit          public.revenda_kits;
  v_kit_categoria text;
  v_kit_contagem jsonb := '{}'::jsonb;
  v_kit_qtd_linhas int := 0;
  v_kit_peso_total numeric := 0;
  v_kit_soma_linhas numeric := 0;
  v_kit_linha_n  int := 0;
  v_kit_linha    record;
  v_comp         record;
  v_cat_qtd      int;
  v_kit_linha_total numeric(14,2);
  v_msg_loja     text := 'De momento, não existe uma loja autorizada com disponibilidade para levantamento nesta localização. Seleccione outra modalidade de entrega.';
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'É necessário iniciar sessão' USING ERRCODE = '28000';
  END IF;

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

  -- 0060: kit de revenda. Só revendedor, kit activo, e a composição é
  -- validada contra a tabela oficial — o browser não escolhe categorias.
  IF p_kit_id IS NOT NULL THEN
    IF v_tipo <> 'revendedor' THEN
      RAISE EXCEPTION 'Só revendedores podem encomendar kits de revenda'
        USING ERRCODE = '42501';
    END IF;
    SELECT * INTO v_kit
      FROM public.revenda_kits k
     WHERE k.id = p_kit_id AND k.ativo;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Kit de revenda inexistente ou indisponível'
        USING ERRCODE = '22023';
    END IF;
    v_tem_kit := true;
    DROP TABLE IF EXISTS pg_temp._place_order_kit_linhas;
    CREATE TEMP TABLE _place_order_kit_linhas (
      ordem       int NOT NULL,
      product_id  uuid NOT NULL,
      quantidade  int NOT NULL,
      categoria   text NOT NULL,
      peso        numeric NOT NULL
    ) ON COMMIT DROP;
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

    -- A taxa de entrega NUNCA é calculada automaticamente: fica pendente até
    -- o gestor definir o valor e a descrição do que é cobrado.
    v_taxa := 0;
    v_pendente := true;

    -- Loja de apoio à reserva de stock (principal da província de entrega).
    SELECT l.id, l.nome INTO v_loja, v_loja_nome
      FROM public.lojas l
     WHERE l.provincia_id = v_prov AND l.is_active
     ORDER BY l.is_default DESC, l.created_at
     LIMIT 1;
  ELSE
    -- LEVANTAMENTO: província escolhida pelo cliente, loja validada + activa
    -- + com stock. Nunca se confia só no browser: tudo é reconfirmado aqui.
    IF p_pickup_store_id IS NOT NULL THEN
      SELECT l.id, l.nome, l.provincia_id
        INTO v_loja, v_loja_nome, v_prov
        FROM public.lojas l
       WHERE l.id = p_pickup_store_id
         AND l.is_active
         AND l.estado_validacao = 'validada'
       FOR SHARE;
      IF NOT FOUND THEN
        RAISE EXCEPTION '%', v_msg_loja USING ERRCODE = '22023';
      END IF;
    ELSE
      -- Compatibilidade: sem loja indicada, usa a loja principal validada da
      -- província do cliente (se existir e estiver operacional).
      v_prov := public.my_province();
      SELECT l.id, l.nome INTO v_loja, v_loja_nome
        FROM public.lojas l
       WHERE l.provincia_id = v_prov
         AND l.is_active
         AND l.estado_validacao = 'validada'
       ORDER BY l.is_default DESC, l.created_at
       LIMIT 1;
      IF v_loja IS NULL THEN
        RAISE EXCEPTION '%', v_msg_loja USING ERRCODE = '22023';
      END IF;
    END IF;
    v_destino := v_prov;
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
        'pickup_store_id', v_existing.pickup_store_id,
        'modalidade', v_existing.delivery_method,
        'kit_id', v_existing.kit_id,
        'kit_nome', v_existing.kit_nome,
        'kit_slug', v_existing.kit_slug,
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
    delivery_ponto_referencia, pickup_store_id, tipo_conta,
    kit_id, kit_nome, kit_slug
  )
  VALUES (
    v_ref, v_codigo, p_client_ref, v_uid, 'pending', 0,
    p_delivery_method, NULLIF(v_endereco, ''), NULLIF(btrim(p_contact_phone), ''),
    NULLIF(btrim(p_notes), ''), 'pending', v_prov, v_taxa, v_pendente, v_loja,
    v_destino, NULLIF(btrim(p_delivery_municipio), ''),
    NULLIF(btrim(p_delivery_bairro), ''), NULLIF(btrim(p_delivery_rua), ''),
    NULLIF(btrim(p_delivery_ponto_referencia), ''),
    CASE WHEN p_delivery_method = 'pickup' THEN v_loja ELSE NULL END,
    v_tipo,
    CASE WHEN v_tem_kit THEN v_kit.id END,
    CASE WHEN v_tem_kit THEN v_kit.nome END,
    CASE WHEN v_tem_kit THEN v_kit.slug END
  )
  RETURNING id INTO v_order_id;

  FOR v_item IN SELECT * FROM jsonb_array_elements(p_items) LOOP
    v_qty := COALESCE((v_item->>'quantity')::int, 0);
    IF v_qty <= 0 THEN
      RAISE EXCEPTION 'Quantidade inválida' USING ERRCODE = '22023';
    END IF;
    v_unidades := v_unidades + v_qty;

    SELECT p.id, p.name, p.is_active, p.provincia_id, p.official_price INTO v_prod
    FROM public.products p WHERE p.id = (v_item->>'product_id')::uuid;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Produto inexistente' USING ERRCODE = '22023';
    END IF;
    IF NOT v_prod.is_active THEN
      RAISE EXCEPTION 'Produto indisponível: %', v_prod.name USING ERRCODE = '22023';
    END IF;
    IF v_prod.provincia_id IS NOT NULL AND v_prod.provincia_id IS DISTINCT FROM v_prov THEN
      RAISE EXCEPTION 'O produto % não está disponível nesta localização', v_prod.name
        USING ERRCODE = '42501';
    END IF;

    IF v_tem_kit THEN
      -- O preço do kit é fixo e é distribuído no fim por todas as linhas.
      -- Aqui só se valida a que categoria do kit a referência pertence.
      v_price := 0;
      v_kit_categoria := public.revenda_kit_categoria_do_produto(v_prod.id);
      IF v_kit_categoria IS NULL OR NOT EXISTS (
        SELECT 1 FROM public.revenda_kit_componentes kc
         WHERE kc.kit_id = v_kit.id AND kc.categoria = v_kit_categoria
      ) THEN
        RAISE EXCEPTION 'O produto % não pertence à composição do kit %',
          v_prod.name, v_kit.nome USING ERRCODE = '22023';
      END IF;
      IF EXISTS (
        SELECT 1 FROM pg_temp._place_order_kit_linhas WHERE product_id = v_prod.id
      ) THEN
        RAISE EXCEPTION 'Há produtos repetidos no kit. Junte as quantidades numa linha só.'
          USING ERRCODE = '22023';
      END IF;
    ELSIF v_tipo = 'revendedor' THEN
      v_price := public.preco_revenda_escrito(v_prod.id);
      IF v_price IS NULL THEN
        RAISE EXCEPTION 'O produto % não tem preço de revenda definido', v_prod.name
          USING ERRCODE = '22023';
      END IF;
    ELSE
      v_price := public.preco_efetivo(v_prod.id, v_prov);
    END IF;

    -- 0057: TODO o stock é nacional. A loja da encomenda (de retirada ou de
    -- apoio à entrega) tem prioridade, mas se não tiver saldo suficiente a
    -- reserva continua nas outras lojas com stock. As linhas são bloqueadas
    -- antes de somar: nunca se reserva mais do que existe.
    PERFORM 1
      FROM public.inventory i
     WHERE i.product_id = v_prod.id
     ORDER BY i.id
     FOR UPDATE;

    v_falta := v_qty;
    FOR v_inv IN
      SELECT i.id, i.loja_id, i.provincia_id, i.quantity, i.reserved_quantity
        FROM public.inventory i
       WHERE i.product_id = v_prod.id
         AND (i.quantity - i.reserved_quantity) > 0
       ORDER BY CASE
         WHEN v_loja IS NOT NULL AND i.loja_id = v_loja THEN 0
         WHEN i.provincia_id IS NOT DISTINCT FROM v_prov THEN 1
         ELSE 2
       END, i.updated_at DESC, i.id
    LOOP
      EXIT WHEN v_falta <= 0;
      v_usar := LEAST(v_falta, v_inv.quantity - v_inv.reserved_quantity);

      UPDATE public.inventory i
         SET reserved_quantity = i.reserved_quantity + v_usar, updated_at = now()
       WHERE i.id = v_inv.id;

      INSERT INTO public.inventory_movements (
        product_id, provincia_id, loja_id, type, quantity, previous_quantity,
        new_quantity, reference, notes, created_by
      )
      VALUES (
        v_prod.id, v_inv.provincia_id, v_inv.loja_id, 'reservation', v_usar,
        v_inv.reserved_quantity, v_inv.reserved_quantity + v_usar, v_ref,
        format('Reserva da encomenda %s', v_codigo), v_uid
      );

      v_falta := v_falta - v_usar;
    END LOOP;

    IF v_falta > 0 THEN
      RAISE EXCEPTION 'Stock insuficiente para %', v_prod.name USING ERRCODE = '22023';
    END IF;

    IF v_tem_kit THEN
      -- Guarda a linha para calcular a distribuição do preço fixo do kit
      -- depois de todas as referências estarem validadas e reservadas.
      INSERT INTO pg_temp._place_order_kit_linhas
        (ordem, product_id, quantidade, categoria, peso)
      VALUES (
        v_kit_qtd_linhas, v_prod.id, v_qty, v_kit_categoria,
        COALESCE(public.preco_revenda_escrito(v_prod.id), v_prod.official_price, 1) * v_qty
      );
      v_kit_qtd_linhas := v_kit_qtd_linhas + 1;
      v_kit_contagem := jsonb_set(
        v_kit_contagem,
        ARRAY[v_kit_categoria],
        to_jsonb(COALESCE((v_kit_contagem ->> v_kit_categoria)::int, 0) + v_qty),
        true
      );
    ELSE
      INSERT INTO public.order_items (order_id, product_id, quantity, unit_price, total_price)
      VALUES (v_order_id, v_prod.id, v_qty, v_price, v_price * v_qty);
    END IF;
  END LOOP;

  -- 0060: composição exacta do kit + distribuição do preço fixo.
  -- A soma de `total_price` das linhas é exactamente `preco_revendedor`.
  IF v_tem_kit THEN
    IF v_unidades <> v_kit.total_unidades THEN
      RAISE EXCEPTION 'O kit % tem % unidades; foram indicadas %.',
        v_kit.nome, v_kit.total_unidades, v_unidades USING ERRCODE = '22023';
    END IF;

    FOR v_comp IN
      SELECT categoria, rotulo, quantidade
        FROM public.revenda_kit_componentes
       WHERE kit_id = v_kit.id
       ORDER BY ordem
    LOOP
      v_cat_qtd := COALESCE((v_kit_contagem ->> v_comp.categoria)::int, 0);
      IF v_cat_qtd <> v_comp.quantidade THEN
        RAISE EXCEPTION 'O kit % exige % un. de % (indicadas %).',
          v_kit.nome, v_comp.quantidade, v_comp.rotulo, v_cat_qtd
          USING ERRCODE = '22023';
      END IF;
    END LOOP;

    SELECT COALESCE(SUM(peso), 0) INTO v_kit_peso_total
      FROM pg_temp._place_order_kit_linhas;
    IF v_kit_peso_total <= 0 THEN
      v_kit_peso_total := 1;
    END IF;

    FOR v_kit_linha IN
      SELECT * FROM pg_temp._place_order_kit_linhas ORDER BY ordem
    LOOP
      v_kit_linha_n := v_kit_linha_n + 1;
      IF v_kit_linha_n = v_kit_qtd_linhas THEN
        -- A última linha absorve o arredondamento: o total fecha sempre.
        v_kit_linha_total := v_kit.preco_revendedor - v_kit_soma_linhas;
      ELSE
        v_kit_linha_total := round(
          v_kit.preco_revendedor * (v_kit_linha.peso / v_kit_peso_total), 2
        );
        v_kit_soma_linhas := v_kit_soma_linhas + v_kit_linha_total;
      END IF;

      INSERT INTO public.order_items
        (order_id, product_id, quantity, unit_price, total_price, kit_categoria)
      VALUES (
        v_order_id, v_kit_linha.product_id, v_kit_linha.quantidade,
        round(v_kit_linha_total / v_kit_linha.quantidade, 2),
        v_kit_linha_total, v_kit_linha.categoria
      );
    END LOOP;
  END IF;

  IF v_tipo = 'revendedor' AND NOT v_tem_kit AND v_unidades < v_min_unidades THEN
    RAISE EXCEPTION
      'Encomendas de revenda exigem pelo menos % unidades. Esta tem %.',
      v_min_unidades, v_unidades
      USING ERRCODE = '22023';
  END IF;

  SELECT COALESCE(o.total_amount, 0) INTO v_total
  FROM public.orders o WHERE o.id = v_order_id;

  INSERT INTO public.order_status_history
    (order_id, status, previous_status, changed_by, notes, detalhe)
  VALUES (
    v_order_id, 'pending', NULL, v_uid,
    CASE WHEN v_tem_kit THEN 'Encomenda de kit de revenda criada'
         WHEN v_tipo = 'revendedor' THEN 'Encomenda de revenda criada'
         ELSE 'Encomenda criada' END,
    jsonb_build_object(
      'modalidade', p_delivery_method,
      'tracking_code', v_codigo,
      'taxa_pendente', v_pendente,
      'tipo_conta', v_tipo,
      'pickup_store_id', CASE WHEN p_delivery_method = 'pickup' THEN v_loja ELSE NULL END,
      'pickup_store_nome', CASE WHEN p_delivery_method = 'pickup' THEN v_loja_nome ELSE NULL END,
      'preco_base', CASE WHEN v_tem_kit THEN 'kit_revenda'
                         WHEN v_tipo = 'revendedor' THEN 'precos_revenda'
                         ELSE 'catalogo' END,
      'kit_id', CASE WHEN v_tem_kit THEN v_kit.id END,
      'kit_nome', CASE WHEN v_tem_kit THEN v_kit.nome END,
      'kit_slug', CASE WHEN v_tem_kit THEN v_kit.slug END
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
    'kit_id', CASE WHEN v_tem_kit THEN v_kit.id END,
    'kit_nome', CASE WHEN v_tem_kit THEN v_kit.nome END,
    'kit_slug', CASE WHEN v_tem_kit THEN v_kit.slug END,
    'pickup_store_id', CASE WHEN p_delivery_method = 'pickup' THEN v_loja ELSE NULL END,
    'pickup_store_nome', CASE WHEN p_delivery_method = 'pickup' THEN v_loja_nome ELSE NULL END,
    'pickup_provincia_id', CASE WHEN p_delivery_method = 'pickup' THEN v_prov ELSE NULL END,
    'duplicated', false
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.place_order(
  jsonb, text, text, text, text, text, uuid, text, text, text, text, text, uuid, uuid
) TO authenticated;
