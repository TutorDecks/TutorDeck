-- =====================================================================================================
-- T41 — WhatsApp messages to families and staff, through the centre's OWN WhatsApp Business account          undo: migration_whatsapp_down.sql
-- =====================================================================================================
-- Run order everywhere: ... → invoice_email → ... → b8_fix → b9_set → b9_fix → ux2_export → b10_fix → whatsapp (LAST link; see CLAUDE.md for the whole order).
-- Needs migration_invoice_email.sql (it reuses email_today, email_invoice_state, email_share_token and the billing-contact idea), migration_tutor_moves.sql (lessons.changed_by_tutor_*),
-- migration_tutor_own_lessons.sql (lessons.created_by_tutor), migration_org_export.sql + ux2_export (the export catalogue this file replaces) and migration_b9_fix.sql
-- (the settings validator this file replaces, copied CUMULATIVELY from b9_fix). Run on the DEV project first. LIVE only when the owner says ship. Safe to run twice. Changes no existing row.
--
-- THE OWNER'S DECISIONS (2026-11-29), all built:
--   * Official Meta WhatsApp Business Cloud API. EACH CENTRE uses its OWN WhatsApp Business account and number and enters its OWN credentials (phone number id, business account id,
--     access token, app secret, webhook verify token). Nothing goes through a TutorDeck account; the centre pays Meta directly. TutorDeck never holds a centre's messaging money.
--   * SECRETS are WRITE-ONLY. The access token, the app secret and the verify token are encrypted by the SERVER (AES-256-GCM, a key that lives only in a Vercel environment variable,
--     api/_whatsapp-lib.js) before they reach the database; this file only ever stores the ciphertext, a key id and the last four characters ("saved, ends ...1234"). They live in their own table
--     (wa_secrets) with NO policies and no grant to any browser role: not even the owner can read them back. Saving/removing one is the owner's act only, audited with the masked tail, never the value.
--     The sending server reads the ciphertext with the service role (wa_secret_read) and decrypts at send time.
--   * The centre decides (the product principle): every rule is a setting under whatsapp.* in org_settings; EVERYTHING DEFAULTS TO OFF. The validator below checks every value.
--   * Messages (each its own switch): lesson reminder (N hours before), invoice issued (off | staff_send | auto_on_issue), overdue reminder (first after N days, repeat every R, at most M),
--     receipt, absence/cancellation notice to the family, and a STAFF ALERT to a number the centre chooses when a tutor moves, cancels or adds a lesson (never money).
--   * Families: the same recipients as email (the family's billing contacts, else its first guardian), but ONLY a guardian with a recorded WhatsApp consent (guardians.whatsapp_ok, who and when,
--     default NOT consented, changed only by wa_set_consent / a STOP reply: a trigger refuses any other write). A different phone number clears the consent. A reply of STOP clears it at once.
--   * Only approved TEMPLATE messages are ever sent (the 24-hour rule): a message whose template is not approved is HELD with the reason, never sent as free text.
--   * Caps (daily / hourly), quiet hours, retries 15 min / 1 h / 6 h, masked numbers only in the log, an append-only log, a re-check at send time (a paid / credited / voided invoice is never messaged).
--
-- WHAT IT ADDS
--   guardians.whatsapp_ok / _ok_by / _ok_at / _ok_source / whatsapp_status ('ok'|'bad') / _bad_at
--   wa_connections (the centre's non-secret ids)   wa_secrets (ciphertext only)   wa_templates (Meta approval status per message type)   wa_queue   wa_send_log (append-only)
--   triggers: invoice issued, payment recorded, lesson cancelled, tutor moved/cancelled/added a lesson
--   staff functions: wa_status, wa_connection_get/_set, wa_templates_list, wa_queue_list/_cancel, wa_log_list, wa_consent_list, wa_set_consent, wa_bad_list, wa_clear_bad, wa_enqueue_invoices, wa_enqueue_unsent
--   server-only (service role): wa_claim, wa_complete, wa_mark_delivery, wa_optout, wa_plan, wa_active_orgs, wa_conn_lookup, wa_conn_for_org, wa_secret_read/_save/_remove, wa_template_upsert, wa_note_test
-- =====================================================================================================

-- ---------------------------------------------------------------------------------------------------
-- 1. consent and bad numbers (on the guardians table)
-- ---------------------------------------------------------------------------------------------------
alter table public.guardians add column if not exists whatsapp_ok boolean not null default false;
alter table public.guardians add column if not exists whatsapp_ok_by uuid;
alter table public.guardians add column if not exists whatsapp_ok_at timestamptz;
alter table public.guardians add column if not exists whatsapp_ok_source text;
alter table public.guardians add column if not exists whatsapp_status text not null default 'ok';
alter table public.guardians add column if not exists whatsapp_bad_at timestamptz;
do $$ begin
  if not exists (select 1 from pg_constraint where conname = 'guardians_whatsapp_status_check') then
    alter table public.guardians add constraint guardians_whatsapp_status_check check (whatsapp_status in ('ok', 'bad'));
  end if;
  if not exists (select 1 from pg_constraint where conname = 'guardians_whatsapp_source_check') then
    alter table public.guardians add constraint guardians_whatsapp_source_check check (whatsapp_ok_source is null or whatsapp_ok_source in ('staff', 'stop_reply'));
  end if;
end $$;

-- a phone number as WhatsApp wants it: digits only, with the country code (a Singapore number written without +65 gets it). null = not a usable number.
create or replace function public.wa_phone_wa(p text) returns text
language sql immutable set search_path = public as $$
  select case
    when d = '' then null
    when pl then (case when length(d) between 8 and 15 then d end)
    when left(d, 2) = '00' then (case when length(substr(d, 3)) between 8 and 15 then substr(d, 3) end)
    when length(d) = 8 and left(d, 1) in ('3', '6', '8', '9') then '65' || d
    when length(d) between 9 and 15 and left(d, 1) <> '0' then d
    else null end
  from (select regexp_replace(coalesce(p, ''), '[^0-9]', '', 'g') as d, coalesce(p, '') ~ '^\s*\+' as pl) x
$$;

-- "+65****234": all that is ever written to a log or shown on a screen
create or replace function public.wa_mask(p text) returns text
language sql immutable set search_path = public as $$
  select case when public.wa_phone_wa(p) is null then '***' else '+' || left(public.wa_phone_wa(p), 2) || '****' || right(public.wa_phone_wa(p), 3) end
$$;

-- Consent is changed ONLY by wa_set_consent() and wa_optout() (they switch td.wa_consent on for their own transaction). Any other write is refused, so "who and when" can't be forged
-- from the table API. A new guardian always starts NOT consented. A different number is a different person to ask: the consent (and a "bad number" mark) belong to the old number.
create or replace function public.guardians_wa_guard() returns trigger
language plpgsql set search_path = public as $$
declare flag boolean := coalesce(current_setting('td.wa_consent', true), '') = 'on';
begin
  if tg_op = 'INSERT' then
    if not flag then
      new.whatsapp_ok := false; new.whatsapp_ok_by := null; new.whatsapp_ok_at := null; new.whatsapp_ok_source := null;
      new.whatsapp_status := 'ok'; new.whatsapp_bad_at := null;
    end if;
    return new;
  end if;
  if not flag then
    if public.wa_phone_wa(new.phone) is distinct from public.wa_phone_wa(old.phone) then
      new.whatsapp_ok := false; new.whatsapp_ok_by := null; new.whatsapp_ok_at := null; new.whatsapp_ok_source := null;
      new.whatsapp_status := 'ok'; new.whatsapp_bad_at := null;
    elsif (new.whatsapp_ok, new.whatsapp_ok_by, new.whatsapp_ok_at, new.whatsapp_ok_source) is distinct from (old.whatsapp_ok, old.whatsapp_ok_by, old.whatsapp_ok_at, old.whatsapp_ok_source) then
      raise exception 'WhatsApp consent can only be recorded with its own button (who and when are kept)' using errcode = '42501';
    end if;
  end if;
  return new;
end $$;
drop trigger if exists guardians_wa_guard on public.guardians;
create trigger guardians_wa_guard before insert or update on public.guardians for each row execute function public.guardians_wa_guard();
revoke all on function public.guardians_wa_guard() from public, anon, authenticated;

-- ---------------------------------------------------------------------------------------------------
-- 2. tables (server-side: nobody reads or writes them from a browser; the screens use the functions below)
-- ---------------------------------------------------------------------------------------------------
-- the centre's own WhatsApp ids (not secret on their own) and the key that makes its webhook address unique
create table if not exists public.wa_connections (
  org_id            uuid primary key references public.organisations(id) on delete cascade,
  phone_number_id   text not null check (phone_number_id ~ '^[0-9]{5,25}$'),
  business_account_id text not null check (business_account_id ~ '^[0-9]{5,25}$'),
  hook_key          text not null unique default replace(gen_random_uuid()::text, '-', ''),
  saved_by          uuid,
  saved_at          timestamptz not null default now(),
  last_test_at      timestamptz,
  last_test_result  text
);

-- the secrets: ciphertext only (AES-256-GCM made by the server). No policy, no grant: only the service role and the definer functions below can touch it.
create table if not exists public.wa_secrets (
  org_id    uuid not null references public.organisations(id) on delete cascade,
  kind      text not null check (kind in ('access_token', 'app_secret', 'verify_token')),
  cipher    text not null check (length(cipher) between 20 and 4000),
  key_id    text not null check (key_id ~ '^[a-z0-9_-]{1,20}$'),
  last4     text not null default '' check (last4 ~ '^[A-Za-z0-9_.-]{0,4}$'),
  saved_by  uuid,
  saved_at  timestamptz not null default now(),
  primary key (org_id, kind)
);

-- Meta's approval status of each message type's template, as the server last saw it
create table if not exists public.wa_templates (
  org_id     uuid not null references public.organisations(id) on delete cascade,
  kind       text not null check (kind in ('lesson_reminder', 'invoice', 'overdue', 'receipt', 'absence', 'staff_alert', 'test')),
  meta_name  text not null,
  language   text not null,
  status     text not null check (status in ('unchecked', 'pending', 'approved', 'rejected', 'paused', 'disabled', 'missing')),
  detail     text,
  checked_at timestamptz not null default now(),
  primary key (org_id, kind)
);

create table if not exists public.wa_queue (
  id            uuid primary key default gen_random_uuid(),
  org_id        uuid not null references public.organisations(id) on delete cascade,
  kind          text not null check (kind in ('lesson_reminder', 'invoice', 'overdue', 'receipt', 'absence', 'staff_alert')),
  invoice_id    uuid,
  payment_id    uuid,
  lesson_id     uuid,
  household_id  uuid,
  guardian_id   uuid references public.guardians(id) on delete set null,
  reminder_no   int check (reminder_no >= 1),
  info          jsonb,                                                 -- staff alerts: what happened and who did it (no phone number, no money)
  status        text not null default 'queued' check (status in ('queued', 'held', 'sending', 'sent', 'failed', 'cancelled', 'skipped')),
  reason        text,                                                  -- a short code: why it is held / skipped / cancelled / failed (never a number)
  attempts      int not null default 0 check (attempts >= 0),
  not_before    timestamptz not null default now(),
  requested_by  uuid,                                                  -- the person who pressed Send; null = the system (automatic)
  requested_at  timestamptz not null default clock_timestamp(),
  updated_at    timestamptz not null default now(),
  dedupe_key    text,
  unique (id, org_id),
  foreign key (invoice_id, org_id) references public.centre_invoices(id, org_id) on delete cascade,
  foreign key (payment_id, org_id) references public.centre_payments(id, org_id) on delete cascade,
  check ((kind = 'receipt') = (payment_id is not null)),
  check ((kind in ('invoice', 'overdue')) = (invoice_id is not null)),
  check ((kind in ('lesson_reminder', 'absence', 'staff_alert')) = (lesson_id is not null)),
  check ((kind = 'overdue') = (reminder_no is not null))
);
create index if not exists wa_queue_due on public.wa_queue(org_id, status, not_before);
create index if not exists wa_queue_invoice on public.wa_queue(invoice_id) where invoice_id is not null;
create index if not exists wa_queue_lesson on public.wa_queue(lesson_id) where lesson_id is not null;
create index if not exists wa_queue_guardian on public.wa_queue(guardian_id) where guardian_id is not null;
create unique index if not exists wa_queue_dedupe on public.wa_queue(dedupe_key) where dedupe_key is not null and status in ('queued', 'held', 'sending', 'sent');

create table if not exists public.wa_send_log (
  id                  bigint generated always as identity primary key,
  org_id              uuid not null references public.organisations(id) on delete cascade,
  queue_id            uuid,
  kind                text not null,
  invoice_id          uuid,
  lesson_id           uuid,
  guardian_id         uuid,
  to_masked           text,                                            -- +65****234 — the only form of a number that is ever kept
  template            text,                                            -- the message type, + ':custom' when the centre's own template name / fields were used
  result              text not null check (result in ('sent', 'retry', 'failed', 'delivered', 'read', 'failed_delivery', 'stopped', 'blocked_preview', 'test_sent', 'held', 'skipped', 'cancelled')),
  detail              text,                                            -- a short code ('http_500', 'not_on_whatsapp', 'no_consent', 'template_rejected' ...)
  attempt             int,
  by_user             uuid,
  provider_message_id text,                                            -- Meta's message id (wamid...): not a secret, needed to match delivery reports
  at                  timestamptz not null default now()
);
create index if not exists wa_send_log_org on public.wa_send_log(org_id, id desc);
create index if not exists wa_send_log_message on public.wa_send_log(org_id, provider_message_id) where provider_message_id is not null;
create index if not exists wa_send_log_sent on public.wa_send_log(org_id, at) where result = 'sent';

create or replace function public.wa_log_guard() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'DELETE' and public.centre_money_deleting(old.org_id) then return old; end if;
  raise exception 'The WhatsApp send log is append-only' using errcode = '42501';
end $$;
drop trigger if exists wa_log_guard on public.wa_send_log;
create trigger wa_log_guard before update or delete on public.wa_send_log for each row execute function public.wa_log_guard();

create or replace function public.wa_queue_guard() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from organisations o where o.id = new.org_id and o.kind = 'centre') then
    raise exception 'WhatsApp messages are for centres only' using errcode = '42501';
  end if;
  return new;
