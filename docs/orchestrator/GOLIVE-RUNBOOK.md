# TutorDeck go-live runbook (GOLIVE-1)

Written 2026-11-29 by worker GOLIVE-1 for the owner (Raphael) and the orchestrator. Plain words, no secrets, no customer names, no prices (prices live in the Stripe steps file).
Nothing in this file has been run on LIVE or DEV. Everything below was rehearsed on a throwaway local Postgres (section 4).

**Roles.** `[OWNER]` = only the owner can do it (accounts, payments, DNS, a "yes"). `[ORCH]` = the orchestrator can do it. `[BOTH]` = the orchestrator prepares, the owner confirms.

**Dates (Singapore time).** Wed 2 Dec freeze · Fri 4 Dec dry-run sign-off · **Sun 6 Dec 03:00 SGT** migration night (= Sat 5 Dec 19:00 UTC) · Mon 7 Dec production environment values · **Tue 8 Dec** ship, on the owner's word only.

**The one rule.** Nothing touches LIVE (`rnjvswkejbrhbaytutai`) until the owner has seen the preview and said yes. The orchestrator never has database access to LIVE: the owner pastes the pack into the Supabase SQL editor (or runs it with `psql`).

---

## 1. What is being shipped, in one paragraph

LIVE has the pre-organisation schema (`db/baseline_2026-11.sql`: 9 tables). 51 migrations take it to the current `dev`. They run as **one pack, in one transaction** (`docs/orchestrator/live-apply-pack.sql`, 1.8 MB): if anything is wrong, nothing is kept. Every login becomes a "solo organisation of one" and every existing solo tutor is marked **grandfathered** (no 5-student limit). No student, lesson, slot, invoice, exam or material row is deleted or changed except for a new `org_id` / household link, and the pack proves the counts did not change. The code that uses the new tables goes live later (8 Dec); the migrations are built so the OLD production code keeps working on the migrated database in between (proved at database level in section 4; proved in the browser by the smoke test in section C).

## 2. THE MIGRATION LIST (what LIVE lacks, in the order the tests prove)

Source of truth: `tests/sql/run.sh` (first appearance of each migration). Rebuild/check: `python3 tools/build-live-pack.py [--check|--list]`. The 17 older files in `db/` that are not in this list (`gcal*`, `onboarding`, `compensation`, `lesson_one_off`, `slot_date`, `student_end_date`, `student_location`, `invoice_*`, `bank_transfer`, `business_name`, `client_errors`, `receipts_bucket` (Storage: see `db/baseline_2026-11_storage.sql`), `lesson_charge_note`, `lesson_subject_notes`) are already inside the baseline: LIVE has them.

Undo = the `_down` file of the same name; all 51 exist and are run in reverse by the undo pack. "Touches rows" = changes or adds data in existing tables; "adds columns" only adds empty columns (no rewrite, a very short lock).

