-- Ejecutar DESPUÉS de seguridad.sql
create table if not exists cupones(codigo text primary key, porcentaje int not null check (porcentaje between 0 and 90));
alter table cupones enable row level security;
drop policy if exists admin on cupones;
create policy admin on cupones for all to authenticated using (es_admin()) with check (es_admin());

create or replace function validar_cupon(p_codigo text) returns int language sql security definer set search_path=public
as $$ select porcentaje from cupones where codigo=upper(p_codigo) and porcentaje>0 $$;

drop function if exists crear_pedido(text,text,text,text,numeric,jsonb);
create or replace function crear_pedido(p_nombre text,p_telefono text,p_direccion text,p_metodo text,p_envio numeric,p_items jsonb,p_cupon text default '')
returns bigint language plpgsql security definer set search_path=public as $$
declare it jsonb; q int; pr record; lista jsonb:='[]'; suma numeric:=0; pct int; nuevo bigint;
begin
  if coalesce(jsonb_array_length(p_items),0) not between 1 and 50 then raise exception 'Carrito no válido'; end if;
  for it in select * from jsonb_array_elements(p_items) loop
    q:=(it->>'qty')::int;
    if q is null or q<1 then raise exception 'Cantidad no válida'; end if;
    update productos set stock=stock-q where id::text=it->>'id' and stock>=q returning name,price into pr;
    if not found then raise exception 'Sin stock suficiente'; end if;
    suma:=suma+pr.price*q; lista:=lista||jsonb_build_object('id',it->>'id','name',pr.name,'qty',q,'price',pr.price);
  end loop;
  pct:=coalesce(validar_cupon(p_cupon),0);
  insert into pedidos(nombre,telefono,direccion,metodo,items,total)
  values(left(p_nombre,100),left(p_telefono,20),left(p_direccion,300),left(p_metodo,20),lista,
    suma-round(suma*pct/100.0,2)+greatest(coalesce(p_envio,0),0)) returning id into nuevo;
  return nuevo;
end $$;

create or replace function consultar_pedido(p_num bigint,p_telefono text) returns json language sql security definer set search_path=public
as $$ select json_build_object('estado',estado,'total',total) from pedidos where id=p_num and telefono=p_telefono $$;

-- Cancelar devuelve el stock; un pedido cancelado no se reabre
create or replace function al_cancelar() returns trigger language plpgsql security definer set search_path=public as $$
declare it jsonb;
begin
  if old.estado='cancelado' and new.estado<>'cancelado' then raise exception 'Un pedido cancelado no se puede reabrir'; end if;
  if new.estado='cancelado' and old.estado<>'cancelado' then
    for it in select * from jsonb_array_elements(old.items) loop
      update productos set stock=stock+(it->>'qty')::int where id::text=it->>'id';
    end loop;
  end if;
  return new;
end $$;
drop trigger if exists devolver_stock on pedidos;
create trigger devolver_stock before update of estado on pedidos for each row execute function al_cancelar();
