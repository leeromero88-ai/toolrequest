-- =====================================================================
-- ToolRequest - Cambio 2: departamentos que el supervisor puede agregar
-- Pegar completo en Supabase > SQL Editor > New query > Run (una sola vez)
--
-- Antes los 4 departamentos estaban fijos. Ahora la tabla "budgets" es la
-- lista oficial de departamentos (nombre + presupuesto), y el supervisor
-- puede agregar mas y cambiar presupuestos desde el panel.
-- =====================================================================

-- 1) Quitar la lista fija de departamentos
alter table public.stations drop constraint if exists stations_dept_check;
alter table public.requests drop constraint if exists requests_dept_check;
alter table public.budgets  drop constraint if exists budgets_dept_check;

-- 2) Reglas nuevas para el nombre del departamento
alter table public.budgets
  add constraint budgets_dept_name_check check (char_length(btrim(dept)) between 1 and 40 and dept = btrim(dept)),
  add column if not exists active boolean not null default true,
  add column if not exists created_at timestamptz not null default now();

-- Mantener el orden original de los 4 departamentos en pantalla
update public.budgets set created_at = now() - (case dept
  when 'Welding' then 4 when 'Machining' then 3 when 'Assembly' then 2 when 'Maintenance' then 1 else 0 end) * interval '1 minute';

-- 3) Estaciones y pedidos solo pueden usar departamentos que existan
alter table public.stations
  add constraint stations_dept_fkey foreign key (dept) references public.budgets(dept) on update cascade;
alter table public.requests
  add constraint requests_dept_fkey foreign key (dept) references public.budgets(dept) on update cascade;

-- 4) El supervisor puede agregar departamentos y cambiar presupuestos
create policy "supervisors add budgets" on public.budgets
  for insert to authenticated with check ((select public.is_supervisor()));
create policy "supervisors update budgets" on public.budgets
  for update to authenticated
  using ((select public.is_supervisor())) with check ((select public.is_supervisor()));

grant insert (dept, total) on public.budgets to authenticated;
grant update (total, active) on public.budgets to authenticated;

-- 5) El trabajador necesita ver la lista de departamentos en su formulario
--    (solo con un QR valido)
create function public.station_departments(p_token uuid)
returns table (dept text)
language sql stable security definer set search_path = '' as $$
  select b.dept from public.budgets b
   where b.active
     and exists (select 1 from public.stations s where s.token = p_token and s.active)
   order by b.created_at, b.dept;
$$;
revoke all on function public.station_departments(uuid) from public;
grant execute on function public.station_departments(uuid) to anon, authenticated;

-- 6) Crear pedido: ahora revisa que el departamento exista y este activo
create or replace function public.create_request(
  p_token uuid, p_name text, p_tool text, p_job text, p_dept text,
  p_sup text, p_msc text, p_link text, p_urg text, p_notes text)
returns bigint
language plpgsql security definer set search_path = '' as $$
declare
  v_station bigint;
  v_recent  int;
  v_id      bigint;
begin
  select id into v_station from public.stations where token = p_token and active;
  if v_station is null then
    raise exception 'invalid_station';
  end if;

  if not exists (select 1 from public.budgets where dept = p_dept and active) then
    raise exception 'invalid_department';
  end if;

  -- Freno anti-abuso: maximo 20 pedidos por estacion cada 10 minutos
  select count(*) into v_recent from public.requests
   where station_id = v_station and created_at > now() - interval '10 minutes';
  if v_recent >= 20 then
    raise exception 'too_many_requests';
  end if;

  insert into public.requests (station_id, name, tool, job, dept, sup, msc, link, urg, notes)
  values (v_station, trim(p_name), trim(p_tool), nullif(trim(p_job), ''), p_dept, p_sup,
          nullif(regexp_replace(coalesce(p_msc, ''), '[^0-9]', '', 'g'), ''),
          nullif(trim(p_link), ''), p_urg, nullif(trim(p_notes), ''))
  returning id into v_id;
  return v_id;
end $$;
