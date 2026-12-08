-- =============================================================================
--  INUKA ANGOLA — BASE DE DADOS · PARTE 03 DE 04
-- =============================================================================
--  COMO USAR
--  1. Supabase -> SQL Editor -> New query
--  2. Cole TODO este ficheiro
--  3. RUN
--  4. Só depois de terminar sem erros, avance para a parte seguinte.
--
--  APLICAR POR ORDEM. Este ficheiro cobre:
--     REVENDEDOR: PREÇO DE GROSSO, PEDIDOS E CANDIDATURAS
--     … até …
--     PREÇO EDITÁVEL POR QUEM VENDE
--
--  É idempotente: repetir uma parte não estraga nada.
--
--  Gerado por supabase/build-setup.mjs — não editar à mão.
-- =============================================================================


-- ###########################################################################
-- ##  REVENDEDOR: PREÇO DE GROSSO, PEDIDOS E CANDIDATURAS
-- ###########################################################################

-- =============================================================================
--  0026 — REVENDEDOR: COMPRA AO PREÇO DE GROSSO E REVENDE EM ANGOLA
-- =============================================================================
--  O QUE É
--    Um perfil novo — `reseller` — para quem compra em quantidade e revende.
--    Não é colaborador (não ganha comissão, não tem carteira de clientes) e
--    não é cliente final (não paga o preço de montra). Compra ao preço de
--    grosso, a partir de um mínimo de unidades, e trabalha com a gestão da sua
--    província e com a administração nacional.
--
--  O QUE ENTRA
--    1. Papel `reseller` e as competências que lhe pertencem.
--    2. `precos_revenda` — o preço de grosso de cada produto. Quando não está
--       escrito, cai num desconto sobre o preço de montra (configurável em
--       `platform_settings`), que é o «preço perto da África do Sul».
--    3. `revendedores` — a ficha aprovada: empresa ou pessoa, NIF, telefone,
--       província, loja, desconto próprio, mínimo de unidades e estado.
--    4. `revendedor_candidaturas` — o formulário público «Ser revendedor».
--    5. `revendedor_pedidos` + `revendedor_pedido_itens` — as solicitações de
--       grosso, com preço congelado no momento do pedido (o preço de amanhã
--       não reescreve o pedido de ontem).
--    6. Funções: `preco_revendedor`, `revendedor_catalogo`, `minha_revenda`,
--       `registar_pedido_revendedor`, `responder_pedido_revendedor`,
--       `decidir_candidatura_revendedor`, `actualizar_revendedor`.
--    7. RLS: o revendedor só vê o que é dele; o gestor vê a sua província; a
--       administração nacional vê tudo. O preço de grosso **nunca** é legível
--       por um cliente.
--
--  Idempotente. Nada é apagado. Pode correr mais do que uma vez.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. O PAPEL NOVO
-- -----------------------------------------------------------------------------
-- `ADD VALUE` não pode ser usado como valor do enum na mesma transacção em que
-- é criado. Tudo o que está abaixo compara `::text`; quem escreve o papel usa
-- `EXECUTE` (resolvido em tempo de execução, já depois do commit).
ALTER TYPE public.user_role ADD VALUE IF NOT EXISTS 'reseller';

-- -----------------------------------------------------------------------------
-- 2. COMPETÊNCIAS
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.is_reseller()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT public.current_user_role()::text = 'reseller';
$$;

-- -----------------------------------------------------------------------------
-- 3. PREÇO DE GROSSO
-- -----------------------------------------------------------------------------
-- Uma linha por produto, escrita pela gestão. A ausência de linha **não** é
-- erro: significa «aplica o desconto da empresa». `NULL` nunca é zero.
CREATE TABLE IF NOT EXISTS public.precos_revenda (
  product_id  uuid PRIMARY KEY REFERENCES public.products(id) ON DELETE CASCADE,
  preco       numeric(12,2) NOT NULL CHECK (preco >= 0),
  nota        text,
  updated_by  uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  updated_at  timestamptz NOT NULL DEFAULT now()
);

-- Os dois números que mandam no grosso. Ficam em `platform_settings` para não
-- haver um valor mágico escondido no código.
INSERT INTO public.platform_settings (key, value)
VALUES
  ('revenda_desconto', '{"value": 0.35}'::jsonb),
  ('revenda_minimo',   '{"value": 5}'::jsonb)
ON CONFLICT (key) DO NOTHING;

CREATE OR REPLACE FUNCTION public.config_revenda(p_chave text, p_fallback numeric)
RETURNS numeric
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT COALESCE(
    (SELECT NULLIF(ps.value ->> 'value', '')::numeric
     FROM public.platform_settings ps WHERE ps.key = p_chave),
    p_fallback
  );
$$;

-- -----------------------------------------------------------------------------
-- 4. A FICHA DO REVENDEDOR
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.revendedores (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id         uuid UNIQUE REFERENCES auth.users(id) ON DELETE SET NULL,
  tipo            text NOT NULL DEFAULT 'pessoa' CHECK (tipo IN ('pessoa', 'empresa')),
  nome            text NOT NULL CHECK (length(btrim(nome)) >= 2),
  nif             text,
  telefone        text NOT NULL,
  email           text,
  provincia_id    uuid REFERENCES public.provincias(id) ON DELETE SET NULL,
  loja_id         uuid REFERENCES public.lojas(id) ON DELETE SET NULL,
  manager_id      uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  desconto        numeric(5,4) CHECK (desconto IS NULL OR (desconto >= 0 AND desconto <= 0.9)),
  minimo_unidades int NOT NULL DEFAULT 5 CHECK (minimo_unidades >= 1),
  status          text NOT NULL DEFAULT 'activo'
                  CHECK (status IN ('activo', 'suspenso', 'encerrado')),
  nota            text,
  created_by      uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at      timestamptz NOT NULL DEFAULT now(),
  updated_at      timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS revendedores_provincia_idx ON public.revendedores (provincia_id);
CREATE INDEX IF NOT EXISTS revendedores_status_idx    ON public.revendedores (status);
CREATE UNIQUE INDEX IF NOT EXISTS revendedores_nif_uidx
  ON public.revendedores (upper(nif)) WHERE nif IS NOT NULL;

-- Agora que a tabela existe, as funções que a leem podem ser criadas. Uma
-- função `LANGUAGE sql` é analisada na criação: se apontasse para uma tabela
-- ainda inexistente, a migração parava aqui.
CREATE OR REPLACE FUNCTION public.meu_revendedor()
RETURNS uuid
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT r.id
  FROM public.revendedores r
  WHERE r.user_id = auth.uid()
  ORDER BY r.created_at
  LIMIT 1;
$$;

/** Revendedor activo? É esta a condição para comprar ao preço de grosso. */
CREATE OR REPLACE FUNCTION public.revendedor_activo()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.revendedores r
    WHERE r.user_id = auth.uid() AND r.status = 'activo'
  );
$$;

