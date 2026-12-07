-- Compatibility migration: this version may already exist in remote migration
-- histories. Admin creation now happens exclusively in supabase/seeds/users.sql.
-- Keeping the original grant is harmless and preserves migration continuity.
grant select, insert, update on table public.admin_users to service_role;