| # | File | What it changes | Undo file | Touches rows? |
|---|------|-----------------|-----------|---------------|
| 1 | `migration_org_foundation.sql` | organisations, memberships, settings, plans, audit log, households; adds org_id to the 6 business tables; backfills one solo organisation per login | `migration_org_foundation_down.sql` | YES: backfill |
| 2 | `migration_billing.sql` | TutorDeck's own billing tables (Stripe subscription state); free limit of 5 students; every existing solo tutor marked grandfathered | `migration_billing_down.sql` | YES: inserts one subscription row per login |
| 3 | `migration_attendance.sql` | attendance + trial flag on lessons; monthly active-student count | `migration_attendance_down.sql` | no rows; adds columns to lessons |
| 4 | `migration_tutor_access.sql` | centre tutors: who teaches a lesson; the two safe tutor functions | `migration_tutor_access_down.sql` | no rows; adds columns to lessons |
| 5 | `migration_org_delete.sql` | "Delete my account" database function (org_delete_solo) | `migration_org_delete_down.sql` | no rows (structure only) |
| 6 | `migration_function_lockdown.sql` | pins search_path, takes anonymous access away from helper functions | `migration_function_lockdown_down.sql` | no rows (structure only) |
| 7 | `migration_org_separation.sql` | keeps centre data and solo data apart in the database | `migration_org_separation_down.sql` | no rows (structure only) |
| 8 | `migration_staff_home.sql` | centre Home numbers | `migration_staff_home_down.sql` | no rows (structure only) |
| 9 | `migration_staff_students.sql` | centre students, households, tutor links | `migration_staff_students_down.sql` | no rows (structure only) |
| 10 | `migration_staff_attendance.sql` | centre attendance view/mark/correct | `migration_staff_attendance_down.sql` | no rows (structure only) |
| 11 | `migration_staff_charges.sql` | pending charges for absent / cancelled lessons | `migration_staff_charges_down.sql` | no rows (structure only) |
| 12 | `migration_staff_trials.sql` | trial flag | `migration_staff_trials_down.sql` | no rows (structure only) |
| 13 | `migration_staff_timetable.sql` | centre timetable (read only) | `migration_staff_timetable_down.sql` | no rows (structure only) |
| 14 | `migration_staff_slots.sql` | weekly slots with tutors, lesson generator | `migration_staff_slots_down.sql` | no rows; adds columns to recurring_slots, students |
| 15 | `migration_staff_reassign.sql` | reassign / cover a lesson | `migration_staff_reassign_down.sql` | no rows; adds columns to lessons |
| 16 | `migration_reassign_link.sql` | reassign keeps the old tutor's link (replaces a function) | `migration_reassign_link_down.sql` | no rows (structure only) |
| 17 | `migration_tutor_schedule.sql` | tutor Schedule tab (read only) | `migration_tutor_schedule_down.sql` | no rows (structure only) |
| 18 | `migration_money_settings.sql` | centre money settings + validator (replaces org_validate_settings) | `migration_money_settings_down.sql` | no rows (structure only) |
| 19 | `migration_centre_money.sql` | centre invoice / payment tables | `migration_centre_money_down.sql` | no rows (structure only) |
| 20 | `migration_centre_invoice_run.sql` | centre invoice run: preview, drafts, approve, issue | `migration_centre_invoice_run_down.sql` | no rows (structure only) |
| 21 | `migration_centre_payments.sql` | payments, credit notes, status | `migration_centre_payments_down.sql` | no rows (structure only) |
| 22 | `migration_payment_fix.sql` | Record payment fix (replaces a function) | `migration_payment_fix_down.sql` | no rows (structure only) |
| 23 | `migration_invites.sql` | invite email log + rate limit | `migration_invites_down.sql` | no rows (structure only) |
| 24 | `migration_fee_050.sql` | centre fee S$0.50 per student; touches centre plan rows only (none on LIVE) | `migration_fee_050_down.sql` | updates centre plans only: 0 rows on LIVE |
| 25 | `migration_centre_billing_method.sql` | how a centre pays TutorDeck (stripe | invoice) | `migration_centre_billing_method_down.sql` | no rows (structure only) |
| 26 | `migration_centre_billing_start.sql` | centre billing start date + first-month count | `migration_centre_billing_start_down.sql` | no rows (structure only) |
| 27 | `migration_tutor_profile.sql` | centre tutor's own profile | `migration_tutor_profile_down.sql` | no rows (structure only) |
| 28 | `migration_tutor_payout.sql` | tutor payout details (masked, audited) | `migration_tutor_payout_down.sql` | no rows (structure only) |
| 29 | `migration_payout_permission.sql` | payout permission + list/reveal | `migration_payout_permission_down.sql` | no rows (structure only) |
| 30 | `migration_centre_deposits.sql` | refundable deposits ledger | `migration_centre_deposits_down.sql` | no rows; adds columns to students |
| 31 | `migration_centre_refunds.sql` | refunds + family credit | `migration_centre_refunds_down.sql` | no rows (structure only) |
| 32 | `migration_centre_late_fees.sql` | late fee proposals | `migration_centre_late_fees_down.sql` | no rows (structure only) |
| 33 | `migration_centre_credit_undo.sql` | undo of applied credit / deposit, four-eyes guard | `migration_centre_credit_undo_down.sql` | no rows (structure only) |
| 34 | `migration_slot_changes.sql` | slot stop dates, class members, People list | `migration_slot_changes_down.sql` | no rows; adds columns to recurring_slots |
| 35 | `migration_tutor_moves.sql` | tutors move / put back / cancel their own lessons | `migration_tutor_moves_down.sql` | no rows; adds columns to lessons |
| 36 | `migration_b5_fix.sql` | follow-up fixes to bundle 5 (functions) | `migration_b5_fix_down.sql` | no rows (structure only) |
| 37 | `migration_tutor_own_lessons.sql` | tutors add their own lessons and slots | `migration_tutor_own_lessons_down.sql` | no rows; adds columns to lessons, recurring_slots |
| 38 | `migration_import.sql` | centre import stage A | `migration_import_down.sql` | no rows; adds columns to recurring_slots, students |
| 39 | `migration_centre_tutor_pay.sql` | tutor pay: rates, monthly list, adjustments | `migration_centre_tutor_pay_down.sql` | no rows (structure only) |
| 40 | `migration_statement_matching.sql` | bank statement matching | `migration_statement_matching_down.sql` | no rows (structure only) |
| 41 | `migration_invoice_email.sql` | invoice / receipt / reminder emails: queue + log | `migration_invoice_email_down.sql` | no rows (structure only) |
| 42 | `migration_makeup_credits.sql` | make-up credits | `migration_makeup_credits_down.sql` | no rows; adds columns to lessons |
| 43 | `migration_tutor_link_propose.sql` | online lesson link; tutor requests | `migration_tutor_link_propose_down.sql` | no rows; adds columns to lessons |
| 44 | `migration_past_lessons.sql` | staff add past lessons (backfill setting) | `migration_past_lessons_down.sql` | no rows (structure only) |
| 45 | `migration_tutor_own_pay.sql` | tutors see their own pay (if centre allows) | `migration_tutor_own_pay_down.sql` | no rows (structure only) |
| 46 | `migration_org_export.sql` | centre data export (owner only) | `migration_org_export_down.sql` | no rows (structure only) |
| 47 | `migration_b8_fix.sql` | bundle 8 fixes (functions only) | `migration_b8_fix_down.sql` | no rows (structure only) |
| 48 | `migration_b9_set.sql` | invoice run reads settings in force today (functions only) | `migration_b9_set_down.sql` | no rows (structure only) |
| 49 | `migration_b9_fix.sql` | bundle 9 fixes + deposit-refund starter setting (functions only) | `migration_b9_fix_down.sql` | no rows (structure only) |
| 50 | `migration_ux2_export.sql` | audit log leaves the data export (function only) | `migration_ux2_export_down.sql` | no rows (structure only) |
| 51 | `migration_b10_fix.sql` | Statements: which family paid (function only) | `migration_b10_fix_down.sql` | no rows (structure only) |

