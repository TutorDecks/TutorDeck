-- STD3 (branch claude/std3-centre-sync): Year · Stream · Subject for tuition CENTRES. LAST link of the chain, after year_stream.
-- Run on DEV with docs/orchestrator/dev-apply-pack-std3.sql; the LIVE pack carries it too (nothing on LIVE reads it until the centre migrations are there).
--
-- What it does (design: docs/orchestrator/YEAR-STREAM-SUBJECT-DESIGN.md, section 5 and decision D6):
--   * New centre setting classes.stream_mode ('standard' default | 'own' | 'off') and classes.own_streams (a comma list: up to 30 names, 1-20 characters each),
--     validated in org_validate_settings (read as of TODAY). 'off': staff can't type a stream (STREAMS_OFF); rows that already have one keep it.
--   * Staff slot form / past-lesson form can set a stream (staff_save_slot's new last parameter p_stream; a past-lesson item's "stream"). Every function that
--     COPIES a slot or lesson now copies the stream too (generate, add a student to a class, make-up, a tutor's own generate, a tutor's slot change from a day),
--     so a stream is never lost on the way.
--   * Staff lists and the tutor screens return it as a plain text label: staff_slots, staff_timetable, staff_lessons, staff_pending_charges, tutor_my_schedule,
--     tutor_my_slots and tutor_my_lessons (one new LAST column `stream`; explicit column lists stay, nothing about money is added).
--   * What parents read: a centre invoice line reads "Maths G2 · Sec 2 · Mon 05 Jan, 4:00pm" (subject + stream, then the year), the WhatsApp reminder's
--     {subject} blank is "Maths G2". Issued documents and lines never change; only lines made from now on.
--   * Not here (see the README): the import's optional stream column, the data export's dictionary, a stream-based fee or pay rule (never).
-- Replaced-function chain: every function below is the NEWEST version in the chain (read from a database with every earlier migration applied by
-- tools/build-std3-migration.py), with only the lines for the stream added. A later migration that replaces one of them must copy THIS version.
-- Safe to run twice. Undo: db/migration_std3_centre_down.sql (puts every function back exactly; drops the four helpers).

-- ---------------------------------------------------------------- 1. helpers (new)
-- A stream as the database keeps it: spaces squeezed, the letter codes upper-cased (G1-G3, H1-H3, SL, HL), empty = null, 20 characters at most.
create or replace function public.std3_stream(p_stream text) returns text
language plpgsql immutable set search_path = public as $$
declare v text := nullif(btrim(regexp_replace(coalesce(p_stream, ''), '\s+', ' ', 'g')), '');
begin
  if v is null then return null; end if;
  if char_length(v) > 20 then raise exception 'BAD_STREAM: the stream is too long (20 characters at most)' using errcode = 'P0001'; end if;
  if v ~* '^(G[1-3]|H[1-3]|SL|HL)$' then v := upper(v); end if;
  return v;
end $$;

