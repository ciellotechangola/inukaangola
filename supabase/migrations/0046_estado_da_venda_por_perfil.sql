-- =============================================================================
-- 0046 — O ESTADO DA VENDA DEPENDE DE QUEM A REGISTA
-- =============================================================================
--  O QUE SE PEDIU
--    1. Colaborador: a venda nasce sempre «Pendente de validação». Não valida
--       a própria venda, não a marca como paga, e ela não conta para
--       estatísticas, metas nem comissões enquanto a gestão não a validar.
--    2. Gerente / gestão: ao registar a venda decide logo o estado — «Pago»
--       (valor recebido e confirmado) ou «Não pago» (valor por receber). A
--       venda registada pela gestão **não** fica pendente de validação.
--    3. O campo «Pago / Não pago» só existe no formulário de registo de vendas
--       da gestão. No do colaborador mostra-se o estado automático, sem o
--       deixar mudar.
--
--  A REGRA VIVE TODA NA BASE
--    Esconder um campo no ecrã não é uma regra: o colaborador pode chamar a
--    RPC por fora, escrever na tabela à mão (a política `sales_insert_seller`
--    deixa-o inserir a sua própria venda) ou usar a app do telemóvel. Por isso
--    a decisão é tomada aqui, em três sítios que não se podem contornar:
--
--    · `register_sale` / `register_sale_by_phone` / `registar_venda_loja`
--      calculam o estado a partir de `public.is_manager()` e **recusam** com
--      42501 quem não for gestão e tente indicar estado;
--    · o gatilho `trg_sale_estado` força «pendente_validacao» em qualquer
--      INSERT feito por alguém que não seja gestão (mesmo escrevendo a coluna
--      à mão) e mantém a proibição de mudar o estado em UPDATE;
--    · `validar_venda`, `confirmar_pagamento_venda`, `reabrir_*` continuam a
--      exigir gestão — o colaborador não valida nem paga, nem a própria venda.
--
--  O QUE MUDA EM RELAÇÃO À 0042
--    A 0042 punha **todas** as vendas por validar, incluindo as da gestão e as
--    do balcão. A partir daqui, quem é gestão já não passa pela fila: a venda
--    nasce validada por quem a registou (estado «validada» = não pago) ou já
--    paga, se assim o disser. Quem não é gestão continua exactamente como
--    estava — por validar, sem contar para nada.
--
--  `p_payment_status` CONTINUA A NÃO MANDAR
--    Existe desde a 0003 e continua a ser ignorado: é o `p_estado` (novo) que
--    decide, e só para a gestão. Se a gestão não disser nada, a venda nasce
--    validada e **não paga** — nunca se confirma dinheiro por omissão.
--
--  Idempotente. Pode correr mais do que uma vez.
-- =============================================================================