**Only two steps touch existing data.** Everything else is structure (tables, columns, functions, policies), empty or built from nothing.

### 2.1 The two data-changing steps, with the SELECT preview for each

Run these **read-only** queries on LIVE (Supabase SQL editor) at the dry-run and again right before the migration night. The owner reads the numbers and says yes (or no) in writing. The pack's own PRE-CHECK block (top of the file) prints the same counts.

**Step 1 — `org_foundation` (backfill).** Every login gets one organisation, one owner membership, one settings row, one plan row; every student/slot/lesson/exam/invoice/material gets that organisation's id; every student gets a household (siblings sharing a phone share one household). One `audit_log` row says "migrated".
```sql
-- PREVIEW 1: how much will be backfilled (read-only)
select
  (select count(*) from auth.users)                                   as logins_that_become_solo_orgs,
  (select count(*) from public.profiles)                              as profiles,
  (select count(*) from auth.users u where not exists (select 1 from public.profiles p where p.id = u.id)) as logins_without_profile,
  (select count(*) from public.students)                              as students_to_get_org_and_household,
  (select count(*) from public.recurring_slots)                       as slots_to_get_org,
  (select count(*) from public.lessons)                               as lessons_to_get_org,
  (select count(*) from public.invoices)                              as invoices_to_get_org,
  (select count(*) from public.exams)                                 as exams_to_get_org,
  (select count(*) from public.materials)                             as materials_to_get_org,
  (select count(*) from public.students s where not exists (select 1 from auth.users u where u.id = s.tutor_id)) as orphan_students_must_be_0;
-- PREVIEW 1b: roughly how many households (same phone digits = one household; no phone = one each)
select count(*) filter (where d is null) + count(distinct d) as households_about
from (select nullif(regexp_replace(coalesce(contact,''), '\D', '', 'g'), '') as d from public.students) x;
-- PREVIEW 1c: biggest tutors (how long the backfill takes is roughly proportional to the lesson count)
select tutor_id, count(*) as lessons from public.lessons group by 1 order by 2 desc limit 5;
```

**Step 2 — `billing` (grandfathering).** One `org_subscriptions` row per organisation, `grandfathered = true` for every solo tutor that exists on the night (including sign-ups that never added a student). Grandfathered = no 5-student free limit, forever. New sign-ups after the night are NOT grandfathered.
```sql
-- PREVIEW 2: who becomes grandfathered
select count(*) as solo_tutors_that_become_grandfathered from auth.users;
select p.full_name, (select count(*) from public.students s where s.tutor_id = p.id) as students
from public.profiles p order by 2 desc limit 10;    -- names are on screen only: do not paste this output anywhere
```

**Step 3 — `fee_050`** only updates `org_plans` rows that still hold the old centre default. LIVE has no centres, so it changes **0 rows** (the post-check would show it).

## 3. The pack files

| File | Use |
|------|-----|
| `docs/orchestrator/live-apply-pack.sql` | the migration night. Pre-check → `BEGIN` → guard → 51 migrations → post-check → `COMMIT`. |
| `docs/orchestrator/live-undo-pack.sql` | the undo list as one transaction (only if section D says so). |
| `docs/orchestrator/live-apply-pack.md` | one-page "how to paste it". |
| `tools/build-live-pack.py` | builds both; `--check` fails if stale. Test: `node --test tests/live-pack.test.js`. |
| `tests/sql/live_rehearsal.sh` | the rehearsal (section 4). `tests/fixtures/make-live-shaped-data.sql` = invented data. |

**What the guard refuses (nothing is changed):** DEV (any `@example.test` login in `auth.users`); a database that already has `organisations` / `memberships` / `org_settings` / `org_plans` / `org_subscriptions` / `audit_log`, `org_can()` or `lessons.org_id` (already or half migrated: never run it twice); a database missing any column of the baseline; a missing sign-up trigger `on_auth_user_created`; students whose tutor has no login.
**What the post-check rolls back on:** any row-count change in the 7 business tables or `auth.users`; any row without an organisation; logins ≠ solo organisations ≠ owner memberships ≠ grandfathered subscriptions ≠ settings/plans rows; a student without a household; a new table without row-level security; an old table that lost it; a wrong count of new tables (48) or functions (371); a missing table or function; `anon` able to run `org_can`.

## 4. THE REHEARSAL (done 2026-11-29, throwaway Postgres 16, never a Supabase project)

Run it yourself: `bash tests/sql/live_rehearsal.sh [scale]` (add `REFERENCE=1` for the extra "identical to run.sh" proof, about 2 minutes). On a sandbox that has only a root login, point it at the local server: `export PGHOST=/var/run/postgresql PGPORT=5432 PGUSER=postgres`.

What it does: shim + `db/baseline_2026-11.sql` + invented pre-organisation data (6 tutors + 1 idle login, students, slots, 12 weeks of lessons incl. cancelled/compensation/one-off, invoices paid and unpaid, exams, materials, a calendar link, errors) → fingerprint → pack → second run must be refused → real-tutor checks through row-level security → **undo pack** → fingerprint → pack again → **every undo file in reverse** → fingerprint → pack again → DEV-marker refusal.

The **fingerprint** is an md5 per kind of object (columns, tables + RLS flag, constraints, indexes, policies, triggers incl. the one on `auth.users`, function bodies, function and table and column grants for anon / authenticated / service_role, sequences, types) and one overall md5.

