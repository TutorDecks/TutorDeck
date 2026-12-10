-- =====================================================================================================
-- PAY1 — parents pay a centre invoice online (PayNow QR / card) through the CENTRE'S OWN HitPay account       undo: migration_pay1_hitpay_down.sql
-- =====================================================================================================
-- Design and sources: docs/orchestrator/PAY1-DESIGN.md.  Same pattern as WhatsApp (migration_whatsapp.sql): the centre brings its OWN account,
-- the owner saves the HitPay API key and the webhook salt through OUR SERVER (encrypted there with PAYMENTS_SECRET_KEY; the database only ever holds
-- ciphertext + "ends ...1234"), nothing in a browser can read them back, and TutorDeck never holds the centre's money (HitPay pays the centre).
--
-- THE MONEY PATH. A payment confirmed by HitPay is written by calling the EXISTING centre_record_payment() (the one every other way of recording
-- a payment uses): same table rows (centre_payments + allocations), integer cents, append-only, same overpayment / part-payment rules, same
-- WhatsApp receipt trigger. Nothing here copies its logic and nothing changes issued invoices (they stay immutable; a payment is a row beside them).
-- The method is recorded as 'other' with the reference "HitPay <payment id>" (so no change to the payment method list or to centre_record_payment).
-- centre_record_payment is gated by auth.uid(); the server has no user, so pay_gateway_complete() runs it for the centre's ACTIVE OWNER (inside one
-- transaction, claims restored afterwards) and writes its own audit row saying it came from the gateway.
--
--   Tables (no policy, no grant: functions only):
--     pay_connections   one row per centre: which HitPay environment ('live' | 'sandbox' | 'fake'), the key that makes its webhook address unique
--     pay_secrets       ciphertext only: 'api_key', 'webhook_salt'
--     pay_requests      one row per payment request made at HitPay for an invoice (pending → completed / failed / expired / cancelled / needs_attention)
--     pay_events        append-only log of what happened (no secrets, no card data)
--   Staff (authenticated; each starts with the gate): pay_connect_gate, pay_connection_get, pay_connection_set, pay_connection_remove, pay_requests_list,
--     pay_request_resolve, pay_staff_link_gate
--   The public invoice page (anon, needs the secret link token): pay_offer
--   Server only (service role): pay_secret_save / _remove / _read, pay_conn_lookup, pay_token_gate, pay_request_reserve / _finalise / _fail,
--     pay_gateway_complete, pay_event_note, pay_note_check
--   REPLACED: org_export_catalog() (carries family_tools' catalogue + four rows: all four tables are excluded from the data export, with reasons).
--   Settings used (already in the wizard, no validator change): payments.modes contains 'hitpay', payments.hitpay.paynow / .cards, payments.gateway_fees ('absorb' is built; 'pass_on' is not).
-- Needs everything up to b14_fix. Safe to run twice.

-- ---------------------------------------------------------------------------------------------------
-- 1. tables
-- ---------------------------------------------------------------------------------------------------
create table if not exists public.pay_connections (
  org_id           uuid primary key references public.organisations(id) on delete cascade,
  provider         text not null default 'hitpay' check (provider = 'hitpay'),
  environment      text not null check (environment in ('live', 'sandbox', 'fake')),
  hook_key         text not null unique default replace(gen_random_uuid()::text, '-', ''),
  saved_by         uuid,
  saved_at         timestamptz not null default now(),
  last_check_at    timestamptz,
  last_check_result text
);

create table if not exists public.pay_secrets (
  org_id    uuid not null references public.organisations(id) on delete cascade,
  kind      text not null check (kind in ('api_key', 'webhook_salt')),
  cipher    text not null check (length(cipher) between 20 and 4000),
  key_id    text not null check (key_id ~ '^[a-z0-9_-]{1,20}$'),
  last4     text not null default '' check (last4 ~ '^[A-Za-z0-9_.-]{0,4}$'),
  saved_by  uuid,
  saved_at  timestamptz not null default now(),
  primary key (org_id, kind)
);

create table if not exists public.pay_requests (
  id                uuid primary key default gen_random_uuid(),
  org_id            uuid not null references public.organisations(id) on delete cascade,
  invoice_id        uuid not null,
  household_id      uuid,
  amount_cents      bigint not null check (amount_cents > 0),
  currency          text not null default 'SGD' check (currency = 'SGD'),
  environment       text not null check (environment in ('live', 'sandbox', 'fake')),
  status            text not null default 'pending' check (status in ('pending', 'completed', 'failed', 'expired', 'cancelled', 'needs_attention')),
  hitpay_request_id text,
  checkout_url      text,
  hitpay_payment_id text,
  payment_id        uuid,                                    -- the centre_payments row this became
  attention         text,                                    -- why it needs a person (a short sentence)
  requested_by      uuid,                                    -- the staff member who made the link; null = the family opened it from their own link
  created_at        timestamptz not null default now(),
  expires_at        timestamptz not null default now() + interval '24 hours',
  completed_at      timestamptz,
  resolved_at       timestamptz,
  resolved_by       uuid,
  resolved_note     text,
  unique (id, org_id),
  foreign key (invoice_id, org_id) references public.centre_invoices(id, org_id),
  foreign key (payment_id, org_id) references public.centre_payments(id, org_id),
  check (status <> 'completed' or (payment_id is not null and hitpay_payment_id is not null))
);
-- one OPEN request per invoice; the same HitPay request or payment never appears twice for a centre (the backstop of the replay rule)
create unique index if not exists pay_requests_one_open on public.pay_requests(invoice_id) where status = 'pending';
create unique index if not exists pay_requests_hp_request on public.pay_requests(org_id, hitpay_request_id) where hitpay_request_id is not null;
create unique index if not exists pay_requests_hp_payment on public.pay_requests(org_id, hitpay_payment_id) where hitpay_payment_id is not null;
create index if not exists pay_requests_org on public.pay_requests(org_id, created_at desc);

create table if not exists public.pay_events (
  id                bigint generated always as identity primary key,
  org_id            uuid not null references public.organisations(id) on delete cascade,
  request_id        uuid,
  kind              text not null check (kind in ('link_created', 'link_reused', 'link_failed', 'completed', 'duplicate', 'refused', 'needs_attention', 'failed', 'bad_signature', 'test')),
  detail            text,                                    -- a short code or sentence; never a key, a card number or a name
  hitpay_payment_id text,
  at                timestamptz not null default now()
);
create index if not exists pay_events_org on public.pay_events(org_id, id desc);

alter table public.pay_connections enable row level security;
alter table public.pay_secrets enable row level security;
alter table public.pay_requests enable row level security;
alter table public.pay_events enable row level security;
revoke all on public.pay_connections, public.pay_secrets, public.pay_requests, public.pay_events from anon, authenticated;   -- no policies on purpose: functions only

-- ---------------------------------------------------------------------------------------------------
-- 2. guards
-- ---------------------------------------------------------------------------------------------------
create or replace function public.pay_event_guard() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'DELETE' and public.centre_money_deleting(old.org_id) then return old; end if;
  raise exception 'The online-payment log is append-only' using errcode = '42501';
end $$;
drop trigger if exists pay_event_guard on public.pay_events;
create trigger pay_event_guard before update or delete on public.pay_events for each row execute function public.pay_event_guard();

-- a request keeps what it was made for; ids fill in once; "completed" is final; nothing is deleted (except with the whole centre)
create or replace function public.pay_request_guard() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'DELETE' then
    if public.centre_money_deleting(old.org_id) then return old; end if;
    raise exception 'An online-payment request is never deleted' using errcode = '42501';
  end if;
  if new.org_id <> old.org_id or new.invoice_id <> old.invoice_id or new.amount_cents <> old.amount_cents or new.currency <> old.currency
     or new.environment <> old.environment or new.created_at <> old.created_at or new.id <> old.id then
    raise exception 'An online-payment request can''t be changed, only completed or closed' using errcode = '42501';
  end if;
  if (old.hitpay_request_id is not null and new.hitpay_request_id is distinct from old.hitpay_request_id)
     or (old.hitpay_payment_id is not null and new.hitpay_payment_id is distinct from old.hitpay_payment_id)
     or (old.payment_id is not null and new.payment_id is distinct from old.payment_id) then
    raise exception 'A payment id never changes once it is saved' using errcode = '42501';
  end if;
  if old.status = 'completed' and new.status <> 'completed' then raise exception 'A completed online payment is final (reverse the payment instead)' using errcode = '42501'; end if;
  if old.status <> 'pending' and new.status = 'pending' then raise exception 'A closed request can''t be opened again' using errcode = '42501'; end if;
  return new;
end $$;
drop trigger if exists pay_request_guard on public.pay_requests;
create trigger pay_request_guard before update or delete on public.pay_requests for each row execute function public.pay_request_guard();
revoke all on function public.pay_event_guard(), public.pay_request_guard() from public, anon, authenticated;

-- ---------------------------------------------------------------------------------------------------
-- 3. helpers (internal)
-- ---------------------------------------------------------------------------------------------------
-- the gate every staff function starts with (same shape as wa_gate): 'view' = the owner or staff who issue invoices / record payments, 'owner' = the owner
create or replace function public.pay_gate(p_org uuid, p_mode text) returns date
language plpgsql stable security definer set search_path = public as $$
declare tz text; ok boolean;
begin
  if auth.uid() is null then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  select o.timezone into tz from organisations o where o.id = p_org and o.kind = 'centre';
  if tz is null or not exists (select 1 from memberships m where m.org_id = p_org and m.user_id = auth.uid() and m.status = 'active' and m.role in ('owner', 'staff')) then
    raise exception 'NOT_FOUND' using errcode = 'P0001';
  end if;
  ok := case p_mode when 'view' then org_can(p_org, 'issue_invoices') or org_can(p_org, 'record_payments')
                    when 'record' then org_can(p_org, 'record_payments')
                    when 'owner' then org_can(p_org, 'owner') else false end;
  if not ok then
    raise exception 'NOT_ALLOWED: your account can''t % at this centre', case p_mode when 'owner' then 'change the online-payment connection (only the centre owner can)'
      when 'record' then 'deal with online payments (needs the permission to record payments)' else 'see online payments' end using errcode = '42501';
  end if;
  return (now() at time zone tz)::date;
end $$;

-- the centre's own settings as of a day, read straight from the table (the server has no user, so org_settings_on can't be used)
create or replace function public.pay_cfg(p_org uuid, p_day date) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare s jsonb; modes jsonb; fees text;
begin
  select x.settings into s from org_settings x where x.org_id = p_org and x.effective_from <= p_day order by x.effective_from desc, x.version desc limit 1;
  s := coalesce(s, '{}'::jsonb);
  modes := coalesce(s#>'{payments,modes}', '[]'::jsonb);
  fees := case s#>>'{payments,gateway_fees}' when 'pass_on' then 'pass_on' else 'absorb' end;
  return jsonb_build_object(
    'enabled', jsonb_typeof(modes) = 'array' and modes ? 'hitpay',
    'paynow', coalesce((s#>>'{payments,hitpay,paynow}')::boolean, true) is true,
    'cards', coalesce((s#>>'{payments,hitpay,cards}')::boolean, false) is true,
    'fees', fees,
    'share_link', coalesce((s#>>'{invoicing,delivery,share_link}')::boolean, true),
    'name', coalesce(nullif(trim(s#>>'{profile,trading_name}'), ''), (select o.trading_name from organisations o where o.id = p_org)));
end $$;

-- "connected": the connection row and both secrets are saved
create or replace function public.pay_ready(p_org uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (select 1 from pay_connections c where c.org_id = p_org)
     and (select count(*) from pay_secrets s where s.org_id = p_org and s.kind in ('api_key', 'webhook_salt')) = 2
$$;

-- everything the link / the page needs to know about one invoice, with a plain reason when it can't be paid online. No gate of its own: callers gate.
create or replace function public.pay_info(p_invoice uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare inv centre_invoices; o organisations; today date; cfg jsonb; b record; c pay_connections; why text; methods text[] := '{}'; hh uuid;
begin
  select * into inv from centre_invoices where id = p_invoice;
  if inv.id is null then return null; end if;
  select * into o from organisations where id = inv.org_id and kind = 'centre';
  if o.id is null then return null; end if;
  today := (now() at time zone o.timezone)::date;
  cfg := pay_cfg(o.id, today);
  select * into c from pay_connections where org_id = o.id;
  select * into b from centre_balance_rows(o.id, array[inv.id]);
  hh := centre_invoice_household(inv.id);
  if (cfg->>'paynow')::boolean then methods := methods || 'paynow_online'::text; end if;
  if (cfg->>'cards')::boolean then methods := methods || 'card'::text; end if;
  why := case when inv.status <> 'issued' or inv.kind = 'credit_note' then 'not_issued'
              when coalesce(b.balance_cents, 0) <= 0 then 'paid'
              when hh is null then 'no_family'
              when not (cfg->>'enabled')::boolean then 'not_enabled'
              when c.org_id is null or not pay_ready(o.id) then 'not_connected'
              when cfg->>'fees' <> 'absorb' then 'fees'
              when cardinality(methods) = 0 then 'no_methods' end;
  return jsonb_build_object('org_id', o.id, 'invoice_id', inv.id, 'number', inv.number_text, 'balance_cents', coalesce(b.balance_cents, 0), 'household_id', hh,
    'available', why is null, 'reason', why, 'environment', c.environment, 'methods', to_jsonb(methods), 'centre_name', cfg->>'name', 'today', today);
end $$;

-- a line in the log (internal)
create or replace function public.pay_log(p_org uuid, p_request uuid, p_kind text, p_detail text default null, p_payment text default null) returns void
language sql security definer set search_path = public as $$
  insert into pay_events(org_id, request_id, kind, detail, hitpay_payment_id) values (p_org, p_request, p_kind, left(p_detail, 300), left(p_payment, 80))
$$;

-- ---------------------------------------------------------------------------------------------------
-- 4. the owner's connection screen
-- ---------------------------------------------------------------------------------------------------
create or replace function public.pay_connection_get(p_org uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare today date := pay_gate(p_org, 'view'); c pay_connections; cfg jsonb := pay_cfg(p_org, today); sec jsonb := '{}'::jsonb; k text; x pay_secrets; owner boolean := org_can(p_org, 'owner');
begin
  select * into c from pay_connections where org_id = p_org;
  foreach k in array array['api_key', 'webhook_salt'] loop
    select * into x from pay_secrets where org_id = p_org and kind = k;
    sec := sec || jsonb_build_object(k, case when x.org_id is null then jsonb_build_object('saved', false)
                                         else jsonb_build_object('saved', true, 'ends', case when owner and x.last4 <> '' then '...' || x.last4 else '' end, 'saved_at', x.saved_at) end);
  end loop;
  return jsonb_build_object('configured', c.org_id is not null, 'connected', pay_ready(p_org), 'environment', c.environment,
    'hook_key', case when owner then c.hook_key end, 'secrets', sec, 'can_edit', owner,
    'enabled_in_settings', (cfg->>'enabled')::boolean, 'paynow', (cfg->>'paynow')::boolean, 'cards', (cfg->>'cards')::boolean, 'fees', cfg->>'fees',
    'last_check_at', c.last_check_at, 'last_check_result', c.last_check_result,
    'counts', jsonb_build_object('pending', (select count(*) from pay_requests where org_id = p_org and status = 'pending' and expires_at > now()),
                                 'completed', (select count(*) from pay_requests where org_id = p_org and status = 'completed'),
                                 'needs_attention', (select count(*) from pay_requests where org_id = p_org and status = 'needs_attention' and resolved_at is null)));
end $$;

-- the owner's gate for the server's save-a-secret / pick-the-environment calls (the browser sends a key to our server, never to the database)
create or replace function public.pay_connect_gate(p_org uuid) returns boolean
language plpgsql stable security definer set search_path = public as $$
declare d date := pay_gate(p_org, 'owner');
begin return true; end $$;

-- the owner picks the environment ('fake' only ever works on test sites: the server refuses it in production); the webhook key is made once and kept
create or replace function public.pay_connection_set(p_org uuid, p_environment text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare today date := pay_gate(p_org, 'owner'); old text; n int := 0;
begin
  if p_environment is null or p_environment not in ('live', 'sandbox', 'fake') then raise exception 'BAD_VALUE: choose live, sandbox (HitPay''s test account) or fake (a built-in test provider)' using errcode = 'P0001'; end if;
  select environment into old from pay_connections where org_id = p_org;
  insert into pay_connections(org_id, environment, saved_by) values (p_org, p_environment, auth.uid())
  on conflict (org_id) do update set environment = excluded.environment, saved_by = auth.uid(), saved_at = now();
  if old is not null and old <> p_environment then
    -- links made for the old environment must not be paid into the new one
    update pay_requests set status = 'cancelled' where org_id = p_org and status = 'pending'; get diagnostics n = row_count;
  end if;
  insert into audit_log(org_id, actor, action, table_name, row_id, before, after)
  values (p_org, auth.uid(), 'pay_connection_set', 'pay_connections', null, case when old is not null then jsonb_build_object('environment', old) end, jsonb_build_object('environment', p_environment, 'open_links_cancelled', n));
  return pay_connection_get(p_org);
end $$;

-- the owner removes the connection: secrets gone, open links cancelled. History (requests, payments) stays.
create or replace function public.pay_connection_remove(p_org uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare today date := pay_gate(p_org, 'owner'); n int := 0; m int := 0;
begin
  delete from pay_secrets where org_id = p_org;
  update pay_requests set status = 'cancelled' where org_id = p_org and status = 'pending'; get diagnostics n = row_count;
  delete from pay_connections where org_id = p_org; get diagnostics m = row_count;
  if m > 0 then
    insert into audit_log(org_id, actor, action, table_name, row_id, after) values (p_org, auth.uid(), 'pay_connection_removed', 'pay_connections', null, jsonb_build_object('open_links_cancelled', n));
  end if;
  return jsonb_build_object('ok', true, 'removed', m > 0, 'open_links_cancelled', n);
end $$;

-- the list on the Money > Online payments screen (newest first). Names the invoice and family, never a card or a phone number.
create or replace function public.pay_requests_list(p_org uuid, p_limit int default 50, p_only_attention boolean default false) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare today date := pay_gate(p_org, 'view');
begin
  return jsonb_build_object('rows', (select coalesce(jsonb_agg(q.x order by q.created_at desc), '[]'::jsonb) from (
    select jsonb_build_object('id', r.id, 'invoice_id', r.invoice_id, 'number', i.number_text, 'family', (select h.name from households h where h.id = r.household_id and h.org_id = r.org_id),
      'amount_cents', r.amount_cents, 'status', case when r.status = 'pending' and r.expires_at <= now() then 'expired' else r.status end, 'environment', r.environment,
      'created_at', r.created_at, 'completed_at', r.completed_at, 'attention', r.attention, 'resolved_at', r.resolved_at, 'resolved_note', r.resolved_note,
      'by_family', r.requested_by is null) as x, r.created_at
    from pay_requests r join centre_invoices i on i.id = r.invoice_id and i.org_id = r.org_id
    where r.org_id = p_org and (not p_only_attention or (r.status = 'needs_attention' and r.resolved_at is null))
    order by r.created_at desc limit greatest(1, least(coalesce(p_limit, 50), 200))) q),
    'events', (select coalesce(jsonb_agg(jsonb_build_object('at', e.at, 'kind', e.kind, 'detail', e.detail, 'request_id', e.request_id) order by e.id desc), '[]'::jsonb)
               from (select * from pay_events where org_id = p_org order by id desc limit 30) e));
end $$;

-- "someone dealt with it" (the money was matched by hand): needs the permission to record payments, and a note
create or replace function public.pay_request_resolve(p_org uuid, p_request uuid, p_note text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare today date := pay_gate(p_org, 'record'); r pay_requests; note text := nullif(trim(coalesce(p_note, '')), '');
begin
  if note is null or length(note) > 300 then raise exception 'BAD_VALUE: say in a few words how it was dealt with (up to 300 characters)' using errcode = 'P0001'; end if;
  select * into r from pay_requests where id = p_request and org_id = p_org for update;
  if r.id is null then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  if r.status <> 'needs_attention' or r.resolved_at is not null then raise exception 'NOT_ALLOWED: that one doesn''t need anything from you' using errcode = '42501'; end if;
  update pay_requests set resolved_at = now(), resolved_by = auth.uid(), resolved_note = note where id = r.id;
  insert into audit_log(org_id, actor, action, table_name, row_id, after) values (p_org, auth.uid(), 'pay_request_resolved', 'pay_requests', r.id::text, jsonb_build_object('status', r.status));
  perform pay_log(p_org, r.id, 'test', 'resolved by staff', null);
  return jsonb_build_object('ok', true);
end $$;

-- a staff member wants a Pay online link for an invoice they can read (the server asks this AS THE CALLER; the answer is the same as for a family's token)
create or replace function public.pay_staff_link_gate(p_invoice uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare org uuid; d date; info jsonb;
begin
  select org_id into org from centre_invoices where id = p_invoice;
  if org is null then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  d := pay_gate(org, 'view');
  info := pay_info(p_invoice);
  if info is null then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  return info;
end $$;

-- ---------------------------------------------------------------------------------------------------
-- 5. the family's invoice page (needs the secret link token; says only whether "Pay online" may be shown)
-- ---------------------------------------------------------------------------------------------------
create or replace function public.pay_offer(p_token uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare sh record; info jsonb; cfg jsonb; today date;
begin
  if p_token is null then return null; end if;
  select * into sh from centre_invoice_share where token = p_token;
  if sh.id is null then return null; end if;
  info := pay_info(sh.invoice_id);
  if info is null or info->>'reason' = 'not_issued' then return null; end if;
  today := (info->>'today')::date;
  if sh.expires_on is not null and sh.expires_on < today then return null; end if;
  cfg := pay_cfg(sh.org_id, today);
  if not (cfg->>'share_link')::boolean then return null; end if;                         -- the same rule as the invoice page itself
  return jsonb_build_object('available', (info->>'available')::boolean, 'reason', info->>'reason', 'environment', info->>'environment', 'methods', info->'methods',
                            'amount_cents', (info->>'balance_cents')::bigint);
end $$;

-- ---------------------------------------------------------------------------------------------------
-- 6. server functions (service role only: they return ciphertext or move money, so no browser can ever call them)
-- ---------------------------------------------------------------------------------------------------
create or replace function public.pay_secret_save(p_org uuid, p_actor uuid, p_kind text, p_cipher text, p_key_id text, p_last4 text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare existed boolean;
begin
  if p_kind not in ('api_key', 'webhook_salt') then raise exception 'BAD_VALUE: unknown secret' using errcode = 'P0001'; end if;
  if not exists (select 1 from organisations o where o.id = p_org and o.kind = 'centre')
     or not exists (select 1 from memberships m where m.org_id = p_org and m.user_id = p_actor and m.role = 'owner' and m.status = 'active') then
    raise exception 'NOT_ALLOWED: only the centre owner can save HitPay credentials' using errcode = '42501';
  end if;
  if not exists (select 1 from pay_connections where org_id = p_org) then raise exception 'BAD_VALUE: choose the environment first (live, sandbox or fake)' using errcode = 'P0001'; end if;
  select exists (select 1 from pay_secrets where org_id = p_org and kind = p_kind) into existed;
  insert into pay_secrets(org_id, kind, cipher, key_id, last4, saved_by) values (p_org, p_kind, p_cipher, p_key_id, coalesce(p_last4, ''), p_actor)
  on conflict (org_id, kind) do update set cipher = excluded.cipher, key_id = excluded.key_id, last4 = excluded.last4, saved_by = excluded.saved_by, saved_at = now();
  insert into audit_log(org_id, actor, action, table_name, row_id, after)
  values (p_org, p_actor, 'pay_secret_saved', 'pay_secrets', p_kind, jsonb_build_object('kind', p_kind, 'ends', case when coalesce(p_last4, '') = '' then '' else '...' || p_last4 end, 'replaced', existed));
  return jsonb_build_object('ok', true, 'kind', p_kind, 'ends', case when coalesce(p_last4, '') = '' then '' else '...' || p_last4 end);
end $$;

create or replace function public.pay_secret_remove(p_org uuid, p_actor uuid, p_kind text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  if not exists (select 1 from memberships m where m.org_id = p_org and m.user_id = p_actor and m.role = 'owner' and m.status = 'active') then
    raise exception 'NOT_ALLOWED: only the centre owner can remove HitPay credentials' using errcode = '42501';
  end if;
  delete from pay_secrets where org_id = p_org and kind = p_kind;
  get diagnostics n = row_count;
  if n > 0 then
    update pay_requests set status = 'cancelled' where org_id = p_org and status = 'pending';       -- without a key no link can be completed or checked
    insert into audit_log(org_id, actor, action, table_name, row_id, after) values (p_org, p_actor, 'pay_secret_removed', 'pay_secrets', p_kind, jsonb_build_object('kind', p_kind));
  end if;
  return jsonb_build_object('ok', true, 'removed', n);
end $$;

create or replace function public.pay_secret_read(p_org uuid, p_kind text) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('cipher', s.cipher, 'key_id', s.key_id) from pay_secrets s where s.org_id = p_org and s.kind = p_kind
$$;

-- the webhook address carries the centre's own key; the server finds the centre from it
create or replace function public.pay_conn_lookup(p_hook_key text) returns jsonb
language sql stable security definer set search_path = public as $$
  select jsonb_build_object('org_id', c.org_id, 'environment', c.environment) from pay_connections c where c.hook_key = p_hook_key and length(coalesce(p_hook_key, '')) >= 16
$$;

-- the server's gate for a family's link: the token decides, exactly as for the invoice page
create or replace function public.pay_token_gate(p_token uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare sh record; info jsonb; today date;
begin
  if p_token is null then return null; end if;
  select * into sh from centre_invoice_share where token = p_token;
  if sh.id is null then return null; end if;
  info := pay_info(sh.invoice_id);
  if info is null then return null; end if;
  today := (info->>'today')::date;
  if sh.expires_on is not null and sh.expires_on < today then return null; end if;
  if not (pay_cfg(sh.org_id, today)->>'share_link')::boolean then return null; end if;
  return info;
end $$;

-- take the one open request for an invoice, or make room for a new one. The amount is the invoice's balance NOW (never typed by anyone).
-- { id, amount_cents, reuse, checkout_url }   reuse = an open link for exactly this amount already exists (a second tap shows the same QR)
create or replace function public.pay_request_reserve(p_org uuid, p_invoice uuid, p_by uuid default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare info jsonb := pay_info(p_invoice); r pay_requests; new_id uuid := gen_random_uuid(); c pay_connections;
begin
  if info is null or (info->>'org_id')::uuid <> p_org then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_invoice::text, 21));
  if info->>'reason' = 'paid' then raise exception 'NOT_ALLOWED: that invoice is already paid in full' using errcode = '42501'; end if;
  if not (info->>'available')::boolean then raise exception 'NOT_ALLOWED: online payment isn''t available for that invoice (%)', info->>'reason' using errcode = '42501'; end if;
  update pay_requests set status = 'expired' where invoice_id = p_invoice and status = 'pending' and expires_at <= now();
  select * into r from pay_requests where invoice_id = p_invoice and status = 'pending';
  select * into c from pay_connections where org_id = p_org;
  if r.id is not null then
    if r.amount_cents = (info->>'balance_cents')::bigint and r.environment = c.environment and r.checkout_url is not null then
      perform pay_log(p_org, r.id, 'link_reused', null, null);
      return jsonb_build_object('id', r.id, 'amount_cents', r.amount_cents, 'reuse', true, 'checkout_url', r.checkout_url);
    end if;
    update pay_requests set status = 'cancelled' where id = r.id;                      -- the balance changed (a part payment, a credit note): a fresh link for the new amount
  end if;
  insert into pay_requests(id, org_id, invoice_id, household_id, amount_cents, environment, requested_by)
  values (new_id, p_org, p_invoice, (info->>'household_id')::uuid, (info->>'balance_cents')::bigint, c.environment, p_by);
  return jsonb_build_object('id', new_id, 'amount_cents', (info->>'balance_cents')::bigint, 'reuse', false);
end $$;

create or replace function public.pay_request_finalise(p_id uuid, p_hitpay_request_id text, p_checkout_url text) returns boolean
language plpgsql security definer set search_path = public as $$
declare r pay_requests;
begin
  select * into r from pay_requests where id = p_id and status = 'pending' for update;
  if r.id is null or r.hitpay_request_id is not null then return false; end if;
  if p_checkout_url !~ '^https://' or length(p_checkout_url) > 1000 or length(coalesce(p_hitpay_request_id, '')) not between 8 and 100 then
    raise exception 'BAD_VALUE: that isn''t a payment link' using errcode = 'P0001'; end if;
  update pay_requests set hitpay_request_id = p_hitpay_request_id, checkout_url = p_checkout_url where id = p_id;
  perform pay_log(r.org_id, r.id, 'link_created', r.environment || ' ' || (r.amount_cents)::text || 'c', null);
  return true;
end $$;

create or replace function public.pay_request_fail(p_id uuid, p_detail text) returns boolean
language plpgsql security definer set search_path = public as $$
declare r pay_requests;
begin
  select * into r from pay_requests where id = p_id and status = 'pending' and hitpay_request_id is null for update;
  if r.id is null then return false; end if;
  update pay_requests set status = 'failed' where id = r.id;
  perform pay_log(r.org_id, r.id, 'link_failed', p_detail, null);
  return true;
end $$;

-- a line in the log from the server (bad signatures, the owner's "check the connection"). A bad signature is logged at most once a minute per centre.
create or replace function public.pay_event_note(p_org uuid, p_kind text, p_detail text default null) returns boolean
language plpgsql security definer set search_path = public as $$
begin
  if p_kind not in ('bad_signature', 'refused', 'test') then raise exception 'BAD_VALUE: unknown event' using errcode = 'P0001'; end if;
  if not exists (select 1 from organisations where id = p_org) then return false; end if;
  if p_kind = 'bad_signature' and exists (select 1 from pay_events where org_id = p_org and kind = 'bad_signature' and at > now() - interval '1 minute') then return false; end if;
  perform pay_log(p_org, null, p_kind, p_detail, null);
  return true;
end $$;

create or replace function public.pay_note_check(p_org uuid, p_actor uuid, p_result text) returns boolean
language plpgsql security definer set search_path = public as $$
begin
  if not exists (select 1 from memberships m where m.org_id = p_org and m.user_id = p_actor and m.role = 'owner' and m.status = 'active') then
    raise exception 'NOT_ALLOWED: only the centre owner can check the connection' using errcode = '42501'; end if;
  update pay_connections set last_check_at = now(), last_check_result = left(coalesce(p_result, ''), 80) where org_id = p_org;
  perform pay_log(p_org, null, 'test', left(coalesce(p_result, ''), 80), null);
  return found;
end $$;

-- ---------------------------------------------------------------------------------------------------
-- 7. THE MONEY: HitPay says a payment request was paid (the server has already checked the signature AND asked HitPay's own API)
--    → the same payment the staff "Record payment" button writes (centre_record_payment), once, for the invoice the link was made for.
--    { ok, recorded, duplicate?, needs_attention?, code? }. It never throws for a business reason: the webhook must answer 200 so HitPay stops retrying;
--    anything a person must look at becomes a request in "needs_attention" with a sentence.
-- ---------------------------------------------------------------------------------------------------
create or replace function public.pay_gateway_complete(p_org uuid, p_hitpay_request_id text, p_hitpay_payment_id text, p_amount_cents bigint, p_currency text, p_status text) returns jsonb
language plpgsql security definer set search_path = public, pg_temp as $$
declare r pay_requests; owner_id uuid; res jsonb; today date; tz text; why text; old_claims text := current_setting('request.jwt.claims', true); old_sub text := current_setting('request.jwt.claim.sub', true);
  pay uuid;
begin
  if coalesce(p_hitpay_request_id, '') = '' or coalesce(p_hitpay_payment_id, '') = '' then
    perform pay_log(p_org, null, 'refused', 'missing ids', null); return jsonb_build_object('ok', false, 'recorded', false, 'code', 'bad_payload'); end if;
  select * into r from pay_requests where org_id = p_org and hitpay_request_id = p_hitpay_request_id for update;
  if r.id is null then
    -- not a request of THIS centre (it may belong to another centre, or to nobody we know): never recorded
    perform pay_log(p_org, null, 'refused', case when exists (select 1 from pay_requests x where x.hitpay_request_id = p_hitpay_request_id) then 'request of another centre' else 'unknown request' end, p_hitpay_payment_id);
    return jsonb_build_object('ok', false, 'recorded', false, 'code', 'not_found');
  end if;
  if p_status = 'failed' then
    if r.status = 'pending' then update pay_requests set status = 'failed' where id = r.id; perform pay_log(p_org, r.id, 'failed', 'HitPay reported a failed payment', p_hitpay_payment_id); end if;
    return jsonb_build_object('ok', true, 'recorded', false, 'code', 'failed');
  end if;
  if p_status <> 'completed' then return jsonb_build_object('ok', true, 'recorded', false, 'code', 'ignored'); end if;
  -- replay: the same payment again (or one more payment on a request that is already settled) never records twice
  if r.status = 'completed' or exists (select 1 from pay_requests x where x.org_id = p_org and x.hitpay_payment_id = p_hitpay_payment_id) then
    perform pay_log(p_org, r.id, 'duplicate', case when r.hitpay_payment_id = p_hitpay_payment_id then 'same payment again' else 'another payment on a paid request' end, p_hitpay_payment_id);
    return jsonb_build_object('ok', true, 'recorded', false, 'duplicate', true, 'needs_attention', r.hitpay_payment_id is distinct from p_hitpay_payment_id);
  end if;
  -- what HitPay says was paid must be what we asked for
  if upper(coalesce(p_currency, '')) <> r.currency or p_amount_cents is distinct from r.amount_cents then
    why := 'HitPay reported a different amount than the invoice link asked for. Check the payment in your HitPay dashboard.';
  else
    select o.timezone into tz from organisations o where o.id = p_org;
    today := (now() at time zone coalesce(tz, 'Asia/Singapore'))::date;
    select m.user_id into owner_id from memberships m where m.org_id = p_org and m.role = 'owner' and m.status = 'active'
      order by (m.user_id = (select c.saved_by from pay_connections c where c.org_id = p_org)) desc, m.created_at, m.id limit 1;
    if owner_id is null then why := 'The centre has no active owner to record the payment under.';
    else
      begin
        perform set_config('request.jwt.claims', json_build_object('sub', owner_id, 'role', 'authenticated')::text, true);
        perform set_config('request.jwt.claim.sub', owner_id::text, true);
        res := centre_record_payment(p_org, null, 'other', r.amount_cents, today, 'HitPay ' || right(p_hitpay_payment_id, 24), array[r.invoice_id], null, 'Paid online through HitPay');
        pay := (res->>'payment_id')::uuid;
      exception when others then
        why := 'The payment arrived but could not be recorded: ' || regexp_replace(left(sqlerrm, 220), '^[A-Z_]+: ', '');
      end;
      perform set_config('request.jwt.claims', coalesce(old_claims, ''), true);
      perform set_config('request.jwt.claim.sub', coalesce(old_sub, ''), true);
    end if;
  end if;
  if why is not null then
    update pay_requests set status = 'needs_attention', attention = why, hitpay_payment_id = p_hitpay_payment_id where id = r.id;
    perform pay_log(p_org, r.id, 'needs_attention', why, p_hitpay_payment_id);
    insert into audit_log(org_id, actor, action, table_name, row_id, after) values (p_org, null, 'pay_gateway_attention', 'pay_requests', r.id::text, jsonb_build_object('why', why));
    return jsonb_build_object('ok', true, 'recorded', false, 'needs_attention', true);
  end if;
  update pay_requests set status = 'completed', payment_id = pay, hitpay_payment_id = p_hitpay_payment_id, completed_at = now(), attention = null where id = r.id;
  perform pay_log(p_org, r.id, 'completed', r.amount_cents::text || 'c recorded', p_hitpay_payment_id);
  insert into audit_log(org_id, actor, action, table_name, row_id, after)
  values (p_org, null, 'pay_gateway_recorded', 'pay_requests', r.id::text, jsonb_build_object('payment_id', pay, 'amount_cents', r.amount_cents, 'environment', r.environment, 'via', 'hitpay'));
  return jsonb_build_object('ok', true, 'recorded', true, 'payment_id', pay, 'excess_cents', res->'excess_cents');
end $$;

-- ---------------------------------------------------------------------------------------------------
-- 8. who may call what
-- ---------------------------------------------------------------------------------------------------
do $$
declare f text;
begin
  foreach f in array array['pay_gate(uuid,text)', 'pay_cfg(uuid,date)', 'pay_ready(uuid)', 'pay_info(uuid)', 'pay_log(uuid,uuid,text,text,text)'] loop
    execute format('revoke all on function public.%s from public, anon, authenticated', f);
  end loop;
  foreach f in array array['pay_connect_gate(uuid)', 'pay_connection_get(uuid)', 'pay_connection_set(uuid,text)', 'pay_connection_remove(uuid)', 'pay_requests_list(uuid,int,boolean)', 'pay_request_resolve(uuid,uuid,text)', 'pay_staff_link_gate(uuid)'] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated, service_role', f);
  end loop;
  revoke all on function public.pay_offer(uuid) from public;
  grant execute on function public.pay_offer(uuid) to anon, authenticated, service_role;          -- needs the secret link token; says only whether the button may show
  foreach f in array array['pay_secret_save(uuid,uuid,text,text,text,text)', 'pay_secret_remove(uuid,uuid,text)', 'pay_secret_read(uuid,text)', 'pay_conn_lookup(text)', 'pay_token_gate(uuid)',
    'pay_request_reserve(uuid,uuid,uuid)', 'pay_request_finalise(uuid,text,text)', 'pay_request_fail(uuid,text)', 'pay_event_note(uuid,text,text)', 'pay_note_check(uuid,uuid,text)',
    'pay_gateway_complete(uuid,text,text,bigint,text,text)'] loop
    execute format('revoke all on function public.%s from public, anon, authenticated', f);
    execute format('grant execute on function public.%s to service_role', f);
  end loop;
end $$;

-- ---------------------------------------------------------------------------------------------------
-- 9. the data export catalogue: every table with an org_id is exported or excluded with a reason. family_tools' catalogue + the four tables above (all excluded:
--    the secrets must never leave, and the money itself is in centre_payments, which is exported). Undo = family_tools' catalogue, put back exactly.
-- ---------------------------------------------------------------------------------------------------
create or replace function public.org_export_catalog()
returns table(tbl text, mode text, org_col text, key_col text, key_type text, filter text, cols text[], reason text)
language sql immutable set search_path = public as $$
  select * from (values
  ('organisations', 'include', 'id', 'id', 'uuid', null,
     array['id','trading_name','legal_name','uen','address','kind','preset','status','timezone','currency','reply_to_email','brand_color','created_at'], null),
  ('branches', 'include', 'org_id', 'id', 'uuid', null, array['id','name','address','created_at'], null),
  ('rooms', 'include', 'org_id', 'id', 'uuid', null, array['id','branch_id','name','capacity'], null),
  ('terms', 'include', 'org_id', 'id', 'uuid', null, array['id','name','starts_on','ends_on'], null),
  ('holidays', 'include', 'org_id', 'id', 'uuid', null, array['id','branch_id','name','starts_on','ends_on'], null),
  ('memberships', 'include', 'org_id', 'id', 'uuid', null,
     array['id','display_name','role','permissions','employment_type','status','invited_email','phone','created_at'], null),
  ('tutor_payout_details', 'include', 'org_id', 'id', 'uuid', 't.superseded_at is null and t.cleared_at is null',
     array['id','membership_id','method','bank_name','paynow_id=@mask','account_no=@mask','account_holder=@maskname','created_at'], null),
  ('households', 'include', 'org_id', 'id', 'uuid', null, array['id','name','phone_key','merged_into','created_at'], null),
  ('guardians', 'include', 'org_id', 'id', 'uuid', null, array['id','household_id','name','relation','phone','email','whatsapp_ok','whatsapp_ok_by=@who','whatsapp_ok_at','whatsapp_ok_source','whatsapp_status','created_at'], null),
  ('students', 'include', 'org_id', 'id', 'uuid', null,
     array['id','household_id','name','kind','level','contact','recipient_name','household','location','online_link','pay_by_bank','notes','active','start_date','end_date','created_at'], null),
  ('student_tutors', 'include', 'org_id', 'id', 'uuid', null,
     array['id','student_id','membership_id','since','until','active','created_by=@who','created_at'], null),
  ('recurring_slots', 'include', 'org_id', 'id', 'uuid', null,
     array['id','student_id','student_name=(select s.name from students s where s.id = t.student_id and s.org_id = t.org_id)','taught_by',
           'tutor_name=(select m.display_name from memberships m where m.id = t.taught_by and m.org_id = t.org_id)',
           'session_key','weekday','start_time','end_time','subject','level','split','rate_cents','active','starts_on','stopped_from','created_at'], null),
  ('lessons', 'include', 'org_id', 'id', 'uuid', null,
     array['id','student_id','student_name=(select s.name from students s where s.id = t.student_id and s.org_id = t.org_id)','taught_by',
           'tutor_name=(select m.display_name from memberships m where m.id = t.taught_by and m.org_id = t.org_id)',
           'covered_for','slot_id','session_id','lesson_date','start_time','end_time','subject','level','split','status','attendance','attendance_marked_at',
           'attendance_marked_by=@who','trial','one_off','postponed','slot_date','rate_cents','amount_cents','compensation_cents','charge_note','paid','paid_date',
           'topics','homework','remarks','remarks_at','subject_notes','changed_by_tutor=@who','changed_by_tutor_at','changed_by_tutor_what','changed_by_tutor_reason',
           'changed_from_date','changed_from_start','created_at'], null),
  ('exams', 'include', 'org_id', 'id', 'uuid', null,
     array['id','student_id','student_name=(select s.name from students s where s.id = t.student_id and s.org_id = t.org_id)','subject','exam_date','assessment_type','score','max_score','topics','remarks','created_at'], null),
  ('invoices', 'include', 'org_id', 'id', 'uuid', null,
     array['id','student_id','invoice_no','issued_date','total_cents','status','paid_date','sent_at','data=(t.data - ''html'')','created_at'], null),
  ('centre_invoices', 'include', 'org_id', 'id', 'uuid', null,
     array['id','kind','series','status','number_text','number_seq','imported_number','household_id',
           'household_name=(select h.name from households h where h.id = t.household_id and h.org_id = t.org_id)','student_id',
           'student_name=(select s.name from students s where s.id = t.student_id and s.org_id = t.org_id)','credits_invoice_id','period_start','period_end','issue_date','due_date',
           'gst_registered','gst_rate_bp','gst_inclusive','net_cents','gst_cents','total_cents','reason','void_reason','created_by=@who','created_at','issued_by=@who','issued_at','voided_at'], null),
  ('centre_invoice_lines', 'include', 'org_id', 'id', 'uuid', null,
     array['id','invoice_id','position','lesson_id','student_id','fee_kind','description','qty','unit_cents','line_cents','created_at'], null),
  ('centre_payments', 'include', 'org_id', 'id', 'uuid', null,
     array['id','kind','reverses_payment_id','household_id','household_name=(select h.name from households h where h.id = t.household_id and h.org_id = t.org_id)',
           'method','amount_cents','received_on','reference','payer_name','note','recorded_by=@who','created_at'], null),
  ('centre_payment_allocations', 'include', 'org_id', 'id', 'uuid', null, array['id','payment_id','invoice_id','cents','created_by=@who','created_at'], null),
  ('centre_family_credit', 'include', 'org_id', 'id', 'uuid', null,
     array['id','household_id','kind','handling','cents','payment_id','invoice_id','method','reference','reason','refund_id','created_by=@who','created_at'], null),
  ('centre_deposits', 'include', 'org_id', 'id', 'uuid', null,
     array['id','student_id','household_id','source','mode','percent_bp','first_month_cents','required_cents','taxable','period_start','invoice_id','created_by=@who','created_at'], null),
  ('centre_deposit_ledger', 'include', 'org_id', 'id', 'uuid', null,
     array['id','student_id','deposit_id','kind','cents','taxable','invoice_id','payment_id','allocation_id','refund_id','entry_date','reason','created_by=@who','created_at'], null),
  ('centre_refunds', 'include', 'org_id', 'id', 'uuid', null,
     array['id','kind','student_id','household_id','deposit_id','refund_cents','forfeit_cents','set_off_cents','held_cents','taxable','gst_cents','release_rule','notice_days',
           'notice_given_on','lesson_end','payer_name','reason','requested_by=@who','requested_on','created_at'], null),
  ('centre_refund_events', 'include', 'org_id', 'id', 'uuid', null,
     array['id','refund_id','kind','event_on','method','reference','reason','note','set_off_cents','actor=@who','created_at'], null),
  ('centre_late_fees', 'include', 'org_id', 'id', 'uuid', null,
     array['id','invoice_id','month_no','fee_date','status','fee_cents','base_cents','rule','household_id','student_id','document_id','decided_by=@who','decided_at','reason','created_at'], null),
  ('tutor_pay_rates', 'include', 'org_id', 'id', 'uuid', null,
     array['id','membership_id','student_id','level','method','amount_cents','percent_bp','effective_from','reason','created_by=@who','created_at'], null),
  ('tutor_pay_payments', 'include', 'org_id', 'id', 'uuid', null,
     array['id','kind','reverses_payment_id','membership_id','tutor_name','period_from','period_to','amount_cents','paid_on','method','reference','note','recorded_by=@who','created_at'], null),
  ('tutor_pay_adjustments', 'include', 'org_id', 'id', 'uuid', null,
     array['id','membership_id','kind','amount_cents','effective_on','reason','created_by=@who','created_at'], null),
  ('makeup_credits', 'include', 'org_id', 'id', 'uuid', null,
     array['id','student_id','source','source_lesson_id','reason','earned_on','expires_on','status','created_by=@who','created_at'], null),
  ('makeup_credit_events', 'include', 'org_id', 'id', 'int8', null,
     array['id','credit_id','kind','lesson_id','actor=@who','reason','at'], null),
  ('import_batches', 'include', 'org_id', 'id', 'uuid', null,
     array['id','created_by=@who','created_at','stage','status','counts','undo_until','undone_at','undo_report'], null),
  ('statement_mappings', 'include', 'org_id', 'id', 'uuid', null,
     array['id','name','version','mapping','created_by=@who','created_at'], null),
  ('statement_batches', 'include', 'org_id', 'id', 'uuid', null,
     array['id','account_label','mapping_id','date_from','date_to','n_lines','n_new','n_duplicate','n_skipped','n_auto','n_review','imported_by=@who','imported_at'], null),
  ('statement_lines', 'include', 'org_id', 'id', 'uuid', null,
     array['id','batch_id','row_no','line_date','cents','ref_text','payer_text','bank_ref','reason','created_at'], null),
  ('statement_matches', 'include', 'org_id', 'id', 'uuid', null,
     array['id','batch_id','line_date','cents','kind','rule','household_id','payment_id','auto','confirmed_by=@who','confirmed_at','reversed_at','reversed_by=@who','reverse_reason'], null),
  ('statement_payer_links', 'include', 'org_id', 'id', 'uuid', null,
     array['id','payer_key','household_id','times_used','last_used','created_at'], null),
  ('schedule_requests', 'include', 'org_id', 'id', 'uuid', null,
     array['id','membership_id','kind','student_id','lesson_id','slot_id','reason','status','decision_code','decision_reason','decided_by=@who','decided_at','created_at','expires_at'], null),
  ('email_queue', 'include', 'org_id', 'id', 'uuid', null,
     array['id','kind','invoice_id','payment_id','household_id','guardian_id','reminder_no','status','reason','attempts','not_before','requested_by=@who','requested_at','updated_at'], null),
  ('email_send_log', 'include', 'org_id', 'id', 'int8', null,
     array['id','queue_id','kind','invoice_id','guardian_id','to_masked','template','result','attempt','by_user=@who','at'], null),
  ('wa_queue', 'include', 'org_id', 'id', 'uuid', null,
     array['id','kind','invoice_id','payment_id','lesson_id','household_id','guardian_id','reminder_no','status','reason','attempts','not_before','requested_by=@who','requested_at','updated_at'], null),
  ('wa_send_log', 'include', 'org_id', 'id', 'int8', null,
     array['id','queue_id','kind','invoice_id','lesson_id','guardian_id','to_masked','template','result','attempt','by_user=@who','at'], null),
  ('wa_templates', 'include', 'org_id', 'kind', 'text', null, array['kind','meta_name','language','status','checked_at'], null),
  ('org_counters', 'include', 'org_id', 'series', 'text', null, array['series','next_number','locked','created_at'], null),
  ('org_invite_mail_log', 'include', 'org_id', 'id', 'uuid', null, array['id','membership_id','sent_by=@who','sent_at','status'], null),
  ('materials', 'include', 'org_id', 'id', 'uuid', null, array['id','subject','level','stream','topic','title','kind','file_name','size_bytes','created_at'], null),
  ('org_settings', 'include', 'org_id', 'id', 'uuid', null, array['id','version','schema_version','effective_from','settings','created_by=@who','created_at'], null),
  ('org_plans', 'include', 'org_id', 'id', 'uuid', null,
     array['id','plan_code','base_cents','per_student_cents','effective_from','billing_method','billing_starts_on','first_month_billable_override','billing_start_reason','created_at'], null),
  ('platform_fee_snapshots', 'include', 'org_id', 'month', 'date', null,
     array['month','active_students','billable_students','base_cents','per_student_cents','fee_cents','billable','waived_reason','override_students','computed_at'], null),
  ('support_access_grants', 'include', 'org_id', 'id', 'uuid', null, array['id','granted_by=@who','reason','expires_at','revoked_at','created_at'], null),
  ('tutor_leaves', 'include', 'org_id', 'id', 'uuid', null,
     array['id','membership_id','tutor_name=(select m.display_name from memberships m where m.id = t.membership_id and m.org_id = t.org_id)','status','requested_last_day','requested_at',
           'requested_by=@who','note','decided_at','decided_by=@who','decision_note','last_day','reason','override_reason','pay_ack','pay_outstanding_cents','pay_held_cents','future_lessons',
           'lessons_unassigned','slots_unassigned','started_at','started_by=@who','ended_at','returned_at','cancelled_at','created_at'], null),
  -- ---- excluded, each with the reason that is printed in the export's README
  ('audit_log', 'exclude', 'org_id', 'id', 'int8', null, array[]::text[],
     'The audit log is TutorDeck''s own tamper-evident record of who changed what. It holds copies of whole rows and login ids, and it is never put in a file you can edit; ask TutorDeck support if you need to see it.'),
  ('wa_secrets', 'exclude', 'org_id', 'kind', 'text', null, array[]::text[],
     'Your encrypted WhatsApp access keys. They are write-only: nobody, not even you or TutorDeck staff, can read them back, so they are never put in a file. Your own Meta account has the originals.'),
  ('wa_connections', 'exclude', 'org_id', 'org_id', 'uuid', null, array[]::text[],
     'Your WhatsApp account ids and the key in your webhook address. They are kept in your own Meta account and are never put in a file.'),
  ('centre_invoice_share', 'exclude', 'org_id', 'id', 'uuid', null, array[]::text[],
     'Invoice share links. Anyone holding one link can read that invoice, so the links are never put in a file.'),
  ('org_notifications', 'exclude', 'org_id', 'id', 'uuid', null, array[]::text[],
     'In-app notices addressed to individual users. They are not business records and name login accounts.'),
  ('import_items', 'exclude', 'org_id', 'batch_id', 'uuid', null, array[]::text[],
     'The import''s own bookkeeping (which row each imported line created, and a fingerprint of it) so that an import can be undone. Every row it points to is in its own file; the batch summaries are in import_batches.csv.'),
  ('statement_fingerprints', 'exclude', 'org_id', 'fp', 'text', null, array[]::text[],
     'Scrambled fingerprints of bank-statement lines, kept only so the same statement line is never matched twice. They hold no readable data; the matches themselves are in statement_matches.csv.'),
  ('org_subscriptions', 'exclude', 'org_id', 'org_id', 'uuid', null, array[]::text[],
     'TutorDeck''s billing-provider record for the centre (Stripe customer and subscription ids). You can see these in your own Stripe account; the fee history is in the plan and monthly fee files.'),
  ('family_events', 'include', 'org_id', 'id', 'uuid', null,
     array['id','kind','household_id','household_name=(select h.name from households h where h.id = t.household_id and h.org_id = t.org_id)','other_household_id',
           'other_household_name=(select h.name from households h where h.id = t.other_household_id and h.org_id = t.org_id)','student_ids','guardian_ids','cents','reverses_id','reason','summary','created_by=@who','created_at'], null),
  ('family_hint_dismissals', 'exclude', 'org_id', 'id', 'uuid', null, array[]::text[],
     'Which "possibly the same family" suggestions staff chose to hide. A scrambled key only; nothing a person would read, and no business record.'),
  ('pay_connections', 'exclude', 'org_id', 'org_id', 'uuid', null, array[]::text[],
     'Which HitPay environment your centre uses and the key in your webhook address. The key is part of the address you gave HitPay and is never put in a file.'),
  ('pay_secrets', 'exclude', 'org_id', 'org_id', 'uuid', null, array[]::text[],
     'Your encrypted HitPay API key and webhook salt. They are write-only: nobody, not even you or TutorDeck staff, can read them back, so they are never put in a file. Your own HitPay dashboard has the originals.'),
  ('pay_requests', 'exclude', 'org_id', 'id', 'uuid', null, array[]::text[],
     'The online payment links made for invoices and what happened to each. Every payment that was received is in payments.csv (reference "HitPay ...") and in your own HitPay dashboard; this is only the link bookkeeping.'),
  ('pay_events', 'exclude', 'org_id', 'id', 'bigint', null, array[]::text[],
     'TutorDeck''s own log of online-payment events (link made, payment recorded, a repeat ignored). It holds no card data and no names; the payments themselves are in payments.csv.')
  ) v(tbl, mode, org_col, key_col, key_type, filter, cols, reason)
$$;
