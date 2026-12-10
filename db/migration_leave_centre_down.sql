-- Undo of migration_leave_centre.sql (T24c.5): puts back the previous settings check, org_invite and data-export catalogue, removes the leave functions, triggers, markers and the
-- tutor_leaves table. A membership that had ENDED becomes 'disabled' (no access either way: the old status list has no 'ended'); no lesson, pay or money row is touched, and lessons
-- that were unassigned for a leave simply stay unassigned (staff can reassign them from the Timetable). Safe to run twice.
drop trigger if exists lessons_leave_guard on public.lessons;
drop trigger if exists slots_leave_guard on public.recurring_slots;
drop trigger if exists memberships_leave_guard on public.memberships;
drop function if exists public.lessons_leave_guard();
drop function if exists public.slots_leave_guard();
drop function if exists public.memberships_leave_guard();
drop function if exists public.tutor_ended_pay_lessons(uuid, date);
drop function if exists public.tutor_ended_pay_month(uuid, date);
drop function if exists public.tutor_ended_pay_centres();
drop function if exists public.tutor_ended_pay_orgs();
drop function if exists public.td_restore_claims(text);
drop function if exists public.td_impersonate_owner(uuid);
drop function if exists public.td_settings_raw(uuid, date);
drop function if exists public.tutor_leave_withdraw(uuid);
drop function if exists public.tutor_leave_request(uuid, date, text);
drop function if exists public.tutor_leave_state();
drop function if exists public.staff_needs_tutor(uuid);
drop function if exists public.staff_leave_people(uuid);
drop function if exists public.staff_leave_decline(uuid, uuid, text);
drop function if exists public.staff_leave_cancel(uuid, uuid, text);
drop function if exists public.staff_leave_start(uuid, uuid, date, text, text, boolean);
drop function if exists public.staff_leave_preview(uuid, uuid, date);
drop function if exists public.td_leave_cfg(uuid, date);
drop function if exists public.td_leave_flip_due(uuid);
drop function if exists public.td_leave_unassign(uuid);
drop function if exists public.td_leave_pay(uuid, uuid, date);
drop function if exists public.td_leave_gate(uuid);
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
create or replace function public.org_invite(p_org uuid, p_email text, p_name text, p_role text, p_perms text[], p_employment text)
returns uuid language plpgsql security definer set search_path = public as $$
declare m uuid; bad text;
begin
  if not org_can(p_org, 'owner') then raise exception 'Only the owner can add people' using errcode = '42501'; end if;
  if p_role not in ('staff','tutor') then raise exception 'Invite staff or tutors (parents come later)'; end if;
  select x into bad from unnest(coalesce(p_perms, '{}')) x
   where x not in ('manage_timetable','manage_students','manage_tutors','issue_invoices','record_payments','view_revenue','run_tutor_pay','view_audit_log','view_payout_details') limit 1;
  if bad is not null then raise exception 'Unknown permission %', bad; end if;
  if exists (select 1 from memberships where org_id = p_org and lower(invited_email) = lower(trim(p_email))) then
    raise exception 'Already invited'; end if;
  insert into memberships(org_id, invited_email, display_name, role, permissions, employment_type, status)
  values (p_org, lower(trim(p_email)), trim(p_name), p_role, case when p_role = 'staff' then coalesce(p_perms, '{}') else '{}' end,
          case when p_role = 'tutor' then p_employment end, 'invited') returning id into m;
  return m;