| Result | Small set (scale 1) | Stress set (scale 20) |
|---|---|---|
| Data before | 7 logins, 55 students, 55 slots, 676 lessons, 20 invoices, 27 exams, 18 materials, 8.6 MB | 7 logins, 1,100 students, 1,100 slots, **243,465 lessons**, 369 invoices, 550 exams, 18 materials, 67 MB |
| Data after the pack | identical counts; 7 solo orgs, 7 owners, 7 grandfathered; DB 14 MB | identical counts; same org numbers; DB 163 MB |
| **Pack run time** | **1.0 s** | **24.9 s** (second run after an undo: 25.2 s) |
| Undo, 51 files one by one | 2.3 s | 2.6 s |
| Undo pack (one transaction) | 0.3 s | — |
| Schema after full undo = baseline fingerprint | **identical** (`ALL\|63690cab…`) | **identical** |
| Schema after pack = what `run.sh` proves | **identical** (`ALL\|1edbd0ac…`, all 12 kinds) | **identical** |
| Data after the undo | same counts, every student still has its tutor | same |
| Objects | tables 9 → 57 (+48), functions 4 → 375 (+371), policies 9 → 66 | same |

Also proved: the pack is refused on a second run, on a baseline that has a demo login, and the undo pack is refused when a centre exists and when the database is already at the baseline. A tutor under row-level security sees only their own 6 students and none of another tutor's lessons or invoices; a student added "the old way" (only `tutor_id`, as the old pages do) is put into the tutor's organisation automatically; a tutor with exactly 5 students can add a 6th (grandfathered); writing into another tutor's organisation is refused; `anon` cannot run `org_can`.
`bash tests/sql/run.sh` (all migrations in order, twice, undo checks) also passes on this branch: 1 m 50 s.

**Not proved by the rehearsal (honest list):**
1. The real Supabase platform: its real `auth` schema, Postgres version, `rls_auto_enable` event trigger, role ownership, statement timeout, the SQL editor's paste limit. A 1.8 MB paste has never been tried. → section A5 and A6 cover this.
2. Real data shape. The invented data is realistic in kind, not in mess. → the dry run on a restored backup (A6) covers this.
3. The old production *pages* running in a browser on the migrated database (only the database side is proved). → section C3.

---

## A. BEFORE

### A1. Freeze, Wed 2 Dec `[ORCH]`
- [ ] No new migration files and no edits to existing ones after this day. (Any change to a `db/migration_*.sql` or to the order in `tests/sql/run.sh` means: `python3 tools/build-live-pack.py`, `node --test tests/live-pack.test.js`, `bash tests/sql/live_rehearsal.sh`, new dry-run sign-off.)
- [ ] `dev` is the frozen bundle. Record the commit id in `docs/orchestrator/BOARD.md`.
- [ ] On the frozen `dev`: `python3 tools/build-live-pack.py --check` and `node --test tests/*.test.js` and `bash tests/sql/run.sh` (between 16:00 and 24:00 UTC run it as `PGTZ=Asia/Singapore bash tests/sql/run.sh`) and `bash tests/sql/live_rehearsal.sh 1` and `REFERENCE=1 bash tests/sql/live_rehearsal.sh 20` all green. Paste the run times in the board.

### A2. Backups `[BOTH]`
- [ ] `[OWNER]` Check Actions → **DB backup**: last 3 nights green, artifact present. Nightly run is 02:00 SGT; the migration starts at 03:00, so last night's copy is one hour old.
- [ ] `[OWNER]` **Restore drill (T35, `docs/orchestrator/T35-backups-checklist.md` item 1; never done yet).** Until it is done, "restore the backup" in section D is unproven. Do it before 4 Dec; it combines with A6.
- [ ] `[OWNER]` Note the Supabase plan's own backup / point-in-time-recovery feature (Dashboard → Database → Backups) and what it covers. If PITR exists, write the "restore to" time you would use.
- [ ] Known gap, unchanged by this migration: Storage files (receipts, materials) are not in the dump. The migrations do not touch Storage.

### A3. LIVE is still the baseline (read-only checks) `[OWNER]`, orchestrator reads the answers
```sql
-- expect exactly these 9 tables
select string_agg(table_name, ', ' order by table_name) from information_schema.tables where table_schema = 'public' and table_type = 'BASE TABLE';
--   client_errors, exams, gcal_links, invoices, lessons, materials, profiles, recurring_slots, students
-- expect: yes
select exists (select 1 from pg_trigger t where t.tgrelid = 'auth.users'::regclass and t.tgname = 'on_auth_user_created' and not t.tgisinternal) as signup_trigger;
-- expect: 0
select count(*) as demo_logins from auth.users where email ilike '%@example.test';
select current_setting('server_version') as pg_version, current_setting('statement_timeout') as statement_timeout;
```
- [ ] If there is any extra table or function (someone changed LIVE by hand since 2026-11-23), stop and tell the orchestrator: the baseline file must be updated first.

### A4. The paste test on DEV (zero risk) `[OWNER]`
The pack refuses DEV in its first statement, so pasting it on DEV proves the editor accepts a 1.8 MB paste without changing anything.
- [ ] Open the **DEV** project (`tuzxsqkfzrjssnpcoale`) SQL editor, paste the whole `live-apply-pack.sql`, press Run. **Expected: the PRE-CHECK table, then the error "STOP: this is the DEV project …".** Nothing changes. If the editor will not take the paste, use the fallback in `live-apply-pack.md` (psql with the Session pooler address) and tell the orchestrator.

