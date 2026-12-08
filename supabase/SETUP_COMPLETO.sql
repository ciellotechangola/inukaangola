-- =============================================================================
--  INUKA ANGOLA — BASE DE DADOS COMPLETA (SUPABASE)
-- =============================================================================
--  COMO USAR
--  1. Abra o Supabase -> SQL Editor -> New query
--  2. Cole TODO este ficheiro
--  3. Clique em RUN
--
--  É idempotente: pode voltar a executar sem apagar dados.
--
--  DEPOIS DE EXECUTAR, crie o primeiro gestor:
--     SELECT public.promote_to_manager('+244 9xx xxx xxx');
--  (o utilizador tem de já estar registado na app)
--
--  CONTEÚDO
--    PARTE 1  ESQUEMA
--    PARTE 2  ROW LEVEL SECURITY
--    PARTE 3  LÓGICA DE NEGÓCIO + REALTIME
--    PARTE 4  DESIGNER (ESTÚDIO DE DESIGN)
--    PARTE 5  GESTÃO MULTIPROVINCIAL
--    PARTE 6  IDENTIDADE E GESTÃO DE COLABORADORES
--    PARTE 7  CONTEÚDOS PUBLICADOS E FORMAÇÃO
--    PARTE 8  TAXA DE COMISSÃO, PEDIDOS E REVENDEDORES
--    PARTE 9  RESERVA DE CLIENTES E COMPRAS DO CLIENTE
--    PARTE 10  TAXA DE ENTREGA
--    PARTE 11  CHAT: CLIENTE FALA COM A GESTÃO, GRUPOS SÓ DA EQUIPA
--    PARTE 12  DISPONIBILIDADE VISÍVEL A QUEM NÃO TEM CONTA
--    PARTE 13  PERFIS: VENDEDOR DE LOJA, ELIMINAÇÃO DE PRODUTOS E FEED
--    PARTE 14  ELIMINAR PRODUTO COM O HISTÓRICO (MODO FORÇADO)
--    PARTE 15  PROMOÇÕES POR PROVÍNCIA, COMISSÕES E LEVANTAMENTOS
--    PARTE 16  ELIMINAR COLABORADOR E AS SUAS VENDAS
--    PARTE 17  O CLIENTE DA VENDA ENTRA SOZINHO NA CARTEIRA
--    PARTE 18  TAREFAS, GESTOR RESPONSÁVEL E CORRECÇÃO DE VENDAS
--    PARTE 19  FEED CLIENTES: COMUNICADOS SÓ PARA A EQUIPA
--    PARTE 20  A GESTÃO REGISTA VENDAS, COM OU SEM COLABORADOR
--    PARTE 21  DESPESAS E INVESTIMENTO: A COMISSÃO PAGA A EMPRESA
--    PARTE 22  ACTIVO DA PROVÍNCIA: O QUE SOBRA DEPOIS DAS DESPESAS
--    PARTE 23  SALDO CONTABILÍSTICO (META DO GESTOR) E VISÃO DA EMPRESA
--    PARTE 24  PAINEL FINANCEIRO: OS OITO INDICADORES NAS MÃOS DO GESTOR
--    PARTE 25  LOJAS: CÓDIGO, NOME, PROVÍNCIA E GERENTE EM CADA FLUXO
--    PARTE 26  REVENDEDOR: PREÇO DE GROSSO, PEDIDOS E CANDIDATURAS
--    PARTE 27  CANDIDATURA A REVENDEDOR: DETALHE, RESPOSTA E ANTI-DUPLICADO
--    PARTE 28  21 PROVÍNCIAS: ICOLO E BENGO, CUANDO E MOXICO LESTE
--    PARTE 29  REDE DE VENDEDORES: VISÃO DA GESTÃO E FICHA PROFISSIONAL
--    PARTE 30  REVENDEDORES: GRUPOS, MENSAGENS E O MESMO FEED INUKA
--    PARTE 31  CATÁLOGO DE GROSSO PRÓPRIO E MÍNIMO DE PRODUTOS POR PEDIDO
--    PARTE 32  PREÇO DE GROSSO POR REDUÇÃO ABSOLUTA E TABELA DE LUCRO
--    PARTE 33  PREÇO DE REVENDA OFICIAL (TABELA 2026)
--    PARTE 34  SITUAÇÃO DA VENDA: PENDENTE → PAGO, HISTÓRICO E SALDOS
--    PARTE 35  GROSSO POR UNIDADES E CATÁLOGO PELO ÚLTIMO SUBMETIDO
--    PARTE 36  CONVERSAS DE PEDIDO, CONTADORES E ESTADO DE LEITURA
--    PARTE 37  APOIO INUKA BUSINESS — O NOME DA GESTÃO POR PROVÍNCIA
--    PARTE 38  ÁREA DO COLABORADOR: DINHEIRO À FRENTE, ELEGIBILIDADE E PRÉMIOS
--    PARTE 39  PRÉMIOS NO FEED: FEED INUKA E FEED CLIENTES
--    PARTE 40  PREÇO NEGOCIADO NA VENDA (SÓ A GESTÃO)
--    PARTE 41  PREÇO EDITÁVEL POR QUEM VENDE
--
--  Gerado por supabase/build-setup.mjs — não editar à mão.
--  A fonte são os ficheiros em supabase/migrations/.
-- =============================================================================


-- ###########################################################################
-- ##  PARTE 1 de 41 — ESQUEMA
-- ###########################################################################

-- =============================================================================
-- INUKA ANGOLA — MIGRAÇÃO 1/3 : ESQUEMA
-- Extensões, tipos, funções de segurança, tabelas, índices e triggers base.
-- Executar primeiro.
-- =============================================================================

CREATE EXTENSION IF NOT EXISTS pgcrypto;

-- -----------------------------------------------------------------------------
-- 1. TIPOS
-- -----------------------------------------------------------------------------
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'user_role') THEN
    CREATE TYPE public.user_role AS ENUM ('visitor', 'customer', 'seller', 'manager');
  END IF;

  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'order_status') THEN
    CREATE TYPE public.order_status AS ENUM (
      'pending', 'confirmed', 'preparing', 'ready_pickup', 'in_delivery', 'completed', 'cancelled'
    );
  END IF;

  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'reservation_status') THEN
    CREATE TYPE public.reservation_status AS ENUM ('active', 'expired', 'confirmed', 'cancelled');
  END IF;

  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'payment_status') THEN
    CREATE TYPE public.payment_status AS ENUM ('pending', 'partial', 'paid', 'refunded');
  END IF;

  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'discount_request_status') THEN
    CREATE TYPE public.discount_request_status AS ENUM ('pending', 'approved', 'rejected', 'cancelled');
  END IF;

  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'sync_operation_status') THEN
    CREATE TYPE public.sync_operation_status AS ENUM ('pending', 'synced', 'failed', 'conflict');
  END IF;

  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'post_audience') THEN
    CREATE TYPE public.post_audience AS ENUM ('all', 'sellers', 'customers', 'managers', 'group');
  END IF;
END $$;

-- -----------------------------------------------------------------------------
-- 2. TABELAS
-- -----------------------------------------------------------------------------

-- 2.1 Perfis
CREATE TABLE IF NOT EXISTS public.profiles (
  id          uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  role        public.user_role NOT NULL DEFAULT 'customer',
  full_name   text NOT NULL,
  phone       text UNIQUE,
  email       text,
  neighborhood text,
  avatar_url  text,
  is_active   boolean NOT NULL DEFAULT true,
  created_at  timestamptz NOT NULL DEFAULT now(),
  updated_at  timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT profiles_phone_format CHECK (phone IS NULL OR phone ~ '^\+[0-9]{7,15}$'),
  CONSTRAINT profiles_full_name_not_empty CHECK (length(btrim(full_name)) > 0)
);

