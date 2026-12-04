# Year · Stream · Subject: one standard for "level" (design only)

Worker STD0, 2026-12-04. Design only: no app code, no SQL migration files, nothing run on LIVE or DEV. The one SQL snippet in the appendix was tested on a throwaway local Postgres with invented values.
Screen sketches: `docs/orchestrator/std0-mocks/year-stream-subject.html` (open in a browser; works in light and dark).

---

## 0. The short version (read this first)

**The problem.** The word "level" means two things in TutorDeck. On a student it means their school YEAR (Sec 2, P5). On a weekly slot or a lesson the app uses the same word for the STREAM (G1, G2, G3, SL, HL…), and the calendar's "add lesson" form even fills that box with the student's year when the slot has none, so the two get mixed. The subject box is also used for the name AND, for older data, the stream ("Maths G2", "G2 Math"). The app guesses which is which with two helper functions (`TL.subLevel`, `TL.yearLevel`) that only know G1-G3, HL and SL.

**The fix, in one picture.** Three names, everywhere, always in this order:

| Name | Lives on | Examples | Column |
|---|---|---|---|
| **Year** | the student (default for their slots) | P1, Sec 2, Grade 11, JC1 | `students.level` (unchanged column, new label "Year") |
| **Stream** | the slot / the lesson | G1 G2 G3 SL HL H1 H2 H3 Core Extended Foundation Standard + your own | **new** `stream` column on `recurring_slots` and `lessons` |
| **Subject** | the slot / the lesson | Maths, Science | `subject` (unchanged), now holding ONLY the name |

Shown as `Sec 2 · G2 · Maths` (phone: `S2 · G2 · Maths`).

**What changes for you.** (1) A one-off database step adds the `stream` column and moves stream words that are already in your data out of the subject / level boxes into it. It never deletes or rewrites anything it is unsure about, keeps a copy of every changed row, and can be undone. We show you a preview first. (2) Then the screens learn the three names (Year chips on the student, Stream chips + Subject chips on the slot). (3) Last, the centre screens, import and export.

**What does not change.** No money, no prices, no centre rules. Issued invoices never change (they are snapshots). Centres keep working exactly as today until bundle 3.

**Biggest decisions for you** (full list in section 7): D1 how invoices read; D2 whether `level` on a slot/lesson stays as a frozen copy of the year; D3 which tile layout; D4 what we do with word-streams like "Core"/"Standard" found inside a subject.

---

## 1. Audit: where "level", "subject" and a stream are used today

How a slot/lesson stores things today (verified in `assets/js/app.js`):
- Single subject: `subject = "A-Math"`, `level = "G3"` (the level box holds the **stream**). The tappable chips of the hotfix branch (`origin/claude/solo-phone-fixes`, v372) offer `G1 G2 G3 HL SL` and write into that same `level` box.
- Several subjects in one slot: `subject = "A-Math G3 + Physics G2"`, `level = NULL`. Each part carries its own stream **inside the subject text**.
- Older data may hold the year and stream together in the student's level ("Sec 4 G3") or the stream inside the subject ("Math G2").
- Imports (`import-core.js`) use `weekly_lessons.level` with a third meaning: "Blank means the student's level", i.e. the **year**.

### 1a. Table: place → what it uses today → what it must use

`Y` = Year, `St` = Stream, `Su` = Subject. "Effective year" of a lesson = its own `level` copy if any, else the student's `students.level`.

