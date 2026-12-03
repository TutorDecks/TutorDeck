# Branches for tuition centres: design (BR0)

Status: DESIGN ONLY. No code, no SQL. Written 2026-12-03 for the owners' decision. Worker BR0, branch `claude/br0-design`.

Owner decisions this design starts from (2026-12-03):
1. The OWNER decides, per centre, in a setting, whether the branches' money is **combined**. Default: **not combined** (each branch's money is kept separate).
2. Staff are either **limited to one (or several chosen) branch(es)** or can **manage all branches**. The owner sees everything.
3. A centre with no branches, or one, works **exactly as today**. Nothing about existing centres may change.
4. Product principle: whatever two centres could reasonably decide differently is a setting, built completely, in the database first, tested per value.

How to read this: "Verified" means I read it in the code. "NOT VERIFIED" means I inferred it or could not check it in the time allowed. Section 10 lists everything I could not verify.

---

## 1. What exists today

A centre can already create **branches** (name, address) and **rooms** inside a branch, in *Organisation → Branches*. It can also mark a **holiday** for one branch. But the branch is only a label. Nothing else in the app knows about it.

| Thing | Has a branch today? | Notes |
|---|---|---|
| `branches` table | is the branch | name, address; unique per centre |
| `rooms` | yes (`branch_id`, required) | only a list; lessons do not point at a room |
| `holidays` | optional `branch_id` (empty = whole centre) | the Timetable can pick a branch, but only to choose which holidays to show. A branch holiday does **not** skip any lesson, because lessons carry no branch (stated in the `staff_timetable`, `staff_slots`, `past_lessons` headers) |
| `terms` | no | whole centre |
| `students`, `households`, `guardians` | **no** | |
| `recurring_slots` (weekly template), `lessons` | **no** | lessons have `taught_by` (tutor) and `session_id` (class), not a branch or room |
| Invoices (`centre_invoices`, lines), payments, allocations, family credit, deposits, refunds, late fees | **no** | all are per family or per student, one money pool per centre |
| Invoice numbers (`org_counters`) | **no** | one gap-free series for the whole centre (`invoice`) and one for credit notes |
| Statements (bank matching), email queue, WhatsApp | **no** | per centre |
| Tutor pay (rates, adjustments, payments), make-up credits | **no** | per centre |
| `memberships` (owner / staff / tutor / parent) | **no** | `permissions[]` is a list of ability names (manage_students, issue_invoices, record_payments, view_revenue, run_tutor_pay…). The check `org_can(org, perm)` has no idea of a branch. Every staff role is therefore "the whole centre" today |
| TutorDeck's fee (`org_plans`, `platform_fee_snapshots`, Stripe) | no | one fee per centre: S$100 + S$0.50 per billable student |
| Import, data export | no | per centre |

So: **the model is a clean slate.** Good news: the existing branch rows, rooms and holidays can stay exactly as they are. Bad news: roughly everything staff can see and every money screen needs a branch rule.

One important fact about how the database is guarded. Staff screens do not read tables directly; they call "staff functions" in the database (`staff_students`, `staff_timetable`, `staff_home`, `centre_…`). Those functions run with full rights (SECURITY DEFINER), so **row-level security alone cannot limit a staff member to a branch**. Each such function must apply the branch rule itself. This is the biggest piece of work and the biggest risk (see section 3 and 9).

---

## 2. The proposed model

### 2.1 In one sentence
Every row that is about **teaching** or **money** gets exactly one branch, set once when the row is created and derived automatically, so nobody has to type it. Families (parents) stay centre-wide, because a parent is one person.

### 2.2 A switch first: "Branch management"
Many existing centres may already have 2+ branches created only as labels. If the app suddenly started enforcing branches, their data (which has no branch) would break. So:

