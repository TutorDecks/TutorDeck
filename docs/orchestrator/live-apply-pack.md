# live-apply-pack — how to paste it (one page)

**File:** `docs/orchestrator/live-apply-pack.sql` (generated: `python3 tools/build-live-pack.py`). The full plan is `docs/orchestrator/GOLIVE-RUNBOOK.md`. **LIVE only, on the migration night, after the owner has said yes.**

**Shape:** (1) read-only PRE-CHECK table → (2) `BEGIN` → (3) guard → (4) row-count snapshot → (5) 51 migrations, verbatim, in the order `tests/sql/run.sh` proves → (6) POST-CHECK (raises = rolls everything back) → (7) `COMMIT` and an 8-line summary.

**Refuses (and changes nothing):** DEV (any `@example.test` login), an already- or half-migrated database, anything that is not the live baseline, a missing sign-up trigger, students with no login.

**Paste it:** Supabase → the LIVE project → SQL editor → new query → paste the whole file → Run once. Wait for the result table. If an error appears, nothing was applied: copy the error and the nearest `### (5) MIGRATION n of 51` line to the orchestrator.

**If the editor will not take 1.8 MB:** run the same file with psql from your computer, using the project's **Session pooler** connection string (Supabase → Connect). Put it in a shell variable, never in a file or chat:
```bash
LIVE='postgresql://postgres.<ref>:<password>@aws-0-<region>.pooler.supabase.com:5432/postgres'
psql "$LIVE" -v ON_ERROR_STOP=1 -f docs/orchestrator/live-apply-pack.sql
```
**Test the paste first on DEV** (the pack refuses DEV at once: "STOP: this is the DEV project"), so pasting it there costs nothing.

**Undo:** `docs/orchestrator/live-undo-pack.sql` (51 undo files, reverse order, one transaction; refuses DEV, a centre, a Stripe customer, or a database already at the baseline). Only when the runbook's section D says so.

**Counts rehearsed (invented data):** tables 9 → 57, functions 4 → 375, policies 9 → 66; business rows unchanged; 1.0 s on a small set, 24.9 s on 243,000 lessons.
