-- FM Physio — allow the 'admin' role on admin_users
-- Run once in the Supabase Dashboard SQL Editor (project qyvkseltcebgkojmmuno).
-- REQUIRED before inviting the clinic admin (Monique): the original
-- setup.sql created the role column with CHECK (role in ('owner','user')),
-- so an invite with role 'admin' fails loudly at the admin_users insert
-- until this runs. Nothing else changes — owner and user keep working.
--
-- The constraint name below is Postgres's auto-generated name for the
-- inline column CHECK (<table>_<column>_check). Confirm it first if the
-- editor complains the constraint does not exist:
--   select conname from pg_constraint
--   where conrelid = 'public.admin_users'::regclass and contype = 'c';

alter table public.admin_users drop constraint admin_users_role_check;
alter table public.admin_users add constraint admin_users_role_check check (role in ('owner','admin','user'));

-- Verify: expect ('owner','admin','user').
--   select conname, pg_get_constraintdef(oid) from pg_constraint
--   where conrelid = 'public.admin_users'::regclass and conname = 'admin_users_role_check';
