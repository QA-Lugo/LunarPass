-- Allow missions to target the fourth lunar base, Selene.

alter table public.missions
  drop constraint if exists missions_base_id_check,
  add constraint missions_base_id_check
    check (base_id in ('alpha', 'orion', 'aurora', 'selene'));
