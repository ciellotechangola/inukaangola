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
