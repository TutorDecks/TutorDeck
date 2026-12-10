# TutorDeck pitch: a 10-minute click-by-click demo

For a centre owner who runs a tuition centre today on spreadsheets, WhatsApp and bank transfers. The story is **one month in the life of Bright Path Learning Centre**: the owner has set it up the way *they* run it, a tutor marks attendance on a phone, the centre issues invoices, a parent pays, the payment is reconciled, the tutor is paid, and the owner sees the month.

Everything is dummy data on the **test version** (the grey "Test version · dummy data only" tab stays on; point at it in the first minute, it is a feature: "this is a safe copy, your real data never goes here"). Nothing is sent to anyone: WhatsApp is in test mode.

## 0. Before you start (5 minutes, the morning of)
1. **Re-run the seed** so every date is current: `docs/orchestrator/dev-apply-pack-pitch.md` (paste `dev-apply-pack-pitch.sql` in the DEV SQL editor; the last line must say `SEED PITCH | OK`). A demo changes the data (issues, pays); the next run puts it back.
2. Open the **dev (staging) address** of TutorDeck, not production. Pages have clean addresses with no `.html`: `/centre`, `/tutor`, `/centre-money` …
3. Two browser windows, **one signed in as `bp.owner@example.test`** (laptop, full width), **one as a tutor on your phone** (or a window narrowed to phone width, 390 px). A normal and a private window keep two logins apart.
4. Don't change *billing* settings on stage: after a centre has launched they start on the 1st of next month.
5. Show WhatsApp in the daytime: messages are held 21:00 to 08:00 (quiet hours).

### Logins (password `Demo-Pass-2026` for all)
| Login | Who | Use it for |
|---|---|---|
| `bp.owner@example.test` | the centre owner | acts 1, 4, 7 (money, settings, the month) |
| `bp.admin@example.test` | office staff (every staff permission) | acts 3, 4, 5 (charges, issue, record a payment); show that staff and the owner see the same money |
| `bp.tutor1@example.test` … `bp.tutor5@example.test` | the five tutors (Priscilla Wan, Daniel Koh, Aisha Rahman, Jeremy Tay, Sharon Ow) | acts 2 and 6 (phone). If one has nothing left to mark in the last 3 days, use another |

Numbers in the seed move a little with the date; the shape is always the same: about 58 students in 25 families, 5 tutors, 8 weeks of lessons, two months of invoices (most paid, 2 overdue, 1 part-paid, 5 drafts waiting), 2 cancellations with the charge pending, 3 trial lessons, a few make-up credits, one tutor still to be paid.

---

## Act 1 · The owner's way of running the centre (1½ min)
*Message: "the centre decides, we build it": nothing is hard-coded to someone else's process.*
1. Sign in as **`bp.owner@example.test`**. You land on **Centre home** (`/centre?id=<centre>`): tiles with **counts only** (lessons today, marked, still to mark, past lessons not marked, lessons with no tutor in the next 14 days, charges to confirm, active students, trial lessons this month). No money on this screen. Menu: **Home · Timetable · Students · Attendance · Money · People**.
2. **More › Centre settings** (`/org?id=<centre>`). Open two or three settings and read them aloud, don't change them:
   - *Lessons*: who marks attendance (here: the tutor), how many days they have to mark it (14), who types the charge for an absence (office staff), whether tutors see parents' phone numbers (no).
   - *Billing*: deposit S$60 with the first invoice; late fee S$10 after 7 days; invoices reviewed before they go out.
   - *Tutor pay*: tutors are paid **only after the parent's payment is received and reconciled**.
3. Say: "Every option here is something two centres would reasonably do differently. If it isn't built yet it says *soon* in the wizard, so it never promises something that does nothing."
4. *(Optional, if the "fresh" demo centre is on DEV: `fresh.owner@example.test`.)* A brand-new centre is still in **setup**: show the 10-step wizard (profile, billing, invoicing, payments, lessons, tutor pay, **Import data**, review). Bright Path is the same centre after launch.