| # | Place | Uses today | Must use |
|---|---|---|---|
| **Database** | | | |
| 1 | `students.level` | the year (free text, ≤40 in centre forms) | unchanged column; label "Year" |
| 2 | `recurring_slots.level`, `lessons.level` | stream for solo (`G2`), sometimes the year (calendar prefill, imports) | `level` = optional **year copy**; stream moves to new `stream` |
| 3 | `recurring_slots.subject`, `lessons.subject` | name, sometimes with stream words, or the "A + B" multi-subject text | name only; multi-subject text stays as typed (see section 2.4) |
| 4 | `exams` | `subject` only (no level/stream column) | unchanged (decision D5); label "Subject" |
| 5 | `materials` | `subject`, `level` (required), `stream` (optional) — already three fields, and `level` there = year | already the standard; rename label "Level" → "Year" only. The stream box there stays free text; give it the same chips. |
| 6 | `invoices.data` (solo, jsonb snapshot) | snapshot built when the invoice is made | never changed afterwards (immutable by nature) |
| 7 | `centre_invoice_lines.description` | text built in `centre_invoice_run_rows` from the lesson's `subject` | text built from Subject + Stream (compose "Maths G2", see section 5); issued documents never change |
| 8 | `tutor_pay_rates.level` ("By level" rate; matched in `centre_tutor_rate_for`) | the student's year | unchanged column and matching; UI label "Year". Money must not move. |
| 9 | `tutor_my_lessons`, `tutor_my_requests`, `staff_pick_students` etc. (centre functions) | return `student_level`, `subject`; **no lesson level/stream** | add `stream` as a plain text column (not money); explicit column list stays |
| 10 | `org_export_catalog()` / `org-export-core.js` data dictionary | `level` described as "School level"/"Level" on students, slots, lessons | add `stream` to both slot and lesson dictionaries; relabel "Year"; no new table, so no catalogue row |
| 11 | WhatsApp templates (`migration_whatsapp.sql`, `lesson_reminder`/`absence`) | blanks `name, student, date, time, subject, centre, contact`; `subject` = `lessons.subject` | keep the same blanks (a Meta-approved template can't change), fill `subject` with Subject + Stream ("Maths G2") |
| 12 | Invoice emails (`invoice-email-core.js`) | blanks `{number}`, `{centre}`…; no level/subject blank | nothing to do (verified: no `{level}`/`{subject}` blank exists) |
| 13 | Seeds and fixtures (`db/seed_dev_demo*.sql`, `tests/fixtures/*`, `tests/*.check.js`) | students have `level`; lessons/slots have `subject` only | add a few rows with stream for tests; no change to existing |
| **Solo screens** | | | |
| 14 | `app.js` `subLevel`, `yearLevel`, `SUBLVL_RE` | guess a stream with `/\b(G[1-3]\|HL\|SL)\b/` | replaced by one `TL.streamOf` / `TL.classLabel` pair (section 2.3); keep the old names as thin aliases for one release |
| 15 | `app.js` `subjectsOf / subjectText / subjectFields` | `{name, g}`; `g` read from the subject tail or `level` | `{name, stream}`; write `stream` column for single subject |
| 16 | `app.js` `subjectPicker` (hotfix chips) | subject chips from the page's datalist + G chips writing into the level box (`GOPTS`) | Stream chips from the standard list (+ user's own) writing into the `stream` box; Year as its own field |
| 17 | `calendar.js` 201/213 (tile data), 273/414/540/565 (tile, week, day, pop-over), 658/741 (copy slot→lesson), 765-799 (add-lesson form) | `[subject, level]` joined with " · "; **line 768 prefills the level box with the student's year** | `TL.classLabel(row, student)` everywhere; add-lesson form: Year / Stream / Subject, prefill stream from the slot, year from the student |
| 18 | `planner.js` 19-70, 107, 117, 155, 188-189 | slot form subject + level; list line `[subject, level]` | slot form Year (default from student) / Stream / Subject; list uses `classLabel` |
| 19 | `student.js` 21-34, 67-69, 88-102, 208-229, 324 | student sheet header uses `student.level` unless any slot "has a G" (then strips the G); slot list `[subject, subLevel]`; lesson edit sheet (hotfix adds picker) | header always Year; slot list Subject + Stream; lesson edit sheet Y/St/Su; edit-student label "Year" |
| 20 | `students.js` 16-29, 139-203 | `level` form box, table column "Level", filter "All levels" | label "Year"; filter "All years" (values unchanged) |
| 21 | `ledger.js` 82 (generate lessons from slot), 375-409 (filters), 483 (detail rows), 577/597 (CSV), 953-993 (invoice class line `subjLevel`) | copies `subject, level` slot→lesson; filter by `level`; CSV columns Subject, Level; invoice line "A-Math G2, E-Math G3 · Sec 4" built by guessing | copy `stream` too; filters Year/Stream/Subject; CSV adds Stream column; invoice line built from fields, not guessed (decision D1) |
| 22 | `dashboard.js` 161/263/273/350-352 | groups income by `[subject, level]`; Teaching toggle lists subjects | group by Subject (+ Stream); Year from student |
| 23 | `insights.html` 157 ("Income by subject & level") | heading + chart keys from dashboard grouping | "Income by subject, stream & year" or split view; follows #22 |
| 24 | `exams.html` / exam label (`calendar.js` 112, 597, 627; `student.js` 166-174, 385-500) | `assessment_type + subject` | unchanged (D5) |
| 25 | `materials.js` 25-137 | Subject, Level (required), Stream filters | Year label; chips for Stream |
| 26 | `gcal-core.js` 29-30, `api/gcal.js` 38 (Google Calendar sync) | event title = name · subject; description line "Level: X" (= stream today) | title: name · Subject Stream; description "Year: / Stream:" lines. **Side effect (unverified):** the sync compares title/description, so every future event would be re-pushed to Google once. Test on DEV before shipping. |
| 27 | `tutor-core.js`, `tutor-calendar-core.js`, `tutor-schedule.js` (centre tutor screens) | line = `[student_level, subject]` | `[Year, Stream, Subject]` once #9 returns the stream; until then Year · Subject as today |
| **Centre screens** | | | |
| 28 | `centre-students.js` 37/154/157/172/219, `centre-students-core.js` 39 | student "level" chip, form, validation ≤40 | label "Year"; same limit |
| 29 | `centre-slots.js` 26/176-209 | slot form: students, weekday, time, **subject only** (no level, no stream); list shows `tl.text · subject` | add optional Stream chips (decision D6); Year comes from the student |
| 30 | `centre-past-lessons.js` 39-216, `centre-deposits.js`, `centre-credits.js` | subject box; student level shown next to names | add optional Stream; relabel |
| 31 | `centre-tutor-pay.js` 213-256, `centre-tutor-pay-core.js` 40-72 | rate "By level… for example Sec 3" | wording "By year"; value, matching and money unchanged |
| 32 | `import-core.js` 133/163-164/353/599-602, `migration_import.sql` 255-346 | students.level (list K1…Adult); weekly_lessons.level = year, blank = student's level | add optional `stream` column to the weekly-lessons sheet (and accept "year" as an alias of the level header); SQL import function gains `stream text` |
| 33 | `org-settings.js` | no level/stream setting today | add the stream list as an org setting (section 2.5) |

