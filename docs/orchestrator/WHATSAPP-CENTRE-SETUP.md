# WhatsApp for your centre: set-up guide

TutorDeck can send lesson reminders, invoices, overdue reminders, receipts, cancellation notices and a staff alert **from your centre's own WhatsApp Business number**, using Meta's official WhatsApp Business Cloud API. You have your own Meta account, you pay Meta directly, and TutorDeck never holds your account, your number or your messaging money. Everything is **off** until you switch it on. The same guide is inside the app: Money > WhatsApp > "How do I connect?".

## 1. Meta side (about an hour, plus Meta's approval time)
1. **Meta Business account**: create one at business.facebook.com for your centre and **verify the business** (Business settings > Security centre). Verification raises your sending limits.
2. **Developer app**: developers.facebook.com > Create app > type *Business*. Add the **WhatsApp** product and link it to your business account.
3. **Register your centre's number**: WhatsApp > API setup > Add phone number. It cannot be a number that is already on the normal WhatsApp app. Copy the **Phone number id** and the **WhatsApp business account id** shown there.
4. **Permanent access token**: Business settings > Users > System users > Add (Admin) > Add assets (your app + your WhatsApp account, full control) > Generate token, ticking `whatsapp_business_messaging` and `whatsapp_business_management`. (The temporary token on the API setup page lasts 24 hours: do not use it.)
5. **App secret**: developers.facebook.com > your app > Settings > Basic > App secret.
6. **Create the six templates** below (WhatsApp Manager > Message templates > Create). Category **Utility**, language **English**, copy the name and body exactly, and give the examples when Meta asks. Meta usually answers in minutes. Never add promotional wording: Meta would re-class it as Marketing (dearer, and it needs a separate opt-in).
7. **Webhook** (so a parent's STOP and delivery reports reach us): WhatsApp > Configuration > Webhook > Edit. Callback URL = the address shown on Money > WhatsApp ("Webhook address for Meta"), Verify token = the one you saved in TutorDeck (press "Make one" there). Subscribe to **messages**.

## 2. TutorDeck side
1. Money > WhatsApp: type the two ids and press *Save the two ids*. Paste the access token, the app secret and the verify token (each is **write-only**: after saving you only ever see "Saved, ends ...1234" and can Replace or Remove it). Only the centre owner can do this.
2. Press **Check templates with Meta**. Each message type shows Not checked yet / Waiting / Approved / Rejected. A message whose template is not approved is **held**, never sent.
3. Press **Send the test message** (type your own number; it is used once and not kept).
4. Settings > Invoicing > *WhatsApp messages*: switch WhatsApp on, then each message you want, its timing, quiet hours and caps. Use **Test mode** first if you want to see it work without sending anything real.
5. **Consent** (Money > WhatsApp > Who has agreed): tick a parent only after they said yes to WhatsApp messages (a form, a chat, in person). We keep who and when. No consent, no message. A parent who replies STOP is switched off at once; a new phone number needs a new yes.

## 3. The templates to create (copy exactly, or choose your own names and fields in Settings)
You can use your own names or change which {field} fills each blank (Settings > Invoicing > WhatsApp > Wording): the number of blanks must match your template.

### Lesson reminder
- **Name:** `td_lesson_reminder` · **Category:** Utility · **Language:** English
- **Body:** Hi {{1}}, a reminder that {{2}}’s lesson is on {{3}} at {{4}}. See you then! {{5}}. Reply STOP to stop these messages.
- **Blanks, in order:** {{1}} = `name`, {{2}} = `student`, {{3}} = `date`, {{4}} = `time`, {{5}} = `centre`
- **Examples to give Meta:** Mrs Tan | Amy | Mon 2 Dec | 4:00 pm | Bright Tuition
- Sent before each lesson.

### Invoice
- **Name:** `td_invoice_issued` · **Category:** Utility · **Language:** English
- **Body:** Hi {{1}}, {{2}} has issued invoice {{3}} for {{4}}, due on {{5}}. You can see it and pay by PayNow here: {{6}} . Reply STOP to stop these messages.
- **Blanks, in order:** {{1}} = `name`, {{2}} = `centre`, {{3}} = `number`, {{4}} = `amount`, {{5}} = `due_date`, {{6}} = `link`
- **Examples to give Meta:** Mrs Tan | Bright Tuition | INV-0042 | S$240.00 | 7 Dec 2026 | https://example.test/pay?t=abc123
- Sent when an invoice is issued.

### Overdue reminder
- **Name:** `td_invoice_overdue` · **Category:** Utility · **Language:** English
- **Body:** Hi {{1}}, a friendly reminder from {{2}}: invoice {{3}} for {{4}} was due on {{5}}. You can see it and pay here: {{6}} . If you have already paid, thank you! Reply STOP to stop these messages.
- **Blanks, in order:** {{1}} = `name`, {{2}} = `centre`, {{3}} = `number`, {{4}} = `amount`, {{5}} = `due_date`, {{6}} = `link`
- **Examples to give Meta:** Mrs Tan | Bright Tuition | INV-0042 | S$240.00 | 7 Dec 2026 | https://example.test/pay?t=abc123
- Sent when an invoice is overdue.

### Receipt
- **Name:** `td_payment_receipt` · **Category:** Utility · **Language:** English
- **Body:** Hi {{1}}, {{2}} has received your payment of {{3}} on {{4}} (invoice {{5}}). Thank you! Reply STOP to stop these messages.
- **Blanks, in order:** {{1}} = `name`, {{2}} = `centre`, {{3}} = `amount`, {{4}} = `paid_on`, {{5}} = `number`
- **Examples to give Meta:** Mrs Tan | Bright Tuition | S$240.00 | 5 Dec 2026 | INV-0042
- Sent when a payment is recorded.

### Lesson cancelled
- **Name:** `td_lesson_cancelled` · **Category:** Utility · **Language:** English
- **Body:** Hi {{1}}, {{2}}’s lesson on {{3}} at {{4}} has been cancelled. Please contact {{5}} if you have any questions. Reply STOP to stop these messages.
- **Blanks, in order:** {{1}} = `name`, {{2}} = `student`, {{3}} = `date`, {{4}} = `time`, {{5}} = `centre`
- **Examples to give Meta:** Mrs Tan | Amy | Mon 2 Dec | 4:00 pm | Bright Tuition
- Sent when a lesson is cancelled.

### Staff alert (to your staff number)
- **Name:** `td_staff_alert` · **Category:** Utility · **Language:** English
- **Body:** Schedule change: {{1}} {{2}} a lesson for {{3}} on {{4}} at {{5}} ({{6}}).
- **Blanks, in order:** {{1}} = `tutor`, {{2}} = `what`, {{3}} = `student`, {{4}} = `date`, {{5}} = `time`, {{6}} = `centre`
- **Examples to give Meta:** Mr Lim | moved | Amy | Mon 2 Dec | 4:00 pm | Bright Tuition
- Sent when a tutor moves, cancels or adds a lesson (goes to your staff number, not to families).

### Test message
- **Name:** `td_test_message` · **Category:** Utility · **Language:** English
- **Body:** Hello from {{1}}. This is a test message to check that WhatsApp is connected. You do not need to reply.
- **Blanks, in order:** {{1}} = `centre`
- **Examples to give Meta:** Bright Tuition
- Sent the “send a test message” button.

## 4. What gets sent, and to whom
- Families: the family's *billing contacts* (else the first parent/guardian), only if they have given consent, only with an approved template, never in your quiet hours.
- Staff alert: one number you choose; names the tutor, student, date and time, never money.
- Nothing is sent for an invoice that is paid, credited or voided, even if it was waiting.
- Daily and hourly caps and retries (15 min, 1 h, 6 h, then failed) apply. Meta also limits a new number (about 1,000 conversations a day at first).
- Singapore PDPA: consent is recorded, every family message ends with the STOP line, and nothing here is for marketing.

## 5. For TutorDeck's owners (not the centres)
Vercel environment variables (Production and Preview separately; Preview talks to DEV):
- `WHATSAPP_SECRET_KEY` (**required**): 32 random bytes, base64 (`openssl rand -base64 32`). Encrypts every centre's secrets. Lose it and every centre must paste its token again; never reuse the Production key on Preview. Optional `WHATSAPP_SECRET_KEY_ID` (default `k1`), and for rotation `WHATSAPP_SECRET_KEY_PREV` + `WHATSAPP_SECRET_KEY_PREV_ID`.
- `WHATSAPP_TEST_ALLOW` (Preview/local): comma-separated numbers a non-production site may message. Production sends to any consented number.
- `WHATSAPP_PROVIDER=fake` (optional): everything goes to the built-in fake provider.
- `WHATSAPP_GRAPH_VERSION` (optional): default `v23.0`; Meta retires versions after about two years.
- Already needed: `SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY`, `CRON_SECRET`.
Timing: Vercel Hobby allows two crons and both are used, so the WhatsApp job runs once a day inside `/api/email-cron` (01:00 UTC). For lesson reminders sent close to the lesson, call `GET /api/whatsapp-cron` with `Authorization: Bearer $CRON_SECRET` every 30-60 minutes from an outside pinger, or move to Vercel Pro and add `{"path":"/api/whatsapp-cron","schedule":"0 * * * *"}` to `vercel.json` crons.