- New centre setting `branches.managed` (yes/no, default **no**).
- While it is **no**: branches stay decorative, exactly as today. Nothing changes for anyone.
- The owner can turn it **on** only when the centre has **2 or more** (active) branches. Turning on is one guided step: pick the **main branch** that all current students, slots, lessons, invoices, payments and so on are filed under (a preview shows the counts first), pick **combined or separate finances**, and confirm. The database does the backfill in one transaction and records it in the audit log.
- With 0 or 1 branch the switch is not offered. That is how "no branch or one branch works exactly as today" is guaranteed.

### 2.3 Which records carry a branch (the minimum set)

| Record | Gets `branch_id`? | How it is set |
|---|---|---|
| `students` | **Yes, required when managed.** The student's **home branch** | chosen when adding/importing the student; moved with a dated "Transfer to another branch" action |
| `recurring_slots` | **Yes** | copied from the student's home branch when the slot is created |
| `lessons` | **Yes** | copied from the slot (generated lessons) or from the student (one-off lessons). A lesson never changes branch by itself |
| `centre_invoices` (all four kinds) | **Yes** (separate mode: exactly one; combined mode: see 4) | lesson invoice = the branch of the lessons it bills; deposit = the student's branch; late fee = the invoice's branch; credit note = the credited invoice's branch |
| `centre_invoice_lines` | derived from the lesson/invoice | not stored separately where the lesson already has it. NOT VERIFIED whether the line needs its own column; builders decide |
| `centre_payments` | **Yes** (separate mode) | the branch whose invoices it pays (chosen by the person recording it, or derived from the matched invoice); a reversal copies the payment's |
| `centre_payment_allocations` | derived | must match the invoice's branch in separate mode (enforced in the database) |
| `centre_deposits` (+ ledger), `centre_refunds` | **Yes** | the student's branch at the time the deposit is taken (a snapshot, like `household_id` is today) |
| `centre_family_credit` | **Yes** (separate mode) | the branch of the payment/invoice that produced it. In separate mode a family has one credit balance **per branch**; in combined mode one balance |
| `centre_late_fees` | follows its invoice | |
| `makeup_credits` | **Yes** | the branch of the missed lesson. Separate mode: usable only for a lesson at the same branch. Combined mode: usable anywhere |
| Attendance (marks on lessons) | derived from the lesson | no own column |
| `tutor_pay_*` | derived from the lessons paid; adjustments and payments carry **Yes** | see 4.7 |
| `statement_batches` (bank statement uploads) | **Yes** (separate mode) | the person uploading picks the branch's account |
| `org_counters` | the key grows from `(org, series)` to `(org, series, branch)` | see 4.1 |
| `households`, `guardians` | **No** | one family, centre-wide. A family is "at" a branch only through its students |
| `terms`, `exams`, `materials`, templates | No | stay centre-wide (exams/materials follow their student, no extra column needed) |
| `rooms` | already | optional later: lessons point at a room (not in this scope) |
| `memberships` | **Yes, as a scope**, not a single branch | section 3 |
| `branches` | add `code` (short, for invoice prefixes), `archived_at` | a branch is closed (archived), never deleted once used |

