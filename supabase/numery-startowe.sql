-- Numery startowe w wyzwaniu 4000 km (2026-12-07).
-- Cel: publicznie (strona trasalive.pl/pau2027 i lista obserwatorów w aplikacji) pokazujemy
-- tylko numer startowy i kilometry, bez nicku. Nick widzi wyłącznie organizator (ważny klucz).
-- Numer nadaje się automatycznie przy pierwszym zapisie postępu (1, 2, 3...), istniejący dostają numery
-- według kolejności dołączenia. Po rezygnacji wiersz jest usuwany, a ponowne dołączenie daje nowy numer.
-- Bez zmian w aplikacji: obserwatorzy zobaczą w miejscu nicku "Nr 7".

create sequence if not exists public.challenge_bib_seq;

alter table public.challenge_progress add column if not exists bib int;

-- Numery dla już zapisanych (kolejność: kto pierwszy dołączył / najstarsza aktualizacja).
with n as (
  select token_hash, row_number() over (order by updated_at, token_hash) as rn
  from public.challenge_progress where bib is null
)
update public.challenge_progress p
set bib = (select coalesce(max(bib), 0) from public.challenge_progress) + n.rn
from n where p.token_hash = n.token_hash;

select setval('public.challenge_bib_seq',
  greatest(coalesce((select max(bib) from public.challenge_progress), 0), 1),
  (select max(bib) is not null from public.challenge_progress));

alter table public.challenge_progress alter column bib set default nextval('public.challenge_bib_seq');
alter table public.challenge_progress alter column bib set not null;
do $$ begin
  alter table public.challenge_progress add constraint challenge_progress_bib_key unique (bib);
exception when duplicate_object or duplicate_table then null;
end $$;

-- Lista: organizator widzi nick + numer, wszyscy pozostali tylko "Nr X".
create or replace function public.list_challenge_progress(p_admin_key text default null)
returns jsonb language plpgsql stable security definer set search_path = public as $$
declare
  v_visible boolean;
  v_admin boolean := p_admin_key is not null and is_admin(p_admin_key);
  v_super boolean := v_admin and exists (select 1 from admin_keys
    where key_hash = encode(sha256(convert_to(p_admin_key, 'UTF8')), 'hex') and superadmin);
begin
  select observers_visible into v_visible from challenge_settings where id = 1;
  v_visible := coalesce(v_visible, false);
  return jsonb_build_object(
    'visible', v_visible, 'admin', v_admin, 'superadmin', v_super,
    'participants', case when v_visible or v_admin then coalesce((
      select jsonb_agg(jsonb_build_object(
               'nick', case when v_admin then nick || ' (Nr ' || bib || ')' else 'Nr ' || bib end,
               'bib', bib, 'start', start_date, 'km_bieg', km_bieg,
               'km_rower', km_rower, 'km_kajak', km_kajak, 'updated_at', updated_at)
             order by km_bieg + km_rower + km_kajak desc, updated_at)
      from challenge_progress), '[]'::jsonb) else '[]'::jsonb end);
end $$;

-- Uprawnienia bez zmian (funkcja ma tę samą sygnaturę), dla pewności:
revoke execute on function public.list_challenge_progress(text) from public;
grant execute on function public.list_challenge_progress(text) to anon;

-- Sprawdzenie (powinno pokazać numery bez nicków, jeśli lista jest włączona):
-- select public.list_challenge_progress(null);
