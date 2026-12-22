-- 1) Crea tu usuario en Authentication > Users. 2) Cambia el correo de abajo. 3) Ejecuta todo en SQL Editor.
create table if not exists admins(user_id uuid primary key);
alter table admins enable row level security;
insert into admins select id from auth.users where email='TU_CORREO@ejemplo.com' on conflict do nothing;
create or replace function es_admin() returns boolean language sql security definer set search_path=public
as $$ select exists(select 1 from admins where user_id=auth.uid()) $$;

create table if not exists pedidos(
  id bigint generated always as identity primary key, creado timestamptz default now(),
  nombre text, telefono text, direccion text, metodo text, items jsonb, total numeric,
  estado text default 'nuevo' check (estado in ('nuevo','pagado','enviado','entregado','cancelado')));

do $$ declare r record; begin
  for r in select policyname,tablename from pg_policies where schemaname='public' and tablename in ('productos','config','pedidos')
  loop execute format('drop policy %I on public.%I',r.policyname,r.tablename); end loop;
end $$;
alter table productos enable row level security;
alter table config enable row level security;
alter table pedidos enable row level security;
delete from config where clave='admin_pass';
create policy leer on productos for select using (true);
create policy admin on productos for all to authenticated using (es_admin()) with check (es_admin());
create policy leer on config for select using (true);
create policy admin on config for all to authenticated using (es_admin()) with check (es_admin());
create policy admin on pedidos for all to authenticated using (es_admin()) with check (es_admin());

-- El precio y el stock se validan en el servidor
create or replace function crear_pedido(p_nombre text,p_telefono text,p_direccion text,p_metodo text,p_envio numeric,p_items jsonb)
returns bigint language plpgsql security definer set search_path=public as $$
declare it jsonb; q int; pr record; lista jsonb:='[]'; suma numeric:=0; envio numeric; nuevo bigint;
begin
  if coalesce(jsonb_array_length(p_items),0) not between 1 and 50 then raise exception 'Carrito no válido'; end if;
  for it in select * from jsonb_array_elements(p_items) loop
    q:=(it->>'qty')::int;
    if q is null or q<1 then raise exception 'Cantidad no válida'; end if;
    update productos set stock=stock-q where id::text=it->>'id' and stock>=q returning name,price into pr;
    if not found then raise exception 'Sin stock suficiente'; end if;
    suma:=suma+pr.price*q; lista:=lista||jsonb_build_object('id',it->>'id','name',pr.name,'qty',q,'price',pr.price);
  end loop;
  envio:=greatest(coalesce(p_envio,0),0);
  insert into pedidos(nombre,telefono,direccion,metodo,items,total)
  values(left(p_nombre,100),left(p_telefono,20),left(p_direccion,300),left(p_metodo,20),lista,suma+envio) returning id into nuevo;
  return nuevo;
end $$;

create or replace function keepalive() returns void language sql security definer set search_path=public as
$$ insert into config(clave,valor) values('keepalive',now()::text) on conflict (clave) do update set valor=excluded.valor $$;

-- Imágenes: solo el administrador puede subir
insert into storage.buckets(id,name,public,file_size_limit,allowed_mime_types)
values('imagenes','imagenes',true,1048576,array['image/webp','image/png']) on conflict (id) do nothing;
drop policy if exists "subir imagenes tienda" on storage.objects;
create policy "subir imagenes tienda" on storage.objects for insert to authenticated
with check (bucket_id='imagenes' and es_admin());
