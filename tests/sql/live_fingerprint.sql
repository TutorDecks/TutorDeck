-- Schema fingerprint for the go-live rehearsal: one md5 per kind of object, plus an overall one. Compares the schema, NOT the data.
-- Used by tests/sql/live_rehearsal.sh before the pack and after the whole undo chain: the two must be identical.
with parts(kind, body) as (
  select 'columns', string_agg(format('%s.%s %s %s %s %s', table_name, column_name, data_type, coalesce(column_default,''), is_nullable, coalesce(character_maximum_length::text,'')), E'\n' order by table_name, column_name)
    from information_schema.columns where table_schema in ('public')
  union all select 'tables+rls', string_agg(format('%s %s %s', c.relname, c.relkind, c.relrowsecurity), E'\n' order by c.relname) from pg_class c where c.relnamespace = 'public'::regnamespace and c.relkind in ('r','v','m','S')
  union all select 'constraints', string_agg(format('%s %s %s', conrelid::regclass, conname, pg_get_constraintdef(oid)), E'\n' order by conrelid::regclass::text, conname) from pg_constraint where connamespace = 'public'::regnamespace
  union all select 'indexes', string_agg(indexdef, E'\n' order by indexname) from pg_indexes where schemaname = 'public'
  union all select 'policies', string_agg(format('%s %s %s %s %s %s', tablename, policyname, cmd, roles, coalesce(qual,''), coalesce(with_check,'')), E'\n' order by tablename, policyname) from pg_policies where schemaname = 'public'
  union all select 'triggers', string_agg(format('%s %s %s', tgrelid::regclass, tgname, pg_get_triggerdef(oid)), E'\n' order by tgrelid::regclass::text, tgname)
    from pg_trigger where not tgisinternal and (tgrelid::regclass::text like 'public.%' or tgrelid = 'auth.users'::regclass)
  union all select 'functions', string_agg(pg_get_functiondef(p.oid), E'\n' order by p.oid::regprocedure::text) from pg_proc p where p.pronamespace = 'public'::regnamespace and p.prokind = 'f'
  union all select 'function-grants', string_agg(format('%s %s', p.oid::regprocedure, coalesce((select string_agg(a.grantee::text || ':' || a.privilege_type, ',' order by a.grantee, a.privilege_type) from aclexplode(p.proacl) a), 'default')), E'\n' order by p.oid::regprocedure::text) from pg_proc p where p.pronamespace = 'public'::regnamespace   -- ACL entries are sorted: their ORDER is not a difference
  union all select 'table-grants', string_agg(format('%s %s %s', table_name, grantee, privilege_type), E'\n' order by table_name, grantee, privilege_type) from information_schema.role_table_grants where table_schema = 'public' and grantee in ('anon','authenticated','service_role')
  union all select 'column-grants', string_agg(format('%s.%s %s %s', table_name, column_name, grantee, privilege_type), E'\n' order by table_name, column_name, grantee, privilege_type) from information_schema.column_privileges where table_schema = 'public' and grantee in ('anon','authenticated')
  union all select 'sequences', string_agg(sequencename, E'\n' order by sequencename) from pg_sequences where schemaname = 'public'
  union all select 'types', string_agg(t.typname, E'\n' order by t.typname) from pg_type t where t.typnamespace = 'public'::regnamespace and t.typtype in ('e','d')
)
select kind || '|' || coalesce(md5(body), 'empty') from parts
union all select 'ALL|' || md5(string_agg(coalesce(body, ''), '#' order by kind)) from parts;