end $$;
drop trigger if exists wa_queue_guard on public.wa_queue;
create trigger wa_queue_guard before insert on public.wa_queue for each row execute function public.wa_queue_guard();

alter table public.wa_connections enable row level security;
alter table public.wa_secrets enable row level security;
alter table public.wa_templates enable row level security;
alter table public.wa_queue enable row level security;
alter table public.wa_send_log enable row level security;
revoke all on public.wa_connections, public.wa_secrets, public.wa_templates, public.wa_queue, public.wa_send_log from anon, authenticated;   -- no policies on purpose: functions only
revoke all on function public.wa_log_guard() from public, anon, authenticated;
revoke all on function public.wa_queue_guard() from public, anon, authenticated;

-- ---------------------------------------------------------------------------------------------------
-- 3. the settings validator (b9_fix's, plus the whatsapp options)
-- ---------------------------------------------------------------------------------------------------

-- the {fields} a centre may map onto the {{1}}, {{2}} ... of each template (the same lists as assets/js/whatsapp-core.js)
create or replace function public.wa_allowed_fields(p_kind text) returns text[]
language sql immutable set search_path = public as $$
  select case p_kind
    when 'lesson_reminder' then array['name','student','date','time','subject','centre','contact']
    when 'absence'         then array['name','student','date','time','subject','centre','contact']
    when 'invoice'         then array['name','centre','number','amount','due_date','link','contact']
    when 'overdue'         then array['name','centre','number','amount','due_date','link','contact','days_overdue']
    when 'receipt'         then array['name','centre','number','amount','paid_on','contact']
    when 'staff_alert'     then array['tutor','what','student','date','time','centre']
    else array[]::text[] end
$$;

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
end $$;


-- ---------------------------------------------------------------------------------------------------
-- 4. small helpers (internal)
-- ---------------------------------------------------------------------------------------------------
-- the template we tell every centre to create (the centre may use its own name: whatsapp.templates.<kind>.name) and the default {field} for each {{n}}
create or replace function public.wa_tpl_default(p_kind text) returns jsonb
language sql immutable set search_path = public as $$
  select case p_kind
    when 'lesson_reminder' then '{"name":"td_lesson_reminder","vars":["name","student","date","time","centre"]}'::jsonb
    when 'invoice'         then '{"name":"td_invoice_issued","vars":["name","centre","number","amount","due_date","link"]}'::jsonb
    when 'overdue'         then '{"name":"td_invoice_overdue","vars":["name","centre","number","amount","due_date","link"]}'::jsonb
    when 'receipt'         then '{"name":"td_payment_receipt","vars":["name","centre","amount","paid_on","number"]}'::jsonb
    when 'absence'         then '{"name":"td_lesson_cancelled","vars":["name","student","date","time","centre"]}'::jsonb
    when 'staff_alert'     then '{"name":"td_staff_alert","vars":["tutor","what","student","date","time","centre"]}'::jsonb
    when 'test'            then '{"name":"td_test_message","vars":["centre"]}'::jsonb
    else null end
$$;

-- the options with every default filled in (the same defaults as assets/js/org-settings.js). EVERYTHING is off until the centre switches it on.
create or replace function public.wa_cfg(s jsonb) returns jsonb
language sql immutable set search_path = public as $$
  select jsonb_build_object(
    'enabled',         coalesce((s#>>'{whatsapp,enabled}')::boolean, false),
    'test_mode',       coalesce((s#>>'{whatsapp,test_mode}')::boolean, false),
    'lesson_reminder', jsonb_build_object('enabled', coalesce((s#>>'{whatsapp,lesson_reminder,enabled}')::boolean, false), 'hours_before', coalesce((s#>>'{whatsapp,lesson_reminder,hours_before}')::int, 24)),
    'invoice_mode',    coalesce(s#>>'{whatsapp,invoice,mode}', 'off'),
    'overdue',         jsonb_build_object('enabled', coalesce((s#>>'{whatsapp,overdue,enabled}')::boolean, false),
                         'first_after_days', coalesce((s#>>'{whatsapp,overdue,first_after_days}')::int, 3),
                         'repeat_days', coalesce((s#>>'{whatsapp,overdue,repeat_days}')::int, 7),
                         'max_count', coalesce((s#>>'{whatsapp,overdue,max_count}')::int, 3)),
    'receipt',         coalesce((s#>>'{whatsapp,receipt,enabled}')::boolean, false),
    'absence',         coalesce((s#>>'{whatsapp,absence,enabled}')::boolean, false),
    'staff_alert',     jsonb_build_object('enabled', coalesce((s#>>'{whatsapp,staff_alert,enabled}')::boolean, false), 'number', coalesce(s#>>'{whatsapp,staff_alert,number}', ''),
                         'on_move', coalesce((s#>>'{whatsapp,staff_alert,on_move}')::boolean, true), 'on_cancel', coalesce((s#>>'{whatsapp,staff_alert,on_cancel}')::boolean, true),
                         'on_add', coalesce((s#>>'{whatsapp,staff_alert,on_add}')::boolean, true)),
    'quiet',           jsonb_build_object('enabled', coalesce((s#>>'{whatsapp,quiet_hours,enabled}')::boolean, true), 'from', coalesce(s#>>'{whatsapp,quiet_hours,from}', '21:00'),
                         'to', coalesce(s#>>'{whatsapp,quiet_hours,to}', '08:00')),
    'daily_cap',       coalesce((s#>>'{whatsapp,daily_cap}')::int, 100),
    'per_hour',        coalesce((s#>>'{whatsapp,per_hour}')::int, 30),
    'share_link',      coalesce((s#>>'{invoicing,delivery,share_link}')::boolean, true),
    'reply_to',        nullif(trim(coalesce(s#>>'{profile,reply_to_email}', '')), ''),
    'centre_name',     nullif(trim(coalesce(s#>>'{profile,trading_name}', '')), ''),
    'templates',       case when jsonb_typeof(s#>'{whatsapp,templates}') = 'object' then s#>'{whatsapp,templates}' else '{}'::jsonb end)
$$;

create or replace function public.wa_org_cfg(p_org uuid, p_day date) returns jsonb
language sql stable security definer set search_path = public as $$
  select public.wa_cfg(coalesce((select x.settings from org_settings x where x.org_id = p_org and x.effective_from <= p_day
                                  order by x.effective_from desc, x.version desc limit 1), '{}'::jsonb))
$$;

-- the template a message type uses right now: { name, language, vars[] }, the centre's own choice where it made one, else ours
create or replace function public.wa_tpl(cfg jsonb, p_kind text) returns jsonb
language sql immutable set search_path = public as $$
  select jsonb_build_object(
    'name', coalesce(nullif(cfg#>>array['templates', p_kind, 'name'], ''), public.wa_tpl_default(p_kind)->>'name'),
    'language', coalesce(nullif(cfg#>>array['templates', p_kind, 'language'], ''), 'en'),
    'vars', case when jsonb_typeof(cfg#>array['templates', p_kind, 'vars']) = 'array' and jsonb_array_length(cfg#>array['templates', p_kind, 'vars']) > 0
                 then cfg#>array['templates', p_kind, 'vars'] else public.wa_tpl_default(p_kind)->'vars' end,
    'custom', nullif(cfg#>>array['templates', p_kind, 'name'], '') is not null or nullif(cfg#>>array['templates', p_kind, 'language'], '') is not null
              or (jsonb_typeof(cfg#>array['templates', p_kind, 'vars']) = 'array' and jsonb_array_length(cfg#>array['templates', p_kind, 'vars']) > 0))
$$;

-- Is this local time inside the centre's quiet hours? (an overnight window like 21:00-08:00 is handled)
create or replace function public.wa_is_quiet(cfg jsonb, p_local time) returns boolean
language sql immutable set search_path = public as $$
  select coalesce((cfg#>>'{quiet,enabled}')::boolean, false) and (
    case when (cfg#>>'{quiet,from}')::time = (cfg#>>'{quiet,to}')::time then false
         when (cfg#>>'{quiet,from}')::time > (cfg#>>'{quiet,to}')::time then p_local >= (cfg#>>'{quiet,from}')::time or p_local < (cfg#>>'{quiet,to}')::time
         else p_local >= (cfg#>>'{quiet,from}')::time and p_local < (cfg#>>'{quiet,to}')::time end)
$$;

-- Queue a message for a family's billing contacts (the family's flagged billing contacts, else its FIRST guardian: the same rule as email). Returns { queued, skipped: [reason, ...] }.
--   p_by null = automatic: a problem becomes a 'skipped' row so staff can see why nothing went (unless p_silent: the daily planner, which would repeat it every day).
--   p_by set  = a person pressed Send: problems come back to them in the answer and nothing is written for them.
--   Only a guardian who has said yes to WhatsApp (guardians.whatsapp_ok) is ever queued; a number that was reported undeliverable is not tried again until it changes.
create or replace function public.wa_enqueue_rows(p_org uuid, p_kind text, p_invoice uuid, p_payment uuid, p_lesson uuid, p_household uuid, p_by uuid, p_resend boolean,
                                                  p_reminder_no int, p_not_before timestamptz, p_silent boolean)
returns jsonb language plpgsql security definer set search_path = public as $$
declare g record; flagged boolean; any_g boolean := false; why text; key text; n_q int := 0; skipped jsonb := '[]'::jsonb; rows int;
begin
  select exists (select 1 from guardians x where x.org_id = p_org and x.household_id = p_household and x.billing_contact) into flagged;
  for g in select x.id, x.phone, x.whatsapp_ok, x.whatsapp_status from guardians x where x.org_id = p_org and x.household_id = p_household and (not flagged or x.billing_contact)
           order by x.created_at, x.id limit (case when flagged then 6 else 1 end) loop
    any_g := true;
    why := case when wa_phone_wa(g.phone) is null then 'no_phone' when g.whatsapp_status = 'bad' then 'bad_number' when not g.whatsapp_ok then 'no_consent' end;
    key := case when p_resend then null else p_kind || ':' || coalesce(p_invoice::text, p_payment::text, p_lesson::text) || ':' || coalesce(p_reminder_no::text, '0') || ':' || g.id::text end;
    if why is not null then
      if p_by is null and not p_silent then
        insert into wa_queue(org_id, kind, invoice_id, payment_id, lesson_id, household_id, guardian_id, reminder_no, status, reason, requested_by)
        values (p_org, p_kind, p_invoice, p_payment, p_lesson, p_household, g.id, p_reminder_no, 'skipped', why, null);
        insert into wa_send_log(org_id, kind, invoice_id, lesson_id, guardian_id, template, result, detail) values (p_org, p_kind, p_invoice, p_lesson, g.id, p_kind, 'skipped', why);
      end if;
      skipped := skipped || to_jsonb(why);
      continue;
    end if;
    insert into wa_queue(org_id, kind, invoice_id, payment_id, lesson_id, household_id, guardian_id, reminder_no, requested_by, dedupe_key, not_before)
    values (p_org, p_kind, p_invoice, p_payment, p_lesson, p_household, g.id, p_reminder_no, p_by, key, coalesce(p_not_before, now()))
    on conflict (dedupe_key) where dedupe_key is not null and status in ('queued', 'held', 'sending', 'sent') do nothing;
    get diagnostics rows = row_count;
    if rows = 1 then n_q := n_q + 1; else skipped := skipped || to_jsonb('already_sent'::text); end if;
  end loop;
  if not any_g then
    if p_by is null and not p_silent then
      insert into wa_queue(org_id, kind, invoice_id, payment_id, lesson_id, household_id, guardian_id, reminder_no, status, reason, requested_by)
      values (p_org, p_kind, p_invoice, p_payment, p_lesson, p_household, null, p_reminder_no, 'skipped', 'no_contact', null);
      insert into wa_send_log(org_id, kind, invoice_id, lesson_id, template, result, detail) values (p_org, p_kind, p_invoice, p_lesson, p_kind, 'skipped', 'no_contact');
    end if;
    skipped := skipped || to_jsonb('no_contact'::text);
  end if;
  return jsonb_build_object('queued', n_q, 'skipped', skipped);
end $$;

-- ---------------------------------------------------------------------------------------------------
-- 5. automatic queuing (only when the centre's settings ask for it; never able to stop an invoice, a payment, a cancellation or a tutor's change)
-- ---------------------------------------------------------------------------------------------------
create or replace function public.wa_on_invoice_issued() returns trigger
language plpgsql security definer set search_path = public as $$
declare cfg jsonb; hh uuid;
begin
  begin
    if new.kind not in ('lesson', 'deposit', 'late_fee') or new.imported_number is not null then return null; end if;
    cfg := wa_org_cfg(new.org_id, email_today(new.org_id));
    if not (cfg->>'enabled')::boolean or cfg->>'invoice_mode' <> 'auto_on_issue' or not (cfg->>'share_link')::boolean then return null; end if;
    hh := centre_invoice_household(new.id);
    if hh is null then return null; end if;
    perform wa_enqueue_rows(new.org_id, 'invoice', new.id, null, null, hh, null, false, null, null, false);
  exception when others then
    null;
  end;
  return null;
end $$;
drop trigger if exists wa_on_invoice_issued on public.centre_invoices;
create trigger wa_on_invoice_issued after update of status on public.centre_invoices for each row
  when (old.status = 'draft' and new.status = 'issued') execute function public.wa_on_invoice_issued();

create or replace function public.wa_on_payment() returns trigger
language plpgsql security definer set search_path = public as $$
declare cfg jsonb;
begin
  begin
    cfg := wa_org_cfg(new.org_id, email_today(new.org_id));
    if not (cfg->>'enabled')::boolean or not (cfg->>'receipt')::boolean then return null; end if;
    perform wa_enqueue_rows(new.org_id, 'receipt', null, new.id, null, new.household_id, null, false, null, null, false);
  exception when others then
    null;
  end;
  return null;
end $$;
drop trigger if exists wa_on_payment on public.centre_payments;
create trigger wa_on_payment after insert on public.centre_payments for each row
  when (new.kind = 'payment') execute function public.wa_on_payment();

-- a lesson became cancelled (a tutor, staff, an absence mark: whoever) → tell the family, if the centre wants that
create or replace function public.wa_on_lesson_cancelled() returns trigger
language plpgsql security definer set search_path = public as $$
declare cfg jsonb; today date; hh uuid;
begin
  begin
    today := email_today(new.org_id);
    if today is null or new.lesson_date < today - 1 then return null; end if;
    cfg := wa_org_cfg(new.org_id, today);
    if not (cfg->>'enabled')::boolean or not (cfg->>'absence')::boolean then return null; end if;
    select s.household_id into hh from students s where s.id = new.student_id and s.org_id = new.org_id;
    if hh is null then return null; end if;
    perform wa_enqueue_rows(new.org_id, 'absence', null, null, new.id, hh, null, false, null, null, false);
  exception when others then
    null;
  end;
  return null;
end $$;
drop trigger if exists wa_on_lesson_cancelled on public.lessons;
create trigger wa_on_lesson_cancelled after update of status on public.lessons for each row
  when (old.status is distinct from new.status and new.status = 'cancelled') execute function public.wa_on_lesson_cancelled();

-- the staff alert: a tutor moved / cancelled a lesson (lessons.changed_by_tutor_*, the existing tutor-change record) or made one (lessons.created_by_tutor). Never money.
create or replace function public.wa_staff_alert(p_org uuid, p_lesson uuid, p_what text, p_tutor uuid, p_stamp text) returns void
language plpgsql security definer set search_path = public as $$
declare cfg jsonb; today date; nm text;
begin
  today := email_today(p_org);
  if today is null then return; end if;
  cfg := wa_org_cfg(p_org, today);
  if not (cfg->>'enabled')::boolean or not (cfg#>>'{staff_alert,enabled}')::boolean or wa_phone_wa(cfg#>>'{staff_alert,number}') is null then return; end if;
  if not (case p_what when 'cancelled' then (cfg#>>'{staff_alert,on_cancel}')::boolean when 'added' then (cfg#>>'{staff_alert,on_add}')::boolean else (cfg#>>'{staff_alert,on_move}')::boolean end) then return; end if;
  select m.display_name into nm from memberships m where m.id = p_tutor and m.org_id = p_org;
  insert into wa_queue(org_id, kind, lesson_id, info, requested_by, dedupe_key)
  values (p_org, 'staff_alert', p_lesson, jsonb_build_object('what', p_what, 'tutor', coalesce(nm, 'A tutor')), null,
          case when p_what = 'added' then 'staff_alert:added:' || p_stamp else 'staff_alert:' || p_lesson::text || ':' || p_what || ':' || p_stamp end)
  on conflict (dedupe_key) where dedupe_key is not null and status in ('queued', 'held', 'sending', 'sent') do nothing;
end $$;

create or replace function public.wa_on_tutor_change() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  begin
    perform wa_staff_alert(new.org_id, new.id, case new.changed_by_tutor_what when 'cancelled' then 'cancelled' when 'reverted' then 'moved back' else 'moved' end,
                           new.changed_by_tutor, extract(epoch from new.changed_by_tutor_at)::bigint::text);
  exception when others then
    null;
  end;
  return null;
end $$;
drop trigger if exists wa_on_tutor_change on public.lessons;
create trigger wa_on_tutor_change after update of changed_by_tutor_at on public.lessons for each row
  when (new.changed_by_tutor_at is not null and new.changed_by_tutor_at is distinct from old.changed_by_tutor_at) execute function public.wa_on_tutor_change();

create or replace function public.wa_on_tutor_added() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  begin
    -- one alert per tutor, student and hour: a tutor who generates a month of lessons does not send the centre thirty messages
    perform wa_staff_alert(new.org_id, new.id, 'added', new.created_by_tutor, new.created_by_tutor::text || ':' || new.student_id::text || ':' || to_char(now(), 'YYYYMMDDHH24'));
  exception when others then
    null;
  end;
  return null;
end $$;
drop trigger if exists wa_on_tutor_added on public.lessons;
create trigger wa_on_tutor_added after insert on public.lessons for each row
  when (new.created_by_tutor is not null) execute function public.wa_on_tutor_added();

-- ---------------------------------------------------------------------------------------------------
-- 6. the planner (server: every run) — lesson reminders and overdue-invoice reminders that have come due
-- ---------------------------------------------------------------------------------------------------
-- Lesson reminder: for lessons starting within hours_before + 24 hours (so even a daily run catches them), not_before = start - hours_before. Nothing is queued for a lesson that starts
-- in under 30 minutes (a reminder that late is just noise), for a cancelled lesson, or for a student whose lessons have ended. A family without consent is left out silently.
-- Overdue reminder n is due on  due date + first_after_days + (n-1) × repeat_days  (never sooner than repeat_days after the previous one), only for invoices issued in the last 120 days.
-- p_dry = count only. Returns { lessons, overdue }.
create or replace function public.wa_plan(p_org uuid, p_dry boolean default false) returns jsonb
language plpgsql security definer set search_path = public as $$
declare today date; cfg jsonb; tz text; n_l int := 0; n_o int := 0; l record; inv record; st jsonb; n_prev int; last_day date; n_next int; due_on date; hrs int; mx int; rep int; first_d int; r jsonb; start_ts timestamptz;
begin
  select timezone into tz from organisations where id = p_org and kind = 'centre';
  if tz is null then return jsonb_build_object('lessons', 0, 'overdue', 0); end if;
  today := (now() at time zone tz)::date;
  cfg := wa_org_cfg(p_org, today);
  if not (cfg->>'enabled')::boolean then return jsonb_build_object('lessons', 0, 'overdue', 0); end if;
  if (cfg#>>'{lesson_reminder,enabled}')::boolean then
    hrs := (cfg#>>'{lesson_reminder,hours_before}')::int;
    for l in select ls.id, ls.lesson_date, ls.start_time, s.household_id from lessons ls join students s on s.id = ls.student_id and s.org_id = ls.org_id
              where ls.org_id = p_org and ls.status <> 'cancelled' and ls.lesson_date between today and today + 5 and s.household_id is not null and s.active
                and (s.end_date is null or ls.lesson_date <= s.end_date)
              order by ls.lesson_date, ls.start_time, ls.id limit 3000 loop
      start_ts := (l.lesson_date + l.start_time) at time zone tz;
      if start_ts <= now() + interval '30 minutes' or start_ts > now() + make_interval(hours => hrs + 24) then continue; end if;
      if p_dry then n_l := n_l + 1; continue; end if;
      r := wa_enqueue_rows(p_org, 'lesson_reminder', null, null, l.id, l.household_id, null, false, null, greatest(start_ts - make_interval(hours => hrs), now()), true);
      n_l := n_l + (r->>'queued')::int;
    end loop;
  end if;
  if (cfg#>>'{overdue,enabled}')::boolean and (cfg->>'share_link')::boolean then
    mx := (cfg#>>'{overdue,max_count}')::int; rep := (cfg#>>'{overdue,repeat_days}')::int; first_d := (cfg#>>'{overdue,first_after_days}')::int;
    for inv in select i.id, i.due_date from centre_invoices i
                where i.org_id = p_org and i.status = 'issued' and i.kind in ('lesson', 'deposit', 'late_fee') and i.due_date is not null
                  and i.due_date < today and i.issue_date >= today - 120 and i.imported_number is null order by i.due_date, i.id limit 3000 loop
      st := email_invoice_state(p_org, inv.id, today);
      if not (st->>'ok')::boolean then continue; end if;
      select count(distinct q.reminder_no), max((q.requested_at at time zone tz)::date) into n_prev, last_day from wa_queue q where q.invoice_id = inv.id and q.kind = 'overdue';
      n_next := n_prev + 1;
      if n_next > mx or (rep = 0 and n_next > 1) then continue; end if;
      due_on := inv.due_date + first_d + (n_next - 1) * rep;
      if last_day is not null then due_on := greatest(due_on, last_day + rep); end if;
      if today < due_on then continue; end if;
      if p_dry then n_o := n_o + 1; continue; end if;
      r := wa_enqueue_rows(p_org, 'overdue', inv.id, null, null, (st->>'household_id')::uuid, null, false, n_next, null, true);
      n_o := n_o + (r->>'queued')::int;
    end loop;
  end if;
  return jsonb_build_object('lessons', n_l, 'overdue', n_o);
end $$;

-- ---------------------------------------------------------------------------------------------------
-- 7. staff functions (signed in; each starts with the gate: the centre's owner or staff with a permission; everyone else gets NOT_FOUND)
-- ---------------------------------------------------------------------------------------------------
-- modes: 'view' (any of: issue invoices, record payments, manage students) · 'send' (issue invoices) · 'consent' (manage students or issue invoices) · 'owner' (credentials and the connection)
create or replace function public.wa_gate(p_org uuid, p_mode text) returns date
language plpgsql stable security definer set search_path = public as $$
declare tz text; ok boolean;
begin
  if auth.uid() is null then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  select o.timezone into tz from organisations o where o.id = p_org and o.kind = 'centre';
  if tz is null or not exists (select 1 from memberships m where m.org_id = p_org and m.user_id = auth.uid() and m.status = 'active' and m.role in ('owner', 'staff')) then
    raise exception 'NOT_FOUND' using errcode = 'P0001';
  end if;
  ok := case p_mode when 'view' then org_can(p_org, 'issue_invoices') or org_can(p_org, 'record_payments') or org_can(p_org, 'manage_students')
                    when 'send' then org_can(p_org, 'issue_invoices')
                    when 'consent' then org_can(p_org, 'manage_students') or org_can(p_org, 'issue_invoices')
                    when 'owner' then org_can(p_org, 'owner') else false end;
  if not ok then
    raise exception 'NOT_ALLOWED: your account can''t % at this centre', case p_mode when 'owner' then 'change the WhatsApp connection (only the centre owner can)' when 'send' then 'send WhatsApp messages'
      when 'consent' then 'record WhatsApp consent' else 'see WhatsApp messages' end using errcode = '42501';
  end if;
  return (now() at time zone tz)::date;
end $$;

-- the owner's gate for the server's connect / replace / remove calls (the browser sends the token to our server, never to the database)
create or replace function public.wa_connect_gate(p_org uuid) returns boolean
language plpgsql stable security definer set search_path = public as $$
declare d date := wa_gate(p_org, 'owner');
begin return true; end $$;

-- the connection as the screen may see it: the ids, and for each secret ONLY whether it is saved and its last four characters
create or replace function public.wa_connection_get(p_org uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare today date := wa_gate(p_org, 'view'); c wa_connections; cfg jsonb; sec jsonb := '{}'::jsonb; k text; x wa_secrets;
begin
  select * into c from wa_connections where org_id = p_org;
  cfg := wa_org_cfg(p_org, today);
  foreach k in array array['access_token', 'app_secret', 'verify_token'] loop
    select * into x from wa_secrets where org_id = p_org and kind = k;
    sec := sec || jsonb_build_object(k, case when x.org_id is null then jsonb_build_object('saved', false)
                                         else jsonb_build_object('saved', true, 'ends', case when x.last4 = '' then '' else '...' || x.last4 end, 'saved_at', x.saved_at) end);
  end loop;
  return jsonb_build_object('connected', c.org_id is not null, 'phone_number_id', c.phone_number_id, 'business_account_id', c.business_account_id, 'hook_key', c.hook_key,
    'secrets', sec, 'ready_to_send', c.org_id is not null and (sec#>>'{access_token,saved}')::boolean,
    'ready_for_replies', c.org_id is not null and (sec#>>'{app_secret,saved}')::boolean and (sec#>>'{verify_token,saved}')::boolean,
    'last_test_at', c.last_test_at, 'last_test_result', c.last_test_result, 'test_mode', (cfg->>'test_mode')::boolean, 'can_edit', org_can(p_org, 'owner'));
end $$;

-- the owner saves the two ids (not secrets). The webhook key is made once and kept.
create or replace function public.wa_connection_set(p_org uuid, p_phone_number_id text, p_business_account_id text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare today date := wa_gate(p_org, 'owner');
begin
  p_phone_number_id := regexp_replace(coalesce(p_phone_number_id, ''), '\s', '', 'g'); p_business_account_id := regexp_replace(coalesce(p_business_account_id, ''), '\s', '', 'g');
  if p_phone_number_id !~ '^[0-9]{5,25}$' then raise exception 'BAD_VALUE: the phone number id is only digits (find it in Meta: WhatsApp > API setup)' using errcode = 'P0001'; end if;
  if p_business_account_id !~ '^[0-9]{5,25}$' then raise exception 'BAD_VALUE: the WhatsApp business account id is only digits (find it in Meta: WhatsApp > API setup)' using errcode = 'P0001'; end if;
  insert into wa_connections(org_id, phone_number_id, business_account_id, saved_by) values (p_org, p_phone_number_id, p_business_account_id, auth.uid())
  on conflict (org_id) do update set phone_number_id = excluded.phone_number_id, business_account_id = excluded.business_account_id, saved_by = auth.uid(), saved_at = now();
  insert into audit_log(org_id, actor, action, table_name, row_id, after)
  values (p_org, auth.uid(), 'wa_connection_set', 'wa_connections', null, jsonb_build_object('phone_number_id_ends', '...' || right(p_phone_number_id, 4), 'business_account_id_ends', '...' || right(p_business_account_id, 4)));
  return wa_connection_get(p_org);
end $$;

create or replace function public.wa_status(p_org uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare today date := wa_gate(p_org, 'view'); tz text; cfg jsonb; q int; held int; sending int; sent_today int; failed_24h int; skipped_24h int; cap int; rem int; days int; bad int; last_at timestamptz;
  consented int; unconsented int; plan jsonb; conn jsonb; stopped_7d int;
begin
  select timezone into tz from organisations where id = p_org;
  cfg := wa_org_cfg(p_org, today);
  cap := (cfg->>'daily_cap')::int;
  select count(*) filter (where status = 'queued'), count(*) filter (where status = 'held'), count(*) filter (where status = 'sending') into q, held, sending
    from wa_queue where org_id = p_org and status in ('queued', 'held', 'sending');
  select count(*) filter (where result = 'sent' and (at at time zone tz)::date = today), count(*) filter (where result = 'failed' and at > now() - interval '24 hours'),
         count(*) filter (where result in ('skipped', 'cancelled') and at > now() - interval '24 hours'), max(at) filter (where result = 'sent'),
         count(*) filter (where result = 'stopped' and at > now() - interval '7 days')
    into sent_today, failed_24h, skipped_24h, last_at, stopped_7d from wa_send_log where org_id = p_org and at > now() - interval '8 days';
  select count(*) filter (where whatsapp_status = 'bad'), count(*) filter (where whatsapp_ok and wa_phone_wa(phone) is not null),
         count(*) filter (where not whatsapp_ok and wa_phone_wa(phone) is not null) into bad, consented, unconsented from guardians where org_id = p_org;
  rem := greatest(cap - sent_today, 0);
  days := case when q = 0 then 0 when q <= rem then 1 else 1 + ceil((q - rem)::numeric / cap)::int end;
  plan := wa_plan(p_org, true);
  conn := wa_connection_get(p_org);
  return jsonb_build_object('enabled', cfg->>'enabled', 'test_mode', cfg->'test_mode', 'invoice_mode', cfg->>'invoice_mode', 'queued', q, 'held', held, 'sending', sending, 'sent_today', sent_today,
    'failed_24h', failed_24h, 'skipped_24h', skipped_24h, 'daily_cap', cap, 'per_hour', (cfg->>'per_hour')::int, 'remaining_today', rem, 'sends_over_days', days,
    'bad_numbers', bad, 'consented', consented, 'not_consented', unconsented, 'stopped_7d', stopped_7d, 'last_sent_at', last_at, 'share_link', cfg->'share_link',
    'switches', jsonb_build_object('lesson_reminder', cfg#>'{lesson_reminder,enabled}', 'invoice', to_jsonb(cfg->>'invoice_mode' <> 'off'), 'overdue', cfg#>'{overdue,enabled}', 'receipt', cfg->'receipt',
                                    'absence', cfg->'absence', 'staff_alert', cfg#>'{staff_alert,enabled}'),
    'plan_now', plan, 'connected', conn->'connected', 'ready_to_send', conn->'ready_to_send', 'ready_for_replies', conn->'ready_for_replies', 'can_edit', conn->'can_edit',
    'quiet_now', wa_is_quiet(cfg, (now() at time zone tz)::time), 'today', today);
end $$;

create or replace function public.wa_templates_list(p_org uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare today date := wa_gate(p_org, 'view'); cfg jsonb := wa_org_cfg(p_org, today); k text; t jsonb; w wa_templates; res jsonb := '[]'::jsonb;
begin
  foreach k in array array['lesson_reminder', 'invoice', 'overdue', 'receipt', 'absence', 'staff_alert', 'test'] loop
    t := case when k = 'test' then wa_tpl_default('test') || '{"language":"en","custom":false}'::jsonb else wa_tpl(cfg, k) end;
    select * into w from wa_templates x where x.org_id = p_org and x.kind = k;
    res := res || jsonb_build_object('kind', k, 'name', t->>'name', 'language', t->>'language', 'vars', t->'vars', 'custom', coalesce((t->>'custom')::boolean, false),
      'status', case when w.org_id is null or w.meta_name <> t->>'name' or w.language <> t->>'language' then 'unchecked' else w.status end,
      'detail', case when w.org_id is null or w.meta_name <> t->>'name' then null else w.detail end, 'checked_at', case when w.org_id is null or w.meta_name <> t->>'name' then null else w.checked_at end);
  end loop;
  return res;
end $$;

create or replace function public.wa_queue_list(p_org uuid, p_status text default null, p_limit int default 100, p_offset int default 0) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare today date := wa_gate(p_org, 'view'); cfg jsonb := wa_org_cfg(p_org, today);
begin
  return coalesce((select jsonb_agg(jsonb_build_object('id', q.id, 'kind', q.kind, 'status', q.status, 'reason', q.reason, 'attempts', q.attempts, 'not_before', q.not_before,
      'requested_at', q.requested_at, 'reminder_no', q.reminder_no, 'invoice_number', i.number_text, 'family', h.name,
      'to_masked', case when q.kind = 'staff_alert' then wa_mask(cfg#>>'{staff_alert,number}') else wa_mask(g.phone) end,
      'what', q.info->>'what', 'by', (select m.display_name from memberships m where m.org_id = p_org and m.user_id = q.requested_by and m.status = 'active' limit 1), 'automatic', q.requested_by is null)
      order by q.requested_at desc, q.id)
    from (select * from wa_queue x where x.org_id = p_org and (p_status is null or x.status = p_status) order by x.requested_at desc, x.id
          limit least(greatest(coalesce(p_limit, 100), 1), 300) offset greatest(coalesce(p_offset, 0), 0)) q
    left join centre_invoices i on i.id = q.invoice_id and i.org_id = p_org
    left join households h on h.id = q.household_id and h.org_id = p_org
    left join guardians g on g.id = q.guardian_id and g.org_id = p_org), '[]'::jsonb);
end $$;

create or replace function public.wa_queue_cancel(p_org uuid, p_ids uuid[]) returns jsonb
language plpgsql security definer set search_path = public as $$
declare today date := wa_gate(p_org, 'send'); q record; n int := 0;
begin
  if p_ids is null or coalesce(array_length(p_ids, 1), 0) = 0 then raise exception 'BAD_VALUE: choose at least one message' using errcode = 'P0001'; end if;
  if array_length(p_ids, 1) > 500 then raise exception 'BAD_VALUE: at most 500 at a time' using errcode = 'P0001'; end if;
  for q in select * from wa_queue where org_id = p_org and id = any(p_ids) and status in ('queued', 'held') order by id for update loop
    update wa_queue set status = 'cancelled', reason = 'cancelled_by_staff', updated_at = now() where id = q.id;
    insert into wa_send_log(org_id, queue_id, kind, invoice_id, lesson_id, guardian_id, template, result, detail, by_user) values (p_org, q.id, q.kind, q.invoice_id, q.lesson_id, q.guardian_id, q.kind, 'cancelled', 'cancelled_by_staff', auth.uid());
    n := n + 1;
  end loop;
  if n > 0 then
    insert into audit_log(org_id, actor, action, table_name, row_id, before, after) values (p_org, auth.uid(), 'wa_queue_cancel', 'wa_queue', null, null, jsonb_build_object('cancelled', n));
  end if;
  return jsonb_build_object('cancelled', n, 'status', wa_status(p_org));
end $$;

create or replace function public.wa_log_list(p_org uuid, p_limit int default 100, p_before bigint default null) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare today date := wa_gate(p_org, 'view');
begin
  return coalesce((select jsonb_agg(jsonb_build_object('id', l.id, 'at', l.at, 'kind', l.kind, 'template', l.template, 'result', l.result, 'detail', l.detail, 'attempt', l.attempt,
      'to_masked', l.to_masked, 'invoice_number', i.number_text,
      'by', case when l.by_user is null then null else (select m.display_name from memberships m where m.org_id = p_org and m.user_id = l.by_user and m.status = 'active' limit 1) end,
      'automatic', l.by_user is null) order by l.id desc)
    from (select * from wa_send_log x where x.org_id = p_org and (p_before is null or x.id < p_before) order by x.id desc limit least(greatest(coalesce(p_limit, 100), 1), 300)) l
    left join centre_invoices i on i.id = l.invoice_id and i.org_id = p_org), '[]'::jsonb);
end $$;

-- the consent list: every guardian with a phone number, masked. p_filter: all | yes | no | bad
create or replace function public.wa_consent_list(p_org uuid, p_filter text default 'all', p_q text default null, p_limit int default 100, p_offset int default 0) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare today date := wa_gate(p_org, 'view');
begin
  return coalesce((select jsonb_agg(jsonb_build_object('guardian_id', g.id, 'name', g.name, 'relation', g.relation, 'family', h.name, 'household_id', g.household_id,
      'to_masked', wa_mask(g.phone), 'usable', wa_phone_wa(g.phone) is not null, 'ok', g.whatsapp_ok, 'ok_at', g.whatsapp_ok_at, 'source', g.whatsapp_ok_source,
      'by', (select m.display_name from memberships m where m.org_id = p_org and m.user_id = g.whatsapp_ok_by limit 1), 'bad', g.whatsapp_status = 'bad', 'bad_at', g.whatsapp_bad_at)
      order by h.name nulls last, g.created_at, g.id)
    from (select * from guardians x where x.org_id = p_org and x.phone is not null and trim(x.phone) <> ''
            and (p_filter is null or p_filter = 'all' or (p_filter = 'yes' and x.whatsapp_ok) or (p_filter = 'no' and not x.whatsapp_ok) or (p_filter = 'bad' and x.whatsapp_status = 'bad'))
            and (p_q is null or p_q = '' or x.name ilike '%' || replace(replace(p_q, '%', ''), '_', '') || '%'
                 or exists (select 1 from households hh where hh.id = x.household_id and hh.org_id = p_org and hh.name ilike '%' || replace(replace(p_q, '%', ''), '_', '') || '%'))
            order by x.created_at, x.id limit least(greatest(coalesce(p_limit, 100), 1), 300) offset greatest(coalesce(p_offset, 0), 0)) g
    left join households h on h.id = g.household_id and h.org_id = p_org), '[]'::jsonb);
end $$;

-- "This parent has agreed to WhatsApp messages from us" (or withdrew). Who and when are kept; a number WhatsApp can't use can't be consented.
create or replace function public.wa_set_consent(p_org uuid, p_guardian uuid, p_ok boolean) returns jsonb
language plpgsql security definer set search_path = public as $$
declare today date := wa_gate(p_org, 'consent'); g guardians;
begin
  select * into g from guardians where id = p_guardian and org_id = p_org;
  if g.id is null then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  if p_ok is null then raise exception 'BAD_VALUE: yes or no' using errcode = 'P0001'; end if;
  if p_ok and wa_phone_wa(g.phone) is null then raise exception 'BAD_VALUE: this parent has no phone number WhatsApp can use. Add the number first' using errcode = 'P0001'; end if;
  perform set_config('td.wa_consent', 'on', true);
  if p_ok then
    update guardians set whatsapp_ok = true, whatsapp_ok_by = auth.uid(), whatsapp_ok_at = now(), whatsapp_ok_source = 'staff' where id = g.id;
  else
    update guardians set whatsapp_ok = false, whatsapp_ok_by = auth.uid(), whatsapp_ok_at = now(), whatsapp_ok_source = 'staff' where id = g.id;
    update wa_queue set status = 'cancelled', reason = 'opted_out', updated_at = now() where guardian_id = g.id and org_id = p_org and status in ('queued', 'held');
  end if;
  perform set_config('td.wa_consent', 'off', true);
  insert into audit_log(org_id, actor, action, table_name, row_id, before, after)
  values (p_org, auth.uid(), 'wa_consent_set', 'guardians', g.id::text, jsonb_build_object('whatsapp_ok', g.whatsapp_ok), jsonb_build_object('whatsapp_ok', p_ok));
  return jsonb_build_object('guardian_id', g.id, 'ok', p_ok);
end $$;

create or replace function public.wa_bad_list(p_org uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare today date := wa_gate(p_org, 'view');
begin
  return coalesce((select jsonb_agg(jsonb_build_object('guardian_id', g.id, 'name', g.name, 'family', h.name, 'household_id', g.household_id, 'to_masked', wa_mask(g.phone), 'since', g.whatsapp_bad_at)
      order by g.whatsapp_bad_at desc nulls last, g.id)
    from guardians g left join households h on h.id = g.household_id and h.org_id = p_org where g.org_id = p_org and g.whatsapp_status = 'bad'), '[]'::jsonb);
end $$;

create or replace function public.wa_clear_bad(p_org uuid, p_guardian uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare today date := wa_gate(p_org, 'consent');
begin
  if not exists (select 1 from guardians g where g.id = p_guardian and g.org_id = p_org) then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  update guardians set whatsapp_status = 'ok', whatsapp_bad_at = null where id = p_guardian and org_id = p_org;
  return jsonb_build_object('ok', true, 'bad_numbers', (select count(*) from guardians where org_id = p_org and whatsapp_status = 'bad'));
end $$;

-- Press Send: queue these invoices for their billing contacts (staff_send mode, or to send one again on purpose with p_resend)
create or replace function public.wa_enqueue_invoices(p_org uuid, p_invoices uuid[], p_resend boolean default false) returns jsonb
language plpgsql security definer set search_path = public as $$
declare today date := wa_gate(p_org, 'send'); cfg jsonb; inv_id uuid; st jsonb; r jsonb; res jsonb := '[]'::jsonb; n_q int := 0; n_s int := 0; last_at timestamptz; n_day int; why text;
begin
  if p_invoices is null or coalesce(array_length(p_invoices, 1), 0) = 0 then raise exception 'BAD_VALUE: choose at least one invoice' using errcode = 'P0001'; end if;
  if array_length(p_invoices, 1) > 500 then raise exception 'BAD_VALUE: at most 500 invoices at a time' using errcode = 'P0001'; end if;
  cfg := wa_org_cfg(p_org, today);
  if not (cfg->>'enabled')::boolean or cfg->>'invoice_mode' = 'off' then raise exception 'NOT_ALLOWED: WhatsApp invoices are switched off in this centre''s settings (Invoicing > WhatsApp)' using errcode = '42501'; end if;
  if not (cfg->>'share_link')::boolean then raise exception 'NOT_ALLOWED: WhatsApp invoices need the shareable invoice link switched on' using errcode = '42501'; end if;
  foreach inv_id in array p_invoices loop
    st := email_invoice_state(p_org, inv_id, today);
    if not (st->>'ok')::boolean then n_s := n_s + 1; res := res || jsonb_build_object('invoice_id', inv_id, 'reason', st->>'reason'); continue; end if;
    if p_resend then
      select max(requested_at) into last_at from wa_queue where invoice_id = inv_id and kind = 'invoice' and status in ('queued', 'held', 'sending', 'sent');
      select count(*) into n_day from wa_queue where invoice_id = inv_id and kind = 'invoice' and requested_at > now() - interval '24 hours' and status in ('queued', 'held', 'sending', 'sent');
      why := case when last_at is not null and last_at > now() - interval '10 minutes' then 'too_soon' when n_day >= 3 then 'daily_limit' end;
      if why is not null then n_s := n_s + 1; res := res || jsonb_build_object('invoice_id', inv_id, 'number', st->>'number', 'reason', why); continue; end if;
    end if;
    r := wa_enqueue_rows(p_org, 'invoice', inv_id, null, null, (st->>'household_id')::uuid, auth.uid(), p_resend, null, null, false);
    n_q := n_q + (r->>'queued')::int;
    if jsonb_array_length(r->'skipped') > 0 then n_s := n_s + 1; res := res || jsonb_build_object('invoice_id', inv_id, 'number', st->>'number', 'reason', r#>>'{skipped,0}'); end if;
  end loop;
  insert into audit_log(org_id, actor, action, table_name, row_id, before, after)
  values (p_org, auth.uid(), 'wa_enqueue', 'wa_queue', null, null, jsonb_build_object('invoices', array_length(p_invoices, 1), 'queued', n_q, 'resend', coalesce(p_resend, false)));
  return jsonb_build_object('queued', n_q, 'skipped', n_s, 'problems', res, 'status', wa_status(p_org));
end $$;

create or replace function public.wa_enqueue_unsent(p_org uuid, p_period date default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare today date := wa_gate(p_org, 'send'); ids uuid[]; a date; b date;
begin
  if p_period is null then a := today - 45; b := today; else a := date_trunc('month', p_period)::date; b := (a + interval '1 month - 1 day')::date; end if;
  select coalesce(array_agg(i.id order by i.issue_date, i.id), '{}') into ids from (
    select x.id, x.issue_date from centre_invoices x
     where x.org_id = p_org and x.status = 'issued' and x.kind in ('lesson', 'deposit', 'late_fee') and x.imported_number is null and x.issue_date between a and b
       and not exists (select 1 from wa_queue q where q.invoice_id = x.id and q.kind = 'invoice' and q.status in ('queued', 'held', 'sending', 'sent'))
     order by x.issue_date, x.id limit 500) i;
  if coalesce(array_length(ids, 1), 0) = 0 then return jsonb_build_object('queued', 0, 'skipped', 0, 'problems', '[]'::jsonb, 'status', wa_status(p_org)); end if;
  return wa_enqueue_invoices(p_org, ids, false);
end $$;

-- ---------------------------------------------------------------------------------------------------
-- 8. server functions (service role only: they return real numbers to the sender and read the ciphertext, so no browser can ever call them)
-- ---------------------------------------------------------------------------------------------------
-- The owner's secrets. The SERVER encrypted the value before calling; the database never sees it or the key. p_actor must be an active owner of this centre (checked again here).
create or replace function public.wa_secret_save(p_org uuid, p_actor uuid, p_kind text, p_cipher text, p_key_id text, p_last4 text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare existed boolean;
begin
  if p_kind not in ('access_token', 'app_secret', 'verify_token') then raise exception 'BAD_VALUE: unknown secret' using errcode = 'P0001'; end if;
  if not exists (select 1 from organisations o where o.id = p_org and o.kind = 'centre')
     or not exists (select 1 from memberships m where m.org_id = p_org and m.user_id = p_actor and m.role = 'owner' and m.status = 'active') then
    raise exception 'NOT_ALLOWED: only the centre owner can save WhatsApp credentials' using errcode = '42501';
  end if;
  select exists (select 1 from wa_secrets where org_id = p_org and kind = p_kind) into existed;
  insert into wa_secrets(org_id, kind, cipher, key_id, last4, saved_by) values (p_org, p_kind, p_cipher, p_key_id, coalesce(p_last4, ''), p_actor)
  on conflict (org_id, kind) do update set cipher = excluded.cipher, key_id = excluded.key_id, last4 = excluded.last4, saved_by = excluded.saved_by, saved_at = now();
  insert into audit_log(org_id, actor, action, table_name, row_id, after)
  values (p_org, p_actor, 'wa_secret_saved', 'wa_secrets', p_kind, jsonb_build_object('kind', p_kind, 'ends', case when coalesce(p_last4, '') = '' then '' else '...' || p_last4 end, 'replaced', existed));
  return jsonb_build_object('ok', true, 'kind', p_kind, 'ends', case when coalesce(p_last4, '') = '' then '' else '...' || p_last4 end);
end $$;

create or replace function public.wa_secret_remove(p_org uuid, p_actor uuid, p_kind text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  if not exists (select 1 from memberships m where m.org_id = p_org and m.user_id = p_actor and m.role = 'owner' and m.status = 'active') then
    raise exception 'NOT_ALLOWED: only the centre owner can remove WhatsApp credentials' using errcode = '42501';
  end if;
  delete from wa_secrets where org_id = p_org and kind = p_kind;
  get diagnostics n = row_count;
  if n > 0 then
    insert into audit_log(org_id, actor, action, table_name, row_id, after) values (p_org, p_actor, 'wa_secret_removed', 'wa_secrets', p_kind, jsonb_build_object('kind', p_kind));
  end if;
  return jsonb_build_object('ok', true, 'removed', n);
end $$;

create or replace function public.wa_secret_read(p_org uuid, p_kind text) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('cipher', s.cipher, 'key_id', s.key_id) from wa_secrets s where s.org_id = p_org and s.kind = p_kind
$$;

create or replace function public.wa_conn_for_org(p_org uuid) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('phone_number_id', c.phone_number_id, 'business_account_id', c.business_account_id) from wa_connections c where c.org_id = p_org
$$;

-- the webhook address carries the centre's own key; the server finds the centre from it
create or replace function public.wa_conn_lookup(p_hook_key text) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('org_id', c.org_id, 'phone_number_id', c.phone_number_id) from wa_connections c where c.hook_key = p_hook_key and length(coalesce(p_hook_key, '')) >= 16
$$;

create or replace function public.wa_template_upsert(p_org uuid, p_kind text, p_meta_name text, p_language text, p_status text, p_detail text default null) returns boolean
language plpgsql security definer set search_path = public as $$
begin
  if p_status not in ('unchecked', 'pending', 'approved', 'rejected', 'paused', 'disabled', 'missing') then raise exception 'BAD_VALUE: unknown status' using errcode = 'P0001'; end if;
  insert into wa_templates(org_id, kind, meta_name, language, status, detail) values (p_org, p_kind, p_meta_name, p_language, p_status, left(p_detail, 200))
  on conflict (org_id, kind) do update set meta_name = excluded.meta_name, language = excluded.language, status = excluded.status, detail = excluded.detail, checked_at = now();
  -- a template that has just been approved lets its held messages go
  if p_status = 'approved' then
    update wa_queue set status = 'queued', reason = null, updated_at = now() where org_id = p_org and kind = p_kind and status = 'held' and reason like 'template_%';
  end if;
  return true;
end $$;

-- the result of the "send a test message" button (the number is kept only in masked form)
create or replace function public.wa_note_test(p_org uuid, p_actor uuid, p_to text, p_outcome text, p_detail text, p_message_id text) returns boolean
language plpgsql security definer set search_path = public as $$
begin
  if p_outcome not in ('sent', 'failed', 'test_sent') then raise exception 'BAD_VALUE: unknown outcome' using errcode = 'P0001'; end if;
  update wa_connections set last_test_at = now(), last_test_result = p_outcome || coalesce(':' || left(p_detail, 60), '') where org_id = p_org;
  insert into wa_send_log(org_id, kind, to_masked, template, result, detail, by_user, provider_message_id) values (p_org, 'test', wa_mask(p_to), 'test', p_outcome, left(p_detail, 60), p_actor, left(p_message_id, 200));
  return true;
end $$;

-- Take up to p_max due messages to send now. Keeps to the centre's daily and per-hour caps (counting what is already being sent) and to its quiet hours, and checks everything AGAIN at this
-- moment (switched off? paid since? voided? cancelled? consent withdrawn? number reported bad? template approved?). A message that can no longer go is closed here with a reason; one whose template
-- is not approved (or whose centre is not connected) is HELD, never sent as free text. Returns the messages to send (with the number and the values for the template).
create or replace function public.wa_claim(p_org uuid default null, p_max int default 20) returns jsonb
language plpgsql security definer set search_path = public as $$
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
    select count(*) filter (where result = 'sent' and (at at time zone tz)::date = today), count(*) filter (where result = 'sent' and at > now() - interval '1 hour')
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
        select ls.id, ls.lesson_date, ls.start_time, ls.subject, ls.status, s.name as student, s.end_date, s.active into l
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
        fields := fields || jsonb_build_object('student', l.student, 'date', l.lesson_date, 'time', to_char(l.start_time, 'HH24:MI'), 'subject', coalesce(l.subject, ''));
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
end $$;

-- The server reports what happened. outcome: sent | retry | failed | invalid (the number can't receive WhatsApp) | blocked_preview | test_sent (the built-in fake provider: nothing was sent).
create or replace function public.wa_complete(p_queue uuid, p_outcome text, p_detail text default null, p_message_id text default null, p_to text default null, p_delay_minutes int default null)
returns boolean language plpgsql security definer set search_path = public as $$
declare q wa_queue; res text; st text; delay int; tpl text; cfg jsonb;
begin
  if p_outcome not in ('sent', 'retry', 'failed', 'invalid', 'blocked_preview', 'test_sent') then raise exception 'BAD_VALUE: unknown outcome' using errcode = 'P0001'; end if;
  select * into q from wa_queue where id = p_queue and status = 'sending' for update;
  if q.id is null then return false; end if;
  cfg := wa_org_cfg(q.org_id, coalesce(email_today(q.org_id), current_date));
  tpl := q.kind || case when (wa_tpl(cfg, q.kind)->>'custom')::boolean then ':custom' else '' end;
  if p_outcome = 'retry' and q.attempts >= 3 then p_outcome := 'failed'; p_detail := coalesce(left(p_detail, 60), 'error'); end if;
  if p_outcome in ('sent', 'test_sent') then st := 'sent'; res := p_outcome;
  elsif p_outcome = 'blocked_preview' then st := 'skipped'; res := 'blocked_preview'; p_detail := 'preview';
  elsif p_outcome = 'retry' then st := 'queued'; res := 'retry'; delay := coalesce(p_delay_minutes, case q.attempts when 1 then 15 when 2 then 60 else 360 end);
  else
    st := 'failed'; res := 'failed';
    if p_outcome = 'invalid' then
      p_detail := 'not_on_whatsapp';
      update guardians set whatsapp_status = 'bad', whatsapp_bad_at = now() where id = q.guardian_id and org_id = q.org_id;
    end if;
  end if;
  update wa_queue set status = st, reason = case when st = 'queued' then q.reason else left(coalesce(p_detail, q.reason), 60) end, updated_at = now(),
         not_before = case when st = 'queued' then now() + make_interval(mins => delay) else not_before end where id = q.id;
  insert into wa_send_log(org_id, queue_id, kind, invoice_id, lesson_id, guardian_id, to_masked, template, result, detail, attempt, by_user, provider_message_id)
  values (q.org_id, q.id, q.kind, q.invoice_id, q.lesson_id, q.guardian_id, wa_mask(p_to), tpl, res, left(p_detail, 60), q.attempts, q.requested_by, left(p_message_id, 200));
  return true;
end $$;

-- Meta's delivery report for a message we sent (delivered | read | failed). Idempotent. Code 131026 (the number can't receive WhatsApp) marks the guardian's number 'bad'.
create or replace function public.wa_mark_delivery(p_org uuid, p_message_id text, p_status text, p_code text default null) returns boolean
language plpgsql security definer set search_path = public as $$
declare l wa_send_log; res text;
begin
  if length(coalesce(p_message_id, '')) < 6 then return false; end if;
  res := case p_status when 'delivered' then 'delivered' when 'read' then 'read' when 'failed' then 'failed_delivery' end;
  if res is null then return false; end if;
  select * into l from wa_send_log x where x.org_id = p_org and x.provider_message_id = p_message_id and x.result = 'sent' order by x.id desc limit 1;
  if l.id is null then return false; end if;
  if exists (select 1 from wa_send_log x where x.org_id = p_org and x.provider_message_id = p_message_id and x.result = res) then return true; end if;
  if res = 'failed_delivery' and p_code = '131026' and l.guardian_id is not null then
    update guardians set whatsapp_status = 'bad', whatsapp_bad_at = now() where id = l.guardian_id and org_id = p_org;
  end if;
  insert into wa_send_log(org_id, queue_id, kind, invoice_id, lesson_id, guardian_id, to_masked, template, result, detail, provider_message_id)
  values (p_org, l.queue_id, l.kind, l.invoice_id, l.lesson_id, l.guardian_id, l.to_masked, l.template, res, left(regexp_replace(coalesce(p_code, ''), '[^0-9]', '', 'g'), 12), p_message_id);
  return true;
end $$;

-- A family replied STOP: every guardian of this centre with that number stops being messaged, at once, and what is still queued for them is cancelled. Returns how many guardians.
create or replace function public.wa_optout(p_org uuid, p_wa_id text) returns int
language plpgsql security definer set search_path = public as $$
declare n int := 0; g record;
begin
  p_wa_id := regexp_replace(coalesce(p_wa_id, ''), '[^0-9]', '', 'g');
  if length(p_wa_id) < 8 then return 0; end if;
  perform set_config('td.wa_consent', 'on', true);
  for g in select id from guardians where org_id = p_org and wa_phone_wa(phone) = p_wa_id and whatsapp_ok loop
    update guardians set whatsapp_ok = false, whatsapp_ok_by = null, whatsapp_ok_at = now(), whatsapp_ok_source = 'stop_reply' where id = g.id;
    update wa_queue set status = 'cancelled', reason = 'opted_out', updated_at = now() where guardian_id = g.id and org_id = p_org and status in ('queued', 'held');
    insert into wa_send_log(org_id, guardian_id, kind, to_masked, template, result, detail) values (p_org, g.id, 'reply', wa_mask(p_wa_id), 'reply', 'stopped', 'stop_reply');
    insert into audit_log(org_id, actor, action, table_name, row_id, before, after) values (p_org, null, 'wa_consent_set', 'guardians', g.id::text, jsonb_build_object('whatsapp_ok', true), jsonb_build_object('whatsapp_ok', false, 'source', 'stop_reply'));
    n := n + 1;
  end loop;
  perform set_config('td.wa_consent', 'off', true);
  return n;
end $$;

-- the templates the server should look at for a centre: every message type with the name and language its settings point at, whether it is switched on, and what we last saw
create or replace function public.wa_template_plan(p_org uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare cfg jsonb; k text; t jsonb; w wa_templates; res jsonb := '[]'::jsonb; is_on boolean;
begin
  cfg := wa_org_cfg(p_org, coalesce(email_today(p_org), current_date));
  foreach k in array array['lesson_reminder', 'invoice', 'overdue', 'receipt', 'absence', 'staff_alert', 'test'] loop
    t := case when k = 'test' then wa_tpl_default('test') || '{"language":"en"}'::jsonb else wa_tpl(cfg, k) end;
    is_on := (cfg->>'enabled')::boolean and case k when 'lesson_reminder' then (cfg#>>'{lesson_reminder,enabled}')::boolean when 'invoice' then cfg->>'invoice_mode' <> 'off'
      when 'overdue' then (cfg#>>'{overdue,enabled}')::boolean when 'receipt' then (cfg->>'receipt')::boolean when 'absence' then (cfg->>'absence')::boolean
      when 'staff_alert' then (cfg#>>'{staff_alert,enabled}')::boolean else false end;
    select * into w from wa_templates x where x.org_id = p_org and x.kind = k;
    res := res || jsonb_build_object('kind', k, 'name', t->>'name', 'language', t->>'language', 'enabled', is_on,
      'status', case when w.org_id is null or w.meta_name <> t->>'name' or w.language <> t->>'language' then 'unchecked' else w.status end,
      'checked_at', case when w.org_id is null or w.meta_name <> t->>'name' then null else w.checked_at end);
  end loop;
  return res;
end $$;

-- the centre's own test-mode setting, for the server's "send a test message" button
create or replace function public.wa_test_mode(p_org uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select coalesce((wa_org_cfg(p_org, coalesce(email_today(p_org), current_date))->>'test_mode')::boolean, false)
$$;

-- the centres the job has to look at: WhatsApp switched on, or something still waiting
create or replace function public.wa_active_orgs() returns table(org_id uuid)
language sql stable security definer set search_path = public as $$
  select o.id from organisations o
   where o.kind = 'centre' and o.status = 'active'
     and ((wa_org_cfg(o.id, (now() at time zone o.timezone)::date)->>'enabled')::boolean or exists (select 1 from wa_queue q where q.org_id = o.id and q.status in ('queued', 'held')))
   order by o.id
$$;

-- ---------------------------------------------------------------------------------------------------
-- 9. who may call what
-- ---------------------------------------------------------------------------------------------------
do $$
declare f text;
begin
  -- internal helpers and trigger functions: nobody from a browser
  foreach f in array array['wa_phone_wa(text)', 'wa_mask(text)', 'wa_cfg(jsonb)', 'wa_allowed_fields(text)', 'wa_tpl_default(text)', 'wa_tpl(jsonb,text)', 'wa_is_quiet(jsonb,time without time zone)'] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated, service_role', f);
  end loop;
  foreach f in array array['wa_org_cfg(uuid,date)', 'wa_gate(uuid,text)', 'wa_enqueue_rows(uuid,text,uuid,uuid,uuid,uuid,uuid,boolean,int,timestamptz,boolean)', 'wa_staff_alert(uuid,uuid,text,uuid,text)',
    'wa_on_invoice_issued()', 'wa_on_payment()', 'wa_on_lesson_cancelled()', 'wa_on_tutor_change()', 'wa_on_tutor_added()'] loop
    execute format('revoke all on function public.%s from public, anon, authenticated', f);
  end loop;
  -- staff screens (each function starts with the gate)
  foreach f in array array['wa_connect_gate(uuid)', 'wa_connection_get(uuid)', 'wa_connection_set(uuid,text,text)', 'wa_status(uuid)', 'wa_templates_list(uuid)', 'wa_queue_list(uuid,text,int,int)',
    'wa_queue_cancel(uuid,uuid[])', 'wa_log_list(uuid,int,bigint)', 'wa_consent_list(uuid,text,text,int,int)', 'wa_set_consent(uuid,uuid,boolean)', 'wa_bad_list(uuid)', 'wa_clear_bad(uuid,uuid)',
    'wa_enqueue_invoices(uuid,uuid[],boolean)', 'wa_enqueue_unsent(uuid,date)'] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated, service_role', f);
  end loop;
  -- the server only
  foreach f in array array['wa_plan(uuid,boolean)', 'wa_claim(uuid,int)', 'wa_complete(uuid,text,text,text,text,int)', 'wa_mark_delivery(uuid,text,text,text)', 'wa_optout(uuid,text)', 'wa_active_orgs()',
    'wa_conn_lookup(text)', 'wa_conn_for_org(uuid)', 'wa_secret_read(uuid,text)', 'wa_secret_save(uuid,uuid,text,text,text,text)', 'wa_secret_remove(uuid,uuid,text)',
    'wa_template_upsert(uuid,text,text,text,text,text)', 'wa_note_test(uuid,uuid,text,text,text,text)', 'wa_template_plan(uuid)', 'wa_test_mode(uuid)'] loop
    execute format('revoke all on function public.%s from public, anon, authenticated', f);
    execute format('grant execute on function public.%s to service_role', f);
  end loop;
end $$;

-- ---------------------------------------------------------------------------------------------------
-- 10. the data export catalogue: every table with an org_id is exported or excluded with a reason (ux2_export's catalogue, plus the WhatsApp tables and the consent columns)
-- ---------------------------------------------------------------------------------------------------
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