-- -----------------------------------------------------------------------------
-- 1. O GATILHO DO ESTADO: A GUARDA PARA QUEM INSERE, O AUTOR PARA QUEM JÁ NASCE
--    VALIDADA
-- -----------------------------------------------------------------------------
-- A 0042 (e a 0043, que lhe acrescento a percentagem manual) só fechava a porta
-- do UPDATE. Faltava a do INSERT: um colaborador podia inserir a sua venda
-- directamente na tabela (a RLS deixa, desde que `seller_id` seja ele) e
-- escrever `estado_venda = 'pago'` na mesma linha. Aqui fecha-se: quem não é
-- gestão nunca decide o estado, nem ao criar a venda.
CREATE OR REPLACE FUNCTION public.sale_estado_sincroniza()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
BEGIN
  -- Sem sessão (service_role, migrações, scripts de manutenção) não há quem
  -- proteger: a regra é sobre o utilizador autenticado.
  IF auth.uid() IS NOT NULL AND NOT public.is_manager() THEN
    IF TG_OP = 'INSERT' THEN
      -- Não se recusa: força-se. Uma venda de colaborador nasce por validar
      -- seja o que for que venha escrito no INSERT.
      NEW.estado_venda := 'pendente_validacao';
    ELSIF NEW.estado_venda       IS DISTINCT FROM OLD.estado_venda
       OR NEW.payment_status    IS DISTINCT FROM OLD.payment_status
       OR NEW.status            IS DISTINCT FROM OLD.status
       OR NEW.taxa_comissao_manual IS DISTINCT FROM OLD.taxa_comissao_manual THEN
      RAISE EXCEPTION 'Só a gestão altera o estado ou a percentagem de uma venda.'
        USING ERRCODE = '42501';
    END IF;
  END IF;

  -- Só uma venda «paga» é paga. Tudo o resto está por receber — incluindo o
  -- que está por validar, que não pode entrar em nenhum saldo.
  IF NEW.estado_venda = 'pago' THEN
    NEW.payment_status       := 'paid';
    NEW.payment_confirmed_at := COALESCE(NEW.payment_confirmed_at, now());
    NEW.payment_confirmed_by := COALESCE(NEW.payment_confirmed_by, auth.uid());
  ELSE
    NEW.payment_status       := 'pending';
    NEW.payment_confirmed_at := NULL;
    NEW.payment_confirmed_by := NULL;
  END IF;

  IF TG_OP = 'INSERT' THEN
    -- Uma venda que já nasce validada (registada pela gestão) tem de ficar com
    -- quem a validou e quando — senão o histórico mostrava uma venda validada
    -- sem autor, e «quem validou» deixava de se poder responder.
    IF NEW.estado_venda IN ('validada', 'pendente_pagamento', 'pago') THEN
      NEW.validada_em  := COALESCE(NEW.validada_em, now());
      NEW.validada_por := COALESCE(NEW.validada_por, auth.uid());
    END IF;
    RETURN NEW;
  END IF;

  -- Quem validou, quem rejeitou, e quando.
  IF NEW.estado_venda IS DISTINCT FROM OLD.estado_venda THEN
    IF NEW.estado_venda = 'validada' THEN
      NEW.validada_em     := now();
      NEW.validada_por    := auth.uid();
      NEW.rejeitada_em    := NULL;
      NEW.rejeitada_por   := NULL;
      NEW.motivo_rejeicao := NULL;
    ELSIF NEW.estado_venda = 'rejeitada' THEN
      NEW.rejeitada_em  := now();
      NEW.rejeitada_por := auth.uid();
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

DROP TRIGGER IF EXISTS trg_sale_estado ON public.sales;
CREATE TRIGGER trg_sale_estado
BEFORE INSERT OR UPDATE ON public.sales
FOR EACH ROW EXECUTE FUNCTION public.sale_estado_sincroniza();


