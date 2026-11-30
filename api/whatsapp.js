// The one WhatsApp route (T41): staff actions, Meta's webhook and the job. See api/_whatsapp-api.js for what each does and why they share a single function.
// Public addresses (vercel.json rewrites): /api/whatsapp-webhook (Meta calls it), /api/whatsapp-cron (the job), /api/whatsapp-send (the screen). Meta's query string (hub.*) is kept.
"use strict";
const H = require("./_whatsapp-api");
module.exports = (req, res) => H.handle(req, res);