-- The same, for a person typing it at a centre: refused while that centre has streams switched off (classes.stream_mode = 'off', read as of the day).
create or replace function public.std3_stream_in(p_org uuid, p_day date, p_stream text) returns text
language plpgsql stable set search_path = public as $$
declare v text := std3_stream(p_stream);
begin
  if v is not null and coalesce(org_settings_on(p_org, coalesce(p_day, current_date)) #>> '{classes,stream_mode}', 'standard') = 'off' then
    raise exception 'STREAMS_OFF: this centre doesn''t use streams (Centre settings, Lessons)' using errcode = 'P0001'; end if;
  return v;
end $$;

-- A year without a stream code on it: "Sec 4 G3" -> "Sec 4", "G2" -> "" (the same rule as assets/js/stream-core.js, splitLevel).
create or replace function public.std3_year(p_level text) returns text
language sql immutable set search_path = public as $$
  select case when btrim(coalesce(p_level, '')) ~* '^(G[1-3]|H[1-3]|SL|HL|Core|Extended|Foundation|Standard)$' then ''
              else btrim(regexp_replace(btrim(regexp_replace(coalesce(p_level, ''), '\s+', ' ', 'g')), '\s+(G[1-3]|H[1-3]|SL|HL)$', '', 'i')) end
$$;

-- "Maths" + "G2" -> "Maths G2" (what a parent reads); a subject that already ends with the stream, or several subjects, are left as they are.
create or replace function public.std3_subject_label(p_subject text, p_stream text) returns text
language sql immutable set search_path = public as $$
  select case when nullif(btrim(coalesce(p_subject, '')), '') is null and nullif(btrim(coalesce(p_stream, '')), '') is null then null
              when nullif(btrim(coalesce(p_stream, '')), '') is null or p_subject ~ '\s\+\s' then nullif(btrim(coalesce(p_subject, '')), '')
              when btrim(coalesce(p_subject, '')) ~* ('(^|\s)' || regexp_replace(btrim(p_stream), '([^A-Za-z0-9 ])', '\\\1', 'g') || '$') then btrim(p_subject)
              else btrim(coalesce(nullif(btrim(coalesce(p_subject, '')), ''), 'Lesson') || ' ' || btrim(p_stream)) end
$$;
revoke all on function public.std3_stream(text), public.std3_stream_in(uuid, date, text), public.std3_year(text), public.std3_subject_label(text, text) from public, anon, authenticated;

-- ---------------------------------------------------------------- 2. the functions that change
drop function if exists public.staff_save_slot(uuid,uuid,uuid[],integer,time without time zone,time without time zone,uuid,text,numeric);
drop function if exists public.staff_save_slot_core(uuid,uuid,uuid[],integer,time without time zone,time without time zone,uuid,text,numeric);
drop function if exists public.tutor_my_lessons(date,date);
drop function if exists public.tutor_my_slots();

CREATE OR REPLACE FUNCTION public.org_validate_settings(s jsonb)
 RETURNS void
 LANGUAGE plpgsql
 IMMUTABLE
 SET search_path TO 'public'
AS $function$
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
    ('{lessons,max_changes_per_month}', 0, 500, 'Changes per tutor per month must be 0-500 (0 = no limit)'),
    ('{tutors,leave_min_notice_days}', 0, 365, 'Notice for a tutor leaving must be 0-365 days')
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
  -- T41 (WhatsApp to families and staff). Every key is optional; a key that is present must be right. EVERYTHING defaults to off. assets/js/org-settings.js has the labels and defaults and
  -- assets/js/whatsapp-core.js the field lists (tests/org-settings.test.js and tests/whatsapp-core.test.js compare them with this).
  if s#>'{whatsapp}' is not null and jsonb_typeof(s#>'{whatsapp}') not in ('object','null') then raise exception 'WhatsApp settings are malformed'; end if;
  foreach k in array array['{whatsapp,enabled}','{whatsapp,test_mode}','{whatsapp,lesson_reminder,enabled}','{whatsapp,overdue,enabled}','{whatsapp,receipt,enabled}','{whatsapp,absence,enabled}',
      '{whatsapp,staff_alert,enabled}','{whatsapp,staff_alert,on_move}','{whatsapp,staff_alert,on_cancel}','{whatsapp,staff_alert,on_add}','{whatsapp,quiet_hours,enabled}'] loop
    v := s #> k::text[];
    if v is not null and jsonb_typeof(v) not in ('boolean','null') then raise exception 'Setting % must be yes or no', k; end if;
  end loop;
  if s#>>'{whatsapp,invoice,mode}' is not null and s#>>'{whatsapp,invoice,mode}' not in ('off','staff_send','auto_on_issue') then raise exception 'Unknown WhatsApp invoice sending setting'; end if;
  for r in select * from (values
    ('{whatsapp,lesson_reminder,hours_before}', 1, 72, 'Send the lesson reminder 1-72 hours before the lesson'),
    ('{whatsapp,overdue,first_after_days}', 1, 90, 'Send the first WhatsApp reminder 1-90 days after the due date'),
    ('{whatsapp,overdue,repeat_days}', 0, 90, 'Repeat WhatsApp reminders every 0-90 days (0 = only one reminder)'),
    ('{whatsapp,overdue,max_count}', 1, 10, 'Send 1-10 WhatsApp reminders at most'),
    ('{whatsapp,daily_cap}', 1, 1000, 'WhatsApp messages per day must be 1-1000'),
    ('{whatsapp,per_hour}', 1, 1000, 'WhatsApp messages per hour must be 1-1000')
  ) as c(p, lo, hi, msg) loop
    v := s #> r.p::text[];
    if v is not null and jsonb_typeof(v) <> 'null' and not (case when jsonb_typeof(v) = 'number' and v::text ~ '^[0-9]{1,4}$'
         then (v#>>'{}')::bigint between r.lo and r.hi else false end) then
      raise exception '%', r.msg; end if;
  end loop;
  foreach k in array array['from','to'] loop
    v := s #> array['whatsapp','quiet_hours',k];
    if v is not null and jsonb_typeof(v) <> 'null' and (jsonb_typeof(v) <> 'string' or (v#>>'{}') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$') then
      raise exception 'Quiet hours must be times like 21:00 and 08:00'; end if;
  end loop;
  v := s #> '{whatsapp,staff_alert,number}';
  if v is not null and jsonb_typeof(v) <> 'null' and (jsonb_typeof(v) <> 'string' or ((v#>>'{}') <> '' and (v#>>'{}') !~ '^\+[1-9][0-9]{7,14}$')) then
    raise exception 'The staff alert number must start with + and the country code, like +6591234567'; end if;
  -- the centre's own template names and which {field} fills each {{n}} of the template (positional variables)
  if s#>'{whatsapp,templates}' is not null and jsonb_typeof(s#>'{whatsapp,templates}') not in ('object','null') then raise exception 'WhatsApp template settings are malformed'; end if;
  foreach k in array array['lesson_reminder','invoice','overdue','receipt','absence','staff_alert'] loop
    v := s #> array['whatsapp','templates',k];
    if v is not null and jsonb_typeof(v) <> 'null' then
      if jsonb_typeof(v) <> 'object' then raise exception 'WhatsApp template settings are malformed'; end if;
      tp := v->>'name';
      if tp is not null and tp !~ '^[a-z0-9_]{0,80}$' then raise exception 'A WhatsApp template name uses only small letters, numbers and underscores'; end if;
      tp := v->>'language';
      if tp is not null and tp !~ '^([a-z]{2}(_[A-Z]{2})?)?$' then raise exception 'A WhatsApp template language looks like en or en_GB'; end if;
      if v->'vars' is not null and jsonb_typeof(v->'vars') <> 'null' then
        if jsonb_typeof(v->'vars') <> 'array' or jsonb_array_length(v->'vars') > 8 then raise exception 'A WhatsApp template can fill 0-8 fields'; end if;
        if exists (select 1 from jsonb_array_elements(v->'vars') e where jsonb_typeof(e) <> 'string' or not ((e#>>'{}') = any (public.wa_allowed_fields(k)))) then
          raise exception 'WhatsApp wording can only use these fields for %: %', replace(k, '_', ' '), array_to_string(public.wa_allowed_fields(k), ' '); end if;
      end if;
    end if;
  end loop;
  if coalesce((s#>>'{whatsapp,enabled}')::boolean, false) and (coalesce(s#>>'{whatsapp,invoice,mode}', 'off') <> 'off' or coalesce((s#>>'{whatsapp,overdue,enabled}')::boolean, false))
     and coalesce((s#>>'{invoicing,delivery,share_link}')::boolean, true) = false then
    raise exception 'WhatsApp invoice messages need the shareable invoice link switched on'; end if;
  -- T6.5 (a tutor changes or stops their own weekly slot from a day; tutors tapping to contact parents). Every key is optional; a key that is present must be right.
  -- assets/js/org-settings.js has the labels and defaults (tests/org-settings.test.js compares the values with this). Read as of TODAY.
  if s#>'{tutor_edit}' is not null and jsonb_typeof(s#>'{tutor_edit}') not in ('object','null') then raise exception 'Tutor weekly-slot settings are malformed'; end if;
  if s#>'{tutors}' is not null and jsonb_typeof(s#>'{tutors}') not in ('object','null') then raise exception 'Tutor settings are malformed'; end if;
  foreach k in array array['{tutor_edit,change_notice_days}','{tutor_edit,stop_notice_days}'] loop
    v := s #> k::text[];
    if v is not null and jsonb_typeof(v) <> 'null' and not (case when jsonb_typeof(v) = 'number' and v::text ~ '^[0-9]{1,3}$' then (v#>>'{}')::bigint between 0 and 180 else false end) then
      raise exception 'Notice for a tutor''s weekly-slot change or stop must be 0-180 days'; end if;
  end loop;
  if coalesce(nullif(s#>>'{tutor_edit,stop_notice_days}', '')::int, 14) < coalesce(nullif(s#>>'{tutor_edit,change_notice_days}', '')::int, 7) then
    raise exception 'Stopping a weekly slot needs at least as many days of notice as changing it'; end if;
  if s#>>'{tutor_edit,inside_notice}' is not null and s#>>'{tutor_edit,inside_notice}' not in ('request','refuse') then raise exception 'Unknown rule for a weekly-slot change inside the notice'; end if;
  if s#>>'{tutors,may_contact_parents}' is not null and s#>>'{tutors,may_contact_parents}' not in ('off','tap_to_contact') then raise exception 'Unknown rule for tutors contacting parents'; end if;
  if s#>>'{tutors,leave_requires_pay_settled}' is not null and s#>>'{tutors,leave_requires_pay_settled}' not in ('warn','block') then raise exception 'Unknown rule for a tutor leaving while pay is unsettled'; end if;   -- T24c.5  -- STD3: which stream chips the centre offers (read as of today; a missing key means the standard list)
  if s#>>'{classes,stream_mode}' is not null and s#>>'{classes,stream_mode}' not in ('off','standard','own') then raise exception 'Unknown rule for streams on classes'; end if;
  if jsonb_typeof(s#>'{classes,own_streams}') is not null and jsonb_typeof(s#>'{classes,own_streams}') not in ('string','null') then raise exception 'Your own stream list must be text, separated by commas'; end if;
  if jsonb_typeof(s#>'{classes,own_streams}') = 'string' and (s#>>'{classes,own_streams}') <> '' then
    if exists (select 1 from regexp_split_to_table(s#>>'{classes,own_streams}', ',') x
                where btrim(regexp_replace(x, '\s+', ' ', 'g')) = '' or char_length(btrim(regexp_replace(x, '\s+', ' ', 'g'))) > 20)
       or (select count(*) from regexp_split_to_table(s#>>'{classes,own_streams}', ',') x) > 30 then
      raise exception 'Your own stream list: up to 30 names, each 1-20 characters, separated by commas'; end if;
  end if;
  if s#>>'{classes,stream_mode}' = 'own' and not exists (select 1 from regexp_split_to_table(coalesce(s#>>'{classes,own_streams}', ''), ',') x where btrim(x) <> '') then
    raise exception 'Type at least one stream for your own list, or pick the standard list'; end if;
end $function$;

CREATE OR REPLACE FUNCTION public.staff_save_slot_core(p_org uuid, p_slot uuid, p_students uuid[], p_weekday integer, p_start time without time zone, p_end time without time zone, p_tutor uuid DEFAULT NULL::uuid, p_subject text DEFAULT NULL::text, p_rate numeric DEFAULT NULL::numeric, p_stream text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare today date := staff_slots_gate(p_org, true); subj text := nullif(trim(coalesce(p_subject, '')), ''); mins int;
        sids uuid[]; sid uuid; sl recurring_slots; key uuid; owner_uid uuid; ids uuid[] := '{}'; sr students; clash text; new_id uuid; made int; r numeric(8,2);
        auto boolean; assigned jsonb := '[]'::jsonb; sname text; tname text; strm text;
begin
  if p_weekday is null or p_weekday < 0 or p_weekday > 6 then raise exception 'BAD_SLOT: pick a day of the week' using errcode = 'P0001'; end if;
  if p_start is null or p_end is null then raise exception 'BAD_TIME: give a start and an end time' using errcode = 'P0001'; end if;
  mins := (extract(epoch from (p_end - p_start)) / 60)::int;
  if mins <= 0 then raise exception 'BAD_TIME: the lesson must end after it starts' using errcode = 'P0001'; end if;
  if mins < 15 or mins > 480 then raise exception 'BAD_TIME: a lesson lasts 15 minutes to 8 hours' using errcode = 'P0001'; end if;
  if subj is not null and length(subj) > 60 then raise exception 'BAD_SLOT: the subject is too long (60 characters at most)' using errcode = 'P0001'; end if;
  if p_rate is not null and (p_rate < 0 or p_rate > 1000) then raise exception 'BAD_RATE: the rate per hour must be between 0 and 1000' using errcode = 'P0001'; end if;
  r := round(p_rate, 2);
  strm := std3_stream_in(p_org, today, p_stream);                                    -- STD3: cleaned, 20 characters at most, refused while the centre has streams off
  if p_tutor is not null and not exists (select 1 from memberships m where m.id = p_tutor and m.org_id = p_org and m.role in ('tutor', 'staff', 'owner') and m.status in ('active', 'invited')) then
    raise exception 'NOT_AVAILABLE: that person can''t be given lessons at this centre' using errcode = 'P0001'; end if;

  if p_slot is null then
    if p_rate is null then raise exception 'BAD_RATE: type the rate per hour' using errcode = 'P0001'; end if;
    select coalesce(array_agg(distinct x), '{}') into sids from unnest(coalesce(p_students, '{}')) x where x is not null;
    if coalesce(array_length(sids, 1), 0) < 1 then raise exception 'BAD_STUDENTS: pick at least one student' using errcode = 'P0001'; end if;
    if array_length(sids, 1) > 30 then raise exception 'BAD_STUDENTS: a class has at most 30 students' using errcode = 'P0001'; end if;
    select m.user_id into owner_uid from memberships m where m.org_id = p_org and m.role = 'owner' and m.status = 'active' and m.user_id is not null order by m.created_at limit 1;
    if owner_uid is null then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
    key := case when array_length(sids, 1) > 1 then gen_random_uuid() end;
    foreach sid in array sids loop
      select * into sr from students where id = sid and org_id = p_org;
      if not found then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
      if sr.end_date is not null and sr.end_date < today then raise exception 'STUDENT_ENDED: %''s lessons have ended', sr.name using errcode = 'P0001'; end if;
      select s2.name into clash from recurring_slots x join students s2 on s2.id = x.student_id
       where x.org_id = p_org and x.active and (x.stopped_from is null or x.stopped_from > today) and x.student_id = sid and x.weekday = p_weekday and x.start_time < p_end and x.end_time > p_start limit 1;
      if found then raise exception 'SLOT_CLASH: % already has a weekly lesson at that time', clash using errcode = 'P0001'; end if;
    end loop;
    foreach sid in array sids loop
      insert into recurring_slots(tutor_id, org_id, student_id, weekday, start_time, end_time, subject, stream, rate, level, split, taught_by, session_key)
      select owner_uid, p_org, s.id, p_weekday, p_start, p_end, subj, strm, r, s.level, 1, p_tutor, key from students s where s.id = sid and s.org_id = p_org
      returning id into new_id;
      ids := ids || new_id;
    end loop;
    insert into audit_log(org_id, actor, action, table_name, row_id, after)
    values (p_org, auth.uid(), 'staff_save_slot', 'recurring_slots', ids[1]::text,
            jsonb_build_object('added', true, 'slot_ids', ids, 'weekday', p_weekday, 'start', p_start, 'end', p_end, 'tutor', p_tutor, 'students', sids));
    -- THE TUTOR JOINS THE STUDENT'S ASSIGNED TUTORS (the centre can switch this off: lessons.auto_assign_tutors, default on, read as of today).
    -- Only ever ADDS: nobody is removed, and a tutor who is already assigned is left alone. The answer lists who was added so staff are told.
    auto := case when jsonb_typeof(org_settings_on(p_org, today) #> '{lessons,auto_assign_tutors}') = 'boolean'
                 then (org_settings_on(p_org, today) #>> '{lessons,auto_assign_tutors}')::boolean else true end;
    if p_tutor is not null and auto then
      select coalesce(m.display_name, 'Tutor') into tname from memberships m where m.id = p_tutor and m.org_id = p_org;
      foreach sid in array sids loop
        if not exists (select 1 from student_tutors x where x.org_id = p_org and x.student_id = sid and x.membership_id = p_tutor and x.active) then
          insert into student_tutors(org_id, student_id, membership_id, since, created_by) values (p_org, sid, p_tutor, today, auth.uid());
          select s.name into sname from students s where s.id = sid;
          assigned := assigned || jsonb_build_object('student_id', sid, 'student_name', sname, 'tutor_name', tname);
        end if;
      end loop;
      if jsonb_array_length(assigned) > 0 then
        insert into audit_log(org_id, actor, action, table_name, row_id, after)
        values (p_org, auth.uid(), 'staff_auto_assign_tutor', 'student_tutors', ids[1]::text, jsonb_build_object('tutor', p_tutor, 'assigned', assigned));
      end if;
    end if;
    return jsonb_build_object('slot_ids', ids, 'added', array_length(ids, 1), 'lessons_left', 0, 'assigned', assigned);
  end if;

  -- change
  if p_students is not null then raise exception 'BAD_STUDENTS: to change who is in a slot, stop it and add a new one' using errcode = 'P0001'; end if;
  select * into sl from recurring_slots where id = p_slot and org_id = p_org and active and (stopped_from is null or stopped_from > today);
  if not found then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  select coalesce(array_agg(x.id), '{}') into ids from recurring_slots x
   where x.org_id = p_org and x.active and (x.stopped_from is null or x.stopped_from > today) and (x.id = sl.id or (sl.session_key is not null and x.session_key = sl.session_key));
  for sid in select x.student_id from recurring_slots x where x.id = any(ids) loop
    select s2.name into clash from recurring_slots x join students s2 on s2.id = x.student_id
     where x.org_id = p_org and x.active and (x.stopped_from is null or x.stopped_from > today) and x.student_id = sid and not (x.id = any(ids)) and x.weekday = p_weekday and x.start_time < p_end and x.end_time > p_start limit 1;
    if found then raise exception 'SLOT_CLASH: % already has a weekly lesson at that time', clash using errcode = 'P0001'; end if;
  end loop;
  update recurring_slots set weekday = p_weekday, start_time = p_start, end_time = p_end, subject = subj, stream = case when p_stream is null then stream else strm end, rate = coalesce(r, rate), taught_by = p_tutor
   where id = any(ids);
  select count(*) into made from lessons l where l.org_id = p_org and l.slot_id = any(ids) and l.lesson_date >= today and l.attendance is null and l.status <> 'cancelled';
  insert into audit_log(org_id, actor, action, table_name, row_id, before, after)
  values (p_org, auth.uid(), 'staff_save_slot', 'recurring_slots', sl.id::text,
          jsonb_build_object('weekday', sl.weekday, 'start', sl.start_time, 'end', sl.end_time, 'tutor', sl.taught_by),
          jsonb_build_object('slot_ids', ids, 'weekday', p_weekday, 'start', p_start, 'end', p_end, 'tutor', p_tutor, 'rate_changed', p_rate is not null));
  return jsonb_build_object('slot_ids', ids, 'added', 0, 'lessons_left', made);
end $function$;

CREATE OR REPLACE FUNCTION public.staff_save_slot(p_org uuid, p_slot uuid, p_students uuid[], p_weekday integer, p_start time without time zone, p_end time without time zone, p_tutor uuid DEFAULT NULL::uuid, p_subject text DEFAULT NULL::text, p_rate numeric DEFAULT NULL::numeric, p_stream text DEFAULT NULL::text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare res jsonb; today date; auto boolean; ids uuid[]; sid uuid; tname text; sname text; assigned jsonb; n_already int := 0; n_missing int := 0; state text;
begin
  res := staff_save_slot_core(p_org, p_slot, p_students, p_weekday, p_start, p_end, p_tutor, p_subject, p_rate, p_stream);       -- every check, and a new slot's own auto-assign, happen there
  today := staff_slots_gate(p_org, true);
  if p_tutor is null then return res || jsonb_build_object('assign', jsonb_build_object('state', 'no_tutor')); end if;
  auto := case when jsonb_typeof(org_settings_on(p_org, today) #> '{lessons,auto_assign_tutors}') = 'boolean'
               then (org_settings_on(p_org, today) #>> '{lessons,auto_assign_tutors}')::boolean else true end;
  select coalesce(m.display_name, 'Tutor') into tname from memberships m where m.id = p_tutor and m.org_id = p_org;
  assigned := coalesce(res->'assigned', '[]'::jsonb);
  select coalesce(array_agg(x::uuid), '{}') into ids from jsonb_array_elements_text(coalesce(res->'slot_ids', '[]'::jsonb)) x;
  if p_slot is not null and auto then                                         -- a CHANGED slot: the new tutor joins the students' assigned tutors too (never removes anyone)
    for sid in select distinct x.student_id from recurring_slots x where x.id = any(ids) loop
      if not exists (select 1 from student_tutors x where x.org_id = p_org and x.student_id = sid and x.membership_id = p_tutor and x.active) then
        insert into student_tutors(org_id, student_id, membership_id, since, created_by) values (p_org, sid, p_tutor, today, auth.uid());
        select s.name into sname from students s where s.id = sid;
        assigned := assigned || jsonb_build_object('student_id', sid, 'student_name', sname, 'tutor_name', tname);
      end if;
    end loop;
    if jsonb_array_length(assigned) > 0 then
      insert into audit_log(org_id, actor, action, table_name, row_id, after)
      values (p_org, auth.uid(), 'staff_auto_assign_tutor', 'student_tutors', ids[1]::text, jsonb_build_object('tutor', p_tutor, 'assigned', assigned, 'on_change', true));
    end if;
  end if;
  select count(*) filter (where exists (select 1 from student_tutors x where x.org_id = p_org and x.student_id = z.student_id and x.membership_id = p_tutor and x.active)),
         count(*) filter (where not exists (select 1 from student_tutors x where x.org_id = p_org and x.student_id = z.student_id and x.membership_id = p_tutor and x.active))
    into n_already, n_missing from (select distinct x.student_id from recurring_slots x where x.id = any(ids)) z;
  n_already := greatest(n_already - jsonb_array_length(assigned), 0);
  state := case when jsonb_array_length(assigned) > 0 then 'added' when n_missing > 0 and not auto then 'off' when n_already > 0 then 'already' else 'none' end;
  return res || jsonb_build_object('assigned', assigned, 'assign', jsonb_build_object('state', state, 'tutor_name', tname, 'already', n_already, 'missing', n_missing));
end $function$;

CREATE OR REPLACE FUNCTION public.staff_generate_core(p_org uuid, f date, t date, skip boolean, p_slots uuid[])
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare res jsonb;
begin
  with days as (select d::date as d from generate_series(f, t, interval '1 day') d),
  cand as (
    select sl.id as slot_id, sl.session_key, sl.tutor_id, sl.student_id, sl.start_time, sl.end_time, sl.subject, sl.stream, sl.level, sl.rate, sl.split,
           days.d, st.end_date,
           (select m.id from memberships m where m.id = sl.taught_by and m.org_id = p_org and m.status <> 'disabled') as ok_tutor,
           exists (select 1 from holidays h where h.org_id = p_org and h.branch_id is null and days.d between h.starts_on and h.ends_on) as is_hol,
           exists (select 1 from lessons l where l.org_id = p_org
                    and ((l.slot_id = sl.id and l.slot_date = days.d)
                      or (l.student_id = sl.student_id and l.lesson_date = days.d and l.start_time = sl.start_time))) as there
      from recurring_slots sl
      join students st on st.id = sl.student_id and st.org_id = sl.org_id
      join days on (extract(isodow from days.d)::int - 1) = sl.weekday
     where sl.org_id = p_org and sl.active and (p_slots is null or sl.id = any(p_slots))
       and (sl.starts_on is null or days.d >= sl.starts_on) and (sl.stopped_from is null or days.d < sl.stopped_from)),
  cls as (
    select cand.*, case when end_date is not null and d > end_date then 'ended'
                        when there then 'there'
                        when is_hol and skip then 'holiday'
                        else 'new' end as kind
      from cand),
  ins as (
    insert into lessons(tutor_id, org_id, student_id, slot_id, lesson_date, slot_date, start_time, end_time, subject, stream, level, rate, split, amount,
                        status, paid, one_off, taught_by, session_id)
    select tutor_id, p_org, student_id, slot_id, d, d, start_time, end_time, subject, stream, level, rate, coalesce(split, 1),
           round(round(rate * (extract(epoch from (end_time - start_time)) / 3600)::numeric, 2) / greatest(coalesce(split, 1), 1), 2),
           'scheduled', false, false, ok_tutor,
           case when session_key is null then null else md5(session_key::text || d::text)::uuid end     -- the same for every student of the class on that day
      from cls where kind = 'new'
    returning id)
  select jsonb_build_object(
           'from', f, 'to', t,
           'created', (select count(*) from ins),
           'skipped', count(*) filter (where kind = 'there'),
           'holidays', count(distinct d) filter (where kind = 'holiday'),
           'ended', count(*) filter (where kind = 'ended'),
           'no_tutor', count(*) filter (where kind = 'new' and ok_tutor is null),
           'on_holiday', count(*) filter (where kind = 'new' and is_hol),
           'slots', (select count(*) from recurring_slots x where x.org_id = p_org and x.active and (x.stopped_from is null or x.stopped_from > f)))
    into res from cls;
  return res;
end $function$;

CREATE OR REPLACE FUNCTION public.staff_slot_student_core(p_org uuid, p_slot uuid, p_student uuid, p_action text, p_from date DEFAULT NULL::date, p_dry boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare today date := staff_slots_gate(p_org, true); f date := coalesce(p_from, today); sl recurring_slots; mine recurring_slots; st students;
        ids uuid[]; key uuid; clash text; new_id uuid; last_d date; skip boolean; auto boolean; assigned jsonb := '[]'::jsonb; tname text;
        n_free int := 0; n_kept int := 0; removed int := 0; made jsonb; n_dates int; owner_uid uuid;
begin
  if p_action is null or p_action not in ('add', 'remove') then raise exception 'BAD_ACTION: choose add or remove' using errcode = 'P0001'; end if;
  if f < today or f > today + 1095 then raise exception 'BAD_DATE: pick today or a day to come (within three years)' using errcode = 'P0001'; end if;
  select * into sl from recurring_slots where id = p_slot and org_id = p_org and active and (stopped_from is null or stopped_from > today);
  if not found then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  perform pg_advisory_xact_lock(hashtextextended('staff_generate_lessons:' || p_org::text, 0));
  select coalesce(array_agg(x.id), '{}') into ids from recurring_slots x
   where x.org_id = p_org and x.active and (x.stopped_from is null or x.stopped_from > today)
     and (x.id = sl.id or (sl.session_key is not null and x.session_key = sl.session_key));

  if p_action = 'add' then
    select * into st from students where id = p_student and org_id = p_org;
    if not found then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
    if st.end_date is not null and st.end_date < today then raise exception 'STUDENT_ENDED: %''s lessons have ended', st.name using errcode = 'P0001'; end if;
    if exists (select 1 from recurring_slots x where x.id = any(ids) and x.student_id = p_student) then
      return jsonb_build_object('dry', coalesce(p_dry, false), 'added', 0, 'already', true, 'created', 0, 'assigned', assigned, 'students', array_length(ids, 1));
    end if;
    if array_length(ids, 1) >= 30 then raise exception 'BAD_STUDENTS: a class has at most 30 students' using errcode = 'P0001'; end if;
    select s2.name into clash from recurring_slots x join students s2 on s2.id = x.student_id
     where x.org_id = p_org and x.active and (x.stopped_from is null or x.stopped_from > today) and x.student_id = p_student
       and x.weekday = sl.weekday and x.start_time < sl.end_time and x.end_time > sl.start_time limit 1;
    if found then raise exception 'SLOT_CLASH: % already has a weekly lesson at that time', clash using errcode = 'P0001'; end if;
    select max(l.lesson_date) into last_d from lessons l where l.org_id = p_org and l.slot_id = any(ids) and l.lesson_date >= f;
    last_d := least(last_d, f + 181);
    select count(distinct l.slot_date) into n_dates from lessons l
     where l.org_id = p_org and l.slot_id = any(ids) and l.lesson_date >= f and l.lesson_date <= coalesce(last_d, f) and l.status <> 'cancelled';
    if p_dry is not false then
      return jsonb_build_object('dry', true, 'added', 0, 'would_create', n_dates, 'students', array_length(ids, 1) + 1);
    end if;
    select m.user_id into owner_uid from memberships m where m.org_id = p_org and m.role = 'owner' and m.status = 'active' and m.user_id is not null order by m.created_at limit 1;
    key := coalesce(sl.session_key, gen_random_uuid());
    if sl.session_key is null then update recurring_slots set session_key = key where id = sl.id; end if;
    insert into recurring_slots(tutor_id, org_id, student_id, weekday, start_time, end_time, subject, stream, rate, level, split, taught_by, session_key, starts_on)
    values (coalesce(owner_uid, sl.tutor_id), p_org, p_student, sl.weekday, sl.start_time, sl.end_time, sl.subject, sl.stream, sl.rate, st.level, 1, sl.taught_by, key,
            case when f > today then f end)
    returning id into new_id;
    -- the lessons already made for the class: the untouched ones share one session id from now on (marked / paid / invoiced ones are left as they are)
    update lessons l set session_id = md5(key::text || l.slot_date::text)::uuid
     where l.org_id = p_org and l.slot_id = any(ids) and l.lesson_date >= f and l.slot_date = l.lesson_date and l.session_id is null
       and lesson_change_blocker(l.id) is null;
    made := jsonb_build_object('created', 0);
    if last_d is not null then
      skip := case when jsonb_typeof(org_settings_on(p_org, today) #> '{calendar,skip_holidays}') = 'boolean'
                   then (org_settings_on(p_org, today) #>> '{calendar,skip_holidays}')::boolean else true end;
      made := staff_generate_core(p_org, f, last_d, skip, array[new_id]);
    end if;
    auto := case when jsonb_typeof(org_settings_on(p_org, today) #> '{lessons,auto_assign_tutors}') = 'boolean'
                 then (org_settings_on(p_org, today) #>> '{lessons,auto_assign_tutors}')::boolean else true end;
    if sl.taught_by is not null and auto
       and not exists (select 1 from student_tutors x where x.org_id = p_org and x.student_id = p_student and x.membership_id = sl.taught_by and x.active)
       and exists (select 1 from memberships m where m.id = sl.taught_by and m.org_id = p_org and m.status in ('active', 'invited')) then
      insert into student_tutors(org_id, student_id, membership_id, since, created_by) values (p_org, p_student, sl.taught_by, today, auth.uid());
      select coalesce(m.display_name, 'Tutor') into tname from memberships m where m.id = sl.taught_by;
      assigned := jsonb_build_array(jsonb_build_object('student_id', p_student, 'student_name', st.name, 'tutor_name', tname));
    end if;
    insert into audit_log(org_id, actor, action, table_name, row_id, after)
    values (p_org, auth.uid(), 'staff_slot_student_add', 'recurring_slots', new_id::text,
            jsonb_build_object('slot_ids', ids, 'student', p_student, 'from', f, 'lessons_created', (made->>'created')::int, 'assigned', assigned));
    return jsonb_build_object('dry', false, 'added', 1, 'slot_id', new_id, 'created', (made->>'created')::int, 'assigned', assigned, 'students', array_length(ids, 1) + 1);
  end if;

  -- remove
  select * into mine from recurring_slots x where x.id = any(ids) and x.student_id = p_student;
  if not found then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  if array_length(ids, 1) < 2 then
    raise exception 'BAD_STUDENTS: this is the only student in the slot; stop the slot instead' using errcode = 'P0001'; end if;
  select count(*) filter (where b is null), count(*) filter (where b in ('MARKED', 'PAID', 'INVOICED')) into n_free, n_kept
    from (select lesson_change_blocker(l.id) as b from lessons l where l.org_id = p_org and l.slot_id = mine.id and l.lesson_date >= f) z;
  if p_dry is not false then
    return jsonb_build_object('dry', true, 'removed', 0, 'removable', n_free, 'kept', n_kept, 'students', array_length(ids, 1) - 1);
  end if;
  update recurring_slots set stopped_from = f, active = (f > today) where id = mine.id;
  with gone as (delete from lessons l where l.org_id = p_org and l.slot_id = mine.id and l.lesson_date >= f and lesson_change_blocker(l.id) is null returning l.id)
  select count(*) into removed from gone;
  insert into audit_log(org_id, actor, action, table_name, row_id, after)
  values (p_org, auth.uid(), 'staff_slot_student_remove', 'recurring_slots', mine.id::text,
          jsonb_build_object('slot_ids', ids, 'student', p_student, 'from', f, 'lessons_removed', removed, 'lessons_kept', n_kept));
  return jsonb_build_object('dry', false, 'removed', 1, 'lessons_removed', removed, 'kept', n_kept, 'students', array_length(ids, 1) - 1);
end $function$;

CREATE OR REPLACE FUNCTION public.staff_book_makeup(p_credit uuid, p_date date, p_start time without time zone, p_end time without time zone, p_tutor uuid DEFAULT NULL::uuid)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare c makeup_credits; today date; cfg jsonb; t lessons; src lessons; tut uuid; bill text; lid uuid; hours numeric; amt numeric; pending boolean; charged boolean;
begin
  if auth.uid() is null then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  select * into c from makeup_credits where id = p_credit;
  if not found then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  today := credit_gate(c.org_id, 'book');
  cfg := credit_cfg(c.org_id, today);
  select * into c from makeup_credits where id = p_credit for update;                 -- two people pressing together: one waits, then finds it booked
  if c.status = 'booked' then raise exception 'ALREADY_BOOKED: a make-up lesson is already booked with this credit' using errcode = 'P0001'; end if;
  if c.status <> 'open' then raise exception 'NOT_OPEN: this credit is %', c.status using errcode = 'P0001'; end if;
  if c.expires_on is not null and c.expires_on < today then
    raise exception 'EXPIRED: this credit ended on %', to_char(c.expires_on, 'DD Mon YYYY') using errcode = 'P0001'; end if;
  if p_date is null or p_start is null or p_end is null then raise exception 'BAD_TIME: choose a day, a start and an end time' using errcode = 'P0001'; end if;
  if p_end <= p_start then raise exception 'BAD_TIME: the lesson must end after it starts' using errcode = 'P0001'; end if;
  if p_date < today or p_date > today + 365 then raise exception 'BAD_DATE: choose a day from today to a year ahead' using errcode = 'P0001'; end if;
  if c.expires_on is not null and p_date > c.expires_on then
    raise exception 'TOO_LATE: this credit can only be used up to %', to_char(c.expires_on, 'DD Mon YYYY') using errcode = 'P0001'; end if;
  if exists (select 1 from students s where s.id = c.student_id and s.org_id = c.org_id and s.end_date is not null and s.end_date < p_date) then
    raise exception 'ENDED: this student''s lessons end before that day' using errcode = 'P0001'; end if;

  select * into src from lessons where id = c.source_lesson_id and org_id = c.org_id;
  select * into t from lessons where org_id = c.org_id and student_id = c.student_id and makeup_credit_id is null and trial is not true
   order by lesson_date desc, start_time desc limit 1;
  if src.id is not null then t := src; end if;
  if t.id is null then raise exception 'NO_TEMPLATE: add one lesson for this student first, so the make-up knows the subject and rate' using errcode = 'P0001'; end if;

  tut := coalesce(p_tutor, t.taught_by);
  if tut is not null and not exists (select 1 from memberships m where m.id = tut and m.org_id = c.org_id and m.status <> 'disabled' and m.role = 'tutor') then
    if p_tutor is not null then raise exception 'NOT_AVAILABLE: that person can''t be given lessons here' using errcode = 'P0001'; end if;
    tut := null;
  end if;
  if exists (select 1 from lessons x where x.org_id = c.org_id and x.student_id = c.student_id and x.lesson_date = p_date and x.start_time = p_start) then
    raise exception 'DUPLICATE: this student already has a lesson at that time' using errcode = 'P0001'; end if;

  -- the price rule
  if cfg ->> 'makeup_price' = 'free' then bill := 'free';
  elsif src.id is null then bill := 'normal';
  else
    pending := src.status = 'cancelled' and src.compensation is null;
    charged := src.status = 'done' or coalesce(src.compensation, 0) > 0;
    if pending then raise exception 'CHARGE_PENDING: type the charge for the missed lesson first, so the family isn''t charged twice' using errcode = 'P0001'; end if;
    bill := case when charged then 'free' else 'normal' end;
  end if;
  hours := extract(epoch from (p_end - p_start)) / 3600;
  amt := case when bill = 'free' then 0 else round(round(t.rate * hours, 2) / greatest(coalesce(t.split, 1), 1), 2) end;

  perform set_config('td.credit_write', 'on', true);
  insert into lessons(tutor_id, org_id, student_id, lesson_date, start_time, end_time, subject, stream, level, rate, split, amount, status, paid, one_off, taught_by,
                      makeup_credit_id, makeup_billing)
  values (t.tutor_id, c.org_id, c.student_id, p_date, p_start, p_end, t.subject, t.stream, t.level, t.rate, coalesce(t.split, 1), amt, 'scheduled', false, true, tut, c.id, bill)
  returning id into lid;
  perform set_config('td.credit_write', '', true);
  perform credit_move(c.id, 'open', 'booked', 'booked', lid, 'Make-up booked for ' || to_char(p_date, 'DD Mon YYYY') || ' (' || bill || ')');
  return jsonb_build_object('credit_id', c.id, 'lesson_id', lid, 'billing', bill, 'date', p_date);
end $function$;

CREATE OR REPLACE FUNCTION public.staff_past_lessons_plan(p_org uuid, p_student uuid, p_tutor uuid, p_items jsonb, p_confirm_holidays boolean, p_allow_closed boolean, p_today date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare cfg jsonb := org_settings_on(p_org, p_today); allowed int; st students; tz text; created date; bstart date; lastl lessons; sl recurring_slots;
        it jsonb; i int := 0; d date; s time; e time; mins int; v_rate numeric; subj text; strm text; amt numeric; code text; msg text; hol boolean; closed boolean;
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
      strm := std3_stream_in(p_org, p_today, it->>'stream');                                  -- STD3
      if subj is null then
        if sl.id is null then select x.* into sl from recurring_slots x where x.org_id = p_org and x.student_id = p_student and x.active
                                 and x.weekday = extract(isodow from d)::int - 1 and x.start_time = s limit 1; end if;
        subj := coalesce(sl.subject, lastl.subject);
        if strm is null then strm := coalesce(sl.stream, lastl.stream); end if;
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
              'amount_cents', case when amt is null then null else round(amt * 100)::bigint end, 'subject', subj, 'stream', strm, 'state', stt, 'code', code, 'message', msg,
              'holiday', hol, 'fee_month_closed', closed);
  end loop;
  return jsonb_build_object('allowed_days', allowed, 'rows', rows);
end $function$;

CREATE OR REPLACE FUNCTION public.staff_past_lessons_pattern(p_org uuid, p_student uuid, p_from date, p_to date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare today date := staff_past_lessons_gate(p_org, p_student, null, false, false); t date;
begin
  if p_from is null or p_to is null or p_to < p_from or p_to - p_from > 61 then
    raise exception 'BAD_RANGE: pick a range of at most 62 days' using errcode = 'P0001'; end if;
  t := least(p_to, today - 1);
  return coalesce((select jsonb_agg(jsonb_build_object('date', g.d, 'start', x.start_time, 'end', x.end_time, 'subject', x.subject, 'stream', x.stream, 'rate', x.rate, 'tutor_id', x.taught_by)
                          order by g.d, x.start_time)
                     from generate_series(p_from, t, interval '1 day') as g(d)
                     join recurring_slots x on x.org_id = p_org and x.student_id = p_student and x.active and x.weekday = extract(isodow from g.d)::int - 1), '[]'::jsonb);
end $function$;

CREATE OR REPLACE FUNCTION public.staff_add_past_lessons(p_org uuid, p_student uuid, p_tutor uuid, p_items jsonb, p_reason text, p_mark_attended boolean DEFAULT false, p_remarks text DEFAULT NULL::text, p_confirm_holidays boolean DEFAULT false, p_allow_closed_month boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare today date := staff_past_lessons_gate(p_org, p_student, p_tutor, p_allow_closed_month, true); why text := nullif(trim(coalesce(p_reason, '')), '');
        rem text := nullif(trim(coalesce(p_remarks, '')), ''); cfg jsonb := org_settings_on(p_org, today); plan jsonb; r jsonb; nbad int; owner_uid uuid;
        st students; lid uuid; ids uuid[] := '{}'; n_new int := 0; n_there int := 0; any_closed boolean := false; months date[]; att boolean := coalesce(p_mark_attended, false);
begin
  if why is null then raise exception 'REASON_REQUIRED: say why these lessons are being added now' using errcode = 'P0001'; end if;
  if length(why) > 500 then raise exception 'TOO_LONG: keep the reason under 500 characters' using errcode = 'P0001'; end if;
  if length(coalesce(p_remarks, '')) > 2000 then raise exception 'TOO_LONG: keep the remarks under 2000 characters' using errcode = 'P0001'; end if;
  if att and coalesce((cfg #>> '{lessons,remarks,required}')::boolean, false) and rem is null then
    raise exception 'REMARKS_REQUIRED: this centre needs remarks before a lesson is marked attended' using errcode = 'P0001'; end if;
  perform pg_advisory_xact_lock(hashtextextended('staff_add_past_lessons:' || p_org::text, 0));          -- two people at once: one waits, then finds the lessons already there
  plan := staff_past_lessons_plan(p_org, p_student, p_tutor, p_items, p_confirm_holidays, p_allow_closed_month, today);
  select count(*) into nbad from jsonb_array_elements(plan->'rows') r2 where r2->>'state' = 'refused';
  if nbad > 0 then
    raise exception 'REFUSED: % of these lessons can''t be added, so none were. First problem: %', nbad, (select r2->>'message' from jsonb_array_elements(plan->'rows') r2 where r2->>'state' = 'refused' limit 1)
      using errcode = 'P0001'; end if;
  select m.user_id into owner_uid from memberships m where m.org_id = p_org and m.role = 'owner' and m.status = 'active' and m.user_id is not null order by m.created_at limit 1;
  if owner_uid is null then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  select * into st from students where id = p_student and org_id = p_org;

  for r in select value from jsonb_array_elements(plan->'rows') loop
    if r->>'state' = 'there' then n_there := n_there + 1; continue; end if;
    insert into lessons(tutor_id, org_id, student_id, lesson_date, start_time, end_time, subject, stream, level, rate, split, amount, status, paid, one_off, taught_by)
    values (owner_uid, p_org, p_student, (r->>'date')::date, (r->>'start')::time, (r->>'end')::time, r->>'subject', r->>'stream', st.level, (r->>'rate')::numeric, 1,
            (r->>'amount')::numeric, 'scheduled', false, true, p_tutor)
    returning id into lid;
    if att then update lessons set attendance = 'attended', remarks = rem, remarks_at = case when rem is null then null else now() end where id = lid; end if;
    ids := ids || lid; n_new := n_new + 1;
    if (r->>'fee_month_closed')::boolean then any_closed := true; end if;
    insert into audit_log(org_id, actor, action, table_name, row_id, after)
    values (p_org, auth.uid(), 'staff_add_past_lesson', 'lessons', lid::text,
            jsonb_build_object('student', p_student, 'tutor', p_tutor, 'date', r->>'date', 'start', r->>'start', 'end', r->>'end', 'rate', r->'rate', 'amount', r->'amount',
                               'attended', att, 'reason', why, 'holiday_confirmed', (r->>'holiday')::boolean, 'fee_month_closed_override', (r->>'fee_month_closed')::boolean));
  end loop;
  select coalesce(array_agg(distinct ci.period_start), '{}') into months from centre_invoices ci
   where ci.org_id = p_org and ci.kind = 'lesson' and ci.status = 'issued' and (ci.student_id = p_student or (st.household_id is not null and ci.household_id = st.household_id))
     and ci.period_start in (select date_trunc('month', (x->>'date')::date)::date from jsonb_array_elements(plan->'rows') x where x->>'state' = 'new');
  return jsonb_build_object('created', n_new, 'skipped', n_there, 'lesson_ids', to_jsonb(ids), 'attended', att and n_new > 0, 'fee_month_closed', any_closed,
                            'invoiced_months', to_jsonb(months));
end $function$;

CREATE OR REPLACE FUNCTION public.tutor_own_generate(p_org uuid, p_mem uuid, p_from date, p_to date, p_skip boolean, p_notice integer, p_tz text)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare res jsonb;
begin
  with days as (select d::date as d from generate_series(p_from, p_to, interval '1 day') d),
  cand as (
    select sl.id as slot_id, sl.session_key, sl.tutor_id, sl.student_id, sl.start_time, sl.end_time, sl.subject, sl.stream, sl.level, sl.rate, sl.split, sl.price_pending as ppend,
           days.d, st.end_date,
           exists (select 1 from student_tutors x where x.org_id = p_org and x.student_id = sl.student_id and x.membership_id = p_mem and x.active) as assigned,
           exists (select 1 from holidays h where h.org_id = p_org and h.branch_id is null and days.d between h.starts_on and h.ends_on) as is_hol,
           exists (select 1 from lessons l where l.org_id = p_org
                    and ((l.slot_id = sl.id and l.slot_date = days.d)
                      or (l.student_id = sl.student_id and l.lesson_date = days.d and l.start_time = sl.start_time))) as there
      from recurring_slots sl
      join students st on st.id = sl.student_id and st.org_id = sl.org_id
      join days on (extract(isodow from days.d)::int - 1) = sl.weekday
     where sl.org_id = p_org and sl.active and sl.taught_by = p_mem),
  cls as (
    select cand.*, case when end_date is not null and d > end_date then 'ended'
                        when not assigned then 'not_assigned'
                        when there then 'there'
                        when is_hol and p_skip then 'holiday'
                        when ((d + start_time) at time zone p_tz) < now() + make_interval(hours => p_notice) then 'soon'
                        else 'new' end as kind
      from cand),
  ins as (
    insert into lessons(tutor_id, org_id, student_id, slot_id, lesson_date, slot_date, start_time, end_time, subject, stream, level, rate, split, amount,
                        status, paid, one_off, taught_by, session_id, price_pending, created_by_tutor)
    select tutor_id, p_org, student_id, slot_id, d, d, start_time, end_time, subject, stream, level, rate, coalesce(split, 1),
           round(round(rate * (extract(epoch from (end_time - start_time)) / 3600)::numeric, 2) / greatest(coalesce(split, 1), 1), 2),
           'scheduled', false, false, p_mem,
           case when session_key is null then null else md5(session_key::text || d::text)::uuid end,
           ppend, p_mem
      from cls where kind = 'new'
    returning id)
  select jsonb_build_object(
           'from', p_from, 'to', p_to,
           'created', (select count(*) from ins),
           'skipped', count(*) filter (where kind = 'there'),
           'holidays', count(distinct d) filter (where kind = 'holiday'),
           'ended', count(*) filter (where kind = 'ended'),
           'too_soon', count(*) filter (where kind = 'soon'),
           'not_assigned', count(*) filter (where kind = 'not_assigned'),
           'awaiting_centre', count(*) filter (where kind = 'new' and ppend),
           'slots', (select count(*) from recurring_slots x where x.org_id = p_org and x.active and x.taught_by = p_mem))
    into res from cls;
  return res;
end $function$;

CREATE OR REPLACE FUNCTION public.tutor_slot_change_do(p_slot uuid, p_from date, p_weekday integer, p_start time without time zone, p_end time without time zone, p_reason text, p_in_notice boolean DEFAULT false)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
-- B14-FIX: the kept count and list follow tutor_slot_kept (cancelled lessons stay and are named)
declare cx jsonb := public.tutor_slot_ctx(p_slot, p_from, false, coalesce(p_in_notice, false)); org uuid := (cx->>'org')::uuid; mem uuid := (cx->>'mem')::uuid; tz text := cx->>'tz';
        today date := (cx->>'today')::date; eff date := (cx->>'eff')::date; sl recurring_slots; st students; why text := nullif(trim(coalesce(p_reason, '')), ''); mins int;
        clash text; hol text; new_id uuid; x lessons; ids uuid[]; mv uuid[] := '{}'; wk date; tgt date; before_j jsonb := '[]'::jsonb; after_j jsonb := '[]'::jsonb; kept int := 0; kept_j jsonb; kj jsonb; amt numeric;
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
  insert into recurring_slots(tutor_id, org_id, student_id, weekday, start_time, end_time, subject, stream, rate, level, split, active, taught_by, price_pending, created_by_tutor,
                              starts_on, stopped_from, changed_by_tutor_at, changed_by_tutor, changed_by_tutor_what, changed_by_tutor_reason)
  values (sl.tutor_id, org, sl.student_id, p_weekday, p_start, p_end, sl.subject, sl.stream, sl.rate, sl.level, sl.split, true, mem, sl.price_pending, sl.created_by_tutor,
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
  kj := public.tutor_slot_kept(org, p_slot, eff, mem, tz, '{}'::uuid[]);           -- B14-FIX: ONE definition of "stays", shared by the change and the stop
  kept := (kj->>'count')::int; kept_j := kj->'list';
  insert into audit_log(org_id, actor, action, table_name, row_id, before, after)
  values (org, auth.uid(), 'tutor_slot_change', 'recurring_slots', p_slot::text,
          jsonb_build_object('lessons', before_j, 'weekday', sl.weekday, 'start', sl.start_time, 'end', sl.end_time),
          jsonb_build_object('lessons', after_j, 'reason', why, 'what', 'moved', 'via_slot', true, 'new_slot_id', new_id, 'from', eff, 'weekday', p_weekday, 'start', p_start, 'end', p_end,
                             'student_id', sl.student_id, 'lessons_kept', kept, 'in_notice', coalesce(p_in_notice, false)));
  return jsonb_build_object('slot_id', new_id, 'old_slot_id', p_slot, 'from', eff, 'lessons_moved', array_length(mv, 1), 'lessons_kept', kept, 'kept_list', kept_j, 'kept_why', kj->'why', 'awaiting_centre', sl.price_pending);
end $function$;

CREATE OR REPLACE FUNCTION public.staff_slots(p_org uuid, p_tutor uuid DEFAULT NULL::uuid, p_q text DEFAULT NULL::text, p_page integer DEFAULT 1, p_size integer DEFAULT 25)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare today date := staff_slots_gate(p_org, false); can_edit boolean := org_can(p_org, 'manage_timetable');
        q text := nullif(trim(coalesce(p_q, '')), ''); pat text; pg int := coalesce(p_page, 1); sz int := coalesce(p_size, 25);
        rows jsonb; tutors jsonb; total int; gen date;
begin
  if q is not null and length(q) > 100 then raise exception 'BAD_SEARCH: search for at most 100 characters' using errcode = 'P0001'; end if;
  if pg < 1 or pg > 100000 then raise exception 'BAD_PAGE: no such page' using errcode = 'P0001'; end if;
  if sz < 1 or sz > 100 then raise exception 'BAD_PAGE: ask for 1 to 100 slots at a time' using errcode = 'P0001'; end if;
  if p_tutor is not null and not exists (select 1 from memberships m where m.id = p_tutor and m.org_id = p_org) then
    raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  if q is not null then pat := '%' || replace(replace(replace(q, '\', '\\'), '%', '\%'), '_', '\_') || '%'; end if;

  with g as (
    select coalesce(sl.session_key, sl.id) as gk, min(sl.id::text)::uuid as first_id, count(*)::int as n,
           min(sl.weekday) as weekday, min(sl.start_time) as start_time, min(sl.end_time) as end_time, min(sl.subject) as subject, min(sl.stream) as stream, min(sl.rate) as rate, case when bool_and(sl.stopped_from is not null) then max(sl.stopped_from) end as stops_on,
           (array_agg(sl.taught_by))[1] as taught_by, bool_or(sl.session_key is not null) as is_group,
           jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name, 'level', s.level,
                       'ended', (s.end_date is not null and s.end_date < today), 'slot_id', sl.id, 'starts_on', sl.starts_on, 'stops_on', sl.stopped_from) order by s.name, s.id) as studs
      from recurring_slots sl join students s on s.id = sl.student_id and s.org_id = sl.org_id
     where sl.org_id = p_org and sl.active and (sl.stopped_from is null or sl.stopped_from > today) and (p_tutor is null or sl.taught_by = p_tutor)
       and (q is null or sl.subject ilike pat or s.name ilike pat)
     group by coalesce(sl.session_key, sl.id)),
  paged as (select * from g order by weekday, start_time, (studs->0->>'name'), gk limit sz offset (pg - 1) * sz)
  select (select count(*) from g)::int,
         coalesce((select jsonb_agg(jsonb_build_object(
           'key', p.gk, 'slot_id', p.first_id, 'weekday', p.weekday, 'start_time', p.start_time, 'end_time', p.end_time,
           'minutes', (extract(epoch from (p.end_time - p.start_time)) / 60)::int, 'subject', p.subject, 'stream', p.stream,
           'rate', case when can_edit then p.rate end, 'stops_on', p.stops_on,
           'tutor_id', p.taught_by,
           'tutor_name', case when p.taught_by is null then null when t.status is null or t.status = 'disabled' then 'Former tutor' else coalesce(t.display_name, 'Tutor') end,
           'no_tutor', (p.taught_by is null or t.status is null or t.status = 'disabled'),
           'is_group', p.is_group, 'students', p.studs)
           order by p.weekday, p.start_time, (p.studs->0->>'name'), p.gk)
           from paged p left join memberships t on t.id = p.taught_by and t.org_id = p_org), '[]'::jsonb)
    into total, rows;
  select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'name', m.display_name) order by m.display_name, m.id), '[]'::jsonb) into tutors
    from memberships m where m.org_id = p_org and m.role = 'tutor' and m.status in ('active', 'invited');
  select max(l.lesson_date) into gen from lessons l where l.org_id = p_org and l.slot_id is not null;
  return jsonb_build_object('today', today, 'can_edit', can_edit, 'page', pg, 'size', sz, 'total', total, 'generated_until', gen,
                            'tutors', tutors, 'rows', rows);
end $function$;

CREATE OR REPLACE FUNCTION public.staff_timetable(p_org uuid, p_from date, p_to date, p_tutor uuid DEFAULT NULL::uuid, p_branch uuid DEFAULT NULL::uuid, p_student uuid DEFAULT NULL::uuid, p_page integer DEFAULT 1, p_notutor boolean DEFAULT false, p_size integer DEFAULT 50)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare today date := staff_attendance_gate(p_org, false); can_ed boolean := org_can(p_org, 'manage_timetable'); rep_on boolean;
        pg int := coalesce(p_page, 1); sz int := coalesce(p_size, 50); nt boolean := coalesce(p_notutor, false);
        cnt jsonb; rows jsonb; tutors jsonb; branches jsonb; studs jsonb; hols jsonb; total int; n_studs int;
begin
  if p_from is null or p_to is null or p_to < p_from or p_to - p_from > 62 then
    raise exception 'BAD_RANGE: ask for at most 62 days' using errcode = 'P0001'; end if;
  if pg < 1 or pg > 100000 then raise exception 'BAD_PAGE: no such page' using errcode = 'P0001'; end if;
  if sz < 1 or sz > 100 then raise exception 'BAD_PAGE: ask for 1 to 100 lessons at a time' using errcode = 'P0001'; end if;
  if p_tutor is not null and not exists (select 1 from memberships m where m.id = p_tutor and m.org_id = p_org) then
    raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  if p_branch is not null and not exists (select 1 from branches b where b.id = p_branch and b.org_id = p_org) then
    raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  if p_student is not null and not exists (select 1 from students s where s.id = p_student and s.org_id = p_org) then
    raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;

  rep_on := case when jsonb_typeof(org_settings_on(p_org, today) #> '{lessons,replacement_tutors}') = 'boolean'
                 then (org_settings_on(p_org, today) #>> '{lessons,replacement_tutors}')::boolean else true end;      -- missing = on

  -- holidays touching the range (a branch's own holiday is labelled with the branch, so it can't be mistaken for the whole centre's)
  select coalesce(jsonb_agg(jsonb_build_object('id', h.id, 'name', h.name, 'starts_on', h.starts_on, 'ends_on', h.ends_on,
                                               'branch_id', h.branch_id, 'branch_name', b.name) order by h.starts_on, h.name, h.id), '[]'::jsonb)
    into hols
    from holidays h left join branches b on b.id = h.branch_id and b.org_id = h.org_id
   where h.org_id = p_org and h.starts_on <= p_to and h.ends_on >= p_from
     and (p_branch is null or h.branch_id is null or h.branch_id = p_branch);

  with base as (
    select l.id, l.lesson_date, l.start_time, l.end_time, l.subject, l.stream, l.status, l.attendance, l.trial, l.postponed, l.session_id, l.taught_by, l.covered_for,
           s.id as sid, s.name as sname, s.level as slevel, s.online_link as slink, l.online_link as llink, t.status as tstatus, t.display_name as tname, cf.status as cfstatus, cf.display_name as cfname,
           (lesson_locked_reason(l.id) is null) as can_re,
           (l.status = 'cancelled' and l.attendance is null) as closed,
           (l.taught_by is null and l.status <> 'cancelled') as no_tutor,
           (select h.name from holidays h where h.org_id = p_org and l.lesson_date between h.starts_on and h.ends_on
               and (h.branch_id is null or h.branch_id = p_branch) order by h.starts_on, h.name limit 1) as holiday
      from lessons l
      join students s on s.id = l.student_id and s.org_id = l.org_id
      left join memberships t on t.id = l.taught_by and t.org_id = l.org_id
      left join memberships cf on cf.id = l.covered_for and cf.org_id = l.org_id
     where l.org_id = p_org and l.lesson_date between p_from and p_to
       and (p_tutor is null or l.taught_by = p_tutor) and (p_student is null or l.student_id = p_student)),
  d as (
    select base.*, case when closed then 'cancelled' when attendance is not null then 'marked' when lesson_date > today then 'future' else 'open' end as state
      from base),
  c as (select count(*)::int as n_all, (count(*) filter (where no_tutor))::int as n_notutor,
               (count(*) filter (where status = 'cancelled'))::int as n_cancelled, (count(*) filter (where holiday is not null))::int as n_holiday from d),
  pg_rows as (
    select * from d where (not nt or no_tutor)
     order by lesson_date, start_time, sname, id
     limit sz offset (pg - 1) * sz)
  select (select row_to_json(c) from c)::jsonb,
         coalesce((select jsonb_agg(jsonb_build_object(
           'lesson_id', id, 'lesson_date', lesson_date, 'start_time', start_time, 'end_time', end_time,
           'minutes', (extract(epoch from (end_time - start_time)) / 60)::int,
           'student_id', sid, 'student_name', sname, 'student_level', slevel, 'subject', subject, 'stream', stream,
           'tutor_id', taught_by,
           'tutor_name', case when taught_by is null then null when tstatus is null or tstatus = 'disabled' then 'Former tutor' else coalesce(tname, 'Tutor') end,
           'no_tutor', no_tutor, 'trial', trial, 'attendance', attendance, 'state', state,
           'cancelled', (status = 'cancelled'), 'postponed', postponed, 'holiday', holiday, 'session_id', session_id,
           'online_link', coalesce(llink, slink), 'lesson_link', llink,
           'covered_for_id', covered_for,
           'covered_for_name', case when covered_for is null then null when cfstatus is null or cfstatus = 'disabled' then 'Former tutor' else coalesce(cfname, 'Tutor') end,
           'can_reassign', can_re)
           order by lesson_date, start_time, sname, id) from pg_rows), '[]'::jsonb)
    into cnt, rows;
  total := case when nt then (cnt->>'n_notutor')::int else (cnt->>'n_all')::int end;

  select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'name', m.display_name, 'active', (m.status = 'active')) order by m.display_name, m.id), '[]'::jsonb) into tutors
    from memberships m where m.org_id = p_org and m.role = 'tutor' and m.status in ('active', 'invited');
  select coalesce(jsonb_agg(jsonb_build_object('id', b.id, 'name', b.name) order by b.name, b.id), '[]'::jsonb) into branches
    from branches b where b.org_id = p_org;
  -- who has a lesson in this range (for the student filter): at most 300 names, and the page says so when there are more
  select count(distinct l.student_id) into n_studs from lessons l where l.org_id = p_org and l.lesson_date between p_from and p_to;
  select coalesce(jsonb_agg(jsonb_build_object('id', x.id, 'name', x.name) order by x.name, x.id), '[]'::jsonb) into studs
    from (select s.id, s.name from students s
           where s.org_id = p_org and exists (select 1 from lessons l where l.org_id = p_org and l.student_id = s.id and l.lesson_date between p_from and p_to)
           order by s.name, s.id limit 300) x;

  return jsonb_build_object('today', today, 'can_edit', can_ed, 'replacements_allowed', rep_on, 'page', pg, 'size', sz, 'total', total, 'counts', cnt, 'holidays', hols,
                            'tutors', tutors, 'branches', branches, 'students', studs, 'students_more', n_studs > 300, 'rows', rows);
end $function$;

CREATE OR REPLACE FUNCTION public.staff_lessons(p_org uuid, p_from date, p_to date, p_tutor uuid DEFAULT NULL::uuid, p_status text DEFAULT 'all'::text, p_page integer DEFAULT 1, p_size integer DEFAULT 50)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare today date := staff_attendance_gate(p_org, false); can_tt boolean := org_can(p_org, 'manage_timetable');
        st text := coalesce(nullif(p_status, ''), 'all'); pg int := coalesce(p_page, 1); sz int := coalesce(p_size, 50);
        total int; cnt jsonb; rows jsonb; tutors jsonb;
begin
  if p_from is null or p_to is null or p_to < p_from or p_to - p_from > 62 then
    raise exception 'BAD_RANGE: ask for at most 62 days' using errcode = 'P0001'; end if;
  if st not in ('all', 'unmarked', 'marked', 'trial') then raise exception 'BAD_FILTER: unknown filter' using errcode = 'P0001'; end if;
  if pg < 1 or pg > 100000 then raise exception 'BAD_PAGE: no such page' using errcode = 'P0001'; end if;
  if sz < 1 or sz > 100 then raise exception 'BAD_PAGE: ask for 1 to 100 lessons at a time' using errcode = 'P0001'; end if;
  if p_tutor is not null and not exists (select 1 from memberships m where m.id = p_tutor and m.org_id = p_org) then
    raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;

  with base as (
    select l.id, l.lesson_date, l.start_time, l.end_time, l.subject, l.stream, l.status, l.attendance, l.trial, l.remarks, l.session_id,
           l.attendance_marked_at, l.taught_by, (l.compensation is null) as no_comp,
           s.id as sid, s.name as sname, s.level as slevel, t.display_name as tname, mb.display_name as mname,
           (l.status = 'cancelled' and l.attendance is null) as closed,
           (l.attendance is null and l.status <> 'cancelled' and l.lesson_date <= today) as due
      from lessons l
      join students s on s.id = l.student_id and s.org_id = l.org_id
      left join memberships t  on t.id = l.taught_by and t.org_id = l.org_id
      left join memberships mb on mb.user_id = l.attendance_marked_by and mb.org_id = l.org_id
     where l.org_id = p_org and l.lesson_date between p_from and p_to and (p_tutor is null or l.taught_by = p_tutor)),
  d as (
    select base.*, case when closed then 'cancelled' when attendance is not null then 'marked' when lesson_date > today then 'future' else 'open' end as state
      from base),
  c as (select count(*)::int as n_all, (count(*) filter (where due))::int as n_unmarked, (count(*) filter (where attendance is not null))::int as n_marked,
                                  (count(*) filter (where trial))::int as n_trial from d),
  pg_rows as (
    select * from d
     where st = 'all' or (st = 'unmarked' and due) or (st = 'marked' and attendance is not null) or (st = 'trial' and trial)
     order by lesson_date, start_time, sname, id
     limit sz offset (pg - 1) * sz)
  select (select row_to_json(c) from c)::jsonb,
         coalesce((select jsonb_agg(jsonb_build_object(
           'lesson_id', id, 'lesson_date', lesson_date, 'start_time', start_time, 'end_time', end_time,
           'student_id', sid, 'student_name', sname, 'student_level', slevel, 'subject', subject, 'stream', stream,
           'tutor_id', taught_by, 'tutor_name', tname,
           'attendance', attendance, 'status', status, 'state', state, 'trial', trial, 'remarks', remarks,
           'marked_at', attendance_marked_at, 'marked_by_name', mname,
           'charge_pending', (attendance in ('absent', 'cancelled_early', 'late_cancelled') and no_comp),
           'session_id', session_id,
           'can_mark', (can_tt and state = 'open'), 'can_correct', (can_tt and state = 'marked'))
           order by lesson_date, start_time, sname, id) from pg_rows), '[]'::jsonb)
    into cnt, rows;

  total := case st when 'unmarked' then (cnt->>'n_unmarked')::int when 'marked' then (cnt->>'n_marked')::int when 'trial' then (cnt->>'n_trial')::int else (cnt->>'n_all')::int end;
  select coalesce(jsonb_agg(jsonb_build_object('id', m.id, 'name', m.display_name) order by m.display_name, m.id), '[]'::jsonb) into tutors
    from memberships m where m.org_id = p_org and m.role = 'tutor' and m.status in ('active', 'invited');

  return jsonb_build_object('today', today, 'can_mark', can_tt, 'page', pg, 'size', sz, 'total', total,
                            'counts', jsonb_build_object('all', (cnt->>'n_all')::int, 'unmarked', (cnt->>'n_unmarked')::int,
                                                         'marked', (cnt->>'n_marked')::int, 'trial', (cnt->>'n_trial')::int),
                            'tutors', tutors, 'rows', rows);
end $function$;

CREATE OR REPLACE FUNCTION public.staff_pending_charges(p_org uuid, p_page integer DEFAULT 1, p_size integer DEFAULT 50)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare today date := staff_charges_gate(p_org); pg int := coalesce(p_page, 1); sz int := coalesce(p_size, 50); total int; rows jsonb;
begin
  if pg < 1 or pg > 100000 then raise exception 'BAD_PAGE: no such page' using errcode = 'P0001'; end if;
  if sz < 1 or sz > 100 then raise exception 'BAD_PAGE: ask for 1 to 100 lessons at a time' using errcode = 'P0001'; end if;

  select count(*)::int into total from lessons l
   where l.org_id = p_org and l.attendance in ('absent', 'cancelled_early', 'late_cancelled') and l.compensation is null;

  select coalesce(jsonb_agg(jsonb_build_object(
           'lesson_id', q.id, 'lesson_date', q.lesson_date, 'start_time', q.start_time, 'end_time', q.end_time,
           'student_id', q.sid, 'student_name', q.sname, 'student_level', q.slevel, 'subject', q.subject, 'stream', q.stream,
           'tutor_name', q.tname, 'attendance', q.attendance, 'remarks', q.remarks,
           'marked_by_name', q.mname, 'marked_at', q.attendance_marked_at, 'session_id', q.session_id,
           'price_cents', q.price, 'suggestion_mode', q.mode,
           'suggested_cents', charge_suggestion_cents(q.mode, q.attendance, q.price))
           order by q.lesson_date desc, q.start_time desc, q.sname, q.id), '[]'::jsonb)
    into rows
    from (select l.id, l.lesson_date, l.start_time, l.end_time, l.subject, l.stream, l.attendance, l.remarks, l.session_id, l.attendance_marked_at,
                 s.id as sid, s.name as sname, s.level as slevel, t.display_name as tname, mb.display_name as mname,
                 lesson_price_cents(l.amount, l.rate, l.start_time, l.end_time) as price,
                 coalesce(org_settings_on(p_org, l.lesson_date) #>> '{billing,absences,mode}',      -- the rule in force that day,
                          org_settings_on(p_org, today) #>> '{billing,absences,mode}') as mode          -- else today's (no version existed yet)
            from lessons l
            join students s on s.id = l.student_id and s.org_id = l.org_id
            left join memberships t  on t.id = l.taught_by and t.org_id = l.org_id
            left join memberships mb on mb.user_id = l.attendance_marked_by and mb.org_id = l.org_id
           where l.org_id = p_org and l.attendance in ('absent', 'cancelled_early', 'late_cancelled') and l.compensation is null
           order by l.lesson_date desc, l.start_time desc, s.name, l.id
           limit sz offset (pg - 1) * sz) q;

  return jsonb_build_object('today', today, 'page', pg, 'size', sz, 'total', total, 'rows', rows);
end $function$;

CREATE OR REPLACE FUNCTION public.tutor_my_schedule(p_from date, p_to date)
 RETURNS jsonb
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
declare orgs jsonb; lessons jsonb; hols jsonb; today date;
begin
  if auth.uid() is null then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  if not exists (select 1 from memberships m join organisations o on o.id = m.org_id and o.kind = 'centre'
                  where m.user_id = auth.uid() and m.role = 'tutor' and m.status = 'active') then
    raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  if p_from is null or p_to is null or p_to < p_from or p_to - p_from > 62 then
    raise exception 'BAD_RANGE: ask for at most 62 days' using errcode = 'P0001'; end if;

  select jsonb_agg(jsonb_build_object('org_id', o.id, 'name', o.trading_name, 'today', (now() at time zone o.timezone)::date,
                                      'timetable_editing', c.mode, 'proposes', (c.mode = 'tutors_propose'), 'can_link', (c.mode in ('tutors_direct', 'tutors_propose') and c.sw_link),
                                      'requests_pending', c.pend, 'request_expiry_days', c.expiry,
                                      'can_edit', (c.mode in ('tutors_direct', 'tutors_propose') and (c.sw_postpone or c.sw_cancel)),
                                      'can_postpone', (c.mode in ('tutors_direct', 'tutors_propose') and c.sw_postpone), 'can_cancel', (c.mode in ('tutors_direct', 'tutors_propose') and c.sw_cancel),
                                      'min_notice_hours', c.notice, 'max_changes_per_month', c.mx,
                                      'change_notice_days', (c.er->>'change_days')::int, 'stop_notice_days', (c.er->>'stop_days')::int, 'inside_notice', c.er->>'inside', 'may_contact_parents', c.er->>'tap',
                                      'can_one_off', (c.mode in ('tutors_direct', 'tutors_propose') and c.sw_one_off), 'can_slots', (c.mode in ('tutors_direct', 'tutors_propose') and c.sw_slots),
                                      'can_generate', (c.mode in ('tutors_direct', 'tutors_propose') and c.sw_generate),
                                      'changes_left', case when c.mx > 0 and c.mode in ('tutors_direct', 'tutors_propose') then greatest(0, c.mx - public.tutor_changes_used(o.id, auth.uid(), o.timezone) - c.pend) end)
                      order by o.trading_name, o.id),
         min((now() at time zone o.timezone)::date)
    into orgs, today
    from memberships m join organisations o on o.id = m.org_id and o.kind = 'centre'
    cross join lateral (select org_settings_on(o.id, (now() at time zone o.timezone)::date) as s) cfg
    cross join lateral (select coalesce(cfg.s #>> '{lessons,timetable_editing}', 'admin_only') as mode,
                               coalesce((cfg.s #>> '{lessons,tutors_edit,postpone}')::boolean, true) as sw_postpone,
                               coalesce((cfg.s #>> '{lessons,tutors_edit,cancel}')::boolean, false) as sw_cancel,
                               coalesce((cfg.s #>> '{lessons,tutors_edit,one_off}')::boolean, false) as sw_one_off,
                               coalesce((cfg.s #>> '{lessons,tutors_edit,weekly_slots}')::boolean, false) as sw_slots,
                               coalesce((cfg.s #>> '{lessons,tutors_edit,generate}')::boolean, false) as sw_generate,
                               coalesce((cfg.s #>> '{lessons,tutors_edit,link}')::boolean, false) as sw_link,
                               coalesce((cfg.s #>> '{lessons,request_expiry_days}')::int, 14) as expiry,
                               (select count(*)::int from schedule_requests r where r.org_id = o.id and r.membership_id = m.id and r.status = 'pending'
                                   and r.expires_at > now() and r.kind not in ('generate', 'link')) as pend,
                               coalesce((cfg.s #>> '{lessons,min_notice_hours}')::int, 24) as notice,
                               coalesce((cfg.s #>> '{lessons,max_changes_per_month}')::int, 0) as mx,
                               public.tutor_edit_rules(o.id, (now() at time zone o.timezone)::date) as er) c
   where m.user_id = auth.uid() and m.role = 'tutor' and m.status = 'active';

  select coalesce(jsonb_agg(jsonb_build_object(
           'lesson_id', l.id, 'org_id', l.org_id, 'org_name', o.trading_name,
           'student_id', s.id, 'student_name', s.name, 'student_level', s.level,
           'parent_contact', case when coalesce((lc.s #>> '{lessons,tutors_see_parent_contact}')::boolean, false) or (coalesce(lc.s #>> '{tutors,may_contact_parents}', 'off') = 'tap_to_contact' and la.assigned) then s.contact end,
           'parent_contact_tap', (coalesce(lc.s #>> '{tutors,may_contact_parents}', 'off') = 'tap_to_contact' and la.assigned and nullif(trim(s.contact), '') is not null),
           'lesson_date', l.lesson_date, 'start_time', l.start_time, 'end_time', l.end_time,
           'minutes', (extract(epoch from (l.end_time - l.start_time)) / 60)::int, 'subject', l.subject, 'stream', l.stream,
           'trial', l.trial, 'attendance', l.attendance, 'status', l.status, 'cancelled', (l.status = 'cancelled'),
           'postponed', l.postponed, 'covering', (l.covered_for is not null), 'online_link', coalesce(l.online_link, s.online_link), 'lesson_link', l.online_link, 'student_link', s.online_link,
           'pending_request', (select jsonb_build_object('request_id', r.id, 'kind', r.kind) from schedule_requests r where r.lesson_id = l.id and r.membership_id = m.id and r.status = 'pending' and r.expires_at > now() order by r.created_at, r.id limit 1),
           'holiday', (select h.name from holidays h where h.org_id = l.org_id and h.branch_id is null
                        and l.lesson_date between h.starts_on and h.ends_on order by h.starts_on, h.name limit 1),
           'can_postpone', (b.postpone is null), 'can_revert', (b.revert is null), 'can_cancel', (b.cancel is null),
           'change_block', case when b.postpone is null or b.cancel is null then null
                                when b.postpone not like 'NOT_ALLOWED%' and b.postpone not like 'SWITCH_OFF%' then split_part(b.postpone, ':', 1)
                                when b.cancel not like 'NOT_ALLOWED%' and b.cancel not like 'SWITCH_OFF%' then split_part(b.cancel, ':', 1) end,
           'changed_by_you', (l.changed_by_tutor_what), 'awaiting_centre', l.price_pending, 'added_by_you', (l.created_by_tutor is not null), 'class_size', (select count(*)::int from lessons y where l.session_id is not null and y.org_id = l.org_id and y.session_id = l.session_id)
         ) order by l.lesson_date, l.start_time, s.name, l.id), '[]'::jsonb)
    into lessons
    from lessons l
    join memberships m on m.id = l.taught_by and m.org_id = l.org_id and m.user_id = auth.uid() and m.role = 'tutor' and m.status = 'active'
    join organisations o on o.id = l.org_id and o.kind = 'centre'
    join students s on s.id = l.student_id and s.org_id = l.org_id
    cross join lateral (select org_settings_on(l.org_id, current_date) as s) lc
    cross join lateral (select exists (select 1 from student_tutors st where st.org_id = l.org_id and st.student_id = l.student_id and st.membership_id = m.id and st.active) as assigned) la
    cross join lateral (select tutor_change_block(l.id, 'postpone') as postpone, tutor_change_block(l.id, 'revert') as revert, tutor_change_block(l.id, 'cancel') as cancel) b
   where l.lesson_date between p_from and p_to;

  select coalesce(jsonb_agg(jsonb_build_object('org_id', h.org_id, 'name', h.name, 'starts_on', h.starts_on, 'ends_on', h.ends_on)
                            order by h.starts_on, h.name, h.id), '[]'::jsonb)
    into hols
    from holidays h
   where h.branch_id is null and h.starts_on <= p_to and h.ends_on >= p_from
     and exists (select 1 from memberships m join organisations o on o.id = m.org_id and o.kind = 'centre'
                  where m.org_id = h.org_id and m.user_id = auth.uid() and m.role = 'tutor' and m.status = 'active');

  return jsonb_build_object('today', today, 'from', p_from, 'to', p_to, 'orgs', orgs, 'lessons', lessons, 'holidays', hols);
end $function$;

CREATE OR REPLACE FUNCTION public.tutor_my_slots()
 RETURNS TABLE(slot_id uuid, org_id uuid, org_name text, weekday integer, start_time time without time zone, end_time time without time zone, subject text, student_id uuid, student_name text, student_level text, session_key uuid, timetable_editing text, can_change boolean, is_group boolean, awaiting_centre boolean, pending_request uuid, pending_kind text, starts_on date, stopped_from date, change_notice_days integer, stop_notice_days integer, inside_notice text, stream text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if auth.uid() is null then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  if not exists (select 1 from memberships m join organisations o on o.id = m.org_id and o.kind = 'centre'
                  where m.user_id = auth.uid() and m.role = 'tutor' and m.status = 'active') then
    raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  return query
    select sl.id, sl.org_id, o.trading_name, sl.weekday::int, sl.start_time, sl.end_time, sl.subject,
           s.id, s.name, s.level, sl.session_key,
           c.mode,
           (c.mode in ('tutors_direct', 'tutors_propose') and c.sw_slots and sl.session_key is null
              and exists (select 1 from student_tutors st where st.org_id = sl.org_id and st.student_id = sl.student_id and st.membership_id = m.id and st.active)),
           (sl.session_key is not null), sl.price_pending,
           (select r.id from schedule_requests r where r.slot_id = sl.id and r.membership_id = m.id and r.status = 'pending' and r.expires_at > now() order by r.created_at, r.id limit 1),
           (select r.kind from schedule_requests r where r.slot_id = sl.id and r.membership_id = m.id and r.status = 'pending' and r.expires_at > now() order by r.created_at, r.id limit 1),
           sl.starts_on, sl.stopped_from, (c.er->>'change_days')::int, (c.er->>'stop_days')::int, c.er->>'inside', sl.stream
      from recurring_slots sl
      join memberships m on m.id = sl.taught_by and m.org_id = sl.org_id and m.user_id = auth.uid() and m.role = 'tutor' and m.status = 'active'
      join organisations o on o.id = sl.org_id and o.kind = 'centre'
      join students s on s.id = sl.student_id and s.org_id = sl.org_id
     cross join lateral (select coalesce(org_settings_on(sl.org_id, (now() at time zone o.timezone)::date) #>> '{lessons,timetable_editing}', 'admin_only') as mode,
                                coalesce((org_settings_on(sl.org_id, (now() at time zone o.timezone)::date) #>> '{lessons,tutors_edit,weekly_slots}')::boolean, false) as sw_slots,
                                public.tutor_edit_rules(sl.org_id, (now() at time zone o.timezone)::date) as er) c
     where sl.active and (sl.stopped_from is null or sl.stopped_from > (now() at time zone o.timezone)::date)
       and (s.end_date is null or s.end_date >= (now() at time zone o.timezone)::date)
     order by sl.weekday, sl.start_time, s.name, sl.id;
end $function$;

CREATE OR REPLACE FUNCTION public.tutor_my_lessons(p_from date, p_to date)
 RETURNS TABLE(lesson_id uuid, org_id uuid, org_name text, student_id uuid, student_name text, student_level text, parent_contact text, parent_contact_tap boolean, lesson_date date, start_time time without time zone, end_time time without time zone, subject text, status text, attendance text, trial boolean, session_id uuid, topics text, homework text, remarks text, remarks_due_at timestamp with time zone, can_mark boolean, can_note boolean, can_cancel boolean, remarks_required boolean, can_flag_trial boolean, tutor_sets_compensation boolean, charge_pending boolean, stream text)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
begin
  if auth.uid() is null then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  if p_from is null or p_to is null or p_to < p_from or p_to - p_from > 62 then
    raise exception 'BAD_RANGE: ask for at most 62 days' using errcode = 'P0001'; end if;
  return query
  with mine as (
    select l.id as lid, l.org_id as oid, o.trading_name as oname, o.timezone as tz, l.student_id as sid, s.name as sname, s.level as slevel, s.contact as scontact,
           l.lesson_date as ldate, l.start_time as st, l.end_time as et, l.subject as subj, l.stream as lstream, l.status as stat, l.attendance as att, l.trial as tr,
           l.session_id as sess, l.topics as tp, l.homework as hw, l.remarks as rm, l.attendance_marked_by as mby, (l.compensation is null) as no_comp,
           coalesce((cfg.s #>> '{lessons,attendance_by}'), 'tutor') as att_by,
           coalesce((cfg.s #>> '{lessons,attendance_window_days}')::int, 14) as win,
           coalesce((cfg.s #>> '{lessons,cancellations_marked_by}'), 'admin') as canc_by,
           coalesce((cfg.s #>> '{lessons,compensation_entered_by}'), 'admin') as comp_by,
           coalesce((cfg.s #>> '{lessons,trials_flagged_by}'), 'admin') as trial_by,
           coalesce((cfg.s #>> '{lessons,remarks,required}')::boolean, false) as rm_req,
           coalesce((cfg.s #>> '{lessons,remarks,deadline_hours}')::int, 24) as rm_hours,
           coalesce((cfg.s #>> '{lessons,tutors_see_parent_contact}')::boolean, false) as see_contact,
           (coalesce(cfg.s #>> '{tutors,may_contact_parents}', 'off') = 'tap_to_contact') as tap,
           exists (select 1 from student_tutors stt where stt.org_id = l.org_id and stt.student_id = l.student_id and stt.membership_id = m.id and stt.active) as assigned_me,
           (now() at time zone o.timezone)::date as today
    from lessons l
    join memberships m on m.id = l.taught_by and m.org_id = l.org_id and m.user_id = auth.uid() and m.status = 'active'
    join organisations o on o.id = l.org_id and o.kind = 'centre'
    join students s on s.id = l.student_id and s.org_id = l.org_id
    left join lateral (select org_settings_on(l.org_id, current_date) as s) cfg on true
    where l.lesson_date between p_from and p_to),
  flags as (
    -- a lesson cancelled by staff with no attendance mark is closed; one cancelled THROUGH an attendance mark is still the marker's to change
    select mine.*, (stat <> 'cancelled' or att is not null) and ldate <= today and ldate >= today - win as open_window from mine)
  select lid, oid, oname, sid, sname, slevel, case when see_contact or (tap and assigned_me) then scontact end,
         (tap and assigned_me and nullif(trim(scontact), '') is not null),
         ldate, st, et, subj, stat, att, tr, sess, tp, hw, rm,
         ((ldate + et) at time zone tz) + make_interval(hours => rm_hours),
         -- can_mark: may set attendance now. can_note: may write notes. can_cancel: may also pick a cancellation. can_flag_trial: may flag/unflag a trial.
         (open_window and att_by = 'tutor' and (att is null or mby = auth.uid())),
         open_window,
         (open_window and att_by = 'tutor' and (att is null or mby = auth.uid()) and canc_by = 'tutor'),
         rm_req,
         (open_window and trial_by = 'tutor'),
         (comp_by = 'tutor'),
         (att in ('absent', 'cancelled_early', 'late_cancelled') and no_comp),
         lstream
  from flags
  order by ldate, st, sname;
end $function$;

CREATE OR REPLACE FUNCTION public.centre_invoice_run_rows(p_org uuid, p_month date, p_today date)
 RETURNS TABLE(unit_key text, household_id uuid, unit_student uuid, unit_name text, student_id uuid, student_name text, state text, line_kind text, ord integer, lesson_id uuid, lesson_date date, start_time time without time zone, description text, qty integer, unit_cents bigint, ref_id uuid)
 LANGUAGE plpgsql
 STABLE SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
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
    select l.id as lid, l.student_id as sid, l.lesson_date as ldate, l.start_time as stime, l.subject as subj, coalesce(l.stream, upper((regexp_match(l.level, '(?:^|\s)(G[1-3]|H[1-3]|SL|HL)$', 'i'))[1])) as strm,
           coalesce(nullif(std3_year(l.level), ''), (select std3_year(s9.level) from students s9 where s9.id = l.student_id and s9.org_id = l.org_id)) as yr,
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
         left(coalesce(std3_subject_label(b.subj, b.strm), 'Lesson'), 60) || case when nullif(b.yr, '') is not null then ' · ' || b.yr else '' end || case when b.lstatus = 'cancelled' then ' (cancelled, charged)' else '' end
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
end $function$;

CREATE OR REPLACE FUNCTION public.wa_claim(p_org uuid DEFAULT NULL::uuid, p_max integer DEFAULT 20)
 RETURNS jsonb
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO 'public'
AS $function$
-- B13-FIX: test sends count towards the daily and hourly caps, so the caps can be tried with test mode on
declare o record; tz text; today date; cfg jsonb; used_day int; used_hr int; busy int; room int; claimed int; total int := 0; q record; st jsonb; g guardians; why text; hold text; pay centre_payments;
  res_list jsonb := '[]'::jsonb; fields jsonb; tpl jsonb; tok uuid; centre text; cname text; hname text; conn wa_connections; has_token boolean; tstat text; quiet boolean; l record; nums text;
  num text; is_test boolean; digits text; n_inv int;
begin
  p_max := least(greatest(coalesce(p_max, 1), 1), 100);
  update wa_queue set status = case when attempts >= 3 then 'failed' else 'queued' end, reason = case when attempts >= 3 then 'stuck' else reason end, not_before = now(), updated_at = now()
   where status = 'sending' and updated_at < now() - interval '15 minutes' and (p_org is null or org_id = p_org);
  for o in select distinct x.org_id from wa_queue x where x.status in ('queued', 'held') and x.not_before <= now() and (p_org is null or x.org_id = p_org) order by x.org_id loop
    exit when total >= p_max;
    select timezone, trading_name into tz, centre from organisations where id = o.org_id and kind = 'centre';
    if tz is null then continue; end if;
    today := (now() at time zone tz)::date;
    cfg := wa_org_cfg(o.org_id, today);
    is_test := (cfg->>'test_mode')::boolean;
    quiet := wa_is_quiet(cfg, (now() at time zone tz)::time);
    select count(*) filter (where result in ('sent', 'test_sent') and (at at time zone tz)::date = today), count(*) filter (where result in ('sent', 'test_sent') and at > now() - interval '1 hour')
      into used_day, used_hr from wa_send_log where org_id = o.org_id and at > now() - interval '2 days';
    select count(*) into busy from wa_queue where org_id = o.org_id and status = 'sending';
    room := least((cfg->>'daily_cap')::int - used_day - busy, (cfg->>'per_hour')::int - used_hr - busy, p_max - total);
    continue when room <= 0;
    select * into conn from wa_connections where org_id = o.org_id;
    select exists (select 1 from wa_secrets s where s.org_id = o.org_id and s.kind = 'access_token') into has_token;
    claimed := 0;
    for q in select * from wa_queue where org_id = o.org_id and status in ('queued', 'held') and not_before <= now() order by requested_at, id limit 500 for update skip locked loop
      exit when claimed >= room;
      if quiet and q.kind <> 'staff_alert' then continue; end if;          -- quiet hours: families are not messaged at night; the message simply waits
      why := null; st := null; g := null; tok := null; fields := null; num := null; hold := null; l := null; pay := null;
      -- 1. is this message still wanted?
      if not (cfg->>'enabled')::boolean then why := 'whatsapp_off';
      elsif q.kind = 'lesson_reminder' and not (cfg#>>'{lesson_reminder,enabled}')::boolean then why := 'lesson_reminder_off';
      elsif q.kind = 'invoice' and cfg->>'invoice_mode' = 'off' then why := 'invoice_off';
      elsif q.kind = 'overdue' and not (cfg#>>'{overdue,enabled}')::boolean then why := 'overdue_off';
      elsif q.kind = 'receipt' and not (cfg->>'receipt')::boolean then why := 'receipt_off';
      elsif q.kind = 'absence' and not (cfg->>'absence')::boolean then why := 'absence_off';
      elsif q.kind = 'staff_alert' and not (cfg#>>'{staff_alert,enabled}')::boolean then why := 'staff_alert_off';
      end if;
      if why is null and q.kind in ('invoice', 'overdue') then
        st := email_invoice_state(q.org_id, q.invoice_id, today);
        if not (st->>'ok')::boolean then why := st->>'reason'; elsif not (cfg->>'share_link')::boolean then why := 'no_link'; end if;
      elsif why is null and q.kind = 'receipt' then
        select * into pay from centre_payments where id = q.payment_id and org_id = q.org_id;
        if pay.id is null then why := 'not_found';
        elsif exists (select 1 from centre_payments r where r.reverses_payment_id = pay.id and r.org_id = q.org_id) then why := 'reversed'; end if;
      elsif why is null and q.kind in ('lesson_reminder', 'absence', 'staff_alert') then
        select ls.id, ls.lesson_date, ls.start_time, ls.subject, ls.stream, ls.status, s.name as student, s.end_date, s.active into l
          from lessons ls left join students s on s.id = ls.student_id and s.org_id = ls.org_id where ls.id = q.lesson_id and ls.org_id = q.org_id;
        if l.id is null then why := 'lesson_gone';
        elsif q.kind = 'lesson_reminder' and (l.status = 'cancelled' or ((l.lesson_date + l.start_time) at time zone tz) <= now() or (l.end_date is not null and l.lesson_date > l.end_date) or coalesce(l.active, true) = false) then why := 'lesson_changed';
        elsif q.kind = 'absence' and l.status <> 'cancelled' then why := 'lesson_changed';
        end if;
      end if;
      if why is null and q.kind = 'staff_alert' then
        num := wa_phone_wa(cfg#>>'{staff_alert,number}');
        if num is null then why := 'no_staff_number';
        elsif not (case q.info->>'what' when 'cancelled' then (cfg#>>'{staff_alert,on_cancel}')::boolean when 'added' then (cfg#>>'{staff_alert,on_add}')::boolean else (cfg#>>'{staff_alert,on_move}')::boolean end) then why := 'staff_alert_off'; end if;
      elsif why is null then
        select * into g from guardians x where x.id = q.guardian_id and x.org_id = q.org_id;
        why := case when g.id is null then 'no_recipient' when wa_phone_wa(g.phone) is null then 'no_phone' when not g.whatsapp_ok then 'no_consent' when g.whatsapp_status = 'bad' then 'bad_number' end;
        num := wa_phone_wa(g.phone);
      end if;
      if why is not null then
        update wa_queue set status = case when why in ('no_recipient', 'no_phone', 'no_consent', 'bad_number', 'no_staff_number') then 'skipped' else 'cancelled' end, reason = why, updated_at = now() where id = q.id;
        insert into wa_send_log(org_id, queue_id, kind, invoice_id, lesson_id, guardian_id, to_masked, template, result, detail)
        values (q.org_id, q.id, q.kind, q.invoice_id, q.lesson_id, q.guardian_id, wa_mask(num), q.kind,
                case when why in ('no_recipient', 'no_phone', 'no_consent', 'bad_number', 'no_staff_number') then 'skipped' else 'cancelled' end, why);
        continue;
      end if;
      -- 2. may it go yet? (Only approved templates are ever sent: the 24-hour rule. A real send needs the centre's connection and token.)
      tpl := wa_tpl(cfg, q.kind);
      if not is_test then
        select w.status into tstat from wa_templates w where w.org_id = q.org_id and w.kind = q.kind and w.meta_name = tpl->>'name' and w.language = tpl->>'language';
        hold := case when conn.org_id is null or not has_token then 'not_connected' when tstat is null then 'template_not_checked' when tstat <> 'approved' then 'template_' || tstat end;
      end if;
      if hold is not null then
        if q.status <> 'held' or q.reason is distinct from hold then
          update wa_queue set status = 'held', reason = hold, updated_at = now() where id = q.id;
          insert into wa_send_log(org_id, queue_id, kind, invoice_id, lesson_id, guardian_id, to_masked, template, result, detail) values (q.org_id, q.id, q.kind, q.invoice_id, q.lesson_id, q.guardian_id, wa_mask(num), q.kind, 'held', hold);
        end if;
        continue;
      end if;
      -- 3. the values for the template's {{1}}, {{2}} ...
      select name into hname from households where id = q.household_id and org_id = q.org_id;
      cname := coalesce(cfg->>'centre_name', centre);
      fields := jsonb_build_object('centre', cname, 'contact', coalesce(cfg->>'reply_to', ''), 'name', coalesce(nullif(trim(g.name), ''), hname, 'there'));
      if q.kind in ('lesson_reminder', 'absence') then
        fields := fields || jsonb_build_object('student', l.student, 'date', l.lesson_date, 'time', to_char(l.start_time, 'HH24:MI'), 'subject', coalesce(std3_subject_label(l.subject, l.stream), ''));
      elsif q.kind = 'staff_alert' then
        fields := fields || jsonb_build_object('tutor', q.info->>'tutor', 'what', q.info->>'what', 'student', l.student, 'date', l.lesson_date, 'time', to_char(l.start_time, 'HH24:MI'));
      elsif q.kind = 'receipt' then
        select string_agg(x.num, ', ' order by x.num), count(*) into nums, n_inv from (select distinct i.number_text num from centre_payment_allocations a
          join centre_invoices i on i.id = a.invoice_id and i.org_id = a.org_id where a.payment_id = pay.id and a.org_id = q.org_id limit 3) x;
        fields := fields || jsonb_build_object('number', coalesce(nums, ''), 'amount_cents', pay.amount_cents, 'paid_on', pay.received_on);
      else
        tok := email_share_token(q.org_id, q.invoice_id, today);
        fields := fields || jsonb_build_object('number', st->>'number', 'amount_cents', (st->>'balance_cents')::bigint, 'due_date', st->>'due_date',
                  'days_overdue', greatest(today - (st->>'due_date')::date, 0), 'token', tok);
      end if;
      update wa_queue set status = 'sending', reason = null, attempts = attempts + 1, updated_at = now() where id = q.id;
      res_list := res_list || jsonb_build_object('queue_id', q.id, 'org_id', q.org_id, 'kind', q.kind, 'attempt', q.attempts + 1, 'to', num, 'phone_number_id', conn.phone_number_id,
        'test_mode', is_test, 'template', jsonb_build_object('name', tpl->>'name', 'language', tpl->>'language'), 'var_order', tpl->'vars', 'fields', fields);
      claimed := claimed + 1; total := total + 1;
    end loop;
  end loop;
  return res_list;
end $function$;

-- ---------------------------------------------------------------- grants (a function dropped and made again starts with none)
do $$
declare f text;
begin
  foreach f in array array['staff_save_slot(uuid,uuid,uuid[],integer,time without time zone,time without time zone,uuid,text,numeric,text)',
                           'tutor_my_lessons(date,date)', 'tutor_my_slots()'] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
  execute 'revoke all on function public.staff_save_slot_core(uuid,uuid,uuid[],integer,time without time zone,time without time zone,uuid,text,numeric,text) from public, anon, authenticated';
end $$;