-- -----------------------------------------------------------------------------
-- 2. O HISTÓRICO CONTA O QUE A GESTÃO DECIDIU NO REGISTO
-- -----------------------------------------------------------------------------
-- Uma venda da gestão nasce logo validada (e às vezes paga). Sem isto, o
-- histórico tinha uma linha «registo → pago» e nenhuma validação pelo meio:
-- lia-se como se alguém tivesse aprovado e confirmado, quando quem o fez foi
-- quem a registou. Escrevem-se os acontecimentos que faltam, com o autor.
--
-- O resto da função é a da 0043 — incluindo o evento `taxa_alterada`, que não
-- pode desaparecer por se reescrever o gatilho.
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

    IF NEW.estado_venda IN ('validada', 'pendente_pagamento') THEN
      INSERT INTO public.sale_events (sale_id, tipo, de, para, detalhe, por, em)
      VALUES (NEW.id, 'validacao', 'pendente_validacao', NEW.estado_venda,
              'Validada ao registar pela gestão',
              COALESCE(auth.uid(), NEW.seller_id), NEW.created_at);
    ELSIF NEW.estado_venda = 'pago' THEN
      INSERT INTO public.sale_events (sale_id, tipo, de, para, detalhe, por, em)
      VALUES (NEW.id, 'validacao', 'pendente_validacao', 'validada',
              'Validada ao registar pela gestão',
              COALESCE(auth.uid(), NEW.seller_id), NEW.created_at);

      INSERT INTO public.sale_events (sale_id, tipo, de, para, detalhe, por, em)
      VALUES (NEW.id, 'pagamento_confirmado', 'validada', 'pago',
              'Pagamento confirmado ao registar pela gestão',
              COALESCE(auth.uid(), NEW.seller_id), NEW.created_at);
    END IF;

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
    VALUES (NEW.id, v_tipo, OLD.estado_venda, NEW.estado_venda, v_det,
            auth.uid(), now());

  ELSIF NEW.payment_status IS DISTINCT FROM OLD.payment_status THEN
    -- Escrita directa na coluna antiga (caminho que a 0034 conhecia).
    INSERT INTO public.sale_events (sale_id, tipo, de, para, detalhe, por, em)
    VALUES (
      NEW.id,
      CASE WHEN NEW.payment_status = 'paid' THEN 'pagamento_confirmado'
           ELSE 'pagamento_reaberto' END,
      OLD.payment_status::text,
      NEW.payment_status::text,
      v_det, auth.uid(), now()
    );
  END IF;

  IF NEW.status = 'cancelled' AND OLD.status IS DISTINCT FROM 'cancelled' THEN
    INSERT INTO public.sale_events (sale_id, tipo, de, para, detalhe, por, em)
    VALUES (NEW.id, 'anulacao', OLD.status::text, 'cancelled', v_det, auth.uid(), now());
  END IF;

  -- Correcção do valor (sem mudança de estado). `OLD.total_amount <> 0` porque
  -- uma venda nasce a zero e é o totalizador dos itens que lhe põe o valor:
  -- isso não é uma correcção, é o parto da venda.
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
-- 3. `register_sale` — A GESTÃO DECIDE O ESTADO, O COLABORADOR NÃO
-- -----------------------------------------------------------------------------
-- A assinatura ganha um oitavo argumento, por isso a versão de sete sai
-- primeiro (`CREATE OR REPLACE` com assinatura diferente criava uma segunda
-- função ao lado e o PostgREST deixava de saber qual chamar).
DROP FUNCTION IF EXISTS public.register_sale(
  jsonb, uuid, text, public.payment_status, text, text, uuid);

