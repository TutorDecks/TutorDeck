-- =====================================================================================================
-- FAMILY TOOLS in Students (owner decisions 2026-11-29)                                  undo: migration_family_tools_down.sql
-- =====================================================================================================
-- Needs the whole chain up to migration_ux2_export.sql (b10_fix before it is fine). Safe to run twice.
--
-- WHAT IT ADDS (plain words): staff can ADD a student to an existing family, MOVE a student to another family, MERGE two families, SPLIT a
-- family (a new family from chosen students), SPLIT A MERGE BACK, and move family CREDIT from one family to another with a reason.
-- The old automatic grouping (siblings who share a phone number) stays as the DEFAULT SUGGESTION: "Possibly the same family" hints with
-- confirm / dismiss. Nothing is ever merged automatically.
--
-- WHAT STAYS WITH THE OLD FAMILY (owner's rule 3): issued invoices, payments, credit notes, refunds and deposit rows already recorded keep the
-- family id they were made with (their own household_id column; this migration never writes to any of them). A move changes ONLY
-- students.household_id (+ the older single-contact fields the student carries). Draft lesson invoices of the families involved are VOIDED with the
-- reason "Family changed" (nothing is lost: the lessons are free again and the next invoice run makes new drafts), so no stale draft is issued.
-- Deposits are recorded per student with the family that paid as a snapshot; that snapshot stays. A deposit TRANSFER between families is NOT built.
--
-- MERGE (rule 4): the surviving family receives the students, the guardians (billing-contact flags kept) and the CREDIT of the absorbed family
-- (two ledger rows of the new kind 'family_transfer': minus on the absorbed family, plus on the survivor). The absorbed family's row stays,
-- marked merged_into = survivor, because the money documents point at it. Reason required. UNDO ("split back") is a new action, allowed only
-- while nothing was invoiced, paid or moved for the survivor after the merge.
--
-- WHO MAY CALL: exactly the Students gate (staff_students_gate): an active owner, or staff with manage_students, of a CENTRE. A tutor, a parent, a
-- solo organisation, a stranger: NOT_FOUND. Staff without manage_students: NOT_ALLOWED. Moving credit between families also needs the owner or
-- record_payments. Solo tutors' simple household is not touched by anything here (the gate refuses solo organisations; their trigger is unchanged).
--
-- AUDIT: every action writes one audit_log row with ids and counts only (no names, no phone numbers, no email, no reason text) and one family_events
-- row (which has the reason, for the family's history). The guardians / students / households rows are updated with the generic row audit
-- paused, because that copy would hold raw phone numbers; the money tables stay audited as always (their free text is redacted there).
--
-- NEW: households.merged_into · family_events (append-only history, reasons, ids) · family_hint_dismissals (hashes only) · credit kind 'family_transfer'
-- FUNCTIONS (new): family_list, family_get, family_hints, family_dismiss_hint, family_merge_preview, family_move_preview, family_move_student,
--   family_merge, family_split, family_merge_undo, family_transfer_credit + internal helpers.  REPLACED: org_export_catalog() only.
-- =====================================================================================================

alter table public.households add column if not exists merged_into uuid;   -- set on the ABSORBED family while a merge stands (no FK on purpose: org delete clears rows in any order)
create index if not exists households_merged_into on public.households(org_id, merged_into) where merged_into is not null;

-- ---------------------------------------------------------------------------------------------------
-- the credit ledger learns 'family_transfer' (either sign: out of one family, into another)
-- ---------------------------------------------------------------------------------------------------
do $$
begin
  if not exists (select 1 from pg_constraint where conname = 'centre_family_credit_kind_fam') then
    alter table public.centre_family_credit drop constraint if exists centre_family_credit_kind_s5b;
    alter table public.centre_family_credit add constraint centre_family_credit_kind_fam
      check (kind in ('overpayment', 'credit_note_excess', 'payment_reversal', 'excess_release', 'refund', 'applied', 'application_undone', 'family_transfer'));
  end if;
  if not exists (select 1 from pg_constraint where conname = 'centre_family_credit_sign_fam') then
    alter table public.centre_family_credit drop constraint if exists centre_family_credit_sign_s5b;
    alter table public.centre_family_credit add constraint centre_family_credit_sign_fam
      check (kind = 'family_transfer' or (kind in ('overpayment', 'credit_note_excess', 'application_undone')) = (cents > 0));
  end if;
end $$;

-- ---------------------------------------------------------------------------------------------------
-- tables: the family history and the dismissed hints. No policy at all: browsers never touch them, only the functions below do.
-- ---------------------------------------------------------------------------------------------------
create table if not exists public.family_events (
  id                 uuid primary key default gen_random_uuid(),
  org_id             uuid not null references public.organisations(id) on delete cascade,
  kind               text not null check (kind in ('move', 'merge', 'split', 'merge_undo', 'credit_transfer')),
  household_id       uuid,                      -- move: the family left · merge: the survivor · split: the original · merge_undo: the survivor · credit_transfer: from
  other_household_id uuid,                      -- move: the family joined · merge: the absorbed · split: the new family · merge_undo: the absorbed · credit_transfer: to
  student_ids        uuid[] not null default '{}',
  guardian_ids       uuid[] not null default '{}',
  cents              bigint,                    -- merge / credit_transfer: the credit moved
  reverses_id        uuid,                      -- merge_undo: the merge it reverses (a merge can be reversed once)
  reason             text,                      -- typed by staff; shown in the family's history; never copied into the audit log
  summary            jsonb not null default '{}'::jsonb,   -- counts only
  created_by         uuid default auth.uid(),
  created_at         timestamptz not null default now(),
  unique (id, org_id),
  unique (reverses_id),
  check ((kind = 'merge_undo') = (reverses_id is not null))
);
create index if not exists family_events_org on public.family_events(org_id, created_at desc);
create index if not exists family_events_hh on public.family_events(org_id, household_id);

create table if not exists public.family_hint_dismissals (
  id           uuid primary key default gen_random_uuid(),
  org_id       uuid not null references public.organisations(id) on delete cascade,
  hint_key     text not null,                   -- md5 of the family ids + the shared phone: no number is stored
  dismissed_by uuid default auth.uid(),
  created_at   timestamptz not null default now(),
  unique (org_id, hint_key)
);
alter table public.family_events enable row level security;
alter table public.family_hint_dismissals enable row level security;
revoke all on table public.family_events, public.family_hint_dismissals from anon, authenticated;

create or replace function public.family_append_only() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if tg_op = 'DELETE' and centre_money_deleting(old.org_id) then return old; end if;
  raise exception '% is append-only', tg_table_name using errcode = '42501';
end $$;
drop trigger if exists family_events_append_only on public.family_events;
create trigger family_events_append_only before update or delete on public.family_events for each row execute function public.family_append_only();
drop trigger if exists family_hints_append_only on public.family_hint_dismissals;
create trigger family_hints_append_only before update or delete on public.family_hint_dismissals for each row execute function public.family_append_only();

-- ---------------------------------------------------------------------------------------------------
-- internal helpers (no browser may call them)
-- ---------------------------------------------------------------------------------------------------
-- a family that exists in this centre and is not absorbed; anything else is "not found"
create or replace function public.family_must_exist(p_org uuid, p_hh uuid, p_allow_merged boolean default false) returns households
language plpgsql stable security definer set search_path = public as $$
declare h households;
begin
  select * into h from households x where x.id = p_hh and x.org_id = p_org;
  if h.id is null or (h.merged_into is not null and not p_allow_merged) then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  return h;
end $$;

create or replace function public.family_reason(p_reason text, p_required boolean) returns text
language plpgsql immutable set search_path = public as $$
declare r text := nullif(btrim(coalesce(p_reason, '')), '');
begin
  if r is null and p_required then raise exception 'REASON_REQUIRED: say why (a few words are enough)' using errcode = 'P0001'; end if;
  if r is not null and length(r) > 300 then raise exception 'BAD_VALUE: the reason is too long (300 characters at most)' using errcode = 'P0001'; end if;
  return r;
end $$;

-- the family's main contact is its first guardian; students carry a copy (students.contact / recipient_name) that older readers use
create or replace function public.family_sync_contact(p_org uuid, p_hh uuid, p_students uuid[]) returns void
language plpgsql security definer set search_path = public as $$
declare g record;
begin
  select x.name, x.phone into g from guardians x where x.org_id = p_org and x.household_id = p_hh order by x.created_at, x.id limit 1;
  update students set contact = g.phone, recipient_name = g.name where org_id = p_org and id = any(p_students);
end $$;

-- lesson drafts that a family change makes stale: the two families' drafts (sibling discounts depend on who is in the family) and the students' own
create or replace function public.family_stale_drafts(p_org uuid, p_hhs uuid[], p_students uuid[]) returns setof uuid
language sql stable security definer set search_path = public as $$
  select i.id from centre_invoices i
   where i.org_id = p_org and i.kind = 'lesson' and i.status = 'draft' and (i.household_id = any(p_hhs) or i.student_id = any(p_students))
$$;

create or replace function public.family_void_drafts(p_org uuid, p_hhs uuid[], p_students uuid[]) returns int
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  with v as (
    update centre_invoices set status = 'void', void_reason = 'Family changed: run the invoice run again', voided_at = now()
     where org_id = p_org and id in (select family_stale_drafts(p_org, p_hhs, p_students)) returning 1)
  select count(*) into n from v;
  return n;
end $$;

-- a family's summary: used by every screen and by the confirmation screens (names and counts; never a phone number)
create or replace function public.family_card(p_org uuid, p_hh uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare h households; res jsonb; grp uuid[];
begin
  select * into h from households x where x.id = p_hh and x.org_id = p_org;
  if h.id is null then return null; end if;
  select array_agg(x.id) into grp from households x where x.org_id = p_org and (x.id = p_hh or x.merged_into = p_hh);
  select jsonb_build_object(
    'id', h.id, 'name', h.name, 'merged_into', h.merged_into,
    'students', coalesce((select jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name, 'ended', s.end_date is not null and s.end_date < (now() at time zone o.timezone)::date) order by lower(s.name), s.id)
                            from students s where s.org_id = p_org and s.household_id = p_hh), '[]'::jsonb),
    'guardians', (select count(*) from guardians g where g.org_id = p_org and g.household_id = p_hh),
    'billing_contacts', (select count(*) from guardians g where g.org_id = p_org and g.household_id = p_hh and g.billing_contact),
    'open_invoices', (select count(*) from centre_invoices i, lateral centre_balance_rows(p_org, array[i.id]) b
                       where i.org_id = p_org and i.household_id = p_hh and i.status = 'issued' and i.kind <> 'credit_note' and b.balance_cents > 0),
    'lesson_drafts', (select count(*) from centre_invoices i where i.org_id = p_org and i.household_id = p_hh and i.kind = 'lesson' and i.status = 'draft'),
    'credit_cents', centre_credit_balance(p_org, p_hh),
    'deposits_held_cents', coalesce((select sum(greatest(centre_deposit_held_cents(p_org, d.student_id), 0)) from centre_deposits d where d.org_id = p_org and d.household_id = any(grp)), 0))
    into res from organisations o where o.id = p_org;
  return res;
end $$;

-- every family with at least one student and the phone digits of its guardians; the hint groups are the numbers shared by two or more families
create or replace function public.family_hint_rows(p_org uuid) returns table(hint_key text, phone_key text, hids uuid[])
language sql stable security definer set search_path = public as $$
  with fam as (select h.id from households h where h.org_id = p_org and h.merged_into is null
                  and exists (select 1 from students s where s.org_id = p_org and s.household_id = h.id)),
       pk as (select distinct g.household_id as hid, org_phone_key(g.phone) as k from guardians g
                join fam on fam.id = g.household_id where g.org_id = p_org and org_phone_key(g.phone) is not null),
       grp as (select k, array_agg(hid order by hid) as hids from pk group by k having count(*) > 1)
  select md5(array_to_string(grp.hids, ',') || ':' || grp.k), grp.k, grp.hids from grp
   where not exists (select 1 from family_hint_dismissals d where d.org_id = p_org and d.hint_key = md5(array_to_string(grp.hids, ',') || ':' || grp.k))
$$;

-- take a household away if nothing at all points at it (no student, no money document, no deposit, no merge). The foreign keys decide.
create or replace function public.family_prune(p_org uuid, p_hh uuid) returns boolean
language plpgsql security definer set search_path = public as $$
declare ok boolean := false;
begin
  if exists (select 1 from students s where s.org_id = p_org and s.household_id = p_hh)
     or exists (select 1 from households x where x.org_id = p_org and x.merged_into = p_hh)
     or exists (select 1 from households x where x.org_id = p_org and x.id = p_hh and x.merged_into is not null) then
    return false;
  end if;
  begin
    delete from households where org_id = p_org and id = p_hh;     -- its guardians go with it (on delete cascade)
    ok := found;
  exception when foreign_key_violation then ok := false;           -- invoices, payments, credit, deposits, refunds, e-mails keep the family alive
  end;
  return ok;
end $$;

-- moves credit between two families (two ledger rows). The ledger's own guard refuses to take a family below zero.
create or replace function public.family_move_credit(p_org uuid, p_from uuid, p_to uuid, p_cents bigint, p_reason text) returns void
language plpgsql security definer set search_path = public as $$
begin
  if p_cents is null or p_cents <= 0 then return; end if;
  insert into centre_family_credit(org_id, household_id, kind, cents, reason) values (p_org, p_from, 'family_transfer', -p_cents, p_reason);
  insert into centre_family_credit(org_id, household_id, kind, cents, reason) values (p_org, p_to,   'family_transfer',  p_cents, p_reason);
end $$;

-- the one place that records an action: the family_events row and the audit row (ids and counts only)
create or replace function public.family_log(p_org uuid, p_kind text, p_hh uuid, p_other uuid, p_students uuid[], p_guardians uuid[], p_cents bigint,
                                             p_reverses uuid, p_reason text, p_summary jsonb) returns uuid
language plpgsql security definer set search_path = public as $$
declare ev uuid;
begin
  insert into family_events(org_id, kind, household_id, other_household_id, student_ids, guardian_ids, cents, reverses_id, reason, summary)
  values (p_org, p_kind, p_hh, p_other, coalesce(p_students, '{}'), coalesce(p_guardians, '{}'), p_cents, p_reverses, p_reason, coalesce(p_summary, '{}'::jsonb)) returning id into ev;
  insert into audit_log(org_id, actor, action, table_name, row_id, before, after)
  values (p_org, auth.uid(), 'family_' || p_kind, 'family_events', ev::text, null,
          jsonb_build_object('household', p_hh, 'other_household', p_other, 'students', coalesce(cardinality(p_students), 0), 'guardians', coalesce(cardinality(p_guardians), 0),
                             'cents', p_cents, 'reverses', p_reverses, 'has_reason', p_reason is not null) || coalesce(p_summary, '{}'::jsonb));
  return ev;
end $$;

-- what a change to these families / students leaves alone and what it voids (the confirmation screens show it)
create or replace function public.family_impacts(p_org uuid, p_hhs uuid[], p_students uuid[]) returns jsonb
language plpgsql stable security definer set search_path = public as $$
begin
  return jsonb_build_object(
    'drafts_to_void', (select count(*) from family_stale_drafts(p_org, p_hhs, p_students)),
    'issued_invoices_stay', (select count(*) from centre_invoices i where i.org_id = p_org and i.status = 'issued' and i.kind <> 'credit_note'
                               and (i.household_id = any(p_hhs) or i.student_id = any(p_students))
                               and (p_students is null or cardinality(p_students) = 0 or i.student_id = any(p_students)
                                    or exists (select 1 from centre_invoice_lines l where l.org_id = p_org and l.invoice_id = i.id and l.student_id = any(p_students)))),
    'deposits_stay_cents', coalesce((select sum(greatest(centre_deposit_held_cents(p_org, d.student_id), 0)) from centre_deposits d
                                      where d.org_id = p_org and d.student_id = any(p_students)), 0),
    'other_drafts_left', (select count(*) from centre_invoices i where i.org_id = p_org and i.status = 'draft' and i.kind <> 'lesson'
                            and (i.household_id = any(p_hhs) or i.student_id = any(p_students))));
end $$;

-- ---------------------------------------------------------------------------------------------------
-- 1. the Families view: search + paging
-- ---------------------------------------------------------------------------------------------------
create or replace function public.family_list(p_org uuid, p_q text default null, p_page int default 1, p_size int default 25) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare today date := staff_students_gate(p_org); q text := nullif(btrim(coalesce(p_q, '')), ''); pat text; dig text; pg int; sz int; res jsonb;
begin
  if q is not null and length(q) > 100 then raise exception 'BAD_SEARCH: search for at most 100 characters' using errcode = 'P0001'; end if;
  sz := least(greatest(coalesce(p_size, 25), 1), 100); pg := greatest(coalesce(p_page, 1), 1);
  if q is not null then
    pat := '%' || replace(replace(replace(q, '\', '\\'), '%', '\%'), '_', '\_') || '%';
    dig := nullif(regexp_replace(q, '\D', '', 'g'), '');
    if q !~ '^[0-9+()\s-]+$' or length(coalesce(dig, '')) < 3 then dig := null; else dig := org_phone_key(q); end if;     -- "+65 9123 4567" finds "9123 4567" (the country code is ignored, as in the hints)
  end if;
  with hinted as (select unnest(hids) as hid from family_hint_rows(p_org)),
  matched as (
    select h.id, h.name from households h
     where h.org_id = p_org and h.merged_into is null and exists (select 1 from students s0 where s0.org_id = p_org and s0.household_id = h.id)
       and (q is null or h.name ilike pat
            or exists (select 1 from students s where s.org_id = p_org and s.household_id = h.id and (s.name ilike pat or s.level ilike pat))
            or exists (select 1 from guardians g where g.org_id = p_org and g.household_id = h.id
                         and (g.name ilike pat or g.email ilike pat or g.phone ilike pat
                              or (dig is not null and coalesce(org_phone_key(g.phone), '') like '%' || dig || '%'))))),
  page as (select * from matched order by lower(name), id limit sz offset (pg - 1) * sz)
  select jsonb_build_object('org_id', p_org, 'today', today, 'page', pg, 'size', sz, 'total', (select count(*) from matched),
    'hints', (select count(*) from family_hint_rows(p_org)),
    'rows', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'name', p.name,
        'students', (select coalesce(jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name) order by lower(s.name), s.id), '[]'::jsonb) from students s where s.org_id = p_org and s.household_id = p.id),
        'guardian_name', (select g.name from guardians g where g.org_id = p_org and g.household_id = p.id order by g.created_at, g.id limit 1),
        'guardian_phone', (select g.phone from guardians g where g.org_id = p_org and g.household_id = p.id order by g.created_at, g.id limit 1),
        'guardians', (select count(*) from guardians g where g.org_id = p_org and g.household_id = p.id),
        'possibly_same', exists (select 1 from hinted x where x.hid = p.id)) order by lower(p.name), p.id) from page p), '[]'::jsonb))
    into res;
  return res;