end $$;
create or replace function public.org_export_catalog()
returns table(tbl text, mode text, org_col text, key_col text, key_type text, filter text, cols text[], reason text)
language sql immutable set search_path = public as $$
  select * from (values
  ('organisations', 'include', 'id', 'id', 'uuid', null,
     array['id','trading_name','legal_name','uen','address','kind','preset','status','timezone','currency','reply_to_email','brand_color','created_at'], null),
  ('branches', 'include', 'org_id', 'id', 'uuid', null, array['id','name','address','created_at'], null),
  ('rooms', 'include', 'org_id', 'id', 'uuid', null, array['id','branch_id','name','capacity'], null),
  ('terms', 'include', 'org_id', 'id', 'uuid', null, array['id','name','starts_on','ends_on'], null),
  ('holidays', 'include', 'org_id', 'id', 'uuid', null, array['id','branch_id','name','starts_on','ends_on'], null),
  ('memberships', 'include', 'org_id', 'id', 'uuid', null,
     array['id','display_name','role','permissions','employment_type','status','invited_email','phone','created_at'], null),
  ('tutor_payout_details', 'include', 'org_id', 'id', 'uuid', 't.superseded_at is null and t.cleared_at is null',
     array['id','membership_id','method','bank_name','paynow_id=@mask','account_no=@mask','account_holder=@maskname','created_at'], null),
  ('households', 'include', 'org_id', 'id', 'uuid', null, array['id','name','phone_key','created_at'], null),
  ('guardians', 'include', 'org_id', 'id', 'uuid', null, array['id','household_id','name','relation','phone','email','whatsapp_ok','whatsapp_ok_by=@who','whatsapp_ok_at','whatsapp_ok_source','whatsapp_status','created_at'], null),
  ('students', 'include', 'org_id', 'id', 'uuid', null,
     array['id','household_id','name','kind','level','contact','recipient_name','household','location','online_link','pay_by_bank','notes','active','start_date','end_date','created_at'], null),
  ('student_tutors', 'include', 'org_id', 'id', 'uuid', null,
     array['id','student_id','membership_id','since','until','active','created_by=@who','created_at'], null),
  ('recurring_slots', 'include', 'org_id', 'id', 'uuid', null,
     array['id','student_id','student_name=(select s.name from students s where s.id = t.student_id and s.org_id = t.org_id)','taught_by',
           'tutor_name=(select m.display_name from memberships m where m.id = t.taught_by and m.org_id = t.org_id)',
           'session_key','weekday','start_time','end_time','subject','level','split','rate_cents','active','starts_on','stopped_from','created_at'], null),
  ('lessons', 'include', 'org_id', 'id', 'uuid', null,
     array['id','student_id','student_name=(select s.name from students s where s.id = t.student_id and s.org_id = t.org_id)','taught_by',
           'tutor_name=(select m.display_name from memberships m where m.id = t.taught_by and m.org_id = t.org_id)',
           'covered_for','slot_id','session_id','lesson_date','start_time','end_time','subject','level','split','status','attendance','attendance_marked_at',
           'attendance_marked_by=@who','trial','one_off','postponed','slot_date','rate_cents','amount_cents','compensation_cents','charge_note','paid','paid_date',
           'topics','homework','remarks','remarks_at','subject_notes','changed_by_tutor=@who','changed_by_tutor_at','changed_by_tutor_what','changed_by_tutor_reason',
           'changed_from_date','changed_from_start','created_at'], null),
  ('exams', 'include', 'org_id', 'id', 'uuid', null,
     array['id','student_id','student_name=(select s.name from students s where s.id = t.student_id and s.org_id = t.org_id)','subject','exam_date','assessment_type','score','max_score','topics','remarks','created_at'], null),
  ('invoices', 'include', 'org_id', 'id', 'uuid', null,
     array['id','student_id','invoice_no','issued_date','total_cents','status','paid_date','sent_at','data=(t.data - ''html'')','created_at'], null),
  ('centre_invoices', 'include', 'org_id', 'id', 'uuid', null,
     array['id','kind','series','status','number_text','number_seq','imported_number','household_id',
           'household_name=(select h.name from households h where h.id = t.household_id and h.org_id = t.org_id)','student_id',
           'student_name=(select s.name from students s where s.id = t.student_id and s.org_id = t.org_id)','credits_invoice_id','period_start','period_end','issue_date','due_date',
           'gst_registered','gst_rate_bp','gst_inclusive','net_cents','gst_cents','total_cents','reason','void_reason','created_by=@who','created_at','issued_by=@who','issued_at','voided_at'], null),
  ('centre_invoice_lines', 'include', 'org_id', 'id', 'uuid', null,
     array['id','invoice_id','position','lesson_id','student_id','fee_kind','description','qty','unit_cents','line_cents','created_at'], null),
  ('centre_payments', 'include', 'org_id', 'id', 'uuid', null,
     array['id','kind','reverses_payment_id','household_id','household_name=(select h.name from households h where h.id = t.household_id and h.org_id = t.org_id)',
           'method','amount_cents','received_on','reference','payer_name','note','recorded_by=@who','created_at'], null),
  ('centre_payment_allocations', 'include', 'org_id', 'id', 'uuid', null, array['id','payment_id','invoice_id','cents','created_by=@who','created_at'], null),
  ('centre_family_credit', 'include', 'org_id', 'id', 'uuid', null,
     array['id','household_id','kind','handling','cents','payment_id','invoice_id','method','reference','reason','refund_id','created_by=@who','created_at'], null),
  ('centre_deposits', 'include', 'org_id', 'id', 'uuid', null,
     array['id','student_id','household_id','source','mode','percent_bp','first_month_cents','required_cents','taxable','period_start','invoice_id','created_by=@who','created_at'], null),
  ('centre_deposit_ledger', 'include', 'org_id', 'id', 'uuid', null,
     array['id','student_id','deposit_id','kind','cents','taxable','invoice_id','payment_id','allocation_id','refund_id','entry_date','reason','created_by=@who','created_at'], null),
  ('centre_refunds', 'include', 'org_id', 'id', 'uuid', null,
     array['id','kind','student_id','household_id','deposit_id','refund_cents','forfeit_cents','set_off_cents','held_cents','taxable','gst_cents','release_rule','notice_days',
           'notice_given_on','lesson_end','payer_name','reason','requested_by=@who','requested_on','created_at'], null),
  ('centre_refund_events', 'include', 'org_id', 'id', 'uuid', null,
     array['id','refund_id','kind','event_on','method','reference','reason','note','set_off_cents','actor=@who','created_at'], null),
  ('centre_late_fees', 'include', 'org_id', 'id', 'uuid', null,
     array['id','invoice_id','month_no','fee_date','status','fee_cents','base_cents','rule','household_id','student_id','document_id','decided_by=@who','decided_at','reason','created_at'], null),
  ('tutor_pay_rates', 'include', 'org_id', 'id', 'uuid', null,
     array['id','membership_id','student_id','level','method','amount_cents','percent_bp','effective_from','reason','created_by=@who','created_at'], null),
  ('tutor_pay_payments', 'include', 'org_id', 'id', 'uuid', null,
     array['id','kind','reverses_payment_id','membership_id','tutor_name','period_from','period_to','amount_cents','paid_on','method','reference','note','recorded_by=@who','created_at'], null),
  ('tutor_pay_adjustments', 'include', 'org_id', 'id', 'uuid', null,
     array['id','membership_id','kind','amount_cents','effective_on','reason','created_by=@who','created_at'], null),
  ('makeup_credits', 'include', 'org_id', 'id', 'uuid', null,
     array['id','student_id','source','source_lesson_id','reason','earned_on','expires_on','status','created_by=@who','created_at'], null),
  ('makeup_credit_events', 'include', 'org_id', 'id', 'int8', null,
     array['id','credit_id','kind','lesson_id','actor=@who','reason','at'], null),
  ('import_batches', 'include', 'org_id', 'id', 'uuid', null,
     array['id','created_by=@who','created_at','stage','status','counts','undo_until','undone_at','undo_report'], null),
  ('statement_mappings', 'include', 'org_id', 'id', 'uuid', null,
     array['id','name','version','mapping','created_by=@who','created_at'], null),
  ('statement_batches', 'include', 'org_id', 'id', 'uuid', null,
     array['id','account_label','mapping_id','date_from','date_to','n_lines','n_new','n_duplicate','n_skipped','n_auto','n_review','imported_by=@who','imported_at'], null),
  ('statement_lines', 'include', 'org_id', 'id', 'uuid', null,
     array['id','batch_id','row_no','line_date','cents','ref_text','payer_text','bank_ref','reason','created_at'], null),
  ('statement_matches', 'include', 'org_id', 'id', 'uuid', null,
     array['id','batch_id','line_date','cents','kind','rule','household_id','payment_id','auto','confirmed_by=@who','confirmed_at','reversed_at','reversed_by=@who','reverse_reason'], null),
  ('statement_payer_links', 'include', 'org_id', 'id', 'uuid', null,
     array['id','payer_key','household_id','times_used','last_used','created_at'], null),
  ('schedule_requests', 'include', 'org_id', 'id', 'uuid', null,
     array['id','membership_id','kind','student_id','lesson_id','slot_id','reason','status','decision_code','decision_reason','decided_by=@who','decided_at','created_at','expires_at'], null),
  ('email_queue', 'include', 'org_id', 'id', 'uuid', null,
     array['id','kind','invoice_id','payment_id','household_id','guardian_id','reminder_no','status','reason','attempts','not_before','requested_by=@who','requested_at','updated_at'], null),
  ('email_send_log', 'include', 'org_id', 'id', 'int8', null,
     array['id','queue_id','kind','invoice_id','guardian_id','to_masked','template','result','attempt','by_user=@who','at'], null),
  ('wa_queue', 'include', 'org_id', 'id', 'uuid', null,
     array['id','kind','invoice_id','payment_id','lesson_id','household_id','guardian_id','reminder_no','status','reason','attempts','not_before','requested_by=@who','requested_at','updated_at'], null),
  ('wa_send_log', 'include', 'org_id', 'id', 'int8', null,
     array['id','queue_id','kind','invoice_id','lesson_id','guardian_id','to_masked','template','result','attempt','by_user=@who','at'], null),
  ('wa_templates', 'include', 'org_id', 'kind', 'text', null, array['kind','meta_name','language','status','checked_at'], null),
  ('org_counters', 'include', 'org_id', 'series', 'text', null, array['series','next_number','locked','created_at'], null),
  ('org_invite_mail_log', 'include', 'org_id', 'id', 'uuid', null, array['id','membership_id','sent_by=@who','sent_at','status'], null),
  ('materials', 'include', 'org_id', 'id', 'uuid', null, array['id','subject','level','stream','topic','title','kind','file_name','size_bytes','created_at'], null),
  ('org_settings', 'include', 'org_id', 'id', 'uuid', null, array['id','version','schema_version','effective_from','settings','created_by=@who','created_at'], null),
  ('org_plans', 'include', 'org_id', 'id', 'uuid', null,
     array['id','plan_code','base_cents','per_student_cents','effective_from','billing_method','billing_starts_on','first_month_billable_override','billing_start_reason','created_at'], null),
  ('platform_fee_snapshots', 'include', 'org_id', 'month', 'date', null,
     array['month','active_students','billable_students','base_cents','per_student_cents','fee_cents','billable','waived_reason','override_students','computed_at'], null),
  ('support_access_grants', 'include', 'org_id', 'id', 'uuid', null, array['id','granted_by=@who','reason','expires_at','revoked_at','created_at'], null),
  -- ---- excluded, each with the reason that is printed in the export's README
  ('audit_log', 'exclude', 'org_id', 'id', 'int8', null, array[]::text[],
     'The audit log is TutorDeck''s own tamper-evident record of who changed what. It holds copies of whole rows and login ids, and it is never put in a file you can edit; ask TutorDeck support if you need to see it.'),
  ('wa_secrets', 'exclude', 'org_id', 'kind', 'text', null, array[]::text[],
     'Your encrypted WhatsApp access keys. They are write-only: nobody, not even you or TutorDeck staff, can read them back, so they are never put in a file. Your own Meta account has the originals.'),
  ('wa_connections', 'exclude', 'org_id', 'org_id', 'uuid', null, array[]::text[],
     'Your WhatsApp account ids and the key in your webhook address. They are kept in your own Meta account and are never put in a file.'),
  ('centre_invoice_share', 'exclude', 'org_id', 'id', 'uuid', null, array[]::text[],
     'Invoice share links. Anyone holding one link can read that invoice, so the links are never put in a file.'),
  ('org_notifications', 'exclude', 'org_id', 'id', 'uuid', null, array[]::text[],
     'In-app notices addressed to individual users. They are not business records and name login accounts.'),
  ('import_items', 'exclude', 'org_id', 'batch_id', 'uuid', null, array[]::text[],
     'The import''s own bookkeeping (which row each imported line created, and a fingerprint of it) so that an import can be undone. Every row it points to is in its own file; the batch summaries are in import_batches.csv.'),
  ('statement_fingerprints', 'exclude', 'org_id', 'fp', 'text', null, array[]::text[],
     'Scrambled fingerprints of bank-statement lines, kept only so the same statement line is never matched twice. They hold no readable data; the matches themselves are in statement_matches.csv.'),
  ('org_subscriptions', 'exclude', 'org_id', 'org_id', 'uuid', null, array[]::text[],
     'TutorDeck''s billing-provider record for the centre (Stripe customer and subscription ids). You can see these in your own Stripe account; the fee history is in the plan and monthly fee files.')
  ) v(tbl, mode, org_col, key_col, key_type, filter, cols, reason)
$$;
alter table public.lessons drop column if exists leave_id;
alter table public.recurring_slots drop column if exists leave_id;
drop table if exists public.tutor_leaves;
drop function if exists public.tutor_leave_audit();
update public.memberships set status = 'disabled' where status = 'ended';
do $$
declare c text;
begin
  for c in select conname from pg_constraint where conrelid = 'public.memberships'::regclass and contype = 'c' and pg_get_constraintdef(oid) like '%disabled%' loop
    execute format('alter table public.memberships drop constraint %I', c);
  end loop;
  alter table public.memberships add constraint memberships_status_check check (status in ('invited', 'active', 'disabled'));
end $$;
