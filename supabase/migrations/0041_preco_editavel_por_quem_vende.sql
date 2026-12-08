-- =============================================================================
-- 0041 — O PREÇO EDITÁVEL POR QUEM VENDE
-- =============================================================================
--  A 0040 deixou o preço negociado reservado à gestão, com o argumento de que
--  a comissão é uma percentagem do total e não convém que quem vende escreva o
--  número que a multiplica. Esse argumento foi ponderado e descartado: quem
--  regista a venda é quem está ao balcão com o cliente, e é lá que o preço se
--  combina. Um preço que não se pode escrever no momento da venda não serve.
--
--  O QUE FICA DA 0040
--    Tudo o que não era a guarda: o `unit_price` por linha, a validação (só
--    números, maior que zero), o rasto `preco_tabela` / `preco_negociado` no
--    instantâneo do produto, e a cadeia que leva o preço praticado até ao
--    total, à comissão e aos saldos. O catálogo continua intocado: a alteração
--    afecta **aquela venda** e mais nenhuma.
--
--  COMO SE VÊ O QUE FOI NEGOCIADO
--    `sale_items.product_snapshot->>'preco_negociado'` e
--    `product_snapshot->>'preco_tabela'`. A gestão continua a poder corrigir a
--    linha depois (Corrigir vendas), e a anulação também lá está.
--
--  ORDEM DE APLICAÇÃO
--    Se a 0040 já estiver na base, esta substitui-a. Se não estiver, aplica-se
--    na mesma — as duas definem a mesma função, e a última ganha.
-- =============================================================================

