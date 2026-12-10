-- UX2 item 6: the audit log is NOT part of the centre data export (db/migration_ux2_export.sql). Runs after org_export_test.sql in the same throwaway database
-- (reuses its centre 'xa' and its owner), with ux2_export applied.
\set ON_ERROR_STOP on
set client_min_messages = notice;
\set oa '00000000-0000-0000-0000-00000000ef01'

select t.ok(not exists (select 1 from org_export_catalog() where tbl = 'audit_log' and mode = 'include'), 'the catalogue no longer includes the audit log');
select t.ok(exists (select 1 from org_export_catalog() where tbl = 'audit_log' and mode = 'exclude' and length(reason) > 30 and cols = array[]::text[]), 'the audit log is excluded WITH a reason');
select t.ok((select count(*) from org_export_catalog() where tbl = 'audit_log') = 1, 'listed exactly once');
select t.ok(not exists (select 1 from org_export_catalog() where mode = 'include' and cols::text ~ '(before|after)=@scrub'), 'nothing else carries the audit before/after copies either');

create function pg_temp.as_owner(p_sql text) returns jsonb language plpgsql as $$
declare r jsonb;
begin
  perform set_config('request.jwt.claims', json_build_object('sub', '00000000-0000-0000-0000-00000000ef01', 'role', 'authenticated')::text, false);
  perform set_config('role', 'authenticated', true);
  begin execute p_sql into r; exception when others then perform set_config('role', 'postgres', true); raise; end;
  perform set_config('role', 'postgres', true);
  return r;
end $$;
create temp table ux2s as select pg_temp.as_owner(format('select org_export_start(%L, false)', t.id('xa'))) j;
select t.ok(not exists (select 1 from ux2s, jsonb_array_elements(j->'tables') e where e->>'tbl' = 'audit_log'), 'a started export does not list the audit log');
select t.ok(exists (select 1 from ux2s, jsonb_array_elements(j->'tables') e where e->>'tbl' = 'lessons'), 'but still lists the other tables');
do $$
declare m text := 'allowed'; j bigint := (select (j->>'job')::bigint from ux2s);
begin
  begin perform pg_temp.as_owner(format('select org_export_page(%L, %s, ''audit_log'', null, 10)', t.id('xa'), j)); exception when others then m := sqlerrm; end;
  if m not like 'NOT_ALLOWED%' then raise exception 'FAIL: the audit log page was not refused (got %)', m; end if;
  raise notice 'PASS refused: the audit log is not a table the export serves (%)', m;
end $$;
select t.ok(exists (select 1 from audit_log where org_id = t.id('xa') and action = 'org_export_started'), 'the export still audits itself (the rows exist, they are just not in the file)');