end $$;

-- ---------------------------------------------------------------------------------------------------
-- 2. one family: the card, its guardians (names, relation, which are billing contacts) and its history
-- ---------------------------------------------------------------------------------------------------
create or replace function public.family_get(p_org uuid, p_household uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare today date := staff_students_gate(p_org); h households;
begin
  h := family_must_exist(p_org, p_household, true);
  return jsonb_build_object('today', today, 'family', family_card(p_org, p_household),
    'guardians', coalesce((select jsonb_agg(jsonb_build_object('id', g.id, 'name', g.name, 'relation', g.relation, 'phone', g.phone, 'email', g.email, 'billing_contact', g.billing_contact)
                                              order by g.created_at, g.id) from guardians g where g.org_id = p_org and g.household_id = p_household), '[]'::jsonb),
    'absorbed', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'name', x.name) order by x.name) from households x where x.org_id = p_org and x.merged_into = p_household), '[]'::jsonb),
    'hint', exists (select 1 from family_hint_rows(p_org) r where p_household = any(r.hids)),
    'history', coalesce((select jsonb_agg(jsonb_build_object('id', e.id, 'kind', e.kind, 'at', e.created_at, 'reason', e.reason, 'students', cardinality(e.student_ids),
                           'guardians', cardinality(e.guardian_ids), 'cents', e.cents, 'reverses_id', e.reverses_id, 'household_id', e.household_id, 'other_household_id', e.other_household_id,
                           'undone', exists (select 1 from family_events u where u.org_id = p_org and u.reverses_id = e.id),
                           'can_undo', e.kind = 'merge' and not exists (select 1 from family_events u where u.org_id = p_org and u.reverses_id = e.id))
                         order by e.created_at desc, e.id)
                         from (select * from family_events x where x.org_id = p_org and (x.household_id = p_household or x.other_household_id = p_household)
                                order by x.created_at desc, x.id limit 20) e), '[]'::jsonb));
