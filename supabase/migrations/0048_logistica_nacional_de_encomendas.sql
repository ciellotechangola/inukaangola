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