-- -----------------------------------------------------------------------------
-- 5. CANDIDATURAS PÚBLICAS
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.revendedor_candidaturas (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  tipo          text NOT NULL DEFAULT 'pessoa' CHECK (tipo IN ('pessoa', 'empresa')),
  nome          text NOT NULL CHECK (length(btrim(nome)) >= 2),
  telefone      text NOT NULL,
  email         text,
  nif           text,
  provincia_id  uuid REFERENCES public.provincias(id) ON DELETE SET NULL,
  mensagem      text,
  status        text NOT NULL DEFAULT 'novo'
                CHECK (status IN ('novo', 'em_contacto', 'aprovado', 'recusado')),
  origem        text,
  revendedor_id uuid REFERENCES public.revendedores(id) ON DELETE SET NULL,
  handled_at    timestamptz,
  handled_by    uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  created_at    timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS revendedor_candidaturas_provincia_idx
  ON public.revendedor_candidaturas (provincia_id);
CREATE INDEX IF NOT EXISTS revendedor_candidaturas_status_idx
  ON public.revendedor_candidaturas (status);
CREATE INDEX IF NOT EXISTS revendedor_candidaturas_telefone_idx
  ON public.revendedor_candidaturas (telefone);

-- -----------------------------------------------------------------------------
-- 6. PEDIDOS DE GROSSO
-- -----------------------------------------------------------------------------
CREATE SEQUENCE IF NOT EXISTS public.revendedor_pedido_numero;

CREATE TABLE IF NOT EXISTS public.revendedor_pedidos (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  numero          text UNIQUE NOT NULL,
  revendedor_id   uuid NOT NULL REFERENCES public.revendedores(id) ON DELETE CASCADE,
  provincia_id    uuid REFERENCES public.provincias(id) ON DELETE SET NULL,
  loja_id         uuid REFERENCES public.lojas(id) ON DELETE SET NULL,
  status          text NOT NULL DEFAULT 'novo'
                  CHECK (status IN ('novo', 'em_analise', 'cotado', 'aprovado',
                                    'enviado', 'entregue', 'cancelado')),
  mensagem        text,
  total_unidades  int NOT NULL DEFAULT 0 CHECK (total_unidades >= 0),
  valor_estimado  numeric(14,2) NOT NULL DEFAULT 0 CHECK (valor_estimado >= 0),
  resposta        text,
  respondido_por  uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  respondido_at   timestamptz,
  created_at      timestamptz NOT NULL DEFAULT now(),
  updated_at      timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS revendedor_pedidos_revendedor_idx
  ON public.revendedor_pedidos (revendedor_id);
CREATE INDEX IF NOT EXISTS revendedor_pedidos_provincia_idx
  ON public.revendedor_pedidos (provincia_id);
CREATE INDEX IF NOT EXISTS revendedor_pedidos_status_idx
  ON public.revendedor_pedidos (status);

CREATE TABLE IF NOT EXISTS public.revendedor_pedido_itens (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  pedido_id       uuid NOT NULL REFERENCES public.revendedor_pedidos(id) ON DELETE CASCADE,
  product_id      uuid REFERENCES public.products(id) ON DELETE SET NULL,
  -- Nome e preço ficam congelados: o catálogo muda, o pedido de ontem não.
  nome_produto    text NOT NULL,
  sku             text,
  quantidade      int NOT NULL CHECK (quantidade > 0),
  preco_unitario  numeric(12,2) NOT NULL CHECK (preco_unitario >= 0),
  subtotal        numeric(14,2) NOT NULL CHECK (subtotal >= 0),
  created_at      timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS revendedor_pedido_itens_pedido_idx
  ON public.revendedor_pedido_itens (pedido_id);

-- -----------------------------------------------------------------------------
-- 7. CATÁLOGO DE GROSSO
-- -----------------------------------------------------------------------------
-- Preço de uma unidade para revenda.
--
--   1. Se a gestão escreveu um preço de grosso para o produto, é esse.
--   2. Senão, desconto sobre o preço de montra: o do revendedor quando tem um
--      próprio; o da empresa quando não tem.
--
-- Nunca desce abaixo de 0 e nunca passa dos 90% de desconto — um erro de
-- digitação (ex.: 3,5 em vez de 0,35) não pode dar produto de graça.
CREATE OR REPLACE FUNCTION public.preco_revendedor(
  p_produto     uuid,
  p_revendedor  uuid DEFAULT NULL
)
RETURNS numeric
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT COALESCE(
    (SELECT pr.preco FROM public.precos_revenda pr WHERE pr.product_id = p_produto),
    round(
      prod.official_price * (
        1 - LEAST(0.9, GREATEST(0,
          COALESCE(
            (SELECT r.desconto FROM public.revendedores r WHERE r.id = p_revendedor),
            public.config_revenda('revenda_desconto', 0.35)
          )
        ))
      ),
      2
    )
  )
  FROM public.products prod
  WHERE prod.id = p_produto;
$$;

-- Devolve uma linha por produto activo, com o preço de montra ao lado do preço
-- de grosso — o revendedor tem de ver a margem, não só o número final.
--
-- `stock` é o disponível nas lojas da província do revendedor. `NULL` quer
-- dizer «sem inventário registado» (≠ 0): mostra-se «sob consulta».
CREATE OR REPLACE FUNCTION public.revendedor_catalogo(p_provincia uuid DEFAULT NULL)
RETURNS TABLE (
  product_id     uuid,
  nome           text,
  sku            text,
  categoria      text,
  imagem         text,
  preco_loja     numeric,
  preco_grosso   numeric,
  desconto_pct   numeric,
  minimo         int,
  stock          int
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_rev     uuid := public.meu_revendedor();
  v_prov    uuid := p_provincia;
  v_minimo  int;
BEGIN
  IF NOT (public.is_reseller() OR public.is_manager()) THEN
    RAISE EXCEPTION 'Catálogo de grosso reservado a revendedores.'
      USING ERRCODE = '42501';
  END IF;

  IF v_prov IS NULL THEN
    SELECT COALESCE(r.provincia_id, public.my_province()) INTO v_prov
    FROM public.revendedores r WHERE r.id = v_rev;
    v_prov := COALESCE(v_prov, p_provincia);
  END IF;

  SELECT COALESCE(r.minimo_unidades,
                  public.config_revenda('revenda_minimo', 5)::int)
  INTO v_minimo
  FROM (SELECT 1) x
  LEFT JOIN public.revendedores r ON r.id = v_rev;

  RETURN QUERY
  SELECT p.id,
         p.name,
         p.sku,
         c.name,
         (SELECT pi.url FROM public.product_images pi
          WHERE pi.product_id = p.id AND pi.url IS NOT NULL
          ORDER BY pi.is_primary DESC, pi.sort_order LIMIT 1),
         COALESCE(p.promotional_price, p.official_price)::numeric,
         public.preco_revendedor(p.id, v_rev),
         round(
           100 * (1 - public.preco_revendedor(p.id, v_rev)
                      / NULLIF(COALESCE(p.promotional_price, p.official_price), 0)),
           1
         ),
         v_minimo,
         (SELECT CASE WHEN count(*) = 0 THEN NULL
                      ELSE GREATEST(0, sum(i.quantity - i.reserved_quantity))::int
                 END
          FROM public.inventory i
          WHERE i.product_id = p.id
            AND (v_prov IS NULL OR i.provincia_id = v_prov))
  FROM public.products p
  LEFT JOIN public.categories c ON c.id = p.category_id
  WHERE p.is_active
  ORDER BY c.name NULLS LAST, p.name;
END;
$$;

-- -----------------------------------------------------------------------------
-- 8. REGISTAR UM PEDIDO
-- -----------------------------------------------------------------------------
-- O preço é calculado **aqui**, nunca vem do browser. O mínimo de unidades é
-- validado por linha — pedir 3 de um produto que exige 5 é recusado antes de
-- existir pedido.
CREATE OR REPLACE FUNCTION public.registar_pedido_revendedor(
  p_itens    jsonb,
  p_mensagem text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_rev        public.revendedores;
  v_item       jsonb;
  v_prod       uuid;
  v_qtd        int;
  v_preco      numeric;
  v_nome       text;
  v_sku        text;
  v_pedido     uuid;
  v_numero     text;
  v_total_u    int := 0;
  v_total_v    numeric := 0;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Sessão necessária' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_rev
  FROM public.revendedores r
  WHERE r.user_id = auth.uid() AND r.status = 'activo';

  IF v_rev.id IS NULL THEN
    RAISE EXCEPTION 'Só revendedores activos podem fazer pedidos.'
      USING ERRCODE = '42501';
  END IF;

  IF p_itens IS NULL OR jsonb_typeof(p_itens) <> 'array'
     OR jsonb_array_length(p_itens) = 0 THEN
    RAISE EXCEPTION 'O pedido está vazio.';
  END IF;

  v_numero := 'RV-' || to_char(now(), 'YYYY') || '-' ||
              lpad(nextval('public.revendedor_pedido_numero')::text, 4, '0');

  INSERT INTO public.revendedor_pedidos
    (numero, revendedor_id, provincia_id, loja_id, mensagem)
  VALUES
    (v_numero, v_rev.id, v_rev.provincia_id,
     COALESCE(v_rev.loja_id, public.loja_da_provincia(v_rev.provincia_id)),
     NULLIF(btrim(COALESCE(p_mensagem, '')), ''))
  RETURNING id INTO v_pedido;

  FOR v_item IN SELECT * FROM jsonb_array_elements(p_itens)
  LOOP
    v_prod := NULLIF(v_item ->> 'product_id', '')::uuid;
    v_qtd  := COALESCE(NULLIF(v_item ->> 'quantidade', '')::int, 0);

    IF v_prod IS NULL THEN
      RAISE EXCEPTION 'Há uma linha sem produto.';
    END IF;

    IF v_qtd < v_rev.minimo_unidades THEN
      RAISE EXCEPTION 'Cada produto exige pelo menos % unidades.',
        v_rev.minimo_unidades;
    END IF;

    SELECT p.name, p.sku INTO v_nome, v_sku
    FROM public.products p
    WHERE p.id = v_prod AND p.is_active;

    IF v_nome IS NULL THEN
      RAISE EXCEPTION 'Há um produto indisponível no pedido.';
    END IF;

    v_preco := public.preco_revendedor(v_prod, v_rev.id);

    INSERT INTO public.revendedor_pedido_itens
      (pedido_id, product_id, nome_produto, sku, quantidade, preco_unitario, subtotal)
    VALUES
      (v_pedido, v_prod, v_nome, v_sku, v_qtd, v_preco, round(v_preco * v_qtd, 2));

    v_total_u := v_total_u + v_qtd;
    v_total_v := v_total_v + round(v_preco * v_qtd, 2);
  END LOOP;

  UPDATE public.revendedor_pedidos
  SET total_unidades = v_total_u,
      valor_estimado = v_total_v,
      updated_at = now()
  WHERE id = v_pedido;

  RETURN jsonb_build_object(
    'id', v_pedido,
    'numero', v_numero,
    'total_unidades', v_total_u,
    'valor_estimado', v_total_v
  );
END;
$$;

-- A gestão responde: marca o estado e deixa uma nota ao revendedor.
CREATE OR REPLACE FUNCTION public.responder_pedido_revendedor(
  p_pedido   uuid,
  p_status   text,
  p_resposta text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_ped public.revendedor_pedidos;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Só a gestão responde a pedidos' USING ERRCODE = '42501';
  END IF;

  IF p_status NOT IN ('em_analise', 'cotado', 'aprovado', 'enviado',
                      'entregue', 'cancelado') THEN
    RAISE EXCEPTION 'Estado inválido: %', p_status;
  END IF;

  SELECT * INTO v_ped FROM public.revendedor_pedidos WHERE id = p_pedido;
  IF v_ped.id IS NULL THEN
    RAISE EXCEPTION 'Pedido não encontrado';
  END IF;

  IF NOT public.can_manage_province(v_ped.provincia_id) THEN
    RAISE EXCEPTION 'Este pedido não é da província que gere.'
      USING ERRCODE = '42501';
  END IF;

  UPDATE public.revendedor_pedidos
  SET status = p_status,
      resposta = COALESCE(NULLIF(btrim(COALESCE(p_resposta, '')), ''), resposta),
      respondido_por = auth.uid(),
      respondido_at = now(),
      updated_at = now()
  WHERE id = p_pedido;

  RETURN jsonb_build_object('ok', true, 'status', p_status);
END;
$$;

-- -----------------------------------------------------------------------------
-- 9. PAINEL DO REVENDEDOR
-- -----------------------------------------------------------------------------
-- Tudo o que o ecrã de entrada precisa numa só chamada: a ficha, os números e
-- as duas pessoas com quem pode falar (gerente da província e administração
-- nacional).
CREATE OR REPLACE FUNCTION public.minha_revenda()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_rev      public.revendedores;
  v_prov     text;
  v_gestor   uuid;
  v_gestor_n text;
  v_nac      uuid;
  v_nac_n    text;
BEGIN
  SELECT * INTO v_rev FROM public.revendedores r WHERE r.user_id = auth.uid();
  IF v_rev.id IS NULL THEN
    RETURN jsonb_build_object('revendedor', NULL);
  END IF;

  SELECT pr.nome INTO v_prov
  FROM public.provincias pr WHERE pr.id = v_rev.provincia_id;

  -- Gerente da província (o que acompanha este revendedor, se existir). A
  -- administração nacional fica de fora desta escolha mesmo quando está
  -- sediada na província: quem responde ao revendedor é o gerente local.
  SELECT p.id, p.full_name INTO v_gestor, v_gestor_n
  FROM public.profiles p
  WHERE p.role = 'manager'::public.user_role
    AND p.is_active
    AND (
      p.id = v_rev.manager_id
      OR (v_rev.manager_id IS NULL
          AND p.provincia_id = v_rev.provincia_id
          AND NOT p.is_national_admin)
    )
  ORDER BY (p.id = v_rev.manager_id) DESC, p.created_at
  LIMIT 1;

  -- Província sem gerente próprio: aceita-se qualquer gestor da província,
  -- para o revendedor não ficar sem ninguém com quem falar.
  IF v_gestor IS NULL THEN
    SELECT p.id, p.full_name INTO v_gestor, v_gestor_n
    FROM public.profiles p
    WHERE p.role = 'manager'::public.user_role
      AND p.is_active
      AND p.provincia_id = v_rev.provincia_id
    ORDER BY p.created_at
    LIMIT 1;
  END IF;

  -- Administração nacional: sem província ou marcada como nacional.
  SELECT p.id, p.full_name INTO v_nac, v_nac_n
  FROM public.profiles p
  WHERE p.role = 'manager'::public.user_role
    AND p.is_active
    AND (p.is_national_admin OR p.provincia_id IS NULL)
    AND p.id <> COALESCE(v_gestor, '00000000-0000-0000-0000-000000000000'::uuid)
  ORDER BY p.created_at
  LIMIT 1;

  RETURN jsonb_build_object(
    'revendedor', jsonb_build_object(
      'id', v_rev.id,
      'tipo', v_rev.tipo,
      'nome', v_rev.nome,
      'nif', v_rev.nif,
      'telefone', v_rev.telefone,
      'email', v_rev.email,
      'provincia_id', v_rev.provincia_id,
      'provincia', v_prov,
      'loja_id', v_rev.loja_id,
      'desconto', COALESCE(v_rev.desconto,
                           public.config_revenda('revenda_desconto', 0.35)),
      'minimo_unidades', v_rev.minimo_unidades,
      'status', v_rev.status,
      'nota', v_rev.nota
    ),
    'stats', jsonb_build_object(
      'pedidos', (SELECT count(*) FROM public.revendedor_pedidos p
                  WHERE p.revendedor_id = v_rev.id),
      'em_curso', (SELECT count(*) FROM public.revendedor_pedidos p
                   WHERE p.revendedor_id = v_rev.id
                     AND p.status IN ('novo','em_analise','cotado','aprovado')),
      'entregues', (SELECT count(*) FROM public.revendedor_pedidos p
                    WHERE p.revendedor_id = v_rev.id AND p.status = 'entregue'),
      'valor_total', (SELECT COALESCE(sum(p.valor_estimado), 0)
                      FROM public.revendedor_pedidos p
                      WHERE p.revendedor_id = v_rev.id AND p.status <> 'cancelado'),
      'valor_em_curso', (SELECT COALESCE(sum(p.valor_estimado), 0)
                         FROM public.revendedor_pedidos p
                         WHERE p.revendedor_id = v_rev.id
                           AND p.status IN ('novo','em_analise','cotado','aprovado'))
    ),
    'gestores', jsonb_build_object(
      'provincia', CASE WHEN v_gestor IS NULL THEN NULL
                        ELSE jsonb_build_object('id', v_gestor, 'nome', v_gestor_n) END,
      'nacional',  CASE WHEN v_nac IS NULL THEN NULL
                        ELSE jsonb_build_object('id', v_nac, 'nome', v_nac_n) END
    )
  );
END;
$$;

-- -----------------------------------------------------------------------------
-- 10. GESTÃO DE CANDIDATURAS E FICHAS
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.decidir_candidatura_revendedor(
  p_id     uuid,
  p_estado text
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_cand public.revendedor_candidaturas;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Só a gestão trata candidaturas' USING ERRCODE = '42501';
  END IF;

  IF p_estado NOT IN ('em_contacto', 'aprovado', 'recusado') THEN
    RAISE EXCEPTION 'Estado inválido: %', p_estado;
  END IF;

  SELECT * INTO v_cand FROM public.revendedor_candidaturas WHERE id = p_id;
  IF v_cand.id IS NULL THEN
    RAISE EXCEPTION 'Candidatura não encontrada';
  END IF;

  IF NOT public.can_manage_province(v_cand.provincia_id) THEN
    RAISE EXCEPTION 'Esta candidatura não é da província que gere.'
      USING ERRCODE = '42501';
  END IF;

  UPDATE public.revendedor_candidaturas
  SET status = p_estado,
      handled_at = now(),
      handled_by = auth.uid()
  WHERE id = p_id;
END;
$$;

-- Editar o que a gestão controla numa ficha já criada. `NULL` = não mexer;
-- `p_limpar_desconto` devolve o revendedor ao desconto da empresa.
CREATE OR REPLACE FUNCTION public.actualizar_revendedor(
  p_id              uuid,
  p_desconto        numeric DEFAULT NULL,
  p_minimo          int     DEFAULT NULL,
  p_status          text    DEFAULT NULL,
  p_nota            text    DEFAULT NULL,
  p_limpar_desconto boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_rev public.revendedores;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Só a gestão altera fichas de revendedor' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_rev FROM public.revendedores WHERE id = p_id;
  IF v_rev.id IS NULL THEN
    RAISE EXCEPTION 'Revendedor não encontrado';
  END IF;

  IF NOT public.can_manage_province(v_rev.provincia_id) THEN
    RAISE EXCEPTION 'Este revendedor não é da província que gere.'
      USING ERRCODE = '42501';
  END IF;

  IF p_status IS NOT NULL
     AND p_status NOT IN ('activo', 'suspenso', 'encerrado') THEN
    RAISE EXCEPTION 'Estado inválido: %', p_status;
  END IF;

  UPDATE public.revendedores
  SET desconto = CASE
        WHEN p_limpar_desconto THEN NULL
        WHEN p_desconto IS NULL THEN desconto
        ELSE LEAST(0.9, GREATEST(0, p_desconto))
      END,
      minimo_unidades = COALESCE(p_minimo, minimo_unidades),
      status = COALESCE(p_status, status),
      nota = COALESCE(NULLIF(btrim(COALESCE(p_nota, '')), ''), nota),
      updated_at = now()
  WHERE id = p_id;

  RETURN jsonb_build_object('ok', true);
END;
$$;

-- Definir o preço de grosso de um produto (gestão).
CREATE OR REPLACE FUNCTION public.definir_preco_revenda(
  p_produto uuid,
  p_preco   numeric,
  p_nota    text DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Só a gestão define preços de grosso' USING ERRCODE = '42501';
  END IF;

  IF p_preco IS NULL OR p_preco < 0 THEN
    RAISE EXCEPTION 'Preço inválido';
  END IF;

  INSERT INTO public.precos_revenda (product_id, preco, nota, updated_by, updated_at)
  VALUES (p_produto, p_preco, NULLIF(btrim(COALESCE(p_nota, '')), ''), auth.uid(), now())
  ON CONFLICT (product_id) DO UPDATE
  SET preco = EXCLUDED.preco,
      nota = COALESCE(EXCLUDED.nota, public.precos_revenda.nota),
      updated_by = EXCLUDED.updated_by,
      updated_at = now();
END;
$$;

-- Voltar ao desconto da empresa num produto.
CREATE OR REPLACE FUNCTION public.limpar_preco_revenda(p_produto uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Só a gestão define preços de grosso' USING ERRCODE = '42501';
  END IF;
  DELETE FROM public.precos_revenda WHERE product_id = p_produto;
END;
$$;

-- -----------------------------------------------------------------------------
-- 11. RLS
-- -----------------------------------------------------------------------------
ALTER TABLE public.precos_revenda          ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.revendedores            ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.revendedor_candidaturas ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.revendedor_pedidos      ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.revendedor_pedido_itens ENABLE ROW LEVEL SECURITY;

-- Preços de grosso: só revendedores e gestão. Um cliente nunca lê isto.
DROP POLICY IF EXISTS precos_revenda_read ON public.precos_revenda;
CREATE POLICY precos_revenda_read ON public.precos_revenda
  FOR SELECT TO authenticated
  USING (public.is_reseller() OR public.is_manager());

DROP POLICY IF EXISTS precos_revenda_manager_write ON public.precos_revenda;
CREATE POLICY precos_revenda_manager_write ON public.precos_revenda
  FOR ALL TO authenticated
  USING (public.is_manager())
  WITH CHECK (public.is_manager());

-- Fichas: cada revendedor vê a sua; a gestão vê a província que acompanha.
DROP POLICY IF EXISTS revendedores_select ON public.revendedores;
CREATE POLICY revendedores_select ON public.revendedores
  FOR SELECT TO authenticated
  USING (
    user_id = auth.uid()
    OR (public.is_manager() AND public.can_see_province(provincia_id))
  );

DROP POLICY IF EXISTS revendedores_manager_write ON public.revendedores;
CREATE POLICY revendedores_manager_write ON public.revendedores
  FOR ALL TO authenticated
  USING (public.is_manager() AND public.can_manage_province(provincia_id))
  WITH CHECK (public.is_manager() AND public.can_manage_province(provincia_id));

-- Candidaturas: a gestão lê e trata. A escrita pública entra pela API, com
-- `service_role`, que não passa por estas políticas.
DROP POLICY IF EXISTS revendedor_candidaturas_select ON public.revendedor_candidaturas;
CREATE POLICY revendedor_candidaturas_select ON public.revendedor_candidaturas
  FOR SELECT TO authenticated
  USING (public.is_manager() AND public.can_see_province(provincia_id));

DROP POLICY IF EXISTS revendedor_candidaturas_update ON public.revendedor_candidaturas;
CREATE POLICY revendedor_candidaturas_update ON public.revendedor_candidaturas
  FOR UPDATE TO authenticated
  USING (public.is_manager() AND public.can_manage_province(provincia_id))
  WITH CHECK (public.is_manager() AND public.can_manage_province(provincia_id));

-- Pedidos: o revendedor vê os seus; a gestão vê os da sua província.
DROP POLICY IF EXISTS revendedor_pedidos_select ON public.revendedor_pedidos;
CREATE POLICY revendedor_pedidos_select ON public.revendedor_pedidos
  FOR SELECT TO authenticated
  USING (
    revendedor_id IN (
      SELECT r.id FROM public.revendedores r WHERE r.user_id = auth.uid()
    )
    OR (public.is_manager() AND public.can_see_province(provincia_id))
  );

DROP POLICY IF EXISTS revendedor_pedidos_update ON public.revendedor_pedidos;
CREATE POLICY revendedor_pedidos_update ON public.revendedor_pedidos
  FOR UPDATE TO authenticated
  USING (public.is_manager() AND public.can_manage_province(provincia_id))
  WITH CHECK (public.is_manager() AND public.can_manage_province(provincia_id));

DROP POLICY IF EXISTS revendedor_pedido_itens_select ON public.revendedor_pedido_itens;
CREATE POLICY revendedor_pedido_itens_select ON public.revendedor_pedido_itens
  FOR SELECT TO authenticated
  USING (
    EXISTS (
      SELECT 1
      FROM public.revendedor_pedidos p
      JOIN public.revendedores r ON r.id = p.revendedor_id
      WHERE p.id = revendedor_pedido_itens.pedido_id
        AND (
          r.user_id = auth.uid()
          OR (public.is_manager() AND public.can_see_province(p.provincia_id))
        )
    )
  );

-- -----------------------------------------------------------------------------
-- 12. PERMISSÕES
-- -----------------------------------------------------------------------------
GRANT EXECUTE ON FUNCTION public.is_reseller()                            TO authenticated;
GRANT EXECUTE ON FUNCTION public.meu_revendedor()                         TO authenticated;
GRANT EXECUTE ON FUNCTION public.revendedor_activo()                      TO authenticated;
GRANT EXECUTE ON FUNCTION public.config_revenda(text, numeric)            TO authenticated;
GRANT EXECUTE ON FUNCTION public.preco_revendedor(uuid, uuid)             TO authenticated;
GRANT EXECUTE ON FUNCTION public.revendedor_catalogo(uuid)                TO authenticated;
GRANT EXECUTE ON FUNCTION public.registar_pedido_revendedor(jsonb, text)  TO authenticated;
GRANT EXECUTE ON FUNCTION public.responder_pedido_revendedor(uuid, text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.minha_revenda()                          TO authenticated;
GRANT EXECUTE ON FUNCTION public.decidir_candidatura_revendedor(uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.actualizar_revendedor(uuid, numeric, int, text, text, boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.definir_preco_revenda(uuid, numeric, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.limpar_preco_revenda(uuid)               TO authenticated;


-- ###########################################################################
-- ##  CANDIDATURA A REVENDEDOR: DETALHE, RESPOSTA E ANTI-DUPLICADO
-- ###########################################################################

-- =============================================================================
-- 0027 — CANDIDATURA A REVENDEDOR: DETALHE, RESPOSTA E ANTI-DUPLICADO
-- =============================================================================
-- O formulário público passou a ter dois percursos — INDIVIDUAL (pessoa
-- singular) e EMPRESARIAL (empresa) — com campos próprios. O tipo já existia
-- (`pessoa` / `empresa`); o que faltava eram os campos que só fazem sentido
-- numa empresa e a resposta registada pela gestão.
--
-- O que entra:
--   1. `area_atuacao`    — em que ramo a empresa trabalha (opcional)
--   2. `representante`   — nome do proprietário / representante (opcional)
--   3. `resposta`        — o que a gestão escreveu ao candidato (opcional)
--   4. índice parcial para travar candidaturas repetidas do mesmo número
--   5. `decidir_candidatura_revendedor` passa a aceitar a resposta
--
-- Nada aqui apaga dados: só acrescenta colunas e substitui uma função por uma
-- versão compatível (os dois argumentos antigos continuam a funcionar).
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. CAMPOS NOVOS
-- -----------------------------------------------------------------------------
ALTER TABLE public.revendedor_candidaturas
  ADD COLUMN IF NOT EXISTS area_atuacao  text,
  ADD COLUMN IF NOT EXISTS representante text,
  ADD COLUMN IF NOT EXISTS resposta      text;

COMMENT ON COLUMN public.revendedor_candidaturas.area_atuacao IS
  'Ramo de actividade da empresa candidata (opcional).';
COMMENT ON COLUMN public.revendedor_candidaturas.representante IS
  'Proprietário ou representante legal da empresa candidata (opcional).';
COMMENT ON COLUMN public.revendedor_candidaturas.resposta IS
  'Resposta/nota registada pela gestão ao tratar a candidatura.';

-- Um número não pode ter duas candidaturas em aberto ao mesmo tempo. O índice
-- parcial serve à verificação da API (que corre com `service_role`) e impede
-- que um clique repetido ou um segundo envio minutos depois criem duas linhas.
CREATE INDEX IF NOT EXISTS revendedor_candidaturas_abertas_idx
  ON public.revendedor_candidaturas (telefone)
  WHERE status IN ('novo', 'em_contacto');

-- -----------------------------------------------------------------------------
-- 2. TRATAR A CANDIDATURA (ESTADO + RESPOSTA)
-- -----------------------------------------------------------------------------
-- A versão de 0026 só mudava o estado. A gestão precisa de deixar escrito o
-- que disse ao candidato — sem isso, «em contacto» não diz nada a quem pega no
-- processo duas semanas depois.
--
-- A assinatura antiga é removida e recriada com `p_resposta` por omissão, para
-- não ficarem duas funções iguais com aridades diferentes (chamadas de dois
-- argumentos tornam-se ambíguas na API).
DROP FUNCTION IF EXISTS public.decidir_candidatura_revendedor(uuid, text);

CREATE OR REPLACE FUNCTION public.decidir_candidatura_revendedor(
  p_id       uuid,
  p_estado   text,
  p_resposta text DEFAULT NULL
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_cand public.revendedor_candidaturas;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Só a gestão trata candidaturas' USING ERRCODE = '42501';
  END IF;

  IF p_estado NOT IN ('novo', 'em_contacto', 'aprovado', 'recusado') THEN
    RAISE EXCEPTION 'Estado inválido: %', p_estado;
  END IF;

  SELECT * INTO v_cand FROM public.revendedor_candidaturas WHERE id = p_id;
  IF v_cand.id IS NULL THEN
    RAISE EXCEPTION 'Candidatura não encontrada';
  END IF;

  -- `can_manage_province(NULL)` é falso para gestor provincial e verdadeiro
  -- para a administração nacional: uma candidatura sem província só o gestor
  -- máximo a pode tratar, porque não há província a que pertença.
  IF NOT public.can_manage_province(v_cand.provincia_id) THEN
    RAISE EXCEPTION 'Esta candidatura não é da província que gere.'
      USING ERRCODE = '42501';
  END IF;

  UPDATE public.revendedor_candidaturas
  SET status = p_estado,
      resposta = CASE
                   WHEN p_resposta IS NULL THEN resposta
                   WHEN btrim(p_resposta) = '' THEN NULL
                   ELSE left(btrim(p_resposta), 1000)
                 END,
      handled_at = now(),
      handled_by = auth.uid()
  WHERE id = p_id;
END;
$$;

GRANT EXECUTE ON FUNCTION public.decidir_candidatura_revendedor(uuid, text, text) TO authenticated;


-- ###########################################################################
-- ##  21 PROVÍNCIAS: ICOLO E BENGO, CUANDO E MOXICO LESTE
-- ###########################################################################

-- =============================================================================
-- 0028 — 21 PROVÍNCIAS
-- =============================================================================
-- A divisão político-administrativa de 2024 passou Angola de 18 para 21
-- províncias. As três novas nascem de desdobramentos:
--
--   · Icolo e Bengo  — saiu de Luanda (capital Catete)
--   · Cuando         — saiu do Cuando Cubango (capital Mavinga)
--   · Moxico Leste   — saiu do Moxico (capital Cazombo)
--
-- E o Cuando Cubango passou a chamar-se **Cubango** (mesmo código CCU, mesmo
-- id): sem isso ficavam duas províncias com «Cuando» no nome, uma delas a
-- designar um território que já não lhe pertence.
--
-- Cada província nova recebe a sua loja principal, com o código nascido do
-- código da província (`ICB-01`, `CDO-01`, `MXL-01`), tal como as outras 18.
-- Sem isso, os fluxos de stock, vendas e despesas dessas províncias não teriam
-- loja a que pertencer.
--
-- Idempotente: pode ser executada mais do que uma vez.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. AS TRÊS PROVÍNCIAS NOVAS
-- -----------------------------------------------------------------------------
INSERT INTO public.provincias (nome, codigo, slug, capital, delegacao_nome, is_default)
VALUES
  ('Icolo e Bengo', 'ICB', 'icolo-e-bengo', 'Catete',  'Delegação do Icolo e Bengo', false),
  ('Cuando',        'CDO', 'cuando',         'Mavinga', 'Delegação do Cuando',        false),
  ('Moxico Leste',  'MXL', 'moxico-leste',   'Cazombo', 'Delegação do Moxico Leste',  false)
ON CONFLICT (codigo) DO NOTHING;

-- -----------------------------------------------------------------------------
-- 2. CUANDO CUBANGO PASSA A CHAMAR-SE CUBANGO
-- -----------------------------------------------------------------------------
-- `nome` é UNIQUE: o `NOT EXISTS` evita rebentar numa base onde já alguém
-- tenha criado «Cubango» à mão.
UPDATE public.provincias
   SET nome          = 'Cubango',
       delegacao_nome = 'Delegação do Cubango',
       updated_at    = now()
 WHERE codigo = 'CCU'
   AND nome = 'Cuando Cubango'
   AND NOT EXISTS (SELECT 1 FROM public.provincias WHERE nome = 'Cubango');

-- -----------------------------------------------------------------------------
-- 3. A LOJA PRINCIPAL DE CADA PROVÍNCIA NOVA
-- -----------------------------------------------------------------------------
-- Mesma regra da 0025: uma loja principal por província, código `<COD>-01`.
INSERT INTO public.lojas (codigo, nome, provincia_id, is_default)
SELECT pr.codigo || '-01',
       'Loja ' || pr.nome,
       pr.id,
       true
FROM public.provincias pr
WHERE NOT EXISTS (
        SELECT 1 FROM public.lojas l
        WHERE l.provincia_id = pr.id AND l.is_default
      )
  AND NOT EXISTS (
        SELECT 1 FROM public.lojas l
        WHERE upper(l.codigo) = upper(pr.codigo || '-01')
      );

-- -----------------------------------------------------------------------------
-- 4. CONFERÊNCIA
-- -----------------------------------------------------------------------------
DO $$
DECLARE
  v_total int;
  v_sem_loja int;
BEGIN
  SELECT count(*) INTO v_total FROM public.provincias WHERE is_active;
  IF v_total < 21 THEN
    RAISE WARNING 'Só há % províncias activas (esperadas 21).', v_total;
  END IF;

  SELECT count(*) INTO v_sem_loja
  FROM public.provincias pr
  WHERE pr.is_active
    AND NOT EXISTS (
      SELECT 1 FROM public.lojas l WHERE l.provincia_id = pr.id AND l.is_default
    );
  IF v_sem_loja > 0 THEN
    RAISE WARNING '% província(s) activa(s) sem loja principal.', v_sem_loja;
  END IF;
END $$;


-- ###########################################################################
-- ##  REDE DE VENDEDORES: VISÃO DA GESTÃO E FICHA PROFISSIONAL
-- ###########################################################################

-- =============================================================================
-- 0029 — REDE DE VENDEDORES (REVENDEDORES): VISÃO DA GESTÃO E FICHA
-- =============================================================================
-- A gestão precisava de ver os revendedores como vê os colaboradores: uma
-- rede, por província, com os números do mês corrente — e não apenas uma
-- lista de candidaturas pendentes.
--
-- O que entra:
--   1. `rede_revendedores(from, to)` — totais, tabela por província, todos os
--      revendedores com os números do período e ranking.
--   2. `revendedor_ficha(id)` — a ficha completa de um revendedor: identidade,
--      condições comerciais, números totais e do mês, histórico de 6 meses,
--      pedidos com itens e a candidatura que lhe deu origem.
--
-- Âmbito: a administração nacional vê todo o país; o gestor provincial vê a
-- sua província. O revendedor vê a sua própria ficha (é a mesma função que
-- alimenta o perfil dele em /revenda/perfil).
--
-- Só leitura. Nada aqui escreve nem apaga.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. A REDE
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.rede_revendedores(
  p_from timestamptz DEFAULT NULL,
  p_to   timestamptz DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_from timestamptz := COALESCE(p_from, date_trunc('month', now()));
  v_to   timestamptz := COALESCE(p_to, now());
  -- Nacional vê tudo (`NULL`); provincial fica preso à sua província.
  v_prov uuid := CASE WHEN public.is_national() THEN NULL ELSE public.my_province() END;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão pode ver a rede de vendedores'
      USING ERRCODE = '42501';
  END IF;

  RETURN jsonb_build_object(
    'period_from',  v_from,
    'period_to',    v_to,
    'scope',        CASE WHEN v_prov IS NULL THEN 'nacional' ELSE 'provincial' END,
    'provincia_id', v_prov,

    'totais', jsonb_build_object(
      'revendedores', (
        SELECT count(*) FROM public.revendedores r
        WHERE v_prov IS NULL OR r.provincia_id = v_prov),
      'activos', (
        SELECT count(*) FROM public.revendedores r
        WHERE r.status = 'activo' AND (v_prov IS NULL OR r.provincia_id = v_prov)),
      'suspensos', (
        SELECT count(*) FROM public.revendedores r
        WHERE r.status = 'suspenso' AND (v_prov IS NULL OR r.provincia_id = v_prov)),
      'pedidos', (
        SELECT count(*) FROM public.revendedor_pedidos p
        WHERE p.status <> 'cancelado' AND p.created_at BETWEEN v_from AND v_to
          AND (v_prov IS NULL OR p.provincia_id = v_prov)),
      'unidades', (
        SELECT COALESCE(sum(p.total_unidades), 0) FROM public.revendedor_pedidos p
        WHERE p.status <> 'cancelado' AND p.created_at BETWEEN v_from AND v_to
          AND (v_prov IS NULL OR p.provincia_id = v_prov)),
      'valor', (
        SELECT COALESCE(sum(p.valor_estimado), 0) FROM public.revendedor_pedidos p
        WHERE p.status <> 'cancelado' AND p.created_at BETWEEN v_from AND v_to
          AND (v_prov IS NULL OR p.provincia_id = v_prov)),
      'em_curso', (
        SELECT count(*) FROM public.revendedor_pedidos p
        WHERE p.status IN ('novo', 'em_analise', 'cotado', 'aprovado')
          AND (v_prov IS NULL OR p.provincia_id = v_prov)),
      'valor_em_curso', (
        SELECT COALESCE(sum(p.valor_estimado), 0) FROM public.revendedor_pedidos p
        WHERE p.status IN ('novo', 'em_analise', 'cotado', 'aprovado')
          AND (v_prov IS NULL OR p.provincia_id = v_prov)),
      'entregues', (
        SELECT count(*) FROM public.revendedor_pedidos p
        WHERE p.status = 'entregue' AND p.created_at BETWEEN v_from AND v_to
          AND (v_prov IS NULL OR p.provincia_id = v_prov)),
      'candidaturas', (
        SELECT count(*) FROM public.revendedor_candidaturas c
        WHERE c.status = 'novo' AND (v_prov IS NULL OR c.provincia_id = v_prov)),
      'ultimo_pedido', (
        SELECT max(p.created_at) FROM public.revendedor_pedidos p
        WHERE v_prov IS NULL OR p.provincia_id = v_prov)
    ),

    'provincias', (
      SELECT COALESCE(jsonb_agg(t ORDER BY t.valor DESC, t.nome), '[]'::jsonb)
      FROM (
        SELECT pr.id, pr.nome, pr.codigo,
          (SELECT count(*) FROM public.revendedores r
           WHERE r.provincia_id = pr.id) AS revendedores,
          (SELECT count(*) FROM public.revendedores r
           WHERE r.provincia_id = pr.id AND r.status = 'activo') AS activos,
          (SELECT count(*) FROM public.revendedor_pedidos p
           WHERE p.provincia_id = pr.id AND p.status <> 'cancelado'
             AND p.created_at BETWEEN v_from AND v_to) AS pedidos,
          COALESCE((SELECT sum(p.valor_estimado) FROM public.revendedor_pedidos p
           WHERE p.provincia_id = pr.id AND p.status <> 'cancelado'
             AND p.created_at BETWEEN v_from AND v_to), 0) AS valor
        FROM public.provincias pr
        WHERE pr.is_active AND (v_prov IS NULL OR pr.id = v_prov)
      ) t
    ),

    -- Todos os revendedores cadastrados, com os números do período. Quem não
    -- comprou este mês aparece a zeros — e isso também é informação.
    'revendedores', (
      SELECT COALESCE(jsonb_agg(t ORDER BY t.valor DESC, t.nome), '[]'::jsonb)
      FROM (
        SELECT r.id, r.nome, r.tipo, r.telefone, r.email, r.nif, r.status,
               r.desconto, r.minimo_unidades, r.created_at AS desde,
               pr.nome AS provincia, pr.codigo AS provincia_codigo,
               l.codigo AS loja_codigo, l.nome AS loja_nome,
               COALESCE(m.pedidos, 0)  AS pedidos,
               COALESCE(m.unidades, 0) AS unidades,
               COALESCE(m.valor, 0)    AS valor,
               COALESCE(a.em_curso, 0) AS em_curso,
               a.ultimo_pedido
        FROM public.revendedores r
        LEFT JOIN public.provincias pr ON pr.id = r.provincia_id
        LEFT JOIN public.lojas l       ON l.id  = r.loja_id
        LEFT JOIN LATERAL (
          SELECT count(*) AS pedidos,
                 COALESCE(sum(p.total_unidades), 0) AS unidades,
                 COALESCE(sum(p.valor_estimado), 0) AS valor
          FROM public.revendedor_pedidos p
          WHERE p.revendedor_id = r.id AND p.status <> 'cancelado'
            AND p.created_at BETWEEN v_from AND v_to
        ) m ON true
        LEFT JOIN LATERAL (
          SELECT count(*) FILTER (
                   WHERE p.status IN ('novo', 'em_analise', 'cotado', 'aprovado')
                 ) AS em_curso,
                 max(p.created_at) AS ultimo_pedido
          FROM public.revendedor_pedidos p
          WHERE p.revendedor_id = r.id
        ) a ON true
        WHERE v_prov IS NULL OR r.provincia_id = v_prov
      ) t
    ),

    'ranking', (
      SELECT COALESCE(jsonb_agg(t ORDER BY t.valor DESC, t.nome), '[]'::jsonb)
      FROM (
        SELECT r.id, r.nome, pr.nome AS provincia,
               COALESCE(sum(p.valor_estimado), 0) AS valor,
               count(p.id) AS pedidos
        FROM public.revendedores r
        JOIN public.revendedor_pedidos p
          ON p.revendedor_id = r.id AND p.status <> 'cancelado'
         AND p.created_at BETWEEN v_from AND v_to
        LEFT JOIN public.provincias pr ON pr.id = r.provincia_id
        WHERE v_prov IS NULL OR r.provincia_id = v_prov
        GROUP BY r.id, r.nome, pr.nome
        ORDER BY 4 DESC, 5 DESC
        LIMIT 10
      ) t
    )
  );
END;
$$;

-- -----------------------------------------------------------------------------
-- 2. A FICHA DE UM REVENDEDOR
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.revendedor_ficha(p_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_rev public.revendedores;
BEGIN
  SELECT * INTO v_rev FROM public.revendedores WHERE id = p_id;
  IF v_rev.id IS NULL THEN
    RAISE EXCEPTION 'Revendedor não encontrado';
  END IF;

  -- A gestão vê as fichas daquilo que pode ver; o próprio vê a sua.
  IF NOT (
    (public.is_manager() AND public.can_see_province(v_rev.provincia_id))
    OR v_rev.user_id = auth.uid()
  ) THEN
    RAISE EXCEPTION 'Sem acesso a esta ficha' USING ERRCODE = '42501';
  END IF;

  RETURN jsonb_build_object(
    'revendedor', (
      SELECT jsonb_build_object(
        'id', r.id, 'user_id', r.user_id, 'tipo', r.tipo, 'nome', r.nome,
        'nif', r.nif, 'telefone', r.telefone, 'email', r.email,
        'status', r.status, 'desconto', r.desconto,
        'minimo_unidades', r.minimo_unidades, 'nota', r.nota,
        'desde', r.created_at,
        'provincia_id', r.provincia_id, 'provincia', pr.nome,
        'provincia_codigo', pr.codigo,
        'loja_id', r.loja_id, 'loja', l.nome, 'loja_codigo', l.codigo,
        'manager_id', r.manager_id, 'gestor', g.full_name,
        'conta_activa', pf.is_active
      )
      FROM public.revendedores r
      LEFT JOIN public.provincias pr ON pr.id = r.provincia_id
      LEFT JOIN public.lojas l       ON l.id  = r.loja_id
      LEFT JOIN public.profiles g    ON g.id  = r.manager_id
      LEFT JOIN public.profiles pf   ON pf.id = r.user_id
      WHERE r.id = p_id
    ),

    'stats', (
      SELECT jsonb_build_object(
        'pedidos',        count(*) FILTER (WHERE p.status <> 'cancelado'),
        'unidades',       COALESCE(sum(p.total_unidades) FILTER (WHERE p.status <> 'cancelado'), 0),
        'valor',          COALESCE(sum(p.valor_estimado) FILTER (WHERE p.status <> 'cancelado'), 0),
        'entregues',      count(*) FILTER (WHERE p.status = 'entregue'),
        'cancelados',     count(*) FILTER (WHERE p.status = 'cancelado'),
        'em_curso',       count(*) FILTER (WHERE p.status IN ('novo', 'em_analise', 'cotado', 'aprovado')),
        'valor_em_curso', COALESCE(sum(p.valor_estimado) FILTER (
                            WHERE p.status IN ('novo', 'em_analise', 'cotado', 'aprovado')), 0),
        'ticket_medio',   COALESCE(round(avg(p.valor_estimado) FILTER (
                            WHERE p.status <> 'cancelado'), 2), 0),
        'primeiro_pedido', min(p.created_at),
        'ultimo_pedido',   max(p.created_at)
      )
      FROM public.revendedor_pedidos p
      WHERE p.revendedor_id = p_id
    ),

    'mes', (
      SELECT jsonb_build_object(
        'pedidos',  count(*) FILTER (WHERE p.status <> 'cancelado'),
        'unidades', COALESCE(sum(p.total_unidades) FILTER (WHERE p.status <> 'cancelado'), 0),
        'valor',    COALESCE(sum(p.valor_estimado) FILTER (WHERE p.status <> 'cancelado'), 0)
      )
      FROM public.revendedor_pedidos p
      WHERE p.revendedor_id = p_id
        AND p.created_at >= date_trunc('month', now())
        AND p.created_at <  date_trunc('month', now()) + interval '1 month'
    ),

    -- Seis meses, do mais antigo ao corrente: dá para ver se está a crescer.
    'historico', (
      SELECT COALESCE(jsonb_agg(jsonb_build_object(
               'mes',      to_char(m.mes, 'YYYY-MM'),
               'pedidos',  COALESCE(x.pedidos, 0),
               'unidades', COALESCE(x.unidades, 0),
               'valor',    COALESCE(x.valor, 0)
             ) ORDER BY m.mes), '[]'::jsonb)
      FROM generate_series(
             date_trunc('month', now()) - interval '5 months',
             date_trunc('month', now()),
             interval '1 month') AS m(mes)
      LEFT JOIN LATERAL (
        SELECT count(*) AS pedidos,
               COALESCE(sum(p.total_unidades), 0) AS unidades,
               COALESCE(sum(p.valor_estimado), 0) AS valor
        FROM public.revendedor_pedidos p
        WHERE p.revendedor_id = p_id AND p.status <> 'cancelado'
          AND p.created_at >= m.mes
          AND p.created_at <  m.mes + interval '1 month'
      ) x ON true
    ),

    'pedidos', (
      SELECT COALESCE(jsonb_agg(jsonb_build_object(
               'id', p.id, 'numero', p.numero, 'status', p.status,
               'unidades', p.total_unidades, 'valor', p.valor_estimado,
               'mensagem', p.mensagem, 'resposta', p.resposta,
               'created_at', p.created_at,
               'itens', (
                 SELECT COALESCE(jsonb_agg(jsonb_build_object(
                          'nome', i.nome_produto, 'sku', i.sku,
                          'quantidade', i.quantidade,
                          'preco', i.preco_unitario,
                          'subtotal', i.subtotal) ORDER BY i.nome_produto), '[]'::jsonb)
                 FROM public.revendedor_pedido_itens i
                 WHERE i.pedido_id = p.id
               )
             ) ORDER BY p.created_at DESC), '[]'::jsonb)
      FROM (
        SELECT * FROM public.revendedor_pedidos
        WHERE revendedor_id = p_id
        ORDER BY created_at DESC
        LIMIT 40
      ) p
    ),

    'candidatura', (
      SELECT jsonb_build_object(
        'id', c.id, 'tipo', c.tipo, 'nome', c.nome, 'telefone', c.telefone,
        'email', c.email, 'nif', c.nif, 'area_atuacao', c.area_atuacao,
        'representante', c.representante, 'mensagem', c.mensagem,
        'status', c.status, 'resposta', c.resposta, 'created_at', c.created_at
      )
      FROM public.revendedor_candidaturas c
      WHERE c.revendedor_id = p_id
      ORDER BY c.created_at DESC
      LIMIT 1
    )
  );
END;
$$;

-- -----------------------------------------------------------------------------
-- 3. A NOTA DA FICHA PASSA A PODER SER APAGADA
-- -----------------------------------------------------------------------------
-- `actualizar_revendedor` tratava a nota com `COALESCE(NULLIF(…), nota)`: dava
-- para escrever e substituir, nunca para apagar. Numa ficha profissional isso
-- é um defeito — quem apaga uma nota errada fica com ela para sempre.
--
-- A assinatura antiga é removida e recriada com a bandeira `p_limpar_nota` no
-- fim, para não ficarem duas funções iguais com aridades diferentes.
DROP FUNCTION IF EXISTS public.actualizar_revendedor(uuid, numeric, int, text, text, boolean);

CREATE OR REPLACE FUNCTION public.actualizar_revendedor(
  p_id              uuid,
  p_desconto        numeric DEFAULT NULL,
  p_minimo          int     DEFAULT NULL,
  p_status          text    DEFAULT NULL,
  p_nota            text    DEFAULT NULL,
  p_limpar_desconto boolean DEFAULT false,
  p_limpar_nota     boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_rev public.revendedores;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Só a gestão altera fichas de revendedor' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_rev FROM public.revendedores WHERE id = p_id;
  IF v_rev.id IS NULL THEN
    RAISE EXCEPTION 'Revendedor não encontrado';
  END IF;

  IF NOT public.can_manage_province(v_rev.provincia_id) THEN
    RAISE EXCEPTION 'Este revendedor não é da província que gere.'
      USING ERRCODE = '42501';
  END IF;

  IF p_status IS NOT NULL
     AND p_status NOT IN ('activo', 'suspenso', 'encerrado') THEN
    RAISE EXCEPTION 'Estado inválido: %', p_status;
  END IF;

  UPDATE public.revendedores
  SET desconto = CASE
        WHEN p_limpar_desconto THEN NULL
        WHEN p_desconto IS NULL THEN desconto
        ELSE LEAST(0.9, GREATEST(0, p_desconto))
      END,
      minimo_unidades = COALESCE(p_minimo, minimo_unidades),
      status = COALESCE(p_status, status),
      nota = CASE
               WHEN p_limpar_nota THEN NULL
               ELSE COALESCE(NULLIF(btrim(COALESCE(p_nota, '')), ''), nota)
             END,
      updated_at = now()
  WHERE id = p_id;

  RETURN jsonb_build_object('ok', true);
END;
$$;

-- -----------------------------------------------------------------------------
-- 4. PERMISSÕES
-- -----------------------------------------------------------------------------
GRANT EXECUTE ON FUNCTION public.rede_revendedores(timestamptz, timestamptz) TO authenticated;
GRANT EXECUTE ON FUNCTION public.revendedor_ficha(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.actualizar_revendedor(uuid, numeric, int, text, text, boolean, boolean) TO authenticated;


-- ###########################################################################
-- ##  REVENDEDORES: GRUPOS, MENSAGENS E O MESMO FEED INUKA
-- ###########################################################################

-- =============================================================================
-- 0030 — REVENDEDORES: GRUPOS, MENSAGENS E O MESMO FEED INUKA
-- =============================================================================
--  O QUE ESTAVA MAL
--    O revendedor ficou de fora de duas coisas que já existiam para a equipa:
--
--    1. **Grupos.** `e_membro_equipa()` só aceitava `seller` e `manager`. Um
--       gestor podia escolher um revendedor no ecrã de «Novo grupo» (a lista
--       de contactos mostra todos os não-clientes) e a criação falhava com
--       «Grupos são só para membros da empresa». O ecrã prometia o que a base
--       recusava. O mesmo acontecia com o vendedor de loja (`store_seller`):
--       aparecia na lista e não entrava.
--    2. **Feed Inuka.** `pode_ver_kind()` dava os comunicados e a formação a
--       `is_staff()` — colaborador, vendedor de loja e gestão. O revendedor
--       lia o feed público e ficava sem os avisos da marca.
--
--  O QUE PASSA A ACONTECER
--    1. `e_membro_equipa()` passa a incluir `reseller` e `store_seller`. A
--       função mantém o nome (é chamada em quatro sítios e num gatilho) mas o
--       sentido alarga-se: é «gente da casa», não «folha de pagamento».
--    2. `ve_feed_inuka()` é a nova definição de quem lê o feed interno:
--       `is_staff() OR is_reseller()`. `pode_ver_kind()` passa a chamá-la, e
--       como `pode_ver_conteudo()`, a política `content_items_read` e
--       `conteudo_feed()` já chamavam `pode_ver_kind()`, o feed inteiro abre
--       sem mais uma linha de SQL repetida.
--    3. Mensagens directas **não mudam**: `get_or_create_direct_conversation`
--       nunca olhou a papéis, e o gestor já via os revendedores em
--       `/api/contactos`. Isto só fecha o que faltava nos grupos.
--
--  O QUE **NÃO** MUDA
--    · O cliente continua fora dos grupos (gatilho `trg_conversation_members_so_equipa`)
--      e continua a falar em privado com a gestão.
--    · O visitante sem sessão continua a ver só promoções e testemunhos.
--    · Só a gestão publica (`content_items_write`) e só a gestão cria grupos
--      (`criar_grupo_equipa` exige `is_manager()`).
--
--  Idempotente. Pode correr mais do que uma vez.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. QUEM É «GENTE DA CASA»
-- -----------------------------------------------------------------------------
-- A lista antiga era `seller, manager`. Ficaram de fora o vendedor de loja
-- (que já aparecia no ecrã de grupos) e o revendedor. Os quatro papéis
-- internos entram; `customer` continua de fora, e é o único que fica.
CREATE OR REPLACE FUNCTION public.e_membro_equipa(p_user uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.profiles p
    WHERE p.id = p_user
      AND p.is_active
      AND p.role::text IN ('seller', 'store_seller', 'manager', 'reseller')
  );
$$;

-- -----------------------------------------------------------------------------
-- 2. QUEM LÊ O FEED INUKA
-- -----------------------------------------------------------------------------
-- Uma definição só, para o próximo papel não obrigar a mexer em quatro sítios.
-- Não se usa `is_staff()` em vez desta: `is_staff()` também governa stock e
-- vendas ao balcão, e o revendedor não mexe em nenhum dos dois. São perguntas
-- diferentes e ficam em funções diferentes.
CREATE OR REPLACE FUNCTION public.ve_feed_inuka()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT public.is_staff() OR public.is_reseller();
$$;

CREATE OR REPLACE FUNCTION public.pode_ver_kind(p_kind text)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT NOT public.kind_so_equipa(p_kind) OR public.ve_feed_inuka();
$$;

GRANT EXECUTE ON FUNCTION public.e_membro_equipa(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.ve_feed_inuka()      TO authenticated;

-- -----------------------------------------------------------------------------
-- 3. MENSAGENS DOS GRUPOS: O TEXTO DEIXA DE MENTIR
-- -----------------------------------------------------------------------------
-- O corpo das três funções é o da 0011; muda a mensagem de erro, que dizia
-- «só para membros da empresa» quando a regra passou a ser «só para quem não é
-- cliente». A regra em si já vem de `e_membro_equipa()`, actualizada acima.
CREATE OR REPLACE FUNCTION public.criar_grupo_equipa(
  p_nome    text,
  p_membros uuid[] DEFAULT '{}'::uuid[]
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_me     uuid := auth.uid();
  v_nome   text := btrim(COALESCE(p_nome, ''));
  v_conv   uuid;
  v_membro uuid;
BEGIN
  IF v_me IS NULL THEN
    RAISE EXCEPTION 'Sessão necessária' USING ERRCODE = '42501';
  END IF;

  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Só a gestão cria grupos' USING ERRCODE = '42501';
  END IF;

  IF v_nome = '' THEN
    RAISE EXCEPTION 'Dê um nome ao grupo';
  END IF;

  INSERT INTO public.conversations (type, title, created_by)
  VALUES ('group', v_nome, v_me)
  RETURNING id INTO v_conv;

  INSERT INTO public.conversation_members (conversation_id, user_id, role)
  VALUES (v_conv, v_me, 'admin');

  FOREACH v_membro IN ARRAY COALESCE(p_membros, '{}'::uuid[])
  LOOP
    CONTINUE WHEN v_membro = v_me;

    IF NOT public.e_membro_equipa(v_membro) THEN
      RAISE EXCEPTION 'Um cliente não entra em grupos. Fale com ele em privado.'
        USING ERRCODE = '42501';
    END IF;

    INSERT INTO public.conversation_members (conversation_id, user_id, role)
    VALUES (v_conv, v_membro, 'member')
    ON CONFLICT (conversation_id, user_id) DO NOTHING;
  END LOOP;

  INSERT INTO public.groups (conversation_id, name, created_by, is_private)
  VALUES (v_conv, v_nome, v_me, true);

  RETURN v_conv;
END;
$$;

CREATE OR REPLACE FUNCTION public.adicionar_membro_grupo(
  p_conversation_id uuid,
  p_user_id         uuid
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_tipo text;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Só a gestão acrescenta membros' USING ERRCODE = '42501';
  END IF;

  SELECT c.type INTO v_tipo FROM public.conversations c WHERE c.id = p_conversation_id;
  IF v_tipo IS DISTINCT FROM 'group' THEN
    RAISE EXCEPTION 'Esta conversa não é um grupo' USING ERRCODE = '42501';
  END IF;

  IF NOT public.e_membro_equipa(p_user_id) THEN
    RAISE EXCEPTION 'Um cliente não entra em grupos. Fale com ele em privado.'
      USING ERRCODE = '42501';
  END IF;

  INSERT INTO public.conversation_members (conversation_id, user_id, role)
  VALUES (p_conversation_id, p_user_id, 'member')
  ON CONFLICT (conversation_id, user_id) DO NOTHING;
END;
$$;

CREATE OR REPLACE FUNCTION public.validar_membro_de_grupo()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_tipo text;
BEGIN
  SELECT c.type INTO v_tipo FROM public.conversations c WHERE c.id = NEW.conversation_id;
  IF v_tipo IS DISTINCT FROM 'group' THEN
    RETURN NEW;
  END IF;

  IF NOT public.e_membro_equipa(NEW.user_id) THEN
    RAISE EXCEPTION 'Um cliente não entra em grupos. Fale com ele em privado.'
      USING ERRCODE = '42501';
  END IF;

  RETURN NEW;
END;
$$;

GRANT EXECUTE ON FUNCTION public.criar_grupo_equipa(text, uuid[])   TO authenticated;
GRANT EXECUTE ON FUNCTION public.adicionar_membro_grupo(uuid, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.remover_membro_grupo(uuid, uuid)   TO authenticated;

-- -----------------------------------------------------------------------------
-- 4. VERIFICAÇÃO
-- -----------------------------------------------------------------------------
-- As funções acima são `SECURITY DEFINER` e dependem de `profiles`, por isso
-- não se consegue provar o resultado sem sessão. O que se verifica aqui é que
-- ficaram todas no sítio — os casos por papel estão em
-- `tests/functional.test.mjs`, secção 31.
DO $$
DECLARE
  v_falta text[] := ARRAY[]::text[];
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public' AND p.proname = 've_feed_inuka'
  ) THEN
    v_falta := v_falta || 've_feed_inuka()';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public' AND p.proname = 'criar_grupo_equipa'
  ) THEN
    v_falta := v_falta || 'criar_grupo_equipa()';
  END IF;

  IF array_length(v_falta, 1) > 0 THEN
    RAISE EXCEPTION '0030: funções em falta: %', array_to_string(v_falta, ', ');
  END IF;
END;
$$;


-- ###########################################################################
-- ##  CATÁLOGO DE GROSSO PRÓPRIO E MÍNIMO DE PRODUTOS POR PEDIDO
-- ###########################################################################

-- =============================================================================
-- 0031 — CATÁLOGO DE GROSSO PRÓPRIO E MÍNIMO DE PRODUTOS POR PEDIDO
-- =============================================================================
--  O QUE ESTAVA MAL
--    1. **O catálogo de grosso era o catálogo da loja.** `revendedor_catalogo()`
--       devolvia todos os produtos activos, com o preço de grosso calculado por
--       cima. Não havia forma de a gestão decidir o que é que um revendedor
--       pode comprar: se um produto estava à venda na loja, estava à venda no
--       grosso. São duas decisões diferentes — um perfume de vitrina não é
--       mercadoria de caixa.
--    2. **A tabela `precos_revenda` era só de preços.** Uma linha existia
--       apenas quando a gestão escrevia um preço à mão, e «Repor» apagava a
--       linha. Não servia para dizer «este produto está no grosso»: apagar o
--       preço tinha de deixar o produto onde estava.
--    3. **O pedido mínimo era só por linha.** Cinco unidades de um produto já
--       faziam um pedido. Um pedido de grosso com uma linha só não é um
--       pedido de grosso — é uma compra ao balcão com desconto.
--
--  O QUE PASSA A ACONTECER
--    1. Em `precos_revenda`, **a linha passa a significar «está no catálogo de
--       grosso»** e `preco` passa a poder ser `NULL` (= «desconto da empresa»,
--       o produto continua listado). `limpar_preco_revenda` deixa de apagar a
--       linha: limpa o preço e mantém o produto.
--    2. `revendedor_catalogo()` passa a fazer `INNER JOIN precos_revenda`: o
--       revendedor só vê o que a gestão inscreveu.
--    3. A gestão ganha três funções para o cadastro do catálogo —
--       `catalogo_revenda_gestao()` (lista tudo, com o estado de cada produto),
--       `adicionar_produto_catalogo()`, `remover_produto_catalogo()` e
--       `adicionar_todos_catalogo()` (inscrever o catálogo inteiro de uma vez).
--    4. `registar_pedido_revendedor()` passa a exigir um **mínimo de produtos
--       diferentes** por pedido (chave `revenda_minimo_produtos`, 4 por
--       omissão), além do mínimo de unidades por linha, e recusa produtos que
--       não estejam no catálogo. A regra vive na base porque o browser não
--       decide regras de negócio.
--    5. `minha_revenda()` devolve `regras` — o ecrã do revendedor mostra o
--       mínimo sem o perguntar a ninguém.
--
--  MIGRAÇÃO DE DADOS
--    No primeiro arranque, todos os produtos activos são inscritos no catálogo
--    com preço automático. É exactamente o que o revendedor já via, por isso
--    ninguém perde acesso a nada. A partir daí manda a gestão, e voltar a
--    correr este patch **não** repõe o que foi retirado (a semente é marcada
--    por `revenda_catalogo_semeado`).
--
--  Idempotente. Pode correr mais do que uma vez.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. A LINHA PASSA A SIGNIFICAR «ESTÁ NO CATÁLOGO»
-- -----------------------------------------------------------------------------
-- `preco` deixa de ser obrigatório. `NULL` não é zero: é «aplica o desconto da
-- empresa». O CHECK `preco >= 0` continua a valer quando há número (um CHECK
-- com NULL passa, que é o que queremos).
ALTER TABLE public.precos_revenda ALTER COLUMN preco DROP NOT NULL;

-- -----------------------------------------------------------------------------
-- 2. SEMENTE (UMA VEZ SÓ)
-- -----------------------------------------------------------------------------
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM public.platform_settings WHERE key = 'revenda_catalogo_semeado'
  ) THEN
    INSERT INTO public.precos_revenda (product_id, preco)
    SELECT p.id, NULL
    FROM public.products p
    WHERE p.is_active
    ON CONFLICT (product_id) DO NOTHING;

    INSERT INTO public.platform_settings (key, value)
    VALUES ('revenda_catalogo_semeado', '{"value": 1}'::jsonb);
  END IF;
END $$;

-- -----------------------------------------------------------------------------
-- 3. OS NÚMEROS QUE MANDAM NO GROSSO
-- -----------------------------------------------------------------------------
INSERT INTO public.platform_settings (key, value)
VALUES ('revenda_minimo_produtos', '{"value": 4}'::jsonb)
ON CONFLICT (key) DO NOTHING;

-- -----------------------------------------------------------------------------
-- 4. «REPOR» DEIXA DE RETIRAR O PRODUTO DO CATÁLOGO
-- -----------------------------------------------------------------------------
-- Antes apagava a linha. Com o novo significado, apagar a linha era tirar o
-- produto do grosso — e o botão diz «voltar ao desconto da empresa», não
-- «retirar». Agora limpa o preço e mantém a inscrição.
CREATE OR REPLACE FUNCTION public.limpar_preco_revenda(p_produto uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Só a gestão define preços de grosso' USING ERRCODE = '42501';
  END IF;

  UPDATE public.precos_revenda
  SET preco = NULL,
      updated_by = auth.uid(),
      updated_at = now()
  WHERE product_id = p_produto;
END;
$$;

-- -----------------------------------------------------------------------------
-- 5. CADASTRO DO CATÁLOGO (GESTÃO)
-- -----------------------------------------------------------------------------
-- Uma lista só, com tudo o que o ecrã precisa: o produto, o preço de loja, o
-- preço de grosso que está a valer, e se já está inscrito. Os não inscritos
-- vêm no fim, para o trabalho pendente ficar à vista.
CREATE OR REPLACE FUNCTION public.catalogo_revenda_gestao()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_out jsonb;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Só a gestão vê o catálogo de grosso' USING ERRCODE = '42501';
  END IF;

  SELECT jsonb_build_object(
    'minimo_produtos', public.config_revenda('revenda_minimo_produtos', 4)::int,
    'desconto',        public.config_revenda('revenda_desconto', 0.35),
    'totais', jsonb_build_object(
      'produtos',    count(*),
      'no_catalogo', count(*) FILTER (WHERE pr.product_id IS NOT NULL),
      'com_preco',   count(*) FILTER (WHERE pr.preco IS NOT NULL)
    ),
    'produtos', coalesce(
      jsonb_agg(
        jsonb_build_object(
          'product_id',   p.id,
          'nome',         p.name,
          'sku',          p.sku,
          'categoria',    c.name,
          'imagem',       (SELECT pi.url FROM public.product_images pi
                           WHERE pi.product_id = p.id AND pi.url IS NOT NULL
                           ORDER BY pi.is_primary DESC, pi.sort_order LIMIT 1),
          'preco_loja',   coalesce(p.promotional_price, p.official_price),
          'no_catalogo',  pr.product_id IS NOT NULL,
          'preco_proprio', pr.preco,
          'preco_grosso', coalesce(
                            pr.preco,
                            round(
                              p.official_price * (1 - LEAST(0.9, GREATEST(0,
                                public.config_revenda('revenda_desconto', 0.35)))),
                              2
                            )
                          ),
          'nota',         pr.nota,
          'stock',        (SELECT CASE WHEN count(*) = 0 THEN NULL
                                       ELSE GREATEST(0, sum(i.quantity - i.reserved_quantity))::int
                                  END
                           FROM public.inventory i
                           WHERE i.product_id = p.id)
        )
        ORDER BY (pr.product_id IS NULL), c.name NULLS LAST, p.name
      ),
      '[]'::jsonb
    )
  )
  INTO v_out
  FROM public.products p
  LEFT JOIN public.categories c ON c.id = p.category_id
  LEFT JOIN public.precos_revenda pr ON pr.product_id = p.id
  WHERE p.is_active;

  RETURN v_out;
END;
$$;

CREATE OR REPLACE FUNCTION public.adicionar_produto_catalogo(p_produto uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Só a gestão inscreve produtos no grosso' USING ERRCODE = '42501';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.products p WHERE p.id = p_produto AND p.is_active
  ) THEN
    RAISE EXCEPTION 'Produto inexistente ou fora de venda.';
  END IF;

  INSERT INTO public.precos_revenda (product_id, preco, updated_by, updated_at)
  VALUES (p_produto, NULL, auth.uid(), now())
  ON CONFLICT (product_id) DO NOTHING;
END;
$$;

CREATE OR REPLACE FUNCTION public.remover_produto_catalogo(p_produto uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Só a gestão retira produtos do grosso' USING ERRCODE = '42501';
  END IF;

  DELETE FROM public.precos_revenda WHERE product_id = p_produto;
END;
$$;

-- Inscrever o catálogo inteiro. Devolve quantos entraram agora, para o ecrã
-- poder dizer «+18 produtos» em vez de um silêncio.
CREATE OR REPLACE FUNCTION public.adicionar_todos_catalogo()
RETURNS int
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_n int := 0;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Só a gestão inscreve produtos no grosso' USING ERRCODE = '42501';
  END IF;

  INSERT INTO public.precos_revenda (product_id, preco, updated_by, updated_at)
  SELECT p.id, NULL, auth.uid(), now()
  FROM public.products p
  WHERE p.is_active
  ON CONFLICT (product_id) DO NOTHING;

  GET DIAGNOSTICS v_n = ROW_COUNT;
  RETURN v_n;
END;
$$;

-- -----------------------------------------------------------------------------
-- 6. O CATÁLOGO DO REVENDEDOR PASSA A SER O DA GESTÃO
-- -----------------------------------------------------------------------------
-- A única mudança em relação à 0026 é o `JOIN`: `LEFT JOIN` (tudo) passa a
-- `JOIN` (só o que está inscrito). Os preços continuam a vir de
-- `preco_revendedor()`, que já trata do `NULL` — nunca do browser.
CREATE OR REPLACE FUNCTION public.revendedor_catalogo(p_provincia uuid DEFAULT NULL)
RETURNS TABLE (
  product_id     uuid,
  nome           text,
  sku            text,
  categoria      text,
  imagem         text,
  preco_loja     numeric,
  preco_grosso   numeric,
  desconto_pct   numeric,
  minimo         int,
  stock          int
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_rev     uuid := public.meu_revendedor();
  v_prov    uuid := p_provincia;
  v_minimo  int;
BEGIN
  IF NOT (public.is_reseller() OR public.is_manager()) THEN
    RAISE EXCEPTION 'Catálogo de grosso reservado a revendedores.'
      USING ERRCODE = '42501';
  END IF;

  IF v_prov IS NULL THEN
    SELECT COALESCE(r.provincia_id, public.my_province()) INTO v_prov
    FROM public.revendedores r WHERE r.id = v_rev;
    v_prov := COALESCE(v_prov, p_provincia);
  END IF;

  SELECT COALESCE(r.minimo_unidades,
                  public.config_revenda('revenda_minimo', 5)::int)
  INTO v_minimo
  FROM (SELECT 1) x
  LEFT JOIN public.revendedores r ON r.id = v_rev;

  RETURN QUERY
  SELECT p.id,
         p.name,
         p.sku,
         c.name,
         (SELECT pi.url FROM public.product_images pi
          WHERE pi.product_id = p.id AND pi.url IS NOT NULL
          ORDER BY pi.is_primary DESC, pi.sort_order LIMIT 1),
         COALESCE(p.promotional_price, p.official_price)::numeric,
         public.preco_revendedor(p.id, v_rev),
         round(
           100 * (1 - public.preco_revendedor(p.id, v_rev)
                      / NULLIF(COALESCE(p.promotional_price, p.official_price), 0)),
           1
         ),
         v_minimo,
         (SELECT CASE WHEN count(*) = 0 THEN NULL
                      ELSE GREATEST(0, sum(i.quantity - i.reserved_quantity))::int
                 END
          FROM public.inventory i
          WHERE i.product_id = p.id
            AND (v_prov IS NULL OR i.provincia_id = v_prov))
  FROM public.products p
  JOIN public.precos_revenda pr ON pr.product_id = p.id
  LEFT JOIN public.categories c ON c.id = p.category_id
  WHERE p.is_active
  ORDER BY c.name NULLS LAST, p.name;
END;
$$;

-- -----------------------------------------------------------------------------
-- 7. O PEDIDO: MÍNIMO DE PRODUTOS DIFERENTES
-- -----------------------------------------------------------------------------
-- Duas regras novas, ambas na base:
--   · o pedido tem de ter pelo menos `revenda_minimo_produtos` produtos
--     diferentes (4 por omissão);
--   · cada linha tem de estar no catálogo de grosso.
-- A validação acontece **antes** de consumir o número do pedido, para um
-- pedido recusado não gastar uma sequência.
CREATE OR REPLACE FUNCTION public.registar_pedido_revendedor(
  p_itens    jsonb,
  p_mensagem text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_rev        public.revendedores;
  v_item       jsonb;
  v_prod       uuid;
  v_qtd        int;
  v_preco      numeric;
  v_nome       text;
  v_sku        text;
  v_pedido     uuid;
  v_numero     text;
  v_min_prod   int;
  v_distintos  int;
  v_linhas     int;
  v_total_u    int := 0;
  v_total_v    numeric := 0;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Sessão necessária' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_rev
  FROM public.revendedores r
  WHERE r.user_id = auth.uid() AND r.status = 'activo';

  IF v_rev.id IS NULL THEN
    RAISE EXCEPTION 'Só revendedores activos podem fazer pedidos.'
      USING ERRCODE = '42501';
  END IF;

  IF p_itens IS NULL OR jsonb_typeof(p_itens) <> 'array'
     OR jsonb_array_length(p_itens) = 0 THEN
    RAISE EXCEPTION 'O pedido está vazio.';
  END IF;

  -- --- mínimo de produtos diferentes ---
  v_min_prod := public.config_revenda('revenda_minimo_produtos', 4)::int;

  SELECT count(DISTINCT (i ->> 'product_id'))::int,
         count(*)::int
  INTO v_distintos, v_linhas
  FROM jsonb_array_elements(p_itens) i;

  IF v_linhas <> v_distintos THEN
    RAISE EXCEPTION 'Há produtos repetidos no pedido. Junte as quantidades numa linha só.';
  END IF;

  IF v_distintos < v_min_prod THEN
    RAISE EXCEPTION 'O pedido de grosso exige pelo menos % produtos diferentes (tem %).',
      v_min_prod, v_distintos;
  END IF;

  v_numero := 'RV-' || to_char(now(), 'YYYY') || '-' ||
              lpad(nextval('public.revendedor_pedido_numero')::text, 4, '0');

  INSERT INTO public.revendedor_pedidos
    (numero, revendedor_id, provincia_id, loja_id, mensagem)
  VALUES
    (v_numero, v_rev.id, v_rev.provincia_id,
     COALESCE(v_rev.loja_id, public.loja_da_provincia(v_rev.provincia_id)),
     NULLIF(btrim(COALESCE(p_mensagem, '')), ''))
  RETURNING id INTO v_pedido;

  FOR v_item IN SELECT * FROM jsonb_array_elements(p_itens)
  LOOP
    v_prod := NULLIF(v_item ->> 'product_id', '')::uuid;
    v_qtd  := COALESCE(NULLIF(v_item ->> 'quantidade', '')::int, 0);

    IF v_prod IS NULL THEN
      RAISE EXCEPTION 'Há uma linha sem produto.';
    END IF;

    IF v_qtd < v_rev.minimo_unidades THEN
      RAISE EXCEPTION 'Cada produto exige pelo menos % unidades.',
        v_rev.minimo_unidades;
    END IF;

    SELECT p.name, p.sku INTO v_nome, v_sku
    FROM public.products p
    WHERE p.id = v_prod AND p.is_active;

    IF v_nome IS NULL THEN
      RAISE EXCEPTION 'Há um produto indisponível no pedido.';
    END IF;

    IF NOT EXISTS (
      SELECT 1 FROM public.precos_revenda pr WHERE pr.product_id = v_prod
    ) THEN
      RAISE EXCEPTION 'O produto «%» não está no catálogo de grosso.', v_nome;
    END IF;

    v_preco := public.preco_revendedor(v_prod, v_rev.id);

    INSERT INTO public.revendedor_pedido_itens
      (pedido_id, product_id, nome_produto, sku, quantidade, preco_unitario, subtotal)
    VALUES
      (v_pedido, v_prod, v_nome, v_sku, v_qtd, v_preco, round(v_preco * v_qtd, 2));

    v_total_u := v_total_u + v_qtd;
    v_total_v := v_total_v + round(v_preco * v_qtd, 2);
  END LOOP;

  UPDATE public.revendedor_pedidos
  SET total_unidades = v_total_u,
      valor_estimado = v_total_v,
      updated_at = now()
  WHERE id = v_pedido;

  RETURN jsonb_build_object(
    'id', v_pedido,
    'numero', v_numero,
    'total_unidades', v_total_u,
    'valor_estimado', v_total_v
  );
END;
$$;

-- -----------------------------------------------------------------------------
-- 8. AS REGRAS VÃO PARA O ECRÃ DO REVENDEDOR
-- -----------------------------------------------------------------------------
-- O catálogo mostra o mínimo de unidades e o mínimo de produtos. Em vez de a
-- página perguntar duas vezes à configuração, `minha_revenda()` já os traz —
-- é a chamada que a página do catálogo faz de qualquer maneira.
CREATE OR REPLACE FUNCTION public.minha_revenda()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_rev      public.revendedores;
  v_prov     text;
  v_gestor   uuid;
  v_gestor_n text;
  v_nac      uuid;
  v_nac_n    text;
BEGIN
  SELECT * INTO v_rev FROM public.revendedores r WHERE r.user_id = auth.uid();
  IF v_rev.id IS NULL THEN
    RETURN jsonb_build_object('revendedor', NULL);
  END IF;

  SELECT pr.nome INTO v_prov
  FROM public.provincias pr WHERE pr.id = v_rev.provincia_id;

  -- Gerente da província (o que acompanha este revendedor, se existir). A
  -- administração nacional fica de fora desta escolha mesmo quando está
  -- sediada na província: quem responde ao revendedor é o gerente local.
  SELECT p.id, p.full_name INTO v_gestor, v_gestor_n
  FROM public.profiles p
  WHERE p.role = 'manager'::public.user_role
    AND p.is_active
    AND (
      p.id = v_rev.manager_id
      OR (v_rev.manager_id IS NULL
          AND p.provincia_id = v_rev.provincia_id
          AND NOT p.is_national_admin)
    )
  ORDER BY (p.id = v_rev.manager_id) DESC, p.created_at
  LIMIT 1;

  -- Província sem gerente próprio: aceita-se qualquer gestor da província,
  -- para o revendedor não ficar sem ninguém com quem falar.
  IF v_gestor IS NULL THEN
    SELECT p.id, p.full_name INTO v_gestor, v_gestor_n
    FROM public.profiles p
    WHERE p.role = 'manager'::public.user_role
      AND p.is_active
      AND p.provincia_id = v_rev.provincia_id
    ORDER BY p.created_at
    LIMIT 1;
  END IF;

  -- Administração nacional: sem província ou marcada como nacional.
  SELECT p.id, p.full_name INTO v_nac, v_nac_n
  FROM public.profiles p
  WHERE p.role = 'manager'::public.user_role
    AND p.is_active
    AND (p.is_national_admin OR p.provincia_id IS NULL)
    AND p.id <> COALESCE(v_gestor, '00000000-0000-0000-0000-000000000000'::uuid)
  ORDER BY p.created_at
  LIMIT 1;

  RETURN jsonb_build_object(
    'revendedor', jsonb_build_object(
      'id', v_rev.id,
      'tipo', v_rev.tipo,
      'nome', v_rev.nome,
      'nif', v_rev.nif,
      'telefone', v_rev.telefone,
      'email', v_rev.email,
      'provincia_id', v_rev.provincia_id,
      'provincia', v_prov,
      'loja_id', v_rev.loja_id,
      'desconto', COALESCE(v_rev.desconto,
                           public.config_revenda('revenda_desconto', 0.35)),
      'minimo_unidades', v_rev.minimo_unidades,
      'status', v_rev.status,
      'nota', v_rev.nota
    ),
    'regras', jsonb_build_object(
      'minimo_unidades', v_rev.minimo_unidades,
      'minimo_produtos', public.config_revenda('revenda_minimo_produtos', 4)::int
    ),
    'stats', jsonb_build_object(
      'pedidos', (SELECT count(*) FROM public.revendedor_pedidos p
                  WHERE p.revendedor_id = v_rev.id),
      'em_curso', (SELECT count(*) FROM public.revendedor_pedidos p
                   WHERE p.revendedor_id = v_rev.id
                     AND p.status IN ('novo','em_analise','cotado','aprovado')),
      'entregues', (SELECT count(*) FROM public.revendedor_pedidos p
                    WHERE p.revendedor_id = v_rev.id AND p.status = 'entregue'),
      'valor_total', (SELECT COALESCE(sum(p.valor_estimado), 0)
                      FROM public.revendedor_pedidos p
                      WHERE p.revendedor_id = v_rev.id AND p.status <> 'cancelado'),
      'valor_em_curso', (SELECT COALESCE(sum(p.valor_estimado), 0)
                         FROM public.revendedor_pedidos p
                         WHERE p.revendedor_id = v_rev.id
                           AND p.status IN ('novo','em_analise','cotado','aprovado'))
    ),
    'gestores', jsonb_build_object(
      'provincia', CASE WHEN v_gestor IS NULL THEN NULL
                        ELSE jsonb_build_object('id', v_gestor, 'nome', v_gestor_n) END,
      'nacional',  CASE WHEN v_nac IS NULL THEN NULL
                        ELSE jsonb_build_object('id', v_nac, 'nome', v_nac_n) END
    )
  );
END;
$$;

-- -----------------------------------------------------------------------------
-- 9. PERMISSÕES
-- -----------------------------------------------------------------------------
GRANT EXECUTE ON FUNCTION public.catalogo_revenda_gestao()      TO authenticated;
GRANT EXECUTE ON FUNCTION public.adicionar_produto_catalogo(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.remover_produto_catalogo(uuid)   TO authenticated;
GRANT EXECUTE ON FUNCTION public.adicionar_todos_catalogo()       TO authenticated;
GRANT EXECUTE ON FUNCTION public.limpar_preco_revenda(uuid)       TO authenticated;
GRANT EXECUTE ON FUNCTION public.revendedor_catalogo(uuid)        TO authenticated;
GRANT EXECUTE ON FUNCTION public.registar_pedido_revendedor(jsonb, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.minha_revenda()                  TO authenticated;

-- -----------------------------------------------------------------------------
-- 10. VERIFICAÇÃO
-- -----------------------------------------------------------------------------
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public' AND p.proname = 'catalogo_revenda_gestao'
  ) THEN
    RAISE EXCEPTION '0031: catalogo_revenda_gestao() não foi criada.';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.platform_settings WHERE key = 'revenda_minimo_produtos'
  ) THEN
    RAISE EXCEPTION '0031: revenda_minimo_produtos não foi gravado.';
  END IF;
END;
$$;


-- ###########################################################################
-- ##  PREÇO DE GROSSO POR REDUÇÃO ABSOLUTA E TABELA DE LUCRO
-- ###########################################################################

-- =============================================================================
-- 0032 — PREÇO DE GROSSO POR REDUÇÃO ABSOLUTA E A TABELA DE LUCRO
-- =============================================================================
--  O QUE ESTAVA MAL
--    1. **O grosso era uma percentagem cega.** `preco_revendedor()` aplicava
--       35% (ou o desconto do revendedor) sobre o preço de montra, igual para
--       um perfume de 32.000 Kz e para um de 7.500 Kz. Numa tabela de grosso
--       isso é ao contrário do que se quer: 35% num artigo barato dava ao
--       revendedor mais de metade do preço, e 35% num artigo caro não lhe dava
--       margem suficiente para o trabalho de revenda.
--    2. **O revendedor não via o lucro.** O catálogo mostrava «preço de loja»
--       e «preço de grosso», e deixava a conta para o cliente. Quem compra em
--       quantidade decide com três números: quanto paga, quanto vende, quanto
--       sobra — por unidade e no pedido.
--
--  O QUE PASSA A ACONTECER
--    1. A redução é **absoluta**, escolhida entre as três alavancas que a
--       gestão definiu: 3.500, 4.000 e 5.000 Kz. `reducao_grosso()` escolhe a
--       que deixa o revendedor mais perto da margem-alvo (20% por omissão),
--       sem nunca passar o tecto (30% por omissão) — acima disso a INUKA
--       deixa de ganhar no grosso.
--    2. Regra fundamental: **preço de cliente − redução = preço de aquisição**.
--       Quando nenhuma das três cabe no tecto (artigos baratos), a redução
--       encolhe até ao tecto em vez de dar prejuízo.
--    3. A ordem de precedência continua a respeitar os acordos:
--         a. preço escrito pela gestão em `precos_revenda` (vence tudo);
--         b. desconto negociado do revendedor (é um acordo, não uma tabela);
--         c. tabela de reduções (o automático).
--    4. `revendedor_catalogo()` passa a devolver `reducao`, `lucro_unidade`,
--       `margem_pct` (lucro sobre o preço de compra) e `desconto_pct` (lucro
--       sobre o preço de loja). O ecrã do revendedor mostra a tabela de lucro.
--    5. `minha_revenda()` devolve as regras do grosso — reduções, margem-alvo
--       e tecto — para o ecrã não as inventar.
--
--  Idempotente. Pode correr mais do que uma vez.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. AS ALAVANCAS DO GROSSO
-- -----------------------------------------------------------------------------
-- Guardadas como lista (não como número): a gestão pode acrescentar uma
-- quarta alavanca sem tocar no código.
INSERT INTO public.platform_settings (key, value)
VALUES ('revenda_reducoes', '{"value": [3500, 4000, 5000]}'::jsonb)
ON CONFLICT (key) DO NOTHING;

INSERT INTO public.platform_settings (key, value)
VALUES ('revenda_margem_alvo', '{"value": 0.20}'::jsonb)
ON CONFLICT (key) DO NOTHING;

INSERT INTO public.platform_settings (key, value)
VALUES ('revenda_margem_max', '{"value": 0.30}'::jsonb)
ON CONFLICT (key) DO NOTHING;

CREATE OR REPLACE FUNCTION public.reducoes_grosso()
RETURNS numeric[]
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT COALESCE(
    (SELECT array_agg(t.x::numeric ORDER BY t.x::numeric)
     FROM public.platform_settings ps
     CROSS JOIN LATERAL jsonb_array_elements_text(ps.value -> 'value') AS t(x)
     WHERE ps.key = 'revenda_reducoes'
       AND jsonb_typeof(ps.value -> 'value') = 'array'),
    ARRAY[3500, 4000, 5000]::numeric[]
  );
$$;

-- -----------------------------------------------------------------------------
-- 2. A ESCOLHA DA REDUÇÃO
-- -----------------------------------------------------------------------------
-- Devolve a redução a aplicar a um preço de cliente. A conta é sempre a mesma
-- para cada preço — dois revendedores da mesma província vêem o mesmo preço
-- no mesmo produto.
--
--   · margem = redução ÷ (preço − redução) — o lucro do revendedor sobre
--     aquilo que ele paga;
--   · entre as reduções que cabem no tecto, ganha a mais próxima da alvo;
--   · empate → ganha a maior, que é a que interessa a quem revende;
--   · nenhuma cabe → a redução encolhe até ao tecto.
CREATE OR REPLACE FUNCTION public.reducao_grosso(p_preco_cliente numeric)
RETURNS numeric
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_alvo   numeric := COALESCE(public.config_revenda('revenda_margem_alvo', 0.20), 0.20);
  v_tecto  numeric := COALESCE(public.config_revenda('revenda_margem_max', 0.30), 0.30);
  v_tiers  numeric[] := public.reducoes_grosso();
  v_tier   numeric;
  v_margem numeric;
  v_melhor numeric := NULL;
  v_dist   numeric := NULL;
BEGIN
  IF p_preco_cliente IS NULL OR p_preco_cliente <= 0 THEN
    RETURN 0;
  END IF;

  -- Um valor mal escrito na configuração não pode dar produto de graça.
  IF v_tecto <= 0 OR v_tecto >= 1 THEN v_tecto := 0.30; END IF;
  IF v_alvo < 0 OR v_alvo >= 1 THEN v_alvo := 0.20; END IF;

  FOREACH v_tier IN ARRAY v_tiers LOOP
    CONTINUE WHEN v_tier IS NULL OR v_tier <= 0 OR v_tier >= p_preco_cliente;

    v_margem := v_tier / (p_preco_cliente - v_tier);

    -- Acima do tecto deixa de ser estratégia: é prejuízo para a INUKA.
    CONTINUE WHEN v_margem > v_tecto;

    IF v_melhor IS NULL
       OR abs(v_margem - v_alvo) < v_dist
       OR (abs(v_margem - v_alvo) = v_dist AND v_tier > v_melhor) THEN
      v_melhor := v_tier;
      v_dist   := abs(v_margem - v_alvo);
    END IF;
  END LOOP;

  IF v_melhor IS NULL THEN
    v_melhor := p_preco_cliente * v_tecto / (1 + v_tecto);
  END IF;

  -- Preço redondo ao cento de Kwanza: a tabela não mostra 11.154 Kz.
  -- Arredonda **para baixo** — para cima, um tecto de 30% podia sair a 30,1%
  -- (9.500 × 0,30 ÷ 1,30 = 2.192 → 2.200 dava 30,14% de margem).
  v_melhor := floor(v_melhor / 100) * 100;

  RETURN LEAST(GREATEST(v_melhor, 0), p_preco_cliente);
END;
$$;

-- -----------------------------------------------------------------------------
-- 3. O PREÇO DE UMA UNIDADE PARA REVENDA
-- -----------------------------------------------------------------------------
-- Ordem de precedência (nunca do browser):
--   1. preço escrito pela gestão para o produto;
--   2. desconto negociado do revendedor (percentagem, é um acordo);
--   3. tabela de reduções sobre o preço normal de cliente final.
--
-- O preço de base é o **preço normal** do produto (`promotional_price` ou
-- `official_price`), não `preco_efetivo()`. Uma promoção de província é uma
-- campanha para o cliente final, com prazo; se ela também baixasse o preço de
-- grosso, a INUKA perdia duas vezes no mesmo artigo — no desconto da campanha
-- e na redução do revendedor. O revendedor compra ao preço de tabela, e a
-- campanha é dele para aproveitar na venda.
CREATE OR REPLACE FUNCTION public.preco_revendedor(
  p_produto    uuid,
  p_revendedor uuid DEFAULT NULL
)
RETURNS numeric
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_escrito  numeric;
  v_desconto numeric;
  v_cliente  numeric;
BEGIN
  SELECT pr.preco INTO v_escrito
  FROM public.precos_revenda pr
  WHERE pr.product_id = p_produto;

  IF v_escrito IS NOT NULL THEN
    RETURN v_escrito;
  END IF;

  IF p_revendedor IS NOT NULL THEN
    SELECT r.desconto INTO v_desconto
    FROM public.revendedores r
    WHERE r.id = p_revendedor;
  END IF;

  SELECT COALESCE(p.promotional_price, p.official_price)::numeric
  INTO v_cliente
  FROM public.products p
  WHERE p.id = p_produto;

  IF v_cliente IS NULL THEN
    RETURN NULL;
  END IF;

  IF v_desconto IS NOT NULL THEN
    -- Um erro de digitação (3,5 em vez de 0,35) não pode dar produto de graça.
    RETURN round(v_cliente * (1 - LEAST(0.9, GREATEST(0, v_desconto))), 2);
  END IF;

  RETURN GREATEST(0, v_cliente - public.reducao_grosso(v_cliente));
END;
$$;

-- -----------------------------------------------------------------------------
-- 4. O CATÁLOGO DO REVENDEDOR, COM A CONTA FEITA
-- -----------------------------------------------------------------------------
-- `RETURNS TABLE` obriga a recriar: `CREATE OR REPLACE` não muda a lista de
-- colunas de saída. O `DROP` leva o `GRANT` atrás, e o `GRANT` volta no fim.
--
--   lucro_unidade = preço de cliente − preço de grosso
--   margem_pct    = lucro ÷ preço de grosso   (o que se ganha por cada Kz pago)
--   desconto_pct  = lucro ÷ preço de cliente  (o que se poupou na montra)
DROP FUNCTION IF EXISTS public.revendedor_catalogo(uuid);

CREATE OR REPLACE FUNCTION public.revendedor_catalogo(p_provincia uuid DEFAULT NULL)
RETURNS TABLE (
  product_id     uuid,
  nome           text,
  sku            text,
  categoria      text,
  imagem         text,
  preco_loja     numeric,
  preco_grosso   numeric,
  reducao        numeric,
  lucro_unidade  numeric,
  margem_pct     numeric,
  desconto_pct   numeric,
  minimo         int,
  stock          int
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_rev     uuid := public.meu_revendedor();
  v_prov    uuid := p_provincia;
  v_minimo  int;
BEGIN
  IF NOT (public.is_reseller() OR public.is_manager()) THEN
    RAISE EXCEPTION 'Catálogo de grosso reservado a revendedores.'
      USING ERRCODE = '42501';
  END IF;

  IF v_prov IS NULL THEN
    SELECT COALESCE(r.provincia_id, public.my_province()) INTO v_prov
    FROM public.revendedores r WHERE r.id = v_rev;
    v_prov := COALESCE(v_prov, p_provincia);
  END IF;

  SELECT COALESCE(r.minimo_unidades,
                  public.config_revenda('revenda_minimo', 5)::int)
  INTO v_minimo
  FROM (SELECT 1) x
  LEFT JOIN public.revendedores r ON r.id = v_rev;

  RETURN QUERY
  SELECT p.id,
         p.name,
         p.sku,
         c.name,
         (SELECT pi.url FROM public.product_images pi
          WHERE pi.product_id = p.id AND pi.url IS NOT NULL
          ORDER BY pi.is_primary DESC, pi.sort_order LIMIT 1),
         b.loja,
         b.grosso,
         b.loja - b.grosso,
         b.loja - b.grosso,
         round(100 * (b.loja - b.grosso) / NULLIF(b.grosso, 0), 1),
         round(100 * (b.loja - b.grosso) / NULLIF(b.loja, 0), 1),
         v_minimo,
         (SELECT CASE WHEN count(*) = 0 THEN NULL
                      ELSE GREATEST(0, sum(i.quantity - i.reserved_quantity))::int
                 END
          FROM public.inventory i
          WHERE i.product_id = p.id
            AND (v_prov IS NULL OR i.provincia_id = v_prov))
  FROM public.products p
  JOIN public.precos_revenda pr ON pr.product_id = p.id
  LEFT JOIN public.categories c ON c.id = p.category_id
  CROSS JOIN LATERAL (
    SELECT COALESCE(p.promotional_price, p.official_price)::numeric AS loja,
           public.preco_revendedor(p.id, v_rev)::numeric            AS grosso
  ) b
  WHERE p.is_active
  ORDER BY c.name NULLS LAST, p.name;
END;
$$;

-- -----------------------------------------------------------------------------
-- 5. O CADASTRO DA GESTÃO USA A MESMA CONTA
-- -----------------------------------------------------------------------------
-- Se o cadastro tivesse a sua própria fórmula, o preço que a gestão vê aqui
-- não era o preço que o revendedor paga. É a mesma função, o mesmo número.
CREATE OR REPLACE FUNCTION public.catalogo_revenda_gestao()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_out jsonb;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Só a gestão vê o catálogo de grosso' USING ERRCODE = '42501';
  END IF;

  SELECT jsonb_build_object(
    'minimo_produtos', public.config_revenda('revenda_minimo_produtos', 4)::int,
    'desconto',        public.config_revenda('revenda_desconto', 0.35),
    'reducoes',        to_jsonb(public.reducoes_grosso()),
    'margem_alvo',     public.config_revenda('revenda_margem_alvo', 0.20),
    'margem_max',      public.config_revenda('revenda_margem_max', 0.30),
    'totais', jsonb_build_object(
      'produtos',    count(*),
      'no_catalogo', count(*) FILTER (WHERE pr.product_id IS NOT NULL),
      'com_preco',   count(*) FILTER (WHERE pr.preco IS NOT NULL)
    ),
    'produtos', coalesce(
      jsonb_agg(
        jsonb_build_object(
          'product_id',   p.id,
          'nome',         p.name,
          'sku',          p.sku,
          'categoria',    c.name,
          'imagem',       (SELECT pi.url FROM public.product_images pi
                           WHERE pi.product_id = p.id AND pi.url IS NOT NULL
                           ORDER BY pi.is_primary DESC, pi.sort_order LIMIT 1),
          'preco_loja',   b.loja,
          'no_catalogo',  pr.product_id IS NOT NULL,
          'preco_proprio', pr.preco,
          'reducao',      b.loja - coalesce(pr.preco, b.loja - public.reducao_grosso(b.loja)),
          'preco_grosso', coalesce(pr.preco, b.loja - public.reducao_grosso(b.loja)),
          'margem_pct',   round(
                            100 * (b.loja - coalesce(pr.preco, b.loja - public.reducao_grosso(b.loja)))
                            / NULLIF(coalesce(pr.preco, b.loja - public.reducao_grosso(b.loja)), 0),
                            1
                          ),
          'nota',         pr.nota,
          'stock',        (SELECT CASE WHEN count(*) = 0 THEN NULL
                                       ELSE GREATEST(0, sum(i.quantity - i.reserved_quantity))::int
                                  END
                           FROM public.inventory i
                           WHERE i.product_id = p.id)
        )
        ORDER BY (pr.product_id IS NULL), c.name NULLS LAST, p.name
      ),
      '[]'::jsonb
    )
  )
  INTO v_out
  FROM public.products p
  LEFT JOIN public.categories c ON c.id = p.category_id
  LEFT JOIN public.precos_revenda pr ON pr.product_id = p.id
  CROSS JOIN LATERAL (
    SELECT COALESCE(p.promotional_price, p.official_price)::numeric AS loja
  ) b
  WHERE p.is_active;

  RETURN v_out;
END;
$$;

-- -----------------------------------------------------------------------------
-- 6. AS REGRAS DO GROSSO CHEGAM AO ECRÃ DO REVENDEDOR
-- -----------------------------------------------------------------------------
-- `desconto` deixa de ter um valor inventado: quando é `NULL`, o revendedor
-- não tem acordo próprio e o preço vem da tabela de reduções. O ecrã mostra
-- «tabela de reduções» em vez de «35%», que já não é verdade.
CREATE OR REPLACE FUNCTION public.minha_revenda()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_rev      public.revendedores;
  v_prov     text;
  v_gestor   uuid;
  v_gestor_n text;
  v_nac      uuid;
  v_nac_n    text;
BEGIN
  SELECT * INTO v_rev FROM public.revendedores r WHERE r.user_id = auth.uid();
  IF v_rev.id IS NULL THEN
    RETURN jsonb_build_object('revendedor', NULL);
  END IF;

  SELECT pr.nome INTO v_prov
  FROM public.provincias pr WHERE pr.id = v_rev.provincia_id;

  -- Gerente da província (o que acompanha este revendedor, se existir). A
  -- administração nacional fica de fora desta escolha mesmo quando está
  -- sediada na província: quem responde ao revendedor é o gerente local.
  SELECT p.id, p.full_name INTO v_gestor, v_gestor_n
  FROM public.profiles p
  WHERE p.role = 'manager'::public.user_role
    AND p.is_active
    AND (
      p.id = v_rev.manager_id
      OR (v_rev.manager_id IS NULL
          AND p.provincia_id = v_rev.provincia_id
          AND NOT p.is_national_admin)
    )
  ORDER BY (p.id = v_rev.manager_id) DESC, p.created_at
  LIMIT 1;

  -- Província sem gerente próprio: aceita-se qualquer gestor da província,
  -- para o revendedor não ficar sem ninguém com quem falar.
  IF v_gestor IS NULL THEN
    SELECT p.id, p.full_name INTO v_gestor, v_gestor_n
    FROM public.profiles p
    WHERE p.role = 'manager'::public.user_role
      AND p.is_active
      AND p.provincia_id = v_rev.provincia_id
    ORDER BY p.created_at
    LIMIT 1;
  END IF;

  -- Administração nacional: sem província ou marcada como nacional.
  SELECT p.id, p.full_name INTO v_nac, v_nac_n
  FROM public.profiles p
  WHERE p.role = 'manager'::public.user_role
    AND p.is_active
    AND (p.is_national_admin OR p.provincia_id IS NULL)
    AND p.id <> COALESCE(v_gestor, '00000000-0000-0000-0000-000000000000'::uuid)
  ORDER BY p.created_at
  LIMIT 1;

  RETURN jsonb_build_object(
    'revendedor', jsonb_build_object(
      'id', v_rev.id,
      'tipo', v_rev.tipo,
      'nome', v_rev.nome,
      'nif', v_rev.nif,
      'telefone', v_rev.telefone,
      'email', v_rev.email,
      'provincia_id', v_rev.provincia_id,
      'provincia', v_prov,
      'loja_id', v_rev.loja_id,
      'desconto', v_rev.desconto,
      'minimo_unidades', v_rev.minimo_unidades,
      'status', v_rev.status,
      'nota', v_rev.nota
    ),
    'regras', jsonb_build_object(
      'minimo_unidades', v_rev.minimo_unidades,
      'minimo_produtos', public.config_revenda('revenda_minimo_produtos', 4)::int,
      'reducoes', to_jsonb(public.reducoes_grosso()),
      'margem_alvo', public.config_revenda('revenda_margem_alvo', 0.20),
      'margem_max', public.config_revenda('revenda_margem_max', 0.30)
    ),
    'stats', jsonb_build_object(
      'pedidos', (SELECT count(*) FROM public.revendedor_pedidos p
                  WHERE p.revendedor_id = v_rev.id),
      'em_curso', (SELECT count(*) FROM public.revendedor_pedidos p
                   WHERE p.revendedor_id = v_rev.id
                     AND p.status IN ('novo','em_analise','cotado','aprovado')),
      'entregues', (SELECT count(*) FROM public.revendedor_pedidos p
                    WHERE p.revendedor_id = v_rev.id AND p.status = 'entregue'),
      'valor_total', (SELECT COALESCE(sum(p.valor_estimado), 0)
                      FROM public.revendedor_pedidos p
                      WHERE p.revendedor_id = v_rev.id AND p.status <> 'cancelado'),
      'valor_em_curso', (SELECT COALESCE(sum(p.valor_estimado), 0)
                         FROM public.revendedor_pedidos p
                         WHERE p.revendedor_id = v_rev.id
                           AND p.status IN ('novo','em_analise','cotado','aprovado'))
    ),
    'gestores', jsonb_build_object(
      'provincia', CASE WHEN v_gestor IS NULL THEN NULL
                        ELSE jsonb_build_object('id', v_gestor, 'nome', v_gestor_n) END,
      'nacional',  CASE WHEN v_nac IS NULL THEN NULL
                        ELSE jsonb_build_object('id', v_nac, 'nome', v_nac_n) END
    )
  );
END;
$$;

-- -----------------------------------------------------------------------------
-- 7. PERMISSÕES
-- -----------------------------------------------------------------------------
GRANT EXECUTE ON FUNCTION public.reducoes_grosso()                TO authenticated;
GRANT EXECUTE ON FUNCTION public.reducao_grosso(numeric)          TO authenticated;
GRANT EXECUTE ON FUNCTION public.preco_revendedor(uuid, uuid)     TO authenticated;
GRANT EXECUTE ON FUNCTION public.revendedor_catalogo(uuid)        TO authenticated;
GRANT EXECUTE ON FUNCTION public.catalogo_revenda_gestao()        TO authenticated;
GRANT EXECUTE ON FUNCTION public.minha_revenda()                  TO authenticated;

-- -----------------------------------------------------------------------------
-- 8. VERIFICAÇÃO
-- -----------------------------------------------------------------------------
DO $$
DECLARE
  v_alvo numeric;
  v_reducoes numeric[];
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public' AND p.proname = 'reducao_grosso'
  ) THEN
    RAISE EXCEPTION '0032: reducao_grosso() não foi criada.';
  END IF;

  v_reducoes := public.reducoes_grosso();
  IF v_reducoes IS NULL OR array_length(v_reducoes, 1) <> 3 THEN
    RAISE EXCEPTION '0032: a tabela de reduções não tem três alavancas (tem %).',
      COALESCE(array_length(v_reducoes, 1), 0);
  END IF;

  -- A conta que o negócio pediu, conferida na criação da migração: 30.000 Kz
  -- com a redução escolhida tem de dar uma margem dentro do tecto.
  v_alvo := public.reducao_grosso(30000);
  IF v_alvo <= 0 OR v_alvo > 30000 * 0.35 THEN
    RAISE EXCEPTION '0032: redução de 30.000 Kz fora do razoável (%).', v_alvo;
  END IF;
END;
$$;


-- ###########################################################################
-- ##  PREÇO DE REVENDA OFICIAL (TABELA 2026)
-- ###########################################################################

-- =============================================================================
-- 0033 — PREÇO DE REVENDA OFICIAL: A TABELA 2026 MANDA SOZINHA
-- =============================================================================
--  O QUE ESTAVA MAL
--    1. O grosso tinha três fontes de preço: um preço escrito pela gestão, o
--       desconto negociado do revendedor e, por baixo de tudo, a tabela de
--       reduções da 0032. Só a primeira era oficial. As outras duas eram
--       contas — e o revendedor via um número que não era o preço da tabela
--       INUKA 2026.
--    2. O revendedor via, ao lado do preço dele, o preço de cliente, o lucro
--       por unidade e a margem. A decisão de compra ficava a meio caminho
--       entre o catálogo e uma folha de cálculo.
--    3. Faltavam preços: dos 99 produtos activos, só 18 estavam no grosso, e
--       nenhum tinha preço escrito.
--
--  O QUE PASSA A ACONTECER
--    1. **O PREÇO DE REVENDA DA TABELA 2026 É O PREÇO.** Escrito em
--       `precos_revenda.preco`, um por produto, sem cálculo nenhum por cima.
--       O desconto negociado do revendedor e a tabela de reduções deixam de
--       tocar no preço do catálogo de grosso.
--    2. **Sem preço escrito, o produto não se vende a grosso.** Um produto no
--       catálogo sem preço não aparece ao revendedor e não entra em pedidos —
--       é uma linha pendente, à espera de decisão da gestão. Não se inventa
--       um preço para tapar o buraco.
--    3. O preço de cliente final continua a ser o preço de cliente final: esta
--       migração não toca em `official_price` nem em `promotional_price`. O
--       que muda é só o que o revendedor paga.
--    4. Os produtos que a tabela 2026 não lista ficam no catálogo **sem
--       preço** (a linha não se apaga): a gestão vê-os como pendentes e
--       decide. Nada é eliminado.
--
--  Os preços entram por SKU, não por `id`: o `id` muda de base para base, o
--  SKU é o mesmo em qualquer instalação. O bloco de dados só preenche preços
--  em falta (`preco IS NULL`) — um preço já escrito pela gestão nunca é
--  substituído por uma segunda execução.
--
--  Idempotente. Pode correr mais do que uma vez.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. A TABELA OFICIAL DE PREÇO DE REVENDA (INUKA 2026)
-- -----------------------------------------------------------------------------
-- 81 produtos, 43 páginas do portfólio, o valor do campo «PREÇO REVENDA».
-- Soma a preço de loja: 1.238.000 Kz. Soma a preço de revenda: 920.500 Kz.
WITH oficial (sku, preco) AS (
  VALUES
    ('INUKA-2026-001', 6500),
    ('INUKA-2026-002', 6500),
    ('INUKA-2026-003', 15000),
    ('INUKA-2026-004', 5000),
    ('INUKA-2026-005', 8500),
    ('INUKA-2026-006', 55000),
    ('INUKA-2026-007', 15000),
    ('INUKA-2026-008', 9000),
    ('INUKA-2026-009', 15000),
    ('INUKA-2026-010', 11000),
    ('INUKA-2026-011', 15000),
    ('INUKA-2026-012', 5000),
    ('INUKA-2026-013', 8500),
    ('INUKA-2026-014', 15000),
    ('INUKA-2026-015', 11000),
    ('INUKA-2026-016', 10000),
    ('INUKA-2026-017', 14000),
    ('INUKA-2026-018', 14000),
    ('INUKA-2026-019', 14000),
    ('INUKA-2026-020', 4000),
    ('INUKA-2026-021', 8500),
    ('INUKA-2026-022', 14000),
    ('INUKA-2026-023', 8500),
    ('INUKA-2026-024', 10000),
    ('INUKA-2026-025', 9000),
    ('INUKA-2026-026', 15000),
    ('INUKA-2026-027', 8500),
    ('INUKA-2026-028', 10000),
    ('INUKA-2026-029', 8500),
    ('INUKA-2026-030', 8500),
    ('INUKA-2026-031', 37000),
    ('INUKA-2026-032', 4000),
    ('INUKA-2026-033', 11000),
    ('INUKA-2026-034', 8500),
    ('INUKA-2026-035', 14000),
    ('INUKA-2026-036', 14000),
    ('INUKA-2026-037', 8500),
    ('INUKA-2026-038', 14000),
    ('INUKA-2026-039', 14000),
    ('INUKA-2026-040', 9000),
    ('INUKA-2026-041', 15000),
    ('INUKA-2026-042', 15000),
    ('INUKA-2026-043', 10000),
    ('INUKA-2026-044', 14000),
    ('INUKA-2026-045', 5000),
    ('INUKA-2026-046', 15000),
    ('INUKA-2026-047', 14000),
    ('INUKA-2026-048', 11000),
    ('INUKA-2026-049', 12000),
    ('INUKA-2026-050', 7500),
    ('INUKA-2026-051', 12000),
    ('INUKA-2026-052', 12000),
    ('INUKA-2026-053', 12000),
    ('INUKA-2026-054', 14000),
    ('INUKA-2026-055', 8500),
    ('INUKA-2026-056', 15000),
    ('INUKA-2026-057', 8500),
    ('INUKA-2026-058', 25000),
    ('INUKA-2026-059', 12000),
    ('INUKA-2026-060', 10000),
    ('INUKA-2026-061', 11000),
    ('INUKA-2026-062', 6500),
    ('INUKA-2026-063', 8500),
    ('INUKA-2026-064', 12000),
    ('INUKA-2026-065', 14000),
    ('INUKA-2026-066', 15000),
    ('INUKA-2026-067', 14000),
    ('INUKA-2026-068', 6500),
    ('INUKA-2026-069', 6500),
    ('INUKA-2026-070', 3000),
    ('INUKA-2026-071', 5500),
    ('INUKA-2026-072', 8500),
    ('INUKA-2026-073', 5000),
    ('INUKA-2026-074', 5000),
    ('INUKA-2026-075', 5000),
    ('INUKA-2026-076', 6500),
    ('INUKA-2026-077', 6500),
    ('INUKA-2026-078', 6500),
    ('INUKA-2026-079', 18000),
    ('INUKA-2026-080', 13000),
    ('INUKA-2026-081', 5000)
)
INSERT INTO public.precos_revenda (product_id, preco, nota, updated_at)
SELECT p.id, o.preco, 'Tabela 2026 — preço de revenda', now()
FROM oficial o
JOIN public.products p ON p.sku = o.sku
ON CONFLICT (product_id) DO UPDATE
  SET preco = EXCLUDED.preco
  WHERE public.precos_revenda.preco IS NULL;

-- -----------------------------------------------------------------------------
-- 2. UMA SÓ PERGUNTA: «QUAL É O PREÇO ESCRITO DESTE PRODUTO?»
-- -----------------------------------------------------------------------------
-- `NULL` é uma resposta legítima: não há preço de revenda definido. Todas as
-- funções abaixo usam esta porta, para não haver duas maneiras de ler o mesmo
-- número.
CREATE OR REPLACE FUNCTION public.preco_revenda_escrito(p_produto uuid)
RETURNS numeric
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT pr.preco
  FROM public.precos_revenda pr
  WHERE pr.product_id = p_produto;
$$;

-- -----------------------------------------------------------------------------
-- 3. O CATÁLOGO DO REVENDEDOR: SÓ PREÇO ESCRITO, SÓ PRODUTO COM PREÇO
-- -----------------------------------------------------------------------------
-- `RETURNS TABLE` obriga a recriar: `CREATE OR REPLACE` não muda a lista de
-- colunas de saída. O `DROP` leva o `GRANT` atrás, e o `GRANT` volta no fim.
--
-- As colunas `reducao`, `lucro_unidade`, `margem_pct` e `desconto_pct`
-- continuam a sair (há ecrãs antigos que as pedem) mas já não são uma política
-- de preço: são a diferença entre a tabela de loja e o preço escrito, para
-- uso interno. O ecrã do revendedor deixou de as mostrar.
DROP FUNCTION IF EXISTS public.revendedor_catalogo(uuid);

CREATE OR REPLACE FUNCTION public.revendedor_catalogo(p_provincia uuid DEFAULT NULL)
RETURNS TABLE (
  product_id     uuid,
  nome           text,
  sku            text,
  categoria      text,
  imagem         text,
  preco_loja     numeric,
  preco_grosso   numeric,
  reducao        numeric,
  lucro_unidade  numeric,
  margem_pct     numeric,
  desconto_pct   numeric,
  minimo         int,
  stock          int
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_rev     uuid := public.meu_revendedor();
  v_prov    uuid := p_provincia;
  v_minimo  int;
BEGIN
  IF NOT (public.is_reseller() OR public.is_manager()) THEN
    RAISE EXCEPTION 'Catálogo de grosso reservado a revendedores.'
      USING ERRCODE = '42501';
  END IF;

  IF v_prov IS NULL THEN
    SELECT COALESCE(r.provincia_id, public.my_province()) INTO v_prov
    FROM public.revendedores r WHERE r.id = v_rev;
    v_prov := COALESCE(v_prov, p_provincia);
  END IF;

  SELECT COALESCE(r.minimo_unidades,
                  public.config_revenda('revenda_minimo', 5)::int)
  INTO v_minimo
  FROM (SELECT 1) x
  LEFT JOIN public.revendedores r ON r.id = v_rev;

  RETURN QUERY
  SELECT p.id,
         p.name,
         p.sku,
         c.name,
         (SELECT pi.url FROM public.product_images pi
          WHERE pi.product_id = p.id AND pi.url IS NOT NULL
          ORDER BY pi.is_primary DESC, pi.sort_order LIMIT 1),
         b.loja,
         pr.preco,
         b.loja - pr.preco,
         b.loja - pr.preco,
         round(100 * (b.loja - pr.preco) / NULLIF(pr.preco, 0), 1),
         round(100 * (b.loja - pr.preco) / NULLIF(b.loja, 0), 1),
         v_minimo,
         (SELECT CASE WHEN count(*) = 0 THEN NULL
                      ELSE GREATEST(0, sum(i.quantity - i.reserved_quantity))::int
                 END
          FROM public.inventory i
          WHERE i.product_id = p.id
            AND (v_prov IS NULL OR i.provincia_id = v_prov))
  FROM public.products p
  JOIN public.precos_revenda pr ON pr.product_id = p.id
  LEFT JOIN public.categories c ON c.id = p.category_id
  CROSS JOIN LATERAL (
    SELECT COALESCE(p.promotional_price, p.official_price)::numeric AS loja
  ) b
  WHERE p.is_active
    AND pr.preco IS NOT NULL
    AND pr.preco > 0
  ORDER BY c.name NULLS LAST, p.name;
END;
$$;

GRANT EXECUTE ON FUNCTION public.revendedor_catalogo(uuid) TO authenticated;

-- -----------------------------------------------------------------------------
-- 4. O PEDIDO É COTADO PELO PREÇO ESCRITO — NUNCA PELO BROWSER
-- -----------------------------------------------------------------------------
-- Antes cotava por `preco_revendedor()`, que ainda aplicava o desconto
-- negociado: o pedido saía a um preço diferente do que o catálogo mostrava.
-- Agora é o mesmo número nas duas pontas, e um produto sem preço escrito é
-- recusado em vez de entrar a zero.
CREATE OR REPLACE FUNCTION public.registar_pedido_revendedor(
  p_itens    jsonb,
  p_mensagem text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_rev        public.revendedores;
  v_item       jsonb;
  v_prod       uuid;
  v_qtd        int;
  v_preco      numeric;
  v_nome       text;
  v_sku        text;
  v_pedido     uuid;
  v_numero     text;
  v_min_prod   int;
  v_distintos  int;
  v_linhas     int;
  v_total_u    int := 0;
  v_total_v    numeric := 0;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Sessão necessária' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_rev
  FROM public.revendedores r
  WHERE r.user_id = auth.uid() AND r.status = 'activo';

  IF v_rev.id IS NULL THEN
    RAISE EXCEPTION 'Só revendedores activos podem fazer pedidos.'
      USING ERRCODE = '42501';
  END IF;

  IF p_itens IS NULL OR jsonb_typeof(p_itens) <> 'array'
     OR jsonb_array_length(p_itens) = 0 THEN
    RAISE EXCEPTION 'O pedido está vazio.';
  END IF;

  -- --- mínimo de produtos diferentes ---
  v_min_prod := public.config_revenda('revenda_minimo_produtos', 4)::int;

  SELECT count(DISTINCT (i ->> 'product_id'))::int,
         count(*)::int
  INTO v_distintos, v_linhas
  FROM jsonb_array_elements(p_itens) i;

  IF v_linhas <> v_distintos THEN
    RAISE EXCEPTION 'Há produtos repetidos no pedido. Junte as quantidades numa linha só.';
  END IF;

  IF v_distintos < v_min_prod THEN
    RAISE EXCEPTION 'O pedido de grosso exige pelo menos % produtos diferentes (tem %).',
      v_min_prod, v_distintos;
  END IF;

  v_numero := 'RV-' || to_char(now(), 'YYYY') || '-' ||
              lpad(nextval('public.revendedor_pedido_numero')::text, 4, '0');

  INSERT INTO public.revendedor_pedidos
    (numero, revendedor_id, provincia_id, loja_id, mensagem)
  VALUES
    (v_numero, v_rev.id, v_rev.provincia_id,
     COALESCE(v_rev.loja_id, public.loja_da_provincia(v_rev.provincia_id)),
     NULLIF(btrim(COALESCE(p_mensagem, '')), ''))
  RETURNING id INTO v_pedido;

  FOR v_item IN SELECT * FROM jsonb_array_elements(p_itens)
  LOOP
    v_prod := NULLIF(v_item ->> 'product_id', '')::uuid;
    v_qtd  := COALESCE(NULLIF(v_item ->> 'quantidade', '')::int, 0);

    IF v_prod IS NULL THEN
      RAISE EXCEPTION 'Há uma linha sem produto.';
    END IF;

    IF v_qtd < v_rev.minimo_unidades THEN
      RAISE EXCEPTION 'Cada produto exige pelo menos % unidades.',
        v_rev.minimo_unidades;
    END IF;

    SELECT p.name, p.sku INTO v_nome, v_sku
    FROM public.products p
    WHERE p.id = v_prod AND p.is_active;

    IF v_nome IS NULL THEN
      RAISE EXCEPTION 'Há um produto indisponível no pedido.';
    END IF;

    IF NOT EXISTS (
      SELECT 1 FROM public.precos_revenda pr WHERE pr.product_id = v_prod
    ) THEN
      RAISE EXCEPTION 'O produto «%» não está no catálogo de grosso.', v_nome;
    END IF;

    v_preco := public.preco_revenda_escrito(v_prod);

    IF v_preco IS NULL OR v_preco <= 0 THEN
      RAISE EXCEPTION 'O produto «%» ainda não tem preço de revenda definido.', v_nome;
    END IF;

    INSERT INTO public.revendedor_pedido_itens
      (pedido_id, product_id, nome_produto, sku, quantidade, preco_unitario, subtotal)
    VALUES
      (v_pedido, v_prod, v_nome, v_sku, v_qtd, v_preco, round(v_preco * v_qtd, 2));

    v_total_u := v_total_u + v_qtd;
    v_total_v := v_total_v + round(v_preco * v_qtd, 2);
  END LOOP;

  UPDATE public.revendedor_pedidos
  SET total_unidades = v_total_u,
      valor_estimado = v_total_v,
      updated_at = now()
  WHERE id = v_pedido;

  RETURN jsonb_build_object(
    'id', v_pedido,
    'numero', v_numero,
    'total_unidades', v_total_u,
    'valor_estimado', v_total_v
  );
END;
$$;

-- -----------------------------------------------------------------------------
-- 5. O CADASTRO DA GESTÃO MOSTRA O PREÇO ESCRITO E AS LINHAS PENDENTES
-- -----------------------------------------------------------------------------
-- `preco_grosso` passa a ser o preço escrito, e pode ser `NULL`: é assim que a
-- gestão vê, sem abrir produto a produto, o que está no catálogo mas ainda não
-- tem preço. `totais.pendentes` conta exactamente esses.
CREATE OR REPLACE FUNCTION public.catalogo_revenda_gestao()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_out jsonb;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Só a gestão vê o catálogo de grosso' USING ERRCODE = '42501';
  END IF;

  SELECT jsonb_build_object(
    'minimo_produtos', public.config_revenda('revenda_minimo_produtos', 4)::int,
    'desconto',        public.config_revenda('revenda_desconto', 0.35),
    'reducoes',        to_jsonb(public.reducoes_grosso()),
    'margem_alvo',     public.config_revenda('revenda_margem_alvo', 0.20),
    'margem_max',      public.config_revenda('revenda_margem_max', 0.30),
    'totais', jsonb_build_object(
      'produtos',    count(*),
      'no_catalogo', count(*) FILTER (WHERE pr.product_id IS NOT NULL),
      'com_preco',   count(*) FILTER (WHERE pr.preco IS NOT NULL),
      'pendentes',   count(*) FILTER (WHERE pr.product_id IS NOT NULL AND pr.preco IS NULL)
    ),
    'produtos', coalesce(
      jsonb_agg(
        jsonb_build_object(
          'product_id',   p.id,
          'nome',         p.name,
          'sku',          p.sku,
          'categoria',    c.name,
          'imagem',       (SELECT pi.url FROM public.product_images pi
                           WHERE pi.product_id = p.id AND pi.url IS NOT NULL
                           ORDER BY pi.is_primary DESC, pi.sort_order LIMIT 1),
          'preco_loja',   b.loja,
          'no_catalogo',  pr.product_id IS NOT NULL,
          'preco_proprio', pr.preco,
          'reducao',      CASE WHEN pr.preco IS NULL THEN 0 ELSE b.loja - pr.preco END,
          'preco_grosso', pr.preco,
          'margem_pct',   CASE WHEN pr.preco IS NULL OR pr.preco = 0 THEN 0
                               ELSE round(100 * (b.loja - pr.preco) / pr.preco, 1) END,
          'nota',         pr.nota,
          'stock',        (SELECT CASE WHEN count(*) = 0 THEN NULL
                                       ELSE GREATEST(0, sum(i.quantity - i.reserved_quantity))::int
                                  END
                           FROM public.inventory i
                           WHERE i.product_id = p.id)
        )
        ORDER BY (pr.product_id IS NULL), (pr.preco IS NULL), c.name NULLS LAST, p.name
      ),
      '[]'::jsonb
    )
  )
  INTO v_out
  FROM public.products p
  LEFT JOIN public.categories c ON c.id = p.category_id
  LEFT JOIN public.precos_revenda pr ON pr.product_id = p.id
  CROSS JOIN LATERAL (
    SELECT COALESCE(p.promotional_price, p.official_price)::numeric AS loja
  ) b
  WHERE p.is_active;

  RETURN v_out;
END;
$$;

-- -----------------------------------------------------------------------------
-- 6. VERIFICAÇÃO
-- -----------------------------------------------------------------------------
-- Depois de correr, isto deve devolver 81 com preço:
--
--   SELECT count(*) FILTER (WHERE preco IS NOT NULL) AS com_preco,
--          count(*) FILTER (WHERE preco IS NULL)     AS sem_preco
--   FROM public.precos_revenda;
--
-- `sem_preco` conta os produtos que a gestão inscreveu no catálogo sem lhes
-- dar preço. Não são vendidos a grosso enquanto não tiverem um: aparecem no
-- cadastro da gestão como pendentes e ficam fora do catálogo do revendedor.
--
-- Os 18 artigos antigos que a tabela 2026 não lista (perfumes e cremes
-- clássicos, sem SKU) foram retirados do catálogo de grosso — continuam
-- activos na loja, com o preço de cliente final intacto. Para os vender a
-- grosso, a gestão inscreve-os e escreve o preço de revenda.


-- ###########################################################################
-- ##  SITUAÇÃO DA VENDA: PENDENTE → PAGO, HISTÓRICO E SALDOS
-- ###########################################################################

-- =============================================================================
-- 0034 — SITUAÇÃO DA VENDA: PENDENTE → PAGO, COM HISTÓRICO E SALDOS
-- =============================================================================
--  O QUE FALTAVA
--    1. `sales.payment_status` existia desde a 0001, mas ninguém o mudava: a
--       venda nascia «pendente» (ou «paga», à escolha de quem registava) e
--       ficava assim para sempre. Não havia como o gerente confirmar que o
--       dinheiro entrou — e, sem essa confirmação, o saldo do colaborador não
--       distinguia o que está por receber do que já está recebido.
--    2. Não se sabia **quem** confirmou nem **quando**. A venda só tinha
--       `updated_at`, que muda por qualquer motivo.
--    3. Não havia histórico: uma venda corrigida ou anulada não deixava rasto
--       de quem o fez.
--
--  O QUE PASSA A ACONTECER
--    1. `sales.payment_confirmed_at` e `payment_confirmed_by` guardam a
--       confirmação. Só a gestão os escreve, e só pela RPC
--       `confirmar_pagamento_venda()` — que tranca a linha, recusa segunda
--       confirmação e recusa venda anulada.
--    2. `sale_events` é o livro de alterações: registo, confirmação,
--       reabertura, correcção e anulação, com autor, data e (quando existe) o
--       motivo. Escreve-se por gatilho em `sales`, para nenhum caminho ficar
--       sem rasto — RPC, PostgREST ou SQL Editor.
--    3. `saldo_colaborador()` junta os dois lados do dinheiro:
--          · valores de VENDA (contabilístico / pendente / activo);
--          · valores de COMISSÃO (por pagar / ganho / pago / reservado /
--            disponível para levantamento).
--       A confirmação do pagamento não cria vendas novas nem soma outra vez:
--       move o mesmo valor de «pendente» para «activo».
--    4. `vendas_gestao()` é a lista que o gerente precisa: todas as vendas do
--       seu âmbito, com filtro por estado e por colaborador, o valor, quem
--       confirmou e quantas alterações tem.
--
--  O QUE NÃO MUDA
--    · O preço, o stock, a comissão e as regras de levantamento. A comissão
--      continua a ser calculada pelo `fill_commission()` e a ser paga por
--      `pagar_comissoes()`; o que muda é **quando** conta como recebida.
--    · O colaborador continua a ver as suas vendas e não pode alterar o estado
--      depois de registar — a política `sales_update_manager` já o impedia, e
--      passa a haver um gatilho que o diz com todas as letras.
--
--  Idempotente. Pode correr mais do que uma vez.
-- =============================================================================


-- -----------------------------------------------------------------------------
-- 1. A CONFIRMAÇÃO DO PAGAMENTO NA PRÓPRIA VENDA
-- -----------------------------------------------------------------------------
ALTER TABLE public.sales
  ADD COLUMN IF NOT EXISTS payment_confirmed_at timestamptz,
  ADD COLUMN IF NOT EXISTS payment_confirmed_by uuid
    REFERENCES public.profiles(id) ON DELETE SET NULL;

COMMENT ON COLUMN public.sales.payment_confirmed_at IS
  'Quando a gestão confirmou que o dinheiro da venda entrou. NULL = por confirmar.';
COMMENT ON COLUMN public.sales.payment_confirmed_by IS
  'Quem confirmou o pagamento (gestão). NULL nas vendas confirmadas antes da 0034.';

-- Uma venda marcada como paga antes desta migração não tem data de confirmação.
-- Usa-se a última alteração como aproximação — é melhor do que inventar `now()`,
-- que faria parecer que todas foram confirmadas hoje.
UPDATE public.sales
SET payment_confirmed_at = COALESCE(updated_at, created_at)
WHERE payment_status = 'paid' AND payment_confirmed_at IS NULL;

-- Índice do que o gerente filtra: «as pendentes desta pessoa».
CREATE INDEX IF NOT EXISTS idx_sales_seller_estado
  ON public.sales (seller_id, payment_status, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_sales_pendentes
  ON public.sales (provincia_id, payment_status, created_at DESC)
  WHERE payment_status <> 'paid';


-- -----------------------------------------------------------------------------
-- 2. O LIVRO DE ALTERAÇÕES DA VENDA
-- -----------------------------------------------------------------------------
-- Não se apaga: `ON DELETE CASCADE` só dispara se a venda desaparecer, e uma
-- venda com histórico não se apaga (a gestão anula, não elimina).
CREATE TABLE IF NOT EXISTS public.sale_events (
  id       uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  sale_id  uuid NOT NULL REFERENCES public.sales(id) ON DELETE CASCADE,
  tipo     text NOT NULL,
  de       text,
  para     text,
  detalhe  text,
  por      uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  em       timestamptz NOT NULL DEFAULT now(),
  -- `em` não ordena sozinho: dois acontecimentos do mesmo instante (o registo e
  -- o cálculo do total, ambos dentro da mesma transacção) ficariam à sorte.
  -- `ordem` é a ordem real em que foram escritos.
  ordem    bigserial,
  CONSTRAINT sale_event_tipo_valido CHECK (tipo IN (
    'registo', 'pagamento_confirmado', 'pagamento_reaberto',
    'correcao', 'anulacao', 'reabertura'
  ))
);

-- Uma base onde a tabela já exista (corrida anterior desta migração) ganha a
-- coluna na mesma.
ALTER TABLE public.sale_events ADD COLUMN IF NOT EXISTS ordem bigserial;

CREATE INDEX IF NOT EXISTS idx_sale_events_sale
  ON public.sale_events (sale_id, ordem);

COMMENT ON TABLE public.sale_events IS
  'Histórico financeiro de cada venda: quem mudou o quê, quando e porquê.';

ALTER TABLE public.sale_events ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS sale_events_read ON public.sale_events;
CREATE POLICY sale_events_read ON public.sale_events
  FOR SELECT TO authenticated
  USING (
    public.is_manager()
    OR EXISTS (
      SELECT 1 FROM public.sales s
      WHERE s.id = sale_events.sale_id AND s.seller_id = auth.uid()
    )
  );

-- Sem política de INSERT/UPDATE/DELETE: só o gatilho (SECURITY DEFINER)
-- escreve. Um histórico que o próprio pode editar não é um histórico.

-- O gatilho que escreve o livro. A RPC pode deixar uma nota em
-- `inuka.evento_detalhe`, que é lida aqui e limpa logo a seguir.
CREATE OR REPLACE FUNCTION public.sale_regista_evento()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_det text := NULLIF(current_setting('inuka.evento_detalhe', true), '');
BEGIN
  IF TG_OP = 'INSERT' THEN
    INSERT INTO public.sale_events (sale_id, tipo, de, para, detalhe, por, em)
    VALUES (NEW.id, 'registo', NULL, NEW.payment_status::text, v_det,
            COALESCE(auth.uid(), NEW.seller_id), NEW.created_at);
    RETURN NEW;
  END IF;

  -- Confirmação / reabertura do pagamento.
  IF NEW.payment_status IS DISTINCT FROM OLD.payment_status THEN
    INSERT INTO public.sale_events (sale_id, tipo, de, para, detalhe, por, em)
    VALUES (
      NEW.id,
      CASE WHEN NEW.payment_status = 'paid' THEN 'pagamento_confirmado'
           ELSE 'pagamento_reaberto' END,
      OLD.payment_status::text,
      NEW.payment_status::text,
      v_det,
      auth.uid(),
      now()
    );
  END IF;

  -- Anulação.
  IF NEW.status = 'cancelled' AND OLD.status IS DISTINCT FROM 'cancelled' THEN
    INSERT INTO public.sale_events (sale_id, tipo, de, para, detalhe, por, em)
    VALUES (NEW.id, 'anulacao', OLD.status::text, 'cancelled', v_det, auth.uid(), now());
  END IF;

  -- Correcção do valor (sem mudança de estado).
  -- `OLD.total_amount <> 0` porque uma venda nasce a zero e é o totalizador dos
  -- itens que lhe põe o valor: isso não é uma correcção, é o parto da venda.
  -- Sem esta condição, todas as vendas traziam uma «correcção» 0 → valor que
  -- ninguém fez.
  IF NEW.total_amount IS DISTINCT FROM OLD.total_amount
     AND OLD.total_amount <> 0
     AND NEW.payment_status IS NOT DISTINCT FROM OLD.payment_status
     AND NEW.status IS NOT DISTINCT FROM OLD.status THEN
    INSERT INTO public.sale_events (sale_id, tipo, de, para, detalhe, por, em)
    VALUES (NEW.id, 'correcao', OLD.total_amount::text, NEW.total_amount::text,
            v_det, auth.uid(), now());
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_sale_evento ON public.sales;
CREATE TRIGGER trg_sale_evento
AFTER INSERT OR UPDATE ON public.sales
FOR EACH ROW EXECUTE FUNCTION public.sale_regista_evento();

-- Uma venda antiga não tem histórico nenhum. Em vez de a mostrar «sem
-- registos», escreve-se a entrada de origem — a partir daqui todas têm pelo
-- menos uma linha, e o ecrã não precisa de um caso especial.
INSERT INTO public.sale_events (sale_id, tipo, de, para, detalhe, por, em)
SELECT s.id, 'registo', NULL, s.payment_status::text,
       'Venda anterior ao histórico (0034)', s.seller_id, s.created_at
FROM public.sales s
WHERE NOT EXISTS (SELECT 1 FROM public.sale_events e WHERE e.sale_id = s.id);

INSERT INTO public.sale_events (sale_id, tipo, de, para, detalhe, por, em)
SELECT s.id, 'pagamento_confirmado', 'pending', 'paid',
       'Confirmada antes de haver registo de autor', NULL,
       COALESCE(s.payment_confirmed_at, s.updated_at, s.created_at)
FROM public.sales s
WHERE s.payment_status = 'paid'
  AND NOT EXISTS (
    SELECT 1 FROM public.sale_events e
    WHERE e.sale_id = s.id AND e.tipo = 'pagamento_confirmado'
  );


-- -----------------------------------------------------------------------------
-- 3. QUEM PODE CONFIRMAR — E O QUE NÃO PODE ACONTECER
-- -----------------------------------------------------------------------------
-- Regras, todas na base (o browser não decide nada):
--   · só a gestão, e só dentro do seu âmbito provincial;
--   · a linha é trancada (`FOR UPDATE`) — dois cliques ao mesmo tempo não
--     confirmam duas vezes;
--   · venda já paga → erro explícito, não um «ok» silencioso que faria crer
--     que se somou outra vez;
--   · venda anulada → erro.
CREATE OR REPLACE FUNCTION public.confirmar_pagamento_venda(p_venda uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_s   public.sales;
  v_por text;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Só a gestão confirma pagamentos.' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_s FROM public.sales WHERE id = p_venda FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Venda inexistente.';
  END IF;

  IF NOT public.can_see_province(v_s.provincia_id) THEN
    RAISE EXCEPTION 'Esta venda é de outra província.' USING ERRCODE = '42501';
  END IF;

  IF v_s.status = 'cancelled' THEN
    RAISE EXCEPTION 'Esta venda está anulada — não há pagamento a confirmar.';
  END IF;

  IF v_s.payment_status = 'paid' THEN
    RAISE EXCEPTION 'Esta venda já está confirmada como paga.';
  END IF;

  UPDATE public.sales
  SET payment_status       = 'paid',
      payment_confirmed_at = now(),
      payment_confirmed_by = auth.uid(),
      updated_at           = now()
  WHERE id = p_venda;

  SELECT p.full_name INTO v_por FROM public.profiles p WHERE p.id = auth.uid();

  RETURN jsonb_build_object(
    'venda_id', p_venda,
    'estado', 'paid',
    'confirmado_em', now(),
    'confirmado_por', COALESCE(v_por, 'Gestão'),
    'valor', v_s.total_amount,
    'saldo', public.saldo_colaborador(v_s.seller_id)
  );
END;
$$;

-- Reabrir é o contrário — e é uma operação de risco: se a comissão já foi paga
-- ao colaborador, o dinheiro saiu duas vezes. A base recusa nesse caso.
CREATE OR REPLACE FUNCTION public.reabrir_pagamento_venda(
  p_venda  uuid,
  p_motivo text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_s public.sales;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Só a gestão reabre pagamentos.' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_s FROM public.sales WHERE id = p_venda FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Venda inexistente.';
  END IF;

  IF NOT public.can_see_province(v_s.provincia_id) THEN
    RAISE EXCEPTION 'Esta venda é de outra província.' USING ERRCODE = '42501';
  END IF;

  IF v_s.payment_status <> 'paid' THEN
    RAISE EXCEPTION 'Esta venda ainda não estava confirmada.';
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.sale_commissions c
    WHERE c.sale_id = p_venda AND c.status = 'paid'
  ) THEN
    RAISE EXCEPTION
      'A comissão desta venda já foi paga ao colaborador. Anule o levantamento antes de reabrir.'
      USING ERRCODE = '42501';
  END IF;

  -- A nota do evento viaja por aqui: o gatilho lê e o valor é limpo a seguir.
  PERFORM set_config('inuka.evento_detalhe', COALESCE(p_motivo, ''), true);

  UPDATE public.sales
  SET payment_status       = 'pending',
      payment_confirmed_at = NULL,
      payment_confirmed_by = NULL,
      updated_at           = now()
  WHERE id = p_venda;

  PERFORM set_config('inuka.evento_detalhe', '', true);

  RETURN jsonb_build_object(
    'venda_id', p_venda,
    'estado', 'pending',
    'saldo', public.saldo_colaborador(v_s.seller_id)
  );
END;
$$;


-- -----------------------------------------------------------------------------
-- 4. OS TRÊS SALDOS DE UM COLABORADOR
-- -----------------------------------------------------------------------------
-- Duas leituras do mesmo dinheiro, de propósito separadas:
--
--   VENDA (o que o colaborador vendeu)
--     contabilistico = todas as vendas não anuladas  (desempenho, meta)
--     pendente       = as que ainda não estão pagas  (por receber)
--     activo         = as confirmadas como pagas     (recebido)
--
--   COMISSÃO (o que o colaborador tem a receber)
--     por_pagar  = comissões de vendas ainda não confirmadas
--     ganho      = comissões de vendas confirmadas
--     pago       = o que já lhe foi entregue
--     reservado  = levantamentos em curso
--     disponivel = ganho − pago − reservado  (é o que se pode levantar)
--
-- O valor de venda **não** é dinheiro do colaborador: o que ele recebe é a
-- comissão. Misturar os dois era o que fazia um colaborador pensar que tinha
-- 30.000 Kz disponíveis por uma venda de 30.000 Kz.
CREATE OR REPLACE FUNCTION public.saldo_colaborador(p_seller uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_id        uuid := COALESCE(p_seller, auth.uid());
  v_p         public.profiles;
  v_contab    numeric(14,2) := 0;
  v_pendente  numeric(14,2) := 0;
  v_activo    numeric(14,2) := 0;
  v_n_contab  int := 0;
  v_n_pend    int := 0;
  v_n_activo  int := 0;
  v_levant    jsonb;
BEGIN
  IF v_id IS NULL THEN
    RAISE EXCEPTION 'Sem sessão' USING ERRCODE = '42501';
  END IF;

  IF NOT public.can_view_collaborator(v_id) THEN
    RAISE EXCEPTION 'Sem permissão para ver este saldo' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_p FROM public.profiles WHERE id = v_id;

  SELECT COALESCE(SUM(s.total_amount), 0), COUNT(*)
  INTO v_contab, v_n_contab
  FROM public.sales s
  WHERE s.seller_id = v_id AND s.status <> 'cancelled';

  SELECT COALESCE(SUM(s.total_amount), 0), COUNT(*)
  INTO v_pendente, v_n_pend
  FROM public.sales s
  WHERE s.seller_id = v_id AND s.status <> 'cancelled' AND s.payment_status <> 'paid';

  SELECT COALESCE(SUM(s.total_amount), 0), COUNT(*)
  INTO v_activo, v_n_activo
  FROM public.sales s
  WHERE s.seller_id = v_id AND s.status <> 'cancelled' AND s.payment_status = 'paid';

  -- A parte do dinheiro que se levanta é a mesma de sempre: `levantamento_resumo`.
  v_levant := public.levantamento_resumo(v_id);

  RETURN jsonb_build_object(
    'seller_id', v_id,
    'nome', v_p.full_name,
    'vendas', jsonb_build_object(
      'contabilistico', v_contab,
      'pendente', v_pendente,
      'activo', v_activo,
      'count', v_n_contab,
      'count_pendente', v_n_pend,
      'count_activo', v_n_activo
    ),
    'comissoes', jsonb_build_object(
      'por_pagar', v_levant -> 'comissoes_pendentes',
      'ganho', v_levant -> 'comissoes_ganhas',
      'pago', v_levant -> 'total_pago',
      'reservado', v_levant -> 'reservado',
      'disponivel', v_levant -> 'disponivel',
      'taxa', v_levant -> 'taxa'
    ),
    'levantamento', jsonb_build_object(
      'habilitado', v_levant -> 'habilitado',
      'vendas_faltam', v_levant -> 'vendas_faltam',
      'vendas_minimas', v_levant -> 'vendas_minimas'
    )
  );
END;
$$;


-- -----------------------------------------------------------------------------
-- 5. A LISTA DE VENDAS DA GESTÃO
-- -----------------------------------------------------------------------------
-- Uma chamada devolve os totais do âmbito e as linhas já filtradas — a página
-- não tem de somar nada no cliente nem pedir duas vezes.
CREATE OR REPLACE FUNCTION public.vendas_gestao(
  p_estado  text DEFAULT NULL,
  p_seller  uuid DEFAULT NULL,
  p_limite  int  DEFAULT 200
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_prov  uuid := CASE WHEN public.is_national() THEN NULL ELSE public.my_province() END;
  v_lim   int  := LEAST(GREATEST(COALESCE(p_limite, 200), 1), 1000);
  v_est   text := CASE WHEN p_estado IN ('pendente', 'pago') THEN p_estado ELSE NULL END;
  v_out   jsonb;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão vê as vendas da rede' USING ERRCODE = '42501';
  END IF;

  WITH base AS (
    SELECT s.id, s.reference, s.total_amount, s.payment_status, s.status,
           s.created_at, s.payment_method,
           s.payment_confirmed_at,
           s.seller_id,
           p.full_name  AS seller_nome,
           p.phone      AS seller_telefone,
           cb.full_name AS confirmado_por,
           COALESCE(s.provincia_id, p.provincia_id) AS prov,
           (SELECT count(*) FROM public.sale_items si WHERE si.sale_id = s.id) AS linhas,
           (SELECT count(*) FROM public.sale_events ev WHERE ev.sale_id = s.id) AS eventos
    FROM public.sales s
    JOIN public.profiles p ON p.id = s.seller_id
    LEFT JOIN public.profiles cb ON cb.id = s.payment_confirmed_by
    WHERE (v_prov IS NULL OR COALESCE(s.provincia_id, p.provincia_id) = v_prov)
      AND (p_seller IS NULL OR s.seller_id = p_seller)
  ),
  filtrado AS (
    SELECT * FROM base
    WHERE v_est IS NULL
       OR (v_est = 'pago' AND payment_status = 'paid')
       OR (v_est = 'pendente' AND payment_status <> 'paid')
  )
  SELECT jsonb_build_object(
    'scope', CASE WHEN v_prov IS NULL THEN 'nacional' ELSE 'provincial' END,
    'totais', jsonb_build_object(
      'vendas',          (SELECT count(*) FROM base),
      'valor',           (SELECT COALESCE(SUM(total_amount), 0) FROM base),
      'pendentes',       (SELECT count(*) FROM base WHERE payment_status <> 'paid'),
      'valor_pendente',  (SELECT COALESCE(SUM(total_amount), 0) FROM base WHERE payment_status <> 'paid'),
      'pagas',           (SELECT count(*) FROM base WHERE payment_status = 'paid'),
      'valor_pago',      (SELECT COALESCE(SUM(total_amount), 0) FROM base WHERE payment_status = 'paid')
    ),
    'linhas', COALESCE((
      SELECT jsonb_agg(t ORDER BY t.created_at DESC)
      FROM (
        SELECT id, reference, total_amount, payment_status::text AS payment_status,
               status::text AS status, created_at, payment_method,
               payment_confirmed_at, seller_id, seller_nome, seller_telefone,
               confirmado_por, linhas, eventos
        FROM filtrado
        ORDER BY created_at DESC
        LIMIT v_lim
      ) t
    ), '[]'::jsonb)
  )
  INTO v_out;

  RETURN v_out;
END;
$$;


-- -----------------------------------------------------------------------------
-- 5b. OS SALDOS DA EQUIPA, UMA LINHA POR COLABORADOR
-- -----------------------------------------------------------------------------
-- A lista que a gestão abre primeiro: quem vendeu quanto, quanto está por
-- confirmar, quanto já entrou e quanto cada um pode levantar. É a mesma conta
-- do `saldo_colaborador()`, feita de uma vez para toda a gente — uma chamada
-- em vez de uma por pessoa.
CREATE OR REPLACE FUNCTION public.saldos_equipa(p_provincia uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  -- Um gestor provincial não escolhe província: vê a dele, e mais nada.
  v_prov uuid := CASE WHEN public.is_national() THEN p_provincia
                      ELSE public.my_province() END;
  v_out  jsonb;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão vê os saldos da equipa' USING ERRCODE = '42501';
  END IF;

  WITH equipa AS (
    -- Quem é «colaborador»: tem o papel, tem ficha de vendedor, ou já vendeu.
    -- O último critério apanha o gestor que também vende — o dinheiro dele não
    -- pode desaparecer da lista só por causa do papel.
    SELECT p.id, p.full_name, p.phone, p.is_active, p.provincia_id,
           pr.nome AS provincia_nome, pr.codigo AS provincia_codigo
    FROM public.profiles p
    LEFT JOIN public.provincias pr ON pr.id = p.provincia_id
    WHERE (p.role = 'seller'
           OR EXISTS (SELECT 1 FROM public.seller_profiles sp WHERE sp.id = p.id)
           OR EXISTS (SELECT 1 FROM public.sales s WHERE s.seller_id = p.id))
      AND (v_prov IS NULL OR p.provincia_id = v_prov)
  ),
  vendas AS (
    SELECT s.seller_id,
           COUNT(*) FILTER (WHERE s.status <> 'cancelled') AS n,
           COALESCE(SUM(s.total_amount)
             FILTER (WHERE s.status <> 'cancelled'), 0) AS contabilistico,
           COALESCE(SUM(s.total_amount)
             FILTER (WHERE s.status <> 'cancelled'
                       AND s.payment_status <> 'paid'), 0) AS pendente,
           COALESCE(SUM(s.total_amount)
             FILTER (WHERE s.status <> 'cancelled'
                       AND s.payment_status = 'paid'), 0) AS activo,
           COUNT(*) FILTER (WHERE s.status <> 'cancelled'
                              AND s.payment_status <> 'paid') AS n_pendente,
           COUNT(*) FILTER (WHERE s.status <> 'cancelled'
                              AND s.payment_status = 'paid') AS n_activo
    FROM public.sales s
    GROUP BY s.seller_id
  ),
  comissoes AS (
    SELECT c.seller_id,
           COALESCE(SUM(c.amount) FILTER (WHERE c.status <> 'cancelled'
             AND s.status = 'completed' AND s.payment_status = 'paid'), 0) AS ganho,
           COALESCE(SUM(c.amount) FILTER (WHERE c.status <> 'cancelled'
             AND NOT (s.status = 'completed'
                      AND s.payment_status = 'paid')), 0) AS por_pagar
    FROM public.sale_commissions c
    JOIN public.sales s ON s.id = c.sale_id
    GROUP BY c.seller_id
  ),
  pagos AS (
    SELECT p.seller_id, COALESCE(SUM(p.amount), 0) AS pago
    FROM public.commission_payouts p
    GROUP BY p.seller_id
  ),
  reservas AS (
    SELECT l.seller_id, COALESCE(SUM(l.valor), 0) AS reservado
    FROM public.levantamentos l
    WHERE l.estado IN ('pendente', 'aprovado', 'em_processamento')
    GROUP BY l.seller_id
  ),
  linhas AS (
    SELECT e.id AS seller_id, e.full_name AS nome, e.phone AS telefone,
           e.provincia_id, e.provincia_nome, e.provincia_codigo,
           e.is_active AS ativo,
           COALESCE(v.n, 0)            AS vendas,
           COALESCE(v.contabilistico, 0) AS contabilistico,
           COALESCE(v.pendente, 0)     AS pendente,
           COALESCE(v.activo, 0)       AS activo,
           COALESCE(v.n_pendente, 0)   AS count_pendente,
           COALESCE(v.n_activo, 0)     AS count_activo,
           COALESCE(c.ganho, 0)        AS comissao_ganha,
           COALESCE(c.por_pagar, 0)    AS comissao_por_pagar,
           COALESCE(pg.pago, 0)        AS comissao_paga,
           COALESCE(rs.reservado, 0)   AS reservado,
           -- A mesma fórmula do `levantamento_resumo`: o que se pode levantar
           -- é a comissão ganha menos o que já saiu menos o que está pedido.
           GREATEST(COALESCE(c.ganho, 0) - COALESCE(pg.pago, 0)
                    - COALESCE(rs.reservado, 0), 0) AS disponivel
    FROM equipa e
    LEFT JOIN vendas    v  ON v.seller_id  = e.id
    LEFT JOIN comissoes c  ON c.seller_id  = e.id
    LEFT JOIN pagos     pg ON pg.seller_id = e.id
    LEFT JOIN reservas  rs ON rs.seller_id = e.id
  )
  SELECT jsonb_build_object(
    'scope', CASE WHEN v_prov IS NULL THEN 'nacional' ELSE 'provincial' END,
    'totais', jsonb_build_object(
      'colaboradores',  (SELECT count(*) FROM linhas),
      'contabilistico', (SELECT COALESCE(SUM(contabilistico), 0) FROM linhas),
      'pendente',       (SELECT COALESCE(SUM(pendente), 0) FROM linhas),
      'activo',         (SELECT COALESCE(SUM(activo), 0) FROM linhas),
      'disponivel',     (SELECT COALESCE(SUM(disponivel), 0) FROM linhas),
      'pago',           (SELECT COALESCE(SUM(comissao_paga), 0) FROM linhas),
      'por_confirmar',  (SELECT COALESCE(SUM(count_pendente), 0) FROM linhas)
    ),
    'linhas', COALESCE((
      SELECT jsonb_agg(t ORDER BY t.contabilistico DESC, t.nome)
      FROM linhas t
    ), '[]'::jsonb)
  )
  INTO v_out;

  RETURN v_out;
END;
$$;


-- -----------------------------------------------------------------------------
-- 6. PERMISSÕES
-- -----------------------------------------------------------------------------
GRANT SELECT ON public.sale_events TO authenticated;

GRANT EXECUTE ON FUNCTION public.confirmar_pagamento_venda(uuid)          TO authenticated;
GRANT EXECUTE ON FUNCTION public.reabrir_pagamento_venda(uuid, text)      TO authenticated;
GRANT EXECUTE ON FUNCTION public.saldo_colaborador(uuid)                  TO authenticated;
GRANT EXECUTE ON FUNCTION public.vendas_gestao(text, uuid, int)           TO authenticated;
GRANT EXECUTE ON FUNCTION public.saldos_equipa(uuid)                      TO authenticated;


-- -----------------------------------------------------------------------------
-- 7. VERIFICAÇÃO
-- -----------------------------------------------------------------------------
--   SELECT count(*) FILTER (WHERE payment_status = 'paid')      AS pagas,
--          count(*) FILTER (WHERE payment_status <> 'paid')     AS pendentes,
--          count(*) FILTER (WHERE payment_confirmed_by IS NULL
--                             AND payment_status = 'paid')     AS pagas_sem_autor
--   FROM public.sales;
--
--   SELECT public.saldo_colaborador('<uuid do colaborador>');


-- ###########################################################################
-- ##  GROSSO POR UNIDADES E CATÁLOGO PELO ÚLTIMO SUBMETIDO
-- ###########################################################################

-- =============================================================================
-- 0035 — O GROSSO COMPRA-SE POR UNIDADES, E O QUE É NOVO VEM PRIMEIRO
-- =============================================================================
--  O QUE ESTAVA MAL
--    1. **A regra do pedido era a regra errada.** O grosso exigia 4 produtos
--       *diferentes* e 5 unidades *por linha*. Quem quisesse comprar 6
--       unidades do mesmo produto — o caso mais comum de quem está a começar
--       — não conseguia: tinha de inventar três linhas de outros produtos
--       para o pedido passar. A regra protegia a facturação, não o revendedor.
--    2. **O catálogo abria por ordem alfabética.** A gestão inscrevia um
--       produto novo e ele aparecia no meio da lista, na letra dele. Não havia
--       maneira de o revendedor ver o que tinha acabado de entrar.
--    3. **O preço de loja era um número escondido.** O revendedor via quanto
--       pagava, e mais nada. Não sabia qual era o preço mínimo oficial a que
--       podia vender ao cliente final — logo, não sabia qual era o seu lucro.
--       A 0033 escondeu-o para o ecrã não parecer uma folha de cálculo; o
--       resultado foi um revendedor a comprar às cegas.
--
--  O QUE PASSA A ACONTECER
--    1. **O MÍNIMO É DE 4 UNIDADES NO PEDIDO, NÃO 4 PRODUTOS.** Um produto ×4
--       é um pedido válido. Dois produtos 2+2 também. Um de cada, quatro
--       produtos, também. Cada linha pode ter 1 unidade: quem manda é o total.
--       Acima de 4 não há tecto — 4, 5, 6, 7, 10, 40.
--    2. **O QUE FOI SUBMETIDO POR ÚLTIMO FICA EM CIMA.** A ordem do catálogo
--       passa a ser a data da última alteração — do produto ou da linha de
--       grosso, a mais recente das duas. A gestão inscreve um produto e ele
--       aparece no primeiro lugar, sem ninguém ter de o procurar.
--    3. **O PREÇO DE LOJA PASSA A SER O PREÇO MÍNIMO OFICIAL.** O mesmo número
--       que já vinha na função, agora com o nome que tem: é o preço mínimo a
--       que a INUKA recomenda a venda ao cliente final. O revendedor pode
--       vender acima — nunca é obrigado a vender ao mínimo.
--
--  NOTA DELIBERADA — ISTO CONTRARIA A 0033
--    A 0033 decidiu esconder o preço de loja, o lucro e a margem do ecrã do
--    revendedor. Essa decisão está revertida: a partir daqui o revendedor vê
--    o preço mínimo oficial e o lucro que faz a esse preço. Não é um desconto
--    nem uma margem calculada pela INUKA — é a diferença entre dois preços que
--    já existiam na base. Ver `docs/CATALOGO_GROSSO_2026.md`.
--
--  Nada é apagado. Os preços de revenda ficam como estão, os produtos ficam
--  como estão, o histórico de pedidos fica como está. Idempotente: pode correr
--  mais do que uma vez.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. QUANDO É QUE ESTA LINHA ENTROU NO GROSSO
-- -----------------------------------------------------------------------------
-- `updated_at` já existia e diz «quando é que isto mudou pela última vez».
-- Falta a outra metade: «quando é que isto apareceu». Sem ela não se
-- distingue um produto que entrou ontem de um que só levou uma correcção de
-- preço. A coluna entra com o valor de `updated_at` nas linhas antigas — é a
-- melhor aproximação que existe para o passado, e não inventa datas.
--
-- O `ALTER` está dentro do `IF` porque `ADD COLUMN` com `DEFAULT now()`
-- carimba todas as linhas com a hora de execução: numa segunda execução, os
-- 81 produtos antigos passavam a parecer novos.
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM information_schema.columns
    WHERE table_schema = 'public'
      AND table_name   = 'precos_revenda'
      AND column_name  = 'created_at'
  ) THEN
    ALTER TABLE public.precos_revenda ADD COLUMN created_at timestamptz;
    UPDATE public.precos_revenda SET created_at = updated_at;
    ALTER TABLE public.precos_revenda ALTER COLUMN created_at SET DEFAULT now();
    ALTER TABLE public.precos_revenda ALTER COLUMN created_at SET NOT NULL;
  END IF;
END $$;

-- A ordem do catálogo é uma leitura por data decrescente: o índice evita
-- ordenar 99 linhas em cada abertura do ecrã.
CREATE INDEX IF NOT EXISTS precos_revenda_updated_idx
  ON public.precos_revenda (updated_at DESC);

-- -----------------------------------------------------------------------------
-- 2. A REGRA NOVA, NUMA CHAVE SÓ
-- -----------------------------------------------------------------------------
-- `revenda_minimo` (5) e `revenda_minimo_produtos` (4) ficam na tabela como
-- estão: são as chaves antigas, e apagá-las só estragaria instalações que
-- ainda as lêem. A regra que conta a partir de agora é esta.
--
-- `ON CONFLICT DO NOTHING`: se a gestão já tiver escrito um valor próprio,
-- uma segunda execução não lhe passa por cima.
INSERT INTO public.platform_settings (key, value)
VALUES ('revenda_minimo_unidades', '{"value": 4}'::jsonb)
ON CONFLICT (key) DO NOTHING;

-- O mínimo do pedido é 4 unidades. O valor por revendedor continua a existir
-- (`revendedores.minimo_unidades`) para um acordo mais exigente — mas o `5`
-- que lá estava não foi escolhido por ninguém: era o `DEFAULT` da tabela,
-- herdado da regra antiga «5 por linha». Passa a 4, que é a regra da casa.
ALTER TABLE public.revendedores ALTER COLUMN minimo_unidades SET DEFAULT 4;
UPDATE public.revendedores SET minimo_unidades = 4 WHERE minimo_unidades = 5;

-- -----------------------------------------------------------------------------
-- 3. O CATÁLOGO: O ÚLTIMO SUBMETIDO EM PRIMEIRO
-- -----------------------------------------------------------------------------
-- `CREATE OR REPLACE` chega: a lista de colunas de saída não muda, por isso o
-- `GRANT` da 0033 continua válido e não há `DROP` a meio.
--
-- A coluna `minimo` muda de significado, e é a única mudança de contrato:
--   · antes — unidades mínimas **de cada linha** (5);
--   · agora — unidades mínimas **do pedido inteiro** (4).
-- A linha pode ter 1. Quem manda é a soma.
--
-- A ordem: a data mais recente entre a linha de grosso e o produto. Assim,
-- tanto «inscrevi este produto no grosso» como «corrigi a fotografia deste
-- produto» o trazem para cima. Empate resolve-se por categoria e nome, para a
-- lista não andar a saltar entre dois ecrãs abertos ao mesmo tempo.
CREATE OR REPLACE FUNCTION public.revendedor_catalogo(p_provincia uuid DEFAULT NULL)
RETURNS TABLE (
  product_id     uuid,
  nome           text,
  sku            text,
  categoria      text,
  imagem         text,
  preco_loja     numeric,
  preco_grosso   numeric,
  reducao        numeric,
  lucro_unidade  numeric,
  margem_pct     numeric,
  desconto_pct   numeric,
  minimo         int,
  stock          int
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_rev     uuid := public.meu_revendedor();
  v_prov    uuid := p_provincia;
  v_minimo  int;
BEGIN
  IF NOT (public.is_reseller() OR public.is_manager()) THEN
    RAISE EXCEPTION 'Catálogo de grosso reservado a revendedores.'
      USING ERRCODE = '42501';
  END IF;

  IF v_prov IS NULL THEN
    SELECT COALESCE(r.provincia_id, public.my_province()) INTO v_prov
    FROM public.revendedores r WHERE r.id = v_rev;
    v_prov := COALESCE(v_prov, p_provincia);
  END IF;

  -- Mínimo do pedido: o acordo do revendedor, se existir; senão a regra da
  -- casa (4). `revenda_minimo` fica como última rede para bases antigas que
  -- nunca correram esta migração.
  SELECT COALESCE(
           (SELECT r.minimo_unidades FROM public.revendedores r WHERE r.id = v_rev),
           public.config_revenda('revenda_minimo_unidades',
             public.config_revenda('revenda_minimo', 4))
         )::int
  INTO v_minimo;

  RETURN QUERY
  SELECT p.id,
         p.name,
         p.sku,
         c.name,
         (SELECT pi.url FROM public.product_images pi
          WHERE pi.product_id = p.id AND pi.url IS NOT NULL
          ORDER BY pi.is_primary DESC, pi.sort_order LIMIT 1),
         -- PREÇO MÍNIMO OFICIAL DE VENDA AO CLIENTE FINAL.
         -- É este o número que o revendedor pode cobrar, no mínimo, ao
         -- cliente. Pode cobrar mais; nunca é obrigado a cobrar menos.
         b.loja,
         pr.preco,
         b.loja - pr.preco,
         b.loja - pr.preco,
         round(100 * (b.loja - pr.preco) / NULLIF(pr.preco, 0), 1),
         round(100 * (b.loja - pr.preco) / NULLIF(b.loja, 0), 1),
         v_minimo,
         (SELECT CASE WHEN count(*) = 0 THEN NULL
                      ELSE GREATEST(0, sum(i.quantity - i.reserved_quantity))::int
                 END
          FROM public.inventory i
          WHERE i.product_id = p.id
            AND (v_prov IS NULL OR i.provincia_id = v_prov))
  FROM public.products p
  JOIN public.precos_revenda pr ON pr.product_id = p.id
  LEFT JOIN public.categories c ON c.id = p.category_id
  CROSS JOIN LATERAL (
    SELECT COALESCE(p.promotional_price, p.official_price)::numeric AS loja
  ) b
  WHERE p.is_active
    AND pr.preco IS NOT NULL
    AND pr.preco > 0
  -- O ÚLTIMO SUBMETIDO EM PRIMEIRO.
  ORDER BY GREATEST(pr.updated_at, COALESCE(p.updated_at, pr.updated_at)) DESC,
           c.name NULLS LAST,
           p.name;
END;
$$;

GRANT EXECUTE ON FUNCTION public.revendedor_catalogo(uuid) TO authenticated;

-- -----------------------------------------------------------------------------
-- 4. O PEDIDO: 4 UNIDADES NO TOTAL, 1 POR LINHA
-- -----------------------------------------------------------------------------
-- A conta faz-se **antes** de escrever o pedido: o erro sai com o número que
-- falta, e não a meio de uma transacção que já inseriu metade das linhas.
--
-- O que continua a ser recusado, e porquê:
--   · linha com 0 unidades — não é uma compra;
--   · o mesmo produto em duas linhas — duas linhas do mesmo produto escondem
--     a quantidade real de quem lê o pedido do outro lado;
--   · produto fora do catálogo ou sem preço escrito — a 0033 já o fazia e
--     mantém-se: não se inventa um preço para tapar um buraco.
CREATE OR REPLACE FUNCTION public.registar_pedido_revendedor(
  p_itens    jsonb,
  p_mensagem text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_rev        public.revendedores;
  v_item       jsonb;
  v_prod       uuid;
  v_qtd        int;
  v_preco      numeric;
  v_nome       text;
  v_sku        text;
  v_pedido     uuid;
  v_numero     text;
  v_min_unid   int;
  v_distintos  int;
  v_linhas     int;
  v_pedidas    int;
  v_total_u    int := 0;
  v_total_v    numeric := 0;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Sessão necessária' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_rev
  FROM public.revendedores r
  WHERE r.user_id = auth.uid() AND r.status = 'activo';

  IF v_rev.id IS NULL THEN
    RAISE EXCEPTION 'Só revendedores activos podem fazer pedidos.'
      USING ERRCODE = '42501';
  END IF;

  IF p_itens IS NULL OR jsonb_typeof(p_itens) <> 'array'
     OR jsonb_array_length(p_itens) = 0 THEN
    RAISE EXCEPTION 'O pedido está vazio.';
  END IF;

  -- --- quantas linhas, quantos produtos distintos, quantas unidades ---
  SELECT count(DISTINCT (i ->> 'product_id'))::int,
         count(*)::int,
         COALESCE(sum(COALESCE(NULLIF(i ->> 'quantidade', '')::int, 0)), 0)::int
  INTO v_distintos, v_linhas, v_pedidas
  FROM jsonb_array_elements(p_itens) i;

  IF v_linhas <> v_distintos THEN
    RAISE EXCEPTION 'Há produtos repetidos no pedido. Junte as quantidades numa linha só.';
  END IF;

  -- --- o mínimo é de UNIDADES, não de produtos diferentes ---
  v_min_unid := COALESCE(NULLIF(v_rev.minimo_unidades, 0),
                         public.config_revenda('revenda_minimo_unidades', 4)::int);

  IF v_pedidas < v_min_unid THEN
    RAISE EXCEPTION 'O pedido de grosso exige pelo menos % unidades no total (tem %).',
      v_min_unid, v_pedidas;
  END IF;

  v_numero := 'RV-' || to_char(now(), 'YYYY') || '-' ||
              lpad(nextval('public.revendedor_pedido_numero')::text, 4, '0');

  INSERT INTO public.revendedor_pedidos
    (numero, revendedor_id, provincia_id, loja_id, mensagem)
  VALUES
    (v_numero, v_rev.id, v_rev.provincia_id,
     COALESCE(v_rev.loja_id, public.loja_da_provincia(v_rev.provincia_id)),
     NULLIF(btrim(COALESCE(p_mensagem, '')), ''))
  RETURNING id INTO v_pedido;

  FOR v_item IN SELECT * FROM jsonb_array_elements(p_itens)
  LOOP
    v_prod := NULLIF(v_item ->> 'product_id', '')::uuid;
    v_qtd  := COALESCE(NULLIF(v_item ->> 'quantidade', '')::int, 0);

    IF v_prod IS NULL THEN
      RAISE EXCEPTION 'Há uma linha sem produto.';
    END IF;

    -- Uma linha pode ter 1 unidade: quem soma é o pedido.
    IF v_qtd < 1 THEN
      RAISE EXCEPTION 'Há uma linha sem quantidade. Indique pelo menos 1 unidade.';
    END IF;

    SELECT p.name, p.sku INTO v_nome, v_sku
    FROM public.products p
    WHERE p.id = v_prod AND p.is_active;

    IF v_nome IS NULL THEN
      RAISE EXCEPTION 'Há um produto indisponível no pedido.';
    END IF;

    IF NOT EXISTS (
      SELECT 1 FROM public.precos_revenda pr WHERE pr.product_id = v_prod
    ) THEN
      RAISE EXCEPTION 'O produto «%» não está no catálogo de grosso.', v_nome;
    END IF;

    v_preco := public.preco_revenda_escrito(v_prod);

    IF v_preco IS NULL OR v_preco <= 0 THEN
      RAISE EXCEPTION 'O produto «%» ainda não tem preço de revenda definido.', v_nome;
    END IF;

    INSERT INTO public.revendedor_pedido_itens
      (pedido_id, product_id, nome_produto, sku, quantidade, preco_unitario, subtotal)
    VALUES
      (v_pedido, v_prod, v_nome, v_sku, v_qtd, v_preco, round(v_preco * v_qtd, 2));

    v_total_u := v_total_u + v_qtd;
    v_total_v := v_total_v + round(v_preco * v_qtd, 2);
  END LOOP;

  UPDATE public.revendedor_pedidos
  SET total_unidades = v_total_u,
      valor_estimado = v_total_v,
      updated_at = now()
  WHERE id = v_pedido;

  RETURN jsonb_build_object(
    'id', v_pedido,
    'numero', v_numero,
    'total_unidades', v_total_u,
    'valor_estimado', v_total_v,
    'minimo_unidades', v_min_unid
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.registar_pedido_revendedor(jsonb, text) TO authenticated;

-- -----------------------------------------------------------------------------
-- 5. AS REGRAS QUE O ECRÃ LÊ
-- -----------------------------------------------------------------------------
-- `minimo_unidades` passa a ser o mínimo **do pedido**. `minimo_produtos`
-- continua a sair, com 1, para um ecrã antigo que ainda lhe peça não partir —
-- mas já não é uma regra: nenhum caminho o usa para decidir nada.
CREATE OR REPLACE FUNCTION public.minha_revenda()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_rev      public.revendedores;
  v_prov     text;
  v_gestor   uuid;
  v_gestor_n text;
  v_nac      uuid;
  v_nac_n    text;
  v_min      int;
BEGIN
  SELECT * INTO v_rev FROM public.revendedores r WHERE r.user_id = auth.uid();
  IF v_rev.id IS NULL THEN
    RETURN jsonb_build_object('revendedor', NULL);
  END IF;

  v_min := COALESCE(NULLIF(v_rev.minimo_unidades, 0),
                    public.config_revenda('revenda_minimo_unidades', 4)::int);

  SELECT pr.nome INTO v_prov
  FROM public.provincias pr WHERE pr.id = v_rev.provincia_id;

  -- Gerente da província (o que acompanha este revendedor, se existir). A
  -- administração nacional fica de fora desta escolha mesmo quando está
  -- sediada na província: quem responde ao revendedor é o gerente local.
  SELECT p.id, p.full_name INTO v_gestor, v_gestor_n
  FROM public.profiles p
  WHERE p.role = 'manager'::public.user_role
    AND p.is_active
    AND (
      p.id = v_rev.manager_id
      OR (v_rev.manager_id IS NULL
          AND p.provincia_id = v_rev.provincia_id
          AND NOT p.is_national_admin)
    )
  ORDER BY (p.id = v_rev.manager_id) DESC, p.created_at
  LIMIT 1;

  IF v_gestor IS NULL THEN
    SELECT p.id, p.full_name INTO v_gestor, v_gestor_n
    FROM public.profiles p
    WHERE p.role = 'manager'::public.user_role
      AND p.is_active
      AND p.provincia_id = v_rev.provincia_id
    ORDER BY p.created_at
    LIMIT 1;
  END IF;

  SELECT p.id, p.full_name INTO v_nac, v_nac_n
  FROM public.profiles p
  WHERE p.role = 'manager'::public.user_role
    AND p.is_active
    AND (p.is_national_admin OR p.provincia_id IS NULL)
    AND p.id <> COALESCE(v_gestor, '00000000-0000-0000-0000-000000000000'::uuid)
  ORDER BY p.created_at
  LIMIT 1;

  RETURN jsonb_build_object(
    'revendedor', jsonb_build_object(
      'id', v_rev.id,
      'tipo', v_rev.tipo,
      'nome', v_rev.nome,
      'nif', v_rev.nif,
      'telefone', v_rev.telefone,
      'email', v_rev.email,
      'provincia_id', v_rev.provincia_id,
      'provincia', v_prov,
      'loja_id', v_rev.loja_id,
      'desconto', v_rev.desconto,
      'minimo_unidades', v_min,
      'status', v_rev.status,
      'nota', v_rev.nota
    ),
    'regras', jsonb_build_object(
      'minimo_unidades', v_min,
      'minimo_produtos', 1,
      'reducoes', to_jsonb(public.reducoes_grosso()),
      'margem_alvo', public.config_revenda('revenda_margem_alvo', 0.20),
      'margem_max', public.config_revenda('revenda_margem_max', 0.30)
    ),
    'stats', jsonb_build_object(
      'pedidos', (SELECT count(*) FROM public.revendedor_pedidos p
                  WHERE p.revendedor_id = v_rev.id),
      'em_curso', (SELECT count(*) FROM public.revendedor_pedidos p
                   WHERE p.revendedor_id = v_rev.id
                     AND p.status IN ('novo','em_analise','cotado','aprovado')),
      'entregues', (SELECT count(*) FROM public.revendedor_pedidos p
                    WHERE p.revendedor_id = v_rev.id AND p.status = 'entregue'),
      'valor_total', (SELECT COALESCE(sum(p.valor_estimado), 0)
                      FROM public.revendedor_pedidos p
                      WHERE p.revendedor_id = v_rev.id AND p.status <> 'cancelado'),
      'valor_em_curso', (SELECT COALESCE(sum(p.valor_estimado), 0)
                         FROM public.revendedor_pedidos p
                         WHERE p.revendedor_id = v_rev.id
                           AND p.status IN ('novo','em_analise','cotado','aprovado'))
    ),
    'gestores', jsonb_build_object(
      'provincia', CASE WHEN v_gestor IS NULL THEN NULL
                        ELSE jsonb_build_object('id', v_gestor, 'nome', v_gestor_n) END,
      'nacional',  CASE WHEN v_nac IS NULL THEN NULL
                        ELSE jsonb_build_object('id', v_nac, 'nome', v_nac_n) END
    )
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.minha_revenda() TO authenticated;

-- -----------------------------------------------------------------------------
-- 6. O ECRÃ DA GESTÃO PASSA A MOSTRAR A REGRA CERTA
-- -----------------------------------------------------------------------------
-- `PrecosGrosso` editava «produtos diferentes por pedido». Deixa de fazer
-- sentido: o campo passa a ser «unidades por pedido». A chave antiga continua
-- a sair com 1 para nada partir, mas é a nova que o formulário grava.
CREATE OR REPLACE FUNCTION public.catalogo_revenda_gestao()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_out jsonb;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Só a gestão vê o catálogo de grosso' USING ERRCODE = '42501';
  END IF;

  SELECT jsonb_build_object(
    'minimo_unidades', public.config_revenda('revenda_minimo_unidades', 4)::int,
    'minimo_produtos', 1,
    'desconto',        public.config_revenda('revenda_desconto', 0.35),
    'reducoes',        to_jsonb(public.reducoes_grosso()),
    'margem_alvo',     public.config_revenda('revenda_margem_alvo', 0.20),
    'margem_max',      public.config_revenda('revenda_margem_max', 0.30),
    'totais', jsonb_build_object(
      'produtos',    count(*),
      'no_catalogo', count(*) FILTER (WHERE pr.product_id IS NOT NULL),
      'com_preco',   count(*) FILTER (WHERE pr.preco IS NOT NULL),
      'pendentes',   count(*) FILTER (WHERE pr.product_id IS NOT NULL AND pr.preco IS NULL)
    ),
    'produtos', coalesce(
      jsonb_agg(
        jsonb_build_object(
          'product_id',   p.id,
          'nome',         p.name,
          'sku',          p.sku,
          'categoria',    c.name,
          'imagem',       (SELECT pi.url FROM public.product_images pi
                           WHERE pi.product_id = p.id AND pi.url IS NOT NULL
                           ORDER BY pi.is_primary DESC, pi.sort_order LIMIT 1),
          'preco_loja',   b.loja,
          'no_catalogo',  pr.product_id IS NOT NULL,
          'preco_proprio', pr.preco,
          'reducao',      CASE WHEN pr.preco IS NULL THEN 0 ELSE b.loja - pr.preco END,
          'preco_grosso', pr.preco,
          'margem_pct',   CASE WHEN pr.preco IS NULL OR pr.preco = 0 THEN 0
                               ELSE round(100 * (b.loja - pr.preco) / pr.preco, 1) END,
          'nota',         pr.nota,
          'actualizado_em', GREATEST(pr.updated_at, COALESCE(p.updated_at, pr.updated_at)),
          'stock',        (SELECT CASE WHEN count(*) = 0 THEN NULL
                                       ELSE GREATEST(0, sum(i.quantity - i.reserved_quantity))::int
                                  END
                           FROM public.inventory i
                           WHERE i.product_id = p.id)
        )
        ORDER BY (pr.product_id IS NULL), (pr.preco IS NULL),
                 GREATEST(pr.updated_at, COALESCE(p.updated_at, pr.updated_at)) DESC,
                 c.name NULLS LAST, p.name
      ),
      '[]'::jsonb
    )
  )
  INTO v_out
  FROM public.products p
  LEFT JOIN public.categories c ON c.id = p.category_id
  LEFT JOIN public.precos_revenda pr ON pr.product_id = p.id
  CROSS JOIN LATERAL (
    SELECT COALESCE(p.promotional_price, p.official_price)::numeric AS loja
  ) b
  WHERE p.is_active;

  RETURN v_out;
END;
$$;

GRANT EXECUTE ON FUNCTION public.catalogo_revenda_gestao() TO authenticated;

-- -----------------------------------------------------------------------------
-- 7. VERIFICAÇÃO
-- -----------------------------------------------------------------------------
-- Este bloco corre como `postgres`, sem sessão: não pode chamar
-- `revendedor_catalogo()` (que exige papel de revendedor ou gestor). Verifica
-- o que é verificável sem sessão — a regra gravada e a coluna nova.
--
-- Para ver o catálogo pela ordem nova, com sessão de revendedor:
--
--   SELECT nome, preco_grosso FROM public.revendedor_catalogo() LIMIT 10;
--
-- O primeiro da lista tem de ser o último produto que a gestão inscreveu ou
-- alterou no grosso.
DO $$
DECLARE
  v_min   int;
  v_col   int;
  v_gross int;
BEGIN
  v_min := public.config_revenda('revenda_minimo_unidades', 4)::int;

  IF v_min < 1 THEN
    RAISE EXCEPTION '0035: revenda_minimo_unidades ficou a % (tem de ser ≥ 1).', v_min;
  END IF;

  SELECT count(*) INTO v_col
  FROM information_schema.columns
  WHERE table_schema = 'public'
    AND table_name   = 'precos_revenda'
    AND column_name  = 'created_at';

  IF v_col <> 1 THEN
    RAISE EXCEPTION '0035: a coluna precos_revenda.created_at não foi criada.';
  END IF;

  SELECT count(*) INTO v_gross
  FROM public.precos_revenda pr
  JOIN public.products p ON p.id = pr.product_id
  WHERE p.is_active AND pr.preco IS NOT NULL AND pr.preco > 0;

  RAISE NOTICE '0035: mínimo do pedido = % unidades; % produtos vendáveis a grosso.',
    v_min, v_gross;
END $$;


-- ###########################################################################
-- ##  CONVERSAS DE PEDIDO, CONTADORES E ESTADO DE LEITURA
-- ###########################################################################

-- =============================================================================
--  0036 — CONVERSAS LIGADAS A PEDIDOS E CONTADORES DE NOTIFICAÇÃO
-- =============================================================================
--  O QUE ESTAVA MAL
--    · O revendedor e o cliente escreviam uma mensagem no pedido e a gestão
--      respondia **uma vez** (`revendedor_pedidos.resposta`). Não havia
--      conversa: a segunda pergunta não tinha onde cair.
--    · O chat existia (`conversations`/`messages`), mas nada o ligava a um
--      pedido — cada acesso criava uma conversa nova, ou nenhuma.
--    · Não havia contadores: o cabeçalho não sabia quantas mensagens estavam
--      por ler nem quantos pedidos tinham mudado.
--
--  O QUE PASSA A ACONTECER
--    1. Uma conversa pode pertencer a um pedido:
--         · `conversations.pedido_grosso_id` → pedido de grosso
--         · `conversations.order_id`         → encomenda de loja
--       Índice único parcial: **um pedido, uma conversa**. Nunca duas.
--    2. `abrir_conversa_pedido()` / `abrir_conversa_encomenda()` devolvem
--       sempre a mesma conversa — criam-na na primeira vez, reutilizam-na
--       nas seguintes. O histórico fica onde está.
--    3. Um gatilho cria a conversa no momento em que o pedido de grosso
--       nasce e guarda a mensagem que o revendedor escreveu como primeira
--       mensagem da conversa. A gestão vê-a na caixa de entrada sem ter de
--       abrir o pedido.
--    4. `contadores_nao_lidas()` devolve, de uma vez, o que o cabeçalho
--       precisa: mensagens por ler e pedidos com novidade (ou, para a
--       gestão, pedidos à espera de resposta).
--    5. `lida_ate_conversa()` diz até quando o outro lado leu — é o que
--       permite o ✓ (enviada) e o ✓✓ (lida).
--
--  O QUE NÃO MUDA
--    · Nenhuma mensagem, conversa ou pedido é apagado. As colunas novas
--      nascem vazias e as conversas antigas continuam exactamente iguais.
--    · `revendedor_pedidos.resposta` continua a existir e a ser escrita pelo
--      `responder_pedido_revendedor` — a conversa é um canal a mais, não
--      substitui a resposta formal que fica no pedido.
--
--  Idempotente. Pode correr mais do que uma vez.
-- =============================================================================

-- ------------------------------------------- 1. A CONVERSA SABE O SEU PEDIDO
ALTER TABLE public.conversations
  ADD COLUMN IF NOT EXISTS pedido_grosso_id uuid
    REFERENCES public.revendedor_pedidos(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS order_id uuid
    REFERENCES public.orders(id) ON DELETE SET NULL;

-- Um pedido tem uma só conversa. O índice é parcial porque a esmagadora
-- maioria das conversas não tem pedido nenhum (`NULL` não colide).
CREATE UNIQUE INDEX IF NOT EXISTS conversations_pedido_grosso_unico
  ON public.conversations (pedido_grosso_id)
  WHERE pedido_grosso_id IS NOT NULL;

CREATE UNIQUE INDEX IF NOT EXISTS conversations_order_unico
  ON public.conversations (order_id)
  WHERE order_id IS NOT NULL;

COMMENT ON COLUMN public.conversations.pedido_grosso_id IS
  'Pedido de grosso a que esta conversa pertence (um pedido, uma conversa).';
COMMENT ON COLUMN public.conversations.order_id IS
  'Encomenda de loja a que esta conversa pertence (uma encomenda, uma conversa).';

-- ------------------------------- 2. QUANDO FOI A ÚLTIMA VEZ QUE VI OS PEDIDOS
-- O contador de «pedidos com novidade» precisa de um marco: sem ele, ou se
-- conta tudo desde sempre, ou nada. É por utilizador e não por pedido — uma
-- linha em vez de uma tabela.
ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS pedidos_visto_em timestamptz;

COMMENT ON COLUMN public.profiles.pedidos_visto_em IS
  'Última vez que a pessoa abriu a área de pedidos. Serve o contador de novidades.';

-- ------------------------------------------ 3. QUEM RESPONDE POR ESTA PESSOA
-- Preferência: o gestor atribuído ao revendedor → o gestor da província →
-- a administração nacional → o gestor activo mais antigo. A mesma ordem em
-- todos os sítios, para a conversa não saltar de gestor a cada abertura.
CREATE OR REPLACE FUNCTION public.gestor_do_utilizador(p_user uuid)
RETURNS uuid
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_provincia uuid;
  v_gestor    uuid;
BEGIN
  IF p_user IS NULL THEN
    RETURN NULL;
  END IF;

  SELECT p.provincia_id INTO v_provincia
  FROM public.profiles p WHERE p.id = p_user;

  -- Revendedor com gestor atribuído: é ele, sem discussão.
  SELECT r.manager_id INTO v_gestor
  FROM public.revendedores r
  WHERE r.user_id = p_user
    AND r.status = 'activo'
    AND r.manager_id IS NOT NULL
  LIMIT 1;

  IF v_gestor IS NOT NULL THEN
    RETURN v_gestor;
  END IF;

  SELECT p.id INTO v_gestor
  FROM public.profiles p
  WHERE p.role = 'manager'::public.user_role
    AND p.is_active
  ORDER BY
    (p.provincia_id IS NOT DISTINCT FROM v_provincia) DESC,
    (p.provincia_id IS NULL) DESC,
    p.created_at
  LIMIT 1;

  RETURN v_gestor;
END;
$$;

-- --------------------------------- 4. ABRIR A CONVERSA DE UM PEDIDO DE GROSSO
-- Devolve sempre a mesma conversa para o mesmo pedido. Pode ser chamada pelo
-- revendedor dono do pedido ou por qualquer gestor que o possa ver.
CREATE OR REPLACE FUNCTION public.abrir_conversa_pedido(p_pedido uuid)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_me     uuid := auth.uid();
  v_pedido public.revendedor_pedidos;
  v_rev    public.revendedores;
  v_dono   uuid;
  v_gestor uuid;
  v_conv   uuid;
BEGIN
  IF v_me IS NULL THEN
    RAISE EXCEPTION 'Sessão necessária' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_pedido FROM public.revendedor_pedidos WHERE id = p_pedido;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Pedido não encontrado' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_rev FROM public.revendedores WHERE id = v_pedido.revendedor_id;
  v_dono := v_rev.user_id;

  IF NOT (v_dono = v_me OR public.is_manager()) THEN
    RAISE EXCEPTION 'Sem acesso a este pedido' USING ERRCODE = '42501';
  END IF;

  -- Duas aberturas ao mesmo tempo não podem criar duas conversas. O índice
  -- único também impede, mas com uma excepção feia; a fechadura resolve antes.
  PERFORM pg_advisory_xact_lock(hashtext('conversa-pedido:' || p_pedido::text));

  SELECT c.id INTO v_conv
  FROM public.conversations c
  WHERE c.pedido_grosso_id = p_pedido
  LIMIT 1;

  v_gestor := COALESCE(v_rev.manager_id, public.gestor_do_utilizador(v_dono));

  IF v_conv IS NULL THEN
    INSERT INTO public.conversations (type, title, created_by, pedido_grosso_id)
    VALUES ('direct', 'Pedido ' || v_pedido.numero, v_me, p_pedido)
    RETURNING id INTO v_conv;
  END IF;

  IF v_dono IS NOT NULL THEN
    INSERT INTO public.conversation_members (conversation_id, user_id, role)
    VALUES (v_conv, v_dono, 'member')
    ON CONFLICT (conversation_id, user_id) DO NOTHING;
  END IF;

  IF v_gestor IS NOT NULL THEN
    INSERT INTO public.conversation_members (conversation_id, user_id, role)
    VALUES (v_conv, v_gestor, 'admin')
    ON CONFLICT (conversation_id, user_id) DO NOTHING;
  END IF;

  -- Um gestor de outra província que abra o pedido entra na conversa: sem
  -- isto não podia responder (a política de INSERT em `messages` exige ser
  -- membro) e via-a em modo de observação.
  IF v_me <> COALESCE(v_dono, v_me) AND v_me <> COALESCE(v_gestor, v_me) THEN
    INSERT INTO public.conversation_members (conversation_id, user_id, role)
    VALUES (v_conv, v_me, 'admin')
    ON CONFLICT (conversation_id, user_id) DO NOTHING;
  END IF;

  RETURN v_conv;
END;
$$;

-- ------------------------------ 5. ABRIR A CONVERSA DE UMA ENCOMENDA DE LOJA
CREATE OR REPLACE FUNCTION public.abrir_conversa_encomenda(p_order uuid)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_me     uuid := auth.uid();
  v_order  public.orders;
  v_gestor uuid;
  v_conv   uuid;
BEGIN
  IF v_me IS NULL THEN
    RAISE EXCEPTION 'Sessão necessária' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_order FROM public.orders WHERE id = p_order;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Encomenda não encontrada' USING ERRCODE = '42501';
  END IF;

  IF NOT (v_order.customer_id = v_me OR public.is_manager()) THEN
    RAISE EXCEPTION 'Sem acesso a esta encomenda' USING ERRCODE = '42501';
  END IF;

  PERFORM pg_advisory_xact_lock(hashtext('conversa-encomenda:' || p_order::text));

  SELECT c.id INTO v_conv
  FROM public.conversations c
  WHERE c.order_id = p_order
  LIMIT 1;

  v_gestor := public.gestor_do_utilizador(v_order.customer_id);

  IF v_conv IS NULL THEN
    INSERT INTO public.conversations (type, title, created_by, order_id)
    VALUES ('direct', 'Encomenda ' || v_order.reference, v_me, p_order)
    RETURNING id INTO v_conv;
  END IF;

  INSERT INTO public.conversation_members (conversation_id, user_id, role)
  VALUES (v_conv, v_order.customer_id, 'member')
  ON CONFLICT (conversation_id, user_id) DO NOTHING;

  IF v_gestor IS NOT NULL THEN
    INSERT INTO public.conversation_members (conversation_id, user_id, role)
    VALUES (v_conv, v_gestor, 'admin')
    ON CONFLICT (conversation_id, user_id) DO NOTHING;
  END IF;

  IF public.is_manager()
     AND v_me <> v_order.customer_id
     AND v_me <> COALESCE(v_gestor, v_me) THEN
    INSERT INTO public.conversation_members (conversation_id, user_id, role)
    VALUES (v_conv, v_me, 'admin')
    ON CONFLICT (conversation_id, user_id) DO NOTHING;
  END IF;

  RETURN v_conv;
END;
$$;

-- ---------------------- 6. O PEDIDO DE GROSSO NASCE COM A CONVERSA ABERTA
-- A mensagem que o revendedor escreve ao enviar o pedido passa a ser a
-- primeira mensagem da conversa. Sem isto, a gestão só veria a conversa
-- depois de alguém clicar em «Abrir conversa» — e a mensagem ficava órfã no
-- pedido, sem resposta possível.
--
-- Um erro aqui **nunca** pode impedir o pedido de existir: o pedido é a
-- operação; a conversa é recuperável (a RPC da secção 4 cria-a à primeira
-- abertura). Daí o `EXCEPTION`.
CREATE OR REPLACE FUNCTION public.criar_conversa_do_pedido()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_dono   uuid;
  v_gestor uuid;
  v_conv   uuid;
  v_texto  text;
BEGIN
  BEGIN
    v_texto := btrim(COALESCE(NEW.mensagem, ''));

    SELECT r.user_id INTO v_dono
    FROM public.revendedores r WHERE r.id = NEW.revendedor_id;

    -- Revendedor sem conta de acesso: não há quem fale. A conversa nasce
    -- quando a conta existir.
    IF v_dono IS NULL THEN
      RETURN NEW;
    END IF;

    v_gestor := public.gestor_do_utilizador(v_dono);

    INSERT INTO public.conversations (type, title, created_by, pedido_grosso_id)
    VALUES ('direct', 'Pedido ' || NEW.numero, v_dono, NEW.id)
    ON CONFLICT (pedido_grosso_id) WHERE pedido_grosso_id IS NOT NULL DO NOTHING
    RETURNING id INTO v_conv;

    IF v_conv IS NULL THEN
      RETURN NEW;
    END IF;

    INSERT INTO public.conversation_members (conversation_id, user_id, role)
    VALUES (v_conv, v_dono, 'member')
    ON CONFLICT (conversation_id, user_id) DO NOTHING;

    IF v_gestor IS NOT NULL THEN
      INSERT INTO public.conversation_members (conversation_id, user_id, role)
      VALUES (v_conv, v_gestor, 'admin')
      ON CONFLICT (conversation_id, user_id) DO NOTHING;
    END IF;

    IF v_texto <> '' THEN
      INSERT INTO public.messages (conversation_id, sender_id, content)
      VALUES (v_conv, v_dono, v_texto);
    END IF;
  EXCEPTION WHEN OTHERS THEN
    -- O pedido segue. A conversa é criada na primeira abertura.
    NULL;
  END;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_pedido_cria_conversa ON public.revendedor_pedidos;
CREATE TRIGGER trg_pedido_cria_conversa
AFTER INSERT ON public.revendedor_pedidos
FOR EACH ROW EXECUTE FUNCTION public.criar_conversa_do_pedido();

-- ------------------------- 6b. UMA MENSAGEM NOVA TOCA A CONVERSA
-- `conversations.updated_at` nunca mudava ao inserir uma mensagem, por isso a
-- caixa de entrada não podia ordenar por ela e trazia as primeiras 60 linhas
-- que o Postgres devolvesse. Com centenas de conversas de pedido isso deixava
-- conversas vivas de fora. O gatilho dá sentido à coluna; a ordem fina
-- continua a ser feita pela última mensagem, no cliente.
CREATE OR REPLACE FUNCTION public.tocar_conversa()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
BEGIN
  UPDATE public.conversations
  SET updated_at = now()
  WHERE id = NEW.conversation_id
    AND updated_at < now() - interval '1 second'; -- evita reescrever a mesma linha em rajada

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_mensagem_toca_conversa ON public.messages;
CREATE TRIGGER trg_mensagem_toca_conversa
AFTER INSERT ON public.messages
FOR EACH ROW EXECUTE FUNCTION public.tocar_conversa();

REVOKE ALL ON FUNCTION public.tocar_conversa() FROM PUBLIC, anon, authenticated;

-- -------------------------------------------- 7. O QUE O CABEÇALHO PRECISA
-- Uma chamada, dois números. Contar no browser obrigava a trazer mensagens
-- e pedidos todos para o cliente só para somar.
CREATE OR REPLACE FUNCTION public.contadores_nao_lidas()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_me       uuid := auth.uid();
  v_papel    public.user_role;
  v_visto    timestamptz;
  v_mensagens int := 0;
  v_pedidos   int := 0;
BEGIN
  IF v_me IS NULL THEN
    RETURN jsonb_build_object('mensagens', 0, 'pedidos', 0);
  END IF;

  SELECT p.role, p.pedidos_visto_em INTO v_papel, v_visto
  FROM public.profiles p WHERE p.id = v_me;

  -- Mensagens por ler: nas minhas conversas, de outra pessoa, depois da
  -- última vez que as abri. A mesma regra do `carregarInbox`.
  SELECT count(*) INTO v_mensagens
  FROM public.messages m
  JOIN public.conversation_members cm
    ON cm.conversation_id = m.conversation_id
   AND cm.user_id = v_me
  WHERE m.sender_id <> v_me
    AND (cm.last_read_at IS NULL OR m.created_at > cm.last_read_at);

  IF v_papel = 'manager'::public.user_role THEN
    -- Para a gestão o número é trabalho à espera, não novidade: pedidos de
    -- grosso por tratar e encomendas por confirmar.
    SELECT
      (SELECT count(*)
         FROM public.revendedor_pedidos rp
        WHERE rp.status IN ('novo', 'em_analise')
          AND public.can_see_province(rp.provincia_id))
      +
      (SELECT count(*)
         FROM public.orders o
        WHERE o.status = 'pending'::public.order_status)
    INTO v_pedidos;
  ELSIF v_papel = 'reseller'::public.user_role THEN
    -- O revendedor quer saber o que mexeu nos pedidos dele desde a última
    -- visita. Um pedido ainda «novo» não é novidade: foi ele que o criou.
    SELECT count(*) INTO v_pedidos
    FROM public.revendedor_pedidos rp
    JOIN public.revendedores r ON r.id = rp.revendedor_id
    WHERE r.user_id = v_me
      AND rp.status <> 'novo'
      AND rp.updated_at > COALESCE(v_visto, rp.created_at);
  ELSE
    SELECT count(*) INTO v_pedidos
    FROM public.orders o
    WHERE o.customer_id = v_me
      AND o.status <> 'pending'::public.order_status
      AND o.updated_at > COALESCE(v_visto, o.created_at);
  END IF;

  RETURN jsonb_build_object(
    'mensagens', COALESCE(v_mensagens, 0),
    'pedidos',   COALESCE(v_pedidos, 0)
  );
END;
$$;

-- Abrir a área de pedidos zera o contador. Não se faz por gatilho de leitura
-- de página (o servidor não sabe o que o browser mostrou): o ecrã chama isto
-- quando a lista já está à vista.
CREATE OR REPLACE FUNCTION public.marcar_pedidos_vistos()
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
BEGIN
  IF auth.uid() IS NULL THEN
    RETURN;
  END IF;

  UPDATE public.profiles
  SET pedidos_visto_em = now()
  WHERE id = auth.uid();
END;
$$;

-- ------------------------------------------- 8. ATÉ QUANDO O OUTRO LADO LEU
-- O mínimo entre os restantes membros: num grupo, ✓✓ só quando todos leram.
-- `NULL` = ninguém leu (ou a conversa tem só uma pessoa).
CREATE OR REPLACE FUNCTION public.lida_ate_conversa(p_conversation_id uuid)
RETURNS timestamptz
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT min(cm.last_read_at)
  FROM public.conversation_members cm
  WHERE cm.conversation_id = p_conversation_id
    AND cm.user_id <> COALESCE(auth.uid(), '00000000-0000-0000-0000-000000000000'::uuid)
    AND public.is_conversation_member(p_conversation_id);
$$;

-- ------------------------------------------------------------ 9. PERMISSÕES
GRANT EXECUTE ON FUNCTION public.gestor_do_utilizador(uuid)        TO authenticated;
GRANT EXECUTE ON FUNCTION public.abrir_conversa_pedido(uuid)       TO authenticated;
GRANT EXECUTE ON FUNCTION public.abrir_conversa_encomenda(uuid)    TO authenticated;
GRANT EXECUTE ON FUNCTION public.contadores_nao_lidas()            TO authenticated;
GRANT EXECUTE ON FUNCTION public.marcar_pedidos_vistos()           TO authenticated;
GRANT EXECUTE ON FUNCTION public.lida_ate_conversa(uuid)           TO authenticated;

-- O gatilho não é chamado pelo browser.
REVOKE ALL ON FUNCTION public.criar_conversa_do_pedido() FROM PUBLIC, anon, authenticated;

-- ----------------------------------------- 10. O QUE O TEMPO REAL PRECISA
-- `messages` e `orders` já estavam publicados (0003). Faltavam as duas
-- tabelas que mudam sem mensagem nenhuma: o «lido» (✓✓) e o estado do pedido.
-- Sem elas o contador só se corrigia no ciclo de 30 segundos.
DO $$
DECLARE
  t text;
  tabelas text[] := ARRAY['conversation_members', 'revendedor_pedidos'];
BEGIN
  FOREACH t IN ARRAY tabelas LOOP
    BEGIN
      EXECUTE format('ALTER PUBLICATION supabase_realtime ADD TABLE public.%I', t);
    EXCEPTION WHEN duplicate_object THEN
      NULL;
    WHEN undefined_object THEN
      NULL;
    END;
  END LOOP;
END $$;

-- ----------------------------------------- 11. AS CONVERSAS JÁ EXISTENTES
-- Quem já tinha uma resposta escrita no pedido não perde nada: o pedido
-- continua a mostrá-la. A conversa é criada quando alguém a abrir. Nada é
-- apagado nem reescrito aqui.


-- ###########################################################################
-- ##  APOIO INUKA BUSINESS — O NOME DA GESTÃO POR PROVÍNCIA
-- ###########################################################################

-- =============================================================================
--  0037 — APOIO INUKA BUSINESS
-- =============================================================================
--  A gestão deixa de se apresentar como «Gestor» ou «Gestor Máximo» e passa a
--  usar o nome de balcão:
--
--      Apoio Inuka Business Luanda
--      Apoio Inuka Business Uíge
--      Apoio Inuka Business Nacional      (administração nacional, sem província)
--
--  PORQUE É QUE SE MUDA NA BASE E NÃO NA INTERFACE
--  O nome do gestor não aparece só num componente nosso: está na lista de
--  contactos do chat, no cabeçalho das conversas já abertas, no «tratado por»
--  da central de pedidos, na ficha do colaborador e no histórico das vendas.
--  Mudar o perfil resolve todos esses sítios de uma vez e não toca no desenho,
--  nas cores nem na navegação.
--
--  A província manda sobre o cargo: quem está afecto a Luanda apresenta-se como
--  «Apoio Inuka Business Luanda» mesmo sendo administração nacional. Só quem não
--  tem província nenhuma fica «... Nacional».
--
--  O QUE NÃO SE TOCA
--  Só se renomeia quem ainda tem o nome genérico (Gestor, Gerente, Máximo,
--  Administração, Apoio Inuka). Um gestor registado com nome de pessoa — «Ana
--  Silva» — fica como está: isso não é um rótulo, é uma pessoa.
--  Nenhuma conta, conversa, pedido ou mensagem é criada ou apagada.
--
--  Idempotente: pode ser executada várias vezes.
-- =============================================================================

-- ------------------------------- 1. O RÓTULO, NUM SÓ SÍTIO -------------------
CREATE OR REPLACE FUNCTION public.nome_apoio_inuka(p_provincia_id uuid)
RETURNS text
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public
AS $$
  SELECT 'Apoio Inuka Business ' ||
         COALESCE(
           (SELECT pr.nome FROM public.provincias pr WHERE pr.id = p_provincia_id),
           'Nacional'
         );
$$;

COMMENT ON FUNCTION public.nome_apoio_inuka(uuid) IS
  'Nome de balcão da gestão: «Apoio Inuka Business <Província>», ou «... Nacional» quando não há província.';

GRANT EXECUTE ON FUNCTION public.nome_apoio_inuka(uuid) TO authenticated;

-- ------------------------- 2. RENOMEAR QUEM TEM O RÓTULO ANTIGO --------------
-- `translate(...)` dobra os acentos para a comparação, sem depender da extensão
-- `unaccent` (que este projecto não tem instalada).
WITH genericos AS (
  SELECT p.id,
         public.nome_apoio_inuka(p.provincia_id) AS nome
  FROM public.profiles p
  WHERE p.role = 'manager'
    AND translate(
          lower(btrim(p.full_name)),
          'áàâãäéèêëíìîïóòôõöúùûüçñ',
          'aaaaaeeeeiiiiooooouuuucn'
        ) ~ '^(gestor|gerente|maximo|admin|administracao|apoio inuka)'
)
UPDATE public.profiles p
SET full_name  = g.nome,
    updated_at = now()
FROM genericos g
WHERE p.id = g.id
  AND p.full_name IS DISTINCT FROM g.nome;

-- ----------------------------- 3. CONTAS NOVAS -------------------------------
-- A criação de gestores continua a pedir o nome no formulário. Quando se quer
-- o rótulo automático, basta:
--
--   UPDATE public.profiles
--      SET full_name = public.nome_apoio_inuka(provincia_id)
--    WHERE id = '<uuid do gestor>';
--
-- E, para corrigir todos de uma vez depois de mudar alguém de província:
--
--   UPDATE public.profiles
--      SET full_name = public.nome_apoio_inuka(provincia_id)
--    WHERE role = 'manager'
--      AND lower(full_name) LIKE 'apoio inuka business%';


-- ###########################################################################
-- ##  ÁREA DO COLABORADOR: DINHEIRO À FRENTE, ELEGIBILIDADE E PRÉMIOS
-- ###########################################################################

-- =============================================================================
-- 0038 — ÁREA DO COLABORADOR: O DINHEIRO À FRENTE, ELEGIBILIDADE AUTOMÁTICA
--        E PRÉMIOS DA MARCA
-- =============================================================================
--  O QUE FALTAVA
--    1. `levantamento_resumo()` só desbloqueava o levantamento com vendas
--       **pagas**. Quem já tinha vendido 8 produtos e tinha 2 clientes a dever
--       ficava preso nas mesmas 5 — e ainda via as comissões dessas 2 vendas
--       como se fossem dinheiro levantável.
--    2. Não havia onde a marca reconhecer alguém. Um prémio mensal vivia numa
--       conversa de WhatsApp, sem histórico, sem estado e sem prova.
--    3. O colaborador via valores soltos («comissão acumulada», «comissão
--       paga») sem uma hierarquia que respondesse à pergunta que ele faz
--       primeiro: **quanto é que eu já ganhei e quanto é que posso levantar?**
--
--  O QUE PASSA A ACONTECER
--    1. `levantamento_resumo()` distingue cinco valores, encadeados:
--         total_ganho          todas as comissões geradas (confirmadas + por
--                              confirmar) — o que a pessoa conquistou;
--         saldo_contabilistico comissões confirmadas ainda na conta
--                              (ganho − pago) — o que está escriturado;
--         disponivel           o que se pode levantar
--                              (contabilístico − reservado);
--         comissoes_pendentes  o que ainda depende do cliente pagar;
--         total_pago           o que já saiu para a mão ou para uma despesa.
--       A elegibilidade passa a contar **vendas válidas** (concluídas e não
--       anuladas), não apenas as pagas: quem já ultrapassou as 5 não recomeça.
--       As vendas por liquidar continuam a **não** entrar no disponível — o que
--       evita bloquear dinheiro confirmado por causa de uma venda pendente.
--       `solicitar_levantamento()` passa a dizer «faltam X vendas válidas» em
--       vez de «vendas confirmadas e pagas», que já não era a regra.
--    2. `colaborador_premios` guarda os prémios mensais: nome, valor ou
--       benefício, mês de referência, motivo, mensagem do gestor, autor, estado
--       (atribuído → disponível → entregue → pago) e quando o colaborador o viu.
--    3. RPCs: `meus_premios`, `premios_gestao`, `atribuir_premio`,
--       `mudar_estado_premio`, `eliminar_premio`, `marcar_premios_vistos`.
--       Só a gestão escreve; o colaborador só lê o que é dele.
--
--  O QUE NÃO MUDA
--    · Nenhum valor é recalculado nem apagado. `comissoes_ganhas`,
--      `comissoes_pendentes`, `total_pago`, `reservado`, `disponivel` e
--      `pago_em_despesas` continuam a ser devolvidos com o mesmo nome e o mesmo
--      significado — a área de levantamentos e a gestão continuam a ler o que
--      já liam.
--    · A fórmula do disponível é a mesma de sempre: ganho − pago − reservado.
--    · A comissão continua a ser calculada por `fill_commission()`.
--
--  Idempotente. Pode correr mais do que uma vez.
-- =============================================================================


-- -----------------------------------------------------------------------------
-- 1. O RESUMO DO LEVANTAMENTO, COM OS CINCO VALORES
-- -----------------------------------------------------------------------------
--  A leitura, de cima para baixo (cada linha só desce por dinheiro que ainda
--  não é líquido):
--
--    total_ganho            = confirmadas + por confirmar
--    saldo_contabilistico   = confirmadas − já pago
--    disponivel             = saldo_contabilistico − reservado
--
--  Assim a hierarquia nunca se contradiz: o total é sempre maior ou igual ao
--  contabilístico, e o contabilístico maior ou igual ao disponível.
CREATE OR REPLACE FUNCTION public.levantamento_resumo(p_seller uuid DEFAULT auth.uid())
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_minimo      int := 5;
  -- Vendas = unidades de produto. Uma operação com dois produtos são duas.
  v_validas     int := 0;   -- concluídas e não anuladas (pagas ou não)
  v_pagas       int := 0;   -- concluídas, não anuladas e pagas
  v_operacoes   int := 0;   -- registos de venda válidos
  v_pendentes   int := 0;   -- validas − pagas
  v_valor_pend  numeric(12,2) := 0;  -- valor de venda por receber
  v_ganho       numeric(12,2) := 0;  -- comissões confirmadas
  v_por_pagar   numeric(12,2) := 0;  -- comissões de vendas por confirmar
  v_pago        numeric(12,2) := 0;
  v_despesas    numeric(12,2) := 0;
  v_reservado   numeric(12,2) := 0;
  v_total       numeric(12,2) := 0;
  v_contab      numeric(12,2) := 0;
  v_disponivel  numeric(12,2) := 0;
  v_situacao    text;
  v_cfg         jsonb;
BEGIN
  IF p_seller IS DISTINCT FROM auth.uid() AND NOT public.is_manager() THEN
    RAISE EXCEPTION 'Sem permissão para ver o saldo de outra pessoa' USING ERRCODE = '42501';
  END IF;

  SELECT value INTO v_cfg FROM public.platform_settings WHERE key = 'levantamento';
  IF v_cfg IS NOT NULL AND jsonb_typeof(v_cfg->'vendas_minimas') = 'number' THEN
    v_minimo := GREATEST((v_cfg->>'vendas_minimas')::int, 0);
  END IF;

  -- 1.1 VENDAS VÁLIDAS — o que conta para desbloquear.
  -- Anulada não é venda: sai da conta. Por liquidar é venda: conta para o
  -- desbloqueio, mas o dinheiro dela não entra no disponível (ver 1.3).
  SELECT COALESCE(SUM(GREATEST(COALESCE(it.unidades, 0), 1)), 0)::int
    INTO v_validas
  FROM public.sales s
  LEFT JOIN LATERAL (
    SELECT SUM(si.quantity)::int AS unidades
    FROM public.sale_items si
    WHERE si.sale_id = s.id
  ) it ON TRUE
  WHERE s.seller_id = p_seller
    AND s.status = 'completed';

  SELECT COALESCE(SUM(GREATEST(COALESCE(it.unidades, 0), 1)), 0)::int
    INTO v_pagas
  FROM public.sales s
  LEFT JOIN LATERAL (
    SELECT SUM(si.quantity)::int AS unidades
    FROM public.sale_items si
    WHERE si.sale_id = s.id
  ) it ON TRUE
  WHERE s.seller_id = p_seller
    AND s.status = 'completed'
    AND s.payment_status = 'paid';

  SELECT COUNT(*)::int INTO v_operacoes
  FROM public.sales s
  WHERE s.seller_id = p_seller
    AND s.status = 'completed';

  v_pendentes := GREATEST(v_validas - v_pagas, 0);

  -- Valor de venda que ainda está na mão do cliente. Não é comissão: serve só
  -- para explicar porque é que o disponível é menor do que a pessoa esperava.
  SELECT COALESCE(SUM(s.total_amount), 0)::numeric(12,2)
    INTO v_valor_pend
  FROM public.sales s
  WHERE s.seller_id = p_seller
    AND s.status = 'completed'
    AND s.payment_status <> 'paid';

  -- 1.2 COMISSÕES — confirmadas e por confirmar, como sempre.
  SELECT COALESCE(SUM(c.amount), 0)::numeric(12,2) INTO v_ganho
  FROM public.sale_commissions c
  JOIN public.sales s ON s.id = c.sale_id
  WHERE c.seller_id = p_seller
    AND c.status <> 'cancelled'
    AND s.status = 'completed'
    AND s.payment_status = 'paid';

  SELECT COALESCE(SUM(c.amount), 0)::numeric(12,2) INTO v_por_pagar
  FROM public.sale_commissions c
  JOIN public.sales s ON s.id = c.sale_id
  WHERE c.seller_id = p_seller
    AND c.status <> 'cancelled'
    AND NOT (s.status = 'completed' AND s.payment_status = 'paid');

  SELECT COALESCE(SUM(p.amount), 0)::numeric(12,2) INTO v_pago
  FROM public.commission_payouts p
  WHERE p.seller_id = p_seller;

  SELECT COALESCE(SUM(p.amount), 0)::numeric(12,2) INTO v_despesas
  FROM public.commission_payouts p
  WHERE p.seller_id = p_seller
    AND p.method = 'despesa_empresa';

  SELECT COALESCE(SUM(l.valor), 0)::numeric(12,2) INTO v_reservado
  FROM public.levantamentos l
  WHERE l.seller_id = p_seller
    AND l.estado IN ('pendente', 'aprovado', 'em_processamento');

  -- 1.3 OS TRÊS NÍVEIS. A conta é a mesma de sempre; o que muda é passar a
  -- haver nome para o que fica pelo caminho.
  v_total      := v_ganho + v_por_pagar;
  v_contab     := GREATEST(v_ganho - v_pago, 0);
  v_disponivel := GREATEST(v_contab - v_reservado, 0);

  -- 1.4 A SITUAÇÃO, em quatro frases que a interface sabe mostrar.
  -- `faltam_vendas`      ainda não chegou às 5 vendas válidas;
  -- `pagamentos_pendentes` já chegou, mas o que está confirmado está reservado
  --                      e o resto depende de clientes que ainda não pagaram;
  -- `sem_saldo`          elegível, sem nada para levantar;
  -- `elegivel`           pode pedir.
  IF v_validas < v_minimo THEN
    v_situacao := 'faltam_vendas';
  ELSIF v_disponivel <= 0 THEN
    v_situacao := CASE WHEN v_por_pagar > 0 THEN 'pagamentos_pendentes' ELSE 'sem_saldo' END;
  ELSE
    v_situacao := 'elegivel';
  END IF;

  RETURN jsonb_build_object(
    'seller_id',           p_seller,
    -- Vendas
    'vendas_validas',      v_validas,
    'vendas_pagas',        v_pagas,
    'vendas_pendentes',    v_pendentes,
    'vendas_registadas',   v_operacoes,
    'vendas_minimas',      v_minimo,
    'vendas_faltam',       GREATEST(v_minimo - v_validas, 0),
    'valor_pendente',      v_valor_pend,
    -- Elegibilidade
    'habilitado',          v_validas >= v_minimo,
    'pode_levantar',       (v_validas >= v_minimo AND v_disponivel > 0),
    'situacao',            v_situacao,
    'tem_pendentes',       (v_por_pagar > 0),
    -- Dinheiro
    'total_ganho',         v_total,
    'saldo_contabilistico', v_contab,
    'comissoes_ganhas',    v_ganho,
    'comissoes_pendentes', v_por_pagar,
    'total_pago',          v_pago,
    'pago_em_despesas',    v_despesas,
    'reservado',           v_reservado,
    'disponivel',          v_disponivel,
    'taxa',                public.taxa_comissao_efetiva(p_seller)
  );
END;
$$;

COMMENT ON FUNCTION public.levantamento_resumo(uuid) IS
  'Cinco valores encadeados (total → contabilístico → disponível) e a situação de elegibilidade. Conta vendas válidas, não só as pagas.';


-- -----------------------------------------------------------------------------
-- 1b. PEDIR O LEVANTAMENTO — A MENSAGEM CERTA
-- -----------------------------------------------------------------------------
--  O corpo é o da 0021 (destino «receber» ou «empresa», despesa, reserva de um
--  pedido de cada vez). Só muda a frase do desbloqueio: já não são «vendas
--  confirmadas e pagas», são «vendas válidas». Sem isto, quem tem 7 vendas e 2
--  clientes em falta ouvia «faltam 0 vendas confirmadas e pagas» — uma frase
--  que não explica nada e parece um erro do sistema.
CREATE OR REPLACE FUNCTION public.solicitar_levantamento(
  p_valor      numeric,
  p_metodo     text,
  p_dados      jsonb DEFAULT NULL,
  p_notas      text  DEFAULT NULL,
  p_destino    text  DEFAULT 'receber',
  p_despesa_id uuid  DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_uid        uuid := auth.uid();
  v_destino    text := COALESCE(NULLIF(btrim(COALESCE(p_destino, '')), ''), 'receber');
  v_metodo     text := p_metodo;
  v_resumo     jsonb;
  v_disponivel numeric;
  v_dados      jsonb;
  v_prov       uuid;
  v_id         uuid;
  v_ref        text;
  v_abertos    int;
  v_des        public.despesas;
  v_restante   numeric(12,2);
  v_nota       text := NULLIF(btrim(COALESCE(p_notas, '')), '');
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'É necessário iniciar sessão' USING ERRCODE = '28000';
  END IF;

  -- Um pedido de cada vez por colaborador: dois cliques ao mesmo tempo não
  -- podem reservar o mesmo saldo duas vezes.
  PERFORM pg_advisory_xact_lock(hashtext('levantamento:' || v_uid::text));

  IF NOT public.is_seller() THEN
    RAISE EXCEPTION 'Apenas colaboradores com comissões podem levantar' USING ERRCODE = '42501';
  END IF;

  IF v_destino NOT IN ('receber', 'empresa') THEN
    RAISE EXCEPTION 'Destino inválido: use receber ou empresa' USING ERRCODE = '22023';
  END IF;

  IF p_valor IS NULL OR p_valor <= 0 THEN
    RAISE EXCEPTION 'Indique um valor válido';
  END IF;

  -- ---------------------------------------------------------------- destino
  IF v_destino = 'empresa' THEN
    -- O dinheiro não vai para o colaborador: não há dados de recebimento.
    v_metodo := 'empresa';
    v_dados  := '{}'::jsonb;

    IF p_despesa_id IS NOT NULL THEN
      SELECT * INTO v_des FROM public.despesas d WHERE d.id = p_despesa_id;
      IF NOT FOUND THEN
        RAISE EXCEPTION 'Essa despesa não existe' USING ERRCODE = '22023';
      END IF;
      IF v_des.estado <> 'pendente' THEN
        RAISE EXCEPTION 'Essa despesa já não está por pagar' USING ERRCODE = '23514';
      END IF;
      IF NOT public.can_see_province(v_des.provincia_id) THEN
        RAISE EXCEPTION 'Essa despesa não é da sua província' USING ERRCODE = '42501';
      END IF;

      v_restante := GREATEST(v_des.valor - public.despesa_coberto(p_despesa_id), 0);
      IF p_valor > v_restante THEN
        RAISE EXCEPTION 'Faltam só % Kz nesta despesa', round(v_restante)
          USING ERRCODE = '42501';
      END IF;
    ELSIF v_nota IS NULL THEN
      -- Sem despesa escolhida, a nota é o único registo do destino do dinheiro.
      RAISE EXCEPTION 'Indique em que foi aplicado o dinheiro ou escolha uma despesa'
        USING ERRCODE = '22023';
    END IF;
  ELSE
    IF p_metodo NOT IN ('xpress', 'transferencia') THEN
      RAISE EXCEPTION 'Escolha o método de recebimento';
    END IF;
    IF p_despesa_id IS NOT NULL THEN
      RAISE EXCEPTION 'Uma despesa só se paga com destino «empresa»' USING ERRCODE = '22023';
    END IF;
  END IF;

  v_resumo := public.levantamento_resumo(v_uid);

  IF NOT (v_resumo->>'habilitado')::boolean THEN
    RAISE EXCEPTION 'Faltam % vendas válidas para poder levantar',
      (v_resumo->>'vendas_faltam')::int USING ERRCODE = '42501';
  END IF;

  -- ------------------------------------------------ dados de recebimento
  -- Só fazem falta quando o dinheiro vai para o colaborador.
  IF v_destino = 'receber' THEN
    v_dados := NULLIF(p_dados, 'null'::jsonb);
    IF v_dados IS NULL OR jsonb_typeof(v_dados) <> 'object' OR v_dados = '{}'::jsonb THEN
      SELECT CASE WHEN v_metodo = 'xpress' THEN sp.xpress_dados ELSE sp.banco_dados END
        INTO v_dados
      FROM public.seller_profiles sp WHERE sp.id = v_uid;
    END IF;

    IF v_dados IS NULL OR jsonb_typeof(v_dados) <> 'object' OR v_dados = '{}'::jsonb THEN
      RAISE EXCEPTION 'Indique os dados de recebimento';
    END IF;

    -- Validação mínima do destino, para não mandar dinheiro para o vazio.
    IF v_metodo = 'xpress' THEN
      IF COALESCE(btrim(v_dados->>'conta'), '') = ''
         AND COALESCE(btrim(v_dados->>'telefone'), '') = '' THEN
        RAISE EXCEPTION 'Indique a conta ou o telefone XPRESS';
      END IF;
    ELSE
      IF COALESCE(btrim(v_dados->>'titular'), '') = ''
         OR COALESCE(btrim(v_dados->>'banco'), '') = ''
         OR COALESCE(btrim(v_dados->>'conta'), '') = '' THEN
        RAISE EXCEPTION 'Indique o titular, o banco e o número de conta';
      END IF;
    END IF;
  END IF;

  v_disponivel := (v_resumo->>'disponivel')::numeric;

  IF p_valor > v_disponivel THEN
    RAISE EXCEPTION 'O valor pedido (%,00 Kz) é superior ao disponível (% Kz)',
      round(p_valor), round(v_disponivel) USING ERRCODE = '42501';
  END IF;

  SELECT COUNT(*)::int INTO v_abertos
  FROM public.levantamentos l
  WHERE l.seller_id = v_uid AND l.estado IN ('pendente', 'aprovado', 'em_processamento');

  IF v_abertos > 0 THEN
    RAISE EXCEPTION 'Já tem um levantamento em curso. Aguarde a decisão da gestão.';
  END IF;

  SELECT p.provincia_id INTO v_prov FROM public.profiles p WHERE p.id = v_uid;

  v_ref := 'LEV-' || to_char(now(), 'YYYY') || '-' || lpad(nextval('public.levantamento_seq')::text, 5, '0');

  INSERT INTO public.levantamentos (
    referencia, seller_id, provincia_id, valor, metodo, dados, notas, despesa_id
  )
  VALUES (
    v_ref, v_uid, v_prov, round(p_valor, 2), v_metodo, v_dados, v_nota, p_despesa_id
  )
  RETURNING id INTO v_id;

  -- Guarda os dados para a próxima vez (o colaborador não os escreve duas vezes).
  IF v_destino = 'receber' THEN
    IF v_metodo = 'xpress' THEN
      UPDATE public.seller_profiles SET xpress_dados = v_dados, updated_at = now() WHERE id = v_uid;
    ELSE
      UPDATE public.seller_profiles SET banco_dados = v_dados, updated_at = now() WHERE id = v_uid;
    END IF;
  END IF;

  INSERT INTO public.audit_logs (user_id, action, entity, entity_id, new_data)
  VALUES (v_uid, 'levantamento_pedido', 'levantamentos', v_id,
          jsonb_build_object('valor', round(p_valor, 2), 'metodo', v_metodo,
                             'destino', v_destino, 'despesa_id', p_despesa_id,
                             'referencia', v_ref));

  RETURN jsonb_build_object(
    'id', v_id,
    'referencia', v_ref,
    'valor', round(p_valor, 2),
    'metodo', v_metodo,
    'destino', v_destino,
    'despesa_id', p_despesa_id,
    'estado', 'pendente',
    'resumo', public.levantamento_resumo(v_uid)
  );
END;
$$;


-- -----------------------------------------------------------------------------
-- 2. OS PRÉMIOS
-- -----------------------------------------------------------------------------
-- Um prémio é um reconhecimento da marca, não uma linha de comissão. Por isso
-- vive em tabela própria: não entra no saldo, não mexe no disponível e não
-- aparece no histórico de levantamentos. É uma conquista, e é assim que a
-- interface o apresenta.
CREATE TABLE IF NOT EXISTS public.colaborador_premios (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  referencia     text UNIQUE,
  seller_id      uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  -- Guardada no momento da atribuição: o colaborador muda de província e o
  -- prémio não pode mudar de dono nem sair do âmbito de quem o atribuiu.
  provincia_id   uuid REFERENCES public.provincias(id) ON DELETE SET NULL,
  nome           text NOT NULL,
  -- Primeiro dia do mês de referência. Uma data completa dava a ilusão de que
  -- o prémio é de um dia específico.
  mes            date NOT NULL,
  valor          numeric(12,2) NOT NULL DEFAULT 0,
  beneficio      text,
  motivo         text NOT NULL,
  mensagem       text,
  estado         text NOT NULL DEFAULT 'atribuido',
  atribuido_por  uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  atribuido_em   timestamptz NOT NULL DEFAULT now(),
  disponivel_em  timestamptz,
  entregue_em    timestamptz,
  pago_em        timestamptz,
  -- Quando o colaborador abriu a aba e viu o prémio. Serve para o selo «novo».
  visto_em       timestamptz,
  created_at     timestamptz NOT NULL DEFAULT now(),
  updated_at     timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT premio_estado_valido
    CHECK (estado IN ('atribuido', 'disponivel', 'entregue', 'pago')),
  CONSTRAINT premio_nome_preenchido   CHECK (btrim(nome) <> ''),
  CONSTRAINT premio_motivo_preenchido CHECK (btrim(motivo) <> ''),
  CONSTRAINT premio_valor_nao_negativo CHECK (valor >= 0),
  -- Ou há dinheiro, ou há um benefício descrito. Um prémio vazio não é prémio.
  CONSTRAINT premio_tem_conteudo CHECK (valor > 0 OR btrim(COALESCE(beneficio, '')) <> ''),
  -- O mês de referência é sempre o primeiro dia do mês.
  CONSTRAINT premio_mes_normalizado CHECK (EXTRACT(DAY FROM mes) = 1)
);

-- Referências `PRM-2026-00001`, como as despesas (`DES-`).
CREATE SEQUENCE IF NOT EXISTS public.premio_seq START 1;

CREATE INDEX IF NOT EXISTS idx_premios_seller
  ON public.colaborador_premios (seller_id, mes DESC, atribuido_em DESC);
CREATE INDEX IF NOT EXISTS idx_premios_prov_estado
  ON public.colaborador_premios (provincia_id, estado);

-- Um prémio com o mesmo nome duas vezes no mesmo mês para a mesma pessoa é
-- engano de quem lançou, não dois prémios.
CREATE UNIQUE INDEX IF NOT EXISTS uq_premios_seller_mes_nome
  ON public.colaborador_premios (seller_id, mes, lower(btrim(nome)));

COMMENT ON TABLE public.colaborador_premios IS
  'Prémios e bónus mensais atribuídos pela marca. Não entram no saldo de comissões.';
COMMENT ON COLUMN public.colaborador_premios.mes IS
  'Mês de referência do prémio (sempre o dia 1).';
COMMENT ON COLUMN public.colaborador_premios.visto_em IS
  'Quando o colaborador abriu a aba de prémios e viu este. NULL = ainda novo.';

-- -----------------------------------------------------------------------------
-- 3. QUEM VÊ O QUÊ
-- -----------------------------------------------------------------------------
ALTER TABLE public.colaborador_premios ENABLE ROW LEVEL SECURITY;

-- O colaborador vê os seus; a gestão vê os da província que gere.
DROP POLICY IF EXISTS premios_read ON public.colaborador_premios;
CREATE POLICY premios_read ON public.colaborador_premios
  FOR SELECT TO authenticated
  USING (
    seller_id = auth.uid()
    OR (public.is_manager() AND public.can_see_province(provincia_id))
  );

-- Sem políticas de INSERT/UPDATE/DELETE: só as RPCs (SECURITY DEFINER)
-- escrevem. Um prémio que o próprio pode editar não é um reconhecimento.


-- -----------------------------------------------------------------------------
-- 4. O COLABORADOR: LER OS SEUS PRÉMIOS
-- -----------------------------------------------------------------------------
-- Devolve tudo o que o cartão precisa — incluindo quem atribuiu e o mês já
-- formatado — para a interface não ter de fazer joins nem adivinhar fusos.
CREATE OR REPLACE FUNCTION public.meus_premios()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_uid   uuid := auth.uid();
  v_lista jsonb;
  v_novos int := 0;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'Sem sessão' USING ERRCODE = '42501';
  END IF;

  SELECT COALESCE(jsonb_agg(t ORDER BY t.mes DESC, t.atribuido_em DESC), '[]'::jsonb)
    INTO v_lista
  FROM (
    SELECT p.id,
           p.referencia,
           p.nome,
           p.mes,
           to_char(p.mes, 'YYYY-MM')      AS mes_chave,
           to_char(p.mes, 'TMMonth YYYY') AS mes_nome,
           p.valor,
           p.beneficio,
           p.motivo,
           p.mensagem,
           p.estado,
           p.atribuido_em,
           p.disponivel_em,
           p.entregue_em,
           p.pago_em,
           p.visto_em,
           COALESCE(g.full_name, 'INUKA Angola') AS atribuido_por,
           COALESCE(sf.job_title, 'Gestão INUKA Angola') AS atribuido_por_funcao
    FROM public.colaborador_premios p
    LEFT JOIN public.profiles g ON g.id = p.atribuido_por
    LEFT JOIN public.seller_profiles sf ON sf.id = p.atribuido_por
    WHERE p.seller_id = v_uid
  ) t;

  SELECT COUNT(*)::int INTO v_novos
  FROM public.colaborador_premios p
  WHERE p.seller_id = v_uid AND p.visto_em IS NULL;

  RETURN jsonb_build_object(
    'premios', v_lista,
    'nao_vistos', v_novos,
    'total', (SELECT COALESCE(SUM(p.valor), 0) FROM public.colaborador_premios p WHERE p.seller_id = v_uid),
    'quantidade', (SELECT COUNT(*) FROM public.colaborador_premios p WHERE p.seller_id = v_uid)
  );
END;
$$;

-- Abrir a aba marca os prémios como vistos. Chamado pelo browser depois de a
-- lista estar no ecrã — marcar no servidor zerava o selo mesmo que a pessoa
-- saísse antes de ver o primeiro cartão.
CREATE OR REPLACE FUNCTION public.marcar_premios_vistos()
RETURNS integer
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_n int := 0;
BEGIN
  IF auth.uid() IS NULL THEN
    RAISE EXCEPTION 'Sem sessão' USING ERRCODE = '42501';
  END IF;

  WITH mudados AS (
    UPDATE public.colaborador_premios
    SET visto_em = now()
    WHERE seller_id = auth.uid() AND visto_em IS NULL
    RETURNING 1
  )
  SELECT COUNT(*)::int INTO v_n FROM mudados;

  RETURN v_n;
END;
$$;


-- -----------------------------------------------------------------------------
-- 5. A GESTÃO: ATRIBUIR E ACOMPANHAR
-- -----------------------------------------------------------------------------
-- A lista da gestão: todos os prémios do âmbito, com o nome de quem recebeu e
-- de quem atribuiu. Filtros opcionais por colaborador, estado e mês.
CREATE OR REPLACE FUNCTION public.premios_gestao(
  p_seller uuid DEFAULT NULL,
  p_estado text DEFAULT NULL,
  p_mes    date DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_estado text := CASE WHEN p_estado IN ('atribuido', 'disponivel', 'entregue', 'pago')
                        THEN p_estado ELSE NULL END;
  v_mes    date := CASE WHEN p_mes IS NOT NULL THEN date_trunc('month', p_mes)::date END;
  v_linhas jsonb;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão vê os prémios da equipa' USING ERRCODE = '42501';
  END IF;

  SELECT COALESCE(jsonb_agg(t ORDER BY t.mes DESC, t.atribuido_em DESC), '[]'::jsonb)
    INTO v_linhas
  FROM (
    SELECT p.id,
           p.referencia,
           p.seller_id,
           s.full_name  AS seller_nome,
           s.phone      AS seller_telefone,
           sf.code      AS seller_referencia,
           pr.nome      AS provincia_nome,
           p.nome,
           p.mes,
           to_char(p.mes, 'YYYY-MM') AS mes_chave,
           p.valor,
           p.beneficio,
           p.motivo,
           p.mensagem,
           p.estado,
           p.atribuido_em,
           p.entregue_em,
           p.pago_em,
           p.visto_em,
           COALESCE(g.full_name, 'INUKA Angola') AS atribuido_por
    FROM public.colaborador_premios p
    JOIN public.profiles s        ON s.id = p.seller_id
    LEFT JOIN public.seller_profiles sf ON sf.id = p.seller_id
    LEFT JOIN public.provincias pr ON pr.id = p.provincia_id
    LEFT JOIN public.profiles g   ON g.id = p.atribuido_por
    WHERE public.can_see_province(p.provincia_id)
      AND (p_seller IS NULL OR p.seller_id = p_seller)
      AND (v_estado IS NULL OR p.estado = v_estado)
      AND (v_mes IS NULL OR p.mes = v_mes)
  ) t;

  RETURN jsonb_build_object(
    'scope', CASE WHEN public.is_national() THEN 'nacional' ELSE 'provincial' END,
    'totais', jsonb_build_object(
      'premios',    (SELECT COUNT(*) FROM public.colaborador_premios p WHERE public.can_see_province(p.provincia_id)),
      'valor',      (SELECT COALESCE(SUM(p.valor), 0) FROM public.colaborador_premios p WHERE public.can_see_province(p.provincia_id)),
      'entregues',  (SELECT COUNT(*) FROM public.colaborador_premios p WHERE p.estado IN ('entregue', 'pago') AND public.can_see_province(p.provincia_id)),
      'por_entregar', (SELECT COUNT(*) FROM public.colaborador_premios p WHERE p.estado IN ('atribuido', 'disponivel') AND public.can_see_province(p.provincia_id))
    ),
    'linhas', v_linhas
  );
END;
$$;

-- Atribuir. A validação toda fica aqui: nome, motivo, mês, valor ou benefício,
-- âmbito provincial e duplicados. O browser não decide nada.
CREATE OR REPLACE FUNCTION public.atribuir_premio(
  p_seller    uuid,
  p_mes       date,
  p_nome      text,
  p_valor     numeric DEFAULT 0,
  p_beneficio text DEFAULT NULL,
  p_motivo    text DEFAULT NULL,
  p_mensagem  text DEFAULT NULL,
  p_estado    text DEFAULT 'atribuido'
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_nome    text := btrim(COALESCE(p_nome, ''));
  v_motivo  text := btrim(COALESCE(p_motivo, ''));
  v_benef   text := NULLIF(btrim(COALESCE(p_beneficio, '')), '');
  v_msg     text := NULLIF(btrim(COALESCE(p_mensagem, '')), '');
  v_valor   numeric(12,2) := ROUND(COALESCE(p_valor, 0), 2);
  v_mes     date;
  v_estado  text := COALESCE(NULLIF(btrim(COALESCE(p_estado, '')), ''), 'atribuido');
  v_prov    uuid;
  v_ref     text;
  v_id      uuid;
  v_nome_g  text;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão atribui prémios' USING ERRCODE = '42501';
  END IF;

  IF p_seller IS NULL THEN
    RAISE EXCEPTION 'Escolha o colaborador' USING ERRCODE = '22023';
  END IF;

  IF p_mes IS NULL THEN
    RAISE EXCEPTION 'Indique o mês de referência' USING ERRCODE = '22023';
  END IF;

  IF v_nome = '' THEN
    RAISE EXCEPTION 'Dê um nome ao prémio' USING ERRCODE = '22023';
  END IF;

  IF v_motivo = '' THEN
    RAISE EXCEPTION 'Explique o motivo da atribuição' USING ERRCODE = '22023';
  END IF;

  IF v_valor < 0 THEN
    RAISE EXCEPTION 'O valor do prémio não pode ser negativo' USING ERRCODE = '22023';
  END IF;

  IF v_valor = 0 AND v_benef IS NULL THEN
    RAISE EXCEPTION 'Indique um valor ou descreva o benefício' USING ERRCODE = '22023';
  END IF;

  IF v_estado NOT IN ('atribuido', 'disponivel', 'entregue', 'pago') THEN
    RAISE EXCEPTION 'Estado inválido: %', v_estado USING ERRCODE = '22023';
  END IF;

  SELECT p.provincia_id, p.full_name INTO v_prov, v_nome_g
  FROM public.profiles p WHERE p.id = p_seller;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Colaborador inexistente' USING ERRCODE = '22023';
  END IF;

  IF NOT public.can_manage_province(v_prov) THEN
    RAISE EXCEPTION 'Só pode premiar colaboradores da província que gere'
      USING ERRCODE = '42501';
  END IF;

  -- Mês de referência normalizado ao dia 1.
  v_mes := date_trunc('month', p_mes)::date;

  IF EXISTS (
    SELECT 1 FROM public.colaborador_premios p
    WHERE p.seller_id = p_seller
      AND p.mes = v_mes
      AND lower(btrim(p.nome)) = lower(v_nome)
  ) THEN
    RAISE EXCEPTION 'Já existe um prémio «%» para % neste mês', v_nome, v_nome_g
      USING ERRCODE = '23505';
  END IF;

  v_ref := 'PRM-' || to_char(now(), 'YYYY') || '-' ||
           lpad(nextval('public.premio_seq')::text, 5, '0');

  INSERT INTO public.colaborador_premios (
    referencia, seller_id, provincia_id, nome, mes, valor, beneficio,
    motivo, mensagem, estado, atribuido_por,
    disponivel_em, entregue_em, pago_em
  )
  VALUES (
    v_ref, p_seller, v_prov, v_nome, v_mes, v_valor, v_benef,
    v_motivo, v_msg, v_estado, auth.uid(),
    CASE WHEN v_estado IN ('disponivel', 'entregue', 'pago') THEN now() END,
    CASE WHEN v_estado IN ('entregue', 'pago') THEN now() END,
    CASE WHEN v_estado = 'pago' THEN now() END
  )
  RETURNING id INTO v_id;

  -- O colaborador sabe que foi premiado. A notificação é o canal; a aba é o
  -- detalhe (nome, motivo, mensagem e estado).
  INSERT INTO public.notifications (user_id, type, title, body, data)
  VALUES (
    p_seller,
    'premio',
    '🏆 ' || v_nome,
    'Recebeste um prémio da INUKA Angola' ||
      CASE WHEN v_valor > 0 THEN ' (' || round(v_valor)::text || ' Kz)' ELSE '' END ||
      '. Abre «Bónus & Prémios» para veres a mensagem.',
    jsonb_build_object(
      'premio_id', v_id,
      'referencia', v_ref,
      'mes', to_char(v_mes, 'YYYY-MM'),
      'valor', v_valor,
      'estado', v_estado
    )
  );

  INSERT INTO public.audit_logs (user_id, action, entity, entity_id, new_data)
  VALUES (auth.uid(), 'premio_atribuido', 'colaborador_premios', v_id,
          jsonb_build_object('seller_id', p_seller, 'nome', v_nome, 'mes', v_mes,
                             'valor', v_valor, 'estado', v_estado));

  RETURN jsonb_build_object(
    'id', v_id,
    'referencia', v_ref,
    'seller_id', p_seller,
    'seller_nome', v_nome_g,
    'nome', v_nome,
    'mes', v_mes,
    'valor', v_valor,
    'beneficio', v_benef,
    'motivo', v_motivo,
    'mensagem', v_msg,
    'estado', v_estado
  );
END;
$$;

-- Mudar o estado: atribuído → disponível → entregue → pago. Só avança; voltar
-- atrás é permitido apenas enquanto o dinheiro não saiu (o entregue/pago tem
-- data e não se apaga).
CREATE OR REPLACE FUNCTION public.mudar_estado_premio(p_id uuid, p_estado text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_p      public.colaborador_premios;
  v_estado text := btrim(COALESCE(p_estado, ''));
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão altera prémios' USING ERRCODE = '42501';
  END IF;

  IF v_estado NOT IN ('atribuido', 'disponivel', 'entregue', 'pago') THEN
    RAISE EXCEPTION 'Estado inválido: %', v_estado USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_p FROM public.colaborador_premios WHERE id = p_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Prémio inexistente' USING ERRCODE = '22023';
  END IF;

  IF NOT public.can_manage_province(v_p.provincia_id) THEN
    RAISE EXCEPTION 'Só pode gerir prémios da província que gere' USING ERRCODE = '42501';
  END IF;

  IF v_p.estado = 'pago' AND v_estado <> 'pago' THEN
    RAISE EXCEPTION 'Este prémio já foi pago — não pode voltar atrás' USING ERRCODE = '22023';
  END IF;

  UPDATE public.colaborador_premios
  SET estado        = v_estado,
      disponivel_em = CASE WHEN v_estado IN ('disponivel', 'entregue', 'pago')
                           THEN COALESCE(disponivel_em, now()) ELSE disponivel_em END,
      entregue_em   = CASE WHEN v_estado IN ('entregue', 'pago')
                           THEN COALESCE(entregue_em, now()) ELSE entregue_em END,
      pago_em       = CASE WHEN v_estado = 'pago'
                           THEN COALESCE(pago_em, now()) ELSE pago_em END,
      updated_at    = now()
  WHERE id = p_id;

  -- O colaborador é avisado quando o prémio fica disponível ou é pago: são os
  -- dois momentos em que há algo a fazer (ou a receber).
  IF v_estado IN ('disponivel', 'pago') AND v_p.estado <> v_estado THEN
    INSERT INTO public.notifications (user_id, type, title, body, data)
    VALUES (
      v_p.seller_id,
      'premio',
      CASE WHEN v_estado = 'pago' THEN '🏆 Prémio pago' ELSE '🏆 Prémio disponível' END,
      v_p.nome || ' — ' ||
        CASE WHEN v_estado = 'pago' THEN 'o prémio foi pago.'
             ELSE 'o teu prémio está disponível para entrega.' END,
      jsonb_build_object('premio_id', p_id, 'referencia', v_p.referencia, 'estado', v_estado)
    );
  END IF;

  INSERT INTO public.audit_logs (user_id, action, entity, entity_id, old_data, new_data)
  VALUES (auth.uid(), 'premio_estado', 'colaborador_premios', p_id,
          jsonb_build_object('estado', v_p.estado),
          jsonb_build_object('estado', v_estado));

  RETURN jsonb_build_object('id', p_id, 'estado', v_estado);
END;
$$;

-- Apagar só serve para corrigir um lançamento errado. Um prémio entregue ou
-- pago tem história e não se apaga — anula-se com um estado novo, se um dia
-- for preciso.
CREATE OR REPLACE FUNCTION public.eliminar_premio(p_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_p public.colaborador_premios;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão apaga prémios' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_p FROM public.colaborador_premios WHERE id = p_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Prémio inexistente' USING ERRCODE = '22023';
  END IF;

  IF NOT public.can_manage_province(v_p.provincia_id) THEN
    RAISE EXCEPTION 'Só pode gerir prémios da província que gere' USING ERRCODE = '42501';
  END IF;

  IF v_p.estado IN ('entregue', 'pago') THEN
    RAISE EXCEPTION 'Um prémio já entregue ou pago não se apaga — o histórico fica'
      USING ERRCODE = '22023';
  END IF;

  DELETE FROM public.colaborador_premios WHERE id = p_id;

  INSERT INTO public.audit_logs (user_id, action, entity, entity_id, old_data)
  VALUES (auth.uid(), 'premio_eliminado', 'colaborador_premios', p_id,
          to_jsonb(v_p));

  RETURN jsonb_build_object('id', p_id, 'eliminado', true);
END;
$$;


-- -----------------------------------------------------------------------------
-- 6. PERMISSÕES
-- -----------------------------------------------------------------------------
-- A política acima decide *que linhas*; este GRANT decide *se a tabela é
-- legível*. Sem ele o RLS nunca chega a ser avaliado («permission denied»).
GRANT SELECT ON public.colaborador_premios TO authenticated;

GRANT EXECUTE ON FUNCTION public.levantamento_resumo(uuid)             TO authenticated;
GRANT EXECUTE ON FUNCTION public.meus_premios()                        TO authenticated;
GRANT EXECUTE ON FUNCTION public.marcar_premios_vistos()               TO authenticated;
GRANT EXECUTE ON FUNCTION public.premios_gestao(uuid, text, date)      TO authenticated;
GRANT EXECUTE ON FUNCTION public.atribuir_premio(uuid, date, text, numeric, text, text, text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.mudar_estado_premio(uuid, text)       TO authenticated;
GRANT EXECUTE ON FUNCTION public.eliminar_premio(uuid)                 TO authenticated;

-- Realtime: o colaborador com a aba aberta vê o prémio aparecer sem recarregar.
DO $$
BEGIN
  EXECUTE 'ALTER PUBLICATION supabase_realtime ADD TABLE public.colaborador_premios';
EXCEPTION WHEN duplicate_object THEN NULL;
         WHEN undefined_object THEN NULL;
END $$;


-- -----------------------------------------------------------------------------
-- 7. VERIFICAÇÃO
-- -----------------------------------------------------------------------------
--   -- Os cinco valores de uma pessoa
--   SELECT public.levantamento_resumo('<uuid do colaborador>');
--
--   -- Quem já passou as 5 vendas e continua sem poder levantar (deve ser
--   -- apenas quem não tem comissão confirmada)
--   SELECT p.full_name,
--          (r->>'vendas_validas')::int       AS validas,
--          (r->>'vendas_pagas')::int         AS pagas,
--          (r->>'disponivel')::numeric       AS disponivel,
--          r->>'situacao'                    AS situacao
--   FROM public.profiles p,
--        LATERAL public.levantamento_resumo(p.id) r
--   WHERE p.role = 'seller'
--     AND (r->>'vendas_validas')::int >= 5;
--
--   -- Prémios por estado
--   SELECT estado, count(*), COALESCE(SUM(valor), 0)
--   FROM public.colaborador_premios GROUP BY estado;


-- ###########################################################################
-- ##  PRÉMIOS NO FEED: FEED INUKA E FEED CLIENTES
-- ###########################################################################

-- =============================================================================
-- 0039 — PRÉMIOS NO FEED: O RECONHECIMENTO NÃO FICA NUMA GAVETA
-- =============================================================================
--  O QUE FALTAVA
--    Um prémio vivia só na aba «Bónus & Prémios» do colaborador. A equipa não
--    sabia que alguém tinha sido distinguido, e o cliente — que é a razão de
--    haver vendas — nunca via que a INUKA reconhece quem trabalha. O momento
--    de reconhecimento morria no destinatário.
--
--  O QUE PASSA A ACONTECER
--    Ao atribuir um prémio, nascem **dois** conteúdos, na mesma transacção:
--
--      • Feed Inuka   (kind = 'comunicado') — nome completo, valor/benefício e
--        motivo. Fica na província do colaborador, porque é a equipa dele que
--        o conhece.
--      • Feed Clientes (kind = 'premio')   — texto público, com o **primeiro
--        nome** apenas. O feed do cliente é aberto a quem não tem conta: o
--        nome completo e a mensagem pessoal do gestor não saem daqui.
--
--  PORQUE UM TIPO NOVO E NÃO 'testemunho'
--    Um testemunho é a voz de um cliente; um prémio é a voz da marca. Meter um
--    prémio debaixo de «Testemunhos» dava a etiqueta errada no filtro do feed e
--    no estúdio de conteúdos. O tipo novo custa uma linha no CHECK e uma
--    entrada em cada lista de visibilidade — e é a única forma de o feed
--    conseguir dizer o que aquilo é.
--
--  ATOMICIDADE
--    Os dois conteúdos são criados por gatilho, sem `EXCEPTION WHEN OTHERS`:
--    se o feed falhar, o prémio não é criado. Um prémio sem anúncio seria um
--    estado que ninguém pediu, e o gestor veria o erro em vez de um silêncio.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. O TIPO `premio`
-- -----------------------------------------------------------------------------
ALTER TABLE public.content_items
  DROP CONSTRAINT IF EXISTS content_items_kind_check;

ALTER TABLE public.content_items
  ADD CONSTRAINT content_items_kind_check
  CHECK (kind IN ('comunicado', 'testemunho', 'promocao', 'formacao', 'premio'));

COMMENT ON COLUMN public.content_items.kind IS
  'comunicado e formacao = só equipa; testemunho, promocao e premio = feed do cliente.';

-- `kind_so_equipa()` (0019) não precisa de mudar: só lista `comunicado` e
-- `formacao`, por isso `premio` já nasce público por omissão.

-- -----------------------------------------------------------------------------
-- 2. VISIBILIDADE PARA QUEM NÃO TEM SESSÃO
-- -----------------------------------------------------------------------------
--  `pode_ver_kind` já deixa passar o prémio. O que faltava era a lista escrita
--  à mão no ramo de `auth.uid() IS NULL` — a que decide o que um visitante vê
--  no `/feed`. Sem isto, o prémio aparecia a clientes com conta e desaparecia
--  para quem chega de um link de WhatsApp, que é exactamente o público daquela
--  página.
CREATE OR REPLACE FUNCTION public.pode_ver_conteudo(p_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.content_items c
    WHERE c.id = p_id
      AND (
        public.is_manager()
        OR (
          c.status = 'publicado'
          AND public.can_see_province(c.provincia_id)
          AND public.pode_ver_kind(c.kind)
          AND (
            auth.uid() IS NOT NULL
            OR (
              c.kind IN ('testemunho', 'promocao', 'premio')
              AND (
                c.kind <> 'promocao'
                OR (
                  (c.starts_at IS NULL OR c.starts_at <= now())
                  AND (c.ends_at IS NULL OR c.ends_at >= now())
                )
              )
            )
          )
        )
      )
  );
$$;

GRANT EXECUTE ON FUNCTION public.pode_ver_conteudo(uuid) TO authenticated, anon;

CREATE OR REPLACE FUNCTION public.conteudo_feed(
  p_kind  text DEFAULT NULL,
  p_limit int  DEFAULT 40
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_out jsonb;
BEGIN
  SELECT coalesce(jsonb_agg(item ORDER BY fixado DESC, publicado DESC NULLS LAST), '[]'::jsonb)
  INTO v_out
  FROM (
    SELECT
      jsonb_build_object(
        'id',              c.id,
        'kind',            c.kind,
        'title',           c.title,
        'subtitle',        c.subtitle,
        'body',            c.body,
        'image_url',       c.image_url,
        'status',          c.status,
        'is_pinned',       c.is_pinned,
        'allow_reactions', c.allow_reactions,
        'allow_comments',  c.allow_comments,
        'author_name',     c.author_name,
        'author_photo',    c.author_photo,
        'starts_at',       c.starts_at,
        'ends_at',         c.ends_at,
        'published_at',    c.published_at,
        'cta_label',       c.cta_label,
        'cta_href',        c.cta_href,
        'metadata',        c.metadata,
        'provincia_id',    c.provincia_id,
        'provincia_nome',  pr.nome,
        'project_id',      c.project_id,
        'reacoes',         (SELECT count(*) FROM public.content_reactions r WHERE r.item_id = c.id),
        'comentarios',     (SELECT count(*) FROM public.content_comments m
                             WHERE m.item_id = c.id AND NOT m.is_hidden),
        'minha_reacao',    (SELECT r.reaction FROM public.content_reactions r
                             WHERE r.item_id = c.id AND r.user_id = auth.uid()),
        'produtos',        (
          SELECT coalesce(jsonb_agg(produto ORDER BY ordem), '[]'::jsonb)
          FROM (
            SELECT cp.sort_order AS ordem,
                   jsonb_build_object(
                     'id',    p.id,
                     'name',  p.name,
                     'sku',   p.sku,
                     'preco', coalesce(p.promotional_price, p.official_price),
                     'oficial', p.official_price,
                     'imagem', (
                       SELECT pi.url FROM public.product_images pi
                       WHERE pi.product_id = p.id
                       ORDER BY pi.is_primary DESC, pi.sort_order
                       LIMIT 1
                     )
                   ) AS produto
            FROM public.content_products cp
            JOIN public.products p ON p.id = cp.product_id
            WHERE cp.item_id = c.id
          ) t
        )
      ) AS item,
      c.is_pinned  AS fixado,
      c.published_at AS publicado
    FROM public.content_items c
    LEFT JOIN public.provincias pr ON pr.id = c.provincia_id
    WHERE (p_kind IS NULL OR c.kind = p_kind)
      AND (
        public.is_manager()
        OR (
          c.status = 'publicado'
          AND public.can_see_province(c.provincia_id)
          AND public.pode_ver_kind(c.kind)
          AND (
            auth.uid() IS NOT NULL
            OR (
              c.kind IN ('testemunho', 'promocao', 'premio')
              AND (
                c.kind <> 'promocao'
                OR (
                  (c.starts_at IS NULL OR c.starts_at <= now())
                  AND (c.ends_at IS NULL OR c.ends_at >= now())
                )
              )
            )
          )
        )
      )
    ORDER BY c.is_pinned DESC, c.published_at DESC NULLS LAST, c.created_at DESC
    LIMIT greatest(1, least(coalesce(p_limit, 40), 100))
  ) lista;

  RETURN v_out;
END;
$$;

GRANT EXECUTE ON FUNCTION public.conteudo_feed(text, int) TO authenticated, anon;

-- -----------------------------------------------------------------------------
-- 3. ATRIBUIR UM PRÉMIO PUBLICA-O
-- -----------------------------------------------------------------------------
--  Gatilho e não reescrita de `atribuir_premio()`: a função já é longa e tem
--  regras de duplicado, província e estado que não ganham nada em ser copiadas
--  outra vez. Aqui só se acrescenta o que acontece depois do prémio existir.
CREATE OR REPLACE FUNCTION public.trg_premio_publica_feed()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_colab    text;
  v_primeiro text;
  v_mes_txt  text;
  v_valor    text;
  v_titulo   text;
BEGIN
  SELECT p.full_name, split_part(btrim(p.full_name), ' ', 1)
    INTO v_colab, v_primeiro
  FROM public.profiles p
  WHERE p.id = NEW.seller_id;

  -- «dezembro de 2026». Escrito à mão e não com to_char('TMMonth') porque o
  -- nome do mês depende do locale do servidor — e o feed é em português.
  v_mes_txt := (ARRAY['janeiro', 'fevereiro', 'março', 'abril', 'maio', 'junho',
                      'julho', 'agosto', 'setembro', 'outubro', 'novembro', 'dezembro'])
               [extract(month FROM NEW.mes)::int] || ' de ' || to_char(NEW.mes, 'YYYY');

  v_valor := CASE
    WHEN NEW.valor > 0 AND NEW.beneficio IS NOT NULL
      THEN round(NEW.valor)::text || ' Kz e ' || NEW.beneficio
    WHEN NEW.valor > 0
      THEN round(NEW.valor)::text || ' Kz'
    WHEN NEW.beneficio IS NOT NULL
      THEN NEW.beneficio
    ELSE NULL
  END;

  v_titulo := '🏆 ' || NEW.nome || ' — ' || v_mes_txt;

  -- ---------------------------------------------------------------- equipa
  -- Nome completo, porque é a equipa que o conhece. Fica na província dele.
  INSERT INTO public.content_items (
    kind, title, subtitle, body, status, published_at,
    provincia_id, allow_reactions, allow_comments, metadata
  ) VALUES (
    'comunicado',
    v_titulo,
    'Reconhecimento para ' || COALESCE(v_colab, 'a equipa'),
    'A INUKA Angola reconhece o trabalho de ' || COALESCE(v_colab, 'um colaborador') || '.' ||
      E'\n\n' ||
      CASE WHEN v_valor IS NOT NULL THEN 'Prémio: ' || v_valor || E'\n' ELSE '' END ||
      'Motivo: ' || NEW.motivo,
    'publicado', now(),
    NEW.provincia_id, true, true,
    jsonb_build_object(
      'premio_id', NEW.id,
      'referencia', NEW.referencia,
      'origem', 'premio'
    )
  );

  -- ---------------------------------------------------------------- clientes
  -- Primeiro nome apenas: esta página é aberta a quem não tem conta. A
  -- mensagem pessoal do gestor fica de fora pela mesma razão — foi escrita
  -- para o colaborador, não para o feed.
  INSERT INTO public.content_items (
    kind, title, subtitle, body, status, published_at,
    provincia_id, allow_reactions, allow_comments, metadata
  ) VALUES (
    'premio',
    v_titulo,
    'Reconhecimento INUKA Angola',
    'A INUKA Angola premeia quem serve bem os nossos clientes. ' ||
      COALESCE(v_primeiro, 'Um colaborador') || ' recebeu o ' || NEW.nome ||
      ' de ' || v_mes_txt || '.' ||
      E'\n\n' || NEW.motivo,
    'publicado', now(),
    -- Nacional: um prémio não é uma promoção provincial, e o visitante sem
    -- sessão só vê conteúdo sem província (`can_see_province`).
    NULL, true, false,
    jsonb_build_object(
      'premio_id', NEW.id,
      'referencia', NEW.referencia,
      'origem', 'premio'
    )
  );

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_premio_publica_feed ON public.colaborador_premios;
CREATE TRIGGER trg_premio_publica_feed
AFTER INSERT ON public.colaborador_premios
FOR EACH ROW
EXECUTE FUNCTION public.trg_premio_publica_feed();

-- -----------------------------------------------------------------------------
-- 4. APAGAR O PRÉMIO TIRA-O DO FEED
-- -----------------------------------------------------------------------------
--  Arquivar, não apagar: o conteúdo pode já ter reacções e comentários, e um
--  prémio apagado não deve deixar o rasto dele a falar sozinho no feed.
CREATE OR REPLACE FUNCTION public.trg_premio_arquiva_feed()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
BEGIN
  UPDATE public.content_items
     SET status = 'arquivado',
         updated_at = now()
   WHERE metadata->>'premio_id' = OLD.id::text
     AND status <> 'arquivado';

  RETURN OLD;
END;
$$;

DROP TRIGGER IF EXISTS trg_premio_arquiva_feed ON public.colaborador_premios;
CREATE TRIGGER trg_premio_arquiva_feed
AFTER DELETE ON public.colaborador_premios
FOR EACH ROW
EXECUTE FUNCTION public.trg_premio_arquiva_feed();

-- -----------------------------------------------------------------------------
-- 5. VERIFICAÇÃO
-- -----------------------------------------------------------------------------
--   -- Os conteúdos que um prémio criou (devem ser 2)
--   SELECT kind, title, provincia_id, status
--   FROM public.content_items
--   WHERE metadata->>'origem' = 'premio'
--   ORDER BY created_at DESC;
--
--   -- O que um visitante sem sessão vê no feed (deve incluir os prémios)
--   SET ROLE anon;
--   SELECT public.conteudo_feed('premio', 10);
--   RESET ROLE;


-- ###########################################################################
-- ##  PREÇO NEGOCIADO NA VENDA (SÓ A GESTÃO)
-- ###########################################################################

-- =============================================================================
-- 0040 — PREÇO NEGOCIADO NA VENDA
-- =============================================================================
--  O QUE FALTAVA
--    `register_sale()` tirava o preço do catálogo e ignorava o que quer que o
--    cliente mandasse: `v_price := COALESCE(promotional_price, official_price)`.
--    Se o vendedor fazia um desconto ao balcão, ou a venda era registada ao
--    preço de tabela (o cliente pagava outra coisa) ou ficava por registar.
--
--  O QUE MUDA
--    A linha pode trazer `unit_price`. Se vier e for **diferente** do preço de
--    catálogo, é um preço negociado — e só a gestão o pode escrever. Tudo o
--    resto acompanha sozinho, porque a cadeia já existia:
--
--      sale_items.unit_price  →  trg_recalc_sale_total  →  sales.total_amount
--                             →  trg_fill_commission    →  sale_commissions
--
--    Por isso o total da venda, a comissão e os três saldos do colaborador
--    saem do preço que foi realmente praticado, sem uma linha de código nova
--    no cálculo.
--
--  PORQUÊ SÓ A GESTÃO
--    A comissão é uma percentagem do total da venda. Se o colaborador pudesse
--    escrever o preço, podia vender um produto de 18 000 Kz a 180 000 Kz e ver
--    a própria comissão multiplicada por dez — ou baixá-lo para fechar um
--    negócio e tirar dinheiro à marca sem ninguém saber. O preço é uma decisão
--    comercial; quem a toma é quem responde por ela.
--
--    Um pedido igual ao preço de catálogo **não** é uma alteração: passa sem
--    guarda, para um cliente que envie sempre o preço não ser recusado.
--
--  O QUE FICA IGUAL
--    Assinatura, idempotência por `client_ref`, stock, reserva de cliente,
--    `register_sale_by_phone` (que só delegava para aqui) e os testes.
--    O instantâneo do produto ganha `preco_tabela` e `preco_negociado` — a
--    prova de quanto se pediu e quanto se practicou fica na própria linha.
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
    -- Só se desvia do catálogo quem responde por ele. Um valor igual ao da
    -- tabela não é alteração e passa sem guarda.
    v_pedido := NULLIF(btrim(COALESCE(v_item->>'unit_price', '')), '');

    IF v_pedido IS NOT NULL THEN
      IF v_pedido !~ '^[0-9]+([.,][0-9]+)?$' THEN
        RAISE EXCEPTION 'Preço inválido na linha de %: use só números', v_prod.name
          USING ERRCODE = '22023';
      END IF;

      IF round(replace(v_pedido, ',', '.')::numeric, 2) <> v_tabela THEN
        IF NOT public.is_manager() THEN
          RAISE EXCEPTION 'Só a gestão altera o preço de uma venda'
            USING ERRCODE = '42501';
        END IF;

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

-- -----------------------------------------------------------------------------
-- VERIFICAÇÃO
-- -----------------------------------------------------------------------------
--   -- A gestão pode sair do preço de catálogo
--   SELECT public.register_sale(
--     '[{"product_id":"<uuid>","quantity":1,"unit_price":15000}]'::jsonb,
--     NULL, 'cash', 'pending', NULL, NULL, '<uuid do colaborador>');
--
--   -- O mesmo pedido feito por um colaborador é recusado
--   --   42501  «Só a gestão altera o preço de uma venda»
--
--   -- E o rasto fica na linha, não só no total
--   SELECT unit_price, product_snapshot->>'preco_tabela' AS tabela,
--          product_snapshot->>'preco_negociado' AS negociado
--   FROM public.sale_items WHERE sale_id = '<uuid da venda>';


-- ###########################################################################
-- ##  PREÇO EDITÁVEL POR QUEM VENDE
-- ###########################################################################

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
