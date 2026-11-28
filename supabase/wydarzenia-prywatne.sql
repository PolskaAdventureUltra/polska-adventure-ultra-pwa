-- Prywatne wydarzenia uczestników (2026-11-28).
-- Każdy użytkownik może utworzyć wydarzenie widoczne tylko dla siebie i osób, którym przekaże kod
-- (SMS, e-mail). Kod wymyśla twórca (8-30 znaków: litery A-Z, cyfry, myślnik; wielkość liter
-- i spacje bez znaczenia). W bazie tylko hash kodu i hash losowego tokenu twórcy z telefonu.
-- Prywatne wydarzenia NIE trafiają do publicznej listy (także w starszych wersjach aplikacji).
-- Wydarzenia organizatorów (klucz organizatora) działają jak dotąd.
-- Skrypt można uruchamiać wielokrotnie. Te same zmiany są na końcu schema.sql.

alter table public.events add column if not exists owner_token_hash text;
alter table public.events add column if not exists access_code_hash text;
create unique index if not exists events_access_code_uidx
  on public.events (access_code_hash) where access_code_hash is not null;

-- Licznik prób (tworzenie / wpisanie kodu) - ogranicza zgadywanie kodów. Bez żadnych danych osobowych.
create table if not exists public.private_event_attempts (
  created_at timestamptz not null default now()
);
create index if not exists private_event_attempts_created_idx on public.private_event_attempts (created_at);
alter table public.private_event_attempts enable row level security;
revoke all on public.private_event_attempts from anon, authenticated;

-- Kod: bez spacji, wielkie litery. Hash liczony z postaci znormalizowanej.
create or replace function public.pau_norm_code(p_code text)
returns text language sql immutable as $$
  select upper(regexp_replace(coalesce(p_code, ''), '\s', '', 'g'));
$$;

create or replace function public.pau_hash(p_text text)
returns text language sql immutable as $$
  select encode(sha256(convert_to(p_text, 'UTF8')), 'hex');
$$;

-- Max 30 prób na minutę łącznie (dla wszystkich); stare wpisy kasowane po godzinie.
create or replace function public.pau_private_attempt()
returns void language plpgsql security definer set search_path = public as $$
begin
  delete from private_event_attempts where created_at < now() - interval '1 hour';
  if (select count(*) from private_event_attempts where created_at > now() - interval '1 minute') >= 30 then
    raise exception 'rate limit';
  end if;
  insert into private_event_attempts default values;
end $$;

create or replace function public.create_private_event(
  p_token text, p_code text, p_title text, p_disc text, p_starts_at timestamptz, p_place text,
  p_lat double precision, p_lon double precision, p_description text, p_link text
) returns uuid language plpgsql security definer set search_path = public as $$
declare
  v_code text := pau_norm_code(p_code);
  new_id uuid;
begin
  if p_token is null or char_length(p_token) < 32 then
    raise exception 'invalid token';
  end if;
  if v_code !~ '^[A-Z0-9-]{8,30}$' then
    raise exception 'invalid code';
  end if;
  if p_starts_at is null or p_starts_at < now() - interval '1 hour' or p_starts_at > now() + interval '400 days' then
    raise exception 'invalid date';
  end if;
  perform pau_private_attempt();
  if (select count(*) from events where owner_token_hash = pau_hash(p_token)
      and starts_at > now() - interval '7 days') >= 10 then
    raise exception 'too many events';
  end if;
  -- Retencja jak przy wydarzeniach organizatorów: znikają 30 dni po terminie.
  delete from events where starts_at < now() - interval '30 days';
  if exists (select 1 from events where access_code_hash = pau_hash(v_code)) then
    raise exception 'code taken';
  end if;
  begin
    insert into events (title, disc, starts_at, place, lat, lon, description, link, owner_token_hash, access_code_hash)
    values (trim(p_title), p_disc, p_starts_at, trim(p_place), p_lat, p_lon,
            coalesce(trim(p_description), ''), nullif(trim(p_link), ''), pau_hash(p_token), pau_hash(v_code))
    returning id into new_id;
  exception when unique_violation then
    raise exception 'code taken';
  end;
  return new_id;
end $$;

-- Wpisanie kodu: zwraca wydarzenie (nadchodzące albo zakończone w ostatnich 7 dniach) albo nic.
create or replace function public.find_private_event(p_code text)
returns table (id uuid, title text, starts_at timestamptz)
language plpgsql security definer set search_path = public as $$
begin
  perform pau_private_attempt();
  return query
    select e.id, e.title, e.starts_at from events e
    where e.access_code_hash = pau_hash(pau_norm_code(p_code))
      and e.starts_at > now() - interval '7 days';
end $$;