### 2.4 How a branch is derived (so nobody types it twice)
```
student.branch_id  ->  slot.branch_id  ->  lesson.branch_id  ->  invoice.branch_id
                                                              ->  attendance, make-up credit, tutor pay line
student.branch_id  ->  deposit.branch_id  ->  refund
payment (chosen when recorded or taken from the matched invoice) -> allocations, family credit
```
Database triggers fill and **check** these (a lesson cannot name a branch different from its student's, unless the centre has turned on the cross-branch option, which is not built, section 9). Same pattern as `org_row_guard`, which already stops rows pointing at another centre.

### 2.5 One branch per student
A student has **one** home branch. A student who really attends two branches is, in v1, handled by a dated transfer (lessons before the date stay with the old branch; lessons from the date belong to the new one; issued invoices never change). Making one student teach at two branches at once is **not built** (decision 4).

---

## 3. Branch-limited staff

### 3.1 How a staff member is limited
- `memberships` gets `all_branches` (yes/no, **default yes**, so every existing staff member and tutor is "all branches", unchanged).
- A new small table `membership_branches (membership_id, branch_id, org_id)` lists the branches a limited member is tied to. Using a table (not a list column) gives a real link to the branch, so a branch can't be deleted from under a person, and the database can check it.
- **Owner**: always all branches. Cannot be limited.
- **Staff**: either "All branches" or "Only these branches: Tampines, Bishan…" (one or several). Set by the owner in *People*. The owner's invite form gets one extra field.
- Permissions (manage_students, record_payments…) stay as they are. Branch scope is a **second, independent key**: a person needs the ability **and** the branch.
- A limited member with no branch ticked is refused (must have at least one).

### 3.2 How the database enforces it (not just hidden in screens)
1. New helper `org_branch_scope(org)` returns "all" or the list of branch ids the caller may use. New helper `org_can_in(org, perm, branch)` = `org_can(org, perm)` **and** the branch is in scope. `org_can(org, perm)` itself is **not changed**, so everything that does not know about branches behaves as today.
2. **Every staff function** that lists, counts, reads or changes a branch-carrying row applies the scope, in the function body: `where branch_id = any(scope)`. Writes check the branch of the row they touch, and refuse otherwise with the normal "NOT_FOUND" (never "exists but not yours", so a limited person cannot probe).
3. Direct table reads (the few `select()` calls browsers still do on `students`, `lessons`, `centre_invoices`, `centre_payments`…): the read policy gets an extra `and org_branch_ok(org_id, branch_id)`. Rows with no branch (only possible while branch management is off) are visible as today.
4. A **guard test that cannot be forgotten**: a test lists every function that touches a branch-carrying table (found by searching the function bodies) and fails if one is not on a "scoped" list or a short "centre-wide on purpose" list (for example the platform fee job). Same idea as `org_export_catalog` and `tests/migrations-safeupdate.test.js`.
5. A **leak test** with a two-branch fixture: branch A and B each hold distinctive amounts and names. A user limited to A calls every list/total/search function and the test checks no B name, id, count or amount appears (including counts like "12 students" and totals on Home).

Honest note: the app has on the order of 470 database functions (from `tools/live-pack-expect.json`) and I did not read them all. Which of them touch branch-carrying tables is NOT VERIFIED. The guard test in point 4 is what makes this safe to build; it should be written **first**.

### 3.3 What a limited staff member sees, screen by screen

| Screen | All-branch staff / owner | Branch-limited staff |
|---|---|---|
| Header | Branch switcher: **All branches ▾** / each branch | One branch: just its name as a label, no switcher. Several: switcher with their branches + "All my branches" |
| Home | Totals for the chosen branch or all | Only their branches' numbers. Money tiles also follow the money permission and finance mode (section 4) |
| Students / People lists, profiles | All, filter by branch | Only students whose home branch is theirs. A family with a student at another branch shows only the students they may see (the parent's contact is shown, because they need it to do their work; decision 10) |
| Timetable, Calendar, Attendance | All; filter by branch | Only their branches' lessons and slots. They cannot move a lesson to another branch |
| Make-ups, Requests | Per branch | Only their branches |
| Money (Invoice run, Invoices & payments, Deposits, Refunds, Late fees, Statements, Email) | Whole centre or one branch | Only their branches' rows, and only if they hold the money permission. In **combined** mode see 4.9 |
| Tutor pay | Whole centre or one branch | Only their branches' lessons, if they hold `run_tutor_pay` |
| People (staff and tutors) | Everyone | Tutors and staff who work at their branches (tutors list); they cannot change anyone's scope. Only the owner assigns branches |
| Settings / Organisation | Owner only, as today | Not available (as today for staff without `owner`) |
| Import / Data export | Owner only, as today | Not available (stay owner-only) |
| Audit log | `view_audit_log` | Only entries about their branches' rows (NOT VERIFIED how audit rows would be tagged; simplest: owner-only while managed, decision list) |

### 3.4 Tutors
- Tutors have **no table access** at all (a fixed rule). That does not change. They keep using only `tutor_my_lessons`, `tutor_mark_attendance`, `tutor_my_pay…`.
- Their data is already "my lessons", so a branch limit adds no safety. A tutor is simply **assigned to one or more branches** (same `membership_branches` table, tutors included) so that: the lesson shows the branch name; the timetable can warn when a tutor is put on a lesson at a branch they are not assigned to; and pay lines are labelled by branch.
- New centre option `branches.tutor_assignment` ("A tutor can only be put on lessons at branches they are assigned to": **strict** (default) / **warn**).
- Money rule stays: tutors never see the parents' fees, rates, amounts. Their **own pay** (existing `tutor_own_pay`) gains a branch label per line and, for a tutor at two branches, a total across them (it is their own money; no leak).

### 3.5 The owner's "all branches" staff role
No new role. A staff member with "All branches" **is** the head-office / all-branch manager. The owner can also tick every branch for a limited person, which is different from "All branches": a newly opened branch is automatically included for All-branches staff but not for a ticked list.

---

## 4. The combined-finance setting

New centre setting `branches.finance` = `separate` (**default**) | `combined`. Chosen when branch management is turned on (and visible in the sign-up wizard as one plain question: *"Do your branches share one set of accounts?"*). Saved in `org_settings` (versioned, effective-dated, audited), validated in `org_validate_settings` (copy the latest version from `leave_centre`).

### 4.1 Plain-words summary

| Question | NOT combined (default: "separate") | Combined |
|---|---|---|
| Whose money is it? | Each branch has its own books | One set of books for the centre |
| Invoice numbers | One gap-free series **per branch**, with a branch prefix (e.g. `TPN-0042`). The main branch **continues today's numbers unchanged** (no prefix needed) | One series for the whole centre, as today |
| Credit notes | Own series per branch, same rule | One series |
| A parent's payment | Pays **that branch's** invoices only | Pays any of the family's invoices |
| Family credit (overpayments) | One balance per family **per branch** | One balance per family |
| Deposits and refunds | Belong to the branch; refunded from it | Centre-wide |
| Late fees | Follow the invoice's branch | Same, one pool |
| Statements / bank | Each statement upload belongs to one branch (each branch usually has its own bank account) | One upload, matches across the centre |
| PayNow details on invoices | The branch's own (NOT VERIFIED: today PayNow type/UEN is a centre setting `payments.paynow.*`; per branch values are new) | The centre's |
| Make-up credits | Used only at the same branch | Usable at any branch |
| Tutor pay | Pay run per branch; a tutor at two branches gets one line per branch | One pay run |
| Reports and Home money numbers | Per branch; the owner also sees a clearly labelled "all branches" total | One total, with a "by branch" breakdown available |
| Four-eyes (refund approval) | The approver must be able to work at that branch | Any person with the permission |
| Money permissions for limited staff | Work inside their branch | See 4.9 |

### 4.2 Invoice numbers
- Counters become `(org, series, branch)`. In **combined** mode the branch part is empty, so the existing row `(org, 'invoice')` is the single counter, exactly as now.
- In **separate** mode: when branch management is turned on, the main branch **keeps the current counter** (its documents keep looking the same). Each other branch starts at 1 with its prefix. The prefix is the branch `code`, set by the owner when adding the branch.
- Numbers stay gap-free per counter (same trick: locked row incremented in the issuing transaction).
- Opening number (`centre_set_opening_number`) becomes per branch (owner only, before the first number for that branch).

### 4.3 Payments, deposits, family credit
- Separate: a payment is recorded **for one branch**. The database refuses an allocation to an invoice of another branch. Family credit rows carry the branch, so "this family's balance" is a per-branch figure. Refund / credit-undo functions stay inside the branch.
- Combined: no branch rule on allocation; rows still **record** the branch of the invoice they touched (for the by-branch report) but nothing is blocked.

### 4.4 Statement matching
Separate: the bank-statement upload is tagged with a branch, and only that branch's open invoices are offered as matches. Combined: as today. NOT VERIFIED: how `stmt_queue` and the payer links (`statement_payer_links`, per family) behave across branches; builders must read `b13_fix`'s version.

### 4.5 Late fees, refunds (four-eyes)
Late fees follow the invoice and the late-fee settings in force on its due date (existing rule). Refunds: separate = branch scoped, approver must be in scope; combined = centre-wide.

### 4.6 Reports and Home
- Owner and all-branch staff: the branch switcher decides the numbers. "All branches" in separate mode adds the branch totals and shows the sum with the label "All branches (not one account)". It never mixes them silently.
- Limited staff: only their branches.

### 4.7 Tutor pay lists
Pay is computed from lessons, so every pay line is already tied to a branch. Separate: the pay run is per branch (a month can be run for Tampines and not yet for Bishan); adjustments and payments carry the branch. Combined: one run. The setting "tutors are paid only after the parent's payment is reconciled" is checked against **that branch's** payment in separate mode.

### 4.8 A family with students at two branches

| | Separate | Combined |
|---|---|---|
| Household / contacts | One household, centre-wide | Same |
| Monthly invoices | **Two** invoices (one per branch), each with its own number | **One** invoice, lines grouped by branch |
| Parent pays one lump sum | Staff records it as two payments, one per branch (a "split payment" helper shows the two amounts). Mistakes are reversed as today | One payment, allocated freely |
| Overpayment | Credit sits in the branch where it was paid | One family credit |
| Deposits | Per student, branch of the student | Same |
| Who sees what (limited staff) | Each limited person sees only their branch's invoices and the family's students at their branch | See 4.9 |

### 4.9 Limited staff and combined finances (the awkward case)
In combined mode a single invoice can hold lines from two branches, so "your branch's money" is not a clean cut. Options (decision 6): (a) money permissions require **All branches** scope in combined mode (the database refuses to save otherwise), simplest and safest; (b) a limited member sees whole invoices of families who have a student at their branch, and no totals. **Recommend (a).**

### 4.10 Changing the setting later
- Chosen once, at turn-on. Changing later is dated (effective the **1st of next month**), needs no drafts open, and **never rewrites** an issued document, payment or number.
- **separate → combined** (recommended to build first): old documents keep their branch tag and number; from the date there is one counter (the owner picks its opening number) and one credit pool (per-branch balances are merged and shown in the audit log).
- **combined → separate**: harder (what branch do open credits and part-paid invoices belong to?). **Not built in v1**: a centre that wants this contacts TutorDeck (platform admin action with a written reason, like `org_set_billing_start`). See decision 11.

---

## 5. TutorDeck's own fee

Today: one fee per centre, S$100 + S$0.50 × billable students (a student counted once), recorded in `platform_fee_snapshots`, billed by Stripe or invoice. The competitor note in CLAUDE.md: SchoolTracs charges about S$148 **per branch** at 400 students.

| Option | What a centre pays | Pros | Cons |
|---|---|---|---|
| **A. Per centre** (as today) | S$100 + S$0.50 per distinct student across all branches | No change for anyone; simplest; Stripe/`price_mismatch` job untouched; friendly to growth | A 5-branch centre pays the same base as a 1-branch one; undercuts the market norm |
| B. Per branch | S$100 + S$0.50 per student, **for each branch** | Matches the market; income grows with branches | Changes billing code, Stripe items, snapshots; centres with branches pay more the day they turn it on (conflicts with "nothing may change") |
| C. Hybrid | One S$100 base + an add-on per extra branch (for example S$40, **a number the owner must choose**) + S$0.50 per student | Fair; small first step toward B | Needs a new Stripe price and job change |

**Recommendation: A for now**, with one cheap change: the monthly snapshot also records how many billable students each branch had (a new small table, `platform_fee_snapshot_branches`, or a JSON column). That keeps B or C possible later without losing history. Do not touch Stripe. Revisit the price when the first multi-branch centre is live. (Owner's earlier decision: the centre price is "under review"; this stays consistent.)

---

## 6. Migrating existing centres

| Situation | What happens |
|---|---|
| Centre with **0 or 1 branch** | Nothing. The switch is not offered. No row is touched. |
| Centre with **2+ labelled branches**, switch off | Nothing changes. Branches stay decorative until the owner turns branch management on. |
| Owner turns it on | Guided step with a **preview**: counts of students, slots, lessons, invoices, payments, deposits that will be filed under the main branch. On confirm: one transaction sets `branch_id` on all of them (the "main branch"), creates the counters (main branch keeps today's counter), records an audit entry. Fully reversible by an "undo within 7 days" like the import (only if no second-branch document has been issued; otherwise refused). |
| Existing staff | All `all_branches = yes`. Nobody loses anything. The owner then limits people one by one. |
| Existing tutors | All-branches (no restriction anyway, section 3.4). The owner assigns them to branches. |
| Adding a second branch later | Owner adds the branch (name, code). It is empty. Existing students stay where they are. |
| **Assigning existing students to the new branch** | Bulk tool in *Students*: select students (or paste a list / filter by tutor or subject) → "Move to <branch> from <date>". The preview lists their weekly slots, open lesson drafts (voided with a reason, like family merges today) and unpaid invoices (stay with the old branch). Lessons dated before the move stay at the old branch. |
| Closing a branch | Allowed only when it has no active student and no open draft. It is archived (kept for history), never deleted. |

Rule for the database: while branch management is **off**, every new column is allowed to be empty and nothing checks it. While **on**, student, slot and lesson branch is required (checked by a trigger and by the functions that create them, not by a table constraint, because solo tutors and non-managed centres share the tables).

---

## 7. Import, data export, seeds, packs, tests

**Import** (owner-only, create-only): add a "Branch" column to the mapping. If the file has none, the owner picks one branch for the whole file (preview shows it). Unknown branch names are an error row, never created automatically. The import stage-A undo (7 days) must also undo the branch tagging (it does, as the rows are removed).

**Data export** (owner-only): new columns `branch_id`/`branch_name` on students, lessons, invoices, payments, deposits, refunds, credit; new tables `membership_branches` (and `platform_fee_snapshot_branches` if added) listed in `org_export_catalog()` (copy `family_tools`' version, the latest per CLAUDE.md) and in `assets/js/org-export-core.js` (the catalogue test fails otherwise). Optional "export one branch only" is a nice-to-have; not needed for v1.

**DEV demo seeds** (`db/seed_dev_demo.sql`, `seed_dev_demo_money.sql`, DEV only): extend with (a) a 3-branch centre in **separate** mode: an all-branch manager, two staff limited to one branch each, one limited to two; tutors at one and at two branches; a family with students at two branches; part-paid invoices, a deposit and an overpayment at each branch; (b) a smaller centre in **combined** mode; (c) a centre with two labelled branches and management **off** (to prove nothing changes). Distinctive amounts per branch, so leaks are obvious. Never run on LIVE.

**LIVE packs**: new migrations go at the end of the chain (after `b13_fix`), for example `branches_foundation` → `branches_teaching` → `branches_money` → `branches_combined`, each with a `_down` that only drops what it created. After any new `db/migration_*.sql`, run `tools/build-live-pack.py` (`tests/live-pack.test.js` fails when the pack is stale) and rebuild the DEV pack. **Replaced-function chains are the main trap**: functions replaced here must be copied from their **latest** version: `org_validate_settings` (`leave_centre`), `org_invite` (`leave_centre`), `org_export_catalog` (`family_tools`), `family_*`, `stmt_queue`, `wa_*`, `tutor_my_requests`, `staff_schedule_requests`, `tutor_slot_*` (`b13_fix`), `centre_invoice_run_rows` (latest in its chain: NOT VERIFIED whether a later migration replaced it, check). The full list of functions to replace is NOT VERIFIED; the guard test (3.2) produces it.

**Tests needed**
- The **whole existing suite unchanged and green with branch management off** (the proof of "nothing changes"). Includes `bash tests/sql/run.sh`, undo checks, `node --test tests/*.test.js`.
- One SQL test per **value** of every new setting: `branches.managed` (off/on), `branches.finance` (separate/combined), `branches.tutor_assignment` (strict/warn), plus whatever is added from section 8.
- Branch leak test (3.2 point 5) per mode; guard test (3.2 point 4).
- Numbering: separate (per-branch gap-free, main branch continues), combined (one series), mode change, opening numbers.
- Allocation across branches refused (separate) / allowed (combined). Family with two branches in both modes.
- Backfill preview equals the backfill result; undo works; switching on refuses with fewer than 2 branches.
- JS: `tests/org-settings.test.js` enum check against SQL; export-core catalogue; browser check at 390 px for the switcher, People scope picker, the turn-on wizard, Money per branch.

---

## 8. Decisions for the owner (most important first)

| # | Decision | Options | My recommendation |
|---|---|---|---|
| 1 | How does a centre start using branches? | (a) automatic when it has 2+ branches; (b) an explicit "Branch management" switch the owner turns on | **(b)**: protects every existing centre |
| 2 | How strict is "separate"? | (a) strict wall: payments, credit, numbers, reports all per branch; (b) soft: only reports are split | **(a)** with the exact rules in 4.1 |
| 3 | Invoice numbers when separate | (a) prefix per branch, main branch keeps today's numbers; (b) one shared series | **(a)** |
| 4 | Can one student attend at two branches at once? | (a) no, one home branch plus a dated transfer; (b) yes (a later centre option) | **(a)**, (b) not built now |
| 5 | A family with students at two branches (separate) | (a) two invoices, staff split the payment; (b) one combined invoice even in separate mode | **(a)** |
| 6 | Limited staff with money permissions when finances are combined | (a) require All-branches; (b) see whole invoices of families at their branch | **(a)** |
| 7 | TutorDeck's fee | A per centre / B per branch / C hybrid | **A** now, record per-branch student counts for later |
| 8 | Staff scope choices | (a) All branches or a ticked list; (b) also a "manager of branch X" role with extra rights | **(a)**; no new role |
| 9 | Tutor at a branch they are not assigned to | strict (blocked) / warn | **strict** default, setting for both |
| 10 | Parents' contact details for a limited staff member when the family has students elsewhere | show household contact / hide until the student is at their branch | **show** (they need it to call the family); the other branch's students and money stay hidden |
| 11 | Changing finance mode after turn-on | (a) separate→combined by the owner, combined→separate through TutorDeck support; (b) both ways by the owner; (c) never | **(a)** |
| 12 | Bank accounts / PayNow per branch (separate mode) | each branch has its own PayNow and statement upload / one centre PayNow | **per branch** when separate |
| 13 | Branch holidays | (a) a branch holiday skips that branch's lessons once lessons carry a branch; (b) stays informational | **(a)** (it is what owners expect) |
| 14 | Audit log for limited staff | (a) owner only while managed; (b) branch-filtered | **(a)** in v1 (tagging audit rows by branch is extra work) |
| 15 | Platform price for a branch | decided at the moment a multi-branch centre signs up | keep **A** until then |

### Proposed build order (4 small bundles)

| Bundle | Contents | Main risks |
|---|---|---|
| **BR-1 Foundation** (database first) | `branches.managed`, branch `code`/`archived_at`, branch columns on students/slots/lessons, `membership_branches` + `all_branches`, `org_branch_scope`, `org_can_in`, turn-on preview + backfill + undo, guard test (empty list at first), export catalogue, People scope picker, settings and validation. Everything off by default | Replaced-function chains (copy the latest versions); the backfill on big centres; nothing may change when off |
| **BR-2 Teaching side** | Branch scope applied to all staff functions on students, Timetable, Attendance, Make-ups, family tools, tutors list; student transfer tool; tutor branches and `branches.tutor_assignment`; branch holidays skip lessons; branch switcher and limited-staff screens; DEV seeds for staff and tutors | The ~470-function sweep: a missed function leaks another branch's data. Guard + leak tests must exist **before** this lands |
| **BR-3 Money, separate mode** | Branch on invoices, payments, deposits, credit, refunds, late fees, statements; counters per branch with prefix; allocation walls; pay run per branch; per-branch Home and reports; split-payment helper; two-branch family flows | Money is append-only and gap-free: numbering migration is delicate; `centre_*` function chains; statement matching |
| **BR-4 Combined mode and the rest** | `branches.finance = combined`, mode change (separate→combined), money permission rule, import branch column, per-branch fee snapshot, LIVE pack rebuild and rehearsal, owner and test lists | Credit pool merge on mode change; keeping combined identical to today's behaviour (compare against the existing money tests) |

Go-live of each bundle is safe on its own because the feature stays **off** until an owner turns it on for a centre.

---

## 9. What NOT to build (keep scope tight)

- A student attending two branches at once; moving money between branches; deposit transfer between branches.
- Branch-specific prices, rate cards, discounts or tutor pay rates (settings stay centre-wide; only finance mode and tutor assignment are branch-aware).
- Branch-specific copies of **every** setting (attendance rules, remarks, WhatsApp, GST, timezone). One centre, one set of rules.
- Separate legal entities, GST registrations or UENs per branch.
- Per-branch TutorDeck subscriptions or Stripe changes (Option A).
- Region/area hierarchies, or "branch groups".
- A parent portal per branch, or parent-facing branch choice.
- Branch-level audit log views (owner only for now).
- Rooms assigned to lessons or room clash checks (rooms stay a list).
- Branches for solo tutors.
- Switching finance mode automatically, or combined → separate by the owner.
- Retrofitting branch onto exams/materials/terms (they follow their student or stay centre-wide).

---

## 10. What I could not verify from the code

- The complete list of database functions (about 470 in the LIVE pack) that read or write a branch-carrying table. The guard test in 3.2 is meant to find them; I did not read them all.
- Whether staff screens still read some tables directly through the API (this changes how many RLS read policies need the branch rule). `org.js` does read `branches`, `rooms`, `terms`, `holidays`; I did not inspect the rest.
- Whether `centre_invoice_lines` needs its own branch column, and how `centre_invoice_run_rows` and the draft builders group lessons per invoice. Builders must group lessons by (family, branch) in separate mode.
- How PayNow details are rendered on invoices and whether adding a per-branch payee is simple (today it is a centre setting, `payments.paynow.*`).
- The exact columns/keys of the `tutor_pay_*` tables and `statement_*` tables (I saw their headers, not the whole definitions), so "per branch pay run" and "per branch statement" are design intent, not checked against the code.
- Which later migrations replaced `staff_*` and `centre_*` functions after the files I read (the chains in CLAUDE.md name some: this doc lists the ones I am sure of).
- Whether `lessons.session_id` (a class) can span branches (a class is not a branch in today's data).
- Cost and timing of the backfill on a large LIVE centre (not measured).
- Existing LIVE data is not touched by this design; I did not look at any real database, DEV or LIVE.
