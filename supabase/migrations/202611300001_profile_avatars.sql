-- Aplicar MANUALMENTE después de 202611210002. Avatar del perfil en un bucket
-- privado: solo su dueño puede subirlo, leerlo y borrarlo (los perfiles son privados).
begin;

alter table public.profiles add column avatar_path text check (
  avatar_path is null or avatar_path ~ ('^' || id::text ||
    '/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}[.](jpg|png|webp)$')
);
grant update (avatar_path) on table public.profiles to authenticated;

insert into storage.buckets (id,name,public,file_size_limit,allowed_mime_types)
values ('profile-avatars','profile-avatars',false,3145728,
  array['image/jpeg','image/png','image/webp']);

-- Se sube antes de vincularlo al perfil; nadie más puede leer la carpeta.
create policy avatars_insert_own on storage.objects for insert to authenticated
with check (
  bucket_id = 'profile-avatars'
  and (storage.foldername(name))[1] = (select auth.uid())::text
  and name ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}[.](jpg|png|webp)$'
);
create policy avatars_read_own on storage.objects for select to authenticated
using (bucket_id = 'profile-avatars'
  and (storage.foldername(name))[1] = (select auth.uid())::text);
-- Solo se borra un avatar que ya no está vinculado al perfil.
create policy avatars_delete_unlinked on storage.objects for delete to authenticated
using (bucket_id = 'profile-avatars'
  and (storage.foldername(name))[1] = (select auth.uid())::text
  and not exists (select 1 from public.profiles p where p.avatar_path = name)
);

-- Restricciones que protegen el bucket aunque exista una política amplia previa.
create policy avatars_guard_anon on storage.objects as restrictive
for all to anon using (bucket_id <> 'profile-avatars')
with check (bucket_id <> 'profile-avatars');
create policy avatars_guard_read on storage.objects as restrictive
for select to authenticated using (bucket_id <> 'profile-avatars' or (
  (select auth.uid()) is not null
  and (storage.foldername(name))[1] = (select auth.uid())::text
));
create policy avatars_guard_insert on storage.objects as restrictive
for insert to authenticated with check (bucket_id <> 'profile-avatars' or (
  (select auth.uid()) is not null
  and (storage.foldername(name))[1] = (select auth.uid())::text
  and name ~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}[.](jpg|png|webp)$'
));
create policy avatars_guard_update on storage.objects as restrictive
for update to authenticated using (bucket_id <> 'profile-avatars')
with check (bucket_id <> 'profile-avatars');
create policy avatars_guard_delete on storage.objects as restrictive
for delete to authenticated using (bucket_id <> 'profile-avatars' or (
  (select auth.uid()) is not null
  and (storage.foldername(name))[1] = (select auth.uid())::text
  and not exists (select 1 from public.profiles p where p.avatar_path = name)
));

commit;