CREATE TABLE IF NOT EXISTS public.user_roles (
  user_id     uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  role        public.user_role NOT NULL DEFAULT 'customer',
  assigned_by uuid REFERENCES auth.users(id),
  assigned_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.seller_profiles (
  id              uuid PRIMARY KEY REFERENCES public.profiles(id) ON DELETE CASCADE,
  code            text UNIQUE,
  region          text,
  commission_rate numeric(5,4) NOT NULL DEFAULT 0 CHECK (commission_rate >= 0 AND commission_rate <= 1),
  manager_id      uuid REFERENCES public.profiles(id),
  created_at      timestamptz NOT NULL DEFAULT now(),
  updated_at      timestamptz NOT NULL DEFAULT now()
);

-- 2.2 Catálogo
CREATE TABLE IF NOT EXISTS public.categories (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name        text NOT NULL UNIQUE,
  slug        text NOT NULL UNIQUE,
  description text,
  image_url   text,
  sort_order  int NOT NULL DEFAULT 0,
  is_active   boolean NOT NULL DEFAULT true,
  created_at  timestamptz NOT NULL DEFAULT now(),
  updated_at  timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.products (
  id                uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  sku               text UNIQUE,
  name              text NOT NULL,
  category_id       uuid REFERENCES public.categories(id) ON DELETE SET NULL,
  description       text,
  official_price    numeric(12,2) NOT NULL CHECK (official_price >= 0),
  promotional_price numeric(12,2) CHECK (promotional_price IS NULL OR promotional_price >= 0),
  is_active         boolean NOT NULL DEFAULT true,
  is_featured       boolean NOT NULL DEFAULT false,
  is_bestseller     boolean NOT NULL DEFAULT false,
  is_new            boolean NOT NULL DEFAULT false,
  commercial_info   jsonb NOT NULL DEFAULT '{}'::jsonb,
  -- SET NULL: o produto é um registo de negócio e tem de sobreviver à
  -- remoção da conta que o criou (caso contrário a conta nunca pode ser apagada).
  created_by        uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  updated_by        uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at        timestamptz NOT NULL DEFAULT now(),
  updated_at        timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT products_name_not_empty CHECK (length(btrim(name)) > 0),
  CONSTRAINT products_promo_lte_official CHECK (
    promotional_price IS NULL OR promotional_price <= official_price
  )
);

CREATE TABLE IF NOT EXISTS public.product_images (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  product_id   uuid NOT NULL REFERENCES public.products(id) ON DELETE CASCADE,
  storage_path text NOT NULL,
  url          text,
  sort_order   int NOT NULL DEFAULT 0,
  is_primary   boolean NOT NULL DEFAULT false,
  created_at   timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.inventory (
  id                  uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  product_id          uuid NOT NULL UNIQUE REFERENCES public.products(id) ON DELETE CASCADE,
  quantity            int NOT NULL DEFAULT 0 CHECK (quantity >= 0),
  reserved_quantity   int NOT NULL DEFAULT 0 CHECK (reserved_quantity >= 0),
  low_stock_threshold int NOT NULL DEFAULT 5 CHECK (low_stock_threshold >= 0),
  warehouse_location  text,
  updated_at          timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT inventory_reserved_lte_quantity CHECK (reserved_quantity <= quantity)
);

CREATE TABLE IF NOT EXISTS public.inventory_movements (
  id                uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  product_id        uuid NOT NULL REFERENCES public.products(id) ON DELETE CASCADE,
  type              text NOT NULL CHECK (type IN ('in', 'out', 'adjustment', 'return', 'correction', 'reservation', 'release')),
  quantity          int NOT NULL,
  previous_quantity int NOT NULL,
  new_quantity      int NOT NULL,
  reference         text,
  notes             text,
  -- SET NULL: o movimento de stock é histórico e não pode bloquear
  -- a remoção da conta de quem o registou.
  created_by        uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at        timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.seller_products (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  seller_id        uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  product_id       uuid NOT NULL REFERENCES public.products(id) ON DELETE CASCADE,
  authorized_price numeric(12,2),
  is_active        boolean NOT NULL DEFAULT true,
  created_at       timestamptz NOT NULL DEFAULT now(),
  UNIQUE (seller_id, product_id)
);

-- 2.3 Cliente
CREATE TABLE IF NOT EXISTS public.favorites (
  id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id    uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  product_id uuid NOT NULL REFERENCES public.products(id) ON DELETE CASCADE,
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (user_id, product_id)
);

CREATE TABLE IF NOT EXISTS public.carts (
  id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id    uuid NOT NULL UNIQUE REFERENCES auth.users(id) ON DELETE CASCADE,
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.cart_items (
  id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  cart_id    uuid NOT NULL REFERENCES public.carts(id) ON DELETE CASCADE,
  product_id uuid NOT NULL REFERENCES public.products(id) ON DELETE CASCADE,
  quantity   int NOT NULL CHECK (quantity > 0),
  unit_price numeric(12,2) NOT NULL CHECK (unit_price >= 0),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (cart_id, product_id)
);

-- 2.4 Encomendas
CREATE TABLE IF NOT EXISTS public.orders (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  reference        text NOT NULL UNIQUE,
  client_ref       text,
  customer_id      uuid NOT NULL REFERENCES auth.users(id),
  seller_id        uuid REFERENCES public.profiles(id),
  status           public.order_status NOT NULL DEFAULT 'pending',
  total_amount     numeric(12,2) NOT NULL DEFAULT 0 CHECK (total_amount >= 0),
  delivery_method  text NOT NULL DEFAULT 'pickup' CHECK (delivery_method IN ('pickup', 'delivery')),
  delivery_address text,
  contact_phone    text,
  notes            text,
  payment_status   public.payment_status NOT NULL DEFAULT 'pending',
  created_at       timestamptz NOT NULL DEFAULT now(),
  updated_at       timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.order_items (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  order_id    uuid NOT NULL REFERENCES public.orders(id) ON DELETE CASCADE,
  product_id  uuid NOT NULL REFERENCES public.products(id),
  quantity    int NOT NULL CHECK (quantity > 0),
  unit_price  numeric(12,2) NOT NULL CHECK (unit_price >= 0),
  total_price numeric(12,2) NOT NULL CHECK (total_price >= 0),
  created_at  timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.order_status_history (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  order_id        uuid NOT NULL REFERENCES public.orders(id) ON DELETE CASCADE,
  status          public.order_status NOT NULL,
  previous_status public.order_status,
  changed_by      uuid REFERENCES auth.users(id),
  notes           text,
  created_at      timestamptz NOT NULL DEFAULT now()
);

-- 2.5 Reservas
CREATE TABLE IF NOT EXISTS public.reservations (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  customer_id uuid NOT NULL REFERENCES auth.users(id),
  seller_id   uuid REFERENCES public.profiles(id),
  status      public.reservation_status NOT NULL DEFAULT 'active',
  expires_at  timestamptz,
  notes       text,
  created_at  timestamptz NOT NULL DEFAULT now(),
  updated_at  timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.reservation_items (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  reservation_id uuid NOT NULL REFERENCES public.reservations(id) ON DELETE CASCADE,
  product_id     uuid NOT NULL REFERENCES public.products(id),
  quantity       int NOT NULL CHECK (quantity > 0),
  unit_price     numeric(12,2) NOT NULL CHECK (unit_price >= 0),
  created_at     timestamptz NOT NULL DEFAULT now()
);

-- 2.6 Vendas
CREATE TABLE IF NOT EXISTS public.sales (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  reference      text NOT NULL UNIQUE,
  client_ref     text,
  seller_id      uuid NOT NULL REFERENCES public.profiles(id),
  customer_id    uuid REFERENCES auth.users(id),
  order_id       uuid REFERENCES public.orders(id) ON DELETE SET NULL,
  total_amount   numeric(12,2) NOT NULL DEFAULT 0 CHECK (total_amount >= 0),
  payment_status public.payment_status NOT NULL DEFAULT 'pending',
  payment_method text,
  notes          text,
  is_offline     boolean NOT NULL DEFAULT false,
  sync_status    public.sync_operation_status NOT NULL DEFAULT 'synced',
  created_at     timestamptz NOT NULL DEFAULT now(),
  updated_at     timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.sale_items (
  id               uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  sale_id          uuid NOT NULL REFERENCES public.sales(id) ON DELETE CASCADE,
  product_id       uuid NOT NULL REFERENCES public.products(id),
  quantity         int NOT NULL CHECK (quantity > 0),
  unit_price       numeric(12,2) NOT NULL CHECK (unit_price >= 0),
  total_price      numeric(12,2) NOT NULL CHECK (total_price >= 0),
  product_snapshot jsonb NOT NULL DEFAULT '{}'::jsonb,
  created_at       timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.seller_customers (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  seller_id   uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  customer_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  assigned_by uuid REFERENCES auth.users(id),
  assigned_at timestamptz NOT NULL DEFAULT now(),
  is_active   boolean NOT NULL DEFAULT true,
  UNIQUE (seller_id, customer_id)
);

CREATE TABLE IF NOT EXISTS public.discount_requests (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  customer_id     uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  seller_id       uuid REFERENCES public.profiles(id),
  product_id      uuid NOT NULL REFERENCES public.products(id),
  official_price  numeric(12,2) NOT NULL CHECK (official_price >= 0),
  requested_price numeric(12,2) NOT NULL CHECK (requested_price >= 0),
  justification   text,
  status          public.discount_request_status NOT NULL DEFAULT 'pending',
  decided_by      uuid REFERENCES auth.users(id),
  decided_at      timestamptz,
  final_price     numeric(12,2),
  created_at      timestamptz NOT NULL DEFAULT now(),
  updated_at      timestamptz NOT NULL DEFAULT now()
);

-- 2.7 Comunicação
CREATE TABLE IF NOT EXISTS public.conversations (
  id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  type       text NOT NULL DEFAULT 'direct' CHECK (type IN ('direct', 'group', 'support')),
  title      text,
  created_by uuid REFERENCES auth.users(id),
  created_at timestamptz NOT NULL DEFAULT now(),
  updated_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.conversation_members (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  conversation_id uuid NOT NULL REFERENCES public.conversations(id) ON DELETE CASCADE,
  user_id         uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  role            text NOT NULL DEFAULT 'member' CHECK (role IN ('admin', 'member')),
  joined_at       timestamptz NOT NULL DEFAULT now(),
  last_read_at    timestamptz,
  UNIQUE (conversation_id, user_id)
);

CREATE TABLE IF NOT EXISTS public.messages (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  conversation_id uuid NOT NULL REFERENCES public.conversations(id) ON DELETE CASCADE,
  sender_id       uuid NOT NULL REFERENCES auth.users(id),
  content         text,
  reply_to        uuid REFERENCES public.messages(id) ON DELETE SET NULL,
  is_edited       boolean NOT NULL DEFAULT false,
  created_at      timestamptz NOT NULL DEFAULT now(),
  updated_at      timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT messages_content_or_attachment CHECK (content IS NULL OR length(btrim(content)) > 0)
);

CREATE TABLE IF NOT EXISTS public.message_attachments (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  message_id   uuid NOT NULL REFERENCES public.messages(id) ON DELETE CASCADE,
  storage_path text NOT NULL,
  file_name    text NOT NULL,
  file_type    text NOT NULL,
  file_size    int NOT NULL CHECK (file_size > 0 AND file_size <= 20971520),
  url          text,
  created_at   timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.groups (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  conversation_id uuid NOT NULL UNIQUE REFERENCES public.conversations(id) ON DELETE CASCADE,
  name            text NOT NULL,
  description     text,
  is_private      boolean NOT NULL DEFAULT true,
  created_by      uuid REFERENCES auth.users(id),
  created_at      timestamptz NOT NULL DEFAULT now(),
  updated_at      timestamptz NOT NULL DEFAULT now()
);

-- 2.8 INUKA Connect
CREATE TABLE IF NOT EXISTS public.posts (
  id             uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  author_id      uuid NOT NULL REFERENCES auth.users(id),
  title          text NOT NULL,
  content        text NOT NULL,
  audience       public.post_audience NOT NULL DEFAULT 'all',
  group_id       uuid REFERENCES public.groups(id) ON DELETE SET NULL,
  is_pinned      boolean NOT NULL DEFAULT false,
  is_urgent      boolean NOT NULL DEFAULT false,
  allow_comments boolean NOT NULL DEFAULT false,
  created_at     timestamptz NOT NULL DEFAULT now(),
  updated_at     timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.post_attachments (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  post_id      uuid NOT NULL REFERENCES public.posts(id) ON DELETE CASCADE,
  storage_path text NOT NULL,
  file_name    text NOT NULL,
  file_type    text NOT NULL,
  url          text,
  created_at   timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.post_reads (
  id      uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  post_id uuid NOT NULL REFERENCES public.posts(id) ON DELETE CASCADE,
  user_id uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  read_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (post_id, user_id)
);

CREATE TABLE IF NOT EXISTS public.post_comments (
  id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  post_id    uuid NOT NULL REFERENCES public.posts(id) ON DELETE CASCADE,
  author_id  uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  content    text NOT NULL,
  created_at timestamptz NOT NULL DEFAULT now()
);

-- 2.9 Sistema
CREATE TABLE IF NOT EXISTS public.notifications (
  id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id    uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  type       text NOT NULL,
  title      text NOT NULL,
  body       text NOT NULL,
  data       jsonb NOT NULL DEFAULT '{}'::jsonb,
  is_read    boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.sync_operations (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id       uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  local_id      uuid NOT NULL,
  entity        text NOT NULL,
  operation     text NOT NULL CHECK (operation IN ('create', 'update', 'delete')),
  payload       jsonb NOT NULL DEFAULT '{}'::jsonb,
  status        public.sync_operation_status NOT NULL DEFAULT 'pending',
  attempts      int NOT NULL DEFAULT 0,
  error_message text,
  created_at    timestamptz NOT NULL DEFAULT now(),
  updated_at    timestamptz NOT NULL DEFAULT now(),
  UNIQUE (user_id, local_id, entity)
);

CREATE TABLE IF NOT EXISTS public.audit_logs (
  id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  user_id    uuid REFERENCES auth.users(id),
  action     text NOT NULL,
  entity     text NOT NULL,
  entity_id  uuid,
  old_data   jsonb,
  new_data   jsonb,
  ip_address inet,
  user_agent text,
  created_at timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.platform_settings (
  key        text PRIMARY KEY,
  value      jsonb NOT NULL,
  updated_by uuid REFERENCES auth.users(id),
  updated_at timestamptz NOT NULL DEFAULT now()
);

INSERT INTO public.platform_settings (key, value)
VALUES
  ('max_discount_percent', '{"value": 20}'::jsonb),
  ('reservation_expiry_hours', '{"value": 48}'::jsonb),
  ('low_stock_threshold', '{"value": 5}'::jsonb)
ON CONFLICT (key) DO NOTHING;

-- -----------------------------------------------------------------------------
-- 3. FUNÇÕES DE SEGURANÇA
-- SECURITY DEFINER + search_path fixo: lêem a tabela profiles ignorando RLS,
-- evitando recursão infinita nas políticas.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.current_user_role()
RETURNS public.user_role
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT COALESCE(
    (SELECT p.role FROM public.profiles p WHERE p.id = auth.uid()),
    'visitor'::public.user_role
  );
$$;

CREATE OR REPLACE FUNCTION public.is_authenticated()
RETURNS boolean
LANGUAGE sql
STABLE
SET search_path = public, auth, pg_temp
AS $$
  SELECT auth.uid() IS NOT NULL;
$$;

CREATE OR REPLACE FUNCTION public.is_manager()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT public.current_user_role() = 'manager'::public.user_role;
$$;

CREATE OR REPLACE FUNCTION public.is_seller()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT public.current_user_role() IN ('seller'::public.user_role, 'manager'::public.user_role);
$$;

CREATE OR REPLACE FUNCTION public.is_customer()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT public.current_user_role() IN ('customer'::public.user_role, 'manager'::public.user_role);
$$;

-- Verifica se o utilizador atual é membro de uma conversa
CREATE OR REPLACE FUNCTION public.is_conversation_member(p_conversation_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.conversation_members cm
    WHERE cm.conversation_id = p_conversation_id
      AND cm.user_id = auth.uid()
  );
$$;

-- Verifica se o utilizador atual é o vendedor responsável por um cliente
CREATE OR REPLACE FUNCTION public.is_my_customer(p_customer_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT EXISTS (
    SELECT 1 FROM public.seller_customers sc
    WHERE sc.customer_id = p_customer_id
      AND sc.seller_id = auth.uid()
      AND sc.is_active = true
  );
$$;

-- Normalização de telefone angolano: 9xx xxx xxx -> +2449xxxxxxxx
CREATE OR REPLACE FUNCTION public.normalize_phone(p_phone text)
RETURNS text
LANGUAGE plpgsql
IMMUTABLE
AS $$
DECLARE
  v_clean text;
BEGIN
  IF p_phone IS NULL THEN
    RETURN NULL;
  END IF;

  v_clean := regexp_replace(p_phone, '[^0-9+]', '', 'g');

  IF v_clean = '' THEN
    RETURN NULL;
  END IF;

  -- Remove zeros à esquerda (ex.: 00244...)
  v_clean := regexp_replace(v_clean, '^00', '+', '');

  IF left(v_clean, 1) <> '+' THEN
    v_clean := '+244' || v_clean;
  END IF;

  -- Angola: +244 seguido de 9 dígitos
  IF v_clean !~ '^\+244[0-9]{9}$' THEN
    RETURN NULL;
  END IF;

  RETURN v_clean;
END;
$$;

-- -----------------------------------------------------------------------------
-- 4. ÍNDICES
-- -----------------------------------------------------------------------------
CREATE INDEX IF NOT EXISTS idx_products_category     ON public.products(category_id);
CREATE INDEX IF NOT EXISTS idx_products_active       ON public.products(is_active) WHERE is_active = true;
CREATE INDEX IF NOT EXISTS idx_products_featured     ON public.products(is_featured) WHERE is_featured = true;
CREATE INDEX IF NOT EXISTS idx_products_name_trgm    ON public.products(lower(name));
CREATE INDEX IF NOT EXISTS idx_product_images_prod   ON public.product_images(product_id, sort_order);
CREATE INDEX IF NOT EXISTS idx_orders_customer       ON public.orders(customer_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_orders_seller         ON public.orders(seller_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_orders_status         ON public.orders(status);
CREATE UNIQUE INDEX IF NOT EXISTS uq_orders_client_ref ON public.orders(customer_id, client_ref) WHERE client_ref IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_order_items_order     ON public.order_items(order_id);
CREATE INDEX IF NOT EXISTS idx_sales_seller          ON public.sales(seller_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_sales_customer        ON public.sales(customer_id);
CREATE UNIQUE INDEX IF NOT EXISTS uq_sales_client_ref ON public.sales(seller_id, client_ref) WHERE client_ref IS NOT NULL;
CREATE INDEX IF NOT EXISTS idx_sale_items_sale       ON public.sale_items(sale_id);
CREATE INDEX IF NOT EXISTS idx_seller_customers_s    ON public.seller_customers(seller_id) WHERE is_active = true;
CREATE INDEX IF NOT EXISTS idx_seller_customers_c    ON public.seller_customers(customer_id);
CREATE INDEX IF NOT EXISTS idx_reservations_customer ON public.reservations(customer_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_reservations_expires  ON public.reservations(expires_at) WHERE status = 'active';
CREATE INDEX IF NOT EXISTS idx_discount_customer     ON public.discount_requests(customer_id);
CREATE INDEX IF NOT EXISTS idx_discount_status       ON public.discount_requests(status) WHERE status = 'pending';
CREATE INDEX IF NOT EXISTS idx_conv_members_user     ON public.conversation_members(user_id);
CREATE INDEX IF NOT EXISTS idx_conv_members_conv     ON public.conversation_members(conversation_id);
CREATE INDEX IF NOT EXISTS idx_messages_conv         ON public.messages(conversation_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_attachments_message   ON public.message_attachments(message_id);
CREATE INDEX IF NOT EXISTS idx_posts_audience        ON public.posts(audience, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_notifications_user    ON public.notifications(user_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_notifications_unread  ON public.notifications(user_id) WHERE is_read = false;
CREATE INDEX IF NOT EXISTS idx_sync_pending          ON public.sync_operations(user_id, status);
CREATE INDEX IF NOT EXISTS idx_audit_entity          ON public.audit_logs(entity, entity_id, created_at DESC);

-- -----------------------------------------------------------------------------
-- 5. TRIGGERS
-- -----------------------------------------------------------------------------

-- 5.1 updated_at automático
CREATE OR REPLACE FUNCTION public.set_updated_at()
RETURNS trigger
LANGUAGE plpgsql
AS $$
BEGIN
  NEW.updated_at := now();
  RETURN NEW;
END;
$$;

DO $$
DECLARE
  t text;
  tabelas text[] := ARRAY[
    'profiles', 'seller_profiles', 'categories', 'products', 'carts', 'cart_items',
    'orders', 'reservations', 'sales', 'discount_requests', 'conversations',
    'messages', 'groups', 'posts', 'sync_operations'
  ];
BEGIN
  FOREACH t IN ARRAY tabelas LOOP
    EXECUTE format('DROP TRIGGER IF EXISTS trg_set_updated_at ON public.%I', t);
    EXECUTE format(
      'CREATE TRIGGER trg_set_updated_at BEFORE UPDATE ON public.%I
       FOR EACH ROW EXECUTE FUNCTION public.set_updated_at()', t
    );
  END LOOP;
END $$;

-- 5.2 Auditoria genérica
-- Resolve a chave primária de forma genérica: a maioria das tabelas usa "id",
-- mas user_roles usa "user_id". Nunca falha por coluna inexistente.
CREATE OR REPLACE FUNCTION public.safe_uuid(p_value text)
RETURNS uuid
LANGUAGE plpgsql
IMMUTABLE
AS $$
BEGIN
  IF p_value IS NULL OR p_value !~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$' THEN
    RETURN NULL;
  END IF;
  RETURN p_value::uuid;
EXCEPTION WHEN OTHERS THEN
  RETURN NULL;
END;
$$;

CREATE OR REPLACE FUNCTION public.log_audit()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_new  jsonb;
  v_old  jsonb;
  v_id   uuid;
BEGIN
  v_new := CASE WHEN TG_OP <> 'DELETE' THEN to_jsonb(NEW) END;
  v_old := CASE WHEN TG_OP <> 'INSERT' THEN to_jsonb(OLD) END;

  v_id := COALESCE(
    public.safe_uuid(v_new->>'id'),
    public.safe_uuid(v_old->>'id'),
    public.safe_uuid(v_new->>'user_id'),
    public.safe_uuid(v_old->>'user_id')
  );

  IF TG_OP = 'DELETE' THEN
    INSERT INTO public.audit_logs (user_id, action, entity, entity_id, old_data)
    VALUES (auth.uid(), 'delete', TG_TABLE_NAME, v_id, v_old);
    RETURN OLD;
  ELSIF TG_OP = 'UPDATE' THEN
    INSERT INTO public.audit_logs (user_id, action, entity, entity_id, old_data, new_data)
    VALUES (auth.uid(), 'update', TG_TABLE_NAME, v_id, v_old, v_new);
    RETURN NEW;
  ELSE
    INSERT INTO public.audit_logs (user_id, action, entity, entity_id, new_data)
    VALUES (auth.uid(), 'create', TG_TABLE_NAME, v_id, v_new);
    RETURN NEW;
  END IF;
END;
$$;

DO $$
DECLARE
  t text;
  tabelas text[] := ARRAY[
    'profiles', 'products', 'categories', 'orders', 'sales', 'reservations',
    'discount_requests', 'inventory', 'inventory_movements', 'seller_customers',
    'user_roles', 'posts'
  ];
BEGIN
  FOREACH t IN ARRAY tabelas LOOP
    EXECUTE format('DROP TRIGGER IF EXISTS trg_audit ON public.%I', t);
    EXECUTE format(
      'CREATE TRIGGER trg_audit AFTER INSERT OR UPDATE OR DELETE ON public.%I
       FOR EACH ROW EXECUTE FUNCTION public.log_audit()', t
    );
  END LOOP;
END $$;

-- 5.3 Criar perfil após registo no Auth
-- SEGURANÇA: o papel é SEMPRE 'customer'. Metadados do cliente são ignorados
-- para impedir escalada de privilégios no registo.
CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
BEGIN
  INSERT INTO public.profiles (id, role, full_name, phone, email, neighborhood)
  VALUES (
    NEW.id,
    'customer'::public.user_role,
    COALESCE(NULLIF(btrim(NEW.raw_user_meta_data->>'full_name'), ''), split_part(COALESCE(NEW.email, 'Utilizador'), '@', 1)),
    public.normalize_phone(COALESCE(NEW.raw_user_meta_data->>'phone', NEW.phone)),
    NEW.email,
    NULLIF(btrim(NEW.raw_user_meta_data->>'neighborhood'), '')
  )
  ON CONFLICT (id) DO NOTHING;
  RETURN NEW;
END;
$$;

DO $$
BEGIN
  IF EXISTS (SELECT 1 FROM information_schema.schemata WHERE schema_name = 'auth') THEN
    EXECUTE 'DROP TRIGGER IF EXISTS on_auth_user_created ON auth.users';
    EXECUTE 'CREATE TRIGGER on_auth_user_created
             AFTER INSERT ON auth.users
             FOR EACH ROW EXECUTE FUNCTION public.handle_new_user()';
  END IF;
END $$;

-- 5.4 Sincronizar user_roles com profiles.role
CREATE OR REPLACE FUNCTION public.sync_profile_role()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
BEGIN
  INSERT INTO public.user_roles (user_id, role, assigned_by)
  VALUES (NEW.id, NEW.role, auth.uid())
  ON CONFLICT (user_id) DO UPDATE
    SET role = EXCLUDED.role,
        assigned_by = auth.uid(),
        assigned_at = now();
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_sync_profile_role ON public.profiles;
CREATE TRIGGER trg_sync_profile_role
AFTER INSERT OR UPDATE OF role ON public.profiles
FOR EACH ROW EXECUTE FUNCTION public.sync_profile_role();

-- 5.5 Impedir escalada de privilégios
CREATE OR REPLACE FUNCTION public.prevent_role_escalation()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
BEGIN
  -- Operações administrativas diretas na base de dados (SQL Editor, service_role,
  -- migrações) não transportam JWT: auth.uid() é NULL. São permitidas para que
  -- seja possível criar o primeiro gestor. Só acessos com JWT são validados.
  IF auth.uid() IS NULL THEN
    RETURN NEW;
  END IF;

  IF TG_OP = 'INSERT' THEN
    -- Só um gestor pode criar um perfil que não seja 'customer'
    IF NEW.role <> 'customer'::public.user_role AND NOT public.is_manager() THEN
      NEW.role := 'customer'::public.user_role;
    END IF;
    RETURN NEW;
  END IF;

  IF NEW.role IS DISTINCT FROM OLD.role AND NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas gestores podem alterar papéis de utilizador'
      USING ERRCODE = '42501';
  END IF;

  IF NEW.is_active IS DISTINCT FROM OLD.is_active AND NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas gestores podem ativar ou desativar contas'
      USING ERRCODE = '42501';
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_prevent_role_escalation ON public.profiles;
CREATE TRIGGER trg_prevent_role_escalation
BEFORE INSERT OR UPDATE ON public.profiles
FOR EACH ROW EXECUTE FUNCTION public.prevent_role_escalation();


-- ###########################################################################
-- ##  PARTE 2 de 41 — ROW LEVEL SECURITY
-- ###########################################################################

-- =============================================================================
-- INUKA ANGOLA — MIGRAÇÃO 2/3 : ROW LEVEL SECURITY
-- Ativa RLS em todas as tabelas e define as políticas de acesso.
-- Executar depois da migração 1.
-- =============================================================================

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

-- Remove políticas anteriores para permitir reexecução
DO $$
DECLARE
  p record;
BEGIN
  FOR p IN
    SELECT schemaname, tablename, policyname
    FROM pg_policies
    WHERE schemaname = 'public'
  LOOP
    EXECUTE format('DROP POLICY IF EXISTS %I ON %I.%I', p.policyname, p.schemaname, p.tablename);
  END LOOP;
END $$;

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

CREATE POLICY profiles_insert_self ON public.profiles
  FOR INSERT TO authenticated
  WITH CHECK (profiles.id = auth.uid());

CREATE POLICY profiles_update_self ON public.profiles
  FOR UPDATE TO authenticated
  USING (profiles.id = auth.uid() OR public.is_manager())
  WITH CHECK (profiles.id = auth.uid() OR public.is_manager());

CREATE POLICY profiles_delete_manager ON public.profiles
  FOR DELETE TO authenticated
  USING (public.is_manager());

-- -----------------------------------------------------------------------------
-- PAPÉIS (apenas leitura própria; escrita só gestores)
-- -----------------------------------------------------------------------------
CREATE POLICY user_roles_select ON public.user_roles
  FOR SELECT TO authenticated
  USING (user_roles.user_id = auth.uid() OR public.is_manager());

CREATE POLICY user_roles_manager_write ON public.user_roles
  FOR ALL TO authenticated
  USING (public.is_manager())
  WITH CHECK (public.is_manager());

-- -----------------------------------------------------------------------------
-- VENDEDORES
-- -----------------------------------------------------------------------------
CREATE POLICY seller_profiles_select ON public.seller_profiles
  FOR SELECT TO authenticated
  USING (seller_profiles.id = auth.uid() OR public.is_manager());

CREATE POLICY seller_profiles_manager_write ON public.seller_profiles
  FOR ALL TO authenticated
  USING (public.is_manager())
  WITH CHECK (public.is_manager());

-- -----------------------------------------------------------------------------
-- CATÁLOGO — leitura pública (inclui visitantes anónimos)
-- -----------------------------------------------------------------------------
CREATE POLICY categories_public_read ON public.categories
  FOR SELECT TO anon, authenticated
  USING (true);

CREATE POLICY categories_manager_write ON public.categories
  FOR ALL TO authenticated
  USING (public.is_manager())
  WITH CHECK (public.is_manager());

CREATE POLICY products_public_read ON public.products
  FOR SELECT TO anon, authenticated
  USING (products.is_active = true OR public.is_manager() OR public.is_seller());

CREATE POLICY products_manager_write ON public.products
  FOR ALL TO authenticated
  USING (public.is_manager())
  WITH CHECK (public.is_manager());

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

CREATE POLICY product_images_manager_write ON public.product_images
  FOR ALL TO authenticated
  USING (public.is_manager())
  WITH CHECK (public.is_manager());

-- Inventário: leitura autenticada, escrita apenas gestores
CREATE POLICY inventory_read ON public.inventory
  FOR SELECT TO authenticated
  USING (true);

CREATE POLICY inventory_manager_write ON public.inventory
  FOR ALL TO authenticated
  USING (public.is_manager())
  WITH CHECK (public.is_manager());

CREATE POLICY inventory_movements_read ON public.inventory_movements
  FOR SELECT TO authenticated
  USING (public.is_manager() OR public.is_seller());

CREATE POLICY inventory_movements_manager_write ON public.inventory_movements
  FOR ALL TO authenticated
  USING (public.is_manager())
  WITH CHECK (public.is_manager());

CREATE POLICY seller_products_select ON public.seller_products
  FOR SELECT TO authenticated
  USING (seller_products.seller_id = auth.uid() OR public.is_manager());

CREATE POLICY seller_products_manager_write ON public.seller_products
  FOR ALL TO authenticated
  USING (public.is_manager())
  WITH CHECK (public.is_manager());

-- -----------------------------------------------------------------------------
-- CLIENTE: favoritos, carrinho
-- -----------------------------------------------------------------------------
CREATE POLICY favorites_owner ON public.favorites
  FOR ALL TO authenticated
  USING (favorites.user_id = auth.uid())
  WITH CHECK (favorites.user_id = auth.uid());

CREATE POLICY carts_owner ON public.carts
  FOR ALL TO authenticated
  USING (carts.user_id = auth.uid())
  WITH CHECK (carts.user_id = auth.uid());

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

CREATE POLICY orders_insert_customer ON public.orders
  FOR INSERT TO authenticated
  WITH CHECK (
    orders.customer_id = auth.uid()
    AND public.is_customer()
  );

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

CREATE POLICY order_items_insert_owner ON public.order_items
  FOR INSERT TO authenticated
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.orders o
      WHERE o.id = order_items.order_id AND o.customer_id = auth.uid()
    )
  );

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

CREATE POLICY order_status_history_insert ON public.order_status_history
  FOR INSERT TO authenticated
  WITH CHECK (public.is_manager() OR public.is_seller());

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

CREATE POLICY reservations_insert_customer ON public.reservations
  FOR INSERT TO authenticated
  WITH CHECK (reservations.customer_id = auth.uid() AND public.is_customer());

CREATE POLICY reservations_update ON public.reservations
  FOR UPDATE TO authenticated
  USING (
    public.is_manager()
    OR reservations.seller_id = auth.uid()
    OR (reservations.customer_id = auth.uid() AND reservations.status = 'active')
  );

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

CREATE POLICY reservation_items_insert ON public.reservation_items
  FOR INSERT TO authenticated
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.reservations r
      WHERE r.id = reservation_items.reservation_id AND r.customer_id = auth.uid()
    )
  );

-- -----------------------------------------------------------------------------
-- VENDAS — vendedor só vê e cria as suas
-- -----------------------------------------------------------------------------
CREATE POLICY sales_select ON public.sales
  FOR SELECT TO authenticated
  USING (sales.seller_id = auth.uid() OR public.is_manager());

CREATE POLICY sales_insert_seller ON public.sales
  FOR INSERT TO authenticated
  WITH CHECK (sales.seller_id = auth.uid() AND public.is_seller());

CREATE POLICY sales_update_manager ON public.sales
  FOR UPDATE TO authenticated
  USING (public.is_manager())
  WITH CHECK (public.is_manager());

CREATE POLICY sale_items_select ON public.sale_items
  FOR SELECT TO authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.sales s
      WHERE s.id = sale_items.sale_id
        AND (s.seller_id = auth.uid() OR public.is_manager())
    )
  );

CREATE POLICY sale_items_insert ON public.sale_items
  FOR INSERT TO authenticated
  WITH CHECK (
    EXISTS (
      SELECT 1 FROM public.sales s
      WHERE s.id = sale_items.sale_id AND s.seller_id = auth.uid()
    )
  );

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

CREATE POLICY seller_customers_insert_seller ON public.seller_customers
  FOR INSERT TO authenticated
  WITH CHECK (seller_customers.seller_id = auth.uid() AND public.is_seller());

CREATE POLICY seller_customers_manager_write ON public.seller_customers
  FOR ALL TO authenticated
  USING (public.is_manager())
  WITH CHECK (public.is_manager());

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

CREATE POLICY discount_requests_insert_customer ON public.discount_requests
  FOR INSERT TO authenticated
  WITH CHECK (
    discount_requests.customer_id = auth.uid() AND public.is_customer()
  );

CREATE POLICY discount_requests_update_manager ON public.discount_requests
  FOR UPDATE TO authenticated
  USING (public.is_manager())
  WITH CHECK (public.is_manager());

-- -----------------------------------------------------------------------------
-- CHAT
-- -----------------------------------------------------------------------------
CREATE POLICY conversations_select ON public.conversations
  FOR SELECT TO authenticated
  USING (public.is_conversation_member(conversations.id) OR public.is_manager());

CREATE POLICY conversations_insert ON public.conversations
  FOR INSERT TO authenticated
  WITH CHECK (conversations.created_by = auth.uid() OR public.is_manager());

CREATE POLICY conversations_update ON public.conversations
  FOR UPDATE TO authenticated
  USING (public.is_manager());

CREATE POLICY conversation_members_select ON public.conversation_members
  FOR SELECT TO authenticated
  USING (
    conversation_members.user_id = auth.uid()
    OR public.is_manager()
    OR public.is_conversation_member(conversation_members.conversation_id)
  );

CREATE POLICY conversation_members_insert ON public.conversation_members
  FOR INSERT TO authenticated
  WITH CHECK (
    public.is_manager()
    OR conversation_members.user_id = auth.uid()
    OR public.is_conversation_member(conversation_members.conversation_id)
  );

CREATE POLICY conversation_members_update_self ON public.conversation_members
  FOR UPDATE TO authenticated
  USING (conversation_members.user_id = auth.uid())
  WITH CHECK (conversation_members.user_id = auth.uid());

CREATE POLICY conversation_members_manager_write ON public.conversation_members
  FOR ALL TO authenticated
  USING (public.is_manager())
  WITH CHECK (public.is_manager());

CREATE POLICY messages_select ON public.messages
  FOR SELECT TO authenticated
  USING (public.is_conversation_member(messages.conversation_id) OR public.is_manager());

CREATE POLICY messages_insert ON public.messages
  FOR INSERT TO authenticated
  WITH CHECK (
    messages.sender_id = auth.uid()
    AND public.is_conversation_member(messages.conversation_id)
  );

CREATE POLICY messages_update_sender ON public.messages
  FOR UPDATE TO authenticated
  USING (messages.sender_id = auth.uid())
  WITH CHECK (messages.sender_id = auth.uid());

CREATE POLICY messages_delete_sender ON public.messages
  FOR DELETE TO authenticated
  USING (messages.sender_id = auth.uid() OR public.is_manager());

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

CREATE POLICY groups_select ON public.groups
  FOR SELECT TO authenticated
  USING (public.is_conversation_member(groups.conversation_id) OR public.is_manager());

CREATE POLICY groups_manager_write ON public.groups
  FOR ALL TO authenticated
  USING (public.is_manager())
  WITH CHECK (public.is_manager());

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

CREATE POLICY posts_manager_write ON public.posts
  FOR ALL TO authenticated
  USING (public.is_manager())
  WITH CHECK (public.is_manager());

CREATE POLICY post_attachments_select ON public.post_attachments
  FOR SELECT TO anon, authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.posts p
      WHERE p.id = post_attachments.post_id
    )
  );

CREATE POLICY post_attachments_manager_write ON public.post_attachments
  FOR ALL TO authenticated
  USING (public.is_manager())
  WITH CHECK (public.is_manager());

CREATE POLICY post_reads_owner ON public.post_reads
  FOR ALL TO authenticated
  USING (post_reads.user_id = auth.uid())
  WITH CHECK (post_reads.user_id = auth.uid());

CREATE POLICY post_comments_select ON public.post_comments
  FOR SELECT TO anon, authenticated
  USING (
    EXISTS (
      SELECT 1 FROM public.posts p
      WHERE p.id = post_comments.post_id AND p.allow_comments = true
    )
    OR public.is_manager()
  );

CREATE POLICY post_comments_insert ON public.post_comments
  FOR INSERT TO authenticated
  WITH CHECK (
    post_comments.author_id = auth.uid()
    AND EXISTS (
      SELECT 1 FROM public.posts p
      WHERE p.id = post_comments.post_id AND p.allow_comments = true
    )
  );

CREATE POLICY post_comments_delete ON public.post_comments
  FOR DELETE TO authenticated
  USING (post_comments.author_id = auth.uid() OR public.is_manager());

-- -----------------------------------------------------------------------------
-- SISTEMA
-- -----------------------------------------------------------------------------
CREATE POLICY notifications_owner ON public.notifications
  FOR ALL TO authenticated
  USING (notifications.user_id = auth.uid())
  WITH CHECK (notifications.user_id = auth.uid());

CREATE POLICY sync_operations_owner ON public.sync_operations
  FOR ALL TO authenticated
  USING (sync_operations.user_id = auth.uid())
  WITH CHECK (sync_operations.user_id = auth.uid());

-- Auditoria: apenas leitura por gestores. Sem INSERT/UPDATE/DELETE direto
-- (escrita apenas via trigger SECURITY DEFINER).
CREATE POLICY audit_logs_manager_read ON public.audit_logs
  FOR SELECT TO authenticated
  USING (public.is_manager());

CREATE POLICY platform_settings_read ON public.platform_settings
  FOR SELECT TO authenticated
  USING (true);

CREATE POLICY platform_settings_manager_write ON public.platform_settings
  FOR ALL TO authenticated
  USING (public.is_manager())
  WITH CHECK (public.is_manager());

-- -----------------------------------------------------------------------------
-- STORAGE
-- Convenção de caminhos:
--   product-images/{product_id}/{ficheiro}
--   avatars/{user_id}/{ficheiro}
--   message-attachments/{conversation_id}/{ficheiro}
--   post-attachments/{post_id}/{ficheiro}
-- -----------------------------------------------------------------------------
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM information_schema.schemata WHERE schema_name = 'storage') THEN
    RAISE NOTICE 'Schema storage inexistente — políticas de Storage ignoradas.';
    RETURN;
  END IF;

  INSERT INTO storage.buckets (id, name, public)
  VALUES
    ('product-images',      'product-images',      true),
    ('avatars',             'avatars',             true),
    ('post-attachments',    'post-attachments',    true),
    ('message-attachments', 'message-attachments', false)
  ON CONFLICT (id) DO NOTHING;

  -- Limpar políticas de storage anteriores com os mesmos nomes
  BEGIN
    DROP POLICY IF EXISTS "inuka_product_images_read"   ON storage.objects;
    DROP POLICY IF EXISTS "inuka_product_images_write"  ON storage.objects;
    DROP POLICY IF EXISTS "inuka_avatars_read"          ON storage.objects;
    DROP POLICY IF EXISTS "inuka_avatars_write"         ON storage.objects;
    DROP POLICY IF EXISTS "inuka_post_attachments_read" ON storage.objects;
    DROP POLICY IF EXISTS "inuka_post_attachments_write" ON storage.objects;
    DROP POLICY IF EXISTS "inuka_msg_attachments_read"  ON storage.objects;
    DROP POLICY IF EXISTS "inuka_msg_attachments_write" ON storage.objects;
  EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE 'Sem permissão para gerir políticas de storage.objects.';
  END;

  CREATE POLICY "inuka_product_images_read" ON storage.objects
    FOR SELECT TO anon, authenticated
    USING (bucket_id = 'product-images');

  CREATE POLICY "inuka_product_images_write" ON storage.objects
    FOR ALL TO authenticated
    USING (bucket_id = 'product-images' AND public.is_manager())
    WITH CHECK (bucket_id = 'product-images' AND public.is_manager());

  CREATE POLICY "inuka_avatars_read" ON storage.objects
    FOR SELECT TO anon, authenticated
    USING (bucket_id = 'avatars');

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

  CREATE POLICY "inuka_post_attachments_read" ON storage.objects
    FOR SELECT TO anon, authenticated
    USING (bucket_id = 'post-attachments');

  CREATE POLICY "inuka_post_attachments_write" ON storage.objects
    FOR ALL TO authenticated
    USING (bucket_id = 'post-attachments' AND public.is_manager())
    WITH CHECK (bucket_id = 'post-attachments' AND public.is_manager());

  -- Anexos de chat: apenas membros da conversa indicada na pasta
  CREATE POLICY "inuka_msg_attachments_read" ON storage.objects
    FOR SELECT TO authenticated
    USING (
      bucket_id = 'message-attachments'
      AND (
        public.is_manager()
        OR public.is_conversation_member(((storage.foldername(name))[1])::uuid)
      )
    );

  CREATE POLICY "inuka_msg_attachments_write" ON storage.objects
    FOR INSERT TO authenticated
    WITH CHECK (
      bucket_id = 'message-attachments'
      AND public.is_conversation_member(((storage.foldername(name))[1])::uuid)
    );
END $$;


-- ###########################################################################
-- ##  PARTE 3 de 41 — LÓGICA DE NEGÓCIO + REALTIME
-- ###########################################################################

-- =============================================================================
-- INUKA ANGOLA — MIGRAÇÃO 3/3 : LÓGICA DE NEGÓCIO (RPC) + REALTIME
-- Funções transacionais chamadas pelo frontend via supabase.rpc(...)
-- Executar depois da migração 2.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. REFERÊNCIAS ÚNICAS
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.generate_order_reference()
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_ref text;
  v_exists boolean;
BEGIN
  LOOP
    v_ref := 'ENC-' || to_char(now(), 'YYYYMMDD') || '-' ||
             upper(substring(replace(gen_random_uuid()::text, '-', '') from 1 for 6));
    SELECT EXISTS (SELECT 1 FROM public.orders o WHERE o.reference = v_ref) INTO v_exists;
    EXIT WHEN NOT v_exists;
  END LOOP;
  RETURN v_ref;
END;
$$;

CREATE OR REPLACE FUNCTION public.generate_sale_reference()
RETURNS text
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_ref text;
  v_exists boolean;
BEGIN
  LOOP
    v_ref := 'VND-' || to_char(now(), 'YYYYMMDD') || '-' ||
             upper(substring(replace(gen_random_uuid()::text, '-', '') from 1 for 6));
    SELECT EXISTS (SELECT 1 FROM public.sales s WHERE s.reference = v_ref) INTO v_exists;
    EXIT WHEN NOT v_exists;
  END LOOP;
  RETURN v_ref;
END;
$$;

-- -----------------------------------------------------------------------------
-- 2. TOTAIS AUTOMÁTICOS
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.recalc_order_total()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_order_id uuid := COALESCE(NEW.order_id, OLD.order_id);
BEGIN
  UPDATE public.orders o
  SET total_amount = (
        SELECT COALESCE(SUM(oi.total_price), 0)
        FROM public.order_items oi
        WHERE oi.order_id = v_order_id
      ),
      updated_at = now()
  WHERE o.id = v_order_id;
  RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS trg_recalc_order_total ON public.order_items;
CREATE TRIGGER trg_recalc_order_total
AFTER INSERT OR UPDATE OR DELETE ON public.order_items
FOR EACH ROW EXECUTE FUNCTION public.recalc_order_total();

CREATE OR REPLACE FUNCTION public.recalc_sale_total()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_sale_id uuid := COALESCE(NEW.sale_id, OLD.sale_id);
BEGIN
  UPDATE public.sales s
  SET total_amount = (
        SELECT COALESCE(SUM(si.total_price), 0)
        FROM public.sale_items si
        WHERE si.sale_id = v_sale_id
      ),
      updated_at = now()
  WHERE s.id = v_sale_id;
  RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS trg_recalc_sale_total ON public.sale_items;
CREATE TRIGGER trg_recalc_sale_total
AFTER INSERT OR UPDATE OR DELETE ON public.sale_items
FOR EACH ROW EXECUTE FUNCTION public.recalc_sale_total();

-- -----------------------------------------------------------------------------
-- 3. HISTÓRICO E NOTIFICAÇÕES
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.on_order_status_change()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
BEGIN
  IF NEW.status IS DISTINCT FROM OLD.status THEN
    INSERT INTO public.order_status_history (order_id, status, previous_status, changed_by, notes)
    VALUES (NEW.id, NEW.status, OLD.status, auth.uid(), NULL);

    INSERT INTO public.notifications (user_id, type, title, body, data)
    VALUES (
      NEW.customer_id,
      'order_update',
      'Atualização da encomenda',
      'A encomenda ' || NEW.reference || ' está agora: ' || NEW.status::text,
      jsonb_build_object('order_id', NEW.id, 'status', NEW.status)
    );
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_on_order_status_change ON public.orders;
CREATE TRIGGER trg_on_order_status_change
AFTER UPDATE OF status ON public.orders
FOR EACH ROW EXECUTE FUNCTION public.on_order_status_change();

CREATE OR REPLACE FUNCTION public.on_new_message()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
BEGIN
  INSERT INTO public.notifications (user_id, type, title, body, data)
  SELECT
    cm.user_id,
    'new_message',
    'Nova mensagem',
    COALESCE(left(NEW.content, 80), 'Anexo enviado'),
    jsonb_build_object('conversation_id', NEW.conversation_id, 'message_id', NEW.id)
  FROM public.conversation_members cm
  WHERE cm.conversation_id = NEW.conversation_id
    AND cm.user_id <> NEW.sender_id;

  UPDATE public.conversations c
  SET updated_at = now()
  WHERE c.id = NEW.conversation_id;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_on_new_message ON public.messages;
CREATE TRIGGER trg_on_new_message
AFTER INSERT ON public.messages
FOR EACH ROW EXECUTE FUNCTION public.on_new_message();

CREATE OR REPLACE FUNCTION public.on_new_order()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
BEGIN
  INSERT INTO public.notifications (user_id, type, title, body, data)
  SELECT
    p.id,
    'new_order',
    'Nova encomenda',
    'Encomenda ' || NEW.reference || ' criada.',
    jsonb_build_object('order_id', NEW.id)
  FROM public.profiles p
  WHERE p.role = 'manager' AND p.is_active = true;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_on_new_order ON public.orders;
CREATE TRIGGER trg_on_new_order
AFTER INSERT ON public.orders
FOR EACH ROW EXECUTE FUNCTION public.on_new_order();

-- -----------------------------------------------------------------------------
-- 4. PERFIL
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.my_profile()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_profile public.profiles;
BEGIN
  SELECT * INTO v_profile FROM public.profiles p WHERE p.id = auth.uid();
  IF NOT FOUND THEN
    RETURN NULL;
  END IF;
  RETURN to_jsonb(v_profile);
END;
$$;

-- -----------------------------------------------------------------------------
-- 5. ENCOMENDAS
-- -----------------------------------------------------------------------------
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
  v_qty      int;
  v_price    numeric(12,2);
  v_total    numeric(12,2) := 0;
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

  -- Idempotência: mesma referência de cliente devolve a encomenda existente
  IF p_client_ref IS NOT NULL THEN
    SELECT * INTO v_existing
    FROM public.orders o
    WHERE o.customer_id = v_uid AND o.client_ref = p_client_ref;

    IF FOUND THEN
      RETURN jsonb_build_object(
        'order_id', v_existing.id,
        'reference', v_existing.reference,
        'total', v_existing.total_amount,
        'duplicated', true
      );
    END IF;
  END IF;

  v_ref := public.generate_order_reference();

  INSERT INTO public.orders (
    reference, client_ref, customer_id, status, delivery_method,
    delivery_address, contact_phone, notes, payment_status
  )
  VALUES (
    v_ref, p_client_ref, v_uid, 'pending', p_delivery_method,
    NULLIF(btrim(p_delivery_address), ''), NULLIF(btrim(p_contact_phone), ''),
    NULLIF(btrim(p_notes), ''), 'pending'
  )
  RETURNING id INTO v_order_id;

  FOR v_item IN SELECT * FROM jsonb_array_elements(p_items)
  LOOP
    v_qty := COALESCE((v_item->>'quantity')::int, 0);
    IF v_qty <= 0 THEN
      RAISE EXCEPTION 'Quantidade inválida';
    END IF;

    SELECT p.id, p.name, p.official_price, p.promotional_price, p.is_active,
           i.quantity AS stock, i.reserved_quantity AS reserved
      INTO v_prod
    FROM public.products p
    LEFT JOIN public.inventory i ON i.product_id = p.id
    WHERE p.id = (v_item->>'product_id')::uuid;

    IF NOT FOUND THEN
      RAISE EXCEPTION 'Produto inexistente';
    END IF;

    IF NOT v_prod.is_active THEN
      RAISE EXCEPTION 'Produto indisponível: %', v_prod.name;
    END IF;

    v_price := COALESCE(v_prod.promotional_price, v_prod.official_price);

    -- Reserva atómica de stock (apenas se existir controlo de inventário)
    IF v_prod.stock IS NOT NULL THEN
      UPDATE public.inventory i
      SET reserved_quantity = i.reserved_quantity + v_qty,
          updated_at = now()
      WHERE i.product_id = v_prod.id
        AND (i.quantity - i.reserved_quantity) >= v_qty;

      IF NOT FOUND THEN
        RAISE EXCEPTION 'Stock insuficiente para %', v_prod.name;
      END IF;
    END IF;

    INSERT INTO public.order_items (order_id, product_id, quantity, unit_price, total_price)
    VALUES (v_order_id, v_prod.id, v_qty, v_price, v_price * v_qty);
  END LOOP;

  SELECT COALESCE(SUM(oi.total_price), 0) INTO v_total
  FROM public.order_items oi WHERE oi.order_id = v_order_id;

  -- Estado inicial no histórico. O trigger `trg_on_order_status_change`
  -- só dispara em UPDATE, por isso o INSERT tem de o registar aqui.
  INSERT INTO public.order_status_history (order_id, status, previous_status, changed_by, notes)
  VALUES (v_order_id, 'pending', NULL, v_uid, 'Encomenda criada');

  RETURN jsonb_build_object(
    'order_id', v_order_id,
    'reference', v_ref,
    'total', v_total,
    'duplicated', false
  );
END;
$$;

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
BEGIN
  SELECT * INTO v_order FROM public.orders o WHERE o.id = p_order_id FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Encomenda inexistente';
  END IF;

  -- Atenção: `seller_id` é opcional. `NULL = auth.uid()` devolve NULL, e
  -- `NOT (false OR NULL OR false)` é NULL — o IF não disparava e qualquer
  -- utilizador autenticado conseguia alterar a encomenda. Daí o COALESCE.
  IF NOT (
    public.is_manager()
    OR v_order.customer_id = auth.uid()
    OR COALESCE(v_order.seller_id = auth.uid(), false)
  ) THEN
    RAISE EXCEPTION 'Sem permissão para alterar esta encomenda' USING ERRCODE = '42501';
  END IF;

  -- Cliente só pode cancelar enquanto estiver pendente
  IF v_order.customer_id = auth.uid()
     AND NOT public.is_manager()
     AND p_status <> 'cancelled' THEN
    RAISE EXCEPTION 'O cliente apenas pode cancelar a encomenda' USING ERRCODE = '42501';
  END IF;

  IF v_order.status = 'completed' THEN
    RAISE EXCEPTION 'Encomenda já concluída não pode ser alterada';
  END IF;

  IF p_status = v_order.status THEN
    RETURN jsonb_build_object('order_id', v_order.id, 'status', v_order.status, 'changed', false);
  END IF;

  -- Concluir: converter reserva em saída efetiva de stock
  IF p_status = 'completed' THEN
    FOR v_item IN
      SELECT oi.product_id, oi.quantity FROM public.order_items oi WHERE oi.order_id = v_order.id
    LOOP
      UPDATE public.inventory i
      SET quantity = i.quantity - v_item.quantity,
          reserved_quantity = GREATEST(i.reserved_quantity - v_item.quantity, 0),
          updated_at = now()
      WHERE i.product_id = v_item.product_id;

      IF FOUND THEN
        INSERT INTO public.inventory_movements (
          product_id, type, quantity, previous_quantity, new_quantity, reference, notes, created_by
        )
        SELECT
          v_item.product_id,
          'out',
          v_item.quantity,
          i.quantity + v_item.quantity,
          i.quantity,
          v_order.reference,
          'Encomenda concluída',
          auth.uid()
        FROM public.inventory i WHERE i.product_id = v_item.product_id;
      END IF;
    END LOOP;
  END IF;

  -- Cancelar: libertar reserva
  IF p_status = 'cancelled' THEN
    FOR v_item IN
      SELECT oi.product_id, oi.quantity FROM public.order_items oi WHERE oi.order_id = v_order.id
    LOOP
      UPDATE public.inventory i
      SET reserved_quantity = GREATEST(i.reserved_quantity - v_item.quantity, 0),
          updated_at = now()
      WHERE i.product_id = v_item.product_id;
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

  RETURN jsonb_build_object('order_id', v_order.id, 'status', p_status, 'changed', true);
END;
$$;

CREATE OR REPLACE FUNCTION public.my_orders()
RETURNS SETOF public.orders
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path = public, auth, pg_temp
AS $$
  SELECT * FROM public.orders o
  WHERE o.customer_id = auth.uid()
  ORDER BY o.created_at DESC;
$$;

-- -----------------------------------------------------------------------------
-- 6. RESERVAS
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.create_reservation(
  p_items      jsonb,
  p_expires_at timestamptz DEFAULT NULL,
  p_notes      text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_uid   uuid := auth.uid();
  v_id    uuid;
  v_item  jsonb;
  v_prod  record;
  v_qty   int;
  v_price numeric(12,2);
  v_hours int;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'É necessário iniciar sessão' USING ERRCODE = '28000';
  END IF;

  IF NOT public.is_customer() THEN
    RAISE EXCEPTION 'Apenas clientes podem reservar' USING ERRCODE = '42501';
  END IF;

  IF p_items IS NULL OR jsonb_array_length(p_items) = 0 THEN
    RAISE EXCEPTION 'Nenhum produto indicado';
  END IF;

  IF p_expires_at IS NULL THEN
    SELECT COALESCE((value->>'value')::int, 48) INTO v_hours
    FROM public.platform_settings WHERE key = 'reservation_expiry_hours';
    v_hours := COALESCE(v_hours, 48);
    p_expires_at := now() + (v_hours || ' hours')::interval;
  END IF;

  INSERT INTO public.reservations (customer_id, status, expires_at, notes)
  VALUES (v_uid, 'active', p_expires_at, NULLIF(btrim(p_notes), ''))
  RETURNING id INTO v_id;

  FOR v_item IN SELECT * FROM jsonb_array_elements(p_items)
  LOOP
    v_qty := COALESCE((v_item->>'quantity')::int, 0);
    IF v_qty <= 0 THEN
      RAISE EXCEPTION 'Quantidade inválida';
    END IF;

    SELECT p.id, p.name, p.official_price, p.promotional_price, p.is_active,
           i.quantity AS stock, i.reserved_quantity AS reserved
      INTO v_prod
    FROM public.products p
    LEFT JOIN public.inventory i ON i.product_id = p.id
    WHERE p.id = (v_item->>'product_id')::uuid;

    IF NOT FOUND OR NOT v_prod.is_active THEN
      RAISE EXCEPTION 'Produto indisponível';
    END IF;

    v_price := COALESCE(v_prod.promotional_price, v_prod.official_price);

    IF v_prod.stock IS NOT NULL THEN
      UPDATE public.inventory i
      SET reserved_quantity = i.reserved_quantity + v_qty,
          updated_at = now()
      WHERE i.product_id = v_prod.id
        AND (i.quantity - i.reserved_quantity) >= v_qty;

      IF NOT FOUND THEN
        RAISE EXCEPTION 'Stock insuficiente para %', v_prod.name;
      END IF;
    END IF;

    INSERT INTO public.reservation_items (reservation_id, product_id, quantity, unit_price)
    VALUES (v_id, v_prod.id, v_qty, v_price);
  END LOOP;

  RETURN jsonb_build_object('reservation_id', v_id, 'expires_at', p_expires_at);
END;
$$;

CREATE OR REPLACE FUNCTION public.cancel_reservation(p_reservation_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_res public.reservations;
  v_it  record;
BEGIN
  SELECT * INTO v_res FROM public.reservations r WHERE r.id = p_reservation_id FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Reserva inexistente';
  END IF;

  -- `seller_id` pode ser NULL; ver a nota em update_order_status.
  IF NOT (
    public.is_manager()
    OR v_res.customer_id = auth.uid()
    OR COALESCE(v_res.seller_id = auth.uid(), false)
  ) THEN
    RAISE EXCEPTION 'Sem permissão' USING ERRCODE = '42501';
  END IF;

  FOR v_it IN SELECT ri.product_id, ri.quantity FROM public.reservation_items ri WHERE ri.reservation_id = v_res.id
  LOOP
    UPDATE public.inventory i
    SET reserved_quantity = GREATEST(i.reserved_quantity - v_it.quantity, 0),
        updated_at = now()
    WHERE i.product_id = v_it.product_id;
  END LOOP;

  UPDATE public.reservations r
  SET status = 'cancelled', updated_at = now()
  WHERE r.id = v_res.id;

  RETURN jsonb_build_object('reservation_id', v_res.id, 'status', 'cancelled');
END;
$$;

-- Expirar reservas antigas (chamar via cron / pg_cron)
CREATE OR REPLACE FUNCTION public.expire_reservations()
RETURNS int
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_res record;
  v_it  record;
  v_count int := 0;
BEGIN
  FOR v_res IN
    SELECT r.id FROM public.reservations r
    WHERE r.status = 'active' AND r.expires_at IS NOT NULL AND r.expires_at < now()
    FOR UPDATE
  LOOP
    FOR v_it IN SELECT ri.product_id, ri.quantity FROM public.reservation_items ri WHERE ri.reservation_id = v_res.id
    LOOP
      UPDATE public.inventory i
      SET reserved_quantity = GREATEST(i.reserved_quantity - v_it.quantity, 0),
          updated_at = now()
      WHERE i.product_id = v_it.product_id;
    END LOOP;

    UPDATE public.reservations r SET status = 'expired', updated_at = now() WHERE r.id = v_res.id;
    v_count := v_count + 1;
  END LOOP;

  RETURN v_count;
END;
$$;

-- -----------------------------------------------------------------------------
-- 7. VENDAS
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.register_sale(
  p_items          jsonb,
  p_customer_id    uuid DEFAULT NULL,
  p_payment_method text DEFAULT NULL,
  p_payment_status public.payment_status DEFAULT 'pending',
  p_notes          text DEFAULT NULL,
  p_client_ref     text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_uid      uuid := auth.uid();
  v_sale_id  uuid;
  v_ref      text;
  v_item     jsonb;
  v_prod     record;
  v_qty      int;
  v_price    numeric(12,2);
  v_total    numeric(12,2) := 0;
  v_existing public.sales;
  v_stock    int;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'É necessário iniciar sessão' USING ERRCODE = '28000';
  END IF;

  IF NOT public.is_seller() THEN
    RAISE EXCEPTION 'Apenas vendedores podem registar vendas' USING ERRCODE = '42501';
  END IF;

  IF p_items IS NULL OR jsonb_array_length(p_items) = 0 THEN
    RAISE EXCEPTION 'Nenhum produto indicado';
  END IF;

  -- Vendedor só pode vender a clientes que lhe estão associados
  IF p_customer_id IS NOT NULL
     AND NOT public.is_manager()
     AND NOT public.is_my_customer(p_customer_id) THEN
    RAISE EXCEPTION 'Cliente não associado a este vendedor' USING ERRCODE = '42501';
  END IF;

  -- Idempotência: evita duplicar vendas reenviadas pela fila offline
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

  INSERT INTO public.sales (
    reference, client_ref, seller_id, customer_id, payment_method,
    payment_status, notes, is_offline, sync_status
  )
  VALUES (
    v_ref, p_client_ref, v_uid, p_customer_id,
    NULLIF(btrim(p_payment_method), ''), p_payment_status,
    NULLIF(btrim(p_notes), ''), p_client_ref IS NOT NULL, 'synced'
  )
  RETURNING id INTO v_sale_id;

  FOR v_item IN SELECT * FROM jsonb_array_elements(p_items)
  LOOP
    v_qty := COALESCE((v_item->>'quantity')::int, 0);
    IF v_qty <= 0 THEN
      RAISE EXCEPTION 'Quantidade inválida';
    END IF;

    SELECT p.id, p.name, p.sku, p.official_price, p.promotional_price, p.is_active,
           i.quantity AS stock
      INTO v_prod
    FROM public.products p
    LEFT JOIN public.inventory i ON i.product_id = p.id
    WHERE p.id = (v_item->>'product_id')::uuid;

    IF NOT FOUND OR NOT v_prod.is_active THEN
      RAISE EXCEPTION 'Produto indisponível';
    END IF;

    -- Preço validado no servidor (nunca confiar no preço enviado pelo cliente)
    v_price := COALESCE(v_prod.promotional_price, v_prod.official_price);

    IF v_prod.stock IS NOT NULL THEN
      SELECT i.quantity INTO v_stock
      FROM public.inventory i WHERE i.product_id = v_prod.id FOR UPDATE;

      IF v_stock < v_qty THEN
        RAISE EXCEPTION 'Stock insuficiente para % (disponível: %)', v_prod.name, v_stock;
      END IF;

      UPDATE public.inventory i
      SET quantity = i.quantity - v_qty, updated_at = now()
      WHERE i.product_id = v_prod.id;

      INSERT INTO public.inventory_movements (
        product_id, type, quantity, previous_quantity, new_quantity, reference, notes, created_by
      )
      VALUES (
        v_prod.id, 'out', v_qty, v_stock, v_stock - v_qty, v_ref, 'Venda registada', v_uid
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
    'duplicated', false
  );
END;
$$;

CREATE OR REPLACE FUNCTION public.seller_stats(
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
  v_uid   uuid := auth.uid();
  v_from  timestamptz := COALESCE(p_from, date_trunc('month', now()));
  v_to    timestamptz := COALESCE(p_to, now());
  v_total numeric(14,2);
  v_count int;
  v_units int;
  v_customers int;
  v_top jsonb;
BEGIN
  SELECT COALESCE(SUM(s.total_amount), 0), COUNT(*)
    INTO v_total, v_count
  FROM public.sales s
  WHERE s.seller_id = v_uid AND s.created_at BETWEEN v_from AND v_to;

  SELECT COALESCE(SUM(si.quantity), 0)
    INTO v_units
  FROM public.sale_items si
  JOIN public.sales s ON s.id = si.sale_id
  WHERE s.seller_id = v_uid AND s.created_at BETWEEN v_from AND v_to;

  SELECT COUNT(*) INTO v_customers
  FROM public.seller_customers sc
  WHERE sc.seller_id = v_uid AND sc.is_active = true;

  SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) INTO v_top
  FROM (
    SELECT si.product_snapshot->>'name' AS name, SUM(si.quantity) AS units, SUM(si.total_price) AS value
    FROM public.sale_items si
    JOIN public.sales s ON s.id = si.sale_id
    WHERE s.seller_id = v_uid AND s.created_at BETWEEN v_from AND v_to
    GROUP BY si.product_snapshot->>'name'
    ORDER BY SUM(si.quantity) DESC
    LIMIT 5
  ) t;

  RETURN jsonb_build_object(
    'period_from', v_from,
    'period_to', v_to,
    'total_sales_value', v_total,
    'sales_count', v_count,
    'units_sold', v_units,
    'customers_count', v_customers,
    'top_products', v_top
  );
END;
$$;

-- -----------------------------------------------------------------------------
-- 8. CLIENTES DO VENDEDOR
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.link_customer_by_phone(p_phone text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_uid    uuid := auth.uid();
  v_phone  text;
  v_target uuid;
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

  IF EXISTS (
    SELECT 1 FROM public.seller_customers sc
    WHERE sc.customer_id = v_target AND sc.seller_id <> v_uid AND sc.is_active = true
  ) THEN
    RETURN jsonb_build_object(
      'found', true,
      'linked', false,
      'reason', 'already_assigned',
      'message', 'Este cliente já está associado a outro vendedor. Solicite transferência à gerência.'
    );
  END IF;

  INSERT INTO public.seller_customers (seller_id, customer_id, assigned_by)
  VALUES (v_uid, v_target, v_uid)
  ON CONFLICT (seller_id, customer_id) DO UPDATE SET is_active = true;

  RETURN jsonb_build_object('found', true, 'linked', true, 'customer_id', v_target);
END;
$$;

-- -----------------------------------------------------------------------------
-- 9. DESCONTOS
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.request_discount(
  p_product_id      uuid,
  p_requested_price numeric,
  p_justification   text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_uid     uuid := auth.uid();
  v_price   numeric(12,2);
  v_official numeric(12,2);
  v_limit   numeric;
  v_max     numeric;
  v_id      uuid;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'É necessário iniciar sessão' USING ERRCODE = '28000';
  END IF;

  IF NOT public.is_customer() THEN
    RAISE EXCEPTION 'Apenas clientes podem pedir descontos' USING ERRCODE = '42501';
  END IF;

  SELECT COALESCE(p.promotional_price, p.official_price), p.official_price
    INTO v_price, v_official
  FROM public.products p
  WHERE p.id = p_product_id AND p.is_active = true;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Produto indisponível';
  END IF;

  IF p_requested_price <= 0 OR p_requested_price >= v_price THEN
    RAISE EXCEPTION 'O valor pedido deve ser inferior ao preço atual (%)', v_price;
  END IF;

  -- O pedido tem de respeitar já os limites comerciais configurados.
  -- Sem isto, o cliente podia submeter valores impossíveis e só descobria
  -- na decisão da gerência. O limite é calculado sobre o preço ATUAL
  -- (promocional, se existir), igual a decide_discount.
  SELECT COALESCE((value->>'value')::numeric, 20) INTO v_limit
  FROM public.platform_settings WHERE key = 'max_discount_percent';
  v_limit := COALESCE(v_limit, 20);

  v_max := v_price * (1 - v_limit / 100);

  IF p_requested_price < v_max THEN
    RAISE EXCEPTION 'Desconto acima do limite permitido (% %%)', v_limit;
  END IF;

  INSERT INTO public.discount_requests (
    customer_id, product_id, official_price, requested_price, justification, status
  )
  VALUES (v_uid, p_product_id, v_official, p_requested_price, NULLIF(btrim(p_justification), ''), 'pending')
  RETURNING id INTO v_id;

  INSERT INTO public.notifications (user_id, type, title, body, data)
  SELECT p.id, 'discount_request', 'Novo pedido de desconto',
         'Um cliente pediu desconto num produto.',
         jsonb_build_object('discount_request_id', v_id)
  FROM public.profiles p WHERE p.role = 'manager' AND p.is_active = true;

  RETURN jsonb_build_object('discount_request_id', v_id, 'status', 'pending');
END;
$$;

CREATE OR REPLACE FUNCTION public.decide_discount(
  p_request_id  uuid,
  p_approve     boolean,
  p_final_price numeric DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_req   public.discount_requests;
  v_max   numeric;
  v_limit numeric;
  v_base  numeric(12,2);
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gerência pode decidir descontos' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_req FROM public.discount_requests d WHERE d.id = p_request_id FOR UPDATE;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Pedido inexistente';
  END IF;
  IF v_req.status <> 'pending' THEN
    RAISE EXCEPTION 'Pedido já decidido';
  END IF;

  SELECT COALESCE((value->>'value')::numeric, 20) INTO v_limit
  FROM public.platform_settings WHERE key = 'max_discount_percent';
  v_limit := COALESCE(v_limit, 20);

  IF p_approve THEN
    -- O limite tem de ser calculado sobre o preço ATUAL de venda
    -- (promocional, se existir) — exactamente o mesmo valor que
    -- request_discount usou para validar o pedido.
    -- Usar aqui o preço oficial tornaria impossível aprovar qualquer
    -- desconto num produto que já esteja em promoção.
    SELECT COALESCE(p.promotional_price, p.official_price)
      INTO v_base
    FROM public.products p
    WHERE p.id = v_req.product_id;

    v_base := COALESCE(v_base, v_req.official_price);
    v_max  := v_base * (1 - v_limit / 100);

    IF COALESCE(p_final_price, v_req.requested_price) < v_max THEN
      RAISE EXCEPTION 'Desconto acima do limite permitido (% %%)', v_limit;
    END IF;

    UPDATE public.discount_requests d
    SET status = 'approved',
        final_price = COALESCE(p_final_price, d.requested_price),
        decided_by = auth.uid(),
        decided_at = now(),
        updated_at = now()
    WHERE d.id = v_req.id;
  ELSE
    UPDATE public.discount_requests d
    SET status = 'rejected',
        decided_by = auth.uid(),
        decided_at = now(),
        updated_at = now()
    WHERE d.id = v_req.id;
  END IF;

  INSERT INTO public.notifications (user_id, type, title, body, data)
  VALUES (
    v_req.customer_id,
    'discount_decision',
    CASE WHEN p_approve THEN 'Desconto aprovado' ELSE 'Desconto recusado' END,
    CASE WHEN p_approve THEN 'O seu pedido de desconto foi aprovado.'
         ELSE 'O seu pedido de desconto foi recusado.' END,
    jsonb_build_object('discount_request_id', v_req.id)
  );

  RETURN jsonb_build_object(
    'discount_request_id', v_req.id,
    'status', CASE WHEN p_approve THEN 'approved' ELSE 'rejected' END
  );
END;
$$;

-- -----------------------------------------------------------------------------
-- 10. CHAT
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.get_or_create_direct_conversation(p_other_user uuid)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_uid  uuid := auth.uid();
  v_conv uuid;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'É necessário iniciar sessão' USING ERRCODE = '28000';
  END IF;

  IF p_other_user = v_uid THEN
    RAISE EXCEPTION 'Não pode conversar consigo próprio';
  END IF;

  SELECT c.id INTO v_conv
  FROM public.conversations c
  WHERE c.type = 'direct'
    AND (SELECT COUNT(*) FROM public.conversation_members m WHERE m.conversation_id = c.id) = 2
    AND EXISTS (SELECT 1 FROM public.conversation_members m WHERE m.conversation_id = c.id AND m.user_id = v_uid)
    AND EXISTS (SELECT 1 FROM public.conversation_members m WHERE m.conversation_id = c.id AND m.user_id = p_other_user)
  LIMIT 1;

  IF v_conv IS NULL THEN
    INSERT INTO public.conversations (type, created_by)
    VALUES ('direct', v_uid)
    RETURNING id INTO v_conv;

    INSERT INTO public.conversation_members (conversation_id, user_id)
    VALUES (v_conv, v_uid), (v_conv, p_other_user);
  END IF;

  RETURN v_conv;
END;
$$;

CREATE OR REPLACE FUNCTION public.mark_conversation_read(p_conversation_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
BEGIN
  IF NOT public.is_conversation_member(p_conversation_id) THEN
    RAISE EXCEPTION 'Sem acesso a esta conversa' USING ERRCODE = '42501';
  END IF;

  UPDATE public.conversation_members cm
  SET last_read_at = now()
  WHERE cm.conversation_id = p_conversation_id AND cm.user_id = auth.uid();
END;
$$;

-- -----------------------------------------------------------------------------
-- 11. STOCK (gerência)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.set_product_stock(
  p_product_id uuid,
  p_quantity   int,
  p_reason     text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_prev int;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gerência pode alterar stock' USING ERRCODE = '42501';
  END IF;

  IF p_quantity < 0 THEN
    RAISE EXCEPTION 'A quantidade não pode ser negativa';
  END IF;

  INSERT INTO public.inventory (product_id, quantity)
  VALUES (p_product_id, p_quantity)
  ON CONFLICT (product_id) DO UPDATE
    SET quantity = EXCLUDED.quantity, updated_at = now()
  RETURNING (SELECT i.quantity FROM public.inventory i WHERE i.product_id = p_product_id)
  INTO v_prev;

  SELECT i.quantity INTO v_prev FROM public.inventory i WHERE i.product_id = p_product_id;

  INSERT INTO public.inventory_movements (
    product_id, type, quantity, previous_quantity, new_quantity, notes, created_by
  )
  VALUES (
    p_product_id, 'adjustment', 0, v_prev, p_quantity,
    COALESCE(NULLIF(btrim(p_reason), ''), 'Ajuste manual de stock'), auth.uid()
  );

  RETURN jsonb_build_object('product_id', p_product_id, 'quantity', p_quantity);
END;
$$;

-- -----------------------------------------------------------------------------
-- 12. DASHBOARD (gerência)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.dashboard_stats(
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
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gerência pode consultar indicadores' USING ERRCODE = '42501';
  END IF;

  RETURN jsonb_build_object(
    'period_from', v_from,
    'period_to', v_to,
    'sales_total_value', (
      SELECT COALESCE(SUM(s.total_amount), 0) FROM public.sales s
      WHERE s.created_at BETWEEN v_from AND v_to
    ),
    'sales_count', (
      SELECT COUNT(*) FROM public.sales s WHERE s.created_at BETWEEN v_from AND v_to
    ),
    'orders_count', (
      SELECT COUNT(*) FROM public.orders o WHERE o.created_at BETWEEN v_from AND v_to
    ),
    'orders_by_status', (
      SELECT COALESCE(jsonb_object_agg(t.status, t.qty), '{}'::jsonb)
      FROM (
        SELECT o.status::text AS status, COUNT(*) AS qty
        FROM public.orders o WHERE o.created_at BETWEEN v_from AND v_to
        GROUP BY o.status
      ) t
    ),
    'customers_count', (
      SELECT COUNT(*) FROM public.profiles p WHERE p.role = 'customer'
    ),
    'sellers_count', (
      SELECT COUNT(*) FROM public.profiles p WHERE p.role = 'seller' AND p.is_active = true
    ),
    'active_reservations', (
      SELECT COUNT(*) FROM public.reservations r WHERE r.status = 'active'
    ),
    'pending_discounts', (
      SELECT COUNT(*) FROM public.discount_requests d WHERE d.status = 'pending'
    ),
    'low_stock_products', (
      SELECT COALESCE(jsonb_agg(t), '[]'::jsonb)
      FROM (
        SELECT p.name, i.quantity, i.low_stock_threshold
        FROM public.inventory i
        JOIN public.products p ON p.id = i.product_id
        WHERE i.quantity <= i.low_stock_threshold
        ORDER BY i.quantity ASC
        LIMIT 20
      ) t
    ),
    'sales_by_seller', (
      SELECT COALESCE(jsonb_agg(t), '[]'::jsonb)
      FROM (
        SELECT pr.full_name AS seller, COUNT(*) AS sales, SUM(s.total_amount) AS value
        FROM public.sales s
        JOIN public.profiles pr ON pr.id = s.seller_id
        WHERE s.created_at BETWEEN v_from AND v_to
        GROUP BY pr.full_name
        ORDER BY SUM(s.total_amount) DESC
        LIMIT 20
      ) t
    ),
    'top_products', (
      SELECT COALESCE(jsonb_agg(t), '[]'::jsonb)
      FROM (
        SELECT si.product_snapshot->>'name' AS name, SUM(si.quantity) AS units, SUM(si.total_price) AS value
        FROM public.sale_items si
        JOIN public.sales s ON s.id = si.sale_id
        WHERE s.created_at BETWEEN v_from AND v_to
        GROUP BY si.product_snapshot->>'name'
        ORDER BY SUM(si.quantity) DESC
        LIMIT 10
      ) t
    )
  );
END;
$$;

-- -----------------------------------------------------------------------------
-- 13. SINCRONIZAÇÃO OFFLINE
-- Recebe a fila do dispositivo e processa cada operação de forma idempotente.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.sync_push(p_operations jsonb)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_uid   uuid := auth.uid();
  v_op    jsonb;
  v_local uuid;
  v_ent   text;
  v_res   jsonb;
  v_out   jsonb := '[]'::jsonb;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'É necessário iniciar sessão' USING ERRCODE = '28000';
  END IF;

  IF p_operations IS NULL OR jsonb_typeof(p_operations) <> 'array' THEN
    RAISE EXCEPTION 'Formato inválido';
  END IF;

  FOR v_op IN SELECT * FROM jsonb_array_elements(p_operations)
  LOOP
    v_local := (v_op->>'local_id')::uuid;
    v_ent   := v_op->>'entity';

    BEGIN
      IF v_ent = 'sale' THEN
        v_res := public.register_sale(
          (v_op->'payload')->'items',
          NULLIF(v_op->'payload'->>'customer_id', '')::uuid,
          v_op->'payload'->>'payment_method',
          COALESCE((v_op->'payload'->>'payment_status')::public.payment_status, 'pending'),
          v_op->'payload'->>'notes',
          v_op->>'local_id'
        );
      ELSIF v_ent = 'favorite' THEN
        INSERT INTO public.favorites (user_id, product_id)
        VALUES (v_uid, (v_op->'payload'->>'product_id')::uuid)
        ON CONFLICT (user_id, product_id) DO NOTHING;
        v_res := jsonb_build_object('ok', true);
      ELSIF v_ent = 'order' THEN
        v_res := public.place_order(
          (v_op->'payload')->'items',
          COALESCE(v_op->'payload'->>'delivery_method', 'pickup'),
          v_op->'payload'->>'delivery_address',
          v_op->'payload'->>'contact_phone',
          v_op->'payload'->>'notes',
          v_op->>'local_id'
        );
      ELSE
        RAISE EXCEPTION 'Entidade não suportada: %', v_ent;
      END IF;

      INSERT INTO public.sync_operations (user_id, local_id, entity, operation, payload, status, attempts)
      VALUES (v_uid, v_local, v_ent, 'create', v_op->'payload', 'synced', 1)
      ON CONFLICT (user_id, local_id, entity) DO UPDATE
        SET status = 'synced', attempts = public.sync_operations.attempts + 1, error_message = NULL;

      v_out := v_out || jsonb_build_object(
        'local_id', v_local, 'entity', v_ent, 'status', 'synced', 'result', v_res
      );
    EXCEPTION WHEN OTHERS THEN
      INSERT INTO public.sync_operations (user_id, local_id, entity, operation, payload, status, attempts, error_message)
      VALUES (v_uid, v_local, v_ent, 'create', v_op->'payload', 'failed', 1, SQLERRM)
      ON CONFLICT (user_id, local_id, entity) DO UPDATE
        SET status = 'failed',
            attempts = public.sync_operations.attempts + 1,
            error_message = SQLERRM;

      v_out := v_out || jsonb_build_object(
        'local_id', v_local, 'entity', v_ent, 'status', 'failed', 'error', SQLERRM
      );
    END;
  END LOOP;

  RETURN jsonb_build_object('count', jsonb_array_length(v_out), 'results', v_out);
END;
$$;

-- -----------------------------------------------------------------------------
-- 14. PROMOVER UTILIZADOR A GESTOR (bootstrap)
-- Só pode ser executada pelo dono do projeto (postgres/service_role).
-- Chamar no SQL Editor, nunca a partir do frontend.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.promote_to_manager(p_phone text)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_phone text := public.normalize_phone(p_phone);
  v_id    uuid;
BEGIN
  IF v_phone IS NULL THEN
    RAISE EXCEPTION 'Telefone inválido';
  END IF;

  SELECT p.id INTO v_id FROM public.profiles p WHERE p.phone = v_phone;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Nenhum perfil com o telefone %', v_phone;
  END IF;

  UPDATE public.profiles p SET role = 'manager', is_active = true WHERE p.id = v_id;

  INSERT INTO public.user_roles (user_id, role, assigned_by)
  VALUES (v_id, 'manager', v_id)
  ON CONFLICT (user_id) DO UPDATE SET role = 'manager', assigned_at = now();

  RETURN jsonb_build_object('user_id', v_id, 'role', 'manager');
END;
$$;

CREATE OR REPLACE FUNCTION public.promote_to_seller(p_phone text, p_region text DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_phone text := public.normalize_phone(p_phone);
  v_id    uuid;
BEGIN
  IF v_phone IS NULL THEN
    RAISE EXCEPTION 'Telefone inválido';
  END IF;

  SELECT p.id INTO v_id FROM public.profiles p WHERE p.phone = v_phone;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Nenhum perfil com o telefone %', v_phone;
  END IF;

  UPDATE public.profiles p SET role = 'seller' WHERE p.id = v_id;

  INSERT INTO public.user_roles (user_id, role, assigned_by)
  VALUES (v_id, 'seller', v_id)
  ON CONFLICT (user_id) DO UPDATE SET role = 'seller', assigned_at = now();

  INSERT INTO public.seller_profiles (id, region)
  VALUES (v_id, p_region)
  ON CONFLICT (id) DO NOTHING;

  RETURN jsonb_build_object('user_id', v_id, 'role', 'seller');
END;
$$;

-- -----------------------------------------------------------------------------
-- 15. REALTIME
-- -----------------------------------------------------------------------------
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_publication WHERE pubname = 'supabase_realtime') THEN
    CREATE PUBLICATION supabase_realtime;
  END IF;
END $$;

DO $$
DECLARE
  t text;
  tabelas text[] := ARRAY['messages', 'conversations', 'notifications', 'orders', 'posts', 'discount_requests'];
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

-- -----------------------------------------------------------------------------
-- 16. PERMISSÕES DE EXECUÇÃO
-- -----------------------------------------------------------------------------
GRANT EXECUTE ON FUNCTION public.my_profile()                        TO authenticated;
GRANT EXECUTE ON FUNCTION public.place_order(jsonb, text, text, text, text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.update_order_status(uuid, public.order_status, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.my_orders()                         TO authenticated;
GRANT EXECUTE ON FUNCTION public.create_reservation(jsonb, timestamptz, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.cancel_reservation(uuid)            TO authenticated;
GRANT EXECUTE ON FUNCTION public.register_sale(jsonb, uuid, text, public.payment_status, text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.seller_stats(timestamptz, timestamptz) TO authenticated;
GRANT EXECUTE ON FUNCTION public.link_customer_by_phone(text)        TO authenticated;
GRANT EXECUTE ON FUNCTION public.request_discount(uuid, numeric, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.decide_discount(uuid, boolean, numeric) TO authenticated;
GRANT EXECUTE ON FUNCTION public.get_or_create_direct_conversation(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.mark_conversation_read(uuid)        TO authenticated;
GRANT EXECUTE ON FUNCTION public.set_product_stock(uuid, int, text)  TO authenticated;
GRANT EXECUTE ON FUNCTION public.dashboard_stats(timestamptz, timestamptz) TO authenticated;
GRANT EXECUTE ON FUNCTION public.sync_push(jsonb)                    TO authenticated;
GRANT EXECUTE ON FUNCTION public.expire_reservations()               TO authenticated;

-- Funções de bootstrap: NÃO expor ao frontend
REVOKE ALL ON FUNCTION public.promote_to_manager(text) FROM PUBLIC, anon, authenticated;
REVOKE ALL ON FUNCTION public.promote_to_seller(text, text) FROM PUBLIC, anon, authenticated;


-- ###########################################################################
-- ##  PARTE 4 de 41 — DESIGNER (ESTÚDIO DE DESIGN)
-- ###########################################################################

-- =============================================================================
-- INUKA ANGOLA — MIGRAÇÃO 4/4 : DESIGNER (estúdio de design)
--
-- Cinco tabelas:
--   design_templates       modelos prontos, geridos pela gestão
--   design_projects        projetos do cliente (documento em jsonb, versionado)
--   design_assets          imagens carregadas pelo cliente (ficheiro no Storage)
--   design_versions        instantâneos do documento, para recuperação
--   designer_preferences   preferências do cliente (formato, fonte, snapping)
--
-- Decisões:
--   * O documento (páginas + elementos) vive num único jsonb. Um modelo
--     relacional de elementos obrigaria a reescrever N linhas a cada arrasto
--     do rato e não traria qualquer consulta que o produto precise.
--   * design_projects NÃO tem política de INSERT nem de UPDATE. Toda a escrita
--     passa pelas RPC (SECURITY DEFINER) que validam o dono e a versão. Assim
--     o cliente não consegue forjar `owner_id` nem saltar a concorrência
--     otimista incrementando `version` à mão.
--   * Isolamento estrito: cada cliente só vê e gere os seus projetos. Nem o
--     gestor lê projetos alheios — é o que o requisito pede.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. TABELAS
-- -----------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.design_templates (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  title       text NOT NULL,
  description text,
  category    text NOT NULL DEFAULT 'geral',
  format_key  text NOT NULL DEFAULT 'square',
  width       int  NOT NULL CHECK (width  BETWEEN 64 AND 8000),
  height      int  NOT NULL CHECK (height BETWEEN 64 AND 8000),
  pages       jsonb NOT NULL DEFAULT '[]'::jsonb,
  thumbnail   text,
  is_active   boolean NOT NULL DEFAULT true,
  sort_order  int NOT NULL DEFAULT 0,
  created_by  uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at  timestamptz NOT NULL DEFAULT now(),
  updated_at  timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT design_templates_title_not_empty CHECK (length(btrim(title)) > 0),
  CONSTRAINT design_templates_pages_array CHECK (jsonb_typeof(pages) = 'array')
);

CREATE TABLE IF NOT EXISTS public.design_projects (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_id      uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  title         text NOT NULL DEFAULT 'Sem título',
  format_key    text NOT NULL DEFAULT 'square',
  width         int  NOT NULL,
  height        int  NOT NULL,
  pages         jsonb NOT NULL DEFAULT '[]'::jsonb,
  thumbnail     text,
  template_id   uuid REFERENCES public.design_templates(id) ON DELETE SET NULL,
  version       int  NOT NULL DEFAULT 1,
  last_saved_at timestamptz,
  is_archived   boolean NOT NULL DEFAULT false,
  created_at    timestamptz NOT NULL DEFAULT now(),
  updated_at    timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT design_projects_title_not_empty CHECK (length(btrim(title)) > 0),
  CONSTRAINT design_projects_size CHECK (width BETWEEN 64 AND 8000 AND height BETWEEN 64 AND 8000),
  CONSTRAINT design_projects_pages_array CHECK (jsonb_typeof(pages) = 'array'),
  -- A miniatura é um data URL pequeno; 400 kB é o teto que o editor respeita.
  CONSTRAINT design_projects_thumbnail_size CHECK (thumbnail IS NULL OR length(thumbnail) <= 400000),
  CONSTRAINT design_projects_version_positive CHECK (version > 0)
);

CREATE TABLE IF NOT EXISTS public.design_assets (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  owner_id     uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  name         text NOT NULL,
  storage_path text NOT NULL UNIQUE,
  mime_type    text NOT NULL,
  size_bytes   bigint NOT NULL DEFAULT 0 CHECK (size_bytes >= 0),
  width        int,
  height       int,
  created_at   timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT design_assets_name_not_empty CHECK (length(btrim(name)) > 0),
  CONSTRAINT design_assets_mime_image CHECK (mime_type LIKE 'image/%')
);

-- 1.4 Histórico: instantâneos do documento.
--     Guardar é autosave a cada 1,3 s; gravar um instantâneo a cada gravação
--     encheria a tabela em minutos. O instantâneo automático é limitado a um
--     por cada 5 minutos (ver design_save) e a lista é podada a 30 por projeto.
--     O cliente pode ainda criar instantâneos manuais com etiqueta.
CREATE TABLE IF NOT EXISTS public.design_versions (
  id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  project_id uuid NOT NULL REFERENCES public.design_projects(id) ON DELETE CASCADE,
  owner_id   uuid NOT NULL REFERENCES auth.users(id) ON DELETE CASCADE,
  version    int  NOT NULL,
  title      text NOT NULL DEFAULT 'Sem título',
  pages      jsonb NOT NULL DEFAULT '[]'::jsonb,
  thumbnail  text,
  label      text,
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT design_versions_pages_array CHECK (jsonb_typeof(pages) = 'array'),
  CONSTRAINT design_versions_version_positive CHECK (version > 0)
);

-- 1.5 Preferências: uma linha por utilizador.
CREATE TABLE IF NOT EXISTS public.designer_preferences (
  user_id         uuid PRIMARY KEY REFERENCES auth.users(id) ON DELETE CASCADE,
  last_format_key text NOT NULL DEFAULT 'square',
  last_font       text NOT NULL DEFAULT 'Inter',
  snap_enabled    boolean NOT NULL DEFAULT true,
  grid_size       int NOT NULL DEFAULT 8 CHECK (grid_size BETWEEN 1 AND 200),
  updated_at      timestamptz NOT NULL DEFAULT now()
);

-- -----------------------------------------------------------------------------
-- 2. ÍNDICES
-- -----------------------------------------------------------------------------
CREATE INDEX IF NOT EXISTS idx_design_versions_project
  ON public.design_versions (project_id, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_design_projects_owner
  ON public.design_projects (owner_id, updated_at DESC)
  WHERE is_archived = false;

CREATE INDEX IF NOT EXISTS idx_design_projects_owner_all
  ON public.design_projects (owner_id);

CREATE INDEX IF NOT EXISTS idx_design_assets_owner
  ON public.design_assets (owner_id, created_at DESC);

CREATE INDEX IF NOT EXISTS idx_design_templates_active
  ON public.design_templates (sort_order, title)
  WHERE is_active = true;

-- -----------------------------------------------------------------------------
-- 3. TRIGGERS
-- -----------------------------------------------------------------------------
DROP TRIGGER IF EXISTS trg_design_projects_updated_at ON public.design_projects;
CREATE TRIGGER trg_design_projects_updated_at
  BEFORE UPDATE ON public.design_projects
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

DROP TRIGGER IF EXISTS trg_design_templates_updated_at ON public.design_templates;
CREATE TRIGGER trg_design_templates_updated_at
  BEFORE UPDATE ON public.design_templates
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

-- -----------------------------------------------------------------------------
-- 4. ROW LEVEL SECURITY
-- -----------------------------------------------------------------------------
ALTER TABLE public.design_projects  ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.design_templates ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.design_assets    ENABLE ROW LEVEL SECURITY;

-- 4.1 Projetos: dono único. Sem INSERT/UPDATE — escreve-se só por RPC.
DROP POLICY IF EXISTS design_projects_select ON public.design_projects;
CREATE POLICY design_projects_select ON public.design_projects
  FOR SELECT TO authenticated
  USING (owner_id = auth.uid());

DROP POLICY IF EXISTS design_projects_delete ON public.design_projects;
CREATE POLICY design_projects_delete ON public.design_projects
  FOR DELETE TO authenticated
  USING (owner_id = auth.uid());

-- 4.2 Modelos: leitura para todos os autenticados, gestão só para o gestor.
DROP POLICY IF EXISTS design_templates_select ON public.design_templates;
CREATE POLICY design_templates_select ON public.design_templates
  FOR SELECT TO authenticated
  USING (is_active = true OR public.is_manager());

DROP POLICY IF EXISTS design_templates_write ON public.design_templates;
CREATE POLICY design_templates_write ON public.design_templates
  FOR ALL TO authenticated
  USING (public.is_manager())
  WITH CHECK (public.is_manager());

-- 4.3 Uploads: o cliente gere os seus; o gestor pode ler (suporte).
DROP POLICY IF EXISTS design_assets_select ON public.design_assets;
CREATE POLICY design_assets_select ON public.design_assets
  FOR SELECT TO authenticated
  USING (owner_id = auth.uid());

DROP POLICY IF EXISTS design_assets_insert ON public.design_assets;
CREATE POLICY design_assets_insert ON public.design_assets
  FOR INSERT TO authenticated
  WITH CHECK (owner_id = auth.uid());

DROP POLICY IF EXISTS design_assets_update ON public.design_assets;
CREATE POLICY design_assets_update ON public.design_assets
  FOR UPDATE TO authenticated
  USING (owner_id = auth.uid())
  WITH CHECK (owner_id = auth.uid());

DROP POLICY IF EXISTS design_assets_delete ON public.design_assets;
CREATE POLICY design_assets_delete ON public.design_assets
  FOR DELETE TO authenticated
  USING (owner_id = auth.uid());

-- 4.4 Histórico: leitura só do dono. Sem INSERT/UPDATE/DELETE — escreve-se
--     apenas dentro das funções SECURITY DEFINER (design_save, snapshot,
--     restore), para o cliente não forjar instantâneos nem apagar o rasto.
ALTER TABLE public.design_versions ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS design_versions_select ON public.design_versions;
CREATE POLICY design_versions_select ON public.design_versions
  FOR SELECT TO authenticated
  USING (owner_id = auth.uid());

-- 4.5 Preferências: cada utilizador tem exatamente a sua linha.
ALTER TABLE public.designer_preferences ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS designer_preferences_select ON public.designer_preferences;
CREATE POLICY designer_preferences_select ON public.designer_preferences
  FOR SELECT TO authenticated
  USING (user_id = auth.uid());

DROP POLICY IF EXISTS designer_preferences_insert ON public.designer_preferences;
CREATE POLICY designer_preferences_insert ON public.designer_preferences
  FOR INSERT TO authenticated
  WITH CHECK (user_id = auth.uid());

DROP POLICY IF EXISTS designer_preferences_update ON public.designer_preferences;
CREATE POLICY designer_preferences_update ON public.designer_preferences
  FOR UPDATE TO authenticated
  USING (user_id = auth.uid())
  WITH CHECK (user_id = auth.uid());

-- -----------------------------------------------------------------------------
-- 5. STORAGE — bucket privado para imagens do designer
--    Caminho: design-assets/{user_id}/{uuid}.{ext}
-- -----------------------------------------------------------------------------
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM information_schema.schemata WHERE schema_name = 'storage') THEN
    RAISE NOTICE 'Schema storage inexistente — políticas de Storage do designer ignoradas.';
    RETURN;
  END IF;

  INSERT INTO storage.buckets (id, name, public)
  VALUES ('design-assets', 'design-assets', false)
  ON CONFLICT (id) DO NOTHING;

  BEGIN
    DROP POLICY IF EXISTS "inuka_design_assets_read"   ON storage.objects;
    DROP POLICY IF EXISTS "inuka_design_assets_insert" ON storage.objects;
    DROP POLICY IF EXISTS "inuka_design_assets_update" ON storage.objects;
    DROP POLICY IF EXISTS "inuka_design_assets_delete" ON storage.objects;
  EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE 'Sem permissão para gerir políticas de storage.objects.';
  END;

  -- Bucket privado: nem o dono lê sem política. A pasta tem de ser o seu uid.
  CREATE POLICY "inuka_design_assets_read" ON storage.objects
    FOR SELECT TO authenticated
    USING (
      bucket_id = 'design-assets'
      AND (storage.foldername(name))[1] = auth.uid()::text
    );

  CREATE POLICY "inuka_design_assets_insert" ON storage.objects
    FOR INSERT TO authenticated
    WITH CHECK (
      bucket_id = 'design-assets'
      AND (storage.foldername(name))[1] = auth.uid()::text
    );

  CREATE POLICY "inuka_design_assets_update" ON storage.objects
    FOR UPDATE TO authenticated
    USING (
      bucket_id = 'design-assets'
      AND (storage.foldername(name))[1] = auth.uid()::text
    )
    WITH CHECK (
      bucket_id = 'design-assets'
      AND (storage.foldername(name))[1] = auth.uid()::text
    );

  CREATE POLICY "inuka_design_assets_delete" ON storage.objects
    FOR DELETE TO authenticated
    USING (
      bucket_id = 'design-assets'
      AND (storage.foldername(name))[1] = auth.uid()::text
    );
END $$;

-- -----------------------------------------------------------------------------
-- 6. LÓGICA DE NEGÓCIO
-- -----------------------------------------------------------------------------

-- 6.1 Criar projeto
CREATE OR REPLACE FUNCTION public.design_create(
  p_title       text DEFAULT 'Sem título',
  p_format_key  text DEFAULT 'square',
  p_width       int  DEFAULT 1080,
  p_height      int  DEFAULT 1080,
  p_pages       jsonb DEFAULT '[]'::jsonb,
  p_template_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_uid    uuid := auth.uid();
  v_pages  jsonb := COALESCE(p_pages, '[]'::jsonb);
  v_row    public.design_projects;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'NAO_AUTENTICADO';
  END IF;

  IF jsonb_typeof(v_pages) <> 'array' THEN
    RAISE EXCEPTION 'PAGINAS_INVALIDAS';
  END IF;

  IF p_width NOT BETWEEN 64 AND 8000 OR p_height NOT BETWEEN 64 AND 8000 THEN
    RAISE EXCEPTION 'DIMENSOES_INVALIDAS';
  END IF;

  -- Modelo inexistente ou desativado não bloqueia a criação: fica sem origem.
  IF p_template_id IS NOT NULL AND NOT EXISTS (
    SELECT 1 FROM public.design_templates
    WHERE id = p_template_id AND is_active = true
  ) THEN
    p_template_id := NULL;
  END IF;

  INSERT INTO public.design_projects (
    owner_id, title, format_key, width, height, pages, template_id, version, last_saved_at
  )
  VALUES (
    v_uid,
    COALESCE(NULLIF(btrim(p_title), ''), 'Sem título'),
    COALESCE(NULLIF(btrim(p_format_key), ''), 'square'),
    p_width,
    p_height,
    v_pages,
    p_template_id,
    1,
    now()
  )
  RETURNING * INTO v_row;

  RETURN to_jsonb(v_row);
END;
$$;

-- 6.1b Podar o histórico: mantém os N instantâneos mais recentes.
--      Chamada de dentro de design_save e design_snapshot; não é exposta ao
--      cliente (sem GRANT), por isso não aparece em /rest/v1/rpc.
CREATE OR REPLACE FUNCTION public.design_versions_prune(p_id uuid, p_manter int DEFAULT 30)
RETURNS int
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_apagadas int;
BEGIN
  WITH vivos AS (
    SELECT id
    FROM public.design_versions
    WHERE project_id = p_id
    ORDER BY created_at DESC
    LIMIT GREATEST(1, p_manter)
  )
  DELETE FROM public.design_versions dv
  WHERE dv.project_id = p_id
    AND dv.id NOT IN (SELECT id FROM vivos);

  GET DIAGNOSTICS v_apagadas = ROW_COUNT;
  RETURN v_apagadas;
END;
$$;

-- 6.2 Guardar projeto (concorrência otimista por versão)
--     Devolve {conflict:false, version, updated_at} quando grava.
--     Devolve {conflict:true, version, updated_at, pages, title} quando a versão
--     esperada já não é a atual — o cliente decide entre recarregar ou duplicar.
CREATE OR REPLACE FUNCTION public.design_save(
  p_id               uuid,
  p_pages            jsonb,
  p_title            text DEFAULT NULL,
  p_thumbnail        text DEFAULT NULL,
  p_expected_version int  DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_uid   uuid := auth.uid();
  v_row   public.design_projects;
  v_pages jsonb := COALESCE(p_pages, '[]'::jsonb);
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'NAO_AUTENTICADO';
  END IF;

  IF jsonb_typeof(v_pages) <> 'array' THEN
    RAISE EXCEPTION 'PAGINAS_INVALIDAS';
  END IF;

  SELECT * INTO v_row
  FROM public.design_projects
  WHERE id = p_id AND owner_id = v_uid
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'NAO_ENCONTRADO';
  END IF;

  IF p_expected_version IS NOT NULL AND p_expected_version <> v_row.version THEN
    RETURN jsonb_build_object(
      'conflict',   true,
      'version',    v_row.version,
      'updated_at', v_row.updated_at,
      'title',      v_row.title,
      'pages',      v_row.pages
    );
  END IF;

  UPDATE public.design_projects
     SET pages         = v_pages,
         title         = COALESCE(NULLIF(btrim(COALESCE(p_title, '')), ''), title),
         thumbnail     = COALESCE(p_thumbnail, thumbnail),
         version       = version + 1,
         last_saved_at = now()
   WHERE id = p_id
  RETURNING * INTO v_row;

  -- Instantâneo automático, no máximo um a cada 5 minutos. Um erro aqui não
  -- pode fazer falhar a gravação: o documento já está persistido.
  BEGIN
    IF NOT EXISTS (
      SELECT 1 FROM public.design_versions
      WHERE project_id = p_id AND created_at > now() - interval '5 minutes'
    ) THEN
      INSERT INTO public.design_versions (project_id, owner_id, version, title, pages, thumbnail, label)
      VALUES (p_id, v_uid, v_row.version, v_row.title, v_row.pages, v_row.thumbnail, 'auto');

      PERFORM public.design_versions_prune(p_id, 30);
    END IF;
  EXCEPTION WHEN OTHERS THEN
    NULL;
  END;

  RETURN jsonb_build_object(
    'conflict',   false,
    'version',    v_row.version,
    'updated_at', v_row.updated_at,
    'saved_at',   v_row.last_saved_at
  );
END;
$$;

-- 6.3 Duplicar projeto
CREATE OR REPLACE FUNCTION public.design_duplicate(p_id uuid)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_src public.design_projects;
  v_new uuid;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'NAO_AUTENTICADO';
  END IF;

  SELECT * INTO v_src
  FROM public.design_projects
  WHERE id = p_id AND owner_id = v_uid;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'NAO_ENCONTRADO';
  END IF;

  INSERT INTO public.design_projects (
    owner_id, title, format_key, width, height, pages, thumbnail, template_id, version, last_saved_at
  )
  VALUES (
    v_uid,
    left(v_src.title || ' (cópia)', 120),
    v_src.format_key,
    v_src.width,
    v_src.height,
    v_src.pages,
    v_src.thumbnail,
    v_src.template_id,
    1,
    now()
  )
  RETURNING id INTO v_new;

  RETURN v_new;
END;
$$;

-- 6.4 Apagar projeto (definitivo — o cliente pediu-o explicitamente)
CREATE OR REPLACE FUNCTION public.design_delete(p_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_uid uuid := auth.uid();
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'NAO_AUTENTICADO';
  END IF;

  DELETE FROM public.design_projects
  WHERE id = p_id AND owner_id = v_uid;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'NAO_ENCONTRADO';
  END IF;
END;
$$;

-- 6.5 Renomear (operação leve, sem tocar no documento)
CREATE OR REPLACE FUNCTION public.design_rename(p_id uuid, p_title text)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_uid uuid := auth.uid();
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'NAO_AUTENTICADO';
  END IF;

  UPDATE public.design_projects
     SET title = COALESCE(NULLIF(btrim(COALESCE(p_title, '')), ''), title)
   WHERE id = p_id AND owner_id = v_uid;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'NAO_ENCONTRADO';
  END IF;
END;
$$;

-- 6.6 Publicar um projeto como modelo (só gestão)
--     É isto que alimenta a galeria de modelos vista pelos clientes.
CREATE OR REPLACE FUNCTION public.design_publish_template(
  p_project_id uuid,
  p_title      text DEFAULT NULL,
  p_category   text DEFAULT 'geral'
)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_uid  uuid := auth.uid();
  v_proj public.design_projects;
  v_novo uuid;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'NAO_AUTENTICADO';
  END IF;

  IF NOT COALESCE(public.is_manager(), false) THEN
    RAISE EXCEPTION 'SEM_PERMISSAO';
  END IF;

  SELECT * INTO v_proj
  FROM public.design_projects
  WHERE id = p_project_id AND owner_id = v_uid;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'NAO_ENCONTRADO';
  END IF;

  INSERT INTO public.design_templates (
    title, description, category, format_key, width, height, pages, thumbnail, created_by
  )
  VALUES (
    COALESCE(NULLIF(btrim(COALESCE(p_title, '')), ''), v_proj.title),
    'Modelo publicado a partir de um projeto.',
    COALESCE(NULLIF(btrim(COALESCE(p_category, '')), ''), 'geral'),
    v_proj.format_key,
    v_proj.width,
    v_proj.height,
    v_proj.pages,
    v_proj.thumbnail,
    v_uid
  )
  RETURNING id INTO v_novo;

  RETURN v_novo;
END;
$$;

-- 6.7 Criar um instantâneo manual (botão "Guardar versão")
CREATE OR REPLACE FUNCTION public.design_snapshot(p_id uuid, p_label text DEFAULT NULL)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_row public.design_projects;
  v_new uuid;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'NAO_AUTENTICADO';
  END IF;

  SELECT * INTO v_row
  FROM public.design_projects
  WHERE id = p_id AND owner_id = v_uid;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'NAO_ENCONTRADO';
  END IF;

  INSERT INTO public.design_versions (project_id, owner_id, version, title, pages, thumbnail, label)
  VALUES (
    p_id,
    v_uid,
    v_row.version,
    v_row.title,
    v_row.pages,
    v_row.thumbnail,
    NULLIF(btrim(COALESCE(p_label, '')), '')
  )
  RETURNING id INTO v_new;

  PERFORM public.design_versions_prune(p_id, 30);
  RETURN v_new;
END;
$$;

-- 6.8 Listar o histórico de um projeto (sem o documento, que é pesado)
CREATE OR REPLACE FUNCTION public.design_versions_list(p_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_out jsonb;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'NAO_AUTENTICADO';
  END IF;

  IF NOT EXISTS (
    SELECT 1 FROM public.design_projects WHERE id = p_id AND owner_id = v_uid
  ) THEN
    RAISE EXCEPTION 'NAO_ENCONTRADO';
  END IF;

  SELECT coalesce(jsonb_agg(item ORDER BY (item->>'created_at') DESC), '[]'::jsonb)
  INTO v_out
  FROM (
    SELECT jsonb_build_object(
             'id',         dv.id,
             'version',    dv.version,
             'title',      dv.title,
             'label',      dv.label,
             'created_at', dv.created_at,
             'thumbnail',  dv.thumbnail,
             'paginas',    jsonb_array_length(dv.pages),
             'elementos',  (
               SELECT coalesce(sum(jsonb_array_length(pg->'elements')), 0)
               FROM jsonb_array_elements(dv.pages) AS pg
               WHERE jsonb_typeof(pg->'elements') = 'array'
             )
           ) AS item
    FROM public.design_versions dv
    WHERE dv.project_id = p_id AND dv.owner_id = v_uid
    LIMIT 60
  ) t;

  RETURN v_out;
END;
$$;

-- 6.9 Restaurar uma versão anterior
--     Copia o documento da versão para o projeto, sobe a versão (para que
--     outros separadores detetem o conflito) e guarda o estado anterior como
--     instantâneo, para que a própria restauração seja reversível.
CREATE OR REPLACE FUNCTION public.design_restore_version(p_id uuid, p_version_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_ver public.design_versions;
  v_row public.design_projects;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'NAO_AUTENTICADO';
  END IF;

  SELECT * INTO v_ver
  FROM public.design_versions
  WHERE id = p_version_id AND project_id = p_id AND owner_id = v_uid;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'VERSAO_NAO_ENCONTRADA';
  END IF;

  SELECT * INTO v_row
  FROM public.design_projects
  WHERE id = p_id AND owner_id = v_uid
  FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'NAO_ENCONTRADO';
  END IF;

  -- Guarda o estado atual antes de o substituir.
  INSERT INTO public.design_versions (project_id, owner_id, version, title, pages, thumbnail, label)
  VALUES (p_id, v_uid, v_row.version, v_row.title, v_row.pages, v_row.thumbnail, 'antes de restaurar');

  UPDATE public.design_projects
     SET pages         = v_ver.pages,
         title         = v_ver.title,
         thumbnail     = COALESCE(v_ver.thumbnail, thumbnail),
         version       = version + 1,
         last_saved_at = now()
   WHERE id = p_id
  RETURNING * INTO v_row;

  PERFORM public.design_versions_prune(p_id, 30);

  RETURN jsonb_build_object(
    'version',      v_row.version,
    'title',        v_row.title,
    'pages',        v_row.pages,
    'updated_at',   v_row.updated_at,
    'restaurado_de', v_ver.version
  );
END;
$$;

-- -----------------------------------------------------------------------------
-- 7. PERMISSÕES
-- -----------------------------------------------------------------------------
GRANT SELECT, DELETE ON public.design_projects  TO authenticated;
GRANT SELECT         ON public.design_templates TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.design_assets TO authenticated;
GRANT SELECT         ON public.design_versions TO authenticated;
GRANT SELECT, INSERT, UPDATE ON public.designer_preferences TO authenticated;

GRANT EXECUTE ON FUNCTION public.design_create(text, text, int, int, jsonb, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.design_save(uuid, jsonb, text, text, int)          TO authenticated;
GRANT EXECUTE ON FUNCTION public.design_duplicate(uuid)                             TO authenticated;
GRANT EXECUTE ON FUNCTION public.design_delete(uuid)                                TO authenticated;
GRANT EXECUTE ON FUNCTION public.design_rename(uuid, text)                          TO authenticated;
GRANT EXECUTE ON FUNCTION public.design_publish_template(uuid, text, text)          TO authenticated;
GRANT EXECUTE ON FUNCTION public.design_snapshot(uuid, text)                        TO authenticated;
GRANT EXECUTE ON FUNCTION public.design_versions_list(uuid)                         TO authenticated;
GRANT EXECUTE ON FUNCTION public.design_restore_version(uuid, uuid)                 TO authenticated;

-- -----------------------------------------------------------------------------
-- 8. O ESTÚDIO É SÓ DA GESTÃO
-- -----------------------------------------------------------------------------
-- A rota /designer já é fechada no servidor (proxy + guarda na página), mas isso
-- é a interface. Sem esta guarda, um colaborador autenticado podia chamar
-- `design_create` pela API REST e criar projetos que nunca conseguiria abrir —
-- lixo na base de dados e uma permissão que o produto diz que não existe.
--
-- A guarda vive num gatilho, não em cada função: todas as escritas do estúdio
-- (criar, gravar, duplicar, renomear, restaurar) passam por `design_projects`,
-- por isso um gatilho cobre também qualquer código futuro que se esqueça de
-- verificar. `design_publish_template` já tinha a sua própria verificação.
--
-- `auth.uid() IS NULL` (service_role, scripts, SQL Editor) continua a escrever:
-- aí não há utilizador a quem negar, e o RLS já barra o anónimo.
CREATE OR REPLACE FUNCTION public.design_projects_so_gestao()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF auth.uid() IS NOT NULL AND NOT COALESCE(public.is_manager(), false) THEN
    RAISE EXCEPTION 'SEM_PERMISSAO';
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS design_projects_so_gestao ON public.design_projects;
CREATE TRIGGER design_projects_so_gestao
  BEFORE INSERT OR UPDATE ON public.design_projects
  FOR EACH ROW EXECUTE FUNCTION public.design_projects_so_gestao();


-- ###########################################################################
-- ##  PARTE 5 de 41 — GESTÃO MULTIPROVINCIAL
-- ###########################################################################

-- =============================================================================
-- INUKA ANGOLA — MIGRAÇÃO 5/5 : GESTÃO MULTIPROVINCIAL
-- =============================================================================
-- O que esta migração acrescenta:
--   1. Tabela `provincias` (18 províncias de Angola) que funciona também como
--      registo de delegações.
--   2. `provincia_id` em perfis, produtos, stock, movimentos, encomendas,
--      reservas, vendas e distribuidores.
--   3. Funções de identidade provincial: my_province(), is_national(),
--      can_see_province(), can_manage_province().
--   4. RLS reescrita: cada utilizador provincial só vê a sua província;
--      a administração nacional vê tudo.
--   5. Stock por província (uma linha de inventário por produto e província)
--      e transferências entre províncias com aprovação nacional.
--   6. Código de referência único por pessoa (`profiles.referencia`).
--
-- PRINCÍPIO: nada é apagado. Os registos existentes são preservados e ficam
-- atribuídos de forma DETERMINÍSTICA (nunca aleatória) à província-sede.
--
-- É idempotente: pode ser executada mais do que uma vez.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. PROVÍNCIAS / DELEGAÇÕES
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.provincias (
  id                 uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  nome               text NOT NULL UNIQUE,
  codigo             text NOT NULL UNIQUE,
  slug               text NOT NULL UNIQUE,
  capital            text,
  -- Dados da delegação. Uma província activa com delegação é, na prática,
  -- uma delegação da INUKA.
  delegacao_nome     text,
  delegacao_endereco text,
  delegacao_telefone text,
  is_default         boolean NOT NULL DEFAULT false,
  is_active          boolean NOT NULL DEFAULT true,
  created_at         timestamptz NOT NULL DEFAULT now(),
  updated_at         timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT provincias_codigo_format CHECK (codigo ~ '^[A-Z]{3}$'),
  CONSTRAINT provincias_slug_format   CHECK (slug ~ '^[a-z0-9-]+$')
);

-- Só pode existir uma província-sede (destino dos registos antigos).
CREATE UNIQUE INDEX IF NOT EXISTS provincias_uma_sede
  ON public.provincias (is_default) WHERE is_default;

INSERT INTO public.provincias (nome, codigo, slug, capital, delegacao_nome, is_default)
VALUES
  ('Bengo',          'BGO', 'bengo',          'Caxito',       'Delegação do Bengo',          false),
  ('Benguela',       'BGL', 'benguela',       'Benguela',     'Delegação de Benguela',       false),
  ('Bié',            'BIE', 'bie',            'Kuito',        'Delegação do Bié',            false),
  ('Cabinda',        'CAB', 'cabinda',        'Cabinda',      'Delegação de Cabinda',        false),
  ('Cuando Cubango', 'CCU', 'cuando-cubango', 'Menongue',     'Delegação do Cuando Cubango', false),
  ('Cuanza Norte',   'CNO', 'cuanza-norte',   'N''dalatando', 'Delegação do Cuanza Norte',   false),
  ('Cuanza Sul',     'CSU', 'cuanza-sul',     'Sumbe',        'Delegação do Cuanza Sul',     false),
  ('Cunene',         'CNN', 'cunene',         'Ondjiva',      'Delegação do Cunene',         false),
  ('Huambo',         'HUA', 'huambo',         'Huambo',       'Delegação do Huambo',         false),
  ('Huíla',          'HLA', 'huila',          'Lubango',      'Delegação da Huíla',          false),
  ('Luanda',         'LDA', 'luanda',         'Luanda',       'Delegação de Luanda',         true),
  ('Lunda Norte',    'LNO', 'lunda-norte',    'Dundo',        'Delegação da Lunda Norte',    false),
  ('Lunda Sul',      'LSU', 'lunda-sul',      'Saurimo',      'Delegação da Lunda Sul',      false),
  ('Malanje',        'MAL', 'malanje',        'Malanje',      'Delegação de Malanje',        false),
  ('Moxico',         'MOX', 'moxico',         'Luena',        'Delegação do Moxico',         false),
  ('Namibe',         'NAM', 'namibe',         'Moçâmedes',    'Delegação do Namibe',         false),
  ('Uíge',           'UIG', 'uige',           'Uíge',         'Delegação do Uíge',           false),
  ('Zaire',          'ZAI', 'zaire',          'Mbanza Kongo', 'Delegação do Zaire',          false)
ON CONFLICT (codigo) DO NOTHING;

-- -----------------------------------------------------------------------------
-- 2. COLUNAS DE PROVÍNCIA
-- -----------------------------------------------------------------------------
-- Perfis: `NULL` = ainda não atribuído (vê tudo, como hoje). A administração
-- nacional marca-se com `is_national_admin`.
ALTER TABLE public.profiles
  ADD COLUMN IF NOT EXISTS provincia_id      uuid REFERENCES public.provincias(id) ON DELETE SET NULL,
  ADD COLUMN IF NOT EXISTS is_national_admin boolean NOT NULL DEFAULT false,
  ADD COLUMN IF NOT EXISTS referencia        text;

-- Produtos: `NULL` = produto nacional, visível em todas as províncias.
ALTER TABLE public.products
  ADD COLUMN IF NOT EXISTS provincia_id uuid REFERENCES public.provincias(id) ON DELETE SET NULL;

-- Stock: uma linha por (produto, província). `NULL` = armazém-sede (legado).
ALTER TABLE public.inventory
  ADD COLUMN IF NOT EXISTS provincia_id uuid REFERENCES public.provincias(id) ON DELETE SET NULL;

ALTER TABLE public.inventory_movements
  ADD COLUMN IF NOT EXISTS provincia_id uuid REFERENCES public.provincias(id) ON DELETE SET NULL;

ALTER TABLE public.orders
  ADD COLUMN IF NOT EXISTS provincia_id uuid REFERENCES public.provincias(id) ON DELETE SET NULL;

ALTER TABLE public.reservations
  ADD COLUMN IF NOT EXISTS provincia_id uuid REFERENCES public.provincias(id) ON DELETE SET NULL;

ALTER TABLE public.sales
  ADD COLUMN IF NOT EXISTS provincia_id uuid REFERENCES public.provincias(id) ON DELETE SET NULL;

ALTER TABLE public.seller_profiles
  ADD COLUMN IF NOT EXISTS provincia_id uuid REFERENCES public.provincias(id) ON DELETE SET NULL;

-- O stock deixou de ser único por produto: passa a ser único por
-- (produto, província). A linha da sede (provincia_id NULL) mantém-se única.
ALTER TABLE public.inventory DROP CONSTRAINT IF EXISTS inventory_product_id_key;
CREATE UNIQUE INDEX IF NOT EXISTS inventory_produto_provincia
  ON public.inventory (product_id, provincia_id) WHERE provincia_id IS NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS inventory_produto_sede
  ON public.inventory (product_id) WHERE provincia_id IS NULL;

CREATE INDEX IF NOT EXISTS idx_profiles_provincia   ON public.profiles (provincia_id);
CREATE INDEX IF NOT EXISTS idx_products_provincia   ON public.products (provincia_id);
CREATE INDEX IF NOT EXISTS idx_inventory_provincia  ON public.inventory (provincia_id);
CREATE INDEX IF NOT EXISTS idx_movements_provincia  ON public.inventory_movements (provincia_id);
CREATE INDEX IF NOT EXISTS idx_orders_provincia     ON public.orders (provincia_id);
CREATE INDEX IF NOT EXISTS idx_sales_provincia      ON public.sales (provincia_id);
CREATE INDEX IF NOT EXISTS idx_reservas_provincia   ON public.reservations (provincia_id);
CREATE UNIQUE INDEX IF NOT EXISTS idx_profiles_referencia
  ON public.profiles (referencia) WHERE referencia IS NOT NULL;

-- -----------------------------------------------------------------------------
-- 3. CÓDIGO DE REFERÊNCIA
-- -----------------------------------------------------------------------------
-- Cada pessoa (colaborador ou cliente) recebe uma referência legível e única,
-- com o código da província. Ex.: INK-UIG-00042.
CREATE SEQUENCE IF NOT EXISTS public.referencia_seq START 1;

CREATE OR REPLACE FUNCTION public.gerar_referencia(p_provincia_id uuid)
RETURNS text
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_codigo text;
BEGIN
  SELECT pr.codigo INTO v_codigo
  FROM public.provincias pr WHERE pr.id = p_provincia_id;

  RETURN 'INK-' || COALESCE(v_codigo, 'NAC') || '-'
      || lpad(nextval('public.referencia_seq')::text, 5, '0');
END;
$$;

CREATE OR REPLACE FUNCTION public.fill_referencia()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_codigo text;
BEGIN
  SELECT pr.codigo INTO v_codigo
  FROM public.provincias pr WHERE pr.id = NEW.provincia_id;

  IF NEW.referencia IS NULL OR btrim(NEW.referencia) = '' THEN
    NEW.referencia := public.gerar_referencia(NEW.provincia_id);
    RETURN NEW;
  END IF;

  -- Mudou de província: o prefixo acompanha, o número NÃO.
  -- `INK-NAC-00003` → `INK-UIG-00003`. O número é a identidade da pessoa e
  -- pode já estar impresso num cartão; o prefixo é que diz a que delegação
  -- pertence. Sem isto, quem foi atribuído depois da migração ficava com o
  -- prefixo `NAC` para sempre.
  IF TG_OP = 'UPDATE' AND NEW.provincia_id IS DISTINCT FROM OLD.provincia_id THEN
    NEW.referencia := regexp_replace(
      NEW.referencia,
      '^INK-[A-Z]{3}-',
      'INK-' || COALESCE(v_codigo, 'NAC') || '-'
    );
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_fill_referencia ON public.profiles;
CREATE TRIGGER trg_fill_referencia
BEFORE INSERT OR UPDATE OF provincia_id ON public.profiles
FOR EACH ROW EXECUTE FUNCTION public.fill_referencia();

-- O registo pode indicar a província nos metadados (slug, código ou nome).
-- Se não indicar, fica sem província e o gestor atribui depois.
CREATE OR REPLACE FUNCTION public.handle_new_user()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_chave text := NULLIF(btrim(COALESCE(
    NEW.raw_user_meta_data->>'provincia_slug',
    NEW.raw_user_meta_data->>'provincia',
    NEW.raw_user_meta_data->>'province'
  )), '');
  v_prov uuid;
BEGIN
  IF v_chave IS NOT NULL THEN
    SELECT pr.id INTO v_prov
    FROM public.provincias pr
    WHERE pr.slug = lower(v_chave)
       OR pr.codigo = upper(v_chave)
       OR pr.nome ILIKE v_chave
    LIMIT 1;
  END IF;

  INSERT INTO public.profiles (id, role, full_name, phone, email, neighborhood, provincia_id)
  VALUES (
    NEW.id,
    'customer'::public.user_role,
    COALESCE(NULLIF(btrim(NEW.raw_user_meta_data->>'full_name'), ''), split_part(COALESCE(NEW.email, 'Utilizador'), '@', 1)),
    public.normalize_phone(COALESCE(NEW.raw_user_meta_data->>'phone', NEW.phone)),
    NEW.email,
    NULLIF(btrim(NEW.raw_user_meta_data->>'neighborhood'), ''),
    v_prov
  )
  ON CONFLICT (id) DO NOTHING;
  RETURN NEW;
END;
$$;

-- -----------------------------------------------------------------------------
-- 4. IDENTIDADE PROVINCIAL (funções de apoio ao RLS)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.my_province()
RETURNS uuid
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT p.provincia_id FROM public.profiles p WHERE p.id = auth.uid();
$$;

-- Administração nacional: marcada explicitamente OU sem província atribuída.
-- O segundo caso protege as contas que já existiam antes desta migração —
-- nenhuma delas fica sem acesso por não ter província.
CREATE OR REPLACE FUNCTION public.is_national()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT COALESCE(
    (SELECT p.is_national_admin OR p.provincia_id IS NULL
     FROM public.profiles p WHERE p.id = auth.uid()),
    false
  );
$$;

-- Posso VER um registo desta província?
--   - administração nacional / sem província: vê tudo
--   - registo nacional (provincia_id NULL): visível a todos
--   - caso contrário: só a minha província
CREATE OR REPLACE FUNCTION public.can_see_province(p_provincia_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT public.is_national()
      OR p_provincia_id IS NULL
      OR p_provincia_id = public.my_province();
$$;

-- Posso GERIR um registo desta província?
-- (gerir é mais restrito do que ver: um registo nacional só é gerível pela
-- administração nacional)
CREATE OR REPLACE FUNCTION public.can_manage_province(p_provincia_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT public.is_national()
      OR (p_provincia_id IS NOT NULL AND p_provincia_id = public.my_province());
$$;

CREATE OR REPLACE FUNCTION public.default_province()
RETURNS uuid
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT pr.id FROM public.provincias pr WHERE pr.is_default LIMIT 1;
$$;

-- -----------------------------------------------------------------------------
-- 5. PROTEÇÃO: ninguém muda a própria província
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.prevent_province_escalation()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
BEGIN
  -- SQL Editor / service_role / migrações não transportam JWT.
  IF auth.uid() IS NULL THEN
    RETURN NEW;
  END IF;

  IF NOT public.is_national() THEN
    IF NEW.provincia_id IS DISTINCT FROM OLD.provincia_id THEN
      RAISE EXCEPTION 'A província só pode ser alterada pela administração nacional'
        USING ERRCODE = '42501';
    END IF;
    IF NEW.is_national_admin IS DISTINCT FROM OLD.is_national_admin THEN
      RAISE EXCEPTION 'Apenas a administração nacional pode alterar este campo'
        USING ERRCODE = '42501';
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_prevent_province_escalation ON public.profiles;
CREATE TRIGGER trg_prevent_province_escalation
BEFORE UPDATE ON public.profiles
FOR EACH ROW EXECUTE FUNCTION public.prevent_province_escalation();

-- -----------------------------------------------------------------------------
-- 6. PREENCHIMENTO AUTOMÁTICO DA PROVÍNCIA
-- O cliente nunca escolhe a província: ela vem do perfil de quem escreve.
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fill_province()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_me uuid := public.my_province();
BEGIN
  IF TG_TABLE_NAME = 'products' THEN
    IF TG_OP = 'INSERT' AND NEW.provincia_id IS NULL
       AND v_me IS NOT NULL AND NOT public.is_national() THEN
      NEW.provincia_id := v_me;
    ELSIF TG_OP = 'UPDATE' AND NEW.provincia_id IS DISTINCT FROM OLD.provincia_id
       AND NOT public.can_manage_province(NEW.provincia_id) THEN
      RAISE EXCEPTION 'Não pode mover produtos entre províncias' USING ERRCODE = '42501';
    END IF;
  ELSIF TG_TABLE_NAME = 'inventory' THEN
    IF TG_OP = 'INSERT' AND NEW.provincia_id IS NULL
       AND v_me IS NOT NULL AND NOT public.is_national() THEN
      NEW.provincia_id := v_me;
    END IF;
  ELSIF TG_TABLE_NAME = 'orders' THEN
    IF TG_OP = 'INSERT' THEN
      -- Numa inserção feita por um utilizador com sessão, a província é
      -- SEMPRE derivada do perfil — o valor enviado pelo cliente é ignorado.
      -- Sem sessão (service_role, SQL Editor) respeita-se o valor indicado.
      IF auth.uid() IS NOT NULL THEN
        NEW.provincia_id := COALESCE(
          (SELECT p.provincia_id FROM public.profiles p WHERE p.id = NEW.customer_id),
          (SELECT p.provincia_id FROM public.profiles p WHERE p.id = NEW.seller_id),
          public.default_province()
        );
      ELSIF NEW.provincia_id IS NULL THEN
        NEW.provincia_id := COALESCE(
          (SELECT p.provincia_id FROM public.profiles p WHERE p.id = NEW.customer_id),
          (SELECT p.provincia_id FROM public.profiles p WHERE p.id = NEW.seller_id),
          public.default_province()
        );
      END IF;
    END IF;
  ELSIF TG_TABLE_NAME = 'sales' THEN
    IF TG_OP = 'INSERT' THEN
      IF auth.uid() IS NOT NULL THEN
        NEW.provincia_id := COALESCE(
          (SELECT p.provincia_id FROM public.profiles p WHERE p.id = NEW.seller_id),
          public.default_province()
        );
      ELSIF NEW.provincia_id IS NULL THEN
        NEW.provincia_id := COALESCE(
          (SELECT p.provincia_id FROM public.profiles p WHERE p.id = NEW.seller_id),
          public.default_province()
        );
      END IF;
    END IF;
  ELSIF TG_TABLE_NAME = 'reservations' THEN
    IF TG_OP = 'INSERT' THEN
      IF auth.uid() IS NOT NULL THEN
        NEW.provincia_id := COALESCE(
          (SELECT p.provincia_id FROM public.profiles p WHERE p.id = NEW.customer_id),
          public.default_province()
        );
      ELSIF NEW.provincia_id IS NULL THEN
        NEW.provincia_id := COALESCE(
          (SELECT p.provincia_id FROM public.profiles p WHERE p.id = NEW.customer_id),
          public.default_province()
        );
      END IF;
    END IF;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_fill_province_products ON public.products;
CREATE TRIGGER trg_fill_province_products
BEFORE INSERT OR UPDATE ON public.products
FOR EACH ROW EXECUTE FUNCTION public.fill_province();

DROP TRIGGER IF EXISTS trg_fill_province_inventory ON public.inventory;
CREATE TRIGGER trg_fill_province_inventory
BEFORE INSERT ON public.inventory
FOR EACH ROW EXECUTE FUNCTION public.fill_province();

DROP TRIGGER IF EXISTS trg_fill_province_orders ON public.orders;
CREATE TRIGGER trg_fill_province_orders
BEFORE INSERT ON public.orders
FOR EACH ROW EXECUTE FUNCTION public.fill_province();

DROP TRIGGER IF EXISTS trg_fill_province_sales ON public.sales;
CREATE TRIGGER trg_fill_province_sales
BEFORE INSERT ON public.sales
FOR EACH ROW EXECUTE FUNCTION public.fill_province();

DROP TRIGGER IF EXISTS trg_fill_province_reservations ON public.reservations;
CREATE TRIGGER trg_fill_province_reservations
BEFORE INSERT ON public.reservations
FOR EACH ROW EXECUTE FUNCTION public.fill_province();

-- Manter o distribuidor alinhado com o perfil
CREATE OR REPLACE FUNCTION public.sync_seller_province()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  IF NEW.provincia_id IS DISTINCT FROM OLD.provincia_id THEN
    UPDATE public.seller_profiles sp
    SET provincia_id = NEW.provincia_id, updated_at = now()
    WHERE sp.id = NEW.id;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_sync_seller_province ON public.profiles;
CREATE TRIGGER trg_sync_seller_province
AFTER UPDATE OF provincia_id ON public.profiles
FOR EACH ROW EXECUTE FUNCTION public.sync_seller_province();

-- -----------------------------------------------------------------------------
-- 7. PRESERVAR OS DADOS EXISTENTES (atribuição determinística)
-- -----------------------------------------------------------------------------
DO $$
DECLARE
  v_sede uuid := public.default_province();
BEGIN
  IF v_sede IS NULL THEN
    RAISE EXCEPTION 'Não existe província-sede (is_default). Migração abortada.';
  END IF;

  -- Gestores que já existiam passam a ser administração nacional.
  UPDATE public.profiles p
  SET is_national_admin = true
  WHERE p.role = 'manager' AND p.is_national_admin = false;

  -- Referências em falta
  UPDATE public.profiles p
  SET referencia = public.gerar_referencia(p.provincia_id)
  WHERE p.referencia IS NULL;

  -- Referências com o prefixo de outra província. Acontece a quem é atribuído
  -- depois da migração (a referência nasceu quando ninguém tinha província e
  -- ficou `INK-NAC-...`). O número fica, o prefixo corrige-se.
  UPDATE public.profiles p
  SET referencia = regexp_replace(
        p.referencia,
        '^INK-[A-Z]{3}-',
        'INK-' || COALESCE(
          (SELECT pr.codigo FROM public.provincias pr WHERE pr.id = p.provincia_id),
          'NAC'
        ) || '-'
      )
  WHERE p.referencia ~ '^INK-[A-Z]{3}-'
    AND p.referencia NOT LIKE 'INK-' || COALESCE(
          (SELECT pr.codigo FROM public.provincias pr WHERE pr.id = p.provincia_id),
          'NAC'
        ) || '-%';

  -- Stock existente: passa a ser o stock da sede.
  UPDATE public.inventory i
  SET provincia_id = v_sede
  WHERE i.provincia_id IS NULL;

  -- Movimentos: herdam a província da linha de stock.
  UPDATE public.inventory_movements m
  SET provincia_id = i.provincia_id
  FROM public.inventory i
  WHERE i.product_id = m.product_id AND m.provincia_id IS NULL;

  UPDATE public.inventory_movements m
  SET provincia_id = v_sede
  WHERE m.provincia_id IS NULL;

  -- Encomendas: província do colaborador que acompanha, senão do cliente.
  UPDATE public.orders o
  SET provincia_id = COALESCE(
    (SELECT p.provincia_id FROM public.profiles p WHERE p.id = o.seller_id),
    (SELECT p.provincia_id FROM public.profiles p WHERE p.id = o.customer_id),
    v_sede
  )
  WHERE o.provincia_id IS NULL;

  UPDATE public.reservations r
  SET provincia_id = COALESCE(
    (SELECT p.provincia_id FROM public.profiles p WHERE p.id = r.customer_id),
    v_sede
  )
  WHERE r.provincia_id IS NULL;

  UPDATE public.sales s
  SET provincia_id = COALESCE(
    (SELECT p.provincia_id FROM public.profiles p WHERE p.id = s.seller_id),
    v_sede
  )
  WHERE s.provincia_id IS NULL;

  UPDATE public.seller_profiles sp
  SET provincia_id = (SELECT p.provincia_id FROM public.profiles p WHERE p.id = sp.id)
  WHERE sp.provincia_id IS NULL;
END $$;

-- -----------------------------------------------------------------------------
-- 8. TRANSFERÊNCIAS DE STOCK ENTRE PROVÍNCIAS
-- -----------------------------------------------------------------------------
CREATE SEQUENCE IF NOT EXISTS public.transferencia_seq START 1;

CREATE TABLE IF NOT EXISTS public.stock_transfers (
  id                uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  reference         text NOT NULL UNIQUE,
  product_id        uuid NOT NULL REFERENCES public.products(id) ON DELETE CASCADE,
  from_provincia_id uuid REFERENCES public.provincias(id) ON DELETE SET NULL,
  to_provincia_id   uuid REFERENCES public.provincias(id) ON DELETE SET NULL,
  quantity          int NOT NULL CHECK (quantity > 0),
  status            text NOT NULL DEFAULT 'pending'
                    CHECK (status IN ('pending', 'approved', 'rejected', 'cancelled')),
  requested_by      uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  decided_by        uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  decided_at        timestamptz,
  notes             text,
  created_at        timestamptz NOT NULL DEFAULT now(),
  updated_at        timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT stock_transfers_provincias_distintas
    CHECK (from_provincia_id IS DISTINCT FROM to_provincia_id)
);

CREATE INDEX IF NOT EXISTS idx_transfers_status ON public.stock_transfers (status, created_at DESC);

ALTER TABLE public.stock_transfers ENABLE ROW LEVEL SECURITY;

-- -----------------------------------------------------------------------------
-- 9. RPC: ATRIBUIR PROVÍNCIA A UM UTILIZADOR
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.assign_province(
  p_user_id      uuid,
  p_provincia_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_role public.user_role;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão pode atribuir províncias' USING ERRCODE = '42501';
  END IF;

  IF NOT public.can_manage_province(p_provincia_id) THEN
    RAISE EXCEPTION 'Só pode atribuir a sua própria província' USING ERRCODE = '42501';
  END IF;

  SELECT p.role INTO v_role FROM public.profiles p WHERE p.id = p_user_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Utilizador inexistente';
  END IF;

  UPDATE public.profiles p
  SET provincia_id = p_provincia_id, updated_at = now()
  WHERE p.id = p_user_id;

  RETURN jsonb_build_object(
    'user_id', p_user_id,
    'provincia_id', p_provincia_id,
    'role', v_role
  );
END;
$$;

-- -----------------------------------------------------------------------------
-- 10. RPC: INDICADORES POR PROVÍNCIA (administração nacional)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.province_overview()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
BEGIN
  IF NOT public.is_national() THEN
    RAISE EXCEPTION 'Apenas a administração nacional pode comparar províncias'
      USING ERRCODE = '42501';
  END IF;

  RETURN COALESCE((
    SELECT jsonb_agg(t ORDER BY t.nome)
    FROM (
      SELECT
        pr.id,
        pr.nome,
        pr.codigo,
        pr.slug,
        pr.delegacao_nome,
        pr.is_active,
        (SELECT COUNT(*) FROM public.profiles p
          WHERE p.provincia_id = pr.id AND p.role = 'seller' AND p.is_active)::int AS colaboradores,
        (SELECT COUNT(*) FROM public.profiles p
          WHERE p.provincia_id = pr.id AND p.role = 'customer')::int AS clientes,
        (SELECT COUNT(*) FROM public.products pd
          WHERE pd.provincia_id = pr.id AND pd.is_active)::int AS produtos,
        (SELECT COALESCE(SUM(i.quantity), 0) FROM public.inventory i
          WHERE i.provincia_id = pr.id)::int AS stock_total,
        (SELECT COUNT(*) FROM public.inventory i
          WHERE i.provincia_id = pr.id AND i.quantity <= i.low_stock_threshold)::int AS stock_baixo,
        (SELECT COALESCE(SUM(s.total_amount), 0) FROM public.sales s
          WHERE s.provincia_id = pr.id) AS vendas_valor,
        (SELECT COUNT(*) FROM public.sales s WHERE s.provincia_id = pr.id)::int AS vendas_count,
        (SELECT COUNT(*) FROM public.orders o WHERE o.provincia_id = pr.id)::int AS encomendas_count
      FROM public.provincias pr
    ) t
  ), '[]'::jsonb);
END;
$$;

-- -----------------------------------------------------------------------------
-- 11. RPC: TRANSFERÊNCIAS
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.request_stock_transfer(
  p_product_id uuid,
  p_from       uuid,
  p_to         uuid,
  p_quantity   int,
  p_notes      text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_ref text;
  v_id  uuid;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão pode pedir transferências' USING ERRCODE = '42501';
  END IF;

  IF p_quantity IS NULL OR p_quantity <= 0 THEN
    RAISE EXCEPTION 'Quantidade inválida';
  END IF;

  IF p_from IS NOT DISTINCT FROM p_to THEN
    RAISE EXCEPTION 'A origem e o destino têm de ser províncias diferentes';
  END IF;

  IF p_to IS NULL THEN
    RAISE EXCEPTION 'Indique a província de destino';
  END IF;

  IF NOT public.is_national() AND p_from IS DISTINCT FROM public.my_province() THEN
    RAISE EXCEPTION 'Só pode transferir a partir da sua província' USING ERRCODE = '42501';
  END IF;

  v_ref := 'TRF-' || lpad(nextval('public.transferencia_seq')::text, 5, '0');

  INSERT INTO public.stock_transfers (
    reference, product_id, from_provincia_id, to_provincia_id,
    quantity, status, requested_by, notes
  )
  VALUES (
    v_ref, p_product_id, p_from, p_to, p_quantity, 'pending', auth.uid(),
    NULLIF(btrim(p_notes), '')
  )
  RETURNING id INTO v_id;

  RETURN jsonb_build_object('transfer_id', v_id, 'reference', v_ref, 'status', 'pending');
END;
$$;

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
  v_tr     public.stock_transfers;
  v_origem int;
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

  SELECT i.quantity INTO v_origem
  FROM public.inventory i
  WHERE i.product_id = v_tr.product_id
    AND i.provincia_id IS NOT DISTINCT FROM v_tr.from_provincia_id
  FOR UPDATE;

  IF v_origem IS NULL THEN
    RAISE EXCEPTION 'A província de origem não tem stock deste produto';
  END IF;

  IF v_origem < v_tr.quantity THEN
    RAISE EXCEPTION 'Stock insuficiente na origem (disponível: %)', v_origem;
  END IF;

  UPDATE public.inventory i
  SET quantity = i.quantity - v_tr.quantity, updated_at = now()
  WHERE i.product_id = v_tr.product_id
    AND i.provincia_id IS NOT DISTINCT FROM v_tr.from_provincia_id;

  INSERT INTO public.inventory_movements (
    product_id, provincia_id, type, quantity, previous_quantity, new_quantity, reference, notes, created_by
  )
  VALUES (
    v_tr.product_id, v_tr.from_provincia_id, 'out', v_tr.quantity,
    v_origem, v_origem - v_tr.quantity, v_tr.reference,
    'Transferência enviada', auth.uid()
  );

  -- Destino: pode ainda não ter linha de stock
  INSERT INTO public.inventory (product_id, provincia_id, quantity)
  VALUES (v_tr.product_id, v_tr.to_provincia_id, v_tr.quantity)
  ON CONFLICT (product_id, provincia_id) WHERE provincia_id IS NOT NULL
  DO UPDATE SET quantity = inventory.quantity + EXCLUDED.quantity, updated_at = now();

  INSERT INTO public.inventory_movements (
    product_id, provincia_id, type, quantity, previous_quantity, new_quantity, reference, notes, created_by
  )
  SELECT
    v_tr.product_id, v_tr.to_provincia_id, 'in', v_tr.quantity,
    i.quantity - v_tr.quantity, i.quantity, v_tr.reference,
    'Transferência recebida', auth.uid()
  FROM public.inventory i
  WHERE i.product_id = v_tr.product_id
    AND i.provincia_id IS NOT DISTINCT FROM v_tr.to_provincia_id;

  UPDATE public.stock_transfers t
  SET status = 'approved', decided_by = auth.uid(), decided_at = now(), updated_at = now()
  WHERE t.id = v_tr.id;

  RETURN jsonb_build_object('transfer_id', v_tr.id, 'status', 'approved');
END;
$$;

-- -----------------------------------------------------------------------------
-- 12. STOCK POR PROVÍNCIA
-- -----------------------------------------------------------------------------
DROP FUNCTION IF EXISTS public.set_product_stock(uuid, int, text);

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
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gerência pode alterar stock' USING ERRCODE = '42501';
  END IF;

  IF NOT public.can_manage_province(v_prov) THEN
    RAISE EXCEPTION 'Só pode alterar stock da sua província' USING ERRCODE = '42501';
  END IF;

  IF p_quantity < 0 THEN
    RAISE EXCEPTION 'A quantidade não pode ser negativa';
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
    'provincia_id', v_prov,
    'quantity', p_quantity
  );
END;
$$;

-- -----------------------------------------------------------------------------
-- 13. ENCOMENDAS COM STOCK PROVINCIAL
-- -----------------------------------------------------------------------------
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
        'duplicated', true
      );
    END IF;
  END IF;

  v_ref := public.generate_order_reference();
  -- A província da encomenda vem do perfil do cliente (nunca do cliente HTTP).
  v_prov := public.my_province();

  INSERT INTO public.orders (
    reference, client_ref, customer_id, status, delivery_method,
    delivery_address, contact_phone, notes, payment_status, provincia_id
  )
  VALUES (
    v_ref, p_client_ref, v_uid, 'pending', p_delivery_method,
    NULLIF(btrim(p_delivery_address), ''), NULLIF(btrim(p_contact_phone), ''),
    NULLIF(btrim(p_notes), ''), 'pending', v_prov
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

    -- Produto provincial só se vende na sua província
    IF v_prod.provincia_id IS NOT NULL AND v_prod.provincia_id IS DISTINCT FROM v_prov THEN
      RAISE EXCEPTION 'O produto % não está disponível na sua província', v_prod.name
        USING ERRCODE = '42501';
    END IF;

    v_price := COALESCE(v_prod.promotional_price, v_prod.official_price);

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

    -- Última tentativa: o armazém-sede. A sede é a província marcada
    -- `is_default` (Luanda). Sem este passo, um cliente sem província — conta
    -- antiga ou criada pela gestão sem província — comprava **sem reservar
    -- stock nenhum**: a linha `provincia_id IS NULL` deixou de existir quando
    -- o inventário legado passou a pertencer à sede como província real.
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

    INSERT INTO public.order_items (order_id, product_id, quantity, unit_price, total_price)
    VALUES (v_order_id, v_prod.id, v_qty, v_price, v_price * v_qty);
  END LOOP;

  SELECT COALESCE(SUM(oi.total_price), 0) INTO v_total
  FROM public.order_items oi WHERE oi.order_id = v_order_id;

  INSERT INTO public.order_status_history (order_id, status, previous_status, changed_by, notes)
  VALUES (v_order_id, 'pending', NULL, v_uid, 'Encomenda criada');

  RETURN jsonb_build_object(
    'order_id', v_order_id,
    'reference', v_ref,
    'total', v_total,
    'duplicated', false
  );
END;
$$;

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
  v_inv   record;
BEGIN
  SELECT * INTO v_order FROM public.orders o WHERE o.id = p_order_id FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Encomenda inexistente';
  END IF;

  IF NOT (
    public.is_manager()
    OR v_order.customer_id = auth.uid()
    OR COALESCE(v_order.seller_id = auth.uid(), false)
  ) THEN
    RAISE EXCEPTION 'Sem permissão para alterar esta encomenda' USING ERRCODE = '42501';
  END IF;

  IF public.is_manager()
     AND NOT public.can_manage_province(v_order.provincia_id) THEN
    RAISE EXCEPTION 'Encomenda de outra província' USING ERRCODE = '42501';
  END IF;

  IF v_order.customer_id = auth.uid()
     AND NOT public.is_manager()
     AND p_status <> 'cancelled' THEN
    RAISE EXCEPTION 'O cliente apenas pode cancelar a encomenda' USING ERRCODE = '42501';
  END IF;

  IF v_order.status = 'completed' THEN
    RAISE EXCEPTION 'Encomenda já concluída não pode ser alterada';
  END IF;

  IF p_status = v_order.status THEN
    RETURN jsonb_build_object('order_id', v_order.id, 'status', v_order.status, 'changed', false);
  END IF;

  IF p_status = 'completed' THEN
    FOR v_item IN
      SELECT oi.product_id, oi.quantity FROM public.order_items oi WHERE oi.order_id = v_order.id
    LOOP
      SELECT i.id, i.quantity INTO v_inv
      FROM public.inventory i
      WHERE i.product_id = v_item.product_id
        AND i.provincia_id IS NOT DISTINCT FROM v_order.provincia_id
      LIMIT 1;

      IF NOT FOUND AND v_order.provincia_id IS NOT NULL THEN
        SELECT i.id, i.quantity INTO v_inv
        FROM public.inventory i
        WHERE i.product_id = v_item.product_id AND i.provincia_id IS NULL
        LIMIT 1;
      END IF;

      IF v_inv.id IS NOT NULL THEN
        UPDATE public.inventory i
        SET quantity = i.quantity - v_item.quantity,
            reserved_quantity = GREATEST(i.reserved_quantity - v_item.quantity, 0),
            updated_at = now()
        WHERE i.id = v_inv.id;

        INSERT INTO public.inventory_movements (
          product_id, provincia_id, type, quantity, previous_quantity, new_quantity,
          reference, notes, created_by
        )
        VALUES (
          v_item.product_id, v_order.provincia_id, 'out', v_item.quantity,
          v_inv.quantity, v_inv.quantity - v_item.quantity,
          v_order.reference, 'Encomenda concluída', auth.uid()
        );
      END IF;
    END LOOP;
  END IF;

  IF p_status = 'cancelled' THEN
    FOR v_item IN
      SELECT oi.product_id, oi.quantity FROM public.order_items oi WHERE oi.order_id = v_order.id
    LOOP
      SELECT i.id INTO v_inv
      FROM public.inventory i
      WHERE i.product_id = v_item.product_id
        AND i.provincia_id IS NOT DISTINCT FROM v_order.provincia_id
      LIMIT 1;

      IF NOT FOUND AND v_order.provincia_id IS NOT NULL THEN
        SELECT i.id INTO v_inv
        FROM public.inventory i
        WHERE i.product_id = v_item.product_id AND i.provincia_id IS NULL
        LIMIT 1;
      END IF;

      IF v_inv.id IS NOT NULL THEN
        UPDATE public.inventory i
        SET reserved_quantity = GREATEST(i.reserved_quantity - v_item.quantity, 0),
            updated_at = now()
        WHERE i.id = v_inv.id;
      END IF;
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

  RETURN jsonb_build_object('order_id', v_order.id, 'status', p_status, 'changed', true);
END;
$$;

-- -----------------------------------------------------------------------------
-- 14. RESERVAS COM STOCK PROVINCIAL
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.create_reservation(
  p_items      jsonb,
  p_expires_at timestamptz DEFAULT NULL,
  p_notes      text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_uid   uuid := auth.uid();
  v_id    uuid;
  v_item  jsonb;
  v_prod  record;
  v_inv   record;
  v_prov  uuid;
  v_qty   int;
  v_price numeric(12,2);
  v_hours int;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'É necessário iniciar sessão' USING ERRCODE = '28000';
  END IF;

  IF NOT public.is_customer() THEN
    RAISE EXCEPTION 'Apenas clientes podem reservar' USING ERRCODE = '42501';
  END IF;

  IF p_items IS NULL OR jsonb_array_length(p_items) = 0 THEN
    RAISE EXCEPTION 'Nenhum produto indicado';
  END IF;

  IF p_expires_at IS NULL THEN
    SELECT COALESCE((value->>'value')::int, 48) INTO v_hours
    FROM public.platform_settings WHERE key = 'reservation_expiry_hours';
    v_hours := COALESCE(v_hours, 48);
    p_expires_at := now() + (v_hours || ' hours')::interval;
  END IF;

  v_prov := public.my_province();

  INSERT INTO public.reservations (customer_id, status, expires_at, notes, provincia_id)
  VALUES (v_uid, 'active', p_expires_at, NULLIF(btrim(p_notes), ''), v_prov)
  RETURNING id INTO v_id;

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

    IF NOT FOUND OR NOT v_prod.is_active THEN
      RAISE EXCEPTION 'Produto indisponível';
    END IF;

    IF v_prod.provincia_id IS NOT NULL AND v_prod.provincia_id IS DISTINCT FROM v_prov THEN
      RAISE EXCEPTION 'O produto % não está disponível na sua província', v_prod.name
        USING ERRCODE = '42501';
    END IF;

    v_price := COALESCE(v_prod.promotional_price, v_prod.official_price);

    SELECT i.id INTO v_inv
    FROM public.inventory i
    WHERE i.product_id = v_prod.id
      AND i.provincia_id IS NOT DISTINCT FROM v_prov
    LIMIT 1;

    IF NOT FOUND AND v_prov IS NOT NULL THEN
      SELECT i.id INTO v_inv
      FROM public.inventory i
      WHERE i.product_id = v_prod.id AND i.provincia_id IS NULL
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

    INSERT INTO public.reservation_items (reservation_id, product_id, quantity, unit_price)
    VALUES (v_id, v_prod.id, v_qty, v_price);
  END LOOP;

  RETURN jsonb_build_object('reservation_id', v_id, 'expires_at', p_expires_at);
END;
$$;

CREATE OR REPLACE FUNCTION public.cancel_reservation(p_reservation_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_res public.reservations;
  v_it  record;
  v_inv record;
BEGIN
  SELECT * INTO v_res FROM public.reservations r WHERE r.id = p_reservation_id FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Reserva inexistente';
  END IF;

  IF NOT (
    public.is_manager()
    OR v_res.customer_id = auth.uid()
    OR COALESCE(v_res.seller_id = auth.uid(), false)
  ) THEN
    RAISE EXCEPTION 'Sem permissão' USING ERRCODE = '42501';
  END IF;

  FOR v_it IN SELECT ri.product_id, ri.quantity FROM public.reservation_items ri WHERE ri.reservation_id = v_res.id
  LOOP
    SELECT i.id INTO v_inv
    FROM public.inventory i
    WHERE i.product_id = v_it.product_id
      AND i.provincia_id IS NOT DISTINCT FROM v_res.provincia_id
    LIMIT 1;

    IF NOT FOUND AND v_res.provincia_id IS NOT NULL THEN
      SELECT i.id INTO v_inv
      FROM public.inventory i
      WHERE i.product_id = v_it.product_id AND i.provincia_id IS NULL
      LIMIT 1;
    END IF;

    IF v_inv.id IS NOT NULL THEN
      UPDATE public.inventory i
      SET reserved_quantity = GREATEST(i.reserved_quantity - v_it.quantity, 0),
          updated_at = now()
      WHERE i.id = v_inv.id;
    END IF;
  END LOOP;

  UPDATE public.reservations r
  SET status = 'cancelled', updated_at = now()
  WHERE r.id = v_res.id;

  RETURN jsonb_build_object('reservation_id', v_res.id, 'status', 'cancelled');
END;
$$;

CREATE OR REPLACE FUNCTION public.expire_reservations()
RETURNS int
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_res record;
  v_it  record;
  v_inv record;
  v_count int := 0;
BEGIN
  FOR v_res IN
    SELECT r.id, r.provincia_id FROM public.reservations r
    WHERE r.status = 'active' AND r.expires_at IS NOT NULL AND r.expires_at < now()
    FOR UPDATE
  LOOP
    FOR v_it IN SELECT ri.product_id, ri.quantity FROM public.reservation_items ri WHERE ri.reservation_id = v_res.id
    LOOP
      SELECT i.id INTO v_inv
      FROM public.inventory i
      WHERE i.product_id = v_it.product_id
        AND i.provincia_id IS NOT DISTINCT FROM v_res.provincia_id
      LIMIT 1;

      IF NOT FOUND AND v_res.provincia_id IS NOT NULL THEN
        SELECT i.id INTO v_inv
        FROM public.inventory i
        WHERE i.product_id = v_it.product_id AND i.provincia_id IS NULL
        LIMIT 1;
      END IF;

      IF v_inv.id IS NOT NULL THEN
        UPDATE public.inventory i
        SET reserved_quantity = GREATEST(i.reserved_quantity - v_it.quantity, 0),
            updated_at = now()
        WHERE i.id = v_inv.id;
      END IF;
    END LOOP;

    UPDATE public.reservations r SET status = 'expired', updated_at = now() WHERE r.id = v_res.id;
    v_count := v_count + 1;
  END LOOP;

  RETURN v_count;
END;
$$;

-- -----------------------------------------------------------------------------
-- 15. VENDAS COM STOCK PROVINCIAL
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.register_sale(
  p_items          jsonb,
  p_customer_id    uuid DEFAULT NULL,
  p_payment_method text DEFAULT NULL,
  p_payment_status public.payment_status DEFAULT 'pending',
  p_notes          text DEFAULT NULL,
  p_client_ref     text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_uid      uuid := auth.uid();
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
  v_prov := public.my_province();

  INSERT INTO public.sales (
    reference, client_ref, seller_id, customer_id, payment_method,
    payment_status, notes, is_offline, sync_status, provincia_id
  )
  VALUES (
    v_ref, p_client_ref, v_uid, p_customer_id,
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
    'duplicated', false
  );
END;
$$;

-- -----------------------------------------------------------------------------
-- 16. PERFIL COM IDENTIDADE PROVINCIAL
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.my_profile()
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_profile public.profiles;
  v_prov    public.provincias;
BEGIN
  SELECT * INTO v_profile FROM public.profiles p WHERE p.id = auth.uid();
  IF NOT FOUND THEN
    RETURN NULL;
  END IF;

  IF v_profile.provincia_id IS NOT NULL THEN
    SELECT * INTO v_prov FROM public.provincias pr WHERE pr.id = v_profile.provincia_id;
  END IF;

  RETURN to_jsonb(v_profile) || jsonb_build_object(
    'provincia_nome',     v_prov.nome,
    'provincia_codigo',   v_prov.codigo,
    'provincia_slug',     v_prov.slug,
    'delegacao_nome',     v_prov.delegacao_nome,
    'delegacao_endereco', v_prov.delegacao_endereco,
    'delegacao_telefone', v_prov.delegacao_telefone,
    'is_national',        public.is_national()
  );
END;
$$;

-- -----------------------------------------------------------------------------
-- 17. INDICADORES DA GERÊNCIA (por província)
-- -----------------------------------------------------------------------------
DROP FUNCTION IF EXISTS public.dashboard_stats(timestamptz, timestamptz);

CREATE OR REPLACE FUNCTION public.dashboard_stats(
  p_from         timestamptz DEFAULT NULL,
  p_to           timestamptz DEFAULT NULL,
  p_provincia_id uuid DEFAULT NULL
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
  -- A administração nacional pode escolher uma província; um gestor
  -- provincial só pode ver a sua, mesmo que peça outra.
  v_prov uuid := CASE
                   WHEN public.is_national() THEN p_provincia_id
                   ELSE public.my_province()
                 END;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gerência pode consultar indicadores' USING ERRCODE = '42501';
  END IF;

  RETURN jsonb_build_object(
    'period_from', v_from,
    'period_to', v_to,
    'provincia_id', v_prov,
    'scope', CASE WHEN v_prov IS NULL THEN 'nacional' ELSE 'provincial' END,
    'sales_total_value', (
      SELECT COALESCE(SUM(s.total_amount), 0) FROM public.sales s
      WHERE s.created_at BETWEEN v_from AND v_to
        AND (v_prov IS NULL OR s.provincia_id = v_prov)
    ),
    'sales_count', (
      SELECT COUNT(*) FROM public.sales s
      WHERE s.created_at BETWEEN v_from AND v_to
        AND (v_prov IS NULL OR s.provincia_id = v_prov)
    ),
    'orders_count', (
      SELECT COUNT(*) FROM public.orders o
      WHERE o.created_at BETWEEN v_from AND v_to
        AND (v_prov IS NULL OR o.provincia_id = v_prov)
    ),
    'orders_by_status', (
      SELECT COALESCE(jsonb_object_agg(t.status, t.qty), '{}'::jsonb)
      FROM (
        SELECT o.status::text AS status, COUNT(*) AS qty
        FROM public.orders o
        WHERE o.created_at BETWEEN v_from AND v_to
          AND (v_prov IS NULL OR o.provincia_id = v_prov)
        GROUP BY o.status
      ) t
    ),
    'customers_count', (
      SELECT COUNT(*) FROM public.profiles p
      WHERE p.role = 'customer'
        AND (v_prov IS NULL OR p.provincia_id = v_prov)
    ),
    'sellers_count', (
      SELECT COUNT(*) FROM public.profiles p
      WHERE p.role = 'seller' AND p.is_active = true
        AND (v_prov IS NULL OR p.provincia_id = v_prov)
    ),
    'active_reservations', (
      SELECT COUNT(*) FROM public.reservations r
      WHERE r.status = 'active'
        AND (v_prov IS NULL OR r.provincia_id = v_prov)
    ),
    'pending_discounts', (
      SELECT COUNT(*) FROM public.discount_requests d
      WHERE d.status = 'pending'
        AND (v_prov IS NULL OR EXISTS (
          SELECT 1 FROM public.profiles p
          WHERE p.id = d.customer_id AND p.provincia_id = v_prov
        ))
    ),
    'low_stock_products', (
      SELECT COALESCE(jsonb_agg(t), '[]'::jsonb)
      FROM (
        SELECT p.name, i.quantity, i.low_stock_threshold, pr.nome AS provincia
        FROM public.inventory i
        JOIN public.products p ON p.id = i.product_id
        LEFT JOIN public.provincias pr ON pr.id = i.provincia_id
        WHERE i.quantity <= i.low_stock_threshold
          AND (v_prov IS NULL OR i.provincia_id = v_prov)
        ORDER BY i.quantity ASC
        LIMIT 20
      ) t
    ),
    'sales_by_seller', (
      SELECT COALESCE(jsonb_agg(t), '[]'::jsonb)
      FROM (
        SELECT pr.full_name AS seller, COUNT(*) AS sales, SUM(s.total_amount) AS value
        FROM public.sales s
        JOIN public.profiles pr ON pr.id = s.seller_id
        WHERE s.created_at BETWEEN v_from AND v_to
          AND (v_prov IS NULL OR s.provincia_id = v_prov)
        GROUP BY pr.full_name
        ORDER BY SUM(s.total_amount) DESC
        LIMIT 20
      ) t
    ),
    'top_products', (
      SELECT COALESCE(jsonb_agg(t), '[]'::jsonb)
      FROM (
        SELECT si.product_snapshot->>'name' AS name, SUM(si.quantity) AS units, SUM(si.total_price) AS value
        FROM public.sale_items si
        JOIN public.sales s ON s.id = si.sale_id
        WHERE s.created_at BETWEEN v_from AND v_to
          AND (v_prov IS NULL OR s.provincia_id = v_prov)
        GROUP BY si.product_snapshot->>'name'
        ORDER BY SUM(si.quantity) DESC
        LIMIT 10
      ) t
    )
  );
END;
$$;

-- -----------------------------------------------------------------------------
-- 18. COLABORADORES: província na promoção
-- -----------------------------------------------------------------------------
DROP FUNCTION IF EXISTS public.promote_to_seller(text, text);

CREATE OR REPLACE FUNCTION public.promote_to_seller(
  p_phone        text,
  p_region       text DEFAULT NULL,
  p_provincia_id uuid DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_phone text := public.normalize_phone(p_phone);
  v_id    uuid;
BEGIN
  IF v_phone IS NULL THEN
    RAISE EXCEPTION 'Telefone inválido';
  END IF;

  SELECT p.id INTO v_id FROM public.profiles p WHERE p.phone = v_phone;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Nenhum perfil com o telefone %', v_phone;
  END IF;

  UPDATE public.profiles p
  SET role = 'seller',
      provincia_id = COALESCE(p_provincia_id, p.provincia_id)
  WHERE p.id = v_id;

  INSERT INTO public.user_roles (user_id, role, assigned_by)
  VALUES (v_id, 'seller', v_id)
  ON CONFLICT (user_id) DO UPDATE SET role = 'seller', assigned_at = now();

  INSERT INTO public.seller_profiles (id, region, provincia_id)
  VALUES (v_id, p_region, p_provincia_id)
  ON CONFLICT (id) DO UPDATE
    SET provincia_id = COALESCE(EXCLUDED.provincia_id, public.seller_profiles.provincia_id);

  RETURN jsonb_build_object('user_id', v_id, 'role', 'seller', 'provincia_id', p_provincia_id);
END;
$$;

-- -----------------------------------------------------------------------------
-- 19. RLS PROVINCIAL
-- -----------------------------------------------------------------------------
ALTER TABLE public.provincias ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS provincias_read ON public.provincias;
CREATE POLICY provincias_read ON public.provincias
  FOR SELECT TO anon, authenticated
  USING (provincias.is_active = true OR public.is_manager());

DROP POLICY IF EXISTS provincias_manager_write ON public.provincias;
CREATE POLICY provincias_manager_write ON public.provincias
  FOR ALL TO authenticated
  USING (public.is_manager() AND public.is_national())
  WITH CHECK (public.is_manager() AND public.is_national());

-- PERFIS ---------------------------------------------------------------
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
CREATE POLICY products_manager_write ON public.products
  FOR ALL TO authenticated
  USING (public.is_manager() AND public.can_manage_province(products.provincia_id))
  WITH CHECK (public.is_manager() AND public.can_manage_province(products.provincia_id));

DROP POLICY IF EXISTS inventory_read ON public.inventory;
CREATE POLICY inventory_read ON public.inventory
  FOR SELECT TO authenticated
  USING (public.can_see_province(inventory.provincia_id));

DROP POLICY IF EXISTS inventory_manager_write ON public.inventory;
CREATE POLICY inventory_manager_write ON public.inventory
  FOR ALL TO authenticated
  USING (public.is_manager() AND public.can_manage_province(inventory.provincia_id))
  WITH CHECK (public.is_manager() AND public.can_manage_province(inventory.provincia_id));

DROP POLICY IF EXISTS inventory_movements_read ON public.inventory_movements;
CREATE POLICY inventory_movements_read ON public.inventory_movements
  FOR SELECT TO authenticated
  USING (
    (public.is_manager() OR public.is_seller())
    AND public.can_see_province(inventory_movements.provincia_id)
  );

DROP POLICY IF EXISTS inventory_movements_manager_write ON public.inventory_movements;
CREATE POLICY inventory_movements_manager_write ON public.inventory_movements
  FOR ALL TO authenticated
  USING (public.is_manager() AND public.can_manage_province(inventory_movements.provincia_id))
  WITH CHECK (public.is_manager() AND public.can_manage_province(inventory_movements.provincia_id));

DROP POLICY IF EXISTS seller_profiles_select ON public.seller_profiles;
CREATE POLICY seller_profiles_select ON public.seller_profiles
  FOR SELECT TO authenticated
  USING (
    seller_profiles.id = auth.uid()
    OR (public.is_manager() AND public.can_see_province(seller_profiles.provincia_id))
  );

DROP POLICY IF EXISTS seller_profiles_manager_write ON public.seller_profiles;
CREATE POLICY seller_profiles_manager_write ON public.seller_profiles
  FOR ALL TO authenticated
  USING (public.is_manager() AND public.can_manage_province(seller_profiles.provincia_id))
  WITH CHECK (public.is_manager() AND public.can_manage_province(seller_profiles.provincia_id));

-- ENCOMENDAS / VENDAS --------------------------------------------------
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
CREATE POLICY sales_select ON public.sales
  FOR SELECT TO authenticated
  USING (
    (sales.seller_id = auth.uid() OR public.is_manager())
    AND public.can_see_province(sales.provincia_id)
  );

DROP POLICY IF EXISTS sales_update_manager ON public.sales;
CREATE POLICY sales_update_manager ON public.sales
  FOR UPDATE TO authenticated
  USING (public.is_manager() AND public.can_manage_province(sales.provincia_id))
  WITH CHECK (public.is_manager() AND public.can_manage_province(sales.provincia_id));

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
CREATE POLICY stock_transfers_insert ON public.stock_transfers
  FOR INSERT TO authenticated
  WITH CHECK (public.is_manager());

-- -----------------------------------------------------------------------------
-- 20. PERMISSÕES DE EXECUÇÃO
-- -----------------------------------------------------------------------------
GRANT EXECUTE ON FUNCTION public.my_province()                  TO authenticated;
GRANT EXECUTE ON FUNCTION public.is_national()                  TO authenticated;
GRANT EXECUTE ON FUNCTION public.can_see_province(uuid)         TO authenticated;
GRANT EXECUTE ON FUNCTION public.can_manage_province(uuid)      TO authenticated;
GRANT EXECUTE ON FUNCTION public.default_province()             TO authenticated;
GRANT EXECUTE ON FUNCTION public.assign_province(uuid, uuid)    TO authenticated;
GRANT EXECUTE ON FUNCTION public.province_overview()            TO authenticated;
GRANT EXECUTE ON FUNCTION public.request_stock_transfer(uuid, uuid, uuid, int, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.decide_stock_transfer(uuid, boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.set_product_stock(uuid, int, text, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.dashboard_stats(timestamptz, timestamptz, uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.gerar_referencia(uuid)         TO authenticated;

REVOKE ALL ON FUNCTION public.promote_to_seller(text, text, uuid) FROM PUBLIC, anon, authenticated;

-- Realtime: as transferências aparecem na hora a quem aprova
DO $$
BEGIN
  EXECUTE 'ALTER PUBLICATION supabase_realtime ADD TABLE public.stock_transfers';
EXCEPTION WHEN duplicate_object THEN NULL;
         WHEN undefined_object THEN NULL;
END $$;


-- ###########################################################################
-- ##  PARTE 6 de 41 — IDENTIDADE E GESTÃO DE COLABORADORES
-- ###########################################################################

-- =============================================================================
-- INUKA ANGOLA — MIGRAÇÃO 6/6 : IDENTIDADE E GESTÃO DE COLABORADORES
-- =============================================================================
-- O que esta migração acrescenta, sem tocar no que já existe:
--
--   1. Referência por província (`INK-UIG-00005`), com contador próprio por
--      província — cada província tem a sua sequência.
--   2. Dados pessoais e profissionais do colaborador (BI, nascimento, WhatsApp,
--      morada, município, função, categoria, data de entrada).
--   3. Comissões: uma linha por venda (UNIQUE), taxa congelada no momento da
--      venda, estados pendente/paga/anulada e histórico de pagamentos.
--   4. Metas individuais e por província, com cumprimento calculado.
--   5. `sales.status` — uma venda cancelada deixa de contar para tudo.
--   6. RPCs de painel, ficha, pesquisa e visão geral.
--   7. RLS: cada colaborador só vê o que é seu; o BI nunca sai para terceiros.
--
-- Idempotente: pode ser colada sobre uma base que já tenha a 0005.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. TIPOS NOVOS
-- -----------------------------------------------------------------------------
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'sale_status') THEN
    CREATE TYPE public.sale_status AS ENUM ('completed', 'cancelled');
  END IF;
  IF NOT EXISTS (SELECT 1 FROM pg_type WHERE typname = 'commission_status') THEN
    CREATE TYPE public.commission_status AS ENUM ('pending', 'paid', 'cancelled');
  END IF;
END $$;

-- -----------------------------------------------------------------------------
-- 2. VENDA CANCELADA NÃO CONTA
-- -----------------------------------------------------------------------------
-- `payment_status` diz se foi paga; `status` diz se a venda existe. São coisas
-- diferentes: uma venda por pagar é válida, uma venda cancelada não é.
ALTER TABLE public.sales
  ADD COLUMN IF NOT EXISTS status public.sale_status NOT NULL DEFAULT 'completed';

CREATE INDEX IF NOT EXISTS idx_sales_status ON public.sales (status, created_at DESC);

-- -----------------------------------------------------------------------------
-- 3. DADOS DO COLABORADOR
-- -----------------------------------------------------------------------------
-- Ficam em `seller_profiles`, que já é 1:1 com o perfil e já tem a política
-- certa: só o próprio ou um gestor da província lê. É por isso que o BI não
-- precisa de uma tabela separada — nunca é exposto a um cliente.
ALTER TABLE public.seller_profiles
  ADD COLUMN IF NOT EXISTS bi_number   text,
  ADD COLUMN IF NOT EXISTS birth_date  date,
  ADD COLUMN IF NOT EXISTS whatsapp    text,
  ADD COLUMN IF NOT EXISTS address     text,
  ADD COLUMN IF NOT EXISTS municipio   text,
  ADD COLUMN IF NOT EXISTS job_title   text,
  ADD COLUMN IF NOT EXISTS category    text,
  ADD COLUMN IF NOT EXISTS hired_at    date;

-- O BI é único quando existe (comparação sem espaços e sem maiúsculas).
CREATE UNIQUE INDEX IF NOT EXISTS uq_seller_bi
  ON public.seller_profiles (upper(btrim(bi_number)))
  WHERE bi_number IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_seller_municipio ON public.seller_profiles (municipio);
CREATE INDEX IF NOT EXISTS idx_seller_hired     ON public.seller_profiles (hired_at);

-- Quem já era colaborador entra hoje (não há data melhor e não se inventa).
UPDATE public.seller_profiles
SET hired_at = COALESCE(hired_at, created_at::date)
WHERE hired_at IS NULL;

-- -----------------------------------------------------------------------------
-- 4. REFERÊNCIA COM SEQUÊNCIA POR PROVÍNCIA
-- -----------------------------------------------------------------------------
-- Antes havia uma sequência global. Passa a haver um contador por província,
-- para que `INK-UIG-00001` e `INK-LDA-00001` possam coexistir: o número diz
-- "o 1.º colaborador desta província".
CREATE TABLE IF NOT EXISTS public.referencia_contadores (
  codigo     text PRIMARY KEY,
  ultimo     int NOT NULL DEFAULT 0 CHECK (ultimo >= 0),
  updated_at timestamptz NOT NULL DEFAULT now()
);

-- Sem políticas: ninguém escreve aqui pelo cliente. Só a função abaixo, que é
-- SECURITY DEFINER, toca nesta tabela.
ALTER TABLE public.referencia_contadores ENABLE ROW LEVEL SECURITY;
REVOKE ALL ON public.referencia_contadores FROM PUBLIC, anon, authenticated;

CREATE OR REPLACE FUNCTION public.proxima_referencia(p_provincia_id uuid)
RETURNS text
LANGUAGE plpgsql
VOLATILE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_codigo text;
  v_num    int;
BEGIN
  SELECT pr.codigo INTO v_codigo
  FROM public.provincias pr WHERE pr.id = p_provincia_id;

  v_codigo := COALESCE(v_codigo, 'NAC');

  -- O `ON CONFLICT DO UPDATE` é atómico: dois pedidos simultâneos nunca
  -- recebem o mesmo número.
  INSERT INTO public.referencia_contadores AS c (codigo, ultimo)
  VALUES (v_codigo, 1)
  ON CONFLICT (codigo) DO UPDATE
    SET ultimo = c.ultimo + 1,
        updated_at = now()
  RETURNING c.ultimo INTO v_num;

  RETURN 'INK-' || v_codigo || '-' || lpad(v_num::text, 5, '0');
END;
$$;

-- `gerar_referencia` mantém-se como nome público (já é usada em testes e em
-- código antigo), mas passa a delegar no contador por província.
CREATE OR REPLACE FUNCTION public.gerar_referencia(p_provincia_id uuid)
RETURNS text
LANGUAGE sql
VOLATILE
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
  SELECT public.proxima_referencia(p_provincia_id);
$$;

-- Arranque dos contadores: continuam a partir da referência mais alta que já
-- existe em cada província. Sem isto, o primeiro colaborador novo do Uíge
-- voltaria a receber `00001` e colidia com quem já lá está.
INSERT INTO public.referencia_contadores AS c (codigo, ultimo)
SELECT split_part(referencia, '-', 2) AS codigo,
       MAX((split_part(referencia, '-', 3))::int) AS ultimo
FROM public.profiles
WHERE referencia ~ '^INK-[A-Z]{3}-[0-9]+$'
GROUP BY 1
ON CONFLICT (codigo) DO UPDATE
  SET ultimo = GREATEST(c.ultimo, EXCLUDED.ultimo),
      updated_at = now();

-- -----------------------------------------------------------------------------
-- 5. COMISSÕES
-- -----------------------------------------------------------------------------
-- Uma linha por venda (`UNIQUE sale_id`): é isto que impede uma comissão
-- duplicada, e não uma verificação na aplicação.
CREATE TABLE IF NOT EXISTS public.commission_payouts (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  seller_id    uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  provincia_id uuid REFERENCES public.provincias(id) ON DELETE SET NULL,
  amount       numeric(12,2) NOT NULL CHECK (amount >= 0),
  method       text,
  notes        text,
  paid_at      timestamptz NOT NULL DEFAULT now(),
  paid_by      uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at   timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.sale_commissions (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  sale_id      uuid NOT NULL UNIQUE REFERENCES public.sales(id) ON DELETE CASCADE,
  seller_id    uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  provincia_id uuid REFERENCES public.provincias(id) ON DELETE SET NULL,
  base_amount  numeric(12,2) NOT NULL DEFAULT 0 CHECK (base_amount >= 0),
  rate         numeric(5,4) NOT NULL DEFAULT 0 CHECK (rate >= 0 AND rate <= 1),
  amount       numeric(12,2) NOT NULL DEFAULT 0 CHECK (amount >= 0),
  status       public.commission_status NOT NULL DEFAULT 'pending',
  paid_at      timestamptz,
  payout_id    uuid REFERENCES public.commission_payouts(id) ON DELETE SET NULL,
  created_at   timestamptz NOT NULL DEFAULT now(),
  updated_at   timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT comissao_paga_tem_data CHECK (status <> 'paid' OR paid_at IS NOT NULL)
);

CREATE INDEX IF NOT EXISTS idx_commissions_seller ON public.sale_commissions (seller_id, status);
CREATE INDEX IF NOT EXISTS idx_commissions_prov   ON public.sale_commissions (provincia_id, created_at DESC);
CREATE INDEX IF NOT EXISTS idx_commissions_payout ON public.sale_commissions (payout_id);
CREATE INDEX IF NOT EXISTS idx_payouts_seller     ON public.commission_payouts (seller_id, paid_at DESC);

-- Calcula a comissão de cada venda. Corre depois de a venda existir, por isso
-- uma venda criada por RPC ou por INSERT directo é tratada da mesma maneira.
CREATE OR REPLACE FUNCTION public.fill_commission()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_rate numeric(5,4);
BEGIN
  -- Só reage ao que muda o valor: evita recalcular em cada UPDATE da venda.
  IF TG_OP = 'UPDATE'
     AND NEW.status       IS NOT DISTINCT FROM OLD.status
     AND NEW.total_amount IS NOT DISTINCT FROM OLD.total_amount
     AND NEW.seller_id    IS NOT DISTINCT FROM OLD.seller_id THEN
    RETURN NEW;
  END IF;

  SELECT COALESCE(sp.commission_rate, 0) INTO v_rate
  FROM public.seller_profiles sp WHERE sp.id = NEW.seller_id;
  v_rate := COALESCE(v_rate, 0);

  IF NEW.status = 'cancelled' THEN
    INSERT INTO public.sale_commissions AS c
      (sale_id, seller_id, provincia_id, base_amount, rate, amount, status)
    VALUES
      (NEW.id, NEW.seller_id, NEW.provincia_id, NEW.total_amount, v_rate, 0, 'cancelled')
    ON CONFLICT (sale_id) DO UPDATE
      SET status = 'cancelled', amount = 0, base_amount = EXCLUDED.base_amount,
          updated_at = now()
      WHERE c.status <> 'paid';   -- uma comissão já paga não se anula sozinha
  ELSE
    INSERT INTO public.sale_commissions AS c
      (sale_id, seller_id, provincia_id, base_amount, rate, amount, status)
    VALUES
      (NEW.id, NEW.seller_id, NEW.provincia_id, NEW.total_amount, v_rate,
       round(NEW.total_amount * v_rate, 2), 'pending')
    ON CONFLICT (sale_id) DO UPDATE
      SET seller_id = EXCLUDED.seller_id,
          provincia_id = EXCLUDED.provincia_id,
          base_amount = EXCLUDED.base_amount,
          rate = EXCLUDED.rate,
          amount = EXCLUDED.amount,
          updated_at = now()
      WHERE c.status = 'pending';  -- paga ou anulada fica como está
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_fill_commission ON public.sales;
CREATE TRIGGER trg_fill_commission
AFTER INSERT OR UPDATE OF status, total_amount, seller_id ON public.sales
FOR EACH ROW EXECUTE FUNCTION public.fill_commission();

-- Comissões das vendas que já existiam (a base é preservada, não se inventa).
INSERT INTO public.sale_commissions
  (sale_id, seller_id, provincia_id, base_amount, rate, amount, status)
SELECT s.id, s.seller_id, s.provincia_id, s.total_amount,
       COALESCE(sp.commission_rate, 0),
       round(s.total_amount * COALESCE(sp.commission_rate, 0), 2),
       CASE WHEN s.status = 'cancelled'
            THEN 'cancelled'::public.commission_status
            ELSE 'pending'::public.commission_status END
FROM public.sales s
LEFT JOIN public.seller_profiles sp ON sp.id = s.seller_id
ON CONFLICT (sale_id) DO NOTHING;

-- -----------------------------------------------------------------------------
-- 6. METAS
-- -----------------------------------------------------------------------------
-- Uma meta é de um colaborador OU de uma província, nunca das duas coisas.
CREATE TABLE IF NOT EXISTS public.sales_goals (
  id            uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  seller_id     uuid REFERENCES public.profiles(id) ON DELETE CASCADE,
  provincia_id  uuid REFERENCES public.provincias(id) ON DELETE CASCADE,
  period_start  date NOT NULL,
  period_end    date NOT NULL,
  target_amount numeric(12,2) NOT NULL DEFAULT 0 CHECK (target_amount >= 0),
  target_sales  int NOT NULL DEFAULT 0 CHECK (target_sales >= 0),
  notes         text,
  created_by    uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at    timestamptz NOT NULL DEFAULT now(),
  updated_at    timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT sales_goals_scope CHECK (
    (seller_id IS NOT NULL AND provincia_id IS NULL) OR
    (seller_id IS NULL AND provincia_id IS NOT NULL)
  ),
  CONSTRAINT sales_goals_periodo CHECK (period_end >= period_start)
);

CREATE UNIQUE INDEX IF NOT EXISTS uq_goal_seller
  ON public.sales_goals (seller_id, period_start, period_end)
  WHERE seller_id IS NOT NULL;
CREATE UNIQUE INDEX IF NOT EXISTS uq_goal_provincia
  ON public.sales_goals (provincia_id, period_start, period_end)
  WHERE provincia_id IS NOT NULL;

-- -----------------------------------------------------------------------------
-- 7. DEFAULTS DO COLABORADOR
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.fill_seller_defaults()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
BEGIN
  NEW.hired_at := COALESCE(NEW.hired_at, CURRENT_DATE);
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_fill_seller_defaults ON public.seller_profiles;
CREATE TRIGGER trg_fill_seller_defaults
BEFORE INSERT ON public.seller_profiles
FOR EACH ROW EXECUTE FUNCTION public.fill_seller_defaults();

-- -----------------------------------------------------------------------------
-- 8. HISTÓRICO DE ALTERAÇÕES IMPORTANTES
-- -----------------------------------------------------------------------------
-- Só os campos que mudam direitos e dinheiro: papel, província, referência,
-- estado e taxa de comissão. Não se registam alterações de morada nem de nome.
CREATE OR REPLACE FUNCTION public.audit_collaborator()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_old jsonb;
  v_new jsonb;
BEGIN
  IF TG_TABLE_NAME = 'profiles' THEN
    IF OLD.role IS NOT DISTINCT FROM NEW.role
       AND OLD.provincia_id IS NOT DISTINCT FROM NEW.provincia_id
       AND OLD.referencia   IS NOT DISTINCT FROM NEW.referencia
       AND OLD.is_active    IS NOT DISTINCT FROM NEW.is_active THEN
      RETURN NULL;
    END IF;
    v_old := jsonb_build_object('role', OLD.role, 'provincia_id', OLD.provincia_id,
                                'referencia', OLD.referencia, 'is_active', OLD.is_active);
    v_new := jsonb_build_object('role', NEW.role, 'provincia_id', NEW.provincia_id,
                                'referencia', NEW.referencia, 'is_active', NEW.is_active);
  ELSE
    IF OLD.commission_rate IS NOT DISTINCT FROM NEW.commission_rate
       AND OLD.job_title IS NOT DISTINCT FROM NEW.job_title
       AND OLD.category  IS NOT DISTINCT FROM NEW.category THEN
      RETURN NULL;
    END IF;
    v_old := jsonb_build_object('commission_rate', OLD.commission_rate,
                                'job_title', OLD.job_title, 'category', OLD.category);
    v_new := jsonb_build_object('commission_rate', NEW.commission_rate,
                                'job_title', NEW.job_title, 'category', NEW.category);
  END IF;

  INSERT INTO public.audit_logs (user_id, action, entity, entity_id, old_data, new_data)
  VALUES (auth.uid(), 'update', TG_TABLE_NAME, NEW.id, v_old, v_new);

  RETURN NULL;
END;
$$;

DROP TRIGGER IF EXISTS trg_audit_collaborator ON public.profiles;
CREATE TRIGGER trg_audit_collaborator
AFTER UPDATE ON public.profiles
FOR EACH ROW EXECUTE FUNCTION public.audit_collaborator();

DROP TRIGGER IF EXISTS trg_audit_seller ON public.seller_profiles;
CREATE TRIGGER trg_audit_seller
AFTER UPDATE ON public.seller_profiles
FOR EACH ROW EXECUTE FUNCTION public.audit_collaborator();

-- -----------------------------------------------------------------------------
-- 9. RLS
-- -----------------------------------------------------------------------------
ALTER TABLE public.sale_commissions   ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.commission_payouts ENABLE ROW LEVEL SECURITY;
ALTER TABLE public.sales_goals        ENABLE ROW LEVEL SECURITY;

-- Comissões: o colaborador vê as suas; o gestor vê as da província que gere.
DROP POLICY IF EXISTS sale_commissions_select ON public.sale_commissions;
CREATE POLICY sale_commissions_select ON public.sale_commissions
  FOR SELECT TO authenticated
  USING (
    seller_id = auth.uid()
    OR (public.is_manager() AND public.can_see_province(provincia_id))
  );

-- Escrita só pelas funções SECURITY DEFINER (o trigger e `pagar_comissoes`).
DROP POLICY IF EXISTS sale_commissions_manager_write ON public.sale_commissions;
CREATE POLICY sale_commissions_manager_write ON public.sale_commissions
  FOR ALL TO authenticated
  USING (public.is_manager() AND public.can_manage_province(provincia_id))
  WITH CHECK (public.is_manager() AND public.can_manage_province(provincia_id));

DROP POLICY IF EXISTS commission_payouts_select ON public.commission_payouts;
CREATE POLICY commission_payouts_select ON public.commission_payouts
  FOR SELECT TO authenticated
  USING (
    seller_id = auth.uid()
    OR (public.is_manager() AND public.can_see_province(provincia_id))
  );

DROP POLICY IF EXISTS commission_payouts_manager_write ON public.commission_payouts;
CREATE POLICY commission_payouts_manager_write ON public.commission_payouts
  FOR ALL TO authenticated
  USING (public.is_manager() AND public.can_manage_province(provincia_id))
  WITH CHECK (public.is_manager() AND public.can_manage_province(provincia_id));

-- Metas: a própria, a da província onde está, e o gestor vê as que gere.
DROP POLICY IF EXISTS sales_goals_select ON public.sales_goals;
CREATE POLICY sales_goals_select ON public.sales_goals
  FOR SELECT TO authenticated
  USING (
    seller_id = auth.uid()
    OR (provincia_id IS NOT NULL AND provincia_id = public.my_province())
    OR (public.is_manager() AND public.can_see_province(provincia_id))
  );

DROP POLICY IF EXISTS sales_goals_manager_write ON public.sales_goals;
CREATE POLICY sales_goals_manager_write ON public.sales_goals
  FOR ALL TO authenticated
  USING (public.is_manager() AND public.can_manage_province(provincia_id))
  WITH CHECK (public.is_manager() AND public.can_manage_province(provincia_id));

-- -----------------------------------------------------------------------------
-- 10. PERMISSÃO: QUEM PODE VER QUEM
-- -----------------------------------------------------------------------------
-- Regra única usada por todas as RPCs abaixo:
--   · o próprio;
--   · um gestor, dentro da província que gere (ou de todas, se for nacional).
CREATE OR REPLACE FUNCTION public.can_view_collaborator(p_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT CASE
    WHEN auth.uid() IS NULL THEN false
    WHEN p_id = auth.uid() THEN true
    WHEN NOT public.is_manager() THEN false
    ELSE public.can_see_province((SELECT p.provincia_id FROM public.profiles p WHERE p.id = p_id))
  END;
$$;

-- -----------------------------------------------------------------------------
-- 11. RPC: FICHA DO COLABORADOR
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.colaborador_ficha(p_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_id    uuid := COALESCE(p_id, auth.uid());
  v_p     public.profiles;
  v_sp    public.seller_profiles;
  v_prov  public.provincias;
  v_gestor text;
  v_pode  boolean;
BEGIN
  IF v_id IS NULL THEN
    RAISE EXCEPTION 'Sem sessão' USING ERRCODE = '42501';
  END IF;

  v_pode := public.can_view_collaborator(v_id);
  IF NOT v_pode THEN
    RAISE EXCEPTION 'Sem permissão para ver esta ficha' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_p FROM public.profiles WHERE id = v_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Colaborador inexistente';
  END IF;

  SELECT * INTO v_sp FROM public.seller_profiles WHERE id = v_id;
  IF v_p.provincia_id IS NOT NULL THEN
    SELECT * INTO v_prov FROM public.provincias WHERE id = v_p.provincia_id;
  END IF;
  IF v_sp.manager_id IS NOT NULL THEN
    SELECT p.full_name INTO v_gestor FROM public.profiles p WHERE p.id = v_sp.manager_id;
  END IF;

  RETURN jsonb_build_object(
    'id',            v_p.id,
    'full_name',     v_p.full_name,
    'role',          v_p.role,
    'avatar_url',    v_p.avatar_url,
    'phone',         v_p.phone,
    'email',         v_p.email,
    'is_active',     v_p.is_active,
    'created_at',    v_p.created_at,
    'referencia',    v_p.referencia,
    'provincia_id',  v_p.provincia_id,
    'provincia_nome',   v_prov.nome,
    'provincia_codigo', v_prov.codigo,
    'delegacao_nome',   v_prov.delegacao_nome,
    -- Dados pessoais: só chegam aqui depois da verificação acima.
    'bi_number',     v_sp.bi_number,
    'birth_date',    v_sp.birth_date,
    'whatsapp',      v_sp.whatsapp,
    'address',       v_sp.address,
    'municipio',     v_sp.municipio,
    -- Dados profissionais
    'job_title',     v_sp.job_title,
    'category',      v_sp.category,
    'hired_at',      v_sp.hired_at,
    'commission_rate', COALESCE(v_sp.commission_rate, 0),
    'manager_id',    v_sp.manager_id,
    'manager_name',  v_gestor,
    'region',        v_sp.region,
    'code',          v_sp.code
  );
END;
$$;

-- -----------------------------------------------------------------------------
-- 12. RPC: PAINEL INDIVIDUAL
-- -----------------------------------------------------------------------------
-- Devolve tudo o que o painel mostra, numa só chamada: identidade, cartões,
-- séries dos últimos 6 meses, histórico e alertas de meta.
CREATE OR REPLACE FUNCTION public.colaborador_painel(
  p_id   uuid DEFAULT NULL,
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
  v_id      uuid := COALESCE(p_id, auth.uid());
  v_from    timestamptz := COALESCE(p_from, date_trunc('month', now()));
  v_to      timestamptz := COALESCE(p_to, now());
  v_p       public.profiles;
  v_sp      public.seller_profiles;
  v_prov    public.provincias;
  v_meta    public.sales_goals;
  v_meta_pv public.sales_goals;
  v_valor   numeric(14,2) := 0;
  v_qtd     int := 0;
  v_com_total numeric(14,2) := 0;
  v_com_paga  numeric(14,2) := 0;
  v_com_pend  numeric(14,2) := 0;
  v_clientes  int := 0;
  v_ativos    int := 0;
  v_posicao   int := NULL;
  v_equipa    int := NULL;
  v_alvo      numeric(14,2) := 0;
  v_pct       numeric(6,2) := 0;
  v_meses     text[] := ARRAY[]::text[];
  v_serie_v   numeric[] := ARRAY[]::numeric[];
  v_serie_c   numeric[] := ARRAY[]::numeric[];
  v_mes       date;
  i           int;
BEGIN
  IF v_id IS NULL THEN
    RAISE EXCEPTION 'Sem sessão' USING ERRCODE = '42501';
  END IF;
  IF NOT public.can_view_collaborator(v_id) THEN
    RAISE EXCEPTION 'Sem permissão para ver este painel' USING ERRCODE = '42501';
  END IF;

  SELECT * INTO v_p FROM public.profiles WHERE id = v_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Colaborador inexistente';
  END IF;
  SELECT * INTO v_sp FROM public.seller_profiles WHERE id = v_id;
  IF v_p.provincia_id IS NOT NULL THEN
    SELECT * INTO v_prov FROM public.provincias WHERE id = v_p.provincia_id;
  END IF;

  -- Vendas válidas do período (canceladas fora).
  SELECT COALESCE(SUM(s.total_amount), 0), COUNT(*)
    INTO v_valor, v_qtd
  FROM public.sales s
  WHERE s.seller_id = v_id
    AND s.status <> 'cancelled'
    AND s.created_at BETWEEN v_from AND v_to;

  SELECT COALESCE(SUM(c.amount), 0),
         COALESCE(SUM(c.amount) FILTER (WHERE c.status = 'paid'), 0),
         COALESCE(SUM(c.amount) FILTER (WHERE c.status = 'pending'), 0)
    INTO v_com_total, v_com_paga, v_com_pend
  FROM public.sale_commissions c
  WHERE c.seller_id = v_id;

  SELECT COUNT(*) INTO v_clientes
  FROM public.seller_customers sc WHERE sc.seller_id = v_id;
  SELECT COUNT(*) INTO v_ativos
  FROM public.seller_customers sc WHERE sc.seller_id = v_id AND sc.is_active = true;

  -- Meta individual do mês corrente; se não houver, a meta da província serve
  -- de referência (é o objectivo da equipa, não uma meta inventada).
  SELECT * INTO v_meta
  FROM public.sales_goals g
  WHERE g.seller_id = v_id
    AND CURRENT_DATE BETWEEN g.period_start AND g.period_end
  ORDER BY g.period_start DESC LIMIT 1;

  IF v_meta.id IS NULL AND v_p.provincia_id IS NOT NULL THEN
    SELECT * INTO v_meta_pv
    FROM public.sales_goals g
    WHERE g.provincia_id = v_p.provincia_id
      AND CURRENT_DATE BETWEEN g.period_start AND g.period_end
    ORDER BY g.period_start DESC LIMIT 1;
  END IF;

  v_alvo := COALESCE(NULLIF(v_meta.target_amount, 0), v_meta_pv.target_amount, 0);
  IF v_alvo > 0 THEN
    v_pct := round(LEAST(v_valor / v_alvo * 100, 999), 2);
  END IF;

  -- Posição no ranking da província (só faz sentido para colaboradores).
  IF v_p.provincia_id IS NOT NULL THEN
    SELECT COUNT(*) INTO v_equipa
    FROM public.profiles p
    WHERE p.role = 'seller' AND p.is_active = true AND p.provincia_id = v_p.provincia_id;

    SELECT COUNT(*) + 1 INTO v_posicao
    FROM (
      SELECT p.id, COALESCE(SUM(s.total_amount), 0) AS v
      FROM public.profiles p
      LEFT JOIN public.sales s
        ON s.seller_id = p.id AND s.status <> 'cancelled'
       AND s.created_at BETWEEN v_from AND v_to
      WHERE p.role = 'seller' AND p.is_active = true AND p.provincia_id = v_p.provincia_id
      GROUP BY p.id
    ) t
    WHERE t.v > v_valor;
  END IF;

  -- Séries dos últimos 6 meses (inclui o corrente).
  -- `REVERSE` é obrigatório: sem ele, `5..0` não itera nenhuma vez.
  FOR i IN REVERSE 5..0 LOOP
    v_mes := date_trunc('month', now())::date - (i || ' month')::interval;
    v_meses := v_meses || to_char(v_mes, 'YYYY-MM');
    v_serie_v := v_serie_v || COALESCE((
      SELECT SUM(s.total_amount) FROM public.sales s
      WHERE s.seller_id = v_id AND s.status <> 'cancelled'
        AND s.created_at >= v_mes AND s.created_at < (v_mes + interval '1 month')
    ), 0);
    v_serie_c := v_serie_c || COALESCE((
      SELECT SUM(c.amount) FROM public.sale_commissions c
      WHERE c.seller_id = v_id AND c.status <> 'cancelled'
        AND c.created_at >= v_mes AND c.created_at < (v_mes + interval '1 month')
    ), 0);
  END LOOP;

  RETURN jsonb_build_object(
    'identidade', jsonb_build_object(
      'id', v_p.id,
      'full_name', v_p.full_name,
      'avatar_url', v_p.avatar_url,
      'phone', v_p.phone,
      'whatsapp', v_sp.whatsapp,
      'email', v_p.email,
      'referencia', v_p.referencia,
      'role', v_p.role,
      'is_active', v_p.is_active,
      'created_at', v_p.created_at,
      'job_title', v_sp.job_title,
      'category', v_sp.category,
      'hired_at', v_sp.hired_at,
      'provincia_id', v_p.provincia_id,
      'provincia_nome', v_prov.nome,
      'provincia_codigo', v_prov.codigo,
      'delegacao_nome', v_prov.delegacao_nome,
      'delegacao_telefone', v_prov.delegacao_telefone
    ),
    'cartoes', jsonb_build_object(
      'clientes_total', v_clientes,
      'clientes_ativos', v_ativos,
      'vendas_count', v_qtd,
      'vendas_valor', v_valor,
      'comissao_total', v_com_total,
      'comissao_paga', v_com_paga,
      'comissao_pendente', v_com_pend,
      'meta_valor', v_alvo,
      'meta_pct', v_pct,
      'meta_origem', CASE WHEN v_meta.id IS NOT NULL THEN 'individual'
                          WHEN v_meta_pv.id IS NOT NULL THEN 'provincia'
                          ELSE NULL END,
      'posicao', v_posicao,
      'equipa', v_equipa
    ),
    'series', jsonb_build_object(
      'meses', to_jsonb(v_meses),
      'vendas', to_jsonb(v_serie_v),
      'comissoes', to_jsonb(v_serie_c)
    ),
    'historico', jsonb_build_object(
      'vendas', (
        SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) FROM (
          SELECT s.id, s.reference, s.total_amount, s.status, s.created_at,
                 COALESCE(c.amount, 0) AS comissao
          FROM public.sales s
          LEFT JOIN public.sale_commissions c ON c.sale_id = s.id
          WHERE s.seller_id = v_id
          ORDER BY s.created_at DESC LIMIT 8
        ) t
      ),
      'clientes', (
        SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) FROM (
          SELECT p.full_name, p.phone, sc.is_active, sc.assigned_at
          FROM public.seller_customers sc
          JOIN public.profiles p ON p.id = sc.customer_id
          WHERE sc.seller_id = v_id
          ORDER BY sc.assigned_at DESC LIMIT 8
        ) t
      ),
      'pagamentos', (
        SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) FROM (
          SELECT cp.id, cp.amount, cp.paid_at, cp.method, cp.notes
          FROM public.commission_payouts cp
          WHERE cp.seller_id = v_id
          ORDER BY cp.paid_at DESC LIMIT 8
        ) t
      )
    ),
    'alertas', (
      SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) FROM (
        SELECT 'meta_atingida' AS tipo,
               'Meta mensal atingida: ' || v_pct || '%' AS texto
        WHERE v_alvo > 0 AND v_pct >= 100
        UNION ALL
        SELECT 'meta_perto',
               'Faltam ' || round(v_alvo - v_valor, 2) || ' AOA para a meta'
        WHERE v_alvo > 0 AND v_pct >= 80 AND v_pct < 100
        UNION ALL
        SELECT 'comissao_pendente',
               'Tem ' || v_com_pend || ' AOA de comissão por receber'
        WHERE v_com_pend > 0
      ) t
    )
  );
END;
$$;

-- -----------------------------------------------------------------------------
-- 13. RPC: PESQUISA DE COLABORADORES (gestão)
-- -----------------------------------------------------------------------------
-- A pesquisa é feita no servidor: devolve só o que o gestor pode ver e já com
-- os indicadores, para a tabela não ter de cruzar tabelas no cliente.
CREATE OR REPLACE FUNCTION public.pesquisar_colaboradores(
  p_texto      text DEFAULT NULL,
  p_provincia  uuid DEFAULT NULL,
  p_municipio  text DEFAULT NULL,
  p_estado     text DEFAULT NULL,   -- 'ativos' | 'inativos' | NULL
  p_ordem      text DEFAULT NULL    -- 'nome' | 'vendas' | 'clientes' | 'comissao' | 'meta'
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_texto  text := NULLIF(btrim(COALESCE(p_texto, '')), '');
  v_digitos text := regexp_replace(COALESCE(p_texto, ''), '[^0-9]', '', 'g');
  v_prov   uuid := CASE
                     WHEN public.is_national() THEN p_provincia
                     ELSE public.my_province()
                   END;
  v_mes    date := date_trunc('month', now())::date;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão pode pesquisar colaboradores' USING ERRCODE = '42501';
  END IF;

  RETURN COALESCE((
    SELECT jsonb_agg(t ORDER BY
      CASE p_ordem
        WHEN 'vendas'   THEN t.vendas_valor
        WHEN 'clientes' THEN t.clientes::numeric
        WHEN 'comissao' THEN t.comissao_total
        WHEN 'meta'     THEN t.meta_pct
      END DESC NULLS LAST,
      t.nome ASC
    )
    FROM (
      SELECT
        p.id,
        p.full_name  AS nome,
        p.referencia,
        p.avatar_url,
        p.phone,
        p.is_active,
        p.created_at,
        p.provincia_id,
        pr.nome      AS provincia,
        pr.codigo    AS provincia_codigo,
        sp.municipio,
        sp.bi_number,
        sp.job_title,
        sp.category,
        sp.commission_rate,
        COALESCE(cl.total, 0)  AS clientes,
        COALESCE(cl.ativos, 0) AS clientes_ativos,
        COALESCE(v.qtd, 0)     AS vendas_count,
        COALESCE(v.valor, 0)   AS vendas_valor,
        COALESCE(cm.total, 0)  AS comissao_total,
        COALESCE(cm.pendente, 0) AS comissao_pendente,
        COALESCE(m.alvo, 0)    AS meta_valor,
        CASE WHEN COALESCE(m.alvo, 0) > 0
             THEN round(COALESCE(v.valor, 0) / m.alvo * 100, 2)
             ELSE 0 END        AS meta_pct
      FROM public.profiles p
      LEFT JOIN public.seller_profiles sp ON sp.id = p.id
      LEFT JOIN public.provincias pr      ON pr.id = p.provincia_id
      LEFT JOIN LATERAL (
        SELECT COUNT(*) AS total, COUNT(*) FILTER (WHERE sc.is_active) AS ativos
        FROM public.seller_customers sc WHERE sc.seller_id = p.id
      ) cl ON true
      LEFT JOIN LATERAL (
        SELECT COUNT(*) AS qtd, SUM(s.total_amount) AS valor
        FROM public.sales s
        WHERE s.seller_id = p.id AND s.status <> 'cancelled'
      ) v ON true
      LEFT JOIN LATERAL (
        SELECT SUM(c.amount) AS total,
               SUM(c.amount) FILTER (WHERE c.status = 'pending') AS pendente
        FROM public.sale_commissions c
        WHERE c.seller_id = p.id AND c.status <> 'cancelled'
      ) cm ON true
      LEFT JOIN LATERAL (
        SELECT g.target_amount AS alvo
        FROM public.sales_goals g
        WHERE g.seller_id = p.id AND v_mes BETWEEN g.period_start AND g.period_end
        ORDER BY g.period_start DESC LIMIT 1
      ) m ON true
      WHERE p.role = 'seller'
        AND (v_prov IS NULL OR p.provincia_id = v_prov)
        AND (p_municipio IS NULL OR btrim(p_municipio) = '' OR sp.municipio = p_municipio)
        AND (p_estado IS NULL OR p_estado = ''
             OR (p_estado = 'ativos'   AND p.is_active)
             OR (p_estado = 'inativos' AND NOT p.is_active))
        AND (
          v_texto IS NULL
          OR p.referencia ILIKE '%' || v_texto || '%'
          OR p.full_name  ILIKE '%' || v_texto || '%'
          OR sp.bi_number ILIKE '%' || v_texto || '%'
          OR (length(v_digitos) >= 3 AND regexp_replace(COALESCE(p.phone, ''), '[^0-9]', '', 'g') LIKE '%' || v_digitos || '%')
        )
    ) t
  ), '[]'::jsonb);
END;
$$;

-- -----------------------------------------------------------------------------
-- 14. RPC: VISÃO GERAL DA REDE (gestão)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.colaboradores_overview(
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
  v_prov uuid := CASE WHEN public.is_national() THEN NULL ELSE public.my_province() END;
  v_mes  date := date_trunc('month', now())::date;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão pode ver a rede' USING ERRCODE = '42501';
  END IF;

  RETURN jsonb_build_object(
    'period_from', v_from,
    'period_to', v_to,
    'scope', CASE WHEN v_prov IS NULL THEN 'nacional' ELSE 'provincial' END,
    'totais', jsonb_build_object(
      'colaboradores', (
        SELECT COUNT(*) FROM public.profiles p
        WHERE p.role = 'seller' AND (v_prov IS NULL OR p.provincia_id = v_prov)
      ),
      'colaboradores_ativos', (
        SELECT COUNT(*) FROM public.profiles p
        WHERE p.role = 'seller' AND p.is_active AND (v_prov IS NULL OR p.provincia_id = v_prov)
      ),
      'colaboradores_inativos', (
        SELECT COUNT(*) FROM public.profiles p
        WHERE p.role = 'seller' AND NOT p.is_active AND (v_prov IS NULL OR p.provincia_id = v_prov)
      ),
      'clientes', (
        SELECT COUNT(*) FROM public.profiles p
        WHERE p.role = 'customer' AND (v_prov IS NULL OR p.provincia_id = v_prov)
      ),
      'vendas_count', (
        SELECT COUNT(*) FROM public.sales s
        WHERE s.status <> 'cancelled' AND s.created_at BETWEEN v_from AND v_to
          AND (v_prov IS NULL OR s.provincia_id = v_prov)
      ),
      'vendas_valor', (
        SELECT COALESCE(SUM(s.total_amount), 0) FROM public.sales s
        WHERE s.status <> 'cancelled' AND s.created_at BETWEEN v_from AND v_to
          AND (v_prov IS NULL OR s.provincia_id = v_prov)
      ),
      'comissao_gerada', (
        SELECT COALESCE(SUM(c.amount), 0) FROM public.sale_commissions c
        WHERE c.status <> 'cancelled' AND c.created_at BETWEEN v_from AND v_to
          AND (v_prov IS NULL OR c.provincia_id = v_prov)
      ),
      'comissao_paga', (
        SELECT COALESCE(SUM(c.amount), 0) FROM public.sale_commissions c
        WHERE c.status = 'paid'
          AND (v_prov IS NULL OR c.provincia_id = v_prov)
      ),
      'comissao_pendente', (
        SELECT COALESCE(SUM(c.amount), 0) FROM public.sale_commissions c
        WHERE c.status = 'pending'
          AND (v_prov IS NULL OR c.provincia_id = v_prov)
      ),
      'metas_atingidas', (
        SELECT COUNT(*) FROM (
          SELECT g.seller_id, g.target_amount
          FROM public.sales_goals g
          WHERE g.seller_id IS NOT NULL
            AND v_mes BETWEEN g.period_start AND g.period_end
            AND (v_prov IS NULL OR EXISTS (
              SELECT 1 FROM public.profiles p
              WHERE p.id = g.seller_id AND p.provincia_id = v_prov))
        ) g
        WHERE g.target_amount > 0 AND COALESCE((
          SELECT SUM(s.total_amount) FROM public.sales s
          WHERE s.seller_id = g.seller_id AND s.status <> 'cancelled'
            AND s.created_at BETWEEN v_from AND v_to
        ), 0) >= g.target_amount
      ),
      'metas_em_curso', (
        SELECT COUNT(*) FROM public.sales_goals g
        WHERE g.seller_id IS NOT NULL
          AND v_mes BETWEEN g.period_start AND g.period_end
          AND (v_prov IS NULL OR EXISTS (
            SELECT 1 FROM public.profiles p
            WHERE p.id = g.seller_id AND p.provincia_id = v_prov))
      )
    ),
    'provincias', (
      SELECT COALESCE(jsonb_agg(t ORDER BY t.vendas_valor DESC), '[]'::jsonb)
      FROM (
        SELECT
          pr.id, pr.nome, pr.codigo,
          (SELECT COUNT(*) FROM public.profiles p
           WHERE p.role = 'seller' AND p.provincia_id = pr.id) AS colaboradores,
          (SELECT COUNT(*) FROM public.profiles p
           WHERE p.role = 'seller' AND p.is_active AND p.provincia_id = pr.id) AS colaboradores_ativos,
          (SELECT COUNT(*) FROM public.profiles p
           WHERE p.role = 'customer' AND p.provincia_id = pr.id) AS clientes,
          (SELECT COUNT(*) FROM public.sales s
           WHERE s.provincia_id = pr.id AND s.status <> 'cancelled'
             AND s.created_at BETWEEN v_from AND v_to) AS vendas_count,
          COALESCE((SELECT SUM(s.total_amount) FROM public.sales s
           WHERE s.provincia_id = pr.id AND s.status <> 'cancelled'
             AND s.created_at BETWEEN v_from AND v_to), 0) AS vendas_valor,
          COALESCE((SELECT SUM(c.amount) FROM public.sale_commissions c
           WHERE c.provincia_id = pr.id AND c.status <> 'cancelled'), 0) AS comissao,
          COALESCE((SELECT SUM(c.amount) FROM public.sale_commissions c
           WHERE c.provincia_id = pr.id AND c.status = 'pending'), 0) AS comissao_pendente
        FROM public.provincias pr
        WHERE pr.is_active AND (v_prov IS NULL OR pr.id = v_prov)
      ) t
    ),
    'ranking', (
      SELECT COALESCE(jsonb_agg(t), '[]'::jsonb)
      FROM (
        SELECT p.id, p.full_name AS nome, p.referencia, p.avatar_url,
               pr.nome AS provincia,
               COALESCE(SUM(s.total_amount), 0) AS vendas_valor,
               COUNT(s.id) AS vendas_count,
               COALESCE(SUM(c.amount) FILTER (WHERE c.status <> 'cancelled'), 0) AS comissao
        FROM public.profiles p
        LEFT JOIN public.provincias pr ON pr.id = p.provincia_id
        LEFT JOIN public.sales s
          ON s.seller_id = p.id AND s.status <> 'cancelled'
         AND s.created_at BETWEEN v_from AND v_to
        LEFT JOIN public.sale_commissions c ON c.sale_id = s.id
        WHERE p.role = 'seller' AND p.is_active
          AND (v_prov IS NULL OR p.provincia_id = v_prov)
        GROUP BY p.id, p.full_name, p.referencia, p.avatar_url, pr.nome
        ORDER BY COALESCE(SUM(s.total_amount), 0) DESC, p.full_name
        LIMIT 10
      ) t
    )
  );
END;
$$;

-- -----------------------------------------------------------------------------
-- 15. RPC: METAS E PAGAMENTOS
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.definir_meta(
  p_seller_id     uuid DEFAULT NULL,
  p_provincia_id  uuid DEFAULT NULL,
  p_inicio        date DEFAULT NULL,
  p_fim           date DEFAULT NULL,
  p_valor         numeric DEFAULT 0,
  p_vendas        int DEFAULT 0
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_inicio date := COALESCE(p_inicio, date_trunc('month', now())::date);
  v_fim    date := COALESCE(p_fim, (date_trunc('month', now()) + interval '1 month - 1 day')::date);
  v_prov   uuid;
  v_id     uuid;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão pode definir metas' USING ERRCODE = '42501';
  END IF;

  IF (p_seller_id IS NULL) = (p_provincia_id IS NULL) THEN
    RAISE EXCEPTION 'Indique um colaborador OU uma província';
  END IF;

  IF p_seller_id IS NOT NULL THEN
    SELECT p.provincia_id INTO v_prov FROM public.profiles p WHERE p.id = p_seller_id;
    IF NOT FOUND THEN
      RAISE EXCEPTION 'Colaborador inexistente';
    END IF;
  ELSE
    v_prov := p_provincia_id;
  END IF;

  IF NOT public.can_manage_province(v_prov) THEN
    RAISE EXCEPTION 'Só pode definir metas na província que gere' USING ERRCODE = '42501';
  END IF;

  IF p_seller_id IS NOT NULL THEN
    INSERT INTO public.sales_goals AS g
      (seller_id, period_start, period_end, target_amount, target_sales, created_by)
    VALUES (p_seller_id, v_inicio, v_fim, COALESCE(p_valor, 0), COALESCE(p_vendas, 0), auth.uid())
    ON CONFLICT (seller_id, period_start, period_end) WHERE seller_id IS NOT NULL
    DO UPDATE SET target_amount = EXCLUDED.target_amount,
                  target_sales  = EXCLUDED.target_sales,
                  updated_at = now()
    RETURNING g.id INTO v_id;
  ELSE
    INSERT INTO public.sales_goals AS g
      (provincia_id, period_start, period_end, target_amount, target_sales, created_by)
    VALUES (p_provincia_id, v_inicio, v_fim, COALESCE(p_valor, 0), COALESCE(p_vendas, 0), auth.uid())
    ON CONFLICT (provincia_id, period_start, period_end) WHERE provincia_id IS NOT NULL
    DO UPDATE SET target_amount = EXCLUDED.target_amount,
                  target_sales  = EXCLUDED.target_sales,
                  updated_at = now()
    RETURNING g.id INTO v_id;
  END IF;

  RETURN jsonb_build_object('id', v_id, 'inicio', v_inicio, 'fim', v_fim,
                            'valor', COALESCE(p_valor, 0), 'vendas', COALESCE(p_vendas, 0));
END;
$$;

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

  -- Só comissões com valor: uma venda a 0% gera uma linha de 0 AOA, e pagar
  -- zero não é um pagamento.
  SELECT COALESCE(SUM(c.amount), 0), COUNT(*)
    INTO v_total, v_qtd
  FROM public.sale_commissions c
  WHERE c.seller_id = p_seller_id AND c.status = 'pending' AND c.amount > 0;

  IF v_total <= 0 THEN
    RAISE EXCEPTION 'Não há comissões pendentes';
  END IF;

  INSERT INTO public.commission_payouts (seller_id, provincia_id, amount, method, notes, paid_by)
  VALUES (p_seller_id, v_prov, v_total, p_method, p_notes, auth.uid())
  RETURNING id INTO v_payout;

  UPDATE public.sale_commissions c
  SET status = 'paid', paid_at = now(), payout_id = v_payout, updated_at = now()
  WHERE c.seller_id = p_seller_id AND c.status = 'pending' AND c.amount > 0;

  RETURN jsonb_build_object('payout_id', v_payout, 'amount', v_total, 'comissoes', v_qtd);
END;
$$;

-- -----------------------------------------------------------------------------
-- 16. RPC: ACTUALIZAR DADOS DO COLABORADOR
-- -----------------------------------------------------------------------------
-- O próprio só mexe em contactos e morada. Tudo o resto (BI, função, categoria,
-- taxa de comissão, estado) é da gestão. A lista é explícita: um campo novo no
-- formulário não passa a ser editável só por existir.
CREATE OR REPLACE FUNCTION public.atualizar_perfil_colaborador(
  p_id     uuid,
  p_campos jsonb
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_eu      uuid := auth.uid();
  v_gestor  boolean := public.is_manager();
  v_prov    uuid;
  v_pode    boolean;
BEGIN
  IF v_eu IS NULL THEN
    RAISE EXCEPTION 'Sem sessão' USING ERRCODE = '42501';
  END IF;

  SELECT p.provincia_id INTO v_prov FROM public.profiles p WHERE p.id = p_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Colaborador inexistente';
  END IF;

  v_pode := (p_id = v_eu) OR (v_gestor AND public.can_manage_province(v_prov));
  IF NOT v_pode THEN
    RAISE EXCEPTION 'Sem permissão para alterar este perfil' USING ERRCODE = '42501';
  END IF;

  -- A ficha tem de existir para se guardar dados de colaborador.
  INSERT INTO public.seller_profiles (id) VALUES (p_id)
  ON CONFLICT (id) DO NOTHING;

  -- --- campos que o próprio pode alterar ---
  IF p_campos ? 'whatsapp' THEN
    UPDATE public.seller_profiles SET whatsapp = NULLIF(btrim(p_campos->>'whatsapp'), ''), updated_at = now() WHERE id = p_id;
  END IF;
  IF p_campos ? 'address' THEN
    UPDATE public.seller_profiles SET address = NULLIF(btrim(p_campos->>'address'), ''), updated_at = now() WHERE id = p_id;
  END IF;
  IF p_campos ? 'municipio' THEN
    UPDATE public.seller_profiles SET municipio = NULLIF(btrim(p_campos->>'municipio'), ''), updated_at = now() WHERE id = p_id;
  END IF;
  IF p_campos ? 'avatar_url' THEN
    UPDATE public.profiles SET avatar_url = NULLIF(btrim(p_campos->>'avatar_url'), ''), updated_at = now() WHERE id = p_id;
  END IF;

  -- --- campos reservados à gestão ---
  -- Recusar é melhor do que ignorar em silêncio: um formulário que envie o BI
  -- tem de saber que não foi guardado.
  IF NOT (v_gestor AND public.can_manage_province(v_prov))
     AND p_campos ?| ARRAY['full_name','bi_number','birth_date','job_title',
                           'category','hired_at','manager_id','commission_rate','is_active'] THEN
    RAISE EXCEPTION 'Só a gestão pode alterar estes campos' USING ERRCODE = '42501';
  END IF;

  IF v_gestor AND public.can_manage_province(v_prov) THEN
    IF p_campos ? 'full_name' THEN
      UPDATE public.profiles SET full_name = btrim(p_campos->>'full_name'), updated_at = now() WHERE id = p_id;
    END IF;
    IF p_campos ? 'bi_number' THEN
      UPDATE public.seller_profiles SET bi_number = NULLIF(upper(btrim(p_campos->>'bi_number')), ''), updated_at = now() WHERE id = p_id;
    END IF;
    IF p_campos ? 'birth_date' THEN
      UPDATE public.seller_profiles SET birth_date = NULLIF(p_campos->>'birth_date', '')::date, updated_at = now() WHERE id = p_id;
    END IF;
    IF p_campos ? 'job_title' THEN
      UPDATE public.seller_profiles SET job_title = NULLIF(btrim(p_campos->>'job_title'), ''), updated_at = now() WHERE id = p_id;
    END IF;
    IF p_campos ? 'category' THEN
      UPDATE public.seller_profiles SET category = NULLIF(btrim(p_campos->>'category'), ''), updated_at = now() WHERE id = p_id;
    END IF;
    IF p_campos ? 'hired_at' THEN
      UPDATE public.seller_profiles SET hired_at = NULLIF(p_campos->>'hired_at', '')::date, updated_at = now() WHERE id = p_id;
    END IF;
    IF p_campos ? 'manager_id' THEN
      UPDATE public.seller_profiles SET manager_id = NULLIF(p_campos->>'manager_id', '')::uuid, updated_at = now() WHERE id = p_id;
    END IF;
    IF p_campos ? 'commission_rate' THEN
      UPDATE public.seller_profiles
      SET commission_rate = LEAST(GREATEST(COALESCE((p_campos->>'commission_rate')::numeric, 0), 0), 1),
          updated_at = now()
      WHERE id = p_id;
    END IF;
    IF p_campos ? 'is_active' THEN
      UPDATE public.profiles SET is_active = COALESCE((p_campos->>'is_active')::boolean, true), updated_at = now() WHERE id = p_id;
    END IF;
  END IF;

  RETURN public.colaborador_ficha(p_id);
END;
$$;

-- -----------------------------------------------------------------------------
-- 17. INDICADORES EXISTENTES PASSAM A IGNORAR VENDAS CANCELADAS
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.seller_stats(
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
  v_uid   uuid := auth.uid();
  v_from  timestamptz := COALESCE(p_from, date_trunc('month', now()));
  v_to    timestamptz := COALESCE(p_to, now());
  v_total numeric(14,2);
  v_count int;
  v_units int;
  v_customers int;
  v_top jsonb;
BEGIN
  SELECT COALESCE(SUM(s.total_amount), 0), COUNT(*)
    INTO v_total, v_count
  FROM public.sales s
  WHERE s.seller_id = v_uid AND s.status <> 'cancelled'
    AND s.created_at BETWEEN v_from AND v_to;

  SELECT COALESCE(SUM(si.quantity), 0)
    INTO v_units
  FROM public.sale_items si
  JOIN public.sales s ON s.id = si.sale_id
  WHERE s.seller_id = v_uid AND s.status <> 'cancelled'
    AND s.created_at BETWEEN v_from AND v_to;

  SELECT COUNT(*) INTO v_customers
  FROM public.seller_customers sc
  WHERE sc.seller_id = v_uid AND sc.is_active = true;

  SELECT COALESCE(jsonb_agg(t), '[]'::jsonb) INTO v_top
  FROM (
    SELECT si.product_snapshot->>'name' AS name, SUM(si.quantity) AS units, SUM(si.total_price) AS value
    FROM public.sale_items si
    JOIN public.sales s ON s.id = si.sale_id
    WHERE s.seller_id = v_uid AND s.status <> 'cancelled'
      AND s.created_at BETWEEN v_from AND v_to
    GROUP BY si.product_snapshot->>'name'
    ORDER BY SUM(si.quantity) DESC
    LIMIT 5
  ) t;

  RETURN jsonb_build_object(
    'period_from', v_from,
    'period_to', v_to,
    'total_sales_value', v_total,
    'sales_count', v_count,
    'units_sold', v_units,
    'customers_count', v_customers,
    'top_products', v_top
  );
END;
$$;

-- -----------------------------------------------------------------------------
-- 18. INDICADORES DA GERÊNCIA (mesma função, agora sem vendas canceladas)
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.dashboard_stats(
  p_from         timestamptz DEFAULT NULL,
  p_to           timestamptz DEFAULT NULL,
  p_provincia_id uuid DEFAULT NULL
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
  v_prov uuid := CASE
                   WHEN public.is_national() THEN p_provincia_id
                   ELSE public.my_province()
                 END;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gerência pode consultar indicadores' USING ERRCODE = '42501';
  END IF;

  RETURN jsonb_build_object(
    'period_from', v_from,
    'period_to', v_to,
    'provincia_id', v_prov,
    'scope', CASE WHEN v_prov IS NULL THEN 'nacional' ELSE 'provincial' END,
    'sales_total_value', (
      SELECT COALESCE(SUM(s.total_amount), 0) FROM public.sales s
      WHERE s.created_at BETWEEN v_from AND v_to
        AND s.status <> 'cancelled'
        AND (v_prov IS NULL OR s.provincia_id = v_prov)
    ),
    'sales_count', (
      SELECT COUNT(*) FROM public.sales s
      WHERE s.created_at BETWEEN v_from AND v_to
        AND s.status <> 'cancelled'
        AND (v_prov IS NULL OR s.provincia_id = v_prov)
    ),
    'orders_count', (
      SELECT COUNT(*) FROM public.orders o
      WHERE o.created_at BETWEEN v_from AND v_to
        AND (v_prov IS NULL OR o.provincia_id = v_prov)
    ),
    'orders_by_status', (
      SELECT COALESCE(jsonb_object_agg(t.status, t.qty), '{}'::jsonb)
      FROM (
        SELECT o.status::text AS status, COUNT(*) AS qty
        FROM public.orders o
        WHERE o.created_at BETWEEN v_from AND v_to
          AND (v_prov IS NULL OR o.provincia_id = v_prov)
        GROUP BY o.status
      ) t
    ),
    'customers_count', (
      SELECT COUNT(*) FROM public.profiles p
      WHERE p.role = 'customer'
        AND (v_prov IS NULL OR p.provincia_id = v_prov)
    ),
    'sellers_count', (
      SELECT COUNT(*) FROM public.profiles p
      WHERE p.role = 'seller' AND p.is_active = true
        AND (v_prov IS NULL OR p.provincia_id = v_prov)
    ),
    'active_reservations', (
      SELECT COUNT(*) FROM public.reservations r
      WHERE r.status = 'active'
        AND (v_prov IS NULL OR r.provincia_id = v_prov)
    ),
    'pending_discounts', (
      SELECT COUNT(*) FROM public.discount_requests d
      WHERE d.status = 'pending'
        AND (v_prov IS NULL OR EXISTS (
          SELECT 1 FROM public.profiles p
          WHERE p.id = d.customer_id AND p.provincia_id = v_prov
        ))
    ),
    'low_stock_products', (
      SELECT COALESCE(jsonb_agg(t), '[]'::jsonb)
      FROM (
        SELECT p.name, i.quantity, i.low_stock_threshold, pr.nome AS provincia
        FROM public.inventory i
        JOIN public.products p ON p.id = i.product_id
        LEFT JOIN public.provincias pr ON pr.id = i.provincia_id
        WHERE i.quantity <= i.low_stock_threshold
          AND (v_prov IS NULL OR i.provincia_id = v_prov)
        ORDER BY i.quantity ASC
        LIMIT 20
      ) t
    ),
    'sales_by_seller', (
      SELECT COALESCE(jsonb_agg(t), '[]'::jsonb)
      FROM (
        SELECT pr.full_name AS seller, COUNT(*) AS sales, SUM(s.total_amount) AS value
        FROM public.sales s
        JOIN public.profiles pr ON pr.id = s.seller_id
        WHERE s.created_at BETWEEN v_from AND v_to
          AND s.status <> 'cancelled'
          AND (v_prov IS NULL OR s.provincia_id = v_prov)
        GROUP BY pr.full_name
        ORDER BY SUM(s.total_amount) DESC
        LIMIT 20
      ) t
    ),
    'top_products', (
      SELECT COALESCE(jsonb_agg(t), '[]'::jsonb)
      FROM (
        SELECT si.product_snapshot->>'name' AS name, SUM(si.quantity) AS units, SUM(si.total_price) AS value
        FROM public.sale_items si
        JOIN public.sales s ON s.id = si.sale_id
        WHERE s.created_at BETWEEN v_from AND v_to
          AND s.status <> 'cancelled'
          AND (v_prov IS NULL OR s.provincia_id = v_prov)
        GROUP BY si.product_snapshot->>'name'
        ORDER BY SUM(si.quantity) DESC
        LIMIT 10
      ) t
    )
  );
END;
$$;

-- -----------------------------------------------------------------------------
-- 19. PERMISSÕES
-- -----------------------------------------------------------------------------
GRANT EXECUTE ON FUNCTION public.proxima_referencia(uuid)              TO authenticated;
GRANT EXECUTE ON FUNCTION public.can_view_collaborator(uuid)           TO authenticated;
GRANT EXECUTE ON FUNCTION public.colaborador_ficha(uuid)               TO authenticated;
GRANT EXECUTE ON FUNCTION public.colaborador_painel(uuid, timestamptz, timestamptz) TO authenticated;
GRANT EXECUTE ON FUNCTION public.pesquisar_colaboradores(text, uuid, text, text, text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.colaboradores_overview(timestamptz, timestamptz) TO authenticated;
GRANT EXECUTE ON FUNCTION public.definir_meta(uuid, uuid, date, date, numeric, int) TO authenticated;
GRANT EXECUTE ON FUNCTION public.pagar_comissoes(uuid, text, text)     TO authenticated;
GRANT EXECUTE ON FUNCTION public.atualizar_perfil_colaborador(uuid, jsonb) TO authenticated;

-- Realtime: o painel do colaborador reage a novas comissões.
DO $$
BEGIN
  EXECUTE 'ALTER PUBLICATION supabase_realtime ADD TABLE public.sale_commissions';
EXCEPTION WHEN duplicate_object THEN NULL;
        WHEN undefined_object THEN NULL;
END $$;


-- ###########################################################################
-- ##  PARTE 7 de 41 — CONTEÚDOS PUBLICADOS E FORMAÇÃO
-- ###########################################################################

-- =============================================================================
-- INUKA ANGOLA — MIGRAÇÃO 7 : CONTEÚDOS PUBLICADOS E FORMAÇÃO
--
-- O estúdio de design deixa de ser um editor isolado e passa a ter um destino.
-- Esta migração cria o registo central de conteúdos (`content_items`) que liga
-- um projeto do designer a uma área do sistema:
--
--   comunicado  -> feed dos colaboradores        (/vendedor/comunicados)
--   testemunho  -> área dos clientes             (/cliente/testemunhos)
--   promocao    -> loja                          (/promocoes)
--   formacao    -> capa de um curso              (/vendedor/formacao)
--
-- Decisões:
--   * Um único registo para os quatro tipos. As diferenças (datas, produtos,
--     autor do testemunho) são colunas opcionais, não tabelas separadas: o
--     gestor publica sempre a partir do mesmo diálogo e a listagem de gestão
--     é uma só consulta. Tabelas por tipo obrigariam a quatro cópias de tudo.
--   * `project_id` é ÚNICO. É isto que impede a duplicação de publicações
--     quando o gestor volta a publicar o mesmo projeto: o segundo publish
--     atualiza o registo existente em vez de criar outro.
--   * A escrita é toda do gestor (política RLS). Não há RPC de publicação
--     porque o registo é um documento simples — a validação vive em triggers
--     (título, datas, published_at), que se aplicam também a quem escrever
--     por outra via.
--   * A leitura de `content_items` para `anon` só devolve testemunhos e
--     promoções nacionais e publicados. Um rascunho ou um comunicado interno
--     nunca sai da base por esta porta.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. CONTEÚDOS
-- -----------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.content_items (
  id              uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  kind            text NOT NULL
                  CHECK (kind IN ('comunicado', 'testemunho', 'promocao', 'formacao')),
  title           text NOT NULL,
  subtitle        text,
  body            text,
  -- Projeto do designer que originou o conteúdo. Único: um projeto, uma
  -- publicação. Republicar atualiza esta linha.
  project_id      uuid REFERENCES public.design_projects(id) ON DELETE SET NULL,
  image_url       text,
  image_path      text,
  status          text NOT NULL DEFAULT 'rascunho'
                  CHECK (status IN ('rascunho', 'em_edicao', 'publicado', 'agendado', 'suspenso', 'arquivado')),
  provincia_id    uuid REFERENCES public.provincias(id) ON DELETE SET NULL,
  -- Comunicado importante: fica no topo do feed.
  is_pinned       boolean NOT NULL DEFAULT false,
  allow_reactions boolean NOT NULL DEFAULT true,
  allow_comments  boolean NOT NULL DEFAULT true,
  -- Identificação autorizada do cliente (testemunho).
  author_name     text,
  author_photo    text,
  starts_at       timestamptz,
  ends_at         timestamptz,
  cta_label       text,
  cta_href        text,
  metadata        jsonb NOT NULL DEFAULT '{}'::jsonb,
  sort_order      int NOT NULL DEFAULT 0,
  created_by      uuid DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE SET NULL,
  published_at    timestamptz,
  created_at      timestamptz NOT NULL DEFAULT now(),
  updated_at      timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT content_items_title_not_empty CHECK (length(btrim(title)) > 0),
  CONSTRAINT content_items_datas CHECK (
    ends_at IS NULL OR starts_at IS NULL OR ends_at >= starts_at
  ),
  CONSTRAINT content_items_metadata_obj CHECK (jsonb_typeof(metadata) = 'object')
);

-- Um projeto do designer só pode estar publicado num sítio.
CREATE UNIQUE INDEX IF NOT EXISTS idx_content_items_project
  ON public.content_items (project_id)
  WHERE project_id IS NOT NULL;

CREATE INDEX IF NOT EXISTS idx_content_items_feed
  ON public.content_items (kind, status, published_at DESC);

CREATE INDEX IF NOT EXISTS idx_content_items_provincia
  ON public.content_items (provincia_id);

CREATE INDEX IF NOT EXISTS idx_content_items_gestao
  ON public.content_items (status, updated_at DESC);

-- Produtos anunciados numa promoção (ou associados a um conteúdo).
CREATE TABLE IF NOT EXISTS public.content_products (
  item_id    uuid NOT NULL REFERENCES public.content_items(id) ON DELETE CASCADE,
  product_id uuid NOT NULL REFERENCES public.products(id) ON DELETE CASCADE,
  sort_order int NOT NULL DEFAULT 0,
  PRIMARY KEY (item_id, product_id)
);

CREATE INDEX IF NOT EXISTS idx_content_products_item
  ON public.content_products (item_id, sort_order);

-- Reações: uma por utilizador e conteúdo.
CREATE TABLE IF NOT EXISTS public.content_reactions (
  id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  item_id    uuid NOT NULL REFERENCES public.content_items(id) ON DELETE CASCADE,
  user_id    uuid NOT NULL DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE CASCADE,
  reaction   text NOT NULL DEFAULT 'gosto' CHECK (reaction IN ('gosto', 'adoro', 'util')),
  created_at timestamptz NOT NULL DEFAULT now(),
  UNIQUE (item_id, user_id)
);

CREATE INDEX IF NOT EXISTS idx_content_reactions_item
  ON public.content_reactions (item_id);

CREATE TABLE IF NOT EXISTS public.content_comments (
  id         uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  item_id    uuid NOT NULL REFERENCES public.content_items(id) ON DELETE CASCADE,
  user_id    uuid NOT NULL DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE CASCADE,
  body       text NOT NULL,
  is_hidden  boolean NOT NULL DEFAULT false,
  created_at timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT content_comments_body_not_empty CHECK (length(btrim(body)) > 0)
);

CREATE INDEX IF NOT EXISTS idx_content_comments_item
  ON public.content_comments (item_id, created_at);

-- -----------------------------------------------------------------------------
-- 2. FORMAÇÃO
-- -----------------------------------------------------------------------------

CREATE TABLE IF NOT EXISTS public.training_categories (
  id          uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  name        text NOT NULL UNIQUE,
  slug        text NOT NULL UNIQUE,
  description text,
  icon        text,
  sort_order  int NOT NULL DEFAULT 0,
  is_active   boolean NOT NULL DEFAULT true,
  created_at  timestamptz NOT NULL DEFAULT now()
);

CREATE TABLE IF NOT EXISTS public.training_courses (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  category_id  uuid REFERENCES public.training_categories(id) ON DELETE SET NULL,
  title        text NOT NULL,
  description  text,
  cover_url    text,
  level        text NOT NULL DEFAULT 'iniciacao'
               CHECK (level IN ('iniciacao', 'intermedio', 'avancado')),
  status       text NOT NULL DEFAULT 'rascunho'
               CHECK (status IN ('rascunho', 'publicado', 'suspenso', 'arquivado')),
  provincia_id uuid REFERENCES public.provincias(id) ON DELETE SET NULL,
  duration_min int NOT NULL DEFAULT 0 CHECK (duration_min >= 0),
  sort_order   int NOT NULL DEFAULT 0,
  -- Capa produzida no estúdio: permite abrir o curso de volta no editor.
  project_id   uuid REFERENCES public.design_projects(id) ON DELETE SET NULL,
  -- Registo de conteúdo correspondente. Existe para o curso poder ter
  -- reações e comentários sem uma segunda tabela de comentários.
  content_id   uuid REFERENCES public.content_items(id) ON DELETE SET NULL,
  created_by   uuid DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE SET NULL,
  published_at timestamptz,
  created_at   timestamptz NOT NULL DEFAULT now(),
  updated_at   timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT training_courses_title_not_empty CHECK (length(btrim(title)) > 0)
);

CREATE INDEX IF NOT EXISTS idx_training_courses_status
  ON public.training_courses (status, sort_order, title);

CREATE TABLE IF NOT EXISTS public.training_lessons (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  course_id    uuid NOT NULL REFERENCES public.training_courses(id) ON DELETE CASCADE,
  title        text NOT NULL,
  summary      text,
  body         text,
  kind         text NOT NULL DEFAULT 'texto'
               CHECK (kind IN ('texto', 'video', 'pdf', 'link', 'quiz')),
  video_url    text,
  file_path    text,
  file_name    text,
  duration_min int NOT NULL DEFAULT 0 CHECK (duration_min >= 0),
  sort_order   int NOT NULL DEFAULT 0,
  created_at   timestamptz NOT NULL DEFAULT now(),
  updated_at   timestamptz NOT NULL DEFAULT now(),
  CONSTRAINT training_lessons_title_not_empty CHECK (length(btrim(title)) > 0)
);

CREATE INDEX IF NOT EXISTS idx_training_lessons_course
  ON public.training_lessons (course_id, sort_order);

CREATE TABLE IF NOT EXISTS public.training_enrollments (
  course_id    uuid NOT NULL REFERENCES public.training_courses(id) ON DELETE CASCADE,
  user_id      uuid NOT NULL DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE CASCADE,
  started_at   timestamptz NOT NULL DEFAULT now(),
  last_seen_at timestamptz NOT NULL DEFAULT now(),
  completed_at timestamptz,
  PRIMARY KEY (course_id, user_id)
);

CREATE TABLE IF NOT EXISTS public.training_progress (
  user_id      uuid NOT NULL DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE CASCADE,
  course_id    uuid NOT NULL REFERENCES public.training_courses(id) ON DELETE CASCADE,
  lesson_id    uuid NOT NULL REFERENCES public.training_lessons(id) ON DELETE CASCADE,
  completed_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, lesson_id)
);

CREATE INDEX IF NOT EXISTS idx_training_progress_curso
  ON public.training_progress (course_id, user_id);

CREATE TABLE IF NOT EXISTS public.training_bookmarks (
  user_id    uuid NOT NULL DEFAULT auth.uid() REFERENCES auth.users(id) ON DELETE CASCADE,
  course_id  uuid NOT NULL REFERENCES public.training_courses(id) ON DELETE CASCADE,
  created_at timestamptz NOT NULL DEFAULT now(),
  PRIMARY KEY (user_id, course_id)
);

-- -----------------------------------------------------------------------------
-- 3. TRIGGERS
-- -----------------------------------------------------------------------------

DROP TRIGGER IF EXISTS trg_content_items_updated_at ON public.content_items;
CREATE TRIGGER trg_content_items_updated_at
  BEFORE UPDATE ON public.content_items
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

DROP TRIGGER IF EXISTS trg_training_courses_updated_at ON public.training_courses;
CREATE TRIGGER trg_training_courses_updated_at
  BEFORE UPDATE ON public.training_courses
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

DROP TRIGGER IF EXISTS trg_training_lessons_updated_at ON public.training_lessons;
CREATE TRIGGER trg_training_lessons_updated_at
  BEFORE UPDATE ON public.training_lessons
  FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

-- `published_at` é carimbado pelo servidor, não pelo cliente. Assim uma
-- alteração de estado feita por qualquer via fica com a data certa.
CREATE OR REPLACE FUNCTION public.content_items_antes()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $$
BEGIN
  -- `OLD` não existe num INSERT: separar os ramos evita o erro em vez de
  -- depender do curto-circuito do `OR`.
  IF NEW.status = 'publicado' THEN
    IF TG_OP = 'INSERT' THEN
      NEW.published_at := COALESCE(NEW.published_at, now());
    ELSIF OLD.status IS DISTINCT FROM 'publicado' THEN
      NEW.published_at := COALESCE(NEW.published_at, now());
    END IF;
  END IF;

  -- Uma promoção sem início começa agora; sem isto a loja não a mostra.
  IF NEW.kind = 'promocao' AND NEW.starts_at IS NULL THEN
    NEW.starts_at := COALESCE(NEW.published_at, now());
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_content_items_antes ON public.content_items;
CREATE TRIGGER trg_content_items_antes
  BEFORE INSERT OR UPDATE ON public.content_items
  FOR EACH ROW EXECUTE FUNCTION public.content_items_antes();

CREATE OR REPLACE FUNCTION public.training_courses_antes()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $$
DECLARE
  v_content uuid;
BEGIN
  IF NEW.status = 'publicado' THEN
    IF TG_OP = 'INSERT' THEN
      NEW.published_at := COALESCE(NEW.published_at, now());
    ELSIF OLD.status IS DISTINCT FROM 'publicado' THEN
      NEW.published_at := COALESCE(NEW.published_at, now());
    END IF;
  END IF;

  -- Cada curso ganha um registo de conteúdo, criado aqui e não na aplicação:
  -- assim os comentários funcionam mesmo para um curso criado por SQL.
  -- Sem `project_id`: esse índice é único (um projeto, uma publicação) e o
  -- cartaz do curso pode já estar publicado como conteúdo próprio.
  IF TG_OP = 'INSERT' AND NEW.content_id IS NULL THEN
    INSERT INTO public.content_items (
      kind, title, subtitle, body, image_url, status, provincia_id,
      allow_reactions, allow_comments
    )
    VALUES (
      'formacao', NEW.title, NULL, NEW.description, NEW.cover_url, NEW.status,
      NEW.provincia_id, true, true
    )
    RETURNING id INTO v_content;

    NEW.content_id := v_content;
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_training_courses_antes ON public.training_courses;
CREATE TRIGGER trg_training_courses_antes
  BEFORE INSERT OR UPDATE ON public.training_courses
  FOR EACH ROW EXECUTE FUNCTION public.training_courses_antes();

-- Manter o registo de conteúdo alinhado com o curso (título, capa, estado).
CREATE OR REPLACE FUNCTION public.training_courses_sincronizar()
RETURNS trigger
LANGUAGE plpgsql
SET search_path = public, pg_temp
AS $$
BEGIN
  IF NEW.content_id IS NOT NULL THEN
    UPDATE public.content_items
       SET title        = NEW.title,
           body         = NEW.description,
           image_url    = COALESCE(NEW.cover_url, image_url),
           status       = NEW.status,
           provincia_id = NEW.provincia_id
     WHERE id = NEW.content_id;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_training_courses_sincronizar ON public.training_courses;
CREATE TRIGGER trg_training_courses_sincronizar
  AFTER UPDATE ON public.training_courses
  FOR EACH ROW EXECUTE FUNCTION public.training_courses_sincronizar();

-- -----------------------------------------------------------------------------
-- 4. VISIBILIDADE (funções de apoio ao RLS)
-- -----------------------------------------------------------------------------

-- Posso ver este conteúdo?
--   * gestor: tudo
--   * publicado + província que me é visível
--   * anónimo: só publicados, nacionais, e apenas testemunhos/promoções
--   * promoções: só dentro das datas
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
          -- Comunicados e material de formação são internos: um cliente não
          -- os vê, mesmo que peça o id diretamente.
          AND (c.kind IN ('testemunho', 'promocao') OR public.is_seller())
          AND (
            auth.uid() IS NOT NULL
            OR (
              c.kind IN ('testemunho', 'promocao')
              -- Visitante sem sessão só vê promoções dentro das datas. Quem
              -- tem sessão vê também as terminadas, marcadas como tal.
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

-- Posso ver este curso? A formação é interna: clientes não entram.
CREATE OR REPLACE FUNCTION public.pode_ver_formacao(p_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT EXISTS (
    SELECT 1
    FROM public.training_courses c
    WHERE c.id = p_id
      AND (
        public.is_manager()
        OR (
          c.status = 'publicado'
          AND (public.is_seller() OR public.is_manager())
          AND public.can_see_province(c.provincia_id)
        )
      )
  );
$$;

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
CREATE POLICY content_items_write ON public.content_items
  FOR ALL TO authenticated
  USING (public.is_manager())
  WITH CHECK (public.is_manager());

-- 5.2 Produtos anunciados -----------------------------------------------------
DROP POLICY IF EXISTS content_products_read ON public.content_products;
CREATE POLICY content_products_read ON public.content_products
  FOR SELECT TO authenticated
  USING (public.pode_ver_conteudo(item_id));

DROP POLICY IF EXISTS content_products_read_anon ON public.content_products;
CREATE POLICY content_products_read_anon ON public.content_products
  FOR SELECT TO anon
  USING (public.pode_ver_conteudo(item_id));

DROP POLICY IF EXISTS content_products_write ON public.content_products;
CREATE POLICY content_products_write ON public.content_products
  FOR ALL TO authenticated
  USING (public.is_manager())
  WITH CHECK (public.is_manager());

-- 5.3 Reações ----------------------------------------------------------------
-- Ler as reações de um conteúdo visível é necessário para mostrar a contagem
-- e para saber se já reagi. Não se lê reações de conteúdos que não posso ver.
DROP POLICY IF EXISTS content_reactions_read ON public.content_reactions;
CREATE POLICY content_reactions_read ON public.content_reactions
  FOR SELECT TO authenticated
  USING (public.pode_ver_conteudo(item_id));

DROP POLICY IF EXISTS content_reactions_insert ON public.content_reactions;
CREATE POLICY content_reactions_insert ON public.content_reactions
  FOR INSERT TO authenticated
  WITH CHECK (user_id = auth.uid() AND public.pode_ver_conteudo(item_id));

DROP POLICY IF EXISTS content_reactions_update ON public.content_reactions;
CREATE POLICY content_reactions_update ON public.content_reactions
  FOR UPDATE TO authenticated
  USING (user_id = auth.uid())
  WITH CHECK (user_id = auth.uid());

DROP POLICY IF EXISTS content_reactions_delete ON public.content_reactions;
CREATE POLICY content_reactions_delete ON public.content_reactions
  FOR DELETE TO authenticated
  USING (user_id = auth.uid() OR public.is_manager());

-- 5.4 Comentários ------------------------------------------------------------
DROP POLICY IF EXISTS content_comments_read ON public.content_comments;
CREATE POLICY content_comments_read ON public.content_comments
  FOR SELECT TO authenticated
  USING (public.is_manager() OR (NOT is_hidden AND public.pode_ver_conteudo(item_id)));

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
CREATE POLICY content_comments_update ON public.content_comments
  FOR UPDATE TO authenticated
  USING (public.is_manager() OR user_id = auth.uid())
  WITH CHECK (public.is_manager() OR user_id = auth.uid());

DROP POLICY IF EXISTS content_comments_delete ON public.content_comments;
CREATE POLICY content_comments_delete ON public.content_comments
  FOR DELETE TO authenticated
  USING (public.is_manager() OR user_id = auth.uid());

-- 5.5 Formação ---------------------------------------------------------------
DROP POLICY IF EXISTS training_categories_read ON public.training_categories;
CREATE POLICY training_categories_read ON public.training_categories
  FOR SELECT TO authenticated
  USING (is_active OR public.is_manager());

DROP POLICY IF EXISTS training_categories_write ON public.training_categories;
CREATE POLICY training_categories_write ON public.training_categories
  FOR ALL TO authenticated
  USING (public.is_manager())
  WITH CHECK (public.is_manager());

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
CREATE POLICY training_courses_write ON public.training_courses
  FOR ALL TO authenticated
  USING (public.is_manager())
  WITH CHECK (public.is_manager());

DROP POLICY IF EXISTS training_lessons_read ON public.training_lessons;
CREATE POLICY training_lessons_read ON public.training_lessons
  FOR SELECT TO authenticated
  USING (public.pode_ver_formacao(course_id));

DROP POLICY IF EXISTS training_lessons_write ON public.training_lessons;
CREATE POLICY training_lessons_write ON public.training_lessons
  FOR ALL TO authenticated
  USING (public.is_manager())
  WITH CHECK (public.is_manager());

-- 5.6 Progresso: cada colaborador só vê e escreve o seu -----------------------
DROP POLICY IF EXISTS training_enrollments_rw ON public.training_enrollments;
CREATE POLICY training_enrollments_rw ON public.training_enrollments
  FOR ALL TO authenticated
  USING (user_id = auth.uid() OR public.is_manager())
  WITH CHECK (user_id = auth.uid());

DROP POLICY IF EXISTS training_progress_rw ON public.training_progress;
CREATE POLICY training_progress_rw ON public.training_progress
  FOR ALL TO authenticated
  USING (user_id = auth.uid() OR public.is_manager())
  WITH CHECK (user_id = auth.uid());

DROP POLICY IF EXISTS training_bookmarks_rw ON public.training_bookmarks;
CREATE POLICY training_bookmarks_rw ON public.training_bookmarks
  FOR ALL TO authenticated
  USING (user_id = auth.uid())
  WITH CHECK (user_id = auth.uid());

-- -----------------------------------------------------------------------------
-- 6. LÓGICA DE NEGÓCIO
-- -----------------------------------------------------------------------------

-- 6.1 Duplicar um conteúdo (o gestor cria variações sem perder o original).
CREATE OR REPLACE FUNCTION public.content_duplicate(p_id uuid)
RETURNS uuid
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_src public.content_items;
  v_new uuid;
BEGIN
  IF NOT COALESCE(public.is_manager(), false) THEN
    RAISE EXCEPTION 'SEM_PERMISSAO';
  END IF;

  SELECT * INTO v_src FROM public.content_items WHERE id = p_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'NAO_ENCONTRADO';
  END IF;

  INSERT INTO public.content_items (
    kind, title, subtitle, body, image_url, image_path, status, provincia_id,
    is_pinned, allow_reactions, allow_comments, author_name, author_photo,
    starts_at, ends_at, cta_label, cta_href, metadata, sort_order
  )
  VALUES (
    v_src.kind,
    left(v_src.title || ' (cópia)', 160),
    v_src.subtitle, v_src.body, v_src.image_url, v_src.image_path,
    'rascunho',                       -- a cópia nunca nasce publicada
    v_src.provincia_id, false, v_src.allow_reactions, v_src.allow_comments,
    v_src.author_name, v_src.author_photo,
    v_src.starts_at, v_src.ends_at, v_src.cta_label, v_src.cta_href,
    v_src.metadata, v_src.sort_order
  )
  RETURNING id INTO v_new;

  INSERT INTO public.content_products (item_id, product_id, sort_order)
  SELECT v_new, product_id, sort_order
  FROM public.content_products WHERE item_id = p_id;

  RETURN v_new;
END;
$$;

-- 6.2 Feed: uma chamada devolve tudo o que um cartão precisa.
--     Evita quatro consultas por cartão (reações, comentários, produtos,
--     província) que é o que aconteceria com embeds do PostgREST.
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
          -- Comunicados e material de formação são internos: um cliente não
          -- os vê, mesmo que peça o id diretamente.
          AND (c.kind IN ('testemunho', 'promocao') OR public.is_seller())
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

-- 6.3 Cursos com progresso do utilizador atual.
CREATE OR REPLACE FUNCTION public.formacao_cursos(
  p_categoria uuid DEFAULT NULL,
  p_limit     int  DEFAULT 60
)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_out jsonb;
BEGIN
  SELECT coalesce(jsonb_agg(curso ORDER BY ordem, titulo), '[]'::jsonb)
  INTO v_out
  FROM (
    SELECT
      jsonb_build_object(
        'id',           c.id,
        'title',        c.title,
        'description',  c.description,
        'cover_url',    c.cover_url,
        'level',        c.level,
        'status',       c.status,
        'duration_min', c.duration_min,
        'category_id',  c.category_id,
        'categoria',    tc.name,
        'categoria_slug', tc.slug,
        'provincia_nome', pr.nome,
        'aulas',        (SELECT count(*) FROM public.training_lessons l WHERE l.course_id = c.id),
        'concluidas',   (SELECT count(*) FROM public.training_progress p
                          WHERE p.course_id = c.id AND p.user_id = v_uid),
        'inscrito',     EXISTS (SELECT 1 FROM public.training_enrollments e
                                 WHERE e.course_id = c.id AND e.user_id = v_uid),
        'guardado',     EXISTS (SELECT 1 FROM public.training_bookmarks b
                                 WHERE b.course_id = c.id AND b.user_id = v_uid),
        'publicado',    c.published_at
      ) AS curso,
      tc.sort_order AS ordem,
      c.title       AS titulo
    FROM public.training_courses c
    LEFT JOIN public.training_categories tc ON tc.id = c.category_id
    LEFT JOIN public.provincias pr ON pr.id = c.provincia_id
    WHERE (p_categoria IS NULL OR c.category_id = p_categoria)
      AND (
        public.is_manager()
        OR (
          c.status = 'publicado'
          AND public.can_see_province(c.provincia_id)
          AND public.is_seller()
        )
      )
    ORDER BY tc.sort_order NULLS LAST, c.sort_order, c.title
    LIMIT greatest(1, least(coalesce(p_limit, 60), 200))
  ) lista;

  RETURN v_out;
END;
$$;

-- 6.4 Um curso com aulas e o progresso de quem está a ver.
CREATE OR REPLACE FUNCTION public.formacao_curso(p_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_uid  uuid := auth.uid();
  v_curso public.training_courses;
  v_total int;
  v_feitas int;
  v_out jsonb;
BEGIN
  IF NOT public.pode_ver_formacao(p_id) THEN
    RAISE EXCEPTION 'SEM_PERMISSAO';
  END IF;

  SELECT * INTO v_curso FROM public.training_courses WHERE id = p_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'NAO_ENCONTRADO';
  END IF;

  SELECT count(*) INTO v_total FROM public.training_lessons WHERE course_id = p_id;
  SELECT count(*) INTO v_feitas FROM public.training_progress
   WHERE course_id = p_id AND user_id = v_uid;

  SELECT jsonb_build_object(
    'id',           v_curso.id,
    'title',        v_curso.title,
    'description',  v_curso.description,
    'cover_url',    v_curso.cover_url,
    'level',        v_curso.level,
    'status',       v_curso.status,
    'duration_min', v_curso.duration_min,
    'project_id',   v_curso.project_id,
    'categoria',    (SELECT tc.name FROM public.training_categories tc WHERE tc.id = v_curso.category_id),
    'aulas_total',  v_total,
    'aulas_feitas', v_feitas,
    'percentagem',  CASE WHEN v_total = 0 THEN 0
                         ELSE round((v_feitas::numeric / v_total) * 100) END,
    'inscrito',     EXISTS (SELECT 1 FROM public.training_enrollments e
                             WHERE e.course_id = p_id AND e.user_id = v_uid),
    'guardado',     EXISTS (SELECT 1 FROM public.training_bookmarks b
                             WHERE b.course_id = p_id AND b.user_id = v_uid),
    'content_id',   v_curso.content_id,
    'reacoes',      (SELECT count(*) FROM public.content_reactions r
                      WHERE r.item_id = v_curso.content_id),
    'comentarios',  (SELECT count(*) FROM public.content_comments m
                      WHERE m.item_id = v_curso.content_id AND NOT m.is_hidden),
    'minha_reacao', (SELECT r.reaction FROM public.content_reactions r
                      WHERE r.item_id = v_curso.content_id AND r.user_id = v_uid),
    'aulas', (
      SELECT coalesce(jsonb_agg(aula ORDER BY ordem), '[]'::jsonb)
      FROM (
        SELECT l.sort_order AS ordem,
               jsonb_build_object(
                 'id',           l.id,
                 'title',        l.title,
                 'summary',      l.summary,
                 'body',         l.body,
                 'kind',         l.kind,
                 'video_url',    l.video_url,
                 'file_path',    l.file_path,
                 'file_name',    l.file_name,
                 'duration_min', l.duration_min,
                 'concluida',    EXISTS (
                   SELECT 1 FROM public.training_progress p
                   WHERE p.lesson_id = l.id AND p.user_id = v_uid
                 )
               ) AS aula
        FROM public.training_lessons l
        WHERE l.course_id = p_id
      ) t
    )
  ) INTO v_out;

  RETURN v_out;
END;
$$;

-- 6.5 Marcar/desmarcar uma aula como concluída.
--     Devolve o progresso do curso já recalculado, para a interface não ter de
--     voltar a perguntar. Marca a inscrição e, quando todas as aulas ficam
--     feitas, carimba a conclusão do curso.
CREATE OR REPLACE FUNCTION public.formacao_concluir_aula(
  p_lesson_id uuid,
  p_concluida boolean DEFAULT true
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_uid    uuid := auth.uid();
  v_course uuid;
  v_total  int;
  v_feitas int;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'NAO_AUTENTICADO';
  END IF;

  SELECT course_id INTO v_course FROM public.training_lessons WHERE id = p_lesson_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'AULA_NAO_ENCONTRADA';
  END IF;

  IF NOT public.pode_ver_formacao(v_course) THEN
    RAISE EXCEPTION 'SEM_PERMISSAO';
  END IF;

  IF p_concluida THEN
    INSERT INTO public.training_progress (user_id, course_id, lesson_id)
    VALUES (v_uid, v_course, p_lesson_id)
    ON CONFLICT (user_id, lesson_id) DO NOTHING;
  ELSE
    DELETE FROM public.training_progress
    WHERE user_id = v_uid AND lesson_id = p_lesson_id;
  END IF;

  INSERT INTO public.training_enrollments (course_id, user_id, last_seen_at)
  VALUES (v_course, v_uid, now())
  ON CONFLICT (course_id, user_id)
  DO UPDATE SET last_seen_at = now();

  SELECT count(*) INTO v_total FROM public.training_lessons WHERE course_id = v_course;
  SELECT count(*) INTO v_feitas FROM public.training_progress
   WHERE course_id = v_course AND user_id = v_uid;

  UPDATE public.training_enrollments
     SET completed_at = CASE WHEN v_total > 0 AND v_feitas >= v_total THEN now() ELSE NULL END
   WHERE course_id = v_course AND user_id = v_uid;

  RETURN jsonb_build_object(
    'concluidas',  v_feitas,
    'total',       v_total,
    'percentagem', CASE WHEN v_total = 0 THEN 0
                        ELSE round((v_feitas::numeric / v_total) * 100) END,
    'curso_concluido', v_total > 0 AND v_feitas >= v_total
  );
END;
$$;

-- 6.6 Estatísticas de participação, para o gestor.
CREATE OR REPLACE FUNCTION public.formacao_estatisticas(p_course_id uuid DEFAULT NULL)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_out jsonb;
BEGIN
  IF NOT COALESCE(public.is_manager(), false) THEN
    RAISE EXCEPTION 'SEM_PERMISSAO';
  END IF;

  SELECT coalesce(jsonb_agg(linha ORDER BY inscritos DESC, titulo), '[]'::jsonb)
  INTO v_out
  FROM (
    SELECT jsonb_build_object(
             'course_id', c.id,
             'titulo',    c.title,
             'status',    c.status,
             'aulas',     (SELECT count(*) FROM public.training_lessons l WHERE l.course_id = c.id),
             'inscritos', (SELECT count(*) FROM public.training_enrollments e WHERE e.course_id = c.id),
             'concluidos',(SELECT count(*) FROM public.training_enrollments e
                            WHERE e.course_id = c.id AND e.completed_at IS NOT NULL),
             'media_pct', (
               SELECT CASE WHEN count(*) = 0 THEN 0
                           ELSE round(avg(
                             CASE WHEN l.total = 0 THEN 0
                                  ELSE (SELECT count(*) FROM public.training_progress p
                                         WHERE p.course_id = c.id AND p.user_id = e.user_id)::numeric
                                       / l.total * 100
                             END))
                      END
               FROM public.training_enrollments e
               CROSS JOIN (SELECT count(*) AS total FROM public.training_lessons WHERE course_id = c.id) l
               WHERE e.course_id = c.id
             )
           ) AS linha,
           (SELECT count(*) FROM public.training_enrollments e WHERE e.course_id = c.id) AS inscritos,
           c.title AS titulo
    FROM public.training_courses c
    WHERE p_course_id IS NULL OR c.id = p_course_id
  ) t;

  RETURN v_out;
END;
$$;

-- -----------------------------------------------------------------------------
-- 7. STORAGE — bucket público para as imagens publicadas
--    Caminho: content-media/{kind}/{uuid}.{ext}
--    Público porque o site e a app mostram estas imagens a visitantes sem
--    sessão. A escrita continua restrita ao gestor.
-- -----------------------------------------------------------------------------
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM information_schema.schemata WHERE schema_name = 'storage') THEN
    RAISE NOTICE 'Schema storage inexistente — políticas de Storage dos conteúdos ignoradas.';
    RETURN;
  END IF;

  INSERT INTO storage.buckets (id, name, public)
  VALUES ('content-media', 'content-media', true)
  ON CONFLICT (id) DO NOTHING;

  BEGIN
    DROP POLICY IF EXISTS "inuka_content_media_write"  ON storage.objects;
    DROP POLICY IF EXISTS "inuka_content_media_update" ON storage.objects;
    DROP POLICY IF EXISTS "inuka_content_media_delete" ON storage.objects;
  EXCEPTION WHEN insufficient_privilege THEN
    RAISE NOTICE 'Sem permissão para gerir políticas de storage.objects.';
  END;

  CREATE POLICY "inuka_content_media_write" ON storage.objects
    FOR INSERT TO authenticated
    WITH CHECK (bucket_id = 'content-media' AND public.is_manager());

  CREATE POLICY "inuka_content_media_update" ON storage.objects
    FOR UPDATE TO authenticated
    USING (bucket_id = 'content-media' AND public.is_manager())
    WITH CHECK (bucket_id = 'content-media' AND public.is_manager());

  CREATE POLICY "inuka_content_media_delete" ON storage.objects
    FOR DELETE TO authenticated
    USING (bucket_id = 'content-media' AND public.is_manager());
END $$;

-- -----------------------------------------------------------------------------
-- 8. PERMISSÕES
-- -----------------------------------------------------------------------------
GRANT SELECT, INSERT, UPDATE, DELETE ON public.content_items     TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.content_products  TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.content_reactions TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.content_comments  TO authenticated;
GRANT SELECT ON public.content_items TO anon;
GRANT SELECT ON public.content_products TO anon;

GRANT SELECT, INSERT, UPDATE, DELETE ON public.training_categories  TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.training_courses     TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.training_lessons     TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.training_enrollments TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.training_progress    TO authenticated;
GRANT SELECT, INSERT, UPDATE, DELETE ON public.training_bookmarks   TO authenticated;

GRANT EXECUTE ON FUNCTION public.content_duplicate(uuid)                 TO authenticated;
GRANT EXECUTE ON FUNCTION public.conteudo_feed(text, int)                TO authenticated, anon;
GRANT EXECUTE ON FUNCTION public.pode_ver_conteudo(uuid)                 TO authenticated, anon;
GRANT EXECUTE ON FUNCTION public.pode_ver_formacao(uuid)                 TO authenticated;
GRANT EXECUTE ON FUNCTION public.formacao_cursos(uuid, int)              TO authenticated;
GRANT EXECUTE ON FUNCTION public.formacao_curso(uuid)                    TO authenticated;
GRANT EXECUTE ON FUNCTION public.formacao_concluir_aula(uuid, boolean)   TO authenticated;
GRANT EXECUTE ON FUNCTION public.formacao_estatisticas(uuid)             TO authenticated;

-- -----------------------------------------------------------------------------
-- 9. CATEGORIAS DE FORMAÇÃO (as nove áreas pedidas pela gestão)
-- -----------------------------------------------------------------------------
INSERT INTO public.training_categories (name, slug, description, icon, sort_order) VALUES
  ('Conhecimento da INUKA Angola', 'inuka', 'História, valores e identidade da marca.', 'sparkles', 1),
  ('Conhecimento dos Produtos', 'produtos', 'Linhas, benefícios e argumentos de venda.', 'package', 2),
  ('Técnicas de Vendas', 'vendas', 'Abordagem, demonstração e fecho.', 'trending-up', 3),
  ('Atendimento e Experiência do Cliente', 'atendimento', 'Receber bem e resolver bem.', 'heart', 4),
  ('Comunicação e Marketing', 'comunicacao', 'Como falar da marca e divulgar.', 'megaphone', 5),
  ('Fidelização de Clientes', 'fidelizacao', 'Relações que duram.', 'repeat', 6),
  ('Desenvolvimento Pessoal', 'desenvolvimento', 'Postura, disciplina e confiança.', 'user', 7),
  ('Liderança e Gestão de Equipas', 'lideranca', 'Gerir pessoas e resultados.', 'users', 8),
  ('Ética e Postura Profissional', 'etica', 'O que se espera de quem representa a INUKA.', 'shield', 9)
ON CONFLICT (slug) DO NOTHING;


-- ###########################################################################
-- ##  PARTE 8 de 41 — TAXA DE COMISSÃO, PEDIDOS E REVENDEDORES
-- ###########################################################################

-- =============================================================================
--  0008 — TAXA DE COMISSÃO, PEDIDOS, CANDIDATURAS DE REVENDEDOR
-- =============================================================================
--  Idempotente. Pode ser colado sobre uma base já existente.
--
--  O QUE RESOLVE
--   1. A taxa de comissão deixa de estar presa a cada colaborador. Passa a
--      haver UMA taxa da empresa (10% por omissão) que a gestão muda num sítio
--      só, e que todos os colaboradores herdam. Uma taxa pessoal continua a ser
--      possível, mas passa a ser a excepção e não a regra.
--   2. O cliente passa a poder confirmar que recebeu a encomenda
--      ("em entrega" -> "concluída"). Antes só podia cancelar.
--   3. Candidaturas a revendedor: o visitante deixa o contacto na loja e a
--      gestão recebe. Tabela própria, sem misturar com encomendas.
--   4. "Falar com a equipa INUKA": uma conversa de grupo com o colaborador
--      vinculado E a gestão, em vez de uma conversa directa só com o vendedor.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. TAXA DE COMISSÃO DA EMPRESA
-- -----------------------------------------------------------------------------
-- O valor vive em `platform_settings` para não haver um número mágico no
-- código. `{"value": 0.10}` = 10%.
INSERT INTO public.platform_settings (key, value)
VALUES ('commission_rate', '{"value": 0.10}'::jsonb)
ON CONFLICT (key) DO NOTHING;

-- `NULL` passa a significar "usa a taxa da empresa".
-- Antes a coluna era NOT NULL DEFAULT 0, e 0 tanto queria dizer "sem comissão"
-- como "ainda ninguém definiu isto" — duas coisas diferentes com o mesmo valor.
ALTER TABLE public.seller_profiles ALTER COLUMN commission_rate DROP NOT NULL;
ALTER TABLE public.seller_profiles ALTER COLUMN commission_rate DROP DEFAULT;

-- Normalização única dos valores antigos.
--
-- Só corre uma vez: sem o marcador, voltar a executar este ficheiro apagaria as
-- taxas pessoais que a gestão tivesse definido depois. O marcador é o que torna
-- a operação segura de repetir.
DO $$
BEGIN
  IF NOT EXISTS (SELECT 1 FROM public.platform_settings WHERE key = 'commission_rate_normalizado') THEN
    -- 0% e 5% eram os valores herdados do formulário antigo, não decisões da
    -- gestão. Passam a herdar a taxa da empresa (10%).
    UPDATE public.seller_profiles SET commission_rate = NULL;

    INSERT INTO public.platform_settings (key, value)
    VALUES ('commission_rate_normalizado', '{"value": true}'::jsonb)
    ON CONFLICT (key) DO NOTHING;
  END IF;
END $$;

COMMENT ON COLUMN public.seller_profiles.commission_rate IS
  'Taxa pessoal. NULL = herda a taxa da empresa (platform_settings.commission_rate).';

-- Taxa da empresa. Nunca devolve NULL: sem linha, vale 10%.
CREATE OR REPLACE FUNCTION public.taxa_comissao_global()
RETURNS numeric
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT COALESCE(
    (SELECT (value ->> 'value')::numeric
       FROM public.platform_settings WHERE key = 'commission_rate'),
    0.10
  );
$$;

-- Taxa que se aplica a esta pessoa: a pessoal, se existir; senão a da empresa.
CREATE OR REPLACE FUNCTION public.taxa_comissao_efetiva(p_seller uuid DEFAULT auth.uid())
RETURNS numeric
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT COALESCE(
    (SELECT sp.commission_rate FROM public.seller_profiles sp WHERE sp.id = p_seller),
    public.taxa_comissao_global()
  );
$$;

-- O que a interface precisa de saber para explicar o número ao colaborador.
-- `p_seller` permite à gestão ver a taxa de qualquer colaborador; qualquer
-- outra pessoa só vê a sua.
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
BEGIN
  IF NOT public.is_manager() AND p_seller IS DISTINCT FROM auth.uid() THEN
    RAISE EXCEPTION 'Sem permissão para ver a taxa de outra pessoa' USING ERRCODE = '42501';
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

CREATE OR REPLACE FUNCTION public.taxa_comissao()
RETURNS jsonb
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT public.taxa_comissao_de(auth.uid());
$$;

-- Mudar a taxa. Só a gestão, e fica registado na auditoria.
CREATE OR REPLACE FUNCTION public.definir_taxa_comissao(
  p_rate                  numeric,
  p_recalcular_pendentes  boolean DEFAULT false
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_antiga    numeric;
  v_pendentes integer := 0;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão pode alterar a taxa de comissão' USING ERRCODE = '42501';
  END IF;

  IF p_rate IS NULL OR p_rate < 0 OR p_rate > 1 THEN
    RAISE EXCEPTION 'Taxa inválida: tem de estar entre 0%% e 100%%';
  END IF;

  v_antiga := public.taxa_comissao_global();

  INSERT INTO public.platform_settings AS ps (key, value, updated_by, updated_at)
  VALUES ('commission_rate', jsonb_build_object('value', p_rate), auth.uid(), now())
  ON CONFLICT (key) DO UPDATE
    SET value = EXCLUDED.value,
        updated_by = EXCLUDED.updated_by,
        updated_at = now();

  -- Recalcular comissões por pagar é opcional e explícito. Feito por omissão,
  -- subir a taxa inflacionava comissões de vendas antigas sem ninguém pedir.
  -- Só toca em quem não tem taxa pessoal: essa é uma decisão da gestão e não
  -- se sobrepõe em bloco.
  IF p_recalcular_pendentes THEN
    WITH alvo AS (
      UPDATE public.sale_commissions c
      SET rate = p_rate,
          amount = round(c.base_amount * p_rate, 2),
          updated_at = now()
      FROM public.sales s
      JOIN public.seller_profiles sp ON sp.id = s.seller_id
      WHERE c.sale_id = s.id
        AND c.status = 'pending'
        AND sp.commission_rate IS NULL
      RETURNING c.id
    )
    SELECT count(*) INTO v_pendentes FROM alvo;
  END IF;

  INSERT INTO public.audit_logs (user_id, action, entity, entity_id, old_data, new_data)
  VALUES (
    auth.uid(), 'update_commission_rate', 'platform_settings', NULL,
    jsonb_build_object('rate', v_antiga),
    jsonb_build_object('rate', p_rate, 'recalculadas', v_pendentes)
  );

  RETURN jsonb_build_object(
    'rate', p_rate,
    'anterior', v_antiga,
    'recalculadas', v_pendentes
  );
END;
$$;

-- Taxa pessoal de um colaborador: define-a, ou devolve-o à taxa da empresa.
--
-- Existe à parte de `atualizar_perfil_colaborador` de propósito: aquela função
-- trata o `commission_rate` ausente como 0 (herança do formulário antigo), e
-- mudá-la obrigaria a redefinir uma função de duzentas linhas. Aqui o `NULL`
-- tem um significado explícito — "usa a da empresa".
CREATE OR REPLACE FUNCTION public.definir_taxa_colaborador(
  p_id   uuid,
  p_rate numeric
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_prov uuid;
BEGIN
  IF NOT public.is_manager() THEN
    RAISE EXCEPTION 'Apenas a gestão pode alterar a taxa de um colaborador' USING ERRCODE = '42501';
  END IF;

  SELECT p.provincia_id INTO v_prov FROM public.profiles p WHERE p.id = p_id;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Colaborador inexistente';
  END IF;

  IF NOT public.can_manage_province(v_prov) THEN
    RAISE EXCEPTION 'Sem permissão sobre colaboradores desta província' USING ERRCODE = '42501';
  END IF;

  IF p_rate IS NOT NULL AND (p_rate < 0 OR p_rate > 1) THEN
    RAISE EXCEPTION 'Taxa inválida: tem de estar entre 0%% e 100%%';
  END IF;

  UPDATE public.seller_profiles sp
  SET commission_rate = p_rate, updated_at = now()
  WHERE sp.id = p_id;

  INSERT INTO public.audit_logs (user_id, action, entity, entity_id, new_data)
  VALUES (
    auth.uid(), 'update_seller_commission_rate', 'seller_profiles', p_id,
    jsonb_build_object('rate', p_rate)
  );

  RETURN public.taxa_comissao_de(p_id);
END;
$$;

-- -----------------------------------------------------------------------------
-- 2. A COMISSÃO PASSA A USAR A TAXA EFETIVA
-- -----------------------------------------------------------------------------
-- Substitui a versão da migração 0006, que lia `COALESCE(sp.commission_rate, 0)`
-- e portanto punha 0% em quem herdava.
CREATE OR REPLACE FUNCTION public.fill_commission()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_rate numeric(5,4);
BEGIN
  -- Só reage ao que muda o valor: evita recalcular em cada UPDATE da venda.
  IF TG_OP = 'UPDATE'
     AND NEW.status       IS NOT DISTINCT FROM OLD.status
     AND NEW.total_amount IS NOT DISTINCT FROM OLD.total_amount
     AND NEW.seller_id    IS NOT DISTINCT FROM OLD.seller_id THEN
    RETURN NEW;
  END IF;

  v_rate := public.taxa_comissao_efetiva(NEW.seller_id);

  IF NEW.status = 'cancelled' THEN
    INSERT INTO public.sale_commissions AS c
      (sale_id, seller_id, provincia_id, base_amount, rate, amount, status)
    VALUES
      (NEW.id, NEW.seller_id, NEW.provincia_id, NEW.total_amount, v_rate, 0, 'cancelled')
    ON CONFLICT (sale_id) DO UPDATE
      SET status = 'cancelled', amount = 0, base_amount = EXCLUDED.base_amount,
          updated_at = now()
      WHERE c.status <> 'paid';   -- uma comissão já paga não se anula sozinha
  ELSE
    INSERT INTO public.sale_commissions AS c
      (sale_id, seller_id, provincia_id, base_amount, rate, amount, status)
    VALUES
      (NEW.id, NEW.seller_id, NEW.provincia_id, NEW.total_amount, v_rate,
       round(NEW.total_amount * v_rate, 2), 'pending')
    ON CONFLICT (sale_id) DO UPDATE
      SET seller_id = EXCLUDED.seller_id,
          provincia_id = EXCLUDED.provincia_id,
          base_amount = EXCLUDED.base_amount,
          rate = EXCLUDED.rate,
          amount = EXCLUDED.amount,
          updated_at = now()
      WHERE c.status = 'pending';  -- paga ou anulada fica como está
  END IF;

  RETURN NEW;
END;
$$;

-- -----------------------------------------------------------------------------
-- 3. PEDIDOS: O CLIENTE CONFIRMA A ENTREGA
-- -----------------------------------------------------------------------------
-- Antes o cliente só podia cancelar. Agora, quando a encomenda já saiu para
-- entrega (ou está pronta para levantamento), pode confirmar que a recebeu.
-- Quem muda para "concluída" continua a ser a gestão — e também o cliente, mas
-- só nesse passo final. É a diferença entre "a loja diz que entregou" e
-- "o comprador confirma que recebeu".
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
BEGIN
  SELECT * INTO v_order FROM public.orders o WHERE o.id = p_order_id FOR UPDATE;

  IF NOT FOUND THEN
    RAISE EXCEPTION 'Encomenda inexistente';
  END IF;

  -- Atenção: `seller_id` é opcional. `NULL = auth.uid()` devolve NULL, e
  -- `NOT (false OR NULL OR false)` é NULL — o IF não disparava e qualquer
  -- utilizador autenticado conseguia alterar a encomenda. Daí o COALESCE.
  IF NOT (
    public.is_manager()
    OR v_order.customer_id = auth.uid()
    OR COALESCE(v_order.seller_id = auth.uid(), false)
  ) THEN
    RAISE EXCEPTION 'Sem permissão para alterar esta encomenda' USING ERRCODE = '42501';
  END IF;

  -- O comprador: pode cancelar ou confirmar a recepção. Não é um "gestor da
  -- encomenda" — não lhe compete escolher "em preparação" ou "em entrega".
  v_sou_cliente := COALESCE(v_order.customer_id = auth.uid(), false)
                   AND NOT public.is_manager()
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

  -- Concluir: converter reserva em saída efetiva de stock
  IF p_status = 'completed' THEN
    FOR v_item IN
      SELECT oi.product_id, oi.quantity FROM public.order_items oi WHERE oi.order_id = v_order.id
    LOOP
      UPDATE public.inventory i
      SET quantity = i.quantity - v_item.quantity,
          reserved_quantity = GREATEST(i.reserved_quantity - v_item.quantity, 0),
          updated_at = now()
      WHERE i.product_id = v_item.product_id;

      IF FOUND THEN
        INSERT INTO public.inventory_movements (
          product_id, type, quantity, previous_quantity, new_quantity, reference, notes, created_by
        )
        SELECT
          v_item.product_id,
          'out',
          v_item.quantity,
          i.quantity + v_item.quantity,
          i.quantity,
          v_order.reference,
          CASE WHEN v_sou_cliente THEN 'Entrega confirmada pelo cliente'
               ELSE 'Encomenda concluída' END,
          auth.uid()
        FROM public.inventory i WHERE i.product_id = v_item.product_id;
      END IF;
    END LOOP;
  END IF;

  -- Cancelar: libertar reserva
  IF p_status = 'cancelled' THEN
    FOR v_item IN
      SELECT oi.product_id, oi.quantity FROM public.order_items oi WHERE oi.order_id = v_order.id
    LOOP
      UPDATE public.inventory i
      SET reserved_quantity = GREATEST(i.reserved_quantity - v_item.quantity, 0),
          updated_at = now()
      WHERE i.product_id = v_item.product_id;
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

-- O colaborador também tem de saber que entrou uma encomenda na sua carteira.
CREATE OR REPLACE FUNCTION public.on_new_order()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
BEGIN
  -- Gestão: vê todas.
  INSERT INTO public.notifications (user_id, type, title, body, data)
  SELECT
    p.id,
    'new_order',
    'Nova encomenda',
    'Encomenda ' || NEW.reference || ' criada.',
    jsonb_build_object('order_id', NEW.id)
  FROM public.profiles p
  WHERE p.role = 'manager' AND p.is_active = true;

  -- Colaborador: só a dele. Sem este bloco a encomenda existia na base e
  -- ninguém na equipa de vendas era avisado.
  IF NEW.seller_id IS NOT NULL THEN
    INSERT INTO public.notifications (user_id, type, title, body, data)
    VALUES (
      NEW.seller_id,
      'new_order',
      'Nova encomenda na sua carteira',
      'Encomenda ' || NEW.reference || ' criada.',
      jsonb_build_object('order_id', NEW.id)
    );
  END IF;

  RETURN NEW;
END;
$$;

-- -----------------------------------------------------------------------------
-- 4. CANDIDATURAS A REVENDEDOR
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.reseller_applications (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  full_name    text NOT NULL CHECK (char_length(btrim(full_name)) BETWEEN 2 AND 120),
  phone        text NOT NULL CHECK (char_length(btrim(phone)) BETWEEN 9 AND 24),
  provincia_id uuid REFERENCES public.provincias(id) ON DELETE SET NULL,
  message      text CHECK (message IS NULL OR char_length(message) <= 800),
  -- Onde é que a pessoa já conhece a INUKA? Ajuda a triagem.
  source       text,
  status       text NOT NULL DEFAULT 'novo'
                 CHECK (status IN ('novo', 'em_contacto', 'aprovado', 'recusado')),
  handled_by   uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  handled_at   timestamptz,
  created_at   timestamptz NOT NULL DEFAULT now(),
  updated_at   timestamptz NOT NULL DEFAULT now()
);

CREATE INDEX IF NOT EXISTS idx_reseller_applications_estado
  ON public.reseller_applications (status, created_at DESC);

ALTER TABLE public.reseller_applications ENABLE ROW LEVEL SECURITY;

-- Sem este GRANT a política de INSERT não serve de nada a quem não tem sessão:
-- o formulário é público e o papel `anon` não recebe INSERT por omissão.
GRANT INSERT ON public.reseller_applications TO anon, authenticated;

-- Qualquer pessoa pode candidatar-se — é um formulário público da loja.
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
CREATE POLICY reseller_applications_manager_read ON public.reseller_applications
  FOR SELECT TO authenticated
  USING (public.is_manager());

DROP POLICY IF EXISTS reseller_applications_manager_update ON public.reseller_applications;
CREATE POLICY reseller_applications_manager_update ON public.reseller_applications
  FOR UPDATE TO authenticated
  USING (public.is_manager())
  WITH CHECK (public.is_manager());

DROP POLICY IF EXISTS reseller_applications_manager_delete ON public.reseller_applications;
CREATE POLICY reseller_applications_manager_delete ON public.reseller_applications
  FOR DELETE TO authenticated
  USING (public.is_manager());

DROP TRIGGER IF EXISTS trg_reseller_applications_updated ON public.reseller_applications;
CREATE TRIGGER trg_reseller_applications_updated
BEFORE UPDATE ON public.reseller_applications
FOR EACH ROW EXECUTE FUNCTION public.set_updated_at();

-- -----------------------------------------------------------------------------
-- 5. "FALAR COM A EQUIPA INUKA"
-- -----------------------------------------------------------------------------
-- O cliente falava só com o colaborador. Uma conversa de grupo junta o
-- colaborador vinculado e a gestão, para não haver mensagens que morrem num
-- telefone que ninguém leu.
--
-- Porque é que isto é uma função e não um INSERT do cliente?
-- `conversations` e `conversation_members` não têm política de INSERT para
-- clientes — de propósito. Sem SECURITY DEFINER, o cliente não consegue criar
-- a conversa; e dar-lhe INSERT directo deixá-lo-ia acrescentar qualquer pessoa.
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
  v_seller    uuid;
  v_manager   uuid;
  v_conv      uuid;
BEGIN
  IF v_me IS NULL THEN
    RAISE EXCEPTION 'Sessão necessária' USING ERRCODE = '42501';
  END IF;

  SELECT p.role, p.provincia_id INTO v_role, v_provincia
  FROM public.profiles p WHERE p.id = v_me;

  -- Colaborador vinculado (o mais recente, se por alguma razão houver mais do
  -- que um activo).
  SELECT sc.seller_id INTO v_seller
  FROM public.seller_customers sc
  WHERE sc.customer_id = v_me AND sc.is_active = true
  ORDER BY sc.assigned_at DESC
  LIMIT 1;

  -- Gestor: de preferência o da mesma província; senão o mais antigo activo.
  SELECT p.id INTO v_manager
  FROM public.profiles p
  WHERE p.role = 'manager' AND p.is_active = true
  ORDER BY (p.provincia_id IS NOT DISTINCT FROM v_provincia) DESC, p.created_at
  LIMIT 1;

  -- Uma conversa por cliente: reutiliza-se em vez de criar uma nova em cada
  -- clique. `created_by` é o cliente, por isso não se misturam equipas.
  SELECT c.id INTO v_conv
  FROM public.conversations c
  WHERE c.type = 'group'
    AND c.created_by = v_me
    AND c.title = 'Equipa INUKA'
  LIMIT 1;

  IF v_conv IS NULL THEN
    INSERT INTO public.conversations (type, title, created_by)
    VALUES ('group', 'Equipa INUKA', v_me)
    RETURNING id INTO v_conv;
  END IF;

  INSERT INTO public.conversation_members (conversation_id, user_id, role)
  VALUES (v_conv, v_me, 'admin')
  ON CONFLICT (conversation_id, user_id) DO NOTHING;

  IF v_seller IS NOT NULL AND v_seller <> v_me THEN
    INSERT INTO public.conversation_members (conversation_id, user_id, role)
    VALUES (v_conv, v_seller, 'member')
    ON CONFLICT (conversation_id, user_id) DO NOTHING;
  END IF;

  IF v_manager IS NOT NULL AND v_manager <> v_me THEN
    INSERT INTO public.conversation_members (conversation_id, user_id, role)
    VALUES (v_conv, v_manager, 'member')
    ON CONFLICT (conversation_id, user_id) DO NOTHING;
  END IF;

  RETURN v_conv;
END;
$$;

-- -----------------------------------------------------------------------------
-- 6. PERMISSÕES E REALTIME
-- -----------------------------------------------------------------------------
GRANT EXECUTE ON FUNCTION public.taxa_comissao_global()               TO authenticated, anon;
GRANT EXECUTE ON FUNCTION public.taxa_comissao_efetiva(uuid)          TO authenticated;
GRANT EXECUTE ON FUNCTION public.taxa_comissao_de(uuid)               TO authenticated;
GRANT EXECUTE ON FUNCTION public.taxa_comissao()                      TO authenticated;
GRANT EXECUTE ON FUNCTION public.definir_taxa_comissao(numeric, boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.definir_taxa_colaborador(uuid, numeric) TO authenticated;
GRANT EXECUTE ON FUNCTION public.abrir_conversa_equipa()              TO authenticated;

-- A taxa muda no painel da gestão e tem de chegar ao colaborador que está com
-- a página aberta, sem ele recarregar.
DO $$
BEGIN
  BEGIN
    EXECUTE 'ALTER PUBLICATION supabase_realtime ADD TABLE public.platform_settings';
  EXCEPTION WHEN duplicate_object THEN NULL;
  END;
  BEGIN
    EXECUTE 'ALTER PUBLICATION supabase_realtime ADD TABLE public.seller_profiles';
  EXCEPTION WHEN duplicate_object THEN NULL;
  END;
  BEGIN
    EXECUTE 'ALTER PUBLICATION supabase_realtime ADD TABLE public.reseller_applications';
  EXCEPTION WHEN duplicate_object THEN NULL;
  END;
END $$;


-- ###########################################################################
-- ##  PARTE 9 de 41 — RESERVA DE CLIENTES E COMPRAS DO CLIENTE
-- ###########################################################################

-- =============================================================================
--  INUKA ANGOLA — PARTE 9
--  RESERVA DE CLIENTES
-- =============================================================================
--  O QUE MUDA E PORQUÊ
--
--  Até aqui, o colaborador que acrescentava alguém à carteira criava uma conta
--  de utilizador com uma palavra-passe provisória (`INUKA######`). Isso tem
--  três problemas:
--
--   1. A pessoa nunca pediu conta nenhuma. Ficava com um acesso que não
--      controla e com uma palavra-passe que circula por telefone.
--   2. Quem cria a conta é o colaborador, mas quem a usa é o cliente — e o
--      cliente não escolhe a palavra-passe, não confirma o número e não sabe
--      que a conta existe até alguém lhe dizer.
--   3. As compras feitas antes do registo ficavam sem dono: `sales.customer_id`
--      só aceita contas existentes.
--
--  A partir daqui, o colaborador **reserva** o cliente: guarda nome, telefone,
--  bairro e província, sem tocar em `auth.users`. Quando a pessoa se regista
--  com esse número, `ligar_reserva_ao_cliente` faz o resto — vincula a carteira
--  e entrega-lhe as vendas que já tinham sido registadas com o seu telefone.
--
--  Nenhuma conta é criada por quem não é o próprio.
-- =============================================================================


-- -----------------------------------------------------------------------------
-- 1. CLIENTES RESERVADOS (por activar)
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.reserved_customers (
  id           uuid PRIMARY KEY DEFAULT gen_random_uuid(),
  seller_id    uuid NOT NULL REFERENCES public.profiles(id) ON DELETE CASCADE,
  created_by   uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  -- Fica nulo quando a reserva nasce de uma venda a um telefone desconhecido:
  -- o nome verdadeiro só aparece quando o cliente se registar.
  full_name    text,
  phone        text NOT NULL UNIQUE,
  neighborhood text,
  provincia_id uuid REFERENCES public.provincias(id) ON DELETE SET NULL,
  notes        text,
  status       text NOT NULL DEFAULT 'reservado',
  customer_id  uuid REFERENCES auth.users(id) ON DELETE SET NULL,
  created_at   timestamptz NOT NULL DEFAULT now(),
  linked_at    timestamptz,
  CONSTRAINT reserved_customers_status_check
    CHECK (status IN ('reservado', 'ligado', 'cancelado', 'conflito')),
  CONSTRAINT reserved_customers_phone_format
    CHECK (phone ~ '^\+244[0-9]{9}$')
);

CREATE INDEX IF NOT EXISTS reserved_customers_seller_idx
  ON public.reserved_customers (seller_id, status);

CREATE INDEX IF NOT EXISTS reserved_customers_phone_idx
  ON public.reserved_customers (phone);


-- -----------------------------------------------------------------------------
-- 2. VENDA COM TELEFONE MAS SEM CONTA
-- -----------------------------------------------------------------------------
--  `sales.customer_id` referencia `auth.users`: não aceita um telefone. Esta
--  coluna guarda o número de quem comprou antes de ter conta, para que a venda
--  possa ser entregue mais tarde, no registo.
ALTER TABLE public.sales ADD COLUMN IF NOT EXISTS customer_phone text;

CREATE INDEX IF NOT EXISTS sales_customer_phone_idx
  ON public.sales (customer_phone)
  WHERE customer_phone IS NOT NULL;


-- -----------------------------------------------------------------------------
-- 3. RLS — reservas
-- -----------------------------------------------------------------------------
ALTER TABLE public.reserved_customers ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS reserved_customers_select ON public.reserved_customers;
CREATE POLICY reserved_customers_select ON public.reserved_customers
  FOR SELECT TO authenticated
  USING (reserved_customers.seller_id = auth.uid() OR public.is_manager());

DROP POLICY IF EXISTS reserved_customers_insert ON public.reserved_customers;
CREATE POLICY reserved_customers_insert ON public.reserved_customers
  FOR INSERT TO authenticated
  WITH CHECK (
    public.is_manager()
    OR (reserved_customers.seller_id = auth.uid() AND public.is_seller())
  );

DROP POLICY IF EXISTS reserved_customers_update ON public.reserved_customers;
CREATE POLICY reserved_customers_update ON public.reserved_customers
  FOR UPDATE TO authenticated
  USING (reserved_customers.seller_id = auth.uid() OR public.is_manager())
  WITH CHECK (reserved_customers.seller_id = auth.uid() OR public.is_manager());

DROP POLICY IF EXISTS reserved_customers_delete ON public.reserved_customers;
CREATE POLICY reserved_customers_delete ON public.reserved_customers
  FOR DELETE TO authenticated
  USING (reserved_customers.seller_id = auth.uid() OR public.is_manager());


-- -----------------------------------------------------------------------------
-- 4. REGISTAR VENDA COM TELEFONE
-- -----------------------------------------------------------------------------
--  Não repete a lógica de stock, preço e comissão: chama `register_sale` e
--  limita-se a gravar o telefone na venda que ela acabou de criar. Assim há um
--  único sítio onde o stock é validado e descontado.
CREATE OR REPLACE FUNCTION public.register_sale_by_phone(
  p_items          jsonb,
  p_customer_phone text,
  p_payment_method text DEFAULT NULL,
  p_payment_status public.payment_status DEFAULT 'pending',
  p_notes          text DEFAULT NULL,
  p_client_ref     text DEFAULT NULL
)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_uid       uuid := auth.uid();
  v_phone     text;
  v_sale      jsonb;
  v_sale_id   uuid;
  v_reservado boolean := false;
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

  -- Uma conta que já exista não passa por aqui: o chamador usa
  -- `link_customer_by_phone` e `register_sale` com o `customer_id`.
  IF EXISTS (SELECT 1 FROM public.profiles p WHERE p.phone = v_phone) THEN
    RAISE EXCEPTION 'Este telefone já tem conta. Associe o cliente antes de registar a venda.'
      USING ERRCODE = '23505';
  END IF;

  v_sale := public.register_sale(
    p_items, NULL, p_payment_method, p_payment_status, p_notes, p_client_ref
  );

  v_sale_id := (v_sale->>'sale_id')::uuid;

  -- Numa venda duplicada a linha já tem telefone; reescrever é inofensivo.
  UPDATE public.sales s
  SET customer_phone = v_phone, updated_at = now()
  WHERE s.id = v_sale_id;

  -- Reserva automática: quem vende a um telefone desconhecido fica com o
  -- cliente na carteira, à espera do registo. `DO NOTHING` respeita uma reserva
  -- que já exista (de outro colaborador, por exemplo).
  IF NOT EXISTS (
    SELECT 1 FROM public.reserved_customers r WHERE r.phone = v_phone
  ) THEN
    INSERT INTO public.reserved_customers (
      seller_id, created_by, full_name, phone, provincia_id, status
    )
    VALUES (v_uid, v_uid, NULL, v_phone, public.my_province(), 'reservado')
    ON CONFLICT (phone) DO NOTHING;
    v_reservado := true;
  END IF;

  RETURN v_sale || jsonb_build_object(
    'customer_phone', v_phone,
    'reservado', v_reservado
  );
END;
$$;


-- -----------------------------------------------------------------------------
-- 5. LIGAR A RESERVA QUANDO O CLIENTE SE REGISTA
-- -----------------------------------------------------------------------------
--  Idempotente: pode correr duas vezes sem duplicar vínculos nem vendas.
--  Chamada no fim de `/api/auth/registo` e sempre que um colaborador associa
--  uma conta que já existe.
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

  -- Só o próprio, a gestão, ou o servidor (auth.uid() nulo) podem pedir a
  -- ligação. Sem isto, qualquer sessão autenticada podia passar o uuid de
  -- outra pessoa e fechar-lhe a reserva.
  IF v_uid IS NOT NULL AND v_uid <> p_customer_id AND NOT public.is_manager() THEN
    RAISE EXCEPTION 'Sem permissão para ligar reservas deste cliente' USING ERRCODE = '42501';
  END IF;

  SELECT public.normalize_phone(p.phone) INTO v_phone
  FROM public.profiles p WHERE p.id = p_customer_id;

  IF v_phone IS NULL THEN
    RETURN jsonb_build_object('ok', true, 'reason', 'sem_telefone');
  END IF;

  -- 5.1 Vendas registadas com este telefone passam a ter dono.
  WITH actualizadas AS (
    UPDATE public.sales s
    SET customer_id = p_customer_id, updated_at = now()
    WHERE s.customer_id IS NULL
      AND public.normalize_phone(s.customer_phone) = v_phone
    RETURNING 1
  )
  SELECT count(*) INTO v_vendas FROM actualizadas;

  -- 5.2 Reservas: vínculo com a carteira e fecho da reserva.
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
-- 6. AS COMPRAS DO CLIENTE
-- -----------------------------------------------------------------------------
--  `sales_select` só deixa ver ao vendedor e à gestão, e o cliente não pode
--  ler o perfil do colaborador (é o RLS de `profiles`). Em vez de abrir as
--  tabelas, devolve-se exactamente o que é do próprio — nada mais.
CREATE OR REPLACE FUNCTION public.minhas_compras(p_limit int DEFAULT 50)
RETURNS jsonb
LANGUAGE plpgsql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_uid uuid := auth.uid();
  v_out jsonb;
BEGIN
  IF v_uid IS NULL THEN
    RAISE EXCEPTION 'É necessário iniciar sessão' USING ERRCODE = '28000';
  END IF;

  SELECT COALESCE(jsonb_agg(x ORDER BY x->>'created_at' DESC), '[]'::jsonb)
  INTO v_out
  FROM (
    SELECT jsonb_build_object(
      'id',             s.id,
      'reference',      s.reference,
      'created_at',     s.created_at,
      'total',          s.total_amount,
      'payment_status', s.payment_status,
      'payment_method', s.payment_method,
      'seller_name',    p.full_name,
      'seller_phone',   p.phone,
      'provincia',      pr.nome,
      'items', COALESCE((
        SELECT jsonb_agg(jsonb_build_object(
          'name',        COALESCE(si.product_snapshot->>'name', prd.name),
          'sku',         COALESCE(si.product_snapshot->>'sku', prd.sku),
          'quantity',    si.quantity,
          'unit_price',  si.unit_price,
          'total_price', si.total_price
        ) ORDER BY si.created_at)
        FROM public.sale_items si
        LEFT JOIN public.products prd ON prd.id = si.product_id
        WHERE si.sale_id = s.id
      ), '[]'::jsonb)
    ) AS x
    FROM public.sales s
    LEFT JOIN public.profiles p   ON p.id = s.seller_id
    LEFT JOIN public.provincias pr ON pr.id = s.provincia_id
    WHERE s.customer_id = v_uid
    ORDER BY s.created_at DESC
    LIMIT GREATEST(1, LEAST(COALESCE(p_limit, 50), 200))
  ) t;

  RETURN v_out;
END;
$$;


-- -----------------------------------------------------------------------------
-- 7. PERMISSÕES
-- -----------------------------------------------------------------------------
--  `REVOKE ... FROM PUBLIC` não é decoração: no Supabase as funções nascem
--  executáveis por PUBLIC, e `ligar_reserva_ao_cliente` recebe um uuid de
--  cliente. Sem isto, um pedido anónimo podia tentar ligar reservas alheias.
REVOKE ALL ON FUNCTION public.register_sale_by_phone(jsonb, text, text, public.payment_status, text, text) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.ligar_reserva_ao_cliente(uuid) FROM PUBLIC;
REVOKE ALL ON FUNCTION public.minhas_compras(int) FROM PUBLIC;

GRANT EXECUTE ON FUNCTION public.register_sale_by_phone(jsonb, text, text, public.payment_status, text, text) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.ligar_reserva_ao_cliente(uuid) TO authenticated, service_role;
GRANT EXECUTE ON FUNCTION public.minhas_compras(int) TO authenticated;


-- ###########################################################################
-- ##  PARTE 10 de 41 — TAXA DE ENTREGA
-- ###########################################################################

-- =============================================================================
--  0010 — TAXA DE ENTREGA
-- =============================================================================
--  A entrega passa a ter preço: gratuita no Uíge, paga nas outras províncias.
--
--  O QUE MUDA
--    1. `orders.delivery_fee` — quanto custou a entrega desta encomenda.
--       `orders.total_amount` passa a ser produtos + entrega.
--    2. `taxa_entrega(provincia)` — a regra, num sítio só. Lê a configuração
--       que a gerência grava em `platform_settings` (chave `entrega`).
--    3. `place_order` grava a taxa. O cliente não a envia: se viesse do
--       browser, bastava editá-la para viajar de graça.
--    4. `recalc_order_total` soma a taxa. Sem isto o gatilho que recalcula o
--       total a partir das linhas voltava a apagá-la a cada item inserido.
--
--  CONFIGURAÇÃO (opcional — o padrão já é «grátis no Uíge, 2 000 Kz fora»)
--
--    INSERT INTO public.platform_settings (key, value) VALUES ('entrega',
--      '{"taxaPadrao": 2000, "gratis": ["uige"], "nota": null}'::jsonb)
--    ON CONFLICT (key) DO UPDATE SET value = EXCLUDED.value;
--
--  Idempotente. Pode correr mais do que uma vez.
-- =============================================================================

-- ----------------------------------------------------------------- 1. COLUNA
ALTER TABLE public.orders
  ADD COLUMN IF NOT EXISTS delivery_fee numeric(12,2) NOT NULL DEFAULT 0;

DO $$
BEGIN
  IF NOT EXISTS (
    SELECT 1 FROM pg_constraint
    WHERE conname = 'orders_delivery_fee_positive'
      AND conrelid = 'public.orders'::regclass
  ) THEN
    ALTER TABLE public.orders
      ADD CONSTRAINT orders_delivery_fee_positive CHECK (delivery_fee >= 0);
  END IF;
END $$;

COMMENT ON COLUMN public.orders.delivery_fee IS
  'Taxa de entrega cobrada nesta encomenda. 0 = entrega gratuita. Já incluída em total_amount.';

-- ------------------------------------------------------- 2. TOTAL COM TAXA
-- O gatilho das linhas mandava no total: recalculava-o só a partir de
-- `order_items` e, a cada item inserido, apagava a taxa. Passa a somá-la.
CREATE OR REPLACE FUNCTION public.recalc_order_total()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, pg_temp
AS $$
DECLARE
  v_order_id uuid := COALESCE(NEW.order_id, OLD.order_id);
BEGIN
  UPDATE public.orders o
  SET total_amount = (
        SELECT COALESCE(SUM(oi.total_price), 0)
        FROM public.order_items oi
        WHERE oi.order_id = v_order_id
      ) + COALESCE(o.delivery_fee, 0),
      updated_at = now()
  WHERE o.id = v_order_id;
  RETURN NULL;
END;
$$;

-- ---------------------------------------------------------- 3. A REGRA
-- Espelho exacto de `apps/web/src/lib/entrega.ts`. Se uma mudar, a outra
-- muda com ela — esta é a que manda, porque é a que grava.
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
  v_taxa numeric := 2000;   -- mesmo valor de ENTREGA_PADRAO no TypeScript
BEGIN
  SELECT value INTO v_def FROM public.platform_settings WHERE key = 'entrega';

  -- Sem configuração gravada: aplica-se o padrão (Uíge grátis, resto paga).
  IF v_def IS NULL OR jsonb_typeof(v_def) <> 'object' THEN
    v_def := '{"taxaPadrao": 2000, "gratis": ["uige"]}'::jsonb;
  END IF;

  IF p_provincia IS NOT NULL THEN
    SELECT pr.slug INTO v_slug FROM public.provincias pr WHERE pr.id = p_provincia;
  END IF;

  -- Província isenta (por omissão, o Uíge).
  IF v_slug IS NOT NULL
     AND jsonb_typeof(COALESCE(v_def->'gratis', '[]'::jsonb)) = 'array'
     AND (COALESCE(v_def->'gratis', '[]'::jsonb) @> to_jsonb(v_slug)) THEN
    RETURN 0;
  END IF;

  IF jsonb_typeof(v_def->'taxaPadrao') = 'number' THEN
    v_taxa := (v_def->>'taxaPadrao')::numeric;
  END IF;

  RETURN GREATEST(COALESCE(v_taxa, 0), 0);
END;
$$;

-- ------------------------------------------------ 4. ENCOMENDA COM TAXA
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
  v_taxa     numeric(12,2) := 0;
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
        'duplicated', true
      );
    END IF;
  END IF;

  v_ref := public.generate_order_reference();
  -- A província da encomenda vem do perfil do cliente (nunca do cliente HTTP).
  v_prov := public.my_province();

  -- Levantamento na delegação não paga entrega. Só a entrega ao domicílio
  -- paga — e só fora das províncias isentas.
  IF p_delivery_method = 'delivery' THEN
    v_taxa := public.taxa_entrega(v_prov);
  END IF;

  INSERT INTO public.orders (
    reference, client_ref, customer_id, status, delivery_method,
    delivery_address, contact_phone, notes, payment_status, provincia_id,
    delivery_fee
  )
  VALUES (
    v_ref, p_client_ref, v_uid, 'pending', p_delivery_method,
    NULLIF(btrim(p_delivery_address), ''), NULLIF(btrim(p_contact_phone), ''),
    NULLIF(btrim(p_notes), ''), 'pending', v_prov,
    v_taxa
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

    -- Produto provincial só se vende na sua província
    IF v_prod.provincia_id IS NOT NULL AND v_prod.provincia_id IS DISTINCT FROM v_prov THEN
      RAISE EXCEPTION 'O produto % não está disponível na sua província', v_prod.name
        USING ERRCODE = '42501';
    END IF;

    v_price := COALESCE(v_prod.promotional_price, v_prod.official_price);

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

    INSERT INTO public.order_items (order_id, product_id, quantity, unit_price, total_price)
    VALUES (v_order_id, v_prod.id, v_qty, v_price, v_price * v_qty);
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
    'duplicated', false
  );
END;
$$;

-- ------------------------------------------- 5. A TAXA DE QUEM ESTÁ A VER
-- A app do telemóvel não sabe qual é a província do cliente (vem do perfil,
-- no servidor). Esta função devolve a taxa que lhe toca — 0 no Uíge — para o
-- carrinho poder mostrar o total certo antes de encomendar. É a mesma regra
-- de `taxa_entrega`, não uma segunda cópia.
CREATE OR REPLACE FUNCTION public.minha_taxa_entrega()
RETURNS numeric
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT public.taxa_entrega(public.my_province());
$$;

-- --------------------------------------------------------------- 6. ACESSOS
GRANT EXECUTE ON FUNCTION public.taxa_entrega(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.minha_taxa_entrega() TO authenticated;
GRANT EXECUTE ON FUNCTION public.place_order(jsonb, text, text, text, text, text) TO authenticated;


-- ###########################################################################
-- ##  PARTE 11 de 41 — CHAT: CLIENTE FALA COM A GESTÃO, GRUPOS SÓ DA EQUIPA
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
-- ##  PARTE 12 de 41 — DISPONIBILIDADE VISÍVEL A QUEM NÃO TEM CONTA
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
-- ##  PARTE 13 de 41 — PERFIS: VENDEDOR DE LOJA, ELIMINAÇÃO DE PRODUTOS E FEED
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
-- ##  PARTE 14 de 41 — ELIMINAR PRODUTO COM O HISTÓRICO (MODO FORÇADO)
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
-- ##  PARTE 15 de 41 — PROMOÇÕES POR PROVÍNCIA, COMISSÕES E LEVANTAMENTOS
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
-- ##  PARTE 16 de 41 — ELIMINAR COLABORADOR E AS SUAS VENDAS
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
-- ##  PARTE 17 de 41 — O CLIENTE DA VENDA ENTRA SOZINHO NA CARTEIRA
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
-- ##  PARTE 18 de 41 — TAREFAS, GESTOR RESPONSÁVEL E CORRECÇÃO DE VENDAS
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
-- ##  PARTE 19 de 41 — FEED CLIENTES: COMUNICADOS SÓ PARA A EQUIPA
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
-- ##  PARTE 20 de 41 — A GESTÃO REGISTA VENDAS, COM OU SEM COLABORADOR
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
-- ##  PARTE 21 de 41 — DESPESAS E INVESTIMENTO: A COMISSÃO PAGA A EMPRESA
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
-- ##  PARTE 22 de 41 — ACTIVO DA PROVÍNCIA: O QUE SOBRA DEPOIS DAS DESPESAS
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
-- ##  PARTE 23 de 41 — SALDO CONTABILÍSTICO (META DO GESTOR) E VISÃO DA EMPRESA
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
-- ##  PARTE 24 de 41 — PAINEL FINANCEIRO: OS OITO INDICADORES NAS MÃOS DO GESTOR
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
-- ##  PARTE 25 de 41 — LOJAS: CÓDIGO, NOME, PROVÍNCIA E GERENTE EM CADA FLUXO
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


-- ###########################################################################
-- ##  PARTE 26 de 41 — REVENDEDOR: PREÇO DE GROSSO, PEDIDOS E CANDIDATURAS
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
-- ##  PARTE 27 de 41 — CANDIDATURA A REVENDEDOR: DETALHE, RESPOSTA E ANTI-DUPLICADO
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
-- ##  PARTE 28 de 41 — 21 PROVÍNCIAS: ICOLO E BENGO, CUANDO E MOXICO LESTE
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
-- ##  PARTE 29 de 41 — REDE DE VENDEDORES: VISÃO DA GESTÃO E FICHA PROFISSIONAL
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
-- ##  PARTE 30 de 41 — REVENDEDORES: GRUPOS, MENSAGENS E O MESMO FEED INUKA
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
-- ##  PARTE 31 de 41 — CATÁLOGO DE GROSSO PRÓPRIO E MÍNIMO DE PRODUTOS POR PEDIDO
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
-- ##  PARTE 32 de 41 — PREÇO DE GROSSO POR REDUÇÃO ABSOLUTA E TABELA DE LUCRO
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
-- ##  PARTE 33 de 41 — PREÇO DE REVENDA OFICIAL (TABELA 2026)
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
-- ##  PARTE 34 de 41 — SITUAÇÃO DA VENDA: PENDENTE → PAGO, HISTÓRICO E SALDOS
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
-- ##  PARTE 35 de 41 — GROSSO POR UNIDADES E CATÁLOGO PELO ÚLTIMO SUBMETIDO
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
-- ##  PARTE 36 de 41 — CONVERSAS DE PEDIDO, CONTADORES E ESTADO DE LEITURA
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
-- ##  PARTE 37 de 41 — APOIO INUKA BUSINESS — O NOME DA GESTÃO POR PROVÍNCIA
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
-- ##  PARTE 38 de 41 — ÁREA DO COLABORADOR: DINHEIRO À FRENTE, ELEGIBILIDADE E PRÉMIOS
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
-- ##  PARTE 39 de 41 — PRÉMIOS NO FEED: FEED INUKA E FEED CLIENTES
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
-- ##  PARTE 40 de 41 — PREÇO NEGOCIADO NA VENDA (SÓ A GESTÃO)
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
-- ##  PARTE 41 de 41 — PREÇO EDITÁVEL POR QUEM VENDE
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
