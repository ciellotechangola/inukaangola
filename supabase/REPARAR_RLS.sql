-- =============================================================================
--  INUKA ANGOLA — REPARAÇÃO DAS POLÍTICAS (RLS)
-- =============================================================================
--  SINTOMA QUE ISTO CORRIGE
--  Listas a zero (pedidos de revendedor, lojas, preços de grosso, candidaturas,
--  saldos, eventos de venda) apesar de os dados existirem na base.
--  Causa: a 0002 apagou todas as políticas do esquema `public` e só recriou
--  as suas; as das migrações seguintes ficaram a faltar. Com RLS ligado e sem
--  política, a tabela devolve zero linhas a toda a gente.
--
--  O QUE ESTE FICHEIRO FAZ
--  Reaplica, por ordem cronológica, APENAS:
--    · ALTER TABLE … ENABLE/DISABLE ROW LEVEL SECURITY
--    · DROP POLICY / CREATE POLICY
--  Nenhuma destas instruções apaga nem altera linhas. Os dados não são tocados.
--  (Os GRANT ficam de fora de propósito: a 0002 nunca os afecta, e os das
--   migrações antigas apontam para assinaturas que já mudaram.)
--
--  COMO USAR
--  1. Supabase → SQL Editor → New query
--  2. Colar este ficheiro e clicar em RUN
--  3. Confirmar:  SELECT count(*) FROM public.revendedor_pedidos;
--     (com a sessão de um gestor, tem de devolver as linhas reais)
--  4. Opcional, para ver se ficou tudo bem:
--     SELECT public.diagnostico_rls() -> 'sem_politica';   -- tem de ser []
--
--  É idempotente: pode voltar a executar.
--  No fim o ficheiro cria também a função de diagnóstico (0045), que é só de
--  leitura e serve para a gestão confirmar, dentro da aplicação, que nenhuma
--  tabela ficou escondida.
--
--  Gerado por supabase/build-reparar-rls.mjs — não editar à mão.
--  Fonte: supabase/migrations/*.sql
-- =============================================================================

-- ===========================================================================
-- 0002_rls.sql  (264 instruções de visibilidade)
-- ===========================================================================

ALTER TABLE public.profiles             ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.user_roles           ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.seller_profiles      ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.categories           ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.products             ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.product_images       ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.inventory            ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.inventory_movements  ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.seller_products      ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.favorites            ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.carts                ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.cart_items           ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.orders               ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.order_items          ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.order_status_history ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.reservations         ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.reservation_items    ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.sales                ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.sale_items           ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.seller_customers     ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.discount_requests    ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.conversations        ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.conversation_members ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.messages             ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.message_attachments  ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.groups               ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.posts                ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.post_attachments     ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.post_reads           ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.post_comments        ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.notifications        ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.sync_operations      ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.audit_logs           ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.platform_settings    ENABLE ROW LEVEL SECURITY;
-- Remove as políticas que ESTE ficheiro cria, para permitir reexecução.
--
-- Não se apaga nada em bloco, de propósito: um ciclo que fizesse DROP a
-- todas as políticas do esquema `public` apagava também as das migrações
-- seguintes (0021, 0023, 0025, 0026, 0034…). Com RLS ligado e sem política
-- a tabela devolve zero linhas a toda a gente — parece perda de dados, mas
-- os dados continuam lá, só ficam escondidos. Foi exactamente o que
-- aconteceu aos pedidos de revendedor.
DROP POLICY IF EXISTS profiles_select ON public.profiles;
DROP POLICY IF EXISTS profiles_insert_self ON public.profiles;
DROP POLICY IF EXISTS profiles_update_self ON public.profiles;
DROP POLICY IF EXISTS profiles_delete_manager ON public.profiles;
DROP POLICY IF EXISTS user_roles_select ON public.user_roles;
DROP POLICY IF EXISTS user_roles_manager_write ON public.user_roles;
DROP POLICY IF EXISTS seller_profiles_select ON public.seller_profiles;
DROP POLICY IF EXISTS seller_profiles_manager_write ON public.seller_profiles;
DROP POLICY IF EXISTS categories_public_read ON public.categories;
DROP POLICY IF EXISTS categories_manager_write ON public.categories;
DROP POLICY IF EXISTS products_public_read ON public.products;
DROP POLICY IF EXISTS products_manager_write ON public.products;
DROP POLICY IF EXISTS product_images_public_read ON public.product_images;
DROP POLICY IF EXISTS product_images_manager_write ON public.product_images;
DROP POLICY IF EXISTS inventory_read ON public.inventory;
DROP POLICY IF EXISTS inventory_manager_write ON public.inventory;
DROP POLICY IF EXISTS inventory_movements_read ON public.inventory_movements;
DROP POLICY IF EXISTS inventory_movements_manager_write ON public.inventory_movements;
DROP POLICY IF EXISTS seller_products_select ON public.seller_products;
DROP POLICY IF EXISTS seller_products_manager_write ON public.seller_products;
DROP POLICY IF EXISTS favorites_owner ON public.favorites;
DROP POLICY IF EXISTS carts_owner ON public.carts;
DROP POLICY IF EXISTS cart_items_owner ON public.cart_items;
DROP POLICY IF EXISTS orders_select ON public.orders;
DROP POLICY IF EXISTS orders_insert_customer ON public.orders;
DROP POLICY IF EXISTS orders_update_manager_seller ON public.orders;
DROP POLICY IF EXISTS order_items_select ON public.order_items;
DROP POLICY IF EXISTS order_items_insert_owner ON public.order_items;
DROP POLICY IF EXISTS order_status_history_select ON public.order_status_history;
DROP POLICY IF EXISTS order_status_history_insert ON public.order_status_history;
DROP POLICY IF EXISTS reservations_select ON public.reservations;
DROP POLICY IF EXISTS reservations_insert_customer ON public.reservations;
DROP POLICY IF EXISTS reservations_update ON public.reservations;
DROP POLICY IF EXISTS reservation_items_select ON public.reservation_items;
DROP POLICY IF EXISTS reservation_items_insert ON public.reservation_items;
DROP POLICY IF EXISTS sales_select ON public.sales;
DROP POLICY IF EXISTS sales_insert_seller ON public.sales;
DROP POLICY IF EXISTS sales_update_manager ON public.sales;
DROP POLICY IF EXISTS sale_items_select ON public.sale_items;
DROP POLICY IF EXISTS sale_items_insert ON public.sale_items;
DROP POLICY IF EXISTS seller_customers_select ON public.seller_customers;
DROP POLICY IF EXISTS seller_customers_insert_seller ON public.seller_customers;
DROP POLICY IF EXISTS seller_customers_manager_write ON public.seller_customers;
DROP POLICY IF EXISTS discount_requests_select ON public.discount_requests;
DROP POLICY IF EXISTS discount_requests_insert_customer ON public.discount_requests;
DROP POLICY IF EXISTS discount_requests_update_manager ON public.discount_requests;
DROP POLICY IF EXISTS conversations_select ON public.conversations;
DROP POLICY IF EXISTS conversations_insert ON public.conversations;
DROP POLICY IF EXISTS conversations_update ON public.conversations;
DROP POLICY IF EXISTS conversation_members_select ON public.conversation_members;
DROP POLICY IF EXISTS conversation_members_insert ON public.conversation_members;
DROP POLICY IF EXISTS conversation_members_update_self ON public.conversation_members;
DROP POLICY IF EXISTS conversation_members_manager_write ON public.conversation_members;
DROP POLICY IF EXISTS messages_select ON public.messages;
DROP POLICY IF EXISTS messages_insert ON public.messages;
DROP POLICY IF EXISTS messages_update_sender ON public.messages;
DROP POLICY IF EXISTS messages_delete_sender ON public.messages;
DROP POLICY IF EXISTS message_attachments_select ON public.message_attachments;
DROP POLICY IF EXISTS message_attachments_insert ON public.message_attachments;
DROP POLICY IF EXISTS groups_select ON public.groups;
DROP POLICY IF EXISTS groups_manager_write ON public.groups;
DROP POLICY IF EXISTS posts_select ON public.posts;
DROP POLICY IF EXISTS posts_manager_write ON public.posts;
DROP POLICY IF EXISTS post_attachments_select ON public.post_attachments;
DROP POLICY IF EXISTS post_attachments_manager_write ON public.post_attachments;
DROP POLICY IF EXISTS post_reads_owner ON public.post_reads;
DROP POLICY IF EXISTS post_comments_select ON public.post_comments;
DROP POLICY IF EXISTS post_comments_insert ON public.post_comments;
DROP POLICY IF EXISTS post_comments_delete ON public.post_comments;
DROP POLICY IF EXISTS notifications_owner ON public.notifications;
DROP POLICY IF EXISTS sync_operations_owner ON public.sync_operations;
DROP POLICY IF EXISTS audit_logs_manager_read ON public.audit_logs;
DROP POLICY IF EXISTS platform_settings_read ON public.platform_settings;
DROP POLICY IF EXISTS platform_settings_manager_write ON public.platform_settings;
DROP POLICY IF EXISTS "inuka_product_images_read" ON storage.objects;
DROP POLICY IF EXISTS "inuka_product_images_write" ON storage.objects;
DROP POLICY IF EXISTS "inuka_avatars_read" ON storage.objects;
DROP POLICY IF EXISTS "inuka_avatars_write" ON storage.objects;
DROP POLICY IF EXISTS "inuka_post_attachments_read" ON storage.objects;
DROP POLICY IF EXISTS "inuka_post_attachments_write" ON storage.objects;
DROP POLICY IF EXISTS "inuka_msg_attachments_read" ON storage.objects;
DROP POLICY IF EXISTS "inuka_msg_attachments_write" ON storage.objects;
DROP POLICY IF EXISTS profiles_select ON public.profiles;
-- -----------------------------------------------------------------------------
-- PERFIS
-- -----------------------------------------------------------------------------
CREATE POLICY profiles_select ON public.profiles
  FOR SELECT TO authenticated
  USING (
    profiles.id = auth.uid()
    OR public.is_manager()
    OR (public.is_seller() AND public.is_my_customer(profiles.id))
    -- Quem partilha uma conversa vê o nome do interlocutor. Sem isto, o chat
    -- mostrava conversas sem nome: o RLS escondia o perfil de quem estava
    -- do outro lado, mesmo sendo o destinatário das mensagens.
    OR EXISTS (
      SELECT 1
      FROM public.conversation_members me
      JOIN public.conversation_members outro
        ON outro.conversation_id = me.conversation_id
      WHERE me.user_id = auth.uid()
        AND outro.user_id = profiles.id
    )
  );
DROP POLICY IF EXISTS profiles_insert_self ON public.profiles;
CREATE POLICY profiles_insert_self ON public.profiles
  FOR INSERT TO authenticated
  WITH CHECK (profiles.id = auth.uid());
DROP POLICY IF EXISTS profiles_update_self ON public.profiles;
CREATE POLICY profiles_update_self ON public.profiles
  FOR UPDATE TO authenticated
  USING (profiles.id = auth.uid() OR public.is_manager())
  WITH CHECK (profiles.id = auth.uid() OR public.is_manager());
DROP POLICY IF EXISTS profiles_delete_manager ON public.profiles;
CREATE POLICY profiles_delete_manager ON public.profiles
  FOR DELETE TO authenticated
  USING (public.is_manager());
DROP POLICY IF EXISTS user_roles_select ON public.user_roles;
-- -----------------------------------------------------------------------------
-- PAPÉIS (apenas leitura própria; escrita só gestores)
-- -----------------------------------------------------------------------------
CREATE POLICY user_roles_select ON public.user_roles
  FOR SELECT TO authenticated
  USING (user_roles.user_id = auth.uid() OR public.is_manager());
DROP POLICY IF EXISTS user_roles_manager_write ON public.user_roles;
CREATE POLICY user_roles_manager_write ON public.user_roles
  FOR ALL TO authenticated
  USING (public.is_manager())
  WITH CHECK (public.is_manager());
DROP POLICY IF EXISTS seller_profiles_select ON public.seller_profiles;
-- -----------------------------------------------------------------------------
-- VENDEDORES
-- -----------------------------------------------------------------------------
CREATE POLICY seller_profiles_select ON public.seller_profiles
  FOR SELECT TO authenticated
  USING (seller_profiles.id = auth.uid() OR public.is_manager());
DROP POLICY IF EXISTS seller_profiles_manager_write ON public.seller_profiles;
CREATE POLICY seller_profiles_manager_write ON public.seller_profiles
  FOR ALL TO authenticated
  USING (public.is_manager())
  WITH CHECK (public.is_manager());
DROP POLICY IF EXISTS categories_public_read ON public.categories;
-- -----------------------------------------------------------------------------
-- CATÁLOGO — leitura pública (inclui visitantes anónimos)
-- -----------------------------------------------------------------------------
CREATE POLICY categories_public_read ON public.categories
  FOR SELECT TO anon, authenticated
  USING (true);
DROP POLICY IF EXISTS categories_manager_write ON public.categories;
CREATE POLICY categories_manager_write ON public.categories
  FOR ALL TO authenticated
  USING (public.is_manager())
  WITH CHECK (public.is_manager());
DROP POLICY IF EXISTS products_public_read ON public.products;
CREATE POLICY products_public_read ON public.products
  FOR SELECT TO anon, authenticated
  USING (products.is_active = true OR public.is_manager() OR public.is_seller());
DROP POLICY IF EXISTS products_manager_write ON public.products;
CREATE POLICY products_manager_write ON public.products
  FOR ALL TO authenticated
  USING (public.is_manager())
  WITH CHECK (public.is_manager());
DROP POLICY IF EXISTS product_images_public_read ON public.product_images;
CREATE POLICY product_images_public_read ON public.product_images
  FOR SELECT TO anon, authenticated
  USING (
    public.is_manager()
    OR public.is_seller()
    OR EXISTS (
      SELECT 1 FROM public.products p
      WHERE p.id = product_images.product_id AND p.is_active = true
    )
  );
DROP POLICY IF EXISTS product_images_manager_write ON public.product_images;
CREATE POLICY product_images_manager_write ON public.product_images
  FOR ALL TO authenticated
  USING (public.is_manager())
  WITH CHECK (public.is_manager());
DROP POLICY IF EXISTS inventory_read ON public.inventory;
-- Inventário: leitura autenticada, escrita apenas gestores
CREATE POLICY inventory_read ON public.inventory
  FOR SELECT TO authenticated
  USING (true);
DROP POLICY IF EXISTS inventory_manager_write ON public.inventory;
CREATE POLICY inventory_manager_write ON public.inventory
  FOR ALL TO authenticated
  USING (public.is_manager())
  WITH CHECK (public.is_manager());
DROP POLICY IF EXISTS inventory_movements_read ON public.inventory_movements;
CREATE POLICY inventory_movements_read ON public.inventory_movements
  FOR SELECT TO authenticated
  USING (public.is_manager() OR public.is_seller());
DROP POLICY IF EXISTS inventory_movements_manager_write ON public.inventory_movements;
CREATE POLICY inventory_movements_manager_write ON public.inventory_movements
  FOR ALL TO authenticated
  USING (public.is_manager())
  WITH CHECK (public.is_manager());
DROP POLICY IF EXISTS seller_products_select ON public.seller_products;
CREATE POLICY seller_products_select ON public.seller_products
  FOR SELECT TO authenticated
  USING (seller_products.seller_id = auth.uid() OR public.is_manager());
DROP POLICY IF EXISTS seller_products_manager_write ON public.seller_products;
CREATE POLICY seller_products_manager_write ON public.seller_products
  FOR ALL TO authenticated
  USING (public.is_manager())
  WITH CHECK (public.is_manager());
DROP POLICY IF EXISTS favorites_owner ON public.favorites;
-- -----------------------------------------------------------------------------
-- CLIENTE: favoritos, carrinho
-- -----------------------------------------------------------------------------
CREATE POLICY favorites_owner ON public.favorites
  FOR ALL TO authenticated
  USING (favorites.user_id = auth.uid())
  WITH CHECK (favorites.user_id = auth.uid());
DROP POLICY IF EXISTS carts_owner ON public.carts;
CREATE POLICY carts_owner ON public.carts
  FOR ALL TO authenticated
  USING (carts.user_id = auth.uid())
  WITH CHECK (carts.user_id = auth.uid());
DROP POLICY IF EXISTS cart_items_owner ON public.cart_items;
CREATE POLICY cart_items_owner ON public.cart_items
  FOR ALL TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.carts c
      WHERE c.id = cart_items.cart_id AND c.user_id = auth.uid()
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.carts c
      WHERE c.id = cart_items.cart_id AND c.user_id = auth.uid()
    )
  );
DROP POLICY IF EXISTS orders_select ON public.orders;
-- -----------------------------------------------------------------------------
-- ENCOMENDAS
-- Cliente vê as suas; vendedor vê as dos seus clientes; gestor vê todas.
-- -----------------------------------------------------------------------------
CREATE POLICY orders_select ON public.orders
  FOR SELECT TO authenticated
  USING (
    orders.customer_id = auth.uid()
    OR orders.seller_id = auth.uid()
    OR public.is_manager()
    OR (public.is_seller() AND public.is_my_customer(orders.customer_id))
  );
DROP POLICY IF EXISTS orders_insert_customer ON public.orders;
CREATE POLICY orders_insert_customer ON public.orders
  FOR INSERT TO authenticated
  WITH CHECK (
    orders.customer_id = auth.uid()
    AND public.is_customer()
  );
DROP POLICY IF EXISTS orders_update_manager_seller ON public.orders;
CREATE POLICY orders_update_manager_seller ON public.orders
  FOR UPDATE TO authenticated
  USING (
    public.is_manager()
    OR orders.seller_id = auth.uid()
    OR (orders.customer_id = auth.uid() AND orders.status = 'pending')
  )
  WITH CHECK (
    public.is_manager()
    OR orders.seller_id = auth.uid()
    OR orders.customer_id = auth.uid()
  );
DROP POLICY IF EXISTS order_items_select ON public.order_items;
CREATE POLICY order_items_select ON public.order_items
  FOR SELECT TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.orders o
      WHERE o.id = order_items.order_id
        AND (
          o.customer_id = auth.uid()
          OR o.seller_id = auth.uid()
          OR public.is_manager()
          OR (public.is_seller() AND public.is_my_customer(o.customer_id))
        )
    )
  );
DROP POLICY IF EXISTS order_items_insert_owner ON public.order_items;
CREATE POLICY order_items_insert_owner ON public.order_items
  FOR INSERT TO authenticated
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.orders o
      WHERE o.id = order_items.order_id AND o.customer_id = auth.uid()
    )
  );
DROP POLICY IF EXISTS order_status_history_select ON public.order_status_history;
CREATE POLICY order_status_history_select ON public.order_status_history
  FOR SELECT TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.orders o
      WHERE o.id = order_status_history.order_id
        AND (
          o.customer_id = auth.uid()
          OR o.seller_id = auth.uid()
          OR public.is_manager()
        )
    )
  );
DROP POLICY IF EXISTS order_status_history_insert ON public.order_status_history;
CREATE POLICY order_status_history_insert ON public.order_status_history
  FOR INSERT TO authenticated
  WITH CHECK (public.is_manager() OR public.is_seller());
DROP POLICY IF EXISTS reservations_select ON public.reservations;
-- -----------------------------------------------------------------------------
-- RESERVAS
-- -----------------------------------------------------------------------------
CREATE POLICY reservations_select ON public.reservations
  FOR SELECT TO authenticated
  USING (
    reservations.customer_id = auth.uid()
    OR reservations.seller_id = auth.uid()
    OR public.is_manager()
    OR (public.is_seller() AND public.is_my_customer(reservations.customer_id))
  );
DROP POLICY IF EXISTS reservations_insert_customer ON public.reservations;
CREATE POLICY reservations_insert_customer ON public.reservations
  FOR INSERT TO authenticated
  WITH CHECK (reservations.customer_id = auth.uid() AND public.is_customer());
DROP POLICY IF EXISTS reservations_update ON public.reservations;
CREATE POLICY reservations_update ON public.reservations
  FOR UPDATE TO authenticated
  USING (
    public.is_manager()
    OR reservations.seller_id = auth.uid()
    OR (reservations.customer_id = auth.uid() AND reservations.status = 'active')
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
        )
    )
  );
DROP POLICY IF EXISTS reservation_items_insert ON public.reservation_items;
CREATE POLICY reservation_items_insert ON public.reservation_items
  FOR INSERT TO authenticated
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.reservations r
      WHERE r.id = reservation_items.reservation_id AND r.customer_id = auth.uid()
    )
  );
DROP POLICY IF EXISTS sales_select ON public.sales;
-- -----------------------------------------------------------------------------
-- VENDAS — vendedor só vê e cria as suas
-- -----------------------------------------------------------------------------
CREATE POLICY sales_select ON public.sales
  FOR SELECT TO authenticated
  USING (sales.seller_id = auth.uid() OR public.is_manager());
DROP POLICY IF EXISTS sales_insert_seller ON public.sales;
CREATE POLICY sales_insert_seller ON public.sales
  FOR INSERT TO authenticated
  WITH CHECK (sales.seller_id = auth.uid() AND public.is_seller());
DROP POLICY IF EXISTS sales_update_manager ON public.sales;
CREATE POLICY sales_update_manager ON public.sales
  FOR UPDATE TO authenticated
  USING (public.is_manager())
  WITH CHECK (public.is_manager());
DROP POLICY IF EXISTS sale_items_select ON public.sale_items;
CREATE POLICY sale_items_select ON public.sale_items
  FOR SELECT TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.sales s
      WHERE s.id = sale_items.sale_id
        AND (s.seller_id = auth.uid() OR public.is_manager())
    )
  );
DROP POLICY IF EXISTS sale_items_insert ON public.sale_items;
CREATE POLICY sale_items_insert ON public.sale_items
  FOR INSERT TO authenticated
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.sales s
      WHERE s.id = sale_items.sale_id AND s.seller_id = auth.uid()
    )
  );
DROP POLICY IF EXISTS seller_customers_select ON public.seller_customers;
-- -----------------------------------------------------------------------------
-- CLIENTES ASSOCIADOS
-- -----------------------------------------------------------------------------
CREATE POLICY seller_customers_select ON public.seller_customers
  FOR SELECT TO authenticated
  USING (
    seller_customers.seller_id = auth.uid()
    OR seller_customers.customer_id = auth.uid()
    OR public.is_manager()
  );
DROP POLICY IF EXISTS seller_customers_insert_seller ON public.seller_customers;
CREATE POLICY seller_customers_insert_seller ON public.seller_customers
  FOR INSERT TO authenticated
  WITH CHECK (seller_customers.seller_id = auth.uid() AND public.is_seller());
DROP POLICY IF EXISTS seller_customers_manager_write ON public.seller_customers;
CREATE POLICY seller_customers_manager_write ON public.seller_customers
  FOR ALL TO authenticated
  USING (public.is_manager())
  WITH CHECK (public.is_manager());
DROP POLICY IF EXISTS discount_requests_select ON public.discount_requests;
-- -----------------------------------------------------------------------------
-- PEDIDOS DE DESCONTO
-- -----------------------------------------------------------------------------
CREATE POLICY discount_requests_select ON public.discount_requests
  FOR SELECT TO authenticated
  USING (
    discount_requests.customer_id = auth.uid()
    OR discount_requests.seller_id = auth.uid()
    OR public.is_manager()
  );
DROP POLICY IF EXISTS discount_requests_insert_customer ON public.discount_requests;
CREATE POLICY discount_requests_insert_customer ON public.discount_requests
  FOR INSERT TO authenticated
  WITH CHECK (
    discount_requests.customer_id = auth.uid() AND public.is_customer()
  );
DROP POLICY IF EXISTS discount_requests_update_manager ON public.discount_requests;
CREATE POLICY discount_requests_update_manager ON public.discount_requests
  FOR UPDATE TO authenticated
  USING (public.is_manager())
  WITH CHECK (public.is_manager());
DROP POLICY IF EXISTS conversations_select ON public.conversations;
-- -----------------------------------------------------------------------------
-- CHAT
-- -----------------------------------------------------------------------------
CREATE POLICY conversations_select ON public.conversations
  FOR SELECT TO authenticated
  USING (public.is_conversation_member(conversations.id) OR public.is_manager());
DROP POLICY IF EXISTS conversations_insert ON public.conversations;
CREATE POLICY conversations_insert ON public.conversations
  FOR INSERT TO authenticated
  WITH CHECK (conversations.created_by = auth.uid() OR public.is_manager());
DROP POLICY IF EXISTS conversations_update ON public.conversations;
CREATE POLICY conversations_update ON public.conversations
  FOR UPDATE TO authenticated
  USING (public.is_manager());
DROP POLICY IF EXISTS conversation_members_select ON public.conversation_members;
CREATE POLICY conversation_members_select ON public.conversation_members
  FOR SELECT TO authenticated
  USING (
    conversation_members.user_id = auth.uid()
    OR public.is_manager()
    OR public.is_conversation_member(conversation_members.conversation_id)
  );
DROP POLICY IF EXISTS conversation_members_insert ON public.conversation_members;
CREATE POLICY conversation_members_insert ON public.conversation_members
  FOR INSERT TO authenticated
  WITH CHECK (
    public.is_manager()
    OR conversation_members.user_id = auth.uid()
    OR public.is_conversation_member(conversation_members.conversation_id)
  );
DROP POLICY IF EXISTS conversation_members_update_self ON public.conversation_members;
CREATE POLICY conversation_members_update_self ON public.conversation_members
  FOR UPDATE TO authenticated
  USING (conversation_members.user_id = auth.uid())
  WITH CHECK (conversation_members.user_id = auth.uid());
DROP POLICY IF EXISTS conversation_members_manager_write ON public.conversation_members;
CREATE POLICY conversation_members_manager_write ON public.conversation_members
  FOR ALL TO authenticated
  USING (public.is_manager())
  WITH CHECK (public.is_manager());
DROP POLICY IF EXISTS messages_select ON public.messages;
CREATE POLICY messages_select ON public.messages
  FOR SELECT TO authenticated
  USING (public.is_conversation_member(messages.conversation_id) OR public.is_manager());
DROP POLICY IF EXISTS messages_insert ON public.messages;
CREATE POLICY messages_insert ON public.messages
  FOR INSERT TO authenticated
  WITH CHECK (
    messages.sender_id = auth.uid()
    AND public.is_conversation_member(messages.conversation_id)
  );
DROP POLICY IF EXISTS messages_update_sender ON public.messages;
CREATE POLICY messages_update_sender ON public.messages
  FOR UPDATE TO authenticated
  USING (messages.sender_id = auth.uid())
  WITH CHECK (messages.sender_id = auth.uid());
DROP POLICY IF EXISTS messages_delete_sender ON public.messages;
CREATE POLICY messages_delete_sender ON public.messages
  FOR DELETE TO authenticated
  USING (messages.sender_id = auth.uid() OR public.is_manager());
DROP POLICY IF EXISTS message_attachments_select ON public.message_attachments;
CREATE POLICY message_attachments_select ON public.message_attachments
  FOR SELECT TO authenticated
  USING (
    public.is_manager()
    OR EXISTS (
      SELECT 1 FROM public.messages m
      WHERE m.id = message_attachments.message_id
        AND public.is_conversation_member(m.conversation_id)
    )
  );
DROP POLICY IF EXISTS message_attachments_insert ON public.message_attachments;
CREATE POLICY message_attachments_insert ON public.message_attachments
  FOR INSERT TO authenticated
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.messages m
      WHERE m.id = message_attachments.message_id
        AND m.sender_id = auth.uid()
        AND public.is_conversation_member(m.conversation_id)
    )
  );
DROP POLICY IF EXISTS groups_select ON public.groups;
CREATE POLICY groups_select ON public.groups
  FOR SELECT TO authenticated
  USING (public.is_conversation_member(groups.conversation_id) OR public.is_manager());
DROP POLICY IF EXISTS groups_manager_write ON public.groups;
CREATE POLICY groups_manager_write ON public.groups
  FOR ALL TO authenticated
  USING (public.is_manager())
  WITH CHECK (public.is_manager());
DROP POLICY IF EXISTS posts_select ON public.posts;
-- -----------------------------------------------------------------------------
-- INUKA CONNECT
-- -----------------------------------------------------------------------------
CREATE POLICY posts_select ON public.posts
  FOR SELECT TO anon, authenticated
  USING (
    public.is_manager()
    OR posts.audience = 'all'
    OR (posts.audience = 'sellers' AND public.is_seller())
    OR (posts.audience = 'customers' AND public.is_customer())
    OR (posts.audience = 'managers' AND public.is_manager())
    OR (
      posts.audience = 'group'
      AND posts.group_id IS NOT NULL
      AND EXISTS (
        SELECT 1 FROM public.groups g
        WHERE g.id = posts.group_id
          AND public.is_conversation_member(g.conversation_id)
      )
    )
  );
DROP POLICY IF EXISTS posts_manager_write ON public.posts;
CREATE POLICY posts_manager_write ON public.posts
  FOR ALL TO authenticated
  USING (public.is_manager())
  WITH CHECK (public.is_manager());
DROP POLICY IF EXISTS post_attachments_select ON public.post_attachments;
CREATE POLICY post_attachments_select ON public.post_attachments
  FOR SELECT TO anon, authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.posts p
      WHERE p.id = post_attachments.post_id
    )
  );
DROP POLICY IF EXISTS post_attachments_manager_write ON public.post_attachments;
CREATE POLICY post_attachments_manager_write ON public.post_attachments
  FOR ALL TO authenticated
  USING (public.is_manager())
  WITH CHECK (public.is_manager());
DROP POLICY IF EXISTS post_reads_owner ON public.post_reads;
CREATE POLICY post_reads_owner ON public.post_reads
  FOR ALL TO authenticated
  USING (post_reads.user_id = auth.uid())
  WITH CHECK (post_reads.user_id = auth.uid());
DROP POLICY IF EXISTS post_comments_select ON public.post_comments;
CREATE POLICY post_comments_select ON public.post_comments
  FOR SELECT TO anon, authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.posts p
      WHERE p.id = post_comments.post_id AND p.allow_comments = true
    )
    OR public.is_manager()
  );
DROP POLICY IF EXISTS post_comments_insert ON public.post_comments;
CREATE POLICY post_comments_insert ON public.post_comments
  FOR INSERT TO authenticated
  WITH CHECK (
    post_comments.author_id = auth.uid()
    AND EXISTS (
      SELECT 1 FROM public.posts p
      WHERE p.id = post_comments.post_id AND p.allow_comments = true
    )
  );
DROP POLICY IF EXISTS post_comments_delete ON public.post_comments;
CREATE POLICY post_comments_delete ON public.post_comments
  FOR DELETE TO authenticated
  USING (post_comments.author_id = auth.uid() OR public.is_manager());
DROP POLICY IF EXISTS notifications_owner ON public.notifications;
-- -----------------------------------------------------------------------------
-- SISTEMA
-- -----------------------------------------------------------------------------
CREATE POLICY notifications_owner ON public.notifications
  FOR ALL TO authenticated
  USING (notifications.user_id = auth.uid())
  WITH CHECK (notifications.user_id = auth.uid());
DROP POLICY IF EXISTS sync_operations_owner ON public.sync_operations;
CREATE POLICY sync_operations_owner ON public.sync_operations
  FOR ALL TO authenticated
  USING (sync_operations.user_id = auth.uid())
  WITH CHECK (sync_operations.user_id = auth.uid());
DROP POLICY IF EXISTS audit_logs_manager_read ON public.audit_logs;
-- Auditoria: apenas leitura por gestores. Sem INSERT/UPDATE/DELETE direto
-- (escrita apenas via trigger SECURITY DEFINER).
CREATE POLICY audit_logs_manager_read ON public.audit_logs
  FOR SELECT TO authenticated
  USING (public.is_manager());
DROP POLICY IF EXISTS platform_settings_read ON public.platform_settings;
CREATE POLICY platform_settings_read ON public.platform_settings
  FOR SELECT TO authenticated
  USING (true);
DROP POLICY IF EXISTS platform_settings_manager_write ON public.platform_settings;
CREATE POLICY platform_settings_manager_write ON public.platform_settings
  FOR ALL TO authenticated
  USING (public.is_manager())
  WITH CHECK (public.is_manager());

-- ===========================================================================
-- 0004_designer.sql  (41 instruções de visibilidade)
-- ===========================================================================

-- -----------------------------------------------------------------------------
-- 4. ROW LEVEL SECURITY
-- -----------------------------------------------------------------------------
ALTER TABLE public.design_projects  ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.design_templates ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.design_assets    ENABLE ROW LEVEL SECURITY;
-- 4.1 Projetos: dono único. Sem INSERT/UPDATE — escreve-se só por RPC.
DROP POLICY IF EXISTS design_projects_select ON public.design_projects;
DROP POLICY IF EXISTS design_projects_select ON public.design_projects;
CREATE POLICY design_projects_select ON public.design_projects
  FOR SELECT TO authenticated
  USING (owner_id = auth.uid());
DROP POLICY IF EXISTS design_projects_delete ON public.design_projects;
DROP POLICY IF EXISTS design_projects_delete ON public.design_projects;
CREATE POLICY design_projects_delete ON public.design_projects
  FOR DELETE TO authenticated
  USING (owner_id = auth.uid());
-- 4.2 Modelos: leitura para todos os autenticados, gestão só para o gestor.
DROP POLICY IF EXISTS design_templates_select ON public.design_templates;
DROP POLICY IF EXISTS design_templates_select ON public.design_templates;
CREATE POLICY design_templates_select ON public.design_templates
  FOR SELECT TO authenticated
  USING (is_active = true OR public.is_manager());
DROP POLICY IF EXISTS design_templates_write ON public.design_templates;
DROP POLICY IF EXISTS design_templates_write ON public.design_templates;
CREATE POLICY design_templates_write ON public.design_templates
  FOR ALL TO authenticated
  USING (public.is_manager())
  WITH CHECK (public.is_manager());
-- 4.3 Uploads: o cliente gere os seus; o gestor pode ler (suporte).
DROP POLICY IF EXISTS design_assets_select ON public.design_assets;
DROP POLICY IF EXISTS design_assets_select ON public.design_assets;
CREATE POLICY design_assets_select ON public.design_assets
  FOR SELECT TO authenticated
  USING (owner_id = auth.uid());
DROP POLICY IF EXISTS design_assets_insert ON public.design_assets;
DROP POLICY IF EXISTS design_assets_insert ON public.design_assets;
CREATE POLICY design_assets_insert ON public.design_assets
  FOR INSERT TO authenticated
  WITH CHECK (owner_id = auth.uid());
DROP POLICY IF EXISTS design_assets_update ON public.design_assets;
DROP POLICY IF EXISTS design_assets_update ON public.design_assets;
CREATE POLICY design_assets_update ON public.design_assets
  FOR UPDATE TO authenticated
  USING (owner_id = auth.uid())
  WITH CHECK (owner_id = auth.uid());
DROP POLICY IF EXISTS design_assets_delete ON public.design_assets;
DROP POLICY IF EXISTS design_assets_delete ON public.design_assets;
CREATE POLICY design_assets_delete ON public.design_assets
  FOR DELETE TO authenticated
  USING (owner_id = auth.uid());
-- 4.4 Histórico: leitura só do dono. Sem INSERT/UPDATE/DELETE — escreve-se
--     apenas dentro das funções SECURITY DEFINER (design_save, snapshot,
--     restore), para o cliente não forjar instantâneos nem apagar o rasto.
ALTER TABLE public.design_versions ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS design_versions_select ON public.design_versions;
DROP POLICY IF EXISTS design_versions_select ON public.design_versions;
CREATE POLICY design_versions_select ON public.design_versions
  FOR SELECT TO authenticated
  USING (owner_id = auth.uid());
-- 4.5 Preferências: cada utilizador tem exatamente a sua linha.
ALTER TABLE public.designer_preferences ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS designer_preferences_select ON public.designer_preferences;
DROP POLICY IF EXISTS designer_preferences_select ON public.designer_preferences;
CREATE POLICY designer_preferences_select ON public.designer_preferences
  FOR SELECT TO authenticated
  USING (user_id = auth.uid());
DROP POLICY IF EXISTS designer_preferences_insert ON public.designer_preferences;
DROP POLICY IF EXISTS designer_preferences_insert ON public.designer_preferences;
CREATE POLICY designer_preferences_insert ON public.designer_preferences
  FOR INSERT TO authenticated
  WITH CHECK (user_id = auth.uid());
DROP POLICY IF EXISTS designer_preferences_update ON public.designer_preferences;
DROP POLICY IF EXISTS designer_preferences_update ON public.designer_preferences;
CREATE POLICY designer_preferences_update ON public.designer_preferences
  FOR UPDATE TO authenticated
  USING (user_id = auth.uid())
  WITH CHECK (user_id = auth.uid());

-- ===========================================================================
-- 0005_provincias.sql  (56 instruções de visibilidade)
-- ===========================================================================

ALTER TABLE public.stock_transfers ENABLE ROW LEVEL SECURITY;
-- -----------------------------------------------------------------------------
-- 19. RLS PROVINCIAL
-- -----------------------------------------------------------------------------
ALTER TABLE public.provincias ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS provincias_read ON public.provincias;
DROP POLICY IF EXISTS provincias_read ON public.provincias;
CREATE POLICY provincias_read ON public.provincias
  FOR SELECT TO anon, authenticated
  USING (provincias.is_active = true OR public.is_manager());
DROP POLICY IF EXISTS provincias_manager_write ON public.provincias;
DROP POLICY IF EXISTS provincias_manager_write ON public.provincias;
CREATE POLICY provincias_manager_write ON public.provincias
  FOR ALL TO authenticated
  USING (public.is_manager() AND public.is_national())
  WITH CHECK (public.is_manager() AND public.is_national());
-- PERFIS ---------------------------------------------------------------
DROP POLICY IF EXISTS profiles_select ON public.profiles;
DROP POLICY IF EXISTS profiles_select ON public.profiles;
CREATE POLICY profiles_select ON public.profiles
  FOR SELECT TO authenticated
  USING (
    profiles.id = auth.uid()
    OR (public.is_manager() AND public.can_see_province(profiles.provincia_id)
        AND (public.is_national() OR profiles.provincia_id = public.my_province()))
    OR (public.is_seller() AND public.is_my_customer(profiles.id))
    -- O cliente vê o colaborador que lhe está atribuído (aba de referência).
    OR EXISTS (
      SELECT 1 FROM public.seller_customers sc
      WHERE sc.customer_id = auth.uid()
        AND sc.seller_id = profiles.id
        AND sc.is_active = true
    )
    OR EXISTS (
      SELECT 1
      FROM public.conversation_members me
      JOIN public.conversation_members outro
        ON outro.conversation_id = me.conversation_id
      WHERE me.user_id = auth.uid()
        AND outro.user_id = profiles.id
    )
  );
-- CATÁLOGO -------------------------------------------------------------
DROP POLICY IF EXISTS products_public_read ON public.products;
DROP POLICY IF EXISTS products_public_read ON public.products;
CREATE POLICY products_public_read ON public.products
  FOR SELECT TO anon, authenticated
  USING (
    -- A administração nacional vê tudo, incluindo inactivos.
    public.is_national()
    OR (
      (products.is_active = true OR public.is_manager() OR public.is_seller())
      AND (
        auth.uid() IS NULL                      -- visitante: montra pública
        OR products.provincia_id IS NULL        -- produto nacional
        OR products.provincia_id = public.my_province()
      )
    )
  );
DROP POLICY IF EXISTS products_manager_write ON public.products;
DROP POLICY IF EXISTS products_manager_write ON public.products;
CREATE POLICY products_manager_write ON public.products
  FOR ALL TO authenticated
  USING (public.is_manager() AND public.can_manage_province(products.provincia_id))
  WITH CHECK (public.is_manager() AND public.can_manage_province(products.provincia_id));
DROP POLICY IF EXISTS inventory_read ON public.inventory;
DROP POLICY IF EXISTS inventory_read ON public.inventory;
CREATE POLICY inventory_read ON public.inventory
  FOR SELECT TO authenticated
  USING (public.can_see_province(inventory.provincia_id));
DROP POLICY IF EXISTS inventory_manager_write ON public.inventory;
DROP POLICY IF EXISTS inventory_manager_write ON public.inventory;
CREATE POLICY inventory_manager_write ON public.inventory
  FOR ALL TO authenticated
  USING (public.is_manager() AND public.can_manage_province(inventory.provincia_id))
  WITH CHECK (public.is_manager() AND public.can_manage_province(inventory.provincia_id));
DROP POLICY IF EXISTS inventory_movements_read ON public.inventory_movements;
DROP POLICY IF EXISTS inventory_movements_read ON public.inventory_movements;
CREATE POLICY inventory_movements_read ON public.inventory_movements
  FOR SELECT TO authenticated
  USING (
    (public.is_manager() OR public.is_seller())
    AND public.can_see_province(inventory_movements.provincia_id)
  );
DROP POLICY IF EXISTS inventory_movements_manager_write ON public.inventory_movements;
DROP POLICY IF EXISTS inventory_movements_manager_write ON public.inventory_movements;
CREATE POLICY inventory_movements_manager_write ON public.inventory_movements
  FOR ALL TO authenticated
  USING (public.is_manager() AND public.can_manage_province(inventory_movements.provincia_id))
  WITH CHECK (public.is_manager() AND public.can_manage_province(inventory_movements.provincia_id));
DROP POLICY IF EXISTS seller_profiles_select ON public.seller_profiles;
DROP POLICY IF EXISTS seller_profiles_select ON public.seller_profiles;
CREATE POLICY seller_profiles_select ON public.seller_profiles
  FOR SELECT TO authenticated
  USING (
    seller_profiles.id = auth.uid()
    OR (public.is_manager() AND public.can_see_province(seller_profiles.provincia_id))
  );
DROP POLICY IF EXISTS seller_profiles_manager_write ON public.seller_profiles;
DROP POLICY IF EXISTS seller_profiles_manager_write ON public.seller_profiles;
CREATE POLICY seller_profiles_manager_write ON public.seller_profiles
  FOR ALL TO authenticated
  USING (public.is_manager() AND public.can_manage_province(seller_profiles.provincia_id))
  WITH CHECK (public.is_manager() AND public.can_manage_province(seller_profiles.provincia_id));
-- ENCOMENDAS / VENDAS --------------------------------------------------
DROP POLICY IF EXISTS orders_select ON public.orders;
DROP POLICY IF EXISTS orders_select ON public.orders;
CREATE POLICY orders_select ON public.orders
  FOR SELECT TO authenticated
  USING (
    (
      orders.customer_id = auth.uid()
      OR orders.seller_id = auth.uid()
      OR public.is_manager()
      OR (public.is_seller() AND public.is_my_customer(orders.customer_id))
    )
    AND public.can_see_province(orders.provincia_id)
  );
DROP POLICY IF EXISTS orders_update_manager_seller ON public.orders;
DROP POLICY IF EXISTS orders_update_manager_seller ON public.orders;
CREATE POLICY orders_update_manager_seller ON public.orders
  FOR UPDATE TO authenticated
  USING (
    (
      public.is_manager()
      OR orders.seller_id = auth.uid()
      OR (orders.customer_id = auth.uid() AND orders.status = 'pending')
    )
    AND public.can_see_province(orders.provincia_id)
  )
  WITH CHECK (
    (
      public.is_manager()
      OR orders.seller_id = auth.uid()
      OR orders.customer_id = auth.uid()
    )
    AND public.can_see_province(orders.provincia_id)
  );
DROP POLICY IF EXISTS sales_select ON public.sales;
DROP POLICY IF EXISTS sales_select ON public.sales;
CREATE POLICY sales_select ON public.sales
  FOR SELECT TO authenticated
  USING (
    (sales.seller_id = auth.uid() OR public.is_manager())
    AND public.can_see_province(sales.provincia_id)
  );
DROP POLICY IF EXISTS sales_update_manager ON public.sales;
DROP POLICY IF EXISTS sales_update_manager ON public.sales;
CREATE POLICY sales_update_manager ON public.sales
  FOR UPDATE TO authenticated
  USING (public.is_manager() AND public.can_manage_province(sales.provincia_id))
  WITH CHECK (public.is_manager() AND public.can_manage_province(sales.provincia_id));
DROP POLICY IF EXISTS reservations_select ON public.reservations;
DROP POLICY IF EXISTS reservations_select ON public.reservations;
CREATE POLICY reservations_select ON public.reservations
  FOR SELECT TO authenticated
  USING (
    (
      reservations.customer_id = auth.uid()
      OR reservations.seller_id = auth.uid()
      OR public.is_manager()
      OR (public.is_seller() AND public.is_my_customer(reservations.customer_id))
    )
    AND public.can_see_province(reservations.provincia_id)
  );
-- TRANSFERÊNCIAS -------------------------------------------------------
DROP POLICY IF EXISTS stock_transfers_select ON public.stock_transfers;
DROP POLICY IF EXISTS stock_transfers_select ON public.stock_transfers;
CREATE POLICY stock_transfers_select ON public.stock_transfers
  FOR SELECT TO authenticated
  USING (
    public.is_manager()
    AND (
      public.is_national()
      OR stock_transfers.from_provincia_id = public.my_province()
      OR stock_transfers.to_provincia_id = public.my_province()
    )
  );
DROP POLICY IF EXISTS stock_transfers_insert ON public.stock_transfers;
DROP POLICY IF EXISTS stock_transfers_insert ON public.stock_transfers;
CREATE POLICY stock_transfers_insert ON public.stock_transfers
  FOR INSERT TO authenticated
  WITH CHECK (public.is_manager());

-- ===========================================================================
-- 0006_colaboradores.sql  (22 instruções de visibilidade)
-- ===========================================================================

-- Sem políticas: ninguém escreve aqui pelo cliente. Só a função abaixo, que é
-- SECURITY DEFINER, toca nesta tabela.
ALTER TABLE public.referencia_contadores ENABLE ROW LEVEL SECURITY;
-- -----------------------------------------------------------------------------
-- 9. RLS
-- -----------------------------------------------------------------------------
ALTER TABLE public.sale_commissions   ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.commission_payouts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.sales_goals        ENABLE ROW LEVEL SECURITY;
-- Comissões: o colaborador vê as suas; o gestor vê as da província que gere.
DROP POLICY IF EXISTS sale_commissions_select ON public.sale_commissions;
DROP POLICY IF EXISTS sale_commissions_select ON public.sale_commissions;
CREATE POLICY sale_commissions_select ON public.sale_commissions
  FOR SELECT TO authenticated
  USING (
    seller_id = auth.uid()
    OR (public.is_manager() AND public.can_see_province(provincia_id))
  );
-- Escrita só pelas funções SECURITY DEFINER (o trigger e `pagar_comissoes`).
DROP POLICY IF EXISTS sale_commissions_manager_write ON public.sale_commissions;
DROP POLICY IF EXISTS sale_commissions_manager_write ON public.sale_commissions;
CREATE POLICY sale_commissions_manager_write ON public.sale_commissions
  FOR ALL TO authenticated
  USING (public.is_manager() AND public.can_manage_province(provincia_id))
  WITH CHECK (public.is_manager() AND public.can_manage_province(provincia_id));
DROP POLICY IF EXISTS commission_payouts_select ON public.commission_payouts;
DROP POLICY IF EXISTS commission_payouts_select ON public.commission_payouts;
CREATE POLICY commission_payouts_select ON public.commission_payouts
  FOR SELECT TO authenticated
  USING (
    seller_id = auth.uid()
    OR (public.is_manager() AND public.can_see_province(provincia_id))
  );
DROP POLICY IF EXISTS commission_payouts_manager_write ON public.commission_payouts;
DROP POLICY IF EXISTS commission_payouts_manager_write ON public.commission_payouts;
CREATE POLICY commission_payouts_manager_write ON public.commission_payouts
  FOR ALL TO authenticated
  USING (public.is_manager() AND public.can_manage_province(provincia_id))
  WITH CHECK (public.is_manager() AND public.can_manage_province(provincia_id));
-- Metas: a própria, a da província onde está, e o gestor vê as que gere.
DROP POLICY IF EXISTS sales_goals_select ON public.sales_goals;
DROP POLICY IF EXISTS sales_goals_select ON public.sales_goals;
CREATE POLICY sales_goals_select ON public.sales_goals
  FOR SELECT TO authenticated
  USING (
    seller_id = auth.uid()
    OR (provincia_id IS NOT NULL AND provincia_id = public.my_province())
    OR (public.is_manager() AND public.can_see_province(provincia_id))
  );
DROP POLICY IF EXISTS sales_goals_manager_write ON public.sales_goals;
DROP POLICY IF EXISTS sales_goals_manager_write ON public.sales_goals;
CREATE POLICY sales_goals_manager_write ON public.sales_goals
  FOR ALL TO authenticated
  USING (public.is_manager() AND public.can_manage_province(provincia_id))
  WITH CHECK (public.is_manager() AND public.can_manage_province(provincia_id));

-- ===========================================================================
-- 0007_conteudos.sql  (79 instruções de visibilidade)
-- ===========================================================================

-- -----------------------------------------------------------------------------
-- 5. ROW LEVEL SECURITY
-- -----------------------------------------------------------------------------
ALTER TABLE public.content_items       ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.content_products    ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.content_reactions   ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.content_comments    ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.training_categories ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.training_courses    ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.training_lessons    ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.training_enrollments ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.training_progress   ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.training_bookmarks  ENABLE ROW LEVEL SECURITY;
-- 5.1 Conteúdos ---------------------------------------------------------------
DROP POLICY IF EXISTS content_items_read ON public.content_items;
DROP POLICY IF EXISTS content_items_read ON public.content_items;
CREATE POLICY content_items_read ON public.content_items
  FOR SELECT TO authenticated
  USING (
    public.is_manager()
    OR (
      status = 'publicado'
      AND public.can_see_province(provincia_id)
      AND (kind IN ('testemunho', 'promocao') OR public.is_seller())
    )
  );
DROP POLICY IF EXISTS content_items_read_anon ON public.content_items;
DROP POLICY IF EXISTS content_items_read_anon ON public.content_items;
CREATE POLICY content_items_read_anon ON public.content_items
  FOR SELECT TO anon
  USING (
    status = 'publicado'
    AND kind IN ('testemunho', 'promocao')
    AND provincia_id IS NULL
    AND (
      kind <> 'promocao'
      OR (
        (starts_at IS NULL OR starts_at <= now())
        AND (ends_at IS NULL OR ends_at >= now())
      )
    )
  );
DROP POLICY IF EXISTS content_items_write ON public.content_items;
DROP POLICY IF EXISTS content_items_write ON public.content_items;
CREATE POLICY content_items_write ON public.content_items
  FOR ALL TO authenticated
  USING (public.is_manager())
  WITH CHECK (public.is_manager());
-- 5.2 Produtos anunciados -----------------------------------------------------
DROP POLICY IF EXISTS content_products_read ON public.content_products;
DROP POLICY IF EXISTS content_products_read ON public.content_products;
CREATE POLICY content_products_read ON public.content_products
  FOR SELECT TO authenticated
  USING (public.pode_ver_conteudo(item_id));
DROP POLICY IF EXISTS content_products_read_anon ON public.content_products;
DROP POLICY IF EXISTS content_products_read_anon ON public.content_products;
CREATE POLICY content_products_read_anon ON public.content_products
  FOR SELECT TO anon
  USING (public.pode_ver_conteudo(item_id));
DROP POLICY IF EXISTS content_products_write ON public.content_products;
DROP POLICY IF EXISTS content_products_write ON public.content_products;
CREATE POLICY content_products_write ON public.content_products
  FOR ALL TO authenticated
  USING (public.is_manager())
  WITH CHECK (public.is_manager());
-- 5.3 Reações ----------------------------------------------------------------
-- Ler as reações de um conteúdo visível é necessário para mostrar a contagem
-- e para saber se já reagi. Não se lê reações de conteúdos que não posso ver.
DROP POLICY IF EXISTS content_reactions_read ON public.content_reactions;
DROP POLICY IF EXISTS content_reactions_read ON public.content_reactions;
CREATE POLICY content_reactions_read ON public.content_reactions
  FOR SELECT TO authenticated
  USING (public.pode_ver_conteudo(item_id));
DROP POLICY IF EXISTS content_reactions_insert ON public.content_reactions;
DROP POLICY IF EXISTS content_reactions_insert ON public.content_reactions;
CREATE POLICY content_reactions_insert ON public.content_reactions
  FOR INSERT TO authenticated
  WITH CHECK (user_id = auth.uid() AND public.pode_ver_conteudo(item_id));
DROP POLICY IF EXISTS content_reactions_update ON public.content_reactions;
DROP POLICY IF EXISTS content_reactions_update ON public.content_reactions;
CREATE POLICY content_reactions_update ON public.content_reactions
  FOR UPDATE TO authenticated
  USING (user_id = auth.uid())
  WITH CHECK (user_id = auth.uid());
DROP POLICY IF EXISTS content_reactions_delete ON public.content_reactions;
DROP POLICY IF EXISTS content_reactions_delete ON public.content_reactions;
CREATE POLICY content_reactions_delete ON public.content_reactions
  FOR DELETE TO authenticated
  USING (user_id = auth.uid() OR public.is_manager());
-- 5.4 Comentários ------------------------------------------------------------
DROP POLICY IF EXISTS content_comments_read ON public.content_comments;
DROP POLICY IF EXISTS content_comments_read ON public.content_comments;
CREATE POLICY content_comments_read ON public.content_comments
  FOR SELECT TO authenticated
  USING (public.is_manager() OR (NOT is_hidden AND public.pode_ver_conteudo(item_id)));
DROP POLICY IF EXISTS content_comments_insert ON public.content_comments;
DROP POLICY IF EXISTS content_comments_insert ON public.content_comments;
CREATE POLICY content_comments_insert ON public.content_comments
  FOR INSERT TO authenticated
  WITH CHECK (
    user_id = auth.uid()
    AND EXISTS (
      SELECT 1 FROM public.content_items c
      WHERE c.id = item_id
        AND c.allow_comments
        AND (public.is_manager() OR c.status = 'publicado')
    )
    AND public.pode_ver_conteudo(item_id)
  );
DROP POLICY IF EXISTS content_comments_update ON public.content_comments;
DROP POLICY IF EXISTS content_comments_update ON public.content_comments;
CREATE POLICY content_comments_update ON public.content_comments
  FOR UPDATE TO authenticated
  USING (public.is_manager() OR user_id = auth.uid())
  WITH CHECK (public.is_manager() OR user_id = auth.uid());
DROP POLICY IF EXISTS content_comments_delete ON public.content_comments;
DROP POLICY IF EXISTS content_comments_delete ON public.content_comments;
CREATE POLICY content_comments_delete ON public.content_comments
  FOR DELETE TO authenticated
  USING (public.is_manager() OR user_id = auth.uid());
-- 5.5 Formação ---------------------------------------------------------------
DROP POLICY IF EXISTS training_categories_read ON public.training_categories;
DROP POLICY IF EXISTS training_categories_read ON public.training_categories;
CREATE POLICY training_categories_read ON public.training_categories
  FOR SELECT TO authenticated
  USING (is_active OR public.is_manager());
DROP POLICY IF EXISTS training_categories_write ON public.training_categories;
DROP POLICY IF EXISTS training_categories_write ON public.training_categories;
CREATE POLICY training_categories_write ON public.training_categories
  FOR ALL TO authenticated
  USING (public.is_manager())
  WITH CHECK (public.is_manager());
DROP POLICY IF EXISTS training_courses_read ON public.training_courses;
DROP POLICY IF EXISTS training_courses_read ON public.training_courses;
CREATE POLICY training_courses_read ON public.training_courses
  FOR SELECT TO authenticated
  USING (
    public.is_manager()
    OR (
      status = 'publicado'
      AND (public.is_seller() OR public.is_manager())
      AND public.can_see_province(provincia_id)
    )
  );
DROP POLICY IF EXISTS training_courses_write ON public.training_courses;
DROP POLICY IF EXISTS training_courses_write ON public.training_courses;
CREATE POLICY training_courses_write ON public.training_courses
  FOR ALL TO authenticated
  USING (public.is_manager())
  WITH CHECK (public.is_manager());
DROP POLICY IF EXISTS training_lessons_read ON public.training_lessons;
DROP POLICY IF EXISTS training_lessons_read ON public.training_lessons;
CREATE POLICY training_lessons_read ON public.training_lessons
  FOR SELECT TO authenticated
  USING (public.pode_ver_formacao(course_id));
DROP POLICY IF EXISTS training_lessons_write ON public.training_lessons;
DROP POLICY IF EXISTS training_lessons_write ON public.training_lessons;
CREATE POLICY training_lessons_write ON public.training_lessons
  FOR ALL TO authenticated
  USING (public.is_manager())
  WITH CHECK (public.is_manager());
-- 5.6 Progresso: cada colaborador só vê e escreve o seu -----------------------
DROP POLICY IF EXISTS training_enrollments_rw ON public.training_enrollments;
DROP POLICY IF EXISTS training_enrollments_rw ON public.training_enrollments;
CREATE POLICY training_enrollments_rw ON public.training_enrollments
  FOR ALL TO authenticated
  USING (user_id = auth.uid() OR public.is_manager())
  WITH CHECK (user_id = auth.uid());
DROP POLICY IF EXISTS training_progress_rw ON public.training_progress;
DROP POLICY IF EXISTS training_progress_rw ON public.training_progress;
CREATE POLICY training_progress_rw ON public.training_progress
  FOR ALL TO authenticated
  USING (user_id = auth.uid() OR public.is_manager())
  WITH CHECK (user_id = auth.uid());
DROP POLICY IF EXISTS training_bookmarks_rw ON public.training_bookmarks;
DROP POLICY IF EXISTS training_bookmarks_rw ON public.training_bookmarks;
CREATE POLICY training_bookmarks_rw ON public.training_bookmarks
  FOR ALL TO authenticated
  USING (user_id = auth.uid())
  WITH CHECK (user_id = auth.uid());

-- ===========================================================================
-- 0008_taxas_pedidos.sql  (13 instruções de visibilidade)
-- ===========================================================================

ALTER TABLE public.reseller_applications ENABLE ROW LEVEL SECURITY;
-- Qualquer pessoa pode candidatar-se — é um formulário público da loja.
DROP POLICY IF EXISTS reseller_applications_insert ON public.reseller_applications;
DROP POLICY IF EXISTS reseller_applications_insert ON public.reseller_applications;
CREATE POLICY reseller_applications_insert ON public.reseller_applications
  FOR INSERT TO anon, authenticated
  WITH CHECK (
    -- Nunca se aceita um estado já "tratado" nem um responsável vindos do
    -- browser: quem se candidata não decide o resultado da candidatura.
    status = 'novo'
    AND handled_by IS NULL
    AND handled_at IS NULL
  );
-- Ler e tratar é só da gestão. O telefone de quem se candidatou não é público.
DROP POLICY IF EXISTS reseller_applications_manager_read ON public.reseller_applications;
DROP POLICY IF EXISTS reseller_applications_manager_read ON public.reseller_applications;
CREATE POLICY reseller_applications_manager_read ON public.reseller_applications
  FOR SELECT TO authenticated
  USING (public.is_manager());
DROP POLICY IF EXISTS reseller_applications_manager_update ON public.reseller_applications;
DROP POLICY IF EXISTS reseller_applications_manager_update ON public.reseller_applications;
CREATE POLICY reseller_applications_manager_update ON public.reseller_applications
  FOR UPDATE TO authenticated
  USING (public.is_manager())
  WITH CHECK (public.is_manager());
DROP POLICY IF EXISTS reseller_applications_manager_delete ON public.reseller_applications;
DROP POLICY IF EXISTS reseller_applications_manager_delete ON public.reseller_applications;
CREATE POLICY reseller_applications_manager_delete ON public.reseller_applications
  FOR DELETE TO authenticated
  USING (public.is_manager());

-- ===========================================================================
-- 0009_reservas_clientes.sql  (13 instruções de visibilidade)
-- ===========================================================================

-- -----------------------------------------------------------------------------
-- 3. RLS — reservas
-- -----------------------------------------------------------------------------
ALTER TABLE public.reserved_customers ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS reserved_customers_select ON public.reserved_customers;
DROP POLICY IF EXISTS reserved_customers_select ON public.reserved_customers;
CREATE POLICY reserved_customers_select ON public.reserved_customers
  FOR SELECT TO authenticated
  USING (reserved_customers.seller_id = auth.uid() OR public.is_manager());
DROP POLICY IF EXISTS reserved_customers_insert ON public.reserved_customers;
DROP POLICY IF EXISTS reserved_customers_insert ON public.reserved_customers;
CREATE POLICY reserved_customers_insert ON public.reserved_customers
  FOR INSERT TO authenticated
  WITH CHECK (
    public.is_manager()
    OR (reserved_customers.seller_id = auth.uid() AND public.is_seller())
  );
DROP POLICY IF EXISTS reserved_customers_update ON public.reserved_customers;
DROP POLICY IF EXISTS reserved_customers_update ON public.reserved_customers;
CREATE POLICY reserved_customers_update ON public.reserved_customers
  FOR UPDATE TO authenticated
  USING (reserved_customers.seller_id = auth.uid() OR public.is_manager())
  WITH CHECK (reserved_customers.seller_id = auth.uid() OR public.is_manager());
DROP POLICY IF EXISTS reserved_customers_delete ON public.reserved_customers;
DROP POLICY IF EXISTS reserved_customers_delete ON public.reserved_customers;
CREATE POLICY reserved_customers_delete ON public.reserved_customers
  FOR DELETE TO authenticated
  USING (reserved_customers.seller_id = auth.uid() OR public.is_manager());

-- ===========================================================================
-- 0011_chat_equipa.sql  (6 instruções de visibilidade)
-- ===========================================================================

-- --------------------------------------------------------------- 5. ACESSOS
-- Quem cria conversas é a gestão. As conversas directas nascem dentro de
-- funções `SECURITY DEFINER`, que não passam por estas políticas.
DROP POLICY IF EXISTS conversations_insert ON public.conversations;
DROP POLICY IF EXISTS conversations_insert ON public.conversations;
CREATE POLICY conversations_insert ON public.conversations
  FOR INSERT TO authenticated
  WITH CHECK (public.is_manager() AND conversations.created_by = auth.uid());
-- Só a gestão acrescenta participantes. Antes, qualquer membro podia meter
-- quem quisesse dentro de uma conversa — foi por aí que o cliente acabou num
-- grupo de três.
DROP POLICY IF EXISTS conversation_members_insert ON public.conversation_members;
DROP POLICY IF EXISTS conversation_members_insert ON public.conversation_members;
CREATE POLICY conversation_members_insert ON public.conversation_members
  FOR INSERT TO authenticated
  WITH CHECK (public.is_manager());

-- ===========================================================================
-- 0013_perfis_loja.sql  (30 instruções de visibilidade)
-- ===========================================================================

-- -----------------------------------------------------------------------------
-- 3. POLÍTICAS POR PERFIL
-- -----------------------------------------------------------------------------

-- 3.1 Catálogo: o vendedor de loja precisa de ver também os produtos desactivados
--     (para conferir stock antes de os reactivar).
DROP POLICY IF EXISTS products_public_read ON public.products;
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
DROP POLICY IF EXISTS inventory_manager_write ON public.inventory;
CREATE POLICY inventory_manager_write ON public.inventory
  FOR ALL TO authenticated
  USING (public.can_manage_stock())
  WITH CHECK (public.can_manage_stock());
DROP POLICY IF EXISTS inventory_movements_read ON public.inventory_movements;
DROP POLICY IF EXISTS inventory_movements_read ON public.inventory_movements;
CREATE POLICY inventory_movements_read ON public.inventory_movements
  FOR SELECT TO authenticated
  USING (public.can_manage_stock() OR public.is_seller());
DROP POLICY IF EXISTS inventory_movements_manager_write ON public.inventory_movements;
DROP POLICY IF EXISTS inventory_movements_manager_write ON public.inventory_movements;
CREATE POLICY inventory_movements_manager_write ON public.inventory_movements
  FOR ALL TO authenticated
  USING (public.can_manage_stock())
  WITH CHECK (public.can_manage_stock());
-- 3.3 Encomendas: a loja vê o que tem de preparar e entregar.
DROP POLICY IF EXISTS orders_select ON public.orders;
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
DROP POLICY IF EXISTS content_items_read ON public.content_items;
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

-- ===========================================================================
-- 0015_promocoes_levantamentos.sql  (25 instruções de visibilidade)
-- ===========================================================================

-- -----------------------------------------------------------------------------
-- 9. RLS E ACESSOS
-- -----------------------------------------------------------------------------
ALTER TABLE public.promocoes           ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.promocao_provincias ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.promocao_produtos   ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.levantamentos       ENABLE ROW LEVEL SECURITY;
-- Promoções: toda a gente lê as que estão a decorrer; a gestão lê tudo.
DROP POLICY IF EXISTS promocoes_select ON public.promocoes;
DROP POLICY IF EXISTS promocoes_select ON public.promocoes;
CREATE POLICY promocoes_select ON public.promocoes
  FOR SELECT TO authenticated, anon
  USING (
    (ativo AND starts_at <= now() AND (ends_at IS NULL OR ends_at >= now()))
    OR public.is_manager()
  );
DROP POLICY IF EXISTS promocoes_manager_write ON public.promocoes;
DROP POLICY IF EXISTS promocoes_manager_write ON public.promocoes;
CREATE POLICY promocoes_manager_write ON public.promocoes
  FOR ALL TO authenticated
  USING (public.is_manager())
  WITH CHECK (public.is_manager());
DROP POLICY IF EXISTS promocao_provincias_select ON public.promocao_provincias;
DROP POLICY IF EXISTS promocao_provincias_select ON public.promocao_provincias;
CREATE POLICY promocao_provincias_select ON public.promocao_provincias
  FOR SELECT TO authenticated, anon USING (true);
DROP POLICY IF EXISTS promocao_provincias_manager_write ON public.promocao_provincias;
DROP POLICY IF EXISTS promocao_provincias_manager_write ON public.promocao_provincias;
CREATE POLICY promocao_provincias_manager_write ON public.promocao_provincias
  FOR ALL TO authenticated
  USING (public.is_manager()) WITH CHECK (public.is_manager());
DROP POLICY IF EXISTS promocao_produtos_select ON public.promocao_produtos;
DROP POLICY IF EXISTS promocao_produtos_select ON public.promocao_produtos;
CREATE POLICY promocao_produtos_select ON public.promocao_produtos
  FOR SELECT TO authenticated, anon USING (true);
DROP POLICY IF EXISTS promocao_produtos_manager_write ON public.promocao_produtos;
DROP POLICY IF EXISTS promocao_produtos_manager_write ON public.promocao_produtos;
CREATE POLICY promocao_produtos_manager_write ON public.promocao_produtos
  FOR ALL TO authenticated
  USING (public.is_manager()) WITH CHECK (public.is_manager());
-- Levantamentos: o colaborador vê os seus; a gestão vê os da sua província.
-- Não há INSERT/UPDATE directo: só pelas funções acima, que validam o saldo.
DROP POLICY IF EXISTS levantamentos_select ON public.levantamentos;
DROP POLICY IF EXISTS levantamentos_select ON public.levantamentos;
CREATE POLICY levantamentos_select ON public.levantamentos
  FOR SELECT TO authenticated
  USING (
    seller_id = auth.uid()
    OR (public.is_manager() AND public.can_see_province(provincia_id))
  );

-- ===========================================================================
-- 0018_tarefas_e_gestor.sql  (19 instruções de visibilidade)
-- ===========================================================================

ALTER TABLE public.colaborador_tarefas ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS tarefas_select ON public.colaborador_tarefas;
DROP POLICY IF EXISTS tarefas_select ON public.colaborador_tarefas;
CREATE POLICY tarefas_select ON public.colaborador_tarefas
  FOR SELECT TO authenticated
  USING (
    colaborador_tarefas.seller_id = auth.uid()
    OR public.pode_gerir_colaborador(colaborador_tarefas.seller_id)
  );
DROP POLICY IF EXISTS tarefas_insert_gestor ON public.colaborador_tarefas;
DROP POLICY IF EXISTS tarefas_insert_gestor ON public.colaborador_tarefas;
CREATE POLICY tarefas_insert_gestor ON public.colaborador_tarefas
  FOR INSERT TO authenticated
  WITH CHECK (
    public.pode_gerir_colaborador(colaborador_tarefas.seller_id)
    AND colaborador_tarefas.criado_por = auth.uid()
  );
DROP POLICY IF EXISTS tarefas_update ON public.colaborador_tarefas;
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
DROP POLICY IF EXISTS tarefas_delete_gestor ON public.colaborador_tarefas;
CREATE POLICY tarefas_delete_gestor ON public.colaborador_tarefas
  FOR DELETE TO authenticated
  USING (public.pode_gerir_colaborador(colaborador_tarefas.seller_id));
-- -----------------------------------------------------------------------------
-- 3. CORRIGIR VENDAS
-- -----------------------------------------------------------------------------

-- A gestão passa a poder escrever nas linhas da venda (quantidade e preço).
-- Sem isto, o painel de correcção não tinha como gravar: só existiam políticas
-- de leitura e de inserção pelo próprio colaborador.
DROP POLICY IF EXISTS sale_items_update_manager ON public.sale_items;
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

-- ===========================================================================
-- 0019_feed_clientes.sql  (3 instruções de visibilidade)
-- ===========================================================================

-- A política tinha a mesma lista de tipos escrita à mão. Agora chama a função.
DROP POLICY IF EXISTS content_items_read ON public.content_items;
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

-- ===========================================================================
-- 0021_despesas_e_investimento.sql  (7 instruções de visibilidade)
-- ===========================================================================

-- -----------------------------------------------------------------------------
-- 13. RLS E ACESSOS
-- -----------------------------------------------------------------------------
ALTER TABLE public.despesas ENABLE ROW LEVEL SECURITY;
-- A gestão lê as despesas da província que gere. O colaborador lê as que estão
-- por pagar e que pode ajudar a pagar — precisa delas para escolher no painel
-- de levantamento. As anuladas e as pagas não lhe dizem respeito.
DROP POLICY IF EXISTS despesas_select ON public.despesas;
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
DROP POLICY IF EXISTS despesas_manager_write ON public.despesas;
CREATE POLICY despesas_manager_write ON public.despesas
  FOR ALL TO authenticated
  USING (public.is_manager() AND public.can_manage_province(provincia_id))
  WITH CHECK (public.is_manager() AND public.can_manage_province(provincia_id));

-- ===========================================================================
-- 0023_saldo_contabilistico.sql  (7 instruções de visibilidade)
-- ===========================================================================

-- -----------------------------------------------------------------------------
-- 2. RLS
-- -----------------------------------------------------------------------------
ALTER TABLE public.saldos_contabilisticos ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS saldos_read ON public.saldos_contabilisticos;
DROP POLICY IF EXISTS saldos_read ON public.saldos_contabilisticos;
CREATE POLICY saldos_read ON public.saldos_contabilisticos
  FOR SELECT TO authenticated
  USING (public.is_manager() AND public.can_manage_province(provincia_id));
DROP POLICY IF EXISTS saldos_write ON public.saldos_contabilisticos;
DROP POLICY IF EXISTS saldos_write ON public.saldos_contabilisticos;
CREATE POLICY saldos_write ON public.saldos_contabilisticos
  FOR ALL TO authenticated
  USING (public.is_manager() AND public.can_manage_province(provincia_id))
  WITH CHECK (public.is_manager() AND public.can_manage_province(provincia_id));

-- ===========================================================================
-- 0024_painel_financeiro.sql  (11 instruções de visibilidade)
-- ===========================================================================

-- -----------------------------------------------------------------------------
-- 3. RLS
-- -----------------------------------------------------------------------------
ALTER TABLE public.indicadores_financeiros      ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.indicadores_financeiros_hist ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS indicadores_read ON public.indicadores_financeiros;
DROP POLICY IF EXISTS indicadores_read ON public.indicadores_financeiros;
CREATE POLICY indicadores_read ON public.indicadores_financeiros
  FOR SELECT TO authenticated
  USING (public.is_manager() AND public.can_manage_province(provincia_id));
DROP POLICY IF EXISTS indicadores_write ON public.indicadores_financeiros;
DROP POLICY IF EXISTS indicadores_write ON public.indicadores_financeiros;
CREATE POLICY indicadores_write ON public.indicadores_financeiros
  FOR ALL TO authenticated
  USING (public.is_manager() AND public.can_manage_province(provincia_id))
  WITH CHECK (public.is_manager() AND public.can_manage_province(provincia_id));
DROP POLICY IF EXISTS indicadores_hist_read ON public.indicadores_financeiros_hist;
DROP POLICY IF EXISTS indicadores_hist_read ON public.indicadores_financeiros_hist;
CREATE POLICY indicadores_hist_read ON public.indicadores_financeiros_hist
  FOR SELECT TO authenticated
  USING (public.is_manager() AND public.can_manage_province(provincia_id));

-- ===========================================================================
-- 0025_lojas.sql  (33 instruções de visibilidade)
-- ===========================================================================

-- -----------------------------------------------------------------------------
-- 6. RLS
-- -----------------------------------------------------------------------------
ALTER TABLE public.lojas ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS lojas_read ON public.lojas;
DROP POLICY IF EXISTS lojas_read ON public.lojas;
CREATE POLICY lojas_read ON public.lojas
  FOR SELECT TO authenticated
  USING (
    public.is_national()
    OR (public.is_manager() AND public.can_see_province(lojas.provincia_id))
    OR lojas.id = public.minha_loja()
  );
DROP POLICY IF EXISTS lojas_write ON public.lojas;
DROP POLICY IF EXISTS lojas_write ON public.lojas;
CREATE POLICY lojas_write ON public.lojas
  FOR ALL TO authenticated
  USING (public.is_manager() AND public.can_manage_province(lojas.provincia_id))
  WITH CHECK (public.is_manager() AND public.can_manage_province(lojas.provincia_id));
-- O vendedor de loja deixa de ver o stock da província inteira: passa a ver o
-- da sua loja. A gestão continua a ver a província (ou o país).
DROP POLICY IF EXISTS inventory_read ON public.inventory;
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
ALTER TABLE public.lojas_indicadores      ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.lojas_indicadores_hist ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS lojas_indicadores_read ON public.lojas_indicadores;
DROP POLICY IF EXISTS lojas_indicadores_read ON public.lojas_indicadores;
CREATE POLICY lojas_indicadores_read ON public.lojas_indicadores
  FOR SELECT TO authenticated
  USING (public.can_manage_loja(lojas_indicadores.loja_id)
         OR public.pode_editar_loja(lojas_indicadores.loja_id));
DROP POLICY IF EXISTS lojas_hist_read ON public.lojas_indicadores_hist;
DROP POLICY IF EXISTS lojas_hist_read ON public.lojas_indicadores_hist;
CREATE POLICY lojas_hist_read ON public.lojas_indicadores_hist
  FOR SELECT TO authenticated
  USING (public.can_manage_loja(lojas_indicadores_hist.loja_id)
         OR public.pode_editar_loja(lojas_indicadores_hist.loja_id));

-- ===========================================================================
-- 0026_revendedores.sql  (32 instruções de visibilidade)
-- ===========================================================================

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
DROP POLICY IF EXISTS precos_revenda_read ON public.precos_revenda;
CREATE POLICY precos_revenda_read ON public.precos_revenda
  FOR SELECT TO authenticated
  USING (public.is_reseller() OR public.is_manager());
DROP POLICY IF EXISTS precos_revenda_manager_write ON public.precos_revenda;
DROP POLICY IF EXISTS precos_revenda_manager_write ON public.precos_revenda;
CREATE POLICY precos_revenda_manager_write ON public.precos_revenda
  FOR ALL TO authenticated
  USING (public.is_manager())
  WITH CHECK (public.is_manager());
-- Fichas: cada revendedor vê a sua; a gestão vê a província que acompanha.
DROP POLICY IF EXISTS revendedores_select ON public.revendedores;
DROP POLICY IF EXISTS revendedores_select ON public.revendedores;
CREATE POLICY revendedores_select ON public.revendedores
  FOR SELECT TO authenticated
  USING (
    user_id = auth.uid()
    OR (public.is_manager() AND public.can_see_province(provincia_id))
  );
DROP POLICY IF EXISTS revendedores_manager_write ON public.revendedores;
DROP POLICY IF EXISTS revendedores_manager_write ON public.revendedores;
CREATE POLICY revendedores_manager_write ON public.revendedores
  FOR ALL TO authenticated
  USING (public.is_manager() AND public.can_manage_province(provincia_id))
  WITH CHECK (public.is_manager() AND public.can_manage_province(provincia_id));
-- Candidaturas: a gestão lê e trata. A escrita pública entra pela API, com
-- `service_role`, que não passa por estas políticas.
DROP POLICY IF EXISTS revendedor_candidaturas_select ON public.revendedor_candidaturas;
DROP POLICY IF EXISTS revendedor_candidaturas_select ON public.revendedor_candidaturas;
CREATE POLICY revendedor_candidaturas_select ON public.revendedor_candidaturas
  FOR SELECT TO authenticated
  USING (public.is_manager() AND public.can_see_province(provincia_id));
DROP POLICY IF EXISTS revendedor_candidaturas_update ON public.revendedor_candidaturas;
DROP POLICY IF EXISTS revendedor_candidaturas_update ON public.revendedor_candidaturas;
CREATE POLICY revendedor_candidaturas_update ON public.revendedor_candidaturas
  FOR UPDATE TO authenticated
  USING (public.is_manager() AND public.can_manage_province(provincia_id))
  WITH CHECK (public.is_manager() AND public.can_manage_province(provincia_id));
-- Pedidos: o revendedor vê os seus; a gestão vê os da sua província.
DROP POLICY IF EXISTS revendedor_pedidos_select ON public.revendedor_pedidos;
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
DROP POLICY IF EXISTS revendedor_pedidos_update ON public.revendedor_pedidos;
CREATE POLICY revendedor_pedidos_update ON public.revendedor_pedidos
  FOR UPDATE TO authenticated
  USING (public.is_manager() AND public.can_manage_province(provincia_id))
  WITH CHECK (public.is_manager() AND public.can_manage_province(provincia_id));
DROP POLICY IF EXISTS revendedor_pedido_itens_select ON public.revendedor_pedido_itens;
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

-- ===========================================================================
-- 0034_situacao_da_venda.sql  (4 instruções de visibilidade)
-- ===========================================================================

ALTER TABLE public.sale_events ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS sale_events_read ON public.sale_events;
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

-- ===========================================================================
-- 0038_area_do_colaborador_e_premios.sql  (4 instruções de visibilidade)
-- ===========================================================================

-- -----------------------------------------------------------------------------
-- 3. QUEM VÊ O QUÊ
-- -----------------------------------------------------------------------------
ALTER TABLE public.colaborador_premios ENABLE ROW LEVEL SECURITY;
-- O colaborador vê os seus; a gestão vê os da província que gere.
DROP POLICY IF EXISTS premios_read ON public.colaborador_premios;
DROP POLICY IF EXISTS premios_read ON public.colaborador_premios;
CREATE POLICY premios_read ON public.colaborador_premios
  FOR SELECT TO authenticated
  USING (
    seller_id = auth.uid()
    OR (public.is_manager() AND public.can_see_province(provincia_id))
  );

-- ===========================================================================
-- 0043_ciclo_mensal_e_taxa_por_venda.sql  (4 instruções de visibilidade)
-- ===========================================================================

ALTER TABLE public.comissao_ciclos ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS comissao_ciclos_leitura ON public.comissao_ciclos;
DROP POLICY IF EXISTS comissao_ciclos_leitura ON public.comissao_ciclos;
CREATE POLICY comissao_ciclos_leitura ON public.comissao_ciclos
  FOR SELECT TO authenticated
  USING (seller_id = auth.uid() OR public.is_manager());

-- ===========================================================================
-- 0044_modelo_de_comissoes_por_escaloes.sql  (8 instruções de visibilidade)
-- ===========================================================================

ALTER TABLE public.comissao_escaloes ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS escaloes_leitura ON public.comissao_escaloes;
DROP POLICY IF EXISTS escaloes_leitura ON public.comissao_escaloes;
CREATE POLICY escaloes_leitura ON public.comissao_escaloes
  FOR SELECT TO authenticated
  USING (true);
ALTER TABLE public.solicitacoes_empresariais ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS solicitacoes_leitura ON public.solicitacoes_empresariais;
DROP POLICY IF EXISTS solicitacoes_leitura ON public.solicitacoes_empresariais;
CREATE POLICY solicitacoes_leitura ON public.solicitacoes_empresariais
  FOR SELECT TO authenticated
  USING (
    seller_id = auth.uid()
    OR (public.is_manager() AND public.can_see_province(provincia_id))
  );

-- ===========================================================================
-- 0047_controlo_nacional_e_isolamento_provincial.sql  (145 instruções de visibilidade)
-- ===========================================================================

ALTER TABLE public.gestor_permissoes ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS gestor_permissoes_owner_read ON public.gestor_permissoes;
DROP POLICY IF EXISTS gestor_permissoes_owner_read ON public.gestor_permissoes;
CREATE POLICY gestor_permissoes_owner_read ON public.gestor_permissoes
  FOR SELECT TO authenticated
  USING (public.is_owner() OR gestor_permissoes.gestor_id = auth.uid());
DROP POLICY IF EXISTS gestor_permissoes_owner_write ON public.gestor_permissoes;
DROP POLICY IF EXISTS gestor_permissoes_owner_write ON public.gestor_permissoes;
CREATE POLICY gestor_permissoes_owner_write ON public.gestor_permissoes
  FOR ALL TO authenticated
  USING (public.is_owner())
  WITH CHECK (public.is_owner());
-- -----------------------------------------------------------------------------
-- 8. RLS — PERFIS, PAPEIS, CATÁLOGO
-- -----------------------------------------------------------------------------
DROP POLICY IF EXISTS profiles_select ON public.profiles;
DROP POLICY IF EXISTS profiles_select ON public.profiles;
CREATE POLICY profiles_select ON public.profiles
  FOR SELECT TO authenticated
  USING (public.pode_ver_utilizador(profiles.id));
DROP POLICY IF EXISTS profiles_update_self ON public.profiles;
DROP POLICY IF EXISTS profiles_update_self ON public.profiles;
CREATE POLICY profiles_update_self ON public.profiles
  FOR UPDATE TO authenticated
  USING (public.pode_gerir_utilizador(profiles.id))
  WITH CHECK (public.pode_gerir_utilizador(profiles.id));
DROP POLICY IF EXISTS profiles_delete_manager ON public.profiles;
DROP POLICY IF EXISTS profiles_delete_manager ON public.profiles;
CREATE POLICY profiles_delete_manager ON public.profiles
  FOR DELETE TO authenticated
  USING (public.is_owner() AND NOT public.telefone_e_dono(profiles.phone));
DROP POLICY IF EXISTS user_roles_select ON public.user_roles;
DROP POLICY IF EXISTS user_roles_select ON public.user_roles;
CREATE POLICY user_roles_select ON public.user_roles
  FOR SELECT TO authenticated
  USING (
    user_roles.user_id = auth.uid()
    OR public.pode_gerir_utilizador(user_roles.user_id)
  );
DROP POLICY IF EXISTS user_roles_manager_write ON public.user_roles;
DROP POLICY IF EXISTS user_roles_manager_write ON public.user_roles;
CREATE POLICY user_roles_manager_write ON public.user_roles
  FOR ALL TO authenticated
  USING (public.pode_gerir_utilizador(user_roles.user_id))
  WITH CHECK (public.pode_gerir_utilizador(user_roles.user_id));
-- Categorias e configurações são globais: só o proprietário as altera.
DROP POLICY IF EXISTS categories_manager_write ON public.categories;
DROP POLICY IF EXISTS categories_manager_write ON public.categories;
CREATE POLICY categories_manager_write ON public.categories
  FOR ALL TO authenticated
  USING (public.is_owner())
  WITH CHECK (public.is_owner());
DROP POLICY IF EXISTS platform_settings_manager_write ON public.platform_settings;
DROP POLICY IF EXISTS platform_settings_manager_write ON public.platform_settings;
CREATE POLICY platform_settings_manager_write ON public.platform_settings
  FOR ALL TO authenticated
  USING (public.is_owner())
  WITH CHECK (public.is_owner());
DROP POLICY IF EXISTS products_public_read ON public.products;
DROP POLICY IF EXISTS products_public_read ON public.products;
CREATE POLICY products_public_read ON public.products
  FOR SELECT TO anon, authenticated
  USING (
    public.is_owner()
    OR (
      (
        products.is_active = true
        OR public.is_manager()
        OR public.is_seller()
        OR public.is_store_seller()
      )
      AND (
        auth.uid() IS NULL
        OR products.provincia_id IS NULL
        OR products.provincia_id = public.my_province()
      )
    )
  );
DROP POLICY IF EXISTS products_manager_write ON public.products;
DROP POLICY IF EXISTS products_manager_write ON public.products;
CREATE POLICY products_manager_write ON public.products
  FOR ALL TO authenticated
  USING (public.is_manager() AND public.can_manage_province(products.provincia_id))
  WITH CHECK (public.is_manager() AND public.can_manage_province(products.provincia_id));
DROP POLICY IF EXISTS product_images_public_read ON public.product_images;
DROP POLICY IF EXISTS product_images_public_read ON public.product_images;
CREATE POLICY product_images_public_read ON public.product_images
  FOR SELECT TO anon, authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.products p
      WHERE p.id = product_images.product_id
        AND (
          public.is_owner()
          OR (
            p.is_active = true
            AND (auth.uid() IS NULL OR p.provincia_id IS NULL OR p.provincia_id = public.my_province())
          )
        )
    )
  );
DROP POLICY IF EXISTS product_images_manager_write ON public.product_images;
DROP POLICY IF EXISTS product_images_manager_write ON public.product_images;
CREATE POLICY product_images_manager_write ON public.product_images
  FOR ALL TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.products p
      WHERE p.id = product_images.product_id AND public.can_manage_province(p.provincia_id)
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.products p
      WHERE p.id = product_images.product_id AND public.can_manage_province(p.provincia_id)
    )
  );
DROP POLICY IF EXISTS seller_products_select ON public.seller_products;
DROP POLICY IF EXISTS seller_products_select ON public.seller_products;
CREATE POLICY seller_products_select ON public.seller_products
  FOR SELECT TO authenticated
  USING (
    seller_products.seller_id = auth.uid()
    OR public.can_see_province((SELECT p.provincia_id FROM public.profiles p WHERE p.id = seller_products.seller_id))
  );
DROP POLICY IF EXISTS seller_products_manager_write ON public.seller_products;
DROP POLICY IF EXISTS seller_products_manager_write ON public.seller_products;
CREATE POLICY seller_products_manager_write ON public.seller_products
  FOR ALL TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.profiles p
      WHERE p.id = seller_products.seller_id AND public.can_manage_province(p.provincia_id)
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.profiles p
      WHERE p.id = seller_products.seller_id AND public.can_manage_province(p.provincia_id)
    )
  );
-- -----------------------------------------------------------------------------
-- 9. RLS — VENDAS, ENCOMENDAS, STOCK E RELAÇÕES
-- -----------------------------------------------------------------------------
DROP POLICY IF EXISTS sales_insert_seller ON public.sales;
DROP POLICY IF EXISTS sales_insert_seller ON public.sales;
CREATE POLICY sales_insert_seller ON public.sales
  FOR INSERT TO authenticated
  WITH CHECK (
    sales.seller_id = auth.uid()
    AND public.is_seller()
    AND (sales.provincia_id IS NULL OR sales.provincia_id = public.my_province())
  );
DROP POLICY IF EXISTS sale_items_select ON public.sale_items;
DROP POLICY IF EXISTS sale_items_select ON public.sale_items;
CREATE POLICY sale_items_select ON public.sale_items
  FOR SELECT TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.sales s
      WHERE s.id = sale_items.sale_id
        AND (s.seller_id = auth.uid() OR public.can_see_province(s.provincia_id))
    )
  );
DROP POLICY IF EXISTS sale_events_read ON public.sale_events;
DROP POLICY IF EXISTS sale_events_read ON public.sale_events;
CREATE POLICY sale_events_read ON public.sale_events
  FOR SELECT TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.sales s
      WHERE s.id = sale_events.sale_id
        AND (s.seller_id = auth.uid() OR public.can_see_province(s.provincia_id))
    )
  );
DROP POLICY IF EXISTS orders_update_manager_seller ON public.orders;
DROP POLICY IF EXISTS orders_update_manager_seller ON public.orders;
CREATE POLICY orders_update_manager_seller ON public.orders
  FOR UPDATE TO authenticated
  USING (
    (
      public.can_manage_province(orders.provincia_id)
      OR (public.is_store_seller() AND orders.loja_id = public.minha_loja())
      OR orders.seller_id = auth.uid()
      OR (orders.customer_id = auth.uid() AND orders.status = 'pending')
    )
    AND public.can_see_province(orders.provincia_id)
  )
  WITH CHECK (
    (
      public.can_manage_province(orders.provincia_id)
      OR (public.is_store_seller() AND orders.loja_id = public.minha_loja())
      OR orders.seller_id = auth.uid()
      OR orders.customer_id = auth.uid()
    )
    AND public.can_see_province(orders.provincia_id)
  );
DROP POLICY IF EXISTS order_items_select ON public.order_items;
DROP POLICY IF EXISTS order_items_select ON public.order_items;
CREATE POLICY order_items_select ON public.order_items
  FOR SELECT TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.orders o
      WHERE o.id = order_items.order_id
        AND public.can_see_province(o.provincia_id)
        AND (
          o.customer_id = auth.uid()
          OR o.seller_id = auth.uid()
          OR public.is_manager()
          OR (public.is_seller() AND public.is_my_customer(o.customer_id))
        )
    )
  );
DROP POLICY IF EXISTS order_status_history_select ON public.order_status_history;
DROP POLICY IF EXISTS order_status_history_select ON public.order_status_history;
CREATE POLICY order_status_history_select ON public.order_status_history
  FOR SELECT TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.orders o
      WHERE o.id = order_status_history.order_id
        AND public.can_see_province(o.provincia_id)
        AND (
          o.customer_id = auth.uid()
          OR o.seller_id = auth.uid()
          OR public.is_manager()
        )
    )
  );
DROP POLICY IF EXISTS order_status_history_insert ON public.order_status_history;
DROP POLICY IF EXISTS order_status_history_insert ON public.order_status_history;
CREATE POLICY order_status_history_insert ON public.order_status_history
  FOR INSERT TO authenticated
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.orders o
      WHERE o.id = order_status_history.order_id
        AND public.can_manage_province(o.provincia_id)
    )
    OR (
      public.is_seller()
      AND EXISTS (
        SELECT 1 FROM public.orders o
        WHERE o.id = order_status_history.order_id AND o.seller_id = auth.uid()
      )
    )
  );
DROP POLICY IF EXISTS reservations_select ON public.reservations;
DROP POLICY IF EXISTS reservations_select ON public.reservations;
CREATE POLICY reservations_select ON public.reservations
  FOR SELECT TO authenticated
  USING (
    public.can_see_province(reservations.provincia_id)
    AND (
      reservations.customer_id = auth.uid()
      OR reservations.seller_id = auth.uid()
      OR public.is_manager()
      OR (public.is_store_seller() AND reservations.loja_id = public.minha_loja())
      OR (public.is_seller() AND public.is_my_customer(reservations.customer_id))
    )
  );
DROP POLICY IF EXISTS reservations_update ON public.reservations;
DROP POLICY IF EXISTS reservations_update ON public.reservations;
CREATE POLICY reservations_update ON public.reservations
  FOR UPDATE TO authenticated
  USING (
    public.can_see_province(reservations.provincia_id)
    AND (
      public.can_manage_province(reservations.provincia_id)
      OR (public.is_store_seller() AND reservations.loja_id = public.minha_loja())
      OR reservations.seller_id = auth.uid()
      OR (reservations.customer_id = auth.uid() AND reservations.status = 'active')
    )
  );
DROP POLICY IF EXISTS reservation_items_select ON public.reservation_items;
DROP POLICY IF EXISTS reservation_items_select ON public.reservation_items;
CREATE POLICY reservation_items_select ON public.reservation_items
  FOR SELECT TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.reservations r
      WHERE r.id = reservation_items.reservation_id
        AND public.can_see_province(r.provincia_id)
        AND (
          r.customer_id = auth.uid()
          OR r.seller_id = auth.uid()
          OR public.is_manager()
          OR (public.is_store_seller() AND r.loja_id = public.minha_loja())
        )
    )
  );
DROP POLICY IF EXISTS seller_customers_select ON public.seller_customers;
DROP POLICY IF EXISTS seller_customers_select ON public.seller_customers;
CREATE POLICY seller_customers_select ON public.seller_customers
  FOR SELECT TO authenticated
  USING (
    seller_customers.seller_id = auth.uid()
    OR seller_customers.customer_id = auth.uid()
    OR public.can_see_province((SELECT p.provincia_id FROM public.profiles p WHERE p.id = seller_customers.seller_id))
  );
DROP POLICY IF EXISTS seller_customers_manager_write ON public.seller_customers;
DROP POLICY IF EXISTS seller_customers_manager_write ON public.seller_customers;
CREATE POLICY seller_customers_manager_write ON public.seller_customers
  FOR ALL TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.profiles p
      WHERE p.id = seller_customers.seller_id AND public.can_manage_province(p.provincia_id)
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.profiles p
      WHERE p.id = seller_customers.seller_id AND public.can_manage_province(p.provincia_id)
    )
  );
DROP POLICY IF EXISTS discount_requests_select ON public.discount_requests;
DROP POLICY IF EXISTS discount_requests_select ON public.discount_requests;
CREATE POLICY discount_requests_select ON public.discount_requests
  FOR SELECT TO authenticated
  USING (
    discount_requests.customer_id = auth.uid()
    OR discount_requests.seller_id = auth.uid()
    OR public.can_see_province((SELECT p.provincia_id FROM public.profiles p WHERE p.id = discount_requests.seller_id))
  );
DROP POLICY IF EXISTS discount_requests_update_manager ON public.discount_requests;
DROP POLICY IF EXISTS discount_requests_update_manager ON public.discount_requests;
CREATE POLICY discount_requests_update_manager ON public.discount_requests
  FOR UPDATE TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.profiles p
      WHERE p.id = discount_requests.seller_id AND public.can_manage_province(p.provincia_id)
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.profiles p
      WHERE p.id = discount_requests.seller_id AND public.can_manage_province(p.provincia_id)
    )
  );
-- -----------------------------------------------------------------------------
-- 10. RLS — COMUNICAÇÃO, FEED E AUDITORIA
-- -----------------------------------------------------------------------------
DROP POLICY IF EXISTS conversations_select ON public.conversations;
DROP POLICY IF EXISTS conversations_select ON public.conversations;
CREATE POLICY conversations_select ON public.conversations
  FOR SELECT TO authenticated
  USING (public.pode_ver_conversa(conversations.id));
DROP POLICY IF EXISTS conversations_insert ON public.conversations;
DROP POLICY IF EXISTS conversations_insert ON public.conversations;
CREATE POLICY conversations_insert ON public.conversations
  FOR INSERT TO authenticated
  WITH CHECK (public.is_manager() AND conversations.created_by = auth.uid());
DROP POLICY IF EXISTS conversations_update ON public.conversations;
DROP POLICY IF EXISTS conversations_update ON public.conversations;
CREATE POLICY conversations_update ON public.conversations
  FOR UPDATE TO authenticated
  USING (public.pode_gerir_conversa(conversations.id));
DROP POLICY IF EXISTS conversation_members_select ON public.conversation_members;
DROP POLICY IF EXISTS conversation_members_select ON public.conversation_members;
CREATE POLICY conversation_members_select ON public.conversation_members
  FOR SELECT TO authenticated
  USING (
    conversation_members.user_id = auth.uid()
    OR public.pode_ver_conversa(conversation_members.conversation_id)
  );
DROP POLICY IF EXISTS conversation_members_insert ON public.conversation_members;
DROP POLICY IF EXISTS conversation_members_insert ON public.conversation_members;
CREATE POLICY conversation_members_insert ON public.conversation_members
  FOR INSERT TO authenticated
  WITH CHECK (public.pode_gerir_conversa(conversation_members.conversation_id));
DROP POLICY IF EXISTS conversation_members_manager_write ON public.conversation_members;
DROP POLICY IF EXISTS conversation_members_manager_write ON public.conversation_members;
CREATE POLICY conversation_members_manager_write ON public.conversation_members
  FOR ALL TO authenticated
  USING (public.pode_gerir_conversa(conversation_members.conversation_id))
  WITH CHECK (public.pode_gerir_conversa(conversation_members.conversation_id));
DROP POLICY IF EXISTS messages_select ON public.messages;
DROP POLICY IF EXISTS messages_select ON public.messages;
CREATE POLICY messages_select ON public.messages
  FOR SELECT TO authenticated
  USING (public.pode_ver_conversa(messages.conversation_id));
DROP POLICY IF EXISTS messages_delete_sender ON public.messages;
DROP POLICY IF EXISTS messages_delete_sender ON public.messages;
CREATE POLICY messages_delete_sender ON public.messages
  FOR DELETE TO authenticated
  USING (
    messages.sender_id = auth.uid()
    OR public.pode_gerir_conversa(messages.conversation_id)
  );
DROP POLICY IF EXISTS message_attachments_select ON public.message_attachments;
DROP POLICY IF EXISTS message_attachments_select ON public.message_attachments;
CREATE POLICY message_attachments_select ON public.message_attachments
  FOR SELECT TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.messages m
      WHERE m.id = message_attachments.message_id
        AND public.pode_ver_conversa(m.conversation_id)
    )
  );
DROP POLICY IF EXISTS groups_select ON public.groups;
DROP POLICY IF EXISTS groups_select ON public.groups;
CREATE POLICY groups_select ON public.groups
  FOR SELECT TO authenticated
  USING (public.pode_ver_conversa(groups.conversation_id));
DROP POLICY IF EXISTS groups_manager_write ON public.groups;
DROP POLICY IF EXISTS groups_manager_write ON public.groups;
CREATE POLICY groups_manager_write ON public.groups
  FOR ALL TO authenticated
  USING (public.pode_gerir_conversa(groups.conversation_id))
  WITH CHECK (public.pode_gerir_conversa(groups.conversation_id));
DROP POLICY IF EXISTS posts_select ON public.posts;
DROP POLICY IF EXISTS posts_select ON public.posts;
CREATE POLICY posts_select ON public.posts
  FOR SELECT TO anon, authenticated
  USING (
    public.is_owner()
    OR posts.audience = 'all'
    OR (posts.audience = 'sellers' AND public.is_seller())
    OR (posts.audience = 'customers' AND public.is_customer())
    OR (posts.audience = 'managers' AND public.is_manager())
    OR (
      posts.audience = 'group'
      AND posts.group_id IS NOT NULL
      AND EXISTS (
        SELECT 1 FROM public.groups g
        WHERE g.id = posts.group_id AND public.pode_ver_conversa(g.conversation_id)
      )
    )
    OR (
      auth.uid() IS NOT NULL
      AND EXISTS (
        SELECT 1 FROM public.profiles p
        WHERE p.id = posts.author_id AND p.provincia_id = public.my_province()
      )
    )
  );
DROP POLICY IF EXISTS posts_manager_write ON public.posts;
DROP POLICY IF EXISTS posts_manager_write ON public.posts;
CREATE POLICY posts_manager_write ON public.posts
  FOR ALL TO authenticated
  USING (
    public.is_owner()
    OR EXISTS (
      SELECT 1 FROM public.profiles p
      WHERE p.id = posts.author_id AND p.provincia_id = public.my_province()
    )
  )
  WITH CHECK (
    public.is_owner()
    OR EXISTS (
      SELECT 1 FROM public.profiles p
      WHERE p.id = posts.author_id AND p.provincia_id = public.my_province()
    )
  );
DROP POLICY IF EXISTS post_attachments_manager_write ON public.post_attachments;
DROP POLICY IF EXISTS post_attachments_manager_write ON public.post_attachments;
CREATE POLICY post_attachments_manager_write ON public.post_attachments
  FOR ALL TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.posts p
      WHERE p.id = post_attachments.post_id
        AND (
          public.is_owner()
          OR EXISTS (
            SELECT 1 FROM public.profiles pr
            WHERE pr.id = p.author_id AND pr.provincia_id = public.my_province()
          )
        )
    )
  )
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.posts p
      WHERE p.id = post_attachments.post_id
        AND (
          public.is_owner()
          OR EXISTS (
            SELECT 1 FROM public.profiles pr
            WHERE pr.id = p.author_id AND pr.provincia_id = public.my_province()
          )
        )
    )
  );
DROP POLICY IF EXISTS post_comments_select ON public.post_comments;
DROP POLICY IF EXISTS post_comments_select ON public.post_comments;
CREATE POLICY post_comments_select ON public.post_comments
  FOR SELECT TO anon, authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.posts p
      WHERE p.id = post_comments.post_id AND p.allow_comments = true
    )
    OR public.is_owner()
    OR (
      auth.uid() IS NOT NULL
      AND EXISTS (
        SELECT 1 FROM public.posts p
        JOIN public.profiles pr ON pr.id = p.author_id
        WHERE p.id = post_comments.post_id AND pr.provincia_id = public.my_province()
      )
    )
  );
DROP POLICY IF EXISTS post_comments_delete ON public.post_comments;
DROP POLICY IF EXISTS post_comments_delete ON public.post_comments;
CREATE POLICY post_comments_delete ON public.post_comments
  FOR DELETE TO authenticated
  USING (
    post_comments.author_id = auth.uid()
    OR public.is_owner()
    OR (
      public.is_manager()
      AND EXISTS (
        SELECT 1 FROM public.posts p
        JOIN public.profiles pr ON pr.id = p.author_id
        WHERE p.id = post_comments.post_id AND pr.provincia_id = public.my_province()
      )
    )
  );
DROP POLICY IF EXISTS audit_logs_manager_read ON public.audit_logs;
DROP POLICY IF EXISTS audit_logs_manager_read ON public.audit_logs;
CREATE POLICY audit_logs_manager_read ON public.audit_logs
  FOR SELECT TO authenticated
  USING (
    public.is_owner()
    OR (
      public.is_manager()
      AND EXISTS (
        SELECT 1 FROM public.profiles p
        WHERE p.id = audit_logs.user_id AND p.provincia_id = public.my_province()
      )
    )
  );
-- -----------------------------------------------------------------------------
-- 11. RLS — COMISSÕES E CONFIGURAÇÃO DE ESCALÕES
-- -----------------------------------------------------------------------------
DROP POLICY IF EXISTS comissao_ciclos_leitura ON public.comissao_ciclos;
DROP POLICY IF EXISTS comissao_ciclos_leitura ON public.comissao_ciclos;
CREATE POLICY comissao_ciclos_leitura ON public.comissao_ciclos
  FOR SELECT TO authenticated
  USING (
    comissao_ciclos.seller_id = auth.uid()
    OR public.is_owner()
    OR EXISTS (
      SELECT 1 FROM public.profiles p
      WHERE p.id = comissao_ciclos.seller_id AND p.provincia_id = public.my_province()
    )
  );
DROP POLICY IF EXISTS escaloes_leitura ON public.comissao_escaloes;
DROP POLICY IF EXISTS escaloes_leitura ON public.comissao_escaloes;
CREATE POLICY escaloes_leitura ON public.comissao_escaloes
  FOR SELECT TO authenticated
  USING (
    public.is_owner()
    OR comissao_escaloes.provincia_id IS NULL
    OR (public.is_manager() AND comissao_escaloes.provincia_id = public.my_province())
  );

-- ===========================================================================
-- 0048_logistica_nacional_de_encomendas.sql  (10 instruções de visibilidade)
-- ===========================================================================

ALTER TABLE public.sequencias_rastreio ENABLE ROW LEVEL SECURITY;
-- ------------------------------------------------------------- 8. RLS
-- O cliente não actualiza a tabela directamente: todas as mudanças passam
-- pela RPC, que valida transição, taxa e autor. Assim não há UPDATE à mão
-- que mude estado, total ou transportadora.
DROP POLICY IF EXISTS orders_update_manager_seller ON public.orders;
DROP POLICY IF EXISTS orders_update_manager_seller ON public.orders;
CREATE POLICY orders_update_manager_seller ON public.orders
  FOR UPDATE TO authenticated
  USING (
    (
      public.can_manage_province(orders.provincia_id)
      OR (public.is_store_seller() AND orders.loja_id = public.minha_loja())
      OR orders.seller_id = auth.uid()
    )
    AND public.can_see_province(orders.provincia_id)
  )
  WITH CHECK (
    (
      public.can_manage_province(orders.provincia_id)
      OR (public.is_store_seller() AND orders.loja_id = public.minha_loja())
      OR orders.seller_id = auth.uid()
    )
    AND public.can_see_province(orders.provincia_id)
  );
-- O histórico público mostra o estado e a hora; notas internas da equipa
-- (publico = false) ficam só para a equipa da província.
DROP POLICY IF EXISTS order_status_history_select ON public.order_status_history;
DROP POLICY IF EXISTS order_status_history_select ON public.order_status_history;
CREATE POLICY order_status_history_select ON public.order_status_history
  FOR SELECT TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.orders o
      WHERE o.id = order_status_history.order_id
        AND public.can_see_province(o.provincia_id)
        AND (
          (
            o.customer_id = auth.uid()
            AND order_status_history.publico
          )
          OR o.seller_id = auth.uid()
          OR public.is_manager()
          OR public.is_store_seller()
        )
    )
  );
DROP POLICY IF EXISTS order_status_history_insert ON public.order_status_history;
DROP POLICY IF EXISTS order_status_history_insert ON public.order_status_history;
CREATE POLICY order_status_history_insert ON public.order_status_history
  FOR INSERT TO authenticated
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.orders o
      WHERE o.id = order_status_history.order_id
        AND (
          public.can_manage_province(o.provincia_id)
          OR (public.is_store_seller() AND o.loja_id = public.minha_loja())
        )
    )
  );

-- ===========================================================================
-- 0049_pagamentos_e_excecoes_provinciais.sql  (12 instruções de visibilidade)
-- ===========================================================================

-- ------------------------------------------------- 14. RLS
ALTER TABLE public.politicas_pagamento_provincia ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.cliente_pagamento_autorizacoes ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.order_payment_proofs ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS pagamento_provincia_select ON public.politicas_pagamento_provincia;
DROP POLICY IF EXISTS pagamento_provincia_select ON public.politicas_pagamento_provincia;
CREATE POLICY pagamento_provincia_select ON public.politicas_pagamento_provincia
  FOR SELECT TO authenticated USING (public.can_see_province(provincia_id));
DROP POLICY IF EXISTS pagamento_autorizacao_select ON public.cliente_pagamento_autorizacoes;
DROP POLICY IF EXISTS pagamento_autorizacao_select ON public.cliente_pagamento_autorizacoes;
CREATE POLICY pagamento_autorizacao_select ON public.cliente_pagamento_autorizacoes
  FOR SELECT TO authenticated
  USING (
    customer_id = auth.uid()
    OR EXISTS (
      SELECT 1 FROM public.profiles p
       WHERE p.id = cliente_pagamento_autorizacoes.customer_id
         AND public.can_manage_province(p.provincia_id)
    )
  );
DROP POLICY IF EXISTS pagamento_comprovativo_select ON public.order_payment_proofs;
DROP POLICY IF EXISTS pagamento_comprovativo_select ON public.order_payment_proofs;
CREATE POLICY pagamento_comprovativo_select ON public.order_payment_proofs
  FOR SELECT TO authenticated
  USING (
    customer_id = auth.uid()
    OR EXISTS (
      SELECT 1 FROM public.orders o
       WHERE o.id = order_payment_proofs.order_id
         AND public.can_manage_province(o.provincia_id)
    )
  );

-- ===========================================================================
-- 0051_central_de_pedidos_rls_e_contagens.sql  (4 instruções de visibilidade)
-- ===========================================================================

-- =============================================================================
--  0051 — CENTRAL DE PEDIDOS: POLÍTICAS EM FALTA E CONTAGENS REAIS
-- =============================================================================
--  PORQUÊ
--  A Central de Pedidos mostrava zero em sítios onde havia registos. Duas
--  causas distintas, ambas reais:
--
--   1. `sequencias_rastreio` (0048) ficou com RLS ligado e **nenhuma**
--      política. Uma tabela nessa situação devolve zero linhas a toda a gente
--      — incluindo à gestão — e o diagnóstico da 0045 assinala-a, com razão.
--      O contador é interno: quem escreve é `gerar_codigo_rastreio()`, que é
--      SECURITY DEFINER. A política que faltava é de leitura, só para o
--      proprietário; escrita directa não existe para ninguém.
--
--   2. Os contadores da Central eram o `length` das listas que o browser
--      recebia, e essas listas têm um limite (60). A partir da 61.ª encomenda
--      o número deixava de ser o da base. Um contador que não vem da base não
--      é um contador: é uma estimativa. `central_resumo()` conta na base, com
--      o RLS do utilizador, e é isso que a página passa a mostrar.
--
--  O QUE NÃO FAZ
--  Não apaga, não move e não reescreve um único registo. Não cria tabelas.
--  Não altera o desenho nem as regras de negócio. Só acrescenta políticas em
--  falta e uma função de leitura.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. `sequencias_rastreio` — a política que faltava
-- -----------------------------------------------------------------------------
-- A tabela guarda `ano → último número` para os códigos INK-ANO-NNNNNN.
-- Ninguém precisa de a ler para trabalhar; o dono precisa de a poder conferir
-- quando um código sai errado. Escrita: só a função SECURITY DEFINER.
ALTER TABLE public.sequencias_rastreio ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS sequencias_rastreio_select_dono ON public.sequencias_rastreio;
DROP POLICY IF EXISTS sequencias_rastreio_select_dono ON public.sequencias_rastreio;
CREATE POLICY sequencias_rastreio_select_dono ON public.sequencias_rastreio
  FOR SELECT TO authenticated
  USING (public.is_owner());

-- ===========================================================================
-- 0055_metodos_pagamento_e_taxa_descritiva.sql  (4 instruções de visibilidade)
-- ===========================================================================

ALTER TABLE public.metodos_pagamento ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS metodos_pagamento_select ON public.metodos_pagamento;
DROP POLICY IF EXISTS metodos_pagamento_select ON public.metodos_pagamento;
CREATE POLICY metodos_pagamento_select ON public.metodos_pagamento
  FOR SELECT TO authenticated
  USING (is_active OR public.is_owner());

-- ===========================================================================
-- 0056_lojas_validacao_stock_caixa_levantamento.sql  (8 instruções de visibilidade)
-- ===========================================================================

ALTER TABLE public.loja_caixa_movimentos ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.loja_caixa_fechos ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS loja_caixa_mov_select ON public.loja_caixa_movimentos;
DROP POLICY IF EXISTS loja_caixa_mov_select ON public.loja_caixa_movimentos;
CREATE POLICY loja_caixa_mov_select ON public.loja_caixa_movimentos
  FOR SELECT TO authenticated
  USING (
    public.can_manage_loja(loja_caixa_movimentos.loja_id)
    OR (public.is_store_seller() AND loja_caixa_movimentos.loja_id = public.minha_loja())
  );
DROP POLICY IF EXISTS loja_caixa_fechos_select ON public.loja_caixa_fechos;
DROP POLICY IF EXISTS loja_caixa_fechos_select ON public.loja_caixa_fechos;
CREATE POLICY loja_caixa_fechos_select ON public.loja_caixa_fechos
  FOR SELECT TO authenticated
  USING (
    public.can_manage_loja(loja_caixa_fechos.loja_id)
    OR (public.is_store_seller() AND loja_caixa_fechos.loja_id = public.minha_loja())
  );

-- ===========================================================================
-- 0058_storage_politicas.sql  (24 instruções de visibilidade)
-- ===========================================================================

-- -----------------------------------------------------------------------------
-- Fotografias de produto: leitura pública, escrita da gestão
-- -----------------------------------------------------------------------------
DROP POLICY IF EXISTS "inuka_product_images_read" ON storage.objects;
DROP POLICY IF EXISTS "inuka_product_images_read" ON storage.objects;
CREATE POLICY "inuka_product_images_read" ON storage.objects
  FOR SELECT TO anon, authenticated
  USING (bucket_id = 'product-images');
DROP POLICY IF EXISTS "inuka_product_images_write" ON storage.objects;
DROP POLICY IF EXISTS "inuka_product_images_write" ON storage.objects;
CREATE POLICY "inuka_product_images_write" ON storage.objects
  FOR ALL TO authenticated
  USING (bucket_id = 'product-images' AND public.is_manager())
  WITH CHECK (bucket_id = 'product-images' AND public.is_manager());
-- -----------------------------------------------------------------------------
-- Avatares: leitura pública, escrita na própria pasta ou pela gestão
-- -----------------------------------------------------------------------------
DROP POLICY IF EXISTS "inuka_avatars_read" ON storage.objects;
DROP POLICY IF EXISTS "inuka_avatars_read" ON storage.objects;
CREATE POLICY "inuka_avatars_read" ON storage.objects
  FOR SELECT TO anon, authenticated
  USING (bucket_id = 'avatars');
DROP POLICY IF EXISTS "inuka_avatars_write" ON storage.objects;
DROP POLICY IF EXISTS "inuka_avatars_write" ON storage.objects;
CREATE POLICY "inuka_avatars_write" ON storage.objects
  FOR ALL TO authenticated
  USING (
    bucket_id = 'avatars'
    AND ((storage.foldername(name))[1] = auth.uid()::text OR public.is_manager())
  )
  WITH CHECK (
    bucket_id = 'avatars'
    AND ((storage.foldername(name))[1] = auth.uid()::text OR public.is_manager())
  );
-- -----------------------------------------------------------------------------
-- Anexos de publicações: leitura pública, escrita da gestão
-- -----------------------------------------------------------------------------
DROP POLICY IF EXISTS "inuka_post_attachments_read" ON storage.objects;
DROP POLICY IF EXISTS "inuka_post_attachments_read" ON storage.objects;
CREATE POLICY "inuka_post_attachments_read" ON storage.objects
  FOR SELECT TO anon, authenticated
  USING (bucket_id = 'post-attachments');
DROP POLICY IF EXISTS "inuka_post_attachments_write" ON storage.objects;
DROP POLICY IF EXISTS "inuka_post_attachments_write" ON storage.objects;
CREATE POLICY "inuka_post_attachments_write" ON storage.objects
  FOR ALL TO authenticated
  USING (bucket_id = 'post-attachments' AND public.is_manager())
  WITH CHECK (bucket_id = 'post-attachments' AND public.is_manager());
-- -----------------------------------------------------------------------------
-- Anexos de conversa: só membros da conversa indicada na pasta
-- -----------------------------------------------------------------------------
DROP POLICY IF EXISTS "inuka_msg_attachments_read" ON storage.objects;
DROP POLICY IF EXISTS "inuka_msg_attachments_read" ON storage.objects;
CREATE POLICY "inuka_msg_attachments_read" ON storage.objects
  FOR SELECT TO authenticated
  USING (
    bucket_id = 'message-attachments'
    AND (
      public.is_manager()
      OR public.is_conversation_member(((storage.foldername(name))[1])::uuid)
    )
  );
DROP POLICY IF EXISTS "inuka_msg_attachments_write" ON storage.objects;
DROP POLICY IF EXISTS "inuka_msg_attachments_write" ON storage.objects;
CREATE POLICY "inuka_msg_attachments_write" ON storage.objects
  FOR INSERT TO authenticated
  WITH CHECK (
    bucket_id = 'message-attachments'
    AND public.is_conversation_member(((storage.foldername(name))[1])::uuid)
  );

-- ===========================================================================
-- 0059_estatisticas_visitas.sql  (1 instruções de visibilidade)
-- ===========================================================================

-- -----------------------------------------------------------------------------
-- Segurança: ninguém entra por PostgREST directo. A tabela fica com RLS ligada
-- e sem políticas (nem `anon` nem `authenticated` vêem uma única linha) e os
-- privilégios de tabela são retirados. A `service_role` continua a poder ler e
-- escrever (bypass de RLS) para as funções e para o servidor Next.
-- -----------------------------------------------------------------------------
ALTER TABLE public.site_visits ENABLE ROW LEVEL SECURITY;

-- ===========================================================================
-- 0060_kits_revenda_inuka_2027.sql  (8 instruções de visibilidade)
-- ===========================================================================

-- -----------------------------------------------------------------------------
-- 7. RLS — CUSTOS INTERNOS NUNCA LEGÍVEIS PELO REVENDEDOR
-- -----------------------------------------------------------------------------
ALTER TABLE public.revenda_kits ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.revenda_kit_componentes ENABLE ROW LEVEL SECURITY;
DROP POLICY IF EXISTS revenda_kits_gestao_select ON public.revenda_kits;
DROP POLICY IF EXISTS revenda_kits_gestao_select ON public.revenda_kits;
CREATE POLICY revenda_kits_gestao_select ON public.revenda_kits
  FOR SELECT TO authenticated
  USING (public.is_manager());
DROP POLICY IF EXISTS revenda_kit_componentes_gestao_select ON public.revenda_kit_componentes;
DROP POLICY IF EXISTS revenda_kit_componentes_gestao_select ON public.revenda_kit_componentes;
CREATE POLICY revenda_kit_componentes_gestao_select ON public.revenda_kit_componentes
  FOR SELECT TO authenticated
  USING (public.is_manager());

-- ===========================================================================
-- 0045 — DIAGNÓSTICO DE VISIBILIDADE (função de leitura, para a gestão)
-- ===========================================================================

-- =============================================================================
--  0045 — DIAGNÓSTICO DE VISIBILIDADE
-- =============================================================================
--  PORQUÊ
--  Uma tabela com RLS ligado e sem políticas devolve zero linhas a toda a
--  gente. Na interface isso é indistinguível de «não há dados»: a lista de
--  pedidos de revendedor apareceu a zero durante dias, com o pedido lá dentro.
--  Os dados nunca se perderam — estavam escondidos.
--
--  Esta função dá à gestão uma forma de saber, sem sair da aplicação, se há
--  alguma tabela nessa situação.
--
--  O QUE FAZ
--  Lista as tabelas com RLS ligado, quantas linhas têm de facto e quantas
--  políticas têm. `sem_politica` é a lista de alarme: tem linhas e não tem
--  política nenhuma, ou seja, ninguém a vê (só a `service_role`).
--
--  É só de leitura: não escreve, não apaga, não altera nada.
--
--  COMO APLICAR
--  SQL Editor do Supabase, colar este ficheiro. Se o RLS estiver partido,
--  correr primeiro `supabase/REPARAR_RLS.sql`.
-- =============================================================================

CREATE OR REPLACE FUNCTION public.diagnostico_rls()
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_linhas   jsonb := '[]'::jsonb;
  v_alarme   jsonb := '[]'::jsonb;
  v_total    int   := 0;
  v_r        record;
  v_n        bigint;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão pode ver o diagnóstico de visibilidade.';
  END IF;

  FOR v_r IN
    SELECT c.relname AS tabela
    FROM pg_class c
    JOIN pg_namespace n ON n.oid = c.relnamespace
    WHERE n.nspname = 'public'
      AND c.relkind = 'r'
      AND c.relrowsecurity
      -- Tabelas trancadas de propósito: só a `service_role` e as funções
      -- SECURITY DEFINER lhes chegam. Não são alarme, são o desenho.
      --   · referencia_contadores — contadores de numeração (RV-…, EMP-…);
      --     a gestão recebe 403 e está certo ser assim.
      AND c.relname <> 'referencia_contadores'
    ORDER BY c.relname
  LOOP
    v_total := v_total + 1;

    -- A função é SECURITY DEFINER e corre como dona das tabelas, por isso vê
    -- as linhas todas: é a contagem real, não a que o RLS deixa passar.
    EXECUTE format('SELECT count(*) FROM public.%I', v_r.tabela) INTO v_n;

    v_linhas := v_linhas || jsonb_build_array(
      jsonb_build_object(
        'tabela',   v_r.tabela,
        'linhas',   v_n,
        'politicas', (
          SELECT count(*)::int
          FROM pg_policies p
          WHERE p.schemaname = 'public' AND p.tablename = v_r.tabela
        )
      )
    );

    -- Tem dados e não tem política: está tudo escondido.
    IF v_n > 0 AND NOT EXISTS (
      SELECT 1 FROM pg_policies p
      WHERE p.schemaname = 'public' AND p.tablename = v_r.tabela
    ) THEN
      v_alarme := v_alarme || jsonb_build_array(
        jsonb_build_object('tabela', v_r.tabela, 'linhas', v_n)
      );
    END IF;
  END LOOP;

  RETURN jsonb_build_object(
    'tabelas_com_rls',  v_total,
    'tabelas',          v_linhas,
    'sem_politica',     v_alarme,
    'ocultas',          jsonb_array_length(v_alarme),
    'verificado_em',    now()
  );
END;
$$;

REVOKE ALL ON FUNCTION public.diagnostico_rls() FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.diagnostico_rls() TO authenticated;

COMMENT ON FUNCTION public.diagnostico_rls() IS
  'Tabelas com RLS, linhas reais e nº de políticas. sem_politica = tem dados e ninguém as vê.';
