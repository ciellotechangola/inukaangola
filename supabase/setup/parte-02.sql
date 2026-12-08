-- =============================================================================
--  INUKA ANGOLA — BASE DE DADOS · PARTE 02 DE 04
-- =============================================================================
--  COMO USAR
--  1. Supabase -> SQL Editor -> New query
--  2. Cole TODO este ficheiro
--  3. RUN
--  4. Só depois de terminar sem erros, avance para a parte seguinte.
--
--  APLICAR POR ORDEM. Este ficheiro cobre:
--     CHAT: CLIENTE FALA COM A GESTÃO, GRUPOS SÓ DA EQUIPA
--     … até …
--     LOJAS: CÓDIGO, NOME, PROVÍNCIA E GERENTE EM CADA FLUXO
--
--  É idempotente: repetir uma parte não estraga nada.
--
--  Gerado por supabase/build-setup.mjs — não editar à mão.
-- =============================================================================


-- ###########################################################################
-- ##  CHAT: CLIENTE FALA COM A GESTÃO, GRUPOS SÓ DA EQUIPA
-- ###########################################################################

-- =============================================================================
--  0011 — CHAT: O CLIENTE FALA EM PRIVADO COM A GESTÃO
-- =============================================================================
--  O QUE ESTAVA MAL
--    «Falar com a equipa» abria um grupo de três: cliente + colaborador +
--    gestor. O cliente via-se numa sala com duas pessoas da empresa, sem
--    saber quem respondia, e o colaborador ficava a par de tudo.
--
--  O QUE PASSA A ACONTECER
--    1. `abrir_conversa_equipa()` devolve uma conversa **directa** entre o
--       cliente e o gestor. Reutiliza a que já existir — nunca cria uma
--       segunda em cada clique.
--    2. **Grupos são só da empresa.** Um grupo aceita apenas colaboradores e
--       gestores activos; um cliente não entra, nem por convite. Quem cria e
--       quem mexe nos membros é a gestão:
--         · `criar_grupo_equipa(nome, membros)`
--         · `adicionar_membro_grupo(conversa, pessoa)`
--         · `remover_membro_grupo(conversa, pessoa)`
--    3. O gatilho `trg_conversation_members_so_equipa` fecha a porta a
--       qualquer outro caminho (INSERT directo, RPC futura, correcção à mão).
--    4. As conversas antigas «Equipa INUKA» (grupos com um cliente dentro)
--       são **convertidas em conversas directas** com o gestor, mantendo as
--       mensagens — ninguém perde o histórico.
--
--  Idempotente. Pode correr mais do que uma vez.
-- =============================================================================

-- ------------------------------------------------------- 1. QUEM É «EQUIPA»
-- Colaborador ou gestor, com a conta activa. É a única definição usada em
-- todos os sítios abaixo; se um dia houver mais papéis internos, muda-se aqui.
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
      AND p.role IN ('seller'::public.user_role, 'manager'::public.user_role)
  );
$$;

-- ------------------------------------- 2. CLIENTE ↔ GESTOR (EM PRIVADO)
-- O nome da função fica: é chamada em três sítios do site e mudá-lo obrigaria
-- a mexer em todos. O que muda é o que ela devolve.
CREATE OR REPLACE FUNCTION public.abrir_conversa_equipa()
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_me        uuid := auth.uid();
  v_role      public.user_role;
  v_provincia uuid;
  v_gestor    uuid;
  v_conv      uuid;
BEGIN
  IF v_me IS NULL THEN
    RAISE EXCEPTION 'Sessão necessária' USING ERRCODE = '42501';
  END IF;

  SELECT p.role, p.provincia_id INTO v_role, v_provincia
  FROM public.profiles p WHERE p.id = v_me;

  IF v_role = 'manager'::public.user_role THEN
    RAISE EXCEPTION 'A gestão usa «Nova conversa» para falar com alguém'
      USING ERRCODE = '42501';
  END IF;

  -- Gestor da mesma província; senão o mais antigo ainda activo.
  SELECT p.id INTO v_gestor
  FROM public.profiles p
  WHERE p.role = 'manager'::public.user_role AND p.is_active
  ORDER BY (p.provincia_id IS NOT DISTINCT FROM v_provincia) DESC, p.created_at
  LIMIT 1;

  IF v_gestor IS NULL THEN
    RAISE EXCEPTION 'Ainda não há gestão disponível para responder. Tente mais tarde.';
  END IF;

  -- Uma conversa directa por par: reutiliza-se em vez de criar outra.
  SELECT c.id INTO v_conv
  FROM public.conversations c
  WHERE c.type = 'direct'
    AND (SELECT count(*) FROM public.conversation_members m WHERE m.conversation_id = c.id) = 2
    AND EXISTS (SELECT 1 FROM public.conversation_members m
                WHERE m.conversation_id = c.id AND m.user_id = v_me)
    AND EXISTS (SELECT 1 FROM public.conversation_members m
                WHERE m.conversation_id = c.id AND m.user_id = v_gestor)
  LIMIT 1;

  IF v_conv IS NULL THEN
    INSERT INTO public.conversations (type, created_by)
    VALUES ('direct', v_me)
    RETURNING id INTO v_conv;

    INSERT INTO public.conversation_members (conversation_id, user_id)
    VALUES (v_conv, v_me), (v_conv, v_gestor);
  END IF;

  RETURN v_conv;
END;
$$;

-- ------------------------------------------------------- 3. GRUPOS DA EQUIPA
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
      RAISE EXCEPTION 'Grupos são só para membros da empresa. O cliente fala em privado com a gestão.'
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
    RAISE EXCEPTION 'Grupos são só para membros da empresa. O cliente fala em privado com a gestão.'
      USING ERRCODE = '42501';
  END IF;

  INSERT INTO public.conversation_members (conversation_id, user_id, role)
  VALUES (p_conversation_id, p_user_id, 'member')
  ON CONFLICT (conversation_id, user_id) DO NOTHING;
END;
$$;

CREATE OR REPLACE FUNCTION public.remover_membro_grupo(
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
    RAISE EXCEPTION 'Só a gestão remove membros' USING ERRCODE = '42501';
  END IF;

  SELECT c.type INTO v_tipo FROM public.conversations c WHERE c.id = p_conversation_id;
  IF v_tipo IS DISTINCT FROM 'group' THEN
    RAISE EXCEPTION 'Esta conversa não é um grupo' USING ERRCODE = '42501';
  END IF;

  DELETE FROM public.conversation_members cm
  WHERE cm.conversation_id = p_conversation_id AND cm.user_id = p_user_id;
END;
$$;

-- --------------------------------------------- 4. O GATILHO QUE FECHA A PORTA
-- A regra vive aqui e não só nas funções: qualquer INSERT (interface, script,
-- correcção manual) passa por este gatilho. `SECURITY DEFINER` para poder ler
-- `profiles` mesmo quando quem escreve é o próprio cliente.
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
    RAISE EXCEPTION 'Grupos são só para membros da empresa. O cliente fala em privado com a gestão.'
      USING ERRCODE = '42501';
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_conversation_members_so_equipa ON public.conversation_members;
CREATE TRIGGER trg_conversation_members_so_equipa
BEFORE INSERT OR UPDATE OF user_id ON public.conversation_members
FOR EACH ROW EXECUTE FUNCTION public.validar_membro_de_grupo();

-- --------------------------------------------------------------- 5. ACESSOS
-- Quem cria conversas é a gestão. As conversas directas nascem dentro de
-- funções `SECURITY DEFINER`, que não passam por estas políticas.
DROP POLICY IF EXISTS conversations_insert ON public.conversations;
CREATE POLICY conversations_insert ON public.conversations
  FOR INSERT TO authenticated
  WITH CHECK (public.is_manager() AND conversations.created_by = auth.uid());

-- Só a gestão acrescenta participantes. Antes, qualquer membro podia meter
-- quem quisesse dentro de uma conversa — foi por aí que o cliente acabou num
-- grupo de três.
DROP POLICY IF EXISTS conversation_members_insert ON public.conversation_members;
CREATE POLICY conversation_members_insert ON public.conversation_members
  FOR INSERT TO authenticated
  WITH CHECK (public.is_manager());

-- ------------------------------- 6. CONVERSAS ANTIGAS: GRUPO → PRIVADO
-- Um grupo criado por um cliente passa a conversa directa com o gestor que
-- já lá estava. As mensagens ficam: muda o `type`, saem os restantes membros.
DO $$
DECLARE
  r         record;
  v_cliente uuid;
  v_gestor  uuid;
BEGIN
  FOR r IN
    SELECT c.id, c.created_by
    FROM public.conversations c
    JOIN public.profiles p ON p.id = c.created_by
    WHERE c.type = 'group' AND p.role = 'customer'::public.user_role
  LOOP
    v_cliente := r.created_by;

    SELECT m.user_id INTO v_gestor
    FROM public.conversation_members m
    JOIN public.profiles p ON p.id = m.user_id
    WHERE m.conversation_id = r.id AND p.role = 'manager'::public.user_role
    LIMIT 1;

    IF v_gestor IS NULL THEN
      SELECT p.id INTO v_gestor
      FROM public.profiles p
      WHERE p.role = 'manager'::public.user_role AND p.is_active
      ORDER BY p.created_at
      LIMIT 1;
    END IF;

    -- Sem gestor não há para onde converter: deixa-se como está e a gestão
    -- resolve à mão.
    CONTINUE WHEN v_gestor IS NULL;

    DELETE FROM public.conversation_members m
    WHERE m.conversation_id = r.id
      AND m.user_id NOT IN (v_cliente, v_gestor);

    -- Primeiro deixa de ser grupo; só depois volta a entrar o cliente. Ao
    -- contrário, o gatilho da secção 4 recusava-o — e com razão.
    UPDATE public.conversations
    SET type = 'direct', title = NULL
    WHERE id = r.id;

    INSERT INTO public.conversation_members (conversation_id, user_id, role)
    VALUES (r.id, v_cliente, 'member'), (r.id, v_gestor, 'admin')
    ON CONFLICT (conversation_id, user_id) DO NOTHING;

    DELETE FROM public.groups g WHERE g.conversation_id = r.id;
  END LOOP;
END $$;

-- ------------------------------------------------------------ 7. PERMISSÕES
GRANT EXECUTE ON FUNCTION public.e_membro_equipa(uuid)                   TO authenticated;
GRANT EXECUTE ON FUNCTION public.abrir_conversa_equipa()                 TO authenticated;
GRANT EXECUTE ON FUNCTION public.criar_grupo_equipa(text, uuid[])        TO authenticated;
GRANT EXECUTE ON FUNCTION public.adicionar_membro_grupo(uuid, uuid)      TO authenticated;
GRANT EXECUTE ON FUNCTION public.remover_membro_grupo(uuid, uuid)        TO authenticated;


-- ###########################################################################
-- ##  DISPONIBILIDADE VISÍVEL A QUEM NÃO TEM CONTA
-- ###########################################################################

-- =============================================================================
--  0012 — DISPONIBILIDADE VISÍVEL A QUEM NÃO TEM CONTA
-- =============================================================================
--  O QUE ESTAVA MAL
--    `inventory` só é legível por contas autenticadas (é a política certa: o
--    stock é informação da empresa). Mas a loja usava exactamente essa leitura
--    para decidir se mostrava «Esgotado». Resultado: um visitante — a maioria
--    de quem entra no catálogo — nunca via o produto esgotado e, na página do
--    produto, ficava sem o formulário de reserva. O aviso de rutura só existia
--    para quem já tinha sessão.
--
--  O QUE PASSA A ACONTECER
--    `stock_produtos(uuid[])` devolve, por produto, as unidades disponíveis
--    (quantidade menos reservado), em bloco e numa só chamada:
--      · número  → há inventário registado; é este o valor a mostrar;
--      · NULL    → não há linha de inventário (produto sem controlo de stock),
--                  que é diferente de zero — zero quer dizer esgotado.
--    `SECURITY DEFINER` para poder ler `inventory` mesmo sem sessão; expõe
--    apenas o número por produto, nunca o resto da tabela.
--
--  Idempotente. Pode correr mais do que uma vez.
-- =============================================================================

CREATE OR REPLACE FUNCTION public.stock_produtos(p_ids uuid[])
RETURNS TABLE (product_id uuid, disponivel int)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  -- `LEFT JOIN` para os produtos sem inventário aparecerem com NULL em vez
  -- de desaparecerem da resposta (o chamador distingue «sem controlo» de
  -- «esgotado»).
  SELECT t.pid AS product_id,
         CASE
           WHEN i.product_id IS NULL THEN NULL
           ELSE GREATEST(0, i.quantity - i.reserved_quantity)
         END AS disponivel
  FROM unnest(COALESCE(p_ids, '{}'::uuid[])) AS t(pid)
  LEFT JOIN public.inventory i ON i.product_id = t.pid;
$$;

-- ------------------------------------------------------------ PERMISSÕES
-- A loja pública é servida a `anon`; sem este GRANT o catálogo continuaria
-- cego para visitantes.
GRANT EXECUTE ON FUNCTION public.stock_produtos(uuid[]) TO anon, authenticated;


-- ###########################################################################
-- ##  PERFIS: VENDEDOR DE LOJA, ELIMINAÇÃO DE PRODUTOS E FEED
-- ###########################################################################

-- =============================================================================
--  INUKA ANGOLA — PERFIS, VENDEDOR DE LOJA, ELIMINAÇÃO DE PRODUTOS E FEED
-- =============================================================================
--  Esta migração fecha a separação de perfis. Cada um passa a ter exactamente
--  as competências que lhe pertencem:
--
--    manager       — tudo: catálogo, stock, encomendas, clientes, colaboradores,
--                    conteúdos, formação, relatórios, definições e designer.
--    seller        — colaborador/revendedor: carteira de clientes, vendas com
--                    comissão, formação e comunicados. NÃO mexe em stock.
--    store_seller  — vendedor de loja (novo): stock da sua província, vendas ao
--                    balcão e encomendas para preparar/entregar. Sem carteira
--                    de clientes e sem comissões.
--    customer      — compra, reserva, favoritos, feed de notícias e conversa
--                    privada com a gestão.
--
--  Também aqui:
--    • um produto pode ser eliminado mesmo tendo histórico. As referências em
--      encomendas, vendas, reservas e pedidos de desconto passam a ficar sem
--      produto (ON DELETE SET NULL) mas guardam nome/preço — o histórico não
--      se perde. A interface avisa antes de confirmar.
--    • o feed de notícias do cliente passa a mostrar também os comunicados da
--      gestão (antes eram só para colaboradores).
--
--  Idempotente: pode ser executado mais do que uma vez.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. O PAPEL NOVO
-- -----------------------------------------------------------------------------
-- `ADD VALUE` não pode ser usado como valor de enum na MESMA transacção em que
-- é criado. Por isso todas as verificações abaixo comparam `::text` — funcionam
-- na hora e depois de a transacção fechar.
ALTER TYPE public.user_role ADD VALUE IF NOT EXISTS 'store_seller';

-- -----------------------------------------------------------------------------
-- 2. COMPETÊNCIAS
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.is_store_seller()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT public.current_user_role()::text = 'store_seller';
$$;

/** Quem trabalha na empresa: colaborador, vendedor de loja ou gestão. */
CREATE OR REPLACE FUNCTION public.is_staff()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT public.current_user_role()::text IN ('seller', 'store_seller', 'manager');
$$;

/** Stock é da loja: vendedor de loja e gestão. O colaborador de vendas não. */
CREATE OR REPLACE FUNCTION public.can_manage_stock()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT public.current_user_role()::text IN ('store_seller', 'manager');
$$;

/** Vendas ao balcão: as mesmas pessoas que mexem no stock. */
CREATE OR REPLACE FUNCTION public.can_sell_at_store()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT public.current_user_role()::text IN ('store_seller', 'manager');
$$;

GRANT EXECUTE ON FUNCTION public.is_store_seller()   TO authenticated;
GRANT EXECUTE ON FUNCTION public.is_staff()          TO authenticated;
GRANT EXECUTE ON FUNCTION public.can_manage_stock()  TO authenticated;
GRANT EXECUTE ON FUNCTION public.can_sell_at_store() TO authenticated;

-- -----------------------------------------------------------------------------
-- 3. POLÍTICAS POR PERFIL
-- -----------------------------------------------------------------------------

-- 3.1 Catálogo: o vendedor de loja precisa de ver também os produtos desactivados
--     (para conferir stock antes de os reactivar).
DROP POLICY IF EXISTS products_public_read ON public.products;
CREATE POLICY products_public_read ON public.products
  FOR SELECT TO anon, authenticated
  USING (
    -- A administração nacional vê tudo, incluindo inactivos.
    public.is_national()
    OR (
      (
        products.is_active = true
        OR public.is_manager()
        OR public.is_seller()
        OR public.is_store_seller()
      )
      AND (
        auth.uid() IS NULL                      -- visitante: montra pública
        OR products.provincia_id IS NULL        -- produto nacional
        OR products.provincia_id = public.my_province()
      )
    )
  );

DROP POLICY IF EXISTS product_images_public_read ON public.product_images;
CREATE POLICY product_images_public_read ON public.product_images
  FOR SELECT TO anon, authenticated
  USING (
    public.is_manager()
    OR public.is_seller()
    OR public.is_store_seller()
    OR EXISTS (
      SELECT 1 FROM public.products p
      WHERE p.id = product_images.product_id AND p.is_active = true
    )
  );

-- 3.2 Stock: escrita passa a ser da loja (antes era só gestão).
DROP POLICY IF EXISTS inventory_manager_write ON public.inventory;
CREATE POLICY inventory_manager_write ON public.inventory
  FOR ALL TO authenticated
  USING (public.can_manage_stock())
  WITH CHECK (public.can_manage_stock());

DROP POLICY IF EXISTS inventory_movements_read ON public.inventory_movements;
CREATE POLICY inventory_movements_read ON public.inventory_movements
  FOR SELECT TO authenticated
  USING (public.can_manage_stock() OR public.is_seller());

DROP POLICY IF EXISTS inventory_movements_manager_write ON public.inventory_movements;
CREATE POLICY inventory_movements_manager_write ON public.inventory_movements
  FOR ALL TO authenticated
  USING (public.can_manage_stock())
  WITH CHECK (public.can_manage_stock());

-- 3.3 Encomendas: a loja vê o que tem de preparar e entregar.
DROP POLICY IF EXISTS orders_select ON public.orders;
CREATE POLICY orders_select ON public.orders
  FOR SELECT TO authenticated
  USING (
    orders.customer_id = auth.uid()
    OR orders.seller_id = auth.uid()
    OR public.is_manager()
    OR public.is_store_seller()
    OR (public.is_seller() AND public.is_my_customer(orders.customer_id))
  );

DROP POLICY IF EXISTS orders_update_manager_seller ON public.orders;
CREATE POLICY orders_update_manager_seller ON public.orders
  FOR UPDATE TO authenticated
  USING (
    public.is_manager()
    OR public.is_store_seller()
    OR orders.seller_id = auth.uid()
    OR (orders.customer_id = auth.uid() AND orders.status = 'pending')
  )
  WITH CHECK (
    public.is_manager()
    OR public.is_store_seller()
    OR orders.seller_id = auth.uid()
    OR orders.customer_id = auth.uid()
  );

-- 3.4 Reservas: a loja tem de as ver para não vender stock reservado.
DROP POLICY IF EXISTS reservations_select ON public.reservations;
CREATE POLICY reservations_select ON public.reservations
  FOR SELECT TO authenticated
  USING (
    reservations.customer_id = auth.uid()
    OR reservations.seller_id = auth.uid()
    OR public.is_manager()
    OR public.is_store_seller()
    OR (public.is_seller() AND public.is_my_customer(reservations.customer_id))
  );

DROP POLICY IF EXISTS reservation_items_select ON public.reservation_items;
CREATE POLICY reservation_items_select ON public.reservation_items
  FOR SELECT TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.reservations r
      WHERE r.id = reservation_items.reservation_id
        AND (
          r.customer_id = auth.uid()
          OR r.seller_id = auth.uid()
          OR public.is_manager()
          OR public.is_store_seller()
        )
    )
  );

-- -----------------------------------------------------------------------------
-- 4. AJUSTE DE STOCK (loja e gestão)
-- -----------------------------------------------------------------------------
-- Mantém a assinatura da 0005 (com província) para não quebrar chamadas.
CREATE OR REPLACE FUNCTION public.set_product_stock(
  p_product_id   uuid,
  p_quantity     int,
  p_reason       text DEFAULT NULL,
  p_provincia_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_prov uuid := COALESCE(p_provincia_id, public.my_province());
  v_prev int := 0;
  v_nome text;
BEGIN
  IF NOT public.can_manage_stock() THEN
    RAISE EXCEPTION 'Apenas a loja e a gerência podem alterar stock'
      USING ERRCODE = '42501';
  END IF;

  -- O vendedor de loja só mexe na província dele. A gestão segue a regra
  -- provincial que já existia (um gestor provincial não mexe fora da sua).
  IF public.is_manager() THEN
    IF NOT public.can_manage_province(v_prov) THEN
      RAISE EXCEPTION 'Só pode alterar stock da sua província' USING ERRCODE = '42501';
    END IF;
  ELSIF v_prov IS DISTINCT FROM public.my_province() THEN
    RAISE EXCEPTION 'Só pode alterar stock da sua província' USING ERRCODE = '42501';
  END IF;

  IF p_quantity < 0 THEN
    RAISE EXCEPTION 'A quantidade não pode ser negativa';
  END IF;

  SELECT name INTO v_nome FROM public.products WHERE id = p_product_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Produto inexistente';
  END IF;

  SELECT COALESCE(i.quantity, 0) INTO v_prev
  FROM public.inventory i
  WHERE i.product_id = p_product_id
    AND i.provincia_id IS NOT DISTINCT FROM v_prov;

  v_prev := COALESCE(v_prev, 0);

  IF v_prov IS NULL THEN
    INSERT INTO public.inventory (product_id, provincia_id, quantity)
    VALUES (p_product_id, NULL, p_quantity)
    ON CONFLICT (product_id) WHERE provincia_id IS NULL
    DO UPDATE SET quantity = EXCLUDED.quantity, updated_at = now();
  ELSE
    INSERT INTO public.inventory (product_id, provincia_id, quantity)
    VALUES (p_product_id, v_prov, p_quantity)
    ON CONFLICT (product_id, provincia_id) WHERE provincia_id IS NOT NULL
    DO UPDATE SET quantity = EXCLUDED.quantity, updated_at = now();
  END IF;

  INSERT INTO public.inventory_movements (
    product_id, provincia_id, type, quantity, previous_quantity, new_quantity, notes, created_by
  )
  VALUES (
    p_product_id, v_prov, 'adjustment', p_quantity - v_prev, v_prev, p_quantity,
    COALESCE(NULLIF(btrim(p_reason), ''), 'Ajuste manual de stock'), auth.uid()
  );

  RETURN jsonb_build_object(
    'product_id', p_product_id,
    'product_name', v_nome,
    'provincia_id', v_prov,
    'quantity', p_quantity
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.set_product_stock(uuid, int, text, uuid) TO authenticated;

-- -----------------------------------------------------------------------------
-- 5. VENDA AO BALCÃO (POS)
-- -----------------------------------------------------------------------------
-- Uma venda de loja é diferente de uma venda de colaborador:
--   • o preço vem SEMPRE do produto (nunca do browser);
--   • o stock sai no momento (não há reserva nem encomenda pelo meio);
--   • não gera comissão — não é carteira de ninguém.
CREATE OR REPLACE FUNCTION public.registar_venda_loja(
  p_items          jsonb,
  p_payment_method text DEFAULT 'dinheiro',
  p_customer_phone text DEFAULT NULL,
  p_notes          text DEFAULT NULL,
  p_client_ref     text DEFAULT NULL,
  p_provincia_id   uuid DEFAULT NULL,
  p_payment_status public.payment_status DEFAULT 'paid'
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
  v_sale_id   uuid;
  v_ref       text;
  v_existing  public.sales;
  v_telefone  text;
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

  IF p_items IS NULL OR jsonb_typeof(p_items) <> 'array' OR jsonb_array_length(p_items) = 0 THEN
    RAISE EXCEPTION 'Nenhum produto indicado';
  END IF;

  -- Idempotência: um duplo toque no botão não pode cobrar duas vezes.
  IF p_client_ref IS NOT NULL THEN
    SELECT * INTO v_existing
    FROM public.sales s
    WHERE s.seller_id = v_uid AND s.client_ref = p_client_ref;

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
  v_telefone := public.normalize_phone(p_customer_phone);

  INSERT INTO public.sales (
    reference, client_ref, seller_id, total_amount, payment_status,
    payment_method, notes, provincia_id, is_offline, sync_status
  )
  VALUES (
    v_ref, p_client_ref, v_uid, 0, p_payment_status,
    NULLIF(btrim(COALESCE(p_payment_method, '')), ''),
    NULLIF(btrim(COALESCE(p_notes, '')), ''), v_prov, false, 'synced'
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

    SELECT COALESCE(i.quantity, 0) INTO v_stock
    FROM public.inventory i
    WHERE i.product_id = v_prod.id
      AND i.provincia_id IS NOT DISTINCT FROM v_prov
    FOR UPDATE;

    v_stock := COALESCE(v_stock, 0);

    IF v_stock < v_qty THEN
      RAISE EXCEPTION 'Stock insuficiente para «%»: pediu %, existem %',
        v_prod.name, v_qty, v_stock USING ERRCODE = '23514';
    END IF;

    UPDATE public.inventory i
    SET quantity = i.quantity - v_qty,
        updated_at = now()
    WHERE i.product_id = v_prod.id
      AND i.provincia_id IS NOT DISTINCT FROM v_prov;

    INSERT INTO public.inventory_movements (
      product_id, provincia_id, type, quantity, previous_quantity, new_quantity,
      reference, notes, created_by
    )
    VALUES (
      v_prod.id, v_prov, 'out', v_qty, v_stock, v_stock - v_qty,
      v_ref, 'Venda ao balcão', v_uid
    );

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

  -- Telefone do comprador (opcional): guarda-se na nota para a loja poder
  -- contactar sem inventar uma conta que a pessoa não pediu.
  IF v_telefone IS NOT NULL THEN
    UPDATE public.sales
    SET notes = concat_ws(' · ', NULLIF(notes, ''), 'Contacto: ' || v_telefone)
    WHERE id = v_sale_id;
  END IF;

  RETURN jsonb_build_object(
    'sale_id', v_sale_id,
    'reference', v_ref,
    'total', v_total,
    'items', jsonb_array_length(p_items),
    'provincia_id', v_prov
  );
END;
$$;

GRANT EXECUTE ON FUNCTION
  public.registar_venda_loja(jsonb, text, text, text, text, uuid, public.payment_status)
  TO authenticated;

-- -----------------------------------------------------------------------------
-- 5.1 ESTADO DA ENCOMENDA: A LOJA TAMBÉM PREPARA E ENTREGA
-- -----------------------------------------------------------------------------
-- Duas correcções em relação à 0008:
--   • o vendedor de loja passa a poder alterar o estado (é ele que prepara);
--   • o stock é mexido **na província da encomenda**, não em todas. A 0005
--     introduziu inventário por província e a 0008 continuava a actualizar
--     todas as linhas do produto — concluir uma encomenda em Luanda baixava
--     stock no Uíge.
CREATE OR REPLACE FUNCTION public.update_order_status(
  p_order_id uuid,
  p_status   public.order_status,
  p_notes    text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_order public.orders;
  v_item  record;
  v_sou_cliente boolean;
  v_loja  boolean := public.is_store_seller();
  v_alvo  record;
BEGIN
  SELECT * INTO v_order FROM public.orders o WHERE o.id = p_order_id FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Encomenda inexistente';
  END IF;

  IF NOT (
    public.is_manager()
    OR v_loja
    OR v_order.customer_id = auth.uid()
    OR COALESCE(v_order.seller_id = auth.uid(), false)
  ) THEN
    RAISE EXCEPTION 'Sem permissão para alterar esta encomenda' USING ERRCODE = '42501';
  END IF;

  -- A loja só mexe nas encomendas da sua província (ou nas da sede).
  IF v_loja
     AND NOT public.is_manager()
     AND v_order.provincia_id IS NOT NULL
     AND v_order.provincia_id IS DISTINCT FROM public.my_province() THEN
    RAISE EXCEPTION 'Encomenda de outra província' USING ERRCODE = '42501';
  END IF;

  -- O comprador: pode cancelar ou confirmar a recepção. Não é um "gestor da
  -- encomenda" — não lhe compete escolher "em preparação" ou "em entrega".
  v_sou_cliente := COALESCE(v_order.customer_id = auth.uid(), false)
                   AND NOT public.is_manager()
                   AND NOT v_loja
                   AND NOT COALESCE(v_order.seller_id = auth.uid(), false);

  IF v_sou_cliente AND p_status NOT IN ('cancelled', 'completed') THEN
    RAISE EXCEPTION 'O cliente apenas pode cancelar a encomenda ou confirmar a entrega'
      USING ERRCODE = '42501';
  END IF;

  IF v_sou_cliente AND p_status = 'completed'
     AND v_order.status NOT IN ('in_delivery', 'ready_pickup') THEN
    RAISE EXCEPTION 'Ainda não pode confirmar esta entrega' USING ERRCODE = '42501';
  END IF;

  IF v_order.status = 'completed' THEN
    RAISE EXCEPTION 'Encomenda já concluída não pode ser alterada';
  END IF;

  IF p_status = v_order.status THEN
    RETURN jsonb_build_object('order_id', v_order.id, 'status', v_order.status, 'changed', false);
  END IF;

  -- Concluir: converter reserva em saída efetiva de stock.
  --
  -- A linha certa é a da província da encomenda. Se essa província ainda não
  -- tem inventário próprio (a operação antiga só tinha armazém-sede), cai para
  -- a linha da sede — é lá que o `place_order` reservou. Sem esta queda, uma
  -- encomenda antiga concluía sem baixar stock nenhum.
  IF p_status = 'completed' THEN
    FOR v_item IN
      SELECT oi.product_id, oi.quantity FROM public.order_items oi WHERE oi.order_id = v_order.id
    LOOP
      FOR v_alvo IN
        SELECT DISTINCT prov
        FROM unnest(ARRAY[v_order.provincia_id, NULL::uuid]) AS prov
      LOOP
        UPDATE public.inventory i
        SET quantity = GREATEST(i.quantity - v_item.quantity, 0),
            reserved_quantity = GREATEST(i.reserved_quantity - v_item.quantity, 0),
            updated_at = now()
        WHERE i.product_id = v_item.product_id
          AND i.provincia_id IS NOT DISTINCT FROM v_alvo.prov;

        IF FOUND THEN
          INSERT INTO public.inventory_movements (
            product_id, provincia_id, type, quantity, previous_quantity, new_quantity,
            reference, notes, created_by
          )
          SELECT
            v_item.product_id,
            i.provincia_id,
            'out',
            v_item.quantity,
            i.quantity + v_item.quantity,
            i.quantity,
            v_order.reference,
            CASE WHEN v_sou_cliente THEN 'Entrega confirmada pelo cliente'
                 ELSE 'Encomenda concluída' END,
            auth.uid()
          FROM public.inventory i
          WHERE i.product_id = v_item.product_id
            AND i.provincia_id IS NOT DISTINCT FROM v_alvo.prov;

          EXIT;
        END IF;
      END LOOP;
    END LOOP;
  END IF;

  -- Cancelar: libertar a reserva, com a mesma queda para a sede.
  IF p_status = 'cancelled' THEN
    FOR v_item IN
      SELECT oi.product_id, oi.quantity FROM public.order_items oi WHERE oi.order_id = v_order.id
    LOOP
      FOR v_alvo IN
        SELECT DISTINCT prov
        FROM unnest(ARRAY[v_order.provincia_id, NULL::uuid]) AS prov
      LOOP
        UPDATE public.inventory i
        SET reserved_quantity = GREATEST(i.reserved_quantity - v_item.quantity, 0),
            updated_at = now()
        WHERE i.product_id = v_item.product_id
          AND i.provincia_id IS NOT DISTINCT FROM v_alvo.prov;

        IF FOUND THEN
          EXIT;
        END IF;
      END LOOP;
    END LOOP;
  END IF;

  UPDATE public.orders o
  SET status = p_status,
      notes = COALESCE(p_notes, o.notes),
      payment_status = CASE WHEN p_status = 'completed' THEN 'paid'::public.payment_status ELSE o.payment_status END,
      updated_at = now()
  WHERE o.id = v_order.id;

  UPDATE public.order_status_history h
  SET notes = p_notes
  WHERE h.order_id = v_order.id
    AND h.id = (
      SELECT h2.id FROM public.order_status_history h2
      WHERE h2.order_id = v_order.id
      ORDER BY h2.created_at DESC LIMIT 1
    );

  RETURN jsonb_build_object(
    'order_id', v_order.id,
    'status', p_status,
    'changed', true,
    'pelo_cliente', v_sou_cliente
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.update_order_status(uuid, public.order_status, text)
  TO authenticated;

-- -----------------------------------------------------------------------------
-- 6. ELIMINAR PRODUTO — MESMO COM HISTÓRICO
-- -----------------------------------------------------------------------------
-- As quatro tabelas abaixo apontavam para o produto sem ON DELETE. Passam a
-- aceitar NULL e a guardar o nome, para que a encomenda/venda continue legível
-- depois de o produto desaparecer do catálogo.
ALTER TABLE public.order_items       ADD COLUMN IF NOT EXISTS product_name text;
ALTER TABLE public.discount_requests ADD COLUMN IF NOT EXISTS product_name text;

ALTER TABLE public.order_items       ALTER COLUMN product_id DROP NOT NULL;
ALTER TABLE public.sale_items        ALTER COLUMN product_id DROP NOT NULL;
ALTER TABLE public.reservation_items ALTER COLUMN product_id DROP NOT NULL;
ALTER TABLE public.discount_requests ALTER COLUMN product_id DROP NOT NULL;

ALTER TABLE public.order_items       DROP CONSTRAINT IF EXISTS order_items_product_id_fkey;
ALTER TABLE public.order_items
  ADD CONSTRAINT order_items_product_id_fkey
  FOREIGN KEY (product_id) REFERENCES public.products(id) ON DELETE SET NULL;

ALTER TABLE public.sale_items        DROP CONSTRAINT IF EXISTS sale_items_product_id_fkey;
ALTER TABLE public.sale_items
  ADD CONSTRAINT sale_items_product_id_fkey
  FOREIGN KEY (product_id) REFERENCES public.products(id) ON DELETE SET NULL;

ALTER TABLE public.reservation_items DROP CONSTRAINT IF EXISTS reservation_items_product_id_fkey;
ALTER TABLE public.reservation_items
  ADD CONSTRAINT reservation_items_product_id_fkey
  FOREIGN KEY (product_id) REFERENCES public.products(id) ON DELETE SET NULL;

ALTER TABLE public.discount_requests DROP CONSTRAINT IF EXISTS discount_requests_product_id_fkey;
ALTER TABLE public.discount_requests
  ADD CONSTRAINT discount_requests_product_id_fkey
  FOREIGN KEY (product_id) REFERENCES public.products(id) ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS idx_order_items_produto      ON public.order_items (product_id);
CREATE INDEX IF NOT EXISTS idx_sale_items_produto       ON public.sale_items (product_id);
CREATE INDEX IF NOT EXISTS idx_reservation_items_produto ON public.reservation_items (product_id);

/**
 * Impacto da eliminação, para a interface poder avisar antes de confirmar.
 * Não apaga nada.
 */
CREATE OR REPLACE FUNCTION public.impacto_eliminar_produto(p_product_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_nome text;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gerência pode eliminar produtos' USING ERRCODE = '42501';
  END IF;

  SELECT name INTO v_nome FROM public.products WHERE id = p_product_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Produto inexistente';
  END IF;

  RETURN jsonb_build_object(
    'product_id', p_product_id,
    'name', v_nome,
    'order_items', (SELECT count(*) FROM public.order_items WHERE product_id = p_product_id),
    'sale_items', (SELECT count(*) FROM public.sale_items WHERE product_id = p_product_id),
    'reservation_items', (SELECT count(*) FROM public.reservation_items WHERE product_id = p_product_id),
    'discount_requests', (SELECT count(*) FROM public.discount_requests WHERE product_id = p_product_id),
    'images', (SELECT count(*) FROM public.product_images WHERE product_id = p_product_id),
    'favorites', (SELECT count(*) FROM public.favorites WHERE product_id = p_product_id)
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.impacto_eliminar_produto(uuid) TO authenticated;

/**
 * Elimina o produto a todo o custo. Só a gestão, e só depois de a interface
 * avisar. O histórico de encomendas/vendas fica com o nome e o preço, sem o
 * produto — é o que permite apagar um artigo que já foi vendido.
 */
CREATE OR REPLACE FUNCTION public.eliminar_produto(p_product_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_prod public.products;
  v_impacto jsonb;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gerência pode eliminar produtos' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_prod FROM public.products WHERE id = p_product_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Produto inexistente';
  END IF;

  v_impacto := jsonb_build_object(
    'order_items', (SELECT count(*) FROM public.order_items WHERE product_id = p_product_id),
    'sale_items', (SELECT count(*) FROM public.sale_items WHERE product_id = p_product_id),
    'reservation_items', (SELECT count(*) FROM public.reservation_items WHERE product_id = p_product_id),
    'discount_requests', (SELECT count(*) FROM public.discount_requests WHERE product_id = p_product_id)
  );

  -- Nome e preço ficam no registo histórico antes de o produto desaparecer.
  UPDATE public.order_items
  SET product_name = COALESCE(NULLIF(product_name, ''), v_prod.name)
  WHERE product_id = p_product_id;

  UPDATE public.sale_items
  SET product_snapshot = product_snapshot || jsonb_build_object(
    'name', v_prod.name,
    'sku', v_prod.sku,
    'official_price', v_prod.official_price
  )
  WHERE product_id = p_product_id
    AND NOT (product_snapshot ? 'name');

  UPDATE public.discount_requests
  SET product_name = COALESCE(NULLIF(product_name, ''), v_prod.name)
  WHERE product_id = p_product_id;

  INSERT INTO public.audit_logs (user_id, action, entity, entity_id, old_data)
  VALUES (
    auth.uid(), 'eliminar_produto', 'products', p_product_id,
    jsonb_build_object(
      'name', v_prod.name,
      'sku', v_prod.sku,
      'official_price', v_prod.official_price,
      'impacto', v_impacto
    )
  );

  -- As imagens, o stock, os movimentos, os favoritos, o carrinho e as
  -- associações a conteúdos caem por ON DELETE CASCADE.
  DELETE FROM public.products WHERE id = p_product_id;

  RETURN jsonb_build_object(
    'product_id', p_product_id,
    'name', v_prod.name,
    'impacto', v_impacto
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.eliminar_produto(uuid) TO authenticated;

-- -----------------------------------------------------------------------------
-- 7. FEED DE NOTÍCIAS DO CLIENTE
-- -----------------------------------------------------------------------------
-- O cliente passa a ver os comunicados da gestão no feed. A formação continua
-- interna (é conteúdo de colaborador), e um visitante sem sessão continua a
-- ver apenas testemunhos e promoções dentro das datas.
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
          AND (
            c.kind IN ('testemunho', 'promocao', 'comunicado')
            OR public.is_seller()
          )
          AND (
            auth.uid() IS NOT NULL
            OR (
              c.kind IN ('testemunho', 'promocao')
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

DROP POLICY IF EXISTS content_items_read ON public.content_items;
CREATE POLICY content_items_read ON public.content_items
  FOR SELECT TO authenticated
  USING (
    public.is_manager()
    OR (
      status = 'publicado'
      AND public.can_see_province(provincia_id)
      AND (
        kind IN ('testemunho', 'promocao', 'comunicado')
        OR public.is_seller()
      )
    )
  );

-- Reescrita da função do feed com a mesma regra de visibilidade. O corpo é o
-- da 0007; a única diferença é `comunicado` entrar na lista do cliente.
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
          AND (
            c.kind IN ('testemunho', 'promocao', 'comunicado')
            OR public.is_seller()
          )
          AND (
            auth.uid() IS NOT NULL
            OR (
              c.kind IN ('testemunho', 'promocao')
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

/**
 * Comentários de um conteúdo, com o nome de quem escreveu.
 *
 * `content_comments.user_id` aponta para `auth.users`, não para `profiles` —
 * o PostgREST não consegue embutir o nome. Esta função resolve isso numa só
 * chamada e respeita a visibilidade do conteúdo.
 */
CREATE OR REPLACE FUNCTION public.conteudo_comentarios(p_item_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_out jsonb;
BEGIN
  IF auth.uid() IS NULL OR NOT public.pode_ver_conteudo(p_item_id) THEN
    RETURN '[]'::jsonb;
  END IF;

  SELECT coalesce(jsonb_agg(linha ORDER BY criado), '[]'::jsonb)
  INTO v_out
  FROM (
    SELECT
      jsonb_build_object(
        'id',         c.id,
        'body',       c.body,
        'created_at', c.created_at,
        'autor',      COALESCE(NULLIF(p.full_name, ''), 'Cliente'),
        'eu',         c.user_id = auth.uid()
      ) AS linha,
      c.created_at AS criado
    FROM public.content_comments c
    LEFT JOIN public.profiles p ON p.id = c.user_id
    WHERE c.item_id = p_item_id
      AND NOT c.is_hidden
    ORDER BY c.created_at ASC
    LIMIT 100
  ) t;

  RETURN v_out;
END;
$$;

GRANT EXECUTE ON FUNCTION public.conteudo_comentarios(uuid) TO authenticated;

-- -----------------------------------------------------------------------------
-- 8. COMISSÕES: O VENDEDOR DE LOJA NÃO GANHA COMISSÃO
-- -----------------------------------------------------------------------------
-- A venda ao balcão não é uma venda de carteira: o colaborador não trouxe o
-- cliente nem acompanhou a compra. A taxa efectiva passa a ser 0 para este
-- papel, o que faz o gatilho `fill_commission` gravar uma comissão de 0 em vez
-- de 10% da empresa. `seller_profiles` continua a ser só de quem vende por
-- carteira — o vendedor de loja não tem linha lá.
CREATE OR REPLACE FUNCTION public.taxa_comissao_efetiva(p_seller uuid DEFAULT auth.uid())
RETURNS numeric
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT CASE
    WHEN (SELECT p.role::text FROM public.profiles p WHERE p.id = p_seller) = 'store_seller'
      THEN 0::numeric
    ELSE COALESCE(
      (SELECT sp.commission_rate FROM public.seller_profiles sp WHERE sp.id = p_seller),
      public.taxa_comissao_global()
    )
  END;
$$;

-- A interface mostra a taxa; para a loja a resposta tem de dizer 0 e porquê.
CREATE OR REPLACE FUNCTION public.taxa_comissao_de(p_seller uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_global  numeric := public.taxa_comissao_global();
  v_pessoal numeric;
  v_efetiva numeric;
  v_papel   text;
BEGIN
  IF NOT public.is_manager() AND p_seller IS DISTINCT FROM auth.uid() THEN
    RAISE EXCEPTION 'Sem permissão para ver a taxa de outra pessoa' USING ERRCODE = '42501';
  END IF;

  SELECT p.role::text INTO v_papel FROM public.profiles p WHERE p.id = p_seller;

  IF v_papel = 'store_seller' THEN
    RETURN jsonb_build_object(
      'global',  v_global,
      'pessoal', NULL,
      'efetiva', 0,
      'origem',  'loja'
    );
  END IF;

  SELECT sp.commission_rate INTO v_pessoal
  FROM public.seller_profiles sp WHERE sp.id = p_seller;

  v_efetiva := COALESCE(v_pessoal, v_global);

  RETURN jsonb_build_object(
    'global',  v_global,
    'pessoal', v_pessoal,
    'efetiva', v_efetiva,
    'origem',  CASE WHEN v_pessoal IS NULL THEN 'empresa' ELSE 'pessoal' END
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.taxa_comissao_efetiva(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.taxa_comissao_de(uuid)      TO authenticated;


-- ###########################################################################
-- ##  ELIMINAR PRODUTO COM O HISTÓRICO (MODO FORÇADO)
-- ###########################################################################

-- =============================================================================
--  0014 — ELIMINAR PRODUTO A SÉRIO (COM O HISTÓRICO)
-- =============================================================================
--  O QUE ESTAVA MAL
--    A 0013 deixou eliminar um produto que já estava em encomendas e vendas: as
--    linhas ficavam com o nome e o preço e perdiam a ligação ao catálogo. Isso
--    é o correcto para um produto real que sai de linha — o histórico não pode
--    desaparecer.
--
--    Mas há outro caso: produtos de demonstração, testes e encomendas feitas
--    para experimentar. Aí o histórico também é fictício e não deve continuar a
--    contar nos relatórios. O gestor ficava com um produto apagado e linhas
--    órfãs a somar dinheiro que nunca existiu.
--
--  O QUE PASSA A ACONTECER
--    `eliminar_produto(id, forcar)` ganha um segundo argumento:
--      · forcar = false (por omissão) → comportamento da 0013. As encomendas e
--        vendas ficam com o nome e o preço; o produto sai do catálogo.
--      · forcar = true → apaga também as linhas de encomenda, venda, reserva e
--        pedido de desconto desse produto. Os registos que ficarem SEM linhas
--        (encomenda/venda/reserva feita só com este produto) são apagados, e os
--        totais dos que sobrevivem são recalculados a partir das linhas que
--        restam. Nada fica a somar dinheiro que não existe.
--
--    `impacto_eliminar_produto` passa a dizer quantos registos inteiros
--    desapareceriam no modo forçado, para o aviso ser honesto.
--
--    Continua a ser só da gerência, e cada eliminação fica em `audit_logs` com
--    a contagem do que foi apagado.
--
--  Idempotente: pode ser executado mais do que uma vez.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. IMPACTO — quantas linhas e quantos registos inteiros
-- -----------------------------------------------------------------------------
-- `encomendas_apagadas` / `vendas_apagadas` / `reservas_apagadas` contam os
-- registos que só existem por causa deste produto. É o que o modo forçado
-- remove por completo; o resto fica com as linhas todas retiradas.
CREATE OR REPLACE FUNCTION public.impacto_eliminar_produto(p_product_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_nome text;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gerência pode eliminar produtos' USING ERRCODE = '42501';
  END IF;

  SELECT name INTO v_nome FROM public.products WHERE id = p_product_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Produto inexistente';
  END IF;

  RETURN jsonb_build_object(
    'product_id', p_product_id,
    'name', v_nome,
    'order_items', (SELECT count(*) FROM public.order_items WHERE product_id = p_product_id),
    'sale_items', (SELECT count(*) FROM public.sale_items WHERE product_id = p_product_id),
    'reservation_items', (SELECT count(*) FROM public.reservation_items WHERE product_id = p_product_id),
    'discount_requests', (SELECT count(*) FROM public.discount_requests WHERE product_id = p_product_id),
    'images', (SELECT count(*) FROM public.product_images WHERE product_id = p_product_id),
    'favorites', (SELECT count(*) FROM public.favorites WHERE product_id = p_product_id),

    -- Registos que ficariam vazios (só têm este produto).
    'orders_emptied', (
      SELECT count(*) FROM public.orders o
      WHERE EXISTS (
        SELECT 1 FROM public.order_items oi
        WHERE oi.order_id = o.id AND oi.product_id = p_product_id
      )
      AND NOT EXISTS (
        SELECT 1 FROM public.order_items oi
        WHERE oi.order_id = o.id AND oi.product_id <> p_product_id
      )
    ),
    'sales_emptied', (
      SELECT count(*) FROM public.sales s
      WHERE EXISTS (
        SELECT 1 FROM public.sale_items si
        WHERE si.sale_id = s.id AND si.product_id = p_product_id
      )
      AND NOT EXISTS (
        SELECT 1 FROM public.sale_items si
        WHERE si.sale_id = s.id AND si.product_id <> p_product_id
      )
    ),
    'reservations_emptied', (
      SELECT count(*) FROM public.reservations r
      WHERE EXISTS (
        SELECT 1 FROM public.reservation_items ri
        WHERE ri.reservation_id = r.id AND ri.product_id = p_product_id
      )
      AND NOT EXISTS (
        SELECT 1 FROM public.reservation_items ri
        WHERE ri.reservation_id = r.id AND ri.product_id <> p_product_id
      )
    )
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.impacto_eliminar_produto(uuid) TO authenticated;

-- -----------------------------------------------------------------------------
-- 2. ELIMINAÇÃO — com ou sem histórico
-- -----------------------------------------------------------------------------
-- A assinatura muda (passa a ter dois argumentos), por isso a versão de um só
-- argumento tem de sair: duas funções com o mesmo nome deixavam o PostgREST a
-- responder PGRST203 («função ambígua»). O `DEFAULT false` mantém válidas as
-- chamadas antigas com apenas `p_product_id`.
DROP FUNCTION IF EXISTS public.eliminar_produto(uuid);

CREATE OR REPLACE FUNCTION public.eliminar_produto(
  p_product_id uuid,
  p_forcar boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_prod public.products;
  v_impacto jsonb;
  v_encomendas uuid[];
  v_vendas uuid[];
  v_reservas uuid[];
  v_n_encomendas int := 0;
  v_n_vendas int := 0;
  v_n_reservas int := 0;
  v_n_descontos int := 0;
  v_apagados jsonb;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gerência pode eliminar produtos' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_prod FROM public.products WHERE id = p_product_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Produto inexistente';
  END IF;

  v_impacto := jsonb_build_object(
    'order_items', (SELECT count(*) FROM public.order_items WHERE product_id = p_product_id),
    'sale_items', (SELECT count(*) FROM public.sale_items WHERE product_id = p_product_id),
    'reservation_items', (SELECT count(*) FROM public.reservation_items WHERE product_id = p_product_id),
    'discount_requests', (SELECT count(*) FROM public.discount_requests WHERE product_id = p_product_id)
  );

  -- Nome e preço ficam no registo histórico antes de o produto desaparecer.
  -- Mesmo em modo forçado: se alguma linha sobreviver (outra transacção, uma
  -- cópia de segurança), não fica sem saber de que produto se tratava.
  UPDATE public.order_items
  SET product_name = COALESCE(NULLIF(product_name, ''), v_prod.name)
  WHERE product_id = p_product_id;

  UPDATE public.sale_items
  SET product_snapshot = product_snapshot || jsonb_build_object(
    'name', v_prod.name,
    'sku', v_prod.sku,
    'official_price', v_prod.official_price
  )
  WHERE product_id = p_product_id
    AND NOT (product_snapshot ? 'name');

  UPDATE public.discount_requests
  SET product_name = COALESCE(NULLIF(product_name, ''), v_prod.name)
  WHERE product_id = p_product_id;

  -- ------------------------------------------------------------------ forçar
  IF p_forcar THEN
    -- Guardar os registos tocados antes de apagar as linhas.
    SELECT array_agg(DISTINCT order_id) INTO v_encomendas
    FROM public.order_items WHERE product_id = p_product_id;

    SELECT array_agg(DISTINCT sale_id) INTO v_vendas
    FROM public.sale_items WHERE product_id = p_product_id;

    SELECT array_agg(DISTINCT reservation_id) INTO v_reservas
    FROM public.reservation_items WHERE product_id = p_product_id;

    DELETE FROM public.order_items WHERE product_id = p_product_id;
    DELETE FROM public.sale_items WHERE product_id = p_product_id;
    DELETE FROM public.reservation_items WHERE product_id = p_product_id;

    DELETE FROM public.discount_requests WHERE product_id = p_product_id;
    GET DIAGNOSTICS v_n_descontos = ROW_COUNT;

    -- Encomendas que ficaram sem nenhuma linha: eram só deste produto.
    WITH apagadas AS (
      DELETE FROM public.orders o
      WHERE o.id = ANY (COALESCE(v_encomendas, ARRAY[]::uuid[]))
        AND NOT EXISTS (SELECT 1 FROM public.order_items oi WHERE oi.order_id = o.id)
      RETURNING 1
    )
    SELECT count(*) INTO v_n_encomendas FROM apagadas;

    -- As que sobrevivem ficam com o total certo (sem o produto que saiu).
    UPDATE public.orders o
    SET total_amount = COALESCE(
      (SELECT sum(oi.total_price) FROM public.order_items oi WHERE oi.order_id = o.id),
      0
    )
    WHERE o.id = ANY (COALESCE(v_encomendas, ARRAY[]::uuid[]));

    WITH apagadas AS (
      DELETE FROM public.sales s
      WHERE s.id = ANY (COALESCE(v_vendas, ARRAY[]::uuid[]))
        AND NOT EXISTS (SELECT 1 FROM public.sale_items si WHERE si.sale_id = s.id)
      RETURNING 1
    )
    SELECT count(*) INTO v_n_vendas FROM apagadas;

    UPDATE public.sales s
    SET total_amount = COALESCE(
      (SELECT sum(si.total_price) FROM public.sale_items si WHERE si.sale_id = s.id),
      0
    )
    WHERE s.id = ANY (COALESCE(v_vendas, ARRAY[]::uuid[]));

    WITH apagadas AS (
      DELETE FROM public.reservations r
      WHERE r.id = ANY (COALESCE(v_reservas, ARRAY[]::uuid[]))
        AND NOT EXISTS (SELECT 1 FROM public.reservation_items ri WHERE ri.reservation_id = r.id)
      RETURNING 1
    )
    SELECT count(*) INTO v_n_reservas FROM apagadas;
  END IF;

  v_apagados := jsonb_build_object(
    'encomendas', v_n_encomendas,
    'vendas', v_n_vendas,
    'reservas', v_n_reservas,
    'pedidos_desconto', v_n_descontos,
    'linhas_encomenda', COALESCE((v_impacto ->> 'order_items')::int, 0),
    'linhas_venda', COALESCE((v_impacto ->> 'sale_items')::int, 0),
    'linhas_reserva', COALESCE((v_impacto ->> 'reservation_items')::int, 0)
  );

  INSERT INTO public.audit_logs (user_id, action, entity, entity_id, old_data)
  VALUES (
    auth.uid(),
    CASE WHEN p_forcar THEN 'eliminar_produto_forcado' ELSE 'eliminar_produto' END,
    'products',
    p_product_id,
    jsonb_build_object(
      'name', v_prod.name,
      'sku', v_prod.sku,
      'official_price', v_prod.official_price,
      'forcado', p_forcar,
      'impacto', v_impacto,
      'apagados', v_apagados
    )
  );

  -- As imagens, o stock, os movimentos, os favoritos, o carrinho e as
  -- associações a conteúdos caem por ON DELETE CASCADE.
  DELETE FROM public.products WHERE id = p_product_id;

  RETURN jsonb_build_object(
    'product_id', p_product_id,
    'name', v_prod.name,
    'forcado', p_forcar,
    'impacto', v_impacto,
    'apagados', v_apagados
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.eliminar_produto(uuid, boolean) TO authenticated;


-- ###########################################################################
-- ##  PROMOÇÕES POR PROVÍNCIA, COMISSÕES E LEVANTAMENTOS
-- ###########################################################################

-- =============================================================================
--  0015 — PROMOÇÕES POR PROVÍNCIA, COMISSÕES E LEVANTAMENTOS
-- =============================================================================
--  Três coisas que a plataforma prometia e não tinha:
--
--   1. PROMOÇÕES COM ÂMBITO. Até aqui a única promoção era
--      `products.promotional_price`, igual em todo o país. Passa a haver
--      campanhas com províncias, período de validade e produtos escolhidos.
--      O preço que o cliente paga sai de `preco_efetivo()` — uma regra só,
--      usada pela loja e por `place_order`.
--
--   2. ENTREGA «POR DEFINIR». A entrega é gratuita no Uíge. Nas outras
--      províncias não se inventa uma taxa: `taxa_entrega()` devolve NULL e a
--      encomenda fica com a taxa pendente, à espera que a gerência a defina.
--
--   3. LEVANTAMENTO DE COMISSÕES. O colaborador passa a pedir o dinheiro
--      (XPRESS ou transferência) e a gestão aprova, processa e paga. O saldo
--      nunca é um número guardado: é sempre calculado a partir das comissões
--      menos o que já foi pago e o que está reservado num pedido em curso.
--
--  O QUE NÃO SE TOCA
--   - `sale_commissions` e `commission_payouts` continuam a ser o livro de
--     comissões e de pagamentos. Os levantamentos são pedidos; o pagamento
--     continua a ser um `commission_payouts`. Não há dois livros.
--   - A taxa de 10% continua a vir de `taxa_comissao_efetiva()`.
--
--  Idempotente. Pode correr mais do que uma vez.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. TIPOS
-- -----------------------------------------------------------------------------
-- Tipo novo (CREATE TYPE), não um valor acrescentado a um enum existente:
-- assim pode ser usado já nesta migração, na mesma transacção.
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'levantamento_status') THEN
    CREATE TYPE public.levantamento_status AS ENUM (
      'pendente', 'aprovado', 'em_processamento', 'pago', 'rejeitado'
    );
  END IF;
END $$;

-- -----------------------------------------------------------------------------
-- 2. PROMOÇÕES
-- -----------------------------------------------------------------------------
-- `tipo='percentagem'` desconta `valor` por cento do preço base;
-- `tipo='preco'` fixa o preço final. Em ambos os casos o preço nunca sobe:
-- `preco_efetivo()` fica com o menor dos dois.
CREATE TABLE IF NOT EXISTS public.promocoes (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  nome        text NOT NULL,
  descricao   text,
  tipo        text NOT NULL DEFAULT 'percentagem',
  valor       numeric(12,2) NOT NULL CHECK (valor >= 0),
  starts_at   timestamptz NOT NULL DEFAULT now(),
  ends_at     timestamptz,
  ativo       boolean NOT NULL DEFAULT true,
  created_by  uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at  timestamptz NOT NULL DEFAULT now(),
  updated_at  timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT promocoes_nome_nao_vazio CHECK (length(btrim(nome)) > 0),
  CONSTRAINT promocoes_tipo_valido CHECK (tipo IN ('percentagem', 'preco')),
  CONSTRAINT promocoes_percentagem_valida CHECK (tipo <> 'percentagem' OR valor <= 100),
  CONSTRAINT promocoes_periodo_valido CHECK (ends_at IS NULL OR ends_at > starts_at)
);

COMMENT ON TABLE public.promocoes IS
  'Campanha promocional com âmbito de províncias e produtos. Sem linhas em promocao_provincias vale no país inteiro; sem linhas em promocao_produtos vale para todo o catálogo.';

-- Âmbito geográfico. Vazio = nacional.
CREATE TABLE IF NOT EXISTS public.promocao_provincias (
  promocao_id  uuid NOT NULL REFERENCES public.promocoes(id) ON DELETE CASCADE,
  provincia_id uuid NOT NULL REFERENCES public.provincias(id) ON DELETE CASCADE,
  PRIMARY KEY (promocao_id, provincia_id)
);

-- Âmbito de catálogo. Vazio = todos os produtos.
CREATE TABLE IF NOT EXISTS public.promocao_produtos (
  promocao_id uuid NOT NULL REFERENCES public.promocoes(id) ON DELETE CASCADE,
  product_id  uuid NOT NULL REFERENCES public.products(id) ON DELETE CASCADE,
  PRIMARY KEY (promocao_id, product_id)
);

CREATE INDEX IF NOT EXISTS idx_promocoes_vigencia ON public.promocoes (ativo, starts_at, ends_at);
CREATE INDEX IF NOT EXISTS idx_promocao_provincias_prov ON public.promocao_provincias (provincia_id);
CREATE INDEX IF NOT EXISTS idx_promocao_produtos_prod ON public.promocao_produtos (product_id);

-- -----------------------------------------------------------------------------
-- 3. PREÇO EFECTIVO — A REGRA ÚNICA
-- -----------------------------------------------------------------------------
-- Devolve a promoção que dá o melhor preço a este produto nesta província.
-- `NULL` quando não há campanha aplicável.
--
--   base  = COALESCE(promotional_price, official_price)
--   promo = percentagem → base × (1 − valor/100)  |  preço → valor
--   final = LEAST(base, promo)
--
-- `p_provincia` NULL (visitante sem província) só apanha campanhas nacionais:
-- mostrar o preço de uma província a quem não está nela seria publicidade
-- enganosa.
CREATE OR REPLACE FUNCTION public.promocao_do_produto(
  p_product   uuid,
  p_provincia uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  WITH base AS (
    SELECT COALESCE(pr.promotional_price, pr.official_price)::numeric AS preco
    FROM public.products pr
    WHERE pr.id = p_product
  ),
  candidatas AS (
    SELECT po.id,
           po.nome,
           po.tipo,
           po.valor,
           CASE
             WHEN po.tipo = 'percentagem' THEN round(b.preco * (1 - po.valor / 100.0), 2)
             ELSE po.valor
           END AS preco_promo
    FROM public.promocoes po
    CROSS JOIN base b
    WHERE po.ativo
      AND po.starts_at <= now()
      AND (po.ends_at IS NULL OR po.ends_at >= now())
      -- Província: campanha nacional (sem linhas) ou que inclua a do cliente.
      AND (
        NOT EXISTS (SELECT 1 FROM public.promocao_provincias pp WHERE pp.promocao_id = po.id)
        OR (p_provincia IS NOT NULL AND EXISTS (
              SELECT 1 FROM public.promocao_provincias pp
              WHERE pp.promocao_id = po.id AND pp.provincia_id = p_provincia))
      )
      -- Catálogo: campanha de todo o catálogo (sem linhas) ou com este produto.
      AND (
        NOT EXISTS (SELECT 1 FROM public.promocao_produtos ppr WHERE ppr.promocao_id = po.id)
        OR EXISTS (SELECT 1 FROM public.promocao_produtos ppr
                   WHERE ppr.promocao_id = po.id AND ppr.product_id = p_product)
      )
  )
  SELECT jsonb_build_object(
           'promocao_id',  c.id,
           'nome',         c.nome,
           'tipo',         c.tipo,
           'valor',        c.valor,
           'preco_base',   b.preco,
           'preco_final',  GREATEST(LEAST(b.preco, c.preco_promo), 0)
         )
  FROM candidatas c
  CROSS JOIN base b
  WHERE c.preco_promo < b.preco          -- uma promoção nunca aumenta o preço
  ORDER BY GREATEST(c.preco_promo, 0) ASC, c.id
  LIMIT 1;
$$;

-- Preço que o cliente paga. É esta a função que `place_order` usa; a loja
-- mostra o mesmo número, por isso não há dois preços em lado nenhum.
CREATE OR REPLACE FUNCTION public.preco_efetivo(
  p_product   uuid,
  p_provincia uuid DEFAULT NULL
)
RETURNS numeric
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT COALESCE(
    (public.promocao_do_produto(p_product, p_provincia) ->> 'preco_final')::numeric,
    (SELECT COALESCE(pr.promotional_price, pr.official_price)::numeric
     FROM public.products pr WHERE pr.id = p_product)
  );
$$;

-- O mesmo preço, mas para uma lista inteira de produtos.
--
-- A montra mostra 24 cartões de uma vez; chamar `preco_efetivo` 24 vezes eram
-- 24 idas ao Supabase por visita. Devolve uma linha por produto pedido, com o
-- preço base ao lado para a loja poder mostrar o risco do desconto.
-- Produtos inexistentes são simplesmente ignorados.
CREATE OR REPLACE FUNCTION public.precos_efetivos(
  p_produtos  uuid[],
  p_provincia uuid DEFAULT NULL
)
RETURNS TABLE (
  product_id    uuid,
  preco_base    numeric,
  preco_final   numeric,
  promocao_id   uuid,
  promocao_nome text
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT pr.id,
         COALESCE(pr.promotional_price, pr.official_price)::numeric AS preco_base,
         public.preco_efetivo(pr.id, p_provincia)                   AS preco_final,
         (public.promocao_do_produto(pr.id, p_provincia) ->> 'promocao_id')::uuid AS promocao_id,
         public.promocao_do_produto(pr.id, p_provincia) ->> 'nome'               AS promocao_nome
  FROM public.products pr
  WHERE pr.id = ANY (COALESCE(p_produtos, ARRAY[]::uuid[]));
$$;
GRANT EXECUTE ON FUNCTION public.precos_efetivos(uuid[], uuid)   TO anon, authenticated;

-- Campanhas a decorrer numa província, para a montra e para o carrinho.
CREATE OR REPLACE FUNCTION public.promocoes_vigentes(p_provincia uuid DEFAULT NULL)
RETURNS TABLE (
  id          uuid,
  nome        text,
  descricao   text,
  tipo        text,
  valor       numeric,
  starts_at   timestamptz,
  ends_at     timestamptz,
  nacional    boolean,
  provincias  text[],
  produtos    int
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT po.id,
         po.nome,
         po.descricao,
         po.tipo,
         po.valor,
         po.starts_at,
         po.ends_at,
         NOT EXISTS (SELECT 1 FROM public.promocao_provincias pp WHERE pp.promocao_id = po.id) AS nacional,
         COALESCE(ARRAY(
           SELECT pr.nome
           FROM public.promocao_provincias pp
           JOIN public.provincias pr ON pr.id = pp.provincia_id
           WHERE pp.promocao_id = po.id
           ORDER BY pr.nome
         ), ARRAY[]::text[]) AS provincias,
         (SELECT COUNT(*)::int FROM public.promocao_produtos ppr WHERE ppr.promocao_id = po.id) AS produtos
  FROM public.promocoes po
  WHERE po.ativo
    AND po.starts_at <= now()
    AND (po.ends_at IS NULL OR po.ends_at >= now())
    AND (
      NOT EXISTS (SELECT 1 FROM public.promocao_provincias pp WHERE pp.promocao_id = po.id)
      OR (p_provincia IS NOT NULL AND EXISTS (
            SELECT 1 FROM public.promocao_provincias pp
            WHERE pp.promocao_id = po.id AND pp.provincia_id = p_provincia))
    )
  ORDER BY po.starts_at DESC;
$$;

-- -----------------------------------------------------------------------------
-- 4. GESTÃO DAS PROMOÇÕES (só gestão)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.criar_promocao(
  p_nome       text,
  p_tipo       text,
  p_valor      numeric,
  p_starts_at  timestamptz DEFAULT NULL,
  p_ends_at    timestamptz DEFAULT NULL,
  p_provincias uuid[]      DEFAULT NULL,
  p_produtos   uuid[]      DEFAULT NULL,
  p_descricao  text        DEFAULT NULL,
  p_ativo      boolean     DEFAULT true
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_id uuid;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão pode criar promoções' USING ERRCODE = '42501';
  END IF;

  IF COALESCE(btrim(p_nome), '') = '' THEN
    RAISE EXCEPTION 'Indique o nome da promoção';
  END IF;

  IF p_tipo NOT IN ('percentagem', 'preco') THEN
    RAISE EXCEPTION 'Tipo de promoção inválido';
  END IF;

  IF p_valor IS NULL OR p_valor < 0 THEN
    RAISE EXCEPTION 'Valor da promoção inválido';
  END IF;

  IF p_tipo = 'percentagem' AND p_valor > 100 THEN
    RAISE EXCEPTION 'O desconto não pode passar dos 100 %%';
  END IF;

  INSERT INTO public.promocoes (nome, descricao, tipo, valor, starts_at, ends_at, ativo, created_by)
  VALUES (
    btrim(p_nome),
    NULLIF(btrim(COALESCE(p_descricao, '')), ''),
    p_tipo,
    p_valor,
    COALESCE(p_starts_at, now()),
    p_ends_at,
    COALESCE(p_ativo, true),
    auth.uid()
  )
  RETURNING id INTO v_id;

  -- Âmbito: sem elementos = nacional / todo o catálogo.
  IF p_provincias IS NOT NULL AND array_length(p_provincias, 1) > 0 THEN
    INSERT INTO public.promocao_provincias (promocao_id, provincia_id)
    SELECT v_id, unnest(p_provincias)
    ON CONFLICT DO NOTHING;
  END IF;

  IF p_produtos IS NOT NULL AND array_length(p_produtos, 1) > 0 THEN
    INSERT INTO public.promocao_produtos (promocao_id, product_id)
    SELECT v_id, unnest(p_produtos)
    ON CONFLICT DO NOTHING;
  END IF;

  RETURN jsonb_build_object('id', v_id, 'nome', btrim(p_nome));
END;
$$;

CREATE OR REPLACE FUNCTION public.actualizar_promocao(
  p_id         uuid,
  p_nome       text        DEFAULT NULL,
  p_tipo       text        DEFAULT NULL,
  p_valor      numeric     DEFAULT NULL,
  p_starts_at  timestamptz DEFAULT NULL,
  p_ends_at    timestamptz DEFAULT NULL,
  p_provincias uuid[]      DEFAULT NULL,
  p_produtos   uuid[]      DEFAULT NULL,
  p_descricao  text        DEFAULT NULL,
  p_ativo      boolean     DEFAULT NULL,
  p_limpar_fim boolean     DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão pode alterar promoções' USING ERRCODE = '42501';
  END IF;

  UPDATE public.promocoes po
  SET nome       = COALESCE(NULLIF(btrim(COALESCE(p_nome, '')), ''), po.nome),
      descricao  = CASE WHEN p_descricao IS NULL THEN po.descricao
                        ELSE NULLIF(btrim(p_descricao), '') END,
      tipo       = COALESCE(p_tipo, po.tipo),
      valor      = COALESCE(p_valor, po.valor),
      starts_at  = COALESCE(p_starts_at, po.starts_at),
      ends_at    = CASE WHEN p_limpar_fim THEN NULL
                        ELSE COALESCE(p_ends_at, po.ends_at) END,
      ativo      = COALESCE(p_ativo, po.ativo),
      updated_at = now()
  WHERE po.id = p_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Promoção inexistente';
  END IF;

  -- Âmbito só muda quando o parâmetro vem: `NULL` = «não mexas».
  IF p_provincias IS NOT NULL THEN
    DELETE FROM public.promocao_provincias WHERE promocao_id = p_id;
    IF array_length(p_provincias, 1) > 0 THEN
      INSERT INTO public.promocao_provincias (promocao_id, provincia_id)
      SELECT p_id, unnest(p_provincias) ON CONFLICT DO NOTHING;
    END IF;
  END IF;

  IF p_produtos IS NOT NULL THEN
    DELETE FROM public.promocao_produtos WHERE promocao_id = p_id;
    IF array_length(p_produtos, 1) > 0 THEN
      INSERT INTO public.promocao_produtos (promocao_id, product_id)
      SELECT p_id, unnest(p_produtos) ON CONFLICT DO NOTHING;
    END IF;
  END IF;

  RETURN jsonb_build_object('id', p_id, 'ok', true);
END;
$$;

CREATE OR REPLACE FUNCTION public.eliminar_promocao(p_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão pode eliminar promoções' USING ERRCODE = '42501';
  END IF;

  DELETE FROM public.promocoes WHERE id = p_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Promoção inexistente';
  END IF;

  RETURN jsonb_build_object('id', p_id, 'eliminada', true);
END;
$$;

-- Lista completa para a gestão (inclui agendadas e desactivadas).
CREATE OR REPLACE FUNCTION public.promocoes_lista()
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT COALESCE(jsonb_agg(linha ORDER BY linha->>'starts_at' DESC), '[]'::jsonb)
  FROM (
    SELECT jsonb_build_object(
             'id',         po.id,
             'nome',       po.nome,
             'descricao',  po.descricao,
             'tipo',       po.tipo,
             'valor',      po.valor,
             'starts_at',  po.starts_at,
             'ends_at',    po.ends_at,
             'ativo',      po.ativo,
             'vigente',    po.ativo AND po.starts_at <= now()
                            AND (po.ends_at IS NULL OR po.ends_at >= now()),
             'nacional',   NOT EXISTS (SELECT 1 FROM public.promocao_provincias pp WHERE pp.promocao_id = po.id),
             'provincia_ids', COALESCE(ARRAY(
                SELECT pp.provincia_id FROM public.promocao_provincias pp WHERE pp.promocao_id = po.id
             ), ARRAY[]::uuid[]),
             'provincias', COALESCE(ARRAY(
                SELECT pr.nome FROM public.promocao_provincias pp
                JOIN public.provincias pr ON pr.id = pp.provincia_id
                WHERE pp.promocao_id = po.id ORDER BY pr.nome
             ), ARRAY[]::text[]),
             'product_ids', COALESCE(ARRAY(
                SELECT ppr.product_id FROM public.promocao_produtos ppr WHERE ppr.promocao_id = po.id
             ), ARRAY[]::uuid[]),
             'produtos',   (SELECT COUNT(*)::int FROM public.promocao_produtos ppr WHERE ppr.promocao_id = po.id)
           ) AS linha
    FROM public.promocoes po
    WHERE public.is_manager()
  ) t;
$$;

-- -----------------------------------------------------------------------------
-- 5. ENTREGA: «POR DEFINIR» FORA DO UÍGE
-- -----------------------------------------------------------------------------
-- A taxa deixa de ter um valor inventado por omissão. Sem configuração, só o
-- Uíge é gratuito; nas outras províncias `taxa_entrega` devolve NULL e a
-- encomenda fica com a taxa pendente.
INSERT INTO public.platform_settings (key, value)
VALUES ('entrega', '{"taxaPadrao": null, "gratis": ["uige"], "nota": null}'::jsonb)
ON CONFLICT (key) DO NOTHING;

ALTER TABLE public.orders
  ADD COLUMN IF NOT EXISTS delivery_fee_pendente boolean NOT NULL DEFAULT false;

COMMENT ON COLUMN public.orders.delivery_fee_pendente IS
  'true = a entrega ainda não tem preço definido (província sem taxa configurada). delivery_fee fica 0 até a gestão a definir.';

CREATE OR REPLACE FUNCTION public.taxa_entrega(p_provincia uuid DEFAULT NULL)
RETURNS numeric
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_def  jsonb;
  v_slug text;
BEGIN
  SELECT value INTO v_def FROM public.platform_settings WHERE key = 'entrega';

  IF v_def IS NULL OR jsonb_typeof(v_def) <> 'object' THEN
    v_def := '{"taxaPadrao": null, "gratis": ["uige"]}'::jsonb;
  END IF;

  IF p_provincia IS NOT NULL THEN
    SELECT pr.slug INTO v_slug FROM public.provincias pr WHERE pr.id = p_provincia;
  END IF;

  -- Província isenta (por omissão, o Uíge): entrega gratuita.
  IF v_slug IS NOT NULL
     AND jsonb_typeof(COALESCE(v_def->'gratis', '[]'::jsonb)) = 'array'
     AND (COALESCE(v_def->'gratis', '[]'::jsonb) @> to_jsonb(v_slug)) THEN
    RETURN 0;
  END IF;

  -- Sem taxa configurada devolve-se NULL — «por definir». Não é 0: zero é
  -- entrega grátis, e oferecer portes fora do Uíge não foi decidido.
  IF jsonb_typeof(v_def->'taxaPadrao') <> 'number' THEN
    RETURN NULL;
  END IF;

  RETURN GREATEST((v_def->>'taxaPadrao')::numeric, 0);
END;
$$;

-- Estado da entrega para quem está a ver (a app do telemóvel usa esta).
CREATE OR REPLACE FUNCTION public.minha_entrega()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_prov uuid := public.my_province();
  v_taxa numeric;
BEGIN
  v_taxa := public.taxa_entrega(v_prov);

  RETURN jsonb_build_object(
    'provincia_id', v_prov,
    'taxa',         v_taxa,
    'gratis',       (v_taxa IS NOT NULL AND v_taxa = 0),
    'por_definir',  (v_taxa IS NULL)
  );
END;
$$;

-- -----------------------------------------------------------------------------
-- 6. LEVANTAMENTOS
-- -----------------------------------------------------------------------------
-- O pedido do colaborador. O pagamento em si continua a ser uma linha em
-- `commission_payouts` — este registo é o pedido, com o seu estado.
CREATE TABLE IF NOT EXISTS public.levantamentos (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  referencia      text UNIQUE,
  seller_id       uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  provincia_id    uuid REFERENCES public.provincias(id) ON DELETE SET NULL,
  valor           numeric(12,2) NOT NULL CHECK (valor > 0),
  metodo          text NOT NULL,
  dados           jsonb NOT NULL DEFAULT '{}'::jsonb,
  estado          public.levantamento_status NOT NULL DEFAULT 'pendente',
  notas           text,
  motivo_rejeicao text,
  payout_id       uuid REFERENCES public.commission_payouts(id) ON DELETE SET NULL,
  solicitado_em   timestamptz NOT NULL DEFAULT now(),
  decidido_por    uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  decidido_em     timestamptz,
  processado_em   timestamptz,
  pago_em         timestamptz,
  created_at      timestamptz NOT NULL DEFAULT now(),
  updated_at      timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT levantamentos_metodo_valido CHECK (metodo IN ('xpress', 'transferencia'))
);

CREATE INDEX IF NOT EXISTS idx_levantamentos_seller ON public.levantamentos (seller_id, solicitado_em DESC);
CREATE INDEX IF NOT EXISTS idx_levantamentos_estado ON public.levantamentos (estado, solicitado_em DESC);
CREATE INDEX IF NOT EXISTS idx_levantamentos_prov   ON public.levantamentos (provincia_id, estado);

-- Sequência das referências `LEV-2026-00001`.
CREATE SEQUENCE IF NOT EXISTS public.levantamento_seq START 1;

-- Dados de recebimento guardados no perfil do colaborador. Ficam em
-- `seller_profiles`, que já só é legível pelo próprio ou pela gestão — é o
-- sítio certo para dados bancários, e não uma tabela nova com RLS nova.
ALTER TABLE public.seller_profiles
  ADD COLUMN IF NOT EXISTS xpress_dados jsonb,
  ADD COLUMN IF NOT EXISTS banco_dados  jsonb;

-- ---------------------------------------------------------------- 6.1 SALDO
-- O saldo nunca é guardado: é sempre recalculado. Um número guardado fica
-- errado no dia em que uma venda é cancelada ou uma comissão muda.
--
--   ganho     = comissões de vendas CONCLUÍDAS e PAGAS
--   pendente  = comissões de vendas ainda não pagas (não levantáveis)
--   pago      = soma dos pagamentos já feitos (`commission_payouts`)
--   reservado = pedidos em curso (pendente/aprovado/em_processamento)
--   disponível = ganho − pago − reservado
--
-- VENDA = PRODUTO. Uma operação com três produtos são **três** vendas: o
-- colaborador recebe 10 % de cada produto, e o desbloqueio conta produtos e
-- não registos. `vendas_registadas` devolve o número de operações, para quem
-- quiser ver as duas leituras.
CREATE OR REPLACE FUNCTION public.levantamento_resumo(p_seller uuid DEFAULT auth.uid())
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_minimo     int := 5;
  v_vendas     int;
  v_operacoes  int;
  v_ganho      numeric(12,2);
  v_pendente   numeric(12,2);
  v_pago       numeric(12,2);
  v_reservado  numeric(12,2);
  v_disponivel numeric(12,2);
  v_cfg        jsonb;
BEGIN
  IF p_seller IS DISTINCT FROM auth.uid() AND NOT public.is_manager() THEN
    RAISE EXCEPTION 'Sem permissão para ver o saldo de outra pessoa' USING ERRCODE = '42501';
  END IF;

  SELECT value INTO v_cfg FROM public.platform_settings WHERE key = 'levantamento';
  IF v_cfg IS NOT NULL AND jsonb_typeof(v_cfg->'vendas_minimas') = 'number' THEN
    v_minimo := GREATEST((v_cfg->>'vendas_minimas')::int, 0);
  END IF;

  -- Vendas confirmadas e pagas: é o que conta para o desbloqueio.
  -- Cada unidade de produto é uma venda. Uma venda antiga, registada sem linhas
  -- de detalhe, continua a valer 1 — os dados existentes não mudam de leitura.
  SELECT COALESCE(SUM(GREATEST(COALESCE(it.unidades, 0), 1)), 0)::int INTO v_vendas
  FROM public.sales s
  LEFT JOIN LATERAL (
    SELECT SUM(si.quantity)::int AS unidades
    FROM public.sale_items si
    WHERE si.sale_id = s.id
  ) it ON TRUE
  WHERE s.seller_id = p_seller
    AND s.status = 'completed'
    AND s.payment_status = 'paid';

  -- Quantas operações (registos de venda) deram origem a essas vendas.
  SELECT COUNT(*)::int INTO v_operacoes
  FROM public.sales s
  WHERE s.seller_id = p_seller
    AND s.status = 'completed'
    AND s.payment_status = 'paid';

  SELECT COALESCE(SUM(c.amount), 0) INTO v_ganho
  FROM public.sale_commissions c
  JOIN public.sales s ON s.id = c.sale_id
  WHERE c.seller_id = p_seller
    AND c.status <> 'cancelled'
    AND s.status = 'completed'
    AND s.payment_status = 'paid';

  -- Ainda por pagar ao colaborador: vendas por confirmar/pagar, e vendas
  -- canceladas ficam de fora (o gatilho marca-as 'cancelled').
  SELECT COALESCE(SUM(c.amount), 0) INTO v_pendente
  FROM public.sale_commissions c
  JOIN public.sales s ON s.id = c.sale_id
  WHERE c.seller_id = p_seller
    AND c.status <> 'cancelled'
    AND NOT (s.status = 'completed' AND s.payment_status = 'paid');

  SELECT COALESCE(SUM(p.amount), 0) INTO v_pago
  FROM public.commission_payouts p
  WHERE p.seller_id = p_seller;

  SELECT COALESCE(SUM(l.valor), 0) INTO v_reservado
  FROM public.levantamentos l
  WHERE l.seller_id = p_seller
    AND l.estado IN ('pendente', 'aprovado', 'em_processamento');

  v_disponivel := GREATEST(v_ganho - v_pago - v_reservado, 0);

  RETURN jsonb_build_object(
    'seller_id',       p_seller,
    'vendas_pagas',    v_vendas,
    'vendas_registadas', v_operacoes,
    'vendas_minimas',  v_minimo,
    'vendas_faltam',   GREATEST(v_minimo - v_vendas, 0),
    'habilitado',      v_vendas >= v_minimo,
    'comissoes_ganhas',   v_ganho,
    'comissoes_pendentes', v_pendente,
    'total_pago',      v_pago,
    'reservado',       v_reservado,
    'disponivel',      v_disponivel,
    'taxa',            public.taxa_comissao_efetiva(p_seller)
  );
END;
$$;

-- ------------------------------------------------- 6.2 HISTÓRICO DE VENDAS
-- Uma linha por PRODUTO vendido, não por registo de venda. Quem vende um
-- perfume e um creme na mesma operação recebe duas comissões de 10 % e vê duas
-- linhas. Uma venda antiga, sem linhas de detalhe, aparece como uma só linha
-- com o valor total — assim os dados que já existem continuam a fazer sentido.
DROP FUNCTION IF EXISTS public.minhas_comissoes(int);

CREATE OR REPLACE FUNCTION public.minhas_comissoes(p_limite int DEFAULT 100)
RETURNS TABLE (
  sale_id     uuid,
  referencia  text,
  criada_em   timestamptz,
  produto     text,
  quantidade  int,
  total       numeric,
  taxa        numeric,
  comissao    numeric,
  estado      text,
  provincia   text,
  metodo      text
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT s.id,
         s.reference,
         s.created_at,
         COALESCE(NULLIF(it.nome, ''), 'Venda ' || s.reference),
         it.quantidade,
         it.valor,
         c.rate,
         ROUND(it.valor * c.rate, 2),
         CASE
           WHEN c.status = 'cancelled' THEN 'cancelada'
           WHEN s.status = 'cancelled' THEN 'cancelada'
           WHEN s.payment_status <> 'paid' THEN 'pendente'
           WHEN c.status = 'paid' THEN 'paga'
           ELSE 'disponivel'
         END,
         pr.nome,
         s.payment_method
  FROM public.sale_commissions c
  JOIN public.sales s ON s.id = c.sale_id
  LEFT JOIN public.provincias pr ON pr.id = c.provincia_id
  CROSS JOIN LATERAL (
    SELECT COALESCE(NULLIF(si.product_snapshot->>'name', ''), p.name) AS nome,
           si.quantity::int AS quantidade,
           si.total_price   AS valor
    FROM public.sale_items si
    LEFT JOIN public.products p ON p.id = si.product_id
    WHERE si.sale_id = s.id
    UNION ALL
    SELECT NULL::text, 1, s.total_amount
    WHERE NOT EXISTS (SELECT 1 FROM public.sale_items x WHERE x.sale_id = s.id)
  ) it
  WHERE c.seller_id = auth.uid()
  ORDER BY s.created_at DESC, it.nome
  LIMIT GREATEST(COALESCE(p_limite, 100), 1);
$$;

-- ------------------------------------------------------- 6.3 DADOS DE RECEBIMENTO
CREATE OR REPLACE FUNCTION public.dados_recebimento()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_uid uuid := auth.uid();
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'É necessário iniciar sessão' USING ERRCODE = '28000';
  END IF;

  RETURN COALESCE(
    (SELECT jsonb_build_object('xpress', sp.xpress_dados, 'banco', sp.banco_dados)
     FROM public.seller_profiles sp WHERE sp.id = v_uid),
    '{"xpress": null, "banco": null}'::jsonb
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.guardar_dados_recebimento(
  p_metodo text,
  p_dados  jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_uid uuid := auth.uid();
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'É necessário iniciar sessão' USING ERRCODE = '28000';
  END IF;

  IF p_metodo NOT IN ('xpress', 'transferencia') THEN
    RAISE EXCEPTION 'Método de recebimento inválido';
  END IF;

  IF p_dados IS NULL OR jsonb_typeof(p_dados) <> 'object' THEN
    RAISE EXCEPTION 'Dados de recebimento inválidos';
  END IF;

  -- A linha do colaborador pode não existir (vendedor de loja não tem). Só se
  -- cria para quem vende por carteira; os restantes não recebem comissão.
  INSERT INTO public.seller_profiles (id) VALUES (v_uid)
  ON CONFLICT (id) DO NOTHING;

  IF p_metodo = 'xpress' THEN
    UPDATE public.seller_profiles SET xpress_dados = p_dados, updated_at = now() WHERE id = v_uid;
  ELSE
    UPDATE public.seller_profiles SET banco_dados = p_dados, updated_at = now() WHERE id = v_uid;
  END IF;

  RETURN jsonb_build_object('ok', true, 'metodo', p_metodo);
END;
$$;

-- ------------------------------------------------------------ 6.4 PEDIR
CREATE OR REPLACE FUNCTION public.solicitar_levantamento(
  p_valor  numeric,
  p_metodo text,
  p_dados  jsonb DEFAULT NULL,
  p_notas  text  DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_uid       uuid := auth.uid();
  v_resumo    jsonb;
  v_disponivel numeric;
  v_dados     jsonb;
  v_prov      uuid;
  v_id        uuid;
  v_ref       text;
  v_abertos   int;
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

  IF p_metodo NOT IN ('xpress', 'transferencia') THEN
    RAISE EXCEPTION 'Escolha o método de recebimento';
  END IF;

  IF p_valor IS NULL OR p_valor <= 0 THEN
    RAISE EXCEPTION 'Indique um valor válido';
  END IF;

  v_resumo := public.levantamento_resumo(v_uid);

  IF NOT (v_resumo->>'habilitado')::boolean THEN
    RAISE EXCEPTION 'Faltam % vendas confirmadas e pagas para poder levantar',
      (v_resumo->>'vendas_faltam')::int USING ERRCODE = '42501';
  END IF;

  -- Dados: usa os enviados ou, se não vierem, os que estão guardados.
  v_dados := NULLIF(p_dados, 'null'::jsonb);
  IF v_dados IS NULL OR jsonb_typeof(v_dados) <> 'object' OR v_dados = '{}'::jsonb THEN
    SELECT CASE WHEN p_metodo = 'xpress' THEN sp.xpress_dados ELSE sp.banco_dados END
      INTO v_dados
    FROM public.seller_profiles sp WHERE sp.id = v_uid;
  END IF;

  IF v_dados IS NULL OR jsonb_typeof(v_dados) <> 'object' OR v_dados = '{}'::jsonb THEN
    RAISE EXCEPTION 'Indique os dados de recebimento';
  END IF;

  -- Validação mínima do destino, para não mandar dinheiro para o vazio.
  IF p_metodo = 'xpress' THEN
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

  INSERT INTO public.levantamentos (referencia, seller_id, provincia_id, valor, metodo, dados, notas)
  VALUES (v_ref, v_uid, v_prov, round(p_valor, 2), p_metodo, v_dados,
          NULLIF(btrim(COALESCE(p_notas, '')), ''))
  RETURNING id INTO v_id;

  -- Guarda os dados para a próxima vez (o colaborador não os escreve duas vezes).
  IF p_metodo = 'xpress' THEN
    UPDATE public.seller_profiles SET xpress_dados = v_dados, updated_at = now() WHERE id = v_uid;
  ELSE
    UPDATE public.seller_profiles SET banco_dados = v_dados, updated_at = now() WHERE id = v_uid;
  END IF;

  INSERT INTO public.audit_logs (user_id, action, entity, entity_id, new_data)
  VALUES (v_uid, 'levantamento_pedido', 'levantamentos', v_id,
          jsonb_build_object('valor', round(p_valor, 2), 'metodo', p_metodo, 'referencia', v_ref));

  RETURN jsonb_build_object(
    'id', v_id,
    'referencia', v_ref,
    'valor', round(p_valor, 2),
    'metodo', p_metodo,
    'estado', 'pendente',
    'resumo', public.levantamento_resumo(v_uid)
  );
END;
$$;

-- ------------------------------------------------------- 6.5 DECIDIR
CREATE OR REPLACE FUNCTION public.decidir_levantamento(
  p_id      uuid,
  p_estado  public.levantamento_status,
  p_nota    text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_lev    public.levantamentos;
  v_payout uuid;
  v_ok     boolean := false;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão pode decidir levantamentos' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_lev FROM public.levantamentos l WHERE l.id = p_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Levantamento inexistente';
  END IF;

  IF NOT public.can_manage_province(v_lev.provincia_id) THEN
    RAISE EXCEPTION 'Só pode gerir levantamentos da província que gere' USING ERRCODE = '42501';
  END IF;

  -- Transições permitidas. Um pedido pago é final; um rejeitado também.
  v_ok := CASE v_lev.estado
            WHEN 'pendente'         THEN p_estado IN ('aprovado', 'rejeitado')
            WHEN 'aprovado'         THEN p_estado IN ('em_processamento', 'rejeitado')
            WHEN 'em_processamento' THEN p_estado IN ('pago', 'rejeitado')
            ELSE false
          END;

  IF NOT v_ok THEN
    RAISE EXCEPTION 'Não é possível passar de % para %', v_lev.estado, p_estado;
  END IF;

  IF p_estado = 'rejeitado' AND COALESCE(btrim(COALESCE(p_nota, '')), '') = '' THEN
    RAISE EXCEPTION 'Indique o motivo da rejeição';
  END IF;

  -- Marcar como PAGO é o único passo que mexe no dinheiro. Aprovar não paga
  -- nada: só liberta o pedido para processamento.
  IF p_estado = 'pago' THEN
    INSERT INTO public.commission_payouts (seller_id, provincia_id, amount, method, notes, paid_by)
    VALUES (
      v_lev.seller_id,
      v_lev.provincia_id,
      v_lev.valor,
      v_lev.metodo,
      'Levantamento ' || COALESCE(v_lev.referencia, v_lev.id::text),
      auth.uid()
    )
    RETURNING id INTO v_payout;

    -- Fecha as comissões por ordem de antiguidade até cobrir o valor. Uma
    -- comissão maior do que o resto fica pendente e é paga no pedido seguinte.
    WITH pend AS (
      SELECT c.id,
             SUM(c.amount) OVER (ORDER BY c.created_at, c.id) AS acumulado
      FROM public.sale_commissions c
      JOIN public.sales s ON s.id = c.sale_id
      WHERE c.seller_id = v_lev.seller_id
        AND c.status = 'pending'
        AND c.amount > 0
        AND s.status = 'completed'
        AND s.payment_status = 'paid'
    )
    UPDATE public.sale_commissions c
    SET status = 'paid', paid_at = now(), payout_id = v_payout, updated_at = now()
    FROM pend
    WHERE c.id = pend.id AND pend.acumulado <= v_lev.valor;
  END IF;

  UPDATE public.levantamentos l
  SET estado          = p_estado,
      notas           = COALESCE(NULLIF(btrim(COALESCE(p_nota, '')), ''), l.notas),
      motivo_rejeicao = CASE WHEN p_estado = 'rejeitado' THEN btrim(p_nota) ELSE l.motivo_rejeicao END,
      payout_id       = COALESCE(v_payout, l.payout_id),
      decidido_por    = auth.uid(),
      decidido_em     = COALESCE(l.decidido_em, now()),
      processado_em   = CASE WHEN p_estado = 'em_processamento' THEN now() ELSE l.processado_em END,
      pago_em         = CASE WHEN p_estado = 'pago' THEN now() ELSE l.pago_em END,
      updated_at      = now()
  WHERE l.id = p_id;

  INSERT INTO public.audit_logs (user_id, action, entity, entity_id, old_data, new_data)
  VALUES (auth.uid(), 'levantamento_' || p_estado::text, 'levantamentos', p_id,
          jsonb_build_object('estado', v_lev.estado),
          jsonb_build_object('estado', p_estado, 'valor', v_lev.valor, 'nota', p_nota));

  RETURN jsonb_build_object(
    'id', p_id,
    'estado', p_estado,
    'payout_id', v_payout,
    'resumo', public.levantamento_resumo(v_lev.seller_id)
  );
END;
$$;

-- ------------------------------------------------------- 6.6 CONSULTAS
CREATE OR REPLACE FUNCTION public.meus_levantamentos(p_limite int DEFAULT 50)
RETURNS TABLE (
  id            uuid,
  referencia    text,
  valor         numeric,
  metodo        text,
  estado        public.levantamento_status,
  solicitado_em timestamptz,
  pago_em       timestamptz,
  motivo        text
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT l.id, l.referencia, l.valor, l.metodo, l.estado,
         l.solicitado_em, l.pago_em,
         COALESCE(l.motivo_rejeicao, l.notas)
  FROM public.levantamentos l
  WHERE l.seller_id = auth.uid()
  ORDER BY l.solicitado_em DESC
  LIMIT GREATEST(COALESCE(p_limite, 50), 1);
$$;

-- Painel da gestão: todos os pedidos, com quem pediu e para onde vai o dinheiro.
CREATE OR REPLACE FUNCTION public.levantamentos_equipa(p_estado text DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_res jsonb;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão pode ver os levantamentos' USING ERRCODE = '42501';
  END IF;

  SELECT COALESCE(jsonb_agg(linha ORDER BY (linha->>'solicitado_em') DESC), '[]'::jsonb)
  INTO v_res
  FROM (
    SELECT jsonb_build_object(
             'id',            l.id,
             'referencia',    l.referencia,
             'valor',         l.valor,
             'metodo',        l.metodo,
             'estado',        l.estado,
             'dados',         l.dados,
             'notas',         l.notas,
             'motivo',        l.motivo_rejeicao,
             'solicitado_em', l.solicitado_em,
             'pago_em',       l.pago_em,
             'seller_id',     l.seller_id,
             'seller_nome',   p.full_name,
             'seller_ref',    p.referencia,
             'seller_phone',  p.phone,
             'provincia',     pr.nome
           ) AS linha
    FROM public.levantamentos l
    JOIN public.profiles p   ON p.id  = l.seller_id
    LEFT JOIN public.provincias pr ON pr.id = l.provincia_id
    WHERE public.can_manage_province(l.provincia_id)
      AND (p_estado IS NULL OR l.estado::text = p_estado)
  ) t;

  RETURN v_res;
END;
$$;

-- -----------------------------------------------------------------------------
-- 7. `pagar_comissoes` PASSA A RESPEITAR VENDAS NÃO PAGAS
-- -----------------------------------------------------------------------------
-- Antes pagava qualquer comissão pendente, mesmo de uma venda por receber.
-- O requisito é claro: só contam vendas confirmadas e pagas.
CREATE OR REPLACE FUNCTION public.pagar_comissoes(
  p_seller_id uuid,
  p_method    text DEFAULT NULL,
  p_notes     text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_prov   uuid;
  v_total  numeric(12,2);
  v_payout uuid;
  v_qtd    int;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão pode pagar comissões' USING ERRCODE = '42501';
  END IF;

  SELECT p.provincia_id INTO v_prov FROM public.profiles p WHERE p.id = p_seller_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Colaborador inexistente';
  END IF;
  IF NOT public.can_manage_province(v_prov) THEN
    RAISE EXCEPTION 'Só pode pagar comissões da província que gere' USING ERRCODE = '42501';
  END IF;

  SELECT COALESCE(SUM(c.amount), 0), COUNT(*)
    INTO v_total, v_qtd
  FROM public.sale_commissions c
  JOIN public.sales s ON s.id = c.sale_id
  WHERE c.seller_id = p_seller_id
    AND c.status = 'pending'
    AND c.amount > 0
    AND s.status = 'completed'
    AND s.payment_status = 'paid';

  IF v_total <= 0 THEN
    RAISE EXCEPTION 'Não há comissões pendentes';
  END IF;

  INSERT INTO public.commission_payouts (seller_id, provincia_id, amount, method, notes, paid_by)
  VALUES (p_seller_id, v_prov, v_total, p_method, p_notes, auth.uid())
  RETURNING id INTO v_payout;

  UPDATE public.sale_commissions c
  SET status = 'paid', paid_at = now(), payout_id = v_payout, updated_at = now()
  FROM public.sales s
  WHERE s.id = c.sale_id
    AND c.seller_id = p_seller_id
    AND c.status = 'pending'
    AND c.amount > 0
    AND s.status = 'completed'
    AND s.payment_status = 'paid';

  RETURN jsonb_build_object('payout_id', v_payout, 'amount', v_total, 'comissoes', v_qtd);
END;
$$;

-- -----------------------------------------------------------------------------
-- 8. `place_order` COBRA O PREÇO DA PROMOÇÃO DA PROVÍNCIA
-- -----------------------------------------------------------------------------
-- Antes lia `products.official_price` directamente. Passa a usar
-- `preco_efetivo()`, que já tem em conta as campanhas da província do cliente.
CREATE OR REPLACE FUNCTION public.place_order(
  p_items            jsonb,
  p_delivery_method  text DEFAULT 'pickup',
  p_delivery_address text DEFAULT NULL,
  p_contact_phone    text DEFAULT NULL,
  p_notes            text DEFAULT NULL,
  p_client_ref       text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_uid      uuid := auth.uid();
  v_order_id uuid;
  v_ref      text;
  v_item     jsonb;
  v_prod     record;
  v_inv      record;
  v_prov     uuid;
  v_qty      int;
  v_price    numeric(12,2);
  v_total    numeric(12,2) := 0;
  v_taxa     numeric(12,2);
  v_pendente boolean := false;
  v_existing public.orders;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'É necessário iniciar sessão' USING ERRCODE = '28000';
  END IF;

  IF NOT public.is_customer() THEN
    RAISE EXCEPTION 'Apenas clientes podem criar encomendas' USING ERRCODE = '42501';
  END IF;

  IF p_items IS NULL OR jsonb_typeof(p_items) <> 'array' OR jsonb_array_length(p_items) = 0 THEN
    RAISE EXCEPTION 'O carrinho está vazio';
  END IF;

  IF p_delivery_method NOT IN ('pickup', 'delivery') THEN
    RAISE EXCEPTION 'Modalidade de entrega inválida';
  END IF;

  IF p_delivery_method = 'delivery' AND COALESCE(btrim(p_delivery_address), '') = '' THEN
    RAISE EXCEPTION 'Indique o endereço de entrega';
  END IF;

  IF p_client_ref IS NOT NULL THEN
    SELECT * INTO v_existing
    FROM public.orders o
    WHERE o.customer_id = v_uid AND o.client_ref = p_client_ref;

    IF FOUND THEN
      RETURN jsonb_build_object(
        'order_id', v_existing.id,
        'reference', v_existing.reference,
        'total', v_existing.total_amount,
        'delivery_fee', v_existing.delivery_fee,
        'delivery_fee_pendente', v_existing.delivery_fee_pendente,
        'duplicated', true
      );
    END IF;
  END IF;

  v_ref := public.generate_order_reference();
  v_prov := public.my_province();

  -- Levantamento na delegação não paga entrega. Só a entrega ao domicílio
  -- paga — e só quando a província tem taxa definida. NULL = por definir.
  IF p_delivery_method = 'delivery' THEN
    v_taxa := public.taxa_entrega(v_prov);
    IF v_taxa IS NULL THEN
      v_taxa := 0;
      v_pendente := true;
    END IF;
  ELSE
    v_taxa := 0;
  END IF;

  INSERT INTO public.orders (
    reference, client_ref, customer_id, status, delivery_method,
    delivery_address, contact_phone, notes, payment_status, provincia_id,
    delivery_fee, delivery_fee_pendente
  )
  VALUES (
    v_ref, p_client_ref, v_uid, 'pending', p_delivery_method,
    NULLIF(btrim(p_delivery_address), ''), NULLIF(btrim(p_contact_phone), ''),
    NULLIF(btrim(p_notes), ''), 'pending', v_prov,
    v_taxa, v_pendente
  )
  RETURNING id INTO v_order_id;

  FOR v_item IN SELECT * FROM jsonb_array_elements(p_items)
  LOOP
    v_qty := COALESCE((v_item->>'quantity')::int, 0);
    IF v_qty <= 0 THEN
      RAISE EXCEPTION 'Quantidade inválida';
    END IF;

    SELECT p.id, p.name, p.official_price, p.promotional_price, p.is_active, p.provincia_id
      INTO v_prod
    FROM public.products p
    WHERE p.id = (v_item->>'product_id')::uuid;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'Produto inexistente';
    END IF;

    IF NOT v_prod.is_active THEN
      RAISE EXCEPTION 'Produto indisponível: %', v_prod.name;
    END IF;

    -- Produto provincial só se vende na sua província.
    IF v_prod.provincia_id IS NOT NULL AND v_prod.provincia_id IS DISTINCT FROM v_prov THEN
      RAISE EXCEPTION 'O produto % não está disponível na sua província', v_prod.name
        USING ERRCODE = '42501';
    END IF;

    -- O preço é o da promoção que se aplica à província do cliente. A regra
    -- vive em `preco_efetivo()`; aqui não se repete.
    v_price := public.preco_efetivo(v_prod.id, v_prov);

    -- Linha de stock: a da província do cliente; se não existir, a da sede.
    SELECT i.id, i.quantity, i.reserved_quantity INTO v_inv
    FROM public.inventory i
    WHERE i.product_id = v_prod.id
      AND i.provincia_id IS NOT DISTINCT FROM v_prov
    LIMIT 1;

    IF NOT FOUND AND v_prov IS NOT NULL THEN
      SELECT i.id, i.quantity, i.reserved_quantity INTO v_inv
      FROM public.inventory i
      WHERE i.product_id = v_prod.id AND i.provincia_id IS NULL
      LIMIT 1;
    END IF;

    -- Última tentativa: o armazém-sede.
    IF v_inv.id IS NULL THEN
      SELECT i.id, i.quantity, i.reserved_quantity INTO v_inv
      FROM public.inventory i
      JOIN public.provincias pr ON pr.id = i.provincia_id
      WHERE i.product_id = v_prod.id AND pr.is_default
      ORDER BY i.updated_at DESC
      LIMIT 1;
    END IF;

    IF v_inv.id IS NOT NULL THEN
      UPDATE public.inventory i
      SET reserved_quantity = i.reserved_quantity + v_qty,
          updated_at = now()
      WHERE i.id = v_inv.id
        AND (i.quantity - i.reserved_quantity) >= v_qty;

      IF NOT FOUND THEN
        RAISE EXCEPTION 'Stock insuficiente para %', v_prod.name;
      END IF;
    END IF;

    INSERT INTO public.order_items (order_id, product_id, product_name, quantity, unit_price, total_price)
    VALUES (v_order_id, v_prod.id, v_prod.name, v_qty, v_price, round(v_price * v_qty, 2));
  END LOOP;

  -- `recalc_order_total` já correu a cada linha e somou a taxa; este SELECT
  -- só serve para devolver ao cliente o mesmo número que ficou gravado.
  SELECT COALESCE(o.total_amount, 0) INTO v_total
  FROM public.orders o WHERE o.id = v_order_id;

  INSERT INTO public.order_status_history (order_id, status, previous_status, changed_by, notes)
  VALUES (v_order_id, 'pending', NULL, v_uid, 'Encomenda criada');

  RETURN jsonb_build_object(
    'order_id', v_order_id,
    'reference', v_ref,
    'total', v_total,
    'delivery_fee', v_taxa,
    'delivery_fee_pendente', v_pendente,
    'duplicated', false
  );
END;
$$;

-- -----------------------------------------------------------------------------
-- 9. RLS E ACESSOS
-- -----------------------------------------------------------------------------
ALTER TABLE public.promocoes           ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.promocao_provincias ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.promocao_produtos   ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.levantamentos       ENABLE ROW LEVEL SECURITY;

-- Promoções: toda a gente lê as que estão a decorrer; a gestão lê tudo.
DROP POLICY IF EXISTS promocoes_select ON public.promocoes;
CREATE POLICY promocoes_select ON public.promocoes
  FOR SELECT TO authenticated, anon
  USING (
    (ativo AND starts_at <= now() AND (ends_at IS NULL OR ends_at >= now()))
    OR public.is_manager()
  );

DROP POLICY IF EXISTS promocoes_manager_write ON public.promocoes;
CREATE POLICY promocoes_manager_write ON public.promocoes
  FOR ALL TO authenticated
  USING (public.is_manager())
  WITH CHECK (public.is_manager());

DROP POLICY IF EXISTS promocao_provincias_select ON public.promocao_provincias;
CREATE POLICY promocao_provincias_select ON public.promocao_provincias
  FOR SELECT TO authenticated, anon USING (true);

DROP POLICY IF EXISTS promocao_provincias_manager_write ON public.promocao_provincias;
CREATE POLICY promocao_provincias_manager_write ON public.promocao_provincias
  FOR ALL TO authenticated
  USING (public.is_manager()) WITH CHECK (public.is_manager());

DROP POLICY IF EXISTS promocao_produtos_select ON public.promocao_produtos;
CREATE POLICY promocao_produtos_select ON public.promocao_produtos
  FOR SELECT TO authenticated, anon USING (true);

DROP POLICY IF EXISTS promocao_produtos_manager_write ON public.promocao_produtos;
CREATE POLICY promocao_produtos_manager_write ON public.promocao_produtos
  FOR ALL TO authenticated
  USING (public.is_manager()) WITH CHECK (public.is_manager());

-- Levantamentos: o colaborador vê os seus; a gestão vê os da sua província.
-- Não há INSERT/UPDATE directo: só pelas funções acima, que validam o saldo.
DROP POLICY IF EXISTS levantamentos_select ON public.levantamentos;
CREATE POLICY levantamentos_select ON public.levantamentos
  FOR SELECT TO authenticated
  USING (
    seller_id = auth.uid()
    OR (public.is_manager() AND public.can_see_province(provincia_id))
  );

GRANT SELECT ON public.promocoes           TO anon, authenticated;
GRANT SELECT ON public.promocao_provincias TO anon, authenticated;
GRANT SELECT ON public.promocao_produtos   TO anon, authenticated;

GRANT EXECUTE ON FUNCTION public.promocao_do_produto(uuid, uuid) TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.preco_efetivo(uuid, uuid)       TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.promocoes_vigentes(uuid)        TO anon, authenticated;
GRANT EXECUTE ON FUNCTION public.promocoes_lista()               TO authenticated;
GRANT EXECUTE ON FUNCTION public.criar_promocao(text, text, numeric, timestamptz, timestamptz, uuid[], uuid[], text, boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.actualizar_promocao(uuid, text, text, numeric, timestamptz, timestamptz, uuid[], uuid[], text, boolean, boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.eliminar_promocao(uuid)         TO authenticated;

GRANT EXECUTE ON FUNCTION public.taxa_entrega(uuid)              TO authenticated, anon;
GRANT EXECUTE ON FUNCTION public.minha_entrega()                 TO authenticated;
GRANT EXECUTE ON FUNCTION public.levantamento_resumo(uuid)       TO authenticated;
GRANT EXECUTE ON FUNCTION public.minhas_comissoes(int)           TO authenticated;
GRANT EXECUTE ON FUNCTION public.meus_levantamentos(int)         TO authenticated;
GRANT EXECUTE ON FUNCTION public.levantamentos_equipa(text)      TO authenticated;
GRANT EXECUTE ON FUNCTION public.dados_recebimento()             TO authenticated;
GRANT EXECUTE ON FUNCTION public.guardar_dados_recebimento(text, jsonb) TO authenticated;
GRANT EXECUTE ON FUNCTION public.solicitar_levantamento(numeric, text, jsonb, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.decidir_levantamento(uuid, public.levantamento_status, text) TO authenticated;

-- Os dados bancários não saem para ninguém além do próprio e da gestão:
-- `seller_profiles` já tem essa política desde a 0001, mas reforça-se aqui a
-- coluna, que é a mais sensível da tabela.
COMMENT ON COLUMN public.seller_profiles.banco_dados IS
  'Coordenadas bancárias do colaborador para levantamentos. Visível só ao próprio e à gestão (RLS de seller_profiles).';
COMMENT ON COLUMN public.seller_profiles.xpress_dados IS
  'Conta/telefone XPRESS do colaborador para levantamentos. Visível só ao próprio e à gestão.';


-- ###########################################################################
-- ##  ELIMINAR COLABORADOR E AS SUAS VENDAS
-- ###########################################################################

-- =============================================================================
--  0016 — ELIMINAR COLABORADOR (E AS SUAS VENDAS)
-- =============================================================================
--  A gestão passa a poder apagar um colaborador por completo. Não é
--  «desactivar»: é remover a conta, as vendas que fez e tudo o que pendia
--  dela. É irreversível, e por isso há duas funções:
--
--    `impacto_eliminar_colaborador(id)` — só lê. Diz exactamente o que vai
--    desaparecer (vendas, unidades, volume, comissões, pagamentos, pedidos de
--    levantamento, clientes, mensagens, encomendas). É o que a ficha mostra
--    antes de perguntar «tem a certeza?».
--
--    `eliminar_colaborador(id, motivo)` — apaga. Só gestão, nunca o próprio,
--    nunca outro gestor, e um gestor provincial só dentro da sua província.
--
--  PORQUE É QUE NÃO BASTA `DELETE FROM auth.users`
--  Várias tabelas apontam para `profiles` sem `ON DELETE`, e essas bloqueiam
--  o apagamento. A ordem abaixo limpa-as primeiro; o que é `ON DELETE
--  CASCADE` (comissões, carteira, reservas, levantamentos, favoritos,
--  conversas) cai sozinho quando o perfil sai. As que apontam para
--  `auth.users` sem regra e são NOT NULL (mensagens, publicações, encomendas
--  e reservas em nome próprio) têm de sair à mão.
-- =============================================================================

-- ------------------------------------------------------------------- IMPACTO
CREATE OR REPLACE FUNCTION public.impacto_eliminar_colaborador(p_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_perfil  record;
  v_vendas  int;
  v_unidades int;
  v_volume  numeric(12,2);
  v_comissoes int;
  v_comissoes_valor numeric(12,2);
  v_pagos   numeric(12,2);
  v_levanta int;
  v_clientes int;
  v_reservas int;
  v_encomendas int;
  v_mensagens int;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão pode eliminar colaboradores' USING ERRCODE = '42501';
  END IF;

  SELECT p.id, p.full_name, p.referencia, p.role, p.provincia_id, p.avatar_url
    INTO v_perfil
  FROM public.profiles p
  WHERE p.id = p_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Colaborador não encontrado' USING ERRCODE = 'P0002';
  END IF;

  SELECT COUNT(*), COALESCE(SUM(s.total_amount), 0)
    INTO v_vendas, v_volume
  FROM public.sales s
  WHERE s.seller_id = p_id;

  SELECT COALESCE(SUM(si.quantity), 0) INTO v_unidades
  FROM public.sale_items si
  JOIN public.sales s ON s.id = si.sale_id
  WHERE s.seller_id = p_id;

  SELECT COUNT(*), COALESCE(SUM(c.amount), 0)
    INTO v_comissoes, v_comissoes_valor
  FROM public.sale_commissions c
  WHERE c.seller_id = p_id;

  SELECT COALESCE(SUM(cp.amount), 0) INTO v_pagos
  FROM public.commission_payouts cp
  WHERE cp.seller_id = p_id;

  SELECT COUNT(*) INTO v_levanta
  FROM public.levantamentos l
  WHERE l.seller_id = p_id;

  SELECT COUNT(*) INTO v_clientes
  FROM public.seller_customers sc
  WHERE sc.seller_id = p_id;

  SELECT COUNT(*) INTO v_reservas
  FROM public.reservations r
  WHERE r.customer_id = p_id OR r.seller_id = p_id;

  SELECT COUNT(*) INTO v_encomendas
  FROM public.orders o
  WHERE o.customer_id = p_id;

  SELECT COUNT(*) INTO v_mensagens
  FROM public.messages m
  WHERE m.sender_id = p_id;

  RETURN jsonb_build_object(
    'id',              v_perfil.id,
    'nome',            v_perfil.full_name,
    'referencia',      v_perfil.referencia,
    'papel',           v_perfil.role,
    'provincia_id',    v_perfil.provincia_id,
    'vendas',          v_vendas,
    'unidades',        v_unidades,
    'volume',          v_volume,
    'comissoes',       v_comissoes,
    'comissoes_valor', v_comissoes_valor,
    'total_pago',      v_pagos,
    'levantamentos',   v_levanta,
    'clientes',        v_clientes,
    'reservas',        v_reservas,
    'encomendas',      v_encomendas,
    'mensagens',       v_mensagens
  );
END;
$$;

-- ------------------------------------------------------------------ ELIMINAR
CREATE OR REPLACE FUNCTION public.eliminar_colaborador(
  p_id     uuid,
  p_motivo text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_resumo   jsonb;
  v_alvo     record;
  v_eu       uuid := auth.uid();
  v_nacional boolean;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão pode eliminar colaboradores' USING ERRCODE = '42501';
  END IF;

  IF p_id IS NULL THEN
    RAISE EXCEPTION 'Indique o colaborador a eliminar' USING ERRCODE = '22023';
  END IF;

  -- Ninguém se apaga a si próprio: é o gestor que ficaria sem conta a meio.
  IF p_id = v_eu THEN
    RAISE EXCEPTION 'Não pode eliminar a sua própria conta' USING ERRCODE = '42501';
  END IF;

  SELECT p.id, p.full_name, p.referencia, p.role, p.provincia_id
    INTO v_alvo
  FROM public.profiles p
  WHERE p.id = p_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Colaborador não encontrado' USING ERRCODE = 'P0002';
  END IF;

  -- Outro gestor não se apaga por aqui: primeiro muda-se o papel.
  IF v_alvo.role = 'manager' THEN
    RAISE EXCEPTION 'Para eliminar um gestor, mude primeiro o papel dele'
      USING ERRCODE = '42501';
  END IF;

  -- Um gestor provincial só mexe na sua província.
  SELECT (p.is_national_admin OR p.provincia_id IS NULL) INTO v_nacional
  FROM public.profiles p
  WHERE p.id = v_eu;

  IF NOT COALESCE(v_nacional, false) THEN
    IF v_alvo.provincia_id IS DISTINCT FROM (SELECT p.provincia_id FROM public.profiles p WHERE p.id = v_eu) THEN
      RAISE EXCEPTION 'Sem permissão para eliminar colaboradores de outra província'
        USING ERRCODE = '42501';
    END IF;
  END IF;

  -- O retrato do que vai desaparecer, guardado antes de tocar em nada.
  v_resumo := public.impacto_eliminar_colaborador(p_id);

  -- 1. O que aponta para `auth.users` sem regra e não pode ficar órfão.
  DELETE FROM public.messages   WHERE sender_id = p_id;
  DELETE FROM public.posts      WHERE author_id = p_id;
  DELETE FROM public.orders     WHERE customer_id = p_id;
  DELETE FROM public.reservations WHERE customer_id = p_id;

  -- 2. O que aponta para `auth.users` e só precisa de perder o autor.
  UPDATE public.order_status_history SET changed_by = NULL WHERE changed_by = p_id;
  UPDATE public.seller_customers     SET assigned_by = NULL WHERE assigned_by = p_id;
  UPDATE public.discount_requests    SET decided_by  = NULL WHERE decided_by  = p_id;
  UPDATE public.conversations        SET created_by  = NULL WHERE created_by  = p_id;
  UPDATE public.groups               SET created_by  = NULL WHERE created_by  = p_id;
  UPDATE public.user_roles           SET assigned_by = NULL WHERE assigned_by = p_id;
  UPDATE public.platform_settings    SET updated_by  = NULL WHERE updated_by  = p_id;
  -- O histórico de auditoria fica: perde o autor, guarda o que aconteceu.
  UPDATE public.audit_logs           SET user_id     = NULL WHERE user_id     = p_id;

  -- 3. O que aponta para `profiles` sem `ON DELETE` e é NOT NULL: as vendas.
  --    É o que o requisito pede — o colaborador sai com o que vendeu.
  DELETE FROM public.sales WHERE seller_id = p_id;

  -- 4. O que aponta para `profiles` e pode ficar sem dono.
  UPDATE public.orders            SET seller_id = NULL WHERE seller_id = p_id;
  UPDATE public.reservations      SET seller_id = NULL WHERE seller_id = p_id;
  UPDATE public.discount_requests SET seller_id = NULL WHERE seller_id = p_id;
  UPDATE public.seller_profiles   SET manager_id = NULL WHERE manager_id = p_id;

  -- 5. O perfil. As tabelas com `ON DELETE CASCADE` (comissões, pagamentos,
  --    levantamentos, carteira, reservas guardadas, metas, favoritos,
  --    conversas, notificações, formação) caem com ele.
  DELETE FROM public.profiles WHERE id = p_id;

  -- 6. A conta de autenticação, para o telefone voltar a poder registar-se e
  --    o login deixar de existir. Só se o schema `auth` estiver presente
  --    (nas bases de teste pode não estar).
  IF EXISTS (SELECT 1 FROM pg_tables WHERE schemaname = 'auth' AND tablename = 'users') THEN
    DELETE FROM auth.users WHERE id = p_id;
  END IF;

  INSERT INTO public.audit_logs (user_id, action, entity, entity_id, old_data, new_data)
  VALUES (
    v_eu,
    'delete',
    'colaboradores',
    p_id,
    v_resumo,
    jsonb_build_object(
      'motivo', COALESCE(NULLIF(btrim(p_motivo), ''), 'não indicado'),
      'nome', v_alvo.full_name,
      'referencia', v_alvo.referencia
    )
  );

  RETURN v_resumo;
END;
$$;

REVOKE ALL ON FUNCTION public.impacto_eliminar_colaborador(uuid) FROM PUBLIC, anon;
REVOKE ALL ON FUNCTION public.eliminar_colaborador(uuid, text)  FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.impacto_eliminar_colaborador(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.eliminar_colaborador(uuid, text)  TO authenticated;


-- ###########################################################################
-- ##  O CLIENTE DA VENDA ENTRA SOZINHO NA CARTEIRA
-- ###########################################################################

-- =============================================================================
--  INUKA ANGOLA — PARTE 17
--  O CLIENTE DA VENDA ENTRA SOZINHO NA CARTEIRA
-- =============================================================================
--  O QUE MUDA E PORQUÊ
--
--  Registar uma venda já dizia quem comprou. Mas o cliente só aparecia em
--  «Clientes conquistados» se o colaborador fizesse um segundo passo — associar
--  o telefone à carteira — e, no telemóvel, nem isso: `register_sale_by_phone`
--  recusava a venda quando o número já tinha conta («Este telefone já tem
--  conta»). O colaborador via a venda falhar por uma razão que não era culpa
--  dele, e o cliente que ele tinha conquistado não ficava registado como dele.
--
--  A partir daqui, a venda é o cadastro. Um telefone na venda significa:
--
--    · conta existente → o cliente entra na carteira do colaborador e a venda
--                        fica com o `customer_id` dele (`conquistado = true`);
--    · conta por abrir  → fica a reserva, como já acontecia (`reservado`).
--
--  A regra de exclusividade não muda: um cliente só pertence a um colaborador.
--  Se já for de outro, a venda é recusada com uma mensagem que diz o que fazer.
--
--  O nome escrito no formulário passa a ser gravado na própria reserva. Antes
--  era uma segunda chamada (`POST /api/vendedor/clientes/nome`) que podia
--  falhar em silêncio e deixar a carteira com «Cliente por activar».
-- =============================================================================


-- -----------------------------------------------------------------------------
-- 1. UMA SÓ REGRA PARA PÔR ALGUÉM NA CARTEIRA
-- -----------------------------------------------------------------------------
--  Existia dentro de `link_customer_by_phone` e passaria a ser precisa também
--  no registo de venda. Em vez de duas cópias da mesma regra (que um dia
--  divergem), fica uma função só.
--
--  Devolve sempre jsonb — nunca lança por o cliente ser de outro colaborador,
--  porque quem chama decide o que fazer com isso (a venda recusa, o formulário
--  da carteira mostra uma mensagem).
CREATE OR REPLACE FUNCTION public.garantir_cliente_na_carteira(
  p_customer_id uuid,
  p_seller_id   uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_uid    uuid := auth.uid();
  v_seller uuid := COALESCE(p_seller_id, auth.uid());
  v_dono   uuid;
  v_novo   boolean;
BEGIN
  IF p_customer_id IS NULL THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'sem_cliente');
  END IF;

  IF v_seller IS NULL THEN
    RAISE EXCEPTION 'É necessário indicar o colaborador' USING ERRCODE = '22023';
  END IF;

  -- O servidor (auth.uid() nulo) actua em nome de quem lhe disserem; uma
  -- sessão normal só mexe na própria carteira, a não ser que seja gestão.
  IF v_uid IS NOT NULL AND v_uid <> v_seller AND NOT public.is_manager() THEN
    RAISE EXCEPTION 'Sem permissão para mexer na carteira de outro colaborador'
      USING ERRCODE = '42501';
  END IF;

  IF NOT EXISTS (SELECT 1 FROM public.profiles p WHERE p.id = v_seller) THEN
    RAISE EXCEPTION 'Colaborador não encontrado' USING ERRCODE = 'P0002';
  END IF;

  -- Um cliente só pode estar na carteira de um colaborador. Estar inactivo
  -- (transferência antiga, por exemplo) não conta como pertencer.
  SELECT sc.seller_id INTO v_dono
  FROM public.seller_customers sc
  WHERE sc.customer_id = p_customer_id
    AND sc.is_active = true
    AND sc.seller_id <> v_seller
  LIMIT 1;

  IF v_dono IS NOT NULL THEN
    RETURN jsonb_build_object(
      'ok', false,
      'reason', 'outro_colaborador',
      'dono', v_dono,
      'message', 'Este cliente já está associado a outro colaborador. Solicite transferência à gerência.'
    );
  END IF;

  -- `novo` diz a quem chama se foi um vínculo criado agora ou um reencontro:
  -- é o que permite à interface dizer «entrou nos seus clientes» só quando é
  -- verdade.
  SELECT NOT EXISTS (
    SELECT 1 FROM public.seller_customers sc
    WHERE sc.customer_id = p_customer_id
      AND sc.seller_id = v_seller
      AND sc.is_active = true
  ) INTO v_novo;

  INSERT INTO public.seller_customers (seller_id, customer_id, assigned_by, is_active)
  VALUES (v_seller, p_customer_id, COALESCE(v_uid, v_seller), true)
  ON CONFLICT (seller_id, customer_id) DO UPDATE SET is_active = true;

  RETURN jsonb_build_object(
    'ok', true,
    'seller_id', v_seller,
    'customer_id', p_customer_id,
    'novo', v_novo
  );
END;
$$;


-- -----------------------------------------------------------------------------
-- 2. ASSOCIAR POR TELEFONE PASSA A USAR A MESMA REGRA
-- -----------------------------------------------------------------------------
--  Mesma resposta de antes (`found` / `linked` / `customer_id`), agora sem uma
--  segunda cópia da regra de exclusividade.
CREATE OR REPLACE FUNCTION public.link_customer_by_phone(p_phone text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_uid      uuid := auth.uid();
  v_phone    text;
  v_target   uuid;
  v_carteira jsonb;
BEGIN
  IF v_uid IS NULL OR NOT public.is_seller() THEN
    RAISE EXCEPTION 'Apenas vendedores podem associar clientes' USING ERRCODE = '42501';
  END IF;

  v_phone := public.normalize_phone(p_phone);
  IF v_phone IS NULL THEN
    RAISE EXCEPTION 'Telefone inválido. Use o formato +244 9xx xxx xxx';
  END IF;

  SELECT p.id INTO v_target FROM public.profiles p WHERE p.phone = v_phone;

  IF NOT FOUND THEN
    RETURN jsonb_build_object('found', false, 'phone', v_phone);
  END IF;

  v_carteira := public.garantir_cliente_na_carteira(v_target, v_uid);

  IF NOT (v_carteira->>'ok')::boolean THEN
    RETURN jsonb_build_object(
      'found', true,
      'linked', false,
      'reason', 'already_assigned',
      'message', 'Este cliente já está associado a outro vendedor. Solicite transferência à gerência.'
    );
  END IF;

  RETURN jsonb_build_object('found', true, 'linked', true, 'customer_id', v_target);
END;
$$;


-- -----------------------------------------------------------------------------
-- 3. A RESERVA PODE SER FECHADA POR QUEM A FEZ
-- -----------------------------------------------------------------------------
--  `ligar_reserva_ao_cliente` só aceitava o próprio cliente ou a gestão. Isso
--  deixava o colaborador de fora: quando associava um número que tinha acabado
--  de abrir conta, a chamada era recusada (o erro era engolido no browser) e a
--  reserva ficava «por activar» para sempre — a mesma pessoa aparecia duas
--  vezes na carteira, uma como reserva e outra como cliente.
--
--  Quem reservou o número é dono dessa reserva e pode fechá-la. O telefone é
--  único em `reserved_customers`, por isso «ser dono da reserva» é exactamente
--  «ter uma reserva com este número em seu nome».
DROP FUNCTION IF EXISTS public.ligar_reserva_ao_cliente(uuid);

CREATE OR REPLACE FUNCTION public.ligar_reserva_ao_cliente(p_customer_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_phone    text;
  v_res      public.reserved_customers;
  v_vendas   int := 0;
  v_ligados  int := 0;
  v_carteira int := 0;
  v_conflito int := 0;
  v_tocado   int := 0;
  v_uid      uuid := auth.uid();
BEGIN
  IF p_customer_id IS NULL THEN
    RETURN jsonb_build_object('ok', false, 'reason', 'sem_cliente');
  END IF;

  SELECT public.normalize_phone(p.phone) INTO v_phone
  FROM public.profiles p WHERE p.id = p_customer_id;

  IF v_phone IS NULL THEN
    RETURN jsonb_build_object('ok', true, 'reason', 'sem_telefone');
  END IF;

  -- Só o próprio, a gestão, o servidor (auth.uid() nulo) ou o colaborador que
  -- fez a reserva. Sem isto, qualquer sessão autenticada podia passar o uuid de
  -- outra pessoa e fechar-lhe a reserva.
  IF v_uid IS NOT NULL
     AND v_uid <> p_customer_id
     AND NOT public.is_manager()
     AND NOT EXISTS (
       SELECT 1 FROM public.reserved_customers r
       WHERE r.phone = v_phone AND r.seller_id = v_uid
     )
  THEN
    RAISE EXCEPTION 'Sem permissão para ligar reservas deste cliente' USING ERRCODE = '42501';
  END IF;

  -- 3.1 Vendas registadas com este telefone passam a ter dono.
  WITH actualizadas AS (
    UPDATE public.sales s
    SET customer_id = p_customer_id, updated_at = now()
    WHERE s.customer_id IS NULL
      AND public.normalize_phone(s.customer_phone) = v_phone
    RETURNING 1
  )
  SELECT count(*) INTO v_vendas FROM actualizadas;

  -- 3.2 Reservas: vínculo com a carteira e fecho da reserva.
  FOR v_res IN
    SELECT * FROM public.reserved_customers r
    WHERE r.phone = v_phone AND r.status = 'reservado'
  LOOP
    -- Um cliente só pode estar na carteira de um colaborador. Se já estiver
    -- noutra, a reserva fecha como conflito e a transferência é da gestão.
    IF EXISTS (
      SELECT 1 FROM public.seller_customers sc
      WHERE sc.customer_id = p_customer_id
        AND sc.is_active = true
        AND sc.seller_id <> v_res.seller_id
    ) THEN
      UPDATE public.reserved_customers
      SET status = 'conflito', customer_id = p_customer_id, linked_at = now()
      WHERE id = v_res.id;
      v_conflito := v_conflito + 1;
      CONTINUE;
    END IF;

    INSERT INTO public.seller_customers (seller_id, customer_id, assigned_by, is_active)
    VALUES (
      v_res.seller_id,
      p_customer_id,
      COALESCE(v_res.created_by, v_res.seller_id),
      true
    )
    ON CONFLICT (seller_id, customer_id) DO UPDATE SET is_active = true;
    v_carteira := v_carteira + 1;

    -- Quem se registou sem escolher província fica com a da reserva. É a mesma
    -- regra que a carteira já impunha quando criava a conta: o cliente pertence
    -- à delegação de quem o registou.
    IF v_res.provincia_id IS NOT NULL THEN
      UPDATE public.profiles p
      SET provincia_id = v_res.provincia_id, updated_at = now()
      WHERE p.id = p_customer_id AND p.provincia_id IS NULL;
    END IF;

    UPDATE public.reserved_customers
    SET status = 'ligado', customer_id = p_customer_id, linked_at = now()
    WHERE id = v_res.id;
    v_ligados := v_ligados + 1;
  END LOOP;

  SELECT count(*) INTO v_tocado
  FROM public.seller_customers sc
  WHERE sc.customer_id = p_customer_id AND sc.is_active = true;

  RETURN jsonb_build_object(
    'ok', true,
    'telefone', v_phone,
    'reservas_ligadas', v_ligados,
    'reservas_em_conflito', v_conflito,
    'vendas_atribuidas', v_vendas,
    'na_carteira', v_tocado
  );
END;
$$;


-- -----------------------------------------------------------------------------
-- 4. REGISTAR VENDA: O TELEFONE É O CADASTRO
-- -----------------------------------------------------------------------------
--  Deixa de haver dois caminhos para o colaborador («associe primeiro o
--  cliente»). O telefone resolve tudo:
--
--    · conta existente  → carteira + venda com `customer_id`;
--    · conta por abrir  → reserva com o nome, como antes.
--
--  A assinatura ganha `p_customer_name` **no fim**: as chamadas antigas (que
--  passam seis argumentos) continuam a bater no mesmo sítio. Como a lista de
--  argumentos mudou, a função antiga tem de sair — `CREATE OR REPLACE` não
--  substitui uma assinatura diferente, criava uma segunda função ao lado.
DROP FUNCTION IF EXISTS public.register_sale_by_phone(jsonb, text, text, public.payment_status, text, text);

CREATE OR REPLACE FUNCTION public.register_sale_by_phone(
  p_items          jsonb,
  p_customer_phone text,
  p_payment_method text DEFAULT NULL,
  p_payment_status public.payment_status DEFAULT 'pending',
  p_notes          text DEFAULT NULL,
  p_client_ref     text DEFAULT NULL,
  p_customer_name  text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_uid         uuid := auth.uid();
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

  v_phone := public.normalize_phone(p_customer_phone);
  IF v_phone IS NULL THEN
    RAISE EXCEPTION 'Telefone inválido. Use o formato +244 9xx xxx xxx'
      USING ERRCODE = '22023';
  END IF;

  SELECT p.id INTO v_cliente FROM public.profiles p WHERE p.phone = v_phone;

  IF v_cliente IS NOT NULL THEN
    -- O vínculo tem de existir **antes** da venda: `register_sale` recusa um
    -- `customer_id` que ainda não esteja na carteira de quem vende.
    v_carteira := public.garantir_cliente_na_carteira(v_cliente, v_uid);

    IF NOT (v_carteira->>'ok')::boolean THEN
      RAISE EXCEPTION '%', COALESCE(
        v_carteira->>'message',
        'Este cliente já está associado a outro colaborador.'
      ) USING ERRCODE = '42501';
    END IF;

    v_conquistado := true;
  END IF;

  v_sale := public.register_sale(
    p_items, v_cliente, p_payment_method, p_payment_status, p_notes, p_client_ref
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
    -- Conta por abrir: reserva-se o número para este colaborador, já com o
    -- nome que ele escreveu. Se o número já estiver reservado por outro, não
    -- se lhe toca — a exclusividade vale também para quem ainda não tem conta.
    INSERT INTO public.reserved_customers (
      seller_id, created_by, full_name, phone, provincia_id, status
    )
    VALUES (v_uid, v_uid, v_nome, v_phone, public.my_province(), 'reservado')
    ON CONFLICT (phone) DO UPDATE
      SET full_name = COALESCE(reserved_customers.full_name, EXCLUDED.full_name)
      WHERE reserved_customers.seller_id = v_uid;

    SELECT EXISTS (
      SELECT 1 FROM public.reserved_customers r
      WHERE r.phone = v_phone AND r.seller_id = v_uid AND r.status = 'reservado'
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
-- 5. PERMISSÕES
-- -----------------------------------------------------------------------------
REVOKE ALL ON FUNCTION public.garantir_cliente_na_carteira(uuid, uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.ligar_reserva_ao_cliente(uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.register_sale_by_phone(jsonb, text, text, public.payment_status, text, text, text) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION public.garantir_cliente_na_carteira(uuid, uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.ligar_reserva_ao_cliente(uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.register_sale_by_phone(jsonb, text, text, public.payment_status, text, text, text) TO authenticated, service_role;


-- ###########################################################################
-- ##  TAREFAS, GESTOR RESPONSÁVEL E CORRECÇÃO DE VENDAS
-- ###########################################################################

-- =============================================================================
-- 0018 — Tarefas do colaborador, gestor responsável e correcção de vendas
-- =============================================================================
--
-- Três coisas que faltavam na ficha do colaborador:
--
--   1. TAREFAS. A gestão não tinha onde pedir uma coisa concreta a uma pessoa
--      («entregar o BI até sexta», «visitar a delegação do Negage»). O
--      colaborador tem agora uma lista no perfil dele, com prazo e prioridade,
--      e marca o que já fez. Só a gestão cria e apaga; o colaborador só muda o
--      estado — é o que separa «tarefa» de «campo livre».
--
--   2. GESTOR RESPONSÁVEL. `seller_profiles.manager_id` existia desde a 0001 e
--      nunca teve interface: a ficha dizia «Gestor: não definido» e não havia
--      como o definir. Passa a haver lista de candidatos (o gestor máximo e os
--      gestores da província do colaborador) e uma RPC que valida a escolha.
--
--   3. CORRIGIR VENDAS. O total de uma venda não é um campo livre: é a soma das
--      linhas (`trg_recalc_sale_total`) e é dela que sai a comissão
--      (`trg_fill_commission`). Por isso a correcção faz-se nas LINHAS —
--      quantidade e preço unitário — e o resto acompanha sozinho. Falta a
--      política que deixa a gestão escrever nas linhas e uma guarda para não
--      mexer em vendas cuja comissão já foi paga.
-- =============================================================================


-- -----------------------------------------------------------------------------
-- 1. TAREFAS DO COLABORADOR
-- -----------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.colaborador_tarefas (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  seller_id    uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  titulo       text NOT NULL,
  descricao    text,
  prazo        date,
  prioridade   text NOT NULL DEFAULT 'normal',
  estado       text NOT NULL DEFAULT 'pendente',
  criado_por   uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  criado_em    timestamptz NOT NULL DEFAULT now(),
  concluida_em timestamptz,
  updated_at   timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT tarefa_titulo_nao_vazio CHECK (length(btrim(titulo)) > 0),
  CONSTRAINT tarefa_prioridade_valida CHECK (prioridade IN ('baixa', 'normal', 'alta')),
  CONSTRAINT tarefa_estado_valido     CHECK (estado IN ('pendente', 'concluida', 'cancelada'))
);

-- A lista que interessa é sempre «as tarefas de uma pessoa, por fazer».
CREATE INDEX IF NOT EXISTS idx_tarefas_seller ON public.colaborador_tarefas (seller_id, estado, prazo);

COMMENT ON TABLE public.colaborador_tarefas IS
  'Tarefas que a gestão atribui a um colaborador. O colaborador só pode mudar o estado.';


-- A data de conclusão acompanha o estado: não se pede a ninguém que a escreva.
CREATE OR REPLACE FUNCTION public.tarefa_marca_conclusao()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $$
BEGIN
  IF NEW.estado = 'concluida' AND NEW.concluida_em IS NULL THEN
    NEW.concluida_em := now();
  ELSIF NEW.estado <> 'concluida' THEN
    NEW.concluida_em := NULL;
  END IF;
  NEW.updated_at := now();
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_tarefa_conclusao ON public.colaborador_tarefas;
CREATE TRIGGER trg_tarefa_conclusao
BEFORE INSERT OR UPDATE ON public.colaborador_tarefas
FOR EACH ROW EXECUTE FUNCTION public.tarefa_marca_conclusao();


-- Posso gerir as tarefas desta pessoa? (gestão + província)
--
-- Vive numa função porque a mesma pergunta aparece em cinco políticas e, escrita
-- à mão em cada uma, a província acabava por ser esquecida numa delas.
CREATE OR REPLACE FUNCTION public.pode_gerir_colaborador(p_seller uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT public.is_manager()
     AND public.can_manage_province(
           (SELECT p.provincia_id FROM public.profiles p WHERE p.id = p_seller)
         );
$$;

GRANT EXECUTE ON FUNCTION public.pode_gerir_colaborador(uuid) TO authenticated;


-- O colaborador muda o estado; o resto do texto é da gestão.
--
-- A política de UPDATE não consegue comparar o valor antigo com o novo, por
-- isso a regra fica num trigger: sem ele, um colaborador podia reescrever o
-- título da tarefa que a gestão lhe deu.
CREATE OR REPLACE FUNCTION public.tarefa_so_estado_pelo_colaborador()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
BEGIN
  IF public.is_manager() THEN
    RETURN NEW;
  END IF;

  IF NEW.seller_id  IS DISTINCT FROM OLD.seller_id
     OR NEW.titulo    IS DISTINCT FROM OLD.titulo
     OR NEW.descricao IS DISTINCT FROM OLD.descricao
     OR NEW.prazo     IS DISTINCT FROM OLD.prazo
     OR NEW.prioridade IS DISTINCT FROM OLD.prioridade
     OR NEW.criado_por IS DISTINCT FROM OLD.criado_por THEN
    RAISE EXCEPTION 'O colaborador só pode marcar a tarefa como concluída'
      USING ERRCODE = '42501';
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_tarefa_so_estado ON public.colaborador_tarefas;
CREATE TRIGGER trg_tarefa_so_estado
BEFORE UPDATE ON public.colaborador_tarefas
FOR EACH ROW EXECUTE FUNCTION public.tarefa_so_estado_pelo_colaborador();


ALTER TABLE public.colaborador_tarefas ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS tarefas_select ON public.colaborador_tarefas;
CREATE POLICY tarefas_select ON public.colaborador_tarefas
  FOR SELECT TO authenticated
  USING (
    colaborador_tarefas.seller_id = auth.uid()
    OR public.pode_gerir_colaborador(colaborador_tarefas.seller_id)
  );

DROP POLICY IF EXISTS tarefas_insert_gestor ON public.colaborador_tarefas;
CREATE POLICY tarefas_insert_gestor ON public.colaborador_tarefas
  FOR INSERT TO authenticated
  WITH CHECK (
    public.pode_gerir_colaborador(colaborador_tarefas.seller_id)
    AND colaborador_tarefas.criado_por = auth.uid()
  );

DROP POLICY IF EXISTS tarefas_update ON public.colaborador_tarefas;
CREATE POLICY tarefas_update ON public.colaborador_tarefas
  FOR UPDATE TO authenticated
  USING (
    colaborador_tarefas.seller_id = auth.uid()
    OR public.pode_gerir_colaborador(colaborador_tarefas.seller_id)
  )
  WITH CHECK (
    colaborador_tarefas.seller_id = auth.uid()
    OR public.pode_gerir_colaborador(colaborador_tarefas.seller_id)
  );

DROP POLICY IF EXISTS tarefas_delete_gestor ON public.colaborador_tarefas;
CREATE POLICY tarefas_delete_gestor ON public.colaborador_tarefas
  FOR DELETE TO authenticated
  USING (public.pode_gerir_colaborador(colaborador_tarefas.seller_id));


-- -----------------------------------------------------------------------------
-- 2. GESTOR RESPONSÁVEL
-- -----------------------------------------------------------------------------

-- Quem pode ser gestor desta pessoa?
--
-- O gestor máximo (administração nacional) serve qualquer colaborador; um
-- gestor provincial só faz sentido para quem é da mesma província — atribuir
-- alguém de outro província daria acesso que a pessoa não tem sobre o território.
CREATE OR REPLACE FUNCTION public.gestores_para_colaborador(p_seller uuid)
RETURNS TABLE (
  id           uuid,
  nome         text,
  provincia_id uuid,
  provincia    text,
  nacional     boolean,
  eu           boolean
)
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_eu       uuid := auth.uid();
  v_prov     uuid;
BEGIN
  IF v_eu IS NULL THEN
    RAISE EXCEPTION 'Sem sessão' USING ERRCODE = '42501';
  END IF;

  SELECT p.provincia_id INTO v_prov FROM public.profiles p WHERE p.id = p_seller;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Colaborador não encontrado' USING ERRCODE = 'P0002';
  END IF;

  -- Quem não é da gestão desta pessoa não tem nada a fazer com esta lista.
  IF NOT public.pode_gerir_colaborador(p_seller) THEN
    RAISE EXCEPTION 'Sem permissão para gerir este colaborador' USING ERRCODE = '42501';
  END IF;

  RETURN QUERY
  SELECT
    g.id,
    g.full_name,
    g.provincia_id,
    pr.nome,
    (g.is_national_admin OR g.provincia_id IS NULL) AS nacional,
    (g.id = v_eu) AS eu
  FROM public.profiles g
  LEFT JOIN public.provincias pr ON pr.id = g.provincia_id
  WHERE g.role = 'manager'
    AND g.is_active
    AND g.id <> p_seller
    AND (
      g.is_national_admin
      OR g.provincia_id IS NULL
      OR (v_prov IS NOT NULL AND g.provincia_id = v_prov)
    )
  ORDER BY (g.is_national_admin OR g.provincia_id IS NULL) DESC, g.full_name;
END;
$$;

GRANT EXECUTE ON FUNCTION public.gestores_para_colaborador(uuid) TO authenticated;


-- Atribuir (ou limpar) o gestor responsável.
--
-- Existe em vez de deixar o formulário escrever `manager_id` às cegas: sem esta
-- validação, um id qualquer — de um cliente, de outra província, de uma conta
-- desativada — entrava na ficha e a coluna aceitava-o.
CREATE OR REPLACE FUNCTION public.definir_gestor_colaborador(
  p_seller  uuid,
  p_manager uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_eu     uuid := auth.uid();
  v_prov   uuid;
  v_alvo   record;
  v_antigo uuid;
  v_nome   text;
BEGIN
  IF v_eu IS NULL THEN
    RAISE EXCEPTION 'Sem sessão' USING ERRCODE = '42501';
  END IF;

  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão define o gestor responsável' USING ERRCODE = '42501';
  END IF;

  SELECT p.provincia_id INTO v_prov FROM public.profiles p WHERE p.id = p_seller;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Colaborador não encontrado' USING ERRCODE = 'P0002';
  END IF;

  IF NOT public.can_manage_province(v_prov) THEN
    RAISE EXCEPTION 'Sem permissão para gerir colaboradores de outra província'
      USING ERRCODE = '42501';
  END IF;

  IF p_manager IS NOT NULL AND p_manager = p_seller THEN
    RAISE EXCEPTION 'Uma pessoa não pode ser gestora de si própria' USING ERRCODE = '22023';
  END IF;

  SELECT p.id, p.full_name, p.role, p.is_active, p.provincia_id, p.is_national_admin
    INTO v_alvo
  FROM public.profiles p
  WHERE p.id = p_manager;

  IF p_manager IS NOT NULL THEN
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Gestor não encontrado' USING ERRCODE = 'P0002';
    END IF;
    IF v_alvo.role <> 'manager' THEN
      RAISE EXCEPTION '% não é gestor', v_alvo.full_name USING ERRCODE = '22023';
    END IF;
    IF NOT v_alvo.is_active THEN
      RAISE EXCEPTION 'A conta de % está desativada', v_alvo.full_name USING ERRCODE = '22023';
    END IF;
    IF NOT (v_alvo.is_national_admin OR v_alvo.provincia_id IS NULL)
       AND v_alvo.provincia_id IS DISTINCT FROM v_prov THEN
      RAISE EXCEPTION 'Esse gestor é de outra província' USING ERRCODE = '22023';
    END IF;
    v_nome := v_alvo.full_name;
  END IF;

  -- A ficha pode não existir (colaborador criado antes da 0006, por exemplo).
  INSERT INTO public.seller_profiles (id) VALUES (p_seller)
  ON CONFLICT (id) DO NOTHING;

  SELECT sp.manager_id INTO v_antigo FROM public.seller_profiles sp WHERE sp.id = p_seller;

  UPDATE public.seller_profiles
  SET manager_id = p_manager, updated_at = now()
  WHERE id = p_seller;

  RETURN jsonb_build_object(
    'ok', true,
    'seller_id', p_seller,
    'anterior', v_antigo,
    'gestor_id', p_manager,
    'gestor_nome', v_nome
  );
END;
$$;

GRANT EXECUTE ON FUNCTION public.definir_gestor_colaborador(uuid, uuid) TO authenticated;


-- -----------------------------------------------------------------------------
-- 3. CORRIGIR VENDAS
-- -----------------------------------------------------------------------------

-- A gestão passa a poder escrever nas linhas da venda (quantidade e preço).
-- Sem isto, o painel de correcção não tinha como gravar: só existiam políticas
-- de leitura e de inserção pelo próprio colaborador.
DROP POLICY IF EXISTS sale_items_update_manager ON public.sale_items;
CREATE POLICY sale_items_update_manager ON public.sale_items
  FOR UPDATE TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.sales s
      WHERE s.id = sale_items.sale_id
        AND public.is_manager()
        AND public.can_manage_province(s.provincia_id)
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.sales s
      WHERE s.id = sale_items.sale_id
        AND public.is_manager()
        AND public.can_manage_province(s.provincia_id)
    )
  );

DROP POLICY IF EXISTS sale_items_delete_manager ON public.sale_items;
CREATE POLICY sale_items_delete_manager ON public.sale_items
  FOR DELETE TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.sales s
      WHERE s.id = sale_items.sale_id
        AND public.is_manager()
        AND public.can_manage_province(s.provincia_id)
    )
  );


-- Dinheiro já pago não se reescreve.
--
-- O `trg_fill_commission` já recusa anular uma comissão paga, mas deixa passar a
-- alteração da venda — e ficava uma venda de 50 000 Kz com uma comissão de
-- 36 000. Aqui a operação inteira é recusada, com uma mensagem que diz o que
-- fazer primeiro.
CREATE OR REPLACE FUNCTION public.venda_com_comissao_paga_nao_muda()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF NEW.total_amount IS NOT DISTINCT FROM OLD.total_amount
     AND NEW.status IS NOT DISTINCT FROM OLD.status THEN
    RETURN NEW;
  END IF;

  IF EXISTS (
    SELECT 1 FROM public.sale_commissions c
    WHERE c.sale_id = NEW.id AND c.status = 'paid'
  ) THEN
    RAISE EXCEPTION
      'Esta venda já tem a comissão paga. Anule o pagamento antes de a corrigir.'
      USING ERRCODE = '42501';
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_venda_paga_nao_muda ON public.sales;
CREATE TRIGGER trg_venda_paga_nao_muda
BEFORE UPDATE OF total_amount, status ON public.sales
FOR EACH ROW EXECUTE FUNCTION public.venda_com_comissao_paga_nao_muda();


-- ###########################################################################
-- ##  FEED CLIENTES: COMUNICADOS SÓ PARA A EQUIPA
-- ###########################################################################

-- =============================================================================
-- 0019 — FEED CLIENTES: COMUNICADOS SÓ PARA A EQUIPA
-- =============================================================================
-- A 0013 abriu os comunicados aos clientes de propósito: na altura o feed do
-- cliente era uma lista única e o comunicado era o que a gestão publicava. Com
-- o feed separado, o cliente passa a ter o «Feed Clientes» — promoções e
-- testemunhos — e o comunicado volta a ser o que sempre foi: um aviso interno.
--
-- O que muda, em concreto:
--
--   1. `kind_so_equipa(kind)` e `pode_ver_kind(kind)` passam a ser a **única**
--      definição de que tipos são internos. Hoje são dois — `comunicado` e
--      `formacao` — mas a regra fica num sítio só, para o próximo tipo não
--      obrigar a mexer em quatro sítios outra vez.
--   2. `pode_ver_conteudo`, a política `content_items_read` e `conteudo_feed`
--      passam a usar essa função. As três concordavam por copy-paste; agora
--      concordam por construção.
--   3. `conteudo_reacoes(item)` dá à gestão a lista de **quem** reagiu. A
--      tabela `content_reactions` já guardava `user_id` desde a 0007 — o que
--      faltava era uma leitura com nome, telefone e província (o `user_id`
--      aponta para `auth.users`, e o PostgREST não consegue embutir `profiles`
--      a partir daí).
--
-- O que **não** muda: o cliente continua a ver promoções e testemunhos, dentro
-- das datas e da província; o visitante sem sessão continua a ver o mesmo; a
-- gestão continua a ser a única que publica (`content_items_write`).
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. QUE TIPOS SÃO INTERNOS
-- -----------------------------------------------------------------------------

/**
 * Um tipo de conteúdo que só a equipa INUKA vê.
 *
 * `IMMUTABLE` de propósito: depende só do argumento, e assim pode entrar numa
 * política sem ser reavaliada por linha.
 */
CREATE OR REPLACE FUNCTION public.kind_so_equipa(p_kind text)
RETURNS boolean
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT p_kind IN ('comunicado', 'formacao');
$$;

/**
 * Posso ver este tipo de conteúdo?
 *
 * Equipa = colaborador, vendedor de loja e gestão (`is_staff()`). Um cliente
 * autenticado e um visitante ficam com promoções e testemunhos.
 */
CREATE OR REPLACE FUNCTION public.pode_ver_kind(p_kind text)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT NOT public.kind_so_equipa(p_kind) OR public.is_staff();
$$;

GRANT EXECUTE ON FUNCTION public.kind_so_equipa(text) TO authenticated, anon;
GRANT EXECUTE ON FUNCTION public.pode_ver_kind(text)   TO authenticated, anon;

-- -----------------------------------------------------------------------------
-- 2. VISIBILIDADE DE UM CONTEÚDO
-- -----------------------------------------------------------------------------
-- Mesma forma da 0013; a lista de tipos passa a vir de `pode_ver_kind`. A
-- cláusula `auth.uid() IS NOT NULL` mantém-se: sem sessão só se vê o que está
-- publicado, é testemunho ou promoção, e a promoção tem de estar a decorrer.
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
              c.kind IN ('testemunho', 'promocao')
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

-- A política tinha a mesma lista de tipos escrita à mão. Agora chama a função.
DROP POLICY IF EXISTS content_items_read ON public.content_items;
CREATE POLICY content_items_read ON public.content_items
  FOR SELECT TO authenticated
  USING (
    public.is_manager()
    OR (
      status = 'publicado'
      AND public.can_see_province(provincia_id)
      AND public.pode_ver_kind(kind)
    )
  );

-- -----------------------------------------------------------------------------
-- 3. FEED
-- -----------------------------------------------------------------------------
-- O corpo é o da 0013; a única diferença é a linha dos tipos, que passa a ser
-- `public.pode_ver_kind(c.kind)`. Um cliente que peça `p_kind = 'comunicado'`
-- recebe uma lista vazia, não um erro.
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
              c.kind IN ('testemunho', 'promocao')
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
-- 4. QUEM REAGIU (GESTÃO)
-- -----------------------------------------------------------------------------
-- A contagem já saía em `conteudo_feed.reacoes`; o que faltava era o nome de
-- quem reagiu. O `user_id` de `content_reactions` aponta para `auth.users` —
-- daí a função e não um embed.
--
-- A resposta traz os totais por tipo de reacção e por papel (cliente/equipa),
-- e a lista ordenada do mais recente para o mais antigo. O telefone e a
-- referência só saem para a gestão: é o que permite reconhecer o cliente sem
-- abrir outra página.
CREATE OR REPLACE FUNCTION public.conteudo_reacoes(p_item_id uuid)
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
    RAISE EXCEPTION 'Só a gestão vê quem reagiu a cada publicação.'
      USING ERRCODE = '42501';
  END IF;

  SELECT jsonb_build_object(
    'total',    count(*),
    'gosto',    count(*) FILTER (WHERE r.reaction = 'gosto'),
    'adoro',    count(*) FILTER (WHERE r.reaction = 'adoro'),
    'util',     count(*) FILTER (WHERE r.reaction = 'util'),
    'clientes', count(*) FILTER (WHERE coalesce(p.role::text, 'customer') = 'customer'),
    'equipa',   count(*) FILTER (WHERE p.role::text IN ('seller', 'store_seller', 'manager')),
    'gente',    coalesce(
                  jsonb_agg(
                    jsonb_build_object(
                      'user_id',    r.user_id,
                      'nome',       coalesce(nullif(p.full_name, ''), 'Cliente'),
                      'telefone',   p.phone,
                      'referencia', p.referencia,
                      'papel',      coalesce(p.role::text, 'customer'),
                      'provincia',  pr.nome,
                      'reacao',     r.reaction,
                      'quando',     r.created_at
                    ) ORDER BY r.created_at DESC
                  ) FILTER (WHERE r.id IS NOT NULL),
                  '[]'::jsonb
                )
  )
  INTO v_out
  FROM public.content_reactions r
  LEFT JOIN public.profiles   p  ON p.id  = r.user_id
  LEFT JOIN public.provincias pr ON pr.id = p.provincia_id
  WHERE r.item_id = p_item_id;

  RETURN v_out;
END;
$$;

GRANT EXECUTE ON FUNCTION public.conteudo_reacoes(uuid) TO authenticated;

-- -----------------------------------------------------------------------------
-- 5. VERIFICAÇÃO
-- -----------------------------------------------------------------------------
-- Um comunicado publicado não é visível a um cliente, mas é visível a um
-- colaborador. Como `pode_ver_kind` depende de quem chama, isto verifica-se com
-- a sessão de cada um (nos testes de `tests/functional.test.mjs`), não aqui.
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public' AND p.proname = 'pode_ver_kind'
  ) THEN
    RAISE EXCEPTION '0019: pode_ver_kind() não foi criada.';
  END IF;
END;
$$;


-- ###########################################################################
-- ##  A GESTÃO REGISTA VENDAS, COM OU SEM COLABORADOR
-- ###########################################################################

-- =============================================================================
-- 0020 — A GESTÃO REGISTA VENDAS, COM OU SEM COLABORADOR
-- =============================================================================
-- Um gestor já conseguia registar uma venda: `is_seller()` inclui o papel
-- `manager` desde a 0001. O que não conseguia era **atribuí-la a outra
-- pessoa** — `register_sale` escrevia sempre `seller_id = auth.uid()`. Na
-- prática, uma venda feita ao balcão da gestão em nome de um colaborador ficava
-- com a comissão do gestor, que não tem taxa nenhuma, e o colaborador não
-- recebia o que lhe competia.
--
-- O que muda:
--
--   1. `register_sale` ganha `p_seller_id` (sétimo argumento, com omissão
--      nula). Nulo = fica com quem registou, como sempre foi. Preenchido = a
--      venda é de quem ali está, com a comissão dele.
--   2. Só a gestão pode escolher outra pessoa; um colaborador que mande o id
--      de outro leva 42501. O alvo tem de ser um colaborador **activo** com
--      ficha em `seller_profiles`, e um gestor provincial só atribui dentro da
--      sua província.
--   3. `register_sale_by_phone` passa o mesmo `p_seller_id`. A carteira e a
--      reserva do telefone vão para o colaborador escolhido — é ele que fica
--      com o cliente, não quem carregou no botão.
--
-- `inventory_movements.created_by` continua a ser quem registou: a mercadoria
-- saiu com essa pessoa à frente, mesmo que a venda conte para outra.
--
-- A assinatura muda (sete argumentos em vez de seis), por isso a função antiga
-- tem de sair — `CREATE OR REPLACE` criava uma segunda ao lado e as chamadas
-- passavam a ser ambíguas.
-- =============================================================================

DROP FUNCTION IF EXISTS public.register_sale(jsonb, uuid, text, public.payment_status, text, text);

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

    v_price := COALESCE(v_prod.promotional_price, v_prod.official_price);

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
-- 2. VENDA COM TELEFONE: A CARTEIRA VAI PARA QUEM VENDEU
-- -----------------------------------------------------------------------------
-- A assinatura ganha o oitavo argumento, por isso a função antiga sai primeiro
-- (mesma razão da `register_sale`: `CREATE OR REPLACE` com assinatura diferente
-- criava uma segunda função ao lado).
DROP FUNCTION IF EXISTS public.register_sale_by_phone(jsonb, text, text, public.payment_status, text, text, text);

CREATE OR REPLACE FUNCTION public.register_sale_by_phone(
  p_items          jsonb,
  p_customer_phone text,
  p_payment_method text DEFAULT NULL,
  p_payment_status public.payment_status DEFAULT 'pending',
  p_notes          text DEFAULT NULL,
  p_client_ref     text DEFAULT NULL,
  p_customer_name  text DEFAULT NULL,
  p_seller_id      uuid DEFAULT NULL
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
    p_items, v_cliente, p_payment_method, p_payment_status, p_notes, p_client_ref, v_seller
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
-- 3. PERMISSÕES
-- -----------------------------------------------------------------------------
REVOKE ALL ON FUNCTION public.register_sale(jsonb, uuid, text, public.payment_status, text, text, uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.register_sale_by_phone(jsonb, text, text, public.payment_status, text, text, text, uuid) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION public.register_sale(jsonb, uuid, text, public.payment_status, text, text, uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.register_sale_by_phone(jsonb, text, text, public.payment_status, text, text, text, uuid) TO authenticated, service_role;

-- -----------------------------------------------------------------------------
-- 4. CONFERÊNCIA
-- -----------------------------------------------------------------------------
DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_proc p
    JOIN pg_namespace n ON n.oid = p.pronamespace
    WHERE n.nspname = 'public' AND p.proname = 'register_sale'
      AND pg_get_function_identity_arguments(p.oid)
          = 'p_items jsonb, p_customer_id uuid, p_payment_method text, p_payment_status payment_status, p_notes text, p_client_ref text, p_seller_id uuid'
  ) THEN
    RAISE EXCEPTION '0020: register_sale não ficou com a assinatura de sete argumentos';
  END IF;
END $$;


-- ###########################################################################
-- ##  DESPESAS E INVESTIMENTO: A COMISSÃO PAGA A EMPRESA
-- ###########################################################################

-- =============================================================================
-- 0021 — DESPESAS E INVESTIMENTO DA EMPRESA
-- =============================================================================
-- O PROBLEMA
-- A comissão de um colaborador só tinha uma saída: dinheiro para a mão dele
-- (XPRESS ou transferência). Mas a empresa também gasta e investe — compra
-- stock, paga rendas, equipamento, marketing — e esse dinheiro não existia em
-- lado nenhum do sistema. Quem quisesse usar a comissão para pagar uma despesa
-- da empresa não tinha por onde, e a gestão não tinha onde registar o que gastou.
--
-- A SOLUÇÃO
-- Uma tabela `despesas` (despesa corrente ou investimento) e um **terceiro
-- destino** no levantamento: em vez de receber, o colaborador aplica a comissão
-- numa despesa da empresa.
--
-- NÃO HÁ UM SEGUNDO LIVRO DE DINHEIRO
-- O dinheiro continua a fechar-se num só sítio: `commission_payouts`. Quando a
-- comissão vai para uma despesa, cria-se na mesma uma linha de pagamento, com
-- `method = 'despesa_empresa'`. Assim `levantamento_resumo()` — que calcula
-- `disponivel = ganho − pago − reservado` — continua certo sem uma linha de
-- código nova: o que foi para a despesa conta como pago, e o saldo baixa.
--
-- AS DUAS PORTAS
--   1. O colaborador, ao levantar, escolhe «Pagar despesa/investimento» em vez
--      de «Receber». Escolhe a despesa (ou escreve em que foi aplicado) e o
--      pedido segue o circuito normal: a gestão aprova e marca como pago.
--   2. A gestão registra a despesa e paga-a logo, descontando do saldo
--      disponível de um colaborador — «retirada para investimento».
--      Fica tudo no histórico dos dois lados.
--
-- IDEMPOTENTE: pode voltar a correr. As funções com assinatura nova são
-- removidas antes de serem criadas (senão ficam duas versões e a chamada por
-- RPC torna-se ambígua).
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. A TABELA
-- -----------------------------------------------------------------------------
-- `valor` é o que a empresa gastou. Quanto já foi coberto por comissões não se
-- guarda: deriva-se dos levantamentos pagos que apontam para esta despesa
-- (`despesa_coberto`). Um número guardado ficava errado no dia em que um
-- pedido fosse rejeitado.
CREATE TABLE IF NOT EXISTS public.despesas (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  referencia    text UNIQUE,
  tipo          text NOT NULL DEFAULT 'despesa',
  categoria     text NOT NULL DEFAULT 'outros',
  descricao     text NOT NULL,
  fornecedor    text,
  valor         numeric(12,2) NOT NULL CHECK (valor > 0),
  provincia_id  uuid REFERENCES public.provincias(id) ON DELETE SET NULL,
  estado        text NOT NULL DEFAULT 'pendente',
  notas         text,
  comprovativo  text,
  criado_por    uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  pago_por      uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  pago_em       timestamptz,
  created_at    timestamptz NOT NULL DEFAULT now(),
  updated_at    timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT despesas_tipo_valido CHECK (tipo IN ('despesa', 'investimento')),
  CONSTRAINT despesas_estado_valido CHECK (estado IN ('pendente', 'paga', 'anulada')),
  CONSTRAINT despesas_categoria_valida CHECK (
    categoria IN (
      'investimento_produto', 'equipamento', 'marketing', 'logistica',
      'instalacoes', 'salarios', 'formacao', 'tecnologia', 'outros'
    )
  ),
  CONSTRAINT despesas_descricao_preenchida CHECK (btrim(descricao) <> '')
);

CREATE INDEX IF NOT EXISTS idx_despesas_estado ON public.despesas (estado, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_despesas_prov   ON public.despesas (provincia_id, estado);
CREATE INDEX IF NOT EXISTS idx_despesas_tipo   ON public.despesas (tipo, estado);

-- Referências `DES-2026-00001`.
CREATE SEQUENCE IF NOT EXISTS public.despesa_seq START 1;

-- O levantamento passa a poder apontar para a despesa que ajudou a pagar.
ALTER TABLE public.levantamentos
  ADD COLUMN IF NOT EXISTS despesa_id uuid REFERENCES public.despesas(id) ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS idx_levantamentos_despesa ON public.levantamentos (despesa_id);

-- `empresa` é o terceiro método: o dinheiro não vai para o colaborador, fica na
-- empresa como pagamento de uma despesa ou investimento.
ALTER TABLE public.levantamentos DROP CONSTRAINT IF EXISTS levantamentos_metodo_valido;
ALTER TABLE public.levantamentos ADD CONSTRAINT levantamentos_metodo_valido
  CHECK (metodo IN ('xpress', 'transferencia', 'empresa'));

COMMENT ON TABLE public.despesas IS
  'Despesas correntes e investimentos da empresa. Podem ser pagos pela tesouraria ou descontados do saldo de comissões de um colaborador.';
COMMENT ON COLUMN public.levantamentos.despesa_id IS
  'Despesa da empresa que este levantamento ajudou a pagar (metodo = empresa).';

-- -----------------------------------------------------------------------------
-- 2. QUANTO JÁ ESTÁ COBERTO
-- -----------------------------------------------------------------------------
-- Soma dos levantamentos **pagos** que apontam para a despesa. Um pedido
-- pendente ou rejeitado não conta: o dinheiro ainda não saiu do saldo.
CREATE OR REPLACE FUNCTION public.despesa_coberto(p_despesa uuid)
RETURNS numeric
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT COALESCE(SUM(l.valor), 0)::numeric(12,2)
  FROM public.levantamentos l
  WHERE l.despesa_id = p_despesa
    AND l.estado = 'pago';
$$;

-- -----------------------------------------------------------------------------
-- 3. REGISTAR
-- -----------------------------------------------------------------------------
-- Só a gestão. A província manda: um gestor provincial só registra despesas da
-- província que gere. Sem província indicada, fica na do gestor — ou na sede,
-- quando é administração nacional (que não tem província no perfil).
CREATE OR REPLACE FUNCTION public.registar_despesa(
  p_descricao     text,
  p_valor         numeric,
  p_tipo          text DEFAULT 'despesa',
  p_categoria     text DEFAULT 'outros',
  p_fornecedor    text DEFAULT NULL,
  p_provincia_id  uuid DEFAULT NULL,
  p_notas         text DEFAULT NULL,
  p_comprovativo  text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_uid  uuid := auth.uid();
  v_prov uuid := p_provincia_id;
  v_tipo text := COALESCE(NULLIF(btrim(COALESCE(p_tipo, '')), ''), 'despesa');
  v_cat  text := COALESCE(NULLIF(btrim(COALESCE(p_categoria, '')), ''), 'outros');
  v_ref  text;
  v_id   uuid;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão registra despesas' USING ERRCODE = '42501';
  END IF;

  IF COALESCE(btrim(COALESCE(p_descricao, '')), '') = '' THEN
    RAISE EXCEPTION 'Descreva a despesa' USING ERRCODE = '22023';
  END IF;

  IF p_valor IS NULL OR p_valor <= 0 THEN
    RAISE EXCEPTION 'Indique um valor válido' USING ERRCODE = '22023';
  END IF;

  IF v_tipo NOT IN ('despesa', 'investimento') THEN
    RAISE EXCEPTION 'Tipo inválido: use despesa ou investimento' USING ERRCODE = '22023';
  END IF;

  IF v_cat NOT IN (
       'investimento_produto', 'equipamento', 'marketing', 'logistica',
       'instalacoes', 'salarios', 'formacao', 'tecnologia', 'outros') THEN
    RAISE EXCEPTION 'Categoria inválida' USING ERRCODE = '22023';
  END IF;

  -- Sem província indicada: a do gestor. A administração nacional não tem
  -- província, por isso cai na sede (`is_default`).
  IF v_prov IS NULL THEN
    v_prov := public.my_province();
    IF v_prov IS NULL THEN
      v_prov := public.default_province();
    END IF;
  END IF;

  IF NOT public.can_manage_province(v_prov) THEN
    RAISE EXCEPTION 'Só pode registar despesas da província que gere' USING ERRCODE = '42501';
  END IF;

  v_ref := 'DES-' || to_char(now(), 'YYYY') || '-' ||
           lpad(nextval('public.despesa_seq')::text, 5, '0');

  INSERT INTO public.despesas (
    referencia, tipo, categoria, descricao, fornecedor, valor,
    provincia_id, notas, comprovativo, criado_por
  )
  VALUES (
    v_ref, v_tipo, v_cat, btrim(p_descricao),
    NULLIF(btrim(COALESCE(p_fornecedor, '')), ''),
    round(p_valor, 2), v_prov,
    NULLIF(btrim(COALESCE(p_notas, '')), ''),
    NULLIF(btrim(COALESCE(p_comprovativo, '')), ''),
    v_uid
  )
  RETURNING id INTO v_id;

  INSERT INTO public.audit_logs (user_id, action, entity, entity_id, new_data)
  VALUES (v_uid, 'despesa_registada', 'despesas', v_id,
          jsonb_build_object('referencia', v_ref, 'tipo', v_tipo,
                             'valor', round(p_valor, 2), 'categoria', v_cat));

  RETURN jsonb_build_object(
    'id', v_id,
    'referencia', v_ref,
    'tipo', v_tipo,
    'valor', round(p_valor, 2),
    'estado', 'pendente'
  );
END;
$$;

-- -----------------------------------------------------------------------------
-- 4. PAGAR
-- -----------------------------------------------------------------------------
-- `p_seller_id` nulo = pagou a tesouraria da empresa (o dinheiro saiu da conta
-- da empresa, não do saldo de ninguém).
--
-- `p_seller_id` preenchido = o valor é descontado do saldo de comissões desse
-- colaborador. É o mesmo mecanismo de `decidir_levantamento`: cria-se uma linha
-- em `commission_payouts` com `method='despesa_empresa'` e fecham-se as
-- comissões mais antigas até cobrir o valor. O saldo dele baixa exactamente
-- como baixaria se tivesse recebido o dinheiro na mão.
CREATE OR REPLACE FUNCTION public.pagar_despesa(
  p_id        uuid,
  p_seller_id uuid DEFAULT NULL,
  p_nota      text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_uid       uuid := auth.uid();
  v_des       public.despesas;
  v_coberto   numeric(12,2);
  v_restante  numeric(12,2);
  v_resumo    jsonb;
  v_disponivel numeric(12,2);
  v_payout    uuid;
  v_prov      uuid;
  v_ref       text;
  v_lev       uuid;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão pode pagar despesas' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_des FROM public.despesas d WHERE d.id = p_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Despesa inexistente' USING ERRCODE = '22023';
  END IF;

  IF NOT public.can_manage_province(v_des.provincia_id) THEN
    RAISE EXCEPTION 'Só pode pagar despesas da província que gere' USING ERRCODE = '42501';
  END IF;

  IF v_des.estado = 'anulada' THEN
    RAISE EXCEPTION 'Esta despesa está anulada' USING ERRCODE = '23514';
  END IF;

  IF v_des.estado = 'paga' THEN
    RAISE EXCEPTION 'Esta despesa já está paga' USING ERRCODE = '23514';
  END IF;

  v_coberto  := public.despesa_coberto(p_id);
  v_restante := GREATEST(v_des.valor - v_coberto, 0);

  IF v_restante <= 0 THEN
    -- Já coberta por comissões mas o estado ficou pendente: fecha-se.
    UPDATE public.despesas
    SET estado = 'paga', pago_em = COALESCE(pago_em, now()),
        pago_por = COALESCE(pago_por, v_uid), updated_at = now()
    WHERE id = p_id;
    RETURN jsonb_build_object('id', p_id, 'estado', 'paga', 'payout_id', NULL,
                              'valor', v_des.valor, 'coberto', v_coberto);
  END IF;

  IF p_seller_id IS NOT NULL THEN
    IF NOT EXISTS (
      SELECT 1 FROM public.seller_profiles sp
      JOIN public.profiles p ON p.id = sp.id
      WHERE sp.id = p_seller_id AND p.is_active
    ) THEN
      RAISE EXCEPTION 'Esse colaborador não existe ou está inactivo' USING ERRCODE = '22023';
    END IF;

    SELECT p.provincia_id INTO v_prov FROM public.profiles p WHERE p.id = p_seller_id;
    IF NOT public.can_manage_province(v_prov) THEN
      RAISE EXCEPTION 'Esse colaborador não é da província que gere' USING ERRCODE = '42501';
    END IF;

    -- Trava o mesmo saldo que um levantamento normal: dois cliques ao mesmo
    -- tempo não podem descontar duas vezes.
    PERFORM pg_advisory_xact_lock(hashtext('levantamento:' || p_seller_id::text));

    v_resumo := public.levantamento_resumo(p_seller_id);

    IF NOT (v_resumo->>'habilitado')::boolean THEN
      RAISE EXCEPTION 'O colaborador ainda não desbloqueou o levantamento (faltam % vendas pagas)',
        (v_resumo->>'vendas_faltam')::int USING ERRCODE = '42501';
    END IF;

    v_disponivel := (v_resumo->>'disponivel')::numeric;

    IF v_restante > v_disponivel THEN
      RAISE EXCEPTION 'O saldo do colaborador (% Kz) não chega para os % Kz que faltam nesta despesa',
        round(v_disponivel), round(v_restante) USING ERRCODE = '42501';
    END IF;

    INSERT INTO public.commission_payouts (seller_id, provincia_id, amount, method, notes, paid_by)
    VALUES (
      p_seller_id, v_prov, v_restante, 'despesa_empresa',
      'Despesa ' || COALESCE(v_des.referencia, v_des.id::text) || ' — ' || v_des.descricao,
      v_uid
    )
    RETURNING id INTO v_payout;

    -- Fecha as comissões mais antigas até cobrir o valor (mesma regra do
    -- levantamento: uma comissão maior do que o resto fica para o pedido
    -- seguinte).
    WITH pend AS (
      SELECT c.id,
             SUM(c.amount) OVER (ORDER BY c.created_at, c.id) AS acumulado
      FROM public.sale_commissions c
      JOIN public.sales s ON s.id = c.sale_id
      WHERE c.seller_id = p_seller_id
        AND c.status = 'pending'
        AND c.amount > 0
        AND s.status = 'completed'
        AND s.payment_status = 'paid'
    )
    UPDATE public.sale_commissions c
    SET status = 'paid', paid_at = now(), payout_id = v_payout, updated_at = now()
    FROM pend
    WHERE c.id = pend.id AND pend.acumulado <= v_restante;

    -- O colaborador tem de ver este dinheiro no histórico dele. Não é um
    -- pedido dele, mas é dinheiro que saiu do saldo — fica registado como um
    -- levantamento já pago, com a despesa e a nota de quem o retirou. Não
    -- reserva nada (`pago` não entra no `reservado`) e não duplica o
    -- pagamento: o valor só conta em `commission_payouts`.
    v_ref := 'LEV-' || to_char(now(), 'YYYY') || '-' ||
             lpad(nextval('public.levantamento_seq')::text, 5, '0');

    INSERT INTO public.levantamentos (
      referencia, seller_id, provincia_id, valor, metodo, dados, estado,
      notas, despesa_id, payout_id, solicitado_em,
      decidido_por, decidido_em, processado_em, pago_em
    )
    VALUES (
      v_ref, p_seller_id, v_prov, v_restante, 'empresa', '{}'::jsonb, 'pago',
      'Retirado pela gestão para pagar a despesa ' ||
        COALESCE(v_des.referencia, v_des.id::text),
      p_id, v_payout, now(), v_uid, now(), now(), now()
    )
    RETURNING id INTO v_lev;
  END IF;

  UPDATE public.despesas
  SET estado    = 'paga',
      pago_em   = now(),
      pago_por  = v_uid,
      notas     = COALESCE(NULLIF(btrim(COALESCE(p_nota, '')), ''), notas),
      updated_at = now()
  WHERE id = p_id;

  INSERT INTO public.audit_logs (user_id, action, entity, entity_id, new_data)
  VALUES (v_uid, 'despesa_paga', 'despesas', p_id,
          jsonb_build_object(
            'valor', v_des.valor,
            'coberto', v_coberto,
            'restante_pago', v_restante,
            'seller_id', p_seller_id,
            'payout_id', v_payout,
            'levantamento_id', v_lev,
            'nota', p_nota
          ));

  RETURN jsonb_build_object(
    'id', p_id,
    'estado', 'paga',
    'payout_id', v_payout,
    'valor', v_des.valor,
    'coberto', v_coberto,
    'pago_agora', v_restante,
    'seller_id', p_seller_id
  );
END;
$$;

-- -----------------------------------------------------------------------------
-- 5. ANULAR
-- -----------------------------------------------------------------------------
-- Só uma despesa por pagar e sem nada coberto. Uma despesa paga é um facto:
-- corrige-se com outra despesa, não se apaga a história.
CREATE OR REPLACE FUNCTION public.anular_despesa(
  p_id     uuid,
  p_motivo text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_uid     uuid := auth.uid();
  v_des     public.despesas;
  v_coberto numeric(12,2);
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão pode anular despesas' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_des FROM public.despesas d WHERE d.id = p_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Despesa inexistente' USING ERRCODE = '22023';
  END IF;

  IF NOT public.can_manage_province(v_des.provincia_id) THEN
    RAISE EXCEPTION 'Só pode anular despesas da província que gere' USING ERRCODE = '42501';
  END IF;

  IF v_des.estado = 'paga' THEN
    RAISE EXCEPTION 'Uma despesa paga não se anula' USING ERRCODE = '23514';
  END IF;

  v_coberto := public.despesa_coberto(p_id);
  IF v_coberto > 0 THEN
    RAISE EXCEPTION 'Esta despesa já tem % Kz cobertos por comissões', round(v_coberto)
      USING ERRCODE = '23514';
  END IF;

  UPDATE public.despesas
  SET estado = 'anulada',
      notas = CASE
                WHEN COALESCE(btrim(COALESCE(p_motivo, '')), '') = '' THEN notas
                ELSE concat_ws(' · ', NULLIF(notas, ''), 'Anulada: ' || btrim(p_motivo))
              END,
      updated_at = now()
  WHERE id = p_id;

  INSERT INTO public.audit_logs (user_id, action, entity, entity_id, old_data, new_data)
  VALUES (v_uid, 'despesa_anulada', 'despesas', p_id,
          jsonb_build_object('estado', v_des.estado, 'valor', v_des.valor),
          jsonb_build_object('estado', 'anulada', 'motivo', p_motivo));

  RETURN jsonb_build_object('id', p_id, 'estado', 'anulada');
END;
$$;

-- -----------------------------------------------------------------------------
-- 6. CONSULTAR — GESTÃO
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.despesas_equipa(
  p_estado text DEFAULT NULL,
  p_tipo   text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_res jsonb;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão pode ver as despesas' USING ERRCODE = '42501';
  END IF;

  SELECT COALESCE(jsonb_agg(linha ORDER BY (linha->>'created_at') DESC), '[]'::jsonb)
  INTO v_res
  FROM (
    SELECT jsonb_build_object(
             'id',          d.id,
             'referencia',  d.referencia,
             'tipo',        d.tipo,
             'categoria',   d.categoria,
             'descricao',   d.descricao,
             'fornecedor',  d.fornecedor,
             'valor',       d.valor,
             'estado',      d.estado,
             'notas',       d.notas,
             'comprovativo', d.comprovativo,
             'provincia_id', d.provincia_id,
             'provincia',   pr.nome,
             'created_at',  d.created_at,
             'pago_em',     d.pago_em,
             'coberto',     public.despesa_coberto(d.id),
             'restante',    GREATEST(d.valor - public.despesa_coberto(d.id), 0),
             'financiadores', COALESCE((
               SELECT jsonb_agg(DISTINCT p.full_name)
               FROM public.levantamentos l
               JOIN public.profiles p ON p.id = l.seller_id
               WHERE l.despesa_id = d.id AND l.estado = 'pago'
             ), '[]'::jsonb)
           ) AS linha
    FROM public.despesas d
    LEFT JOIN public.provincias pr ON pr.id = d.provincia_id
    WHERE public.can_manage_province(d.provincia_id)
      AND (p_estado IS NULL OR d.estado = p_estado)
      AND (p_tipo   IS NULL OR d.tipo   = p_tipo)
  ) t;

  RETURN v_res;
END;
$$;

-- Totais para o topo da página. `mes` é o mês corrente.
CREATE OR REPLACE FUNCTION public.despesas_resumo()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_res jsonb;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão pode ver as despesas' USING ERRCODE = '42501';
  END IF;

  SELECT jsonb_build_object(
           'pendente_valor',   COALESCE(SUM(d.valor) FILTER (WHERE d.estado = 'pendente'), 0),
           'pendente_count',   COUNT(*) FILTER (WHERE d.estado = 'pendente'),
           'despesa_total',    COALESCE(SUM(d.valor) FILTER (WHERE d.estado = 'paga' AND d.tipo = 'despesa'), 0),
           'investimento_total', COALESCE(SUM(d.valor) FILTER (WHERE d.estado = 'paga' AND d.tipo = 'investimento'), 0),
           'mes_valor',        COALESCE(SUM(d.valor) FILTER (
                                 WHERE d.estado = 'paga'
                                   AND d.pago_em >= date_trunc('month', now())), 0),
           'pago_com_comissoes', COALESCE((
             SELECT SUM(p.amount) FROM public.commission_payouts p
             WHERE p.method = 'despesa_empresa'
           ), 0)
         )
  INTO v_res
  FROM public.despesas d
  WHERE public.can_manage_province(d.provincia_id);

  RETURN v_res;
END;
$$;

-- -----------------------------------------------------------------------------
-- 7. CONSULTAR — COLABORADOR
-- -----------------------------------------------------------------------------
-- O que ele pode escolher pagar: despesas por pagar da sua província (ou
-- nacionais, com `provincia_id` nulo), ainda com valor em falta.
CREATE OR REPLACE FUNCTION public.despesas_para_colaborador()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_uid  uuid := auth.uid();
  v_res  jsonb;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'É necessário iniciar sessão' USING ERRCODE = '28000';
  END IF;

  SELECT COALESCE(jsonb_agg(linha ORDER BY (linha->>'created_at') DESC), '[]'::jsonb)
  INTO v_res
  FROM (
    SELECT jsonb_build_object(
             'id',         d.id,
             'referencia', d.referencia,
             'tipo',       d.tipo,
             'categoria',  d.categoria,
             'descricao',  d.descricao,
             'fornecedor', d.fornecedor,
             'valor',      d.valor,
             'coberto',    public.despesa_coberto(d.id),
             'restante',   GREATEST(d.valor - public.despesa_coberto(d.id), 0),
             'provincia',  pr.nome,
             'created_at', d.created_at
           ) AS linha
    FROM public.despesas d
    LEFT JOIN public.provincias pr ON pr.id = d.provincia_id
    WHERE d.estado = 'pendente'
      AND public.can_see_province(d.provincia_id)
      AND GREATEST(d.valor - public.despesa_coberto(d.id), 0) > 0
  ) t;

  RETURN v_res;
END;
$$;

-- -----------------------------------------------------------------------------
-- 8. PEDIR — O LEVANTAMENTO GANHA UM DESTINO
-- -----------------------------------------------------------------------------
-- Assinatura mudou (dois argumentos novos no fim) → DROP antes do CREATE,
-- senão ficam duas versões e a chamada por RPC torna-se ambígua.
DROP FUNCTION IF EXISTS public.solicitar_levantamento(numeric, text, jsonb, text);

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
    RAISE EXCEPTION 'Faltam % vendas confirmadas e pagas para poder levantar',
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
-- 9. DECIDIR — MARCAR COMO PAGO FECHA A DESPESA
-- -----------------------------------------------------------------------------
-- A assinatura não muda, mas o corpo sim: quando o pedido tem destino
-- «empresa», o pagamento leva `method='despesa_empresa'` e a despesa é
-- actualizada. Quando as comissões a cobrem por inteiro, fica «paga».
CREATE OR REPLACE FUNCTION public.decidir_levantamento(
  p_id      uuid,
  p_estado  public.levantamento_status,
  p_nota    text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_lev      public.levantamentos;
  v_payout   uuid;
  v_ok       boolean := false;
  v_des      public.despesas;
  v_coberto  numeric(12,2);
  v_metodo   text;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão pode decidir levantamentos' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_lev FROM public.levantamentos l WHERE l.id = p_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Levantamento inexistente';
  END IF;

  IF NOT public.can_manage_province(v_lev.provincia_id) THEN
    RAISE EXCEPTION 'Só pode gerir levantamentos da província que gere' USING ERRCODE = '42501';
  END IF;

  -- Transições permitidas. Um pedido pago é final; um rejeitado também.
  v_ok := CASE v_lev.estado
            WHEN 'pendente'         THEN p_estado IN ('aprovado', 'rejeitado')
            WHEN 'aprovado'         THEN p_estado IN ('em_processamento', 'rejeitado')
            WHEN 'em_processamento' THEN p_estado IN ('pago', 'rejeitado')
            ELSE false
          END;

  IF NOT v_ok THEN
    RAISE EXCEPTION 'Não é possível passar de % para %', v_lev.estado, p_estado;
  END IF;

  IF p_estado = 'rejeitado' AND COALESCE(btrim(COALESCE(p_nota, '')), '') = '' THEN
    RAISE EXCEPTION 'Indique o motivo da rejeição';
  END IF;

  -- Marcar como PAGO é o único passo que mexe no dinheiro. Aprovar não paga
  -- nada: só liberta o pedido para processamento.
  IF p_estado = 'pago' THEN
    -- `empresa` no levantamento → `despesa_empresa` no pagamento. É o mesmo
    -- dinheiro, só com o destino escrito por extenso no livro de pagamentos.
    v_metodo := CASE WHEN v_lev.metodo = 'empresa' THEN 'despesa_empresa' ELSE v_lev.metodo END;

    IF v_lev.despesa_id IS NOT NULL THEN
      SELECT * INTO v_des FROM public.despesas d WHERE d.id = v_lev.despesa_id;
    END IF;

    INSERT INTO public.commission_payouts (seller_id, provincia_id, amount, method, notes, paid_by)
    VALUES (
      v_lev.seller_id,
      v_lev.provincia_id,
      v_lev.valor,
      v_metodo,
      CASE
        WHEN v_lev.metodo = 'empresa' AND v_des.id IS NOT NULL THEN
          'Levantamento ' || COALESCE(v_lev.referencia, v_lev.id::text) ||
          ' — despesa ' || COALESCE(v_des.referencia, v_des.id::text) ||
          ' (' || v_des.descricao || ')'
        WHEN v_lev.metodo = 'empresa' THEN
          'Levantamento ' || COALESCE(v_lev.referencia, v_lev.id::text) ||
          ' — aplicado em despesa/investimento da empresa'
        ELSE
          'Levantamento ' || COALESCE(v_lev.referencia, v_lev.id::text)
      END,
      auth.uid()
    )
    RETURNING id INTO v_payout;

    -- Fecha as comissões por ordem de antiguidade até cobrir o valor. Uma
    -- comissão maior do que o resto fica pendente e é paga no pedido seguinte.
    WITH pend AS (
      SELECT c.id,
             SUM(c.amount) OVER (ORDER BY c.created_at, c.id) AS acumulado
      FROM public.sale_commissions c
      JOIN public.sales s ON s.id = c.sale_id
      WHERE c.seller_id = v_lev.seller_id
        AND c.status = 'pending'
        AND c.amount > 0
        AND s.status = 'completed'
        AND s.payment_status = 'paid'
    )
    UPDATE public.sale_commissions c
    SET status = 'paid', paid_at = now(), payout_id = v_payout, updated_at = now()
    FROM pend
    WHERE c.id = pend.id AND pend.acumulado <= v_lev.valor;
  END IF;

  UPDATE public.levantamentos l
  SET estado          = p_estado,
      notas           = COALESCE(NULLIF(btrim(COALESCE(p_nota, '')), ''), l.notas),
      motivo_rejeicao = CASE WHEN p_estado = 'rejeitado' THEN btrim(p_nota) ELSE l.motivo_rejeicao END,
      payout_id       = COALESCE(v_payout, l.payout_id),
      decidido_por    = auth.uid(),
      decidido_em     = COALESCE(l.decidido_em, now()),
      processado_em   = CASE WHEN p_estado = 'em_processamento' THEN now() ELSE l.processado_em END,
      pago_em         = CASE WHEN p_estado = 'pago' THEN now() ELSE l.pago_em END,
      updated_at      = now()
  WHERE l.id = p_id;

  -- Depois do UPDATE, para a conta já incluir este pagamento.
  IF p_estado = 'pago' AND v_lev.despesa_id IS NOT NULL AND v_des.id IS NOT NULL THEN
    v_coberto := public.despesa_coberto(v_lev.despesa_id);

    IF v_coberto >= v_des.valor THEN
      UPDATE public.despesas d
      SET estado = 'paga', pago_em = COALESCE(d.pago_em, now()),
          pago_por = COALESCE(d.pago_por, auth.uid()), updated_at = now()
      WHERE d.id = v_des.id AND d.estado = 'pendente';
    END IF;
  END IF;

  INSERT INTO public.audit_logs (user_id, action, entity, entity_id, old_data, new_data)
  VALUES (auth.uid(), 'levantamento_' || p_estado::text, 'levantamentos', p_id,
          jsonb_build_object('estado', v_lev.estado),
          jsonb_build_object('estado', p_estado, 'valor', v_lev.valor,
                             'metodo', v_metodo, 'nota', p_nota));

  RETURN jsonb_build_object(
    'id', p_id,
    'estado', p_estado,
    'payout_id', v_payout,
    'resumo', public.levantamento_resumo(v_lev.seller_id)
  );
END;
$$;

-- -----------------------------------------------------------------------------
-- 10. O SALDO PASSA A MOSTRAR O QUE FOI PARA DESPESAS
-- -----------------------------------------------------------------------------
-- `pago` já inclui estes pagamentos (são linhas de `commission_payouts`), por
-- isso `disponivel` estava certo sem mexer. O campo novo é só leitura: quanto
-- do que já saiu foi aplicado em despesas da empresa.
CREATE OR REPLACE FUNCTION public.levantamento_resumo(p_seller uuid DEFAULT auth.uid())
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_minimo     int := 5;
  v_vendas     int;
  v_operacoes  int;
  v_ganho      numeric(12,2);
  v_pendente   numeric(12,2);
  v_pago       numeric(12,2);
  v_reservado  numeric(12,2);
  v_disponivel numeric(12,2);
  v_despesas   numeric(12,2);
  v_cfg        jsonb;
BEGIN
  IF p_seller IS DISTINCT FROM auth.uid() AND NOT public.is_manager() THEN
    RAISE EXCEPTION 'Sem permissão para ver o saldo de outra pessoa' USING ERRCODE = '42501';
  END IF;

  SELECT value INTO v_cfg FROM public.platform_settings WHERE key = 'levantamento';
  IF v_cfg IS NOT NULL AND jsonb_typeof(v_cfg->'vendas_minimas') = 'number' THEN
    v_minimo := GREATEST((v_cfg->>'vendas_minimas')::int, 0);
  END IF;

  -- Vendas confirmadas e pagas: é o que conta para o desbloqueio.
  -- Cada unidade de produto é uma venda. Uma venda antiga, registada sem linhas
  -- de detalhe, continua a valer 1 — os dados existentes não mudam de leitura.
  SELECT COALESCE(SUM(GREATEST(COALESCE(it.unidades, 0), 1)), 0)::int INTO v_vendas
  FROM public.sales s
  LEFT JOIN LATERAL (
    SELECT SUM(si.quantity)::int AS unidades
    FROM public.sale_items si
    WHERE si.sale_id = s.id
  ) it ON TRUE
  WHERE s.seller_id = p_seller
    AND s.status = 'completed'
    AND s.payment_status = 'paid';

  -- Quantas operações (registos de venda) deram origem a essas vendas.
  SELECT COUNT(*)::int INTO v_operacoes
  FROM public.sales s
  WHERE s.seller_id = p_seller
    AND s.status = 'completed'
    AND s.payment_status = 'paid';

  SELECT COALESCE(SUM(c.amount), 0) INTO v_ganho
  FROM public.sale_commissions c
  JOIN public.sales s ON s.id = c.sale_id
  WHERE c.seller_id = p_seller
    AND c.status <> 'cancelled'
    AND s.status = 'completed'
    AND s.payment_status = 'paid';

  -- Ainda por pagar ao colaborador: vendas por confirmar/pagar, e vendas
  -- canceladas ficam de fora (o gatilho marca-as 'cancelled').
  SELECT COALESCE(SUM(c.amount), 0) INTO v_pendente
  FROM public.sale_commissions c
  JOIN public.sales s ON s.id = c.sale_id
  WHERE c.seller_id = p_seller
    AND c.status <> 'cancelled'
    AND NOT (s.status = 'completed' AND s.payment_status = 'paid');

  SELECT COALESCE(SUM(p.amount), 0) INTO v_pago
  FROM public.commission_payouts p
  WHERE p.seller_id = p_seller;

  -- Fatia desse total que foi para despesas/investimento da empresa.
  SELECT COALESCE(SUM(p.amount), 0) INTO v_despesas
  FROM public.commission_payouts p
  WHERE p.seller_id = p_seller
    AND p.method = 'despesa_empresa';

  SELECT COALESCE(SUM(l.valor), 0) INTO v_reservado
  FROM public.levantamentos l
  WHERE l.seller_id = p_seller
    AND l.estado IN ('pendente', 'aprovado', 'em_processamento');

  v_disponivel := GREATEST(v_ganho - v_pago - v_reservado, 0);

  RETURN jsonb_build_object(
    'seller_id',       p_seller,
    'vendas_pagas',    v_vendas,
    'vendas_registadas', v_operacoes,
    'vendas_minimas',  v_minimo,
    'vendas_faltam',   GREATEST(v_minimo - v_vendas, 0),
    'habilitado',      v_vendas >= v_minimo,
    'comissoes_ganhas',   v_ganho,
    'comissoes_pendentes', v_pendente,
    'total_pago',      v_pago,
    'pago_em_despesas', v_despesas,
    'reservado',       v_reservado,
    'disponivel',      v_disponivel,
    'taxa',            public.taxa_comissao_efetiva(p_seller)
  );
END;
$$;

-- -----------------------------------------------------------------------------
-- 11. HISTÓRICO DO COLABORADOR — COM O DESTINO
-- -----------------------------------------------------------------------------
-- A coluna nova muda o tipo de retorno → DROP antes do CREATE.
DROP FUNCTION IF EXISTS public.meus_levantamentos(int);

CREATE OR REPLACE FUNCTION public.meus_levantamentos(p_limite int DEFAULT 50)
RETURNS TABLE (
  id            uuid,
  referencia    text,
  valor         numeric,
  metodo        text,
  estado        public.levantamento_status,
  solicitado_em timestamptz,
  pago_em       timestamptz,
  motivo        text,
  despesa       text
)
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT l.id, l.referencia, l.valor, l.metodo, l.estado,
         l.solicitado_em, l.pago_em,
         COALESCE(l.motivo_rejeicao, l.notas),
         -- Referência + descrição da despesa, quando o dinheiro foi para lá.
         CASE
           WHEN l.despesa_id IS NULL THEN NULL
           ELSE COALESCE(d.referencia, 'Despesa') || ' · ' || d.descricao
         END
  FROM public.levantamentos l
  LEFT JOIN public.despesas d ON d.id = l.despesa_id
  WHERE l.seller_id = auth.uid()
  ORDER BY l.solicitado_em DESC
  LIMIT GREATEST(COALESCE(p_limite, 50), 1);
$$;

-- -----------------------------------------------------------------------------
-- 12. PAINEL DA GESTÃO — O PEDIDO MOSTRA A DESPESA
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.levantamentos_equipa(p_estado text DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_res jsonb;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão pode ver os levantamentos' USING ERRCODE = '42501';
  END IF;

  SELECT COALESCE(jsonb_agg(linha ORDER BY (linha->>'solicitado_em') DESC), '[]'::jsonb)
  INTO v_res
  FROM (
    SELECT jsonb_build_object(
             'id',            l.id,
             'referencia',    l.referencia,
             'valor',         l.valor,
             'metodo',        l.metodo,
             'estado',        l.estado,
             'dados',         l.dados,
             'notas',         l.notas,
             'motivo',        l.motivo_rejeicao,
             'solicitado_em', l.solicitado_em,
             'pago_em',       l.pago_em,
             'seller_id',     l.seller_id,
             'seller_nome',   p.full_name,
             'seller_ref',    p.referencia,
             'seller_phone',  p.phone,
             'provincia',     pr.nome,
             'despesa_id',    l.despesa_id,
             'despesa_ref',   d.referencia,
             'despesa_desc',  d.descricao
           ) AS linha
    FROM public.levantamentos l
    JOIN public.profiles p   ON p.id  = l.seller_id
    LEFT JOIN public.provincias pr ON pr.id = l.provincia_id
    LEFT JOIN public.despesas d ON d.id = l.despesa_id
    WHERE public.can_manage_province(l.provincia_id)
      AND (p_estado IS NULL OR l.estado::text = p_estado)
  ) t;

  RETURN v_res;
END;
$$;

-- -----------------------------------------------------------------------------
-- 13. RLS E ACESSOS
-- -----------------------------------------------------------------------------
ALTER TABLE public.despesas ENABLE ROW LEVEL SECURITY;

-- A gestão lê as despesas da província que gere. O colaborador lê as que estão
-- por pagar e que pode ajudar a pagar — precisa delas para escolher no painel
-- de levantamento. As anuladas e as pagas não lhe dizem respeito.
DROP POLICY IF EXISTS despesas_select ON public.despesas;
CREATE POLICY despesas_select ON public.despesas
  FOR SELECT TO authenticated
  USING (
    (public.is_manager() AND public.can_manage_province(provincia_id))
    OR (
      estado = 'pendente'
      AND public.is_seller()
      AND public.can_see_province(provincia_id)
    )
  );

-- Sem INSERT/UPDATE directo: tudo passa pelas funções acima, que validam
-- província, estado e saldo. Uma escrita directa conseguia marcar uma despesa
-- como paga sem criar o pagamento correspondente.
DROP POLICY IF EXISTS despesas_manager_write ON public.despesas;
CREATE POLICY despesas_manager_write ON public.despesas
  FOR ALL TO authenticated
  USING (public.is_manager() AND public.can_manage_province(provincia_id))
  WITH CHECK (public.is_manager() AND public.can_manage_province(provincia_id));

GRANT SELECT ON public.despesas TO authenticated;

GRANT EXECUTE ON FUNCTION public.despesa_coberto(uuid)                 TO authenticated;
GRANT EXECUTE ON FUNCTION public.registar_despesa(text, numeric, text, text, text, uuid, text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.pagar_despesa(uuid, uuid, text)       TO authenticated;
GRANT EXECUTE ON FUNCTION public.anular_despesa(uuid, text)            TO authenticated;
GRANT EXECUTE ON FUNCTION public.despesas_equipa(text, text)           TO authenticated;
GRANT EXECUTE ON FUNCTION public.despesas_resumo()                     TO authenticated;
GRANT EXECUTE ON FUNCTION public.despesas_para_colaborador()           TO authenticated;
GRANT EXECUTE ON FUNCTION public.solicitar_levantamento(numeric, text, jsonb, text, text, uuid) TO authenticated;

-- -----------------------------------------------------------------------------
-- 14. VERIFICAÇÃO
-- -----------------------------------------------------------------------------
-- Falha alto se as assinaturas não forem as esperadas: um DROP a menos deixa
-- duas versões da mesma função e a chamada por RPC responde PGRST203.
DO $$
DECLARE
  v_n int;
BEGIN
  SELECT COUNT(*) INTO v_n
  FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
  WHERE n.nspname = 'public' AND p.proname = 'solicitar_levantamento';

  IF v_n <> 1 THEN
    RAISE EXCEPTION 'solicitar_levantamento tem % versões (esperava 1)', v_n;
  END IF;

  SELECT COUNT(*) INTO v_n
  FROM pg_proc p JOIN pg_namespace n ON n.oid = p.pronamespace
  WHERE n.nspname = 'public' AND p.proname = 'meus_levantamentos';

  IF v_n <> 1 THEN
    RAISE EXCEPTION 'meus_levantamentos tem % versões (esperava 1)', v_n;
  END IF;
END $$;


-- ###########################################################################
-- ##  ACTIVO DA PROVÍNCIA: O QUE SOBRA DEPOIS DAS DESPESAS
-- ###########################################################################

-- =============================================================================
-- 0022 — ACTIVO DA PROVÍNCIA
-- =============================================================================
-- O PROBLEMA
-- A gestão via quanto vendeu e quanto gastou, mas não via o que sobra. Uma
-- despesa registada ficava numa lista, sem responder à pergunta que a direcção
-- faz todos os meses: «esta província ainda tem activo, ou já gastou mais do
-- que aquilo que gerou?» Sem esse número, gastar a mais só se descobria tarde.
--
-- A SOLUÇÃO
-- Uma função só — `activo_provincia()` — que devolve, para cada província:
--
--   activo_total    = vendas (não canceladas) + investimento já pago
--   despesas_total  = despesas pagas + investimento pago
--                     + o que já saiu do saldo da equipa
--                     + o que ainda falta pagar
--                     (as anuladas não contam: não aconteceram)
--   activo_liquido  = activo_total − despesas_total
--   excedido        = despesas_total > activo_total
--
-- «Por pagar» é o que falta mesmo: uma despesa de 12 000 já coberta em 5 000
-- por comissões deve 7 000, e não 12 000.
--
-- Porque é que o investimento entra dos dois lados: comprar equipamento não é
-- perder dinheiro — é trocar dinheiro por um bem que fica. Somando-o ao activo
-- e à despesa, o efeito no activo líquido é zero, que é o correcto. Só a
-- despesa corrente e o que está por pagar é que fazem o activo descer.
--
-- `activo_liquido` fica, por isso, igual a `vendas − despesas pagas − por pagar`.
--
-- QUEM VÊ O QUÊ
-- A administração nacional vê o país inteiro (e o maior activo de todas as
-- províncias). Um gestor provincial vê apenas a sua — a função ignora qualquer
-- `p_provincia_id` vindo de quem não é nacional.
--
-- NÃO GUARDA NADA
-- Tudo é derivado das vendas e das despesas no momento da leitura. Um número
-- guardado ficava errado no dia em que uma despesa fosse anulada ou paga.
--
-- IDEMPOTENTE: pode voltar a correr.
-- =============================================================================

CREATE OR REPLACE FUNCTION public.activo_provincia(p_provincia_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_prov   uuid;
  v_linhas jsonb;
  v_total  jsonb;
  v_max    jsonb;
  v_risco  int;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gerência pode consultar o activo' USING ERRCODE = '42501';
  END IF;

  -- A administração nacional escolhe a província (ou vê o país inteiro);
  -- um gestor provincial vê sempre a sua, mesmo que peça outra.
  IF public.is_national() THEN
    v_prov := p_provincia_id;
  ELSE
    v_prov := public.my_province();
  END IF;

  WITH vendas AS (
    SELECT COALESCE(s.provincia_id, public.default_province()) AS pid,
           COALESCE(SUM(s.total_amount), 0)::numeric AS valor,
           COUNT(*) AS qtd
    FROM public.sales s
    WHERE s.status <> 'cancelled'
    GROUP BY 1
  ),
  gastos AS (
    SELECT COALESCE(d.provincia_id, public.default_province()) AS pid,
           COALESCE(SUM(d.valor) FILTER (WHERE d.estado = 'paga' AND d.tipo = 'despesa'), 0)::numeric AS pagas,
           COALESCE(SUM(d.valor) FILTER (WHERE d.estado = 'paga' AND d.tipo = 'investimento'), 0)::numeric AS investimento,
           -- O que falta mesmo: uma despesa de 12 000 já coberta em 5 000 por
           -- comissões só deve 7 000. Contar os 12 000 inflacionava o passivo.
           COALESCE(SUM(GREATEST(d.valor - public.despesa_coberto(d.id), 0))
                    FILTER (WHERE d.estado = 'pendente'), 0)::numeric AS por_pagar,
           -- A parte de uma despesa por pagar que já saiu do saldo da equipa.
           COALESCE(SUM(LEAST(public.despesa_coberto(d.id), d.valor))
                    FILTER (WHERE d.estado = 'pendente'), 0)::numeric AS ja_coberto,
           COUNT(*) FILTER (WHERE d.estado = 'pendente') AS pendentes
    FROM public.despesas d
    WHERE d.estado <> 'anulada'
    GROUP BY 1
  ),
  base AS (
    SELECT pr.id,
           pr.nome,
           pr.codigo,
           COALESCE(v.valor, 0)        AS vendas,
           COALESCE(v.qtd, 0)          AS vendas_count,
           COALESCE(g.pagas, 0)        AS despesas_pagas,
           COALESCE(g.investimento, 0) AS investimento_pago,
           COALESCE(g.por_pagar, 0)    AS por_pagar,
           COALESCE(g.ja_coberto, 0)   AS ja_coberto,
           COALESCE(g.pendentes, 0)    AS pendentes_count
    FROM public.provincias pr
    LEFT JOIN vendas v ON v.pid = pr.id
    LEFT JOIN gastos g ON g.pid = pr.id
    WHERE v_prov IS NULL OR pr.id = v_prov
  )
  SELECT COALESCE(
           jsonb_agg(linha ORDER BY (linha->>'activo_total')::numeric DESC, linha->>'nome'),
           '[]'::jsonb
         )
  INTO v_linhas
  FROM (
    SELECT jsonb_build_object(
             'id',                id,
             'nome',              nome,
             'codigo',            codigo,
             'vendas',            vendas,
             'vendas_count',      vendas_count,
             'despesas_pagas',    despesas_pagas,
             'investimento_pago', investimento_pago,
             'por_pagar',         por_pagar,
             'ja_coberto',        ja_coberto,
             'pendentes_count',   pendentes_count,
             'despesas_total',    despesas_pagas + investimento_pago + ja_coberto + por_pagar,
             'activo_total',      vendas + investimento_pago,
             -- O investimento soma e subtrai: fica só o que sobra das vendas
             -- depois de pagar o corrente e o que está por pagar.
             'activo_liquido',    vendas - despesas_pagas - ja_coberto - por_pagar,
             'excedido',          (despesas_pagas + investimento_pago + ja_coberto + por_pagar)
                                    > (vendas + investimento_pago),
             'cobertura',         CASE
                                    WHEN (despesas_pagas + investimento_pago + ja_coberto + por_pagar) > 0
                                      THEN round(
                                        100 * (vendas + investimento_pago)
                                        / (despesas_pagas + investimento_pago + ja_coberto + por_pagar)
                                      )
                                    ELSE 100
                                  END
           ) AS linha
    FROM base
  ) t;

  SELECT jsonb_build_object(
           'vendas',            COALESCE(SUM((l->>'vendas')::numeric), 0),
           'vendas_count',      COALESCE(SUM((l->>'vendas_count')::int), 0),
           'despesas_pagas',    COALESCE(SUM((l->>'despesas_pagas')::numeric), 0),
           'investimento_pago', COALESCE(SUM((l->>'investimento_pago')::numeric), 0),
           'por_pagar',         COALESCE(SUM((l->>'por_pagar')::numeric), 0),
           'ja_coberto',        COALESCE(SUM((l->>'ja_coberto')::numeric), 0),
           'pendentes_count',   COALESCE(SUM((l->>'pendentes_count')::int), 0),
           'despesas_total',    COALESCE(SUM((l->>'despesas_total')::numeric), 0),
           'activo_total',      COALESCE(SUM((l->>'activo_total')::numeric), 0),
           'activo_liquido',    COALESCE(SUM((l->>'activo_liquido')::numeric), 0)
         )
  INTO v_total
  FROM jsonb_array_elements(v_linhas) l;

  IF v_total IS NULL THEN
    v_total := jsonb_build_object(
      'vendas', 0, 'vendas_count', 0,
      'despesas_pagas', 0, 'investimento_pago', 0,
      'por_pagar', 0, 'ja_coberto', 0, 'pendentes_count', 0,
      'despesas_total', 0, 'activo_total', 0, 'activo_liquido', 0
    );
  END IF;

  v_total := v_total || jsonb_build_object(
    'excedido',  (v_total->>'despesas_total')::numeric > (v_total->>'activo_total')::numeric,
    'cobertura', CASE
                   WHEN (v_total->>'despesas_total')::numeric > 0
                     THEN round(
                       100 * (v_total->>'activo_total')::numeric
                       / (v_total->>'despesas_total')::numeric
                     )
                   ELSE 100
                 END
  );

  -- A província com o activo total mais alto. É o número que a direcção pede:
  -- «qual é o máximo do país?» — e não uma média que esconde a melhor praça.
  SELECT x INTO v_max
  FROM jsonb_array_elements(v_linhas) AS e(x)
  ORDER BY (x->>'activo_total')::numeric DESC
  LIMIT 1;

  SELECT COUNT(*) INTO v_risco
  FROM jsonb_array_elements(v_linhas) l
  WHERE (l->>'excedido')::boolean;

  RETURN jsonb_build_object(
    'scope',        CASE WHEN v_prov IS NULL THEN 'nacional' ELSE 'provincial' END,
    'provincia_id', v_prov,
    'provincia',    (SELECT pr.nome FROM public.provincias pr WHERE pr.id = v_prov),
    'linhas',       v_linhas,
    'total',        v_total,
    'maximo',       v_max,
    'em_risco',     v_risco
  );
END;
$$;

COMMENT ON FUNCTION public.activo_provincia(uuid) IS
  'Activo por província: vendas + investimento pago − (despesas pagas + por pagar). Devolve o total, o máximo do país e quantas províncias já gastaram mais do que geraram.';

GRANT EXECUTE ON FUNCTION public.activo_provincia(uuid) TO authenticated;


-- ###########################################################################
-- ##  SALDO CONTABILÍSTICO (META DO GESTOR) E VISÃO DA EMPRESA
-- ###########################################################################

-- =============================================================================
-- 0023 — SALDO CONTABILÍSTICO E VISÃO DA EMPRESA
-- =============================================================================
-- O PROBLEMA
-- O activo era sempre calculado pela máquina: vendas + investimento. Mas quem
-- conhece o valor real da empresa é o gestor — ele olha para o stock, para o
-- que está na delegação, e sabe quanto aquilo vale. Uma fórmula automática
-- nunca chega lá: o stock pode estar avaliado abaixo do preço de venda, pode
-- haver material que não passou por aqui, pode haver dívidas que ninguém
-- registou.
--
-- A SOLUÇÃO
-- Uma tabela `saldos_contabilisticos` onde a gestão **escreve** o valor que
-- apurou. Esse valor passa a ser o activo da província (ou da empresa toda, se
-- for a administração nacional) e funciona como **meta**: é contra ele que as
-- despesas são descontadas e é ele que diz se a província está acima ou abaixo.
--
-- NÃO É AUTOMÁTICO — MAS NÃO SE PERDE O AUTOMÁTICO
-- Quando há saldo definido, `activo_total` é o valor do gestor (`origem =
-- 'gestor'`). O cálculo automático continua a ser devolvido em
-- `activo_calculado` (vendas + investimento), para o gestor poder comparar o
-- que declarou com o que o sistema vê. Sem saldo definido, tudo funciona como
-- antes (`origem = 'automatico'`) — nenhuma província fica sem número.
--
-- O STOCK AO LADO DO FORMULÁRIO
-- `activo_provincia()` passa a devolver também o valor do stock a preço
-- oficial. É a análise que o gestor faz para escrever o saldo; tê-la ao lado
-- do campo evita andar a somar à mão noutra página.
--
-- UM SALDO POR PROVÍNCIA, E UM DA EMPRESA
-- `provincia_id` nulo = saldo da empresa toda (só a administração nacional o
-- define). Um gestor provincial define apenas o da sua província.
--
-- IDEMPOTENTE: pode voltar a correr.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. TABELA
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.saldos_contabilisticos (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  -- NULL = saldo da empresa toda (sede / administração nacional).
  provincia_id  uuid REFERENCES public.provincias(id) ON DELETE CASCADE,
  valor         numeric(14,2) NOT NULL CHECK (valor >= 0),
  nota          text,
  definido_por  uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at    timestamptz NOT NULL DEFAULT now(),
  updated_at    timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT saldo_nota_preenchida CHECK (nota IS NULL OR btrim(nota) <> '')
);

-- Um saldo por província, e um só da empresa. Índices parciais porque, em SQL,
-- dois NULL não colidem num índice único normal — a empresa acabaria com
-- vários saldos «nacionais».
CREATE UNIQUE INDEX IF NOT EXISTS saldos_provincia_unico
  ON public.saldos_contabilisticos (provincia_id) WHERE provincia_id IS NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS saldos_empresa_unico
  ON public.saldos_contabilisticos ((true)) WHERE provincia_id IS NULL;

DROP TRIGGER IF EXISTS trg_saldos_updated ON public.saldos_contabilisticos;
CREATE TRIGGER trg_saldos_updated
  BEFORE UPDATE ON public.saldos_contabilisticos
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

COMMENT ON TABLE public.saldos_contabilisticos IS
  'Saldo contabilístico declarado pela gestão (meta do activo). Substitui o cálculo automático como activo total; o automático continua visível em activo_calculado.';

-- -----------------------------------------------------------------------------
-- 2. RLS
-- -----------------------------------------------------------------------------
ALTER TABLE public.saldos_contabilisticos ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS saldos_read ON public.saldos_contabilisticos;
CREATE POLICY saldos_read ON public.saldos_contabilisticos
  FOR SELECT TO authenticated
  USING (public.is_manager() AND public.can_manage_province(provincia_id));

DROP POLICY IF EXISTS saldos_write ON public.saldos_contabilisticos;
CREATE POLICY saldos_write ON public.saldos_contabilisticos
  FOR ALL TO authenticated
  USING (public.is_manager() AND public.can_manage_province(provincia_id))
  WITH CHECK (public.is_manager() AND public.can_manage_province(provincia_id));

-- -----------------------------------------------------------------------------
-- 3. DEFINIR O SALDO
-- -----------------------------------------------------------------------------
-- `p_valor` é o número que o gestor apurou. Fica a ser a meta da província
-- (ou da empresa, quando `p_provincia_id` é nulo e quem chama é nacional).
CREATE OR REPLACE FUNCTION public.definir_saldo_contabilistico(
  p_valor        numeric,
  p_provincia_id uuid DEFAULT NULL,
  p_nota         text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_uid      uuid := auth.uid();
  v_prov     uuid := p_provincia_id;
  v_nota     text := NULLIF(btrim(COALESCE(p_nota, '')), '');
  v_anterior numeric;
  v_id       uuid;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão define o saldo contabilístico' USING ERRCODE = '42501';
  END IF;

  IF p_valor IS NULL OR p_valor < 0 THEN
    RAISE EXCEPTION 'Indique um valor válido para o saldo' USING ERRCODE = '22023';
  END IF;

  -- Um gestor provincial define sempre o saldo da província que gere, mesmo
  -- que peça outra. A nacional escolhe (ou deixa nulo = empresa toda).
  IF NOT public.is_national() THEN
    v_prov := public.my_province();
  END IF;

  IF NOT public.can_manage_province(v_prov) THEN
    RAISE EXCEPTION 'Só pode definir o saldo da província que gere' USING ERRCODE = '42501';
  END IF;

  SELECT valor INTO v_anterior
  FROM public.saldos_contabilisticos
  WHERE provincia_id IS NOT DISTINCT FROM v_prov;

  UPDATE public.saldos_contabilisticos
     SET valor = round(p_valor, 2),
         nota = v_nota,
         definido_por = v_uid,
         updated_at = now()
   WHERE provincia_id IS NOT DISTINCT FROM v_prov
  RETURNING id INTO v_id;

  IF v_id IS NULL THEN
    INSERT INTO public.saldos_contabilisticos (provincia_id, valor, nota, definido_por)
    VALUES (v_prov, round(p_valor, 2), v_nota, v_uid)
    RETURNING id INTO v_id;
  END IF;

  INSERT INTO public.audit_logs (user_id, action, entity, entity_id, old_data, new_data)
  VALUES (v_uid, 'saldo_contabilistico_definido', 'saldos_contabilisticos', v_id,
          jsonb_build_object('valor', v_anterior, 'provincia_id', v_prov),
          jsonb_build_object('valor', round(p_valor, 2), 'nota', v_nota));

  RETURN jsonb_build_object(
    'id', v_id,
    'provincia_id', v_prov,
    'provincia', (SELECT pr.nome FROM public.provincias pr WHERE pr.id = v_prov),
    'valor', round(p_valor, 2),
    'anterior', v_anterior,
    'nota', v_nota
  );
END;
$$;

-- -----------------------------------------------------------------------------
-- 4. VOLTAR AO AUTOMÁTICO
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.limpar_saldo_contabilistico(p_provincia_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_uid     uuid := auth.uid();
  v_prov    uuid := p_provincia_id;
  v_apagado int := 0;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão altera o saldo contabilístico' USING ERRCODE = '42501';
  END IF;

  IF NOT public.is_national() THEN
    v_prov := public.my_province();
  END IF;

  IF NOT public.can_manage_province(v_prov) THEN
    RAISE EXCEPTION 'Só pode alterar o saldo da província que gere' USING ERRCODE = '42501';
  END IF;

  DELETE FROM public.saldos_contabilisticos
  WHERE provincia_id IS NOT DISTINCT FROM v_prov;
  GET DIAGNOSTICS v_apagado = ROW_COUNT;

  IF v_apagado > 0 THEN
    INSERT INTO public.audit_logs (user_id, action, entity, old_data)
    VALUES (v_uid, 'saldo_contabilistico_removido', 'saldos_contabilisticos',
            jsonb_build_object('provincia_id', v_prov));
  END IF;

  RETURN jsonb_build_object(
    'removido', v_apagado > 0,
    'provincia_id', v_prov
  );
END;
$$;

-- -----------------------------------------------------------------------------
-- 5. LER O QUE ESTÁ DEFINIDO
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.saldo_contabilistico(p_provincia_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_prov uuid;
  v_res  jsonb;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão consulta o saldo contabilístico' USING ERRCODE = '42501';
  END IF;

  IF public.is_national() THEN
    v_prov := p_provincia_id;
  ELSE
    v_prov := public.my_province();
  END IF;

  SELECT COALESCE(jsonb_agg(
           jsonb_build_object(
             'id',           s.id,
             'provincia_id', s.provincia_id,
             'provincia',    pr.nome,
             'valor',        s.valor,
             'nota',         s.nota,
             'definido_por', (SELECT p.full_name FROM public.profiles p WHERE p.id = s.definido_por),
             'updated_at',   s.updated_at
           ) ORDER BY pr.nome NULLS FIRST
         ), '[]'::jsonb)
  INTO v_res
  FROM public.saldos_contabilisticos s
  LEFT JOIN public.provincias pr ON pr.id = s.provincia_id
  WHERE public.can_manage_province(s.provincia_id)
    AND (v_prov IS NULL OR s.provincia_id = v_prov);

  RETURN v_res;
END;
$$;

-- -----------------------------------------------------------------------------
-- 6. QUANTO VALE O STOCK
-- -----------------------------------------------------------------------------
-- A preço oficial: é o valor estável de referência, não o preço de campanha.
-- `quantidade` é o que está fisicamente na prateleira (reservas incluídas —
-- o produto existe, está é prometido a alguém).
CREATE OR REPLACE FUNCTION public.stock_valor(p_provincia_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_prov uuid;
  v_res  jsonb;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão consulta o valor do stock' USING ERRCODE = '42501';
  END IF;

  IF public.is_national() THEN
    v_prov := p_provincia_id;
  ELSE
    v_prov := public.my_province();
  END IF;

  WITH linhas AS (
    SELECT i.id,
           i.quantity,
           i.low_stock_threshold,
           p.name,
           p.official_price,
           COALESCE(i.quantity * p.official_price, 0)::numeric AS valor
    FROM public.inventory i
    JOIN public.products p ON p.id = i.product_id
    WHERE p.is_active
      AND (v_prov IS NULL OR COALESCE(i.provincia_id, public.default_province()) = v_prov)
  )
  SELECT jsonb_build_object(
           'unidades',   COALESCE(SUM(quantity), 0),
           'valor',      COALESCE(SUM(valor), 0),
           'produtos',   COUNT(DISTINCT name),
           'sem_stock',  COUNT(*) FILTER (WHERE quantity = 0),
           'baixo',      COUNT(*) FILTER (WHERE quantity > 0 AND quantity <= low_stock_threshold),
           'top',        COALESCE((
             SELECT jsonb_agg(t ORDER BY (t->>'valor')::numeric DESC)
             FROM (
               SELECT jsonb_build_object(
                        'nome', name,
                        'unidades', SUM(quantity),
                        'valor', SUM(valor)
                      ) AS t
               FROM linhas
               GROUP BY name
               ORDER BY SUM(valor) DESC
               LIMIT 8
             ) x
           ), '[]'::jsonb)
         )
  INTO v_res
  FROM linhas;

  RETURN v_res;
END;
$$;

-- -----------------------------------------------------------------------------
-- 7. ACTIVO — COM O SALDO DO GESTOR À FRENTE
-- -----------------------------------------------------------------------------
-- Substitui a versão da 0022. Assinatura igual, por isso `CREATE OR REPLACE`
-- chega — não ficam duas versões ambíguas.
CREATE OR REPLACE FUNCTION public.activo_provincia(p_provincia_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_prov       uuid;
  v_linhas     jsonb;
  v_total      jsonb;
  v_max        jsonb;
  v_risco      int;
  v_saldo_nac  numeric;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gerência pode consultar o activo' USING ERRCODE = '42501';
  END IF;

  IF public.is_national() THEN
    v_prov := p_provincia_id;
  ELSE
    v_prov := public.my_province();
  END IF;

  WITH vendas AS (
    SELECT COALESCE(s.provincia_id, public.default_province()) AS pid,
           COALESCE(SUM(s.total_amount), 0)::numeric AS valor,
           COUNT(*) AS qtd
    FROM public.sales s
    WHERE s.status <> 'cancelled'
    GROUP BY 1
  ),
  gastos AS (
    SELECT COALESCE(d.provincia_id, public.default_province()) AS pid,
           COALESCE(SUM(d.valor) FILTER (WHERE d.estado = 'paga' AND d.tipo = 'despesa'), 0)::numeric AS pagas,
           COALESCE(SUM(d.valor) FILTER (WHERE d.estado = 'paga' AND d.tipo = 'investimento'), 0)::numeric AS investimento,
           COALESCE(SUM(GREATEST(d.valor - public.despesa_coberto(d.id), 0))
                    FILTER (WHERE d.estado = 'pendente'), 0)::numeric AS por_pagar,
           COALESCE(SUM(LEAST(public.despesa_coberto(d.id), d.valor))
                    FILTER (WHERE d.estado = 'pendente'), 0)::numeric AS ja_coberto,
           COUNT(*) FILTER (WHERE d.estado = 'pendente') AS pendentes
    FROM public.despesas d
    WHERE d.estado <> 'anulada'
    GROUP BY 1
  ),
  stock AS (
    SELECT COALESCE(i.provincia_id, public.default_province()) AS pid,
           COALESCE(SUM(i.quantity), 0)::int AS unidades,
           COALESCE(SUM(i.quantity * p.official_price), 0)::numeric AS valor
    FROM public.inventory i
    JOIN public.products p ON p.id = i.product_id
    WHERE p.is_active
    GROUP BY 1
  ),
  base AS (
    SELECT pr.id,
           pr.nome,
           pr.codigo,
           COALESCE(v.valor, 0)        AS vendas,
           COALESCE(v.qtd, 0)          AS vendas_count,
           COALESCE(g.pagas, 0)        AS despesas_pagas,
           COALESCE(g.investimento, 0) AS investimento_pago,
           COALESCE(g.por_pagar, 0)    AS por_pagar,
           COALESCE(g.ja_coberto, 0)   AS ja_coberto,
           COALESCE(g.pendentes, 0)    AS pendentes_count,
           COALESCE(st.unidades, 0)    AS stock_unidades,
           COALESCE(st.valor, 0)       AS stock_valor,
           sa.valor                    AS saldo_manual
    FROM public.provincias pr
    LEFT JOIN vendas v   ON v.pid = pr.id
    LEFT JOIN gastos g   ON g.pid = pr.id
    LEFT JOIN stock st   ON st.pid = pr.id
    LEFT JOIN public.saldos_contabilisticos sa ON sa.provincia_id = pr.id
    WHERE v_prov IS NULL OR pr.id = v_prov
  )
  SELECT COALESCE(
           jsonb_agg(linha ORDER BY (linha->>'activo_total')::numeric DESC, linha->>'nome'),
           '[]'::jsonb
         )
  INTO v_linhas
  FROM (
    SELECT jsonb_build_object(
             'id',                id,
             'nome',              nome,
             'codigo',            codigo,
             'vendas',            vendas,
             'vendas_count',      vendas_count,
             'despesas_pagas',    despesas_pagas,
             'investimento_pago', investimento_pago,
             'por_pagar',         por_pagar,
             'ja_coberto',        ja_coberto,
             'pendentes_count',   pendentes_count,
             'stock_unidades',    stock_unidades,
             'stock_valor',       stock_valor,
             'despesas_total',    despesas_pagas + investimento_pago + ja_coberto + por_pagar,
             -- O automático nunca desaparece: é a referência com que o gestor
             -- compara o valor que declarou.
             'activo_calculado',  vendas + investimento_pago,
             'saldo_manual',      saldo_manual,
             'meta',              saldo_manual,
             'origem',            CASE WHEN saldo_manual IS NULL THEN 'automatico' ELSE 'gestor' END,
             'activo_total',      COALESCE(saldo_manual, vendas + investimento_pago),
             'activo_liquido',    COALESCE(saldo_manual, vendas + investimento_pago)
                                    - (despesas_pagas + investimento_pago + ja_coberto + por_pagar),
             'progresso',         CASE
                                    WHEN saldo_manual IS NULL OR saldo_manual <= 0 THEN NULL
                                    ELSE round(
                                      100 * (saldo_manual
                                             - (despesas_pagas + investimento_pago + ja_coberto + por_pagar))
                                      / saldo_manual
                                    )
                                  END,
             'excedido',          (despesas_pagas + investimento_pago + ja_coberto + por_pagar)
                                    > COALESCE(saldo_manual, vendas + investimento_pago),
             'cobertura',         CASE
                                    WHEN (despesas_pagas + investimento_pago + ja_coberto + por_pagar) > 0
                                      THEN round(
                                        100 * COALESCE(saldo_manual, vendas + investimento_pago)
                                        / (despesas_pagas + investimento_pago + ja_coberto + por_pagar)
                                      )
                                    ELSE 100
                                  END
           ) AS linha
    FROM base
  ) t;

  SELECT jsonb_build_object(
           'vendas',            COALESCE(SUM((l->>'vendas')::numeric), 0),
           'vendas_count',      COALESCE(SUM((l->>'vendas_count')::int), 0),
           'despesas_pagas',    COALESCE(SUM((l->>'despesas_pagas')::numeric), 0),
           'investimento_pago', COALESCE(SUM((l->>'investimento_pago')::numeric), 0),
           'por_pagar',         COALESCE(SUM((l->>'por_pagar')::numeric), 0),
           'ja_coberto',        COALESCE(SUM((l->>'ja_coberto')::numeric), 0),
           'pendentes_count',   COALESCE(SUM((l->>'pendentes_count')::int), 0),
           'stock_unidades',    COALESCE(SUM((l->>'stock_unidades')::int), 0),
           'stock_valor',       COALESCE(SUM((l->>'stock_valor')::numeric), 0),
           'despesas_total',    COALESCE(SUM((l->>'despesas_total')::numeric), 0),
           'activo_calculado',  COALESCE(SUM((l->>'activo_calculado')::numeric), 0)
         )
  INTO v_total
  FROM jsonb_array_elements(v_linhas) l;

  IF v_total IS NULL THEN
    v_total := jsonb_build_object(
      'vendas', 0, 'vendas_count', 0,
      'despesas_pagas', 0, 'investimento_pago', 0,
      'por_pagar', 0, 'ja_coberto', 0, 'pendentes_count', 0,
      'stock_unidades', 0, 'stock_valor', 0,
      'despesas_total', 0, 'activo_calculado', 0
    );
  END IF;

  -- O saldo da empresa toda (provincia_id nulo) manda no total nacional: é o
  -- valor que a direcção declarou, não a soma das províncias.
  IF v_prov IS NULL THEN
    SELECT valor INTO v_saldo_nac
    FROM public.saldos_contabilisticos
    WHERE provincia_id IS NULL;
  END IF;

  v_total := v_total || jsonb_build_object(
    'saldo_manual', v_saldo_nac,
    'meta',         v_saldo_nac,
    'origem',       CASE WHEN v_saldo_nac IS NULL THEN 'automatico' ELSE 'gestor' END,
    'activo_total', COALESCE(v_saldo_nac, (v_total->>'activo_calculado')::numeric),
    'activo_liquido', COALESCE(v_saldo_nac, (v_total->>'activo_calculado')::numeric)
                      - (v_total->>'despesas_total')::numeric,
    'progresso',    CASE
                      WHEN v_saldo_nac IS NULL OR v_saldo_nac <= 0 THEN NULL
                      ELSE round(
                        100 * (v_saldo_nac - (v_total->>'despesas_total')::numeric)
                        / v_saldo_nac
                      )
                    END,
    'excedido',     (v_total->>'despesas_total')::numeric
                    > COALESCE(v_saldo_nac, (v_total->>'activo_calculado')::numeric),
    'cobertura',    CASE
                      WHEN (v_total->>'despesas_total')::numeric > 0
                        THEN round(
                          100 * COALESCE(v_saldo_nac, (v_total->>'activo_calculado')::numeric)
                          / (v_total->>'despesas_total')::numeric
                        )
                      ELSE 100
                    END
  );

  SELECT x INTO v_max
  FROM jsonb_array_elements(v_linhas) AS e(x)
  ORDER BY (x->>'activo_total')::numeric DESC
  LIMIT 1;

  SELECT COUNT(*) INTO v_risco
  FROM jsonb_array_elements(v_linhas) l
  WHERE (l->>'excedido')::boolean;

  RETURN jsonb_build_object(
    'scope',        CASE WHEN v_prov IS NULL THEN 'nacional' ELSE 'provincial' END,
    'provincia_id', v_prov,
    'provincia',    (SELECT pr.nome FROM public.provincias pr WHERE pr.id = v_prov),
    'linhas',       v_linhas,
    'total',        v_total,
    'maximo',       v_max,
    'em_risco',     v_risco
  );
END;
$$;

COMMENT ON FUNCTION public.activo_provincia(uuid) IS
  'Activo por província. Usa o saldo contabilístico definido pela gestão como activo total (meta); sem saldo, cai no cálculo automático (vendas + investimento). Devolve também o valor do stock e o activo calculado, para comparação.';

-- -----------------------------------------------------------------------------
-- 8. PERMISSÕES
-- -----------------------------------------------------------------------------
GRANT EXECUTE ON FUNCTION public.definir_saldo_contabilistico(numeric, uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.limpar_saldo_contabilistico(uuid)                 TO authenticated;
GRANT EXECUTE ON FUNCTION public.saldo_contabilistico(uuid)                        TO authenticated;
GRANT EXECUTE ON FUNCTION public.stock_valor(uuid)                                 TO authenticated;
GRANT EXECUTE ON FUNCTION public.activo_provincia(uuid)                            TO authenticated;


-- ###########################################################################
-- ##  PAINEL FINANCEIRO: OS OITO INDICADORES NAS MÃOS DO GESTOR
-- ###########################################################################

-- =============================================================================
-- 0024 — PAINEL FINANCEIRO: O GESTOR MANDA NOS NÚMEROS
-- =============================================================================
-- O QUE MUDA
-- Até aqui só o saldo contabilístico era escrito à mão. Todos os outros
-- indicadores (vendas, despesas, investimento, dívidas) vinham sempre da
-- máquina. Quem olha para a empresa todos os dias sabe que a máquina não vê
-- tudo: há dinheiro em caixa que não passou por aqui, há stock avaliado de
-- outra forma, há dívidas que ninguém registou.
--
-- A partir desta migração, os oito indicadores do painel financeiro podem ser
-- escritos pelo gestor:
--
--   activo_total            dinheiro efectivamente disponível em caixa
--   activo_contabilistico   bens + stock + investimentos
--   investimentos           o que já foi investido
--   valores_a_pagar         dívidas e pagamentos pendentes
--   meta_financeira         objectivo definido à mão
--   vendas                  total vendido (ou o valor ajustado)
--   despesas_reais          despesas tal como o gestor as vê
--   activo_liquido          o que sobra (calculado ou escrito à mão)
--
-- COMO FUNCIONA
-- Cada campo é opcional. `NULL` significa «usa o automático»; um número
-- significa «é este o valor». O automático nunca desaparece: continua a ser
-- devolvido em cada indicador (`automatico`) para o gestor comparar, mas
-- **nunca substitui** um valor escrito por ele. Sem valores escritos, tudo
-- funciona exactamente como antes.
--
-- HISTÓRICO
-- Cada alteração fica em `indicadores_financeiros_hist` (campo, valor anterior,
-- valor novo, quem, quando, nota). Nada é apagado: o histórico é append-only.
-- A tabela de valores tem uma linha por província (e uma da empresa toda, com
-- `provincia_id` nulo).
--
-- PERMISSÕES
-- Só a gestão escreve, e só na província que gere. A administração nacional
-- escreve em qualquer província e no total da empresa. Os restantes perfis não
-- chegam a esta função — mantêm as vistas que já tinham.
--
-- O SALDO ANTIGO CONTINUA A VALER
-- `saldos_contabilisticos` (0023) não é apagada: enquanto o painel não escrever
-- o activo total, o saldo antigo continua a ser lido (é o valor que o gestor já
-- tinha declarado). A partir do momento em que o painel grava o activo total, a
-- linha antiga é removida — passa a haver uma só verdade, e a meta deixa de ser
-- herdada do activo.
--
-- IDEMPOTENTE: pode voltar a correr.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. VALORES ACTUAIS
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.indicadores_financeiros (
  id                    uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  -- NULL = empresa toda (só a administração nacional escreve).
  provincia_id          uuid REFERENCES public.provincias(id) ON DELETE CASCADE,
  activo_total          numeric(14,2) CHECK (activo_total          IS NULL OR activo_total          >= 0),
  activo_contabilistico numeric(14,2) CHECK (activo_contabilistico IS NULL OR activo_contabilistico >= 0),
  investimentos         numeric(14,2) CHECK (investimentos         IS NULL OR investimentos         >= 0),
  valores_a_pagar       numeric(14,2) CHECK (valores_a_pagar       IS NULL OR valores_a_pagar       >= 0),
  meta_financeira       numeric(14,2) CHECK (meta_financeira       IS NULL OR meta_financeira       >= 0),
  vendas                numeric(14,2) CHECK (vendas                IS NULL OR vendas                >= 0),
  despesas_reais        numeric(14,2) CHECK (despesas_reais        IS NULL OR despesas_reais        >= 0),
  -- Pode ser negativo: uma empresa pode dever mais do que tem.
  activo_liquido        numeric(14,2),
  nota                  text,
  definido_por          uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at            timestamptz NOT NULL DEFAULT now(),
  updated_at            timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT indicadores_nota_preenchida CHECK (nota IS NULL OR btrim(nota) <> '')
);

-- Um registo por província e um só da empresa (NULL não colide num índice
-- único normal, daí os índices parciais).
CREATE UNIQUE INDEX IF NOT EXISTS indicadores_provincia_unico
  ON public.indicadores_financeiros (provincia_id) WHERE provincia_id IS NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS indicadores_empresa_unico
  ON public.indicadores_financeiros ((true)) WHERE provincia_id IS NULL;

DROP TRIGGER IF EXISTS trg_indicadores_updated ON public.indicadores_financeiros;
CREATE TRIGGER trg_indicadores_updated
  BEFORE UPDATE ON public.indicadores_financeiros
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

COMMENT ON TABLE public.indicadores_financeiros IS
  'Indicadores do painel financeiro escritos pela gestão. NULL = usar o cálculo automático.';

-- -----------------------------------------------------------------------------
-- 2. HISTÓRICO (append-only)
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.indicadores_financeiros_hist (
  id             bigserial PRIMARY KEY,
  provincia_id   uuid REFERENCES public.provincias(id) ON DELETE CASCADE,
  -- Nome da coluna alterada, ou 'todos' quando o painel foi reposto.
  campo          text NOT NULL,
  valor_anterior numeric(14,2),
  valor_novo     numeric(14,2),
  nota           text,
  alterado_por   uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at     timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_indicadores_hist
  ON public.indicadores_financeiros_hist (provincia_id, created_at DESC);

COMMENT ON TABLE public.indicadores_financeiros_hist IS
  'Histórico das alterações aos indicadores financeiros. Só cresce: nada é apagado nem reescrito.';

-- -----------------------------------------------------------------------------
-- 3. RLS
-- -----------------------------------------------------------------------------
ALTER TABLE public.indicadores_financeiros      ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.indicadores_financeiros_hist ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS indicadores_read ON public.indicadores_financeiros;
CREATE POLICY indicadores_read ON public.indicadores_financeiros
  FOR SELECT TO authenticated
  USING (public.is_manager() AND public.can_manage_province(provincia_id));

DROP POLICY IF EXISTS indicadores_write ON public.indicadores_financeiros;
CREATE POLICY indicadores_write ON public.indicadores_financeiros
  FOR ALL TO authenticated
  USING (public.is_manager() AND public.can_manage_province(provincia_id))
  WITH CHECK (public.is_manager() AND public.can_manage_province(provincia_id));

DROP POLICY IF EXISTS indicadores_hist_read ON public.indicadores_financeiros_hist;
CREATE POLICY indicadores_hist_read ON public.indicadores_financeiros_hist
  FOR SELECT TO authenticated
  USING (public.is_manager() AND public.can_manage_province(provincia_id));

-- -----------------------------------------------------------------------------
-- 4. GRAVAR OS INDICADORES
-- -----------------------------------------------------------------------------
-- `p_valores` é um objecto jsonb. Só as chaves presentes são tocadas:
--   { "vendas": 1500000 }            -> muda as vendas, deixa o resto
--   { "vendas": null }               -> vendas voltam ao automático
--   { "meta_financeira": 3000000 }   -> define a meta
-- Chaves desconhecidas são ignoradas de propósito: o painel pode crescer sem
-- partir chamadas antigas.
CREATE OR REPLACE FUNCTION public.guardar_indicadores(
  p_valores     jsonb,
  p_provincia_id uuid DEFAULT NULL,
  p_nota        text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_uid       uuid := auth.uid();
  v_prov      uuid := p_provincia_id;
  v_nota      text := NULLIF(btrim(COALESCE(p_nota, '')), '');
  v_row       public.indicadores_financeiros%ROWTYPE;
  v_id        uuid;
  v_at        numeric;
  v_ac        numeric;
  v_inv       numeric;
  v_vp        numeric;
  v_meta      numeric;
  v_vendas    numeric;
  v_dr        numeric;
  v_al        numeric;
  v_campo     text;
  v_ant       numeric;
  v_nov       numeric;
  v_alterados jsonb := '[]'::jsonb;
  v_antes     jsonb;
  v_depois    jsonb;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão altera o painel financeiro' USING ERRCODE = '42501';
  END IF;

  IF p_valores IS NULL OR jsonb_typeof(p_valores) <> 'object' THEN
    RAISE EXCEPTION 'Indique os indicadores a guardar' USING ERRCODE = '22023';
  END IF;

  -- Um gestor provincial escreve sempre na província que gere.
  IF NOT public.is_national() THEN
    v_prov := public.my_province();
  END IF;

  IF NOT public.can_manage_province(v_prov) THEN
    RAISE EXCEPTION 'Só pode alterar o painel da província que gere' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_row
  FROM public.indicadores_financeiros
  WHERE provincia_id IS NOT DISTINCT FROM v_prov;

  v_antes := to_jsonb(v_row) - 'id' - 'created_at' - 'updated_at';

  -- Chave ausente = mantém. Chave presente com null/vazio = volta ao automático.
  v_at     := CASE WHEN p_valores ? 'activo_total'
                   THEN NULLIF(p_valores->>'activo_total', '')::numeric
                   ELSE v_row.activo_total END;
  v_ac     := CASE WHEN p_valores ? 'activo_contabilistico'
                   THEN NULLIF(p_valores->>'activo_contabilistico', '')::numeric
                   ELSE v_row.activo_contabilistico END;
  v_inv    := CASE WHEN p_valores ? 'investimentos'
                   THEN NULLIF(p_valores->>'investimentos', '')::numeric
                   ELSE v_row.investimentos END;
  v_vp     := CASE WHEN p_valores ? 'valores_a_pagar'
                   THEN NULLIF(p_valores->>'valores_a_pagar', '')::numeric
                   ELSE v_row.valores_a_pagar END;
  v_meta   := CASE WHEN p_valores ? 'meta_financeira'
                   THEN NULLIF(p_valores->>'meta_financeira', '')::numeric
                   ELSE v_row.meta_financeira END;
  v_vendas := CASE WHEN p_valores ? 'vendas'
                   THEN NULLIF(p_valores->>'vendas', '')::numeric
                   ELSE v_row.vendas END;
  v_dr     := CASE WHEN p_valores ? 'despesas_reais'
                   THEN NULLIF(p_valores->>'despesas_reais', '')::numeric
                   ELSE v_row.despesas_reais END;
  v_al     := CASE WHEN p_valores ? 'activo_liquido'
                   THEN NULLIF(p_valores->>'activo_liquido', '')::numeric
                   ELSE v_row.activo_liquido END;

  -- Nada pode ser negativo, excepto o activo líquido (dívida maior que activo).
  IF v_at IS NOT NULL AND v_at < 0 THEN
    RAISE EXCEPTION 'O activo total não pode ser negativo' USING ERRCODE = '22023';
  END IF;
  IF v_ac IS NOT NULL AND v_ac < 0 THEN
    RAISE EXCEPTION 'O activo contabilístico não pode ser negativo' USING ERRCODE = '22023';
  END IF;
  IF v_inv IS NOT NULL AND v_inv < 0 THEN
    RAISE EXCEPTION 'Os investimentos não podem ser negativos' USING ERRCODE = '22023';
  END IF;
  IF v_vp IS NOT NULL AND v_vp < 0 THEN
    RAISE EXCEPTION 'Os valores a pagar não podem ser negativos' USING ERRCODE = '22023';
  END IF;
  IF v_meta IS NOT NULL AND v_meta < 0 THEN
    RAISE EXCEPTION 'A meta financeira não pode ser negativa' USING ERRCODE = '22023';
  END IF;
  IF v_vendas IS NOT NULL AND v_vendas < 0 THEN
    RAISE EXCEPTION 'As vendas não podem ser negativas' USING ERRCODE = '22023';
  END IF;
  IF v_dr IS NOT NULL AND v_dr < 0 THEN
    RAISE EXCEPTION 'As despesas reais não podem ser negativas' USING ERRCODE = '22023';
  END IF;

  -- Histórico: uma linha por campo que mudou mesmo.
  FOR v_campo, v_ant, v_nov IN
    SELECT * FROM (VALUES
      ('activo_total',          v_row.activo_total,          v_at),
      ('activo_contabilistico', v_row.activo_contabilistico, v_ac),
      ('investimentos',         v_row.investimentos,         v_inv),
      ('valores_a_pagar',       v_row.valores_a_pagar,       v_vp),
      ('meta_financeira',       v_row.meta_financeira,       v_meta),
      ('vendas',                v_row.vendas,                v_vendas),
      ('despesas_reais',        v_row.despesas_reais,        v_dr),
      ('activo_liquido',        v_row.activo_liquido,        v_al)
    ) AS t(campo, anterior, novo)
    WHERE anterior IS DISTINCT FROM novo
  LOOP
    INSERT INTO public.indicadores_financeiros_hist
      (provincia_id, campo, valor_anterior, valor_novo, nota, alterado_por)
    VALUES (v_prov, v_campo, v_ant, v_nov, v_nota, v_uid);
    v_alterados := v_alterados || to_jsonb(v_campo);
  END LOOP;

  -- Sem nenhum valor escrito, a linha não faz falta: apaga-se para que o
  -- painel volte a dizer «automático» em vez de mostrar zeros.
  IF v_at IS NULL AND v_ac IS NULL AND v_inv IS NULL AND v_vp IS NULL
     AND v_meta IS NULL AND v_vendas IS NULL AND v_dr IS NULL AND v_al IS NULL THEN
    DELETE FROM public.indicadores_financeiros
    WHERE provincia_id IS NOT DISTINCT FROM v_prov;
    v_id := NULL;
  ELSIF v_row.id IS NULL THEN
    INSERT INTO public.indicadores_financeiros
      (provincia_id, activo_total, activo_contabilistico, investimentos,
       valores_a_pagar, meta_financeira, vendas, despesas_reais, activo_liquido,
       nota, definido_por)
    VALUES
      (v_prov, v_at, v_ac, v_inv, v_vp, v_meta, v_vendas, v_dr, v_al, v_nota, v_uid)
    RETURNING id INTO v_id;
  ELSE
    UPDATE public.indicadores_financeiros
       SET activo_total          = v_at,
           activo_contabilistico = v_ac,
           investimentos         = v_inv,
           valores_a_pagar       = v_vp,
           meta_financeira       = v_meta,
           vendas                = v_vendas,
           despesas_reais        = v_dr,
           activo_liquido        = v_al,
           nota                  = v_nota,
           definido_por          = v_uid,
           updated_at            = now()
     WHERE id = v_row.id
    RETURNING id INTO v_id;
  END IF;

  -- Compatibilidade: a partir do momento em que o painel escreve o activo
  -- total, o saldo contabilístico antigo deixa de ser uma segunda verdade.
  -- O valor já está em `indicadores_financeiros`; a linha antiga sai para não
  -- voltar a aparecer como meta quando o activo for limpo.
  IF p_valores ? 'activo_total' THEN
    DELETE FROM public.saldos_contabilisticos
    WHERE provincia_id IS NOT DISTINCT FROM v_prov;
  END IF;

  SELECT to_jsonb(f) - 'id' - 'created_at' - 'updated_at'
  INTO v_depois
  FROM public.indicadores_financeiros f
  WHERE provincia_id IS NOT DISTINCT FROM v_prov;

  INSERT INTO public.audit_logs (user_id, action, entity, entity_id, old_data, new_data)
  VALUES (v_uid, 'indicadores_financeiros_guardados', 'indicadores_financeiros', v_id,
          jsonb_build_object('provincia_id', v_prov, 'valores', v_antes),
          jsonb_build_object('provincia_id', v_prov, 'valores', v_depois,
                             'alterados', v_alterados, 'nota', v_nota));

  RETURN jsonb_build_object(
    'id',         v_id,
    'provincia_id', v_prov,
    'provincia',  (SELECT pr.nome FROM public.provincias pr WHERE pr.id = v_prov),
    'alterados',  v_alterados,
    'valores',    v_depois
  );
END;
$$;

-- -----------------------------------------------------------------------------
-- 5. REPOR TUDO NO AUTOMÁTICO
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.limpar_indicadores(p_provincia_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_uid     uuid := auth.uid();
  v_prov    uuid := p_provincia_id;
  v_apagado int := 0;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão altera o painel financeiro' USING ERRCODE = '42501';
  END IF;

  IF NOT public.is_national() THEN
    v_prov := public.my_province();
  END IF;

  IF NOT public.can_manage_province(v_prov) THEN
    RAISE EXCEPTION 'Só pode alterar o painel da província que gere' USING ERRCODE = '42501';
  END IF;

  DELETE FROM public.indicadores_financeiros
  WHERE provincia_id IS NOT DISTINCT FROM v_prov;
  GET DIAGNOSTICS v_apagado = ROW_COUNT;

  DELETE FROM public.saldos_contabilisticos
  WHERE provincia_id IS NOT DISTINCT FROM v_prov;

  IF v_apagado > 0 THEN
    INSERT INTO public.indicadores_financeiros_hist
      (provincia_id, campo, valor_anterior, valor_novo, nota, alterado_por)
    VALUES (v_prov, 'todos', NULL, NULL, 'Painel reposto no automático', v_uid);

    INSERT INTO public.audit_logs (user_id, action, entity, old_data)
    VALUES (v_uid, 'indicadores_financeiros_repostos', 'indicadores_financeiros',
            jsonb_build_object('provincia_id', v_prov));
  END IF;

  RETURN jsonb_build_object('removido', v_apagado > 0, 'provincia_id', v_prov);
END;
$$;

-- -----------------------------------------------------------------------------
-- 6. LER O PAINEL
-- -----------------------------------------------------------------------------
-- Devolve, por província, cada indicador com três números:
--   automatico  o que a máquina calcula
--   manual      o que o gestor escreveu (null = não escreveu)
--   valor       o que conta: manual, ou o automático quando não há manual
-- Mais o total do âmbito, o histórico recente e o valor do stock.
CREATE OR REPLACE FUNCTION public.painel_financeiro(p_provincia_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_prov   uuid;
  v_linhas jsonb;
  v_total  jsonb;
  v_hist   jsonb;
  v_nac    public.indicadores_financeiros%ROWTYPE;
  v_saldo  numeric;
  v_soma   record;
  v_at     numeric;
  v_ac     numeric;
  v_inv    numeric;
  v_vp     numeric;
  v_meta   numeric;
  v_vendas numeric;
  v_dr     numeric;
  v_al     numeric;
  v_auto_at numeric;
  v_auto_ac numeric;
  v_auto_inv numeric;
  v_auto_vp numeric;
  v_auto_vendas numeric;
  v_auto_dr numeric;
  v_auto_al numeric;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gerência pode consultar o painel financeiro' USING ERRCODE = '42501';
  END IF;

  IF public.is_national() THEN
    v_prov := p_provincia_id;
  ELSE
    v_prov := public.my_province();
  END IF;

  WITH vendas AS (
    SELECT COALESCE(s.provincia_id, public.default_province()) AS pid,
           COALESCE(SUM(s.total_amount), 0)::numeric AS valor,
           COUNT(*) AS qtd
    FROM public.sales s
    WHERE s.status <> 'cancelled'
    GROUP BY 1
  ),
  gastos AS (
    SELECT COALESCE(d.provincia_id, public.default_province()) AS pid,
           COALESCE(SUM(d.valor) FILTER (WHERE d.estado = 'paga' AND d.tipo = 'despesa'), 0)::numeric AS pagas,
           COALESCE(SUM(d.valor) FILTER (WHERE d.estado = 'paga' AND d.tipo = 'investimento'), 0)::numeric AS investimento,
           COALESCE(SUM(GREATEST(d.valor - public.despesa_coberto(d.id), 0))
                    FILTER (WHERE d.estado = 'pendente'), 0)::numeric AS por_pagar,
           COALESCE(SUM(LEAST(public.despesa_coberto(d.id), d.valor))
                    FILTER (WHERE d.estado = 'pendente'), 0)::numeric AS ja_coberto,
           COUNT(*) FILTER (WHERE d.estado = 'pendente') AS pendentes
    FROM public.despesas d
    WHERE d.estado <> 'anulada'
    GROUP BY 1
  ),
  stock AS (
    SELECT COALESCE(i.provincia_id, public.default_province()) AS pid,
           COALESCE(SUM(i.quantity), 0)::int AS unidades,
           COALESCE(SUM(i.quantity * p.official_price), 0)::numeric AS valor
    FROM public.inventory i
    JOIN public.products p ON p.id = i.product_id
    WHERE p.is_active
    GROUP BY 1
  ),
  comissoes AS (
    SELECT COALESCE(c.provincia_id, s.provincia_id, public.default_province()) AS pid,
           COALESCE(SUM(c.amount) FILTER (WHERE c.status = 'pending'), 0)::numeric AS pendente
    FROM public.sale_commissions c
    JOIN public.sales s ON s.id = c.sale_id
    GROUP BY 1
  ),
  base AS (
    SELECT pr.id,
           pr.nome,
           pr.codigo,
           COALESCE(v.valor, 0)        AS vendas_auto,
           COALESCE(v.qtd, 0)          AS vendas_count,
           COALESCE(g.pagas, 0)        AS despesas_pagas,
           COALESCE(g.investimento, 0) AS investimento_auto,
           COALESCE(g.por_pagar, 0)    AS por_pagar,
           COALESCE(g.ja_coberto, 0)   AS ja_coberto,
           COALESCE(g.pendentes, 0)    AS pendentes_count,
           COALESCE(st.unidades, 0)    AS stock_unidades,
           COALESCE(st.valor, 0)       AS stock_valor,
           COALESCE(cm.pendente, 0)    AS comissoes_pendentes,
           fi.activo_total             AS m_at,
           fi.activo_contabilistico    AS m_ac,
           fi.investimentos            AS m_inv,
           fi.valores_a_pagar          AS m_vp,
           fi.meta_financeira          AS m_meta,
           fi.vendas                   AS m_vendas,
           fi.despesas_reais           AS m_dr,
           fi.activo_liquido           AS m_al,
           fi.nota,
           fi.updated_at,
           fi.definido_por,
           (SELECT p.full_name FROM public.profiles p WHERE p.id = fi.definido_por) AS definido_por_nome,
           sa.valor                    AS saldo_antigo
    FROM public.provincias pr
    LEFT JOIN vendas v    ON v.pid = pr.id
    LEFT JOIN gastos g    ON g.pid = pr.id
    LEFT JOIN stock st    ON st.pid = pr.id
    LEFT JOIN comissoes cm ON cm.pid = pr.id
    LEFT JOIN public.indicadores_financeiros fi ON fi.provincia_id = pr.id
    LEFT JOIN public.saldos_contabilisticos  sa ON sa.provincia_id = pr.id
    WHERE v_prov IS NULL OR pr.id = v_prov
  ),
  ef AS (
    SELECT *,
           -- O saldo antigo é tratado como um activo total escrito à mão.
           COALESCE(m_at, saldo_antigo) AS man_at,
           COALESCE(m_meta, saldo_antigo) AS man_meta,
           COALESCE(m_at, saldo_antigo, vendas_auto + investimento_auto) AS at_ef,
           COALESCE(m_ac, stock_valor + investimento_auto) AS ac_ef,
           COALESCE(m_inv, investimento_auto) AS inv_ef,
           COALESCE(m_vp, por_pagar + comissoes_pendentes) AS vp_ef,
           COALESCE(m_vendas, vendas_auto) AS vendas_ef,
           COALESCE(m_dr, despesas_pagas + investimento_auto + ja_coberto + por_pagar) AS dr_ef
    FROM base
  )
  SELECT COALESCE(
           jsonb_agg(
             jsonb_build_object(
               'id',                id,
               'nome',              nome,
               'codigo',            codigo,
               'stock_unidades',    stock_unidades,
               'stock_valor',       stock_valor,
               'vendas_count',      vendas_count,
               'pendentes_count',   pendentes_count,
               'comissoes_pendentes', comissoes_pendentes,
               'despesas_pagas',    despesas_pagas,
               'ja_coberto',        ja_coberto,
               'nota',              nota,
               'definido_por',      definido_por_nome,
               'updated_at',        updated_at,
               'indicadores', jsonb_build_object(
                 'activo_total', jsonb_build_object(
                   'automatico', vendas_auto + investimento_auto,
                   'manual',     man_at,
                   'valor',      at_ef,
                   'origem',     CASE WHEN man_at IS NULL THEN 'automatico' ELSE 'gestor' END),
                 'activo_contabilistico', jsonb_build_object(
                   'automatico', stock_valor + investimento_auto,
                   'manual',     m_ac,
                   'valor',      ac_ef,
                   'origem',     CASE WHEN m_ac IS NULL THEN 'automatico' ELSE 'gestor' END),
                 'investimentos', jsonb_build_object(
                   'automatico', investimento_auto,
                   'manual',     m_inv,
                   'valor',      inv_ef,
                   'origem',     CASE WHEN m_inv IS NULL THEN 'automatico' ELSE 'gestor' END),
                 'valores_a_pagar', jsonb_build_object(
                   'automatico', por_pagar + comissoes_pendentes,
                   'manual',     m_vp,
                   'valor',      vp_ef,
                   'origem',     CASE WHEN m_vp IS NULL THEN 'automatico' ELSE 'gestor' END),
                 'meta_financeira', jsonb_build_object(
                   'automatico', NULL,
                   'manual',     man_meta,
                   'valor',      man_meta,
                   'origem',     CASE WHEN man_meta IS NULL THEN 'vazio' ELSE 'gestor' END),
                 'vendas', jsonb_build_object(
                   'automatico', vendas_auto,
                   'manual',     m_vendas,
                   'valor',      vendas_ef,
                   'origem',     CASE WHEN m_vendas IS NULL THEN 'automatico' ELSE 'gestor' END),
                 'despesas_reais', jsonb_build_object(
                   'automatico', despesas_pagas + investimento_auto + ja_coberto + por_pagar,
                   'manual',     m_dr,
                   'valor',      dr_ef,
                   'origem',     CASE WHEN m_dr IS NULL THEN 'automatico' ELSE 'gestor' END),
                 'activo_liquido', jsonb_build_object(
                   'automatico', (vendas_auto + investimento_auto)
                                 - (despesas_pagas + investimento_auto + ja_coberto + por_pagar),
                   'manual',     m_al,
                   'valor',      COALESCE(m_al, at_ef - dr_ef),
                   'origem',     CASE WHEN m_al IS NULL THEN 'automatico' ELSE 'gestor' END)
               )
             )
             ORDER BY at_ef DESC, nome
           ),
           '[]'::jsonb
         )
  INTO v_linhas
  FROM ef;

  SELECT SUM((l->'indicadores'->'activo_total'->>'automatico')::numeric)          AS auto_at,
         SUM((l->'indicadores'->'activo_contabilistico'->>'automatico')::numeric) AS auto_ac,
         SUM((l->'indicadores'->'investimentos'->>'automatico')::numeric)         AS auto_inv,
         SUM((l->'indicadores'->'valores_a_pagar'->>'automatico')::numeric)       AS auto_vp,
         SUM((l->'indicadores'->'vendas'->>'automatico')::numeric)                AS auto_vendas,
         SUM((l->'indicadores'->'despesas_reais'->>'automatico')::numeric)        AS auto_dr,
         SUM((l->'indicadores'->'activo_liquido'->>'automatico')::numeric)        AS auto_al,
         SUM((l->'indicadores'->'activo_total'->>'valor')::numeric)               AS val_at,
         SUM((l->'indicadores'->'activo_contabilistico'->>'valor')::numeric)      AS val_ac,
         SUM((l->'indicadores'->'investimentos'->>'valor')::numeric)              AS val_inv,
         SUM((l->'indicadores'->'valores_a_pagar'->>'valor')::numeric)            AS val_vp,
         SUM((l->'indicadores'->'vendas'->>'valor')::numeric)                     AS val_vendas,
         SUM((l->'indicadores'->'despesas_reais'->>'valor')::numeric)             AS val_dr,
         SUM((l->'indicadores'->'activo_liquido'->>'valor')::numeric)             AS val_al,
         SUM((l->>'vendas_count')::int)                                           AS vendas_count,
         SUM((l->>'pendentes_count')::int)                                        AS pendentes_count,
         SUM((l->>'stock_valor')::numeric)                                        AS stock_valor,
         SUM((l->>'stock_unidades')::int)                                         AS stock_unidades
  INTO v_soma
  FROM jsonb_array_elements(v_linhas) l;

  v_auto_at     := COALESCE(v_soma.auto_at, 0);
  v_auto_ac     := COALESCE(v_soma.auto_ac, 0);
  v_auto_inv    := COALESCE(v_soma.auto_inv, 0);
  v_auto_vp     := COALESCE(v_soma.auto_vp, 0);
  v_auto_vendas := COALESCE(v_soma.auto_vendas, 0);
  v_auto_dr     := COALESCE(v_soma.auto_dr, 0);
  v_auto_al     := COALESCE(v_soma.auto_al, 0);
  v_at          := COALESCE(v_soma.val_at, 0);
  v_ac          := COALESCE(v_soma.val_ac, 0);
  v_inv         := COALESCE(v_soma.val_inv, 0);
  v_vp          := COALESCE(v_soma.val_vp, 0);
  v_vendas      := COALESCE(v_soma.val_vendas, 0);
  v_dr          := COALESCE(v_soma.val_dr, 0);
  v_al          := COALESCE(v_soma.val_al, 0);

  -- O valor da empresa toda, quando escrito, manda no total nacional.
  IF v_prov IS NULL THEN
    SELECT * INTO v_nac
    FROM public.indicadores_financeiros
    WHERE provincia_id IS NULL;

    SELECT valor INTO v_saldo
    FROM public.saldos_contabilisticos
    WHERE provincia_id IS NULL;

    v_at     := COALESCE(v_nac.activo_total,          v_saldo, v_at);
    v_ac     := COALESCE(v_nac.activo_contabilistico, v_ac);
    v_inv    := COALESCE(v_nac.investimentos,         v_inv);
    v_vp     := COALESCE(v_nac.valores_a_pagar,       v_vp);
    v_meta   := COALESCE(v_nac.meta_financeira,       v_saldo);
    v_vendas := COALESCE(v_nac.vendas,                v_vendas);
    v_dr     := COALESCE(v_nac.despesas_reais,        v_dr);
    v_al     := COALESCE(v_nac.activo_liquido,        v_at - v_dr);
  ELSE
    -- Âmbito provincial: a meta é a da província (já vem no somatório).
    SELECT (l->'indicadores'->'meta_financeira'->>'valor')::numeric
    INTO v_meta
    FROM jsonb_array_elements(v_linhas) l
    LIMIT 1;
  END IF;

  v_total := jsonb_build_object(
    'indicadores', jsonb_build_object(
      'activo_total', jsonb_build_object(
        'automatico', v_auto_at,
        'manual',     CASE WHEN v_prov IS NULL THEN COALESCE(v_nac.activo_total, v_saldo) ELSE NULL END,
        'valor',      v_at,
        'origem',     CASE WHEN (v_prov IS NULL AND (v_nac.activo_total IS NOT NULL OR v_saldo IS NOT NULL))
                           THEN 'gestor' ELSE 'automatico' END),
      'activo_contabilistico', jsonb_build_object(
        'automatico', v_auto_ac,
        'manual',     CASE WHEN v_prov IS NULL THEN v_nac.activo_contabilistico ELSE NULL END,
        'valor',      v_ac,
        'origem',     CASE WHEN v_prov IS NULL AND v_nac.activo_contabilistico IS NOT NULL
                           THEN 'gestor' ELSE 'automatico' END),
      'investimentos', jsonb_build_object(
        'automatico', v_auto_inv,
        'manual',     CASE WHEN v_prov IS NULL THEN v_nac.investimentos ELSE NULL END,
        'valor',      v_inv,
        'origem',     CASE WHEN v_prov IS NULL AND v_nac.investimentos IS NOT NULL
                           THEN 'gestor' ELSE 'automatico' END),
      'valores_a_pagar', jsonb_build_object(
        'automatico', v_auto_vp,
        'manual',     CASE WHEN v_prov IS NULL THEN v_nac.valores_a_pagar ELSE NULL END,
        'valor',      v_vp,
        'origem',     CASE WHEN v_prov IS NULL AND v_nac.valores_a_pagar IS NOT NULL
                           THEN 'gestor' ELSE 'automatico' END),
      'meta_financeira', jsonb_build_object(
        'automatico', NULL,
        'manual',     v_meta,
        'valor',      v_meta,
        'origem',     CASE WHEN v_meta IS NULL THEN 'vazio' ELSE 'gestor' END),
      'vendas', jsonb_build_object(
        'automatico', v_auto_vendas,
        'manual',     CASE WHEN v_prov IS NULL THEN v_nac.vendas ELSE NULL END,
        'valor',      v_vendas,
        'origem',     CASE WHEN v_prov IS NULL AND v_nac.vendas IS NOT NULL
                           THEN 'gestor' ELSE 'automatico' END),
      'despesas_reais', jsonb_build_object(
        'automatico', v_auto_dr,
        'manual',     CASE WHEN v_prov IS NULL THEN v_nac.despesas_reais ELSE NULL END,
        'valor',      v_dr,
        'origem',     CASE WHEN v_prov IS NULL AND v_nac.despesas_reais IS NOT NULL
                           THEN 'gestor' ELSE 'automatico' END),
      'activo_liquido', jsonb_build_object(
        'automatico', v_auto_al,
        'manual',     CASE WHEN v_prov IS NULL THEN v_nac.activo_liquido ELSE NULL END,
        'valor',      v_al,
        'origem',     CASE WHEN v_prov IS NULL AND v_nac.activo_liquido IS NOT NULL
                           THEN 'gestor' ELSE 'automatico' END)
    ),
    'activo_bruto',   v_at + v_ac,
    'excedido',       v_dr > v_at,
    'progresso',      CASE
                        WHEN v_meta IS NULL OR v_meta <= 0 THEN NULL
                        ELSE round(100 * v_al / v_meta)
                      END,
    'vendas_count',   COALESCE(v_soma.vendas_count, 0),
    'pendentes_count', COALESCE(v_soma.pendentes_count, 0),
    'stock_valor',    COALESCE(v_soma.stock_valor, 0),
    'stock_unidades', COALESCE(v_soma.stock_unidades, 0)
  );

  SELECT COALESCE(jsonb_agg(h ORDER BY ordem DESC, id DESC), '[]'::jsonb)
  INTO v_hist
  FROM (
    SELECT hi.created_at AS ordem,
           hi.id,
           jsonb_build_object(
             'id',             hi.id,
             'provincia_id',   hi.provincia_id,
             'provincia',      pr.nome,
             'campo',          hi.campo,
             'valor_anterior', hi.valor_anterior,
             'valor_novo',     hi.valor_novo,
             'nota',           hi.nota,
             'quem',           p.full_name,
             'quando',         hi.created_at
           ) AS h
    FROM public.indicadores_financeiros_hist hi
    LEFT JOIN public.provincias pr ON pr.id = hi.provincia_id
    LEFT JOIN public.profiles   p  ON p.id  = hi.alterado_por
    WHERE public.can_manage_province(hi.provincia_id)
      AND (v_prov IS NULL OR hi.provincia_id = v_prov)
    ORDER BY hi.created_at DESC, hi.id DESC
    LIMIT 40
  ) x;

  RETURN jsonb_build_object(
    'scope',        CASE WHEN v_prov IS NULL THEN 'nacional' ELSE 'provincial' END,
    'provincia_id', v_prov,
    'provincia',    (SELECT pr.nome FROM public.provincias pr WHERE pr.id = v_prov),
    'pode_editar',  public.is_manager() AND public.can_manage_province(v_prov),
    'linhas',       v_linhas,
    'total',        v_total,
    'historico',    v_hist
  );
END;
$$;

-- -----------------------------------------------------------------------------
-- 7. ACTIVO — PASSA A LER OS INDICADORES DO GESTOR
-- -----------------------------------------------------------------------------
-- Substitui a versão da 0023. A assinatura é a mesma. Os campos antigos
-- continuam todos lá (as páginas que já os usam não mudam); o que muda é que
-- cada um prefere o valor escrito pelo gestor e só cai no automático quando
-- ele não escreveu nada. `*_automatico` e `*_manual` ficam disponíveis para
-- quem quiser comparar.
CREATE OR REPLACE FUNCTION public.activo_provincia(p_provincia_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_prov       uuid;
  v_linhas     jsonb;
  v_total      jsonb;
  v_max        jsonb;
  v_risco      int;
  v_saldo_nac  numeric;
  v_nac        public.indicadores_financeiros%ROWTYPE;
  v_tot_at     numeric;
  v_tot_dr     numeric;
  v_tot_meta   numeric;
  v_tot_al     numeric;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gerência pode consultar o activo' USING ERRCODE = '42501';
  END IF;

  IF public.is_national() THEN
    v_prov := p_provincia_id;
  ELSE
    v_prov := public.my_province();
  END IF;

  WITH vendas AS (
    SELECT COALESCE(s.provincia_id, public.default_province()) AS pid,
           COALESCE(SUM(s.total_amount), 0)::numeric AS valor,
           COUNT(*) AS qtd
    FROM public.sales s
    WHERE s.status <> 'cancelled'
    GROUP BY 1
  ),
  gastos AS (
    SELECT COALESCE(d.provincia_id, public.default_province()) AS pid,
           COALESCE(SUM(d.valor) FILTER (WHERE d.estado = 'paga' AND d.tipo = 'despesa'), 0)::numeric AS pagas,
           COALESCE(SUM(d.valor) FILTER (WHERE d.estado = 'paga' AND d.tipo = 'investimento'), 0)::numeric AS investimento,
           COALESCE(SUM(GREATEST(d.valor - public.despesa_coberto(d.id), 0))
                    FILTER (WHERE d.estado = 'pendente'), 0)::numeric AS por_pagar,
           COALESCE(SUM(LEAST(public.despesa_coberto(d.id), d.valor))
                    FILTER (WHERE d.estado = 'pendente'), 0)::numeric AS ja_coberto,
           COUNT(*) FILTER (WHERE d.estado = 'pendente') AS pendentes
    FROM public.despesas d
    WHERE d.estado <> 'anulada'
    GROUP BY 1
  ),
  stock AS (
    SELECT COALESCE(i.provincia_id, public.default_province()) AS pid,
           COALESCE(SUM(i.quantity), 0)::int AS unidades,
           COALESCE(SUM(i.quantity * p.official_price), 0)::numeric AS valor
    FROM public.inventory i
    JOIN public.products p ON p.id = i.product_id
    WHERE p.is_active
    GROUP BY 1
  ),
  base AS (
    SELECT pr.id,
           pr.nome,
           pr.codigo,
           COALESCE(v.valor, 0)        AS vendas,
           COALESCE(v.qtd, 0)          AS vendas_count,
           COALESCE(g.pagas, 0)        AS despesas_pagas,
           COALESCE(g.investimento, 0) AS investimento_pago,
           COALESCE(g.por_pagar, 0)    AS por_pagar,
           COALESCE(g.ja_coberto, 0)   AS ja_coberto,
           COALESCE(g.pendentes, 0)    AS pendentes_count,
           COALESCE(st.unidades, 0)    AS stock_unidades,
           COALESCE(st.valor, 0)       AS stock_valor,
           sa.valor                    AS saldo_manual,
           fi.activo_total             AS i_at,
           fi.activo_contabilistico    AS i_ac,
           fi.investimentos            AS i_inv,
           fi.valores_a_pagar          AS i_vp,
           fi.meta_financeira          AS i_meta,
           fi.vendas                   AS i_vendas,
           fi.despesas_reais           AS i_dr,
           fi.activo_liquido           AS i_al
    FROM public.provincias pr
    LEFT JOIN vendas v   ON v.pid = pr.id
    LEFT JOIN gastos g   ON g.pid = pr.id
    LEFT JOIN stock st   ON st.pid = pr.id
    LEFT JOIN public.saldos_contabilisticos   sa ON sa.provincia_id = pr.id
    LEFT JOIN public.indicadores_financeiros  fi ON fi.provincia_id = pr.id
    WHERE v_prov IS NULL OR pr.id = v_prov
  ),
  ef AS (
    SELECT *,
           COALESCE(i_vendas, vendas)                AS vendas_ef,
           COALESCE(i_inv, investimento_pago)        AS inv_ef,
           COALESCE(i_vp, por_pagar)                 AS vp_ef,
           COALESCE(i_dr, despesas_pagas + COALESCE(i_inv, investimento_pago)
                          + ja_coberto + por_pagar)  AS desp_ef,
           COALESCE(i_at, saldo_manual,
                    COALESCE(i_vendas, vendas)
                    + COALESCE(i_inv, investimento_pago)) AS at_ef
    FROM base
  )
  SELECT COALESCE(
           jsonb_agg(linha ORDER BY (linha->>'activo_total')::numeric DESC, linha->>'nome'),
           '[]'::jsonb
         )
  INTO v_linhas
  FROM (
    SELECT jsonb_build_object(
             'id',                id,
             'nome',              nome,
             'codigo',            codigo,
             'vendas',            vendas_ef,
             'vendas_automatico', vendas,
             'vendas_manual',     i_vendas,
             'vendas_count',      vendas_count,
             'despesas_pagas',    despesas_pagas,
             'investimento_pago', inv_ef,
             'investimento_automatico', investimento_pago,
             'por_pagar',         vp_ef,
             'por_pagar_automatico', por_pagar,
             'ja_coberto',        ja_coberto,
             'pendentes_count',   pendentes_count,
             'stock_unidades',    stock_unidades,
             'stock_valor',       stock_valor,
             'activo_contabilistico', COALESCE(i_ac, stock_valor + inv_ef),
             'activo_contabilistico_manual', i_ac,
             'despesas_total',    desp_ef,
             'despesas_manual',   i_dr,
             -- O automático nunca desaparece: é a referência com que o gestor
             -- compara o valor que declarou.
             'activo_calculado',  vendas + investimento_pago,
             'saldo_manual',      i_at,
             'meta',              COALESCE(i_meta, saldo_manual),
             'meta_manual',       i_meta,
             'origem',            CASE
                                    WHEN i_at IS NOT NULL OR i_ac IS NOT NULL
                                      OR i_inv IS NOT NULL OR i_vp IS NOT NULL
                                      OR i_meta IS NOT NULL OR i_vendas IS NOT NULL
                                      OR i_dr IS NOT NULL OR i_al IS NOT NULL
                                      OR saldo_manual IS NOT NULL
                                      THEN 'gestor'
                                    ELSE 'automatico'
                                  END,
             'activo_total',      at_ef,
             'activo_liquido',    COALESCE(i_al, at_ef - desp_ef),
             'activo_liquido_manual', i_al,
             'progresso',         CASE
                                    WHEN COALESCE(i_meta, saldo_manual) IS NULL
                                      OR COALESCE(i_meta, saldo_manual) <= 0 THEN NULL
                                    ELSE round(
                                      100 * COALESCE(i_al, at_ef - desp_ef)
                                      / COALESCE(i_meta, saldo_manual)
                                    )
                                  END,
             'excedido',          desp_ef > at_ef,
             'cobertura',         CASE
                                    WHEN desp_ef > 0
                                      THEN round(100 * at_ef / desp_ef)
                                    ELSE 100
                                  END
           ) AS linha
    FROM ef
  ) t;

  SELECT jsonb_build_object(
           'vendas',            COALESCE(SUM((l->>'vendas')::numeric), 0),
           'vendas_count',      COALESCE(SUM((l->>'vendas_count')::int), 0),
           'despesas_pagas',    COALESCE(SUM((l->>'despesas_pagas')::numeric), 0),
           'investimento_pago', COALESCE(SUM((l->>'investimento_pago')::numeric), 0),
           'por_pagar',         COALESCE(SUM((l->>'por_pagar')::numeric), 0),
           'ja_coberto',        COALESCE(SUM((l->>'ja_coberto')::numeric), 0),
           'pendentes_count',   COALESCE(SUM((l->>'pendentes_count')::int), 0),
           'stock_unidades',    COALESCE(SUM((l->>'stock_unidades')::int), 0),
           'stock_valor',       COALESCE(SUM((l->>'stock_valor')::numeric), 0),
           'activo_contabilistico', COALESCE(SUM((l->>'activo_contabilistico')::numeric), 0),
           'despesas_total',    COALESCE(SUM((l->>'despesas_total')::numeric), 0),
           'activo_calculado',  COALESCE(SUM((l->>'activo_calculado')::numeric), 0),
           'activo_total',      COALESCE(SUM((l->>'activo_total')::numeric), 0),
           'activo_liquido',    COALESCE(SUM((l->>'activo_liquido')::numeric), 0),
           'saldo_manual',      COALESCE(SUM((l->>'saldo_manual')::numeric), 0),
           'meta',              SUM((l->>'meta')::numeric),
           'tem_manual',        COALESCE(BOOL_OR((l->>'origem') = 'gestor'), false)
         )
  INTO v_total
  FROM jsonb_array_elements(v_linhas) l;

  IF v_total IS NULL THEN
    v_total := jsonb_build_object(
      'vendas', 0, 'vendas_count', 0,
      'despesas_pagas', 0, 'investimento_pago', 0,
      'por_pagar', 0, 'ja_coberto', 0, 'pendentes_count', 0,
      'stock_unidades', 0, 'stock_valor', 0, 'activo_contabilistico', 0,
      'despesas_total', 0, 'activo_calculado', 0,
      'activo_total', 0, 'activo_liquido', 0,
      'saldo_manual', 0, 'meta', NULL, 'tem_manual', false
    );
  END IF;

  IF v_prov IS NULL THEN
    SELECT * INTO v_nac
    FROM public.indicadores_financeiros
    WHERE provincia_id IS NULL;

    SELECT valor INTO v_saldo_nac
    FROM public.saldos_contabilisticos
    WHERE provincia_id IS NULL;
  END IF;

  -- O valor da empresa toda, quando escrito, manda no total nacional. Sem ele,
  -- o total é a soma das províncias — e cada província pode ter o seu manual.
  v_tot_at   := COALESCE(v_nac.activo_total, v_saldo_nac,
                         (v_total->>'activo_total')::numeric, 0);
  v_tot_dr   := COALESCE(v_nac.despesas_reais,
                         (v_total->>'despesas_total')::numeric, 0);
  v_tot_meta := COALESCE(v_nac.meta_financeira, v_saldo_nac,
                         (v_total->>'meta')::numeric);
  v_tot_al   := COALESCE(
                  v_nac.activo_liquido,
                  CASE WHEN v_nac.activo_total IS NOT NULL OR v_saldo_nac IS NOT NULL
                       THEN v_tot_at - v_tot_dr
                       ELSE (v_total->>'activo_liquido')::numeric END,
                  0);

  v_total := v_total || jsonb_build_object(
    'saldo_manual', COALESCE(v_nac.activo_total, v_saldo_nac,
                             (v_total->>'saldo_manual')::numeric),
    'meta',         v_tot_meta,
    'origem',       CASE WHEN v_nac.id IS NOT NULL OR v_saldo_nac IS NOT NULL
                              OR (v_total->>'tem_manual')::boolean
                         THEN 'gestor' ELSE 'automatico' END,
    'vendas',       COALESCE(v_nac.vendas, (v_total->>'vendas')::numeric),
    'investimento_pago', COALESCE(v_nac.investimentos, (v_total->>'investimento_pago')::numeric),
    'por_pagar',    COALESCE(v_nac.valores_a_pagar, (v_total->>'por_pagar')::numeric),
    'despesas_total', v_tot_dr,
    'activo_contabilistico', COALESCE(v_nac.activo_contabilistico,
                                      (v_total->>'activo_contabilistico')::numeric),
    'activo_total', v_tot_at,
    'activo_liquido', v_tot_al,
    'progresso',    CASE
                      WHEN v_tot_meta IS NULL OR v_tot_meta <= 0 THEN NULL
                      ELSE round(100 * v_tot_al / v_tot_meta)
                    END,
    'excedido',     v_tot_dr > v_tot_at,
    'cobertura',    CASE
                      WHEN v_tot_dr > 0 THEN round(100 * v_tot_at / v_tot_dr)
                      ELSE 100
                    END
  );

  SELECT x INTO v_max
  FROM jsonb_array_elements(v_linhas) AS e(x)
  ORDER BY (x->>'activo_total')::numeric DESC
  LIMIT 1;

  SELECT COUNT(*) INTO v_risco
  FROM jsonb_array_elements(v_linhas) l
  WHERE (l->>'excedido')::boolean;

  RETURN jsonb_build_object(
    'scope',        CASE WHEN v_prov IS NULL THEN 'nacional' ELSE 'provincial' END,
    'provincia_id', v_prov,
    'provincia',    (SELECT pr.nome FROM public.provincias pr WHERE pr.id = v_prov),
    'linhas',       v_linhas,
    'total',        v_total,
    'maximo',       v_max,
    'em_risco',     v_risco
  );
END;
$$;

COMMENT ON FUNCTION public.activo_provincia(uuid) IS
  'Activo por província. Cada indicador prefere o valor escrito pela gestão (indicadores_financeiros) e cai no automático quando não há valor. Devolve o automático e o manual lado a lado para comparação.';

-- -----------------------------------------------------------------------------
-- 8. PERMISSÕES
-- -----------------------------------------------------------------------------
GRANT EXECUTE ON FUNCTION public.guardar_indicadores(jsonb, uuid, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.limpar_indicadores(uuid)               TO authenticated;
GRANT EXECUTE ON FUNCTION public.painel_financeiro(uuid)                TO authenticated;
GRANT EXECUTE ON FUNCTION public.activo_provincia(uuid)                 TO authenticated;


-- ###########################################################################
-- ##  LOJAS: CÓDIGO, NOME, PROVÍNCIA E GERENTE EM CADA FLUXO
-- ###########################################################################

-- =============================================================================
-- 0025 — LOJAS: CADA MOVIMENTO PERTENCE A UMA LOJA
-- =============================================================================
-- O PROBLEMA
-- A operação estava organizada por província. Uma província podia ter várias
-- lojas e todas as vendas, stock e despesas caíam no mesmo saco — não havia
-- forma de saber o que era de cada loja, nem de dar a cada gerente o controlo
-- do seu espaço.
--
-- A SOLUÇÃO
-- Uma tabela `lojas` com código, nome e província. Cada loja tem um gerente
-- (um `manager` com `loja_id` e `provincia_id`) e todos os fluxos passam a ter
-- `loja_id`: perfis, stock, movimentos de stock, vendas, encomendas, reservas
-- e despesas.
--
-- NADA SE PERDE
-- A migração cria uma loja principal por província (código `<PROV>-01`, nome
-- «Loja <Província>») e liga todo o histórico existente a ela. Os registos
-- antigos sem província ficam na loja da sede (Luanda). A partir daí podem
-- ser criadas mais lojas na mesma província; a primeira é a principal.
--
-- CÁLCULO AUTOMÁTICO
-- Cada loja calcula stock, vendas, despesas, investimento, valores a pagar,
-- caixa e saldo a partir dos seus próprios movimentos. O gerente da loja pode
-- corrigir caixa, saldo, investimento e valores a pagar (`lojas_indicadores`);
-- o automático continua visível ao lado e nunca é apagado.
--
-- QUEM MANDA
--   manager nacional  — cria/edita lojas em qualquer província, mas só corrige
--                       valores na sua zona (Luanda). O resto é automático.
--   manager provincial— vê e gere as lojas da sua província; corrige a loja
--                       de que é gerente.
--   store_seller      — vê e opera apenas a sua loja (stock, balcão).
--
-- IDEMPOTENTE: pode voltar a correr.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. LOJAS
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.lojas (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  codigo       text NOT NULL,
  nome         text NOT NULL,
  provincia_id uuid NOT NULL REFERENCES public.provincias(id) ON DELETE RESTRICT,
  manager_id   uuid REFERENCES public.profiles(id) ON DELETE SET NULL,
  telefone     text,
  endereco     text,
  nota         text,
  is_default   boolean NOT NULL DEFAULT false,
  is_active    boolean NOT NULL DEFAULT true,
  created_at   timestamptz NOT NULL DEFAULT now(),
  updated_at   timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT lojas_codigo_preenchido CHECK (btrim(codigo) <> ''),
  CONSTRAINT lojas_nome_preenchido   CHECK (btrim(nome) <> '')
);

CREATE UNIQUE INDEX IF NOT EXISTS lojas_codigo_unico
  ON public.lojas (upper(codigo));
CREATE UNIQUE INDEX IF NOT EXISTS lojas_default_provincia
  ON public.lojas (provincia_id) WHERE is_default;
CREATE INDEX IF NOT EXISTS idx_lojas_provincia ON public.lojas (provincia_id, is_active);
CREATE INDEX IF NOT EXISTS idx_lojas_manager   ON public.lojas (manager_id);

DROP TRIGGER IF EXISTS trg_lojas_updated ON public.lojas;
CREATE TRIGGER trg_lojas_updated
  BEFORE UPDATE ON public.lojas
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

COMMENT ON TABLE public.lojas IS
  'Lojas da INUKA. Cada uma tem código, nome, província e gerente; todos os fluxos apontam para aqui.';

-- -----------------------------------------------------------------------------
-- 2. A LOJA PRINCIPAL DE CADA PROVÍNCIA (histórico incluído)
-- -----------------------------------------------------------------------------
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

-- O gerente provincial existente passa a ser gerente da loja principal.
UPDATE public.lojas l
SET manager_id = (
  SELECT p.id
  FROM public.profiles p
  WHERE p.role = 'manager'
    AND p.is_active
    AND p.provincia_id = l.provincia_id
  ORDER BY p.created_at
  LIMIT 1
)
WHERE l.manager_id IS NULL;

-- -----------------------------------------------------------------------------
-- 3. `loja_id` EM TODOS OS FLUXOS
-- -----------------------------------------------------------------------------
ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS loja_id uuid REFERENCES public.lojas(id) ON DELETE SET NULL;

ALTER TABLE public.inventory
  ADD COLUMN IF NOT EXISTS loja_id uuid REFERENCES public.lojas(id) ON DELETE SET NULL;

ALTER TABLE public.inventory_movements
  ADD COLUMN IF NOT EXISTS loja_id uuid REFERENCES public.lojas(id) ON DELETE SET NULL;

ALTER TABLE public.sales
  ADD COLUMN IF NOT EXISTS loja_id uuid REFERENCES public.lojas(id) ON DELETE SET NULL;

ALTER TABLE public.orders
  ADD COLUMN IF NOT EXISTS loja_id uuid REFERENCES public.lojas(id) ON DELETE SET NULL;

ALTER TABLE public.reservations
  ADD COLUMN IF NOT EXISTS loja_id uuid REFERENCES public.lojas(id) ON DELETE SET NULL;

ALTER TABLE public.despesas
  ADD COLUMN IF NOT EXISTS loja_id uuid REFERENCES public.lojas(id) ON DELETE SET NULL;

CREATE INDEX IF NOT EXISTS idx_profiles_loja    ON public.profiles (loja_id);
CREATE INDEX IF NOT EXISTS idx_inventory_loja   ON public.inventory (loja_id);
CREATE INDEX IF NOT EXISTS idx_movements_loja   ON public.inventory_movements (loja_id);
CREATE INDEX IF NOT EXISTS idx_sales_loja       ON public.sales (loja_id);
CREATE INDEX IF NOT EXISTS idx_orders_loja      ON public.orders (loja_id);
CREATE INDEX IF NOT EXISTS idx_reservas_loja    ON public.reservations (loja_id);
CREATE INDEX IF NOT EXISTS idx_despesas_loja    ON public.despesas (loja_id);

-- Perfis: quem tem província fica na loja principal dessa província. A
-- administração nacional fica sem loja (vê todas).
UPDATE public.profiles p
SET loja_id = (
  SELECT l.id FROM public.lojas l
  WHERE l.provincia_id = p.provincia_id AND l.is_default
  LIMIT 1
)
WHERE p.loja_id IS NULL
  AND p.provincia_id IS NOT NULL;

-- Fluxos: loja principal da província; sem província, a loja da sede.
DO $$
DECLARE
  v_tabela text;
BEGIN
  FOREACH v_tabela IN ARRAY ARRAY[
    'inventory', 'inventory_movements', 'sales', 'orders', 'reservations', 'despesas'
  ] LOOP
    EXECUTE format($f$
      UPDATE public.%I x
      SET loja_id = COALESCE(
        (SELECT l.id FROM public.lojas l
         WHERE l.provincia_id = x.provincia_id AND l.is_default LIMIT 1),
        (SELECT l.id FROM public.lojas l
         WHERE l.provincia_id = public.default_province() AND l.is_default LIMIT 1)
      )
      WHERE x.loja_id IS NULL
    $f$, v_tabela);
  END LOOP;
END $$;

-- O stock deixa de ser único por (produto, província) e passa a ser único por
-- (produto, loja): duas lojas da mesma província podem ter o mesmo produto.
DROP INDEX IF EXISTS public.inventory_produto_provincia;
CREATE UNIQUE INDEX IF NOT EXISTS inventory_produto_loja
  ON public.inventory (product_id, loja_id) WHERE loja_id IS NOT NULL;

-- -----------------------------------------------------------------------------
-- 4. QUEM É QUEM
-- -----------------------------------------------------------------------------
-- Loja principal de uma província (ou da sede, quando a província é nula).
CREATE OR REPLACE FUNCTION public.loja_da_provincia(p_provincia_id uuid)
RETURNS uuid
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT l.id
  FROM public.lojas l
  WHERE l.is_active
    AND l.provincia_id = COALESCE(p_provincia_id, public.default_province())
  ORDER BY l.is_default DESC, l.created_at
  LIMIT 1;
$$;

-- A loja de quem está autenticado. Sem loja atribuída, cai na principal da
-- sua província — ninguém fica sem loja por esquecimento.
CREATE OR REPLACE FUNCTION public.minha_loja()
RETURNS uuid
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT COALESCE(
    (SELECT p.loja_id FROM public.profiles p WHERE p.id = auth.uid()),
    public.loja_da_provincia(public.my_province())
  );
$$;

-- Gerir a loja (criar, editar, atribuir gerente): gestão da província.
CREATE OR REPLACE FUNCTION public.can_manage_loja(p_loja_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.lojas l
    WHERE l.id = p_loja_id
      AND public.is_manager()
      AND public.can_manage_province(l.provincia_id)
  );
$$;

-- Corrigir os valores da loja: o gerente da loja; a administração nacional
-- apenas na sua zona (Luanda). Todo o resto é automático.
CREATE OR REPLACE FUNCTION public.pode_editar_loja(p_loja_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.lojas l
    WHERE l.id = p_loja_id
      AND public.is_manager()
      AND (
        (public.is_national() AND l.provincia_id = public.default_province())
        OR l.manager_id = auth.uid()
      )
  );
$$;

GRANT EXECUTE ON FUNCTION public.loja_da_provincia(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.minha_loja()            TO authenticated;
GRANT EXECUTE ON FUNCTION public.can_manage_loja(uuid)   TO authenticated;
GRANT EXECUTE ON FUNCTION public.pode_editar_loja(uuid)  TO authenticated;

-- -----------------------------------------------------------------------------
-- 5. PREENCHER A LOJA AUTOMATICAMENTE
-- -----------------------------------------------------------------------------
-- Corre depois dos triggers `trg_fill_province_*` (o nome começa por
-- `trg_zfill`), para já encontrar a província preenchida.
CREATE OR REPLACE FUNCTION public.fill_loja()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
BEGIN
  IF NEW.loja_id IS NULL THEN
    NEW.loja_id := public.loja_da_provincia(NEW.provincia_id);
  ELSIF TG_OP = 'UPDATE'
        AND NEW.provincia_id IS DISTINCT FROM OLD.provincia_id
        AND (SELECT l.provincia_id FROM public.lojas l WHERE l.id = NEW.loja_id)
            IS DISTINCT FROM NEW.provincia_id THEN
    NEW.loja_id := public.loja_da_provincia(NEW.provincia_id);
  END IF;
  RETURN NEW;
END;
$$;

DO $$
DECLARE
  v_tabela text;
BEGIN
  FOREACH v_tabela IN ARRAY ARRAY[
    'profiles', 'inventory', 'inventory_movements', 'sales', 'orders',
    'reservations', 'despesas'
  ] LOOP
    EXECUTE format(
      'DROP TRIGGER IF EXISTS trg_zfill_loja_%1$s ON public.%1$I', v_tabela);
    EXECUTE format(
      'CREATE TRIGGER trg_zfill_loja_%1$s BEFORE INSERT OR UPDATE OF provincia_id
       ON public.%1$I FOR EACH ROW EXECUTE FUNCTION public.fill_loja()', v_tabela);
  END LOOP;
END $$;

-- -----------------------------------------------------------------------------
-- 6. RLS
-- -----------------------------------------------------------------------------
ALTER TABLE public.lojas ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS lojas_read ON public.lojas;
CREATE POLICY lojas_read ON public.lojas
  FOR SELECT TO authenticated
  USING (
    public.is_national()
    OR (public.is_manager() AND public.can_see_province(lojas.provincia_id))
    OR lojas.id = public.minha_loja()
  );

DROP POLICY IF EXISTS lojas_write ON public.lojas;
CREATE POLICY lojas_write ON public.lojas
  FOR ALL TO authenticated
  USING (public.is_manager() AND public.can_manage_province(lojas.provincia_id))
  WITH CHECK (public.is_manager() AND public.can_manage_province(lojas.provincia_id));

-- O vendedor de loja deixa de ver o stock da província inteira: passa a ver o
-- da sua loja. A gestão continua a ver a província (ou o país).
DROP POLICY IF EXISTS inventory_read ON public.inventory;
CREATE POLICY inventory_read ON public.inventory
  FOR SELECT TO authenticated
  USING (
    public.can_see_province(inventory.provincia_id)
    AND (
      NOT public.is_store_seller()
      OR inventory.loja_id = public.minha_loja()
    )
  );

DROP POLICY IF EXISTS inventory_manager_write ON public.inventory;
CREATE POLICY inventory_manager_write ON public.inventory
  FOR ALL TO authenticated
  USING (
    (public.is_manager() AND public.can_manage_province(inventory.provincia_id))
    OR (public.is_store_seller() AND inventory.loja_id = public.minha_loja())
  )
  WITH CHECK (
    (public.is_manager() AND public.can_manage_province(inventory.provincia_id))
    OR (public.is_store_seller() AND inventory.loja_id = public.minha_loja())
  );

DROP POLICY IF EXISTS inventory_movements_read ON public.inventory_movements;
CREATE POLICY inventory_movements_read ON public.inventory_movements
  FOR SELECT TO authenticated
  USING (
    (public.is_manager() OR public.is_seller() OR public.is_store_seller())
    AND public.can_see_province(inventory_movements.provincia_id)
    AND (
      NOT public.is_store_seller()
      OR inventory_movements.loja_id = public.minha_loja()
    )
  );

DROP POLICY IF EXISTS inventory_movements_manager_write ON public.inventory_movements;
CREATE POLICY inventory_movements_manager_write ON public.inventory_movements
  FOR ALL TO authenticated
  USING (
    (public.is_manager() AND public.can_manage_province(inventory_movements.provincia_id))
    OR (public.is_store_seller() AND inventory_movements.loja_id = public.minha_loja())
  )
  WITH CHECK (
    (public.is_manager() AND public.can_manage_province(inventory_movements.provincia_id))
    OR (public.is_store_seller() AND inventory_movements.loja_id = public.minha_loja())
  );

DROP POLICY IF EXISTS sales_select ON public.sales;
CREATE POLICY sales_select ON public.sales
  FOR SELECT TO authenticated
  USING (
    (sales.seller_id = auth.uid() OR public.is_manager() OR public.is_store_seller())
    AND public.can_see_province(sales.provincia_id)
    AND (
      NOT public.is_store_seller()
      OR sales.loja_id = public.minha_loja()
    )
  );

DROP POLICY IF EXISTS orders_select ON public.orders;
CREATE POLICY orders_select ON public.orders
  FOR SELECT TO authenticated
  USING (
    (
      orders.customer_id = auth.uid()
      OR orders.seller_id = auth.uid()
      OR public.is_manager()
      OR public.is_store_seller()
      OR (public.is_seller() AND public.is_my_customer(orders.customer_id))
    )
    AND public.can_see_province(orders.provincia_id)
    AND (
      NOT public.is_store_seller()
      OR orders.loja_id = public.minha_loja()
    )
  );

-- -----------------------------------------------------------------------------
-- 7. CRIAR / EDITAR LOJA
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.guardar_loja(
  p_codigo       text,
  p_nome         text,
  p_provincia_id uuid,
  p_manager_id   uuid DEFAULT NULL,
  p_telefone     text DEFAULT NULL,
  p_endereco     text DEFAULT NULL,
  p_nota         text DEFAULT NULL,
  p_is_active    boolean DEFAULT true,
  p_id           uuid DEFAULT NULL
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

    -- Mudar de província só enquanto a loja não tem movimentos: senão o
    -- histórico passava a pertencer a outra província sem ninguém saber.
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
    -- A primeira loja da província é a principal.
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
      (codigo, nome, provincia_id, manager_id, telefone, endereco, nota, is_default, is_active)
    VALUES
      (v_codigo, v_nome, p_provincia_id, p_manager_id,
       NULLIF(btrim(COALESCE(p_telefone, '')), ''),
       NULLIF(btrim(COALESCE(p_endereco, '')), ''),
       NULLIF(btrim(COALESCE(p_nota, '')), ''),
       v_default, COALESCE(p_is_active, true))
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
           updated_at  = now()
     WHERE id = v_id;
  END IF;

  -- O gerente fica ligado à loja e à província dela.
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
                             'manager_id', p_manager_id));

  RETURN (
    SELECT jsonb_build_object(
             'id', l.id, 'codigo', l.codigo, 'nome', l.nome,
             'provincia_id', l.provincia_id,
             'provincia', pr.nome,
             'manager_id', l.manager_id,
             'manager', p.full_name,
             'is_default', l.is_default,
             'is_active', l.is_active
           )
    FROM public.lojas l
    LEFT JOIN public.provincias pr ON pr.id = l.provincia_id
    LEFT JOIN public.profiles  p  ON p.id = l.manager_id
    WHERE l.id = v_id
  );
END;
$$;

-- -----------------------------------------------------------------------------
-- 8. VALORES DA LOJA (caixa, saldo, investimento, a pagar)
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.lojas_indicadores (
  loja_id         uuid PRIMARY KEY REFERENCES public.lojas(id) ON DELETE CASCADE,
  caixa           numeric(14,2) CHECK (caixa           IS NULL OR caixa           >= 0),
  saldo           numeric(14,2),
  investimento    numeric(14,2) CHECK (investimento    IS NULL OR investimento    >= 0),
  valores_a_pagar numeric(14,2) CHECK (valores_a_pagar IS NULL OR valores_a_pagar >= 0),
  nota            text,
  definido_por    uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  updated_at      timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT lojas_indicadores_nota CHECK (nota IS NULL OR btrim(nota) <> '')
);

CREATE TABLE IF NOT EXISTS public.lojas_indicadores_hist (
  id             bigserial PRIMARY KEY,
  loja_id        uuid NOT NULL REFERENCES public.lojas(id) ON DELETE CASCADE,
  campo          text NOT NULL,
  valor_anterior numeric(14,2),
  valor_novo     numeric(14,2),
  nota           text,
  alterado_por   uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at     timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_lojas_hist
  ON public.lojas_indicadores_hist (loja_id, created_at DESC);

ALTER TABLE public.lojas_indicadores      ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.lojas_indicadores_hist ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS lojas_indicadores_read ON public.lojas_indicadores;
CREATE POLICY lojas_indicadores_read ON public.lojas_indicadores
  FOR SELECT TO authenticated
  USING (public.can_manage_loja(lojas_indicadores.loja_id)
         OR public.pode_editar_loja(lojas_indicadores.loja_id));

DROP POLICY IF EXISTS lojas_hist_read ON public.lojas_indicadores_hist;
CREATE POLICY lojas_hist_read ON public.lojas_indicadores_hist
  FOR SELECT TO authenticated
  USING (public.can_manage_loja(lojas_indicadores_hist.loja_id)
         OR public.pode_editar_loja(lojas_indicadores_hist.loja_id));

-- Gravar os quatro valores da loja. Chave ausente = mantém; null = automático.
CREATE OR REPLACE FUNCTION public.guardar_indicadores_loja(
  p_loja_id uuid,
  p_valores jsonb,
  p_nota    text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_uid    uuid := auth.uid();
  v_nota   text := NULLIF(btrim(COALESCE(p_nota, '')), '');
  v_row    public.lojas_indicadores%ROWTYPE;
  v_caixa  numeric;
  v_saldo  numeric;
  v_inv    numeric;
  v_vp     numeric;
  v_campo  text;
  v_ant    numeric;
  v_nov    numeric;
  v_alt    jsonb := '[]'::jsonb;
BEGIN
  IF NOT public.pode_editar_loja(p_loja_id) THEN
    RAISE EXCEPTION 'Só o gerente desta loja (ou a administração na sua zona) corrige estes valores'
      USING ERRCODE = '42501';
  END IF;

  IF p_valores IS NULL OR jsonb_typeof(p_valores) <> 'object' THEN
    RAISE EXCEPTION 'Indique os valores a guardar' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_row FROM public.lojas_indicadores WHERE loja_id = p_loja_id;

  v_caixa := CASE WHEN p_valores ? 'caixa'
                  THEN NULLIF(p_valores->>'caixa', '')::numeric ELSE v_row.caixa END;
  v_saldo := CASE WHEN p_valores ? 'saldo'
                  THEN NULLIF(p_valores->>'saldo', '')::numeric ELSE v_row.saldo END;
  v_inv   := CASE WHEN p_valores ? 'investimento'
                  THEN NULLIF(p_valores->>'investimento', '')::numeric ELSE v_row.investimento END;
  v_vp    := CASE WHEN p_valores ? 'valores_a_pagar'
                  THEN NULLIF(p_valores->>'valores_a_pagar', '')::numeric ELSE v_row.valores_a_pagar END;

  IF v_caixa IS NOT NULL AND v_caixa < 0 THEN
    RAISE EXCEPTION 'O caixa não pode ser negativo' USING ERRCODE = '22023';
  END IF;
  IF v_inv IS NOT NULL AND v_inv < 0 THEN
    RAISE EXCEPTION 'O investimento não pode ser negativo' USING ERRCODE = '22023';
  END IF;
  IF v_vp IS NOT NULL AND v_vp < 0 THEN
    RAISE EXCEPTION 'Os valores a pagar não podem ser negativos' USING ERRCODE = '22023';
  END IF;

  FOR v_campo, v_ant, v_nov IN
    SELECT * FROM (VALUES
      ('caixa',           v_row.caixa,           v_caixa),
      ('saldo',           v_row.saldo,           v_saldo),
      ('investimento',    v_row.investimento,    v_inv),
      ('valores_a_pagar', v_row.valores_a_pagar, v_vp)
    ) AS t(campo, anterior, novo)
    WHERE anterior IS DISTINCT FROM novo
  LOOP
    INSERT INTO public.lojas_indicadores_hist
      (loja_id, campo, valor_anterior, valor_novo, nota, alterado_por)
    VALUES (p_loja_id, v_campo, v_ant, v_nov, v_nota, v_uid);
    v_alt := v_alt || to_jsonb(v_campo);
  END LOOP;

  IF v_caixa IS NULL AND v_saldo IS NULL AND v_inv IS NULL AND v_vp IS NULL THEN
    DELETE FROM public.lojas_indicadores WHERE loja_id = p_loja_id;
  ELSIF v_row.loja_id IS NULL THEN
    INSERT INTO public.lojas_indicadores
      (loja_id, caixa, saldo, investimento, valores_a_pagar, nota, definido_por)
    VALUES (p_loja_id, v_caixa, v_saldo, v_inv, v_vp, v_nota, v_uid);
  ELSE
    UPDATE public.lojas_indicadores
       SET caixa = v_caixa, saldo = v_saldo, investimento = v_inv,
           valores_a_pagar = v_vp, nota = v_nota, definido_por = v_uid,
           updated_at = now()
     WHERE loja_id = p_loja_id;
  END IF;

  INSERT INTO public.audit_logs (user_id, action, entity, entity_id, new_data)
  VALUES (v_uid, 'loja_indicadores_guardados', 'lojas_indicadores', p_loja_id,
          jsonb_build_object('alterados', v_alt, 'nota', v_nota));

  RETURN jsonb_build_object('loja_id', p_loja_id, 'alterados', v_alt);
END;
$$;

CREATE OR REPLACE FUNCTION public.limpar_indicadores_loja(p_loja_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_n   int := 0;
BEGIN
  IF NOT public.pode_editar_loja(p_loja_id) THEN
    RAISE EXCEPTION 'Só o gerente desta loja corrige estes valores' USING ERRCODE = '42501';
  END IF;

  DELETE FROM public.lojas_indicadores WHERE loja_id = p_loja_id;
  GET DIAGNOSTICS v_n = ROW_COUNT;

  IF v_n > 0 THEN
    INSERT INTO public.lojas_indicadores_hist
      (loja_id, campo, nota, alterado_por)
    VALUES (p_loja_id, 'todos', 'Loja reposta no automático', v_uid);
  END IF;

  RETURN jsonb_build_object('removido', v_n > 0, 'loja_id', p_loja_id);
END;
$$;

-- -----------------------------------------------------------------------------
-- 9. VISÃO POR LOJA
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.lojas_overview(p_provincia_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_prov   uuid;
  v_lojas  jsonb;
  v_total  jsonb;
BEGIN
  IF NOT (public.is_manager() OR public.is_store_seller()) THEN
    RAISE EXCEPTION 'Apenas a loja e a gestão consultam as lojas' USING ERRCODE = '42501';
  END IF;

  IF public.is_national() THEN
    v_prov := p_provincia_id;
  ELSE
    v_prov := public.my_province();
  END IF;

  WITH stock AS (
    SELECT i.loja_id,
           COALESCE(SUM(i.quantity), 0)::int AS unidades,
           COALESCE(SUM(i.quantity * p.official_price), 0)::numeric AS valor
    FROM public.inventory i
    JOIN public.products p ON p.id = i.product_id
    WHERE p.is_active AND i.loja_id IS NOT NULL
    GROUP BY 1
  ),
  vendas AS (
    SELECT s.loja_id,
           COALESCE(SUM(s.total_amount), 0)::numeric AS valor,
           COUNT(*) AS qtd
    FROM public.sales s
    WHERE s.status <> 'cancelled' AND s.loja_id IS NOT NULL
    GROUP BY 1
  ),
  gastos AS (
    SELECT d.loja_id,
           COALESCE(SUM(d.valor) FILTER (WHERE d.estado = 'paga' AND d.tipo = 'despesa'), 0)::numeric AS pagas,
           COALESCE(SUM(d.valor) FILTER (WHERE d.estado = 'paga' AND d.tipo = 'investimento'), 0)::numeric AS investimento,
           COALESCE(SUM(GREATEST(d.valor - public.despesa_coberto(d.id), 0))
                    FILTER (WHERE d.estado = 'pendente'), 0)::numeric AS por_pagar,
           COALESCE(SUM(LEAST(public.despesa_coberto(d.id), d.valor))
                    FILTER (WHERE d.estado = 'pendente'), 0)::numeric AS ja_coberto,
           COUNT(*) FILTER (WHERE d.estado = 'pendente') AS pendentes
    FROM public.despesas d
    WHERE d.estado <> 'anulada' AND d.loja_id IS NOT NULL
    GROUP BY 1
  ),
  comissoes AS (
    SELECT s.loja_id,
           COALESCE(SUM(c.amount) FILTER (WHERE c.status = 'pending'), 0)::numeric AS pendente
    FROM public.sale_commissions c
    JOIN public.sales s ON s.id = c.sale_id
    WHERE s.loja_id IS NOT NULL
    GROUP BY 1
  ),
  base AS (
    SELECT l.id,
           l.codigo,
           l.nome,
           l.provincia_id,
           pr.nome AS provincia,
           l.manager_id,
           p.full_name AS manager,
           l.telefone,
           l.endereco,
           l.nota AS loja_nota,
           l.is_default,
           l.is_active,
           COALESCE(st.unidades, 0)     AS stock_unidades,
           COALESCE(st.valor, 0)        AS stock_valor,
           COALESCE(v.valor, 0)         AS vendas,
           COALESCE(v.qtd, 0)           AS vendas_count,
           COALESCE(g.pagas, 0)         AS despesas_pagas,
           COALESCE(g.investimento, 0)  AS investimento_pago,
           COALESCE(g.por_pagar, 0)     AS por_pagar,
           COALESCE(g.ja_coberto, 0)    AS ja_coberto,
           COALESCE(g.pendentes, 0)     AS pendentes_count,
           COALESCE(cm.pendente, 0)     AS comissoes_pendentes,
           li.caixa                     AS m_caixa,
           li.saldo                     AS m_saldo,
           li.investimento              AS m_inv,
           li.valores_a_pagar           AS m_vp,
           li.nota,
           li.updated_at,
           public.pode_editar_loja(l.id) AS pode_editar
    FROM public.lojas l
    JOIN public.provincias pr ON pr.id = l.provincia_id
    LEFT JOIN public.profiles p ON p.id = l.manager_id
    LEFT JOIN stock st      ON st.loja_id = l.id
    LEFT JOIN vendas v      ON v.loja_id = l.id
    LEFT JOIN gastos g      ON g.loja_id = l.id
    LEFT JOIN comissoes cm  ON cm.loja_id = l.id
    LEFT JOIN public.lojas_indicadores li ON li.loja_id = l.id
    WHERE (v_prov IS NULL OR l.provincia_id = v_prov)
      AND (
        public.is_national()
        OR public.can_manage_province(l.provincia_id)
        OR l.id = public.minha_loja()
      )
  ),
  ef AS (
    SELECT *,
           COALESCE(m_caixa, vendas - despesas_pagas - investimento_pago) AS caixa,
           COALESCE(m_saldo, vendas - (despesas_pagas + investimento_pago
                                       + ja_coberto + por_pagar)) AS saldo,
           COALESCE(m_inv, investimento_pago) AS investimento,
           COALESCE(m_vp, por_pagar + comissoes_pendentes) AS valores_a_pagar
    FROM base
  )
  SELECT COALESCE(
           jsonb_agg(
             jsonb_build_object(
               'id', id, 'codigo', codigo, 'nome', nome,
               'provincia_id', provincia_id, 'provincia', provincia,
               'manager_id', manager_id, 'manager', manager,
               'telefone', telefone, 'endereco', endereco, 'loja_nota', loja_nota,
               'is_default', is_default, 'is_active', is_active,
               'stock_unidades', stock_unidades, 'stock_valor', stock_valor,
               'vendas', vendas, 'vendas_count', vendas_count,
               'despesas_pagas', despesas_pagas,
               'investimento_pago', investimento_pago,
               'por_pagar', por_pagar, 'ja_coberto', ja_coberto,
               'pendentes_count', pendentes_count,
               'comissoes_pendentes', comissoes_pendentes,
               'caixa', jsonb_build_object(
                 'automatico', vendas - despesas_pagas - investimento_pago,
                 'manual', m_caixa, 'valor', caixa,
                 'origem', CASE WHEN m_caixa IS NULL THEN 'automatico' ELSE 'gestor' END),
               'saldo', jsonb_build_object(
                 'automatico', vendas - (despesas_pagas + investimento_pago
                                         + ja_coberto + por_pagar),
                 'manual', m_saldo, 'valor', saldo,
                 'origem', CASE WHEN m_saldo IS NULL THEN 'automatico' ELSE 'gestor' END),
               'investimento', jsonb_build_object(
                 'automatico', investimento_pago,
                 'manual', m_inv, 'valor', investimento,
                 'origem', CASE WHEN m_inv IS NULL THEN 'automatico' ELSE 'gestor' END),
               'valores_a_pagar', jsonb_build_object(
                 'automatico', por_pagar + comissoes_pendentes,
                 'manual', m_vp, 'valor', valores_a_pagar,
                 'origem', CASE WHEN m_vp IS NULL THEN 'automatico' ELSE 'gestor' END),
               'pode_editar', pode_editar,
               'nota', nota, 'updated_at', updated_at
             )
             ORDER BY is_default DESC, nome
           ),
           '[]'::jsonb
         )
  INTO v_lojas
  FROM ef;

  SELECT jsonb_build_object(
           'lojas',          COUNT(*),
           'stock_unidades', COALESCE(SUM((l->>'stock_unidades')::int), 0),
           'stock_valor',    COALESCE(SUM((l->>'stock_valor')::numeric), 0),
           'vendas',         COALESCE(SUM((l->>'vendas')::numeric), 0),
           'despesas_pagas', COALESCE(SUM((l->>'despesas_pagas')::numeric), 0),
           'investimento_pago', COALESCE(SUM((l->>'investimento_pago')::numeric), 0),
           'por_pagar',      COALESCE(SUM((l->>'por_pagar')::numeric), 0),
           'caixa',          COALESCE(SUM((l->'caixa'->>'valor')::numeric), 0),
           'saldo',          COALESCE(SUM((l->'saldo'->>'valor')::numeric), 0)
         )
  INTO v_total
  FROM jsonb_array_elements(v_lojas) l;

  RETURN jsonb_build_object(
    'scope',        CASE WHEN v_prov IS NULL THEN 'nacional' ELSE 'provincial' END,
    'provincia_id', v_prov,
    'provincia',    (SELECT pr.nome FROM public.provincias pr WHERE pr.id = v_prov),
    'lojas',        v_lojas,
    'total',        v_total
  );
END;
$$;

-- -----------------------------------------------------------------------------
-- 10. STOCK PASSA A SER POR LOJA
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.set_product_stock(
  p_product_id   uuid,
  p_quantity     int,
  p_reason       text DEFAULT NULL,
  p_provincia_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_prov uuid := COALESCE(p_provincia_id, public.my_province());
  v_loja uuid;
  v_prev int := 0;
  v_nome text;
BEGIN
  IF NOT public.can_manage_stock() THEN
    RAISE EXCEPTION 'Apenas a loja e a gerência podem alterar stock'
      USING ERRCODE = '42501';
  END IF;

  IF public.is_manager() THEN
    IF NOT public.can_manage_province(v_prov) THEN
      RAISE EXCEPTION 'Só pode alterar stock da sua província' USING ERRCODE = '42501';
    END IF;
  ELSIF v_prov IS DISTINCT FROM public.my_province() THEN
    RAISE EXCEPTION 'Só pode alterar stock da sua província' USING ERRCODE = '42501';
  END IF;

  IF p_quantity < 0 THEN
    RAISE EXCEPTION 'A quantidade não pode ser negativa';
  END IF;

  SELECT name INTO v_nome FROM public.products WHERE id = p_product_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Produto inexistente';
  END IF;

  -- A loja de quem está a mexer, se for da mesma província; senão a principal.
  SELECT l.id INTO v_loja
  FROM public.lojas l
  WHERE l.id = public.minha_loja()
    AND l.provincia_id IS NOT DISTINCT FROM v_prov;

  v_loja := COALESCE(v_loja, public.loja_da_provincia(v_prov));

  SELECT COALESCE(i.quantity, 0) INTO v_prev
  FROM public.inventory i
  WHERE i.product_id = p_product_id
    AND i.loja_id = v_loja;

  v_prev := COALESCE(v_prev, 0);

  INSERT INTO public.inventory (product_id, provincia_id, loja_id, quantity)
  VALUES (p_product_id, v_prov, v_loja, p_quantity)
  ON CONFLICT (product_id, loja_id) WHERE loja_id IS NOT NULL
  DO UPDATE SET quantity = EXCLUDED.quantity, updated_at = now();

  INSERT INTO public.inventory_movements (
    product_id, provincia_id, loja_id, type, quantity, previous_quantity,
    new_quantity, notes, created_by
  )
  VALUES (
    p_product_id, v_prov, v_loja, 'adjustment', p_quantity - v_prev, v_prev,
    p_quantity, COALESCE(NULLIF(btrim(p_reason), ''), 'Ajuste manual de stock'),
    auth.uid()
  );

  RETURN jsonb_build_object(
    'product_id', p_product_id,
    'product_name', v_nome,
    'provincia_id', v_prov,
    'loja_id', v_loja,
    'quantity', p_quantity
  );
END;
$$;

-- -----------------------------------------------------------------------------
-- 10.1 TRANSFERÊNCIAS DE STOCK ENTRE PROVÍNCIAS
-- -----------------------------------------------------------------------------
-- A versão antiga escrevia no stock «da província» com
-- `ON CONFLICT (product_id, provincia_id)`. Esse índice deixou de existir
-- (agora o stock é único por loja), por isso a função é rescrita: a
-- transferência entra e sai pela loja principal de cada província.
CREATE OR REPLACE FUNCTION public.decide_stock_transfer(
  p_transfer_id uuid,
  p_approve     boolean
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_tr       public.stock_transfers;
  v_origem   int;
  v_loja_ori uuid;
  v_loja_dst uuid;
BEGIN
  -- A aprovação é sempre nacional: é o controlo central das quantidades.
  IF NOT public.is_national() THEN
    RAISE EXCEPTION 'Apenas a administração nacional aprova transferências'
      USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_tr FROM public.stock_transfers t
  WHERE t.id = p_transfer_id FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Transferência inexistente';
  END IF;

  IF v_tr.status <> 'pending' THEN
    RAISE EXCEPTION 'Esta transferência já foi decidida (estado: %)', v_tr.status;
  END IF;

  IF NOT p_approve THEN
    UPDATE public.stock_transfers t
    SET status = 'rejected', decided_by = auth.uid(), decided_at = now(), updated_at = now()
    WHERE t.id = v_tr.id;

    RETURN jsonb_build_object('transfer_id', v_tr.id, 'status', 'rejected');
  END IF;

  -- As lojas principais das duas províncias (a da sede quando a província é nula).
  v_loja_ori := public.loja_da_provincia(v_tr.from_provincia_id);
  v_loja_dst := public.loja_da_provincia(v_tr.to_provincia_id);

  IF v_loja_ori IS NULL OR v_loja_dst IS NULL THEN
    RAISE EXCEPTION 'Não há loja registada numa das províncias desta transferência';
  END IF;

  SELECT i.quantity INTO v_origem
  FROM public.inventory i
  WHERE i.product_id = v_tr.product_id
    AND i.loja_id = v_loja_ori
  FOR UPDATE;

  IF v_origem IS NULL THEN
    RAISE EXCEPTION 'A loja de origem não tem stock deste produto';
  END IF;

  IF v_origem < v_tr.quantity THEN
    RAISE EXCEPTION 'Stock insuficiente na origem (disponível: %)', v_origem;
  END IF;

  UPDATE public.inventory i
  SET quantity = i.quantity - v_tr.quantity, updated_at = now()
  WHERE i.product_id = v_tr.product_id
    AND i.loja_id = v_loja_ori;

  INSERT INTO public.inventory_movements (
    product_id, provincia_id, loja_id, type, quantity, previous_quantity,
    new_quantity, reference, notes, created_by
  )
  VALUES (
    v_tr.product_id, v_tr.from_provincia_id, v_loja_ori, 'out', v_tr.quantity,
    v_origem, v_origem - v_tr.quantity, v_tr.reference,
    'Transferência enviada', auth.uid()
  );

  -- Destino: pode ainda não ter linha de stock
  INSERT INTO public.inventory (product_id, provincia_id, loja_id, quantity)
  VALUES (v_tr.product_id, v_tr.to_provincia_id, v_loja_dst, v_tr.quantity)
  ON CONFLICT (product_id, loja_id) WHERE loja_id IS NOT NULL
  DO UPDATE SET quantity = inventory.quantity + EXCLUDED.quantity, updated_at = now();

  INSERT INTO public.inventory_movements (
    product_id, provincia_id, loja_id, type, quantity, previous_quantity,
    new_quantity, reference, notes, created_by
  )
  SELECT
    v_tr.product_id, v_tr.to_provincia_id, v_loja_dst, 'in', v_tr.quantity,
    i.quantity - v_tr.quantity, i.quantity, v_tr.reference,
    'Transferência recebida', auth.uid()
  FROM public.inventory i
  WHERE i.product_id = v_tr.product_id
    AND i.loja_id = v_loja_dst;

  UPDATE public.stock_transfers t
  SET status = 'approved', decided_by = auth.uid(), decided_at = now(), updated_at = now()
  WHERE t.id = v_tr.id;

  RETURN jsonb_build_object('transfer_id', v_tr.id, 'status', 'approved');
END;
$$;

-- -----------------------------------------------------------------------------
-- 11. A ADMINISTRAÇÃO NACIONAL SÓ CORRIGE A SUA ZONA
-- -----------------------------------------------------------------------------
-- O painel financeiro da província continua a existir, mas o gestor nacional
-- não pode escrever valores fora de Luanda: o resto do país é automático.
-- A linha da empresa (provincia_id nulo) continua a ser dele — é o painel
-- global, não a correcção de outra província.
CREATE OR REPLACE FUNCTION public.protege_indicadores_nacional()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
BEGIN
  IF public.is_national()
     AND NEW.provincia_id IS NOT NULL
     AND NEW.provincia_id IS DISTINCT FROM public.default_province() THEN
    RAISE EXCEPTION 'A administração nacional só corrige a sua zona (Luanda). As outras províncias calculam automaticamente.'
      USING ERRCODE = '42501';
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_protege_indicadores_nacional ON public.indicadores_financeiros;
CREATE TRIGGER trg_protege_indicadores_nacional
  BEFORE INSERT OR UPDATE ON public.indicadores_financeiros
  FOR EACH ROW EXECUTE FUNCTION public.protege_indicadores_nacional();

-- -----------------------------------------------------------------------------
-- 12. PERMISSÕES
-- -----------------------------------------------------------------------------
GRANT EXECUTE ON FUNCTION public.guardar_loja(text, text, uuid, uuid, text, text, text, boolean, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.guardar_indicadores_loja(uuid, jsonb, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.limpar_indicadores_loja(uuid)               TO authenticated;
GRANT EXECUTE ON FUNCTION public.lojas_overview(uuid)                        TO authenticated;
GRANT EXECUTE ON FUNCTION public.set_product_stock(uuid, int, text, uuid)    TO authenticated;
GRANT EXECUTE ON FUNCTION public.decide_stock_transfer(uuid, boolean)        TO authenticated;