### 1b. Things I could NOT verify from the code
- How the staff/centre SQL functions that create or change slots and lessons (`staff_*`, `tutor_*_do`) fill `level`: I did not read all of them. Bundle 3 must grep every function that writes `lessons.level`/`recurring_slots.level`.
- Whether any trigger or immutability rule fires when `lessons`/`recurring_slots` rows are updated by a migration (audit copy, `changed_by_tutor`, `updated_at`). The migration test on the throwaway Postgres will show it; the build worker must run it before anything else.
- The exact text of the centre invoice line description (only the column list at `migration_centre_invoice_run.sql` ~144 was read).
- WhatsApp: only the blank list and the `subject` source were read.
- How many real rows fall into each pattern on LIVE (no database access by design). The preview in section 3 answers that.

---

## 2. The standard

### 2.1 Names and columns
1. **Year** — stays in `students.level` (text). UI label is "Year" everywhere. The database column keeps the name `level` on purpose: renaming would touch about 30 SQL functions, the export, the import and the centre screens for no visible gain.
2. **Stream** — new nullable `text` column `stream` on `recurring_slots` and `lessons` (same name as the existing `materials.stream`, so the idea is already in the product).
3. **Subject** — `subject` keeps its column and now means the name only.
4. **`level` on slots/lessons**: keep it, with the new meaning "the student's year at the time" (optional copy). This answers your point that a lesson billed in Sec 2 should still say Sec 2 after the student moves to Sec 3. Screens use `lesson.level` if filled, else the student's current year. Nothing copies the year into old rows (we do not invent data); new slots and lessons created by the new screens fill it from the student. If you prefer a single source of truth, the alternative is to stop using `level` on slots/lessons altogether and always show the student's current year (simpler, but past invoices-by-ledger-row drift when a student changes year). **Recommendation: keep the copy** (D2).
5. **Exams**: no stream column (D5). **Materials**: already has all three.