### A5. Dry run on a restored copy, then sign-off, Fri 4 Dec `[BOTH]`
This is the closest thing to LIVE we can test: LIVE's own data, in a scratch project.
- [ ] `[OWNER]` Restore last night's backup into a **fresh scratch Supabase project** (README → Backups → How to restore; never over LIVE). Write the minutes it took.
- [ ] `[OWNER]` Run the PRE-CHECK block and PREVIEW 1, 1b, 2 on the scratch project. Send the orchestrator the numbers (no names).
- [ ] `[OWNER]` Paste the full `live-apply-pack.sql` into the scratch project. Write the seconds it took and the 8 lines of the final POST-CHECK table.
- [ ] `[OWNER]` Run the C1 smoke queries (below) on the scratch project.
- [ ] `[OWNER]` Run `live-undo-pack.sql` on the scratch project: it must say `UNDO DONE`. Run the pack once more to prove it comes back. Delete the scratch project and any decrypted dump.
- [ ] `[ORCH]` Compare the numbers with section 4. Anything that differs (a timing over 10× the rehearsal, a POST-CHECK line that does not match) = no sign-off; fix and repeat.
- [ ] **Sign-off, written in the board:** owner "I have seen previews 1 and 2 and the dry-run result; go for Sun 6 Dec 03:00 SGT" and the orchestrator "pack at commit X, all green".

### A6. The week's other prerequisites `[OWNER]`
- [ ] Choose the quiet hour: Sun 03:00 SGT. Tell the one or two tutors using the live app that it will be unavailable for a few minutes; tell them again that nothing is lost.
- [ ] Do **not** delete any account between the migration and the ship (see risk R3).

---

## B. THE MIGRATION NIGHT — Sun 6 Dec, 03:00 SGT

Who is there: the owner at the SQL editor; the orchestrator on chat (reads the numbers, never touches LIVE).

- [ ] **B1 (02:45) `[OWNER]`** Run the backup by hand: GitHub → Actions → **DB backup** → Run workflow. Wait for green (a few minutes). Write the artifact name in the board. *STOP: no green backup = no migration.*
- [ ] **B2 `[OWNER]`** Sign in to the live site once (old code) so you know it works; open Supabase → LIVE project → SQL editor. Confirm the project name/ref on screen is `rnjvswkejbrhbaytutai`, not DEV. *STOP if unsure.*
- [ ] **B3 `[OWNER]`** Run the PRE-CHECK queries and PREVIEW 1, 1b, 2 one last time. Send the numbers to the orchestrator. `[ORCH]` compares with the dry run: the counts may have grown a little (new lessons), never shrunk, no orphan students.
- [ ] **B4 — YES #1 `[OWNER]`** "Yes, backfill every login into a solo organisation and grandfather every existing solo tutor" (written in the board). *STOP: no yes, no run.*
- [ ] **B5 `[OWNER]`** Paste the whole `live-apply-pack.sql` and press Run. If the editor shows a "destructive operation" confirmation (the pack contains `drop trigger/policy ... if exists` and `delete` statements inside functions), read the project name again and confirm. Expect about 5–30 seconds; wait for the result table. Do not press Run twice. Do not close the tab.
- [ ] **B6 `[OWNER]`** Read the final 8-line POST-CHECK table to the orchestrator: migrations applied **51**; organisations (solo) = logins; grandfathered = logins; students / lessons / invoices = the pre-check numbers; tables, functions, policies as in section 4 (+ the LIVE extras none).
  - **Error shown instead of the table** → nothing was applied (one transaction). *STOP.* Copy the error text and the nearest `### (5) MIGRATION n of 51` line above it to the orchestrator. Go to D1. Do not try to fix on LIVE.
- [ ] **B7 `[OWNER]`** Run the C1 smoke queries. `[ORCH]` checks the answers.
- [ ] **B8 `[OWNER]`** The login test (C2) with your own account on the live site (old code on the migrated database). If anything fails: D2.
- [ ] **B9** Write in the board: time started, seconds it took, backup name, all numbers. The window is over; nothing else happens on LIVE until Monday 7 Dec (env values) — and the 6–8 Dec rules in R3 apply.

## C. AFTER (the night, and each day until the ship)

### C1. Smoke queries on LIVE (read-only) `[OWNER]`
```sql
select (select count(*) from auth.users) logins, (select count(*) from public.organisations where kind='solo') solo_orgs,
       (select count(*) from public.organisations where kind<>'solo') centres_must_be_0,
       (select count(*) from public.memberships where role='owner') owners, (select count(*) from public.org_subscriptions where grandfathered) grandfathered;
select 'students' t, count(*) filter (where org_id is null) as without_org, count(*) total from public.students
union all select 'lessons', count(*) filter (where org_id is null), count(*) from public.lessons
union all select 'invoices', count(*) filter (where org_id is null), count(*) from public.invoices
union all select 'slots', count(*) filter (where org_id is null), count(*) from public.recurring_slots
union all select 'exams', count(*) filter (where org_id is null), count(*) from public.exams
union all select 'materials', count(*) filter (where org_id is null), count(*) from public.materials;       -- without_org must be 0 everywhere
select count(*) as students_without_household_must_be_0 from public.students where household_id is null;
select count(*) as tables_without_rls_must_be_0 from pg_class c where c.relnamespace='public'::regnamespace and c.relkind='r' and not c.relrowsecurity;
select has_function_privilege('anon','public.org_can(uuid,text)','execute') as anon_can_run_org_can_must_be_false;
select action, count(*) from public.audit_log group by 1;       -- one 'migrate' row; nothing else yet
```
Supabase **Advisors** (Security): note any new "RLS disabled" or "function search_path" warning; the migrations were written to leave none. `invoice_by_token`, `client_errors_recent/prune` and `rls_auto_enable` were already flagged before and are intentionally untouched.

