-- =====================================================================
-- ToolRequest - Etapa 2: base de datos en Supabase
-- Pegar completo en Supabase > SQL Editor > New query > Run
--
-- Idea general:
--   * Los trabajadores NO tienen cuenta. Entran escaneando el QR de su
--     estacion. El QR lleva un codigo secreto (token) de esa estacion.
--   * Con ese token solo pueden: crear pedidos y ver los pedidos de su
--     estacion. Nunca pueden poner costo ni aprobar.
--   * El supervisor entra con correo y contrasena. Solo el ve todos los
--     pedidos, pone costos, cambia estados y ve los codigos QR.
--   * RLS (Row Level Security) es el candado que hace cumplir esas reglas
--     dentro de la base de datos, no solo en la pantalla.
-- =====================================================================

-- ---------- Tablas ----------

-- Quienes son supervisores (se agregan a mano, ver paso final)
create table public.supervisors (
  user_id    uuid primary key references auth.users(id) on delete cascade,
  created_at timestamptz not null default now()
);

-- Una fila por estacion de trabajo. Cada una tiene su propio QR (token).
create table public.stations (
  id         bigint generated always as identity primary key,
  name       text not null check (char_length(name) between 1 and 60),
  dept       text not null check (dept in ('Welding','Machining','Assembly','Maintenance')),
  token      uuid not null unique default gen_random_uuid(),
  active     boolean not null default true,
  created_at timestamptz not null default now()
);

-- Presupuesto por departamento
create table public.budgets (
  dept  text primary key check (dept in ('Welding','Machining','Assembly','Maintenance')),
  total numeric(10,2) not null default 0 check (total >= 0)
);

-- Los pedidos de herramientas
create table public.requests (
  id         bigint generated always as identity primary key,
  created_at timestamptz not null default now(),
  updated_at timestamptz not null default now(),
  station_id bigint references public.stations(id) on delete set null,
  name       text not null check (char_length(name) between 1 and 80),
  tool       text not null check (char_length(tool) between 1 and 120),
  job        text check (char_length(job) <= 120),
  dept       text not null check (dept in ('Welding','Machining','Assembly','Maintenance')),
  sup        text not null check (sup in ('MSC','Amazon','Grainger')),
  msc        text check (msc ~ '^[0-9]{1,20}$'),
  link       text check (char_length(link) <= 1000),
  urg        text not null check (urg in ('Normal','Urgent','URGENT - WORK STOPPED')),
  notes      text check (char_length(notes) <= 500),
  status     text not null default 'Pending' check (status in ('Pending','Approved','Delivered')),
  cost       numeric(10,2) check (cost >= 0)
);
create index requests_station_idx on public.requests (station_id, created_at desc);

-- Guarda la hora de cada cambio
create function public.touch_updated_at() returns trigger
language plpgsql set search_path = '' as $$
begin
  new.updated_at := now();
  return new;
end $$;
create trigger requests_touch before update on public.requests
  for each row execute function public.touch_updated_at();

-- ---------- Quien es supervisor ----------

create function public.is_supervisor() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.supervisors where user_id = (select auth.uid()));
$$;

-- ---------- RLS: el candado ----------

alter table public.supervisors enable row level security;
alter table public.stations    enable row level security;
alter table public.budgets     enable row level security;
alter table public.requests    enable row level security;

create policy "supervisor sees own row" on public.supervisors
  for select to authenticated using (user_id = (select auth.uid()));

create policy "supervisors read requests" on public.requests
  for select to authenticated using ((select public.is_supervisor()));
create policy "supervisors update requests" on public.requests
  for update to authenticated
  using ((select public.is_supervisor())) with check ((select public.is_supervisor()));

create policy "supervisors read stations" on public.stations
  for select to authenticated using ((select public.is_supervisor()));
create policy "supervisors add stations" on public.stations
  for insert to authenticated with check ((select public.is_supervisor()));
create policy "supervisors update stations" on public.stations
  for update to authenticated
  using ((select public.is_supervisor())) with check ((select public.is_supervisor()));

create policy "supervisors read budgets" on public.budgets
  for select to authenticated using ((select public.is_supervisor()));

-- ---------- Permisos de la API (dados a mano, tabla por tabla) ----------
-- Los visitantes sin sesion (anon) no reciben acceso directo a ninguna tabla.
-- El supervisor solo puede cambiar estado y costo; nunca borrar pedidos.

grant select on public.supervisors to authenticated;
grant select on public.requests to authenticated;
grant update (status, cost) on public.requests to authenticated;
grant select on public.stations to authenticated;
grant insert (name, dept) on public.stations to authenticated;
grant update (name, active) on public.stations to authenticated;
grant select on public.budgets to authenticated;

-- ---------- Funciones para el trabajador (entra con el token del QR) ----------

-- Nombre y departamento de la estacion (para mostrarlo en pantalla)
create function public.station_info(p_token uuid)
returns table (name text, dept text)
language sql stable security definer set search_path = '' as $$
  select s.name, s.dept from public.stations s where s.token = p_token and s.active;
$$;

-- Crear un pedido. El costo y el estado NO se pueden mandar desde aqui.
create function public.create_request(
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

-- Los ultimos pedidos de esta estacion, con su estado (sin costos)
create function public.station_requests(p_token uuid)
returns table (id bigint, created_at timestamptz, name text, tool text, urg text, status text)
language sql stable security definer set search_path = '' as $$
  select r.id, r.created_at, r.name, r.tool, r.urg, r.status
    from public.requests r
    join public.stations s on s.id = r.station_id
   where s.token = p_token and s.active
   order by r.created_at desc
   limit 20;
$$;

revoke all on function public.is_supervisor()      from public;
revoke all on function public.station_info(uuid)   from public;
revoke all on function public.create_request(uuid, text, text, text, text, text, text, text, text, text) from public;
revoke all on function public.station_requests(uuid) from public;
revoke all on function public.touch_updated_at()   from public;

grant execute on function public.is_supervisor()      to authenticated;
grant execute on function public.station_info(uuid)   to anon, authenticated;
grant execute on function public.create_request(uuid, text, text, text, text, text, text, text, text, text) to anon, authenticated;
grant execute on function public.station_requests(uuid) to anon, authenticated;

-- ---------- Tiempo real: avisar al supervisor al instante ----------
alter publication supabase_realtime add table public.requests;

-- ---------- Datos iniciales ----------
insert into public.budgets (dept, total) values
  ('Welding', 5000), ('Machining', 4000), ('Assembly', 3000), ('Maintenance', 2500);

insert into public.stations (name, dept) values
  ('Welding 1', 'Welding'), ('Welding 2', 'Welding'), ('Machining 1', 'Machining');
