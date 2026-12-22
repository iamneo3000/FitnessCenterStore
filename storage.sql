-- Ejecutar UNA vez en Supabase > SQL Editor
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('imagenes', 'imagenes', true, 1048576, array['image/webp','image/png'])
on conflict (id) do nothing;

create policy "subir imagenes tienda"
on storage.objects for insert to anon
with check (bucket_id = 'imagenes');
