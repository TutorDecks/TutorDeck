#!/usr/bin/env python3
"""Builds docs/orchestrator/dev-apply-pack-b12.sql: the FOUR migrations bundle 12 adds, in chain order (db/migration_whatsapp.sql, db/migration_tutor_edit_slots.sql,
db/migration_leave_centre.sql, db/migration_family_tools.sql), wrapped in a read-only pre-check, a safety stop and a read-only post-check. DEV already has everything up to and
including B10-FIX (docs/orchestrator/dev-apply-pack-b10.sql). It replaces the four separate packs (whatsapp, tutor-edit-slots, leave-centre, family-tools).

org_validate_settings(jsonb) is replaced by parts 1, 2 and 3 and org_export_catalog() by parts 1, 3 and 4: every later file carries the earlier ones' rules and entries
(tests/sql/bundle12_chain_test.sql proves it), so the LAST one applied is the version that stays. The post-check proves that on the database itself.

    python3 tools/build-dev-pack-b12.py            # writes the file
    python3 tools/build-dev-pack-b12.py --check    # exits 1 if the file on disk is out of date
"""
import os, sys
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))
OUT = os.path.join(ROOT, "docs/orchestrator/dev-apply-pack-b12.sql")
def has(f, m): return "exists (select 1 from pg_proc where pronamespace='public'::regnamespace and proname='%s' and prosrc like '%%%s%%')" % (f, m)
def anyfn(f): return "exists (select 1 from pg_proc where pronamespace='public'::regnamespace and proname='%s')" % f
def tbl(t): return "to_regclass('public.%s') is not null" % t
def col(t, c): return "exists (select 1 from information_schema.columns where table_schema='public' and table_name='%s' and column_name='%s')" % (t, c)
def cat(t, mode): return "exists (select 1 from public.org_export_catalog() c where c.tbl = '%s' and c.mode = '%s')" % (t, mode)
def catcol(t, c): return "exists (select 1 from public.org_export_catalog() c where c.tbl = '%s' and '%s' = any (c.cols))" % (t, c)
KIND = "exists (select 1 from pg_constraint where conrelid = 'public.schedule_requests'::regclass and conname = 'schedule_requests_kind_check' and pg_get_constraintdef(oid) like '%slot_change%' and pg_get_constraintdef(oid) like '%slot_stop%')"
# the two shared functions: the post-check proves the version on the database carries EVERY part's rules / entries (a marker is text that really lives inside that function)
SHARED = [("org_validate_settings carries the WhatsApp rules (T41)", has("org_validate_settings", "WhatsApp invoice sending")),
          ("org_validate_settings carries the weekly-slot and contact rules (T6.5)", has("org_validate_settings", "may_contact_parents")),
          ("org_validate_settings carries the leaving rules (T24c.5)", has("org_validate_settings", "leave_requires_pay_settled")),
          ("org_validate_settings still carries bundle 9 refund_started_by", has("org_validate_settings", "refund_started_by")),
          ("org_export_catalog: WhatsApp tables in, secrets and connections out", cat("wa_queue", "include") + " and " + cat("wa_secrets", "exclude") + " and " + cat("wa_connections", "exclude")),
          ("org_export_catalog: guardians carry the WhatsApp consent columns", catcol("guardians", "whatsapp_ok")),
          ("org_export_catalog: tutor_leaves in", cat("tutor_leaves", "include")),
          ("org_export_catalog: family_events in, family_hint_dismissals out, households carry merged_into", cat("family_events", "include") + " and " + cat("family_hint_dismissals", "exclude") + " and " + catcol("households", "merged_into")),
          ("org_export_catalog: the audit log is still excluded (ux2_export)", cat("audit_log", "exclude") + " and not " + cat("audit_log", "include"))]
