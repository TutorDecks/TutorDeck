-- B9-SET (owner decision 2026-11-29). Needs migration_b8_fix.sql and everything before it. Safe to run twice. Undo: migration_b9_set_down.sql.
--
-- RULE: every setting the invoice run reads follows the settings in force TODAY, the day the draft is CREATED, not the settings in force on the 1st of the invoice month.
-- B5-FIX did this for deposits only; this migration extends it to the rest. Three functions read the month's 1st first; each now reads today first (the 1st only if today
-- has no settings yet, which cannot happen for a centre that exists):
--   centre_invoice_run_rows          (the lines: billing model, grouping, trials charged, sibling discount, registration fee, materials fee; cancelled-lesson lines still use the lesson's OWN recorded compensation)
--   centre_invoice_run_preview       (what the screen shows: model, grouping, review-before-sending, due days, "not built" note)
--   centre_invoice_run_create_drafts (the same settings when the drafts are made: not-built check, review before sending)
-- Already on today's settings and NOT changed here: centre_invoice_run_prepare (GST registered / rate / inclusive), centre_deposit_run_candidates and centre_deposit_run_why (B5-FIX/B8-FIX),
-- centre_deposit_make_invoice (GST), centre_invoice_issue_draft (due days), centre_invoice_numbering (prefix).
-- KEPT as they were: an ISSUED invoice never changes (its GST flag/rate and amounts were copied onto the draft; the number prefix and issue date are fixed when it is issued);
-- a lesson's own price / amount / compensation stays as recorded when it was marked; late fees read the settings in force on the invoice's DUE date (post-issue rule).
-- No table, column, policy or row is touched.

create or replace function public.centre_invoice_run_rows(p_org uuid, p_month date, p_today date)
returns table(unit_key text, household_id uuid, unit_student uuid, unit_name text, student_id uuid, student_name text,
              state text, line_kind text, ord int, lesson_id uuid, lesson_date date, start_time time,
              description text, qty int, unit_cents bigint, ref_id uuid)
language plpgsql stable security definer set search_path = public as $$
#variable_conflict use_column
declare ms date := date_trunc('month', p_month)::date; me date := (date_trunc('month', p_month) + interval '1 month - 1 day')::date;
  s jsonb; v_post boolean; v_stu boolean; v_trials boolean; v_sib text; v_sib_bp bigint; v_sib_fix bigint; v_reg bigint; v_mat bigint; v_pct text;
begin
  s := coalesce(org_settings_on(p_org, p_today), org_settings_on(p_org, ms));   -- B9-SET: the settings in force TODAY (the day the draft is created); the 1st only if today has none
  if s is null then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  v_post   := coalesce(s#>>'{billing,model}', 'postpaid_lessons') = 'postpaid_lessons';
  v_stu    := coalesce(s#>>'{invoicing,grouping}', 'family') = 'student';
  v_trials := coalesce((s#>>'{billing,trials,charged}')::boolean, false);
  v_sib    := coalesce(s#>>'{billing,sibling_discount,type}', 'none');
  v_sib_bp := coalesce((s#>>'{billing,sibling_discount,percent_bp}')::bigint, 0);
  v_sib_fix:= coalesce((s#>>'{billing,sibling_discount,fixed_cents}')::bigint, 0);
  v_reg    := coalesce((s#>>'{billing,one_off_fees,registration_cents}')::bigint, 0);
  v_mat    := coalesce((s#>>'{billing,one_off_fees,materials_cents}')::bigint, 0);
  v_pct    := regexp_replace(to_char(v_sib_bp / 100.0, 'FM990.00'), '\.?0+$', '');

  return query
  with base as (                                   -- the month's lessons that are not already on a draft or issued document
    select l.id as lid, l.student_id as sid, l.lesson_date as ldate, l.start_time as stime, l.subject as subj,
           l.status as lstatus, l.attendance as att, l.trial as is_trial, l.compensation_cents as comp, l.price_pending as ppend,
           lesson_price_cents(l.amount, l.rate, l.start_time, l.end_time) as price
      from lessons l
     where l.org_id = p_org and l.lesson_date between ms and me
       and l.makeup_billing is distinct from 'free'            -- T18-4: a make-up booked free is never billed (its missed lesson was already billed, or waived by the centre's choice)
       and not exists (select 1 from centre_invoice_lines cl join centre_invoices ci on ci.id = cl.invoice_id and ci.org_id = cl.org_id
                        where cl.lesson_id = l.id and cl.org_id = p_org and ci.status <> 'void')
  ), cls as (
    select b.*,
      case
        when b.is_trial and not v_trials then 'free_trial'
        when b.ppend and b.lstatus <> 'cancelled' then 'pending'             -- T6 step 3: a tutor-made lesson whose price the centre has not confirmed yet
        when v_post and b.att in ('absent', 'cancelled_early', 'late_cancelled') and b.comp is null then 'pending'
        when b.lstatus = 'done' or (not v_post and b.lstatus = 'scheduled') then case when b.price > 0 then 'line' else 'no_price' end
        when v_post and b.lstatus = 'cancelled' and coalesce(b.comp, 0) > 0 then 'line'
        when v_post and b.lstatus = 'scheduled' and b.ldate < p_today then 'unmarked'
        else 'skip' end as st,
      case when b.lstatus = 'cancelled' then b.comp else b.price end as cents
      from base b
  ), keyed as (
    select c.*, st8.name as sname, st8.household_id as hid, st8.created_at as screated,
           case when v_stu then c.sid::text else coalesce(st8.household_id::text, c.sid::text) end as ukey,
           case when v_stu or st8.household_id is null then c.sid end as ustu,
           case when v_stu then st8.name else coalesce(h.name, st8.name) end as uname
      from cls c
      join students st8 on st8.id = c.sid and st8.org_id = p_org
      left join households h on h.id = st8.household_id and h.org_id = p_org
     where c.st <> 'skip'
  ), billed as (select * from keyed where st = 'line'),
  stu as (                                          -- per child billed in this run
    select b.sid, b.hid, min(b.screated) as screated, sum(b.cents)::bigint as total, sum(least(v_sib_fix, b.cents))::bigint as fixed_off,
           bool_or(not b.is_trial) as any_nontrial,
           (array_agg(b.ukey))[1] as ukey, (array_agg(b.ustu))[1] as ustu, (array_agg(b.uname))[1] as uname, (array_agg(b.sname))[1] as sname
      from billed b group by b.sid, b.hid
  ), ranked as (
    select st.*, case when st.hid is null then 1 else row_number() over (partition by st.hid order by st.screated, st.sid) end as rn from stu st
  ), disc as (
    select r.*, case v_sib when 'percent' then least(r.total, centre_div_round(r.total * v_sib_bp, 10000))
                           when 'fixed'   then least(r.total, r.fixed_off) else 0 end as off
      from ranked r where r.rn >= 2
  )
  select b.ukey, b.hid, b.ustu, b.uname, b.sid, b.sname, 'line'::text, 'lesson'::text, 0, b.lid, b.ldate, b.stime,
         left(coalesce(nullif(trim(b.subj), ''), 'Lesson'), 60) || case when b.lstatus = 'cancelled' then ' (cancelled, charged)' else '' end
           || ' · ' || to_char(b.ldate, 'Dy DD Mon') || ', ' || to_char(b.stime, 'FMHH12:MIam'),
         1, b.cents, null::uuid
    from billed b
  union all                                         -- signals the screen explains (no money on them)
  select k.ukey, k.hid, k.ustu, k.uname, k.sid, k.sname, k.st, 'lesson', 0, k.lid, k.ldate, k.stime, null::text, 1, 0::bigint, null::uuid
    from keyed k where k.st in ('pending', 'unmarked', 'no_price', 'free_trial')
  union all
  select d.ukey, d.hid, d.ustu, d.uname, d.sid, d.sname, 'line', 'sibling_discount', 1, null::uuid, null::date, null::time,
         case v_sib when 'percent' then 'Sibling discount (' || v_pct || '%)' else 'Sibling discount (S$' || to_char(v_sib_fix / 100.0, 'FM999990.00') || ' off each lesson)' end,
         1, -d.off, null::uuid
    from disc d where d.off > 0
  union all
  select r.ukey, r.hid, r.ustu, r.uname, r.sid, r.sname, 'line', k.kind, case k.kind when 'registration' then 2 else 3 end, null::uuid, null::date, null::time,
         case k.kind when 'registration' then 'Registration fee' else 'Materials fee' end, 1, k.amt, null::uuid
    from stu r cross join lateral (values ('registration', v_reg), ('materials', v_mat)) k(kind, amt)
   where r.any_nontrial and k.amt > 0
     and not exists (select 1 from centre_invoice_lines fl join centre_invoices fi on fi.id = fl.invoice_id and fi.org_id = fl.org_id
                      where fl.org_id = p_org and fl.student_id = r.sid and fl.fee_kind = k.kind and fi.status <> 'void')
  union all                                         -- a draft already exists for this household / student and month
  select coalesce(ci.student_id::text, ci.household_id::text), ci.household_id, ci.student_id,
         case when v_stu then sd.name else coalesce(hd.name, sd.name) end, ci.student_id, sd.name, 'draft_exists', 'invoice', 0,
         null::uuid, null::date, null::time, null::text, 1, ci.total_cents, ci.id
    from centre_invoices ci
    left join households hd on hd.id = ci.household_id and hd.org_id = ci.org_id
    left join students sd on sd.id = ci.student_id and sd.org_id = ci.org_id
   where ci.org_id = p_org and ci.kind = 'lesson' and ci.status = 'draft' and ci.period_start = ms;
end $$;

create or replace function public.centre_invoice_run_preview(p_org uuid, p_period date) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare today date := centre_invoicing_gate(p_org); ms date := centre_invoice_month(p_period, today); me date := (ms + interval '1 month - 1 day')::date;
  s jsonb := coalesce(org_settings_on(p_org, today), org_settings_on(p_org, ms)); note text; res jsonb; deps jsonb; dcents bigint; dnote text;
begin   -- B9-SET: settings in force today
  if s is null then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  note := centre_invoice_model_note(s);
  res := jsonb_build_object('today', today, 'period_start', ms, 'period_end', me, 'model', coalesce(s#>>'{billing,model}', 'postpaid_lessons'),
           'fixed_period', coalesce(s#>>'{billing,fixed_period}', 'month'), 'grouping', coalesce(s#>>'{invoicing,grouping}', 'family'),
           'review_before_sending', coalesce((s#>>'{invoicing,review_before_sending}')::boolean, true),
           'due_days', coalesce((s#>>'{invoicing,due_days}')::int, 7),
           'built', note is null, 'message', note);
  if note is not null then
    return res || jsonb_build_object('ready', '[]'::jsonb, 'held_back', '[]'::jsonb, 'drafts', '[]'::jsonb,
                                     'totals', jsonb_build_object('ready', 0, 'held_back', 0, 'drafts', 0, 'lessons', 0, 'subtotal_cents', 0, 'gst_cents', 0, 'total_cents', 0));
  end if;
  perform centre_invoice_run_prepare(p_org, ms, today);
  select coalesce(jsonb_agg(jsonb_build_object('student_id', c.d_student_id, 'name', c.d_student_name, 'household_id', c.d_household_id, 'key', c.d_unit_key,
           'mode', c.d_mode, 'percent_bp', c.d_percent_bp, 'first_month_cents', c.d_first_month_cents, 'amount_cents', c.d_amount_cents,
           'taxable', c.d_taxable, 'frozen', c.d_frozen) order by c.d_student_name, c.d_student_id), '[]'::jsonb), coalesce(sum(c.d_amount_cents), 0)
    into deps, dcents from centre_deposit_run_candidates(p_org, ms, today) c;
  dnote := centre_deposit_note(s);
  return res || jsonb_build_object('deposits', deps, 'deposit_note', dnote, 'deposit_mode', coalesce(s#>>'{billing,deposit,mode}', 'none'),
    'ready', (select coalesce(jsonb_agg(jsonb_build_object(
        'key', u.unit_key, 'name', u.uname, 'household_id', u.hid, 'student_id', u.ustu, 'lessons', u.n_lessons,
        'subtotal_cents', u.subtotal, 'net_cents', u.net, 'gst_cents', u.gst, 'total_cents', u.total,
        'not_marked', u.n_unmarked, 'no_price', u.n_no_price, 'free_trials', u.n_free,
        'lines', (select jsonb_agg(jsonb_build_object('kind', r.line_kind, 'lesson_id', r.lesson_id, 'student_id', r.student_id, 'student_name', r.student_name,
                                                      'date', r.lesson_date, 'description', r.description, 'qty', r.qty, 'unit_cents', r.unit_cents,
                                                      'line_cents', r.qty * r.unit_cents)
                                       order by r.student_name, r.ord, r.lesson_date, r.start_time, r.lesson_id)
                    from _td_run r where r.unit_key = u.unit_key and r.state = 'line')) order by u.uname, u.unit_key), '[]'::jsonb)
                from _td_units u where u.status = 'ready'),
    'held_back', (select coalesce(jsonb_agg(jsonb_build_object(
        'key', u.unit_key, 'name', u.uname, 'household_id', u.hid, 'student_id', u.ustu, 'not_marked', u.n_unmarked,
        'reasons', (select jsonb_agg(jsonb_build_object('reason', 'charge pending: ' || x.sname, 'student_id', x.sid, 'student_name', x.sname, 'lessons', x.n)
                                    order by x.sname) from (select r.student_name as sname, r.student_id as sid, count(*)::int as n
                                                              from _td_run r where r.unit_key = u.unit_key and r.state = 'pending' group by 1, 2) x),
        'lessons', (select jsonb_agg(jsonb_build_object('lesson_id', r.lesson_id, 'student_name', r.student_name, 'date', r.lesson_date) order by r.lesson_date, r.student_name)
                      from _td_run r where r.unit_key = u.unit_key and r.state = 'pending')) order by u.uname, u.unit_key), '[]'::jsonb)
                from _td_units u where u.status = 'held'),
    'drafts', (select coalesce(jsonb_agg(jsonb_build_object('key', u.unit_key, 'name', u.uname, 'invoice_id', u.draft_id, 'household_id', u.hid, 'student_id', u.ustu,
                                                            'total_cents', (select i.total_cents from centre_invoices i where i.id = u.draft_id), 'new_lessons', u.n_lessons)
                                         order by u.uname, u.unit_key), '[]'::jsonb) from _td_units u where u.status = 'draft'),
    'totals', jsonb_build_object(
        'deposits', jsonb_array_length(deps), 'deposit_cents', dcents,
        'ready',     (select count(*) from _td_units where status = 'ready'),
        'held_back', (select count(*) from _td_units where status = 'held'),
        'drafts',    (select count(*) from _td_units where status = 'draft'),
        'lessons',   (select coalesce(sum(n_lessons), 0) from _td_units where status = 'ready'),
        'not_marked',(select coalesce(sum(n_unmarked), 0) from _td_units),
        'subtotal_cents', (select coalesce(sum(subtotal), 0) from _td_units where status = 'ready'),
        'gst_cents',      (select coalesce(sum(gst), 0) from _td_units where status = 'ready'),
        'total_cents',    (select coalesce(sum(total), 0) from _td_units where status = 'ready')));
end $$;

create or replace function public.centre_invoice_run_create_drafts(p_org uuid, p_period date) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare today date := centre_invoicing_gate(p_org); ms date := centre_invoice_month(p_period, today); me date := (ms + interval '1 month - 1 day')::date;
  s jsonb := coalesce(org_settings_on(p_org, today), org_settings_on(p_org, ms)); note text; review boolean; u record; inv uuid; made jsonb := '[]'::jsonb;
  n_made int := 0; n_issued int := 0; n_held int; n_draft int; n_empty int; iss centre_invoices;
  dep record; dinv uuid; dmade jsonb := '[]'::jsonb; n_dep int := 0; n_dep_issued int := 0;
begin   -- B9-SET: settings in force today
  if s is null then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  note := centre_invoice_model_note(s);
  if note is not null then raise exception 'NOT_BUILT: %', note using errcode = 'P0001'; end if;
  review := coalesce((s#>>'{invoicing,review_before_sending}')::boolean, true);
  perform pg_advisory_xact_lock(hashtextextended(p_org::text || ':' || ms::text, 77));      -- two people pressing the button at once: one waits
  perform centre_invoice_run_prepare(p_org, ms, today);
  -- the deposits to raise are decided BEFORE the lesson drafts exist (a student's "first invoice" is judged without the one being made now)
  drop table if exists pg_temp._td_dep;
  create temp table _td_dep on commit drop as select * from centre_deposit_run_candidates(p_org, ms, today);
  for u in select * from _td_units where status = 'ready' order by uname, unit_key loop
    insert into centre_invoices(org_id, kind, household_id, student_id, period_start, period_end, gst_registered, gst_rate_bp, gst_inclusive, net_cents, gst_cents, total_cents)
    values (p_org, 'lesson', u.hid, u.ustu, ms, me, u.gst_reg, u.gst_rate, u.gst_inc, u.net, u.gst, u.total) returning id into inv;
    insert into centre_invoice_lines(org_id, invoice_id, position, lesson_id, student_id, fee_kind, description, qty, unit_cents)
    select p_org, inv, row_number() over (order by r.student_name, r.ord, r.lesson_date, r.start_time, r.lesson_id), r.lesson_id, r.student_id,
           case when r.line_kind in ('registration', 'materials', 'sibling_discount') then r.line_kind end, r.description, r.qty, r.unit_cents
      from _td_run r where r.unit_key = u.unit_key and r.state = 'line';
    n_made := n_made + 1;
    if not review then iss := centre_invoice_issue_draft(inv, today); n_issued := n_issued + 1; end if;
    made := made || jsonb_build_object('id', inv, 'name', u.uname, 'total_cents', u.total);
  end loop;
  -- the refundable deposits: each its own invoice, raised once per student, with the student's first run
  for dep in select * from _td_dep order by d_student_name, d_student_id loop
    dinv := centre_deposit_make_invoice(p_org, dep.d_student_id, dep.d_deposit_id, dep.d_amount_cents, dep.d_taxable, dep.d_mode, dep.d_percent_bp, dep.d_first_month_cents, ms, me, today);
    if not review then iss := centre_invoice_issue_draft(dinv, today); n_dep_issued := n_dep_issued + 1; end if;
    n_dep := n_dep + 1; dmade := dmade || jsonb_build_object('id', dinv, 'name', dep.d_student_name, 'total_cents', dep.d_amount_cents);
  end loop;
  select count(*) into n_held from _td_units where status = 'held';
  select count(*) into n_draft from _td_units where status = 'draft';
  select count(*) into n_empty from _td_units where status = 'empty';
  insert into audit_log(org_id, actor, action, table_name, row_id, before, after)
  values (p_org, auth.uid(), 'centre_invoice_run_create', 'centre_invoices', p_org::text || ':' || ms::text, null,
          jsonb_build_object('period_start', ms, 'created', n_made, 'issued_straight_away', n_issued, 'held_back', n_held, 'already_drafted', n_draft, 'deposits', n_dep, 'deposits_issued', n_dep_issued));
  return jsonb_build_object('period_start', ms, 'created', n_made, 'issued', n_issued, 'held_back', n_held, 'already_drafted', n_draft, 'nothing_to_bill', n_empty,
                            'review_before_sending', review, 'invoices', made, 'deposits', n_dep, 'deposits_issued', n_dep_issued, 'deposit_invoices', dmade);
end $$;
