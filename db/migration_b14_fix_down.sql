-- Undo of B14-FIX: hands every replaced function back exactly as b13_fix / b8_fix / family_tools left it, and drops the two functions this migration added. Safe to run twice.
create or replace function public.tutor_slot_change_do(p_slot uuid, p_from date, p_weekday int, p_start time, p_end time, p_reason text, p_in_notice boolean default false) returns jsonb
language plpgsql security definer set search_path = public as $$
-- B13-FIX: also says WHICH lessons stay (up to 5: date, start, why)
declare cx jsonb := public.tutor_slot_ctx(p_slot, p_from, false, coalesce(p_in_notice, false)); org uuid := (cx->>'org')::uuid; mem uuid := (cx->>'mem')::uuid; tz text := cx->>'tz';
        today date := (cx->>'today')::date; eff date := (cx->>'eff')::date; sl recurring_slots; st students; why text := nullif(trim(coalesce(p_reason, '')), ''); mins int;
        clash text; hol text; new_id uuid; x lessons; ids uuid[]; mv uuid[] := '{}'; wk date; tgt date; before_j jsonb := '[]'::jsonb; after_j jsonb := '[]'::jsonb; kept int := 0; kept_j jsonb; amt numeric;
begin
  perform pg_advisory_xact_lock(hashtextextended('tutor_own:' || mem::text, 0));
  perform pg_advisory_xact_lock(hashtextextended('staff_generate_lessons:' || org::text, 0));         -- the generator's lock: a change and a "Create lessons" never interleave
  select * into sl from recurring_slots where id = p_slot for update;
  if not found or not sl.active then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  if sl.stopped_from is not null and sl.stopped_from <= eff then raise exception 'SLOT_STOPPED: this weekly slot stops before that day' using errcode = 'P0001'; end if;
  perform public.tutor_own_limit_check(org, cx->'gate');
  if why is not null and length(why) > 300 then raise exception 'TOO_LONG: keep the reason under 300 characters' using errcode = 'P0001'; end if;
  if p_weekday is null or p_weekday < 0 or p_weekday > 6 then raise exception 'BAD_SLOT: pick a day of the week' using errcode = 'P0001'; end if;
  if p_start is null or p_end is null then raise exception 'BAD_TIME: give a start and an end time' using errcode = 'P0001'; end if;
  mins := (extract(epoch from (p_end - p_start)) / 60)::int;
  if mins <= 0 then raise exception 'BAD_TIME: the lesson must end after it starts' using errcode = 'P0001'; end if;
  if mins < 15 or mins > 480 then raise exception 'BAD_TIME: a lesson lasts 15 minutes to 8 hours' using errcode = 'P0001'; end if;
  if p_weekday = sl.weekday and p_start = sl.start_time and p_end = sl.end_time then
    raise exception 'NO_CHANGE: the weekly slot is already at that day and time' using errcode = 'P0001'; end if;
  select * into st from students where id = sl.student_id and org_id = org;
  if st.end_date is not null and eff > st.end_date then raise exception 'STUDENT_ENDED: %''s lessons have ended', st.name using errcode = 'P0001'; end if;
  select s.name into clash from recurring_slots y join students s on s.id = y.student_id and s.org_id = y.org_id
   where y.org_id = org and y.active and y.id <> p_slot and (y.stopped_from is null or y.stopped_from > eff) and y.student_id = sl.student_id
     and y.weekday = p_weekday and y.start_time < p_end and y.end_time > p_start limit 1;
  if clash is not null then raise exception 'SLOT_CLASH: % already has a weekly lesson at that time', clash using errcode = 'P0001'; end if;
  select s.name into clash from recurring_slots y join students s on s.id = y.student_id and s.org_id = y.org_id
   where y.org_id = org and y.active and y.id <> p_slot and (y.stopped_from is null or y.stopped_from > eff) and y.taught_by = mem
     and y.weekday = p_weekday and y.start_time < p_end and y.end_time > p_start order by y.start_time, y.id limit 1;
  if clash is not null then raise exception 'TUTOR_CLASH: you already teach % at that time every week. Pick another time', clash using errcode = 'P0001'; end if;

  -- the lessons that move: this tutor's own, from p_from, still to come, nobody has marked / paid / invoiced / cancelled them
  select coalesce(array_agg(l.id order by l.lesson_date, l.id), '{}') into ids from lessons l
   where l.org_id = org and l.slot_id = p_slot and l.taught_by = mem and l.lesson_date >= eff and coalesce(l.slot_date, l.lesson_date) >= eff
     and ((l.lesson_date + l.start_time) at time zone tz) > now() and public.lesson_change_blocker(l.id) is null;
  perform 1 from lessons y where y.id = any(ids) order by y.id for update;
  for x in select * from lessons y where y.id = any(ids) order by y.lesson_date, y.id loop
    wk := coalesce(x.slot_date, x.lesson_date); wk := wk - (extract(isodow from wk)::int - 1);          -- the Monday of the week this lesson belongs to
    tgt := wk + p_weekday;
    if tgt < eff then continue; end if;                                                                   -- its new day would fall before the change starts: it stays where it is
    if ((tgt + p_start) at time zone tz) <= now() then raise exception 'BAD_DATE: the new time for % has already passed. Start the change from a later day', to_char(tgt, 'Dy DD Mon') using errcode = 'P0001'; end if;
    select h.name into hol from holidays h where h.org_id = org and h.branch_id is null and tgt between h.starts_on and h.ends_on order by h.starts_on, h.name limit 1;
    if hol is not null then raise exception 'HOLIDAY: % is a holiday at this centre (%). Start the change from a later day', hol, to_char(tgt, 'Dy DD Mon') using errcode = 'P0001'; end if;
    select s.name into clash from lessons y join students s on s.id = y.student_id and s.org_id = y.org_id
     where y.org_id = org and y.taught_by = mem and not (y.id = any(ids)) and y.status <> 'cancelled' and y.lesson_date = tgt and y.start_time < p_end and y.end_time > p_start order by y.start_time, y.id limit 1;
    if clash is not null then raise exception 'CLASH: you already teach % at that time on %. Start the change from a later day', clash, to_char(tgt, 'Dy DD Mon') using errcode = 'P0001'; end if;
    if exists (select 1 from lessons y where y.org_id = org and y.student_id = x.student_id and not (y.id = any(ids)) and y.status <> 'cancelled' and y.lesson_date = tgt and y.start_time < p_end and y.end_time > p_start) then
      raise exception 'ALREADY_THERE: % already has a lesson at that time on %. Start the change from a later day', st.name, to_char(tgt, 'Dy DD Mon') using errcode = 'P0001'; end if;
  end loop;

  -- all clear: the old slot stops on p_from, the new one starts on it
  update recurring_slots set stopped_from = eff, active = (eff > today) where id = p_slot;      -- not flagged: staff see the NEW slot (and the moved lessons) in the Tutor changes list
  insert into recurring_slots(tutor_id, org_id, student_id, weekday, start_time, end_time, subject, rate, level, split, active, taught_by, price_pending, created_by_tutor,
                              starts_on, stopped_from, changed_by_tutor_at, changed_by_tutor, changed_by_tutor_what, changed_by_tutor_reason)
  values (sl.tutor_id, org, sl.student_id, p_weekday, p_start, p_end, sl.subject, sl.rate, sl.level, sl.split, true, mem, sl.price_pending, sl.created_by_tutor,
          eff, sl.stopped_from, now(), mem, 'changed', why)
  returning id into new_id;
  for x in select * from lessons y where y.id = any(ids) order by y.lesson_date, y.id loop
    wk := coalesce(x.slot_date, x.lesson_date); wk := wk - (extract(isodow from wk)::int - 1); tgt := wk + p_weekday;
    if tgt < eff then kept := kept + 1; continue; end if;
    amt := case when (p_end - p_start) <> (x.end_time - x.start_time)
                then round(round(x.rate * (extract(epoch from (p_end - p_start)) / 3600)::numeric, 2) / greatest(coalesce(x.split, 1), 1), 2) else x.amount end;
    before_j := before_j || jsonb_build_object('lesson_id', x.id, 'lesson_date', x.lesson_date, 'start_time', x.start_time, 'end_time', x.end_time, 'postponed', x.postponed, 'status', x.status);
    update lessons set lesson_date = tgt, slot_date = tgt, start_time = p_start, end_time = p_end, slot_id = new_id, postponed = false, amount = amt,
           changed_by_tutor_at = now(), changed_by_tutor = mem, changed_by_tutor_what = 'moved', changed_by_tutor_reason = coalesce(why, 'Weekly slot changed'),
           changed_from_date = x.lesson_date, changed_from_start = x.start_time
     where id = x.id;
    mv := mv || x.id;
  end loop;
  select coalesce(jsonb_agg(jsonb_build_object('lesson_id', y.id, 'lesson_date', y.lesson_date, 'start_time', y.start_time, 'end_time', y.end_time, 'postponed', y.postponed, 'status', y.status) order by y.lesson_date, y.id), '[]'::jsonb)
    into after_j from lessons y where y.id = any(mv);
  select count(*) into kept from lessons l where l.org_id = org and l.slot_id = p_slot and l.lesson_date >= eff and l.status <> 'cancelled';      -- still on the old slot: marked, paid, invoiced, started, or not this tutor's
  select coalesce(jsonb_agg(jsonb_build_object('date', k.lesson_date, 'start', k.start_time, 'why', k.why) order by k.lesson_date, k.start_time), '[]'::jsonb) into kept_j
    from (select l.lesson_date, l.start_time,
                 case lower(coalesce(public.lesson_change_blocker(l.id), '')) when 'marked' then 'marked' when 'paid' then 'paid' when 'invoiced' then 'invoiced'
                      else case when ((l.lesson_date + l.start_time) at time zone tz) <= now() then 'started' else 'other' end end as why
            from lessons l where l.org_id = org and l.slot_id = p_slot and l.lesson_date >= eff and l.status <> 'cancelled' order by l.lesson_date, l.start_time limit 5) k;
  insert into audit_log(org_id, actor, action, table_name, row_id, before, after)
  values (org, auth.uid(), 'tutor_slot_change', 'recurring_slots', p_slot::text,
          jsonb_build_object('lessons', before_j, 'weekday', sl.weekday, 'start', sl.start_time, 'end', sl.end_time),
          jsonb_build_object('lessons', after_j, 'reason', why, 'what', 'moved', 'via_slot', true, 'new_slot_id', new_id, 'from', eff, 'weekday', p_weekday, 'start', p_start, 'end', p_end,
                             'student_id', sl.student_id, 'lessons_kept', kept, 'in_notice', coalesce(p_in_notice, false)));
  return jsonb_build_object('slot_id', new_id, 'old_slot_id', p_slot, 'from', eff, 'lessons_moved', array_length(mv, 1), 'lessons_kept', kept, 'kept_list', kept_j, 'awaiting_centre', sl.price_pending);
