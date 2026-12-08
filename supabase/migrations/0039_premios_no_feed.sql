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
