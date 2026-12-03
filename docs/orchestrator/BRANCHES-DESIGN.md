# Branches for tuition centres: design (BR0, FINAL)

Status: **FINAL design, 2026-12-03.** Design only: no code, no SQL, nothing touched on LIVE or DEV. Worker BR0b, branch `claude/br0-design`.
Replaces the first draft (BR0). The owner decided on 2026-12-03: all 15 recommendations accepted, with five refinements (decisions 2, 4, 5, 11, 14 in section 8).

Ground rules (owner, 2026-12-03):
1. Branches ship **after go-live**. Every bundle is **off by default**. An existing centre (0, 1 or many labelled branches) works **exactly as today** until its owner turns branch management on.
2. Product principle: whatever two centres could reasonably decide differently is a centre setting, built completely, in the database first, tested per value.
3. Sections 1 to 8 are in plain words. Technical detail is only in the **Appendix: Build briefs** (end of file).

"Verified" means I read it in the code. "NOT VERIFIED" means inferred or not checked. Section 10 lists everything not verified.

---

## 1. What exists today

A centre can already create **branches** (name, address) and **rooms** inside a branch, in *Organisation → Branches*, and mark a **holiday** for one branch. But the branch is only a label. Nothing else in the app knows about it.

| Thing | Has a branch today? | Notes |
|---|---|---|
| `branches` | is the branch | name, address; unique per centre |
| `rooms` | yes (`branch_id`) | only a list; lessons do not point at a room |
| `holidays` | optional `branch_id` (empty = whole centre) | only chooses which holidays the Timetable shows. A branch holiday does **not** skip lessons, because lessons carry no branch |
| `terms` | no | whole centre |
| `students`, `households`, `guardians` | **no** | |
| `recurring_slots`, `lessons` | **no** | lessons have a tutor (`taught_by`) and a class (`session_id`), not a branch |
| Invoices, lines, payments, allocations, family credit, deposits, refunds, late fees | **no** | one money pool per centre |
| Invoice numbers (`org_counters`) | **no** | one gap-free series for the centre, one for credit notes |
| Bank statements, email queue, WhatsApp, tutor pay, make-up credits | **no** | per centre |
| `memberships` (owner / staff / tutor / parent) | **no** | `permissions[]` = ability names; `org_can(org, perm)` knows nothing about branches. Every staff member is "the whole centre" today |
| TutorDeck's own fee (`org_plans`, `platform_fee_snapshots`) | no | one fee per centre |
| Import, data export | no | per centre |

So the model is a clean slate. Existing branch rows, rooms and holidays can stay as they are. But almost every staff screen and every money screen needs a branch rule.

One fact decides the hardest part: staff screens do not read tables directly, they call database functions (`staff_students`, `staff_timetable`, `staff_home`, `centre_…`) that run with full rights. So row-level security alone **cannot** limit a person to a branch. Each such function must apply the branch rule itself. This is the biggest piece of work and the biggest risk, and it is why the guard and leak tests must be written **first** (section 9 of the appendix).

---

## 2. The model in plain words

### 2.1 In one sentence
Every record about **teaching** or **money** belongs to exactly one branch, set automatically (nobody types it twice). Families (parents) stay centre-wide, because a parent is one person.