end $$;

-- ---------------------------------------------------------------------------------------------------
-- 3. "Possibly the same family": families that share a guardian's phone number. A suggestion only.
-- ---------------------------------------------------------------------------------------------------
create or replace function public.family_hints(p_org uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare today date := staff_students_gate(p_org);
begin
  return jsonb_build_object('today', today, 'hints', coalesce((
    select jsonb_agg(jsonb_build_object('key', r.hint_key, 'phone_end', right(r.phone_key, 3),
             'families', (select jsonb_agg(jsonb_build_object('id', h.id, 'name', h.name,
                            'students', (select coalesce(jsonb_agg(s.name order by lower(s.name)), '[]'::jsonb) from students s where s.org_id = p_org and s.household_id = h.id)) order by h.name, h.id)
                           from households h where h.org_id = p_org and h.id = any(r.hids))) order by r.phone_key)
      from family_hint_rows(p_org) r), '[]'::jsonb));
end $$;

create or replace function public.family_dismiss_hint(p_org uuid, p_key text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare today date := staff_students_gate(p_org); r record;
begin
  select * into r from family_hint_rows(p_org) x where x.hint_key = p_key;
  if r.hint_key is null then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  insert into family_hint_dismissals(org_id, hint_key) values (p_org, p_key) on conflict (org_id, hint_key) do nothing;
  insert into audit_log(org_id, actor, action, table_name, row_id, before, after)
  values (p_org, auth.uid(), 'family_hint_dismissed', 'family_hint_dismissals', p_key, null, jsonb_build_object('families', cardinality(r.hids)));
  return jsonb_build_object('dismissed', true);
end $$;

-- ---------------------------------------------------------------------------------------------------
-- 4. previews: what a merge / a move or split will do (nothing is written)
-- ---------------------------------------------------------------------------------------------------
create or replace function public.family_merge_preview(p_org uuid, p_keep uuid, p_absorb uuid) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare today date := staff_students_gate(p_org); a households; b households; ca jsonb; cb jsonb; blocker text;
begin
  a := family_must_exist(p_org, p_keep); b := family_must_exist(p_org, p_absorb);
  if p_keep = p_absorb then raise exception 'BAD_VALUE: choose two different families' using errcode = 'P0001'; end if;
  ca := family_card(p_org, p_keep); cb := family_card(p_org, p_absorb);
  if centre_credit_reserved(p_org, p_absorb) > 0 then blocker := 'A refund of the credit of ' || b.name || ' is waiting for approval; finish or cancel it first'; end if;
  return jsonb_build_object('today', today, 'keep', ca, 'absorb', cb, 'blocker', blocker,
    'will_move', jsonb_build_object('students', jsonb_array_length(cb->'students'), 'guardians', (cb->>'guardians')::int, 'billing_contacts', (cb->>'billing_contacts')::int,
                                    'credit_cents', (cb->>'credit_cents')::bigint, 'deposits_held_cents', (cb->>'deposits_held_cents')::bigint, 'open_invoices', (cb->>'open_invoices')::int),
    'after', jsonb_build_object('students', jsonb_array_length(ca->'students') + jsonb_array_length(cb->'students'),
                                'credit_cents', (ca->>'credit_cents')::bigint + (cb->>'credit_cents')::bigint,
                                'deposits_held_cents', (ca->>'deposits_held_cents')::bigint + (cb->>'deposits_held_cents')::bigint,
                                'billing_contacts', (ca->>'billing_contacts')::int + (cb->>'billing_contacts')::int),
    'impacts', family_impacts(p_org, array[p_keep, p_absorb], '{}'::uuid[]));
end $$;

-- p_to = null: the students would leave for a NEW family (a split)
create or replace function public.family_move_preview(p_org uuid, p_students uuid[], p_to uuid default null) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare today date := staff_students_gate(p_org); ids uuid[]; froms uuid[]; n int;
begin
  select array_agg(distinct x) into ids from unnest(coalesce(p_students, '{}')) x;
  if ids is null then raise exception 'BAD_VALUE: choose at least one student' using errcode = 'P0001'; end if;
  select count(*), array_agg(distinct s.household_id) into n, froms from students s where s.org_id = p_org and s.id = any(ids);
  if n <> cardinality(ids) then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  if p_to is not null then perform family_must_exist(p_org, p_to); end if;
  return jsonb_build_object('today', today,
    'students', (select jsonb_agg(jsonb_build_object('id', s.id, 'name', s.name, 'household_id', s.household_id) order by lower(s.name), s.id) from students s where s.org_id = p_org and s.id = any(ids)),
    'from', (select jsonb_agg(family_card(p_org, f)) from unnest(froms) f where f is not null),
    'to', case when p_to is null then null else family_card(p_org, p_to) end,
    'impacts', family_impacts(p_org, coalesce(froms, '{}') || coalesce(array[p_to], '{}'), ids));
end $$;

-- ---------------------------------------------------------------------------------------------------
-- 5. ADD / MOVE a student into an existing family
-- ---------------------------------------------------------------------------------------------------
create or replace function public.family_move_student(p_org uuid, p_student uuid, p_to uuid, p_reason text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare today date := staff_students_gate(p_org); s students; why text := family_reason(p_reason, false); old uuid; nv int; ev uuid; pruned boolean;
begin
  perform pg_advisory_xact_lock(hashtextextended(p_org::text || ':families', 11));
  select * into s from students x where x.id = p_student and x.org_id = p_org;
  if s.id is null then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  perform family_must_exist(p_org, p_to);
  old := s.household_id;
  if old is not distinct from p_to then
    return jsonb_build_object('changed', false, 'household_id', p_to);                    -- already there: nothing to do (safe to repeat)
  end if;
  nv := family_void_drafts(p_org, array[old, p_to], array[p_student]);                    -- money tables first: they keep their normal audit
  perform set_config('td.skip_audit', '1', true);                                          -- the row copy would hold phone numbers; the summary below has ids and counts
  update students set household_id = p_to where id = p_student and org_id = p_org;
  perform family_sync_contact(p_org, p_to, array[p_student]);
  pruned := case when old is null then false else family_prune(p_org, old) end;
  perform set_config('td.skip_audit', '', true);
  ev := family_log(p_org, 'move', old, p_to, array[p_student], '{}', null, null, why, jsonb_build_object('drafts_voided', nv, 'old_family_removed', pruned));
  return jsonb_build_object('changed', true, 'event_id', ev, 'household_id', p_to, 'from_household_id', old, 'drafts_voided', nv, 'old_family_removed', pruned);
end $$;

-- ---------------------------------------------------------------------------------------------------
-- 6. SPLIT: a new family from chosen students (and the guardians that go with them)
-- ---------------------------------------------------------------------------------------------------
create or replace function public.family_split(p_org uuid, p_household uuid, p_students uuid[], p_guardians uuid[] default '{}', p_name text default null, p_reason text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare today date := staff_students_gate(p_org); h households; why text := family_reason(p_reason, false); nm text := nullif(btrim(coalesce(p_name, '')), '');
        sids uuid[]; gids uuid[]; nh uuid := gen_random_uuid(); stay int; nv int; ev uuid; pk text;
begin
  perform pg_advisory_xact_lock(hashtextextended(p_org::text || ':families', 11));
  h := family_must_exist(p_org, p_household);
  if nm is null then raise exception 'BAD_VALUE: give the new family a name' using errcode = 'P0001'; end if;
  if length(nm) > 120 then raise exception 'BAD_VALUE: the family name is too long (120 characters at most)' using errcode = 'P0001'; end if;
  select array_agg(distinct x) into sids from unnest(coalesce(p_students, '{}')) x;
  select array_agg(distinct x) into gids from unnest(coalesce(p_guardians, '{}')) x;
  if sids is null then raise exception 'BAD_VALUE: choose at least one student for the new family' using errcode = 'P0001'; end if;
  if (select count(*) from students s where s.org_id = p_org and s.household_id = p_household and s.id = any(sids)) <> cardinality(sids) then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  if gids is not null and (select count(*) from guardians g where g.org_id = p_org and g.household_id = p_household and g.id = any(gids)) <> cardinality(gids) then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  select count(*) into stay from students s where s.org_id = p_org and s.household_id = p_household and not (s.id = any(sids));
  if stay = 0 then raise exception 'SPLIT_ALL: leave at least one student in the original family (to put everyone in another family use Move)' using errcode = 'P0001'; end if;
  nv := family_void_drafts(p_org, array[p_household], sids);
  perform set_config('td.skip_audit', '1', true);
  select org_phone_key(g.phone) into pk from guardians g where g.org_id = p_org and g.id = any(coalesce(gids, '{}')) and org_phone_key(g.phone) is not null order by g.created_at, g.id limit 1;
  insert into households(id, org_id, name, phone_key) values (nh, p_org, nm, pk);
  if gids is not null then update guardians set household_id = nh where org_id = p_org and id = any(gids); end if;
  update students set household_id = nh where org_id = p_org and id = any(sids);
  perform family_sync_contact(p_org, nh, sids);
  perform family_sync_contact(p_org, p_household, array(select s.id from students s where s.org_id = p_org and s.household_id = p_household and s.contact is null));
  perform set_config('td.skip_audit', '', true);
  ev := family_log(p_org, 'split', p_household, nh, sids, coalesce(gids, '{}'), null, null, why, jsonb_build_object('drafts_voided', nv));
  return jsonb_build_object('event_id', ev, 'household_id', nh, 'students', cardinality(sids), 'guardians', coalesce(cardinality(gids), 0), 'drafts_voided', nv);
end $$;

-- ---------------------------------------------------------------------------------------------------
-- 7. MERGE two families (reason required)
-- ---------------------------------------------------------------------------------------------------
-- p_expect (optional) = what the confirmation screen showed: {"students": n, "credit_cents": n}. If the family changed meanwhile: STALE.
create or replace function public.family_merge(p_org uuid, p_keep uuid, p_absorb uuid, p_reason text, p_expect jsonb default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare today date := staff_students_gate(p_org); a households; b households; why text := family_reason(p_reason, true); sids uuid[]; gids uuid[]; bal bigint; nv int; ev uuid;
begin
  perform pg_advisory_xact_lock(hashtextextended(p_org::text || ':families', 11));
  a := family_must_exist(p_org, p_keep); b := family_must_exist(p_org, p_absorb);
  if p_keep = p_absorb then raise exception 'BAD_VALUE: choose two different families' using errcode = 'P0001'; end if;
  if centre_credit_reserved(p_org, p_absorb) > 0 then raise exception 'REFUND_PENDING: a refund of this family''s credit is waiting for approval; finish or cancel it first' using errcode = 'P0001'; end if;
  select array_agg(s.id order by s.id) into sids from students s where s.org_id = p_org and s.household_id = p_absorb;
  select array_agg(g.id order by g.created_at, g.id) into gids from guardians g where g.org_id = p_org and g.household_id = p_absorb;
  bal := centre_credit_balance(p_org, p_absorb);
  if p_expect is not null and ((p_expect ? 'students' and (p_expect->>'students')::int is distinct from coalesce(cardinality(sids), 0))
                               or (p_expect ? 'credit_cents' and (p_expect->>'credit_cents')::bigint is distinct from bal)) then
    raise exception 'STALE: this family changed since you opened the confirmation; open it again' using errcode = 'P0001';
  end if;
  nv := family_void_drafts(p_org, array[p_keep, p_absorb], coalesce(sids, '{}'));
  perform family_move_credit(p_org, p_absorb, p_keep, bal, 'Families merged');
  perform set_config('td.skip_audit', '1', true);
  -- the survivor's own first guardian stays the family's main contact: moved guardians are stamped after it, in their old order
  if gids is not null then
    update guardians g set household_id = p_keep, created_at = clock_timestamp() + (o.n * interval '1 microsecond')
      from (select id, row_number() over (order by created_at, id) as n from guardians where org_id = p_org and id = any(gids)) o
     where g.org_id = p_org and g.id = o.id;
  end if;
  update students set household_id = p_keep where org_id = p_org and id = any(coalesce(sids, '{}'));
  update households set merged_into = p_keep where id = p_absorb and org_id = p_org;
  perform family_sync_contact(p_org, p_keep, coalesce(sids, '{}'));
  perform set_config('td.skip_audit', '', true);
  ev := family_log(p_org, 'merge', p_keep, p_absorb, coalesce(sids, '{}'), coalesce(gids, '{}'), bal, null, why, jsonb_build_object('drafts_voided', nv));
  return jsonb_build_object('event_id', ev, 'household_id', p_keep, 'students', coalesce(cardinality(sids), 0), 'guardians', coalesce(cardinality(gids), 0), 'credit_cents', bal, 'drafts_voided', nv);
end $$;

-- ---------------------------------------------------------------------------------------------------
-- 8. UNDO a merge ("split back"): a NEW action, only while nothing happened to the survivor after the merge
-- ---------------------------------------------------------------------------------------------------
create or replace function public.family_merge_undo(p_org uuid, p_event uuid, p_reason text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare today date := staff_students_gate(p_org); why text := family_reason(p_reason, true); e family_events; nv int; ev uuid; b households;
begin
  perform pg_advisory_xact_lock(hashtextextended(p_org::text || ':families', 11));
  select * into e from family_events x where x.id = p_event and x.org_id = p_org and x.kind = 'merge';
  if e.id is null then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  if exists (select 1 from family_events u where u.org_id = p_org and u.reverses_id = e.id) then
    raise exception 'ALREADY_UNDONE: this merge was already split back' using errcode = 'P0001'; end if;
  select * into b from households x where x.id = e.other_household_id and x.org_id = p_org;
  if b.id is null or b.merged_into is distinct from e.household_id then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  if exists (select 1 from centre_invoices i where i.org_id = p_org and i.household_id = e.household_id and i.created_at > e.created_at)
     or exists (select 1 from centre_payments p where p.org_id = p_org and p.household_id = e.household_id and p.created_at > e.created_at)
     or exists (select 1 from centre_family_credit c where c.org_id = p_org and c.household_id = e.household_id and c.created_at > e.created_at and c.kind <> 'family_transfer')
     or exists (select 1 from family_events x where x.org_id = p_org and x.id <> e.id and x.created_at > e.created_at
                  and (x.household_id in (e.household_id, e.other_household_id) or x.other_household_id in (e.household_id, e.other_household_id))) then
    raise exception 'UNDO_BLOCKED: the merged family was invoiced, paid or changed after the merge, so it can no longer be split back' using errcode = 'P0001';
  end if;
  if (select count(*) from students s where s.org_id = p_org and s.household_id = e.household_id and s.id = any(e.student_ids)) <> cardinality(e.student_ids)
     or (select count(*) from guardians g where g.org_id = p_org and g.household_id = e.household_id and g.id = any(e.guardian_ids)) <> cardinality(e.guardian_ids) then
    raise exception 'UNDO_BLOCKED: some of those students or guardians are no longer in the merged family' using errcode = 'P0001';
  end if;
  nv := family_void_drafts(p_org, array[e.household_id, e.other_household_id], e.student_ids);
  perform family_move_credit(p_org, e.household_id, e.other_household_id, coalesce(e.cents, 0), 'Merge split back');
  perform set_config('td.skip_audit', '1', true);
  update guardians set household_id = e.other_household_id where org_id = p_org and id = any(e.guardian_ids);
  update students set household_id = e.other_household_id where org_id = p_org and id = any(e.student_ids);
  update households set merged_into = null where id = e.other_household_id and org_id = p_org;
  perform family_sync_contact(p_org, e.other_household_id, e.student_ids);
  perform set_config('td.skip_audit', '', true);
  ev := family_log(p_org, 'merge_undo', e.household_id, e.other_household_id, e.student_ids, e.guardian_ids, e.cents, e.id, why, jsonb_build_object('drafts_voided', nv));
  return jsonb_build_object('event_id', ev, 'household_id', e.other_household_id, 'students', cardinality(e.student_ids), 'credit_cents', coalesce(e.cents, 0), 'drafts_voided', nv);
end $$;

-- ---------------------------------------------------------------------------------------------------
-- 9. move CREDIT from one family to another (explicit, with a reason). The owner or staff who record payments.
-- ---------------------------------------------------------------------------------------------------
create or replace function public.family_transfer_credit(p_org uuid, p_from uuid, p_to uuid, p_cents bigint, p_reason text) returns jsonb
language plpgsql security definer set search_path = public as $$
declare today date := staff_students_gate(p_org); why text := family_reason(p_reason, true); avail bigint; ev uuid;
begin
  if not org_can(p_org, 'record_payments') then
    raise exception 'NOT_ALLOWED: moving credit between families needs the owner or staff who record payments' using errcode = '42501'; end if;
  perform pg_advisory_xact_lock(hashtextextended(p_org::text || ':families', 11));
  perform family_must_exist(p_org, p_from); perform family_must_exist(p_org, p_to);
  if p_from = p_to then raise exception 'BAD_VALUE: choose two different families' using errcode = 'P0001'; end if;
  if p_cents is null or p_cents <= 0 then raise exception 'BAD_VALUE: the amount must be more than zero' using errcode = 'P0001'; end if;
  avail := centre_credit_balance(p_org, p_from) - centre_credit_reserved(p_org, p_from);
  if p_cents > avail then raise exception 'CREDIT_SHORT: that family has % cents of credit free to move', greatest(avail, 0) using errcode = '23514'; end if;
  perform family_move_credit(p_org, p_from, p_to, p_cents, why);
  ev := family_log(p_org, 'credit_transfer', p_from, p_to, '{}', '{}', p_cents, null, why, '{}'::jsonb);
  return jsonb_build_object('event_id', ev, 'cents', p_cents, 'from_balance_cents', centre_credit_balance(p_org, p_from), 'to_balance_cents', centre_credit_balance(p_org, p_to));
end $$;

-- ---------------------------------------------------------------------------------------------------
-- the data export lists the new tables (the catalogue is the ONE list; undo = the previous catalogue, ux2_export's)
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
     'Which "possibly the same family" suggestions staff chose to hide. A scrambled key only; nothing a person would read, and no business record.')
  ) v(tbl, mode, org_col, key_col, key_type, filter, cols, reason)
$$;

-- ---------------------------------------------------------------------------------------------------
-- who may call what: signed-in users call the public functions (each one gates itself); helpers are internal
-- ---------------------------------------------------------------------------------------------------
revoke all on function public.family_append_only(), public.family_must_exist(uuid, uuid, boolean), public.family_reason(text, boolean),
  public.family_sync_contact(uuid, uuid, uuid[]), public.family_stale_drafts(uuid, uuid[], uuid[]), public.family_void_drafts(uuid, uuid[], uuid[]),
  public.family_card(uuid, uuid), public.family_hint_rows(uuid), public.family_prune(uuid, uuid), public.family_move_credit(uuid, uuid, uuid, bigint, text),
  public.family_log(uuid, text, uuid, uuid, uuid[], uuid[], bigint, uuid, text, jsonb), public.family_impacts(uuid, uuid[], uuid[]) from public, anon, authenticated;
revoke all on function public.family_list(uuid, text, int, int), public.family_get(uuid, uuid), public.family_hints(uuid), public.family_dismiss_hint(uuid, text),
  public.family_merge_preview(uuid, uuid, uuid), public.family_move_preview(uuid, uuid[], uuid), public.family_move_student(uuid, uuid, uuid, text),
  public.family_split(uuid, uuid, uuid[], uuid[], text, text), public.family_merge(uuid, uuid, uuid, text, jsonb), public.family_merge_undo(uuid, uuid, text),
  public.family_transfer_credit(uuid, uuid, uuid, bigint, text) from public, anon;
grant execute on function public.family_list(uuid, text, int, int), public.family_get(uuid, uuid), public.family_hints(uuid), public.family_dismiss_hint(uuid, text),
  public.family_merge_preview(uuid, uuid, uuid), public.family_move_preview(uuid, uuid[], uuid), public.family_move_student(uuid, uuid, uuid, text),
  public.family_split(uuid, uuid, uuid[], uuid[], text, text), public.family_merge(uuid, uuid, uuid, text, jsonb), public.family_merge_undo(uuid, uuid, text),
  public.family_transfer_credit(uuid, uuid, uuid, bigint, text) to authenticated;