### C2. Login and use, with the owner's own account `[OWNER]` (old code, live site)
- [ ] Sign in (email and Google). Home loads, **Students** list shows your students, **Calendar** and **Ledger** open with the same numbers as before, open one **invoice**, open **Settings**.
- [ ] Add a test student "ZZ migration test", add a lesson to it, mark it paid, delete the student. (Your own account only; this proves old-style writes land in your organisation.)
- [ ] The public invoice link of an existing invoice still opens (signed-out window).
- [ ] If you have a second test login, sign in with it: it sees only its own data.

### C3. What to watch (first 48 hours) `[BOTH]`
- Supabase → **Logs → Postgres** and **API**: filter for `ERROR` and status ≥ 400. Expected noise: none new. Alarm words: `permission denied`, `row-level security`, `org_`, `violates foreign key`, `column ... does not exist` (= a page expecting something the migration did not create), `FREE_LIMIT` errors (see R3).
- Supabase → **Auth** logs: sign-ins fine; new sign-ups create a profile **and** an organisation (check with `select count(*) from auth.users` vs `organisations`).
- The app's own error log: `select kind, message, count(*) from public.client_errors where created_at > now() - interval '1 day' group by 1,2 order by 3 desc;`
- Tutors' messages ("something went wrong", missing students) → stop and go to D.
- Nightly backup at 02:00 SGT on 7 Dec: green, and its size is a little bigger (more tables). Open the run log: it must still pass its table checks.

## D. ROLLBACK DECISION TREE

Principle: the pack is **one transaction**, so a failed pack leaves nothing to roll back. The undo pack is the second tool (fast, keeps all business rows, loses only what the migration added). The backup is the last resort (slow, loses everything since 02:00).

```
Something is wrong. Where are we?
│
├─ D1. The pack itself showed an ERROR (nothing applied)
│     → do nothing on LIVE. Check C1 quickly: organisations table absent = nothing was applied.
│       Send the error to the orchestrator. Fix in the repo, repeat the dry run, pick another night.
│
├─ D2. The pack finished, but the smoke test / login test (B7, B8) fails, the code is still the OLD code,
│     and no centre or Stripe customer exists (always true before 8 Dec)
│     → run live-undo-pack.sql (about a second; one transaction; it prints UNDO DONE).
│       Business rows untouched (the pack checks the counts). Lost: organisations, memberships, settings,
│       households, subscriptions, audit rows created so far, including a sign-up that happened since.
│       Then re-run C1-style checks: lessons.org_id must not exist, organisations must not exist, login works.
│
├─ D3. Problem found between the night and the ship (6–8 Dec), old code, no centre / Stripe customer
│     → owner + orchestrator decide: is it a data problem or just noise?
│       Data problem (wrong/missing rows) → D5.  Pages broken for tutors → run the undo pack (D2).
│       If a new sign-up happened since: the undo pack removes their organisation; their profile and rows stay.
│       The undo pack REFUSES if a centre or a Stripe customer exists: then go to D5, not D2.
│
├─ D4. After the ship (8 Dec: new code on main) and the new pages misbehave
│     → do NOT run the undo pack: the new code needs the organisation tables, and tutors may already have
│       used them. Roll the CODE back first: Vercel → project tutordeck → Deployments → the previous
│       Production deployment → Promote to Production (instant, no rebuild). The old code works on the
│       migrated database (C2). Fix forward on dev, ship again.
│       Only if the database itself is the problem → D5.
│
└─ D5. Data damaged: counts differ from the pre-check, rows missing or wrong, the undo pack failed, or a centre exists
      → STOP all writes (tell the tutors; if needed pause the project in Supabase).
        Restore the most recent backup into a FRESH scratch project (README → Backups → How to restore),
        compare with LIVE, copy the missing rows back with a SELECT preview + the owner's yes first
        (never restore over LIVE; CLAUDE.md "Data warning"). Everything written after the backup is only
        in LIVE: list it before deciding. If the scratch project is clearly healthier and LIVE cannot be
        repaired, the last resort is to point the app at the scratch project (a change to config.js LIVE keys
        + PRODUCTION env): owner decision, not a quick fix.
```

---

## E. PRODUCTION ENVIRONMENT VALUES — Mon 7 Dec (names only: never type a value into chat, a file or GitHub)

Vercel only applies a changed variable to the **next** deployment, so setting them on Monday changes nothing until the 8 Dec deploy. `[OWNER]` unless marked.

Vercel → project **tutordeck** → Settings → Environment Variables → **Production** (and keep **Preview** pointing at DEV: `STRIPE_*`, `SUPABASE_*` are today shared with SANDBOX / DEV values: **split them**, so Preview keeps the DEV/sandbox value and Production gets its own):