CREATE OR REPLACE FUNCTION public.register_sale(
  p_items          jsonb,
  p_customer_id    uuid DEFAULT NULL,
  p_payment_method text DEFAULT NULL,
  p_payment_status public.payment_status DEFAULT 'pending',
  p_notes          text DEFAULT NULL,
  p_client_ref     text DEFAULT NULL,
  p_seller_id      uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_uid      uuid := auth.uid();
  v_seller   uuid;
  v_sale_id  uuid;
  v_ref      text;
  v_item     jsonb;
  v_prod     record;
  v_inv      record;
  v_prov     uuid;
  v_qty      int;
  v_price    numeric(12,2);
  v_tabela   numeric(12,2);
  v_pedido   text;
  v_negocia  boolean := false;
  v_total    numeric(12,2) := 0;
  v_existing public.sales;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'É necessário iniciar sessão' USING ERRCODE = '28000';
  END IF;

  IF NOT public.is_seller() THEN
    RAISE EXCEPTION 'Apenas vendedores podem registar vendas' USING ERRCODE = '42501';
  END IF;

  -- Quem fica com a venda. Sem escolha, é quem registou — o comportamento de
  -- sempre, que o colaborador e a app continuam a usar sem mudar nada.
  v_seller := COALESCE(p_seller_id, v_uid);

  IF v_seller <> v_uid THEN
    IF NOT public.is_manager() THEN
      RAISE EXCEPTION 'Só a gestão regista vendas em nome de outra pessoa'
        USING ERRCODE = '42501';
    END IF;

    IF NOT EXISTS (
      SELECT 1
      FROM public.seller_profiles sp
      JOIN public.profiles p ON p.id = sp.id
      WHERE sp.id = v_seller
        AND p.is_active
    ) THEN
      RAISE EXCEPTION 'Esse colaborador não existe ou está inactivo'
        USING ERRCODE = '22023';
    END IF;

    -- Um gestor provincial só atribui a quem é da sua província: a venda entra
    -- nos indicadores dela, e não se mexe no que não é seu.
    IF NOT public.is_national()
       AND public.my_province() IS NOT NULL
       AND (SELECT p.provincia_id FROM public.profiles p WHERE p.id = v_seller)
           IS DISTINCT FROM public.my_province() THEN
      RAISE EXCEPTION 'Esse colaborador não é da sua província' USING ERRCODE = '42501';
    END IF;
  END IF;

  IF p_items IS NULL OR jsonb_array_length(p_items) = 0 THEN
    RAISE EXCEPTION 'Nenhum produto indicado';
  END IF;

  IF p_customer_id IS NOT NULL
     AND NOT public.is_manager()
     AND NOT public.is_my_customer(p_customer_id) THEN
    RAISE EXCEPTION 'Cliente não associado a este vendedor' USING ERRCODE = '42501';
  END IF;

  -- Idempotência por par (colaborador, referência do cliente): o mesmo toque
  -- duplo não cobra duas vezes. Passa a ser o colaborador da venda, e não quem
  -- registou, senão a gestão duplicava vendas que o colaborador já tinha.
  IF p_client_ref IS NOT NULL THEN
    SELECT * INTO v_existing
    FROM public.sales s
    WHERE s.seller_id = v_seller AND s.client_ref = p_client_ref;

    IF FOUND THEN
      RETURN jsonb_build_object(
        'sale_id', v_existing.id,
        'reference', v_existing.reference,
        'total', v_existing.total_amount,
        'duplicated', true
      );
    END IF;
  END IF;

  v_ref := public.generate_sale_reference();
  v_prov := public.my_province();

  -- A administração nacional não tem província no perfil, e uma venda tem de
  -- sair de algum sítio. Usa-se a sede, como nas encomendas de clientes sem
  -- província — sem isto, a venda de um gestor nacional não mexia no stock.
  IF v_prov IS NULL AND public.is_manager() THEN
    SELECT pr.id INTO v_prov FROM public.provincias pr WHERE pr.is_default LIMIT 1;
  END IF;

  INSERT INTO public.sales (
    reference, client_ref, seller_id, customer_id, payment_method,
    payment_status, notes, is_offline, sync_status, provincia_id
  )
  VALUES (
    v_ref, p_client_ref, v_seller, p_customer_id,
    NULLIF(btrim(p_payment_method), ''), p_payment_status,
    NULLIF(btrim(p_notes), ''), p_client_ref IS NOT NULL, 'synced', v_prov
  )
  RETURNING id INTO v_sale_id;

  FOR v_item IN SELECT * FROM jsonb_array_elements(p_items)
  LOOP
    v_qty := COALESCE((v_item->>'quantity')::int, 0);
    IF v_qty <= 0 THEN
      RAISE EXCEPTION 'Quantidade inválida';
    END IF;

    SELECT p.id, p.name, p.sku, p.official_price, p.promotional_price, p.is_active, p.provincia_id
      INTO v_prod
    FROM public.products p
    WHERE p.id = (v_item->>'product_id')::uuid;

    IF NOT FOUND OR NOT v_prod.is_active THEN
      RAISE EXCEPTION 'Produto indisponível';
    END IF;

    IF v_prod.provincia_id IS NOT NULL AND v_prod.provincia_id IS DISTINCT FROM v_prov THEN
      RAISE EXCEPTION 'O produto % não está disponível na sua província', v_prod.name
        USING ERRCODE = '42501';
    END IF;

    v_tabela := round(COALESCE(v_prod.promotional_price, v_prod.official_price), 2);
    v_price  := v_tabela;
    v_negocia := false;

    -- ------------------------------------------------------- preço negociado
    -- Quem regista a venda pode escrever o preço que praticou. Um valor igual
    -- ao da tabela não é alteração e passa sem guarda.
    v_pedido := NULLIF(btrim(COALESCE(v_item->>'unit_price', '')), '');

    IF v_pedido IS NOT NULL THEN
      IF v_pedido !~ '^[0-9]+([.,][0-9]+)?$' THEN
        RAISE EXCEPTION 'Preço inválido na linha de %: use só números', v_prod.name
          USING ERRCODE = '22023';
      END IF;

      IF round(replace(v_pedido, ',', '.')::numeric, 2) <> v_tabela THEN
        v_price := round(replace(v_pedido, ',', '.')::numeric, 2);

        IF v_price <= 0 THEN
          RAISE EXCEPTION 'O preço de % tem de ser maior que zero', v_prod.name
            USING ERRCODE = '22023';
        END IF;

        v_negocia := true;
      END IF;
    END IF;

    SELECT i.id, i.quantity INTO v_inv
    FROM public.inventory i
    WHERE i.product_id = v_prod.id
      AND i.provincia_id IS NOT DISTINCT FROM v_prov
    LIMIT 1;

    IF NOT FOUND AND v_prov IS NOT NULL THEN
      SELECT i.id, i.quantity INTO v_inv
      FROM public.inventory i
      WHERE i.product_id = v_prod.id AND i.provincia_id IS NULL
      LIMIT 1;
    END IF;

    IF v_inv.id IS NOT NULL THEN
      IF v_inv.quantity < v_qty THEN
        RAISE EXCEPTION 'Stock insuficiente para % (disponível: %)', v_prod.name, v_inv.quantity;
      END IF;

      UPDATE public.inventory i
      SET quantity = i.quantity - v_qty, updated_at = now()
      WHERE i.id = v_inv.id;

      INSERT INTO public.inventory_movements (
        product_id, provincia_id, type, quantity, previous_quantity, new_quantity,
        reference, notes, created_by
      )
      VALUES (
        v_prod.id, v_prov, 'out', v_qty, v_inv.quantity, v_inv.quantity - v_qty,
        v_ref, 'Venda registada', v_uid
      );
    END IF;

    INSERT INTO public.sale_items (
      sale_id, product_id, quantity, unit_price, total_price, product_snapshot
    )
    VALUES (
      v_sale_id, v_prod.id, v_qty, v_price, v_price * v_qty,
      jsonb_build_object(
        'name', v_prod.name,
        'sku', v_prod.sku,
        'official_price', v_prod.official_price,
        'promotional_price', v_prod.promotional_price,
        'preco_tabela', v_tabela,
        'preco_negociado', v_negocia,
        'sold_at', now()
      )
    );
  END LOOP;

  SELECT COALESCE(SUM(si.total_price), 0) INTO v_total
  FROM public.sale_items si WHERE si.sale_id = v_sale_id;

  RETURN jsonb_build_object(
    'sale_id', v_sale_id,
    'reference', v_ref,
    'total', v_total,
    'duplicated', false,
    'seller_id', v_seller
  );
END;
$$;

