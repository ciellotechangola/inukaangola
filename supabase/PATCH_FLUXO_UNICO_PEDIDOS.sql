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