end $$;

create or replace function public.tutor_slot_stop_do(p_slot uuid, p_from date, p_reason text, p_in_notice boolean default false) returns jsonb
language plpgsql security definer set search_path = public as $$
-- B13-FIX: also says WHICH lessons stay (up to 5: date, start, why)
declare cx jsonb := public.tutor_slot_ctx(p_slot, p_from, true, coalesce(p_in_notice, false)); org uuid := (cx->>'org')::uuid; mem uuid := (cx->>'mem')::uuid; tz text := cx->>'tz';
        today date := (cx->>'today')::date; eff date := (cx->>'eff')::date; sl recurring_slots; why text := nullif(trim(coalesce(p_reason, '')), ''); ids uuid[]; x lessons;
        before_j jsonb := '[]'::jsonb; after_j jsonb := '[]'::jsonb; kept int; kept_j jsonb;
begin
  perform pg_advisory_xact_lock(hashtextextended('tutor_own:' || mem::text, 0));
  perform pg_advisory_xact_lock(hashtextextended('staff_generate_lessons:' || org::text, 0));
  select * into sl from recurring_slots where id = p_slot for update;
  if not found or not sl.active then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  if why is not null and length(why) > 300 then raise exception 'TOO_LONG: keep the reason under 300 characters' using errcode = 'P0001'; end if;
  if sl.stopped_from is not null and sl.stopped_from <= eff then return jsonb_build_object('stopped', 0, 'stop_from', sl.stopped_from, 'lessons_cancelled', 0, 'lessons_kept', 0); end if;
  perform public.tutor_own_limit_check(org, cx->'gate');
  select coalesce(array_agg(l.id order by l.lesson_date, l.id), '{}') into ids from lessons l
   where l.org_id = org and l.slot_id = p_slot and l.taught_by = mem and l.lesson_date >= eff and coalesce(l.slot_date, l.lesson_date) >= eff
     and ((l.lesson_date + l.start_time) at time zone tz) > now() and public.lesson_change_blocker(l.id) is null;
  perform 1 from lessons y where y.id = any(ids) order by y.id for update;
  update recurring_slots set stopped_from = eff, active = (eff > today), changed_by_tutor_at = now(), changed_by_tutor = mem, changed_by_tutor_what = 'stopped', changed_by_tutor_reason = why
   where id = p_slot;
  for x in select * from lessons y where y.id = any(ids) order by y.lesson_date, y.id loop
    before_j := before_j || jsonb_build_object('lesson_id', x.id, 'lesson_date', x.lesson_date, 'start_time', x.start_time, 'end_time', x.end_time, 'postponed', x.postponed, 'status', x.status);
    update lessons set status = 'cancelled', compensation = 0, changed_by_tutor_at = now(), changed_by_tutor = mem, changed_by_tutor_what = 'cancelled',
           changed_by_tutor_reason = coalesce(why, 'Weekly slot stopped'), changed_from_date = x.lesson_date, changed_from_start = x.start_time
     where id = x.id;
  end loop;
  select coalesce(jsonb_agg(jsonb_build_object('lesson_id', y.id, 'lesson_date', y.lesson_date, 'start_time', y.start_time, 'end_time', y.end_time, 'postponed', y.postponed, 'status', y.status) order by y.lesson_date, y.id), '[]'::jsonb)
    into after_j from lessons y where y.id = any(ids);
  select count(*) into kept from lessons l where l.org_id = org and l.slot_id = p_slot and l.lesson_date >= eff and l.status <> 'cancelled';
  select coalesce(jsonb_agg(jsonb_build_object('date', k.lesson_date, 'start', k.start_time, 'why', k.why) order by k.lesson_date, k.start_time), '[]'::jsonb) into kept_j
    from (select l.lesson_date, l.start_time,
                 case lower(coalesce(public.lesson_change_blocker(l.id), '')) when 'marked' then 'marked' when 'paid' then 'paid' when 'invoiced' then 'invoiced'
                      else case when ((l.lesson_date + l.start_time) at time zone tz) <= now() then 'started' else 'other' end end as why
            from lessons l where l.org_id = org and l.slot_id = p_slot and l.lesson_date >= eff and l.status <> 'cancelled' order by l.lesson_date, l.start_time limit 5) k;
  insert into audit_log(org_id, actor, action, table_name, row_id, before, after)
  values (org, auth.uid(), 'tutor_slot_stop', 'recurring_slots', p_slot::text,
          jsonb_build_object('lessons', before_j, 'weekday', sl.weekday, 'start', sl.start_time, 'end', sl.end_time),
          jsonb_build_object('lessons', after_j, 'reason', why, 'what', 'cancelled', 'via_slot', true, 'from', eff, 'student_id', sl.student_id, 'lessons_kept', kept, 'in_notice', coalesce(p_in_notice, false)));
  return jsonb_build_object('stopped', 1, 'stop_from', eff, 'lessons_cancelled', coalesce(array_length(ids, 1), 0), 'lessons_kept', kept, 'kept_list', kept_j);
