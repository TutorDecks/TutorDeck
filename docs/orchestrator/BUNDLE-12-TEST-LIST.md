# Bundle 12 test list (T58): WhatsApp, tutors edit their weekly slots, a tutor leaves a centre, family tools

**Where:** the `dev` preview (after bundle 12 is merged into `dev`), which uses the DEV database. **First:** paste `docs/orchestrator/dev-apply-pack-b12.sql` into the DEV SQL editor (needs B10-FIX's pack already there); the last result must say `OVERALL | OK - whatsapp, tutor_edit_slots, leave_centre and family_tools ...` with no MISSING line.
**Logins** (password `Demo-Pass-2026`, from `db/seed_dev_demo.sql`): `centre.owner@example.test` (owner of Demo Learning Centre), `centre.staff@example.test` (all staff permissions), `centre.frontdesk@example.test` (students only), `tutor.one@example.test`, `tutor.two@example.test` (centre tutors), `both.tutor@example.test` (solo + centre), `solo.tutor@example.test`.
Made-up numbers only. Nothing here may be tried on LIVE. Cache-buster is `?v=368`.

## 1. WhatsApp (centre's own account) — nothing real is sent: use the built-in fake provider
Preparation: on the Vercel **Preview** environment set `WHATSAPP_SECRET_KEY` (see "Owner steps" below) and, for these tests, `WHATSAPP_PROVIDER=fake` (every send goes to the fake provider) or tick **Test mode** in the centre's settings; optionally `WHATSAPP_TEST_ALLOW` with your own test number.

| # | Steps (login) | Expected |
|---|---|---|
| W1 | Owner: Money > WhatsApp. Type any two numeric ids (e.g. 1234567890, 9876543210), "Save the two ids". | Saved; webhook address shown. |
| W2 | Owner: paste any text as access token, app secret, verify token; save each. Reload. | Each shows only "Saved, ends ...1234"; Replace / Remove offered; no way to read it back. Staff (`centre.staff`) cannot see or change the secrets ("only the owner"). |
| W3 | Settings > Invoicing > WhatsApp (owner): switch WhatsApp on; switch on Lesson reminder; Save. Try quiet hours "25:00" and a daily cap of 0. | Saves with a good value; a bad time / cap is refused in plain words. Everything is OFF until you switch it on. |
| W4 | With the invoice message on but "shareable invoice link" off in Invoicing. | Refused: "WhatsApp invoice messages need the shareable invoice link switched on". |
| W5 | Money > WhatsApp > "Who has agreed to WhatsApp": tick one parent; untick; add a number-changing edit of that parent in Students. | Consent keeps who and when. Changing the parent's phone number clears the tick. A parent never ticked gets no message. |
| W6 | Create a lesson tomorrow for a student whose parent has consent; with Test mode on, press "Send now" (or wait for the daily job). | A row appears under **Messages** on Money > WhatsApp, then "sent" in the log with a fake message id and a masked number (+65 •••• 1234). Nothing leaves the server. |
| W7 | Templates: "Check templates with Meta" in test mode; then set one template to not approved. | Unapproved template: the message is **held**, not sent, and says why. |
| W8 | Cancel a lesson / issue an invoice / record a payment (staff). | The matching queued messages appear only for the messages that are switched on, and only for consented parents. Messages > "Cancel this message" removes a queued one; "Queue all unsent invoices?" queues the missing ones. |
| W9 | Quiet hours on (21:00-08:00), run at a time inside them. | Messages wait in the queue; none sent. Caps (daily / hourly) stop further sends; retries show at 15 min, 1 h, 6 h after a failure. |
| W10 | Webhook: a real STOP reply needs a Meta-signed POST to the webhook address (Money > WhatsApp > "Webhook address for Meta"). With the fake provider this is covered by `tests/whatsapp-api.test.js` (signature, STOP, delivery reports); a manual check needs Meta's own webhook tester. | A parent who replies STOP has consent cleared at once ("replied STOP this week" count on the page); delivery reports update the Send log. |
| W11 | Staff alert (with a number set): move a lesson as a tutor. | One alert message queued; it never contains money. |
| W12 | Data export (owner): Organisation > Data export. | The ZIP contains `whatsapp` queue / log / templates, guardians with consent columns; **no** secrets or connection ids. |

## 2. Tutors change or stop their own weekly slot (T6.5)
Preparation: owner > Settings > Tutors and lessons: "Tutors may change their own lessons" (`tutors_direct`) + switch on "weekly slots".

| # | Steps | Expected |
|---|---|---|
| S1 | Owner: look at the new notice settings: change notice 7, stop notice 14, "inside the notice": request. Try stop 3 with change 20; try 999. | Saved; stop shorter than change refused; 0-180 only. |
| S2 | `tutor.one` > Schedule > open a weekly slot > Change. | Sheet asks "Starting from" and says the notice in words; no price field anywhere. |
| S3 | Change day / time starting 10 days out. | Old slot stops that day, a new one starts; coming unmarked lessons move; past / marked / paid lessons untouched; staff see it in Tutor changes. |
| S4 | Same change starting in 3 days (inside the notice), inside_notice = request. | A request is sent; staff approve it in the request list and it is applied (notice rule skipped, everything else re-checked). Set inside_notice = refuse: refused with the earliest day. |
| S5 | Stop a slot from a day 20 days out. | Slot stops; coming lessons cancelled with no charge. Stopping 10 days out with stop notice 14: inside notice. |
| S6 | Try a colleague's slot, a group class, a student not assigned to you. | Refused / not found; nothing changes. |
| S7 | Move onto a holiday or onto a lesson you already teach. | Whole change refused, nothing half-done. |
| S8 | Settings: "May tutors contact parents" = off vs tap to contact; the older "tutors see parent contact" on/off. | Off + off: no number. Old switch on: number as before. tap_to_contact: number plus WhatsApp and Call buttons, **only** on your own lesson of a student assigned to you. |

## 3. A tutor leaves a centre (T24c.5)
| # | Steps | Expected |
|---|---|---|
| L1 | Owner: Centre settings > Tutors and lessons: notice days 14; pay-unsettled rule `block`. | Saved (0-365 days; warn / block). |
| L2 | Owner: People > `tutor.two` > End membership; last day 5 days from now. | Dialog lists pay owed / held; shorter-than-14-days notice needs a typed reason; with `block` and owed pay it refuses until settled; with `warn` needs the tick "I know". |
| L3 | Confirm with a valid last day (after the notice). | People shows "Leaves on <date>"; that tutor's lessons after the day become unassigned (nothing deleted or cancelled, money unchanged) and show under "Needs a tutor" on the Timetable; tutor still works until the last day. |
| L4 | `tutor.two` Settings > "Ask to leave" with a last day. | Owner sees "Asked to leave on ..." and can confirm with a day or decline. A tutor cannot end their own membership. |
| L5 | After the last day (set the last day = yesterday in the SQL editor is NOT allowed: wait for midnight, or run the flip with staff action on a test centre). | The membership becomes ended; tutor no longer sees the centre or My lessons; Settings shows "Pay at a centre you left" (`/past-pay`, own pay only, read-only). |
| L6 | Owner invites the same email again. | The SAME membership returns active (no duplicate). |
| L7 | `both.tutor` leaves the centre. | Their solo account and own students are untouched; only the centre drops out of the switcher. |

## 4. Family tools (Students)
| # | Steps (login `centre.staff` or owner; `centre.frontdesk` has manage-students) | Expected |
|---|---|---|
| F1 | Students > Families button; open a family. | Family card: students, guardians, credit, unpaid invoices. |
| F2 | Student sheet > family chip > Move to another family; pick a family. | Only the student's family changes; issued invoices / payments keep the old family; the two families' draft invoices are voided with "Family changed: run the invoice run again". |
| F3 | Two families sharing a parent's phone: "Possibly the same family", "Review and merge" / "Not the same". | Last three digits only shown; nothing merged automatically; "Not the same" hides the hint. |
| F4 | Merge two families (reason required). | Confirmation lists students, guardians with billing-contact flags, credit, deposits, unpaid invoices, drafts; credit moves with two ledger rows; absorbed family kept (marked merged). |
| F5 | Split a family; then split a merge back (only while nothing was invoiced or paid since). | New family created; split-back refused after money activity, with the reason. |
| F6 | Move family credit (needs owner or record_payments). | Staff without it refused. Two ledger rows (`family_transfer`). |
| F7 | `centre.frontdesk` / tutors / parents / a solo tutor. | Front desk can use it; tutors, parents and solo tutors cannot see it. |
| F8 | Family history. | Every action is listed with its reason; the audit row holds ids and counts only (no names or phone numbers). |

## Owner steps for WhatsApp (not done by us; details in `docs/orchestrator/WHATSAPP-CENTRE-SETUP.md`)
1. A **Meta Business account** for the centre, verified; a Meta developer app with the WhatsApp product.
2. A **phone number** not already on the normal WhatsApp app, registered in WhatsApp > API setup; note the *Phone number id* and *WhatsApp business account id*.
3. A **permanent access token** (system user, scopes `whatsapp_business_messaging` + `whatsapp_business_management`), the **app secret**, and a **verify token** (TutorDeck can make one).
4. The **six message templates** (Utility, English; copy names and bodies from the guide) approved in WhatsApp Manager.
5. The **webhook**: Callback URL = the address shown on Money > WhatsApp, Verify token = the one saved in TutorDeck.
6. **Vercel environment (server side, never in a file):** `WHATSAPP_SECRET_KEY` = 32 random bytes in base64 (`openssl rand -base64 32`); **Production and Preview must use DIFFERENT keys** (optional `WHATSAPP_SECRET_KEY_ID`, and `WHATSAPP_SECRET_KEY_PREV` / `_PREV_ID` for rotation). `WHATSAPP_TEST_ALLOW` = comma-separated test numbers that a non-production deploy may message (Production sends to any consented number). Optional: `WHATSAPP_PROVIDER=fake` (everything goes to the built-in fake provider), `WHATSAPP_GRAPH_VERSION`. The existing `SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY` and `CRON_SECRET` are reused (the job rides the daily email cron; Hobby's cron and function limits are unchanged).
7. LIVE only when the owner decides: run the four migrations in order on LIVE after `b10_fix` (SELECT preview first), before the code reaches `main`.