## Act 2 · The tutor marks attendance on the phone (2 min)
*Message: tutors do one thing, in seconds, and never see money.*
1. On the phone, sign in as **`bp.tutor1@example.test`**. The menu has two items only: **My lessons** and **Schedule** (a tutor has no access to the centre's tables).
2. **My lessons** (`/tutor`): today and the last days. The last 3 days are **left unmarked** on purpose. Open one from yesterday.
3. Tap **Attended**, type a remark ("Revised fractions"), save. The badge turns green. Open another and show **Absent** (a tutor may also be allowed **Cancelled in time / Late cancellation** if the centre chose that; here the office does it).
4. Point out what is **not** on the screen: no price, no fee, no invoice, no what-parents-paid. A tutor sees parents' contact only if the centre switched that on.
5. Open **Your pay** (`/my-pay`) if it is in the menu: the tutor's **own** earnings as an estimate; lessons waiting for the parent's payment show as *pending*, with no amount and no reason.
6. Tell them what the system does for you: the lesson becomes **done**; the day, the marker and the time are stamped; nobody can overwrite someone else's mark; nobody can mark before the lesson's day.

## Act 3 · The office handles the exceptions (1½ min)
1. Back on the laptop, sign in as **`bp.admin@example.test`** (or stay as the owner). **Attendance** (`/centre-attendance?id=<centre>`).
2. **Charges** tab: **two cancellations are waiting for a charge** (a family said the child was unwell). Open one, type the amount (S$0 or half the lesson) and save. Say: "Until someone decides, that family's next invoice waits. Nothing is billed by accident."
3. **Make-ups** tab: families owed a make-up lesson. Each missed lesson that the centre's rule credits (here: cancelled in time) earned **one credit**; one is already **booked** as a make-up lesson. A make-up uses the credit and is not billed twice.
4. **Lessons** tab: attended, absences with the charge, **3 trial lessons** (flagged; never billed).

## Act 4 · The centre issues the invoices (2 min)
*Message: one invoice per family, in a few clicks, numbered with no gaps.*
1. **Money** (`/centre-money?id=<centre>`), tab **Invoice run**. Use the arrows to go to **last month**: **5 families' invoices are waiting as drafts**, ready to review. (This month shows what has been marked so far; families with a pending charge wait.)
2. Open one: lines per child (siblings on **one family invoice**), the deposit invoice for a new student, GST handling, the total. Press **Approve and issue**: it gets its number (**BPL-…**) now and can never be edited again; mistakes are fixed with a credit note. Or **issue all** the drafts at once.
3. Tab **Invoices & payments**: two months of invoices with their state: **paid, part-paid, issued, overdue**. Open an issued one. **Copy link**, **Send on WhatsApp** (test mode: it only writes to the log), **Email invoice**.
4. **Copy link** and open it on the phone: the family's page (`/pay?t=…`): the centre's name, the lines, what is owed and a **PayNow QR with the invoice number as the reference**. No sign-in for the parent.

## Act 5 · A parent pays and the payment is reconciled (1½ min)
*Message: you see at once who has paid. (Be straight: parents pay in their own banking app today.)*
1. Say: "The parent scans the PayNow QR in their bank app. (Paying inside the invoice page by card or PayNow is **not built yet**.)"
2. Sign in as **`bp.admin@example.test`**. **Money › Invoices & payments**, open an **issued, unpaid** invoice, **Record payment** (PayNow, today, the bank reference). The invoice turns **paid**; the family's balance is cleared. An overpayment becomes **family credit**; a part payment stays visible as part-paid.
3. **Or reconcile from the bank statement**: **Money › Statements › Upload a statement** (a CSV from your bank), map the columns once, and TutorDeck suggests which invoice each credit pays; **Confirm this payment** (or **Undo this match**). Be honest: matching works with **your own column mapping**; ready-made DBS / OCBC / UOB presets are marked *soon*.
4. **Late fees** tab: the two overdue families have a proposed fee; **Approve and add to the account** or **Waive this late fee** (a person decides, with a reason).

## Act 6 · The tutor is paid (1 min)
*Message: tutors are paid from money that has really arrived.*
1. Signed in as the owner: **More › Tutor pay** (`/centre-tutor-pay?id=<centre>`). **Pay list** for **last month**: four tutors show **paid**, one (**Sharon Ow**) still has an amount to pay; each shows lessons and minutes, and what is **held** because the parent hasn't paid (or the invoice isn't issued yet).
2. Say: "The centre chose *pay after the parent's payment is reconciled*. Lessons of families who haven't paid roll into the next month, shown as pending. Pick the other option in Settings and tutors are paid as soon as the lesson is taught."
3. Press **Record payment** for Sharon (PayNow or bank, today, a pay-run reference). Rates (per hour, per lesson, per student, fixed monthly or a percentage) are under **Rates**; **Lessons taught** is the report for your accountant. A bank-file export for bulk payment is marked *soon*.
4. On the phone, sign in as that tutor (**`bp.tutor5@example.test`**) → **Your pay** (`/my-pay`): the month's total, marked as an estimate until the pay run is confirmed.