end $$;

create or replace function public.centre_deposit_status(p_org uuid, p_student uuid default null) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare today date := centre_deposit_gate(p_org, 'view'); res jsonb;
begin
  with led as (
    select l.student_id, coalesce(sum(l.cents) filter (where l.kind <> 'waived'), 0)::bigint as held,
           coalesce(sum(l.cents) filter (where l.kind = 'waived'), 0)::bigint as waived,
           coalesce(sum(l.cents) filter (where l.kind <> 'waived' and l.taxable), 0)::bigint as taxable_held,
           coalesce(-sum(l.cents) filter (where l.kind = 'refunded'), 0)::bigint as refunded,
           coalesce(-sum(l.cents) filter (where l.kind in ('applied', 'forfeited', 'transferred_out')), 0)::bigint as used
      from centre_deposit_ledger l where l.org_id = p_org group by l.student_id
  ), q as (
    select d.id as deposit_id, d.student_id, st.name, h.name as household_name, d.household_id, d.source, d.mode, d.percent_bp, d.first_month_cents,
           d.required_cents, coalesce(i.total_cents, d.required_cents) as due, d.taxable, d.period_start, i.id as invoice_id, i.number_text, i.status as istatus, i.issue_date, i.due_date,
           coalesce((select sum(c.total_cents) from centre_invoices c where c.credits_invoice_id = i.id and c.status = 'issued'), 0)::bigint as credited,
           coalesce(led.held, 0) as held, coalesce(led.waived, 0) as waived, coalesce(led.taxable_held, 0) as taxable_held,
           coalesce(led.refunded, 0) as refunded, coalesce(led.used, 0) as used
      from centre_deposits d
      join students st on st.id = d.student_id and st.org_id = d.org_id
      left join households h on h.id = d.household_id and h.org_id = d.org_id
      left join centre_invoices i on i.id = d.invoice_id and i.org_id = d.org_id
      left join led on led.student_id = d.student_id
     where d.org_id = p_org and (p_student is null or d.student_id = p_student)
  ), r as (
    select q.*, case when q.waived > 0 then 'waived' when q.istatus = 'draft' then 'draft' when q.held >= q.due - q.credited then 'held'
                     when q.held > 0 then 'part_paid'
                     when q.refunded > 0 then 'refunded' when q.used > 0 then 'settled'      -- B8-FIX F5: money that came back is not "to collect"
                     when q.istatus = 'void' then 'discarded' else 'unpaid' end as state,   -- B8-FIX F4: a discarded draft says so (it was shown as "Invoice not issued yet")
           case when q.waived > 0 or q.istatus in ('draft', 'void') or q.refunded > 0 or q.used > 0 then 0 else greatest(q.due - q.credited - q.held, 0) end as short
      from q
  )
  select jsonb_build_object('today', today,
    'rows', coalesce((select jsonb_agg(jsonb_build_object('deposit_id', r.deposit_id, 'student_id', r.student_id, 'name', r.name, 'household_id', r.household_id,
              'household_name', r.household_name, 'source', r.source, 'mode', r.mode, 'percent_bp', r.percent_bp, 'first_month_cents', r.first_month_cents,
              'required_cents', r.required_cents, 'due_cents', r.due, 'held_cents', r.held, 'waived_cents', r.waived, 'short_cents', r.short, 'state', r.state, 'taxable', r.taxable,
              'period_start', r.period_start, 'invoice_id', r.invoice_id, 'invoice_number', r.number_text, 'invoice_status', r.istatus, 'due_date', r.due_date)
              order by r.name, r.student_id) from r), '[]'::jsonb),
    'totals', jsonb_build_object('held_cents', coalesce((select sum(held) from r), 0), 'taxable_held_cents', coalesce((select sum(taxable_held) from r), 0),
              'students_holding', (select count(*) from r where held > 0), 'required_cents', coalesce((select sum(required_cents) from r where state <> 'waived'), 0),
              'short_cents', coalesce((select sum(short) from r), 0), 'deposits', (select count(*) from r)))
    into res;
  return res;
end $$;

create or replace function public.family_must_exist(p_org uuid, p_hh uuid, p_allow_merged boolean default false) returns households
language plpgsql stable security definer set search_path = public as $$
declare h households;
begin
  select * into h from households x where x.id = p_hh and x.org_id = p_org;
  if h.id is null or (h.merged_into is not null and not p_allow_merged) then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  return h;
end $$;

drop function if exists public.family_set_billing_contacts(uuid, uuid, uuid[]);
drop function if exists public.tutor_slot_kept(uuid, uuid, date, uuid, text, uuid[]);
