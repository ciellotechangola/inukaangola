-- =============================================================================
-- INUKA ANGOLA — PATCH: «new row violates row-level security policy» ao juntar fotos
-- =============================================================================
-- COMO USAR: Supabase → SQL Editor → New query → colar tudo → RUN.
-- Repõe as políticas de escrita nos buckets de armazenamento (product-images,
-- avatars, post-attachments, message-attachments). Não apaga dados.
-- É o mesmo conteúdo da migração 0058_storage_politicas.sql.
-- =============================================================================

-- =============================================================================
-- 0058 — POLÍTICAS DE STORAGE REPOSTAS (fotografias de produto, avatares, etc.)
-- =============================================================================
-- PROBLEMA
-- A 0002_rls.sql tem os `DROP POLICY` de `storage.objects` FORA do bloco DO e os
-- `CREATE POLICY` DENTRO. O gerador do REPARAR_RLS.sql extrai apenas instruções
-- de topo: apanhava os DROP e não apanhava os CREATE. Quem correu
-- `supabase/REPARAR_RLS.sql` ficou sem políticas de escrita nos buckets
-- `product-images`, `avatars`, `post-attachments` e `message-attachments`.
-- Sintoma na aplicação: ao acrescentar uma fotografia a um produto (Gerente →
-- Produtos e stock → Fotos) aparecia
--   «new row violates row-level security policy»
-- porque a escrita em `storage.objects` passou a ser recusada a todos.
--
-- O QUE ESTA MIGRAÇÃO FAZ
-- Recria, no topo (fora de blocos DO), as políticas dos quatro buckets — iguais
-- às da 0002 — para que fiquem registadas e o REPARAR_RLS.sql as volte a incluir.
-- Não apaga dados nem altera ficheiros já guardados. É idempotente.
-- =============================================================================

INSERT INTO storage.buckets (id, name, public)
VALUES
  ('product-images',      'product-images',      true),
  ('avatars',             'avatars',             true),
  ('post-attachments',    'post-attachments',    true),
  ('message-attachments', 'message-attachments', false)
ON CONFLICT (id) DO NOTHING;

-- -----------------------------------------------------------------------------
-- Fotografias de produto: leitura pública, escrita da gestão
-- -----------------------------------------------------------------------------
DROP POLICY IF EXISTS "inuka_product_images_read" ON storage.objects;
CREATE POLICY "inuka_product_images_read" ON storage.objects
  FOR SELECT TO anon, authenticated
  USING (bucket_id = 'product-images');

DROP POLICY IF EXISTS "inuka_product_images_write" ON storage.objects;
CREATE POLICY "inuka_product_images_write" ON storage.objects
  FOR ALL TO authenticated
  USING (bucket_id = 'product-images' AND public.is_manager())
  WITH CHECK (bucket_id = 'product-images' AND public.is_manager());

-- -----------------------------------------------------------------------------
-- Avatares: leitura pública, escrita na própria pasta ou pela gestão
-- -----------------------------------------------------------------------------
DROP POLICY IF EXISTS "inuka_avatars_read" ON storage.objects;
CREATE POLICY "inuka_avatars_read" ON storage.objects
  FOR SELECT TO anon, authenticated
  USING (bucket_id = 'avatars');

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
CREATE POLICY "inuka_post_attachments_read" ON storage.objects
  FOR SELECT TO anon, authenticated
  USING (bucket_id = 'post-attachments');

DROP POLICY IF EXISTS "inuka_post_attachments_write" ON storage.objects;
CREATE POLICY "inuka_post_attachments_write" ON storage.objects
  FOR ALL TO authenticated
  USING (bucket_id = 'post-attachments' AND public.is_manager())
  WITH CHECK (bucket_id = 'post-attachments' AND public.is_manager());

-- -----------------------------------------------------------------------------
-- Anexos de conversa: só membros da conversa indicada na pasta
-- -----------------------------------------------------------------------------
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
CREATE POLICY "inuka_msg_attachments_write" ON storage.objects
  FOR INSERT TO authenticated
  WITH CHECK (
    bucket_id = 'message-attachments'
    AND public.is_conversation_member(((storage.foldername(name))[1])::uuid)
  );
