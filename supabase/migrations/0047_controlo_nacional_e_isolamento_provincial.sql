-- =============================================================================
-- 0047 — CONTROLO NACIONAL EXCLUSIVO E ISOLAMENTO PROVINCIAL
-- =============================================================================
-- Regra: só o proprietário (+244930800698) tem visão nacional. Cada gestor
-- provincial vê e gere apenas a sua província e as lojas dela.
--
-- Isto é uma correcção incremental: não apaga províncias, lojas, produtos,
-- vendas nem pessoas. Os produtos antigos sem província (a montra histórica)
-- continuam visíveis para leitura, mas só o Gestor Máximo os pode alterar.
-- =============================================================================

-- -----------------------------------------------------------------------------
-- 1. IDENTIDADE DO PROPRIETÁRIO
-- -----------------------------------------------------------------------------
-- O número é comparado pelos últimos 9 dígitos, para aceitar qualquer forma
-- em que o telefone esteja guardado (+244930800698, 930800698, espaços, ...).
CREATE OR REPLACE FUNCTION public.telefone_e_dono(p_telefone text)
RETURNS boolean
LANGUAGE sql
IMMUTABLE
AS $$
  SELECT regexp_replace(COALESCE(p_telefone, ''), '[^0-9]', '', 'g') LIKE '%930800698';
$$;

CREATE OR REPLACE FUNCTION public.is_owner()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT auth.uid() IS NOT NULL
     AND EXISTS (
       SELECT 1 FROM public.profiles p
       WHERE p.id = auth.uid()
         AND p.role = 'manager'::public.user_role
         AND public.telefone_e_dono(p.phone)
     );
$$;

-- -----------------------------------------------------------------------------
-- 2. NORMALIZAÇÃO DOS DADOS EXISTENTES (sem eliminações)
-- -----------------------------------------------------------------------------
-- O proprietário passa a ter a província de Luanda associada, mas mantém a
-- visão nacional. Os outros gestores perdem apenas o privilégio nacional;
-- continuam gestores das suas províncias, com as mesmas lojas e dados.
DO $$
DECLARE
  v_luanda uuid := (SELECT id FROM public.provincias WHERE codigo = 'LDA' LIMIT 1);
BEGIN
  IF v_luanda IS NULL THEN
    RAISE EXCEPTION 'Não existe a província LDA. A migração 0047 não pode continuar.';
  END IF;

  UPDATE public.profiles p
     SET provincia_id = v_luanda,
         is_national_admin = true
   WHERE p.role = 'manager'
     AND public.telefone_e_dono(p.phone)
     AND (p.provincia_id IS NULL OR p.is_national_admin = false);

  UPDATE public.profiles p
     SET is_national_admin = false
   WHERE p.role = 'manager'
     AND p.is_national_admin = true
     AND NOT public.telefone_e_dono(p.phone);
END $$;

-- -----------------------------------------------------------------------------
-- 3. FUNÇÕES DE ÂMBITO — passam a usar o proprietário como única visão nacional
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.is_national()
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT public.is_owner();
$$;