| Variable | Production value is | Needed by |
|---|---|---|
| `SUPABASE_URL` | the LIVE project's URL | all `api/*` (no default on purpose: Production is inert without it; "Delete my account" answers 503 without it) |
| `SUPABASE_ANON_KEY` | LIVE publishable (anon) key | `api/billing.js` |
| `SUPABASE_SERVICE_ROLE_KEY` | the LIVE project's own service-role key (**not** the DEV one; never commit; rotate if it was ever pasted anywhere) | billing, webhook, delete-account, email, invites, crons |
| `STRIPE_SECRET_KEY` | live-mode secret key (`sk_live_…`) | billing, webhook, delete-account |
| `STRIPE_WEBHOOK_SECRET` | the signing secret of the **new LIVE** webhook endpoint (E2) | `api/stripe-webhook.js` |
| `CRON_SECRET` | 16+ random characters, new | `billing-cron`, `email-cron` (daily 16:30 and 01:00 UTC) |
| `BREVO_API_KEY` | the Brevo key used for production mail | invites, invoice emails (`docs/orchestrator/T7-owner-steps.md`, section E) |
| `BREVO_WEBHOOK_SECRET` | 16+ characters, same value entered in Brevo's webhook | `api/brevo-webhook.js` |
| `GOOGLE_CLIENT_ID`, `GOOGLE_CLIENT_SECRET`, `GCAL_TOKEN_KEY` | already set today for Calendar sync: **check they exist for Production** | `api/gcal*.js` |
| `EMAIL_LINK_ORIGIN` (optional) | `https://www.tutordeck.com.sg` once DNS works | invoice email links |
| `EMAIL_PLATFORM_DAILY_CAP` (optional) | a number ≤ 300 | email cap (default 250) |
| `INVITE_TEST_ALLOW` | **leave unset on Production** | Preview only |
| `BREVO_INVITE_TEMPLATE_ID` (optional) | template id | invites |

- [ ] `[ORCH]` Re-derive this list from the code before 7 Dec: `grep -oh "process\.env\.[A-Z0-9_]*" api/*.js | sort -u` and tell the owner about any name not in this table.
- [ ] `[OWNER]` Do not redeploy on Monday just to "test": the first Production deployment with these values is the 8 Dec ship.