CREATE OR REPLACE FUNCTION public.register_sale(
  p_items          jsonb,
  p_customer_id    uuid DEFAULT NULL,
  p_payment_method text DEFAULT NULL,
  p_payment_status public.payment_status DEFAULT 'pending',
  p_notes          text DEFAULT NULL,
  p_client_ref     text DEFAULT NULL,
  p_seller_id      uuid DEFAULT NULL,
  p_estado         text DEFAULT NULL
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
  v_estado   text;
  v_existing public.sales;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'É necessário iniciar sessão' USING ERRCODE = '28000';
  END IF;

  IF NOT public.is_seller() THEN
    RAISE EXCEPTION 'Apenas vendedores podem registar vendas' USING ERRCODE = '42501';
  END IF;

  -- ------------------------------------------------------------ o estado
  -- Só a gestão decide o estado no registo. Quem não for gestão e tentar
  -- indicá-lo leva com 42501 — é mais honesto do que aceitar o argumento e
  -- deitá-lo fora, porque o erro diz ao cliente o que aconteceu.
  IF p_estado IS NOT NULL AND NOT public.is_manager() THEN
    RAISE EXCEPTION 'Só a gestão define o estado da venda ao registá-la.'
      USING ERRCODE = '42501';
  END IF;

  IF p_estado IS NOT NULL AND p_estado NOT IN ('pago', 'nao_pago') THEN
    RAISE EXCEPTION 'Estado inválido: use «pago» ou «nao_pago».' USING ERRCODE = '22023';
  END IF;

  v_estado := CASE
    -- Colaborador (e balcão de loja): sempre por validar.
    WHEN NOT public.is_manager() THEN 'pendente_validacao'
    WHEN p_estado = 'pago'      THEN 'pago'
    -- «Não pago» — e a omissão — é uma venda validada a aguardar pagamento.
    -- Nunca se confirma dinheiro por omissão.
    ELSE 'validada'
  END;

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

  IF p_client_ref IS NOT NULL THEN
    SELECT * INTO v_existing
    FROM public.sales s
    WHERE s.seller_id = v_seller AND s.client_ref = p_client_ref;

    IF FOUND THEN
      RETURN jsonb_build_object(
        'sale_id', v_existing.id,
        'reference', v_existing.reference,
        'total', v_existing.total_amount,
        'estado', v_existing.estado_venda,
        'duplicated', true
      );
    END IF;
  END IF;

  v_ref := public.generate_sale_reference();
  v_prov := public.my_province();

  IF v_prov IS NULL AND public.is_manager() THEN
    SELECT pr.id INTO v_prov FROM public.provincias pr WHERE pr.is_default LIMIT 1;
  END IF;

  -- O `p_payment_status` continua sem mandar: o estado é `v_estado` e o
  -- gatilho escreve o `payment_status` a partir dele.
  INSERT INTO public.sales (
    reference, client_ref, seller_id, customer_id, payment_method,
    payment_status, notes, is_offline, sync_status, provincia_id, estado_venda
  )
  VALUES (
    v_ref, p_client_ref, v_seller, p_customer_id,
    NULLIF(btrim(p_payment_method), ''), 'pending',
    NULLIF(btrim(p_notes), ''), p_client_ref IS NOT NULL, 'synced', v_prov,
    v_estado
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
    -- ao da tabela não é alteração.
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
        product_id, provincia_id, inventory_id, type, quantity,
        previous_quantity, new_quantity, reference, notes, created_by
      )
      VALUES (
        v_prod.id, v_prov, v_inv.id, 'out', v_qty, v_inv.quantity, v_inv.quantity - v_qty,
        v_ref,
        CASE WHEN v_estado = 'pendente_validacao'
             THEN 'Venda registada (por validar)'
             ELSE 'Venda registada pela gestão' END,
        v_uid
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
    'estado', v_estado,
    'duplicated', false,
    'seller_id', v_seller
  );
END;
$$;


-- -----------------------------------------------------------------------------
-- 4. `register_sale_by_phone` — O MESMO, COM O TELEFONE DO CLIENTE
-- -----------------------------------------------------------------------------
DROP FUNCTION IF EXISTS public.register_sale_by_phone(
  jsonb, text, text, public.payment_status, text, text, text, uuid);

CREATE OR REPLACE FUNCTION public.register_sale_by_phone(
  p_items          jsonb,
  p_customer_phone text,
  p_payment_method text DEFAULT NULL,
  p_payment_status public.payment_status DEFAULT 'pending',
  p_notes          text DEFAULT NULL,
  p_client_ref     text DEFAULT NULL,
  p_customer_name  text DEFAULT NULL,
  p_seller_id      uuid DEFAULT NULL,
  p_estado         text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_uid         uuid := auth.uid();
  v_seller      uuid := COALESCE(p_seller_id, auth.uid());
  v_phone       text;
  v_nome        text := NULLIF(btrim(COALESCE(p_customer_name, '')), '');
  v_cliente     uuid;
  v_carteira    jsonb;
  v_sale        jsonb;
  v_sale_id     uuid;
  v_reservado   boolean := false;
  v_conquistado boolean := false;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'É necessário iniciar sessão' USING ERRCODE = '28000';
  END IF;

  IF NOT public.is_seller() THEN
    RAISE EXCEPTION 'Apenas vendedores podem registar vendas' USING ERRCODE = '42501';
  END IF;

  -- Quem fica com o cliente é o colaborador da venda, não quem carregou no
  -- botão: a carteira, a reserva e a comissão têm de ser todas da mesma pessoa.
  IF v_seller <> v_uid AND NOT public.is_manager() THEN
    RAISE EXCEPTION 'Só a gestão regista vendas em nome de outra pessoa'
      USING ERRCODE = '42501';
  END IF;

  -- O estado é decidido dentro do `register_sale`, com a mesma regra; aqui
  -- só se recusa cedo quem não tem direito a indicá-lo.
  IF p_estado IS NOT NULL AND NOT public.is_manager() THEN
    RAISE EXCEPTION 'Só a gestão define o estado da venda ao registá-la.'
      USING ERRCODE = '42501';
  END IF;

  v_phone := public.normalize_phone(p_customer_phone);
  IF v_phone IS NULL THEN
    RAISE EXCEPTION 'Telefone inválido. Use o formato +244 9xx xxx xxx'
      USING ERRCODE = '22023';
  END IF;

  SELECT p.id INTO v_cliente FROM public.profiles p WHERE p.phone = v_phone;

  IF v_cliente IS NOT NULL THEN
    -- O vínculo tem de existir **antes** da venda: `register_sale` recusa um
    -- `customer_id` que ainda não esteja na carteira de quem vende.
    v_carteira := public.garantir_cliente_na_carteira(v_cliente, v_seller);

    IF NOT (v_carteira->>'ok')::boolean THEN
      RAISE EXCEPTION '%', COALESCE(
        v_carteira->>'message',
        'Este cliente já está associado a outro colaborador.'
      ) USING ERRCODE = '42501';
    END IF;

    v_conquistado := true;
  END IF;

  v_sale := public.register_sale(
    p_items, v_cliente, p_payment_method, p_payment_status, p_notes,
    p_client_ref, v_seller, p_estado
  );

  v_sale_id := (v_sale->>'sale_id')::uuid;

  -- O telefone fica na venda nos dois casos: é o que liga a compra à pessoa
  -- mesmo que o `customer_id` falte por algum motivo.
  UPDATE public.sales s
  SET customer_phone = v_phone, updated_at = now()
  WHERE s.id = v_sale_id;

  IF v_cliente IS NOT NULL THEN
    -- Havia uma reserva antiga com este número (o cliente era uma promessa e
    -- já abriu conta)? Fecha-se aqui. O erro é engolido de propósito: a venda
    -- já está gravada e uma reserva que fique aberta resolve-se no próximo
    -- registo, ao passo que perder a venda não se resolve.
    BEGIN
      PERFORM public.ligar_reserva_ao_cliente(v_cliente);
    EXCEPTION WHEN OTHERS THEN
      NULL;
    END;
  ELSE
    -- Conta por abrir: reserva-se o número para o colaborador da venda, já com
    -- o nome que ele escreveu. Se o número já estiver reservado por outro, não
    -- se lhe toca — a exclusividade vale também para quem ainda não tem conta.
    INSERT INTO public.reserved_customers (
      seller_id, created_by, full_name, phone, provincia_id, status
    )
    VALUES (v_seller, v_uid, v_nome, v_phone, public.my_province(), 'reservado')
    ON CONFLICT (phone) DO UPDATE
      SET full_name = COALESCE(reserved_customers.full_name, EXCLUDED.full_name)
      WHERE reserved_customers.seller_id = v_seller;

    SELECT EXISTS (
      SELECT 1 FROM public.reserved_customers r
      WHERE r.phone = v_phone AND r.seller_id = v_seller AND r.status = 'reservado'
    ) INTO v_reservado;
  END IF;

  RETURN v_sale || jsonb_build_object(
    'customer_phone', v_phone,
    'customer_id', v_cliente,
    'customer_name', v_nome,
    'conquistado', v_conquistado,
    'reservado', v_reservado,
    'carteira', v_carteira
  );
END;
$$;


-- -----------------------------------------------------------------------------
-- 5. `registar_venda_loja` — O BALCÃO DA LOJA
-- -----------------------------------------------------------------------------
-- O balcão não tem campo de estado (a regra é do formulário de registo da
-- gestão), mas a regra de quem regista é a mesma em todo o lado: um
-- colaborador de loja continua a deixar a venda por validar; a gestão nunca
-- deixa uma venda sua pendente de validação. Como aqui não há escolha, a venda
-- da gestão nasce validada e **não paga** — o pagamento confirma-se depois,
-- na fila da gestão.
DROP FUNCTION IF EXISTS public.registar_venda_loja(
  jsonb, text, text, text, text, uuid, public.payment_status);

CREATE OR REPLACE FUNCTION public.registar_venda_loja(
  p_items          jsonb,
  p_payment_method text DEFAULT 'dinheiro',
  p_customer_phone text DEFAULT NULL,
  p_notes          text DEFAULT NULL,
  p_client_ref     text DEFAULT NULL,
  p_provincia_id   uuid DEFAULT NULL,
  p_payment_status public.payment_status DEFAULT 'paid',
  p_estado         text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_uid       uuid := auth.uid();
  v_prov      uuid := COALESCE(p_provincia_id, public.my_province());
  v_item      jsonb;
  v_prod      public.products;
  v_qty       int;
  v_price     numeric(12,2);
  v_total     numeric(12,2) := 0;
  v_stock     int;
  v_inv_id    uuid;
  v_sale_id   uuid;
  v_ref       text;
  v_existing  public.sales;
  v_telefone  text;
  v_estado    text;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'É necessário iniciar sessão' USING ERRCODE = '28000';
  END IF;

  IF NOT public.can_sell_at_store() THEN
    RAISE EXCEPTION 'Apenas a loja e a gerência podem registar vendas ao balcão'
      USING ERRCODE = '42501';
  END IF;

  IF NOT public.is_manager() AND v_prov IS DISTINCT FROM public.my_province() THEN
    RAISE EXCEPTION 'Só pode vender na sua província' USING ERRCODE = '42501';
  END IF;

  IF p_estado IS NOT NULL AND NOT public.is_manager() THEN
    RAISE EXCEPTION 'Só a gestão define o estado da venda ao registá-la.'
      USING ERRCODE = '42501';
  END IF;

  IF p_estado IS NOT NULL AND p_estado NOT IN ('pago', 'nao_pago') THEN
    RAISE EXCEPTION 'Estado inválido: use «pago» ou «nao_pago».' USING ERRCODE = '22023';
  END IF;

  v_estado := CASE
    WHEN NOT public.is_manager() THEN 'pendente_validacao'
    WHEN p_estado = 'pago'      THEN 'pago'
    ELSE 'validada'
  END;

  IF p_items IS NULL OR jsonb_typeof(p_items) <> 'array' OR jsonb_array_length(p_items) = 0 THEN
    RAISE EXCEPTION 'Nenhum produto indicado';
  END IF;

  IF p_client_ref IS NOT NULL THEN
    SELECT * INTO v_existing
    FROM public.sales s
    WHERE s.seller_id = v_uid AND s.client_ref = p_client_ref;

    IF FOUND THEN
      RETURN jsonb_build_object(
        'sale_id', v_existing.id,
        'reference', v_existing.reference,
        'total', v_existing.total_amount,
        'estado', v_existing.estado_venda,
        'duplicated', true
      );
    END IF;
  END IF;

  v_ref := public.generate_sale_reference();
  v_telefone := public.normalize_phone(p_customer_phone);

  INSERT INTO public.sales (
    reference, client_ref, seller_id, total_amount, payment_status,
    payment_method, notes, provincia_id, is_offline, sync_status, estado_venda
  )
  VALUES (
    v_ref, p_client_ref, v_uid, 0, 'pending',
    NULLIF(btrim(COALESCE(p_payment_method, '')), ''),
    NULLIF(btrim(COALESCE(p_notes, '')), ''), v_prov, false, 'synced',
    v_estado
  )
  RETURNING id INTO v_sale_id;

  FOR v_item IN SELECT * FROM jsonb_array_elements(p_items)
  LOOP
    v_qty := GREATEST(COALESCE((v_item->>'quantity')::int, 0), 0);

    IF v_qty = 0 THEN
      RAISE EXCEPTION 'Quantidade inválida';
    END IF;

    SELECT * INTO v_prod FROM public.products
    WHERE id = (v_item->>'product_id')::uuid;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'Produto inexistente';
    END IF;

    -- Preço da base de dados. O que o browser manda é ignorado de propósito.
    v_price := COALESCE(v_prod.promotional_price, v_prod.official_price);

    v_inv_id := NULL;
    SELECT i.id, COALESCE(i.quantity, 0) INTO v_inv_id, v_stock
    FROM public.inventory i
    WHERE i.product_id = v_prod.id
      AND i.provincia_id IS NOT DISTINCT FROM v_prov
    FOR UPDATE;

    v_stock := COALESCE(v_stock, 0);

    IF v_stock < v_qty THEN
      RAISE EXCEPTION 'Stock insuficiente para «%»: pediu %, existem %',
        v_prod.name, v_qty, v_stock USING ERRCODE = '23514';
    END IF;

    IF v_inv_id IS NOT NULL THEN
      UPDATE public.inventory i
      SET quantity = i.quantity - v_qty,
          updated_at = now()
      WHERE i.id = v_inv_id;

      INSERT INTO public.inventory_movements (
        product_id, provincia_id, inventory_id, type, quantity,
        previous_quantity, new_quantity, reference, notes, created_by
      )
      VALUES (
        v_prod.id, v_prov, v_inv_id, 'out', v_qty, v_stock, v_stock - v_qty,
        v_ref,
        CASE WHEN v_estado = 'pendente_validacao'
             THEN 'Venda ao balcão (por validar)'
             ELSE 'Venda ao balcão registada pela gestão' END,
        v_uid
      );
    END IF;

    INSERT INTO public.sale_items (
      sale_id, product_id, quantity, unit_price, total_price, product_snapshot
    )
    VALUES (
      v_sale_id, v_prod.id, v_qty, v_price, v_price * v_qty,
      jsonb_build_object('name', v_prod.name, 'sku', v_prod.sku)
    );

    v_total := v_total + (v_price * v_qty);
  END LOOP;

  UPDATE public.sales SET total_amount = v_total, updated_at = now()
  WHERE id = v_sale_id;

  IF v_telefone IS NOT NULL THEN
    UPDATE public.sales
    SET notes = concat_ws(' · ', NULLIF(notes, ''), 'Contacto: ' || v_telefone)
    WHERE id = v_sale_id;
  END IF;

  RETURN jsonb_build_object(
    'sale_id', v_sale_id,
    'reference', v_ref,
    'total', v_total,
    'estado', v_estado,
    'items', jsonb_array_length(p_items),
    'provincia_id', v_prov
  );
END;
$$;


-- -----------------------------------------------------------------------------
-- 6. PERMISSÕES
-- -----------------------------------------------------------------------------
REVOKE ALL ON FUNCTION public.register_sale(
  jsonb, uuid, text, public.payment_status, text, text, uuid, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.register_sale_by_phone(
  jsonb, text, text, public.payment_status, text, text, text, uuid, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.registar_venda_loja(
  jsonb, text, text, text, text, uuid, public.payment_status, text) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION public.register_sale(
  jsonb, uuid, text, public.payment_status, text, text, uuid, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.register_sale_by_phone(
  jsonb, text, text, public.payment_status, text, text, text, uuid, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.registar_venda_loja(
  jsonb, text, text, text, text, uuid, public.payment_status, text) TO authenticated, service_role;


-- -----------------------------------------------------------------------------
-- 7. VERIFICAÇÃO
-- -----------------------------------------------------------------------------
--   -- uma só assinatura de cada função (a antiga não pode ter ficado ao lado)
--   SELECT p.proname, pg_get_function_identity_arguments(p.oid)
--   FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
--   WHERE n.nspname = 'public'
--     AND p.proname IN ('register_sale', 'register_sale_by_phone', 'registar_venda_loja');
--
--   -- nenhuma venda por validar com comissão a contar
--   SELECT count(*) FROM public.sale_commissions c
--   JOIN public.sales s ON s.id = c.sale_id
--   WHERE s.estado_venda IN ('pendente_validacao', 'rejeitada')
--     AND c.status <> 'cancelled';
--
--   -- nenhuma venda paga sem quem a confirmou
--   SELECT count(*) FROM public.sales
--   WHERE estado_venda = 'pago' AND payment_confirmed_by IS NULL;
-- =============================================================================