-- Ver: nacional só para o dono. `NULL` continua a ser o catálogo/base antiga,
-- legível por todos (é o que evita quebrar vendas e catálogos já existentes).
CREATE OR REPLACE FUNCTION public.can_see_province(p_provincia_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT public.is_owner()
      OR p_provincia_id IS NULL
      OR (auth.uid() IS NOT NULL AND p_provincia_id = public.my_province());
$$;

-- Gerir: exige província definida. Um registo sem província só é gerido pelo
-- Gestor Máximo — é o que impede um gestor provincial de se apropriar da base
-- antiga ou de escrever noutra província.
CREATE OR REPLACE FUNCTION public.can_manage_province(p_provincia_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT public.is_owner()
      OR (
        auth.uid() IS NOT NULL
        AND public.is_manager()
        AND p_provincia_id IS NOT NULL
        AND p_provincia_id = public.my_province()
      );
$$;

-- Pode ver/utilizador: a própria pessoa, o dono, ou alguém da mesma província.
CREATE OR REPLACE FUNCTION public.pode_ver_utilizador(p_user_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT p_user_id = auth.uid()
      OR public.is_owner()
      OR (
        public.is_manager()
        AND EXISTS (
          SELECT 1 FROM public.profiles p
          WHERE p.id = p_user_id AND p.provincia_id = public.my_province()
        )
      )
      OR public.is_my_customer(p_user_id)
      OR EXISTS (
        SELECT 1
        FROM public.conversation_members me
        JOIN public.conversation_members outro
          ON outro.conversation_id = me.conversation_id
        WHERE me.user_id = auth.uid() AND outro.user_id = p_user_id
      );
$$;

-- Gerir utilizadores: só o dono mexe em gestores. Um gestor provincial continua
-- a poder gerir colaboradores, vendedores de loja e clientes da sua província.
CREATE OR REPLACE FUNCTION public.pode_gerir_utilizador(p_user_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT p_user_id = auth.uid()
      OR public.is_owner()
      OR (
        public.is_manager()
        AND p_user_id IS DISTINCT FROM auth.uid()
        AND EXISTS (
          SELECT 1 FROM public.profiles p
          WHERE p.id = p_user_id
            AND p.provincia_id IS NOT NULL
            AND p.provincia_id = public.my_province()
            AND p.role <> 'manager'::public.user_role
            AND NOT public.telefone_e_dono(p.phone)
        )
      );
$$;

-- -----------------------------------------------------------------------------
-- 4. PERMISSÕES POR GESTOR / LOJAS AUTORIZADAS
-- -----------------------------------------------------------------------------
CREATE TABLE IF NOT EXISTS public.gestor_permissoes (
  gestor_id      uuid PRIMARY KEY REFERENCES public.profiles(id) ON DELETE CASCADE,
  provincia_id   uuid NOT NULL REFERENCES public.provincias(id),
  -- Lista vazia = todas as lojas da província. Compatível com os gestores já
  -- existentes, que não tinham restrição de lojas.
  lojas          uuid[] NOT NULL DEFAULT '{}'::uuid[],
  permissoes     jsonb NOT NULL DEFAULT '{}'::jsonb,
  nota           text,
  criado_por     uuid REFERENCES public.profiles(id),
  criado_em      timestamptz NOT NULL DEFAULT now(),
  atualizado_por uuid REFERENCES public.profiles(id),
  atualizado_em  timestamptz NOT NULL DEFAULT now()
);

ALTER TABLE public.gestor_permissoes ENABLE ROW LEVEL SECURITY;

DROP POLICY IF EXISTS gestor_permissoes_owner_read ON public.gestor_permissoes;
CREATE POLICY gestor_permissoes_owner_read ON public.gestor_permissoes
  FOR SELECT TO authenticated
  USING (public.is_owner() OR gestor_permissoes.gestor_id = auth.uid());

DROP POLICY IF EXISTS gestor_permissoes_owner_write ON public.gestor_permissoes;
CREATE POLICY gestor_permissoes_owner_write ON public.gestor_permissoes
  FOR ALL TO authenticated
  USING (public.is_owner())
  WITH CHECK (public.is_owner());

-- Um gestor com linha em `gestor_permissoes` e lojas indicadas só gere essas
-- lojas. Sem linha, vale a regra antiga: todas as lojas da sua província.
CREATE OR REPLACE FUNCTION public.gestor_pode_loja(p_loja_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT public.is_owner()
      OR EXISTS (
        SELECT 1
        FROM public.lojas l
        WHERE l.id = p_loja_id
          AND public.is_manager()
          AND l.provincia_id = public.my_province()
          AND (
            NOT EXISTS (
              SELECT 1 FROM public.gestor_permissoes gp
              WHERE gp.gestor_id = auth.uid() AND cardinality(gp.lojas) > 0
            )
            OR EXISTS (
              SELECT 1 FROM public.gestor_permissoes gp
              WHERE gp.gestor_id = auth.uid()
                AND (cardinality(gp.lojas) = 0 OR p_loja_id = ANY(gp.lojas))
            )
          )
      );
$$;

CREATE OR REPLACE FUNCTION public.can_manage_loja(p_loja_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT public.gestor_pode_loja(p_loja_id);
$$;

-- A edição dos indicadores da loja: dono em todas, gestor da província nas
-- lojas que lhe estão autorizadas, e encarregado da loja na sua própria loja.
CREATE OR REPLACE FUNCTION public.pode_editar_loja(p_loja_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT public.gestor_pode_loja(p_loja_id)
      OR EXISTS (
        SELECT 1 FROM public.lojas l
        WHERE l.id = p_loja_id
          AND l.manager_id = auth.uid()
          AND l.provincia_id = public.my_province()
      );
$$;

-- -----------------------------------------------------------------------------
-- 5. PROTECÇÃO DO GESTOR MÁXIMO E DAS PERMISSÕES
-- -----------------------------------------------------------------------------
-- Nenhum gestor provincial altera ou remove a conta do proprietário. A conta
-- também não pode ser apagada por SQL com sessão (a manutenção com
-- service_role, sem JWT, continua possível).
CREATE OR REPLACE FUNCTION public.proteger_gestor_maximo()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
BEGIN
  IF TG_OP = 'DELETE' THEN
    IF public.telefone_e_dono(OLD.phone) AND auth.uid() IS NOT NULL THEN
      RAISE EXCEPTION 'A conta do Gestor Máximo não pode ser eliminada.'
        USING ERRCODE = '42501';
    END IF;
    RETURN OLD;
  END IF;

  IF public.telefone_e_dono(OLD.phone) THEN
    IF auth.uid() IS NOT NULL AND NOT public.is_owner() THEN
      RAISE EXCEPTION 'Só o Gestor Máximo pode alterar a sua própria conta.'
        USING ERRCODE = '42501';
    END IF;
    IF NEW.phone IS DISTINCT FROM OLD.phone
       OR NEW.role IS DISTINCT FROM OLD.role
       OR NEW.is_national_admin IS DISTINCT FROM OLD.is_national_admin
       OR NEW.is_active IS DISTINCT FROM OLD.is_active THEN
      RAISE EXCEPTION 'Os privilégios do Gestor Máximo não podem ser alterados.'
        USING ERRCODE = '42501';
    END IF;
    NEW.provincia_id := COALESCE(NEW.provincia_id, (SELECT id FROM public.provincias WHERE codigo = 'LDA' LIMIT 1));
  END IF;

  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_proteger_gestor_maximo ON public.profiles;
CREATE TRIGGER trg_proteger_gestor_maximo
BEFORE UPDATE OR DELETE ON public.profiles
FOR EACH ROW EXECUTE FUNCTION public.proteger_gestor_maximo();

-- Só o número oficial pode ter `is_national_admin = true`. Um gestor provincial
-- obrigatoriamente tem província. Isto fecha a porta mesmo a escrita directa.
CREATE OR REPLACE FUNCTION public.proteger_privilegio_nacional()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
BEGIN
  IF NEW.role = 'manager'::public.user_role THEN
    IF public.telefone_e_dono(NEW.phone) THEN
      NEW.is_national_admin := true;
      NEW.provincia_id := COALESCE(NEW.provincia_id, (SELECT id FROM public.provincias WHERE codigo = 'LDA' LIMIT 1));
    ELSE
      IF NEW.is_national_admin THEN
        RAISE EXCEPTION 'Só o Gestor Máximo pode ter visão nacional.'
          USING ERRCODE = '42501';
      END IF;
      NEW.provincia_id := COALESCE(NEW.provincia_id, public.default_province());
    END IF;
  ELSE
    NEW.is_national_admin := false;
  END IF;
  RETURN NEW;
END;
$$;

DROP TRIGGER IF EXISTS trg_proteger_privilegio_nacional ON public.profiles;
CREATE TRIGGER trg_proteger_privilegio_nacional
BEFORE INSERT OR UPDATE OF role, phone, provincia_id, is_national_admin ON public.profiles
FOR EACH ROW EXECUTE FUNCTION public.proteger_privilegio_nacional();

-- A guarda antiga de escalada de província continua válida, mas agora quem
-- decide é o proprietário — não qualquer gestor sem província.
CREATE OR REPLACE FUNCTION public.prevent_province_escalation()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
BEGIN
  IF auth.uid() IS NULL OR public.is_owner() THEN
    RETURN NEW;
  END IF;

  IF NEW.provincia_id IS DISTINCT FROM OLD.provincia_id
     OR NEW.is_national_admin IS DISTINCT FROM OLD.is_national_admin THEN
    RAISE EXCEPTION 'A província e a visão nacional só podem ser alteradas pelo Gestor Máximo'
      USING ERRCODE = '42501';
  END IF;

  RETURN NEW;
END;
$$;

-- -----------------------------------------------------------------------------
-- 6. PRODUTOS: província obrigatória e automática
-- -----------------------------------------------------------------------------
-- Reescrita da `fill_province` a partir da versão mais recente (0005). Só a
-- ramificação de products muda: any INSERT de um gestor provincial é forçado
-- à sua província, mesmo que o formulário tente enviar outra. Um UPDATE não
-- pode mudar a província — a base antiga (NULL) fica intacta e só o dono a
-- move. As outras ramificações (stock, encomendas, vendas, reservas) ficam
-- iguais, para não alterar o que já funciona.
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
    IF TG_OP = 'INSERT' THEN
      IF auth.uid() IS NOT NULL AND NOT public.is_owner() THEN
        -- Quem regista é da província: o valor enviado é ignorado.
        NEW.provincia_id := COALESCE(v_me, public.default_province());
      ELSIF auth.uid() IS NOT NULL AND NEW.provincia_id IS NULL THEN
        -- O dono pode deixar um produto sem província (catálogo base antigo).
        NEW.provincia_id := COALESCE(v_me, public.default_province());
      END IF;
      -- Sem sessão (seed/service_role) respeita-se o valor indicado, incluindo
      -- NULL dos produtos históricos que a montra pública ainda mostra.
    ELSIF NOT public.is_owner()
          AND NEW.provincia_id IS DISTINCT FROM OLD.provincia_id THEN
      NEW.provincia_id := OLD.provincia_id;
    END IF;
  ELSIF TG_TABLE_NAME = 'inventory' THEN
    IF TG_OP = 'INSERT' THEN
      IF auth.uid() IS NOT NULL AND NOT public.is_owner() THEN
        NEW.provincia_id := COALESCE(v_me, public.default_province());
      ELSIF NEW.provincia_id IS NULL THEN
        NEW.provincia_id := COALESCE(v_me, public.default_province());
      END IF;
    END IF;
  ELSIF TG_TABLE_NAME = 'orders' THEN
    IF TG_OP = 'INSERT' THEN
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

-- A loja também é obrigada a pertencer à província da operação. Um cliente ou
-- colaborador não pode escrever uma loja de outra província no seu pedido.
CREATE OR REPLACE FUNCTION public.fill_loja()
RETURNS trigger
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
BEGIN
  IF TG_OP = 'INSERT' AND auth.uid() IS NOT NULL AND NOT public.is_owner()
     AND NEW.loja_id IS NOT NULL THEN
    IF NOT EXISTS (
      SELECT 1 FROM public.lojas l
      WHERE l.id = NEW.loja_id
        AND l.provincia_id = NEW.provincia_id
        AND l.is_active
    ) THEN
      NEW.loja_id := public.loja_da_provincia(NEW.provincia_id);
    END IF;
  END IF;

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

-- -----------------------------------------------------------------------------
-- 7. CONVERSAS: âmbito provincial
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.pode_ver_conversa(p_conversa_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT public.is_owner()
      OR public.is_conversation_member(p_conversa_id)
      OR (
        public.is_manager()
        AND EXISTS (
          SELECT 1
          FROM public.conversation_members cm
          JOIN public.profiles p ON p.id = cm.user_id
          WHERE cm.conversation_id = p_conversa_id
            AND p.provincia_id = public.my_province()
        )
      );
$$;

CREATE OR REPLACE FUNCTION public.pode_gerir_conversa(p_conversa_id uuid)
RETURNS boolean
LANGUAGE sql
STABLE
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
  SELECT public.is_owner()
      OR (
        public.is_manager()
        AND EXISTS (
          SELECT 1
          FROM public.conversation_members cm
          JOIN public.profiles p ON p.id = cm.user_id
          WHERE cm.conversation_id = p_conversa_id
            AND p.provincia_id = public.my_province()
        )
      );
$$;

-- -----------------------------------------------------------------------------
-- 8. RLS — PERFIS, PAPEIS, CATÁLOGO
-- -----------------------------------------------------------------------------
DROP POLICY IF EXISTS profiles_select ON public.profiles;
CREATE POLICY profiles_select ON public.profiles
  FOR SELECT TO authenticated
  USING (public.pode_ver_utilizador(profiles.id));

DROP POLICY IF EXISTS profiles_update_self ON public.profiles;
CREATE POLICY profiles_update_self ON public.profiles
  FOR UPDATE TO authenticated
  USING (public.pode_gerir_utilizador(profiles.id))
  WITH CHECK (public.pode_gerir_utilizador(profiles.id));

DROP POLICY IF EXISTS profiles_delete_manager ON public.profiles;
CREATE POLICY profiles_delete_manager ON public.profiles
  FOR DELETE TO authenticated
  USING (public.is_owner() AND NOT public.telefone_e_dono(profiles.phone));

DROP POLICY IF EXISTS user_roles_select ON public.user_roles;
CREATE POLICY user_roles_select ON public.user_roles
  FOR SELECT TO authenticated
  USING (
    user_roles.user_id = auth.uid()
    OR public.pode_gerir_utilizador(user_roles.user_id)
  );

DROP POLICY IF EXISTS user_roles_manager_write ON public.user_roles;
CREATE POLICY user_roles_manager_write ON public.user_roles
  FOR ALL TO authenticated
  USING (public.pode_gerir_utilizador(user_roles.user_id))
  WITH CHECK (public.pode_gerir_utilizador(user_roles.user_id));

-- Categorias e configurações são globais: só o proprietário as altera.
DROP POLICY IF EXISTS categories_manager_write ON public.categories;
CREATE POLICY categories_manager_write ON public.categories
  FOR ALL TO authenticated
  USING (public.is_owner())
  WITH CHECK (public.is_owner());

DROP POLICY IF EXISTS platform_settings_manager_write ON public.platform_settings;
CREATE POLICY platform_settings_manager_write ON public.platform_settings
  FOR ALL TO authenticated
  USING (public.is_owner())
  WITH CHECK (public.is_owner());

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
CREATE POLICY products_manager_write ON public.products
  FOR ALL TO authenticated
  USING (public.is_manager() AND public.can_manage_province(products.provincia_id))
  WITH CHECK (public.is_manager() AND public.can_manage_province(products.provincia_id));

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
CREATE POLICY seller_products_select ON public.seller_products
  FOR SELECT TO authenticated
  USING (
    seller_products.seller_id = auth.uid()
    OR public.can_see_province((SELECT p.provincia_id FROM public.profiles p WHERE p.id = seller_products.seller_id))
  );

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
CREATE POLICY sales_insert_seller ON public.sales
  FOR INSERT TO authenticated
  WITH CHECK (
    sales.seller_id = auth.uid()
    AND public.is_seller()
    AND (sales.provincia_id IS NULL OR sales.provincia_id = public.my_province())
  );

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
CREATE POLICY seller_customers_select ON public.seller_customers
  FOR SELECT TO authenticated
  USING (
    seller_customers.seller_id = auth.uid()
    OR seller_customers.customer_id = auth.uid()
    OR public.can_see_province((SELECT p.provincia_id FROM public.profiles p WHERE p.id = seller_customers.seller_id))
  );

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
CREATE POLICY discount_requests_select ON public.discount_requests
  FOR SELECT TO authenticated
  USING (
    discount_requests.customer_id = auth.uid()
    OR discount_requests.seller_id = auth.uid()
    OR public.can_see_province((SELECT p.provincia_id FROM public.profiles p WHERE p.id = discount_requests.seller_id))
  );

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
CREATE POLICY conversations_select ON public.conversations
  FOR SELECT TO authenticated
  USING (public.pode_ver_conversa(conversations.id));

DROP POLICY IF EXISTS conversations_insert ON public.conversations;
CREATE POLICY conversations_insert ON public.conversations
  FOR INSERT TO authenticated
  WITH CHECK (public.is_manager() AND conversations.created_by = auth.uid());

DROP POLICY IF EXISTS conversations_update ON public.conversations;
CREATE POLICY conversations_update ON public.conversations
  FOR UPDATE TO authenticated
  USING (public.pode_gerir_conversa(conversations.id));

DROP POLICY IF EXISTS conversation_members_select ON public.conversation_members;
CREATE POLICY conversation_members_select ON public.conversation_members
  FOR SELECT TO authenticated
  USING (
    conversation_members.user_id = auth.uid()
    OR public.pode_ver_conversa(conversation_members.conversation_id)
  );

DROP POLICY IF EXISTS conversation_members_insert ON public.conversation_members;
CREATE POLICY conversation_members_insert ON public.conversation_members
  FOR INSERT TO authenticated
  WITH CHECK (public.pode_gerir_conversa(conversation_members.conversation_id));

DROP POLICY IF EXISTS conversation_members_manager_write ON public.conversation_members;
CREATE POLICY conversation_members_manager_write ON public.conversation_members
  FOR ALL TO authenticated
  USING (public.pode_gerir_conversa(conversation_members.conversation_id))
  WITH CHECK (public.pode_gerir_conversa(conversation_members.conversation_id));

DROP POLICY IF EXISTS messages_select ON public.messages;
CREATE POLICY messages_select ON public.messages
  FOR SELECT TO authenticated
  USING (public.pode_ver_conversa(messages.conversation_id));

DROP POLICY IF EXISTS messages_delete_sender ON public.messages;
CREATE POLICY messages_delete_sender ON public.messages
  FOR DELETE TO authenticated
  USING (
    messages.sender_id = auth.uid()
    OR public.pode_gerir_conversa(messages.conversation_id)
  );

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
CREATE POLICY groups_select ON public.groups
  FOR SELECT TO authenticated
  USING (public.pode_ver_conversa(groups.conversation_id));

DROP POLICY IF EXISTS groups_manager_write ON public.groups;
CREATE POLICY groups_manager_write ON public.groups
  FOR ALL TO authenticated
  USING (public.pode_gerir_conversa(groups.conversation_id))
  WITH CHECK (public.pode_gerir_conversa(groups.conversation_id));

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
CREATE POLICY escaloes_leitura ON public.comissao_escaloes
  FOR SELECT TO authenticated
  USING (
    public.is_owner()
    OR comissao_escaloes.provincia_id IS NULL
    OR (public.is_manager() AND comissao_escaloes.provincia_id = public.my_province())
  );

-- -----------------------------------------------------------------------------
-- 12. RPCs DE ADMINISTRAÇÃO DE GESTORES — só o proprietário
-- -----------------------------------------------------------------------------
CREATE OR REPLACE FUNCTION public.criar_gestor_provincial(
  p_gestor_id uuid,
  p_provincia_id uuid,
  p_lojas uuid[] DEFAULT '{}'::uuid[]
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_alvo public.profiles%ROWTYPE;
BEGIN
  IF NOT public.is_owner() THEN
    RAISE EXCEPTION 'Apenas o Gestor Máximo administra gestores provinciais.'
      USING ERRCODE = '42501';
  END IF;
  IF p_provincia_id IS NULL OR NOT EXISTS (SELECT 1 FROM public.provincias WHERE id = p_provincia_id) THEN
    RAISE EXCEPTION 'Província inválida.' USING ERRCODE = '22023';
  END IF;

  SELECT * INTO v_alvo FROM public.profiles WHERE id = p_gestor_id;
  IF NOT FOUND THEN
    RAISE EXCEPTION 'Utilizador não encontrado.' USING ERRCODE = 'P0002';
  END IF;
  IF public.telefone_e_dono(v_alvo.phone) THEN
    RAISE EXCEPTION 'O Gestor Máximo não pode ser transformado em gestor provincial.'
      USING ERRCODE = '42501';
  END IF;
  IF v_alvo.role <> 'manager'::public.user_role THEN
    RAISE EXCEPTION 'O utilizador já tem outro perfil. Use a promoção de perfil.' USING ERRCODE = '22023';
  END IF;

  IF EXISTS (SELECT 1 FROM unnest(p_lojas) l WHERE NOT EXISTS (
    SELECT 1 FROM public.lojas lo WHERE lo.id = l AND lo.provincia_id = p_provincia_id
  )) THEN
    RAISE EXCEPTION 'Uma das lojas não pertence à província indicada.' USING ERRCODE = '22023';
  END IF;

  UPDATE public.profiles
     SET role = 'manager'::public.user_role,
         provincia_id = p_provincia_id,
         is_national_admin = false,
         is_active = true,
         loja_id = COALESCE(p_lojas[1], public.loja_da_provincia(p_provincia_id))
   WHERE id = p_gestor_id;

  INSERT INTO public.gestor_permissoes (gestor_id, provincia_id, lojas, criado_por, atualizado_por)
  VALUES (p_gestor_id, p_provincia_id, COALESCE(p_lojas, '{}'::uuid[]), auth.uid(), auth.uid())
  ON CONFLICT (gestor_id) DO UPDATE SET
    provincia_id = EXCLUDED.provincia_id,
    lojas = EXCLUDED.lojas,
    atualizado_por = auth.uid(),
    atualizado_em = now();

  INSERT INTO public.audit_logs (user_id, action, entity, entity_id, new_data)
  VALUES (auth.uid(), 'criar_gestor_provincial', 'gestor', p_gestor_id,
          jsonb_build_object('provincia_id', p_provincia_id, 'lojas', p_lojas));
END;
$$;

CREATE OR REPLACE FUNCTION public.alterar_gestor_provincial(
  p_gestor_id uuid,
  p_provincia_id uuid,
  p_lojas uuid[] DEFAULT '{}'::uuid[],
  p_permissoes jsonb DEFAULT '{}'::jsonb,
  p_activo boolean DEFAULT true
)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_alvo public.profiles%ROWTYPE;
BEGIN
  IF NOT public.is_owner() THEN
    RAISE EXCEPTION 'Apenas o Gestor Máximo administra gestores provinciais.'
      USING ERRCODE = '42501';
  END IF;
  SELECT * INTO v_alvo FROM public.profiles WHERE id = p_gestor_id;
  IF NOT FOUND OR public.telefone_e_dono(v_alvo.phone) OR v_alvo.role <> 'manager'::public.user_role THEN
    RAISE EXCEPTION 'Gestor provincial não encontrado.' USING ERRCODE = 'P0002';
  END IF;
  IF p_provincia_id IS NULL OR NOT EXISTS (SELECT 1 FROM public.provincias WHERE id = p_provincia_id) THEN
    RAISE EXCEPTION 'Província inválida.' USING ERRCODE = '22023';
  END IF;
  IF EXISTS (SELECT 1 FROM unnest(p_lojas) l WHERE NOT EXISTS (
    SELECT 1 FROM public.lojas lo WHERE lo.id = l AND lo.provincia_id = p_provincia_id
  )) THEN
    RAISE EXCEPTION 'Uma das lojas não pertence à província indicada.' USING ERRCODE = '22023';
  END IF;

  UPDATE public.profiles
     SET provincia_id = p_provincia_id,
         is_active = p_activo,
         is_national_admin = false,
         loja_id = COALESCE(p_lojas[1], public.loja_da_provincia(p_provincia_id))
   WHERE id = p_gestor_id;

  INSERT INTO public.gestor_permissoes (gestor_id, provincia_id, lojas, permissoes, criado_por, atualizado_por)
  VALUES (p_gestor_id, p_provincia_id, COALESCE(p_lojas, '{}'::uuid[]), COALESCE(p_permissoes, '{}'::jsonb), auth.uid(), auth.uid())
  ON CONFLICT (gestor_id) DO UPDATE SET
    provincia_id = EXCLUDED.provincia_id,
    lojas = EXCLUDED.lojas,
    permissoes = EXCLUDED.permissoes,
    atualizado_por = auth.uid(),
    atualizado_em = now();

  INSERT INTO public.audit_logs (user_id, action, entity, entity_id, old_data, new_data)
  VALUES (auth.uid(), 'alterar_gestor_provincial', 'gestor', p_gestor_id,
          jsonb_build_object('provincia_id', v_alvo.provincia_id, 'is_active', v_alvo.is_active),
          jsonb_build_object('provincia_id', p_provincia_id, 'lojas', p_lojas, 'permissoes', p_permissoes, 'is_active', p_activo));
END;
$$;

CREATE OR REPLACE FUNCTION public.revogar_gestor_provincial(p_gestor_id uuid)
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
DECLARE
  v_alvo public.profiles%ROWTYPE;
BEGIN
  IF NOT public.is_owner() THEN
    RAISE EXCEPTION 'Apenas o Gestor Máximo administra gestores provinciais.'
      USING ERRCODE = '42501';
  END IF;
  SELECT * INTO v_alvo FROM public.profiles WHERE id = p_gestor_id;
  IF NOT FOUND OR public.telefone_e_dono(v_alvo.phone) OR v_alvo.role <> 'manager'::public.user_role THEN
    RAISE EXCEPTION 'Gestor provincial não encontrado.' USING ERRCODE = 'P0002';
  END IF;

  -- Revogar não apaga pessoas nem histórico: bloqueia o acesso e retira as
  -- permissões. O perfil e as lojas associadas ficam intactos.
  UPDATE public.profiles
     SET is_active = false, is_national_admin = false, loja_id = NULL
   WHERE id = p_gestor_id;

  UPDATE public.gestor_permissoes
     SET lojas = '{}'::uuid[], permissoes = '{}'::jsonb,
         atualizado_por = auth.uid(), atualizado_em = now()
   WHERE gestor_id = p_gestor_id;

  INSERT INTO public.audit_logs (user_id, action, entity, entity_id, old_data, new_data)
  VALUES (auth.uid(), 'revogar_gestor_provincial', 'gestor', p_gestor_id,
          jsonb_build_object('is_active', v_alvo.is_active),
          jsonb_build_object('is_active', false, 'revogado', true));
END;
$$;

CREATE OR REPLACE FUNCTION public.historico_gestor_provincial(p_gestor_id uuid)
RETURNS jsonb
LANGUAGE plpgsql
SECURITY DEFINER
SET search_path = public, auth, pg_temp
AS $$
BEGIN
  IF NOT public.is_owner() THEN
    RAISE EXCEPTION 'Apenas o Gestor Máximo consulta o histórico dos gestores.'
      USING ERRCODE = '42501';
  END IF;
  RETURN COALESCE((
    SELECT jsonb_agg(jsonb_build_object(
      'id', a.id, 'action', a.action, 'entity', a.entity,
      'old_data', a.old_data, 'new_data', a.new_data, 'created_at', a.created_at
    ) ORDER BY a.created_at DESC)
    FROM public.audit_logs a
    WHERE a.entity = 'gestor' AND a.entity_id = p_gestor_id
  ), '[]'::jsonb);
END;
$$;

GRANT EXECUTE ON FUNCTION public.telefone_e_dono(text) TO authenticated;
GRANT EXECUTE ON FUNCTION public.is_owner() TO authenticated;
GRANT EXECUTE ON FUNCTION public.gestor_pode_loja(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.pode_ver_utilizador(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.pode_gerir_utilizador(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.pode_ver_conversa(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.pode_gerir_conversa(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.criar_gestor_provincial(uuid, uuid, uuid[]) TO authenticated;
GRANT EXECUTE ON FUNCTION public.alterar_gestor_provincial(uuid, uuid, uuid[], jsonb, boolean) TO authenticated;
GRANT EXECUTE ON FUNCTION public.revogar_gestor_provincial(uuid) TO authenticated;
GRANT EXECUTE ON FUNCTION public.historico_gestor_provincial(uuid) TO authenticated;

-- Fim da 0047.