-- Prywatne wydarzenia tego telefonu: p_items = [{"id": "...", "code": "..."}] (para id + kod, max 30)
-- oraz wydarzenia utworzone tokenem p_token. Zgadywanie niemożliwe: trzeba znać i id, i kod.
create or replace function public.list_private_events(p_items jsonb, p_token text default null)
returns table (id uuid, title text, disc text, starts_at timestamptz, place text,
               lat double precision, lon double precision, description text, link text,
               participants bigint, completed bigint, is_owner boolean)
language sql stable security definer set search_path = public as $$
  with items as (
    select case when (x ->> 'id') ~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
                then (x ->> 'id')::uuid end as id,
           pau_hash(pau_norm_code(x ->> 'code')) as code_hash
    from jsonb_array_elements(case when jsonb_typeof(p_items) = 'array' then p_items else '[]'::jsonb end)
         with ordinality as a(x, n)
    where a.n <= 30 and jsonb_typeof(x) = 'object'
      and (x ->> 'id') ~ '^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$'
  )
  select e.id, e.title, e.disc, e.starts_at, e.place, e.lat, e.lon, e.description, e.link,
         (select count(*) from event_participants p where p.event_id = e.id),
         (select count(*) from event_completions c where c.event_id = e.id),
         (p_token is not null and char_length(p_token) >= 32 and e.owner_token_hash = pau_hash(p_token))
  from events e
  where e.access_code_hash is not null
    and e.starts_at > now() - interval '7 days'
    and (exists (select 1 from items i where i.id = e.id and i.code_hash = e.access_code_hash)
         or (p_token is not null and char_length(p_token) >= 32 and e.owner_token_hash = pau_hash(p_token)))
  order by e.starts_at
  limit 60;
$$;

-- Usunięcie przez twórcę (zna token).
create or replace function public.delete_private_event(p_id uuid, p_token text)
returns boolean language plpgsql security definer set search_path = public as $$
begin
  if p_token is null or char_length(p_token) < 32 then
    raise exception 'invalid token';
  end if;
  delete from events where id = p_id and owner_token_hash is not null and owner_token_hash = pau_hash(p_token);
  return found;
end $$;

-- Publiczne listy (także dla starszych wersji aplikacji): bez wydarzeń prywatnych.
create or replace function public.list_events()
returns table (id uuid, title text, disc text, starts_at timestamptz, place text,
               lat double precision, lon double precision, description text, link text,
               participants bigint)
language sql stable security definer set search_path = public as $$
  select e.id, e.title, e.disc, e.starts_at, e.place, e.lat, e.lon, e.description, e.link,
         (select count(*) from event_participants p where p.event_id = e.id)
  from events e
  where e.starts_at > now() - interval '12 hours' and not pau_event_is_test(e.created_by)
    and e.access_code_hash is null
  order by e.starts_at
  limit 100;
$$;

create or replace function public.list_events_v2()
returns table (id uuid, title text, disc text, starts_at timestamptz, place text,
               lat double precision, lon double precision, description text, link text,
               participants bigint, completed bigint)
language sql stable security definer set search_path = public as $$
  select e.id, e.title, e.disc, e.starts_at, e.place, e.lat, e.lon, e.description, e.link,
         (select count(*) from event_participants p where p.event_id = e.id),
         (select count(*) from event_completions c where c.event_id = e.id)
  from events e
  where e.starts_at > now() - interval '7 days' and not pau_event_is_test(e.created_by)
    and e.access_code_hash is null
  order by e.starts_at
  limit 100;
$$;

create or replace function public.list_events_v3(p_admin_key text default null)
returns table (id uuid, title text, disc text, starts_at timestamptz, place text,
               lat double precision, lon double precision, description text, link text,
               participants bigint, completed bigint, is_test boolean)
language sql stable security definer set search_path = public as $$
  select e.id, e.title, e.disc, e.starts_at, e.place, e.lat, e.lon, e.description, e.link,
         (select count(*) from event_participants p where p.event_id = e.id),
         (select count(*) from event_completions c where c.event_id = e.id),
         pau_event_is_test(e.created_by)
  from events e
  where e.starts_at > now() - interval '7 days'
    and e.access_code_hash is null
    and (not pau_event_is_test(e.created_by) or (p_admin_key is not null and is_admin(p_admin_key)))
  order by e.starts_at
  limit 100;
$$;

revoke execute on function public.pau_norm_code(text) from public, anon, authenticated;
revoke execute on function public.pau_hash(text) from public, anon, authenticated;
revoke execute on function public.pau_private_attempt() from public, anon, authenticated;
revoke execute on function public.create_private_event(text, text, text, text, timestamptz, text, double precision, double precision, text, text) from public;
revoke execute on function public.find_private_event(text) from public;
revoke execute on function public.list_private_events(jsonb, text) from public;
revoke execute on function public.delete_private_event(uuid, text) from public;
grant execute on function public.create_private_event(text, text, text, text, timestamptz, text, double precision, double precision, text, text) to anon;
grant execute on function public.find_private_event(text) to anon;
grant execute on function public.list_private_events(jsonb, text) to anon;
grant execute on function public.delete_private_event(uuid, text) to anon;
