-- =====================================================================================================
-- B9-FIX (owner decisions 2026-11-29, bundle 7 round 2 findings). Idempotent; changes no row of data. Last link in the chain (after b8_fix and b9_set).
--   D1  who may START a deposit refund is a centre setting, billing.deposit.refund_started_by: owner | issue_invoices (default, as the guide says) | record_payments.
--       Read as of today. Approval is untouched (billing.deposit.refund_approved_by). The Deposits tab is open to whoever may start one.
--       Replaces: org_validate_settings(jsonb) (cumulative copy of past_lessons' version: nothing else replaces it later), centre_refund_gate, centre_deposit_gate,
--       centre_deposit_release_proposal, centre_deposit_refund_request. New: centre_deposit_start_rule / _can_start / _start_words (internal).
--   D3  "Pick the tutor" in Add past lessons: tutors, plus staff / the owner who teach here (taught a lesson, have an active weekly slot, or an active student link).
--       Replaces staff_past_lessons_options. staff_past_lessons_gate is NOT narrowed: anyone who can be given lessons can still be named by a script.
--   F11 staff_past_lessons_plan says WHICH lesson a day already has ("Already on the timetable: Mon 2 Nov, 16:00 to 17:30 with <tutor>. Nothing to add.").
--   F4  new staff_past_lessons_enabled(org): the timetable hides the button when the limit is 0.
--   F13 new centre_money_access(org): the Money page shows one short message when the caller has no money permission at all.
-- Does NOT touch centre_invoice_run_* (b9_set replaces those).
-- =====================================================================================================

-- ---------------------------------------------------------------- 1. the settings validator (past_lessons' version + the new key)
create or replace function public.org_validate_settings(s jsonb) returns void language plpgsql immutable set search_path = public as $$
declare k text; v jsonb; r record; bs text; tp text;
begin
  if coalesce((s->>'schema_version')::int, 0) <> 1 then raise exception 'Unknown settings schema_version'; end if;
  foreach k in array array['profile','calendar','billing','invoicing','payments','lessons','tutor_pay','data'] loop
    if jsonb_typeof(s->k) is distinct from 'object' then raise exception 'Settings section "%" is missing', k; end if;
  end loop;
  if (s#>>'{profile,gst_registered}')::boolean and not ((s#>>'{profile,gst_rate_bp}')::int between 0 and 5000) then
    raise exception 'GST rate must be between 0%% and 50%%'; end if;
  if s#>>'{billing,model}' not in ('prepaid_packages','fixed_in_advance','postpaid_lessons','pay_per_lesson') then
    raise exception 'Unknown billing model'; end if;
  if s#>>'{tutor_pay,mode}' not in ('off','report','full') then raise exception 'Unknown tutor pay mode'; end if;
  if s#>>'{tutor_pay,payable_when}' not in ('taught','parent_paid') then raise exception 'Unknown payable rule'; end if;
  if s#>>'{invoicing,grouping}' not in ('family','student') then raise exception 'Unknown invoice grouping'; end if;
  if s#>>'{lessons,attendance_by}' not in ('tutor','admin') then raise exception 'Unknown attendance setting'; end if;
  if s#>>'{lessons,cancellations_marked_by}' not in ('admin','tutor') then raise exception 'Unknown cancellation setting'; end if;
  if s#>>'{lessons,compensation_entered_by}' not in ('admin','tutor') then raise exception 'Unknown compensation setting'; end if;
  if s#>>'{lessons,trials_flagged_by}' not in ('admin','tutor') then raise exception 'Unknown trial setting'; end if;
  if s#>>'{lessons,attendance_window_days}' is not null and (s#>>'{lessons,attendance_window_days}' !~ '^[0-9]{1,3}$'
     or (s#>>'{lessons,attendance_window_days}')::int not between 1 and 60) then raise exception 'Attendance window must be 1-60 days'; end if;
  if not (s#>'{payments,modes}' ?| array['manual_paynow','statement_matching','hitpay','stripe']) then
    raise exception 'Pick at least one way for parents to pay'; end if;
  -- T4 S0 (centre money options). Every new key is optional, so settings saved before this migration stay valid;
  -- a key that is present must be right. assets/js/org-settings.js holds the labels and defaults (tests/org-settings.test.js compares the enums).
  if s#>>'{tutor_pay,rate_model}' is not null and s#>>'{tutor_pay,rate_model}' not in ('per_lesson','per_hour','per_student_lesson','monthly_fixed','percent_of_fee') then raise exception 'Unknown tutor pay rate'; end if;
  if s#>>'{tutor_pay,percent_base}' is not null and s#>>'{tutor_pay,percent_base}' not in ('billed_after_discounts','list_price') then raise exception 'Unknown percentage pay base'; end if;
  if s#>>'{tutor_pay,part_payments}' is not null and s#>>'{tutor_pay,part_payments}' not in ('after_full','pro_rata') then raise exception 'Unknown part-payment pay rule'; end if;
  if s#>>'{tutor_pay,cancelled_lessons}' is not null and s#>>'{tutor_pay,cancelled_lessons}' not in ('pay_if_charged','pay_rate','pay_nothing') then raise exception 'Unknown cancelled-lesson pay rule'; end if;
  if s#>>'{tutor_pay,group_count}' is not null and s#>>'{tutor_pay,group_count}' not in ('attended','enrolled') then raise exception 'Unknown group pay count'; end if;
  if s#>>'{billing,deposit,mode}' is not null and s#>>'{billing,deposit,mode}' not in ('none','fixed','percent_first_month') then raise exception 'Unknown deposit mode'; end if;
  if s#>>'{billing,deposit,due}' is not null and s#>>'{billing,deposit,due}' not in ('with_first_invoice','before_first_lesson') then raise exception 'Unknown deposit due rule'; end if;
  if s#>>'{billing,deposit,waived_by}' is not null and s#>>'{billing,deposit,waived_by}' not in ('owner','issue_invoices','nobody') then raise exception 'Unknown deposit waiver rule'; end if;
  if s#>>'{billing,deposit,release}' is not null and s#>>'{billing,deposit,release}' not in ('refund_full','refund_less_unpaid','admin_decides') then raise exception 'Unknown deposit release rule'; end if;
  if s#>>'{billing,deposit,refund_started_by}' is not null and s#>>'{billing,deposit,refund_started_by}' not in ('owner','issue_invoices','record_payments') then raise exception 'Unknown deposit refund starter'; end if;   -- B9-FIX D1
  if s#>>'{billing,deposit,refund_approved_by}' is not null and s#>>'{billing,deposit,refund_approved_by}' not in ('owner','staff','four_eyes') then raise exception 'Unknown deposit refund approver'; end if;
  if s#>>'{billing,late_fee,repeat}' is not null and s#>>'{billing,late_fee,repeat}' not in ('none','once','monthly') then raise exception 'Unknown late fee repeat'; end if;
  if s#>>'{billing,late_fee,type}' is not null and s#>>'{billing,late_fee,type}' not in ('fixed','percent') then raise exception 'Unknown late fee type'; end if;
  if s#>>'{billing,late_fee,show_as}' is not null and s#>>'{billing,late_fee,show_as}' not in ('next_invoice_line','own_invoice') then raise exception 'Unknown late fee placement'; end if;
  if s#>>'{billing,late_fee,waived_by}' is not null and s#>>'{billing,late_fee,waived_by}' not in ('owner','issue_invoices') then raise exception 'Unknown late fee waiver rule'; end if;
  if s#>>'{lessons,class_type}' is not null and s#>>'{lessons,class_type}' not in ('one_to_one','group','both') then raise exception 'Unknown class type'; end if;
  foreach k in array array['{billing,deposit,taxable}','{billing,deposit,top_up}','{billing,deposit,set_off_unpaid}','{billing,deposit,final_month}','{billing,trials,charged}'] loop
    v := s #> k::text[];
    if v is not null and jsonb_typeof(v) not in ('boolean','null') then raise exception 'Setting % must be yes or no', k; end if;
  end loop;
  for r in select * from (values
    ('{billing,deposit,percent_bp}', 0, 10000, 'Deposit percentage must be between 0% and 100%'),
    ('{billing,deposit,forfeit_notice_days}', 0, 90, 'Deposit notice must be 0-90 days'),
    ('{billing,late_fee,percent_bp}', 0, 10000, 'Late fee percentage must be between 0% and 100%'),
    ('{billing,late_fee,after_days}', 0, 365, 'Late fee grace period must be 0-365 days'),
    ('{billing,late_fee,cap_cents}', 0, 100000000, 'Late fee limit must be a whole number of cents, 0 to 100000000'),
    ('{billing,late_fee,amount_cents}', 0, 100000000, 'Late fee amount must be a whole number of cents, 0 to 100000000'),
    ('{billing,one_off_fees,deposit_cents}', 0, 100000000, 'Deposit amount must be a whole number of cents, 0 to 100000000'),
    ('{profile,next_invoice_number}', 1, 999999999, 'Next invoice number must be a whole number, 1 or more')
  ) as c(p, lo, hi, msg) loop
    v := s #> r.p::text[];
    if v is not null and jsonb_typeof(v) <> 'null' and not (case when jsonb_typeof(v) = 'number' and v::text ~ '^[0-9]{1,12}$'
         then (v#>>'{}')::bigint between r.lo and r.hi else false end) then
      raise exception '%', r.msg; end if;
  end loop;
  -- a percentage mode needs a real percentage (1 = 0.01%)
  if s#>>'{billing,deposit,mode}' = 'percent_first_month' and coalesce((s#>>'{billing,deposit,percent_bp}')::int, 0) < 1 then
    raise exception 'Deposit percentage must be between 0.01%% and 100%%'; end if;
  if s#>>'{billing,late_fee,type}' = 'percent' and coalesce((s#>>'{billing,late_fee,percent_bp}')::int, 0) < 1 then
    raise exception 'Late fee percentage must be between 0.01%% and 100%%'; end if;
  -- T6 step 2 (tutors change their own lessons). Every key is optional; a key that is present must be right. assets/js/org-settings.js has the labels and defaults.
  if s#>>'{lessons,timetable_editing}' is not null and s#>>'{lessons,timetable_editing}' not in ('admin_only','tutors_direct','tutors_propose') then raise exception 'Unknown timetable editing setting'; end if;
  if s#>>'{lessons,notify_family}' is not null and s#>>'{lessons,notify_family}' not in ('off','list_for_admin') then raise exception 'Unknown family notice setting'; end if;
  if s#>'{lessons,tutors_edit}' is not null and jsonb_typeof(s#>'{lessons,tutors_edit}') not in ('object','null') then raise exception 'Tutor editing switches are malformed'; end if;
  foreach k in array array['{lessons,tutors_edit,postpone}','{lessons,tutors_edit,cancel}','{lessons,tutors_edit,weekly_slots}','{lessons,tutors_edit,generate}','{lessons,tutors_edit,one_off}','{lessons,tutors_edit,link}'] loop
    v := s #> k::text[];
    if v is not null and jsonb_typeof(v) not in ('boolean','null') then raise exception 'Setting % must be yes or no', k; end if;
  end loop;
  for r in select * from (values
    ('{lessons,min_notice_hours}', 0, 168, 'Notice before a change must be 0-168 hours'),
    ('{lessons,max_changes_per_month}', 0, 500, 'Changes per tutor per month must be 0-500 (0 = no limit)')
  ) as c(p, lo, hi, msg) loop
    v := s #> r.p::text[];
    if v is not null and jsonb_typeof(v) <> 'null' and not (case when jsonb_typeof(v) = 'number' and v::text ~ '^[0-9]{1,4}$'
         then (v#>>'{}')::bigint between r.lo and r.hi else false end) then
      raise exception '%', r.msg; end if;
  end loop;
  -- billing starts from: empty, or a real date between 2020-01-01 and 2100-01-01
  if s#>'{billing,starts_from}' is not null and jsonb_typeof(s#>'{billing,starts_from}') <> 'null' then
    if jsonb_typeof(s#>'{billing,starts_from}') <> 'string' then raise exception 'Billing start must be a date'; end if;
    bs := s#>>'{billing,starts_from}';
    if bs <> '' then
      if bs !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then raise exception 'Billing start must be a date (YYYY-MM-DD)'; end if;
      begin perform make_date(substr(bs,1,4)::int, substr(bs,6,2)::int, substr(bs,9,2)::int);
      exception when others then raise exception 'Billing start must be a real date'; end;
      if bs < '2020-01-01' or bs > '2100-01-01' then raise exception 'Billing start must be between 2020 and 2100'; end if;
    end if;
  end if;
  -- T7.3 (invoice, receipt and reminder emails to families). Every key is optional; a key that is present must be right. assets/js/org-settings.js has the labels and
  -- defaults and assets/js/invoice-email-core.js the placeholder list (tests/org-settings.test.js and tests/invoice-email-core.test.js compare them with this).
  if s#>'{email}' is not null and jsonb_typeof(s#>'{email}') not in ('object','null') then raise exception 'Email settings are malformed'; end if;
  if s#>>'{email,mode}' is not null and s#>>'{email,mode}' not in ('off','staff_send','auto_on_issue') then raise exception 'Unknown email sending setting'; end if;
  foreach k in array array['{email,receipts}','{email,late_fee_notice}','{email,reminders,enabled}'] loop
    v := s #> k::text[];
    if v is not null and jsonb_typeof(v) not in ('boolean','null') then raise exception 'Setting % must be yes or no', k; end if;
  end loop;
  for r in select * from (values
    ('{email,reminders,first_after_days}', 1, 90, 'Send the first reminder 1-90 days after the due date'),
    ('{email,reminders,repeat_days}', 0, 90, 'Repeat reminders every 0-90 days (0 = only one reminder)'),
    ('{email,reminders,max_count}', 1, 10, 'Send 1-10 reminders at most'),
    ('{email,daily_cap}', 1, 300, 'Emails per day must be 1-300'),
    ('{email,per_hour}', 1, 300, 'Emails per hour must be 1-300')
  ) as c(p, lo, hi, msg) loop
    v := s #> r.p::text[];
    if v is not null and jsonb_typeof(v) <> 'null' and not (case when jsonb_typeof(v) = 'number' and v::text ~ '^[0-9]{1,4}$'
         then (v#>>'{}')::bigint between r.lo and r.hi else false end) then
      raise exception '%', r.msg; end if;
  end loop;
  -- the wording: plain text, a limited set of fields in {braces}
  if s#>'{email,templates}' is not null and jsonb_typeof(s#>'{email,templates}') not in ('object','null') then raise exception 'Email wording is malformed'; end if;
  foreach k in array array['invoice','receipt','reminder','late_fee'] loop
    foreach tp in array array['subject','body'] loop
      v := s #> array['email','templates',k,tp];
      if v is not null and jsonb_typeof(v) <> 'null' then
        if jsonb_typeof(v) <> 'string' then raise exception 'Email wording must be text'; end if;
        if length(v#>>'{}') > (case tp when 'subject' then 120 else 1000 end) then raise exception 'Email wording is too long (subject 120, message 1000 characters)'; end if;
        if regexp_replace(v#>>'{}', '\{(name|centre|number|amount|due_date|link|contact|paid_on|days_overdue)\}', '', 'g') ~ '[{}]' then
          raise exception 'Email wording can only use {name} {centre} {number} {amount} {due_date} {link} {contact} {paid_on} {days_overdue}'; end if;
      end if;
    end loop;
  end loop;
  if s#>>'{email,mode}' is not null and s#>>'{email,mode}' <> 'off' and coalesce((s#>>'{invoicing,delivery,share_link}')::boolean, true) = false then
    raise exception 'Emailing invoices needs the shareable invoice link switched on'; end if;
  if nullif(trim(coalesce(s#>>'{profile,reply_to_email}', '')), '') is not null and trim(s#>>'{profile,reply_to_email}') !~ '^[^@\s<>,;]+@[^@\s<>,;]+\.[^@\s<>,;]+$' then
    raise exception 'The reply-to email address doesn''t look right'; end if;
  -- T18 step 4 (make-up credits). Every key is optional; a key that is present must be right. assets/js/org-settings.js has the labels and defaults.
  if s#>>'{billing,credits,rule}' is not null and s#>>'{billing,credits,rule}' not in ('none','one_per_missed') then raise exception 'Unknown make-up credit rule'; end if;
  if s#>>'{billing,credits,earn_absences}' is not null and s#>>'{billing,credits,earn_absences}' not in ('none','notice_only','notice_and_late','all_missed') then raise exception 'Unknown rule for credits from absences'; end if;
  if s#>>'{billing,credits,earn_tutor_cancel}' is not null and s#>>'{billing,credits,earn_tutor_cancel}' not in ('staff_decide','automatic') then raise exception 'Unknown rule for credits from tutor cancellations'; end if;
  if s#>>'{billing,credits,grant_by}' is not null and s#>>'{billing,credits,grant_by}' not in ('manage_timetable','owner') then raise exception 'Unknown rule for who grants credits'; end if;
  if s#>>'{billing,credits,book_by}' is not null and s#>>'{billing,credits,book_by}' not in ('manage_timetable','owner') then raise exception 'Unknown rule for who books make-ups'; end if;
  if s#>>'{billing,credits,makeup_price}' is not null and s#>>'{billing,credits,makeup_price}' not in ('free','if_missed_not_charged') then raise exception 'Unknown make-up price rule'; end if;
  v := s #> '{billing,credits,earn_holiday}';
  if v is not null and jsonb_typeof(v) not in ('boolean','null') then raise exception 'Setting {billing,credits,earn_holiday} must be yes or no'; end if;
  v := s #> '{billing,credit_expiry_days}';
  if v is not null and jsonb_typeof(v) <> 'null' and not (case when jsonb_typeof(v) = 'number' and v::text ~ '^[0-9]{1,4}$' then (v#>>'{}')::bigint between 0 and 3650 else false end) then
    raise exception 'Credits must expire after 0-3650 days (0 = never)'; end if;
  -- T6 step 6: how many days a tutor's request waits for an answer (optional, default 14). assets/js/org-settings.js has the label.
  v := s #> '{lessons,request_expiry_days}';
  if v is not null and jsonb_typeof(v) <> 'null' and not (case when jsonb_typeof(v) = 'number' and v::text ~ '^[0-9]{1,3}$'
       then (v#>>'{}')::bigint between 1 and 90 else false end) then
    raise exception 'A request must wait 1-90 days for an answer'; end if;
  -- T3.10 (staff add PAST lessons). Optional; a key that is present must be right. assets/js/org-settings.js has the label and default (31).
  v := s #> '{lessons,backfill_allowed_days}';
  if v is not null and jsonb_typeof(v) <> 'null' and not (case when jsonb_typeof(v) = 'number' and v::text ~ '^[0-9]{1,3}$'
       then (v#>>'{}')::bigint between 0 and 366 else false end) then
    raise exception 'Days staff may add past lessons must be 0-366 (0 = off)'; end if;
end $$;


-- ---------------------------------------------------------------- 2. D1 helpers: who may START a deposit refund (a centre setting, read as of today)
create or replace function public.centre_deposit_start_rule(p_org uuid, p_today date) returns text
language sql stable security definer set search_path = public as $$
  select case coalesce(org_settings_on(p_org, p_today)#>>'{billing,deposit,refund_started_by}', 'issue_invoices') when 'owner' then 'owner' when 'record_payments' then 'record_payments' else 'issue_invoices' end
$$;
create or replace function public.centre_deposit_can_start(p_org uuid, p_today date) returns boolean
language sql stable security definer set search_path = public as $$
  select case centre_deposit_start_rule(p_org, p_today) when 'owner' then org_can(p_org, 'owner') else org_can(p_org, centre_deposit_start_rule(p_org, p_today)) end
$$;
create or replace function public.centre_deposit_start_words(p_rule text) returns text
language sql immutable set search_path = public as $$
  select case p_rule when 'owner' then 'only the owner' when 'record_payments' then 'the owner or a staff member who records payments' else 'the owner or a staff member who issues invoices' end
$$;
revoke all on function public.centre_deposit_start_rule(uuid, date) from public, anon, authenticated;
revoke all on function public.centre_deposit_can_start(uuid, date) from public, anon, authenticated;
revoke all on function public.centre_deposit_start_words(text) from public, anon, authenticated;


-- ---------------------------------------------------------------- 3. the refund gate and the deposit pages
create or replace function public.centre_refund_gate(p_org uuid, p_kind text) returns date
language plpgsql stable security definer set search_path = public as $$
declare tz text; ok boolean;
begin
  if auth.uid() is null then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  select o.timezone into tz from organisations o where o.id = p_org and o.kind = 'centre';
  if tz is null or not exists (select 1 from memberships m where m.org_id = p_org and m.user_id = auth.uid() and m.status = 'active' and m.role in ('owner', 'staff')) then
    raise exception 'NOT_FOUND' using errcode = 'P0001';
  end if;
  ok := case p_kind when 'view' then org_can(p_org, 'record_payments') or org_can(p_org, 'issue_invoices') or org_can(p_org, 'view_revenue')
                    when 'deposit' then org_can(p_org, 'issue_invoices')
                    when 'deposit_start' then centre_deposit_can_start(p_org, (now() at time zone tz)::date)
                    else org_can(p_org, 'record_payments') end;
  if not ok then
    raise exception 'NOT_ALLOWED: your account can''t % at this centre', case p_kind when 'view' then 'see refunds'
      when 'deposit' then 'refund or keep a deposit (the owner or a staff member who issues invoices can)'
      when 'deposit_start' then 'ask for a deposit refund (' || centre_deposit_start_words(centre_deposit_start_rule(p_org, (now() at time zone tz)::date)) || ' can at this centre)' else 'refund family credit (the owner or a staff member who records payments can)' end using errcode = '42501';
  end if;
  return (now() at time zone tz)::date;
end $$;

create or replace function public.centre_deposit_gate(p_org uuid, p_perm text) returns date
language plpgsql stable security definer set search_path = public as $$
declare tz text; ok boolean;
begin
  if auth.uid() is null then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  select o.timezone into tz from organisations o where o.id = p_org and o.kind = 'centre';
  if tz is null or not exists (select 1 from memberships m where m.org_id = p_org and m.user_id = auth.uid() and m.status = 'active' and m.role in ('owner', 'staff')) then
    raise exception 'NOT_FOUND' using errcode = 'P0001';
  end if;
  ok := case p_perm when 'member' then true when 'view' then org_can(p_org, 'record_payments') or org_can(p_org, 'view_revenue') or centre_deposit_can_start(p_org, (now() at time zone tz)::date)   -- B9-FIX D1: whoever may start a refund can open the tab
                    when 'owner' then org_can(p_org, 'owner')
                    else org_can(p_org, 'record_payments') end;
  if not ok then
    raise exception 'NOT_ALLOWED: your account can''t % at this centre', case p_perm when 'owner' then 'do that (only the centre owner can)' when 'view' then 'see deposits' else 'record deposits' end using errcode = '42501';
  end if;
  return (now() at time zone tz)::date;
end $$;

create or replace function public.centre_deposit_release_proposal(p_student uuid, p_notice_given_on date default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare org uuid; today date; st students; d centre_deposits; s jsonb; rule text; rel text; notice_days int; held bigint; resv bigint; avail bigint; endd date; hh uuid;
  grp text; reasons text[] := '{}'; n int; short boolean; unpaid bigint := 0; unpaid_list jsonb := '[]'::jsonb; sug_f bigint := 0; sug_s bigint := 0; sug_r bigint := 0;
  open_id uuid; state text; note text; scope_student uuid;
begin
  if auth.uid() is null then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  select * into st from students where id = p_student;
  if st.id is null then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  org := st.org_id; today := centre_refund_gate(org, 'view');
  s := org_settings_on(org, today);
  rule := centre_refund_rule(org, today);
  rel := coalesce(s#>>'{billing,deposit,release}', 'admin_decides');
  notice_days := coalesce((s#>>'{billing,deposit,forfeit_notice_days}')::int, 0);
  grp := coalesce(s#>>'{invoicing,grouping}', 'family');
  hh := st.household_id; endd := st.end_date;
  select * into d from centre_deposits where org_id = org and student_id = p_student;
  if d.id is null then return jsonb_build_object('state', 'no_deposit', 'student_id', p_student, 'name', st.name, 'waiting', '[]'::jsonb, 'today', today); end if;
  if p_notice_given_on is not null and p_notice_given_on > today then raise exception 'BAD_VALUE: the day notice was given can''t be in the future' using errcode = 'P0001'; end if;
  held := centre_deposit_held_cents(org, p_student); resv := centre_deposit_reserved(org, p_student); avail := greatest(held - resv, 0);
  select r.id into open_id from centre_refunds r where r.org_id = org and r.kind = 'deposit' and r.student_id = p_student and centre_refund_state(r.id) in ('requested', 'approved') limit 1;
  scope_student := case when grp = 'student' then p_student end;

  -- the final invoice: the proposal waits until it is issued
  if endd is null then reasons := array_append(reasons, 'The student hasn''t been ended yet. Set the day lessons run until in their profile.');
  elsif endd >= today then reasons := array_append(reasons, 'Lessons run until ' || to_char(endd, 'DD Mon YYYY') || '. A refund can be asked for after that day.'); end if;
  if endd is not null then
    select count(*) into n from centre_invoices i where i.org_id = org and i.status = 'draft' and i.kind in ('lesson', 'late_fee', 'opening')
       and (i.student_id = p_student or (grp <> 'student' and i.household_id = hh));
    if n > 0 then reasons := array_append(reasons, 'An invoice for this family is still a draft. Issue it first.'); end if;
    select count(*) into n from lessons l where l.org_id = org and l.student_id = p_student and l.lesson_date <= endd and coalesce(l.trial, false) = false
       and ((l.status = 'done' and coalesce(l.amount, 0) > 0) or (l.status = 'cancelled' and coalesce(l.compensation, 0) > 0))
       and not exists (select 1 from centre_invoice_lines x join centre_invoices i on i.id = x.invoice_id and i.org_id = x.org_id where x.lesson_id = l.id and i.status <> 'void');
    if n > 0 then reasons := array_append(reasons, n || case when n = 1 then ' lesson hasn''t' else ' lessons haven''t' end || ' been invoiced yet. Run the invoice run first.'); end if;
    select count(*) into n from lessons l where l.org_id = org and l.student_id = p_student and l.lesson_date <= endd and l.status = 'cancelled' and l.compensation is null;
    if n > 0 then reasons := array_append(reasons, 'A cancelled lesson is still waiting for its charge.'); end if;
  end if;

  -- what the family still owes (the deposit may be kept against it)
  select coalesce(sum(b.balance_cents), 0)::bigint,
         coalesce(jsonb_agg(jsonb_build_object('id', i.id, 'number', i.number_text, 'balance_cents', b.balance_cents) order by i.issue_date, i.number_seq), '[]'::jsonb)
    into unpaid, unpaid_list
    from centre_invoices i, lateral centre_balance_rows(org, array[i.id]) b
   where i.org_id = org and i.status = 'issued' and i.kind not in ('credit_note', 'deposit') and b.balance_cents > 0
     and (case when scope_student is not null then i.student_id = scope_student
               else (i.household_id = hh or (i.household_id is null and i.student_id in (select s2.id from students s2 where s2.household_id = hh and s2.org_id = org))) end);

  short := case when notice_days > 0 and p_notice_given_on is not null and endd is not null then (endd - p_notice_given_on) < notice_days end;
  state := case when held <= 0 and open_id is null then 'nothing_held' when open_id is not null then 'open_refund' when cardinality(reasons) > 0 then 'waiting' when avail <= 0 then 'nothing_held' else 'ready' end;
  if rel <> 'admin_decides' then
    sug_f := case when coalesce(short, false) then avail else 0 end;
    sug_s := case when rel = 'refund_less_unpaid' and not d.taxable then least(avail - sug_f, unpaid) else 0 end;
    sug_r := avail - sug_f - sug_s;
  end if;
  note := case when d.taxable and rel = 'refund_less_unpaid' and unpaid > 0 then 'This deposit carried GST, so it can''t be kept against invoices: refund it and let the family pay the invoices.'
               when notice_days > 0 and p_notice_given_on is null then 'Type the day the family gave notice to see whether the deposit is kept.'
               when coalesce(short, false) then 'Less than ' || notice_days || ' days’ notice was given, so the centre''s rule suggests keeping the deposit. A kept deposit becomes income: ask your accountant whether GST applies.' end;
  return jsonb_build_object('today', today, 'student_id', p_student, 'name', st.name, 'household_id', hh, 'state', state, 'waiting', to_jsonb(reasons),
    'held_cents', held, 'reserved_cents', resv, 'available_cents', avail, 'taxable', d.taxable, 'unpaid_cents', unpaid, 'unpaid_invoices', unpaid_list,
    'release_rule', rel, 'approver_rule', rule, 'notice_days', notice_days, 'notice_given_on', p_notice_given_on, 'notice_needed', notice_days > 0 and p_notice_given_on is null,
    'notice_short', short, 'lesson_end', endd, 'open_refund_id', open_id, 'note', note,
    'suggest', case when rel = 'admin_decides' then null else jsonb_build_object('refund_cents', sug_r, 'forfeit_cents', sug_f, 'set_off_cents', sug_s) end,
    'can_request', state = 'ready' and centre_deposit_can_start(org, today), 'start_rule', centre_deposit_start_rule(org, today));   -- B9-FIX D1
end $$;

create or replace function public.centre_deposit_refund_request(p_student uuid, p_refund_cents bigint, p_forfeit_cents bigint, p_set_off_cents bigint,
  p_notice_given_on date, p_payee text, p_reason text, p_request_key text default null)
returns jsonb language plpgsql security definer set search_path = public, pg_temp as $$
declare org uuid; today date; st students; d centre_deposits; pr jsonb; why text := nullif(btrim(coalesce(p_reason, '')), ''); payee text := nullif(btrim(coalesce(p_payee, '')), '');
  key text := nullif(btrim(coalesce(p_request_key, '')), ''); f bigint := coalesce(p_forfeit_cents, 0); so bigint := coalesce(p_set_off_cents, 0); rf bigint := coalesce(p_refund_cents, 0);
  prior centre_refunds; rid uuid := gen_random_uuid(); gst bigint; s jsonb;
begin
  if auth.uid() is null then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  select * into st from students where id = p_student;
  if st.id is null then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  org := st.org_id; today := centre_refund_gate(org, 'deposit_start');   -- B9-FIX D1: the centre decides who may start
  if rf < 0 or f < 0 or so < 0 then raise exception 'BAD_VALUE: amounts can''t be negative' using errcode = 'P0001'; end if;
  if rf + f + so <= 0 then raise exception 'BAD_VALUE: choose how much to refund, keep or set off' using errcode = 'P0001'; end if;
  if why is null then raise exception 'REASON_REQUIRED: say why (kept in the record)' using errcode = 'P0001'; end if;
  if length(why) > 300 or length(coalesce(payee, '')) > 120 or length(coalesce(key, '')) > 80 then raise exception 'TOO_LONG: keep the reason under 300 and the name under 120 characters' using errcode = 'P0001'; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_student::text, 6));
  if key is not null then
    select * into prior from centre_refunds where org_id = org and request_key = key;
    if prior.id is not null then
      if prior.kind <> 'deposit' or prior.student_id is distinct from p_student or prior.refund_cents <> rf or prior.forfeit_cents <> f or prior.set_off_cents <> so then
        raise exception 'BAD_VALUE: that request key was used for something else' using errcode = 'P0001'; end if;
      return centre_refund_json(prior.id) || jsonb_build_object('already', true);
    end if;
  end if;
  pr := centre_deposit_release_proposal(p_student, p_notice_given_on);
  if pr->>'state' = 'no_deposit' then raise exception 'NO_DEPOSIT: this student has no deposit' using errcode = 'P0001'; end if;
  if pr->>'state' = 'open_refund' then
    -- a second press of the same request (no key) must do nothing twice: answer with the refund that is already open when it is the same
    select * into prior from centre_refunds where id = (pr->>'open_refund_id')::uuid;
    if prior.refund_cents = rf and prior.forfeit_cents = f and prior.set_off_cents = so then return centre_refund_json(prior.id) || jsonb_build_object('already', true); end if;
    raise exception 'OPEN_REFUND: a refund for this deposit is already in progress; finish or cancel it first' using errcode = 'P0001';
  end if;
  if pr->>'state' = 'nothing_held' then raise exception 'DEPOSIT_SHORT: nothing is held for this student, so there is nothing to refund' using errcode = '23514'; end if;
  if pr->>'state' = 'waiting' then raise exception 'NOT_READY: %', (pr->'waiting'->>0) using errcode = '42501'; end if;
  if rf + f + so > (pr->>'available_cents')::bigint then
    raise exception 'DEPOSIT_SHORT: only % is held and free to release (you asked for %)', centre_fmt_money((pr->>'available_cents')::bigint), centre_fmt_money(rf + f + so) using errcode = '23514'; end if;
  select * into d from centre_deposits where org_id = org and student_id = p_student;
  if so > 0 and d.taxable then raise exception 'NOT_ALLOWED: this deposit carried GST, so it can''t be kept against invoices. Refund it and let the family pay the invoices.' using errcode = '42501'; end if;
  if so > (pr->>'unpaid_cents')::bigint then
    raise exception 'NOT_ALLOWED: the family owes only % on open invoices, so you can''t keep % against them', centre_fmt_money((pr->>'unpaid_cents')::bigint), centre_fmt_money(so) using errcode = '42501'; end if;
  s := org_settings_on(org, today);
  gst := centre_deposit_gst_share(d.id, org, rf);
  insert into centre_refunds(id, org_id, kind, student_id, household_id, deposit_id, refund_cents, forfeit_cents, set_off_cents, held_cents, taxable, gst_cents, release_rule,
                             notice_days, notice_given_on, lesson_end, payer_name, reason, request_key, requested_on)
  values (rid, org, 'deposit', p_student, st.household_id, d.id, rf, f, so, (pr->>'held_cents')::bigint, d.taxable, gst, pr->>'release_rule',
          nullif((pr->>'notice_days')::int, 0), p_notice_given_on, st.end_date, payee, why, key, today);
  insert into audit_log(org_id, actor, action, table_name, row_id, before, after)
  values (org, auth.uid(), 'centre_refund_request', 'centre_refunds', rid::text, null,
          jsonb_build_object('kind', 'deposit', 'refund_cents', rf, 'forfeit_cents', f, 'set_off_cents', so, 'held_cents', (pr->>'held_cents')::bigint, 'gst_cents', gst));
  return centre_refund_json(rid) || jsonb_build_object('already', false);
end $$;

-- ---------------------------------------------------------------- 4. F13: which money pages may the caller open? (the page shows a short message when none)
create or replace function public.centre_money_access(p_org uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  if auth.uid() is null or not org_can_read(p_org) or org_is_solo(p_org) then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  return jsonb_build_object('issue_invoices', org_can(p_org, 'issue_invoices'), 'record_payments', org_can(p_org, 'record_payments'), 'view_revenue', org_can(p_org, 'view_revenue'),
                            'deposit_refund_start', centre_deposit_can_start(p_org, (now() at time zone (select o.timezone from organisations o where o.id = p_org))::date));
end $$;
revoke all on function public.centre_money_access(uuid) from public, anon;
grant execute on function public.centre_money_access(uuid) to authenticated;


-- ---------------------------------------------------------------- 5. Add past lessons
create or replace function public.staff_past_lessons_plan(p_org uuid, p_student uuid, p_tutor uuid, p_items jsonb, p_confirm_holidays boolean,
                                                          p_allow_closed boolean, p_today date) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare cfg jsonb := org_settings_on(p_org, p_today); allowed int; st students; tz text; created date; bstart date; lastl lessons; sl recurring_slots;
        it jsonb; i int := 0; d date; s time; e time; mins int; v_rate numeric; subj text; amt numeric; code text; msg text; hol boolean; closed boolean;
        ex_id uuid; ex_start time; ex_end time; ex_tname text; ex_exact boolean; ex_status text; ex_att text; seen text[] := '{}'; k text; rows jsonb := '[]'::jsonb; stt text; raw text; hname text;
begin
  allowed := coalesce((cfg #>> '{lessons,backfill_allowed_days}')::int, 31);
  if allowed < 1 then
    raise exception 'BACKFILL_OFF: this centre hasn''t switched on adding past lessons (Settings, Lessons: "days staff may add past lessons")' using errcode = 'P0001'; end if;
  if p_items is null or jsonb_typeof(p_items) <> 'array' or jsonb_array_length(p_items) < 1 then
    raise exception 'BAD_ITEMS: pick at least one lesson' using errcode = 'P0001'; end if;
  if jsonb_array_length(p_items) > 62 then
    raise exception 'BAD_ITEMS: add at most 62 lessons at a time' using errcode = 'P0001'; end if;
  select * into st from students where id = p_student and org_id = p_org;
  if not found then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  select o.timezone into tz from organisations o where o.id = p_org;
  created := (st.created_at at time zone tz)::date;
  if to_regprocedure('public.org_billing_start(uuid)') is not null then
    execute 'select public.org_billing_start($1)' into bstart using p_org;                    -- import stage A; absent = no cut-off
  end if;
  select * into lastl from lessons where org_id = p_org and student_id = p_student and rate is not null order by lesson_date desc, start_time desc limit 1;

  for it in select value from jsonb_array_elements(p_items) loop
    i := i + 1; code := null; msg := null; hol := false; closed := false; stt := 'new'; v_rate := null; subj := null; amt := null; d := null; s := null; e := null; mins := null;
    sl := null; ex_id := null; ex_start := null; ex_end := null; ex_tname := null; ex_exact := null; ex_status := null; ex_att := null;
    begin
      d := (it->>'date')::date; s := (it->>'start')::time; e := (it->>'end')::time;
      if d is null or s is null or e is null then raise exception 'x'; end if;
    exception when others then
      code := 'BAD_ITEM'; msg := 'Each lesson needs a date, a start time and an end time.';
    end;
    if code is null then
      mins := (extract(epoch from (e - s)) / 60)::int;
      if mins < 15 or mins > 480 then code := 'BAD_TIME'; msg := 'A lesson lasts 15 minutes to 8 hours, and ends after it starts.'; end if;
    end if;
    if code is null then                                                                        -- price per hour: typed, else the weekly slot, else the last lesson
      raw := nullif(trim(coalesce(it->>'rate', '')), '');
      if raw is not null then
        begin v_rate := raw::numeric; exception when others then code := 'BAD_RATE'; msg := 'The price per hour must be a number between 0 and 1000.'; end;
      else
        select x.* into sl from recurring_slots x where x.org_id = p_org and x.student_id = p_student and x.active
           and x.weekday = extract(isodow from d)::int - 1 and x.start_time = s limit 1;
        v_rate := coalesce(sl.rate, lastl.rate);
        if v_rate is null then code := 'NO_PRICE'; msg := 'Type the price per hour: this student has no weekly lesson or earlier lesson to take it from.'; end if;
      end if;
      if code is null and (v_rate < 0 or v_rate > 1000) then code := 'BAD_RATE'; msg := 'The price per hour must be a number between 0 and 1000.'; end if;
    end if;
    if code is null then
      subj := nullif(trim(coalesce(it->>'subject', '')), '');
      if subj is null then
        if sl.id is null then select x.* into sl from recurring_slots x where x.org_id = p_org and x.student_id = p_student and x.active
                                 and x.weekday = extract(isodow from d)::int - 1 and x.start_time = s limit 1; end if;
        subj := coalesce(sl.subject, lastl.subject);
      end if;
      if length(coalesce(subj, '')) > 60 then code := 'BAD_ITEM'; msg := 'The subject is too long (60 characters at most).'; end if;
      v_rate := round(v_rate, 2); amt := round(v_rate * mins / 60.0, 2);
    end if;

    if code is null and d >= p_today then
      code := 'NOT_PAST'; msg := 'Only days before today can be added here. Today and later lessons come from "Create lessons".';
    end if;
    if code is null then
      k := d::text || ' ' || s::text;
      if k = any(seen) then stt := 'there'; code := 'DUPLICATE'; msg := 'The same lesson is in the list twice; it is made once.';
      else seen := seen || k; end if;
    end if;
    if code is null then                                                                         -- an existing lesson of this student at an overlapping time
      select l.id, l.start_time, l.end_time, m.display_name, (l.start_time = s and l.taught_by is not distinct from p_tutor), l.status, l.attendance
        into ex_id, ex_start, ex_end, ex_tname, ex_exact, ex_status, ex_att
        from lessons l left join memberships m on m.id = l.taught_by and m.org_id = l.org_id
       where l.org_id = p_org and l.student_id = p_student and l.lesson_date = d and not (l.status = 'cancelled' and l.attendance is null)
         and l.start_time < e and l.end_time > s
       order by (l.start_time = s and l.taught_by is not distinct from p_tutor) desc, l.start_time limit 1;
      if ex_id is not null and ex_exact then stt := 'there'; code := 'THERE'; msg := 'Already on the timetable: ' || to_char(d, 'FMDy FMDD Mon') || ', ' || to_char(ex_start, 'HH24:MI') || ' to ' || to_char(ex_end, 'HH24:MI')
                                                                       || case when ex_tname is not null then ' with ' || ex_tname else '' end
                                                                       || case when ex_att is not null then ', marked ' || replace(ex_att, '_', ' ') when ex_status = 'cancelled' then ', cancelled' else '' end
                                                                       || '. Nothing to add.'; /* B9-FIX F11: say which lesson */ end if;
    end if;
    if code is null then
      if d < p_today - allowed then
        code := 'TOO_OLD'; msg := 'This centre lets staff add lessons up to ' || allowed || ' days back (' || to_char(p_today - allowed, 'DD Mon YYYY') || ' onward).';
      elsif d < created - allowed then
        code := 'BEFORE_STUDENT_START'; msg := 'This is too long before the student was added on ' || to_char(created, 'DD Mon YYYY') || ' (the limit is ' || allowed || ' days before).';
      elsif st.end_date is not null and d > st.end_date then
        code := 'AFTER_END'; msg := 'The student''s lessons ended on ' || to_char(st.end_date, 'DD Mon YYYY') || '.';
      elsif bstart is not null and d < bstart then
        code := 'BEFORE_BILLING_START'; msg := 'Billing for this centre starts from ' || to_char(bstart, 'DD Mon YYYY') || ', so earlier lessons can''t be added.';
      end if;
    end if;
    if code is null then
      closed := exists (select 1 from platform_fee_snapshots f where f.org_id = p_org and f.month > date_trunc('month', d)::date);
      if closed and not p_allow_closed then
        code := 'FEE_MONTH_CLOSED'; msg := 'The fee for ' || to_char(d, 'FMMonth YYYY') || ' is already closed. Only the centre owner can add lessons to it.';
      end if;
    end if;
    if code is null then
      select h.name into hname from holidays h where h.org_id = p_org and h.branch_id is null and d between h.starts_on and h.ends_on order by h.starts_on limit 1;
      hol := found;
      if hol and not coalesce(p_confirm_holidays, false) then
        code := 'HOLIDAY'; msg := 'That day is a centre holiday (' || hname || '). Confirm to add it anyway.';
      end if;
    end if;
    if code is null and ex_id is not null and not coalesce(ex_exact, false) then
      code := 'CLASH'; msg := 'This student already has a lesson then (' || to_char(ex_start, 'HH24:MI') || ' to ' || to_char(ex_end, 'HH24:MI')
                                || case when ex_tname is not null then ' with ' || ex_tname else '' end || ').';
    end if;
    if code is not null and stt = 'new' then stt := 'refused'; end if;
    rows := rows || jsonb_build_object('idx', i, 'date', d, 'start', s, 'end', e, 'minutes', mins, 'rate', v_rate, 'amount', amt,
              'amount_cents', case when amt is null then null else round(amt * 100)::bigint end, 'subject', subj, 'state', stt, 'code', code, 'message', msg,
              'holiday', hol, 'fee_month_closed', closed);
  end loop;
  return jsonb_build_object('allowed_days', allowed, 'rows', rows);
end $$;

create or replace function public.staff_past_lessons_options(p_org uuid, p_student uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare today date := staff_slots_gate(p_org, false); can_add boolean := org_can(p_org, 'manage_timetable'); cfg jsonb := org_settings_on(p_org, today);
        allowed int; st students; tz text; created date; bstart date; lastl lessons; slots jsonb; tutors jsonb; deftutor uuid; closed_before date; is_owner boolean;
begin
  select * into st from students where id = p_student and org_id = p_org;
  if not found then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  allowed := coalesce((cfg #>> '{lessons,backfill_allowed_days}')::int, 31);
  select o.timezone into tz from organisations o where o.id = p_org;
  created := (st.created_at at time zone tz)::date;
  if to_regprocedure('public.org_billing_start(uuid)') is not null then execute 'select public.org_billing_start($1)' into bstart using p_org; end if;
  select * into lastl from lessons where org_id = p_org and student_id = p_student and rate is not null order by lesson_date desc, start_time desc limit 1;
  select max(f.month) into closed_before from platform_fee_snapshots f where f.org_id = p_org;
  is_owner := exists (select 1 from memberships m where m.org_id = p_org and m.user_id = auth.uid() and m.status = 'active' and m.role = 'owner');
  select coalesce(jsonb_agg(jsonb_build_object('weekday', x.weekday, 'start', x.start_time, 'end', x.end_time, 'subject', x.subject,
                                               'rate', case when can_add then x.rate end, 'tutor_id', x.taught_by) order by x.weekday, x.start_time), '[]'::jsonb) into slots
    from recurring_slots x where x.org_id = p_org and x.student_id = p_student and x.active;
  select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'name', coalesce(m.display_name, 'Tutor')) order by m.display_name, m.id), '[]'::jsonb) into tutors
    from memberships m where m.org_id = p_org and m.role in ('tutor', 'staff', 'owner') and m.status in ('active', 'invited')
     and (m.role = 'tutor'                                                                   -- B9-FIX D3: tutors always; staff and the owner only when they teach here:
          or exists (select 1 from lessons l where l.org_id = p_org and l.taught_by = m.id)                        -- they have taught a lesson,
          or exists (select 1 from recurring_slots x where x.org_id = p_org and x.taught_by = m.id and x.active)   -- have a weekly slot,
          or exists (select 1 from student_tutors t where t.org_id = p_org and t.membership_id = m.id and t.active));  -- or are assigned to a student
  select coalesce((select x.taught_by from recurring_slots x where x.org_id = p_org and x.student_id = p_student and x.active and x.taught_by is not null order by x.created_at limit 1),
                  (select st2.membership_id from student_tutors st2 where st2.org_id = p_org and st2.student_id = p_student and st2.active order by st2.since limit 1),
                  lastl.taught_by) into deftutor;
  return jsonb_build_object('today', today, 'enabled', allowed >= 1, 'allowed_days', allowed, 'can_add', can_add, 'is_owner', is_owner,
    'earliest', greatest(today - allowed, created - allowed, coalesce(bstart, date '1900-01-01')), 'billing_start', bstart,
    'student', jsonb_build_object('id', st.id, 'name', st.name, 'level', st.level, 'created', created, 'end_date', st.end_date),
    'slots', slots, 'tutors', tutors, 'default_tutor', deftutor,
    'last_rate', case when can_add then lastl.rate end, 'last_subject', lastl.subject, 'fee_closed_before', closed_before,
    'remarks_required', coalesce((cfg #>> '{lessons,remarks,required}')::boolean, false));
end $$;

-- ---------------------------------------------------------------- 6. F4: is "Add past lessons" switched on? (the button is hidden when not)
create or replace function public.staff_past_lessons_enabled(p_org uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare today date := staff_slots_gate(p_org, false); allowed int := coalesce((org_settings_on(p_org, today) #>> '{lessons,backfill_allowed_days}')::int, 31);
begin
  return jsonb_build_object('enabled', allowed >= 1, 'allowed_days', allowed, 'can_add', org_can(p_org, 'manage_timetable'));
end $$;
revoke all on function public.staff_past_lessons_enabled(uuid) from public, anon;
grant execute on function public.staff_past_lessons_enabled(uuid) to authenticated;
