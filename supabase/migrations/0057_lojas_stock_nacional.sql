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
