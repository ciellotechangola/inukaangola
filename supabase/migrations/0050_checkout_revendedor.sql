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