PRE = [("bundle 10: b10_fix (stmt_queue carries B10-FIX)", has("stmt_queue", "B10-FIX")),
       ("bundle 10: b10_fix (org_notice_tidy)", anyfn("org_notice_tidy")),
       ("bundle 9: b9_fix (org_validate_settings carries refund_started_by)", has("org_validate_settings", "refund_started_by")),
       ("bundle 9: ux2_export (audit log excluded from the export)", cat("audit_log", "exclude")),
       ("bundle 7: tutor_link_propose (tutor_submit)", "to_regprocedure('public.tutor_submit(text,jsonb)') is not null"),
       ("bundle 7: tutor_own_lessons (tutor_own_gate; lessons.created_by_tutor)", "to_regprocedure('public.tutor_own_gate(uuid,uuid,text)') is not null and " + col("lessons", "created_by_tutor")),
       ("bundle 7: tutor_own_pay (tutor_my_pay)", "to_regprocedure('public.tutor_my_pay(date,date)') is not null"),
       ("bundle 6: invoice_email (guardians.billing_contact, email_invoice_state)", col("guardians", "billing_contact") + " and " + anyfn("email_invoice_state")),
       ("bundle 5: centre_credit_undo / centre_refunds (centre_family_credit kind constraint, centre_credit_reserved)", anyfn("centre_credit_reserved") + " and exists (select 1 from pg_constraint where conname in ('centre_family_credit_kind_s5b', 'centre_family_credit_kind_fam'))"),
       ("slot_changes (lesson_change_blocker, recurring_slots.stopped_from)", "to_regprocedure('public.lesson_change_blocker(uuid)') is not null and " + col("recurring_slots", "stopped_from")),
       ("centre_tutor_pay (centre_tutor_pay_rows)", anyfn("centre_tutor_pay_rows")),
       ("payout_permission (org_invite with view_payout_details)", has("org_invite", "view_payout_details"))]
# (migration, what, [(item, condition)]) in chain order
PARTS = [("whatsapp", "WhatsApp to families and staff through the centre's own account (T41)",
          [("wa_connections, wa_secrets, wa_queue, wa_send_log, wa_templates exist", " and ".join(tbl(t) for t in ["wa_connections", "wa_secrets", "wa_queue", "wa_send_log", "wa_templates"])),
           ("guardians carry the consent columns", col("guardians", "whatsapp_ok") + " and " + col("guardians", "whatsapp_status")),
           ("wa_claim, wa_complete, wa_set_consent, wa_connection_set exist", " and ".join(anyfn(f) for f in ["wa_claim", "wa_complete", "wa_set_consent", "wa_connection_set"]))]),
         ("tutor_edit_slots", "a tutor changes or stops their own weekly slot from a day, with notice; tutors tap to contact parents (T6.5)",
          [("tutor_edit_slots: " + f, has(f, m)) for f, m in
           [("tutor_submit", "slot_change"), ("tutor_do", "tutor_slot_change_do"), ("schedule_target_key", "slot_change"), ("schedule_request_reason", "NOTICE"), ("tutor_changes_used", "tutor_slot_change"),
            ("tutor_my_schedule", "parent_contact_tap"), ("tutor_my_slots", "stopped_from"), ("tutor_my_lessons", "assigned_me"), ("tutor_save_slot", "slot_change"), ("tutor_stop_slot", "slot_stop"),
            ("tutor_slot_change", "tutor_submit"), ("tutor_slot_stop", "tutor_submit"), ("tutor_slot_change_do", "SLOT_STOPPED"), ("tutor_slot_stop_do", "tutor_slot_ctx"), ("tutor_slot_ctx", "NOTICE"),
            ("tutor_edit_rules", "may_contact_parents")]] + [("tutor_edit_slots: schedule_requests accepts slot_change and slot_stop", KIND)]),
         ("leave_centre", "a tutor leaves a centre (T24c.5)",
          [("tutor_leaves exists", tbl("tutor_leaves")), ("staff_leave_start, tutor_leave_request, tutor_ended_pay_month exist", " and ".join(anyfn(f) for f in ["staff_leave_start", "tutor_leave_request", "tutor_ended_pay_month"])),
           ("org_invite re-links an ended tutor", has("org_invite", "T24c.5"))]),
         ("family_tools", "add / move / merge / split families, family credit transfer",
          [("family_events and family_hint_dismissals exist", tbl("family_events") + " and " + tbl("family_hint_dismissals")), ("households.merged_into", col("households", "merged_into")),
           ("family_merge exists", "to_regprocedure('public.family_merge(uuid,uuid,uuid,text,jsonb)') is not null"),
           ("credit kind family_transfer is allowed", "exists (select 1 from pg_constraint where conname = 'centre_family_credit_kind_fam')")])]