I considered and rejected: (a) a separate `streams` table (over-built for a free-text word), (b) putting stream into `subject` as "Maths|G2" (that is today's mess), (c) renaming `level` → `year` (large blast radius, no benefit to users).

### 2.2 Validation
- All three: free text, trimmed, inner spaces collapsed, **Stream max 20 characters**, Subject max 60 (the centre forms already use 60), Year max 40 (the centre limit today). Empty = `NULL`, never `''`.
- Stream is stored in the case the chip shows ("G2", "HL", "Core"): letter codes (G1-3, H1-3, SL, HL) are upper-cased automatically; words keep what was typed (a chip click gives the standard capitalisation).
- Database `check (stream is null or char_length(stream) between 1 and 20)`. No enum: tutors add their own ("N(A)", "IP").
- The solo app and the centre screens use one JS helper for all of this (`TL.cleanClass`, and the matching function in `centre-students-core`-style pure code so it is unit-tested).

### 2.3 One display helper (so the guessing stops)
`TL.classLabel(row, student, { short })` returns the three parts in the order Year · Stream · Subject, skipping empty ones:
- Full: `Sec 2 · G2 · Maths`.
- Short (phone, ≤ 820 px or tight tiles): `S2 · G2 · Maths`. Year short form: `Sec N`/`Secondary N` → `SN`, `Primary N` → `PN`, `Grade N` → `Gr N`, `JC1` stays; any other year is cut at 6 characters with "…". Subject is cut with "…" (never the stream). If it still does not fit, drop the Year first, then cut the Subject; the Stream stays.
- A multi-subject row (see 2.4) prints each part with its own stream: `Sec 4 · A-Math G3 + Physics G2`.
- Old rows nobody has split yet (ambiguous ones) just print as typed, in the Subject slot.
Every screen in the audit table calls this one function; `subLevel`/`yearLevel` stay for one release as aliases and are then deleted.

### 2.4 Several subjects in one slot (today's "A-Math G3 + Physics G2")
Keep it exactly as it is. A single stream column cannot carry two streams, and changing the encoding would touch every lesson ever generated. Rule: a row with ` + ` in its subject keeps stream NULL and the streams stay inside the text; `TL.subjectsOf` returns `{name, stream}` for each part (reading either that text or, for a single subject, the new column). The backfill skips these rows entirely.

### 2.5 Chips and "add my own"
- Default list (fixed order): **G1 G2 G3 SL HL H1 H2 H3 Core Extended Foundation Standard**.
- Solo: the tutor's own additions and hidden defaults are saved with `TL.store` (key `streams`, an ordered list), never raw localStorage. "+ my own" opens a one-line box; the new word becomes a chip and is offered next time. Long-press/✕ on an own chip removes it from the list (rows already using it keep the text).
- Subject chips (suggestions) keep coming from the tutor's existing subjects, as in the hotfix, plus the tutor's own saved list.
- Centres: the list is a centre setting (`classes.streams`, validated in `org_validate_settings`, a default equal to the list above, a test per value), because two centres decide differently ("Core/Extended" vs "G1-G3"). Until bundle 3 ships, centres do not see stream at all.

---

## 3. Backfill rule for existing rows (solo tutors' real LIVE data)

Principle: **move a clearly recognised stream code out of the text it was typed into; touch nothing you cannot be sure about.**

The migration (written later by a build worker, not here) runs the rules below over `lessons` and `recurring_slots` with a single SQL function. Each row goes through these steps in order and gets exactly one result label:

| Step | Test (case-insensitive, after trimming) | Result |
|---|---|---|
| 0 | `stream` is already filled | skipped (this makes it safe to run twice) |
| 1 | subject contains ` + ` (several subjects) | `MULTI_SKIPPED`, unchanged |
| 2 | `level` is exactly a stream code or word (`G1-3, H1-3, SL, HL, Core, Extended, Foundation, Standard`) | `LEVEL_IS_STREAM`: stream := that, level := NULL |
| 3 | `level` is "<something> <code>" ("Sec 4 G3") | `LEVEL_YEAR_PLUS_STREAM`: stream := the code, level := "<something>" |
| 4 | subject starts or ends with a stream **code** ("G2 Math", "Math G2", "Maths HL", "Physics (SL)", "Chemistry - H2") and something remains | `SUBJECT_HAS_STREAM`: stream := the code, subject := what remains |
| 5 | step 2/3 and step 4 both found a code and they differ | `AMBIGUOUS_CONFLICT`, unchanged |
| 6 | subject is only a code ("G2"), or contains a **word** stream ("Extended Essay", "Standard Maths") | `AMBIGUOUS_TOKEN_ONLY` / `AMBIGUOUS_WORD_IN_SUBJECT`, unchanged |
| 7 | anything else ("English"/"Sec 3", "Maths"/"P5", "PSLE Math") | `UNCHANGED` |

Safety properties:
- **Words are never pulled out of a subject** (only out of the level box when it is exactly that word). "Extended Essay" and "Core" in a real subject name stay as typed; the owner decides (D4).
- **Nothing is deleted or reworded.** Before changing a row the migration copies its old `subject` and `level` into a backup table (one per source table, `id` + the two old values + the label + time; row-level security on with no policy, a foreign key to the row with `on delete cascade`, so deleting an account still removes it and no `org_id` table is added). The old text is therefore always recoverable.
- **Idempotent**: a second run finds `stream` filled and skips; the backup uses `on conflict do nothing`.
- **Reversible** (`_down`): restore `subject` and `level` from the backup for rows whose `stream` still equals what the migration set; for rows that got a stream afterwards (new screens), fold it back into the text (`level := stream` if level is empty, else `level || ' ' || stream`), so no typed text is lost; then drop the backup tables and the column. (`_down` drops only what the migration itself created.)
- Issued money documents are snapshots (solo `invoices.data`, `centre_invoices` and lines are immutable) and are never touched; the backfill only reads/updates `lessons` and `recurring_slots`.
- No statement without a `WHERE` (the Supabase API refuses it; `tests/migrations-safeupdate.test.js`).
- The migration must work on LIVE **without** the organisation chain: it only needs `lessons` and `recurring_slots`, which LIVE already has. Because the new screens select `stream`, the migration must be on LIVE **before** the code reaches `main` (CLAUDE.md rule).

The decision function used by both the preview and the migration is in Appendix A. It was run on 27 invented examples on a throwaway Postgres: all produced the expected label (for example `Math G2` → subject `Math`, stream `G2`; `Sec 4 G3` → year `Sec 4`, stream `G3`; `Extended Essay` stays as typed).

### 3.1 Read-only PREVIEW the orchestrator shows the owner (run on LIVE only after a yes)
They only `select`; the function is created as a **temporary** function (`pg_temp`), which disappears when the SQL-editor session ends, so nothing is changed. Run Appendix A first, then B, in the **same** editor run.

- **B1 counts by pattern** (per table): how many rows fall in each label.
- **B2 sample of 20 before/after pairs** (per table, random).
- **B3 ambiguous list**: every distinct `subject`/`level` pair that stays as typed, with its count, so the owner can say what each should become.
- **B4 sanity**: counts of rows with `stream` already set (must be 0 on the first run) and rows that contain ` + `.

### 3.2 Dry run on a throwaway Postgres with invented data
`tests/sql/run.sh` already builds a throwaway database. The build worker adds `tests/sql/std_stream_test.sql`: (1) invented rows covering every label of the table above, in both tables; (2) run the migration, assert each result row by row; (3) run it again, assert nothing changed; (4) run `_down`, assert the original text is back **exactly** (compare to a copy taken before); (5) add rows with a stream, run `_down`, assert the stream text was folded into the level, not lost; (6) assert the structure equals the pre-migration structure after `_down`. `tests/live-pack.test.js` forces a rebuild of the LIVE pack.

---

## 4. Screens (sketches in `std0-mocks/year-stream-subject.html`)

Rules that apply to all screens: order is always Year · Stream · Subject; Year is grey text (context), Stream a small neutral pill (the new information), Subject the bold word. No new accent colour: teal only marks a selected chip / primary action. Use the existing CSS variables; the dark mock uses the same tokens.

1. **Calendar tile (desktop week and day column, 190 px)**, three layouts:
   - **A · one line** `Sec 2 · G2 · Maths` under the time. Simple; truncates with "…".
   - **B · stream pill (recommended)**: name, time, then `Maths [G2] Sec 2`. Stream is a pill so a quick scan finds "all my G2 lessons".
   - **C · stacked**: Subject, then `[G2] · Sec 2`, then name and time. Most readable, tallest.
2. **Phone day view (390 px)**: the short form on one line under the time: `S2 · G2 · Maths`. When too long: cut Subject (…), then drop Year; the stream always stays. Tap shows everything in the existing pop-over/sheet. Worst case ("Sec 3 Express · Foundation · Additional Mathematics") is in the mock at both widths.
3. **New/Edit student**: "Level" becomes "Year"; optional Year chips (P1…P6, Sec 1…Sec 5, JC1, JC2, Grade 7…12 plus "+ my own"). Typing stays free.
4. **Weekly slot form**: **Year** (prefilled from the student, editable), **Stream** chips (12 defaults + own, tap again to clear), **Subject** (text + suggestion chips). The multi-subject "+ Add another subject" row keeps its own small stream picker per subject.
5. **Lesson sheet**: three rows Year / Stream / Subject, same order; the edit form is the slot form's fields.
6. **Student sheet, weekly slot list**: `Maths [G2]`; the Year is in the sheet header.
7. **Invoice line** (solo, built in `ledger.js` ~953): today "A-Math G2, E-Math G3 · Sec 4". Option 1 keep that shape (built from fields, no guessing). Option 2 "Sec 4 · G2 · A-Math". D1.
8. **Ledger row**: `Maths [G2] S2`; filters Year / Stream / Subject.
9. **Light and dark**: the pill uses `--chip` background and `--ink` text in both; Year uses `--mute`. No hard-coded hex (the mock defines tokens only to preview).
10. **Wrapping rule at 390 px**: tiles are one line with ellipsis (no wrap); sheets and pop-overs wrap by part (each of Year/Stream/Subject stays together, line breaks only between parts).

---

## 5. Centres: same standard, no change to behaviour or money

- **Columns**: the same two new columns on `recurring_slots`/`lessons` (they are shared tables), same validation. **Students**: label "Year" only.
- **Staff slot form** (`centre-slots.js`) and **past lessons** form get an optional Stream (chips from the centre's list) — decision D6. Today the staff form has no level/stream field at all, so a centre can't record a stream until then.
- **Tutor screens** show `Year · Stream · Subject` once `tutor_my_lessons` returns `stream` (a plain text column; it is not money, so the "never add a money column" rule is untouched). Tutors still cannot edit price, date or time.
- **tutor_pay_rates "By level"**: keep column, matching and amounts untouched; wording becomes "By year". A "by stream" rate would be new pay logic and is explicitly **not** part of this (it would need its own design, tests and owner decision).
- **Import**: the weekly-lessons sheet gets an optional `stream` column; the existing `level` column keeps meaning the year ("blank = the student's year"), header alias `year` accepted. Existing import files keep working. The SQL import function is one of the replaced-function chain: copy the LATEST version.
- **Export** (`org-export-core.js` dictionary): add `stream` to the slot and lesson files, relabel "level" → "Year (school year)". Column header names for `level` stay so previous exports still line up.
- **Parents' messages**: WhatsApp templates keep their blanks (a Meta-approved template cannot be edited without re-approval); the `subject` blank is filled with Subject + Stream ("Maths G2") so parents' wording does not lose "G2" after the backfill moved it out of the subject text. Invoice email: no change needed. Centre invoice lines: description composed from Subject + Stream (same reason).
- **Must stay as is**: attendance rules, who can edit what, fee/rate/amount/paid columns, `tutor_my_*` explicit-column rule (the only addition is `stream`), invoice numbering and immutability, the org settings chain order. The new centre setting (`classes.streams`) follows the product principle: it is an option, validated in `org_validate_settings` (copy the LATEST version of that function, `leave_centre`'s), enum test in `tests/org-settings.test.js`, a test per value.

---

## 6. Build plan

**Bundle 1 — Database + backfill (preview first).** Migration `std_stream` (additive `stream` column on two tables with the length check; backup tables; the split function; the backfill; `_down`). Written so it also runs on LIVE without the organisation chain. Tests: `tests/sql/std_stream_test.sql` (section 3.2), run twice, undo check, live-pack rebuild (`tools/build-live-pack.py`), rehearsal `tests/sql/live_rehearsal.sh`. **Gate: the owner sees the 4 preview queries on LIVE and says yes before the migration runs there**; DEV first (dummy data, so also the invented-data test of the real UI).
**Bundle 2 — Solo screens.** `TL.classLabel/streamOf/cleanClass`, the picker, the three-field slot/lesson/student forms, calendar tile (chosen layout), student sheet, planner, ledger (filters, CSV, invoice line), dashboard/insights grouping, Google Calendar title/description (re-push test), materials chips; aliases for `subLevel`/`yearLevel`; cache-buster bump; README entry. Tests: unit tests for the helper (the 27 examples + short forms), phone browser checks at 390 px (calendar, planner, student, ledger) light + dark, old-data rendering (rows with stream NULL and "Math G2" text still readable).
**Bundle 3 — Centres, import, export.** Setting `classes.streams`; staff slot/past-lesson forms; `tutor_my_lessons` returns `stream`; import column; export dictionary; WhatsApp/centre-invoice composition; label changes. Tests: `bash tests/sql/run.sh` (replaced-function chains), `tests/org-settings.test.js`, import and export tests, centre screens' browser checks. Rebuild the LIVE and DEV packs.

**Risks**
1. The backfill is the only step that changes real rows → preview + backup + `_down`.
2. A trigger on `lessons` fires on update (unverified) → found by the throwaway test, fixed before DEV.
3. Parents/Google see different text after the move → compose Subject + Stream (WhatsApp, Google Calendar, invoice lines); Google re-push once.
4. Screens read `stream` before LIVE has the column → migration first, per the CLAUDE.md order.
5. Replaced-function chains (`org_validate_settings`, `centre_invoice_run_rows`, the import function, `tutor_my_lessons`): always copy the newest version.
6. Mixed old/new rows for a while (ambiguous ones stay as typed) → `classLabel` prints them as typed in the Subject slot.

**What NOT to do**: don't rename the `level` column; don't make stream an enum; don't touch issued invoices, money columns or pay rates; don't pull words ("Core", "Standard") out of subjects automatically; don't change the "A + B" multi-subject encoding; don't run the backfill on LIVE without the owner's yes; don't add a stream-based fee or pay rule.

---

## 7. Decisions for the owner

| # | Question | Options | My recommendation |
|---|---|---|---|
| D1 | How does an invoice line read? | (a) as today, "Maths G2 · Sec 2"; (b) "Sec 2 · G2 · Maths" like the calendar | **(a)** for existing parents' eyes; built from the fields instead of guessed. Switchable later. |
| D2 | Keep a frozen year copy on slots/lessons (`level`)? | (a) keep, new rows fill it from the student; (b) always show the student's current year | **(a)** so old lessons/invoices keep the year they were taught in |
| D3 | Calendar tile layout | A one line / B stream pill / C stacked | **B** on desktop week/day, short **A** form on the phone |
| D4 | Streams that are ordinary words (Core, Extended, Foundation, Standard) found inside a subject ("Standard Maths") | (a) leave as typed and list them for you; (b) move them too | **(a)**; you decide from the B3 list. Words typed in the level box are moved. |
| D5 | Do exams get a stream? | (a) no (they are labelled by type + subject); (b) add `stream` | **(a)** |
| D6 | Do centres get Stream on the staff slot form in bundle 3? | (a) yes, optional; (b) later | **(a)**, behind the centre's own stream list setting |
| D7 | Label for the student's level | "Year" (recommended), "Year level", or keep "Level" | **Year** (your wording) |
| D8 | Multi-subject slots ("A-Math G3 + Physics G2") | (a) keep the current text encoding; (b) one lesson row per subject | **(a)**; (b) would change billing and every generated lesson |
| D9 | The default Stream chips | the 12 you listed; anything to add (e.g. IP, N(A), N(T), Express)? | the 12; people add their own |
| D10 | When the migration runs on LIVE | (a) ahead of the big go-live, alone; (b) inside the go-live pack | **(a)**: additive, tiny, and the preview can be reviewed now |

---

## Appendix A — the split function (tested on invented values)

Used unchanged by the preview (temporary) and the migration (created in `public`, e.g. `std_split_class`, `immutable`). Output columns: new subject, new level, stream, label.

```sql
create or replace function pg_temp.std_split(p_subject text, p_level text,
  out o_subject text, out o_level text, out o_stream text, out o_rule text)
language plpgsql immutable as $f$
declare
  s text := nullif(btrim(p_subject), ''); l text := nullif(btrim(p_level), '');
  code constant text := '(G[1-3]|H[1-3]|SL|HL)';
  word constant text := '(Core|Extended|Foundation|Standard)';
  m text[]; ls text; lrest text; ss text; srest text;
begin
  o_subject := p_subject; o_level := p_level; o_stream := null; o_rule := 'UNCHANGED';
  if s ~ '\s\+\s' then o_rule := 'MULTI_SKIPPED'; return; end if;
  -- (a) the level box
  if l ~* ('^(' || code || '|' || word || ')$') then
    ls := case when l ~* ('^' || code || '$') then upper(l) else initcap(l) end; lrest := null; o_rule := 'LEVEL_IS_STREAM';
  elsif l ~* ('^.+\s+' || code || '$') then
    m := regexp_match(l, '^(.+?)\s+' || code || '$', 'i'); lrest := m[1]; ls := upper(m[2]); o_rule := 'LEVEL_YEAR_PLUS_STREAM';
  end if;
  -- (b) the subject box (letter codes only; words like Core/Standard are never moved out of a subject)
  m := regexp_match(s, '^' || code || '[\s:\-]+(\S.*)$', 'i');
  if m is not null then ss := upper(m[1]); srest := btrim(m[2]); end if;
  if ss is null then
    m := regexp_match(s, '^(\S.*?)[\s:\-]*\(?' || code || '\)?$', 'i');
    if m is not null and m[1] !~* ('[\s\-:]$') then ss := upper(m[2]); srest := btrim(m[1]); end if;
  end if;
  if ss is null and s ~* ('^' || code || '$') then o_rule := 'AMBIGUOUS_TOKEN_ONLY'; o_stream := null; return; end if;
  if ss is null and s ~* ('\m' || word || '\M') and ls is null then o_rule := 'AMBIGUOUS_WORD_IN_SUBJECT'; return; end if;
  -- (c) combine
  if ls is not null and ss is not null and ls <> ss then o_rule := 'AMBIGUOUS_CONFLICT'; return; end if;
  if ls is null and ss is null then return; end if;
  o_stream := coalesce(ls, ss);
  if ss is not null then o_subject := srest; o_rule := case when ls is null then 'SUBJECT_HAS_STREAM' else o_rule || '+SUBJECT' end; end if;
  if ls is not null then o_level := lrest; end if;
end $f$;
```

Known limits of this draft (the build worker should add tests for them): it does not move a stream that is in the **middle** of a subject ("Maths G2 Paper 1" stays as typed, which is the safe direction); a subject that is a real word ending in a code ("Sociology" does not match because a code needs a space/bracket/dash before it; verified) is not split.

## Appendix B — preview queries (read-only; run after Appendix A, same editor run; swap `lessons` for `recurring_slots` for the second pass)

```sql
-- B1 counts by pattern
select (pg_temp.std_split(subject, level)).o_rule as pattern, count(*) as rows
from public.lessons where stream is null   -- on LIVE before the migration the column does not exist yet: delete this "where" line
group by 1 order by 2 desc;

-- B2 20 random before/after pairs (only rows that would change)
select subject as subject_before, level as level_before,
       (r).o_subject as subject_after, (r).o_level as level_after, (r).o_stream as stream_after, (r).o_rule as pattern
from (select subject, level, pg_temp.std_split(subject, level) r from public.lessons) x
where (r).o_stream is not null
order by random() limit 20;

-- B3 what stays ambiguous, with counts, so each can be decided by hand
select subject, level, (pg_temp.std_split(subject, level)).o_rule as pattern, count(*) as rows
from public.lessons
where (pg_temp.std_split(subject, level)).o_rule like 'AMBIGUOUS%'
group by 1,2,3 order by 4 desc;

-- B4 sanity: rows with several subjects, rows already carrying a G/H/SL/HL anywhere (should all be explained by B1)
select count(*) filter (where subject ~ '\s\+\s') as multi_subject_rows,
       count(*) filter (where subject ~* '\m(G[1-3]|H[1-3]|SL|HL)\M' or level ~* '\m(G[1-3]|H[1-3]|SL|HL)\M') as rows_mentioning_a_code,
       count(*) as all_rows
from public.lessons;
```
(On LIVE the preview must be run by the owner or with their yes; per CLAUDE.md it is a SELECT-only preview. This worker ran none of it.)
