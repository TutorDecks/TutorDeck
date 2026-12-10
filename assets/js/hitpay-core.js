// Online payment through the centre's OWN HitPay account (PAY1): the pure rules shared by the browser (Money > Online payments, the family's invoice page) and the server
// (api/_hitpay-api.js). No network, no keys, no DOM. Tested by tests/hitpay-core.test.js. Design and sources: docs/orchestrator/PAY1-DESIGN.md.
(function (root, factory) {
  if (typeof module === "object" && module.exports) module.exports = factory();
  else root.HitPayCore = factory();
})(typeof self !== "undefined" ? self : this, function () {
  "use strict";

  // The three environments a centre can pick. 'live' = its real HitPay account (production site only); 'sandbox' = HitPay's own test account (test sites only);
  // 'fake' = TutorDeck's built-in test provider, nothing leaves our server (test sites only). Production NEVER accepts sandbox or fake: test money must not reach a real ledger.
  var ENVIRONMENTS = ["live", "sandbox", "fake"];
  var ENV_LABEL = { live: "Live (real payments)", sandbox: "HitPay sandbox (test account)", fake: "Built-in test provider (nothing is charged)" };
  // which payment methods the centre's settings turn on, as HitPay's own method codes (docs.hitpayapp.com/apis/guide/payment-methods-reference)
  var METHOD_LABEL = { paynow_online: "PayNow", card: "Cards" };
  var SECRETS = { api_key: ["HitPay API key", "HitPay dashboard > Developers > API Keys (the production key for a live account; the sandbox key for a sandbox account)"],
                  webhook_salt: ["Webhook salt", "HitPay dashboard > Developers > Webhooks: open the webhook you made for TutorDeck, the salt is on its page"] };

  // Is this environment allowed on this deployment? production = the live site only
  function environmentAllowed(isProduction, environment) {
    if (ENVIRONMENTS.indexOf(environment) < 0) return false;
    return isProduction ? environment === "live" : environment !== "live";
  }

  // integer cents → the decimal string HitPay wants ("123.45"); no floating point anywhere
  function centsToAmount(c) {
    if (typeof c !== "number" || !isFinite(c) || Math.floor(c) !== c || c <= 0) throw new Error("bad_amount");
    return Math.floor(c / 100) + "." + ("0" + (c % 100)).slice(-2);
  }
  // HitPay's "123.45" / "123" / 123.45 → integer cents; null when it is not a plain amount with at most two decimals
  function amountToCents(a) {
    var s = typeof a === "number" ? String(a) : typeof a === "string" ? a.trim() : "";
    var m = /^(\d{1,9})(?:\.(\d{1,2}))?$/.exec(s);
    if (!m) return null;
    return parseInt(m[1], 10) * 100 + (m[2] ? parseInt((m[2] + "0").slice(0, 2), 10) : 0);
  }

  // The address the owner pastes into HitPay (Developers > Webhooks > New). The centre's own key makes it unique.
  function webhookUrl(origin, hookKey) { return String(origin || "").replace(/\/+$/, "") + "/api/hitpay-webhook?c=" + hookKey; }

  // what the request tells HitPay about a payment: "Invoice INV-0042" and the invoice's own reference, never a child's name
  function purposeText(number, centre) { return ("Invoice " + String(number || "").trim() + (centre ? " · " + String(centre).trim() : "")).slice(0, 255); }

  // Plain-language errors for every code the API can return. The screens show these and nothing else.
  var ERRORS = {
    not_configured: "Online payment isn’t set up on this site yet (a server setting is missing). Please pay another way, or ask the centre.",
    signed_out: "Please sign in again.",
    not_allowed: "Only the centre owner can change the online-payment connection.",
    not_found: "We couldn’t find that invoice.",
    bad_value: "That doesn’t look right. Paste the whole value, with no spaces.",
    bad_environment: "That environment can’t be used on this site. The live site only takes a live HitPay account; test sites only take the sandbox or the built-in test provider.",
    environment: "This centre’s online payment is set up for a different environment than this site, so it can’t be used here. Please pay another way.",
    not_connected: "The centre hasn’t finished connecting HitPay, so you can’t pay online yet. Please pay another way.",
    not_enabled: "The centre hasn’t switched online payment on. Please pay another way.",
    fees: "The centre chose to pass card fees on to families, which isn’t available yet, so online payment is off for now. Please pay another way.",
    no_methods: "The centre hasn’t chosen PayNow or cards for online payment. Please pay another way.",
    paid: "This invoice is already paid in full. Thank you!",
    not_issued: "This invoice can’t be paid online.",
    no_family: "This invoice isn’t linked to a family yet, so it can’t be paid online. Please ask the centre.",
    provider_down: "HitPay isn’t answering right now. Nothing was charged. Please try again in a few minutes, or pay another way.",
    provider_refused: "HitPay didn’t accept the payment link. The centre may need to check its HitPay key. Nothing was charged.",
    send_failed: "Something went wrong on our side. Nothing was charged. Please try again.",
    bad_key: "HitPay didn’t accept that key. Check it is the right kind for the environment you chose and paste it again."
  };
  function errorText(code) { return ERRORS[code] || "Something went wrong. Nothing was charged."; }

  // What the family's invoice page says when "Pay online" can't be offered (null = say nothing: most centres simply don't use it)
  function whyNot(reason) {
    return { fees: ERRORS.fees, no_methods: null, not_connected: null, not_enabled: null, paid: null, not_issued: null, no_family: null }[reason] || null;
  }

  // The status of one payment link for the staff list: [word, tone]
  var STATUS = { pending: ["Waiting for the family", ""], completed: ["Paid and recorded", "ok"], failed: ["Didn’t go through", "bad"], expired: ["Link expired", ""], cancelled: ["Closed", ""], needs_attention: ["Needs a person", "warn"] };
  function statusWord(s) { return STATUS[s] || ["", ""]; }

  // the checklist the owner sees on the connection card: what is done, what is not
  function checklist(conn) {
    conn = conn || {};
    var sec = conn.secrets || {};
    return [
      { key: "env", done: !!conn.configured, text: "Choose the environment" },
      { key: "api_key", done: !!(sec.api_key && sec.api_key.saved), text: "Save your HitPay API key" },
      { key: "webhook_salt", done: !!(sec.webhook_salt && sec.webhook_salt.saved), text: "Save your webhook salt" },
      { key: "settings", done: !!conn.enabled_in_settings && conn.fees === "absorb" && (!!conn.paynow || !!conn.cards), text: "Switch HitPay on under Settings > How parents pay (PayNow and/or cards, fees absorbed by the centre)" }
    ];
  }

  // A saved-secret input: reject obvious mistakes before the value even leaves the page (the server and HitPay check the rest)
  function secretLooksRight(v) { return typeof v === "string" && v.length >= 8 && v.length <= 600 && !/\s/.test(v); }

  // "Which way should parents pay?" (owner's request). Honest and short; only what the code and HitPay's docs support. No fee figures: they change, so we link HitPay's own price list.
  var PRICING_URL = "https://hitpayapp.com/pricing";
  var COMPARE = {
    title: "Which way should parents pay?",
    a: { head: "Pay online with HitPay", good: ["The family pays by PayNow or card in one tap on the invoice page.", "The payment is matched to the invoice and marked paid automatically.", "The invoice shows paid straight away."],
         bad: ["The centre needs its own HitPay account.", "HitPay charges a processing fee on each payment.", "The money reaches you on HitPay’s payout schedule."] },
    b: { head: "PayNow QR, straight to your own account", good: ["The family scans the PayNow QR on the invoice page (the page opens from the link in the invoice email or WhatsApp message) and pays into the centre’s own account.", "No gateway fee. The money goes straight to the centre."],
         bad: ["It is not matched automatically: someone at the centre marks each invoice paid after seeing the transfer in the bank, or uploads the bank statement in Money > Statements (the bank-statement match is still being built)."] },
    fee: "Any HitPay fee is charged by HitPay to the centre (passing it on to families is not available yet). TutorDeck takes no cut of it.",
    both: "You can use both: when HitPay is on, the invoice page shows Pay online first and the PayNow QR below it. Pay online is a choice per centre (and you can leave it off).",
    price: "See HitPay’s own price list for the current fees."
  };

  return { PRICING_URL: PRICING_URL, COMPARE: COMPARE, ENVIRONMENTS: ENVIRONMENTS, ENV_LABEL: ENV_LABEL, METHOD_LABEL: METHOD_LABEL, SECRETS: SECRETS, ERRORS: ERRORS, environmentAllowed: environmentAllowed, centsToAmount: centsToAmount,
           amountToCents: amountToCents, webhookUrl: webhookUrl, purposeText: purposeText, errorText: errorText, whyNot: whyNot, statusWord: statusWord, checklist: checklist, secretLooksRight: secretLooksRight };
});
