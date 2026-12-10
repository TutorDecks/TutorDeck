-- Undo of migration_owner_revenue.sql: drops the one function it added. Safe to run twice.
drop function if exists public.centre_owner_revenue(uuid, date);