## Act 7 · The owner sees the month (1 min)
*Message: you can see at a glance what is done, what is owed and what needs a decision.*
1. Signed in as the owner: **Centre home**: the tiles now read "charges to confirm" and "lessons still to mark" (the ones left for the demo), "active students" and "trial lessons this month".
2. **Money › Invoices & payments**: the month's invoices by state (**paid · part-paid · issued · overdue**); open the overdue one to show the family's balance and the proposed **late fee**. **Deposits** (held, refund asked, refunded), **Refunds**, **Late fees** are one tab each.
3. **More › Tutor pay**: the totals for the month: due, paid, still to pay, held until parents pay.
4. **Centre settings › Audit log**: who did what and when (every mark, charge, invoice and payment). Then **Centre settings › Data export** (owner only): everything the centre holds as a ZIP of CSV files with a data dictionary. "Your data is yours; you can leave with it."
5. *(Be straight: there is no revenue chart screen to show today. The month is read from the lists and totals above.)*

---

## The five questions you will be asked (plain answers from what the product does today)

**1. "What does it cost?"**
Per month: **S$100 + S$0.50 for each billable student** (billable students = last month's active students, rounded to the nearest 10; trials and cancelled-in-time lessons don't make a student "active"). Example: 58 students → billable 60 → S$130 a month. **This price is under review, so don't commit beyond "about this"**; managed centres are billed by invoice (PayNow). The solo-tutor plan is separate. We don't hold your money: families pay **you**.
*(Note for the team: the brief said S$0.40; the product's current default is S$0.50, `db/migration_fee_050.sql`. Use whatever the owners confirm.)*

**2. "We do some things differently: who marks attendance, how we charge absences, deposits, who sees parents' numbers."**
That is the design: those are **settings** each centre chooses (tutor or office marks, how many days to mark, who types the charge for an absence, whether tutors may cancel, deposit rules and refunds, late fees, who is paid when, whether tutors see their own pay). What stays fixed is **integrity**, not process: nobody marks a lesson before its day, nobody overwrites another person's mark, tutors never see prices or invoices and have no access to the tables, issued invoices never change (credit notes), and every change is in an audit log. If an option isn't built it says *soon*. *Not built yet:* **remarks sent to parents** and missed-remarks email reminders (marked *soon*).

**3. "Our students are in spreadsheets. Moving is painful. And is the data safe?"**
**Import** is built (owner-only; it only creates, and can be undone for 7 days). The owner can **export everything** to a ZIP at any time. Each centre's data is separated by row-level security in the database, tutors reach only their own lessons through two narrow functions, and sign-in is by email or Google. We keep nightly encrypted backups. *Be careful:* don't promise certifications or an external security audit that we don't have; say what the product does, and offer to answer in writing.

**4. "Can parents pay online by card, and will the bank payments match automatically?"**
**Not yet.** Today a parent gets a secure link with the centre's **PayNow QR** (the invoice number is the reference) and pays in their bank app. The centre then **records the payment**, or **uploads a bank statement CSV** and confirms the suggested matches (works with a column mapping you set once; ready-made DBS / OCBC / UOB presets are *soon*). **Parent payments inside TutorDeck (HitPay: PayNow and cards) are planned, not built.** Don't promise a date.

**5. "Can it WhatsApp parents about lessons and invoices?"**
Yes, **through the centre's own WhatsApp Business account** (Meta's official API): lesson reminders, invoices with the secure link, overdue reminders, receipts, cancellation notices and a staff alert, only to parents who said yes, only with Meta-approved templates, with quiet hours and daily caps. **It needs the centre's own Meta Business account, a registered number and six approved templates** (about an hour of set-up plus Meta's approval time; the guide is `docs/orchestrator/WHATSAPP-CENTRE-SETUP.md`). We never send from a shared number. Without that, every other feature works; invoices can still be shared by link. In this demo it runs in **test mode**: nothing leaves the system.

## What is NOT built yet (say so before they ask)
- Parents paying inside TutorDeck (**HitPay** PayNow / cards). Today: PayNow QR on the invoice page, payment recorded by the centre or matched from a bank statement CSV.
- Bank statement **presets** for DBS / OCBC / UOB (matching works with your own column mapping).
- **Remarks sent to parents** and missed-remarks reminders by email.
- WhatsApp **needs the centre's own Meta account** and approved templates (nothing is sent from a TutorDeck number).
- Bank **bulk-payment file** for tutor pay (today a list and a CSV for manual transfers).
- Self-serve **online sign-up and card payment of TutorDeck's own fee for centres** (managed centres are invoiced and pay by PayNow).
- The nightly job that expires old make-up credits (`api/credits-cron.js`) was left out of the hosting schedule (the free Vercel plan allows two scheduled jobs). Credits can be earned, granted and booked as normal. Check with the team before promising automatic expiry.
