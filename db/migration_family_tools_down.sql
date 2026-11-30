-- Undo for migration_family_tools.sql: the family tools go away and the data export catalogue goes back to ux2_export's.
-- Family credit moves ('family_transfer' rows) are removed (the families' balances go back to what the payments alone made them); merged families stay
-- merged in the students table (the students and guardians keep the family they were moved to; only the merge marker and the history are dropped).
-- Safe to run twice.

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
  ('tutor_leaves', 'include', 'org_id', 'id', 'uuid', null,
     array['id','membership_id','tutor_name=(select m.display_name from memberships m where m.id = t.membership_id and m.org_id = t.org_id)','status','requested_last_day','requested_at',
           'requested_by=@who','note','decided_at','decided_by=@who','decision_note','last_day','reason','override_reason','pay_ack','pay_outstanding_cents','pay_held_cents','future_lessons',
           'lessons_unassigned','slots_unassigned','started_at','started_by=@who','ended_at','returned_at','cancelled_at','created_at'], null),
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

drop function if exists public.family_transfer_credit(uuid, uuid, uuid, bigint, text);
drop function if exists public.family_merge_undo(uuid, uuid, text);
drop function if exists public.family_merge(uuid, uuid, uuid, text, jsonb);
drop function if exists public.family_split(uuid, uuid, uuid[], uuid[], text, text);
drop function if exists public.family_move_student(uuid, uuid, uuid, text);
drop function if exists public.family_move_preview(uuid, uuid[], uuid);
drop function if exists public.family_merge_preview(uuid, uuid, uuid);
drop function if exists public.family_dismiss_hint(uuid, text);
drop function if exists public.family_hints(uuid);
drop function if exists public.family_get(uuid, uuid);
drop function if exists public.family_list(uuid, text, int, int);
drop function if exists public.family_impacts(uuid, uuid[], uuid[]);
drop function if exists public.family_log(uuid, text, uuid, uuid, uuid[], uuid[], bigint, uuid, text, jsonb);
drop function if exists public.family_move_credit(uuid, uuid, uuid, bigint, text);
drop function if exists public.family_prune(uuid, uuid);
drop function if exists public.family_hint_rows(uuid);
drop function if exists public.family_card(uuid, uuid);
drop function if exists public.family_void_drafts(uuid, uuid[], uuid[]);
drop function if exists public.family_stale_drafts(uuid, uuid[], uuid[]);
drop function if exists public.family_sync_contact(uuid, uuid, uuid[]);
drop function if exists public.family_reason(text, boolean);
drop function if exists public.family_must_exist(uuid, uuid, boolean);

drop table if exists public.family_hint_dismissals;
drop table if exists public.family_events;
drop function if exists public.family_append_only();

-- the credit ledger forgets 'family_transfer' (the rows go first; the deleting flag lets the append-only guard through, as the account deletion does)
do $$
declare o uuid;
begin
  for o in select distinct org_id from public.centre_family_credit where kind = 'family_transfer' loop
    perform set_config('td.deleting_org', o::text, true);
    delete from public.centre_family_credit where org_id = o and kind = 'family_transfer';
  end loop;
  perform set_config('td.deleting_org', '', true);
  if exists (select 1 from pg_constraint where conname = 'centre_family_credit_kind_fam') then
    alter table public.centre_family_credit drop constraint if exists centre_family_credit_kind_fam;
    alter table public.centre_family_credit add constraint centre_family_credit_kind_s5b
      check (kind in ('overpayment', 'credit_note_excess', 'payment_reversal', 'excess_release', 'refund', 'applied', 'application_undone'));
  end if;
  if exists (select 1 from pg_constraint where conname = 'centre_family_credit_sign_fam') then
    alter table public.centre_family_credit drop constraint if exists centre_family_credit_sign_fam;
    alter table public.centre_family_credit add constraint centre_family_credit_sign_s5b
      check ((kind in ('overpayment', 'credit_note_excess', 'application_undone')) = (cents > 0));
  end if;
end $$;

drop index if exists public.households_merged_into;
alter table public.households drop column if exists merged_into;
