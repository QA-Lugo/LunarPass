begin;

drop policy if exists missions_admin_insert on public.missions;
drop policy if exists missions_admin_update on public.missions;
drop policy if exists missions_admin_delete on public.missions;
drop policy if exists reservations_admin_read on public.reservations;
drop policy if exists reservations_admin_delete on public.reservations;
drop policy if exists tickets_admin_read on public.tickets;

drop function if exists public.is_admin();

alter table public.admin_users rename to user_roles;
alter table public.user_roles add column role text not null default 'mission-control';
alter table public.user_roles alter column role drop default;
alter table public.user_roles drop constraint admin_users_pkey;
alter table public.user_roles rename constraint admin_users_user_id_fkey to user_roles_user_id_fkey;
alter table public.user_roles add constraint user_roles_pkey primary key (user_id, role);
alter table public.user_roles add constraint user_roles_role_check
  check (role ~ '^[a-z][a-z0-9-]*$');

create index user_roles_role_user_id_idx on public.user_roles (role, user_id);

create or replace function public.has_role(p_role text)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select exists (
    select 1
    from public.user_roles
    where user_id = (select auth.uid())
      and role = p_role
  );
$$;

revoke all on function public.has_role(text) from public;
grant execute on function public.has_role(text) to authenticated;

create policy missions_mission_control_insert
on public.missions for insert
to authenticated
with check ((select public.has_role('mission-control')));

create policy missions_mission_control_update
on public.missions for update
to authenticated
using ((select public.has_role('mission-control')))
with check ((select public.has_role('mission-control')));

create policy missions_mission_control_delete
on public.missions for delete
to authenticated
using ((select public.has_role('mission-control')));

revoke select, delete on public.reservations from authenticated;
revoke select on public.tickets from authenticated;
revoke all on public.user_roles from anon, authenticated;
grant select, insert, update, delete on public.user_roles to service_role;

commit;
