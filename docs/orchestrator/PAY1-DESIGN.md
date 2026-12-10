# PAY1: parents pay a centre invoice online through the centre's OWN HitPay account

Pattern: WhatsApp (bundle 12). Each centre brings its own account; the owner saves credentials through our server; the browser can never read them back; TutorDeck never holds the centre's money.

## Sources used (HitPay public docs, read 2026-12-10)
- Online Payments guide (3 steps, create request, checkout, webhook): https://docs.hitpayapp.com/apis/guide/online-payments
- Create / Get payment request: https://docs.hitpayapp.com/apis/payment-request/create-request , .../get-payment-status (statuses pending, completed, failed, expired, canceled, inactive)
- Webhooks (event `payment_request.completed`, header `Hitpay-Signature` = HMAC-SHA256 of the raw JSON body with that webhook's salt, per-webhook salt vs API-key salt): https://docs.hitpayapp.com/apis/guide/events
- Sandbox (separate account, `api.sandbox.hit-pay.com`, test cards, QR auto-simulates): https://docs.hitpayapp.com/apis/guide/sandbox
- Refunds and chargebacks: https://docs.hitpayapp.com/payments/refund

## Flow
1. Owner: Money > Online pay. Picks the environment, saves the **API key** and the **webhook salt** (encrypted on our server with `PAYMENTS_SECRET_KEY`), copies the webhook address `…/api/hitpay-webhook?c=<centre key>` into HitPay (Developers > Webhooks, event `payment_request.completed`). Settings > How parents pay: tick HitPay, PayNow and/or cards, fees absorbed.
2. Family opens the invoice link (`pay?t=<token>`). `pay_offer(token)` says whether to show **Pay online**. Press → `POST /api/hitpay-link {token}` → database gate (`pay_token_gate`) → `pay_request_reserve` (one open request per invoice; the amount is the balance now, never sent by the browser; a second tap reuses the link; a changed balance closes the old link and makes a new one) → HitPay `POST /v1/payment-requests` (form body, `X-BUSINESS-API-KEY` = the centre's key, `reference_number` = our request id, `allow_repeated_payments=false`, 24 h expiry) → checkout URL → the family pays at HitPay.
3. HitPay calls the webhook. We (a) look the centre up by its key, (b) verify `Hitpay-Signature` with THAT centre's salt, (c) ask HitPay's API about the request (second check; the amount and payment id come from HitPay's answer), (d) call `pay_gateway_complete`, which records the payment through the **existing `centre_record_payment`** (explicit invoice, method `other`, reference `HitPay <payment id>`), once. Staff can also make a link for an invoice (`invoice_id` + their sign-in; the database decides as the caller).
4. The invoice page polls and turns to "Paid in full" by itself.

## Tables (no policy, no grant: functions only)
`pay_connections` (environment live|sandbox|fake, webhook key), `pay_secrets` (ciphertext), `pay_requests` (pending → completed / failed / expired / cancelled / needs_attention; unique per invoice while pending; unique HitPay request id and payment id per centre), `pay_events` (append-only log, no secrets). Export catalogue: all four excluded with reasons (payments themselves are in payments.csv).

## Statuses and failure modes
- Replay / duplicate payment id → recorded once; a second payment id on a settled request is flagged, never a second payment.
- Another centre's request, unknown request, missing ids → refused and logged.
- Wrong amount or currency, invoice already paid another way, part payments off and balance changed, no active owner → request becomes `needs_attention` with a sentence; money is in the centre's HitPay account; staff with record_payments mark it dealt with after matching by hand. The webhook still answers 200.
- HitPay unreachable when confirming → 503 so HitPay retries (never recorded on trust). Database error → 502 (retry is safe).
- Link creation fails (HitPay down, bad key, refused) → request closed, plain sentence to the family.
- Money received on an older (cancelled/expired) link of the same invoice is still real and is recorded; any excess becomes family credit under the centre's own overpayment setting.
- Environment rules: production accepts `live` only; test sites accept `sandbox` / `fake` only (enforced in the API for connect, link, webhook). Test money never reaches a real ledger; a real key is never used on a test site.

## Centre decides (settings, no new validator)
`payments.modes` contains `hitpay` (built now; Stripe stays `soon`), `payments.hitpay.paynow` / `.cards` (which methods are offered), `payments.gateway_fees`: `absorb` (built: the centre pays HitPay's fee, the family pays the invoice amount) and `pass_on` (**`soon`**: while chosen, Pay online stays off and says why, so a fee is never silently absorbed). Unknown values read as `absorb`.

## What the centre does in HitPay
Open an account (live needs HitPay's business verification), enable PayNow/cards, copy the API key, create the webhook for `payment_request.completed` with our address, copy the webhook's salt, paste both here, press Check the connection. Sandbox: a separate free account at dashboard.sandbox.hit-pay.com.

## Not covered
- **Refunds through HitPay**: made in the HitPay dashboard (HitPay needs balance, has time limits, does not refund its fee); recorded in TutorDeck by hand as a reversal. No refund API call is built.
- **Partial payments**: a request is for the whole balance; the family can't pay part online (use manual recording).
- **Fee pass-on / surcharge line**: not built (`soon`).
- Cancelling the old HitPay request when the balance changes (it stays open at HitPay until it expires; a payment on it is still recorded).
- Platform-wide HitPay; recurring billing; webhook retries beyond what HitPay does; per-method fee reporting.

## Server settings (never in the repo)
`PAYMENTS_SECRET_KEY` (32 random bytes base64), optional `PAYMENTS_SECRET_KEY_ID`, `_PREV`, `_PREV_ID`; existing `SUPABASE_URL`, `SUPABASE_SERVICE_ROLE_KEY`; test sites optional `HITPAY_PROVIDER=fake`. Routes ride on `api/gcal.js` (Hobby's 12-function limit): `/api/hitpay-link`, `/api/hitpay-webhook`, `/api/hitpay`.