### 2.2 The master switch: "Branch management" (default OFF)
- While OFF: branches stay decorative, exactly as today. Nothing changes for anyone.
- The owner can turn it ON only when the centre has **2 or more** active branches. With 0 or 1 branch the switch is not offered. That is how "no branch or one branch works exactly as today" is guaranteed.
- Turning ON is one guided step: pick the **main branch** (everything that exists today is filed under it; a preview shows the counts first), answer the two finance questions (2.4), answer the student question (2.5), confirm. The database does it in one transaction and records it in the audit log. It can be undone within 7 days if no second-branch document was issued (like the import's undo). After that, branch management cannot be turned off again.

### 2.3 What carries a branch
| Record | Branch | How it is set |
|---|---|---|
| Students | a **home branch** (and, in "multi-branch" centres, extra branches, 2.5) | chosen when adding/importing; changed only by a dated **Transfer** |
| Weekly slots, lessons | **yes**, exactly one | copied from the student; a lesson never changes branch by itself |
| Invoices (lesson, deposit, late fee, credit note) | **yes**, exactly one | the branch of the lessons billed / the deposit's / the invoice's / the credited invoice's |
| Payments, deposits, refunds, family credit | yes | the branch whose invoices they pay or relate to |
| Make-up credits | yes | branch of the missed lesson |
| Bank statement uploads | yes, when each branch has its own payment destination | picked by the uploader |
| Tutor pay adjustments and payments | yes | pay lines are tied to their lessons |
| Attendance, allocations, late fees | derived | follow their lesson / invoice |
| Households, guardians, terms, exams, materials | **no** | centre-wide (exams/materials follow their student) |
| Staff and tutors | a **scope** (all branches, or a ticked list), not a single branch | section 3 |

### 2.4 The two finance switches (set by the owner, centre-wide)

The first draft had one "combined or separate" switch. The owner asked for **two independent switches**:

- **Switch A, "Branches keep separate books"**. Default **YES**. YES = numbers, reports, payments, family credit and deposits are kept per branch. NO = one set of books for the centre.
- **Switch B, "Branches have separate payment destinations (bank / PayNow)"**. Default **NO** = one shared destination for the whole centre. YES = each branch has its own PayNow (and normally its own bank account).

This gives four combinations. **Every invoice belongs to exactly one branch in all four** (a single invoice mixing branches is not built, decision 5).

| | **1. Separate books, shared destination** (the default) | **2. Separate books, separate destinations** | **3. Combined books, shared destination** | **4. Combined books, separate destinations** |
|---|---|---|---|---|
| Typical centre | One company bank account, but each branch is run as its own business | Each branch has its own bank account and PayNow | Branches are just locations of one business | One business, but each location banks separately |
| Invoice numbers | One gap-free series **per branch**, with a branch prefix (main branch keeps today's numbers) | Same as 1 | One series for the centre, as today | Same as 3 |
| Credit notes | Series per branch | Same as 1 | One series | Same as 3 |
| PayNow on the invoice | The centre's one | The **invoice's branch's** PayNow | The centre's one | The invoice's branch's PayNow |
| Bank statement upload | **One upload** for the centre. Each matched line is filed under the branch of the invoice it pays; a line paying two branches is split automatically into two payments | **One upload per branch** (the uploader picks the branch). Only that branch's invoices are offered as matches | One upload; matches any invoice; branch is recorded for reports | One upload per branch account (for reconciliation); matches any invoice, that branch's first |
| Family pays one lump sum | Recorded once; a **split helper** makes one payment per branch | Must be recorded **per branch** (money landed in different accounts); a payment cannot be allocated to another branch's invoice | One payment, allocated freely | One payment, allocated freely |
| Family credit (overpayment) | One balance **per family per branch** | Same as 1 | One balance per family | Same as 3 |
| Deposits and refunds | Belong to the branch; refunded from it | Same as 1 | One pool, branch recorded | Same as 3 |
| Late fees | Follow the invoice's branch | Same | Same | Same |
| Make-up credits | Used only at the same branch | Same as 1 | Usable at any branch | Same as 3 |
| Tutor pay run | Per branch (one tutor, one line per branch) | Same as 1 | One run | One run |
| Tutors paid "after parent's payment is reconciled" | Checked against that branch's payment | Same as 1 | Checked against the pooled payment | Same as 3 |
| Home and reports | Per branch, plus a clearly labelled "All branches (not one account)" total for the owner | Same as 1 | One total with a "by branch" breakdown | Same as 3, plus a per-account view |
| Staff with a money permission | Work inside their branch(es) | Same as 1 | **Need "All branches"** (decision 6) | Same as 3 |
| Refund approval (four-eyes) | The approver must be in scope for that branch | Same as 1 | Any person with the permission | Same as 3 |
| **What is refused** | Paying an invoice from another branch's payment or credit; recording a payment with no branch; an allocation across branches (the database refuses) | All of 1, plus: a bank line for branch A matched to branch B's invoice ("belongs to B: upload it under B"); one upload for two branches | Money permission for a branch-limited person (refused at save) | All of 3, plus: an upload with no branch |

Why per-branch money must be a wall in 1 and 2: separate books means separate gap-free numbers, separate credit and separate reports. If a payment could settle another branch's invoice, the branches' books would no longer add up on their own.

**Switch B on its own** (any time, owner only): changes which PayNow new invoices show and how uploads are handled. An issued invoice keeps the payment details it was issued with (its own snapshot). Nothing issued is ever rewritten.

### 2.5 Students at two branches: a centre option
A new centre option decides how students may sit at branches. Both are built.

**Option "single" (default): one home branch plus a dated Transfer.**
- A student has one home branch.
- *Transfer to another branch from date D* moves the student's home branch from D. It **never merges or rewrites history**:
  - invoices, payments, deposit and family credit **stay with the old branch**, whatever their status;
  - lessons before D, and any lesson already marked or already on an issued invoice, stay with the old branch;
  - future lessons from D that are still unmarked and not yet invoiced move to the new branch;
  - weekly slots: each of the student's slots is moved (a copy starts at D under the new branch, the old one ends before D) or stopped, chosen in the Transfer preview;
  - **drafts**: any unissued invoice draft that contains lessons from D onwards is voided with a reason and rebuilt by the next invoice run (the same thing family merges do today). Issued invoices are never touched;
  - old unpaid invoices are still paid to the old branch (its PayNow, in switch-B centres).
- Moving **money** (credit or deposit) to the new branch is **never automatic**. It is an explicit, separate action by the **owner only**, with a written reason, audited: it writes a paired entry (minus at the old branch, plus at the new one). It never moves invoices or payments, and only credit and deposits.

**Option "multi": a student may be at several branches at once.**
- Data model: a small table `student_branches`: one row per period, per branch the student belongs to (from date, to date, which one is the home). In "single" the same table holds the history, with exactly one open row. In "multi" there can be several open rows.
- A weekly slot and each lesson **carry one branch**, which must be one of the student's branches on that date (the database checks).
- **Branch-limited staff** see the student (name, level, school, notes, exams, parent contact: it is the same child) if **any** of their branches is one of the student's branches. They see only the lessons, slots, invoices, deposits and credit of **their own** branches. The other branch's lessons and money are invisible, including counts and totals.
- Money is per branch exactly as in section 2.4. The student's deposit belongs to the branch where it was taken.
- Moving from "multi" back to "single" is refused while any student still has two open branches (the owner ends the extras first). "Single" to "multi" is allowed at any time.

### 2.6 A family with students at two branches
- One household, centre-wide. Contacts are shared.
- **One invoice per branch** each month (separate numbers in switch-A centres, one series otherwise).
- **A combined statement for the family**: one page, listing every branch's invoices and payments in sections, per-branch balances, and a grand total labelled as a sum (never as one balance in separate-books centres). Staff see only the sections for branches in their scope. It is a document for reading and printing; it is not an invoice.
- A single combined invoice is **not built now**. Because every lesson carries its branch, invoice lines could later be grouped by branch without changing any stored data; what would still need design is the number, the PayNow, the credit rules and tax-invoice wording.
- Paying: see the lump-sum row in the table above.

---

## 3. Branch-limited staff (and the owner's "all access")

### 3.1 The rule
- Every membership has a scope: **All branches** (default for every existing staff member and tutor, so nothing changes) or **only these branches** (one or several, ticked by the owner in *People*). A limited member must have at least one.
- The **owner** always has all access to everything and cannot be limited.
- Permissions (manage students, record payments…) stay as they are. Branch scope is a **second, independent key**: a person needs the ability **and** the branch.
- Who is "head office"? No new role: staff with **All branches** are the all-branch managers. A newly opened branch is automatically included for All-branches staff but not for a ticked list.

### 3.2 The owner's all-branches finance page
The owner has one **All branches** finance page: every branch's numbers side by side (invoiced, paid, outstanding, credit, deposits), a clearly labelled total, and a click on a branch opens that branch's normal Money screens. In switch-A "separate books" centres the total is labelled "All branches (not one account)". Staff with All branches and a money permission see the same page.

### 3.3 How the rule is enforced
The database enforces it, not just the screens: every staff function that lists, counts, reads or changes branch records applies the scope, and a person outside the scope gets the same "not found" as for a record that does not exist (so nothing can be probed). Two tests make this safe and are built first: a **guard test** (no function that touches a branch record can be forgotten) and a **leak test** (a person limited to branch A can call every screen's function and never see a name, count or amount from branch B). Details in the appendix.

### 3.4 What a limited staff member sees
| Screen | All-branch staff / owner | Branch-limited staff |
|---|---|---|
| Header | Branch switcher: All branches / each branch | One branch: just its name. Several: their branches + "All my branches" |
| Home | Chosen branch or all | Only their branches' numbers (money tiles also follow the money permission and finance mode) |
| Students, profiles | All, filter by branch | Students with at least one branch of theirs. Family contact is shown; other branches' lessons and money are not |
| Timetable, Calendar, Attendance, Make-ups, Requests | All, filter by branch | Only their branches; they cannot move a lesson to another branch |
| Money tabs | Whole centre or one branch | Only their branches, and only with the money permission (and, in combined-books centres, only with All branches) |
| Tutor pay | Whole centre or one branch | Only their branches' lessons, with the pay permission |
| People | Everyone | Tutors and staff at their branches; they cannot change anyone's scope (only the owner can) |
| Settings, Organisation, Import, Data export | Owner only, as today | Not available |
| **Audit log** | The owner, plus anyone the owner grants it to (3.6) | Never |

### 3.5 Tutors
Tutors still have **no table access**. They keep using only their own-lessons and own-pay functions. A tutor is **assigned to one or more branches** (same scope table) so the lesson shows its branch, the timetable can stop (or warn about) putting a tutor on a branch they are not assigned to (a centre option, default **strict**), and pay lines are labelled by branch. Tutors never see parents' fees, rates or amounts. Their own pay (existing rule) gains a branch label per line and a total across their branches (it is their own money).

### 3.6 The audit log as a permission (decision 14)
The owner can grant **"View the audit log"** to a staff member (for example someone on an IT team). Rules:
- Only staff with **All branches** scope may hold it: the audit log keeps whole-row copies of every branch's records, so a branch-limited person would see other branches' data. The database refuses to grant it to a limited member, and refuses to limit a member who holds it (the owner must remove it first).
- **Read-only**, with the same masking as today (free-text fields stay redacted), paged and rate-limited.
- **Never exportable**: no CSV, no print view, no copy button; the data export already excludes the audit log, and that stays.
- Every time someone opens the audit log, that opening is itself recorded (who, when).
- Tutors and parents can never hold it. The owner always can.

---

## 4. TutorDeck's own fee

Today: one fee per centre, S$100 + S$0.50 per billable student (a student counted once), billed by Stripe or by invoice. The competitor note: SchoolTracs charges about S$148 **per branch** at 400 students.

| Option | What a centre pays | Pros | Cons |
|---|---|---|---|
| **A. Per centre** (as today) | S$100 + S$0.50 per distinct student across all branches | No change for anyone; Stripe job untouched | A 5-branch centre pays the same base as a 1-branch one |
| B. Per branch | S$100 + S$0.50 per student, for each branch | Matches the market | Changes billing code; centres pay more the day they turn branches on |
| C. Hybrid | One base + an add-on per extra branch + S$0.50 per student | Fair | Needs a new Stripe price; the add-on is a number the owner must choose |

**DECIDED: A** now. One cheap addition so B or C stay possible: the monthly snapshot also records how many billable students each branch had. A student in several branches (multi option) is counted once for the fee. Stripe is not touched. Revisit when the first multi-branch centre signs up.

---

## 5. Migrating existing centres

| Situation | What happens |
|---|---|
| 0 or 1 branch | Nothing. The switch is not offered. No row is touched |
| 2+ labelled branches, switch OFF | Nothing changes. Branches stay decorative |
| Owner turns it on | Guided step with a **preview** of counts (students, slots, lessons, invoices, payments, deposits) filed under the main branch; one transaction; audited; undo within 7 days (refused if a second-branch document exists). The main branch **keeps today's invoice numbers** |
| Existing staff and tutors | Everyone is "All branches". The owner then limits people one by one |
| Adding a branch later | Empty. Existing students stay where they are |
| Putting existing students into the new branch | Bulk tool in *Students*: select (or paste, or filter by tutor/subject) → "Move to <branch> from <date>". The same Transfer rules as 2.5, with a preview |
| Closing a branch | Only with no active student and no open draft; it is archived, never deleted |

Rule for the database: while management is OFF, every new column may stay empty and nothing checks it. While ON, student, slot and lesson branch is required (checked by triggers and by the functions that create them, not by a table constraint, because solo tutors and unmanaged centres share the tables).

---

## 6. Import, export, demo data, packs, tests (summary)

- **Import** (owner-only, create-only): a "Branch" column; with none, the owner picks one branch for the whole file (the preview shows it). An unknown branch name is an error row, never auto-created.
- **Data export**: branch columns on the exported tables, new tables listed in the export catalogue.
- **DEV demo data** (DEV only): a 3-branch centre in each of the four finance combinations where practical, with limited staff, tutors at one and two branches, a family at two branches, distinctive amounts per branch so a leak is obvious; plus a centre with two labelled branches and management OFF to prove nothing changes. Never on LIVE.
- **LIVE packs**: new migrations go at the end of the chain; rebuild the packs after each. The trap is **replaced-function chains**: copy the **latest** version of every function replaced (list in the appendix).
- **Tests**: the whole existing suite stays unchanged and green with management OFF (the proof of "nothing changes"); one test per value of every new setting; the guard and leak tests; numbering, allocation and transfer tests. Per-bundle lists in the appendix.

---

## 7. Proposed build order (final)

Five small bundles, each safe to ship alone because the feature stays OFF until an owner turns it on for a centre.

| Bundle | Contents | Main risks |
|---|---|---|
| **BR-1 Foundation** | Master switch, branch code, main branch, scope table and helpers, student-branch history table, turn-on preview/backfill/undo, audit-log permission rule, settings and validation, **guard and leak test harness first** | Replaced-function chains; nothing may change when OFF |
| **BR-2 Teaching side** | Scope applied to all staff functions for students, Timetable, Attendance, Make-ups, family tools, tutors; dated Transfer (single mode, with draft voiding); tutor branches; branch holidays skip lessons; header switcher; audit-log screen | The function sweep (about 470 functions): a missed one leaks another branch's data |
| **BR-3 Money, separate books** | Branch on all money records; per-branch numbering with prefix; allocation walls; per-branch PayNow and statement uploads (switch B); split-payment helper; family combined statement; the owner's all-branches finance page; pay run per branch; owner-only money move after a transfer | Numbering migration; `centre_*` chains; statement matching |
| **BR-4 Combined books and the rest** | Switch A = combined; separate→combined change by the owner; combined→separate by TutorDeck support only; money-permission rule; import branch column; per-branch fee snapshot; LIVE pack rebuild and rehearsal | Pooling credit on the switch; keeping combined identical to today's money behaviour |
| **BR-5 Multi-branch students** | The "multi" option: several open branches per student, slot/lesson branch checks, visibility rule, per-branch deposits/credit, multi↔single rules | Visibility rules for shared students; fee counting |

---

## 8. Decisions: all DECIDED (owner, 2026-12-03)

| # | Decision | DECIDED |
|---|---|---|
| 1 | How a centre starts using branches | **An explicit "Branch management" switch the owner turns on.** Never automatic. |
| 2 | How strict "separate" is | **Two independent switches, set by the owner.** A: "Branches keep separate books" (default YES). B: "Branches have separate payment destinations" (default NO). Four combinations, section 2.4. |
| 3 | Invoice numbers when books are separate | **A prefix per branch; the main branch keeps today's numbers.** |
| 4 | Students at two branches | **A centre option, both built.** "Single": one home branch plus a dated Transfer. "Multi": a student at several branches at once. A transfer never merges or rewrites history; moving money is only an explicit owner action with a reason, audited (2.5). |
| 5 | A family with students at two branches | **One invoice per branch plus a combined statement for the family.** A single combined invoice is not built now (2.6). |
| 6 | Limited staff with money permissions when books are combined | **Require All branches.** The database refuses to save otherwise. (Reason: combined books pool payments and credit across branches, so "your branch's money" is not a clean cut.) |
| 7 | TutorDeck's fee | **Per centre (A)**; record per-branch student counts for later. |
| 8 | Staff scope choices | **All branches or a ticked list**; no new "branch manager" role. |
| 9 | Tutor at a branch they are not assigned to | **Strict by default**, with a centre option to only warn. |
| 10 | Parents' contact for limited staff when the family has students elsewhere | **Show the household contact**; other branches' students, lessons and money stay hidden. |
| 11 | Changing the finance switch after turn-on; the owner's access | **The owner has ALL access:** one all-branches finance page with a per-branch breakdown and a click-through into one branch (3.2). **Separate→combined: the owner, any time after turn-on** (dated the 1st of next month, no issued document changes). **Combined→separate: only through TutorDeck support** (see below). |
| 12 | Bank / PayNow per branch | **Switch B** (default NO = one shared destination), independent of switch A. |
| 13 | Branch holidays | **A branch holiday skips that branch's lessons** once lessons carry a branch. |
| 14 | Audit log | **A permission the owner can grant** (for example to an IT team member), **only to All-branches staff**, read-only, masked as today, **never exportable** (3.6). |
| 15 | Platform price for a branch | **Keep per-centre pricing** until the first multi-branch centre signs up. |

**Why combined→separate is only through TutorDeck support.** (1) *Gap-free numbers.* Combined books issue one gap-free series for the whole centre. Splitting back into one series per branch would mean giving already-issued numbers to branches and starting new gap-free series beside them. That is a judgement about which documents belong to which series, and an invoice number cannot be changed once issued. (2) *Pooled credit.* In combined books a family's overpayment and part-paid invoices sit in one pool with no branch; splitting them is a money decision (which branch owns the credit?), not a setting. So a TutorDeck platform admin does it as a written, previewed action with a reason, like the billing-start override, refused while drafts or part-paid invoices are open. Separate→combined has no such problem: each branch's counters stop, one counter continues from an opening number the owner picks, per-branch credit balances are summed (every merge is written to the audit log), and old documents keep their numbers and branch tag.

---

## 9. What NOT to build (final)

- A **single invoice that mixes branches** (lines could later carry a branch, 2.6).
- Moving money **automatically** on a transfer, moving **invoices or payments** between branches, or transferring a deposit between **families**. (An owner-only, audited move of credit or deposit between **branches** is built.)
- Combined→separate by the owner (support only); automatic switching of the finance mode.
- Branch-specific prices, rate cards, discounts or tutor pay rates (settings stay centre-wide; only the finance switches, student option and tutor assignment are branch-aware).
- Branch-specific copies of **every** setting (attendance rules, remarks, WhatsApp, GST, timezone). One centre, one set of rules.
- Separate legal entities, GST registrations or UENs per branch (switch B gives a branch its own PayNow only).
- Per-branch TutorDeck subscriptions or Stripe changes (fee option A).
- Region/area hierarchies, "branch groups", a branch manager role.
- A parent portal per branch or parent-facing branch choice.
- **Branch-filtered** audit log views (the audit log is for All-branches holders of the permission, never filtered by branch).
- Rooms assigned to lessons or room-clash checks.
- Branches for solo tutors.
- Retrofitting branch onto exams, materials, terms.

---

## 10. What I could not verify from the code

- The complete list of database functions (about 470 in the LIVE pack) that read or write a branch-carrying table. The guard test produces it; I did not read them all.
- Whether staff screens still read some tables directly through the API (this decides how many read policies need the branch rule). `org.js` reads `branches`, `rooms`, `terms`, `holidays`; the rest I did not inspect.
- Whether `centre_invoice_lines` needs its own branch column; how `centre_invoice_run_rows` and the draft builders group lessons (builders must group by family **and** branch).
- How PayNow details are rendered on invoices and how simple a per-branch payee is (today `payments.paynow.*` is a centre setting).
- The exact columns of the `tutor_pay_*` and `statement_*` tables (I saw their headers only).
- Which later migrations replaced `staff_*` and `centre_*` functions after the files I read.
- Whether `lessons.session_id` (a class) can span branches.
- Whether the `view_audit_log` permission and an audit-log screen already exist as such (the first draft assumed so); if not, BR-1/BR-2 add them.
- Whether lesson generation from slots runs in the database or only in the browser (Ledger/Calendar JS). If only in the browser, the JS must set the branch and a database trigger must fill and check it as a safety net.
- Future-dated transfers: whether a daily job is needed to refresh the cached home branch, or whether resolving "branch on date" through a function everywhere is enough (the appendix assumes the function and a lazy refresh; the cron limit is two jobs on the Hobby plan).
- Cost and timing of the turn-on backfill on a large LIVE centre.
- No real database (DEV or LIVE) was looked at.

---

# Appendix: Build briefs (technical)

Common to all bundles. All new migrations go **after the latest link of the chain at build time** (today `b13_fix`), each with a `_down` that drops only what it created. Names below are proposals. Every bundle: feature OFF by default; with `branches.managed = off` every existing test and every function result must be unchanged. After any new `db/migration_*.sql`: rebuild the LIVE pack (`tools/build-live-pack.py`; `tests/live-pack.test.js`), the DEV pack, `tests/sql/run.sh` stages, `org_export_catalog()` and `assets/js/org-export-core.js` for any new table with an `org_id`. No UPDATE or DELETE without WHERE in any migration function (`tests/migrations-safeupdate.test.js`). Tutors keep no table access. Money stays integer cents.

**Replaced-function chains: always copy the LATEST version:** `org_validate_settings(jsonb)` (latest: `leave_centre`), wrapper `org_validate_settings(uuid, jsonb)` (latest: `tutor_own_pay`; re-check), `org_invite` (`leave_centre`), `org_export_catalog()` (`family_tools`, or any newer), `family_stale_drafts/family_card/family_impacts/family_list/family_get/family_merge_preview/wa_*/stmt_queue/tutor_my_requests/staff_schedule_requests/tutor_slot_change_do/tutor_slot_stop_do` (`b13_fix`), `centre_invoice_run_rows` (latest of `tutor_own_lessons` → `makeup_credits` and anything newer), `tutor_my_lessons` and the `tutor_my_pay*` set (their latest files). The guard test (below) produces the rest.

## Settings to add (all bundles), in `assets/js/org-settings.js` and `org_validate_settings`
| Key | Values | Default | Notes |
|---|---|---|---|
| `branches.managed` | off / on | off | Changed only through `branches_turn_on` / undo. A direct save of this key is refused. Turning on needs ≥2 active branches |
| `branches.books` | separate / combined | separate | Switch A. `combined` marked `soonOptions` until BR-4. Change only through `branches_set_books` (BR-4); direct save refused |
| `branches.payment_destinations` | shared / per_branch | shared | Switch B. `per_branch` marked `soonOptions` until BR-3 |
| `branches.student_branches` | single / multi | single | `multi` marked `soonOptions` until BR-5. multi→single refused while any student has 2+ open branches |
| `branches.tutor_assignment` | strict / warn | strict | BR-2 |

The wrapper `org_validate_settings(uuid, jsonb)` (it knows the organisation and the settings in force) enforces the changes-over-time rules (managed cannot go back to off after 7 days; books only through the dedicated function; multi→single). Each value gets a SQL test and the enum-match check in `tests/org-settings.test.js`. Settings read as of today, like every process rule. Wizard: one "Branches" section, items `soon` until built, changeable only via the guided functions.

## Guard and leak tests: written FIRST (in BR-1), before any scoped function lands
1. `tests/branches-guard.test.js` (static, Node): scans the newest version of every function in `db/migration_*.sql` and `db/baseline_2026-11.sql` for references to branch-carrying tables (the list lives in one file, `tests/branch-tables.json`: `students, recurring_slots, lessons, centre_invoices, centre_invoice_lines, centre_payments, centre_payment_allocations, centre_deposits, centre_deposit_ledger, centre_refunds, centre_family_credit, centre_late_fees, makeup_credits, statement_*, tutor_pay_*`, extended per bundle). Every function found must be on `tests/branch-scope-list.json` as `scoped` (applies `org_branch_scope`) or `centre_wide` (with a one-line reason, e.g. the platform fee job). Fails on any unlisted function. In BR-1 the lists start with the current functions as `centre_wide: pending`, and each later bundle moves them to `scoped`; a `pending` entry fails the build of the bundle that owns it.
2. `tests/sql/branches_guard_test.sql`: for each `scoped` function, a call with a limited member of an empty scope returns empty / NOT_FOUND, never an error that reveals existence.
3. `tests/sql/branches_leak_test.sql`: fixture centre with branches A and B holding distinctive names/amounts/ids (use the DEV demo style); member limited to A calls every `scoped` staff function listed with representative arguments; the test serialises each result and fails if any B name, id, count or amount appears (counts and totals included, Home included). Run per finance combination from BR-3.
4. `tests/sql/branches_off_test.sql`: a centre with 2+ labelled branches and `managed = off`; snapshot of the outputs of the staff functions before and after each bundle's migration must be byte-equal.

## BR-1: Foundation. Migration `branches_foundation`
**Objects**
- `branches`: add `code text` (2–5 chars, unique per org, required when managed), `archived_at timestamptz`, `is_main boolean` (partial unique index: at most one main per org).
- `memberships`: add `all_branches boolean not null default true`.
- `membership_branches (membership_id, branch_id, org_id, primary key (membership_id, branch_id))`; trigger: a limited member has ≥1 row; org_id match (`org_row_guard` pattern); branch cannot be archived while referenced by an active member. No browser policy (functions only).
- `student_branches (id, org_id, student_id, branch_id, from_date, to_date null, is_home boolean, reason, created_by, created_at)`; constraints: no overlapping open rows for the same student/branch; exactly one `is_home` open row per student; in `single` exactly one open row (checked by trigger reading the setting). Append-only except closing `to_date` (via functions).
- Nullable `branch_id` (FK to `branches`) on `students`, `recurring_slots`, `lessons` (cached "current home" for students). Triggers `branch_guard_*`: no-op when not managed; when managed, fill from student/slot and refuse a mismatch or an empty branch. Resolve "branch on a date" through `student_branch_on(student, date)`.
- Helpers (STABLE, SECURITY DEFINER, pinned search_path, no anon grant): `org_branches_managed(org)`, `org_branch_scope(org) returns uuid[]` (null = all), `org_branch_ok(org, branch)`, `org_can_in(org, perm, branch)`. `org_can` is NOT changed.
- Functions: `branches_turn_on_preview(org, main_branch)` (counts), `branches_turn_on(org, main_branch, books, destinations, student_mode, ack jsonb)` (owner only; one transaction; backfill `branch_id` on students/slots/lessons and one open `student_branches` row each; audit), `branches_turn_on_undo(org)` (≤7 days, refused if any non-main branch has a record), `branch_set_code`, `branch_archive`, `member_set_branches(membership, all_branches, branch_ids)` (owner only), `audit_view_gate(org)` (permission `view_audit_log`: refused for a limited member; `member_set_branches` refuses to limit a holder; opening the log appends a `audit_view_log` row, append-only; no export function exists).
- Replaced: `org_validate_settings(jsonb)` and the uuid wrapper (new keys and change rules), `org_invite` (accepts scope), `org_export_catalog()` (+ `membership_branches`, `student_branches`, `audit_view_log` excluded with a reason).
- JS: `org-settings.js` entries; `org.js` Branches tab (code field, turn-on wizard with the preview and the three questions); People scope picker (owner only); `assets/js/org-export-core.js`.

**Tests that must exist first:** the four in the section above (harness, lists mostly `pending`). **Then:** turn-on refuses with <2 branches; preview equals backfill counts; undo works within 7 days and refuses afterwards or with a second-branch record; scope table rules (≥1 branch, org match, archived branch); `audit_view_gate` rules and the "opening is logged" row; each value of the five settings; settings change rules (managed, books, multi→single); `student_branch_on`; `branches_off_test` green; whole existing suite green; bundle chain test (`tests/sql/branches_chain_test.sql`) proving no rule or export entry from the replaced functions is lost.

## BR-2: Teaching side. Migration `branches_teaching`
**Objects**
- Replaces **every** function the guard list marks as teaching-side: the `staff_students*`, `staff_home` (teaching counts), `staff_timetable`, `staff_slots`, `staff_attendance`, `staff_reassign`, `staff_schedule_requests`, `family_*`, `tutor_my_requests`, `tutor_slot_*`, make-up and request functions, the tutors list. Each applies `org_branch_scope` in its body, writes check the touched row's branch, refusals are NOT_FOUND.
- Read policies on `students`, `recurring_slots`, `lessons`: add `and org_branch_ok(org_id, branch_id)` (rows with no branch stay visible while unmanaged).
- Transfer: `student_transfer_preview(student, to_branch, from_date)` (lists slots, unmarked future lessons, drafts to void, unpaid invoices that stay), `student_transfer(student, to_branch, from_date, slot_plan jsonb, reason)`, `student_transfer_bulk(students[], to_branch, from_date, reason)`. Rules exactly as 2.5: never touches issued money documents; marked/invoiced lessons stay; future unmarked lessons from D re-tagged; slots copied/stopped; drafts containing lessons from D voided with a reason (reuse the `family_stale_drafts` mechanism); closes the old `student_branches` row at D-1 and opens the new; audit. In `multi` mode (BR-5) transfer ends one membership and adds another.
- Tutors: tutor scope via `membership_branches`; `tutor_my_lessons` gains `branch_name` (non-money column, re-check the money test); `branches.tutor_assignment` enforced when assigning `taught_by` (strict: refuse; warn: allowed, flagged).
- Branch holidays: `holidays.branch_id` now skips lessons of that branch (null = all); applied in lesson generation, wherever it runs (see section 10); trigger safety net if generation is client-side.
- Audit log screen for holders of `view_audit_log` (reads through `audit_view_gate`).
- JS: header branch switcher (per-user `TL.store` key `branch`, never raw localStorage), Students/Timetable/Calendar/Attendance filters, Transfer dialog (preview first), bulk "Move to branch" tool, tutor assignment. 390 px layouts.

**Tests that must exist first:** guard + leak tests with the teaching functions moved from `pending` to `scoped`. **Then:** transfer tests per rule (history untouched, issued invoices untouched, drafts voided with reason, unmarked future lessons re-tagged, unpaid invoice stays with old branch, slots copy/stop, bulk equals single), multi-day dates (past, today, future date), `strict`/`warn` assignment, holiday skipping per branch and for all, limited-staff screens per function, tutor money columns test still passes, `branches_off_test` green, browser check `node tests/...` for the switcher and Transfer dialog.

## BR-3: Money, separate books. Migration `branches_money`
**Objects**
- `branch_id` on `centre_invoices`, `centre_payments`, `centre_deposits` (+ ledger), `centre_refunds`, `centre_family_credit`, `makeup_credits`, `statement_batches` (and the `statement_*` tables NOT VERIFIED), `tutor_pay_adjustments`, `tutor_pay_payments`; branch derived for lines, allocations, late fees. `org_counters` key becomes `(org_id, series, branch_id)` with `coalesce` unique index; the existing row becomes the main branch's counter; `centre_set_opening_number` per branch; number trigger takes the invoice's branch; prefix from `branches.code` printed on the document (the number stays integer; the prefix is presentation).
- `org_branch_payees (branch_id, org_id, paynow_type, paynow_id, display_name, bank_label)` for switch B; invoice issue snapshots the payee onto the invoice; settings `payments.paynow.*` stay the shared destination. Owner-only editing.
- Triggers: `centre_alloc_branch_guard` (allocation, credit use, refund, credit-undo must stay inside one branch when `books = separate`); payment requires a branch when managed.
- Functions: `centre_payment_split(payment_total, household, plan jsonb)` (the helper: one payment row per branch, same reference), `centre_family_statement(household, as_of)` (sections per branch, per-branch balances, a labelled sum; scope-filtered), `centre_finance_by_branch(org, from, to)` (the owner's all-branches page; invoiced/paid/outstanding/credit/deposits per branch), `branch_money_move_preview(student/household, from_branch, to_branch, kind)` and `branch_money_move(…, reason)` (owner only, credit and deposit only, paired append-only rows, audited, refused when `books = combined` except a deposit relabel), `stmt_queue` (b13 version) made branch-aware per switch B (one upload splitting by invoice branch, or one upload per branch refusing cross-branch matches), pay run per branch, `tutor_*` payout gate against that branch's payments, Home money tiles per branch.
- Replaced (latest versions): `centre_invoice_run_rows` (group by family **and** branch), the `centre_*` invoice/payment/deposit/refund/late-fee/credit-undo functions the guard list names, `org_export_catalog()`.
- JS: Money tabs with branch switcher, "All branches" finance page with click-through, family statement page/print, split-payment dialog, Statements per branch picker, People/branch PayNow form. Settings values `books = combined` stay `soonOptions`.

**Tests that must exist first:** guard + leak test with money functions `scoped`, run for both switch-B values. **Then:** per-branch numbering (main continues, others start at 1, gap-free under concurrency, opening numbers per branch, credit notes), allocation across branches refused (invoice, credit, refund), split helper totals, statement matching for combos 1 and 2 (split automatically; cross-branch refused), PayNow snapshot on invoice (switch B on/off), family two-branch month (two invoices, statement sections, labelled sum), credit per branch, deposit/refund per branch with four-eyes scope, money-move preview equals result and is owner-only and audited, pay run per branch and payout gate, Home numbers per branch, the existing money tests unchanged with management OFF, `gst-vectors` untouched.

## BR-4: Combined books and the rest. Migration `branches_combined`
**Objects**
- `books = combined` behaviour: one counter (`branch_id` null), allocations across branches allowed (rows still record the branch), pooled credit, make-up credits usable across branches, refund approval centre-wide, one pay run.
- `branches_set_books(org, 'combined', effective_first_of_month, opening_number, reason)` (owner; refused with open drafts or if the effective month is already billed; merges per-branch credit balances into one pooled balance with an audit entry per household; stops the branch counters; old documents untouched). `platform_branches_set_books_separate(org, reason, plan jsonb)` (**platform admin only**, previewed, refused with open drafts or part-paid invoices; design only here; follows `org_set_billing_start`).
- Trigger rule: with `books = combined`, a money permission (`record_payments`, `issue_invoices`, `view_revenue`, `run_tutor_pay`, refund permissions, statement matching) on a **limited** member is refused at save, and limiting a member who holds one is refused (message tells the owner to give All branches).
- `platform_fee_snapshot_branches` (or JSON column): per-branch billable student counts; the fee itself still per centre (a student in several branches counted once). `billable = false` rules unchanged.
- Import: Branch column mapping, whole-file branch choice, unknown branch = error row (replace the import functions with their latest versions). `centre_finance_by_branch` combined handling.
- LIVE pack rebuild (`tools/build-live-pack.py`, `tools/live-pack-expect.json`), DEV pack, rehearsal (`tests/sql/live_rehearsal.sh`), owner test list, tutor/owner guides.

**Tests that must exist first:** the combined-mode counterpart of the leak test (money permission rule). **Then:** combined numbering one series; combined equals today's money results (run the existing money tests against a managed combined centre with one branch's data and compare); separate→combined (numbers continue, credit summed, audit entries, drafts refusal, effective date, issued docs untouched); combined→separate refused for the owner, allowed for the platform admin function on a clean fixture; money permission refusals; import branch column; fee snapshot per branch while fee unchanged; export catalogue; LIVE pack contents/undo/rehearsal.

## BR-5: Multi-branch students. Migration `branches_multi`
**Objects**
- Behaviour of `branches.student_branches = multi` on `student_branches` (several open rows). Functions: `student_branch_add(student, branch, from_date, make_home bool, reason)`, `student_branch_end(student, branch, to_date, reason)` (refuses while that branch has future unmarked slots unless the plan stops them), `student_set_home(student, branch)`.
- Checks: slot and lesson `branch_id` must be among the student's open branches on that date (trigger); a student's invoice drafts group by (family, branch) already (BR-3).
- Visibility: students list/profile/search functions return a student to a limited member when **any** of their branches overlaps, and then return only that member's branches' lessons, slots, invoices, deposits, credit; counts and totals follow; leak test extended.
- Deposits and credit per branch as BR-3; fee counts the student once; `student_transfer` in multi mode ends one membership and starts another (history untouched).
- Setting switch rules: multi→single refused with 2+ open branches; single→multi any time.

**Tests that must exist first:** extend the leak fixture with a student at A and B, a member limited to A, a member limited to B, and an All-branches member. **Then:** limited-A sees only A's lessons/money for the shared student and never B's counts; slot/lesson branch check; add/end branch rules; fee counted once; transfer in multi mode; multi→single refusal; single mode unchanged.

---

## ORCHESTRATOR SUMMARY (BR0b)

- **Branch:** `claude/br0-design`. **File:** `docs/orchestrator/BRANCHES-DESIGN.md` (updated to FINAL; no code, SQL, PR, DEV or LIVE touched).
- **Folded in:** all 15 decisions marked DECIDED (section 8); two independent finance switches with all four combinations and what each changes or refuses (2.4); single-home-branch + dated Transfer and multi-branch students as a centre option with a `student_branches` table, lesson/slot branch rule, limited-staff visibility, draft handling and owner-only audited money move (2.5); one invoice per branch plus a combined family statement (2.6); the owner's all-branches finance page and the separate→combined / combined→separate (support only) rules with reasons (3.2, section 8); the audit log as an owner-granted, All-branches-only, read-only, never-exportable permission (3.6); section 9 and the build order rewritten (five bundles, BR-5 added for multi-branch students); build briefs appendix for BR-1 to BR-5.
- **Owner follow-ups worth a quick answer before BR-1 starts:** (1) name the two switches and the student option in the wizard as written in section 2.4/2.5; (2) confirm that in combined-books centres staff with money permissions must have All branches (decision 6a, applied here); (3) confirm future-dated transfers are allowed (the design assumes yes).
- **Not verified:** see section 10 (notably the full list of functions touching branch records, per-branch PayNow rendering, whether lesson generation runs in the browser, whether a `view_audit_log` screen exists).
- **Next:** orchestrator to open BR-1 with its brief. The guard and leak test harness is the first thing BR-1 must build.