### E1. Stripe live mode `[OWNER]` (a Stripe account for the company needs business details and a bank account; nothing here can be done by the orchestrator)
Details and click-paths: `docs/orchestrator/T30-stripe-steps.md` and `CLAUDE.md` → Current to-dos 6.
- [ ] Recreate the four products/prices in **live mode** with the **same lookup keys**: `solo_pro_monthly`, `solo_pro_yearly`, `centre_base_monthly`, `centre_student_monthly` (amounts from `T30-stripe-steps.md`; the per-student price must be the current one, never the old one). Prices are immutable in Stripe.
- [ ] Save a **customer portal configuration** in live mode (update card, invoice history, switch monthly/yearly with proration, cancel at period end). Without it `api/billing.js portal` fails.
- [ ] Decide GST: TutorDeck is not GST-registered; prices carry no GST; Stripe Tax stays off.
### E2. Stripe webhook (LIVE) `[OWNER]`
- [ ] New live-mode endpoint at the **production domain** (`https://www.tutordeck.com.sg/api/stripe-webhook`, or `https://tutordeck.vercel.app/api/stripe-webhook` until DNS is live) with these 6 events: `checkout.session.completed`, `customer.subscription.created`, `customer.subscription.updated`, `customer.subscription.deleted`, `invoice.paid`, `invoice.payment_failed`. Copy its signing secret into `STRIPE_WEBHOOK_SECRET` (Production only).
- [ ] The endpoint URL must contain **no protection-bypass token** (see E3).
### E3. Vercel `[OWNER]`
- [ ] **Vercel Pro before charging anyone** (Hobby is non-commercial). Pro also allows more than the 2 cron jobs; `api/credits-cron.js` is NOT in `vercel.json` for that reason: ask the orchestrator before adding it.
- [ ] **Revoke the "Protection Bypass for Automation" token** (Settings → Deployment Protection; note "Stripe sandbox webhook testing - REVOKE before going live") and delete or replace the sandbox webhook endpoint that carries it in its URL.
- [ ] Check `vercel.json` `git.deploymentEnabled`: only `main` and `dev` build (T39). Nothing to do.
### E4. Production domains `[BOTH]`
- [ ] `[ORCH]` `assets/js/config.js` → `PRODUCTION_HOSTS` today: `www.tutordeck.com.sg`, `tutordeck.com.sg`, `tutordeck.vercel.app` and the two other aliases of the production deployment. **Any other address that should show real data must be added to `PRODUCTION_HOSTS` and to `tests/config.test.js` before the ship**, or that address shows the "Test version" tab and cannot sign in. Run `node --test tests/config.test.js` and `node tests/env-hosts.check.js` on the ship PR.
- [ ] `[OWNER]` **DNS status for `tutordeck.com.sg`:** it returned NXDOMAIN on 2026-10-18. Check today: `nslookup www.tutordeck.com.sg`. If it is still not resolving: Vercel → Domains shows the records to add at the registrar (owner's account). Until it resolves, ship on `tutordeck.vercel.app` and keep the vercel.app URLs in Stripe, Google and Supabase settings.
- [ ] `[OWNER]` When DNS works, update three outside-the-repo settings: **Supabase LIVE → Authentication → URL Configuration** (Site URL + redirect URLs include the production domains), **Google Cloud → OAuth** (authorised origins/redirect, and the Branding links `/privacy`, `/terms` on the new domain; then submit for verification, the 100-user cap is still there), and the Stripe webhook URL.
- [ ] `[OWNER]` Supabase LIVE → Authentication: email templates and sender (T7 owner steps section D), bot check (Turnstile) setting is deliberately different from DEV: confirm sign-up works on the live site before the ship.

## F. THE SHIP — Tue 8 Dec, only on the owner's explicit word

- [ ] **F1 `[OWNER]`** Say, in writing, "ship". Without that word nothing below happens (CLAUDE.md working agreements).
- [ ] **F2 `[ORCH]`** Before opening the PR: LIVE already migrated (C1 answers on file from 6 Dec, re-run today), env values in place (E), `dev` still equals the frozen commit (or the owner has approved every difference), the DEV project has the same migrations (`b10_fix` last).
- [ ] **F3 `[ORCH]`** Open the PR `dev` → `main`. Check the repo's PR template. Do not push to `main`.
- [ ] **F4 `[ORCH]`** Start the checks manually (CI only runs on PRs into `main` and by hand): the `checks.yml` run on the PR, plus locally `node --test tests/*.test.js`, `bash tests/sql/run.sh`, the static checks and the smoke suite. All green, written in the board.
- [ ] **F5 `[OWNER]`** Read the PR summary; merge (or tell the orchestrator to). Vercel builds `main` and deploys production within about a minute.
- [ ] **F6 `[ORCH]`** Watch the Production deployment (Vercel → Deployments, or the MCP deployment/runtime-log tools): state Ready, no build error; runtime logs show no 500s.
- [ ] **F7 `[BOTH]` smoke test on the production address (not the preview):**
  - signed out: `/`, `/privacy`, `/terms`, `/login` open; no "Test version" tab; `https://www.tutordeck.com.sg/` (or vercel.app) shows live data after sign-in;
  - the owner signs in, opens Home, Students, Calendar, Ledger, Settings and the new pages the ship adds; an existing invoice opens;
  - `api` answers: a **POST with no sign-in** to `/api/delete-account` and to `/api/billing` must answer **401** `signed_out`, **never 503** `not_configured` (503 = a missing production variable: fix E, redeploy; a GET answers 405 either way, so it proves nothing); do **not** call delete-account with a real login;
  - a solo tutor with more than 5 students still adds students (grandfathered);
  - Supabase Postgres + API logs and Vercel runtime logs: quiet for 15 minutes; `client_errors` has nothing new.
- [ ] **F8 `[OWNER]`** Cron: the next 00:30 SGT run of `billing-cron` and 09:00 SGT run of `email-cron` answer 200 (Vercel → Logs → filter `/api/billing-cron`); with no centres they do nothing.
- [ ] **F9 ROLLBACK** if F6/F7 fail: Vercel → Deployments → previous Production deployment → **Promote to Production** (D4). The database stays migrated. Do not run the undo pack. Tell the orchestrator; fix forward on `dev`.
- [ ] **F10 `[ORCH]`** After the ship: README log entry, board closed out, `CLAUDE.md` updated ("LIVE: all migrations applied 2026-12-06"), and the pack files left in the repo (`docs/orchestrator/live-apply-pack.sql` must never be run again: its guard will refuse).

---

## R. Risks I see (in order of how much they worry me)

- **R1. The 1.8 MB paste.** Never tried in the Supabase SQL editor. A4 (paste on DEV, zero risk) proves it; fallback is `psql -f` against the Session pooler (see `live-apply-pack.md`). The editor may also time out on a long statement: A3 prints `statement_timeout`; the rehearsal pack takes 1–25 s locally, the network adds some.
- **R2. The real platform is not the shim.** The rehearsal ran on plain Postgres 16 with a Supabase-like shim. The dry run on a restored copy (A5) is the cure; do not skip it. If the dry run cannot be done, the single transaction and the undo pack are the safety net, not a substitute.
- **R3. 6–8 Dec: old code on the new database.** (a) A tutor who signs up in that window gets an organisation that is **not** grandfathered, so the database enforces the free limit of 5 students on them; the old page shows a raw database error on the 6th student, not the polite upgrade message. Low risk (few sign-ups); tell new sign-ups, or ship sooner. (b) **Do not delete accounts in that window**: the old production delete path is not the organisation-aware one (`org_delete_solo`, which arrives with `api/delete-account.js` at the ship); on the migrated database, deleting a tutor's rows by hand copies their data into the audit log (CLAUDE.md warns about exactly this). The rehearsal did not test the old delete path. (c) `billing-cron` and the Stripe webhook are not in the old production code, so nothing bills.
- **R4. The backup restore has never been drilled** (T35). Section D5 depends on it. Do the drill before 4 Dec.
- **R5. Undo after real use loses the organisation-era rows.** The undo pack keeps every business row, but removes organisations, settings, households and audit rows made since the night. It refuses if a centre or Stripe customer exists, so it cannot destroy a paying customer's data, but it can undo a tutor's changed settings. After the ship, code rollback (D4) replaces it.
- **R6. Everyone existing is grandfathered**, including dormant logins and any sign-up before the night. That is the owner's rule ("existing solo tutors unlimited") but worth one more look at the PREVIEW 2 number before saying yes #1.
- **R7. Env split.** Today `STRIPE_*` and `SUPABASE_SERVICE_ROLE_KEY` are shared by Production and Preview with sandbox/DEV values. If Production is left with them at the ship, billing would point at the sandbox and the service-role key would be the DEV one: the F7 check "503 vs 401" and a look at Vercel's env page catch it, but the split must be done on 7 Dec.
- **R8. Lock time.** `org_foundation` adds columns to the six business tables and rewrites `org_id` on every row inside one transaction; the app is blocked from those tables for the duration (about 25 s at 243,000 lessons locally). LIVE is far smaller. 03:00 SGT makes this a non-event.
