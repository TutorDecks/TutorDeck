-- =====================================================================================================
-- REV1 undo: removes the one function db/migration_rev1_revenue.sql added (centre_revenue). It changes no row and no other function. Safe to run twice.
-- =====================================================================================================
drop function if exists public.centre_revenue(uuid, date);
