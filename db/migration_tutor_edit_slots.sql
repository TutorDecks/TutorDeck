-- =====================================================================================================
-- T6.5 — a tutor changes or stops their own weekly slot from a day, with notice            undo: migration_tutor_edit_slots_down.sql
-- =====================================================================================================
-- Needs the whole chain before it (LAST link, after b10_fix): tutor_own_lessons (tutor_own_gate, weekly slots), tutor_link_propose (the request flow), slot_changes (starts_on / stopped_from,
-- lesson_change_blocker), b5_fix (staff_tutor_changes). Run on the DEV project first. Safe to run twice. Changes no row of data. Money, deposits and invoices are not touched.
--
-- WHAT THE CENTRE DECIDES (new settings, read as of TODAY; assets/js/org-settings.js has the labels, defaults and help; org_validate_settings checks them)
--   tutor_edit.change_notice_days   0-180, default 7    a change of day / start time / length must START at least this many days from today
--   tutor_edit.stop_notice_days     0-180, default 14   stopping a slot (or cancelling it outright) needs at least this many days; never less than the change notice (validated)
--   tutor_edit.inside_notice        request (default) | refuse    a change inside the notice becomes a REQUEST staff approve (the T6.4 request flow), or is refused in plain words
--   tutors.may_contact_parents      off (default) | tap_to_contact   tap_to_contact: a tutor's OWN lesson sheet shows the parent's number with WhatsApp and call links, only for students
--                                   assigned to that tutor. It EXTENDS lessons.tutors_see_parent_contact (kept, unchanged): the number is returned when that old switch is on (as before: assigned or not)
--                                   OR when this is tap_to_contact AND the tutor is assigned to the student. off + old switch off = no number, as today.
--   The mode itself is the existing lessons.timetable_editing (tutors_direct = what the brief called tutors_own; tutors_propose = every action is a request) and the existing switch
--   lessons.tutors_edit.weekly_slots (off by default). Nothing here works unless both allow it.
--
-- WHAT A TUTOR CAN DO (only on a weekly slot THEY teach, for a student assigned to them, never a group class)
--   tutor_slot_change(slot, from, weekday, start, end, reason)   change the day, start time and/or length FROM a day: the old slot stops on that day and a NEW slot starts on it (rate,
--                                subject and student copied; a tutor never sees or types a price). The slot's lessons from that day that nobody has marked, paid or invoiced move to the new
--                                day and time (same week, notes and links kept); a lesson whose new day would fall before the start day stays where it is. Marked, paid, invoiced, cancelled,
--                                started lessons and every PAST lesson are never touched. A moved lesson's price follows the student's own rate if the length changed (the tutor types no money).
--   tutor_slot_stop(slot, from, reason)   stop the slot from a day: no lesson is made from then on; its untouched future lessons are CANCELLED with no charge (like a tutor's own cancel).
--   tutor_save_slot (changing a slot) and tutor_stop_slot are the older names: they now go through the same rules from the earliest day the notice allows, so there is no way round it.
--   p_from null = the earliest day the notice allows. NOTICE: from - today must be at least the days above; inside it the answer is a request or a refusal (inside_notice).
--   A request made inside the notice is approved with staff_decide_request as always; the tutor's function then runs again for real WITHOUT the notice check (a day that has passed by then means
--   "from today"); every OTHER rule (not marked, clashes, holiday, the monthly limit, the switch) is checked again. Staff are told through the existing Tutor changes list
--   (staff_tutor_changes, NOT replaced: it already lists every lesson and slot a tutor changed in the last 7 days from changed_by_tutor_*; this migration sets those columns on the new
--   slot and on each moved or cancelled lesson, and writes one audit row per change in the same shape as a lesson move). The family is NOT messaged.
--
-- REPLACES (cumulative copies of the chain's latest version; an assembler that orders migrations in parallel must copy the LATEST version of each, then re-apply the T6.5 edits marked 'T6.5'):
--   org_validate_settings(jsonb)  (b9_fix's version + the T6.5 block at the end), tutor_changes_used, tutor_do, tutor_submit, schedule_target_key, schedule_request_reason,
--   tutor_save_slot, tutor_stop_slot, tutor_my_schedule (tutor_link_propose's version), tutor_my_slots (dropped and created: new columns),
--   tutor_my_lessons (dropped and created: one new column parent_contact_tap) and the check on schedule_requests.kind (two new kinds).
-- NEW: tutor_slot_change, tutor_slot_stop (browsers), tutor_edit_rules, tutor_slot_ctx, tutor_slot_change_do, tutor_slot_stop_do (internal).
-- The Supabase API refuses a DELETE / UPDATE without WHERE (pg-safeupdate): every statement below has one.
-- =====================================================================================================

-- ---------------------------------------------------------------- 1. two new kinds of request
do $$ begin
  alter table public.schedule_requests drop constraint if exists schedule_requests_kind_check;
  alter table public.schedule_requests add constraint schedule_requests_kind_check
    check (kind in ('postpone', 'revert', 'cancel', 'add_lesson', 'save_slot', 'stop_slot', 'slot_change', 'slot_stop', 'generate', 'link'));
end $$;

-- ---------------------------------------------------------------- 2. the settings validator (b9_fix's version + the T6.5 block)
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
end $$;

-- what counts toward max_changes_per_month: the two new slot actions count as one change each
create or replace function public.tutor_changes_used(p_org uuid, p_user uuid, p_tz text) returns int
language sql stable security definer set search_path = public as $$
  select count(*)::int from audit_log a
   where a.org_id = p_org and a.actor = p_user
     and a.action in ('tutor_postpone_lesson', 'tutor_revert_lesson', 'tutor_cancel_lesson', 'tutor_add_lesson', 'tutor_save_slot', 'tutor_stop_slot', 'tutor_slot_change', 'tutor_slot_stop')
     and a.at >= date_trunc('month', now() at time zone p_tz) at time zone p_tz
$$;

-- ---------------------------------------------------------------- 3. the centre's rules for a tutor's weekly-slot changes (internal; read as of a day)
-- change_days: notice for a change of day / start / length; stop_days: notice for stopping a slot (never less than change_days); inside: what happens INSIDE the notice
-- (request = it becomes a request staff answer, refuse = refused in plain words); tap: whether a tutor may tap to contact the parents of their own students.
-- A missing key means the default: 7 days, 14 days, request, off.
create or replace function public.tutor_edit_rules(p_org uuid, p_on date) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('change_days', n.ch, 'stop_days', greatest(n.st, n.ch),
                            'inside', case when n.inside = 'refuse' then 'refuse' else 'request' end,
                            'tap', case when n.tap = 'tap_to_contact' then 'tap_to_contact' else 'off' end)
    from (select coalesce(nullif(c.s #>> '{tutor_edit,change_notice_days}', '')::int, 7) as ch,
                 coalesce(nullif(c.s #>> '{tutor_edit,stop_notice_days}', '')::int, 14) as st,
                 coalesce(c.s #>> '{tutor_edit,inside_notice}', 'request') as inside,
                 coalesce(c.s #>> '{tutors,may_contact_parents}', 'off') as tap
            from (select org_settings_on(p_org, p_on) as s) c) n
$$;

-- ---------------------------------------------------------------- 4. the checks both slot workers start with (internal)
-- Who: the tutor of THIS slot, assigned to its student, at a centre that lets tutors edit and has the weekly-slots switch on (tutor_own_gate: the same words as ever), never a group class.
-- When: the change starts on p_from (today or a day to come, within a year). Notice: p_from must be at least change_days / stop_days after the centre's today, unless the request was
-- ALREADY accepted as a request inside the notice (p_in_notice: set only by tutor_submit, never by a tutor): then a day that has passed by approval time means "from today".
create or replace function public.tutor_slot_ctx(p_slot uuid, p_from date, p_stop boolean, p_in_notice boolean) returns jsonb
language plpgsql security definer set search_path = public as $$
declare sl recurring_slots; g jsonb; mem uuid; today date; eff date; need int;
begin
  if auth.uid() is null or p_slot is null then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  select * into sl from recurring_slots where id = p_slot;
  if not found or sl.taught_by is null then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  g := public.tutor_own_gate(sl.org_id, sl.student_id, 'weekly_slots');
  mem := (g->>'mem')::uuid; today := (g->>'today')::date;
  if sl.taught_by is distinct from mem or not sl.active then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  if sl.session_key is not null then raise exception 'GROUP_CLASS: this is a group class. Ask an admin to change it' using errcode = 'P0001'; end if;
  if p_from is null then raise exception 'BAD_DATE: pick the day the change starts' using errcode = 'P0001'; end if;
  eff := case when coalesce(p_in_notice, false) then greatest(p_from, today) else p_from end;
  if eff < today or eff > today + 365 then raise exception 'BAD_DATE: pick today or a day to come, within the next year' using errcode = 'P0001'; end if;
  need := (public.tutor_edit_rules(sl.org_id, today) ->> case when p_stop then 'stop_days' else 'change_days' end)::int;
  if not coalesce(p_in_notice, false) and eff - today < need then
    raise exception 'NOTICE: your centre needs % day% notice to % a weekly slot. The earliest day is %. Ask an admin if it can''t wait',
      need, case when need = 1 then '' else 's' end, case when p_stop then 'stop' else 'change' end, to_char(today + need, 'Dy DD Mon YYYY') using errcode = 'P0001'; end if;
  return jsonb_build_object('org', sl.org_id, 'mem', mem, 'tz', g->>'tz', 'today', today, 'eff', eff, 'gate', g);
end $$;

-- ---------------------------------------------------------------- 5. CHANGE one of my weekly slots from a day (day, start time, length) (the worker; internal)
-- The old slot STOPS on p_from and a NEW slot (same student, tutor, subject and rate, copied: a tutor never sees or types a price) STARTS on p_from. The lessons of the old slot from that
-- day on that nobody has marked, paid or invoiced (and that are still to come, and are this tutor's own) are MOVED to the new day and time, in the same week as they were, keeping
-- their notes and links; a lesson whose new day would fall before p_from stays where it is (nothing is lost, nothing is doubled). Anything marked, paid, invoiced, cancelled or
-- already started is never touched, and past lessons never. A new length re-works the price of a MOVED lesson from the student's own rate (the tutor types no money).
-- A move onto a holiday, or onto a lesson the tutor or the student already has, refuses the whole change (nothing is half-done). One audit row, in the shape of the other tutor changes.
create or replace function public.tutor_slot_change_do(p_slot uuid, p_from date, p_weekday int, p_start time, p_end time, p_reason text, p_in_notice boolean default false) returns jsonb
language plpgsql security definer set search_path = public as $$
declare cx jsonb := public.tutor_slot_ctx(p_slot, p_from, false, coalesce(p_in_notice, false)); org uuid := (cx->>'org')::uuid; mem uuid := (cx->>'mem')::uuid; tz text := cx->>'tz';
        today date := (cx->>'today')::date; eff date := (cx->>'eff')::date; sl recurring_slots; st students; why text := nullif(trim(coalesce(p_reason, '')), ''); mins int;
        clash text; hol text; new_id uuid; x lessons; ids uuid[]; mv uuid[] := '{}'; wk date; tgt date; before_j jsonb := '[]'::jsonb; after_j jsonb := '[]'::jsonb; kept int := 0; amt numeric;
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
  insert into audit_log(org_id, actor, action, table_name, row_id, before, after)
  values (org, auth.uid(), 'tutor_slot_change', 'recurring_slots', p_slot::text,
          jsonb_build_object('lessons', before_j, 'weekday', sl.weekday, 'start', sl.start_time, 'end', sl.end_time),
          jsonb_build_object('lessons', after_j, 'reason', why, 'what', 'moved', 'via_slot', true, 'new_slot_id', new_id, 'from', eff, 'weekday', p_weekday, 'start', p_start, 'end', p_end,
                             'student_id', sl.student_id, 'lessons_kept', kept, 'in_notice', coalesce(p_in_notice, false)));
  return jsonb_build_object('slot_id', new_id, 'old_slot_id', p_slot, 'from', eff, 'lessons_moved', array_length(mv, 1), 'lessons_kept', kept, 'awaiting_centre', sl.price_pending);
end $$;

-- ---------------------------------------------------------------- 6. STOP one of my weekly slots from a day (the worker; internal)
-- The slot stops on p_from (no lesson is made for it from then on). Its lessons from that day on that are still to come, are this tutor's own and that nobody has marked, paid or
-- invoiced are CANCELLED with no charge (the same cancel a tutor makes by hand: the family is not charged, no make-up credit is made, staff are told); the others stay as they are.
-- Pressing it twice, or on a slot that already stops earlier, changes nothing (stopped = 0).
create or replace function public.tutor_slot_stop_do(p_slot uuid, p_from date, p_reason text, p_in_notice boolean default false) returns jsonb
language plpgsql security definer set search_path = public as $$
declare cx jsonb := public.tutor_slot_ctx(p_slot, p_from, true, coalesce(p_in_notice, false)); org uuid := (cx->>'org')::uuid; mem uuid := (cx->>'mem')::uuid; tz text := cx->>'tz';
        today date := (cx->>'today')::date; eff date := (cx->>'eff')::date; sl recurring_slots; why text := nullif(trim(coalesce(p_reason, '')), ''); ids uuid[]; x lessons;
        before_j jsonb := '[]'::jsonb; after_j jsonb := '[]'::jsonb; kept int;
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
  insert into audit_log(org_id, actor, action, table_name, row_id, before, after)
  values (org, auth.uid(), 'tutor_slot_stop', 'recurring_slots', p_slot::text,
          jsonb_build_object('lessons', before_j, 'weekday', sl.weekday, 'start', sl.start_time, 'end', sl.end_time),
          jsonb_build_object('lessons', after_j, 'reason', why, 'what', 'cancelled', 'via_slot', true, 'from', eff, 'student_id', sl.student_id, 'lessons_kept', kept, 'in_notice', coalesce(p_in_notice, false)));
  return jsonb_build_object('stopped', 1, 'stop_from', eff, 'lessons_cancelled', coalesce(array_length(ids, 1), 0), 'lessons_kept', kept);
end $$;

-- ---------------------------------------------------------------- 7. the public functions a tutor calls
-- tutor_slot_change / tutor_slot_stop: p_from null = the earliest day the centre's notice allows. tutor_save_slot (change) and tutor_stop_slot are the older names: they now follow the same
-- rules (from the earliest allowed day), so there is no way round the notice. Adding a NEW weekly slot (p_slot null) is unchanged.
create or replace function public.tutor_slot_change(p_slot uuid, p_from date, p_weekday int, p_start time, p_end time, p_reason text default null) returns jsonb
language sql security definer set search_path = public as $$
  select public.tutor_submit('slot_change', jsonb_build_object('slot', p_slot, 'from', p_from, 'weekday', p_weekday, 'start', p_start, 'end', p_end, 'reason', p_reason)) $$;
create or replace function public.tutor_slot_stop(p_slot uuid, p_from date, p_reason text default null) returns jsonb
language sql security definer set search_path = public as $$
  select public.tutor_submit('slot_stop', jsonb_build_object('slot', p_slot, 'from', p_from, 'reason', p_reason)) $$;
create or replace function public.tutor_save_slot(p_slot uuid, p_student uuid, p_weekday int, p_start time, p_end time, p_subject text default null) returns jsonb
language sql security definer set search_path = public as $$
  select case when p_slot is null
              then public.tutor_submit('save_slot', jsonb_build_object('slot', p_slot, 'student', p_student, 'weekday', p_weekday, 'start', p_start, 'end', p_end, 'subject', p_subject))
              else public.tutor_submit('slot_change', jsonb_build_object('slot', p_slot, 'weekday', p_weekday, 'start', p_start, 'end', p_end)) end $$;
create or replace function public.tutor_stop_slot(p_slot uuid) returns jsonb
language sql security definer set search_path = public as $$
  select public.tutor_submit('slot_stop', jsonb_build_object('slot', p_slot)) $$;

-- ---------------------------------------------------------------- 8. the request flow knows the two new kinds
create or replace function public.tutor_do(p_kind text, a jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
begin
  return case p_kind
    when 'postpone'   then public.tutor_change_apply((a->>'lesson')::uuid, 'postpone', (a->>'date')::date, (a->>'start')::time, a->>'reason')
    when 'revert'     then public.tutor_change_apply((a->>'lesson')::uuid, 'revert', null, null, a->>'reason')
    when 'cancel'     then public.tutor_change_apply((a->>'lesson')::uuid, 'cancel', null, null, a->>'reason')
    when 'add_lesson' then public.tutor_add_lesson_do((a->>'student')::uuid, (a->>'date')::date, (a->>'start')::time, (a->>'end')::time, a->>'subject', a->>'note')
    when 'save_slot'  then public.tutor_save_slot_do((a->>'slot')::uuid, (a->>'student')::uuid, (a->>'weekday')::int, (a->>'start')::time, (a->>'end')::time, a->>'subject')
    when 'stop_slot'  then public.tutor_stop_slot_do((a->>'slot')::uuid)
    when 'slot_change' then public.tutor_slot_change_do((a->>'slot')::uuid, (a->>'from')::date, (a->>'weekday')::int, (a->>'start')::time, (a->>'end')::time, a->>'reason', coalesce((a->>'in_notice')::boolean, false))
    when 'slot_stop'  then public.tutor_slot_stop_do((a->>'slot')::uuid, (a->>'from')::date, a->>'reason', coalesce((a->>'in_notice')::boolean, false))
    when 'generate'   then public.tutor_generate_lessons_do((a->>'org')::uuid, (a->>'from')::date, (a->>'to')::date)
    when 'link'       then public.tutor_set_link_do((a->>'student')::uuid, (a->>'lesson')::uuid, a->>'link')
    else null end;
end $$;

create or replace function public.schedule_target_key(p_kind text, a jsonb) returns text
language sql immutable set search_path = public as $$
  select case
    when p_kind in ('postpone', 'revert', 'cancel') then 'lesson:' || coalesce(a->>'lesson', '')
    when p_kind = 'add_lesson' then 'add:' || coalesce(a->>'student', '') || ':' || coalesce(a->>'date', '') || ':' || coalesce(a->>'start', '')
    when p_kind = 'save_slot' and a->>'slot' is null then 'newslot:' || coalesce(a->>'student', '') || ':' || coalesce(a->>'weekday', '') || ':' || coalesce(a->>'start', '')
    when p_kind in ('save_slot', 'stop_slot', 'slot_change', 'slot_stop') then 'slot:' || coalesce(a->>'slot', '')
    when p_kind = 'generate' then 'gen:' || coalesce(a->>'org', '') || ':' || coalesce(a->>'from', '') || ':' || coalesce(a->>'to', '')
    when p_kind = 'link' then 'link:' || case when a->>'lesson' is not null then 'lesson:' || (a->>'lesson') else 'student:' || coalesce(a->>'student', '') end
    else p_kind end
$$;

create or replace function public.schedule_request_reason(p_code text) returns text
language sql immutable set search_path = public as $$
  select case p_code
    when 'NOT_FOUND'       then 'The lesson or student is no longer this tutor''s, or no longer exists'
    when 'NOT_ALLOWED'     then 'Your centre no longer lets tutors change the timetable'
    when 'SWITCH_OFF'      then 'Your centre has switched this kind of change off since the request was made'
    when 'ALREADY_MARKED'  then 'The lesson has been marked since the request was made'
    when 'CANCELLED'       then 'The lesson has been cancelled since the request was made'
    when 'LOCKED'          then 'The lesson has been paid or put on an invoice since the request was made'
    when 'NOT_MOVED'       then 'The lesson is already at its usual time'
    when 'NO_SLOT'         then 'The lesson no longer has a usual slot to go back to'
    when 'SLOT_CHANGED'    then 'The usual slot has changed since the request was made'
    when 'PAST'            then 'The lesson has already started or is over'
    when 'TOO_LATE'        then 'It is now too close to the lesson: your centre''s notice time has passed'
    when 'LIMIT'           then 'The tutor has used all their schedule changes for this month'
    when 'BAD_DATE'        then 'The day or time asked for has passed or is out of range'
    when 'BAD_TIME'        then 'The time asked for is not possible'
    when 'BAD_RANGE'       then 'The dates asked for are no longer possible'
    when 'HOLIDAY'         then 'The day asked for is now a centre holiday'
    when 'CLASH'           then 'The tutor already has a lesson at that time'
    when 'ALREADY_THERE'   then 'The student already has a lesson at that time'
    when 'SLOT_CLASH'      then 'The student already has a weekly lesson at that time'
    when 'TUTOR_CLASH'     then 'The tutor already has a weekly lesson at that time'
    when 'NO_CHANGE'       then 'It is already the way the tutor asked for'
    when 'STUDENT_ENDED'   then 'The student''s lessons have ended'
    when 'GROUP_CLASS'     then 'This is a group class, which only an admin changes'
    when 'GROUP_NOT_YOURS' then 'The lesson is part of a class that includes other tutors'' lessons'
    when 'BAD_LINK'        then 'The link is not a valid https:// link'
    when 'REASON_REQUIRED' then 'The reason is missing or too short'
    when 'TOO_LONG'        then 'A text in the request is too long'
    when 'NOTICE'          then 'The notice your centre needs for a weekly-slot change has not been given'
    when 'SLOT_STOPPED'    then 'The weekly slot already stops before that day'
    else 'It can no longer be done'
  end
$$;

create or replace function public.tutor_submit(p_kind text, a jsonb) returns jsonb
language plpgsql security definer set search_path = public as $$
declare me uuid := auth.uid(); org uuid; mem uuid; tz text; today date; cfg jsonb; mode text; days int; mx int; used int; pend int; key text; res jsonb := null; rid uuid; sid uuid; lid uuid; slid uuid;
        f date; t date; nxt jsonb := a; eff date; need int; rules jsonb; frc boolean := false;
begin
  if me is null or p_kind not in ('postpone', 'revert', 'cancel', 'add_lesson', 'save_slot', 'stop_slot', 'slot_change', 'slot_stop', 'generate', 'link') then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  lid := (a->>'lesson')::uuid; slid := (a->>'slot')::uuid; sid := (a->>'student')::uuid;
  org := case
    when p_kind in ('postpone', 'revert', 'cancel') then (select l.org_id from lessons l where l.id = lid)
    when p_kind = 'add_lesson' then (select s.org_id from students s where s.id = sid)
    when p_kind in ('save_slot', 'stop_slot', 'slot_change', 'slot_stop') then case when slid is not null then (select x.org_id from recurring_slots x where x.id = slid) else (select s.org_id from students s where s.id = sid) end
    when p_kind = 'generate' then (a->>'org')::uuid
    else case when lid is not null then (select l.org_id from lessons l where l.id = lid) else (select s.org_id from students s where s.id = sid) end end;
  if org is null then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  select m.id, o.timezone into mem, tz from memberships m join organisations o on o.id = m.org_id and o.kind = 'centre'
   where m.org_id = org and m.user_id = me and m.role = 'tutor' and m.status = 'active';
  if mem is null then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  today := (now() at time zone tz)::date;
  cfg := org_settings_on(org, today);
  mode := coalesce(cfg #>> '{lessons,timetable_editing}', 'admin_only');
  -- T6.5: a change or stop of a weekly slot starts on a day (default: the earliest the notice allows). INSIDE the notice it is refused in plain words, or, when the centre
  -- allows it (tutor_edit.inside_notice = request), it becomes a request staff answer: the tutor's own function then runs for real on approval, without the notice check.
  if p_kind in ('slot_change', 'slot_stop') and mode in ('tutors_direct', 'tutors_propose') then
    rules := public.tutor_edit_rules(org, today);
    need := (rules ->> case when p_kind = 'slot_stop' then 'stop_days' else 'change_days' end)::int;
    eff := coalesce((a->>'from')::date, today + need);
    if eff < today or eff > today + 365 then raise exception 'BAD_DATE: pick today or a day to come, within the next year' using errcode = 'P0001'; end if;
    nxt := a || jsonb_build_object('from', eff);
    if eff - today < need then
      if rules ->> 'inside' <> 'request' then
        raise exception 'NOTICE: your centre needs % day% notice to % a weekly slot. The earliest day is %. Ask an admin if it can''t wait',
          need, case when need = 1 then '' else 's' end, case when p_kind = 'slot_stop' then 'stop' else 'change' end, to_char(today + need, 'Dy DD Mon YYYY') using errcode = 'P0001'; end if;
      nxt := nxt || jsonb_build_object('in_notice', true); frc := true;
    end if;
  end if;
  if mode <> 'tutors_propose' and not frc then return public.tutor_do(p_kind, nxt); end if;   -- direct (or refused by the worker, in its own words)

  -- ---- tutors_propose: a request
  perform public.schedule_requests_expire(org);
  perform pg_advisory_xact_lock(hashtextextended('tutor_own:' || mem::text, 0));          -- two presses together: the second sees the first one's request
  if p_kind = 'generate' then                                                              -- fix the dates now, so approving later means what the tutor saw
    f := coalesce((a->>'from')::date, today); t := coalesce((a->>'to')::date, f + 27);
    nxt := a || jsonb_build_object('from', f, 'to', t);
  end if;
  key := public.schedule_target_key(p_kind, nxt);
  if exists (select 1 from schedule_requests r where r.org_id = org and r.membership_id = mem and r.target_key = key and r.status = 'pending') then
    raise exception 'ALREADY_PENDING: you have already asked for this and an admin hasn''t answered yet. Take that request back first if you want to change it' using errcode = 'P0001'; end if;
  mx := coalesce((cfg #>> '{lessons,max_changes_per_month}')::int, 0);
  if mx > 0 and p_kind not in ('generate', 'link') then                                    -- waiting requests use up the month's changes too (the worker below counts the done ones)
    used := public.tutor_changes_used(org, me, tz);
    select count(*)::int into pend from schedule_requests r where r.org_id = org and r.membership_id = mem and r.status = 'pending' and r.kind not in ('generate', 'link');
    if used + pend >= mx then
      raise exception 'LIMIT: you have used your % schedule change% for this month, counting the requests that are still waiting. Ask an admin', mx, case when mx = 1 then '' else 's' end using errcode = 'P0001'; end if;
  end if;
  begin                                                                                    -- every rule, for real, then undo it all
    res := public.tutor_do(p_kind, nxt);
    raise exception 'dry run' using errcode = 'TD001';
  exception when sqlstate 'TD001' then null;                                               -- (any other error is a real refusal and goes to the tutor as it is)
  end;
  if p_kind in ('stop_slot', 'slot_stop') and coalesce((res->>'stopped')::int, 0) = 0 then raise exception 'NO_CHANGE: that weekly slot is already stopped' using errcode = 'P0001'; end if;
  if p_kind = 'link' and not coalesce((res->>'changed')::boolean, false) then raise exception 'NO_CHANGE: that is already the link' using errcode = 'P0001'; end if;
  if p_kind = 'generate' and coalesce((res->>'created')::int, 0) = 0 then raise exception 'NOTHING_TO_DO: there are no new lessons to create in those dates' using errcode = 'P0001'; end if;
  if sid is null then sid := coalesce((select l.student_id from lessons l where l.id = lid), (select x.student_id from recurring_slots x where x.id = slid)); end if;
  days := coalesce((cfg #>> '{lessons,request_expiry_days}')::int, 14);
  insert into schedule_requests(org_id, membership_id, kind, payload, target_key, lesson_id, slot_id, student_id, reason, expires_at)
  values (org, mem, p_kind, nxt, key, lid, slid, sid, nullif(trim(coalesce(a->>'reason', '')), ''), now() + make_interval(days => days))
  returning id into rid;
  insert into audit_log(org_id, actor, action, table_name, row_id, after)
  values (org, me, 'schedule_request_created', 'schedule_requests', rid::text, jsonb_build_object('kind', p_kind, 'student_id', sid, 'lesson_id', lid, 'slot_id', slid, 'in_notice', frc));
  return jsonb_build_object('requested', true, 'request_id', rid, 'kind', p_kind, 'status', 'pending', 'expires_at', now() + make_interval(days => days), 'in_notice', frc);
end $$;

-- ---------------------------------------------------------------- 9. what staff and the tutor read
create or replace function public.tutor_my_schedule(p_from date, p_to date) returns jsonb
language plpgsql stable security definer set search_path = public as $$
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
           'minutes', (extract(epoch from (l.end_time - l.start_time)) / 60)::int, 'subject', l.subject,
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
end $$;

drop function if exists public.tutor_my_slots();
create or replace function public.tutor_my_slots()
returns table(slot_id uuid, org_id uuid, org_name text, weekday int, start_time time, end_time time, subject text,
              student_id uuid, student_name text, student_level text, session_key uuid, timetable_editing text,
              can_change boolean, is_group boolean, awaiting_centre boolean, pending_request uuid, pending_kind text,
              starts_on date, stopped_from date, change_notice_days int, stop_notice_days int, inside_notice text)
language plpgsql stable security definer set search_path = public as $$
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
           sl.starts_on, sl.stopped_from, (c.er->>'change_days')::int, (c.er->>'stop_days')::int, c.er->>'inside'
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
end $$;

drop function if exists public.tutor_my_lessons(date, date);
create or replace function public.tutor_my_lessons(p_from date, p_to date)
returns table(lesson_id uuid, org_id uuid, org_name text, student_id uuid, student_name text, student_level text, parent_contact text, parent_contact_tap boolean,
              lesson_date date, start_time time, end_time time, subject text, status text, attendance text, trial boolean,
              session_id uuid, topics text, homework text, remarks text, remarks_due_at timestamptz,
              can_mark boolean, can_note boolean, can_cancel boolean, remarks_required boolean,
              can_flag_trial boolean, tutor_sets_compensation boolean, charge_pending boolean)
language plpgsql stable security definer set search_path = public as $$
begin
  if auth.uid() is null then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  if p_from is null or p_to is null or p_to < p_from or p_to - p_from > 62 then
    raise exception 'BAD_RANGE: ask for at most 62 days' using errcode = 'P0001'; end if;
  return query
  with mine as (
    select l.id as lid, l.org_id as oid, o.trading_name as oname, o.timezone as tz, l.student_id as sid, s.name as sname, s.level as slevel, s.contact as scontact,
           l.lesson_date as ldate, l.start_time as st, l.end_time as et, l.subject as subj, l.status as stat, l.attendance as att, l.trial as tr,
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
         (att in ('absent', 'cancelled_early', 'late_cancelled') and no_comp)
  from flags
  order by ldate, st, sname;
end $$;

-- ---------------------------------------------------------------- who may call what
do $$
declare f text;
begin
  foreach f in array array['tutor_slot_change(uuid,date,int,time,time,text)', 'tutor_slot_stop(uuid,date,text)', 'tutor_save_slot(uuid,uuid,int,time,time,text)', 'tutor_stop_slot(uuid)',
                           'tutor_my_schedule(date,date)', 'tutor_my_slots()', 'tutor_my_lessons(date,date)'] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
  foreach f in array array['tutor_edit_rules(uuid,date)', 'tutor_slot_ctx(uuid,date,boolean,boolean)', 'tutor_slot_change_do(uuid,date,int,time,time,text,boolean)',
                           'tutor_slot_stop_do(uuid,date,text,boolean)', 'tutor_submit(text,jsonb)', 'tutor_do(text,jsonb)', 'schedule_target_key(text,jsonb)', 'schedule_request_reason(text)',
                           'tutor_changes_used(uuid,uuid,text)'] loop
    execute format('revoke all on function public.%s from public, anon, authenticated', f);
  end loop;
end $$;
