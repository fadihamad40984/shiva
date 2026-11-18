-- =============================================================================
-- SH!VA — Migration 0003: Storage buckets & policies (Supabase Storage)
--   public-media  : public images/logos (read by anyone, write by media.write)
--   private-files : client attachments, proposals (never public URLs)
--   quarantine    : fresh uploads awaiting scan/review
--   releases      : approved tool release files, served via signed URLs only
-- =============================================================================

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types) values
  ('public-media', 'public-media', true, 10485760,
    array['image/png', 'image/jpeg', 'image/webp', 'image/avif', 'image/gif', 'image/x-icon',
          'image/vnd.microsoft.icon', 'video/mp4', 'video/webm', 'application/pdf']),
  ('private-files', 'private-files', false, 20971520,
    array['application/pdf', 'image/png', 'image/jpeg', 'image/webp', 'text/plain',
          'application/zip', 'application/vnd.openxmlformats-officedocument.wordprocessingml.document']),
  ('quarantine', 'quarantine', false, 209715200, null),
  ('releases', 'releases', false, 209715200,
    array['application/zip', 'application/x-tar', 'application/gzip', 'application/x-7z-compressed',
          'application/vnd.debian.binary-package', 'application/x-rpm', 'application/octet-stream',
          'application/x-msdownload', 'application/vnd.microsoft.portable-executable',
          'application/x-apple-diskimage', 'text/x-python', 'text/plain'])
on conflict (id) do nothing;

-- Public media
create policy "public-media read" on storage.objects for select to anon, authenticated
  using (bucket_id = 'public-media');
create policy "public-media write" on storage.objects for insert to authenticated
  with check (bucket_id = 'public-media' and public.has_permission('media.write'));
create policy "public-media update" on storage.objects for update to authenticated
  using (bucket_id = 'public-media' and public.has_permission('media.write'));
create policy "public-media delete" on storage.objects for delete to authenticated
  using (bucket_id = 'public-media' and public.has_permission('media.delete'));

-- Private buckets: staff only. Public visitors upload through the server API
-- (service role) into quarantine/private-files; tool downloads use signed URLs.
create policy "private read" on storage.objects for select to authenticated
  using (bucket_id in ('private-files', 'quarantine', 'releases') and public.has_permission('media.read'));
create policy "private write" on storage.objects for insert to authenticated
  with check (bucket_id in ('private-files', 'quarantine', 'releases') and public.has_permission('media.write'));
create policy "private update" on storage.objects for update to authenticated
  using (bucket_id in ('private-files', 'quarantine', 'releases') and public.has_permission('media.write'));
create policy "private delete" on storage.objects for delete to authenticated
  using (bucket_id in ('private-files', 'quarantine', 'releases') and public.has_permission('media.delete'));
