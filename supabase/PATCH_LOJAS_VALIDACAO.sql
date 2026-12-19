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
