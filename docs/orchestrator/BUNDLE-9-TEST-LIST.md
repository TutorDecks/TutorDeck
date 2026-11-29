# Bundle 9 test list (T55) — branch `claude/bundle-9`, `?v=364`

Bundle 9 = bundle 8 + **b9-set** (invoice run reads today's settings; settings page with one Save per tab) + **ux2** (menus, clash warnings, Month view, audit log out of the export) + **b9-fix** (round-2 findings, incl. a new deposit-refund-starter setting). Apply `docs/orchestrator/dev-apply-pack-b9.sql` to DEV first (needs bundle 8's pack; the pre-check says `ready`, the post-check `OK`). Only the centre owner / centre tutor demo logins (`Demo-Pass-2026`, see `db/seed_dev_demo.sql`) on DEV. Try each step on a phone width (390 px) too, and hard-refresh once (new `?v=`).

| # | Check | Steps | Expected |
|---|---|---|---|
| S1 | Settings page: ONE Save per tab | Centre > Settings, open a tab, change one field that applies now (e.g. address) AND one that starts next month (e.g. billing model) | One Save button and one confirmation; the "starts 1 Dec" change shows as pending with its date; the other tabs are untouched |
| S2 | Nothing changed = nothing saved | Open a tab, press Save without editing | No new version is written (no confirmation of a change) |
| R1 | Invoice run reads TODAY | Change a setting the run reads (grouping, trials charged, sibling discount, due days) so it starts today; open Money > Invoice run and create drafts | The preview and the drafts follow the new value at once, not the value of the invoice month's 1st. An already issued invoice does not change |
| R2 | Issued invoice / marked lesson keep their own | Change a price-related setting after a lesson was marked and an invoice issued | The issued invoice and the lesson's price / compensation are unchanged; a late fee still follows the settings of the invoice's due date |
| M1 | My centre lessons label | Sign in as a login with its own students AND a centre membership; open More | Entry reads **My centre lessons** (also the Schedule sub-tab, page title, back link). A centre-only tutor still sees **My lessons** |
| M2 | More settings | On My lessons | The link reads **More settings** (opens `/tutor-settings`); no menu entry called "My tutor profile" |
| M3 | Centre tutor profile label | Both-role tutor: reach the centre profile through the organisation switcher or More settings | It is labelled **Centre tutor profile**; it is not an entry in the solo menu |
| C1 | Clash warning (solo Calendar) | Own lesson overlapping a centre lesson (4:00–5:00 vs 4:30–5:30) | Amber outline / ⚠ and "Clashes with a centre lesson 4:00–5:00pm at <centre>", also with the centre overlay off. Touching ends (4–5 and 5–6) and cancelled lessons: no warning |
| C2 | Clash warning (centre Schedule) | Same overlap seen from the centre Schedule (List, Week, Month, lesson sheet) | "Clashes with a personal lesson"; no student name or amount of the own lesson appears anywhere |
| V1 | Month view | Tutor Schedule: **List \| Week \| Month** | Mon–Sun grid; chips on desktop, a count on a phone; ⚠ on clash days; holidays greyed; month arrows and Today work; the choice is remembered after reload; tapping a day opens it in Week |
| X1 | Export without the audit log | Organisation > Data export, run an export | No `audit_log.csv`; the export's README lists the audit log as excluded with its reason; all other tables still there |
| D1 | Deposit-refund starter setting | Centre settings > Deposit: "Who may start a deposit refund" — try each value: **Only the owner**, **Owner and staff who issue invoices** (default), **Owner and staff who record payments** | Saved and read back; owner always can; a staff login with the matching permission can open the Deposits tab and start a refund, one without it cannot (the release sheet says exactly who may); approval ("who approves") is unchanged |
| F1 | Make-up credit expiry | Earn a credit | Expiry still counts from the day it is earned (nothing changed, by decision) |
| F2 | Pick the tutor (past lessons) | Add past lessons > Pick the tutor | Lists tutors plus staff/owner who teach here (taught a lesson, active slot or active student link) |
| F3 | Statements: which family paid | A bank line that fits invoices of several families | Asks **which family paid**; Confirm records that family's payment |
| F4 | Past-lesson reasons | Pick a today / future / too-old day; a day that already has a lesson; set the limit to 0 | The reason is shown at once; "Already on the timetable" names the lesson; a limit of 0 hides the button and the form says it is switched off |
| F5 | Your pay / tutor pay wording | A login that doesn't teach opens Your pay; tutor pay CSV; pay run | "not available"; bonus date defaults to the day after a recorded period; CSV starts with a note about amounts still to pay; unknown employment says "Not set"; "Pay run recorded" |
| F6 | Money for no-permission staff | Front desk with no money permission opens Money | One short message |
| F7 | Setup / phone small fixes | Staff in a centre still in setup; scroll on a phone | Told when Tutor changes / requests appear; the floating buttons fade while scrolling |

Also re-check once: the other pages still look right at v364 (hard refresh, no stale CSS), light and dark.
