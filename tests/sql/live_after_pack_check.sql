-- App-level checks on the MIGRATED rehearsal database (tests/sql/live_rehearsal.sh), run as real tutors through row-level security.
-- Fixture tutors: aaaaaaaa-...-0001 (Aster, 6 students at scale 1), ...-0006 (Fern, exactly 5 students), ...-0003. Rolled back at the end.
begin;
set local role authenticated;
do $$
declare n int; m int; o uuid; before_n int;
begin
  perform set_config('request.jwt.claims', '{"sub":"aaaaaaaa-0000-0000-0000-000000000001"}', true);
  select count(*) into n from public.students; select count(*) into m from public.students where tutor_id = auth.uid();
  if n <> m or n = 0 then raise exception 'FAIL tutor 1 sees % students, owns %', n, m; end if;
  raise notice 'PASS tutor 1 sees exactly their own % students', n;
  select count(*) into n from public.lessons where tutor_id <> auth.uid(); if n <> 0 then raise exception 'FAIL tutor 1 sees other tutors lessons'; end if;
  select count(*) into n from public.invoices where tutor_id <> auth.uid(); if n <> 0 then raise exception 'FAIL tutor 1 sees other tutors invoices'; end if;
  raise notice 'PASS tutor 1 sees no other tutor''s lessons or invoices';
  select org_id into o from public.students where tutor_id = auth.uid() limit 1;
  if o is null or not public.org_can(o, 'manage_students') then raise exception 'FAIL tutor 1 is not the owner of their own organisation'; end if;
  raise notice 'PASS tutor 1 owns their solo organisation';
  -- an old page still writes with tutor_id only: org_row_guard fills org_id
  insert into public.students(tutor_id, name) values (auth.uid(), 'Rehearsal newcomer');
  if (select org_id from public.students where name = 'Rehearsal newcomer') is distinct from o then raise exception 'FAIL org_row_guard did not fill org_id'; end if;
  raise notice 'PASS a student added the old way lands in the tutor''s organisation';
  -- tutor 6 had exactly 5 students and is grandfathered: a 6th is allowed (solo free limit does not apply to existing tutors)
  perform set_config('request.jwt.claims', '{"sub":"aaaaaaaa-0000-0000-0000-000000000006"}', true);
  select count(*) into before_n from public.students;
  insert into public.students(tutor_id, name) values (auth.uid(), 'Sixth student');
  if (select count(*) from public.students) <> before_n + 1 then raise exception 'FAIL grandfathered tutor could not add a 6th student'; end if;
  raise notice 'PASS a grandfathered tutor with 5 students can add a 6th';
  -- another tutor cannot write into tutor 1's organisation
  begin
    insert into public.students(tutor_id, org_id, name) values (auth.uid(), o, 'Intruder');
    raise exception 'FAIL cross-organisation write was allowed';
  exception when others then
    if sqlerrm like 'FAIL%' then raise; end if;
    raise notice 'PASS cross-organisation write refused (%)', left(sqlerrm, 60);
  end;
  -- anonymous users cannot call the organisation helpers
  set local role anon;
  begin perform public.org_can(o, 'manage_students'); raise exception 'FAIL anon ran org_can';
  exception when insufficient_privilege then raise notice 'PASS anon cannot run org_can'; end;
end $$;
rollback;
