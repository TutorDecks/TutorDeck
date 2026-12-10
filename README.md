# TutorDeck

*(formerly the T-Leng Tuition Dashboard — TutorDeck Pte. Ltd., Singapore)*

A password-protected dashboard for running a private tutoring business: students,
weekly schedule, lessons, payments, PayNow invoices, WhatsApp reminders, exams and
per-student profiles. Static frontend on **Vercel**, real accounts + database
on **Supabase**. No build step — plain HTML/CSS/JS.

---

## What it does

- **Dashboard** — KPIs (pending, collected, projected, lessons this week), income
  chart, exam countdown.
- **Planner** — Mon–Sun grid of recurring weekly slots (time, subject, rate).
- **Ledger** — lessons paid/unpaid/scheduled, outstanding-by-student, total pending,
  projected income; log a week or a whole month from the schedule; edit / postpone /
  cancel / delete lessons; mark paid.
- **Students** — roster with add / edit / **merge** (de-dupe safely) / discontinue /
  remove, plus a per-student **Profile** page.
- **Profile** — one page per student: totals, full lesson history (editable),
  recurring slots, exams (editable), and lesson notes (topics / homework / plan).
- **Invoices** — PayNow QR invoices you can print, **save to the app**, or
  **send on WhatsApp** (image attached); a saved-invoices page.
- **WhatsApp reminders** — one-tap reminders with editable, placeholder-driven
  message templates.
- **Exams** — track assessments with type (WA1, SA2, Prelim, PSLE…) and a countdown.
- **Settings** — business name, PayNow ID, invoice prefix, message templates.

---

## Part 1 · One-time setup (~10 min)

### a. Supabase database
1. Create a free project at **supabase.com**.
2. Open **SQL Editor → New query** and run these files **in order** (paste contents, Run):
   1. `db/schema.sql`            — tables + row-level security (the foundation)
   2. `db/migration_paynow.sql`  — PayNow fields on your profile
   3. `db/migration_exam_type.sql` — assessment type on exams
   4. `db/migration_invoices.sql`  — saved invoices table
   5. `db/migration_messages.sql`  — WhatsApp message templates
   6. `db/migration_recipient.sql` — recipient (parent) name on students
   Each is safe to re-run. *(Going forward: any file under `db/…migration….sql` must
   be run once in the SQL editor before its feature works — a
   `column … does not exist` error always means a migration hasn't been run yet.)*
3. *(Optional)* `db/seed.sql` imports the original spreadsheet data. Run it **after**
   you've created your account (it assigns data to the first user).
4. **Sign-in emails:** for a single-user tool, the simplest path is
   **Authentication → Providers → Email → turn off "Confirm email"** so you can sign in
   instantly. (To send real confirmation/reset emails instead, set up custom SMTP —
   see "Email / SMTP" below.)

### b. Credentials
**Project Settings → API**, copy the **Project URL** and the **publishable (anon)** key
into `assets/js/config.js`. The publishable key is safe to commit — RLS protects the
data, not the secrecy of the key.

### c. Deploy on Vercel
The repo (**TutorDecks/TutorDeck** on GitHub) is connected to the Vercel project **tutordeck**.
No build step — Vercel serves the files as-is.
- **`main` → production:** https://tutordeck.vercel.app (custom domain
  **www.tutordeck.com.sg** being activated). Every merge to `main` deploys within ~1 min.
- **`dev` and feature branches → preview URLs** (see the PR / Vercel dashboard).
- GitHub Pages is no longer used — the old `github.io` URLs are dead. If you add the site URL
  anywhere (Supabase **Auth → URL Configuration** redirect URLs, email templates), use the Vercel
  / custom domain.

### d. Create your account
Open the site → **Create account** → you're in.

---

## Part 2 · After setup — getting your dashboard running

A fresh account starts empty (the dashboard shows zeros). Build it up in this order —
each step feeds the next:

1. **Settings** — enter your **business name**, **PayNow ID** (mobile or UEN) and
   **invoice prefix**. Optionally customise the **WhatsApp message templates**. Do this
   first so invoices and reminders work later.

2. **Students** — add everyone. For each: name, type (individual / pair / centre),
   level, **contact number** (needed for WhatsApp), and **message recipient** (the
   parent's name, if you message a parent rather than the student).

3. **Planner** — for each student, add their **recurring weekly slot(s)**: day,
   start/end time, subject and rate. This builds your repeating timetable.

4. **Ledger → Log the week or month** — press **"Log this week (dates)"** or
   **"Log this month"** to generate lessons from your slots (it skips anything already
   logged). Use **+ Add lesson** for one-offs and trials.

5. **Run the week** — as lessons happen, **mark paid** when money comes in, or
   **Postpone / edit** / **Cancel** as plans change. Finished lessons flip to
   "done / unpaid" automatically when you next open the Ledger or Dashboard, and pile up
   under **Outstanding by student**.

6. **Get paid** — on an outstanding balance: **Invoice** generates a PayNow QR (then
   **Save to app** and/or **Send on WhatsApp** with the invoice attached), or **Remind**
   sends a quick WhatsApp nudge. Saved invoices live on the **Invoices** page.

7. **Exams** — add assessments (with type, e.g. WA1 / PSLE) so the countdown surfaces
   them. You can also add/edit exams straight from a student's Profile.

8. **Profiles & notes** — open a student's **Profile** to see totals and history, edit
   their details/lessons/exams, and after each lesson jot **topics covered, homework,
   and a plan for next time** under Lesson notes.

9. **Dashboard** — once data exists it fills in on its own: pending, collected,
   projected, lessons this week, income chart and exam countdown.

> **Minimum to a working dashboard:** Students → Planner slots → "Log this week".
> Everything else layers on top.

---

## Everyday reference

- **Projected this month** = the sum of this month's ledger lessons (scheduled + done,
  paid + unpaid), excluding cancelled. Fill the month (step 4) to see the full figure.
- **De-duplicating students:** (Merge is hidden from the roster menu since v160 — see that entry) use **Merge** (moves lessons/slots/exams onto the kept
  student), never **Remove** — Remove deletes the student *and* their lessons.
- **Stopped lessons:** use **Discontinue** to hide a student from the slot/lesson
  pickers while keeping their history; Reactivate anytime.
- **WhatsApp templates** (Settings) understand these placeholders:
  `{name}` (recipient — parent if set, else student) · `{student}` · `{business}` ·
  `{amount}` · `{count}` · `{month}` · `{invoice}` · `{paynow}` · `{date}` · `{year}`.

---

## Updating the app (important for deploys)

- **Branch workflow:** `main` is production and **protected** (PR only, no direct pushes, no
  force-push). Work on a short-lived `feature/<short-name>` branch off `dev` → PR into `dev` →
  test on the preview URL → PR `dev` → `main`.
- **One live database:** previews and `dev` hit the **same Supabase DB as production**, with real
  student and payment data. Test with dummy students, and never bulk-modify data from a script.
- **Migrations first:** run any new `db/migration_*.sql` in the Supabase SQL editor **before**
  the code that needs it reaches any deployed branch (`dev` included), or pages error with
  `column … does not exist`.
- **Cache-busting:** every page links `assets/css/app.css?v=N` (and the JS with the same `?v=N`).
  After a change, run `bash bump-version.sh <N>` to bump it everywhere so browsers fetch fresh
  files. Check `main` first so two people don't ship the same number. The current version
  is marked at the top of `app.css` (e.g. `/* v9 */`); you can confirm the live file by
  opening `…/assets/css/app.css?v=N` and checking the first line.
- **Deploys vs. cache:** wait for the Vercel deployment to show **Ready**, then hard-refresh
  (or DevTools → Network → Disable cache) when iterating.
- **Email / SMTP (optional):** Supabase's built-in email is rate-limited (testing only).
  To send real confirmation/reset emails, set up **custom SMTP** (e.g. Brevo or Resend)
  under **Authentication → SMTP Settings**, then raise the limit under Rate Limits.

---

## Project structure

```
login.html              Sign in / create account (public)
index.html              Dashboard — KPIs, income chart, exam countdown
planner.html            Weekly Mon–Sun planner (recurring slots)
ledger.html             Lessons, payments, outstanding, projections, invoices
students.html           Roster (add / edit / merge / discontinue)
student.html            Per-student profile (history, slots, exams, notes)
exams.html              Exam tracker (with assessment type)
invoices.html           Saved invoices
settings.html           Business / PayNow / message templates

assets/css/app.css      House style (navy / gold / cream / teal); ?v= cache-bust
assets/js/
  config.js             Supabase URL + publishable key (the only credentials)
  supabase.js           Creates the Supabase client
  app.js                Shell, nav, auth guard, shared helpers
  dashboard.js planner.js ledger.js students.js student.js
  exams.js invoices.js settings.js
  paynow.js             PayNow / SGQR QR payload builder
  (qrlib.js)            Optional self-hosted QR library (if the CDN is ad-blocked)

db/
  schema.sql            Tables + row-level security
  migration_*.sql       Incremental schema additions (run in the SQL editor)
  seed.sql              Optional import of the original spreadsheet
  restore_*.sql         One-off recovery scripts
```

---

## Tech notes

- **Stack:** vanilla HTML/CSS/JS, Supabase (Postgres + Auth), Chart.js, a PayNow QR
  builder, and html2canvas (loaded on demand) for the WhatsApp invoice image.
- **Security:** every table is isolated by row-level security (`tutor_id = auth.uid()`),
  so the publishable key is safe in the repo. Never put service-role keys or SMTP
  passwords in any committed file — those belong only in the Supabase dashboard.
- **Multi-tutor ready:** the schema is keyed per tutor, so additional accounts each get
  their own isolated data.

---
## Backups

**What:** the whole live database, meaning every table in the `public` schema (students, lessons, slots, invoices,
exams, profiles …) plus the `auth` schema (user accounts and sign-in identities). Both the structure and the data.

**How often / where:** every night at 02:00 Singapore time (18:00 UTC), by the GitHub Actions workflow
`.github/workflows/db-backup.yml`. Each run uploads one file, `tutordeck-YYYY-MM-DD.dump.gpg`, as a workflow
**artifact**, kept for **30 days** (so there are always about 30 nightly copies). Find them under
**Actions → DB backup → a run → Artifacts**.

**Safety:**
- The dump is encrypted with AES-256 (`gpg --symmetric`) using the `BACKUP_PASSPHRASE` secret *before* it is uploaded.
  The plain dump only ever exists on the throwaway GitHub runner and is shredded there.
- Dumps are **never committed**: `.gitignore` blocks `*.dump` and `*.dump.gpg`.
- **This repo is public.** Anyone signed in to GitHub can download artifacts and read run logs. So the workflow prints
  nothing about the data (only file sizes and table names), and the artifact is useless without the passphrase.
  **Lose the passphrase = lose the backups.** Keep it in a password manager.
- A run fails (and GitHub emails the repo admins) if the secrets are missing, the URL isn't the Session pooler, the
  dump is under 20 KB, or the `students`, `lessons`, `recurring_slots`, `invoices` or `auth.users` data is missing.

**Not included (known gap, for later):** files in Supabase **Storage**, meaning payment-proof screenshots (`receipts`
bucket) and teaching materials. The database only stores their paths. Backing up Storage needs a separate job.

**Run it by hand:** GitHub → **Actions** tab → **DB backup** (left list) → **Run workflow** → **Run workflow**.
(The workflow has to be on `main` before the button, or the nightly schedule, appears.)

Note: GitHub pauses scheduled workflows in a repo with no commits for 60 days. Any push re-enables it, or press
"Enable workflow" on the Actions tab.

### How to restore

Never restore over the live project. Restore into a **fresh, empty Supabase project**, check it, and only then
decide what to do (point the app at it, or copy specific rows back).

1. **Download:** Actions → DB backup → pick the run → Artifacts → download. You get a zip; unzip it to get
   `tutordeck-YYYY-MM-DD.dump.gpg`.
2. **Decrypt** (asks for the passphrase):
   ```bash
   gpg --decrypt -o tutordeck.dump tutordeck-YYYY-MM-DD.dump.gpg
   ```
3. **Get a client of the same major version or newer** than the one in the backup run's log ("pg_dump (PostgreSQL) N…").
   On a Mac: `brew install postgresql@N`. Check with `pg_restore --version`.
4. **Create a fresh Supabase project.** Copy its **Session pooler** URI (Connect button) into a shell variable:
   ```bash
   NEW='postgresql://postgres.<new-ref>:<password>@aws-0-<region>.pooler.supabase.com:5432/postgres'
   ```
5. **Restore your tables, then the user accounts:**
   ```bash
   # tables, functions, RLS policies and rows in public
   # ("schema public already exists" is expected and harmless)
   pg_restore --no-owner --no-privileges --schema=public -d "$NEW" tutordeck.dump

   # user accounts: data only, because the new project already has its own auth tables
   pg_restore --no-owner --no-privileges --data-only --schema=auth \
     --table=users --table=identities -d "$NEW" tutordeck.dump
   ```
6. **Check:** in the new project's Table editor, count `students` / `lessons`, and look in Authentication → Users.
   Storage files (payment screenshots, materials) are not in the backup; see the gap above.

The encrypt → decrypt → restore steps were tested end-to-end on a local test database (2026-10-20). Do one real practice
restore into a throwaway Supabase project once the first backup exists, so we know it works against Supabase too.

## Raphael's updates

A running log of Raphael's changes, newest first.

