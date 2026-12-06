-- =====================================================================
-- ToolRequest - Cambio 3: notificaciones push a los supervisores
-- Pegar completo en Supabase > SQL Editor > New query > Run (una sola vez)
--
-- Como funciona:
--   1. Cada supervisor activa las notificaciones en su iPhone. Su telefono
--      queda guardado en "push_subscriptions".
--   2. Cuando entra un pedido nuevo, un trigger llama a la Edge Function
--      "notify-supervisors", que manda la notificacion a cada telefono.
--   3. Si algo falla con la notificacion, el pedido se guarda igual.
--
-- El codigo secreto del webhook NO esta aqui: vive en Supabase Vault
-- con el nombre "push_webhook_secret" (ver los pasos de instalacion).
-- =====================================================================

create extension if not exists pg_net with schema extensions;

-- ---------- Telefonos de supervisores que reciben notificaciones ----------
create table public.push_subscriptions (
  endpoint   text primary key check (endpoint like 'https://%' and char_length(endpoint) <= 1000),
  p256dh     text not null check (char_length(p256dh) between 40 and 200),
  auth       text not null check (char_length(auth) between 10 and 100),
  user_id    uuid not null references auth.users(id) on delete cascade,
  lang       text not null default 'en' check (lang in ('en','es','ht','fr')),
  created_at timestamptz not null default now()
);
-- Sin politicas: nadie la lee ni la escribe directo desde la pagina.
-- Solo las funciones de abajo la tocan.
alter table public.push_subscriptions enable row level security;

-- Guardar (o actualizar) el telefono del supervisor que tiene la sesion abierta
create function public.save_push_subscription(p_endpoint text, p_p256dh text, p_auth text, p_lang text)
returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not public.is_supervisor() then
    raise exception 'not_supervisor';
  end if;
  insert into public.push_subscriptions (endpoint, p256dh, auth, user_id, lang)
  values (p_endpoint, p_p256dh, p_auth, (select auth.uid()), coalesce(p_lang, 'en'))
  on conflict (endpoint) do update
    set p256dh = excluded.p256dh, auth = excluded.auth,
        user_id = excluded.user_id, lang = excluded.lang;
end $$;

-- Quitar este telefono (al cerrar sesion)
create function public.remove_push_subscription(p_endpoint text)
returns void
language sql security definer set search_path = '' as $$
  delete from public.push_subscriptions
   where endpoint = p_endpoint and user_id = (select auth.uid());
$$;

revoke all on function public.save_push_subscription(text, text, text, text) from public;
revoke all on function public.remove_push_subscription(text) from public;
grant execute on function public.save_push_subscription(text, text, text, text) to authenticated;
grant execute on function public.remove_push_subscription(text) to authenticated;

-- ---------- Trigger: avisar cuando entra un pedido ----------
create function public.notify_new_request() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  v_subs    jsonb;
  v_secret  text;
  v_station text;
begin
  select coalesce(jsonb_agg(jsonb_build_object(
           'endpoint', p.endpoint,
           'keys', jsonb_build_object('p256dh', p.p256dh, 'auth', p.auth),
           'lang', p.lang)), '[]'::jsonb)
    into v_subs
    from public.push_subscriptions p
    join public.supervisors s on s.user_id = p.user_id;
  if v_subs = '[]'::jsonb then
    return new;
  end if;

  select decrypted_secret into v_secret
    from vault.decrypted_secrets where name = 'push_webhook_secret' limit 1;
  if v_secret is null then
    return new;
  end if;

  select name into v_station from public.stations where id = new.station_id;

  perform net.http_post(
    url     := 'https://hsuepbzepkqsxfvzvuba.supabase.co/functions/v1/notify-supervisors',
    headers := jsonb_build_object('Content-Type', 'application/json', 'x-webhook-secret', v_secret),
    body    := jsonb_build_object(
                 'request', jsonb_build_object('id', new.id, 'tool', new.tool, 'name', new.name,
                                               'dept', new.dept, 'urg', new.urg, 'station', v_station),
                 'subscriptions', v_subs)
  );
  return new;
exception when others then
  -- Nunca bloquear el pedido de un trabajador porque fallo una notificacion
  return new;
end $$;
revoke all on function public.notify_new_request() from public;

create trigger requests_notify
  after insert on public.requests
  for each row execute function public.notify_new_request();
