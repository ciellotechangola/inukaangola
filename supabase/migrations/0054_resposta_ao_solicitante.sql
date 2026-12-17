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
