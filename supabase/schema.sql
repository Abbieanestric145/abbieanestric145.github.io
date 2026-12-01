-- ===================================================================
-- Booking Platform — Supabase schema
-- Paste this whole file into: Supabase dashboard → SQL Editor → Run.
-- It is safe to run again (idempotent).
-- ===================================================================

-- ---------- Tables ----------
create table if not exists public.bookings (
  id          bigint generated always as identity primary key,
  code        text        not null unique,
  service     text        not null,
  day         date        not null,
  hour        smallint    not null check (hour between 0 and 23),
  name        text        not null,
  phone       text        not null,
  created_at  timestamptz not null default now(),
  unique (day, hour)
);

create table if not exists public.settings (
  key   text  primary key,
  value jsonb not null
);

-- Accounts allowed to use the Admin tab (a login alone is NOT enough).
create table if not exists public.admins (
  user_id uuid primary key references auth.users (id) on delete cascade
);

-- ---------- Lock the tables down (Row Level Security) ----------
alter table public.bookings enable row level security;
alter table public.settings enable row level security;
alter table public.admins   enable row level security;

revoke all on public.bookings, public.settings, public.admins from anon, authenticated;
grant select, delete on public.bookings to authenticated;

-- ---------- Helper: is the current user an admin? ----------
create or replace function public.is_admin()
returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from public.admins where user_id = auth.uid());
$$;

-- Admins can read and delete bookings directly. Nobody else can touch the table.
drop policy if exists "admin reads bookings"   on public.bookings;
drop policy if exists "admin deletes bookings" on public.bookings;
create policy "admin reads bookings"   on public.bookings for select to authenticated using (public.is_admin());
create policy "admin deletes bookings" on public.bookings for delete to authenticated using (public.is_admin());

-- ---------- Public functions (called by the website) ----------

-- Business settings (defaults merged with whatever the admin saved).
-- "tz" is the business time zone, used to decide what counts as "in the past".
create or replace function public.get_config()
returns jsonb
language sql stable security definer set search_path = public as $$
  select '{"name":"Booking Platform","services":["Consultation","Check-up","Follow-up"],"start":9,"end":17,"closed":[5],"days_ahead":14,"tz":"Africa/Algiers"}'::jsonb
         || coalesce((select s.value from public.settings s where s.key = 'config'), '{}'::jsonb);
$$;

-- Only the taken hours for a day: no names, no phone numbers.
create or replace function public.taken_slots(p_day date)
returns setof integer
language sql stable security definer set search_path = public as $$
  select b.hour::integer from public.bookings b where b.day = p_day;
$$;

-- Creates a booking after validating everything server-side.
create or replace function public.create_booking(
  p_service text, p_day date, p_hour integer, p_name text, p_phone text
)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  cfg      jsonb := public.get_config();
  loc      timestamp := now() at time zone (cfg ->> 'tz');
  today    date := loc::date;
  cur_hour integer := extract(hour from loc)::integer;
  v_name   text := coalesce(btrim(p_name), '');
  v_phone  text := regexp_replace(coalesce(p_phone, ''), '[[:space:]-]', '', 'g');
  v_code   text := substr(replace(gen_random_uuid()::text, '-', ''), 1, 10);
begin
  if p_day is null or p_hour is null then raise exception 'bad_date'; end if;
  if char_length(v_name) not between 2 and 60 then raise exception 'bad_name'; end if;
  if v_phone !~ '^\+?[0-9]{8,15}$' then raise exception 'bad_phone'; end if;
  if not coalesce(jsonb_exists(cfg -> 'services', p_service), false) then raise exception 'service_missing'; end if;

  if p_hour < (cfg ->> 'start')::int
     or p_hour >= (cfg ->> 'end')::int
     or (cfg -> 'closed') @> to_jsonb(extract(dow from p_day)::int) then
    raise exception 'outside_hours';
  end if;

  if p_day < today
     or (p_day = today and p_hour <= cur_hour)
     or p_day > today + (cfg ->> 'days_ahead')::int then
    raise exception 'cannot_book';
  end if;

  -- Basic anti-spam: at most 3 upcoming bookings per phone number.
  if (select count(*) from public.bookings b where b.phone = v_phone and b.day >= today) >= 3 then
    raise exception 'too_many';
  end if;

  begin
    insert into public.bookings (code, service, day, hour, name, phone)
    values (v_code, p_service, p_day, p_hour, v_name, v_phone);
  exception when unique_violation then
    raise exception 'slot_taken';
  end;

  return jsonb_build_object('code', v_code, 'service', p_service, 'day', p_day::text,
                            'hour', p_hour, 'name', v_name, 'phone', v_phone);
end;
$$;

-- Cancel with the booking code (the visitor's own code).
create or replace function public.cancel_booking(p_code text)
returns void
language plpgsql security definer set search_path = public as $$
begin
  delete from public.bookings where code = p_code;
  if not found then raise exception 'not_found'; end if;
end;
$$;

-- ---------- Admin-only function ----------
create or replace function public.admin_save_config(p_cfg jsonb)
returns jsonb
language plpgsql security definer set search_path = public as $$
declare
  merged jsonb;
begin
  if not public.is_admin() then raise exception 'unauthorized'; end if;
  merged := public.get_config() || coalesce(p_cfg, '{}'::jsonb);

  if jsonb_typeof(merged -> 'services') <> 'array'
     or jsonb_array_length(merged -> 'services') = 0
     or jsonb_typeof(merged -> 'closed') <> 'array'
     or jsonb_array_length(merged -> 'closed') >= 7
     or not ((merged ->> 'days_ahead')::int between 1 and 90) then
    raise exception 'bad_config';
  end if;

  if not ((merged ->> 'start')::int between 0 and 23)
     or not ((merged ->> 'end')::int between 1 and 24)
     or (merged ->> 'start')::int >= (merged ->> 'end')::int then
    raise exception 'bad_hours';
  end if;

  insert into public.settings (key, value) values ('config', merged)
  on conflict (key) do update set value = excluded.value;
  return merged;
end;
$$;

-- ---------- Permissions for the website ----------
grant execute on function public.is_admin()                                           to anon, authenticated;
grant execute on function public.get_config()                                         to anon, authenticated;
grant execute on function public.taken_slots(date)                                    to anon, authenticated;
grant execute on function public.create_booking(text, date, integer, text, text)      to anon, authenticated;
grant execute on function public.cancel_booking(text)                                 to anon, authenticated;
grant execute on function public.admin_save_config(jsonb)                             to authenticated;

-- ===================================================================
-- LAST STEP (run separately, after creating your admin user in
-- Authentication → Users → Add user). Replace the e-mail:
--
--   insert into public.admins (user_id)
--   select id from auth.users where email = 'you@example.com'
--   on conflict do nothing;
-- ===================================================================