- **2026-12-10 — PR #150 merged with dev (v380; branch `claude/std3-centre-sync`).** dev (owner revenue, v379) merged into the STD3 branch. Migration order is now … b14_fix → year_stream → std3_centre → owner_revenue (`tests/sql/run.sh`, CLAUDE.md, `tools/build-dev-pack.py`); the LIVE apply/undo packs and `tools/live-pack-expect.json` are rebuilt (rehearsal passes: 60 migrations, 58 tables, 484 functions). `centre-revenue.html` now loads `stream-core.js` before `app.js`, like every other page. Cache-buster v380. DEV: `std3_centre` fully applied on 2026-12-10 (post-check OK).
- **2026-12-10 — STD3: Year · Stream · Subject for tuition centres + dev now contains everything on main (v378; branch `claude/std3-centre-sync` off `dev`; migration `std3_centre`, the LAST link after `year_stream`; DEV pack `docs/orchestrator/dev-apply-pack-std3.sql`).** (1) **Sync.** `origin/main` (PR #146/#147 move-up + slots, #149 STD-2 solo screens v376) and `claude/solo-stream-look` (v377, one pill per subject) are merged in; `git merge-base --is-ancestor origin/main HEAD` holds. Conflicts were kept on both sides: centre-aware reads stay `TL.scope(...)` and inserts `TL.orgFields(...)` inside `TL.sg.run(...)`. **A real bug the merge exposed:** `app.js` (STD-2) needs `TDStream`, but the 14 centre / tutor / org pages never loaded `stream-core.js` (they do not exist on main), so `app.js` would have crashed on them; every page that loads `app.js` now loads `stream-core.js` first (a test checks it). (2) **Database chain.** `db/migration_year_stream.sql` (+ `_down`, already on DEV and LIVE) is brought in with its test, preview and pack tooling; the LIVE apply/undo packs are rebuilt (`python3 tools/build-live-pack.py`, rehearsal `bash tests/sql/live_rehearsal.sh` passes; 59 migrations, 58 tables, 483 functions). (3) **Centre screens** (decision D6): a centre setting **`classes.stream_mode`** = `standard` (default: the 12 chips) | `own` (`classes.own_streams`, a comma list of up to 30 names of 1-20 characters) | `off`, in Centre settings → Lessons, checked in `org_validate_settings` and in `assets/js/org-settings.js` (a test per value; `off` is enforced by the database: `STREAMS_OFF`). The weekly-slot form and the past-lesson form get an optional **Stream** (chips + a box for your own; tap again to clear); `staff_save_slot` has a new last parameter `p_stream` (null = keep, '' = clear). Every function that copies a slot or lesson keeps the stream (generate, add a student to a class, make-up, a tutor's own generate, a tutor's slot change from a day). Staff lists (`staff_slots`, `staff_timetable`, `staff_lessons`, `staff_pending_charges`) and the tutor functions (`tutor_my_schedule`, `tutor_my_slots`, and `tutor_my_lessons` with one new LAST plain-text column `stream`; no money column added, a test checks the names) return it; the lesson sheets list Year / Stream / Subject, rows read "Tutor · G2 · Maths", tutor pages read "Sec 2 · G2 · Maths". **What parents read:** a centre invoice line made from now on is "Maths G2 · Sec 2 · Mon 05 Jan, 4:00pm" and the WhatsApp reminder's `{subject}` blank is "Maths G2" (issued documents never change). The student form says **Year** instead of Level. The label and cleaning logic is NOT copied: `assets/js/centre-streams-core.js` reuses `assets/js/stream-core.js`. **Not done:** the import's optional `stream` column, the data export's dictionary, "By level" → "By year" wording on the tutor-pay rates screen (money screen, left alone), a stream a centre tutor can type on their own lessons. Tests: `node --test tests/*.test.js`, `bash tests/sql/run.sh` (new `tests/sql/std3_centre_test.sql`, undo proven), `tests/centre-slots.check.js` / `centre-past-lessons.check.js` / `tutor-page.check.js` at phone width, smoke. The migration is built by `python3 tools/build-std3-migration.py <db>` from the newest version of each function in a database with the chain applied (so no earlier rule is lost).
- **2026-12-10 — Owner revenue chart: a Revenue page for the centre owner only (v379; branch `claude/project-thread-anzr2f`).** **Run `db/migration_owner_revenue.sql` on DEV before this reaches `dev`** (one read-only function, `centre_owner_revenue(org, month)`; undo: `_down`); LIVE only when the bundle ships (it is in the rebuilt live pack, last link after `b14_fix`). The page `/centre-revenue` (More menu › Revenue, shown only to the centre's owner; staff, even with View revenue, get NOT_ALLOWED from the database and tutors NOT_FOUND) shows the chosen month's Invoiced (lesson + late-fee invoices by issue date, before GST, less credit notes; deposits are never revenue), Collected (money received that month, as `centre_revenue_totals`), Tutor pay (what tutors EARN for that month's lessons, worked out by the Tutor pay page's own calculation, plus monthly fixed amounts and bonuses/deductions), Outstanding (what families still owed at month end) and Margin (invoiced − tutor pay, with %). A chart of the last 12 months (invoiced bars, collected and tutor-pay lines; tap a month to open it) and a breakdown of that month's lessons by Subject, Year (the lesson's level, else the student's) or Tutor: lessons, billed (invoice lines before discounts and GST), tutor pay, margin. Lessons with no tutor pay yet (no rate, waiting for a charge or invoice) count 0 and the page says how many. Tests: `tests/sql/owner_revenue_test.sql` (every figure, breakdown, permissions, undo), `tests/centre-revenue-core.test.js`, smoke page `centre-revenue` (stub data).
- **2026-12-04 — STD1: Year · Stream · Subject, bundle 1 = the database only (branch `claude/std1-stream-db` off `dev` (v371), no PR, no app screen, no JS/CSS change so no cache-buster bump, nothing applied to DEV or LIVE; new migration `year_stream`, the LAST link after `b14_fix`).** Design: `docs/orchestrator/YEAR-STREAM-SUBJECT-DESIGN.md` (+ mock `std0-mocks/`), owner's decisions D1-D10 of 2026-12-04. `db/migration_year_stream.sql` (undo `_down`) adds a nullable `stream` column (1-20 characters, never empty) on `recurring_slots` and `lessons`; the split function `std_split_class()` (11 rule labels: the stream codes G1-3, H1-3, SL, HL are moved out of the subject / level box, the words Core / Extended / Foundation / Standard only when the LEVEL box is exactly that word, D4); and `std_backfill_streams(dry)`, which moves them, **copying every changed row's old subject + level into `lessons_stream_backup` / `recurring_slots_stream_backup` first** (no policy, no grant: nobody reads them through the API). Rows with several subjects (`A-Math G3 + Physics G2`, D8), a code only (`G2`), conflicting codes, or a word inside a subject (`Standard Maths`) stay **exactly as typed**. Safe to run twice (a row that has a stream is skipped; run it again on shipping day for rows the old screens wrote in between). The undo restores the old text from the backup, and folds the stream into the level box for rows edited since. It touches only those two tables (no money, policy, trigger or organisation table), so it also runs on LIVE **alone, before the big go-live** (D10): the LIVE pack carries it as its last link and its object counts allow for it already being there. Read-only preview for LIVE: `docs/orchestrator/std-live-preview.sql`; DEV pack: `docs/orchestrator/dev-apply-pack-std1.sql` (+ `.md`); both generated by `tools/build-dev-pack-std1.py`. Tests: `tests/sql/year_stream_test.sql` (59 invented cases over 11 rules, both tables, twice, undo, undo twice, solo isolation, centre tutors still have no table access, `tutor_my_*` unchanged), `tests/std-stream.test.js`, the rehearsal (`tests/sql/live_rehearsal.sh`) now also runs "year_stream alone first, then the pack".
- **2026-12-04 — BUNDLE 15b (T61b): smoke fix + main merged again (v375; branch `claude/bundle-15b` off `claude/bundle-15`, no database change).** The manual CI run on bundle 15 failed only in `smoke`: "pages use different ?v= numbers: v373 in …, v372 in ledger.html, planner.html" (the last bundle 15 commit restored dev's `ledger.html` and `planner.html` with their old v372 after the renumbering). Fixed by renumbering every page. `origin/main` (PR #146 "Move up a year", v374: `year-ladder.js`, `students.js`, `students.html`) is merged in with both sides kept (dev's script lists + `year-ladder.js` on the Students page); one renumbering (375) and a regenerated `dark.css`.
- **2026-12-04 — SOLO: several subjects now look like one subject (v377; branch `claude/solo-stream-look` off `main`; no migration, display only).** Owner feedback: a student with more than one subject showed the streams differently from a one-subject student. New `TDStream.classHtml(row, student, opts)` in `assets/js/stream-core.js` (`TL.streams.classHtml`) is the ONE builder for every place that shows a class: each subject is followed by its OWN stream pill (`.cls-pill`, same element and style as before), the year follows once in grey (`.cls-yr`; short `S2` on a phone), and a subject + its pill never split across lines (`.cls-one`, wraps between subjects). Switched to it: Calendar week/day tile, popover and (retired) agenda, Planner tile, student profile (lesson table, weekly slot lines, notes headings), Ledger unpaid list, records table (Subject column = names with a grey comma + year once, Stream column = the pills in the same order, `—` for a subject with none) and the lesson detail sheet. Data encoding unchanged (`A-Math G3 + Physics G2`), invoice line (`Maths G2 · Sec 2`, `A-Math G2, E-Math G3 · Sec 4`) and Google Calendar text unchanged. Students list and Move-up preview show only the student's year, so nothing to change there. Tests: 10 new cases in `tests/solo-stream.test.js` (labels long/short/phone for 1 and 2+ subjects, markup, old rows, escaping, invoice/gcal untouched); browser check `node tests/stream-look.check.js [screenshot-dir]` (one-subject vs two-subject student, 390 + 1100 px, light + dark: identical pill style, each pill beside its subject, year once, no sideways scroll).
- **2026-12-04 — SOLO: Year · Stream · Subject as three real fields (v376; branch `claude/std2-solo-screens` off `main`; works BEFORE and AFTER `db/migration_year_stream.sql`, which ships separately, on LIVE first, alone).** Owner decisions D1-D9 of the STD0 design. **Year** = the student's school year (`students.level`, label "Year"; a slot/lesson may keep a frozen copy in its own `level`), **Stream** = new `stream` text column on `recurring_slots` and `lessons` (chips G1 G2 G3 SL HL H1 H2 H3 Core Extended Foundation Standard, the tutor's own words via "+ my own" saved with `TL.store` key `streams`, max 20 characters), **Subject** = the name only. Planner slot form, Ledger add/edit lesson, Calendar add lesson and the student's edit-lesson sheet show Year, then Subject | Stream (a one-subject lesson keeps the two-input row of the phone hotfix; several subjects keep today's text `A-Math G3 + Physics G2` with a stream picker per subject, D8). Every place that creates lessons (planner slot → generated lessons, Ledger "log week/month/range", Calendar "log lesson(s)", Ledger and Calendar add lesson) copies subject, stream and level; a new lesson from a slot with no year takes the student's year (D2). Display: Calendar tile = subject + stream pill + grey year on desktop, `S2 · G2 · Maths` on a phone (year dropped first when too long, the stream stays; D3), Planner tile, student profile (header = Year only, slot line `Maths G2`, lesson list), Ledger records (Subject | Stream columns, Year and Stream filters, CSV adds Stream and Year), Dashboard income grouped by Subject · Stream, Google Calendar title `name · Maths G2` with `Year:` / `Stream:` lines in the description (**side effect: the sync compares text, so each future Google event is re-pushed once**), invoice line built from the fields: `Maths G2 · Sec 2`, `A-Math G2, E-Math G3 · Sec 4` (D1). **`assets/js/stream-core.js`** (pure, `tests/solo-stream.test.js`) builds every label (long / short / phone) and reads OLD rows (stream still inside `level` or `subject`: "G2", "Sec 4 G3", "Maths G2", "Physics (SL)") exactly like migrated ones, never showing a stream twice; words like Core/Standard inside a subject stay as typed (D4). **The `stream` column may not exist yet:** (1) a page writes `stream` only when it is non-empty (or null to clear one that was stored), (2) every select that names it goes through `TL.sg.run(build)`, which retries once without the column when PostgREST says `42703 column … stream does not exist` or `PGRST204 Could not find the 'stream' column`, (3) a write that still carries a stream is retried once with the stream folded back into `level` ("Sec 2 G2", the old shape, readable by every old and new screen), (4) the miss is remembered for ten minutes (`TL.store` key `nostream`), so it costs one failed request, and api/gcal.js does the same for its lessons query. Tests: `node --test tests/*.test.js`; browser checks (need `python3 tests/server.py 8765`): `node tests/solo-stream.check.js` (390 px light + dark and 1100 px; simulates a database WITHOUT and WITH the column), `FIELDS_ONLY=1 node tests/solo-phone.check.js`, `node tests/moveup.check.js` ("Move up a year" still writes only `level`, stream untouched). Not done: Materials chips, exam stream (D5: none), centre screens, import/export.
- **2026-12-04 — SOLO: "Move up a year" also moves the student's weekly slots (v375; branch `claude/solo-moveup-slots` off `main`, no database change).** When a student is moved up, their ACTIVE `recurring_slots` whose `level` is exactly the student's old level text get the new level text, so future "not logged" Calendar/Planner blocks and lessons generated from the slot afterwards carry the new year. Runs only after that student's own update succeeded, as one scoped, level-only write (`student_id` + old `level` + `active = true`); a failure is reported in the same "Saved N. Couldn't update: …" line. Slots with any other level (e.g. just "G3", which is the normal case since a slot's level is a subject level), existing lessons, invoices and inactive slots are never touched. The preview now says "N weekly slots follow to the new year" (counted from a read-only fetch of active slots when the sheet opens). Also: a student update that matches no row (level edited elsewhere meanwhile) is reported instead of counted as done. Tests: `node tests/moveup.check.js` extended (nothing written before confirm; slot writes level-only, scoped, only matching students).
- **2026-12-04 — SOLO: "Move up a year" on the Students page (v374; branch `claude/solo-moveup` off `main`, no database change).** Manual and opt-in, nothing happens on 1 January. Students → **Move up a year** (quiet button next to Add student): pick a date (today or earlier), tick all or some students, read the preview (name, from, to), press the one confirm button. `assets/js/year-ladder.js` (pure, `tests/year-ladder.test.js`) reads the year from the free-text `students.level` (P5, Pri 5, Primary 5, Sec2, Secondary 2, S2, J1, JC 1 …), changes only that digit and keeps the tutor's spelling and stream words ("Sec 2 G3" → "Sec 3 G3"). Pri 6, Sec 4, Sec 5 and JC 2 (top of range) and levels it can't read are listed but not moved, each with Leave / Repeat year / Mark finished. Confirm writes only `students.level` (and `students.end_date` = the chosen date for Mark finished); lessons, invoices and `recurring_slots` are untouched. The date is limited to today or earlier because a level has no start date column; it is only the last lesson day for finished students. Calendar/Planner blocks and lessons generated from a weekly slot keep the slot's own level (usually a subject level like G3); invoices and the profile show the student's new year. Tests: `node --test tests/year-ladder.test.js`, browser check `node tests/moveup.check.js` (needs `python3 tests/server.py 8765`).
- **2026-12-04 — SOLO-HOTFIX: three phone bugs of solo tutors (v371; branch `claude/solo-phone-hotfix` off `main`, no database change).** Same three fixes as `claude/solo-phone-fixes`, nothing else: (1) the Calendar lesson pop-over no longer closes when the phone keyboard resizes the window (cancel + compensation was lost); (2) one subject shows the subject + level row on Planner, Ledger, Calendar "Add lesson" and the student's Edit lesson form; (3) subject and G-level suggestions are tappable chips instead of a native datalist. Tests: `tests/solo-phone.test.js`, `tests/solo-phone.check.js`.
- **2026-11-30 — Postal-code lookup works again (hotfix to live, v370).** OneMap now refuses address searches without a sign-in token, so the magnifier in a student's Location field said nothing was found for every postal code. The browser no longer calls OneMap directly: it asks our own server at `/api/postal?code=…` (signed-in TutorDeck users only), and the server signs in to OneMap with `ONEMAP_EMAIL` + `ONEMAP_PASSWORD` (Vercel, Production and Preview, set 2026-11-30), keeps the 3-day token in memory and renews it before it runs out. `/api/postal` is not a function of its own: `vercel.json` rewrites it to `api/gcal.js?a=postal`, which hands it to `api/_postal-run.js` (same code as `feature/postal-lookup-token` on dev, so the two merge cleanly; dev has 12 functions, the Hobby limit). If the lookup fails, the message now says to type the address instead of claiming the code doesn't exist. Tests: `tests/postal-api.test.js` (9).
- **2026-12-04 — BUNDLE 15 (T61): production hotfixes brought onto dev without conflicts later (v373; branch `claude/bundle-15` off `dev` (bundle 14), no PR, no database change).** `origin/main` is merged in (it is now an ancestor of this branch, so the later `dev` → `main` PR has nothing to resolve) and `claude/solo-phone-fixes` is merged on top. Where main's phone hotfix (v371) and the dev copy (v372) overlap, only the dev version is kept, so nothing is applied twice; main's postal-code hotfix is kept as is. One `?v=` renumbering (373) and a regenerated `dark.css`.
- **2026-11-30 — Postal-code lookup works again (hotfix, brought from `main` v370 into dev).** OneMap now refuses address searches without a sign-in token, so the magnifier in the Location field goes through our own server (`/api/postal`, rewritten to `/api/gcal?a=postal`, token kept on the server, signed-in users only, rate-limited). Unit test `tests/postal-api.test.js`.
- **2026-12-04 — Solo phone fixes (dev version, v372, merged here).** Cancelling with compensation closes the pop-up, one-subject Level box, subject suggestions on Android. Tests `tests/solo-phone.test.js`, `node tests/solo-phone.check.js`.
- **2026-12-04 — SOLO-FIX: three phone bugs of solo tutors (v372; branch `claude/solo-phone-fixes` off `dev`, no database change).** (1) **Cancelling a lesson on the Calendar and typing a compensation lost everything.** Cause: `calendar.js` closed the lesson pop-over on every window `resize`, and Chrome on Android resizes the window when the keyboard opens, so the cancel form vanished before Save. Now a resize with a focused field inside the pop-over keeps it open (and re-places it); a resize with nothing focused (rotation) still closes it. The compensation rules are untouched (cancelled lesson = its compensation, empty = none). The Ledger and student-profile cancel forms were already fine (no resize handler); checked with the keyboard simulated. (2) **One subject now shows the same two fields as several**: `TL.subjectPicker` puts the subject and its level (G1, G2, G3, HL, SL) side by side in one row on Planner, Ledger, Calendar "Add lesson" and the student's "Edit lesson" form (which gained a level box and saves subject + level together, like the others). The level used to hide under "More details" (on the Calendar it was a year-level box). Old rows with only a subject (no level), or a year such as "Sec 3", load and save unchanged; the invoice still takes the subject from the billed lessons and the level from the lesson/profile. (3) **The subject drop-down did not open by tap**: a native `<datalist>` cannot be opened by tapping on Android Chrome. The lists are now tappable chips under the row (suggestions from the tutor's own subjects, plus G1 G2 G3 HL SL; tapping the G-level of a level like "Sec 3" gives "Sec 3 G2"); typing any subject still works. Tests: `tests/solo-phone.test.js`, `tests/solo-phone.check.js` (412 and 390 px, touch, Chrome Android user agent, keyboard = shorter window, dark mode, no sideways scroll; fails on the old code, passes now). `dark.css` regenerated. **Production (`main`) has all three defects** (same code); a hotfix would be a branch off `main` with these three files' changes, PR only on the owner's word.
- **2026-11-30 — B14-FIX: the seven findings of the bundle 13 test (T60) (v371; branch `claude/b14-fix` off `dev` (bundle 13, v369), no PR, nothing applied to DEV or LIVE; v370 is already on `main` (postal-code hotfix); new migration `b14_fix`, the LAST link after `b13_fix`, functions only, DEV pack `docs/orchestrator/dev-apply-pack-b14.sql`).** (1) **Request cards** on centre Home: "Now every Friday 4:00 pm" first, then "Change the weekly slot to every Saturday …". (2) **Which lessons stay**, by ONE definition (new helper `tutor_slot_kept`, used by `tutor_slot_change_do` and `tutor_slot_stop_do`): a CHANGE moves the tutor's own lessons of that slot from the change day that have not started and that nobody has marked, paid, invoiced or cancelled (and whose new day is not before the change day); a STOP cancels the same set, with no charge; EVERY other lesson of the old slot from that day STAYS, whatever its status, is counted in the toast and named with a reason: cancelled, marked, paid, invoiced, already started, another tutor's, or "not moved" (its new day would fall before the change day). A cancelled lesson used to be left out of the count (the tester saw "2 moved" and nothing about it); now "1 lesson stays as it is: Tue 8 Dec 4:00 pm, cancelled." The database answer also carries `kept_why` (a count per reason). Provable without the UI: `tests/sql/b14_fix_test.sql` builds one lesson of every kind. (3) **Billing contacts** from the Families card ("Billing contacts…", staff with manage-students or the owner; new `family_set_billing_contacts`, audited with ids and counts only): the SAME `guardians.billing_contact` flag the Email tab (`email_set_billing_contacts`, which needs the invoicing permission instead) and WhatsApp read, so the merge confirmation's billing-contact line is reachable. (4) **Hourly / daily cap**: no bug found; new SQL proof from a CLEAN hour, in test mode and for real: cap 1 sends one and holds the second (also while the first is still being sent), "sent today" counts test sends, raising the cap releases the held one. (5) **Deposits tab**: a discarded deposit draft names the student's CURRENT family and says it will be raised again under it ("… raised again in the next Invoice run, under Aw Family (was Dee Family)"; `centre_deposit_status` adds `was_household_name`). (6) **Merged-away families** are no longer offered in "Merge with another family…" / Move (pickers list live families only) and the database refuses one in words (`MERGED_AWAY`, in `family_must_exist`: merge, move, split, credit move, billing contacts); opening one read-only still works. (7) **Statements**: the choose-invoices sheet is titled "Which family paid?" whenever the amount fits invoices of more than one family (an open invoice with exactly that balance, or the invoices already suggested), otherwise "Choose the invoice(s) this pays"; search by family or number is unchanged (`SC.pickTitle`). Tests: `tests/sql/b14_fix_test.sql` (last link of `tests/sql/run.sh`), unit tests in `statement-core`, `tutor-edit-core`, `families-core`, `centre-deposits-core`, `dev-pack`, browser checks extended in `centre-home`, `families` and `centre-statements` (desktop, 390px, light and dark).
- **2026-11-30 — B13-FIX: the findings of the bundle 12 test (T59) (v369; branch `claude/b13-fix` off `dev` (bundle 12, v368), no PR, nothing applied to DEV or LIVE; new migration `b13_fix`, the LAST link after `family_tools`, DEV pack `docs/orchestrator/dev-apply-pack-b13.sql`).** (1) **Money:** moving a student to another family (and splitting, merging, splitting back) now cancels the student's refundable-DEPOSIT draft too, not only the lesson drafts (`family_stale_drafts`); the confirmation counts them; the next invoice run and the Deposits tab raise the deposit again under the new family with the same frozen amount; issued invoices, payments, credit and deposits already recorded stay as they are. New guard `centre_invoice_family_guard`: a lesson or deposit invoice can't be ISSUED to a family with no students, nor to a family that no longer holds its student (so "Approve all" can never invoice an empty family); credit notes, late fees and opening invoices are exempt on purpose, because they correct or follow documents that already exist and may belong to a family nobody is left in. The migration also voids drafts an earlier move left behind (same reason text). (2) Request cards: `slot_weekday` = the slot's CURRENT day: "Now every Tuesday 4:00 pm – 5:00 pm", then "Change the weekly slot to every Thursday …". (3) "Check templates with Meta": in test mode the server asks nothing of Meta and the screen says "Test mode: nothing is checked with Meta."; with a token Meta rejects it says so in words (invalid token / Meta's error number / no answer). (4) WhatsApp connection: only the OWNER gets the phone number id, business account id, webhook key and "ends …" hints (`wa_connection_get`); staff see connected yes/no and "Only the centre owner can see or change the WhatsApp connection." (5) "Send now" is always there (it plans due reminders first); queued rows say "queued by"; a test send's log row shows its fake message id ("test message wamid.…"). (6) Test-mode sends now count towards the hourly and daily caps and "sent today" (`wa_claim`, `wa_status`), so caps can be tried on DEV (a test send uses up the same room a real one would). (7) Merge: the confirmation names the billing contacts that move; the merged family's card counts the absorbed family's unpaid invoices; "Split back…" is only offered while it is still possible (`family_merge_undo_blocked`, same rules as the undo itself); a family merged away is listed as "Merged into X" (read only, opens the survivor). (8) Family card: "Family credit S$40.00 (S$0.00 free: S$40.00 reserved by an approved refund)". (9) Statements: "Which family paid?" never offers an invoice with nothing left to pay. (10) A declined request shows the staff's reason in the tutor's My requests LIST. (11) The Families button badge reads "1 possible match". (12) A weekly-slot change or stop says WHICH lessons stay: "1 lesson stays as it is: Mon 8 Dec 4:00 pm, already marked." Tests: `tests/sql/b13_fix_test.sql` (last link of `tests/sql/run.sh`), unit tests in the matching `tests/*.test.js`, browser checks extended in `tests/centre-whatsapp.check.js`, `tests/families.check.js` and `tests/tutor-schedule.check.js` (desktop, 390px, dark).
- **2026-11-30 — BUNDLE 12 (T58): WhatsApp, tutors change their own weekly slots, a tutor leaves a centre, family tools merged into one branch (v368; branch `claude/bundle-12` off `dev` (bundles 7-11, v366), no PR, nothing applied to DEV or LIVE).** The four branches below are merged with all intents kept. **Database:** four new migrations after `b10_fix`, in this order: `whatsapp` → `tutor_edit_slots` → `leave_centre` → `family_tools`. `org_validate_settings(jsonb)` (three of them) and `org_export_catalog()` (three of them) were each written against `b10_fix`, so each later file now carries the earlier ones' rules and entries and each `_down` hands the previous link back; `tests/sql/bundle12_chain_test.sql` proves it after every link (every setting of every link refused when bad, every export entry present or excluded with a reason). The four separate DEV packs are replaced by ONE: `docs/orchestrator/dev-apply-pack-b12.sql` (+ `.md`, built by `tools/build-dev-pack-b12.py`; four parts in chain order, pre-check, safety stop, a post-check with 37 items whose markers live in the functions they name; `tests/sql/dev_pack_b12_test.sh` applies it twice on a throwaway chain and shows the post-check fails before it). Also: the JS export catalogue lists `tutor_leaves` (+ dictionary), run.sh pins `PGTZ=Asia/Singapore` (the test-only commit of the go-live branch; the clock-from-UTC tests pin their session to UTC, the weekly-slot test too), `v368`, the seven new unit-test files are listed in `checks.yml`. The go-live branch (PR #139) landed on `dev` meanwhile and is merged in: the LIVE pack and undo pack are rebuilt with the four migrations (55 migrations, 56 tables, 473 functions; rehearsal green). Test list: `docs/orchestrator/BUNDLE-12-TEST-LIST.md`.
- **2026-11-30 — T41: WhatsApp to families and staff, through each centre's OWN WhatsApp Business account (v367; branch `claude/t41-whatsapp`; new migration `whatsapp`, LAST link, NOT applied to DEV or LIVE).** Official Meta Cloud API; the centre enters its own phone number id, business account id, access token, app secret and verify token (Money > WhatsApp; owner only). Secrets are write-only: encrypted by the server (AES-256-GCM, key in `WHATSAPP_SECRET_KEY`), stored as ciphertext in `wa_secrets` (no policy, no browser grant), shown only as "saved, ends ...1234", audited masked, excluded from the data export. Six messages, each its own setting and OFF by default (Settings > Invoicing > WhatsApp): lesson reminder, invoice, overdue reminder, receipt, cancellation notice, and a staff alert (tutor moved / cancelled / added a lesson, never money). Per-guardian consent (who/when, default none, a STOP reply clears it, a new number clears it), approved templates only (an unapproved one HOLDS the message), quiet hours, daily/hourly caps, retries 15 min / 1 h / 6 h, masked numbers, append-only log, previews only message `WHATSAPP_TEST_ALLOW` numbers, a built-in fake provider and a test mode. One serverless function (`api/whatsapp.js`; Hobby's 12-function limit) with rewrites `/api/whatsapp-webhook|cron|send`; the job rides the existing email cron. Guide: `docs/orchestrator/WHATSAPP-CENTRE-SETUP.md`; DEV pack `docs/orchestrator/dev-apply-pack-whatsapp.sql`. Tests: `tests/sql/whatsapp_test.sql`, `tests/whatsapp-*.test.js`, `tests/centre-whatsapp.check.js`.
- **2026-11-29 — FAMILY TOOLS in Students (v367; branch `claude/t-family-tools`, no PR; one migration, `migration_family_tools`, DEV pack only).** Staff with the manage-students permission (and the owner) can now **add a student to an existing family, move a student to another family, merge two families, split a family, split a merge back, and move family credit** between families, from a new **Families** button on the centre Students page and from a family chip + "Move to another family…" on each student's sheet. The phone-number grouping stays as a *suggestion*: "Possibly the same family" shows families that share a parent's phone (last three digits only) with "Review and merge" / "Not the same"; nothing is ever merged automatically. **Rules (owner, 2026-11-29):** a move changes only `students.household_id` (plus the single-contact copy on the student); issued invoices, payments, credit notes, refunds and deposit rows keep the family they were made with (the migration never writes to them; a test fingerprints them before and after); the two families' **draft** lesson invoices are voided with the reason "Family changed: run the invoice run again" so no stale draft is issued and the next run makes new ones. A **merge** needs a reason, lists everything that moves on a confirmation screen (students, guardians with their billing-contact flags, credit, deposits, unpaid invoices, drafts), moves the absorbed family's credit with two ledger rows of a new kind `family_transfer`, keeps the absorbed family row (marked `merged_into`, because money documents point at it) and can be **split back** as a new action while nothing was invoiced, paid or changed for the survivor afterwards. Deposits stay recorded per student with the family that paid as a snapshot; a deposit transfer between families is NOT built. Empty families with no money rows are cleaned up (the foreign keys decide; one delete, by id). Every action writes one audit row with ids and counts only (no names, phones, emails or typed reasons) and one `family_events` row (append-only, with the reason, shown in the family's history); the generic row copy of students / guardians / households is paused for these writes because it would hold raw phone numbers. Tutors, parents, solo organisations and strangers get `NOT_FOUND`; staff without manage_students `NOT_ALLOWED`; moving credit also needs the owner or record_payments. Solo tutors' simple household and its automatic grouping are untouched. New: `db/migration_family_tools.sql` (+ `_down`), `tests/sql/family_tools_test.sql` (last link of `tests/sql/run.sh`), `assets/js/families-core.js` (+ `tests/families-core.test.js`), `assets/js/families.js`, `tests/families.check.js` (browser: desktop, 390px phone, dark), DEV pack `docs/orchestrator/dev-apply-pack-family-tools.sql` (+ `.md`, built by `tools/build-dev-pack-family-tools.py`). Replaces one function: `org_export_catalog()` (adds `family_events`, `merged_into`; `family_hint_dismissals` excluded with a reason).
- **2026-11-29 — T24c.5: a tutor leaves a centre (v367; branch `claude/t245-leave-centre`, new migration `leave_centre`, nothing applied to DEV or LIVE).** Owner's decisions of 2026-11-29. **Who:** only the centre owner, or staff with Manage tutors, can end a tutor's membership (People tab → "End membership"); a tutor can only ASK (Settings → "Ask to leave", a request the owner confirms with a last day or declines). **When:** a chosen last day (today or later); the tutor works until then and access ends the day after (the membership flips to the new status `ended` on the first check after midnight in the centre's timezone: the daily billing job, the People list, the Timetable and the tutor's own page all run it, so there is no new cron; production is exact to the 00:30 SGT job). **Lessons:** lessons after the last day that the tutor teaches (not cancelled, not marked) become UNASSIGNED the moment the end is scheduled: never deleted, never cancelled, money untouched; they appear under "Needs a tutor" on the Timetable and in the People tab, and lessons generated later for that tutor after the last day come out unassigned; weekly slots keep existing with the tutor taken off at the flip; the student's assigned-tutor link ends on the last day (kept as history). **Records:** everything in the past stays at the centre under the tutor's name (lessons, attendance, pay history, notes). The dialog lists the pay still owed or held (amounts only for someone who may see pay) and the centre decides what happens: new centre settings `tutors.leave_requires_pay_settled` (`warn` = tick "I know", default; `block` = not until settled) and `tutors.leave_min_notice_days` (0-365, default 0; a shorter notice needs a typed reason); both validated in SQL, in the form (Centre settings → Tutors and lessons) and by `tests/org-settings.test.js`. Nothing is paid or deleted automatically. **The tutor** keeps their login, solo account and own students; the centre drops out of their organisation switcher and `TL.detectRole` no longer counts them as a centre tutor; for 12 months after the last day Settings links to "Pay at a centre you left" (`/past-pay`, read-only, only their own pay figures, the centre's `tutors_see_own_pay` setting decides). Leaving one centre never touches another membership or the solo account. **Coming back:** the owner invites the same email again and `org_invite` sets the SAME membership active (same tutor identity, no duplicate). **Audit:** every step is in `tutor_leaves` (audit copy with free text redacted); People shows "Leaves on 14 Dec" / "Left on 14 Dec" / "Asked to leave on 20 Dec". Database: `db/migration_leave_centre.sql` (+ `_down`; LAST link, after `b10_fix`), `tests/sql/leave_centre_test.sql` (146 checks incl. an ended tutor has zero table and function access, past lessons keep their tutor, two-centre tutors unaffected, every setting value, no money field moves), DEV pack `docs/orchestrator/dev-apply-pack-leave-centre.sql` + `.md`. Replaces `org_validate_settings(jsonb)`, `org_invite` and `org_export_catalog()` (cumulative copies). Screens: 390 px, light and dark (`tests/leave-centre.check.js`); pure logic `assets/js/leave-centre-core.js` (`tests/leave-centre-core.test.js`). `dark.css` regenerated.
- **2026-11-29 — T6.5: a tutor changes or stops their own weekly slot from a day, with notice; tutors may tap to contact parents (v367; branch `claude/t65-tutor-edit-slots` off `dev` (bundles 7-11), no PR, nothing applied to DEV or LIVE).** New migration `tutor_edit_slots` (the LAST link after `b10_fix`, undo `_down`, DEV pack `docs/orchestrator/dev-apply-pack-tutor-edit-slots.sql`). **What a tutor can do** (centre option `lessons.timetable_editing` = Tutors may change their own lessons, or Tutors ask; the existing switch "may add, change or stop their own weekly slots" must be on): on a weekly slot THEY teach, for a student assigned to them (never a colleague's slot or a group class), change the day, start time or length, or stop it, always FROM A DAY. `tutor_slot_change` stops the old slot on that day and starts a copy on it (student, tutor, subject and rate copied: the tutor never sees or types a price); the slot's coming lessons that nobody has marked, paid or invoiced move to the new day and time in the same week (notes and links kept; a longer or shorter lesson is re-priced from the student's own rate); past, marked, paid, invoiced, cancelled and already-started lessons are never touched; a move onto a holiday or a clash refuses the whole change. `tutor_slot_stop` cancels the untouched coming lessons with no charge. **Notice is a centre setting** (new, Settings > Tutors and lessons, shown when tutors may change weekly slots): `tutor_edit.change_notice_days` (default 7), `tutor_edit.stop_notice_days` (default 14, never below the change notice) and `tutor_edit.inside_notice` = request (default: a closer day becomes a request staff approve in the existing request list, and is applied on approval without the notice, every other rule re-checked) or refuse (refused in plain words with the earliest day). Staff are told in the existing Tutor changes list (the new slot and each moved or cancelled lesson); the family is not messaged. The old `tutor_save_slot` (change) and `tutor_stop_slot` now follow the same rules from the earliest allowed day. **Parents' numbers:** new centre setting `tutors.may_contact_parents` (off | tap_to_contact). It EXTENDS the older `lessons.tutors_see_parent_contact` (unchanged: on = the number for that tutor's lessons, as before, with a call link): tap_to_contact also shows the number, plus WhatsApp and Call buttons, but only on a tutor's own lesson of a student assigned to that tutor (a tutor covering someone else's student gets nothing); `tutor_my_schedule` and `tutor_my_lessons` return `parent_contact_tap`. New `assets/js/tutor-edit-core.js` (pure logic, 10 unit tests), the slot sheet asks "Starting from" and says the notice in words, split slots show "From <day>" / "Until <day>". Tests: `tests/sql/tutor_edit_slots_test.sql` (160 checks: every value of every setting, every refusal, locked lessons, the request path, the generator, the contact matrix, no money, undo), `tests/tutor-edit-core.test.js`, `tests/org-settings.test.js`, and the browser check `tests/tutor-schedule.check.js` (390px, light and dark). Money, deposits and invoices are not changed.
- **2026-11-29 — B11-POLISH: reason dialogs stay open; the Timetable says why "Add past lessons" is gone (v366; branch `claude/b11-polish`, no database change).** Findings 2 and 3 of the bundle 10 test report. (1) `TL.prompt` has a new `required: "…"` option: pressing the confirm button (or Enter) with an empty box keeps the dialog open, shows that sentence in red INSIDE the dialog, does nothing else, and hides the line as soon as the person types; Cancel / Esc still give `null`. All seven reason prompts use it with the same wording "Say why. The reason is kept in the record." (Reverse payment, Waive deposit, Discard draft, Cancel refund, Waive late fee, Reverse tutor payment, Undo statement match); the old banner checks after the dialog stay as a second guard. (2) With "Staff can add past lessons up to" = 0 the button stays hidden and a small note under the Timetable toolbar (Lessons and Weekly slots) says "Adding past lessons is switched off. The owner can switch it on in Centre settings, under Lessons." (owner) or "…Ask the centre owner to switch it on." (staff with manage_timetable). Tests: `tests/b11-polish.test.js`; browser checks `tests/reason-dialog.check.js` (390 px and desktop, light and dark) and `tests/centre-past-lessons.check.js` (note, both wordings, absent when the limit is on). `dark.css` regenerated.
- **2026-11-29 — GOLIVE-1: the go-live runbook, the LIVE apply pack and the rehearsal (branch `claude/golive-runbook` off `dev`, no PR, nothing applied to LIVE or DEV; no JS/CSS change, so no version bump).** New `docs/orchestrator/GOLIVE-RUNBOOK.md` (migration list with undo and previews, before / night / after / rollback / production env values / 8 Dec ship, with owner and orchestrator roles), `docs/orchestrator/live-apply-pack.sql` + `.md` (all 51 migrations in `tests/sql/run.sh` order as ONE transaction, with guards that refuse DEV and any non-baseline database, and a post-check that rolls back), `docs/orchestrator/live-undo-pack.sql` (all 51 undo files in reverse), `tools/build-live-pack.py` (`--check`, `--list`), `tests/live-pack.test.js`, and the rehearsal `tests/sql/live_rehearsal.sh` with `tests/fixtures/make-live-shaped-data.sql` (invented data) and `tests/sql/live_fingerprint.sql`. Rehearsed on a throwaway Postgres: pack 1.0 s (24.9 s with 243,000 lessons), undo 2.3 s, schema identical to the baseline after the undo and identical to the `run.sh` shipped state after the pack.
- **2026-11-29 — B10-FIX: round-3 findings of bundle 9 (v365; branch `claude/b10-fix` off `dev`, no PR, nothing applied to DEV or LIVE).** (1) **Statements "Which family paid?"**: `stmt_queue` now gives every suggested invoice `household_id` + `household` (family name) and every open invoice `household_id` (new migration `b10_fix`, the LAST link after `ux2_export`, replaces only `stmt_queue`, which no later migration had touched); `familyGroups()` groups by id first, so two families with the same name stay two. (2) **Empty reason closed the dialog in silence**: Reverse payment (Invoices tab), Waive deposit, Discard draft (Money run) and Cancel refund now show the red "Say why" line like the credit Undo (Undo match, Waive late fee and Reverse tutor payment already did). (3) **Past lessons limit 0**: the Weekly slots screen now hides its button too, and the real cause of the visible button is fixed in CSS (`.btn{display:inline-flex}` beat the `hidden` attribute: a new `.btn[hidden]{display:none}`); the explanatory message stays in the form. (4) The lessons page tab title and heading read "My centre lessons" for a login with its own students (the title was chosen before the role was settled); centre-only tutors keep "My lessons". (5) "Centre tutor profile": no change needed, the old entry no longer exists; the page reached from More is "Settings" (tab title "Settings · TutorDeck", sub-line "Your profile and password"), matching its menu entry. (6) Deposits card for staff who hold Issue invoices when only the owner may start refunds: "Only the centre owner can start deposit refunds at this centre." (7) The stale "Refund approval is back to the owner approves" notice clears itself: new `org_notice_tidy(org)` (same migration) marks the caller's own such notices read once the setting is four-eyes again and both second approvers exist; "Got it" works as before. (8) Round buttons on phones: the Schedule week's "No lessons on…" line now sits above the hour grid instead of under the buttons; every page already keeps 152px of room at its end. (9) The b9 pack's self-check for `centre_deposit_can_start` looks for `centre_deposit_start_rule` (where that text really lives); pack regenerated. **DEV pack** `docs/orchestrator/dev-apply-pack-b10.sql` (one part, functions only, pre/post-check; built by `tools/build-dev-pack-b10.py`), goes after bundle 9's pack. Tests: `tests/sql/b10_fix_test.sql`, `tests/fab-room.check.js` and additions to the statement-core, deposits-core, dev-pack unit tests and the payments / statements / deposits / past-lessons / credit-undo / tutor-page browser checks.
- **2026-11-29 — Test bundle 9 merged into one branch (v364, T55; branch `claude/bundle-9`, no PR, nothing applied to DEV or LIVE).** One branch off `dev` (bundle 8, v359) holds `claude/b9-set` (the invoice run follows today's settings + the settings page with ONE Save per tab), `claude/ux2` (menus, clash warnings, Month view, the audit log out of the data export) and `claude/b9-fix` (round-2 findings, incl. the new centre setting `billing.deposit.refund_started_by`: who may start a deposit refund, `owner` | `issue_invoices` (default) | `record_payments`). Branches had used v360/v362/v363; every `?v=` line is renumbered once to **364** (`dark.css` regenerated). Conflicts: only `?v=` lines, the README log, CLAUDE.md's migration order, the dev-pack test/builder and `tests/sql/run.sh`; HTML conflicts were resolved hunk by hunk (a whole-file pick would have dropped the Month view / clash styles). **SQL order** in `tests/sql/run.sh`: …`b8_fix` → `b9_set` → `b9_fix` → `ux2_export`; the three replace disjoint functions (b9_set: the three invoice-run functions; b9_fix: `org_validate_settings` (cumulative, includes the deposit-refund-starter rule), deposit/refund gates, past-lesson functions, `centre_money_access`; ux2_export: `org_export_catalog`, audit log stays excluded; no table was added), each undo hands the previous link back and run.sh proves it with function fingerprints, and also undoes the whole chain back to before `b8_fix`. **ONE DEV pack** `docs/orchestrator/dev-apply-pack-b9.sql` + `.md` (3 parts; built by `tools/build-dev-pack-b9.py`; replaces the separate b9 / b9fix / ux2 packs). **Checks made green:** `tests/centre-plan.check.js` (solo plan card: now waits for the card and its button instead of a fixed pause), `tests/sql/dev_seed_money_test.sh` (late-fee proposal count depends on today's date: now "at least one"), `tests/holiday-library.check.js` (needs a demo centre with no 2026 library holiday ticked; otherwise it skips the select-all/clear part and says so instead of timing out). Test list: `docs/orchestrator/BUNDLE-9-TEST-LIST.md`.
- **2026-11-29 — B9-FIX: the owner's decisions on the bundle 7 round 2 findings (v363; branch `claude/b9-fix`, no PR, nothing applied to DEV or LIVE).** **Needs `db/migration_b9_fix.sql` (undo `_down`; DEV pack `docs/orchestrator/dev-apply-pack-b9fix.sql`), last link of the chain after `b8_fix` (and after `claude/b9-set`'s `b9_set`; it does not touch the invoice-run functions that one replaces).** (D1) *Who may start a deposit refund* is now a centre setting, `billing.deposit.refund_started_by` (Centre settings > Deposit): only the owner / the owner and staff who issue invoices (default, as the guide says) / the owner and staff who record payments; read as of today; approval is unchanged. The Deposits tab opens for whoever may start one (billing-only staff included) and the release sheet says exactly who may. (D2) Make-up credit expiry still counts from the day the credit is earned; nothing changed (the seed guide `docs/orchestrator/dev-seed-fresh.md` on `claude/t52-fresh-demo-centre` should say so: it says a credit is "already expired the same day"). (D3) *Pick the tutor* in Add past lessons lists tutors, plus staff or the owner who teach here: they have taught a lesson, have an active weekly slot or an active student link (the database still accepts any member by script). Statements: a bank line that fits invoices of several families now asks *which family paid* (tap the family), then Confirm records that family's payment. Add past lessons: the reason for a refused day is shown at once (today, future, too far back with the centre's limit); "Already on the timetable" names the lesson (time, tutor, mark); a limit of 0 hides the button and the form says it is switched off. Your pay for a login that doesn't teach says "not available"; the bonus form date defaults to the day after a recorded period; the tutor pay CSV starts with a note that it lists amounts still to pay, and an unknown Employment says "Not set"; "Pay run confirmed" now reads "Pay run recorded"; a front desk with no money permission sees one short message on Money; staff in a centre still in setup are told when Tutor changes and requests appear; on phones the floating buttons fade while scrolling.
- **2026-11-29 — Centre settings page: two labelled groups, ONE Save per tab (v362, branch `claude/b9-set`, no database change; owner's decision, replaces the two-Save-button layout of v361).** After launch every settings tab shows its fields in up to two labelled groups: **Applies as soon as you save** and **Starts on 1 <next month>**, and ONE Save button (never two, also on Tutor pay). One click writes both parts (`S.tabPlan` in `assets/js/org-settings.js`): the "now" fields take effect today, the next-month fields are saved to start on the 1st (the two-version write; a part with no change writes nothing; today's version never carries a next-month edit). When a later version is already waiting, a "now" edit is written into it too, so the waiting change does not undo it on the 1st. One confirmation after saving: "Saved. Applies now.", "Saved. These changes start on 1 Dec.", or "Saved. Some changes apply now; the rest start on 1 Dec.". A saved change that is still waiting shows "Will change to X on 1 Dec" next to its field. Which fields: the group follows the cycle rule (`CYCLE_SECTIONS`): billing, invoicing, payments and tutor pay start next month, EXCEPT `tutor_pay.tutors_see_own_pay` (now); profile, calendar, users, lessons, email and the rest apply now. The old `savePlan` write stays for setup, Launch and as a safety net for mixed saves from old pages. Tests: grouping and `tabPlan` unit tests in `tests/org-settings.test.js`; `tests/org-settings-readback.check.js` (390px, desktop, dark).
- **2026-11-29 — UX2: clearer names, clash warnings, a Month view and the audit log out of the export (v360; branch `claude/ux2`, no PR; one tiny SQL file, DEV only).** (1) **Names.** A login that has its own students *and* teaches at a centre now sees *My centre lessons* (menu entry under More, its Schedule sub-tab, the page title and the back link on `/tutor-settings`); a centre-only tutor keeps *My lessons* (one kind of lesson in their menu, so the short name reads clearest: `Menus.lessonsLabel(mode)`). On *My lessons* the link *Profile & password* is now *More settings* (same page, `/tutor-settings`). *My tutor profile* is not a menu label any more (UX1 removed it: a both-role tutor reaches the centre profile through the organisation switcher or *More settings*); a test now fails if *My tutor profile* or *Centre tutor profile* ever comes back as an entry in the solo menu. (2) **Clash warnings.** On the solo Calendar an own lesson that overlaps a centre lesson gets an amber outline/⚠ and the line *Clashes with a centre lesson 4:00–5:00pm at <centre>* (popover, agenda row, chip tooltip), **also with the overlay off** (the centre lesson times now load for a both-role tutor from `tutor_my_lessons`, no money; none is drawn unless the toggle is on). On the centre Schedule (List, Week, Month, lesson sheet) a centre lesson that overlaps an own lesson says *Clashes with a personal lesson*: only the date, time and state of the own lessons are read (`select lesson_date,start_time,end_time,status`, both-role logins only), never a student or an amount, and nothing about the own lessons is sent anywhere. Cancelled lessons never clash; touching ends (4–5 and 5–6) are not a clash. Not covered: weekly slots that are not yet lessons ("not logged" blocks) are not compared from the centre side. Pure logic in `assets/js/tutor-calendar-core.js` (`tests/tutor-calendar-core.test.js`). (3) **Month view.** The Schedule toggle is now *List | Week | Month* (was List | Calendar); Month is a Monday–Sunday grid with chips on desktop and a count on phones, a ⚠ on clash days, holidays greyed, month arrows, Today, remembered per user (`tutor_sched_view`), and a tap on a day opens that day in the Week calendar. It uses `tutor_my_schedule` for the whole grid (up to 42 days; the function allows 62): no new SQL. (4) **Data export without the audit log.** It *was* in the export (`audit_log.csv`); it now sits in the catalogue as an excluded table with its reason (shown in the export's README and `docs/centre-data-export-dictionary.md`). `db/migration_ux2_export.sql` (+ `_down`) replaces only `org_export_catalog()`; the export still writes its own *export started / finished* audit rows, they just are not in the file. Last link of `tests/sql/run.sh` (`tests/sql/ux2_export_test.sql`); DEV pack `docs/orchestrator/dev-apply-pack-ux2.sql` (`tools/build-dev-pack-ux2.py`). Tests: `tests/menus.test.js`, `tests/tutor-calendar-core.test.js`, `tests/org-export-core.test.js`, `tests/dev-pack.test.js`, browser checks `tests/menus.check.js` (menus, clash both ways, Month: 390px and desktop, light and dark) and `tests/tutor-settings.check.js`.
- **2026-11-29 — B9-SET: the invoice run follows the settings in force TODAY (v360, branch `claude/b9-set`; new migration `db/migration_b9_set.sql` (undo `_down`), NOT applied to DEV or LIVE; DEV pack `docs/orchestrator/dev-apply-pack-b9.sql`, goes after bundle 8's).** Owner's decision (2026-11-29). **The rule: invoice-run rules follow the settings in force on the day the draft is created, not the settings in force on the 1st of the invoice month.** B5-FIX did this for deposits; this extends it to everything else the run reads. Three functions read the month's 1st first and now read today first (the 1st stays only as a fallback): `centre_invoice_run_rows` (billing model, invoice per family or student, trials charged, sibling discount, registration fee, materials fee), `centre_invoice_run_preview` (what the screen shows: model, grouping, review before sending, due days, "not built yet" note) and `centre_invoice_run_create_drafts` (the same, when the drafts are made). Already on today's settings and unchanged: GST registered / rate / inclusive (`centre_invoice_run_prepare`), deposits (`centre_deposit_run_candidates`, `_why`, `centre_deposit_make_invoice`), due days at issue (`centre_invoice_issue_draft`), invoice prefix. **Kept:** an issued invoice never changes (it keeps the GST, amounts, due date and number it was issued with); a lesson keeps the price, amount and compensation it was marked with; late fees still read the settings in force on the invoice's DUE date (a rule that runs after issue). The wizard says so (`APPLIES_NOTE` in `assets/js/org-settings.js`, shown in the save message and the Launch dialog; `tests/org-settings.test.js` checks the sentence and the migration agree). Billing and invoicing changes still START on the 1st of next month when saved (unchanged: see the question in the summary). Tests: `tests/sql/b9_set_test.sql` (every setting saved today over an old first version, then the real run, then an issued invoice does not move) and the undo fingerprint in `tests/sql/run.sh`.
- **2026-11-28 — Test bundle 8 merged into one branch (v359, T53; branch `claude/bundle-8`, no PR, nothing applied to DEV or LIVE).** One branch off `dev` (bundle 7) holds `feature/schedule-css-fix` (Raphael's calendar CSS fix) and `claude/b8-fix` (F1-F6, F8 from the T51 report). Both had used v358, so every `?v=` line is renumbered once to **359** (`dark.css` regenerated: no change). Conflicts: only the README log and a stray `</style>` + second `dark.css` link in `tutor-schedule.html` that b8-fix still carried (the CSS fix removes it, so the style block runs to its real end and `dark.css` is linked once). SQL: `b8_fix` is the last link of the chain in `tests/sql/run.sh`; it re-creates `credit_consider` (trial lessons never earn credits, the newest copy of the make-up chain), `centre_deposit_run_candidates` and `centre_deposit_status`, and no migration after it redefines them. DEV pack: `docs/orchestrator/dev-apply-pack-b8.sql` + `.md` (one part, built by `tools/build-dev-pack-b8.py`, checked by `tests/dev-pack.test.js`). **Two flaky SQL tests made deterministic:** `tutor_link_propose_test.sql` ("no price appears in any answer") matched `12.5` inside a timestamp such as `...:12.512345` (about 1 run in 8); `centre_tutor_pay_test.sql` ("report carries no money") matched `fee` inside a random uuid (hex digits spell it); both now strip the clock times / ids first. Test list: `docs/orchestrator/BUNDLE-8-TEST-LIST.md`.
- **2026-11-28 — B8-FIX: seven fixes from the bundle 7 test recordings (v358, branch `claude/b8-fix`; new migration `db/migration_b8_fix.sql` (undo `_down`), NOT applied to DEV or LIVE).** (F4) A discarded deposit draft is raised again at the same amount even when the student's lesson invoice stayed; the Deposits tab calls it "Draft discarded" (a waived deposit does not come back); the Invoice run shows a Create button for a deposit on its own. (F5) A refunded deposit shows "Refunded", a used-up one "Settled", never "to collect". (F6) A trial lesson never earns a make-up credit (owner decision 2026-11-28: a fixed rule in `credit_consider`, NOT a setting; staff can still grant one by hand). (F3) "Email invoice" says "Queued for N emails" at once, says why when nothing was queued, never leaves the button stuck, and the Email tab then shows it waiting. (F2) The undo sheet clears the red "Say why" once a reason is typed. (F8) Import problems read "Start date is not a real date." (no "Error" label in front). (F1) Statements and Email tabs clicked early say "Loading your centre…" instead of a database error. Tests: `tests/sql/b8_fix_credits_test.sql`, `tests/sql/b8_fix_deposits_test.sql`, `tests/b8-fix.test.js` and additions to the deposits, invoice-run, email, import and settings unit tests.
- **2026-11-28 — Schedule page calendar styles restored (v358; branch `feature/schedule-css-fix`, no database change).** The bundle 7 merge left a `</style>` and a duplicate `dark.css` link in the middle of `tutor-schedule.html`'s style block, so the 48 rules after it (List | Calendar toggle, week grid, lesson blocks, phone day strip, hour labels, "No lessons" note) sat outside any `<style>` and were ignored: on phones the tutor Schedule calendar showed bare day buttons, large hour labels and no lessons although it counted 15 that week. Removed the stray `</style>` and link so the block runs to its real end; `dark.css` is still linked once after it. No other page had CSS outside a style block (checked every `*.html`).
- **2026-11-27 — Test bundle 7 merged into one branch (v357, T49; branch `claude/bundle-7`, no PR, nothing applied to DEV or LIVE).** One branch on top of bundle 6 holds: **b5-fix** (the defects found testing bundle 5), **t6-4-link-propose** (the online lesson link; tutors who ask and staff approve), **t3-10-past-lessons** (staff add past lessons), **ux1-nav** (menus in one file, every entry its own icon, Schedule List | Calendar, solo Calendar shows only own students), **t4-s7b-own-pay** (tutors see their own pay; Your pay page and menu entry) and **t47-rich-seed** (DEV-only money demo data, its own file, not in the app pack). **t48-settings-search** (a search box on Centre settings; it appeared on origin while I was finishing, so it was merged last: its `keywords` / `parent` hints were re-applied by field name onto the current settings list, and the fields added by bundles 6 and 7 got parents). **Conflict handling:** every `?v=` line renumbered once (v357) and `dark.css` regenerated; the menu changes of t4-s7b were moved into `assets/js/menus.js` (Your pay + banknote icon; `build(mode, org, tabs, pay)`); the cycle rule of org-settings keeps t4-s7b's "who sees their own pay starts today" exception; CI now lists every `tests/*.test.js`. **SQL order** (in `tests/sql/run.sh`): …`tutor_moves` → `b5_fix` → `tutor_own_lessons` → import → tutor pay → statement matching → invoice email → make-up credits → `tutor_link_propose` → `past_lessons` → `tutor_own_pay` → `org_export`. Three of the new files replace the settings check (`org_validate_settings`), so each now carries the cumulative version of the chain (and `tutor_own_pay`'s wrapper carries statement matching's rules); each undo hands the previous link back and `tests/sql/bundle6_chain_test.sql` checks the two ends, including the request-expiry and own-pay rules. `tutor_link_propose_down` is now safe to run twice; `schedule_requests` is in the data export (`tutor_requests.csv`); the past-lessons test keeps import's real `org_billing_start` instead of stubbing it. The DEV pack (`docs/orchestrator/dev-apply-pack.sql`/`.md`, 11 parts, 177 objects) holds everything DEV lacks after bundle 5 (bundle 6's pack was never applied, so it is folded in); test list `docs/orchestrator/BUNDLE-7-TEST-LIST.md`. Tests: `bash tests/sql/run.sh`, `node --test tests/*.test.js` and the browser checks pass locally.
- **2026-11-27 — Test bundle 6 merged into one branch (v356, T46; branch `claude/bundle-6`, no PR, nothing applied to DEV or LIVE).** One branch off `dev` (after bundle 5) holds: centre import stage A (`t33-i0-import-core` + `t33-i1-stage-a`), tutor pay (`t4-s7-tutor-pay`), tutors' own lessons and weekly slots (`t6-3-tutor-own-lessons`), bank statement matching (`t34-m0-matching`), invoice emails (`t7-3-invoice-email`), make-up credits (`t18-4-makeup-credits`) and the data export (`t35-e-export`). **Seven new migrations, in this order after `tutor_moves`: `tutor_own_lessons`, `import`, `centre_tutor_pay`, `statement_matching`, `invoice_email`, `makeup_credits`, `org_export`** (each has an `_down`; `bash tests/sql/run.sh` now runs 42 and the undo checks). Three of them replace the settings check `org_validate_settings` and two replace `centre_invoice_run_rows`; the files were rebuilt so each carries every rule of the one before (a new test, `tests/sql/bundle6_chain_test.sql`, proves it); the import's undo no longer drops columns that belong to earlier migrations. The data export now lists the 15 new tables with an organisation column (13 exported, 2 excluded with reasons). Money has seven tabs (Statements and Email added). The DEV pack for this bundle (`docs/orchestrator/dev-apply-pack.sql` + `.md`, 7 parts, built by `tools/build-dev-pack.py`) applies ONLY what DEV lacks after bundle 5; test steps are in `docs/orchestrator/BUNDLE-6-TEST-LIST.md`; invented sample files (import, bank statement) are in `docs/orchestrator/bundle-6-samples/` (generators: `tests/fixtures/make-import-fixture.js`, `tests/fixtures/make-statement-sample.js`). New unit-test files were added to `.github/workflows/checks.yml` by name. Also: `?v=` renumbered once to 356, `dark.css` regenerated.
- **2026-11-27 — Emailing invoices, receipts and overdue reminders to families (T7.3, v355; branch `claude/t7-3-invoice-email`, no PR, nothing applied to DEV or LIVE).** **Run `db/migration_invoice_email.sql` on DEV after `migration_tutor_moves.sql` (undo: `_down`); LIVE only when it ships.** Email is a **centre option**, default **off** (invoices are shared by hand as today). Settings (Invoicing step): `email.mode` off / staff presses Send / automatic on issue; receipts, late-fee notices, overdue reminders (first after N days, repeat every R days, at most M), daily and hourly caps, and the centre's own wording for each message from a limited set of `{fields}` (blank = our default). Mail goes to the family's **billing contacts** (the guardians flagged `guardians.billing_contact`; none flagged = the first guardian), never tutors, from `noreply@tutordeck.com.sg` with the centre's name and the centre's reply-to (else tutordeckadmin@gmail.com); the invoice is a secure share link, no PDF. Everything goes through a queue (`email_queue`) with caps ("12 queued · sends over 2 days"); every attempt is in an append-only `email_send_log` (who, when, masked address, template, result); retries 15 min / 1 h / 6 h then failed; a bounce (Brevo webhook `api/brevo-webhook.js`) marks the address bad and staff see it; previews and DEV only mail `@tutordeck.com.sg` and `INVITE_TEST_ALLOW` addresses. A paid, credited or voided invoice is never mailed (checked again at send time). New screens: Money > **Email** (queue, send log, bounced addresses, reminder schedule) and **Email invoice** in an invoice's sheet (choose billing contacts, send, send again). Server: `api/email-send.js` (staff), `api/email-cron.js` (daily, 01:00 UTC), `api/brevo-webhook.js`, shared `api/_email-run.js`. Owner steps and Vercel variables: `docs/orchestrator/T7-owner-steps.md` section H. Tests: `tests/sql/invoice_email_test.sql` (every setting value and edge), `tests/invoice-email-core.test.js`, `tests/invoice-email-api.test.js`, browser check `tests/centre-email.check.js`.
- **2026-11-27 — Make-up credits for centres (T18 step 4, v355; branch `claude/t18-4-makeup-credits`, no PR; nothing applied to DEV or LIVE).** **Needs `db/migration_makeup_credits.sql` (after `migration_tutor_moves.sql`, i.e. last; undo: `_down`). Run it on DEV first; on LIVE only when the code ships.** The owner's rule, built: **one missed lesson = one credit, and a make-up lesson is never charged twice.** (1) **Earning.** When a centre lesson is missed in a way the centre credits, the student earns one credit (a trigger on `lessons`, so it works however the lesson was marked or cancelled): a mark of *cancelled in time* (notice given; the centre may also credit *late cancelled* and *absent*), a *tutor's own cancel* (default: no credit by itself, staff decide and grant one by hand; or automatic) and a *lesson cancelled for a centre holiday* (default off). A lesson earns **one credit ever** (unique index): pressing Mark twice, correcting one missed mark to another, or touching the lesson again earns nothing more; correcting the mark to *attended* takes back an unused automatic credit. A make-up lesson never earns a credit of its own. (2) **Spending.** Staff book the make-up from the new **Make-ups** tab on the Attendance page (the owed list: each student's open credits with the missed lesson, its tutor and how it was marked, and `Book make-up`). Booking creates an ordinary one-off lesson linked to the credit (one credit, one lesson); **marking attendance on that lesson uses the credit up**; **Remove the make-up** (before it is marked, paid or invoiced) deletes the lesson and **returns the credit**; deleting the make-up any other way returns it too. "Take back credit" revokes an unused credit; a booked or used one is refused. Everything needs a reason where it matters and is audited. (3) **Expiry.** `billing.credit_expiry_days` (0 = never, the default): the day a credit is earned it gets its last day (earned + N); it can still be used **on** that day and expires the day after; a make-up cannot be booked for a day after the last day; a booked credit never expires. `credits_expire_due()` does the expiring; **`api/credits-cron.js`** (same `CRON_SECRET` as the fee job; `?dry=1` only counts) calls it, **and is not scheduled** (no entry in `vercel.json`; add one daily when you decide). (4) **The price of the make-up** (`billing.credits.makeup_price`): *free* (default: never billed) or *if_missed_not_charged* (billed at its normal price only when the missed lesson was NOT charged; if the missed lesson was charged the make-up is free; booking waits, `CHARGE_PENDING`, until a pending charge is typed). The result is frozen on the lesson (`makeup_billing`), and **`centre_invoice_run_rows` now skips every free make-up**, so the invoice run can never bill one twice (a plain lesson with amount 0 is priced at rate x hours, which is why a flag, not a zero, is used). (5) **Who decides** (all centre settings, wizard step "How lessons are billed"): `rule` (none | one_per_missed), `earn_absences` (none | notice_only | notice_and_late | all_missed), `earn_tutor_cancel`, `earn_holiday`, `grant_by` and `book_by` (owner and timetable staff | owner only), `makeup_price`, plus the expiry. **Tutors never see credits or money** (no tutor function was added or changed; the two new tables have no table access for any browser role: everything goes through staff functions that refuse tutors, parents, strangers, switched-off staff and solo organisations with the same `NOT_FOUND`). A missing `rule` key means *none*, so a centre that saved settings before this changes nothing until its owner saves the wizard (new centres start on one_per_missed). Solo tutors are untouched. (6) **The student sheet** shows a small chip, e.g. "2 make-up credits owed · 1 booked", linking to that student's owed list. Tables: `makeup_credits` (status open | booked | used | expired | revoked; only the status ever changes, only by the functions) and `makeup_credit_events` (append-only: earned, booked, returned, used, expired, revoked; simple columns, ready to export). Remote 1-to-1 centres need no class, room or branch. **Not built / open:** a per-period cap on make-ups (`billing.makeups.per_period`, still marked soon), parent-facing notices, an export, and the tutor-pay treatment of a free make-up (tutor pay is not built yet). Tests: `tests/sql/makeup_credits_test.sql` (271 checks: every setting value, earn-once, double press, expiry boundary, revoke after use, booking and unbooking, invoice skip, permissions, solo, no money), `tests/centre-credits-core.test.js`, `tests/credits-cron.test.js`, the settings tests, and the 390px browser check `node tests/centre-credits.check.js`. The old "make-up credits come in a later update" help text and the two superseded toggles (`makeups.allowed`, `makeups.uses_credit`) are gone from the wizard; `tests/org-soon.check.js` was updated.
- **2026-11-27 — Search box on the Organisation / Centre settings screen (v356, T48; branch `claude/t48-settings-search`; no PR, no SQL).** Owner's request: "the guide asks me to switch a setting but I don't know where it is". A search box sits above the tabs: type 2+ letters and a list shows matching settings from ALL tabs (by name, help text, the wording of each option, and a few synonyms: "overdue" finds Late fee, "refundable" finds Deposit, "salary" finds Tutor pay, "relief" finds Replacement tutors). Each result shows `Tab › Heading`, the setting's name and its current value ("Now: S$10.00"). Tap or press Enter and the screen opens the right tab, scrolls the setting to the middle and lights it up for 2 seconds (still highlight, no animation, if the device asks for reduced motion). A setting that is hidden because another option is off shows "Turn on Late fee first" (or "Set “Deposit” to “A fixed amount” first") and jumps to that option instead, with a note that the setting then shows up. Settings not built yet are found and labelled "Coming soon". Keyboard: arrows, Enter, Esc. The schema now carries `parent` (which option shows a setting) and `keywords` per setting; a test fails if a setting that can be hidden has no parent. Logic is in `assets/js/settings-search-core.js` (pure, 22 tests in `tests/settings-search-core.test.js`, including "every setting in the schema is found by searching its own label"); browser check `node tests/settings-search.check.js` (390px and desktop, light and dark, reduced motion). Not done: the solo Settings page (it is a short hand-written page, not built from the schema) and the Plan / Audit tab contents (their tabs are findable, their inner fields are not).
- **2026-11-27 — B5-FIX: defects found testing bundle 5 (v355, branch `claude/b5-fix`; no PR).** **DEV needs ONE new SQL file, after the bundle-5 pack: `db/migration_b5_fix.sql` (safe to run twice; undo `migration_b5_fix_down.sql`); LIVE only when the bundle ships.** **A. No deposit for a new student.** Cause (seen on DEV, read only): the owner saved the deposit setting on the day of the test (it starts that day, or on the 1st of next month because billing settings wait for the next cycle), but the invoice run read the settings in force on the 1st of the invoice month, which had no deposit, so it raised none and `centre_deposits` stayed empty. A deposit is a one-off charge raised now, so it now follows the settings in force **today** (the 1st only if today has none). The Invoice run's *Refundable deposits* box also says why a student in the run gets none, in plain words (already has a deposit; invoiced before; already has a draft from an earlier run, discard it and run again; held back; only trial lessons or nothing marked) and says when a deposit setting simply starts on a later date (`centre_deposit_run_why`). **B/C. Settings did not load saved values; saving 0 did nothing.** One cause: the page loaded "the version with the latest start date", so a pending next-cycle version (a billing change) hid a newer version saved today; the form showed the old values (max changes 0, refunds four-eyes) and saving wrote them back. The page now loads the newest **saved version**. A save that mixes billing changes (next cycle) and other changes (today) is written as two versions: today's rules plus the other changes now, then the whole form from the 1st. 0 (no limit) therefore takes effect at once. **D.** The late fee shows only the S$ amount or only the percentage; the deposit and late-fee details show only once the deposit / late fee is on. **E.** Ticking a Singapore public holiday in the library (one, or Select all) offers the same "also cancel the lessons already on those days" question as a holiday added by hand (count first, only unmarked / unpaid / uninvoiced, today and later, no charge, audited). **F.** A student who is leaving a class on a day to come is listed in *Add a student* with "leaves <day> · keep in class"; adding them cancels the departure and makes the removed lessons again. **G.** A tutor who opens a lesson of a student who is not assigned to them sees "Ask an admin to assign this student to you before you can change this lesson". **H1.** Saving a weekly slot with a tutor adds the tutor to the student's assigned tutors for a new slot (as before) **and now also when an existing slot is changed**; every save says what happened (added / already assigned / not added because the setting is off). The two DEV slots that were not assigned were saved before the slot-changes SQL was applied. **H2.** Staff Home *Tutor changes* and the Timetable chip list every change (move, put back, cancel), newest first, up to 50, one row per student of a class. **H3.** `both.tutor@` in their own solo organisation sees *My tutor profile* and *Settings* and two calendars **by design** (Settings = solo settings, My tutor profile = their centre-tutor profile, Schedule = their centre lessons); no change made. **I.** The Organisation settings tab row now scrolls sideways (thin scrollbar, edge fades, mouse wheel, arrow / Home / End keys). Tests: `tests/sql/b5_fix_test.sql`, `tests/b5-fix-settings.test.js` (every setting key round-trips, 0 for every numeric setting, mode-dependent fields, save plan), new cases in the slots / deposits / tutor-changes / tutor unit tests, browser checks `tests/org-settings-readback.check.js` and `tests/holiday-cancel.check.js` (library tick).
- **2026-11-27 — Staff can add PAST lessons for a student who started late (v355, T3.10; branch `claude/t3-10-past-lessons`, no PR, nothing applied to DEV or LIVE).** **Run `db/migration_past_lessons.sql` on DEV after `migration_tutor_moves.sql` (undo: `_down`); LIVE only when the bundle ships.** The problem you found: "Create lessons" only builds lessons from today, so a student who started last week couldn't be invoiced for lessons already taught. Now, on the Timetable ("Add past lessons" in both views) and on a student's sheet, the owner or staff with *manage the timetable* pick the student and the tutor, then either **the dates from the student's weekly lesson** (a range, default the last 7 days) or **days they type**, check a list with a count and the money, optionally **tick "Mark them attended"** (attended lessons are the ones the invoice run bills), give a **reason** (required), and press Add. The price is typed, else taken from the student's weekly lesson, else from their latest lesson (staff can always change it). **Centre setting `lessons.backfill_allowed_days`** (0 to 366, default 31; 0 = off) in Centre settings under Lessons: how far back staff may add. The rules, all in the database: only days before today; never after the student's "lessons run until" date; never before the centre's "billing starts from" date once that setting exists (import stage A isn't on `dev` yet, so for now it is ignored and picked up automatically the day it is applied); a whole-centre holiday needs a tick; a lesson that overlaps one the student already has is refused (a different tutor clashes too); the same lesson twice (same student, tutor, day, start) is made once, so pressing it again creates nothing twice; **a month whose TutorDeck fee is already recorded is refused for staff, and only the owner may add to it (with the reason, and the answer says the fee month was already closed; the fee itself is never recomputed)**; all-or-nothing (one refused row and none are made); one audit row per lesson with the reason. Tutors, parents and solo tutors can't use it. The flow you couldn't test is now a test: a student created today, 5 lessons last week marked attended, the invoice preview shows the 5 lines (S$450.00) and a deposit is raised. Files: `db/migration_past_lessons.sql` (+ `_down`), `tests/sql/past_lessons_test.sql`, `assets/js/centre-past-lessons-core.js` and `centre-past-lessons.js`, `assets/js/org-settings.js`, `tests/centre-past-lessons-core.test.js`, `tests/centre-past-lessons.check.js` (browser check at 390px, desktop and dark).
- **2026-11-27 — Menu and calendar clean-up (v355, UX1; branch `claude/ux1-nav`, no PR, no SQL).** (1) **Every menu entry has its own icon**: new pictures for My lessons, Timetable, People, Centre settings and Your centres; the menus of every login now live in one tested file, `assets/js/menus.js` (`tests/menus.test.js` fails if two different destinations of one menu share an icon). (2) **A solo tutor who also teaches at a centre** sees exactly the normal solo menu plus ONE entry under More, *My lessons* (its Schedule is a sub-tab); no *My tutor profile*, no second settings entry. Inside the centre they get the tutor menu, with Settings = `/tutor-settings`. (3) **Solo Calendar shows only your own students' lessons** (org filter). Both-role tutors get a read-only *Also show my centre lessons* toggle (from `tutor_my_lessons`: no prices, slate colour, centre name, remembered; popover links to the Schedule). (4) **Schedule gets List | Calendar** (remembered): week grid on desktop, Mon–Sun strip + one day with arrows/swipe on phones; same chips, holidays as a grey band, same lesson sheet; `tutor-schedule?d=YYYY-MM-DD` opens that week. New `assets/js/tutor-calendar-core.js`. (5) Page titles follow the menu (Settings, Centre settings, Your centres). Checks: `tests/menus.check.js` (prints every role's menu and icons), updated `tutor-schedule.check.js`, `tutor-settings.check.js`.
- **2026-11-27 — Rich money demo data for DEV (T47; branch `claude/t47-rich-seed`, no PR, no code change, no version bump).** `db/seed_dev_demo_money.sql` (+ `_down.sql`, guide `docs/orchestrator/dev-seed-money.md`) gives the demo centre never-invoiced students (siblings), issued unpaid invoices with late-fee proposals, part payment, family credit, deposits in every state, refunds in every stage, a class and assigned/unassigned tutor lessons, and the matching settings; made through the app's own functions. DEV only: it refuses unless the centre has only @example.test members. Tested on the throwaway Postgres (`tests/sql/dev_seed_money_test.sh`, run at the end of `tests/sql/run.sh`). Applied to DEV; post-check `SEED | OK`.
- **2026-11-27 — Test bundle 5 merged into one branch (v354, T44; branch `claude/bundle-5`, no PR, nothing applied to DEV).** One branch, `claude/bundle-5` (off `dev` after bundle 4), holds: `b4-fix` (Record payment fix + reassign link) + the whole T4 money stack (S4 deposits → S5 refunds and family credit → S6 late fees → S5b undo of credit and the four-eyes guard) + T3.9 (slot changes, People tab, tutor Settings menu, holiday cancel) + T6.2 (tutors move, put back and cancel their own lessons). Conflicts were the `?v=` lines in the 24 HTML pages (resolved by taking one side after normalising the number, new script tags kept), `run.sh`, README, CLAUDE.md, `org-settings.js` (both new groups of lesson settings kept), the smoke page list and the Money tabs. **One real fix:** `migration_centre_credit_undo.sql` re-created `org_create_centre` with the old S$0.40 fee and would have undone `fee_050` on DEV; it now reads `org_default_centre_plan()` (needs `fee_050` first; its undo restores the fee_050 version). Cache buster is **v354** (one above the highest on any branch, 353). **DEV SQL pack for bundle 5:** `docs/orchestrator/dev-apply-pack.sql` (+ `.md`), 8 parts in this order: reassign_link, payment_fix (already on DEV, repeated harmlessly), centre_deposits, centre_refunds, centre_late_fees, centre_credit_undo, slot_changes, tutor_moves; read-only pre-check (7 standard + 20 bundle-4 migrations present), safety stop, post-check `OVERALL | OK - all 91 objects present`. Tested: all 35 migrations in `tests/sql/run.sh` (each twice, own test, undo restores the baseline), the pack on a DEV-equivalent database twice (identical fingerprint) and identical to applying every migration in order. Run the SQL tests as `PGTZ=Asia/Singapore bash tests/sql/run.sh` between 16:00 and 24:00 UTC. Test list: `docs/orchestrator/BUNDLE-5-TEST-LIST.md`.
- **2026-11-26 — Timetable and People changes (v347, T3.9).** Seven improvements from testing bundle 4. (1) **Stop a weekly slot from a day**: pick the day, optionally tick "also remove its future lessons that are not marked, paid or invoiced"; the screen shows how many will go before you confirm; marked, paid or invoiced lessons are never touched. (2) **Add or remove a student on an existing slot** from a chosen day (a one-student slot becomes a class; the class shares one session id). (3) **Assigned tutors fill themselves**: saving a slot with a tutor adds that tutor to the student's assigned tutors (never removes anyone) and the message says so; a new centre setting `lessons.auto_assign_tutors` (default on) lets a centre switch it off. (4) **Create lessons up to 26 weeks** with a chosen last day (was 4 weeks; the button and the message say how many weeks). (5) **Holidays**: adding one by hand now offers to cancel the lessons already on those days (no charge, unmarked / unpaid / uninvoiced only, count shown first). (6) **People tab** for the owner and staff with Manage tutors: names, roles, status, invite state, and a link to Users and permissions (no contact details, no pay). (7) **Tutor menu** gets a Settings entry (goes to `/tutor-settings`); solo menus are unchanged. Database: `db/migration_slot_changes.sql` (+ `_down`; run after `migration_payout_permission.sql` and `migration_invites.sql`), tests `tests/sql/slot_changes_test.sql`. Not yet on DEV or LIVE. New pages/files: `centre-people.html`, `assets/js/centre-people*.js`; browser checks `tests/centre-people.check.js`, `tests/holiday-cancel.check.js`, `tests/centre-slots.check.js` (extended).
- **2026-11-27 — Bank statement matching for centres: the engine and the custom column mapping (T34 M0-M2, v354; branch `claude/t34-m0-matching`, no PR).** **Run `db/migration_statement_matching.sql` on DEV after `migration_centre_credit_undo.sql` (undo: `_down`); LIVE only when the bundle ships.** An owner or staff member with record_payments opens **Money > Statements**, uploads the bank's CSV (read in the browser; only date, amount, payment text, payer and the bank's own reference go up, 9+ digit runs cut to the last 4), maps the columns once (guessed, checked in a preview, saved per centre) and imports. Rules: the centre's invoice number in the reference + the exact balance → paid by itself (A); a remembered payer + exactly one invoice of that exact amount → paid by itself (B); amount only (C) and a family's whole balance (D) are suggestions only; money out is never matched; exact cents only, differences wait with the amount shown. Settings (centre wizard, How parents pay): `payments.statement.auto_confirm` (exact_only / never), `window_before_days` (0-30), `window_after_days` (0-365); custom columns work, **DBS / POSB, OCBC and UOB are 'coming soon' until checked against real sample files** (`PRESETS` in `statement-core.js` are unverified placeholders). Payments are made only through `centre_record_payment` (method bank, the bank's reference only, no payer name); undo uses `centre_reverse_payment` and puts a date-and-amount stub back. The same file twice adds nothing (fingerprint + occurrence number). Raw lines are deleted when settled or after 60 days; match records hold no names; payer links are readable and forgettable. Tests: `node --test tests/*.test.js` (statement-core incl. a 5,000-line speed test), `bash tests/sql/run.sh` (statement_matching_test.sql), browser `node tests/centre-statements.check.js`.
- **2026-11-27 — Undo for credit or a deposit used on an invoice, and a guard for four-eyes refund approval (T4 step S5b, v353; no PR yet).** **Run `db/migration_centre_credit_undo.sql` on DEV after `migration_centre_late_fees.sql` (undo: `_down`); LIVE only when the bundle ships.** (1) **Undo.** Credit (or a deposit kept against invoices) that was applied to an invoice is still never edited, but the owner or staff with *Issue invoices* can now **undo** it from the invoice sheet (*Undo credit or deposit used*, next to *Use or refund the family's credit*). It needs a reason, is audited, and is a NEW entry (a reversal payment, negative allocations, and a ledger row `application_undone` that gives the money back to the family credit / the deposit), never an edit. One reversal per application (pressing twice does nothing). It is refused, and the screen says why, when: a credit note was issued on the invoice afterwards, money was recorded on it afterwards (reverse that first), or (deposit) the deposit changed afterwards. An invoice that the credit itself paid in full CAN be undone; that is the mistake it fixes. Balances never go negative (it only adds back). **A credit note only subtracts, so it can't undo an application: the earlier wording \"a mistake is fixed with a credit note\" is corrected on the screens and in the SQL messages.** (2) **Four-eyes guard.** *Refunds are approved by: someone other than the person who asked* can only be chosen while the centre has the owner, an active staff member who issues invoices (deposit refunds) and an active staff member who records payments (credit refunds; may be the same person). Otherwise the wizard disables it and says why, and the database refuses it too (`org_validate_settings(org, settings)`, used by `org_save_settings` and `org_create_centre`). If that staff member is later removed, switched off, changes role or loses the permission, a trigger on `memberships` puts the setting back to *the owner* as a NEW effective-dated row (today, and any future-dated row that says four-eyes), tells each owner in the app (a *Got it* card on Money; **e-mail copy: coming soon, needs the email provider**), and logs it; waiting requests become approvable by the owner. Settings of *owner* and *staff* are never touched. (3) **Safety net for the API:** the Supabase API refuses DELETE / UPDATE without WHERE (pg-safeupdate, 21000). New unit test `tests/sql-safeupdate.test.js` scans every function in `db/migration_*.sql`; it found and fixed one bare `delete from _td_pay_open` in the payments migration. Tests: `tests/sql/centre_credit_undo_test.sql`, `tests/centre-credit-undo-core.test.js`, browser check `node tests/centre-credit-undo.check.js` (desktop, 390 px, dark).
- **2026-11-27 — A tutor sees their OWN pay, and a tutor who also teaches at a centre can add it to their Home totals (T4 step S7b, v355; no PR yet).** **Run `db/migration_tutor_own_pay.sql` on DEV after `migration_centre_tutor_pay.sql` (undo: `_down`, changes no data); LIVE only when the bundle ships.** It was NOT applied to DEV or LIVE; the SQL was tested on a throwaway Postgres only. **The rule, as the owner decided:** the old "tutors never see money" rule protects what PARENTS pay; a tutor's own earnings may be shown. New centre setting **Tutors can see their own pay** (Centre settings > Tutor pay, shown when pay is worked out in full): *each lesson and the month's total* (default), *the month's total only*, or *no*. It replaces the old, never-built "Tutors see running earnings / closed statements" choice, and it takes effect today, not next cycle. **What a tutor sees:** only their own pay, as an *estimate until the pay run is confirmed* (then "Pay run confirmed"): never the family's fee, the rate, the percentage, the invoice, another tutor's pay, or whether a family has paid. A lesson whose pay is held (waiting for the parent, an invoice or a charge) says only **Pending**, with no amount and no reason; once released it shows the amount. A bonus or deduction is one line with the label staff wrote. **Where:** a *Your pay* card and an amount (or "Pay pending") beside each lesson on **My lessons** (and in the lesson sheet); a new **Your pay** page (own banknote icon in the tutor menu, only shown when a centre shows pay; month arrows, one card per centre, the lines, the pending count and, for centres that show lesson amounts, the lessons). **Combine:** in **Settings > Centre earnings** (only for a solo tutor who also teaches at a centre) the tick *Include my centre earnings in my totals* (off by default, kept per user on this account, greyed out with a plain reason when the centre's setting is off). When ticked, **Home** shows *My students*, *At <centre>* (one line per centre) and *Combined*, an estimate; pending centre pay is its own count and never in the total; it is display-only (never in the ledger, invoices, unpaid tracking, reminders or exports) and the centre never learns the tutor's solo income. **Under the hood:** four new read-only database functions with an explicit column list and no organisation/tutor input (`tutor_my_pay_modes`, `tutor_my_pay`, `tutor_my_pay_month`, `tutor_my_pay_adjustments`), using the same calculation staff see; a parent, solo owner, stranger, switched-off member or signed-out visitor gets NOT_FOUND / permission denied. `tests/sql/tutor_own_pay_test.sql` (110 checks) covers every setting value (and a missing key, and pay mode report/off), held vs released, carried over, adjustments, free and charged cancellations, classes, a percentage rate (the fee and percentage never appear), fixed monthly pay, a tutor of two centres, another centre's tutor, and fails if any column of a fee, rate, percentage base, amount, paid, invoice or another person's data can appear (declared return types and real output). Pure logic in `assets/js/tutor-pay-core.js` (`tests/tutor-pay-core.test.js`); browser check `node tests/own-pay.check.js` (390px and desktop, light and dark, accessibility). The "Schedule lessons" line asked for in the brief was not built: there is no tutor Schedule screen on this branch yet (T6); the same helpers (`TutorPayCore.lessonPay`, `byLesson`) are ready for it. The S7 entry below, which says tutors never see pay, is superseded by this one.
- **2026-11-27 — Tutor pay for centres: rates, the monthly pay list, "held until the parent pays", bonuses and deductions, manual pay-list CSV (T4 step S7, v354; no PR yet).** **Run `db/migration_centre_tutor_pay.sql` on DEV after `migration_centre_credit_undo.sql` (undo: `_down`, which deletes the pay records); LIVE only when the bundle ships.** It was NOT applied to DEV or LIVE; the SQL was tested on a throwaway Postgres only. New page **Tutor pay** (More menu; the owner and staff with "Run tutor pay"): **Pay list** (a month at a time: what each tutor is owed, what is held, carried over, paid; tap a tutor for lessons, bonuses, payments; record a payment, add a bonus or deduction with a reason, reverse a mistake; *Download the list (CSV)* = payee, amount, reference, no bank details, and the download is logged first), **Rates** (history per tutor; set a new rate: the tutor's usual rate, or one level, or one student; each change is a new line, never an edit) and **Lessons taught** (counts and hours, no money). **Tutors never see rates, fees or pay**, not even their own (owner's rule): tutors have no table access and there is no tutor-facing pay function (the plan's `tutor_my_pay` / `tutor_my_rates` are deliberately not built; a test greps the return types of the two tutor functions); the wizard option *Tutors see* is now *coming soon*. Rates: per lesson, per hour (half-up to the cent), per student per lesson (classes only), a fixed monthly amount, or a **percentage of the fee billed** (after or before the sibling discount, never GST, late fees or deposits; a free cancellation or uncharged trial gives 0); a student's rate beats a level's, which beats the tutor's usual rate; *back to the usual rate* and *not paid* are choices too. A rate applies from its date to lessons taught on or after it; a replacement tutor is paid at their own rate. Classes pay the tutor once for the class, shared between the students taught. **Held until the parent pays** (the centre's default `payable_when = parent_paid`): the invoice's payments fill its lines oldest first (GST spread), so a lesson is released when its own line is paid (or in proportion, per `part_payments`); not-yet-invoiced lessons are held, nothing-to-pay lessons (uncharged trial, free cancellation) are released at once; held pay rolls into the period the family pays in, and a reversed payment holds it again from that day. Every setting value is built (`cancelled_lessons`, `group_count`, `percent_base`, `part_payments`, `cycle.cutoff_day`, `adjustments`, `mode`); only the bank-file payout (waits for the owner's bank answer, S8) and tutors seeing their own pay stay *soon*. Once a period is recorded as paid for a tutor, nothing dated inside it can be added for that tutor (a late correction goes to the next period). Files: `db/migration_centre_tutor_pay.sql` (+ `_down`), `tests/sql/centre_tutor_pay_test.sql` (241 checks), `assets/js/centre-tutor-pay.js` + `-core.js` (+ unit tests), `centre-tutor-pay.html`, `tests/centre-tutor-pay.check.js` (browser check at 390px, desktop and dark). Speed: the pay list for a centre with ~40,000 lessons of history (400 students, a year) opens in about 2 s on a throwaway Postgres; one tutor's lines in ~0.1 s. Note: run `tests/sql/run.sh` with `PGTZ=Asia/Singapore` between 16:00 and 24:00 UTC.
- **2026-11-27 — Late fees for centres: proposals a person approves or waives, charged again each month an invoice stays unpaid, Money > Late fees (T4 step S6, v352; no PR yet).** **Run `db/migration_centre_late_fees.sql` on DEV after `migration_centre_refunds.sql` (undo: `_down`); LIVE only when the bundle ships.** DEV still lacks several earlier migrations, so it was NOT applied there; the SQL was tested on a throwaway Postgres only. New Money tab *Late fees* (owner, or staff with "Issue invoices"): *Late fees waiting for you*. Opening it makes the proposals (no cron; running it twice adds nothing). A fee is **never added to a family's bill by itself**: a person approves it (it becomes its own numbered invoice of kind late fee, in the one shared invoice series, GST of the day frozen on it, paid like any invoice, so it counts in the family's balance) or **waives** it with a reason (who may is the centre's `waived_by` setting). Every late-fee setting is now built (the wizard no longer says *coming soon*): `enabled`, `repeat` (never / once / **monthly, on the same day of the month**, the 31st clamps to the last day of shorter months), `type` (fixed, or a percentage of the **unpaid balance on that date**, so a part-paid invoice is charged on what is still unpaid), `after_days` = the grace (paying on the due date or within the grace is on time; the first fee falls due the day after), `cap_cents` (the most one invoice can collect; waived fees don't use it up), `waived_by`. Rules follow the settings **in force on the invoice's due date**. Lesson invoices only (never a deposit, opening, late-fee or credit-note document, so no compounding); a proposal **stops when the invoice is paid or credited** and comes back if a payment is reversed; approving twice returns the same invoice. Only *a line on the family's next invoice* is still `soon` (the default is now *its own small invoice*); the screen says so when a centre picked it. Tutors, parents and staff without the permission see nothing. Files: `db/migration_centre_late_fees.sql` (+ `_down`), `tests/sql/centre_late_fees_test.sql` (129 checks: every setting value, the grace edge, month ends and a leap year, cap, part payment, credit note, reversal, permissions, audit), `assets/js/centre-late-fees.js` + `-core.js` (+ unit tests), `tests/centre-late-fees.check.js` (browser check at 390px, desktop and dark). Note for whoever runs `tests/sql/run.sh` between 16:00 and 24:00 UTC: set `PGTZ=Asia/Singapore`, because older tests compare with the server's `current_date`.
- **2026-11-26 — Refunds and family credit for centres: deposit refunds, keeping a deposit, using or refunding credit, Money > Refunds (T4 step S5, v351; no PR yet).** **Run `db/migration_centre_refunds.sql` on DEV after `migration_centre_deposits.sql` (undo: `_down`, which also puts the S3 `centre_refund_family_credit` and the S4 `centre_revenue_totals` back); LIVE only when the bundle ships.** A refund is **never one click and never an edit**: it is *asked for*, *approved* and then *marked as paid*, and every step is a row (`centre_refunds` = the immutable request; `centre_refund_events` = append-only approved / paid / cancelled), audited with the names, references and reasons hidden. **The money only moves on the ledgers when it is marked paid**; until then it is *reserved*, so nothing can be refunded twice or beyond what is held, and no balance can go below zero. TutorDeck records the refund; it never sends the money. The centre's settings now work: *Refunds are approved by* = the owner / staff who handle that kind of refund / someone other than the person who asked (four eyes, the owner included); *When a student leaves, TutorDeck suggests* = refund it all / keep it against unpaid invoices and refund the rest / an admin decides (only a suggestion, the person can change the amounts); *Notice needed to get the deposit back* (0 = never keep it): less notice than that many days suggests keeping the deposit (the day notice was given is typed on the form). **Deposit refunds** wait until the student's last lesson day has passed and their final invoice is issued (no draft, no un-invoiced lesson, no charge pending). They are asked for by the owner or staff who issue invoices (the owner's rule: waiving or refunding a deposit); family-credit refunds by the owner or staff who record payments. A *taxable* deposit gives its GST back with the refund (counted in `centre_revenue_totals`) and can't be kept against invoices; a kept (forfeited) deposit is reported on its own line and needs no payment, so it is complete when approved. **Using family credit**: *Use credit on an invoice* pays the family's open invoice(s) from their credit (no cash is refunded; it is not counted as money received twice; a mistake is undone with *Undo*, see the 2026-11-27 S5b entry; a credit note can't give it back). **Screens**: Money gets a fourth tab, **Refunds** (open ones first, each with its statement and the one next step), the student's deposit sheet gets *Release or refund the deposit*, and an invoice sheet gets *Use or refund the family's credit*. Pressing any button twice does nothing twice (a request key per form; approve / pay / cancel answer "already"). A reference can't contain a whole account or PayNow number (8+ digits in a row is refused). Tested: `bash tests/sql/run.sh` (new `centre_refunds_test.sql`: every approver value, every release value, taxable and untaxed deposits, the notice edge, over-refund, double press, permissions, append-only, audit), `node --test tests/*.test.js` (new `centre-refunds-core.test.js`), browser check `node tests/centre-refunds.check.js` at 390 px. **Not built yet (still on the T4 plan):** moving a deposit between students, adjusting a deposit, a numbered refund statement document, and the *keep against fees at the owner's request* / *final month* / *top-up* settings (still marked coming soon).
- **2026-11-26 — Refundable deposits for centres: Money > Deposits, a separate deposit invoice with the first run (T4 step S4, v350; no PR yet).** **Run `db/migration_centre_deposits.sql` on DEV after `migration_centre_payments.sql` (undo: `_down`, which also puts the S1/S2 functions back); LIVE only when the bundle ships.** A deposit is **money held for the family, not income**: it has its own ledger, carries no GST by default (a `taxable` flag on each deposit lets an accountant's answer change that), and **no revenue figure ever includes it** (`centre_revenue_totals` leaves deposit invoices and the cash that paid them out and reports them on separate lines). The centre's settings now work: *Deposit* = none / a fixed amount / a percentage of the student's first month (50% for the first managed centre), *GST on the deposit*, *invoiced with the first lesson invoice* (the "before the first lesson" choice stays coming soon and the run says so), and *who may waive* (owner / staff who issue invoices / nobody); the refund and release options stay coming soon (step S5). **The invoice run** now raises, with a student's first run only, one separate "Refundable deposit" invoice (percent = that share of the student's non-trial lessons that month, frozen the first time it is worked out and never recomputed when fees change; fixed = the fixed amount; none = nothing; a trial-only student or a family held back gets none; a second run adds nothing; a discarded deposit draft comes back at the same frozen amount). It shares the one gap-free invoice number series and is paid like any invoice: recording the payment writes the ledger. **Money > Deposits** (third tab): "Deposits held" total, one row per student (held / part-paid / not paid yet / draft / waived), one student's ledger, **waive with a reason** (a draft is discarded, an issued one is credited for the unpaid rest) and, for the owner only, **an opening balance** for a deposit collected before TutorDeck. Also in the same migration, for the CSV import (T33 plan): invoice kind **`opening`** (an old invoice that keeps its old number and never touches the counter) and a nullable **`students.start_date`**. Fixed two Money page bugs found on the way: the tabs stayed disabled after pressing Create/Approve, and recording a payment on an invoice opened from another tab threw an error. Not built (S5): refund, release, forfeit, transfer, adjustment, top-up. Tests: `tests/sql/centre_deposits_test.sql` (every mode, frozen percent, trial, first run only, liability-not-revenue, taxable flag, opening kind, permissions, cross-centre, audit redaction), `tests/centre-deposits-core.test.js`, browser check `tests/centre-deposits.check.js`.
- **2026-11-26 — B4-FIX: "Record payment" works again, plus small fixes from testing bundle 4 (v346).** **DEV needs two SQL files, in this order: `db/migration_payment_fix.sql`, then `db/migration_reassign_link.sql`** (each safe to run twice; undo files `_down.sql`; LIVE only when shipping). Cause of the payment failure: `centre_record_payment` cleared its scratch table with `delete from _td_pay_open;` (no WHERE). Supabase's API layer refuses any DELETE/UPDATE without WHERE (SQLSTATE 21000, "DELETE requires a WHERE clause"); the throwaway test database doesn't, so tests passed. The new migration is the same function with `where true`. New tests: `tests/sql/payment_fix_test.sql` (scans every function for DELETE/UPDATE without WHERE, fails on the old function; records payments in the demo shape: part, exact, overpayment into credit, two in one transaction) and `tests/migrations-safeupdate.test.js` (same rule over every migration file). The screen now names known database errors in plain words instead of the bare "Something went wrong". Also: the Money subtitle follows the open tab; the Money tab row no longer shows a small vertical scrollbar (dark mode, desktop); on the holiday picker, Monday substitute days that "Select all" leaves alone carry a "Substitute day, not ticked" tag; the student search has a one-line hint saying what it searches; "Your centres" now lists the centres under that same heading; reassign with "also make them the assigned tutor" keeps the old tutor's link when they still teach the student in another weekly slot or upcoming lesson (label says so; `migration_reassign_link.sql`); and staff logins re-read their permissions on every page load, so a tab the owner switched off (e.g. Money after removing Issue invoices) disappears at once instead of up to 12 hours later (the permission list was remembered for 12 hours).

- **2026-11-26 — DEV apply pack finds the demo centre by its members, not its name (T43, no version bump).** The pre-check, the safety stop and the demo staff-logins part (also `db/seed_dev_demo.sql`) now pick the centre where `tutor.one@` and `tutor.two@example.test` are active tutors and `centre.owner@example.test` is the owner (so a renamed centre works); none = `MISSING`, several = `AMBIGUOUS` stop; "NEW OBJECTS ALREADY THERE" is information only. Regenerated with `python3 tools/build-dev-pack.py`.
- **2026-11-26 — Test bundle 4 merged into one branch (v345, T40).** `claude/bundle-4` = t4-s0 settings + the whole T3 centre-staff chain (Home, Students, Attendance, Charges, Trials, Timetable, Slots, Reassign) + T6.1 tutor Schedule + T4 money (S1 tables, S2 invoice run, S3 payments) + T24c tutor profile / payout / payout permission + T7.2 invite emails + T30/T31a/T36 centre billing. **Run `docs/orchestrator/dev-apply-pack.sql` on DEV first** (20 migrations in the order of `tests/sql/run.sh`, plus the two demo staff logins; steps in `dev-apply-pack.md`; rebuilt by `python3 tools/build-dev-pack.py`); LIVE untouched. Cross-branch fixes: test data that two branches both used (student ids, a sample UEN, the invoice prefix in `tests/sql/org_test.sql`) no longer collide, and the first centre's name is gone from tests. Owner click-through: `docs/orchestrator/BUNDLE-4-TEST-LIST.md`. One `?v=345` on every page.
- **2026-11-27 — Centre import, stage A: Import now, Undo, History (v346).** **Needs `db/migration_import.sql` run first (after org_separation); undo: `migration_import_down.sql`.** Owner-only and create-only: the Import page (wizard step 9 / Settings) now asks the database to check the checked rows (`import_dry_run`, writes nothing), then after a consent tick and a "download your data first" note, `import_commit` creates families, guardians, students, tutor *invitations* (no login, no email) and weekly lessons in ONE all-or-nothing transaction. Same file twice creates nothing (matched on the owner's own codes); changed rows are skipped with a warning, never overwritten. Each commit is a batch that can be **undone for 7 days**: undo removes only rows nobody has since edited, marked or invoiced and reports what was left and why. One audit row per commit/undo (counts and file hashes, no names). New centre setting **Billing starts from** (billing step; `org_billing_start(org)`): the invoice run must ignore lessons before it. Adds `students.online_link`, `students.start_date`, `recurring_slots.taught_by`. Past lessons, deposits, unpaid invoices and pay rates are not imported yet. Tests: `bash tests/sql/run.sh` (import_test.sql, 400 students / 200 tutors commit in about 0.5 s), `node --test tests/*.test.js`, `node tests/import-page.check.js`.
- **2026-11-26 — Centre data import, step I0 (T33): templates, file checker and report, no database yet (v345).** New `assets/js/import-core.js` (pure CSV reader, six templates, validator with line / column / fix for every problem, dry-run totals in integer cents) and `assets/js/import-page.js`; the owner of a centre gets them in wizard step 9 and in Settings, Import (staff, tutors and solo tutors see nothing). Files are read in the browser tab and never uploaded or stored; "Import now" is disabled until the next step. Tests: `tests/import-core.test.js`, shared cases `tests/fixtures/import-cases.json`, fake-data generator `tests/fixtures/make-import-fixture.js` (400 students / 200 tutors / 1,640 lessons). Nothing to run in Supabase.
- **2026-11-26 — Vercel now builds only `dev` and `main` (T39).** `vercel.json` gained `git.deploymentEnabled` (`"**": false`, `main` and `dev` true), so `claude/*` and `feature/*` branches no longer get preview builds. No code or database change; the Stripe sandbox webhook must point at the `dev` address. Steps: `docs/orchestrator/T39-vercel-steps.md`.
- **2026-11-26 — Checks now run only before going live (T38, no version bump).** `.github/workflows/checks.yml` (unit + database + smoke tests) now runs only on pull requests into `main` and when started by hand (Actions tab → Checks → Run workflow), not on every push or on pull requests into `dev`, to save GitHub Actions minutes now the repo is private. Repeated pushes to a PR into `main` cancel the older run. Same tests, nothing weakened; the nightly backup is unchanged. Workers run the tests locally before pushing; the orchestrator starts the manual run before an approved bundle merges.
- **2026-11-26 — Docs only (T28): the plans, the current board, the Product Guide, an index of every unmerged branch and a facts sheet for the Service Agreement are now on `dev`.** New: `docs/INDEX.md`, `docs/business/SERVICE-AGREEMENT-FACTS.md`, `docs/product/` (Product Guide), the T2/T3/T6/T7/T21/T24b plans and reports, the DEV apply pack, and the current `docs/orchestrator/BOARD.md`. No code, no migrations, no deploy-relevant change, no `?v=` bump.
- **2026-11-26 — Billing start date and an agreed first-month number per centre (T36, v320).** **Needs `db/migration_centre_billing_start.sql` (after `migration_centre_billing_method.sql`; DEV first, LIVE before the code ships; undo: `_down.sql`).** A centre in a free pilot, or in its first billed month, would have been charged from last month's real count. New on the centre plan: `billing_starts_on` (always a 1st; empty = nothing changes), `first_month_billable_override` (the agreed starting number, first billed month only) and `billing_start_reason`; only a platform admin sets them, through `org_set_billing_start(org, start, number, reason)` (reason required, audited), and never once a snapshot exists for the start month or later. The monthly job (`api/billing-cron.js`): months **before** the start are still recorded, for information, as **not billable** (`billable = false`, `waived_reason = 'pilot'`, fee 0; Stripe is never contacted); the **first** billed month with an agreed number counts that number (rounded to the nearest 10, halves up, like any count; the snapshot keeps the real count in `active_students` and the number used in `override_students`); every later month uses the normal rule; a second run does nothing and a closed month is never recomputed. **Organisation → Plan** says "Billing starts on …", "Pilot: not charged" and "Agreed starting number". Tests: `node --test tests/*.test.js` (all six cases, with fakes), `bash tests/sql/run.sh` (admin-only, reason, closed months, undo), browser check `node tests/centre-billing-start.check.js`. Platform invoicing is still T31b.
- **2026-11-26 — Two ways for a centre to pay TutorDeck: Stripe (default) or invoice + PayNow, and a "Contact us" card (T31a, v305).** **Needs `db/migration_centre_billing_method.sql` (DEV first; undo: `_down.sql`).** New `org_plans.billing_method`: `stripe` (default, as before) or `invoice` (managed: TutorDeck invoices the centre and it pays by PayNow). Only a TutorDeck platform admin can switch a centre, through `org_set_billing_method(org, method)` (audited), normally after the centre contacts us. For `invoice` centres the monthly fee job (`api/billing-cron.js`) only **records the fee snapshot** (same rules: once a month, written last, closed months never recomputed, `?dry=1`) and never calls Stripe or needs a Stripe subscription; `api/billing.js` refuses their portal/card/checkout with 403 `centre_invoice` ("contact us") and the Stripe webhook ignores events for them. `stripe` centres and solo tutors behave exactly as before. **Organisation → Plan** keeps the fee formula, examples and last six counts, tells an `invoice` centre "Your account is billed by invoice and PayNow", and shows every centre a "Want a hand? Contact us for assisted setup, invoicing and PayNow" card with a Contact button (`tutordeckadmin@gmail.com`, one constant in `assets/js/contact.js`). Self-serve Stripe checkout for centres was never built (centre subscriptions are created by hand, see CLAUDE.md). Platform invoicing is planned separately (T31b). Tests: `node --test tests/*.test.js` (both methods, with fakes), `bash tests/sql/run.sh` (setter is admin-only, default stripe, audited, undo), browser check `node tests/centre-plan.check.js`.
- **2026-11-26 — Centre fee is now S$100 + S$0.50 per billable student (T30; was S$0.40).** **Needs `db/migration_fee_050.sql` (DEV first; undo: `_down.sql`).** New centres start at 50c, and centres still on the old default move to 50c; a custom price is never touched and billed months keep their amounts. Examples: 98 students → 100 billable → S$150, 250 → S$225, 405 → 410 → S$305. The Stripe price `centre_student_monthly` must be replaced by hand with a S$0.50 one (steps: `docs/orchestrator/T30-stripe-steps.md`), otherwise the monthly job refuses with `price_mismatch`. No page code changed (the Plan tab reads the stored plan), so no `?v=` bump.
- **2026-11-25 — Invite emails through Brevo + Resend invite (T7.2, v273).** New `api/send-invite.js` (+ `api/_brevo-lib.js`) emails a tutor/staff invite after `org_invite`: sender `noreply@tutordeck.com.sg` with the centre in the display name ("Alpha Tuition via TutorDeck"), reply-to `tutordeckadmin@gmail.com`, a one-time Supabase recovery link that opens `/reset?welcome=1` (24 h). Previews email only `@tutordeck.com.sg` and `INVITE_TEST_ALLOW`; anything else is logged "blocked in preview" and never sent. The people list shows "Invited N days ago", an amber "Link expired" after 24 h and a **Resend invite** button (owner, or staff admin with Manage tutors; 1 per 10 min, 5 per day per invite, audited). `/reset` now uses the sign-up password checklist and breach check; invited logins are linked on every page (`org_claim_invites` in `requireAuth`, not only on /org). **Needs `db/migration_invites.sql` (DEV first; undo `migration_invites_down.sql`; LIVE only when shipping, after the org migrations) and Vercel env vars `BREVO_API_KEY` (+ optional `INVITE_TEST_ALLOW`, `BREVO_INVITE_TEMPLATE_ID`); owner steps in `docs/orchestrator/T7-owner-steps.md`, email templates in `docs/orchestrator/t7/`.** Tests: `tests/invite-email.test.js`, `tests/invite-status.test.js`, `tests/sql/invites_test.sql`, browser check `node tests/invites-page.check.js`.
- **2026-11-25 — Centre side of tutor payout details: a new permission and the list (v281, T24c step 4).** On the centre's People tab (`/org`, Users and permissions) each tutor now has a Payout line: method and last four digits only (•••••5432), an amber "Changed 25 Nov" chip for 7 days after the tutor changes it, and a Reveal button that asks first and is written to the audit log (who revealed whose and when, never the number). New staff permission **"See tutors' payout details (PayNow, bank)** (`view_payout_details`, owner always, staff only if ticked); staff without it see only "provided / not provided"; tutors see nothing of each other. Database: `db/migration_payout_permission.sql` (+ `_down`; run after `migration_tutor_payout.sql`) with `org_tutor_payouts`, `org_tutor_payout_status`, `org_reveal_payout`; `org_update_member` now also refuses an unknown permission name. Tests: `tests/sql/payout_permission_test.sql`, permission-list check in `tests/org-settings.test.js`.
- **2026-11-25 — Payout details for tutors who work under a centre (v274, T24c step 3).** New block on `/tutor-settings`: choose PayNow mobile, PayNow UEN or bank transfer, save, see it masked (•••••4567) with Show / Change / Clear. Database: `db/migration_tutor_payout.sql` (+ `_down`, run after `migration_tutor_profile.sql`): append-only table `tutor_payout_details` with row-level security and no policy, and four functions (`tutor_my_payout`, `tutor_save_payout`, `tutor_clear_payout`, `tutor_reveal_payout`) that only touch the caller's own centre membership; every Show is audited with the masked value only, never a full number or name. Nobody else can see these details yet (the centre's list is step 4). Tests: `tests/sql/tutor_payout_test.sql`, `tests/tutor-settings-core.test.js`, `tests/tutor-settings.check.js`. Applied to DEV: not yet.
- **2026-11-25 — Your settings for tutors who work under a centre: profile and change password (v273, T24c steps 1–2).** New page `/tutor-settings` (`tutor-settings.html` + `assets/js/tutor-settings.js`, pure checks in `assets/js/tutor-settings-core.js`), reached from "Profile & password" on My lessons (and "My tutor profile" in More for logins that also have their own students). A tutor edits their name (saved for one centre, or all with a tick) and an optional Singapore mobile number, sees their login email (read-only), changes their password (same checklist and "Still needed" wording as sign-up, current password re-checked first; a login with its own students is told it changes for both) and signs out. `/settings` stays closed to tutor-only logins; only `/tutor-settings` is added to their allowed pages. Database: `db/migration_tutor_profile.sql` (undo `_down`) adds `memberships.phone` and two functions, `tutor_my_profile()` and `tutor_save_profile(...)`, that read and write only the caller's own tutor membership (name, phone); no table access is added. Tests: `tests/sql/tutor_profile_test.sql`, `tests/tutor-settings-core.test.js`. DEV only; not on LIVE.
- **2026-11-26 — Payments, credit notes and the invoice link for centres (T4 step S3, v340).** **Run `db/migration_centre_payments.sql` on DEV after `migration_centre_invoice_run.sql` (undo: `_down`); LIVE only when the bundle ships.** Money now has an *Invoices & payments* tab: status chips (issued, part-paid, paid, overdue, void) with filters; in an invoice, *Record payment* (part payments, overpayment kept as family credit or marked to refund, oldest invoice first), *Reverse* (a wrong payment is never edited), *Issue credit note* (own CN- number series, GST by the shared function), *Copy link* (secret link to the new public page `pay`, with the centre's PayNow QR) and *Send on WhatsApp* (the centre's own wording, new setting). Uses the centre settings `payments.partial_payments` and `payments.overpayments`. Tests: `tests/sql/centre_payments_test.sql`, `tests/centre-payments-core.test.js`.
- **2026-11-26 — Money > Invoice run for centres (T4 step S2, v330).** **Run `db/migration_centre_invoice_run.sql` on DEV after `migration_centre_money.sql` (undo: `_down`); LIVE only when the bundle ships.** New Money tab (people with "Issue invoices"): pick a month, preview who is ready and who is held back ("charge pending: <student>" holds back only that family, or that student when invoices are per student), create drafts (running twice adds nothing; a lesson is billed once), approve one or all (number from the gap-free counter, due date from settings, then frozen). Built models: postpaid lessons and a fixed monthly fee; the rest say "coming soon". Sibling discount, registration/materials fees once per student and GST once per invoice come from the centre's settings. Lessons past their day but not marked yet are left off with a warning (they do not hold the family back). About 400 students previews in ~0.1 s (`bash tests/sql/invoice_run_perf.sh`). Tests: `tests/sql/centre_invoice_run_test.sql`, `tests/centre-money-core.test.js`, browser check `node tests/centre-money.check.js`.
- **2026-11-26 — Centre money tables, database only (T4 step S1; no screens, no version bump, no PR).** **Run `db/migration_centre_money.sql` on DEV first (undo: `migration_centre_money_down.sql`); LIVE only when the bundle ships.** New tables for centre invoices, lines, payments, payment allocations and a gap-free number counter, all read-only for browsers and closed to solo tutors; issued documents cannot change, payments are reversed rather than edited, GST is computed in SQL with the same worked examples as `money.js` (`tests/gst-vectors.csv`). Tests: `tests/sql/centre_money_test.sql`.
- **2026-11-27 — The online lesson link, and tutors who ASK before anything changes, if the centre wants it (v348, T6 steps 5 and 6; branch `claude/t6-4-link-propose`, no PR yet).** **Run `db/migration_tutor_link_propose.sql` on DEV after `migration_tutor_own_lessons.sql` (undo: `_down.sql`; DEV first, LIVE only when shipping, before the code).** (1) *Online link:* new `lessons.online_link` (the link of one lesson; the student's usual link already existed). https:// only, no spaces, 500 characters, anything else (`javascript:` too) is refused by the table and by every function. Staff set it always (`staff_set_lesson_link`; the Timetable lesson sheet has a “Set a link for this lesson” button; the student's own link is still on the Students page); a tutor sets it only when the centre switched on “A tutor may set the online lesson link” (now built, was “soon”), only for their own student / a lesson still to come (`tutor_set_link`). Everyone sees the lesson's own link, else the student's. A link change is not counted in the monthly limit. (2) *Tutors ask:* the centre setting “Tutors ask, and an admin approves” (`tutors_propose`) is now built. Every tutor action (move, put back, cancel, add a lesson, add / change / stop a weekly slot, Create lessons, set a link) checks every rule exactly as if it were happening and then writes a REQUEST instead (table `schedule_requests`, no browser access; one waiting request per thing). The tutor sees “Waiting for approval” on the lesson, a **My requests** list on the Schedule (waiting, approved, declined with the reason, taken back, ran out, no longer possible) and can take a waiting request back. Staff with Manage timetable see **Waiting for you** on the centre Home and a Requests list (`centre?id=…&tab=requests`) with Approve / Decline (a reason is required to decline). Approving applies the change once, after re-checking every rule at that moment (still the tutor's own lesson, not marked / paid / invoiced, not past, no clash, the notice, the monthly limit, holidays); if it no longer applies the request says why and nothing changes. Approving twice is harmless. Requests run out after a setting (**Requests run out after N days**, default 14, 1-90; checked lazily, no timer). Waiting requests use up the tutor's monthly changes. Everything is audited (`schedule_request_*` plus the usual `tutor_*` rows with the tutor as actor). Tutors never see or set a price. Tests: `tests/sql/tutor_link_propose_test.sql` (370 checks), `tests/tutor-requests-core.test.js`, `tests/tutor-core.test.js`, `tests/org-settings.test.js`, browser check `tests/tutor-schedule.check.js` + `tests/centre-home.check.js`.
- **2026-11-27 — Tutors can add their own lessons, keep their own weekly slots and press "Create lessons", if the centre allows it (v347, T6 steps 3 and 4; branch `claude/t6-3-tutor-own-lessons`, no PR yet).** **Run `db/migration_tutor_own_lessons.sql` on DEV after `migration_tutor_moves.sql` (undo: `migration_tutor_own_lessons_down.sql`; nothing on LIVE).** Three more of the six "tutors may…" switches are built (`one_off`, `weekly_slots`, `generate`; all off by default; they need "Who edits the timetable" = tutors may change their own lessons; the "online link" switch and "tutors ask, admin approves" stay *soon*). On the tutor's Schedule screen: **Add a lesson** (one assigned student, a day, times, subject, a note; never a trial or a group class), **My weekly slots** (tap one to change or stop it; **Add a weekly slot**) and **Create lessons** (the same generator staff have, for the tutor's own slots only: today to a chosen last day, at most 62 days; pressing it twice, or staff pressing it too, makes nothing twice; holidays and ended students are skipped; nothing inside the centre's notice or in the past). **Price (owner decision):** a tutor never sees or types one. A lesson or slot a tutor makes copies the rate of that student's latest *staff-made* slot or lesson; if there is none it is made with the price empty and flagged, which **holds that family's invoice back** ("charge pending: <student>") until staff confirm it with the new `staff_set_lesson_price` (needs the Issue-invoices permission; there is **no staff screen for it yet**, see the summary of this task). The notice and the monthly limit apply (an added lesson, and each slot add / change / stop, count as one change; "Create lessons" does not). Staff Home "Tutor changes" and the amber flag now also show added lessons, slot changes and one line per "Create lessons" press. Tests: `tests/sql/tutor_own_lessons_test.sql` (295 checks, run by `bash tests/sql/run.sh` with the undo), `node --test tests/*.test.js`, browser check `node tests/tutor-schedule.check.js` (390px).
- **2026-11-27 — Centre owners can export all their data (v355, T35-E; branch `claude/t35-e-export`, no PR yet).** **Run `db/migration_org_export.sql` on DEV last (after `tutor_moves`; it reads `td_payout_mask` from `tutor_payout`; undo: `migration_org_export_down.sql`, run first in the undo chain); LIVE only when the bundle ships. It is NOT in the bundle-5 DEV pack (`tools/build-dev-pack.py` lists it as `LATER`).** Centre owner → Organisation → **Data export** tab: *Download export (ZIP)* builds, in the browser, one CSV per table (families, parents and guardians, students, tutors and staff, lessons, weekly slots, exams, invoices and credit notes with lines, payments and allocations, family credit, deposits and their ledger, refunds, late fees, number counters, settings history, fee plans, support access, audit log: 33 files) plus a `README.txt` with the data dictionary. **Owner only**: tutors, staff (even with every permission), parents, another centre's owner, solo tutors, platform admins (even with a support grant) and anonymous callers get `NOT_FOUND` from the database itself; no service key is ever in the browser. Four functions, no new table: `org_export_catalog()` (the ONE list of exported tables and columns, explicit column lists, 3 tables excluded each with a written reason), `org_export_start(org, full_payout)` (audits who / when / tables / expected row counts, never data; at most 12 starts per centre per hour), `org_export_page(org, job, table, after, n)` (one keyset page, n ≤ 5000, only inside the person's own started job of the last 3 hours; whether payout numbers are masked is read from the start row, so unmasking can't be asked for without an audit row first) and `org_export_finish(org, job, counts)` (audits the counts the browser wrote and whether they match the database's own). Never exported: passwords, tokens, login ids (every "who" column shows the person's name, or "Former member"), Stripe ids, invoice share links, Google / mail-provider ids, other centres' rows; the audit log's before/after copies have secret keys and login ids stripped. **Payout bank / PayNow numbers and holder names are masked (•••••1234) unless the owner ticks "Include full payout numbers" and confirms; that is audited (`org_export_payout_full`).** The screen says the file holds families' contact details (PDPA). CSV rules: UTF-8 with BOM, CRLF, `*_cents` columns get an exact `*_dollars` column, text starting `= + - @` gets a leading apostrophe. Large centres: pages of 1,000 (wide tables) / 5,000 rows, streamed into the ZIP and deflated per table (400 students, 200 tutors, 72,000 lessons, 100,000 audit rows: 205 requests, worst page under 100 ms on a laptop Postgres, about 10 s in total). The column list lives once in `assets/js/org-export-core.js` and is documented in **`docs/centre-data-export-dictionary.md`** (generated: `node tests/gen-export-dictionary.js`; a test fails if it drifts from the code or from the SQL catalogue). Also `docs/orchestrator/T35-backups-checklist.md` (owner's backup/restore checklist) and `docs/orchestrator/T35-closure-design.md` (closing a centre: design only, not built). Tests: `tests/sql/org_export_test.sql` (every role, solo, other centre, mask on/off, paging, empty tables, secrets, limits), `tests/sql/org_export_perf_test.sql`, `tests/org-export-core.test.js` (incl. a 200,000-row streaming test), `tests/org-export-page.check.js` (390px and desktop, stubbed export functions).
- **2026-11-26 — Tutors can move, put back and cancel their own lessons, if the centre allows it (v346, T6 step 2; branch `claude/t6-2-tutor-moves`, no PR yet).** **Run `db/migration_tutor_moves.sql` on DEV last (after `payout_permission`; undo: `migration_tutor_moves_down.sql`, run first in the undo chain); LIVE only when the bundle ships.** In the centre settings (Tutors and lessons) *Who edits the timetable* now has **Tutors may change their own lessons** (the old unbuilt `tutors_own` is renamed `tutors_direct`; *Tutors ask, an admin approves* stays "coming soon"). Then the owner picks what a tutor may do: **move a lesson (and put it back)**, **cancel in advance**, how many **hours' notice** are needed (default 24), the most **changes per tutor per month** (0 = no limit) and whether staff get a list to tell the family. On the tutor's Schedule a lesson's sheet then offers **Move** (day + start time; the length, so the price, never changes), **Put back to usual time** and **Cancel lesson** (no charge to the family, no make-up credit), each with a reason that is kept. The database refuses, in plain words: not your lesson or not an assigned student (all the same "not found"), a marked, cancelled, paid or invoiced lesson (a tutor is only told "closed", never which), in the past or inside the notice window, over the monthly limit, a centre holiday, a clash with the tutor's own lessons; a class moves or cancels as one, all or nothing. Staff see an amber **Changed by tutor** flag on the Timetable for 7 days and a **Tutor changes** list on Home (needs Manage timetable). New functions `tutor_postpone_lesson`, `tutor_revert_lesson`, `tutor_cancel_lesson`, `staff_tutor_changes`; tutors still have no table access and see no money. Tests: `tests/sql/tutor_moves_test.sql` (205 checks), `tests/tutor-changes-core.test.js`, `tests/tutor-schedule.check.js`, `tests/centre-home.check.js`, `tests/centre-timetable.check.js`. Note: `tests/sql/run.sh` needs the Singapore clock to pass between 16:00 and 24:00 UTC (`PGTZ=Asia/Singapore bash tests/sql/run.sh`): an older money test compares with `current_date`.
- **2026-11-26 — Tutors get a read-only Schedule tab (v335, T6 step 1; no PR yet).** **Run `db/migration_tutor_schedule.sql` on DEV after the T3 migrations (undo: `migration_tutor_schedule_down.sql`, run before the reassign undo); LIVE only when the bundle ships.** A centre tutor sees a new **Schedule** page next to My lessons: their own week day by day (‹ Today › to move between weeks; whole-centre holidays as a grey band; badges for cancelled / moved / covering / trial / attended; tap a lesson for its facts and online link) and their weekly slots. It is read-only: a note says *Your centre handles changes: ask an admin*. New database functions `tutor_my_schedule(from, to)` and `tutor_my_slots()` return only the caller's own rows, never any price, rate, amount, paid or compensation, and refuse staff, owners, parents, solo tutors and strangers. Staff and solo logins do not get the tab. Nothing is editable yet (later T6 steps).
- **2026-11-26 — Reassign a lesson or cover it with a replacement tutor (v325, T3 step 8; no PR yet, bundled with the other centre-staff steps).** **Run `db/migration_staff_reassign.sql` on DEV first (undo: `migration_staff_reassign_down.sql`, run before the slots undo); LIVE only when the bundle ships.** The Timetable's lesson sheet gets **Reassign or cover** for staff with `manage_timetable`: pick a tutor, choose *Cover this lesson only* (the original tutor stays on the weekly slot and the student's assigned tutors; the lesson shows a **Covered by X** chip and remembers who it was meant for in the new `lessons.covered_for`) or *Give this lesson to them* (permanent for that lesson; an explicit tick-box also moves the student's assigned-tutor link), and a reason that is kept in the audit log. The tutor it leaves no longer sees it on My lessons, the new tutor does, and attendance follows the tutor who taught it. The centre's own setting *Admins can give one lesson to a replacement tutor* decides: off = refused with a plain message (a lesson with no tutor can still be given its first one). Never on a lesson that is marked, cancelled, paid or invoiced; a class (lessons sharing a session) moves together or not at all; the new tutor must be an active member of the same centre. New: `staff_reassign_lesson`; `staff_timetable` replaced (same arguments, extra fields). Not built: moving a lesson to another day, tutors editing their own timetable (T6).
- **2026-11-26 — Centre weekly slots with tutors, "Create lessons for the next 4 weeks", assigned tutors and online link (v310, T3 step 7; no PR yet, bundled with the other centre-staff steps).** **Run `db/migration_staff_slots.sql` on DEV first (undo: `migration_staff_slots_down.sql`, run before the timetable undo); LIVE only when the bundle ships.** Timetable gets a **Weekly slots** view (`assets/js/centre-slots.js` + pure `centre-slots-core.js`): add / change / stop a weekly slot with day, time, tutor, student (several = a class), subject and the hourly rate (rate only for people with `manage_timetable`; tutors never see it), and one button, **Create lessons for the next 4 weeks**, that answers in plain words ("12 created, 0 skipped, 2 holidays"). It is safe to press twice (a lesson is keyed on slot + date), skips whole-centre holidays when the centre's "Don't generate lessons on centre holidays" is on (that setting is now built, no longer "soon"), skips students whose lessons have ended, and makes lessons with no tutor when the slot has none. New functions `staff_slots`, `staff_pick_students`, `staff_save_slot`, `staff_stop_slot`, `staff_generate_lessons`, `staff_student_tutors`, `staff_set_student_tutors`, `staff_set_student_link`, `tutor_lesson_links`; new table `student_tutors` (who teaches whom, kept as history, staff only), `recurring_slots.taught_by` / `session_key`, `students.online_link`. The student sheet has an **Assigned tutors** panel and an **Online lesson link**; the tutor sees the link on My lessons. Nothing needs a room, class or branch (remote 1-to-1 centres work). Not built: moving or covering one lesson (step 8), tutors editing their own timetable (T6).
- **2026-11-26 — Centre money settings, step S0 (v315, T4 S0; no PR yet).** **Run `db/migration_money_settings.sql` on DEV (undo: `_down`); LIVE only when shipping.** The setup wizard / Settings now show every option the centre-money plan needs, all marked "Coming soon" because nothing reads them yet: deposits (none / fixed / percent of the first month, GST flag, release, notice, set-off, refund approver), late fees (once / monthly, fixed / percent, cap, grace, how it is added), percentage tutor pay (base, part payments, cancelled lessons), charge for trials, plus "Classes you run" (1-to-1 / group / both; 1-to-1 hides group-only options) and a note on the opening invoice number. The old Deposit and Late fee rows now say "Coming soon" too (they never did anything). `org_validate_settings` checks every new value on save and still accepts older saved settings. Tests: `tests/org-settings.test.js`, `tests/sql/money_settings_test.sql`.
- **2026-11-26 — Centre Timetable, read only: the week day by day, holiday band, no-tutor flags (v300, T3 step 6; no PR yet, bundled with the other centre-staff steps).** **Run `db/migration_staff_timetable.sql` on DEV first (undo: `migration_staff_timetable_down.sql`); LIVE only when the bundle ships.** New page `centre-timetable` (`assets/js/centre-timetable.js` + pure `centre-timetable-core.js`) and one read function `staff_timetable(org, from, to, tutor, branch, student, page, notutor, size)`: any owner or staff member may look, no money and no contact details come back. Week / Day / 14-day views, filters by tutor and student, holidays from the `holidays` table as a grey band, lessons with no tutor in amber, Trial / Moved / Cancelled / attendance chips; the Home "no tutor, next 14 days" tile now opens the matching list. The Timetable tab is no longer "coming next". Notes: lessons have no branch or online-link column yet, so the branch control only chooses which holidays show and the link reads "Not set". Nothing can be edited here (slots and the generator are step 7).
- **2026-11-26 — Centre Trial flag: switch in the attendance sheet, badge, Trial filters (v295, T3 step 5; no PR yet, bundled with the other centre-staff steps).** **Run `db/migration_staff_trials.sql` on DEV first (undo: `migration_staff_trials_down.sql`); LIVE only when the bundle ships.** Owners and staff with `manage_timetable` get a **"This is a trial lesson"** switch in the Attendance lesson sheet (`staff_set_trial`, audit entry with who / when / old / new); staff without it see the **Trial** badge but no switch. Staff can always flag; `lessons.trials_flagged_by` still only governs tutors. A trial lesson is left out of the centre's billable active-student count (the existing `org_active_students_in_month`, now tested both ways). Attendance gets a **Trial** filter and a **Month** view; Students already filtered by Trial (its sheet now points to Attendance); the Home "trial lessons this month" tile opens Attendance on the month with the Trial filter. A lesson from an earlier month says the fee already worked out for that month doesn't change. `staff_lessons` is re-created with the same signature (new `trial` filter + count).
- **2026-11-25 — Centre Charges: confirm what absent / cancelled lessons cost (v290, T3 step 4; no PR yet, bundled with the other centre-staff steps).** **Run `db/migration_staff_charges.sql` on DEV first (undo: `migration_staff_charges_down.sql`); LIVE only when the bundle ships.** The Attendance page gets a second tab, **Charges**, for the owner and staff with `issue_invoices` (anyone else never sees it): the queue of absent / cancelled lessons whose charge hasn't been typed (0 = not charged), a sheet per lesson with the centre's suggestion pre-filled (from `billing.absences.mode`; a person always confirms) and quick buttons Not charged / Full price, and tick-several bulk buttons. The Home "charges to confirm" tile now opens it. Four database functions (`staff_pending_charges`, `staff_set_charge`, `staff_set_charges`, `pending_charge_count`) check the permission, keep the amount between 0 and the lesson's own price, and write an audit entry (who, when, old, new); nothing here creates an invoice (T4). With `compensation_entered_by = tutor` the tutor types it when marking and the lesson never waits here; staff can still type or change one (a change needs a reason). Tests: `tests/sql/staff_charges_test.sql` (every permission, both setting values, all three absence rules), `tests/centre-charges-core.test.js`.
- **2026-11-25 — Centre Attendance: day / week list, mark, correct (v285, T3 step 3; no PR yet, bundled with the other centre-staff steps).** **Run `db/migration_staff_attendance.sql` on DEV first (undo: `migration_staff_attendance_down.sql`); LIVE only when the bundle ships.** New page `centre-attendance?id=…` (the Attendance tab, owners and staff; staff need `manage_timetable` to mark, others can look). Lessons by day or Monday–Sunday week, filters Not marked / Marked and by tutor, server-side paging; tap a lesson for its sheet: tomorrow's lessons show no buttons, today's offer attended / absent / late cancelled / cancelled in time with optional remarks, and a marked lesson offers **Correct** with a REQUIRED reason that goes to the audit log. Staff can always mark and correct whatever `attendance_by` says (that setting only governs tutors). **Integrity hole closed in the database:** the rules "not before the lesson's day (the centre's timezone)" and "never over someone else's mark" now live in a `lessons` trigger, so a direct table write by staff is refused too; the only way over another person's mark is `staff_correct_attendance`. Absent/cancelled marks leave the charge pending (typing it is step 4). Works for remote 1-to-1 centres (no class or room needed). Tests: `bash tests/sql/run.sh` (new `staff_attendance_test.sql`), `node --test tests/*.test.js`, `node tests/centre-attendance.check.js`.
- **2026-11-25 — Centre Students: list, sheet, add, edit, discontinue (v280, T3 step 2; no PR yet, bundled with the other centre-staff steps).** **Run `db/migration_staff_students.sql` on DEV first (undo: `migration_staff_students_down.sql`); LIVE only when the bundle ships.** New page `centre-students?id=…` (the Students tab, for centre owners and staff with `manage_students`; the solo Students page is untouched). Search runs on the server (name, level, family, parent name/email/phone) with paging, so 400+ students are fine; tabs Active / Ended / Trial / All with counts. Tap a student for their sheet: details, family, parents with tap-to-call and email, brothers and sisters, subjects and next lessons (no money); a trial badge is shown read-only. Add a student with a parent (this creates the family in one step), add a brother or sister to an existing family, edit, discontinue with a "lessons run until" date, or bring back. No class, room or branch is needed, so remote 1-to-1 centres work. Everything goes through four database functions (`staff_students`, `staff_student`, `staff_save_student`, `staff_set_student_end`) that check the person, validate and write an audit entry; tutors still have no table access, and still only see a parent's number if the centre switched that on (default off). New students are filed under the centre owner's login so removing a staff login never removes students. 155 new database checks, unit tests and browser checks (phone, desktop, dark).
- **2026-11-25 — Centre Home for owners and staff, and two demo staff logins (v272, T3 step 1; no PR yet, bundled with steps 2-5).** **Run `db/migration_staff_home.sql` on DEV first (undo: `migration_staff_home_down.sql`); LIVE only when the centre-staff bundle ships.** New `centre` page (`centre?id=…`): the centre owner or staff member's Home, showing counts only (no money, no names): lessons today, marked, still to mark, past lessons not marked, lessons with no tutor in the next 14 days, charges to confirm, trial lessons this month and active students. One database function, `staff_home(org)`, decides what each person gets: a section they have no permission for comes back empty (not 0) and the page leaves it out; tutors, parents, strangers and solo organisations all get the same "not found". The centre menu is now Home · Timetable · Students · Attendance · More (Centre settings and Your centres moved into More); Timetable, Students and Attendance carry a "soon" pill and open a clear "Coming next" page, and a staff member only sees the tabs their permissions allow (students → Students; timetable → Timetable and Attendance). A staff login with no students of their own now lands in the centre like an owner does (their empty personal organisation is hidden). `db/seed_dev_demo.sql` adds `centre.staff@example.test` (every staff permission) and `centre.frontdesk@example.test` (students only), same password as the others, and can now be run again safely (it only adds what is missing). 29 new database checks (every permission case), unit tests for the menu, browser checks on phone and desktop in light and dark.
- **2026-11-25 — Test bundle 3 merged into one branch (v270, T25).** Sign-up password checklist (T23, v265), Settings closed to tutor-only logins (T24, v266), current organisation + switcher (T12b, v267), Singapore holiday library in the centre wizard (T18b, v268) and solo pages filtered by current organisation with a centre menu (T12c, v269). No new database migrations (org_separation is on DEV only, not LIVE). Version numbers unified at v270.
- **2026-11-25 — Singapore public holiday library in the centre wizard (v268, T18b).** Centre setup step 2 / Settings → Branches, rooms and calendar has a "Singapore public holidays" list for 2026 and 2027 (`assets/data/sg-public-holidays.json`, copied from the MOM page, read on 2026-11-25, page "Last Updated 19 June 2026"). Nothing is ticked by default and nothing is applied at sign-up; ticking a day inserts a normal one-day `holidays` row, un-ticking deletes it, a day that already has a row shows ticked, and "Select all for {year}" / "Clear" work per year (Monday substitutes are never in "Select all"). Holidays still do not skip lessons (a later step). Logic in `assets/js/holiday-library.js`; tests `tests/holiday-library.test.js`; browser check `node tests/holiday-library.check.js` (DEV only, leaves no rows behind). No SQL.
- **2026-11-25 — Solo pages now read and write only the current solo organisation; a centre gets its own menu (v269, T12c, steps 3+4 of T12).** Every read of students, lessons, slots, exams and invoices on the solo pages (Home/Insights, Calendar, Planner, Roster, Student, Exams, Ledger, Invoices, Settings) goes through `TL.scope(...)` and every insert through `TL.orgFields(...)` (`assets/js/org-scope.js`, tests in `tests/org-scope.test.js`): with a known solo organisation it adds `org_id = <mine>` (a null `org_id` still counts as mine until LIVE is checked); with no known id (organisation tables missing, as on LIVE today) it adds nothing, so solo tutors see exactly what they saw before. When the current organisation is a centre the menu is *Centre home · Centres · Settings* and any solo page's address redirects to the centre home (`/org?id=…`; a centre tutor goes to My lessons). Every call site: `docs/orchestrator/T12c-notes.md`.
- **2026-11-25 — Every login now has a "current organisation", and people with more than one get a switcher (v267, T12b).** `TL.org()` (in `assets/js/app.js`, pure choosing logic in `assets/js/org-current.js`) answers "which organisation am I working in?": the one you picked, else your own solo tuition, else your only centre; any error or doubt means your solo organisation, as today. If you belong to more than one organisation, a small name chip appears in the top bar (at the top of the page on phones); choosing another one remembers the choice (per user, on this device) and opens that organisation's page (solo: Home; centre: its centre page; a centre where you are only a tutor: My lessons). Single-organisation tutors, including every live solo tutor, and centre tutors with the tutor-only menu see nothing new. **No page filters by the current organisation yet** (that is the next step, so for now the switcher changes where you land and what the chip says, not the lists). Unit tests: `tests/org-current.test.js`; browser check: `node tests/org-switcher.check.js` with `python3 tests/server.py 8765`. **A centre owner whose own solo tuition has no students** (the empty one made at sign-up) now defaults to the centre: Home sends them to the centre page and they get no chip for the empty shell; a solo tutor with students is never moved, and any doubt or error keeps solo. No SQL.
- **2026-11-25 — Settings closed to tutor-only logins (v266, T24).** A login that is only a centre tutor typing the Settings address now goes to My lessons like every other solo page (owner's rule: Settings is for solo, both and centre owner/staff). Solo, both, owner/staff and any doubt/error are unchanged. Test updated in `tests/tutor-redirect.test.js`.
- **2026-11-25 — Sign-up password rules as a checklist (v265, T23).** On Create account, all five rules are listed under the password field (8 characters, lowercase, uppercase, number, symbol); each starts as a grey empty circle and becomes a tick with teal text as you type. A refused submit turns the unmet lines red. Rules come from `assets/js/password-rules.js` (new `checklist()`).
- **2026-11-24 — Test bundle 2 merged into one branch (v264, T22).** Sign-up password rules (T19), tutor-only redirect (T15, v262), card on the plan card (T20), the cross-organisation database guard `db/migration_org_separation.sql` (T12a; **applied to DEV only, not LIVE**; LIVE order: foundation → billing → attendance → tutor_access → org_delete → function_lockdown → org_separation) and six unread settings marked "coming soon" (T18a, v263). All pages now share `?v=264`.
- **2026-11-24 — Centre settings no longer promise make-up credits or holiday skipping (v263, T18a).** Nothing in the app reads "Makeup lessons allowed", "Makeups per period", "A makeup uses a credit", "Warn parents when credits fall to", "Credits expire after" or "Don't generate lessons on centre holidays", so the wizard and Settings now show them greyed out with "Coming soon" and a plain line ("Make-up credits come in a later update; for now a make-up is added as a normal lesson."). Saved values are untouched and still valid; no SQL change. Test added in `tests/org-settings.test.js`.
- **2026-11-24 — The plan card shows the card on file (v263).** Settings → Your plan now says e.g. "Visa ending 4242, expires 08/2029" or "No card on file" (amber if it expired or runs out within 60 days), with an "Update card" link to the Stripe customer portal. `api/billing.js` has a new owner-only `card` action that reads the card live from Stripe (customer default → subscription default → any saved card), so it stays in sync with the portal and nothing is stored; the browser only ever receives brand, last 4 and expiry. No SQL, no new Stripe webhook events. Not yet tried against the real Stripe sandbox. Browser check: `node tests/plan-card.check.js`.
- **2026-11-24 — Centre tutors who type a solo page's address now land on My lessons (v262).** A login that is only a centre tutor (no students of their own) used to be able to open /students, /ledger, /planner, /invoices, /exams, /org and so on by typing the address (empty pages, as if half set up); only Home and Insights redirected. The check now sits once in `TL.requireAuth` (`TL.tutorOnlyRedirect` in `assets/js/app.js`), so every page, including future ones, is covered. Only a confirmed "tutor-only" login is moved; solo, both and any doubt or error stay as they were. **Settings stays reachable** for them (two-factor sign-in, "Download my data", "Delete my account" live only there). New unit test `tests/tutor-redirect.test.js`.
- **2026-11-24 — Sign-up password check now matches Supabase (login.html + new `assets/js/password-rules.js`, no version bump).** Required: 8+ characters, a lowercase letter, an uppercase letter, a number and a symbol. The "Still needed" line lists exactly what is missing and "✓ Looks good" shows only when all are met; the submit check uses the same rules. The rules live in one list (`RULES`/`MIN` in password-rules.js); symbols are Supabase's fixed list `!@#$%^&*()_+-=[]{};'\:"|<>?,./`~` (a space or an accented letter does not count). Supabase's `weak_password` translation stays as a fallback. Tests: `tests/password-rules.test.js` (in CI), browser check `node tests/password-hint.check.js`.
- **2026-11-24 — Clearer password feedback on sign-up (login.html, no version bump).** The hint under the password box now updates as you type ("Still needed: at least 8 characters (3 more)" → "✓ Looks good"), the submit error says what is missing instead of a generic line, and Supabase's server-side `weak_password` rejection is translated into plain words (length / mix of characters / found in a breach). Inline JS only, no asset changes. Browser-tested on desktop and phone width; fixed the "✓ Looks good" line staying grey (it is now teal, as intended).
- **2026-11-24 — Previews now use the DEV database; only the real site uses the real one (v260).** Until now every preview, the `dev` branch and local testing read and wrote the real students' data. `assets/js/config.js` now chooses by address: the production addresses (www.tutordeck.com.sg, tutordeck.com.sg, tutordeck.vercel.app and its two aliases) use the real database; **everything else uses the DEV one (dummy data), including any address nobody listed**, so a mistake can only fail safe. Test builds show a small "Test version · dummy data only" tab and skip the bot check. The server functions follow the same rule (Preview settings point at DEV; only the production deployment falls back to the real project). `db/seed_dev_demo.sql` gives DEV five demo logins (password `Demo-Pass-2026`): a centre owner, two centre tutors, a solo tutor on the free plan with 5 students, and a solo tutor who also teaches at the centre. Checked in a real browser for all five production addresses and look-alike addresses (`tutordeck.vercel.app.evil.example` gets DEV). Before shipping this to production, confirm `www.tutordeck.com.sg` still shows no test tab and signs in as before.
- **2026-11-24 — Absent and cancelled lessons are charged the way they always were; the centre decides who flags trials and who types the charge (v259).** **Run this version's `db/migration_org_foundation.sql` (validation) and `migration_tutor_access.sql` on DEV first.** At a centre, marking a lesson now sets its status the way the app already bills: *attended* = done; *absent* and both cancellations = cancelled, charged at its **compensation**: a number typed when marking it, **0 if the family isn't charged**; left empty it means "charge pending" and the tutor sees "an admin still needs to set the charge". Sign-up step 7 has two new choices: who types that charge (an admin by default, or the tutor, capped at the lesson's own price) and who flags trial lessons (an admin by default, or the tutor). The My lessons sheet shows a *Charge for this lesson (S$)* box only when the centre has tutors type it, a plain note otherwise, and a *This is a trial lesson* tick-box only when allowed. Solo tutors' lessons never change status when attendance is set. Tests also now check by type and exact name that the tutor screen can never be sent a price, amount or paid column.
- **2026-11-24 — The centre decides how tutors mark attendance (v258).** **Run this version's `db/migration_org_foundation.sql` (validation) and `migration_tutor_access.sql` on DEV first.** New choices in sign-up step 7 *Tutors and lessons*: how many days after a lesson tutors can mark or change attendance (default 14, 1–60); whether cancellations (in time / late) are marked by an admin (default) or the tutor; and "lesson remarks are required" now actually works (a lesson can't be marked attended without remarks; absent and cancelled never need them). The My lessons sheet shows only what the centre allows, and says when remarks are required. Rules like these are read as of today, so changing a setting applies to every lesson from then on. Options that aren't built yet (tutors editing their own lessons, emailed remarks reminders) are marked "coming soon" in the setup screens instead of looking like they work. The principle behind this is now in CLAUDE.md.
- **2026-11-24 — Centre tutors get a "My lessons" page (v257).** **Needs `db/migration_tutor_access.sql` (this version's copy, with `can_note`) run first; until then the page shows a plain "not available" message and nothing else changes.** New `tutor` page: *To mark* (earlier days still waiting, oldest first), *Today*, *Coming up*, *Earlier*; tap a lesson for a bottom sheet with Attended / Absent and three note boxes (topics, homework, remarks), the remarks deadline, and a plain-words reason whenever something is locked (admin marks attendance at this centre, someone else already marked it, too long ago, cancelled, not yet its day). Only changed fields are sent; the database's refusals are shown as kind sentences, never raw. A login that is only a centre tutor (no students of their own) gets a one-item menu and Home sends them to My lessons; a solo tutor who also teaches at a centre finds My lessons in More; every other login sees exactly the menu it had. Checked in a real browser on phone and desktop, light and dark, including the accessibility check (an amber badge needed a darker shade to pass contrast).
- **2026-11-24 — Centre tutors: who teaches a lesson, and a safe way to see and mark it (database only, no version bump).** **Needs `db/migration_org_foundation.sql` and `migration_attendance.sql` first; run `db/migration_tutor_access.sql` on DEV first (undo: `migration_tutor_access_down.sql`).** Adds `lessons.taught_by` (the tutor, in the same organisation), `session_id`, and who/when attendance was marked. A centre tutor gets **no table access at all** (lessons also hold what parents pay, and row-level security can't hide columns). Two functions only: `tutor_my_lessons` (their own lessons, student name + level, parent phone only if the centre's setting allows; no rate, amount or paid) and `tutor_mark_attendance` (attended/absent plus topics, homework, remarks, on their own lesson, from its day in the centre's timezone to 14 days after, never over someone else's mark). Cancellations and trial flags stay staff-only; `attendance_by = admin` is obeyed; replacement tutors follow the centre's setting; a tutor switched off or reassigned loses access at once. Lesson status and amounts are never touched (whether "absent" is billable is a money rule for the owner). 70+ database checks, including a two-timezone test that the centre's own day is used, not the server's.
- **2026-11-24 — Database safety net: a row can't point at another organisation's student, slot or lessons (database only, T12a, no version bump).** **Needs `db/migration_function_lockdown.sql` first; run `db/migration_org_separation.sql` after it (DEV first; undo: `migration_org_separation_down.sql`; the SELECT preview for LIVE is at the top of the file, every count must be 0).** The foundation's foreign keys already refused a lesson, slot, exam or invoice whose student is in another organisation, but with a cryptic message and no check on an invoice's list of lessons. One trigger now refuses them all with a plain message, also a lesson whose weekly slot, or an invoice whose listed lessons, belong to another organisation. Nothing changes for solo tutors (their rows are already in one organisation); no policy touched.
- **2026-11-24 — Lock down the organisation helper functions (database only, no version bump).** **Needs `db/migration_org_foundation.sql`, `migration_org_delete.sql` first; run `db/migration_function_lockdown.sql` after them (DEV first; undo: `migration_function_lockdown_down.sql`).** Supabase turns every function into a public API call. Now: anonymous visitors can't call any of the organisation helpers; signed-in users keep only the five that row-level security needs (and `org_plan_status` for the Plan screen); `org_personal` and `org_is_member` (which accept anyone's user id, so one tutor could look up another's organisation or membership), the raw `org_active_students` count and all trigger functions are server-only; five functions get a pinned `search_path`. No behaviour change for signed-in pages, checked by the same tests.
- **2026-11-24 — The monthly fee job refuses to act after a renewal was already invoiced (server only, no version bump).** If a centre's Stripe subscription had already renewed for the month before the job ran, setting the quantity then would have put the wrong month's student count on next month's invoice. The job now detects that (billing period started on/after the 1st, Singapore time), changes nothing, writes no snapshot and reports it as a failure so it can't pass silently. Centre subscriptions should be anchored at 12:00 Singapore time on the 1st. Tests for the month boundary and both Stripe API shapes.
- **2026-11-24 — A friendly prompt when the free plan is full (v256).** On the free plan a solo tutor can have 5 active students; adding a 6th (or bringing a discontinued one back) used to show a raw database error. Now **Students** (add, edit, reactivate) and the **student page** (edit) show "Your free plan is full" with *See plans* (opens Settings → Your plan) or *Not now*. Nothing changes when blocked: no slots are switched back on, no student is hidden. Early tutors and Solo Pro are unaffected. Also tested at the database: one statement inserting many students at once can't slip past the limit, and a refused statement inserts nothing.
- **2026-11-24 — Stripe webhook can't overwrite a live subscription with a different one (server only, no version bump).** A late "cancelled" event for an old subscription, or the loser of two checkouts opened at once, used to be able to flip a paying tutor's row to cancelled. The write now only happens when the row has no subscription yet, is the same subscription, or its current one has ended; otherwise the event is acknowledged and logged. Three handler tests added.
- **2026-11-24 — Delete my account now deletes everything, including the new organisation data (v255).** **Needs `db/migration_org_delete.sql` run first (DEV first; undo: `migration_org_delete_down.sql`), after `migration_org_foundation.sql` (and `migration_billing.sql` if installed).** Why: once every tutor became an organisation, deleting the login no longer removed their data. The organisation, settings (PayNow and bank details), parents' names and phones (households, guardians), Stripe ids and the audit log (which copies student, lesson and invoice rows) all survived, and the audit log could never be deleted. Now **Settings → Delete my account** calls the new server function `api/delete-account.js` (the old Supabase Edge Function is retired to a stub), which in this order: (1) refuses anyone who also belongs to a tuition centre (centres come later); (2) cancels the Solo Pro subscription now, no refund, then deletes the Stripe customer, and if Stripe fails **nothing is deleted** so nobody is billed for a gone account; (3) deletes every file in the `receipts` and `materials` buckets (receipts were never deleted before); (4) revokes the Google Calendar token; (5) runs `org_delete_solo(org, user)`, one database transaction that deletes the organisation and every row with its id, then checks that none is left (if any is, it all rolls back); (6) deletes the login. Audit log (owner's decision): all of the organisation's audit rows are deleted and **one anonymous note** is added (action `org_deleted`, no organisation, no person, no ids). The append-only rule for `audit_log`, `org_settings` and `platform_fee_snapshots` is unchanged for everyone else: a delete is allowed only while `org_delete_solo` has set `td.deleting_org` to that same organisation's id, never for the browser roles and never an edit. `org_delete_solo` can only be called by the server (`service_role`). Safety net: deleting a user in the Supabase dashboard (or anything else that deletes the login) now deletes their solo organisation first, and is refused for someone who owns or belongs to a centre. The old in-browser fallback (deleting rows one by one) is gone: it couldn't reach files, Stripe or the audit log and would have copied student data into the audit log on the way out. Tests: `bash tests/sql/run.sh` (~100 new checks: after deleting a dummy tutor no row with their organisation id **and no name, phone, PayNow or Stripe id** remains in ANY table; other organisations are byte-for-byte unchanged; append-only still holds; the browser can't call it or forge the flag; a half-failed deletion rolls back) and `node --test tests/delete-account-api.test.js`. Server needs Vercel env vars `SUPABASE_URL` and `SUPABASE_SERVICE_ROLE_KEY` (already used by billing), `STRIPE_SECRET_KEY` (for subscribers), `GOOGLE_CLIENT_SECRET` + `GCAL_TOKEN_KEY` (already used by Calendar). Also run on the **DEV Supabase project** (migration applied; a dummy tutor with a student, lesson and parent phone was deleted: no public table held any trace afterwards, 0 organisations and 0 users left, one anonymous audit note). **Not yet tried against real Stripe or real Storage files (those steps are tested with fakes only):** do one end-to-end deletion of a dummy subscriber on a Preview deploy pointing at DEV before merging.
- **2026-11-24 — Centre billing, slice B: the monthly fee job (server only, no version bump).** New `api/billing-cron.js` (daily cron in `vercel.json`, needs `CRON_SECRET`). Each month, for every active centre without a snapshot yet, it counts last month's active students (`org_active_students_in_month`), rounds them with `money.platformFee()`, sets the quantity on the centre's per-student Stripe item, then records the snapshot (written last, so a failure is retried the next day; a finished month is never redone). It refuses to act if Stripe's prices differ from the centre's plan. `?dry=1` shows what it would do without touching anything. Tested with Stripe and Supabase faked, and the Stripe calls checked against the sandbox (including quantity 0). Not yet run for real: no centre exists.
- **2026-11-24 — Centre billing, slice A: attendance, trial flag and the monthly active-student count (database only, no version bump).** **Needs `db/migration_org_foundation.sql` first; run `db/migration_attendance.sql` on DEV first (undo: `migration_attendance_down.sql`).** Adds `lessons.attendance` (attended / absent / late_cancelled / cancelled_early) and `lessons.trial` (default false), both optional, so today's pages and every solo tutor's lessons are unchanged. `org_active_students_in_month(org, month)` (server only) counts each student once if they had a non-trial lesson that month marked attended, absent or late-cancelled — the number TutorDeck's fee for centres is based on. The monthly job that turns it into a fee comes next.
- **2026-11-24 — Platform billing, step 2: Stripe webhook, checkout, and the Settings → Your plan card (v254).** Needs `db/migration_billing.sql` run first (DEV first); until then the card stays hidden. New server functions `api/billing.js` (owner-only checkout/portal/status) and `api/stripe-webhook.js` (signature-checked, each event once, writes the current Stripe state to `org_subscriptions`); env vars `STRIPE_SECRET_KEY`, `STRIPE_WEBHOOK_SECRET`, `SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY`, `SUPABASE_ANON_KEY` (server only, set in Vercel, never committed). Settings shows a plan card: free ≤ 5 active students, Solo Pro S$14.90/month or S$149/year with a 30-day trial; early tutors see "Unlimited". Tested against the Stripe sandbox and the DEV database only — see the go-live checklist in CLAUDE.md.
- **2026-11-24 — Platform billing, step 1: subscriptions table and the free-tier gate (database only, no version bump).** **Needs `db/migration_org_foundation.sql` first; run `db/migration_billing.sql` on DEV first (undo: `migration_billing_down.sql`).** Adds `org_subscriptions` (what TutorDeck bills each organisation; only the server writes it), `stripe_events` (so a repeated Stripe webhook is ignored) and `org_plan_status()` for the Plan screen. Solo tutors: free up to 5 active students, then Solo Pro (S$14.90/month or S$149/year, 30-day trial). Every solo tutor who exists when the migration runs is grandfathered with no limit. Stripe sandbox products and prices are created; Checkout, the customer portal and the webhook come next.
- **2026-11-23 — Organisations, phase 1: the foundation for tuition centres (v253).** **Needs `db/migration_org_foundation.sql` run first (DEV project first; undo: `migration_org_foundation_down.sql`).** Every existing tutor becomes an *organisation of one* (Solo tutor preset, no wizard) and every business table (`students`, `recurring_slots`, `lessons`, `exams`, `invoices`, `materials`) gets `org_id`; a trigger fills it in, so today's pages work unchanged and solo tutors see no difference. Households are created from the same-parent-phone grouping the Ledger already uses. New: `organisations`, `memberships` (owner / staff admin with per-person permissions / tutor / parent-later), versioned and effective-dated `org_settings` (never edited; billing changes apply from the next cycle), `branches`, `rooms`, `terms`, `holidays`, `households`, `guardians`, `org_plans` + `platform_fee_snapshots` (TutorDeck's fee: S$100 + 40c per billable student for centres; solo price still to decide), `support_access_grants` (platform admins see student records only with the owner's time-limited grant) and an append-only `audit_log`. Exact cents columns (`amount_cents` etc.) sit beside the dollar ones. The old tutor_id access rules now apply only inside solo organisations, so centre staff are limited to their permissions. New page **`org`** (Settings → "Set up a tuition centre"): the 10-step setup wizard from the brief (profile & GST, branches/rooms/terms/holidays, users & permissions, billing model and options, invoicing, how parents pay, tutors & lessons, tutor pay — paying tutors only after the parent pays is pre-selected — import, review with a test invoice and test pay statement, launch); after launch the same steps are Settings, plus Plan and Audit log. Unbuilt features show "coming soon". All maths is in `assets/js/money.js` (integer cents, GST once per invoice half-up, the brief's fee examples as tests); the settings schema is `assets/js/org-settings.js`. Removed last week's separate `centre_*` design (never released). Tests: `bash tests/sql/run.sh` (71 database checks incl. isolation between organisations, then undo → identical to the live baseline → re-apply) and `node --test tests/money.test.js tests/org-settings.test.js`; both now run in CI. `db/baseline_2026-11.sql` is the live schema rebuilt from the database (schema.sql is stale).
- **2026-11-16 — Calendar's "Edit in Ledger" lands on the lesson (v252).** The link in a lesson's Calendar pop-up used to drop you on the Ledger's front page to hunt for the row. It now goes to `ledger?lesson=<id>`: the Ledger switches to Records and to that lesson's month (without changing the tab or month it remembers for next time), clears any filter that would hide it, scrolls the row to the middle of the screen, opens its lesson sheet (Mark paid / Edit or postpone / Cancel / Delete), and gives the row a brief flash, then a teal tint and outline so you can see where you are after closing the sheet (an outline, so it still stands out on a "today" row). No flash with reduced motion. The `lesson` part is removed from the address straight away, so refreshing doesn't reopen the sheet. If the lesson is gone, the Ledger opens as usual with a short note. `TL.toast` is now shared from app.js. Tested with fake data on phone and desktop: this week's lesson, a lesson from last month, and a deleted one.
- **2026-11-05 — Google Calendar: connect once, and Sync runs on the server (v251).** **Needs `db/migration_gcal_sync_status.sql` run first** (creates `gcal_links` if `migration_gcal_links.sql` wasn't run, and adds `sync_state`, `sync_note`, `sync_started_at`, `sync_at`). Includes the unmerged "connect once" work (PR #92, v237): `api/gcal.js` + `api/gcal-callback.js` keep each tutor's Google refresh token AES-256-GCM encrypted in `gcal_links` (needs Vercel env `GOOGLE_CLIENT_SECRET` and `GCAL_TOKEN_KEY`), so there's no Google pop-up after the first connect, on any device. New: pressing **Sync now** calls `api/gcal` `sync`, which runs the whole sync on the server (Vercel `waitUntil`, `maxDuration` 60 seconds) as the signed-in tutor, so row-level security still applies and no service-role key is needed. You can leave the Schedule page: any other page (`app.js` `gcalBgWatch`, only while `tl_gcal_bg` is set) checks `status` every 3 seconds and shows a small notice when it's done; back on Schedule the result line shows. One sync at a time; a run stuck over 6 minutes counts as stopped. The reconcile logic moved to `assets/js/gcal-core.js`, shared by the browser and the server so both build identical events (ownership rules unchanged: another tutor's events are never touched). Google changes now go 4 at a time, several times faster. If the SQL hasn't been run, Sync falls back to the old in-browser sync. Privacy page updated (v2). Tested with fake data: 20 server checks (incl. row-level security, revoked access, stuck runs, missing columns) and the browser flow on phone and desktop.
- **2026-11-05 — Delete several lessons on a phone (v250).** On phones the Records list hid the tick boxes and the "Select all" header, so you couldn't clear a month like you can on desktop. A **Select** button now sits next to Filter (phones only). It turns on tick boxes and a bar with **Select all (N)**, **Delete N** and **Done**. While selecting, tapping a row ticks it instead of opening the lesson sheet. Select all picks every lesson currently shown (this month, after any filters), same as desktop. The delete confirmation (phone and desktop) now also warns when some selected lessons are already paid, since their payments disappear from income too. Tested with fake data on phone and desktop.
- **2026-11-04 — Several subjects in one lesson (v249).** **Needs `db/migration_lesson_subject_notes.sql` run first** (adds `lessons.subject_notes jsonb`). A slot or lesson can now cover several subjects, each with its own G-level: stored in the existing `subject` text as `"A-Math G3 + Physics G2"` with `level` empty (one subject keeps the old `subject`/`level` shape), so every screen that only shows the subject, invoices, CSV and Google Calendar, and lessons generated from a slot all work unchanged. New `TL` helpers in app.js: `subjectsOf`, `subjectFields`, `notesOf`, `notesPayload`, `prevNote`, plus components `subjectPicker` ("+ Add another subject" on the Planner, Ledger and Calendar lesson forms), `noteEditor` (Home and student-page notes: Topics / Homework / Remarks per subject, each with Copy last note) and `examRows` (adding an exam for a student who takes several subjects creates one exam per subject, each on its own date). Multi-subject notes live in `subject_notes`; the topics/homework/remarks columns get a combined copy ("A-Math: …\nPhysics: …"). Insights' per-subject income splits each lesson's fee evenly across its subjects. Tested: helper unit checks, every flow end-to-end against a fake Supabase (saved payloads checked), smoke suite with normal and multi-subject data.
- **2026-11-03 — Error log + automatic checks on pull requests (v248).** **Needs `db/migration_client_errors.sql` run first.** `assets/js/supabase.js` now records, for signed-in tutors only, script crashes, failed database requests (e.g. "column does not exist"), and CSP blocks into `client_errors` (insert-only RLS, 30/hour/tutor, max 5 per page load, emails/phone numbers/`(col)=(value)` blanked, rows auto-deleted after 90 days). Read it in Supabase → Table Editor → client_errors, or the grouped query at the bottom of the migration. Privacy policy (section 1) mentions it. New `tests/smoke.py` + `.github/workflows/checks.yml`: on every PR into dev/main, loads every page (desktop + phone, light + dark) against a fake Supabase and fails on script/console errors, broken files, CSP blocks, serious accessibility issues, mismatched `?v=` numbers, or a stale `dark.css`. Run locally: `pip install playwright && python -m playwright install chromium && (cd tests && npm install) && python3 tests/smoke.py`.
- **2026-11-03 — Speed + accessibility pass (v247).** Landing page no longer loads the Supabase library (~220 KB) just to flip "Sign in" → "Go to dashboard"; it reads the saved `sb-*-auth-token` instead. `vercel.json`: JS/CSS requested with `?v=` are cached for a year (`immutable`), so phones stop re-checking every file on each page; **this makes the version bump mandatory** for any CSS/JS change (files without `?v=` are unaffected). Contrast: phone tab labels use `--muted` (was #8B8F98, 3.2:1) and segment counts drop the 0.62 opacity. Screen readers: `role=main` on the shell, labels on the Students level/parent filters, a hidden h1 on login, a hidden h2 on the Planner. axe-core: 0 contrast/label/heading issues on all pages, light and dark. `tools/build-dark.py` now re-emits every colour declaration in source order, fixing dark-only cascade bugs (Planner day headers, tab labels).
- **2026-11-02 — Dark mode switch + Materials → MugCorner (v246).** A sun/moon button sits next to the Client-view eye on every signed-in page; it's per device (`localStorage td_theme`, same as `td_client`) and light stays the default. Light mode is untouched: every dark rule lives in `assets/css/dark.css`, scoped to `html[data-theme="dark"]` and `@media screen`, and a one-line script in each app page's `<head>` sets the attribute before first paint (no flash). `dark.css` is **generated** — run `python3 tools/build-dark.py` after changing colours in `app.css` or a page's `<style>`; it maps every hard-coded colour (surfaces → navy-slate, text → light, solid fills kept) and keeps the invoice paper light. Charts recolour via a small Chart.js plugin in `app.js`; html2canvas invoice snapshots drop the theme in `onclone`. Pixel-diffed all 10 app pages in light mode against `dev`: identical. Materials now links to https://mugcornersg.com for every tutor (new tab), and `/materials` redirects there.
- **2026-10-31 — One way to record a payment (v245).** Payments used to be recordable four ways, and only the
  Ledger's pay window asked for the payment date (and a screenshot); the tickboxes used the lesson date. Now:
  - the Ledger's **Mark paid** (Who owes you / Records) is the one pay window;
  - the **Invoices tab's Mark as paid** opens that same window for the invoice's lessons
    (`ledger?pay=<ids>&back=invoices`) and comes back; Mark as unpaid still works in place;
  - the **student page** lesson sheet has no Paid tickbox any more: it shows "Paid 29 Oct" / "No charge" /
    "Not due yet", or a **Mark paid** button that opens the same window and comes back (`&back=student?id=…`);
  - the Ledger's **Edit lesson** form no longer has "Already paid" (editing never changes payment); **Add lesson**
    keeps it for logging an old lesson that was paid at the time.
- **2026-10-31 — Student page "Paid" tick keeps the invoice in step (v244).** Ticking or unticking Paid on a lesson
  on the student page only changed the lesson, so a sent invoice could stay "unpaid" while all its lessons were
  paid (or the reverse). It now does what the Ledger's edit form does: new shared helper
  `TL.syncInvoicesForLessons` (app.js) marks the invoice Paid (with that date) once all its lessons are paid and
  puts it back to unpaid if one is unticked. It never creates an invoice; replaced invoices are left alone.
- **2026-10-31 — Print asks "Did you send this invoice?"; $0 lessons are settled (v243).**
  - *PDF → "Did you send this invoice?":* a downloaded PDF used to leave the row "Not invoiced" even after it was
    emailed. Now an in-app dialog asks **Yes, mark as sent** / **Not yet**. Yes sets `sent_at` on the same invoice
    (same number as the PDF, never a copy), so the row shows "Invoice sent <date>"; Not yet changes nothing.
  - *Invoice window, redesigned:* the four equal text buttons (Close · Save to app · Send on WhatsApp ·
    Print / Save PDF) are replaced by an **×** to close, a status line ("Not sent yet · **Mark as sent**" /
    "Sent 31 Oct ✓"), two icon buttons and one main action. **💬 Message** opens a bubble above the bar with the
    exact text that goes with the invoice and a copy icon (for email / SMS); it's never part of the invoice image.
    The text can be edited there **for this invoice only** (Send on WhatsApp and copy use the edit; the saved
    template in Settings is untouched, and reopening starts from the template again); "Edit template" links to
    `settings#imsg`.
    **⬇ PDF** downloads a real PDF straight away (`INV-0001_Ze_Cheng.pdf`, A4 layout even on a phone; html2canvas
    + self-hosted jsPDF 2.5.2 in `assets/vendor/`), then asks "Did you send this invoice?"; **Send on WhatsApp**
    (teal) marks it sent automatically. TutorDeck can't see whether you actually pressed send in WhatsApp, so once
    sent the status line reads "Sent 31 Oct ✓ · **Undo**"; Undo keeps the invoice but puts it back to "Not sent yet". Print is gone (print the PDF). No "Save to app" button: the invoice saves
    itself the first time it's downloaded, sent or marked as sent (same number, never a copy).
  - *$0 lessons* (e.g. the first lessons from an agency that go to the agent as commission, a free trial) count as
    settled: new shared helpers `TL.isOwed(l)` / `TL.noCharge(l)` (app.js) are used by the Ledger, Home, the
    student page and Schedule. They're never "unpaid", a student with only $0 lessons isn't in Who owes you, and
    they're left out of invoices and reminders entirely (not shown as $0 lines). Lists show a grey **No charge**
    tag; Schedule shows them as settled. Collected and Booked are unchanged.
  - *Why no charge (optional):* new column `lessons.charge_note` (migration `db/migration_lesson_charge_note.sql`).
    The Ledger's Add/Edit lesson form shows "Why no charge?" (Agent commission / Free trial / Make-up lesson, or
    anything) only when the rate is $0, and clears it if the rate goes back above $0. Shown as "No charge · Agent
    commission" in the Ledger, the lesson sheet and the student page. Pages still work before the migration is
    run, just without the reason.
- **2026-10-30 — Turnstile bot check switched on (v242).** `config.js` now carries the Cloudflare Turnstile site key (public, safe to commit). Because Supabase CAPTCHA protection covers sign-up, password sign-in and password reset, `login.html` now shows the widget in every mode and passes a fresh `captchaToken` to `signUp`, `signInWithPassword` and `resetPasswordForEmail` (tokens are single-use, so it resets after each attempt). Google sign-in is unaffected. Order matters: this code must be live on production **before** the secret key is entered in Supabase → Authentication → Attack protection, or email sign-in breaks. Also fixed the sign-up hint ("At least 8 characters", matching `PW_MIN`).
- **2026-10-30 — Breached-password check on sign-up (free alternative to Supabase's Pro-only one).** `login.html` now
  checks a new password against Have I Been Pwned before calling `signUp`, using their k-anonymity API: only the first
  5 characters of the password's SHA-1 hash leave the browser, never the password. A password seen in breaches is
  refused with the count ("appeared in 251,682 known data breaches"). If the API is unreachable or slow (3 s) the check
  fails open so sign-up is never blocked by a network blip. `api.pwnedpasswords.com` added to the CSP connect-src.
  HTML-only, no version bump.

- **2026-10-30 — Settings: Share TutorDeck + PDPA retention review (v241).** (1) New **Know another tutor?** card:
  *Share on WhatsApp* opens a ready-written message with the landing link; *Copy link* copies it. Tutors telling tutors is
  the cheapest channel we have. (2) Under **Your data**, an **Old records to review** list appears only when a
  discontinued student (inactive or past their end date) has had no lesson for over 2 years — each row opens their
  profile, where *Remove* already exists. Nothing is deleted automatically; this is the PDPA "don't keep personal data
  longer than needed" nudge, kept manual because there is one live database.

- **2026-10-30 — Sign-up bot check (ready to switch on), public changelog, faster first load (v240).**
  (1) **Cloudflare Turnstile on sign-up**, fully wired but dormant: the widget, the token passed to `signUp`, the CSP
  allow-list and the "complete the quick check" message are all in place; it activates the moment
  `TURNSTILE_SITE_KEY` in `assets/js/config.js` is filled (Cloudflare → Turnstile → Add widget → Site key) **and**
  Supabase → Authentication → Attack protection → Captcha → Turnstile gets the matching Secret key. Do both or neither.
  (2) **Public changelog at `/changelog`** — generated from this log by `python3 tools/build-changelog.py` (headline +
  first sentence or two; bullet-list entries show headline only; file names and PR numbers are stripped). Re-run it after
  adding an entry here. Linked from the landing footer as "What's new" and listed in the sitemap — fresh content is good
  for search ranking and shows the app is actively built. (3) `<link rel="preconnect">` to Supabase on every signed-in
  page, so the first data request skips the DNS + TLS handshake.

- **2026-10-30 — UX pass: offline banner, installable app, Copy last note, exam subject memory, FY export (v239).**
  (1) **Offline**: when the connection drops, an amber banner says changes can't be saved and primary buttons are held
  until it's back (`TL` offline handling in app.js; `html.is-offline` in app.css). (2) **Installable (PWA)**: new
  `manifest.json` (icons 192/512 + maskable in `assets/img/`), `<link rel="manifest">` + theme-colour on every page, and a
  minimal `sw.js` that only caches same-origin static files for offline fallback — never Supabase data or `/api/*`, so
  nothing stale is ever shown. "Add to Home Screen" now gives a real app icon and a standalone window.
  (3) **Copy last note** in the Home note sheet: one tap fills topics/homework/remarks from the previous noted lesson
  of the same subject, then you edit what changed. (4) **Exam subject memory**: adding an exam (Exams page or student
  profile) pre-fills the subject from the student's latest exam, else their weekly slot. (5) **Tax-ready export**:
  Ledger → Records → ⋯ now has *Export this financial year* / *Export last financial year* — every lesson in the FY
  (respects Settings → Financial year starts in) plus a per-month Collected / Still-owed summary and the total
  collected, for IRAS Form B. Cancelled lessons count only their compensation. vercel.json: no-cache for sw.js,
  correct type for manifest.json. Dark mode deliberately not done (low demand vs. effort).

- **2026-10-30 — Landing page: open sign-up, real screenshots, testimonial.** The page no longer says "private
  testing" or collects a waitlist email: both calls-to-action are **Start free** → `login?mode=signup` (login.html now
  reads that parameter and opens the Create-account tab), with "Free while in early access · No card needed · Set up in
  5 minutes" under the hero. New **See it in action** section: three real phone screenshots of Home, Ledger and
  Calendar (`assets/img/app-*.webp`, 30–50 KB each) rendered from the actual pages with **made-up students only**
  (Wei Lin, Jun Jie, Siti, Daniel, Kai — the hero card and the share image use the same names; no real student
  appears anywhere on the public page). New **testimonial** block from T-Leng, attributed as co-founder. Footer gains
  Features / FAQ / Contact (tutordeckadmin@gmail.com). Formspree waitlist code removed. **Vercel Web Analytics**
  script added (`/_vercel/insights/script.js`; already allowed by the CSP) — turn it on under Vercel → Project →
  Analytics → Enable, otherwise it records nothing. HTML/images only, no version bump.

- **2026-10-30 — Security hardening (v238).** (1) **Security headers** in `vercel.json` for every route: a
  Content-Security-Policy that only allows scripts from our own origin plus accounts.google.com (inline scripts stay
  allowed because several pages use them), connect-src limited to Supabase, Google auth/Calendar, Formspree, OneMap and
  fonts, `frame-ancestors 'none'`, `object-src 'none'`, `X-Frame-Options: DENY`, `X-Content-Type-Options: nosniff`,
  Referrer-Policy, Permissions-Policy, HSTS (2 years, preload) and COOP `same-origin-allow-popups` (keeps the Google
  sign-in popup working). Tested: all 17 pages served locally with these exact headers show zero CSP violations.
  (2) **Third-party CDNs removed.** supabase-js 2.118.0, Chart.js 4.6.1 and html2canvas 1.4.1 are now self-hosted
  under `assets/vendor/` (exact versions, immutable 1-year cache header); the QR library already lived in
  `assets/js/qrlib.js`. The old `@2` / `@4` tags floated to whatever jsDelivr served next — a supply-chain risk for an
  app holding student data. Lazy-loader CDN fallbacks (unpkg, cdnjs, jsDelivr) are gone too. To upgrade a library,
  `npm pack` the new version and replace the file. (3) Sign-up password minimum raised 6 → 8 in `login.html`
  (**also raise it in Supabase → Authentication → Providers → Email → Minimum password length**, and turn on the
  leaked-password check under Password security). (4) The `delete-account` Edge Function source is back in the repo
  at `supabase/functions/delete-account/index.ts` (it was deployed but uncommitted).
  **Not done, needs an account:** Cloudflare Turnstile on sign-up (Supabase → Auth → Attack protection) — do this
  before promoting the landing page widely.

- **2026-10-25 — Google Calendar: Change account (v236).** Under the sync bar on Schedule there's now a quiet line
  showing which Gmail your lessons sync to, with a **Change account** link. It asks once: "Remove my lessons from this
  Google Calendar first" (ticked by default). If ticked, TutorDeck removes your lessons from the old calendar while it
  can still reach it (only events that are provably yours: tagged with your id, or older untagged events whose lesson
  is one of yours; another tutor's events and older events for deleted lessons are left alone). If that Google account
  can't be reached, or you sign in as someone else, nothing is changed. It then forgets the old account and goes back to
  **Connect Google Calendar**. Connecting with no linked account now always shows Google's account picker
  (`prompt=select_account`), so it can't silently reuse whichever Gmail the browser is signed in to. Switching calendars
  within one account now uses the same "provably yours" rule. No migration.
- **2026-10-25 — Google Calendar: cancelled lessons now come off (v235).** Cancelling or deleting a lesson didn't always
  remove its Google event (e.g. Qiao's lessons last week). Older events made before the sync stamped each event with its
  tutor (`tlOwner`) were only matched against *non-cancelled* lessons, so events for cancelled ones were never deleted.
  Sync (calendar.js `syncMonth`) now loads **all** of your lessons in the month, cancelled ones included, to decide
  which older events are yours; an older event whose lesson is cancelled (or moved to another month) is removed, and
  one that stays is rewritten with `tlOwner` so it's no longer "older". An older event whose lesson was deleted outright
  can't be proven yours (it could be another tutor's on a shared calendar), so it's left alone; remove those by hand in
  Google. Events tagged with another tutor are never touched, and the lesson queries are filtered to your `tutor_id`
  as well as row-level security. Sync now starts on the **1st of the previous month** (still capped at +6 months), so
  last week's cancellations across a month boundary are caught. The status reads e.g. "Synced ✓ 3 lessons in 1s · 1 added
  · 2 updated · 3 removed". No migration.
- **2026-10-23 — Tips stay dismissed (v234).** Seen tips and "setup done" lived only in the browser, and browser storage
  is per website and per device: every Vercel preview link (a new address each push), the live site, a phone and a
  laptop each started fresh, so the Log / filter / swipe / Client view tips came back. They're now also saved on the
  **account** (Supabase Auth user metadata: `td_onboarded`, `td_tips`, no table or migration) and read back on sign-in,
  with a quiet refresh so a tip dismissed on another device a minute ago doesn't reappear. A tap anywhere outside a
  tip now dismisses it too (it used to need "Got it"), and only one tip shows at a time.

- **2026-10-23 — Already-invoiced lessons: one line instead of a dialog (v233).** Builds on v231 (replaces v232's
  dialog). When some lessons you're invoicing are already on an unpaid invoice, Send invoice goes straight to one
  invoice for all of them (plus that invoice's other unpaid lessons, so none is left uncovered) with a line above
  the preview: "**Replaces INV-0001** (sent 15 Oct) · Only bill 12 Oct". Two dates are named, more are counted
  ("Only bill the 3 new lessons"); two older invoices are named ("Replaces INV-0001 and INV-0003"), three or more
  counted; "also adds 19 Oct from it" when it pulls in an unticked lesson. Saving or sending marks the old one
  "Replaced"; "Only bill …" switches the preview to just the new lessons; closing without saving changes nothing.
  Nothing new to bill → it reopens the existing invoice. The line isn't part of the invoice image or PDF.

- **2026-10-23 — No more duplicate invoices (v231).** Three ways a second copy of the same invoice was saved:
  1. **Save to app tapped twice** (the button reset after 1.6s) → each open invoice now saves once; Save stays "Saved ✓".
  2. **Save and Send on WhatsApp tapped together** → they share the one save.
  3. **Send invoice again for the same lessons** (e.g. re-sending to a parent; how the Iffah copy happened) → if an
     unpaid invoice already covers exactly these lessons for the same total, it's reopened as it was sent (same
     number, date and QR) and Send just updates its Sent date.
  - **New lessons since the last invoice:** the new invoice (e.g. INV-0002 for lessons 1–2) marks the older unpaid one
    whose lessons are all on it (INV-0001 for lesson 1) as **"Replaced by INV-0002"** (`invoices.data.replaced_by`,
    no migration). It stays in the Invoices list under All, greyed with its amount struck through, but is left out of
    Paid / Awaiting / Not sent, the status filters, the CSV and paid/unpaid syncing. Paid invoices are never replaced.

- **2026-10-22 — Glass made easier to read (v230).** UI pass over every page on phone and desktop (all ⋯ / dropdown
  menus open on top and are tappable; no sideways scrolling; no page errors). One fix: list text scrolling under the
  phone tab bar competed with the tab labels, so the bar is now 92% white with a stronger blur, and the floating eye
  and "+" 82%.

- **2026-10-22 — Students ⋯ menu always on top (v229).** The row menu opened inside the list, so on phones the
  rows below painted over it and the last rows' menus were clipped. It now floats above the page (fixed position,
  placed under the ⋯, or above it when there's no room before the bottom bar) and closes when you scroll away.

- **2026-10-22 — Eye back at the bottom left everywhere; friendlier default reminder (v228).** Builds on v227.
  - **Client view eye** is at the bottom left on phones again (same spot as desktop, easy to reach). Instead, every
    page has room underneath (`.main` bottom padding: 96px on desktop; 152px + safe-area on phones, which covers the
    eye / "+" and the tab bar), so the last content always scrolls clear of the floating buttons. Checked at the
    bottom of Home, Calendar, Planner, Students, Ledger, Invoices and Settings on phone and desktop.
  - **Default payment reminder:** "Hi {name}! Just a gentle reminder from {business}: {student}'s fees for {month}
    come to {amount} ({count} lessons). You can PayNow to {paynow}. Thank you so much!" — bank-only tutors get
    "You can pay by bank transfer to <bank> <account> (<holder>)"; with no payment details the payment sentence is
    left out. Households use first names ("Ethan & Chloe's fees"); no parent name → "Hi! Just a gentle reminder…".
  - **Plurals:** "{count} lessons" / "{count} tuition lesson(s)" now fill in as "1 lesson" / "2 lessons", in the
    defaults and in tutors' own templates (the only change made to a saved template). New `{bank}` variable.

- **2026-10-22 — Onboarding polish from a full new-tutor walkthrough (v227).** Builds on v226 (same migration).
  1. **After email sign-up:** "Check your email" — "Check <email> to finish signing up. Already have an account? Sign in
     instead." The technical "email confirmation disabled" line is gone. Neutral on purpose: Supabase returns the same
     result for an email that's already registered.
  2. **Levels:** a student's Level is just the year ("e.g. Sec 3"); G1/G2/G3 (or IB HL/SL) is the **Subject level** on
     each weekly slot and lesson (Planner / Ledger forms, with suggestions). Invoices read "A-Math G2, E-Math G3 · Sec 4"
     (`TL.subLevel` / `TL.yearLevel` split older "Sec 4 G3" values). Older data with no subject levels keeps the old
     "A-Math · Sec 4 G3" label until the slots get one. The student profile lists each weekly lesson with its subject
     level, and its Level chip shows the year once subjects carry their own.
  3. **Avatar** (top right) uses the tutor's own initials (Alex Tan → "AT"), falling back to the business monogram.
  4. **Client view eye** (superseded in v228: back at the bottom left, with page bottom padding instead).
  5. **Client view tip** isn't shown on Home while the setup or Get paid faster card (or the Welcome screen) is up;
     it appears on a later visit (other pages show it as before).
  6. **Empty Ledger for a new tutor:** "Once a lesson has happened, it'll show here and you can send an invoice in one
     tap." (only when nothing has been taught yet).
  7. **Invoice numbers:** short running number per tutor and prefix — INV-0001, INV-0002 … (prefix setting kept;
     continues after the highest saved number such as RT-0012 → RT-0013; old date-style numbers are ignored). Also
     used as the PayNow reference and for paid receipts.
  8. **Default WhatsApp messages without a parent name** don't greet the student: "Hi! Here's Ethan's invoice …",
     "Hi! Friendly reminder from …: Ethan has an outstanding balance …". With a parent name they're unchanged;
     custom templates are never changed.
  9. **Frosted-glass floating controls:** Client view eye, floating +, and the phone tab bar — translucent white,
     backdrop blur, thin light border, faint navy hairline, soft shadow, teal icons; Client view on = dark glass.
     Solid fallback where `backdrop-filter` isn't supported. Cards and forms unchanged.

- **2026-10-22 — New onboarding and get-paid flow (v226).** Sign up → Welcome → 3-step setup → (later) Before your
  first invoice → optional Get paid faster.
  **Requires `db/migration_onboarding.sql` in Supabase BEFORE this reaches dev or main** (adds nullable
  `profiles.welcomed_at`, `reminder_checked_at`, `getpaid_dismissed_at`, and `full_name` if missing; changes no rows).
  Before it's run, pages still work: Home just skips the Welcome screen and Get paid card.
  - **Sign-up (login.html):** Create account is Email, Password and the Terms/Privacy (PDPA) consent only (Business name
    removed; consent check and `consent_version: "v1"` unchanged). Show/Hide password toggle; "At least 6 characters"
    under the password (Supabase project minimum: 6, no other rules), checked before sending.
  - **Welcome screen (Home, once):** "Welcome to TutorDeck! What should we call you?" — Your name (required; prefilled
    from Google's `full_name`/`name`) and Tuition name (optional, "Shown on invoices. Leave blank to use your name.").
    Continue / Skip for now. Saves `profiles.full_name`, `business_name` (tuition name) and `welcomed_at`. Shown only
    when `welcomed_at` is empty AND the account has no students, so existing tutors never see it.
  - **Home greeting** uses the tutor's first name ("Good afternoon, Sam"); falls back to the business name as before.
  - **Settings → Business:** new "Your name"; Business name is now "Tuition name", optional. PayNow no longer required
    to save (bank transfer alone is fine). `settings#paid` / `settings#messages` jump to those sections.
  - **Before your first invoice (Ledger):** Send invoice / Remind (single and household) with no PayNow and no bank
    details opens an in-app card: Name on invoices, PayNow type + ID, bank details (folded), and a live WhatsApp
    message preview. Save & continue saves to the profile and carries on with exactly that action (WhatsApp opens in
    the same tap). Not now: an invoice stays closed (it needs a way to pay); a reminder is sent as is and the card isn't
    shown for reminders again. These are the only entry points (Invoices and the student page don't create or send).
  - **Get paid faster (Home):** after the 3-step setup, for accounts that went through the Welcome screen: Add your
    PayNow (→ settings#paid), Check your WhatsApp reminder message (→ settings#messages; ticks when the templates are
    opened), Add a parent's WhatsApp number (→ that student's form, at the number). Ticks from data; hides when all are
    done or dismissed (`profiles.getpaid_dismissed_at`, so per account, not per browser).
  - **Name fallbacks:** invoices, PayNow QR name, bank account name and WhatsApp `{business}` use tuition name, then the
    tutor's own name, then "Tuition" / "your tutor" (`TL.payeeName`). Bank-only tutors get a reminder default that
    doesn't say "PayNow to".
  - `TL.dialog` now takes a form `body`, `canConfirm`, `onClose` (runs inside the tap) and `cancelLink`.

- **2026-10-22 — Landing page structured data as one JSON-LD `@graph` (v225).** Replaces the earlier array of three
  separate blocks in `index.html` with one `<script type="application/ld+json">` holding:
  - **Organization** (`#organization`): TutorDeck / TutorDeck Pte. Ltd., url, square logo
    `assets/img/apple-touch-icon.png` (180×180 PNG), email, areaServed Singapore.
  - **SoftwareApplication** (`#app`): BusinessApplication, operatingSystem Web, description = the meta description,
    offers price 0 SGD (the FAQ says it's currently free; drop `offers` if that answer changes), publisher → Organization.
  - **FAQPage** (`#faq`): the 6 on-page questions and answers, copied exactly from the page (checked by script).
  - No ratings or reviews. Page renders pixel-identical; robots.txt and sitemap.xml unchanged.
  - **Keep in sync:** if you edit an FAQ answer or the meta description, update the JSON-LD to match.

- **2026-10-22 — Saved invoices survive removing a student (v224).** Checked the live DB: `invoices.student_id` →
  students is `on delete set null` (tutor_id → auth.users cascades), so removing a student keeps their saved invoices
  with no student link.
  - "Remove student" dialog now says: "Saved invoices are kept in Invoices, under their name." It no longer mentions
    Merge (removed from the menu in v160).
  - Invoices list, invoice sheet and CSV export name an unlinked invoice from what it recorded: the stored name
    (`data.name`), else the "Bill to" line of the saved snapshot, else "Removed student" (dash avatar).
  - New invoices always store the bill-to name in `data.name` (single-student ones too), so the name survives exactly.
  - Ledger, Home and the student profile load fine with unlinked invoices (they match invoices by `lesson_ids`).

- **2026-10-22 — One standard setup step 3 and finish; friendlier log dates (v223).**
  - Step 3 banner is the same for every tutor, whether this week's first lesson is still to come or already passed:
    "Tap Log to confirm this week's lessons." During setup the calendar opens on this week in Week view (not saved).
    No extra step; nothing forces a future day or asks about previous weeks.
  - One finish message for everyone (calendar card and Home card): "✓ You're all set up! Lessons that already happened
    show as Unpaid. Mark them paid in Money when the parent pays."
  - Ledger "Log this week" / "Log lessons" dialogs show dates as "19–25 Oct" (or "28 Oct – 3 Nov") instead of ISO dates.
  - Calendar on phones: a **Today** button appears next to › as soon as you move away from today's week, day or month
    (it was hidden on phones; tapping Schedule again still works too).

- **2026-10-21 — Calendar in Client view keeps unpaid lessons visible (v222).** Client view hides the Paid/Unpaid
  switches, so a saved "Unpaid off" (or "Paid off") filter made those lessons vanish with no way back. Those two filters are
  now ignored while Client view is on, the calendar re-draws when you toggle Client view, and the key shows a short note
  ("Client view is on, so paid and unpaid look the same…") so the missing colours aren't a mystery.

- **2026-10-21 — Calendar: see every exam on a busy day (v221).** In the week view's slim exam row, a day with
  two or more exams used to show the first exam squeezed beside a "+N" you couldn't tap. Now a day with several exams
  shows one tappable chip — "◷ 3 exams" on desktop, "◷ 3" on phone — that opens a list of every exam that day (student,
  type · subject, sorted by name); tap one for its usual details popover. Days with a single exam are unchanged, and
  the month view already listed every exam.

- **2026-10-21 — In-app dialogs replace every browser pop-up (v220).**
  - **One shared helper** in app.js: `TL.confirm({title, message, confirmText, cancelText, danger})` → `Promise<boolean>`,
    `TL.alert(text | {title, message})` → `Promise`, `TL.prompt({title, message, placeholder, match})` → `Promise<string|null>`.
    House-style sheet (`.td-dlg`), red button + red top edge when `danger`, full-width buttons on phones, queued if two open at once.
    Esc and backdrop = Cancel; Enter presses the focused button; focus starts on **Cancel** for destructive dialogs;
    Tab stays inside; focus returns to where it was. `match` keeps the confirm button disabled until the typed text matches.
  - **Swapped:** 16 `confirm()`, 52 `alert()`, 1 `prompt()` across students, planner, calendar, ledger, student, exams,
    invoices, materials and settings. The calendar/ledger `#confirm-modal` markup and the old `.td-discard` sheet are gone —
    lesson delete and "Discard changes?" use the same helper.
  - **Clearer wording:** "Remove Caroline Tan?" spells out that it deletes their lessons (paid and unpaid), weekly slots and
    exams and points to Discontinue/Merge; "Remove this weekly slot?" says logged lessons stay; delete account is one dialog
    where you type DELETE.
  - **Setup guide fixes:** a first slot on a day already past this week now shows the step-3 banner (setup mode is decided
    from the data — slots but nothing ever logged — not the per-browser onboarded flag); logging it shows
    "✓ You're all set up!"; the message explains past lessons are logged as taught and unpaid (red) until marked paid in Money.

- **2026-10-21 — Onboarding fixes from a live new-tutor walkthrough (v219).**
  - **Per-user browser storage** (`TL.store`, keys `td:<auth uid>:<key>`). Calendar filters and view, Home and Ledger
    view choices, setup-done flag, dismissed tips, cached business name and all Google Calendar link state are now
    per tutor, so a second account in the same browser no longer inherits the first one's settings. Old unscoped keys
    are dropped on load (nobody can tell whose they were), so each tip shows once more and Google Calendar needs one
    reconnect. Device-wide on purpose: `td_client` (Client view). Account deletion clears all of that tutor's keys.
  - **Google Calendar sync safety.** Events are tagged with the TutorDeck owner (`tlOwner`); sync only creates, updates
    or deletes the current tutor's own events. Old untagged events are adopted only if they mirror one of your lessons
    and are never deleted. The linked Google account is remembered per tutor; if the token's account differs, sync
    stops and asks before switching. Sign-out forgets the Google link on that browser and revokes the token.
  - **Setup guide is worked out from the data** (has a student / a slot / any confirmed lesson), so the Calendar's
    Step 3 banner survives a refresh or arriving from the tab bar, and "Not logged" is always shown during setup
    (without changing the saved filter). Finishing on the Calendar shows "You're all set up!"; finishing anywhere else
    shows a one-time "You're all set up!" card on Home (tips wait until it's dismissed). Established tutors are
    recognised from their lessons and never see setup UI. Step 3 is now "Confirm this week's lessons".
  - Weekly slot form shows a live price line ("1.5 hours × $50.00 = $75.00 per lesson"; per-student share for groups).
  - Singular/plural fixed: "1 lesson this week", Ledger counts and confirmations, student lesson count.
  - Faster page switches: the page draws straight away using the business name saved last time, then corrects it
    when the profile arrives (only the first visit on a browser waits). ~1.5s → ~0.2s with a slow profile request.

- **2026-10-21 — First-run setup guide (v218).** A new tutor's Home shows a simple "Set up TutorDeck" card: 3 steps
  (Add your first student → Set their weekly lesson time → Log it on your calendar) and one button for the next step.
  Each step opens the page with `?guide=1`, which opens the right form straight away: Add student; then Add weekly slot
  with that student pre-picked; then the Calendar with the "Log N" chip pulsing. Forms show a one-line hint
  ("Step 1 of 3 · Just a name is enough…"), and after each save a small card says "✓ Done" plus the next step. Logging
  finishes setup ("✓ You're all set up!") and sets `td_onboarded`. Until then, the other one-time tips (client view,
  calendar swipe/filters…) stay quiet so new tutors aren't buried in pop-ups. Home also sets `td_onboarded` when it sees
  students, slots and lessons, so existing tutors are unaffected. Shared helpers: `TL.guide.card / formHint / finish`.
  "Skip setup" on any guide card ends it. Student insert now returns the new id (`.select("id").single()`).
- **2026-10-20 — Simpler, clearer forms (v217).** One pattern across every form: required fields have plain labels;
  anything you can skip carries a quiet grey **Optional** tag; long explanations moved out of labels into one short
  grey line under the field (`.fhint`); rarely-used fields sit under a **More details** fold (`details.more-fields`)
  that opens by itself when editing something already filled in (`openFilledMore` in app.js; auto-filled fields marked
  `data-autofill`, like level, don't count).
  - Student (add + edit): Name · Level · WhatsApp number, then More details: Name in messages, Location, Lessons run
    until, Notes.
  - Weekly slot: Student · Day · Start/End · Rate per hour · Subject; More details: Level, Split between.
  - Add lesson (Ledger + Calendar): Student · Date · Start/End · Rate · Lesson fee · Subject · Already paid; More
    details: Level, Split between.
  - Exam (Exams page + student profile): Student · Exam date · Type · Subject · Topics tested; "Results" fold: Marks,
    Remarks.
  - Payment, cancel and note forms: clearer labels and hints ("Cancellation fee", "Payment screenshot").
  Save with something missing: the first empty required field (`data-req`) is outlined red, scrolled to and
  focused (the red message was often off-screen on phones). Otherwise field ids and saving are unchanged.
  The Ledger's Add/Edit lesson form no longer has a "Postponed" tick box: postponing is done on the Calendar (tap a
  lesson → Postpone, which moves it and can be reverted). Editing in the Ledger keeps a lesson's ↻ flag unchanged.

- **2026-10-20 — Invoices show PayNow and bank transfer (v216).** Every invoice now lists all the payment options the
  tutor has set up: the PayNow QR (if a PayNow number is saved) and, below it, "Or bank transfer" with the bank details
  (if they're filled in in Settings), or just one of them. The per-student "Pays by bank transfer (overseas / no PayNow)"
  tick box is gone from the student forms, and Settings → "Bank transfer (optional)" now says "fill these in to also show
  your bank details on every invoice; leave blank for PayNow only". The default WhatsApp invoice message matches
  (PayNow / bank / both). The `students.pay_by_bank` column is no longer used (left in place; no DB change needed).
- **2026-10-20 — SEO groundwork for the public landing page.** `index.html` gets a keyword-bearing title
  ("Tuition management app for private tutors in Singapore"), a rewritten meta description, `lang="en-SG"`, a canonical
  URL, Open Graph + Twitter share tags with a new 1200×630 preview image (`assets/img/og-image.png`), an
  `apple-touch-icon.png`, and JSON-LD structured data (Organization, SoftwareApplication, FAQPage). New **FAQ** section
  (6 Q&As: PayNow invoices, WhatsApp reminders, who owes you, free, PDPA/data in Singapore) — every answer matches
  privacy.html / terms.html. All signed-in and auth pages now carry `<meta name="robots" content="noindex,nofollow">`;
  privacy/terms get descriptions + canonicals. New `robots.txt` (allows all, points to the sitemap — app pages are kept
  out by their noindex tag, not by Disallow, so Google can actually read that tag) and `sitemap.xml` (/, /privacy,
  /terms). Removed the duplicate `landing.html`; `/landing` and `/landing.html` now 301 to `/` in vercel.json.
  Canonical domain is **https://www.tutordeck.com.sg** — once DNS is live, set Vercel to redirect tutordeck.vercel.app
  there and submit the sitemap in Google Search Console. HTML-only change, no version bump.

- **2026-10-20 — Nightly encrypted database backup (GitHub Actions).** New `.github/workflows/db-backup.yml` runs at
  02:00 SGT (and on demand). It installs a `pg_dump` that matches the server's Postgres version, dumps the `public` and
  `auth` schemas (custom format, `--no-owner --no-privileges`) via the Session pooler, checks that the dump isn't
  empty or missing core tables, encrypts it with AES-256 (`BACKUP_PASSPHRASE`) and keeps only the `.dump.gpg` as a
  30-day artifact. `.gitignore` now blocks `*.dump` / `*.dump.gpg`. Needs the `SUPABASE_DB_URL` and `BACKUP_PASSPHRASE`
  repo secrets. Storage files aren't included yet. See **Backups** above for restore steps. No app code changes, so no
  version bump.

- **2026-10-20 — Reset-password and Email-confirmed pages match sign-in (v214).** /reset and /confirmed still had the
  pre-redesign look (navy "TD" box, navy buttons, beige ground). They now use the sign-in page's dark ground with the
  teal glow, the real logo, centred headings and teal buttons. Styling only; no logic changes.

- **2026-10-19 — Clean URLs; Dashboard is now /home (v213).** New `vercel.json` turns on Vercel `cleanUrls`
  (`trailingSlash: false`): every page is served without `.html` (/home, /calendar, /ledger, /student?id=…, /login …),
  and any old `*.html` address 308-redirects to the clean one, so bookmarks keep working. `app.html` was renamed to
  `home.html`; `/app` and `/app.html` redirect to `/home`. All internal links, `location.replace`/`href` targets and the
  nav config use the clean form ("home", "ledger", "login?mfa=1", "student?id=…"); the login footer's home link is "/".
  Supabase auth redirects now use absolute paths on the current origin: Google sign-in → `/home`, password reset →
  `/reset`, sign-up confirmation → `/confirmed`. The tab-bar "tap the tab you're on" check compares page names via
  `pageKey()` (strips `.html`, "" → "index"), so it works for old and new URLs. Tab highlighting itself comes from each
  page's `TL.requireAuth("<id>")`, not the URL, so it was unaffected.
  **Local preview:** `python3 -m http.server` doesn't understand clean URLs, so links like "home" 404 locally. Test on the
  Vercel preview, or run any static server with a "serve x.html for /x" rewrite.

- **2026-10-19 — Calendar Month view: spill-over days (v212).** The days from the months either side (e.g. 26–31 Oct
  in November) are dimmed and show only logged lessons — their Not logged ones belong to that other month and its
  Log chip, so the chip count always matches the Not logged lessons on screen. Week/Day views unchanged.

- **2026-10-19 — Calendar: "Log N" chip (v211).** When the period on screen has faded "not logged" blocks, a small
  dashed chip ("Log 7") sits next to the date (after Today on desktop). It logs exactly what you see: Week view = that
  Mon–Sun, Month view = that calendar month, Day view = that day. Hidden when there's nothing to log or when "Not logged"
  is filtered out. Uses the Calendar's own projection (slot_id|slot_date claims, end dates, active slots), re-reads the
  months fresh before inserting so nothing is duplicated, and asks to confirm ("Log 7 lessons for 9–15 Nov…?").
  Ledger's "Log lessons" menu keeps the custom-range options.
  First time the chip appears, a short one-time tip points at it; the Filters tip that follows now says
  "Tap a status to hide those lessons, e.g. Not logged". Tips say "Not logged", matching the legend.
  Calendar tips now queue (whenNoTip) so only one shows at a time.
- **2026-10-18 — Students: no count on the Discontinued tab (v210).** The "Discontinued · N" number was the only count in
  the Active | Discontinued | All bar; removed. The count still shows once you open Discontinued.

- **2026-10-18 — Home "Today": the row shows today's note once written (v209).** Each Today/Tomorrow row used to
  show only the *previous* lesson's recap, so after adding a note it still read "No notes recorded for that lesson".
  Now a lesson's own note (Topics/Homework/Remarks) replaces the recap under "Today's note"; with no note yet, the
  last-lesson recap shows as before (empty wording now "No notes from that lesson.").

- **2026-10-18 — No more "Loading…" flashes anywhere (v208).** Every page now shows grey shimmer placeholders while
  its data loads: Schedule (planner + calendar), Students, Exams, Ledger, Invoices, Insights and the student profile.
  Loading lines and "—" figures are marked `data-sk` in the HTML; `skWatch()` in app.js drops the marker the moment the
  page writes real content into them (15s safety net). List areas get skeleton rows that the page's own render replaces.
  Known separate issue: materials.html (owner-only) markup and materials.js are out of sync and the page errors on load.

### 2026-10-18 — No spinner while signing in (v207)

The boot screen (shown for a moment while sign-in is checked, before the page mounts) still painted
the pre-redesign navy sidebar strip with a spinning circle. It now paints the outline of the real
layout: the white top bar (desktop) or white tab bar (phone) and a grey shimmering title placeholder,
then the page's own skeletons take over. Removed three stale `body:has(#view)` overrides.

### 2026-10-18 — Home: skeleton placeholders instead of "Loading…" (v206)

Home now shows its shape immediately: grey shimmering bars for the money figures and the week count,
and placeholder rows in Today / Tomorrow / Upcoming exams, which the real content replaces in place
(no jumping). Sections carry `.sk-on` in app.html; `dashboard.js` removes it when `load()` finishes
(in a `finally`, so an error never leaves the page stuck loading). Shared `.sk`, `.sk-rows` CSS in
app.css for other pages to reuse. Respects Reduce Motion (no shimmer).

### 2026-10-18 — No surprise Google sign-in on the Calendar (v205)

The Calendar page used to request a Google token on load when Calendar sync had been connected
(`requestAccessToken({prompt:""})`). Google's token client can only open a popup, so this was normally
blocked silently, but after a double-click on Schedule the second click counted as a user gesture and
the Google sign-in window appeared. Removed: the token is only requested when you press Connect / Sync now.

### 2026-10-18 — Desktop forms slide in from the right (v204)

On desktop, every add/edit form (`.td-form`) is now a full-height right-hand panel (480px; the invoice
preview 760px), like the detail panels: the page stays visible on the left, Save/Cancel are pinned to
the panel's foot, click outside to close (still asks if you've typed). Phones keep the bottom sheet;
small confirm dialogs stay centred.

### 2026-10-18 — One colour for every main button (v203)

17 buttons still used the old navy `.btn-primary` (Save lesson, Save student, Save exam, Save notes,
Mark paid, Log lessons, Upload, Confirm…) while newer ones used teal `.btn-gold`. Both classes now render
the same teal (house style: teal is the only accent); destructive confirms keep `.btn-danger` red.

### 2026-10-18 — Forms: ✕ removed (v202)

Save/Cancel are always visible at the bottom and phones can swipe the sheet down, so the ✕ was a third
way to do the same thing. Ways out now: **Cancel** (closes), **swipe down** (phones) or **tap outside**,
both of which ask "Discard changes?" if you've typed anything.

### 2026-10-18 — Fix: form ✕ / swipe / discard check did nothing on real phones (v201)

`mountShell` rebuilds the page from `view.innerHTML`, which copies attributes and markup but drops
event listeners. On a real device sign-in takes a moment, so `enhanceForms()` ran first, marked forms
with `data-td-form`, then the copy kept the ✕ and the marker but lost its listeners, and the second
`enhanceForms()` skipped them. Now the "set up" marker is a JS property (not copied) and any copied ✕ is
replaced. Reproduced with a 400ms sign-in delay in the test mock; ✕, swipe-down and discard check all
pass with slow and instant sign-in. (Lesson: test with a slow `getSession`, not just the instant mock.)

### 2026-10-18 — Swipe a form down to close it (v200)

- **Phones:** drag the form sheet down to close it (it follows your finger and the page fades in; a
  short drag springs back). Only starts when the form is scrolled to the top and the drag is clearly
  downward, and not from inside a field. If you've typed anything it asks "Discard changes?" first.
- **✕** is bigger (44px) and responds to the touch itself (`touchend`), since Raphael's iPhone didn't
  react to it. Also: the previous ✕ change shipped without a cache-bust bump; this is v200.

### 2026-10-18 — Forms: ✕, pinned buttons, bottom sheet, no accidental discard (v199)

Applied to every `.modal-backdrop` form in app.js (`enhanceForms()`), except small confirm dialogs:
- A **✕** in the top-right corner (uses the form's own Cancel/Close button, so each page's close logic runs).
- **Save / Cancel pinned** to the bottom of the form while you scroll (sticky `.modal-actions`).
- **Phones:** the form is a bottom sheet (grab handle, rounded top, slides up), full width, up to the
  top 44px, buttons full-height 46px.
- **Tap outside or ✕:** closes if nothing changed; if you've typed anything it asks "Discard changes?"
  (Keep editing / Discard) first. **Cancel** always closes straight away. Snapshot taken when the form opens.

### 2026-10-18 — Forms don't wiggle sideways; student tabs per student (v198)

- **Add/edit forms (Exams, Students, Planner, Calendar, Ledger):** on iPhone, Safari gives date/time
  inputs a minimum width, which could make a two-column form row a few px wider than the screen, so
  the form scrolled sideways. Fields now can't exceed the form (`min-width:0`, plain-appearance
  date/time at 44px), forms only scroll vertically (`touch-action:pan-y`, `overflow-x:hidden`), and
  the page behind an open form stays still.
- **Student page tabs:** each student opens on **Lessons**. The tab is remembered per student for this
  visit only (`sessionStorage td_stab_<id>`), so Notes on Student A doesn't carry over to Student B, but
  going back to Student A returns to Notes. Links can open a tab with `?tab=notes`. Replaces the global
  `tl_student_tab`.

### 2026-10-18 — Client view is instant both ways (v197)

No more reload when showing money again. While Client view is on, a MutationObserver swaps every
dollar figure that reaches the screen (existing, re-rendered, or added later) for `$•••` before the
browser paints, and keeps the real text in a Map; turning it off restores those text nodes in place.
`TL.sgd()` always returns the real figure now; masking is purely on screen. Fires `td:clientview`
({on}) for pages that want to react. Tested: hide/show on Home, student, Ledger, Calendar, including
pages opened while hidden and figures rendered after hiding: 0 leaks, 0 reloads.

### 2026-10-18 — Client view tip points at the eye (v196)

`TL.coach(key, el, html, {above:true})` can open a tip above its anchor (arrow underneath; uses
`position:fixed` when the anchor is fixed). The Client view tip now opens above the floating eye on the
first page a new user visits (on the Calendar it waits until the Calendar's own tips are done).

### 2026-10-18 — Client view: one floating eye, instant hide (v195)

The header button and "Exit client view" pill are replaced by one floating eye on every page, bottom-left on
phones and desktop (same spot everywhere; clear of the + at bottom-right). Tap = hide money **instantly, no
reload**: `setClient(true)` sets the flag, applies the CSS (Home money card, calendar colours, student
KPIs, money pages → "Money is hidden") and rewrites every `$123.45` already on screen to `$•••`;
anything rendered later goes through `sgd()`. Tap again = show (reloads to re-render cleanly). The eye
fills ink while on. One-time tip now points at the eye.

### 2026-10-18 — Client view: hide money everywhere (v194)

T-Leng updates TutorDeck during class, where students can see the screen. **Client view** (eye button
in every page header; replaces the student page's Parent view) hides money app-wide, per device
(`localStorage td_client`), until you tap it again or "Exit client view" (floating pill).
- `TL.sgd()` returns `$•••`, so every amount in the app is masked.
- Home: the Money card is hidden; Teaching stays.
- Calendar: paid/unpaid look like ordinary bookings (no colours, no Paid/Unpaid filters); the lesson
  popover drops the amount, status tag and "Edit in Ledger"; past exam scores are hidden.
- Ledger / Invoices / Insights: replaced by a "Money is hidden" card with Exit client view.
- Student page: fee KPIs swap for the progress stats (attendance, latest scores, next exam); Paid/Unpaid
  badges hidden. Notes and editing still work, so you can update during the lesson.
- One-time tip on the eye button (Home). `TL.isClient()` / `TL.setClient(on)` for other pages.

### 2026-10-18 — Calendar key: filters vs symbols (v193)

Under the calendar, the status filters are now real pill buttons (Paid · Unpaid ·
Upcoming · Not logged · Cancelled; off = dashed, greyed, `aria-pressed`). The symbol explanations sit on
their own quiet line: ✦ One-off · ↻ Postponed · ⚠ Clash (red outline). Tip text now says "Tap a status"
instead of "Tap a colour".

### 2026-10-18 — Calendar tips point at what they explain (v192)

Two one-time tips instead of one under the view switcher: on phones **"Swipe the calendar"** points at
the calendar's day header first; after "Got it", **"Filter the calendar"** points at the colour key — but
only once the key is scrolled into view (IntersectionObserver), so it's never shown off-screen. Desktop
gets just the filter tip. Keys `td_tip_cal-swipe`, `td_tip_cal-filters`.

### 2026-10-18 — One-time Calendar tip (v191)

`TL.coach("cal-filters", …)` under the view switcher, shown once per browser: on phones "swipe to change
day/week + tap a colour in the key to hide/show those lessons"; on desktop just the colour-key filter.

### 2026-10-18 — Tapping an exam in the Calendar shows it first (v190)

Exam chips open the same popover/bottom sheet as lessons: student, type · subject, date (and "in 5
days" amber within 14 days, or "4 days ago"), topics, remarks, result (78/100 · 78%) or "No result yet",
with **Open in Exams** (or **Add result in Exams**) and **Student profile**. Calendar now loads exam
topics/score/remarks too.

### 2026-10-18 — Calendar hour range only grows (v189)

The shared hour range now also counts every lesson already loaded (not just the three swipeable
weeks), and it only ever widens while the page is open (`stickyBd`). So postponed or one-off lessons
outside your Planner hours can't make the grid shrink and grow as you swipe; at most it widens once.

### 2026-10-18 — Calendar grid never jumps while swiping (v188)

- Hours come from **your teaching hours**: every active weekly Planner slot, widened only if a lesson in
  the three swipeable days/weeks falls outside. The grid keeps its scale week to week.
- The exam row is **always there at a fixed 28px**: first exam + "+N" per day (tap still opens Exams),
  so weeks with and without exams line up.
- Every day number sits in the same 26px box as "today", so the week containing today isn't taller.

### 2026-10-18 — Hour labels stay put; only the days slide (v187)

Day and Week views draw the hour column once, outside the carousel (`.cal-gfix`), and the three panes
render without their own gutter (`renderGrid` opts `noGutter`, shared `bd` hour range, `forceAllday`
so exam rows line up; `alignGutter()` sizes the spacer to the pane headers). The shared range covers
the three days (Day) or three weeks (Week) you can swipe between. Month unchanged.

### 2026-10-18 — Calendar carousel: see the next day/week/month while you swipe (v186)

The calendar renders three panes side by side, [previous | current | next], in a track inside a
clipping viewport; dragging moves the track, so the neighbour you're swiping toward shows its real
lessons. Past ~20% of the width (max 80px) it slides over and re-centres; otherwise it snaps back.
Works in Day (timeline only; strip stays), Week and **Month (swipe now enabled)**; the arrows slide too.
Neighbour months are fetched before painting (`ensureData` awaits `neighborMonths()`). Renderers draw
into `calEl()` (a pane) instead of `#cal`; the current pane is painted last so popovers use its data.
Reduce Motion: instant change.

### 2026-10-18 — Calendar slides when you move (v185)

The view follows your finger on a sideways swipe (vertical scrolling untouched; `touch-action:pan-y`),
then slides out and the next day/week slides in (~0.2s). A short drag snaps back. The ‹ › arrows, the
day-strip taps and "today" use the same slide. In Day view only the timeline moves; the strip stays.
Phones set to Reduce Motion get the old instant swap. Month view doesn't swipe.

### 2026-10-18 — Floating + on Students, Planner and Exams (v184)

On phones, a page's main add button (marked `data-fab="…"`) becomes the same floating teal + as the
Calendar, bottom right in thumb reach; app.js creates it and clicks the original (hidden on phones).
Add student / Add slot / Add exam. Desktop unchanged. Ledger left alone (its main action varies).

### 2026-10-18 — Calendar opens on Week everywhere (v183)

Week is the default on phones and desktop until you pick another view; your choice is remembered per
device (`tl_cal_mode`). Retired 3 days / List choices fall back to Week.

### 2026-10-18 — Phone calendar: Day | Week | Month, thumb-friendly (v182)

Trial views trimmed: phones get **Day** (default) | **Week** | **Month**; 3 days and List retired (a saved
`tl_cal_mode` of either falls back to Day). Thumb zone: **Add lesson** is a floating teal + at bottom
right (pre-fills the day you're viewing in Day view); the top Today/Add buttons are hidden on phones —
**tap the Schedule tab again to jump to today** (app.js fires `td:tabagain` when the active tab is
re-tapped; any page can listen). Swipe still moves day/week. Week keeps starting on Monday so the
weekend stays together. Desktop unchanged.

### 2026-10-18 — Phone calendar: Day / 3 days / Week / List / Month to try (v181)

Phones get five views (desktop unchanged: Week | Month). **Day** (new default on phones): Mon–Sun strip
with a dot per lesson (red dot = exam), tap a day for its Google-style timeline at taller hours.
**3 days**: the timeline with three columns. **Week**: the original 7-column grid, now with names on
whole words. **List**: the v176 agenda. Swipe left/right on the calendar to move along. The choice is
remembered per device (`tl_cal_mode`). `renderWeek` is now a general `renderGrid(range, dates, el)`.

### 2026-10-18 — Landing copy: "Made by tutors, for tutors" (no version bump)

Hero line, meta description and the closing CTA ("we'll let you know") now speak for both founders
instead of one tutor. index.html + landing.html; text only.

### 2026-10-18 — Login + landing in the TutorDeck look (v180)

- **Login:** ink background with a teal glow, the real logo instead of the gold "TD" badge, "Welcome
  back" / "Set up your tuition business in a minute", full-width Sign in | Create account tabs, teal
  primary button, links to home/Privacy/Terms under the card. Logic untouched.
- **Landing (index.html + landing.html):** Manrope + ink/teal instead of Georgia + navy/gold. The hero
  card now shows a slice of the real app (Collected bar, an amber "Not invoiced" row, sent and paid
  rows); feature icons are proper line icons on teal tint; teal CTA (full width on phones).
  landing.html keeps its MugCorner footer line (to-do 1 still open).

### 2026-10-18 — Settings: grouped cards, one Save (v179)

Same fields and ids, regrouped: **Business** (name, invoice prefix, financial year), **Getting paid**
(PayNow type + ID with "Parents pay to …" preview; bank transfer folded into a "Bank transfer details"
expander), **WhatsApp messages** (templates in an expander), then a sticky **Save changes** bar (teal;
floats above the phone tab bar). Two-factor and Your data are separate cards below; their buttons are
secondary, and Delete account is red text. Fields sit two-up on desktop.

### 2026-10-18 — Exams: list + detail sheet (v178)

Each exam is one row: date block (day + month, year shown if not this year), student, type · subject ·
topics, and on the right "in 5 days" (amber within 14 days) or the score (78/100 · 78%) / "Add result".
Tap → sheet with date, topics, result, remarks; **Add result** (teal, past exams without a score),
Edit exam, Student profile, Delete (red text). The per-row Edit/Delete links are gone.
Calendar's exam chips still deep-link and highlight the row (`?highlight=`).

### 2026-10-18 — Records: one lesson sheet everywhere (v177)

Tapping any Records row (phone **and** desktop) opens the lesson sheet: student + date · time and the
amount up top, subject/level/status, then **Mark $X as paid** (teal, only when unpaid), Edit or
postpone, Cancel/Restore, Open student profile, and Delete (red text). Desktop's hover Edit/Cancel/
Delete links are retired (checkboxes for bulk actions stay). Phone rows lead with the student name.

### 2026-10-18 — Schedule redesign: Calendar + Planner (v176)

- **Calendar:** one toolbar (‹ range › · Today · Week | Month · **Add lesson**); the status filters
  moved into the key under the calendar ("Scheduled" is now "Upcoming"). **Phones get an agenda list
  for Week** (day headers, time + duration, status bar and label) instead of a 7-column grid; the
  lesson details open as a bottom sheet with a backdrop. Desktop grid restyled (teal today, softer).
- **Planner:** light day headers with the day total, "Every week $X · N slots" summary, calm slot
  cards (time, student, subject · level, amount in ink, not teal). **The × on each card is gone:
  tap a slot → Edit → "Remove slot"** (same confirm). Empty days collapse to one dashed line.

### 2026-10-18 — Privacy policy and terms filled in (no version bump)

Ready for Google OAuth verification of Calendar sync. Consent version stays **v1**.
- **privacy.html:** dated 18 October 2026; contact/DPO email tutordeckadmin@gmail.com; hosting named
  (Supabase in Singapore, website served by Vercel); overseas-transfer paragraph rewritten.
- **New section 6, "Google sign-in and Google Calendar":** the two scopes, what synced events contain
  (name, subject, level, time, fee, paid status), the token living only in the browser, the Limited Use
  statement and how to revoke access. Later sections renumbered 7–12. Checked against
  `assets/js/calendar.js`: only events tagged `tlengSync=1` are read, updated or deleted.
- **terms.html:** dated; contact email; Payments now says the Service is free and fees will be
  announced before any charge.
- Review fixes: section 1 now lists uploaded files (payment screenshots, materials); consent section
  points to Settings → delete account; fixed "Pte. Ltd.." in the terms.
### 2026-10-17 — "Since 8 Oct" instead of "oldest 9 days" (v175)

Who owes you rows show the date of the oldest unpaid lesson ("since 8 Oct"; desktop: "2 lessons · unpaid
since 8 Oct") instead of a day count. Invoiced rows lead with "Invoice sent 17 Oct". Turns owed-red at 30+
days (and only then shows on phone for invoiced rows).

### 2026-10-17 — Cleaner gaps between Who owes you cards (v174)

Row cards used the big two-layer page shadow, which stacked into a grey band between rows. They now use
a hairline shadow only.

### 2026-10-17 — Calmer not-invoiced rows (v173)

One amber cue per row: the outline stays, "Not invoiced" becomes plain amber text (no pill), and the
age ("9 days") is grey unless the oldest lesson is 30+ days old (then owed-red).

### 2026-10-17 — Not-invoiced rows outlined in amber (v172)

Who owes you rows are now separate cards; rows not yet invoiced get a 1.5px amber outline and an amber
*outlined* "Not invoiced" label, matching the sheet's amber-outlined **Send invoice** button.

### 2026-10-17 — "Not invoiced" on Who owes you (v171)

Uses `invoices.sent_at` (needs db/migration_invoice_sent.sql; hidden until it's run). Ledger loads every sent
invoice's `data.lesson_ids` (`loadSentMap()`); a student/household's unpaid lessons count as invoiced only if
**every** one is on a sent invoice (`sentFor()`), so new lessons since the last invoice flip it back.
- Rows: amber **Not invoiced** chip, or quiet grey "invoice sent 17 Oct". Phones show the short form
  ("9 days", "sent 17 Oct"); lesson count lives in the sheet header.
- Sheet: the invoice button reads **Send invoice** with an amber outline when not invoiced, otherwise a plain
  **Resend invoice**. Sending on WhatsApp refreshes the list immediately.

### 2026-10-17 — Invoices: Saved → Sent → Paid; "Payment screenshot" (v170)

**Needs `db/migration_invoice_sent.sql`** (adds nullable `invoices.sent_at`). The pages work before it's run:
Invoices detects the missing column and simply hides the Sent bits.
- Tapping **Send on WhatsApp** in the Ledger now stamps `sent_at` on the saved invoice ("Save to app" alone
  does not). Invoices shows **Not sent** (amber) / **Sent <date>** / **Paid <date>**, a **Not sent** filter,
  a "Not sent yet" count in the summary strip, and **Mark as sent** / Undo in the sheet for invoices sent
  some other way. CSV export gains a Sent column.
- "Proof" is now called **Payment screenshot** in the UI (the stored field is still `proof_path`).

### 2026-10-17 — Invoices redesign: list + detail sheet (v169)

- Summary strip: **Paid** · **Awaiting payment** · **Proof attached (x / y)** for the chosen period.
- One control row: **All | Awaiting · N | Paid**, a period picker (This year / Last year / All time /
  Custom dates…) and ⋯ → Export CSV. Period now counts paid invoices by paid date and awaiting ones by
  issue date (previously any date range silently hid every unpaid invoice).
- Each invoice is one row (initials, student, invoice no · issued date, amount, Paid <date> / Awaiting chip,
  📎 when proof is attached). Tap → sheet (bottom on phones, right panel on desktop) with **Mark as paid**
  (primary) / Mark as unpaid, Print / Save PDF, Open Ledger, paid date, proof attach/view/remove, the invoice
  preview, and Delete. All actions reuse the existing functions (togglePaid still syncs lessons).

### 2026-10-17 — Needs notes above Today on phones (v168)

Phone order is now Needs notes (only shown when something is missing notes) → Today → Tomorrow → Exams.

### 2026-10-17 — Shorter Home on phones (v167)

Phone-only (≤820px): Money card drops the bar legend; **Needs notes** collapses to one tappable line
("Needs notes · 3 ▾", `#yd-toggle`); an empty **Tomorrow** shrinks to one slim line; Today's lessons are
flat rows; Upcoming exams shows the next 3 (All → Exams). Desktop unchanged. Roughly 30% less scrolling.

### 2026-10-17 — Home: one Money card + labelled Money / Teaching sections (v166)

The four stat tiles and the separate "This month" bar repeated the same numbers, so they became one
**Money** card: Collected (with "26% of $X booked") beside Owed to you (all-time, links to the Ledger), the
month's collected / unpaid / upcoming bar underneath, and "See income ›" to Insights. Below it, a
**Teaching** section (header shows lessons this week) holds Today, Needs notes, Tomorrow and Upcoming exams
("N in the next 14 days" now sits in the exams card). Today no longer repeats the date.

### 2026-10-17 — No full stop after the business name on Home (v165)

Avoids "Ltd.." on names ending in "Pte. Ltd." and reads less like a slogan.

### 2026-10-17 — Home greeting toned down (v163)

Dropped the handwritten Sacramento script (too loud next to the rest of the app). The greeting is back
to a small grey Manrope line over the business name, now 40px desktop / 32px phone (was 64 / 44).

### 2026-10-17 — Handwritten Home greeting (v162)

The greeting line is now a teal handwritten script (Google Font **Sacramento**, the closest free match
to the Mac's "hello"), over a bigger business name (64px desktop / 44px phone). Sacramento is only used
here; it's loaded via a second `@import` at the top of app.css.

### 2026-10-17 — Apple-style Home headline (v161)

Home's title is now two lines instead of "Good afternoon, Raphael Tuition": a small grey greeting
("Good afternoon") over the business name in large, heavy, tightly-tracked type with a full stop
("Raphael Tuition."), then the date. Classes `.hi-eyebrow` / `.hi-name` in app.css; built in
`requireAuth()` (app.js). Falls back to just the greeting if no business name is set.

### 2026-10-17 — Merge removed from the roster menu (v160)

The ⋯ menu is now Edit details / Discontinue (or Reactivate) / Remove. The merge code (`openMerge`, `doMerge`,
`#merge-modal`) is left in place, unused; to bring it back, re-add the `data-merge` button in `rowHtml()`
(students.js — there's a comment with the exact line).

### 2026-10-17 — Cleaner Students roster (v159)

- Rows: initials avatar, name, level chip, parent, contact. The whole row opens the profile (desktop too),
  so the "Profile" button is gone; Edit details / Merge with… / Discontinue (or Reactivate) / Remove moved
  into one **⋯** menu per row.
- **Active | Discontinued · N | All** toggle replaces the status dropdown (default Active; the hidden
  `#s-status` select still drives `renderRoster()`). Level/Parent filters stay on desktop and fold behind a
  **Filter** button on phones. Search also matches parent names in the placeholder copy.
- Phones: a single white list with "level · parent" under each name.

### 2026-10-17 — Quieter "Exit parent view" pill (v158)

The pill is now frosted white with grey text and a thin border (was solid navy), smaller, and sits
bottom-right on desktop / centred above the tab bar on phones. Extra bottom padding in Parent view so it
never covers the last row.

### 2026-10-17 — First-time tips; Parent view exit pill (v157)

- New helper **`TL.coach(key, anchorEl, html)`** (app.js): a small dark tip under an element, shown ONCE
  per browser until the tutor taps **Got it** (remembered in localStorage as `td_tip_<key>`). Use it to
  introduce new / non-obvious features instead of permanent banners.
- First use: the student page's **Parent view** button explains itself once.
- Parent view no longer shows the "fees and editing are hidden" banner (the parent saw it too). Instead a
  neutral floating **Exit parent view** pill sits at the bottom of the screen (above the phone tab bar).

### 2026-10-17 — Parent view rebuilt around progress (v156)

The Tutor | Parent toggle became one **Parent view** button (eye icon). In Parent view:
- a slim teal banner "Parent view · fees and editing are hidden" with **Exit** sits above the card;
- the money strip is replaced by parent-friendly stats — lessons attended, latest score per subject
  (up to two, with ▲/▼ vs the previous exam) and the next exam (`renderParentKpis()` in student.js);
- the Progress tab opens first (tabs: Progress · Lessons · Schedule); Edit, Ledger, contact details and
  the Notes tab are hidden; Lessons shows past lessons only (no empty "No notes recorded" future rows).
Also fixes the card losing its bottom padding (clipped avatar) when the money strip was hidden.

### 2026-10-17 — Cleaner student profile header; "More info" on phones (v155)

The header's label wall (LEVEL / CONTACT / LOCATION / MESSAGES TO) became a level chip (plus
Discontinued / "Until <date>" chips when relevant) and icon lines: phone (tap → WhatsApp chat via wa.me),
location, "Messages to <name>", notes. Desktop shows the lines inline; phones hide them behind a
**More info ▾** toggle so the card is just initials, level, buttons and totals.

### 2026-10-17 — Student profile redesign; named greeting on Home (v154)

- **Student page** (`student.html`): a profile card (initials avatar, level/contact/location/messages-to,
  Edit + Ledger, Tutor | Parent view) with the four totals in one strip, then tabs
  **Lessons · Notes · Progress · Schedule** instead of one long scroll (last tab remembered per browser).
  Parent view (was "Client view") hides money/editing as before and folds Notes into Lessons.
- **Progress chart:** fixed a bug where the first two subjects were both teal. Subjects now get a fixed,
  colour-blind-checked order (blue `#2a78d6`, orange `#eb6834`, violet `#6250d6`, pink `#e87ba4`,
  yellow `#eda100`, aqua `#1baf7a`; validated with the dataviz palette checker) and each line ends in a
  direct label with its latest %. Phones get a smaller canvas so labels stay readable.
- Group sub-tabs (Roster | Exams) no longer show on the student page, where neither applies.
- **Home** greets by business name: "Good afternoon, Raphael Tuition" (falls back to just the greeting).

### 2026-10-17 — TutorDeck logo (v153)

New product mark: a small stack of cards in white on a teal rounded square (`assets/img/logo.svg`, also
inlined as `LOGO` in app.js). Desktop top bar now shows the logo + "TutorDeck" on the left; the round
avatar on the right keeps the tutor's own business initials, and its menu shows the business name + email.
The phone More sheet shows the logo with the tutor's business name. Every page uses the logo as its
browser-tab icon (favicon).

### 2026-10-17 — Outstanding: plain list + slide-up detail sheet (v152)

"Who owes you" is now a clean list — avatar, name, lesson count, how old the oldest debt is (amber ≥7 days,
red ≥14) and the amount. Tap a row (student or household) to open its **sheet**: a bottom sheet on phones,
a right-hand panel on desktop. The sheet holds everything the old card had: tick lessons, **Mark all paid**
(primary), Remind, Invoice, per-lesson Mark paid, and the household "together" actions. Ticking lessons
swaps the whole-balance buttons for "… selected" ones. The sheet re-renders from fresh data after each
action and closes itself once that balance is cleared.
Implementation: `renderOutstanding()` builds `outBlocks` (one HTML card per student/household, same
markup and data-attributes as before) and wires the existing handlers on `#owe-body` instead of
`#outstanding`; `openOwe(key)` / `closeOwe()` manage the sheet. No payment/invoice logic changed.

### 2026-10-17 — Top navigation bar on desktop; sidebar removed (v151)

Desktop now has a slim sticky bar across the top: brand · Home · Schedule · Students · Money, with
Materials/Settings as icon buttons and an account avatar (email + Sign out) on the right. Page content
is centred (max 1240px). Under 1000px the nav shows icons only; phones (≤820px) keep the bottom tab bar.
The old `.sidebar` markup is no longer rendered (`mountShell()` in app.js builds `.topnav`).

### 2026-10-17 — New TutorDeck look: ink + teal, Manrope (v150)

Picked from three mocked directions (canvas "TutorDeck visual directions", option B with C's font).
- **Font:** Manrope everywhere (headings, body, numbers; tabular figures). `--serif` now points at the
  same family so older rules keep working.
- **Colours:** ink `#13233F` (text, sidebar), one accent teal `#0F766E` (primary actions, active tab, paid),
  owed `#B4432F`, warning amber `#B45309`, warm-white ground `#FAF9F6`, lines `#E8E5DE`. The old gold and
  cream are gone; the var names (`--gold`, `--cream`, `--navy`) still exist but now hold the new values.
- Phone tab bar is white with a teal active tab; desktop sidebar stays ink with a teal active item.
- Overdue tags are amber (a warning), not the accent.
- Marketing pages (index/landing/privacy/terms) not restyled yet.

### 2026-10-17 — Ledger declutter (v149)

- The three big KPI cards became one slim summary strip: **Owed** · **Collected** · **Booked** for the
  selected month (same ids, so `ledger.js` logic is unchanged).
- One control row: Outstanding | Records + a compact month navigator. "This month" only appears when
  you've moved off the current month; "All" is now an "All time" chip.
- Records toolbar: **+ Add lesson** is the one primary button. Log this week / Log this month / custom
  range live in a **Log lessons ▾** menu; Export CSV moved into **⋯**.
- Desktop rows: actions ("Edit", Cancel, Delete) stay hidden until you hover the row. "Postpone / edit"
  is now just "Edit" (the form still handles postponing).
- Phones: Records filters fold behind a **Filter** button next to search; the Outstanding cards make
  **Mark all paid** the solid primary button with Remind / Invoice as quiet text buttons.

### 2026-10-17 — Home redesign; finance moves to Money → Insights (v148)

The Dashboard's Finance | Teaching and Month | Year toggles are gone from Home.
- **Home** (`app.html`): greeting + date, four small tap-through tiles (Owed to you → Ledger, Collected
  this month → Insights, Lessons this week → Calendar, Exams in the next 14 days → Exams), then Today,
  Needs notes, Tomorrow, Upcoming exams and a slim "This month" collection bar. Desktop is two columns
  (Today/Tomorrow left; Needs notes/Exams/This month right); phones stack them in that priority order.
- **Insights** (`insights.html`, new Money sub-tab): the old Finance view unchanged (month KPIs,
  collection bar, income chart, Year view with by-student / by-subject breakdowns).
- `dashboard.js` serves both pages: it reads the page id from `#view[data-page]` and skips any element a
  page doesn't have (`setText`, guarded chart/teaching/toggle code).
- KPI tiles are 2-per-row and smaller on phones everywhere.

### 2026-10-17 — New navigation: 5 grouped tabs with icons (v147)

Nine equal nav items became four groups plus "More", so it's clearer where things live:
**Home** (Dashboard) · **Schedule** (Calendar, Weekly planner) · **Students** (Roster, Exams, student
profiles) · **Money** (Ledger, Invoices) · **More** (Materials, Settings, Sign out).
- Phones: a fixed bottom tab bar (icon + label) replaces the ☰ drawer; More opens a bottom sheet with
  Settings, Materials and Sign out.
- Desktop: the sidebar shows the four groups; Materials/Settings/Sign out sit at the foot.
- Pages inside a group show as underline sub-tabs under the title (e.g. Calendar | Weekly planner).
- Proper line icons (Lucide paths, inline SVG) replace the old text symbols. All in `mountShell()` in
  `assets/js/app.js` (`GROUPS` / `EXTRA`) and the "Navigation v2" block at the end of `app.css`.

### 2026-10-17 — Sign out always visible in the phone menu (v146)

On iPhone the ☰ drawer was sized with `100vh`, which is taller than the visible screen when Safari's
toolbar is showing, so the Sign out button at the bottom sat hidden behind it. The drawer now uses
`100dvh` (the visible height) plus the safe-area inset, and Sign out has a bigger tap target.

### 2026-10-17 — Rebrand "T-Leng Tuition" → TutorDeck across the UI (v145)

Every page title, the login / email-confirmed / password-reset cards, the landing page header and
footer, and the Privacy/Terms pages now say **TutorDeck** (monogram **TD**). Privacy/Terms name
**TutorDeck Pte. Ltd.** as the provider. The sidebar still shows each tutor's own business name; only
its fallback (no business name set) changed to TutorDeck. Reminder messages with no business name now
say "from your tutor" instead of "from T-Leng Tuition". Business-name placeholders read
"e.g. Bright Minds Tuition". Data export downloads as `tutordeck-data-YYYY-MM-DD.json`. Removed the dead
`tlengengtuition-oss.github.io` link from the landing footer. Internal identifiers (`TLENG_CONFIG`,
the `tlengSync` Google Calendar tag) are unchanged on purpose — renaming the tag would orphan
already-synced calendar events.

### 2026-10-17 — Sync `dev` with `main`, add CLAUDE.md, README for Vercel (v144)

Merged `main` into `dev` (T-Leng's Teaching "needs notes" + Planner-names change and the landing
footer), which had also been numbered v143, so this bumps to **v144** to keep the cache-buster
unique. Added `CLAUDE.md` (project context, protected-`main` branch workflow, live-DB warnings,
conventions) so every Claude session loads it. README now documents the Vercel hosting and the
feature-branch → PR workflow instead of GitHub Pages.

### 2026-10-02 — Explicit `one_off` flag on lessons; Planner can hard-delete slots again (v143)

The ✦ "one-off" status used to be *inferred* from `slot_id IS NULL`, which was fragile: deleting a
weekly slot nulled `slot_id` on its past lessons (DB `on delete set null`) and silently mislabelled
real recurring lessons as one-off. Now each lesson stores its own `one_off boolean` — set at creation
(generated / logged-from-slot → false; manual ad-hoc adds in the Ledger or Calendar → true) — and every
✦ display (calendar block, detail tag, CSV/Google-Calendar sync) reads that column instead of
`slot_id`. Because the label no longer depends on the slot existing, **Planner "Remove" hard-deletes
again** (reverting v142's retire-only rule) — a slot is just a template, and binning it loses no lesson
history. (Rationale corrected from v142: slots hold no analytic data the Ledger doesn't already have;
the real risk was the mislabelling, which the explicit flag removes.)

**Requires a one-time migration** — run `db/migration_lesson_one_off.sql` in Supabase (adds the
`one_off` column and backfills it from `slot_id`) **before** this ships to main, or the Calendar loads
and lesson inserts will error on the missing column.

### 2026-10-02 — Planner "Remove" retires a slot instead of deleting it (v142)

Deleting a weekly slot from the Planner used to wipe `slot_id` off every lesson it had generated
(the DB's `on delete set null` rule on `lessons.slot_id`), so all that student's logged lessons lost
their recurring link and showed as **✦ one-off**. `removeSlot` now **never hard-deletes** — it always
**deactivates** the slot (`active:false`): it leaves the Planner, stops projecting on the Calendar, and
stops generating new lessons, while the slot and its lessons stay stored and linked (kept for data /
analytics). It comes back by re-adding the slot or reactivating the student. The Planner query now also
filters `active=true` so a deactivated slot disappears from the grid. (Discontinuing a student was never
the cause of the one-off relabelling — that only deactivates slots, keeping `slot_id` intact.)
Pre-existing behaviour, now fixed going forward; lessons orphaned by past hard deletions can't be
auto-relinked (their slot is gone).

### 2026-10-01 — Scheduled discontinuation: a "lessons run until" date per student (v137)

Students can now be given an optional **end date** (e.g. after O-Levels) so logging stops automatically
instead of relying on remembering to discontinue them. Lessons run through the end date **inclusive**;
after it the student is treated as discontinued everywhere, with no new lessons generated and no phantom
projections:

- **Students form** — new "Lessons run until" field; passed the date, a student shows an `ended …` badge
  and moves to the Discontinued section automatically (computed from the date — nothing is deleted).
  Reactivating a past-end student also clears the stale end date. A future date shows an `ends …` badge.
- **Ledger** — Log week / Log month / custom range all skip any date past a student's end date.
- **Calendar** — no projected ("not logged") blocks appear for a student after their end date.
- **Planner & add-lesson pickers** — an ended student drops off the Planner and the manual
  add-lesson student dropdowns, same as a discontinued one.
- One shared definition in `TL` (`isEnded` / `pastEnd`, end date inclusive) so every surface agrees.

**Requires a one-time migration** — run `db/migration_student_end_date.sql` in Supabase (adds the
`end_date` column to `students`) **before** this ships to main, or the student/ledger/calendar/planner
loads will error on the missing column.

### 2026-09-30 — Invoice subject: from the billed lessons (not all Planner slots)

Refined the previous change: sourcing subjects from the Planner slots meant a student with e.g. Math
AND Chinese slots showed *both* on every invoice, even a month where only Math was taught. `subjLevel`
now takes **subjects from the invoiced lessons themselves** (only what's actually billed appears) and
keeps **level from the student profile**. So a Math-only month reads "Math · Sec 3", a mixed month
"Math, Chinese · Sec 3", and a lesson's stale level is still ignored. Verified in a rendered invoice.

### 2026-09-30 — Invoice subject/level: subjects from Planner, level from profile

An invoice read its "Bill to" subject/level from each lesson's own stored fields, so a lesson saved
with a stale subject/level (e.g. the student was switched on the add form without the subject
updating) mislabelled the invoice — one student showing another's level. Rewrote the invoice's
`subjLevel` to source **subjects from the student's active Planner slots** (a student can take several)
and **level from their profile** (one grade across subjects), never from the lesson fields; falls back
to the lessons only when a student has no active slot / no profile level. Ledger now loads student
`level` into `levelById`. Fixes wrong levels on invoices without needing to correct old lesson rows.

### 2026-09-30 — Monthly schedule: logged lessons only (no phantom projections)

Reversed the v133 "project like the calendar" approach — it re-projected the weekly slot onto every
matching weekday and only suppressed a day if a lesson *claimed* that exact occurrence (slot_id|
slot_date). When a lesson was moved by adding a new day rather than postponing (leaving the original
slot occurrence un-resolved), the projection filled the old day back in — a phantom (e.g. a Friday
2–3:30pm showing on 16/10 when that lesson had moved to Thu 15/10). `schedFor` now: if the month has
any logged lessons, show only those real rows (cancelled omitted) — never re-project; only a month
with nothing logged yet falls back to previewing the weekly slots. So a logged month is exactly your
real lessons, phantom-free.

### 2026-09-29 — Monthly schedule now matches the Calendar exactly

The schedule projected from weekly slots but skipped projection per-*date*, so a lesson postponed to
a different day printed a phantom line on its original slot day (the Calendar removes it). Rewrote
`schedFor` to use the Calendar's own claiming logic (calendar.js buildBlocks): a lesson claims its
slot occurrence by `slot_id|slot_date` (so a postponed lesson vacates its original day) plus a
date+time claim; cancelled lessons are omitted. Fetches `slot_id`/`slot_date` on the profile's
lessons now. Verified against postpone-across-dates, time-edit, cancel, and one-off cases.

### 2026-09-29 — Monthly schedule: drop the greeting + WhatsApp contact picker

Removed the "Hi {name}!" line from the schedule message (now opens straight with "Here are your
lessons for {month}:"). Since student/parent numbers aren't linked yet, `sendScheduleWA` no longer
dials a saved contact — it opens WhatsApp with the text so the tutor picks who to send to.

### 2026-09-29 — Student profile: copy-ready "Monthly schedule" to send

Added a **Monthly schedule** card to the student profile (tutor-only) so you can mass-send a student
their month at a glance instead of counting off the calendar. A ‹ month › picker builds an editable
message — greeting + one line per lesson formatted `7/10 (Wed) 4–6pm` + a total — with **Copy** and
**Send on WhatsApp** (opens `wa.me` to the student's contact) buttons and a live count. Occurrences
come from the student's weekly slots projected across the month; a logged lesson wins for its date
(so a postponed/edited-time lesson shows once at its real time and a cancelled one drops out).
`student.js` gains the schedule helpers (`schedFor`/`scheduleMsg`/`timeRange`), stores `slots`
module-level, and only fetches **active** slots now. No schema change.

### 2026-09-27 — Discontinuing a student drops them from the Planner (and Calendar)

Discontinuing a student in the Students tab only flipped `students.active` — their recurring slots
lingered on the Planner and kept projecting lessons on the Calendar/Ledger. Now `setActive` also flips
those slots' `active` flag (Calendar/Ledger already filter active slots, so projections stop and
return on reactivate; logged lessons untouched), and the Planner's `load()` filters slots to active
students — which also hides any already-discontinued students immediately. Reactivating restores the
slots everywhere. (Students discontinued before this shipped: their slots are still `active` in the DB
so the Calendar may still project them until you toggle them off/on once — the Planner already hides
them via the student filter.)

### 2026-09-27 — Calendar Add-lesson: fix student defaults not populating

Choosing a student in the calendar's Add-lesson modal didn't fill in subject/rate — `applyStudentDefaults`
only filled *blank* fields, so once the first student pre-filled, switching to another student did
nothing. Rewrote it to **overwrite** from the chosen student's recurring slot (subject/rate/split) and
their record's `level` (now fetched in `loadStatic`); a student with no recurring slot clears
subject/rate and still fills level. Note: rate/subject come from the recurring **slot** (Planner), not
the student record — a student with no slot has nothing to auto-fill beyond level.

### 2026-09-23 — Calendar: recompute the amount when a lesson's duration changes

Postponing/editing a lesson's times on the calendar (or reverting to slot) updated `start_time`/
`end_time` but never `amount`, so the earned figure stayed stale until you reopened the lesson in the
Ledger and saved. Fixed: the month fetch + calendar block now carry `rate`/`split`, and `savePostpone`
/`doRevert` recompute `amount` via a new `amtFor()` helper — `splitAmt(rate,start,end,split)` when a
rate is stored (matches the Ledger), else the old amount scaled by the new/old duration ratio so it
never drops to zero. Verified the math (5 cases) and a Chrome parse (JSC still throws a false syntax
error on this file). No schema change.

### 2026-08-29 — Calendar: add a lesson without leaving the page

Added a gold **+ Add lesson** button to the calendar toolbar and an add-lesson modal
(`#add-modal`, `ca-*` fields) so a one-off lesson can be logged straight from the calendar instead of
going to the Ledger. `openAdd`/`saveAdd` reuse the calendar's existing helpers (`splitAmt`,
`statusFor`, `refreshAfterMutation`) and insert a lesson with `slot_id` null (shows as a ✦ one-off);
picking a student auto-fills blank subject/level/rate/split from their recurring slot
(`applyStudentDefaults`). No schema change. (Chrome-verified parse — JSC gave a false syntax error
on this file.)

### 2026-08-25 — Mobile: fix white-on-white cards (roster + profile lessons)

The phone list cards (white `.tbl tr`) sat inside a white `.card` container, so they blended together.
Made the container transparent on mobile (`background/border/box-shadow: none`) for the students
roster (`.card:has(#s-table)`, `#disc-card`) and the profile's lesson-history
(`#p-lhist-sec .card:has(#p-ltable)`), so each white card now stands out on the cream page. (Left the
Ledger Records card alone for now — its "today" row is cream-highlighted and would blend on a cream
page; that one wants a flat-list treatment instead.)

### 2026-08-25 — Students roster: clean tappable list on mobile

The roster table became a tall stacked card per student on phones — four labelled lines (Name /
Parent / Level / Contact) plus a five-button action strip, ~one screen each. Added a mobile block in
students.html: each row is now a compact 2-line card (Name + Level on top, Parent + Contact muted
below); the per-row action buttons are hidden on phones (manage from the profile / on desktop), and
tapping a row opens that student's profile (`wire()` adds a `matchMedia`-gated row click; rows carry
`data-id`). Applies to the active and Discontinued tables. Desktop table unchanged.

### 2026-08-25 — Student page: clean mobile layout

The phone view was dominated by four full-width tall KPI blocks (endless scroll) and tall 5-row
lesson-history cards. Added a mobile block in student.html: KPIs become a compact **2×2 grid** with
tightened padding and uppercase labels; **lesson history** becomes compact tappable rows
(date+amount / subject+status) — tapping a row opens the existing edit sheet (`openLesson`, gated to
≤820px via matchMedia; row gets a `data-lid`), matching the Records pattern; and the toolbar controls
align left and wrap cleanly instead of right-floating over three rows.

### 2026-08-25 — Stop iOS auto-zoom on inputs (Records search etc.)

iOS Safari zooms into any focused input smaller than 16px and doesn't zoom back out — the Records
search (14px) and filter selects (13.5px) triggered it. Rather than force a zoom-out (only possible
by disabling pinch-zoom, which harms accessibility), keep controls at 16px on phones so Safari never
zooms: added a `@media(max-width:820px){ input,select,textarea{font-size:16px} }` rule (plus the
`.filters` selectors explicitly, to beat their smaller sizes). Verified computed size is 16px.

### 2026-08-25 — Outstanding collapses by default; Calendar legend back on mobile

Two things. (1) **Outstanding** student cards are now **collapsed by default** — each shows just its
header (name, days overdue, amount, and the Remind/Invoice/Mark-all-paid actions) with a caret;
tapping the header (ignoring its buttons/checkbox/link) toggles the lesson list. Much easier to scan
students; expand only when you want to see or pick individual lessons. (2) **Calendar**: the category
legend/toggles (Paid / Unpaid / Scheduled / Not logged / Cancelled) were `display:none` below 820px —
now shown as a full-width wrapping row under the Week/Month control, so the filters are usable on
phones again.

### 2026-08-25 — Mobile Records: compact tappable rows + lesson detail sheet

Reworked the Records list on phones from tall stacked cards into **compact, scannable rows** — date +
amount on the top line, student + status badge below (subject/level/checkbox/action-buttons hidden).
Each row now carries `data-lid`; tapping one (anywhere but the student link) opens a new **detail
sheet** (`#rec-detail`) showing the full lesson — student, subject, level, time, amount, status — with
the row's actions relocated there (Postpone/edit, Cancel/Restore, Delete) plus Close. The tap is gated
to ≤820px via `matchMedia`, so desktop keeps its inline table + action buttons. Fixed a specificity
trap where the generic phone-table `td{display:block}` rule outranked the per-cell hide rules.

### 2026-08-25 — Mobile: tidy the Ledger's Outstanding + Records

On phones the Outstanding action buttons (Remind / Invoice / Mark all paid) and per-lesson "Mark
paid" ran off the right edge because their rows didn't wrap — the group/household containers weren't
width-capped, so the flex rows sized to content and spilled (then got clipped). Added a mobile block
in ledger.html: cap `#outstanding`/`.hh-block`/`.card.group` to the screen, stack each group/household
header, and let the action rows wrap to full-width (with `min-width:0` children so wrapping actually
kicks in); lesson rows stay one line with the subject shrinking. Records: the filter selects now form
a 2×2 grid under a full-width search (they were stretching the whole card wide), cards are denser, and
the low-value Level row is hidden on mobile. Desktop unchanged.

### 2026-08-25 — Mobile: move the nav bar to the bottom, hamburger on the right

Relocated the mobile nav bar from the top to a fixed **bottom** bar with the hamburger on the
**right** (thumb-reachable for one-handed use), and flipped the drawer to slide in from the right to
match the trigger. Content gets `padding-bottom` (incl. `env(safe-area-inset-bottom)` for the iOS
home indicator) instead of top padding; the bar itself is safe-area-padded with a top shadow. The
mobile boot skeleton now paints a navy strip along the **bottom**. Brand stays on the left of the
bar. Desktop unchanged.

### 2026-08-25 — Mobile: top bar + hamburger + slide-in nav drawer

Replaced the cramped wrap-around row of nav pills on phones with a proper mobile pattern. `mountShell`
now renders a fixed navy **top bar** (`.mnav`: hamburger + monogram + brand) and a `.nav-scrim`
backdrop; the hamburger toggles a `nav-open` class on `.app`. Below 820px the sidebar becomes an
off-canvas **drawer** that slides in from the left (full vertical nav + email + sign-out) over a
dimmed scrim; tapping the scrim, a tab, or pressing Esc closes it, and the page is locked from
scrolling while open. The authoritative mobile block sits at the end of app.css so it overrides the
old pill-row rules. The mobile boot skeleton now shows a matching navy top strip. Desktop unchanged.

### 2026-08-07 — Loading skeleton matches the shell (no sidebar flash)

The earlier optimistic-mount + `@view-transition` attempt still flashed a white sidebar between
pages, so it was reverted (requireAuth/mountShell back to their simple form). Instead the boot state
is now a CSS-only **skeleton that mirrors the mounted layout**: `body:has(#view)::before` paints a
steady navy sidebar strip (matching `.sidebar`'s 236px) with `::after` a spinner centred in the
content area. So during load the sidebar reads as constant navy and only the content shows a
spinner; the moment `mountShell` swaps `#view` for `.app`, the strip becomes the real sidebar and the
spinner becomes the content — no white flash. Mobile (top-bar nav) falls back to plain bg + centred
spinner. `html{background}` set to the app bg to kill any inter-page white.

### 2026-08-07 — No more flash of raw markup while a page loads

Shell pages render `<div id="view">` immediately, but `requireAuth` does a few async round-trips
(session, MFA, profile) before `mountShell` swaps `#view` for the `.app` shell — so the bare,
sidebar-less markup flashed the whole time. Added a CSS-only boot state in app.css: `#view` is hidden
and a centred gold spinner shows over a clean background via `body:has(#view)::before/::after`. Both
clear automatically the moment the shell mounts (`#view` is replaced, so the selector stops
matching), and `.app` fades in. Scoped with `:has(#view)` so the auth/landing pages are untouched;
degrades to a plain background on browsers without `:has`. Honors `prefers-reduced-motion`.

### 2026-08-07 — Record-payment modal: flag an already-attached screenshot

Marking a lesson paid always showed an empty screenshot upload, even when the covering invoice
already had a proof attached (e.g. uploaded earlier from the Invoices tab, then un-paid/re-paid for
testing). `openPayModal` is now async and calls `existingProofFor(ids)` — if a covering invoice has
a `proof_path`, it shows a teal "✓ A screenshot is already attached — leave blank to keep it, or
choose a file to replace it" note and relabels the field as optional-replace. Leaving it blank never
touches the existing `proof_path`, so the original attachment is preserved. Guarded against a stale
note if the modal is reopened for different lessons mid-lookup.

### 2026-08-07 — Ledger ⇄ Invoices: keep invoice paid-status in sync from every path

Marking a lesson paid didn't reliably update its invoice. `syncInvoiceOnPaid` only ever set an
invoice to *paid* (never reverted) and was called from the Outstanding "Mark paid" flow but **not**
from the Records add/edit modal's "already paid" checkbox. Replaced it with
`reconcileInvoicesForLessons(ids, date, {create})`: for every invoice covering those lessons it sets
status *paid* when all its lessons are paid, else *issued* (reverting a previously-settled invoice) —
and it now runs from both `doMarkPaid` (Outstanding, `create:true` so a receipt is still generated
when no invoice exists) and `saveLesson` (Records edit, `create:false`). The reverse direction
(Invoices tab → lessons) already existed in invoices.js, so the two stay consistent. Note: a
multi-lesson (e.g. whole-month) invoice only flips to paid once **every** lesson on it is paid.

### 2026-08-06 — Invoices: bank-transfer payment method for overseas clients (no PayNow)

Overseas clients can't use PayNow, so an invoice can now show **bank-transfer details instead of the
PayNow QR**. New `db/migration_bank_transfer.sql` adds bank fields to `profiles`
(`bank_account_name`, `bank_name`, `bank_account_no`, `bank_swift`) and a `pay_by_bank` flag to
`students` — **run it before this deploys or the Ledger/Settings/Student pages error on the missing
columns.** Settings gained a "Bank transfer" section; the student edit modal gained a "Pays by bank
transfer" toggle. In the Ledger, `openInvoice`/`openInvoiceMany` branch on the student's flag: bank
clients get a bank-details block (`invoiceHTML` `d.bank`, no QR, no QR library load), everyone else
keeps the PayNow QR. Combined household invoices use bank if any member is flagged. The paid-receipt
"Paid to" and the WhatsApp caption (new `DEFAULT_INVOICE_BANK`, points to on-invoice details) follow
the same flag.

### 2026-08-04 — Invoice WhatsApp: pick the send flow by OS (restore friend's share sheet)

The v81 Mac fix gated the native share sheet to `isMobileLike()`, which also knocked **Windows
desktop** off the share sheet (onto download+wa.me) — breaking the flow for the friend on
Windows/Android. Replaced `isMobileLike()` with `isMacDesktop()` and inverted the gate: the OS
share sheet (image attached — the original flow) now runs on **everything except macOS desktop**
(Windows/Linux desktop, Android, iOS), and **only macOS desktop** skips it for the download + wa.me
+ clipboard flow (where the Mac share sheet has no WhatsApp target). `isMacDesktop` = Mac platform
with no touch points, so iPad/iPhone (Mac-ish UA but touch) correctly stay on the share sheet.

### 2026-08-04 — Calendar: "Revert to slot" follows the planner's current day + time

Revert used to take the **date** from the lesson's stored `slot_date` but the **time** from the live
recurring slot — so after you edited a student's slot day/time on the planner, a revert put the new
time on the old date (and lessons postponed before the `slot_date` migration, whose original date was
backfilled to their postponed date, wouldn't move the date at all). `doRevert` now derives *both* from
the recurring slot: it anchors on the occurrence week (`slot_date`) and lands on the slot's **current
weekday** at its **current time**. No change when the slot weekday is unchanged (it already equals
`slot_date`'s weekday); when the planner day moved, revert tracks it, and old stuck-date lessons snap
back onto the real slot day.

### 2026-08-03 — Student page: Tutor / Client view toggle

Added a **Tutor / Client** segmented toggle to the student page so a profile can be shown to a
parent without exposing money or edit controls. Client view adds a `.client` class to `#view`; CSS
then hides the KPI row (Outstanding/Collected/Total billed), per-slot rates, and every edit
affordance (Exams "+ Add", the header actions). It also **swaps the two tutor sections — the
lesson-history table and the separate Lesson-notes list — for one combined "Lessons & notes" list**
(`#p-lessons-sec`, `renderClientLessons`): each live lesson as date · subject with its topics /
homework / next-lesson notes underneath, no amounts and no buttons. Tutor view keeps the original
table + notes list untouched. Everything else client-facing stays: particulars (location, contact,
level), progress, exams with topics/marks, weekly slots. Defaults to Tutor and isn't persisted, so
money shows by default on load. The toggle is pinned to the right edge of the toolbar (placed after
the action buttons) so it stays put when client view hides "Edit details / Open ledger"; the
combined list has the same inset padding as the notes/slots cards.

### 2026-08-03 — Ledger: one shared period navigator in the header (both tabs)

Unified the Outstanding month-picker and the Records period nav into a single **‹ month › · This
month · All** control in the header (under the 3 KPIs, above the tabs). One `period` state
(`{mode,y,m}`, persisted as `tl_period`) now drives the KPIs, the Outstanding list, and the Records
table together — switch tabs and the same navigator applies. Dropped `outPeriod`, the per-view
controls, and `toggleAll`; `refreshPeriod()` re-renders everything on change.

### 2026-08-03 — Ledger: outstanding period → month picker + All (superseded the toggle)

Replaced the Overdue/This month/All toggle with a **‹ month › navigator + All** control above the
outstanding list. `outPeriod` is now `"all"` or a `"YYYY-MM"` month; the arrows step months (with
year rollover), "All" shows everything. It scopes the whole view (counts, invoicing, marking) and
the pending KPI: All → "Total pending" (all-time), a month → "Pending · <Month Year>". Persisted in
localStorage.

### 2026-08-03 — Ledger: Overdue / This month / All filter + split pending KPI

For monthly (bulk) billers, "Outstanding" mixed genuinely-overdue lessons with the current month
still accruing. Added an **Overdue / This month / All** toggle above the outstanding list
(persisted in localStorage, default All) that scopes the whole view — counts, invoicing, and
marking paid — to the chosen period. "Overdue" = lessons before this month; "This month" = current.
Also split the **"Total pending"** KPI into **"Overdue"** (headline = before-this-month unpaid) with
a "N overdue · $X this month" note, so the number isn't inflated by the accruing month. Collected /
Projected KPIs unchanged.

### 2026-08-03 — Outstanding: name checkbox = "select all this student's lessons"

Removed the "select students to bill together" combine feature (redundant with household grouping)
— dropped `selectedStudents`, the combine bar, and its CSS. Repurposed the checkbox by the student
name into a **master toggle** that ticks/unticks all that student's outstanding lessons (shows a dash
when only some are ticked); the household checkbox does the same across the whole household. Drives
the existing "Invoice/Mark N selected" buttons. Household ⌂ grouping + "Invoice together" untouched.

### 2026-08-03 — Remove the abandoned payment-link / self-report route

Dropped the unfinished "send a link" route (went back to the simple WhatsApp image send). Deleted
`pay.html`, `assets/js/pay.js`, `db/migration_invoice_share.sql`, `db/migration_invoice_selfpay.sql`,
`ledger.js#sendInvoiceLink`, the `_invShareToken` plumbing, `config.SITE_URL`, and the
`self_reported` badge/column in `invoices.js`. Kept the income record + transaction-screenshot
feature (`proof_path` + receipts bucket). The now-unused DB objects (`share_token`, `self_reported`
columns; `invoice_by_token` / `mark_invoice_paid_by_token` / `is_valid_share_token` functions; the
`shared/` storage policies) are harmless but can be dropped — see the cleanup SQL if desired.

### 2026-08-01 — Self-reported payment: parent taps "I've paid" (`v83`)

The parent can record their own payment from the pay link — no gateway, no fees, no manual editing.
On `pay.html` an **"I've paid"** button opens a small form (date, defaulted to today, + optional
transaction screenshot). Submitting uploads the screenshot to `shared/<token>/…` and calls a
security-definer `mark_invoice_paid_by_token(t, date, proof)` that marks the invoice **and its
lessons** paid on that date, flags it `self_reported`, and stores the proof — so the Ledger stays
consistent. Tutor's Invoices page shows a **"reported by parent"** badge (glance-and-verify).
Storage: an anon insert policy scoped to `shared/<valid-token>/` (via `is_valid_share_token`), plus
a tutor read policy for their own invoices' shared proofs. Run `db/migration_invoice_selfpay.sql`
(needs `migration_invoice_share.sql` + the receipts bucket first).

### 2026-08-01 — Shareable invoice payment link (send a link, not an image) (`v82`)

Sidesteps WhatsApp's image/text quirks: instead of attaching an image, send a **link** to a public
pay page. Each invoice gets an unguessable `share_token`; a security-definer `invoice_by_token(t)`
function returns just that one invoice's rendered HTML to `anon` (no login, no enumeration). New
public **`pay.html`** (`?t=<token>`) renders the invoice with its embedded PayNow QR + a
**Save to Photos** button (share-sheet "Save Image" on mobile, download on desktop). Ledger invoice
modal gains **🔗 Send payment link** — saves the invoice (captures the token via `.select()`), builds
`pay.html?t=…`, and opens WhatsApp with the message + link as plain text (copied to clipboard too).
Also: WhatsApp image send now copies the message to the clipboard and skips the dead-end macOS share
sheet (desktop → WhatsApp Web). Run `db/migration_invoice_share.sql`.

### 2026-07-25 — Invoice history / income record + transaction screenshots (`v66`)

Turned the invoices flow into a tax/claims-ready income record.
- **Accurate paid date + proof at mark-paid.** Every "Mark paid" trigger in the Ledger now opens
  a **Record payment** modal capturing the *actual* payment date (default today, editable to match
  the transaction) and an optional **transaction screenshot**. `doMarkPaid` marks the lessons on
  that date, settles/creates the invoice, and uploads the screenshot to it.
- **Invoice creation dated to payment.** `createPaidInvoice`/`syncInvoiceOnPaid` take a paid date
  (sets `issued_date` + `paid_date`) and return the invoice id so proof can attach. Paying without
  an invoice still auto-generates a paid one (pre-existing behaviour), now with the right date.
- **Invoices page = income record.** Added a paid-date range filter (+ "This year"), a running
  **income total** for the range, **CSV export** (paid date, student, invoice no., total, proof
  y/n), and a **Proof** column to attach/view/remove the screenshot per invoice.
- **Storage.** New private `receipts` bucket (per-tutor folder RLS) + `invoices.proof_path` column.
  Run `db/migration_invoice_proof.sql` and `db/migration_receipts_bucket.sql`.

### 2026-07-25 — Google sync: diff-based reconcile + one-off/postponed symbols (`v62`)

Replaced the wholesale month-replace with a **diff/reconcile** (the app stays source of truth).
Each event is stamped with its `tlLessonId` in `extendedProperties`; each sync lists the month's
app events, matches them to current lessons, and only acts on differences: create missing, **update
drift (including Google-side edits, compared via a fingerprint of title/time/location/description)**,
skip unchanged (zero API calls), delete orphans/duplicates/legacy-untagged. Re-syncing an unchanged
month now costs one list call instead of 2×N writes. Status reports the breakdown + elapsed time
(e.g. "Synced ✓ 34 lessons in 4s · 2 added, 1 updated" or "already up to date"). Event titles now
carry the ↻ (postponed) and ✦ (one-off) symbols, matching the in-app calendar; the description
spells them out too. `listAppEvents` returns full event objects; `setGcalTarget` updated for that.

### 2026-07-25 — Google sync: calendar picker survives reloads (`v54`)

The calendar dropdown was empty after every reload — the "connected" flag persisted but the list
of calendars was only fetched with a live token and never cached, so there was nothing to pick.
Now the list is cached (`tl_gcal_cals`) and the dropdown is refilled from cache on load (before
any token exists). `populateCalendars` caches on success and, on a 403, clears the list flag and
tells the user to reconnect to grant the calendar-list scope. `setGcalTarget` no longer dead-ends
when re-picking without a live token — it remembers the choice, connects, then syncs to it.

### 2026-07-25 — Google sync: "Sync now" covers current + future logged months (`v53`)

Follow-on to v52. Instead of syncing only the *viewed* month, **Sync now** (and picking a
calendar) rebuilds **every month from the current one through the last month that has a lesson**
(capped at +6 months). So lessons logged for future months sync without navigating to each; past
months are still never touched. `syncMonth(when)` now returns counts and throws on 401;
`syncNow()` finds the range (max future `lesson_date`, capped) and loops it, reporting one
aggregate status (e.g. "Synced ✓ 34 lessons across 3 months").

### 2026-07-25 — Google sync: month-replace instead of per-lesson diff (`v52`)

Reworked the sync to **rebuild one month wholesale** instead of diffing every lesson across a
rolling window. Each sync targets the **currently-viewed month** (`anchor`'s month): it deletes
all the app's events in that month on the target calendar, then recreates them from the current
non-cancelled lessons. Other months are left untouched — so past months stop being re-churned
every sync.

- Events are tagged with `extendedProperties.private.tlengSync=1` (found via
  `privateExtendedProperty` on list) and created with reminders off, so delete+recreate causes no
  notification spam. `gcal_event_id` is no longer used (column harmless).
- Sync is now a **deliberate action** — the "↻ Sync now" button and picking a calendar trigger it;
  silent page-load reconnect no longer auto-syncs (avoids churning the month on every open).
- Switching calendars wipes *all* app events off the old calendar, then rebuilds the current month
  on the new one.
- To sync a different month, view it and hit Sync now.

### 2026-07-25 — Google sync: connect → choose → sync, moved to a footer (`v51`)

UX pass on the sync controls.

- **Flow:** connecting no longer auto-syncs. You Connect, then the dropdown shows "Choose a
  calendar…" and you must pick one; picking is what starts the sync. A `tl_gcal_chosen` flag gates
  this — once chosen, later page loads silently reconnect and re-sync (and a "↻ Sync now" button
  appears). The connect button is hidden in the "connected but not chosen" state so the dropdown
  is the obvious next step.
- **Layout:** moved Connect / calendar dropdown / status out of the crowded top bar into a footer
  under the calendar — keys on the left, Google controls on the right (`.cal-foot`).

### 2026-07-25 — Google sync: pick calendar from a dropdown (`v50`)

Replaced the paste-a-calendar-ID field with a **dropdown** of the user's own calendars. Adds the
`calendar.calendarlist.readonly` scope so the app can read the calendar list (names only) and
populate the picker after connecting; writable calendars only (owner/writer), primary shown as
"Main calendar". Picking one calls `setGcalTarget` (moves already-synced events). Needs a
one-time re-consent for the new read scope — `connectGcal` forces the consent prompt until a
successful `calendarList` fetch sets `tl_gcal_list`, then later syncs are silent.

### 2026-07-24 — Google sync: choose which calendar (`v49`)

Sync no longer hardcodes the primary calendar. When connected, a field lets you paste a
**calendar ID** (e.g. your "Tuition" calendar) and syncs there instead. Stored in `localStorage`
(`tl_gcal_calendar`, default `primary`). Changing it **moves** what's already synced — deletes
the events from the old calendar, clears their ids, then re-syncs into the new one (no orphans /
duplicates). Uses the same `calendar.events` scope, so no re-consent needed to write to a
secondary calendar.

### 2026-07-24 — Remove the Export .ics button (`v48`)

Dropped the "Export .ics" button (and its code) now that real Google Calendar sync exists — the
download was a stepping stone and just clutter next to Connect. (The Planner still has its own
recurring-slots ICS export.)

### 2026-07-24 — Google Calendar sync (OAuth, one-way) (`v47`) — NEEDS MIGRATION + GOOGLE SETUP

A **Connect Google Calendar** button on the Calendar that pushes your lessons into your Google
Calendar. Client-side OAuth via Google Identity Services (no backend, no client secret) + direct
Calendar API calls.

- **Connect** → Google consent popup (`calendar.events` scope) → syncs. Reconnects silently on
  later page loads and re-syncs, so opening the app keeps Google up to date. One-way (app→Google).
- **Sync** creates an event per lesson (rolling window: ~2 months back to ~6 months ahead),
  updates it on change, deletes it when the lesson is cancelled. Stores the Google event id in
  `lessons.gcal_event_id` so it doesn't duplicate.
- `db/migration_gcal.sql` — adds `gcal_event_id text` to `lessons`. **Run it before using Connect**
  (the sync query selects that column).
- `GOOGLE_CLIENT_ID` added to `config.js` (public, safe — like the anon key). A separate OAuth
  client from the "Continue with Google" login, in the same Google Cloud project.
- Setup needed once: a Google Cloud OAuth client (Web app) with `calendar.events` scope and the
  app origins as authorized JS origins; the tutor's Gmail added as a test user (unverified app →
  "Advanced → proceed" on first connect).

Snapshot-vs-live note: this syncs when you open/use the app (client-side), not via a 24/7 server.
The always-on version would be a Supabase Edge Function — not needed for one tutor.

### 2026-07-24 — Calendar: same-household overlaps aren't a clash (`v46`)

Two lessons from the **same household** at the same time are an intentional group (e.g.
siblings), not a double-booking — so they no longer flag red. Clash now = overlapping a real
lesson from a *different* household. Household is derived from the normalised phone number, same
as the Ledger (`hhKey`, matching `ledger.js`); the calendar now loads `contact` for this. No
migration.

Note: if two siblings overlap AND an unrelated student also overlaps that time, all three still
flag — because the unrelated one is a genuine conflict. Students with no phone number on file are
treated as a clash (can't confirm household without a number).

### 2026-07-23 — Calendar: export to .ics (Google/Apple Calendar) (`v45`)

An **Export .ics** button on the Calendar that downloads your lessons as a standard iCalendar
file to import into Google or Apple Calendar. Client-side, no backend — same mechanism the
Planner already uses for recurring slots.

- Exports real logged lessons (each a dated `VEVENT`) from ~2 months ago onward; excludes
  cancelled. Floating local time (keeps clock time), stable `UID` per lesson id.
- `SUMMARY` = "Student · Subject", `LOCATION` = the student's location, `DESCRIPTION` = level /
  amount / status, with Postponed / One-off noted.
- This is Phase-2 **step 1** (a snapshot — re-export after changes). The live auto-updating
  version is a Supabase **Edge Function** serving a subscribable `.ics` URL (Google "From URL"),
  which is the proper endgame for one-way app→Google sync but needs deploying that function —
  planned as a follow-up if the snapshot isn't enough.

### 2026-07-23 — Calendar: split the legend by clickable vs reference (`v44`)

The status filters (Paid/Unpaid/Scheduled/Not logged/Cancelled — clickable to show/hide) stay
in the top bar with the Week/Month toggle. The **non-clickable symbol keys** (Clash, ✦ One-off,
↻ Postponed) moved to a small caption line **below the calendar** — so it's clear which items
are controls and which are just a key. The caption also shows on mobile, where the top legend
is hidden.

### 2026-07-23 — Calendar: legend keys for postponed + one-off lessons (`v43`)

- Added a **↻ Postponed** key to the legend (the ↻ marker on postponed lessons was previously
  unexplained).
- **One-off / ad-hoc lessons** (added by hand, `slot_id = null`, i.e. not from the recurring
  template) now carry a **✦** marker on the block and a "✦ One-off" tag in the popover, with a
  matching legend key — so trials/makeups stand out from regular recurring lessons. Both are
  plain legend keys (attributes, not filterable categories).

### 2026-07-23 — Postal lookup moves inside the location bar (`v42`)

Dropped the separate postal input. The magnifying glass now sits **inside the Location field**;
you type a 6-digit postal code right in the bar and tap it, and it **expands the postal to the
full address in place** — keeping any building name you typed before it (so "Bishan tuition
centre 579837" → "Bishan tuition centre 9 Bishan Place … 579837"), then you add the unit number.
`wirePostal` now finds the `\d{6}` in the field and replaces it via `postalLookup`. (Fixed an
`all:unset` ordering bug that had knocked the icon out of the input.)

### 2026-07-23 — Postal lookup as a magnifying-glass icon; location truncates on calendar (`v41`)

- The "Find & add address" button is now a **magnifying-glass icon** (inline SVG, icon-only,
  with title/aria-label), on both the student form and profile edit.
- On the calendar, a long location no longer wraps and blows up the block: the `◍ location`
  line now **truncates to one line** with an ellipsis. The **full** location still shows
  (wrapped) in the click popover.

### 2026-07-23 — Postal-code → address lookup on the location field (`v40`)

On the student add/edit form and the profile edit, a **Postal code** box + **Find & add
address** button next to Location. It looks the code up via **OneMap** (Singapore's gov map API)
and **appends** the address to whatever's in Location — so you keep the building name and add
the unit number yourself. No key/backend: OneMap's search is CORS-open and works client-side
(verified in-browser). Best-effort — if it's blocked or finds nothing, you just type the address
manually (the field is still free text). No migration (uses the existing `location` column).

- `app.js`: `postalLookup(code)` (6-digit → title-cased address, `{address}`/`{error}`) and
  `wirePostal(...)`, both shared by the two forms.
- Note: OneMap now nags for an API token but still returns data token-less; if that path ever
  closes, the proper fix is a token via a Supabase Edge Function (tokens expire every 3 days),
  or just keep typing addresses by hand.

### 2026-07-23 — Student location, shown on the calendar (`v39`) — migration DONE (run 2026-07-23)

Each student gets a **location** (where you teach them — Home, a centre, Online). It's on the
Students add/edit form and the Profile, and appears on the calendar: a dim `◍ <location>` line
on each event block and a row in the details popover, so you can glance at the week and know
where to go.

- `db/migration_student_location.sql` — `alter table students add column location text`.
  Additive/backward-compatible.
- Wired through `students.js`, `student.js` (profile display + edit), and `calendar.js`
  (loaded into a `locById` map, shown on blocks + popover, for real and projected lessons).

**Deploy order:** run the migration in Supabase FIRST — the students query and calendar now
`select` `location`, so without the column those pages throw "column does not exist".

### 2026-07-23 — Calendar: event text wraps instead of truncating (`v38`)

Week-view blocks truncated the name/subject to an ellipsis ("Gra…"). They now wrap onto new
lines — time, bold name, then subject · level, each on its own line — so long names/subjects
are fully readable within the block. Tiny blocks still compact (time + name, subject hidden).
Month chips keep their single-line style (the grid is dense; click for full detail).

### 2026-07-23 — Calendar: gold circle on today's date (`v37`)

Today's date now sits in a filled **gold circle** (white number), week + month, like
Google/Apple — but gold rather than red, since red is reserved for "owed/unpaid" here and a red
ring would read as an alert. The circle replaces the old "TODAY" text label (the circle is the
signal); a faint cream column/cell tint stays.

### 2026-07-23 — Calendar: only real lessons clash (`v36`)

A clash now requires two **real** lessons to overlap. Projected ("not logged") blocks are only
a preview of the template, so they never flag red — not against each other, not against a real
lesson. (Cancelled was already excluded.) A clash means an actual double-booking; the warning
appears the moment you *log* the second lesson, when it becomes real. This also clears the
July-19-type artifact where an unpaid lesson flagged against a phantom projection left over from
a pre-migration `slot_date`.

### 2026-07-23 — Fix: a lesson later today showed as unpaid, not scheduled (`v35`)

Status was decided by a **date-only** comparison (`date > todayISO() ? "scheduled" : "done"`),
so any lesson on *today's* date was marked `done` immediately — even one hours away. A future
lesson then rendered as "unpaid" (done + not paid) instead of "scheduled". Hit by postponing a
lesson to later today.

New `statusFor(dateISO, endHM)` compares the lesson's **end time** to now — matching what
`promotePastLessons` already does — so a lesson stays `scheduled` until its end passes. Applied
in all four spots that set status: `saveLesson`, `restoreLesson`, and the three generate
functions. Existing rows already stamped `done` need a re-save (or self-correct once their time
passes); everything from here is correct.

### 2026-07-23 — slot_date: precise per-occurrence "not logged" (`v34`) — migration DONE (run 2026-07-23)

The endgame for the postpone/projection edge cases. Adds a `slot_date` column to `lessons`:
the recurring occurrence a lesson fulfils, fixed at generation and never moved by postpone
(vs `lesson_date`, which is when it actually happens). One-off lessons have `slot_date = NULL`.

The calendar now projects a slot on a date **iff no lesson claims that exact occurrence**
(`slot_id | slot_date`) — replacing the week+month heuristic entirely. This is precise, so it
resolves *every* case: postpone within/across weeks, the single-lesson-week edge, and month
boundaries. Verified across all four in the harness.

- `db/migration_slot_date.sql` — adds the column + backfills existing generated lessons
  (`slot_date = lesson_date`). Additive and backward-compatible: the current live app ignores
  the column, so adding it breaks nothing.
- `ledger.js` generate (week/month/range) now stamps `slot_date = di` on new lessons.
  `saveLesson` needs no change — it doesn't touch `slot_date`, so postpone/edit preserve it and
  manual adds leave it NULL.
- `calendar.js` selects `slot_date`; keeps the exact-time match as a fallback for one-offs and
  any pre-backfill rows.

**Deploy order (mandatory):** run the migration in Supabase FIRST, then load/deploy this code.
The code `select`s `slot_date`, so without the column every calendar/ledger load throws
"column does not exist". Our local dev also hits the live DB, so don't open the new calendar
locally until the migration is run.

Still open (separate, higher-risk): the Ledger's "Log this month" double-count-on-re-log. It
could now dedup by `(slot_id, slot_date)` too, but that touches money logic and needs a careful
two-range fetch — left for its own change.

### 2026-07-23 — Calendar: fix projections on month-boundary weeks (`v33`)

The v32 "logged week → no projections" rule was too coarse at month boundaries: the last week
of July also holds Aug 1–2, so July's lessons marked the whole week logged and Aug 1–2 wouldn't
project even though August is unlogged. Now "logged" is keyed by **week + month**, so a
straddling week counts as logged only for the month whose lessons it actually holds — the other
month's days still project if unlogged.

Deeper still on the wishlist (needs a shared-DB migration, so it's your friend's call): tag each
generated lesson with the **occurrence date it fulfils** (`occurrence_date`). That makes "is this
slot-occurrence logged?" a precise per-day fact — immune to both postpone and month boundaries —
and would also fix the Ledger's double-count-on-re-log. Not built yet.

### 2026-07-23 — Calendar: logged weeks show only real lessons (`v32`)

Supersedes v31's approach with a simpler rule that matches the actual workflow. Projections
("not logged" blocks) exist only to preview periods you *haven't* logged yet. So: **once a
week has been logged from the template (any lesson with a `slot_id`), the calendar shows only
real lessons for that week — no projections at all.**

That fully resolves the postpone edge case, including cross-week: a logged week never
projects, so postponing within it leaves no phantom; and the week you move a lesson *into*
keeps its own recurring session because that's a real logged row, not a projection. Week-level
(not month-level) so "Log this week" only suppresses that week — the rest of the month still
projects for planning.

Rare remaining edge: postponing the *only* lesson out of a week makes that week look unlogged
again (it then projects). With multiple students per week — the normal case — it can't happen.

### 2026-07-23 — Calendar: postponed lessons no longer leave a phantom slot (`v31`)

Bug: the calendar decided "not logged" by matching `student | date | start_time`. Postponing a
lesson changes its date/time, so it stopped matching its recurring slot — and a phantom
"not logged" block reappeared at the slot's original time, alongside the real postponed lesson.

Fix: a lesson now **claims its slot's occurrence for the whole week** via `slot_id` (which
postpone preserves). So the projected block is suppressed wherever in that week the lesson
now sits. Added `slot_id` to the calendar's lessons query; deduped projected slots by
`(slot_id, week-Monday)` with the exact time-match kept as a fallback for one-offs.

Edge: postponing *across* weeks is inherently ambiguous (the lesson claims its new week); the
common same-week postpone is fully fixed. The Ledger's "Log this month" generator has the same
time-based key and could adopt slot_id dedup too — separate change, not touched here.

### 2026-07-23 — Calendar: legend items filter the view (`v30`)

The legend is now interactive — click **Paid / Unpaid / Scheduled / Not logged / Cancelled**
to show or hide that category. Off items dim + strike-through; the blocks disappear from both
week and month views. Choice persists in `localStorage` (`tl_cal_hidden`). "Cancelled" was
added to the legend (it wasn't shown before); "Clash" stays a plain key (it's an attribute,
not a filterable category). Filtering happens before lane/clash layout, so hiding a category
also drops any clash it was part of.

Note: the legend is hidden on mobile (`max-width:820px`), so the filters are desktop-only for
now — a mobile control can come later if needed.

### 2026-07-23 — Calendar: cancelled lessons don't count as clashes (`v29`)

A clash now needs two *active* lessons to overlap. A cancelled lesson isn't happening, so
overlapping it (on either side) no longer flags red or shows the ⚠. Overlapping blocks still
render side-by-side; only the red warning is suppressed when a cancelled lesson is involved.

### 2026-07-23 — Calendar: "Today" label on the week column (`v28`)

Small touch: the week view now shows a gold **TODAY** label above the highlighted current-day
column. Every header cell reserves the same slot so only today's fills — the row stays aligned.

### 2026-07-23 — Calendar: prefetch adjacent months (`v27`)

Follow-on to the month cache. Before, a month was only fetched when you first navigated to
it — so the *first* ‹ / › into a new month waited on one query. Now, after painting the
current view, the calendar **warms the neighbouring months in the background** (one step
back and forward, week or month), so paging is instant in both directions from the first
navigation on.

- `fetchMonth` is now deduped (a cached month no-ops; a month a prefetch and a visible load
  request at the same time shares one query) — no double fetches.
- `prefetchAdjacent()` fires after each render, fire-and-forget; each navigation re-warms
  ±1 from the new position, so continuous paging stays ahead of you.
- Cache still grows unbounded across a session, but a month is tiny — no eviction needed at
  this scale.

Verified with a mock-Supabase query counter: after the first load, the visible months for
both the next and previous step are already cached, so navigation does zero render-blocking
fetches.

### 2026-07-22 — Calendar: month view + faster loads (`v26`)

Two things on the Calendar: a **month view** and a fix for slow loading.

- **Week / Month toggle** (segmented control, same as the dashboard; remembered in
  `localStorage` as `tl_cal_mode`). Month view is a day-cell grid — each day shows compact
  lesson chips coloured by status, dashed for projected, ⚠ + red for clashes. Recurring
  lessons project across every future week, so you can page months ahead and see the whole
  plan. Click a day → jumps into that week. Leading/trailing days from adjacent months are
  greyed.
- **Faster loading.** The old path was a 6-round-trip serial waterfall. Now: `students` +
  `recurring_slots` load in parallel (one `Promise.all`), and **lessons are fetched a whole
  month at a time and cached in memory** keyed `YYYY-MM`. Paging or toggling back to a month
  already seen does **zero** network — instant. This is the proportional slice of what
  Google/Apple calendars do (range prefetch + stale cache); the heavier machinery they use
  (on-device DB, delta-sync tokens, webhooks) is overkill at one tutor's data volume.

Still read-only — creating/editing lessons stays in the Ledger. Click-to-add-on-calendar
was considered and deferred.

### 2026-07-22 — Calendar tab, phase 1 (`v25`)

New **Calendar** nav item (between Planner and Ledger) — a week time-grid of the schedule,
Google-Calendar style. New `calendar.html` + `assets/js/calendar.js`, plus a NAV/meta entry
in `app.js`. No schema change; same three reads (`students`, `recurring_slots`, `lessons`)
the rest of the app already uses.

- **Shows both** real logged lessons *and* faded "projected" blocks from the recurring
  template for occurrences not yet logged — so future weeks aren't blank. Uses the
  generator's dedup key (`student_id | date | start_time`) to decide which is which.
- **Colour by state:** paid (teal), done-unpaid (red), scheduled (navy), cancelled (grey,
  struck), projected (dashed gold). Postponed lessons carry a ↻ marker.
- **Overlap = clash.** Since pairs/orgs are a single row, any two blocks that overlap are a
  real double-booking. They render side-by-side with a red outline + ⚠, and the popover
  says "Overlaps another lesson". (Flags *all* overlaps — the app can't tell intentional
  from accidental; a "known-OK" suppression can come later.)
- **Read-only.** Clicking a block opens a details popover with an "Open in Ledger" link —
  editing / paying / logging all stay in the Ledger. The calendar visualises and navigates.
- Week ‹ › nav + Today button; time range auto-fits the week's earliest/latest lesson.

**Phase 2 (Google Calendar sync) — not built.** Two paths, very different sizes: a
downloadable `.ics` (planner.js already exports slots as `RRULE` events — easy, client-side)
vs. true Google Calendar API sync (OAuth + storing refresh tokens → needs a Supabase Edge
Function; can't be pure static). Decide when we get there.


### 2026-07-17 — Per-tutor sidebar brand (`v23`)

The sidebar brand used to hardcode the string `"T-Leng Tuition"` in `app.js`, so every
account showed the same name. It now reads each tutor's **`business_name`** (the field
already set in Settings and already used for invoices / reminders / PayNow) and falls back
to `"T-Leng Tuition"` when blank.

- `requireAuth()` fetches `business_name` once after auth and brands the shell with it.
- The `TL` monogram badge is now derived from the name — initials of the first two words
  (`T-Leng Tuition` → `TL`, `Raphael Tuition` → `RT`), so it stays in step.
- Shown possessive — "Raphael Tuition" → "Raphael Tuition’s Dashboard" (a name ending in s
  takes just an apostrophe). Public pages (`index`, `landing`) keep the plain product name,
  since they render before anyone logs in.
- **Note:** the sidebar picks up a Settings change on next page load, not live.

**Captured at registration too.** The signup form's old "Your name" field (which fed
`full_name`, a column nothing in the app ever read) is now **"Business name"** and feeds
`business_name` — so a new tutor's sidebar is branded from the moment they sign up, no
Settings visit needed.

- Sent as signup metadata, and written to the profile client-side right after signup.
- That client-side write only runs when a session exists at signup, i.e. **email
  confirmation OFF** (the current setup). For the confirmation-ON case, run
  **`db/migration_business_name.sql`** once in the Supabase SQL editor — it updates the
  `handle_new_user` trigger to persist `business_name` from the metadata server-side, so it
  works either way. (Coordinate with the DB owner before running — it's the shared project.)

### 2026-07-15 — Ledger UI pass (`v19` → `v22`)

Made the Ledger quicker to read and act on. Three commits, all **presentation only** — no
schema change, no new queries, and no change to how any amount is calculated. Same data,
better arranged.

**1 · The Records table is scannable** (`87d8f3a`, `v20`)

- **Weekday on every date** — `Tue 15 Jul` instead of `15 Jul`, so a row ties back to its
  recurring slot without doing date maths. New `recDate()`; scoped to Records, so
  `prettyDate()` and the outstanding cards are untouched.
- **Today's row is highlighted** — cream with a gold left border; a gold-edged cream card
  on mobile, where rows collapse to cards.
- **A "Today" button** in the period bar scrolls today into view with a brief pulse, and
  snaps back to the current month first so it always lands somewhere. Respects
  `prefers-reduced-motion`.
- **A "Today · <date>" divider** appears on days with no lessons, at the past/future
  boundary (rows sort newest-first). It anchors the button and separates booked from done.
- **Cancelled rows dim** to 55% with the amount struck through — legible but clearly inert.

**2 · Outstanding and Records became tabs** (`e6d20b8`, `v21`)

The page was very long: KPIs, a card per owing student plus household blocks, filters, then
a month of rows. Outstanding ("chase the money") and Records ("fix the lesson log") are
different jobs.

- **Segmented control** reusing the Dashboard's `.seg` pattern — `setLedgerMode()` mirrors
  `setDashMode()`. Defaults to Outstanding, then remembers your last tab in `localStorage`
  (`tl_ledger_mode`).
- **KPIs stay above the tabs** — they summarize the whole page, so they belong to neither.
- **The owing count rides on the tab** (`Outstanding · 3`) and stays readable while
  inactive, so tabbing never hides the fact that someone owes you. `setOutCount()` is
  called from both exits of `renderOutstanding()` so it can't drift out of sync.
- **`.seg` moved from `app.html`'s inline `<style>` into `app.css`** now that two pages use
  it. Rules are byte-identical; the Dashboard is unaffected.

**3 · Lesson-creating actions moved into Records** (`2a60ff3`, `v22`)

- `Log this week` / `Log this month` / `Log custom range` / `+ Add lesson` now live in the
  **Records** tab. Nothing in that toolbar ever served Outstanding — every button creates
  lesson rows, while Outstanding has its own verbs (Remind, Invoice, Mark paid, combine
  bar). It was never a page-level toolbar; it was the Records toolbar sitting at page level.
- This also closes a feedback gap: logging from Outstanding used to be mostly invisible,
  since generated future lessons are stamped `scheduled` and Outstanding only lists `done`
  + unpaid. The new rows now land in the table you're already looking at.
- Dropped the `led-sub` "Lessons & payments" line with the old bar — it duplicated the
  subtitle `mountShell()` already renders in the topbar, and no JS referenced it.

**Verification.** The Records anchor logic was tested across seven cases (today has
lessons / no lessons today / all-future / all-past / another month / all-time / cancelled
today) to confirm exactly one anchor lands in the right place. Both tabs were rendered in
headless Chrome at desktop and mobile widths against the real stylesheet. That caught one
bug worth noting: today's mobile card had a *lighter* actions strip than its cream body,
inverting how white cards look — fixed in `v21`.

**Note on `?v=`.** Every commit here bumps the cache-busting number across all pages via
`bump-version.sh`, which is why 13 HTML files show up in each diff with no real change.
Only `ledger.html`, `ledger.js`, `app.css` and `app.html` carry actual edits.

### Notes for future work

- **Households aren't a real concept.** `ledger.js` derives them at render time by
  string-matching normalised phone numbers — there's no `household_id` anywhere in the
  schema. Siblings on different parents' numbers silently don't group, and combined
  invoices are saved with `student_id = null` and recover the name by parsing `data.title`.
  Promoting household to a real column/table is the obvious first structural improvement —
  and unlike everything above, it's a data-model change: a migration against the live
  database, a backfill, and no staging copy to rehearse on.
- **`db/schema.sql` is frozen at the first commit.** The live Supabase database is well
  ahead of it — `invoices` and `materials` tables, plus many columns, exist live but aren't
  in the file, and the `migration_*.sql` files this README references were never committed.
  Harmless day-to-day (the live DB is the source of truth), but it means the repo can't
  rebuild the database, and Part 1's setup instructions would produce a broken app for
  anyone deploying fresh.
## Yearly update: Singapore public holidays
Each **November**, add next year's rows to `assets/data/sg-public-holidays.json` from https://www.mom.gov.sg/employment-practices/public-holidays: one row per date `{year, date, weekday, name, status}` (two-day holidays are two rows; the Monday substitute MOM mentions is its own row with `substitute_for`). Use `"status": "to_confirm"` for anything the page does not clearly give. Then update `_meta` (`fetched_on`, `source_last_updated`, `years_published`, `years_not_published_yet`) and run `node --test tests/*.test.js` (it checks dates, weekdays, duplicates). Years not in the file show "not published yet".