def main():
    allok = "\n    and ".join("(" + c + ")" for _, c in PRE)
    rows = ",\n".join("  ('%s', %s)" % (l, c) for l, c in PRE)
    part_ok = [" and ".join("(" + c + ")" for _, c in items) for _, _, items in PARTS]
    shared_ok = " and ".join("(" + c + ")" for _, c in SHARED)
    o = []
    w = o.append
    w("""-- =====================================================================================================
-- TutorDeck — DEV APPLY PACK, test bundle 12 (task T58).   PASTE INTO THE SUPABASE SQL EDITOR OF THE **DEV** PROJECT ONLY (tuzxsqkfzrjssnpcoale).
-- NEVER run on LIVE (rnjvswkejbrhbaytutai). (On LIVE the safety stop below also refuses: LIVE has no organisation tables yet.)
-- GENERATED by tools/build-dev-pack-b12.py: do not edit by hand; re-run the script.
-- =====================================================================================================
-- FOUR parts, in this order (each undo is db/migration_<name>_down.sql, run in REVERSE). org_validate_settings(jsonb) is replaced by parts 1, 2 and 3 and org_export_catalog() by parts 1, 3 and 4;
-- every later part carries the earlier parts' rules and entries, so the LAST one applied is the version that stays (the post-check proves it). Order matters: do not run the parts one by one in another order.
--   1. whatsapp          NEW tables wa_* (+ consent columns on guardians), WhatsApp functions, six per-message settings (all off); replaces org_validate_settings, org_export_catalog
--   2. tutor_edit_slots  tutors change / stop their own weekly slot from a day (notice settings), may-contact-parents setting; new request kinds; replaces org_validate_settings and the tutor schedule functions
--   3. leave_centre      NEW table tutor_leaves, membership status 'ended', leave functions, two settings; replaces org_validate_settings, org_invite, org_export_catalog
--   4. family_tools      NEW tables family_events, family_hint_dismissals, households.merged_into, credit kind family_transfer; replaces org_export_catalog
-- Needs on DEV first: B10-FIX's pack (docs/orchestrator/dev-apply-pack-b10.sql) and everything before it. Safe to run twice.
-- The result you see is the LAST query (the post-check).
-- =====================================================================================================
""")
    w("-- ####################################### PRE-CHECK (read-only) #######################################")
    sel = "\n".join("union all\nselect 'PRE-CHECK', '%s already applied?', case when %s then 'yes (re-running is harmless)' else 'no (this pack applies it)' end" % (n, ok) for (n, _, _), ok in zip(PARTS, part_ok))
    w("""select 'PRE-CHECK' as step, m.migration, case when m.ok then 'present' else 'MISSING' end as state
from (values
%s
) as m(migration, ok)
%s
union all
select 'PRE-CHECK', 'OVERALL', case when
    %s
  then 'ready' else 'NOT READY - apply B10-FIX''s pack first' end;
""" % (rows, sel, allok))
    w("""do $$
begin
  if to_regclass('public.organisations') is null or to_regclass('public.memberships') is null then
    raise exception 'STOP: this database has no organisation tables. The pack is for the DEV project only, after B10-FIX''s pack.';
  end if;
  if not (%s) then
    raise exception 'STOP: B10-FIX (and everything before it) is not fully on this database. Apply its pack first (see the PRE-CHECK MISSING lines).';
  end if;
end $$;
""" % allok)
    for i, (name, what, _) in enumerate(PARTS, 1):
        mig = open(os.path.join(ROOT, "db/migration_%s.sql" % name)).read().rstrip("\n") + "\n"
        w("-- #####################################################################################################\n-- ### PART %d of %d — %s (%s)\n-- ### file: db/migration_%s.sql   undo: db/migration_%s_down.sql\n-- #####################################################################################################" % (i, len(PARTS), name, what, name, name))
        w(mig)
    w("-- ####################################### POST-CHECK (read-only; this is the result you see) #######################################")
    items = [("%s: %s" % (n, i), c) for n, _, its in PARTS for i, c in its] + SHARED
    w("""select 'POST-CHECK' as step, i.n as item, case when i.ok then 'present' else 'MISSING' end as state
from (values
%s
) as i(n, ok)
union all
select 'POST-CHECK', 'OVERALL', case when (%s) and (%s) then 'OK - whatsapp, tutor_edit_slots, leave_centre and family_tools are all on this database, and the shared settings check and export catalogue carry every part' else 'NOT OK - see the MISSING lines above' end
order by 1, 3 desc, 2;""" % (",\n".join("  ('%s', %s)" % x for x in items), " and ".join("(" + p + ")" for p in part_ok), shared_ok))
    return "\n".join(o) + "\n"

if __name__ == "__main__":
    text = main()
    if "--check" in sys.argv:
        sys.exit(0 if os.path.exists(OUT) and open(OUT).read() == text else 1)
    open(OUT, "w").write(text); print("wrote", OUT, len(text.splitlines()), "lines")
