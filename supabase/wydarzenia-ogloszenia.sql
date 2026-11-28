-- Ogłoszenia wydarzeń (2026-11-28): superadmin może „ogłosić wszystkim” publiczne wydarzenie.
-- Każdy użytkownik zobaczy wtedy w aplikacji pasek z zaproszeniem i kropkę na zakładce Aktywność
-- (w aplikacji ze sklepu także powiadomienie, gdy aplikacja działa). Bez żadnych danych użytkowników.
-- Ogłosić można tylko wydarzenie publiczne (nie prywatne, nie testowe), które jeszcze się nie zaczęło.
-- Skrypt można uruchamiać wielokrotnie. Te same zmiany są na końcu schema.sql.

alter table public.events add column if not exists announced_at timestamptz;

-- p_on = false cofa ogłoszenie. Zwraca true, gdy się udało.
create or replace function public.admin_announce_event(p_admin_key text, p_id uuid, p_on boolean default true)
returns boolean language plpgsql security definer set search_path = public as $$
begin
  if not pau_is_superadmin(p_admin_key) then
    raise exception 'not authorized';
  end if;
  update events
  set announced_at = case when coalesce(p_on, true) then now() else null end
  where id = p_id and access_code_hash is null and not pau_event_is_test(created_by)
    and (not coalesce(p_on, true) or starts_at > now());
  return found;
end $$;

-- Aktualne ogłoszenia (wydarzenie jeszcze się nie zaczęło), najnowsze najpierw.
create or replace function public.list_event_announcements()
returns table (id uuid, title text, disc text, starts_at timestamptz, place text, announced_at timestamptz)
language sql stable security definer set search_path = public as $$
  select e.id, e.title, e.disc, e.starts_at, e.place, e.announced_at
  from events e
  where e.announced_at is not null and e.access_code_hash is null
    and not pau_event_is_test(e.created_by) and e.starts_at > now()
  order by e.announced_at desc
  limit 5;
$$;

revoke execute on function public.admin_announce_event(text, uuid, boolean) from public;
revoke execute on function public.list_event_announcements() from public;
grant execute on function public.admin_announce_event(text, uuid, boolean) to anon;
grant execute on function public.list_event_announcements() to anon;
