-- =====================================================================================================
-- T24c.5 — a tutor leaves a centre                                                  undo: migration_leave_centre_down.sql
-- =====================================================================================================
-- LAST link of the chain (after b10_fix). Run on the DEV project first; LIVE only when the owner says ship. Safe to run twice. It changes no existing row of
-- data: it adds one value to memberships.status, one table, two marker columns, triggers and functions.
--
-- OWNER DECISIONS (2026-11-29)
--   1 WHO      only the centre owner, or staff with Manage tutors (the People permission), can end a tutor's membership. A tutor can only ASK (a request row the
--              owner confirms or declines). Nobody else, and no browser, can write anything here: tutor_leaves has no policy and no grant, only functions.
--   2 WHEN     a chosen LAST DAY (today or later). The tutor keeps working until then; access ends the day after. The end is stored (status 'scheduled'); the
--              membership flips to 'ended' on the first check after midnight in the centre's own timezone (td_leave_flip_due: the daily billing job calls it, and
--              the People list, the needs-a-tutor list and the tutor's own leave page call it too, so there is no new cron).
--   3 LESSONS  lessons AFTER the last day that the tutor teaches (not cancelled, not marked) become UNASSIGNED the moment the end is scheduled (taught_by null,
--              lessons.leave_id = the leave, so staff see a "needs a tutor" list and can reassign them). Never deleted, never cancelled. Lessons generated later
--              for that tutor after the last day are unassigned on the way in. Weekly slots keep existing: at the flip their tutor is taken off (slot.leave_id says why).
--              The student's assigned-tutor link ends on the last day (kept as history).
--   4 RECORDS  everything in the past stays in the centre under the tutor's name: lessons, attendance, pay history, notes. No money row is ever touched.
--              The leave screen lists what pay is still owed or held. Centre setting tutors.leave_requires_pay_settled: warn (default: the owner must tick "I know")
--              or block (cannot end while pay is unsettled). Nothing is paid or deleted by this migration.
--   5 TUTOR    keeps their own login and solo account and sees none of the centre's data. For 12 months after the last day they have a read-only "pay at a centre
--              I left" (tutor_ended_pay_*): only their own pay figures, never a fee, rate, invoice or family. The centre leaves their organisation switcher.
--   6 TWO CENTRES  leaving one centre touches only that membership (ended), that centre's rows and nothing of the other centre or the solo account.
--   7 COMING BACK  the owner invites the same email again (org_invite): the SAME membership row becomes active again, so the same tutor identity (old lessons,
--              attendance, pay history) shows again. No duplicate tutor.
--   8 AUDIT    tutor_leaves rows are copied to the audit log (who, when, last day, counts; the free-text fields are replaced by "[redacted]").
--              Centre settings: tutors.leave_min_notice_days (0-365, default 0; a shorter notice needs a typed reason) and tutors.leave_requires_pay_settled.
--
-- REPLACES (the assembler must order these after the other workers' versions): org_validate_settings(jsonb) (cumulative copy of b9_fix + the two tutors.* keys),
--   org_invite(uuid,text,text,text,text[],text) (cumulative copy of payout_permission + re-link an ended tutor), org_export_catalog() (cumulative copy of
--   ux2_export + tutor_leaves). Everything else is new: td_leave_gate, td_leave_pay, td_leave_unassign, td_leave_flip_due, staff_leave_preview, staff_leave_start,
--   staff_leave_cancel, staff_leave_decline, staff_leave_people, staff_needs_tutor, tutor_leave_state, tutor_leave_request, tutor_leave_withdraw,
--   tutor_ended_pay_centres, tutor_ended_pay_month, tutor_ended_pay_lessons.
-- =====================================================================================================

-- ---------------------------------------------------------------- 1. memberships.status gets 'ended'
do $$
declare c text;
begin
  for c in select conname from pg_constraint where conrelid = 'public.memberships'::regclass and contype = 'c' and pg_get_constraintdef(oid) like '%disabled%' loop
    execute format('alter table public.memberships drop constraint %I', c);
  end loop;
  alter table public.memberships add constraint memberships_status_check check (status in ('invited', 'active', 'disabled', 'ended'));
end $$;

-- ---------------------------------------------------------------- 2. the leave record (one row per episode)
create table if not exists public.tutor_leaves (
  id                    uuid primary key default gen_random_uuid(),
  org_id                uuid not null references public.organisations(id) on delete cascade,
  membership_id         uuid not null,
  status                text not null check (status in ('requested', 'declined', 'withdrawn', 'scheduled', 'ended', 'cancelled', 'returned')),
  requested_last_day    date,                       -- the tutor's wish
  requested_at          timestamptz,
  requested_by          uuid,
  note                  text check (note is null or length(note) <= 300),        -- the tutor's message (free text: redacted in the audit copy)
  decided_at            timestamptz,                 -- declined / withdrawn
  decided_by            uuid,
  decision_note         text check (decision_note is null or length(decision_note) <= 300),
  last_day              date,                        -- the tutor's last day (they work on it; access ends the day after)
  reason                text check (reason is null or length(reason) <= 300),
  override_reason       text check (override_reason is null or length(override_reason) <= 300),   -- why the notice was shorter than the centre's minimum
  pay_ack               boolean not null default false,                          -- the owner confirmed "pay is not settled, go ahead"
  pay_outstanding_cents bigint,                      -- snapshot when the end was scheduled (null = not tracked or not allowed to see)
  pay_held_cents        bigint,
  future_lessons        int,
  lessons_unassigned    int,
  slots_unassigned      int,
  started_at            timestamptz,
  started_by            uuid,
  ended_at              timestamptz,                 -- when the membership really flipped to 'ended'
  returned_at           timestamptz,
  cancelled_at          timestamptz,
  created_at            timestamptz not null default now(),
  unique (id, org_id),
  foreign key (membership_id, org_id) references public.memberships(id, org_id) on delete cascade
);
create unique index if not exists tutor_leaves_one_open on public.tutor_leaves(membership_id) where status in ('requested', 'scheduled');
create index if not exists tutor_leaves_org on public.tutor_leaves(org_id, status);
create index if not exists tutor_leaves_member on public.tutor_leaves(membership_id);                 -- the lesson guard looks a tutor's leave up on every insert
alter table public.tutor_leaves enable row level security;
revoke all on public.tutor_leaves from anon, authenticated;                       -- no policy and no grant: only the functions below read or write it

alter table public.lessons add column if not exists leave_id uuid references public.tutor_leaves(id) on delete set null;          -- "needs a tutor because they left"
alter table public.recurring_slots add column if not exists leave_id uuid references public.tutor_leaves(id) on delete set null;
create index if not exists lessons_leave_id on public.lessons(leave_id) where leave_id is not null;
create index if not exists recurring_slots_leave_id on public.recurring_slots(leave_id) where leave_id is not null;

-- audit copy: the same shape as the other centre tables, free text replaced
create or replace function public.tutor_leave_audit() returns trigger
language plpgsql security definer set search_path = public as $$
declare b jsonb; a jsonb; k text;
begin
  if coalesce(current_setting('td.skip_audit', true), '') = '1' then return null; end if;
  b := case when tg_op in ('UPDATE', 'DELETE') then to_jsonb(old) end;
  a := case when tg_op in ('INSERT', 'UPDATE') then to_jsonb(new) end;
  foreach k in array array['note', 'reason', 'override_reason', 'decision_note'] loop
    if b ? k and b->>k is not null then b := jsonb_set(b, array[k], '"[redacted]"'); end if;
    if a ? k and a->>k is not null then a := jsonb_set(a, array[k], '"[redacted]"'); end if;
  end loop;
  insert into audit_log(org_id, actor, action, table_name, row_id, before, after)
  values (coalesce((a->>'org_id')::uuid, (b->>'org_id')::uuid), auth.uid(), lower(tg_op), tg_table_name, coalesce(a->>'id', b->>'id'), b, a);
  return null;
end $$;
drop trigger if exists audit_row on public.tutor_leaves;
create trigger audit_row after insert or update or delete on public.tutor_leaves for each row execute function public.tutor_leave_audit();

-- ---------------------------------------------------------------- 3. guards
-- 'ended' can only be reached through the flip (td.leaving); coming back marks the leave 'returned'
create or replace function public.memberships_leave_guard() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.status = 'ended' and old.status is distinct from 'ended' and coalesce(current_setting('td.leaving', true), '') <> '1' then
    raise exception 'USE_LEAVE_FLOW: end a tutor''s membership from the People tab (End membership), not from the user list' using errcode = 'P0001';
  end if;
  if old.status = 'ended' and new.status <> 'ended' then
    update tutor_leaves set status = 'returned', returned_at = now() where membership_id = new.id and org_id = new.org_id and status = 'ended';
  end if;
  return new;
end $$;
drop trigger if exists memberships_leave_guard on public.memberships;
create trigger memberships_leave_guard before update of status on public.memberships for each row execute function public.memberships_leave_guard();

-- a lesson given to a tutor who has a leave: after the last day it can't (INSERT: it is made unassigned instead; UPDATE: refused)
create or replace function public.lessons_leave_guard() returns trigger
language plpgsql security definer set search_path = public as $$
declare lv tutor_leaves;
begin
  if new.taught_by is null then return new; end if;
  if tg_op = 'UPDATE' and new.taught_by is not distinct from old.taught_by then return new; end if;
  if tg_op = 'UPDATE' then new.leave_id := null; end if;                                  -- handed to someone: no longer "needs a tutor"
  select * into lv from tutor_leaves x where x.membership_id = new.taught_by and x.org_id = new.org_id and x.status in ('scheduled', 'ended') order by x.created_at desc limit 1;
  if found and new.lesson_date > lv.last_day then
    if tg_op = 'INSERT' then new.taught_by := null; new.leave_id := lv.id;
    else raise exception 'TUTOR_LEAVING: this tutor''s last day is %. Pick someone else for lessons after it', to_char(lv.last_day, 'DD Mon YYYY') using errcode = 'P0001'; end if;
  end if;
  return new;
end $$;
drop trigger if exists lessons_leave_guard on public.lessons;
create trigger lessons_leave_guard before insert or update of taught_by on public.lessons for each row execute function public.lessons_leave_guard();

create or replace function public.slots_leave_guard() returns trigger
language plpgsql security definer set search_path = public as $$
begin
  if new.taught_by is null then return new; end if;
  if tg_op = 'UPDATE' and new.taught_by is not distinct from old.taught_by then return new; end if;
  if tg_op = 'UPDATE' then new.leave_id := null; end if;
  if exists (select 1 from memberships m where m.id = new.taught_by and m.org_id = new.org_id and m.status = 'ended') then
    raise exception 'TUTOR_LEFT: that tutor has left this centre' using errcode = 'P0001'; end if;
  return new;
end $$;
drop trigger if exists slots_leave_guard on public.recurring_slots;
create trigger slots_leave_guard before insert or update of taught_by on public.recurring_slots for each row execute function public.slots_leave_guard();

-- ---------------------------------------------------------------- 4. internal helpers
-- Who is asking? An active owner, or staff with Manage tutors, of this CENTRE. Returns the centre's today.
create or replace function public.td_leave_gate(p_org uuid) returns date
language plpgsql stable security definer set search_path = public as $$
declare tz text;
begin
  if auth.uid() is null then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  select o.timezone into tz from organisations o where o.id = p_org and o.kind = 'centre';
  if tz is null or not exists (select 1 from memberships m where m.org_id = p_org and m.user_id = auth.uid() and m.status = 'active' and m.role in ('owner', 'staff')) then
    raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  if not org_can(p_org, 'manage_tutors') then
    raise exception 'NOT_ALLOWED: your account can''t end a tutor''s membership. Ask the centre owner to give you "Manage tutors"' using errcode = '42501'; end if;
  return (now() at time zone tz)::date;
end $$;

-- What a tutor is still owed, as of the pay period that holds p_ref (the same figures as the pay list; ungated: callers decide who may see the amounts).
-- mode 'full' only; otherwise every figure is null (the centre doesn't work out pay here).
create or replace function public.td_leave_pay(p_org uuid, p_member uuid, p_ref date,
  out pay_mode text, out outstanding_cents bigint, out held_cents bigint, out held_lessons int, out waiting_invoice int, out waiting_charge int, out no_rate int)
language plpgsql stable security definer set search_path = public as $$
declare s jsonb; cut int; pf date; pt date; rb bigint; ri bigint; mo record; ab bigint; ai bigint; pb bigint; pn bigint;
begin
  s := org_settings_on(p_org, p_ref);
  pay_mode := coalesce(s #>> '{tutor_pay,mode}', 'off');
  if pay_mode <> 'full' then return; end if;
  cut := case when (s #>> '{tutor_pay,cycle,cutoff_day}') ~ '^[0-9]{1,2}$' then (s #>> '{tutor_pay,cycle,cutoff_day}')::int else 31 end;
  select x.p_from, x.p_to into pf, pt from centre_tutor_period(p_ref, cut) x;
  select coalesce(sum(x.released_before), 0), coalesce(sum(x.released_to - x.released_before), 0),
         coalesce(sum(x.earn_cents - x.released_to) filter (where x.earn_cents is not null and x.earn_on <= pt), 0),
         count(*) filter (where x.state in ('held', 'part')), count(*) filter (where x.state = 'waiting_invoice'),
         count(*) filter (where x.state = 'waiting_charge'), count(*) filter (where x.state = 'no_rate' and x.earn_on <= pt)
    into rb, ri, held_cents, held_lessons, waiting_invoice, waiting_charge, no_rate
    from centre_tutor_pay_rows(p_org, pf, pt, p_member) x;
  select * into mo from centre_tutor_monthly(p_org, p_member, pf, pt, cut);
  select coalesce(sum(a.amount_cents) filter (where a.effective_on < pf), 0), coalesce(sum(a.amount_cents) filter (where a.effective_on between pf and pt), 0)
    into ab, ai from tutor_pay_adjustments a where a.org_id = p_org and a.membership_id = p_member;
  select coalesce(sum(case when p.kind = 'payment' then p.amount_cents else -p.amount_cents end) filter (where p.period_to < pf), 0),
         coalesce(sum(case when p.kind = 'payment' then p.amount_cents else -p.amount_cents end) filter (where p.period_to = pt), 0)
    into pb, pn from tutor_pay_payments p where p.org_id = p_org and p.membership_id = p_member;
  outstanding_cents := (rb + mo.before_cents + ab - pb) + ri + mo.period_cents + ai - pn;
end $$;

-- Unassign this tutor's lessons after the last day: not cancelled, not marked. Returns how many. Never touches money columns.
create or replace function public.td_leave_unassign(p_leave uuid) returns int
language plpgsql security definer set search_path = public as $$
declare lv tutor_leaves; n int;
begin
  select * into lv from tutor_leaves where id = p_leave;
  if not found or lv.last_day is null then return 0; end if;
  update lessons set taught_by = null, leave_id = lv.id
   where org_id = lv.org_id and taught_by = lv.membership_id and lesson_date > lv.last_day and status <> 'cancelled' and attendance is null;
  get diagnostics n = row_count;
  return n;
end $$;

-- The flip: every scheduled leave whose last day is before the centre's today. p_org null = all centres (the daily job). Returns how many ended.
create or replace function public.td_leave_flip_due(p_org uuid default null) returns int
language plpgsql security definer set search_path = public as $$
declare l record; n int := 0; ns int; nl int;
begin
  for l in select tl.id, tl.org_id, tl.membership_id, tl.last_day from tutor_leaves tl join organisations o on o.id = tl.org_id
            where tl.status = 'scheduled' and (p_org is null or tl.org_id = p_org) and tl.last_day < (now() at time zone o.timezone)::date
            order by tl.created_at for update of tl skip locked loop
    perform set_config('td.leaving', '1', true);
    update memberships set status = 'ended' where id = l.membership_id and org_id = l.org_id and status = 'active';
    perform set_config('td.leaving', '', true);
    nl := td_leave_unassign(l.id);
    update recurring_slots set taught_by = null, leave_id = l.id where org_id = l.org_id and taught_by = l.membership_id and active;
    get diagnostics ns = row_count;
    update student_tutors set active = false, until = least(coalesce(until, l.last_day), l.last_day)
     where org_id = l.org_id and membership_id = l.membership_id and active;
    update tutor_leaves set status = 'ended', ended_at = now(), slots_unassigned = ns, lessons_unassigned = coalesce(lessons_unassigned, 0) + nl where id = l.id;
    n := n + 1;
  end loop;
  return n;
end $$;

-- ---------------------------------------------------------------- 5. staff: preview, end, cancel, decline, lists
-- The centre's two leave settings, read as of today (a process rule): min notice (days) and the pay rule.
create or replace function public.td_leave_cfg(p_org uuid, p_today date, out min_notice int, out pay_rule text)
language plpgsql stable security definer set search_path = public as $$
declare s jsonb := org_settings_on(p_org, p_today);
begin
  min_notice := case when (s #>> '{tutors,leave_min_notice_days}') ~ '^[0-9]{1,3}$' then (s #>> '{tutors,leave_min_notice_days}')::int else 0 end;
  pay_rule := case when s #>> '{tutors,leave_requires_pay_settled}' = 'block' then 'block' else 'warn' end;
end $$;

-- What would happen if this tutor's last day were p_last_day. Changes nothing (except the due flips, which are always safe).
create or replace function public.staff_leave_preview(p_org uuid, p_member uuid, p_last_day date) returns jsonb
language plpgsql security definer set search_path = public as $$
declare today date := td_leave_gate(p_org); mm memberships; cfg record; pay record; see boolean; unsettled boolean := false; open_l tutor_leaves;
        n_les int; n_slots int; n_students int; n_unmarked int; notice int; ld date := coalesce(p_last_day, today);
begin
  perform td_leave_flip_due(p_org);
  select * into mm from memberships where id = p_member and org_id = p_org and role = 'tutor';
  if not found then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  if ld < today then raise exception 'BAD_DATE: the last day can''t be in the past' using errcode = 'P0001'; end if;
  select * into cfg from td_leave_cfg(p_org, today);
  select * into pay from td_leave_pay(p_org, p_member, ld);
  see := org_can(p_org, 'run_tutor_pay');
  unsettled := pay.pay_mode = 'full' and (coalesce(pay.outstanding_cents, 0) > 0 or coalesce(pay.held_cents, 0) > 0 or pay.held_lessons > 0 or pay.waiting_invoice > 0 or pay.waiting_charge > 0 or pay.no_rate > 0);
  select count(*) into n_les from lessons l where l.org_id = p_org and l.taught_by = p_member and l.lesson_date > ld and l.status <> 'cancelled' and l.attendance is null;
  select count(*) into n_slots from recurring_slots s where s.org_id = p_org and s.taught_by = p_member and s.active;
  select count(*) into n_students from student_tutors t where t.org_id = p_org and t.membership_id = p_member and t.active;
  select count(*) into n_unmarked from lessons l where l.org_id = p_org and l.taught_by = p_member and l.lesson_date < today and l.status <> 'cancelled' and l.attendance is null;
  select * into open_l from tutor_leaves where membership_id = p_member and status in ('requested', 'scheduled');
  notice := ld - today;
  return jsonb_build_object('today', today, 'member', jsonb_build_object('id', mm.id, 'name', mm.display_name, 'status', mm.status),
    'last_day', ld, 'notice_days', notice, 'min_notice_days', cfg.min_notice, 'notice_short', notice < cfg.min_notice,
    'future_lessons', n_les, 'weekly_slots', n_slots, 'assigned_students', n_students, 'unmarked_past', n_unmarked,
    'pay', jsonb_build_object('tracked', pay.pay_mode = 'full', 'visible', see, 'unsettled', unsettled, 'rule', cfg.pay_rule,
      'outstanding_cents', case when see then pay.outstanding_cents end, 'held_cents', case when see then pay.held_cents end,
      'held_lessons', case when see then pay.held_lessons end, 'waiting_invoice', case when see then pay.waiting_invoice end,
      'waiting_charge', case when see then pay.waiting_charge end, 'no_rate', case when see then pay.no_rate end),
    'blocked', unsettled and cfg.pay_rule = 'block',
    'open', case when open_l.id is null then null else jsonb_build_object('id', open_l.id, 'status', open_l.status, 'last_day', open_l.last_day,
             'requested_last_day', open_l.requested_last_day, 'note', open_l.note) end);
end $$;

-- End a tutor's membership on a chosen last day (or confirm their request: the same call).
create or replace function public.staff_leave_start(p_org uuid, p_member uuid, p_last_day date, p_reason text, p_override_reason text default null, p_ack_pay boolean default false)
returns jsonb language plpgsql security definer set search_path = public as $$
declare today date := td_leave_gate(p_org); mm memberships; cfg record; pay record; unsettled boolean; why text := nullif(trim(coalesce(p_reason, '')), '');
        ovr text := nullif(trim(coalesce(p_override_reason, '')), ''); lv tutor_leaves; lid uuid; nl int; ns int;
begin
  select * into mm from memberships where id = p_member and org_id = p_org and role = 'tutor';
  if not found then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  if mm.status <> 'active' then raise exception 'NOT_ACTIVE: only an active tutor can be ended here (an invite that was never accepted can be switched off on Users and permissions)' using errcode = 'P0001'; end if;
  if p_last_day is null or p_last_day < today then raise exception 'BAD_DATE: choose today or a later day as the last day' using errcode = 'P0001'; end if;
  if p_last_day > today + 366 then raise exception 'BAD_DATE: the last day is more than a year away' using errcode = 'P0001'; end if;
  if why is null then raise exception 'REASON_NEEDED: write why the membership is ending' using errcode = 'P0001'; end if;
  if length(why) > 300 or length(coalesce(ovr, '')) > 300 then raise exception 'TOO_LONG: keep the reasons under 300 characters' using errcode = 'P0001'; end if;
  select * into cfg from td_leave_cfg(p_org, today);
  if p_last_day - today < cfg.min_notice and ovr is null then
    raise exception 'NOTICE_SHORT: this centre asks for % days'' notice. Type a reason to go ahead anyway', cfg.min_notice using errcode = 'P0001'; end if;
  select * into pay from td_leave_pay(p_org, p_member, p_last_day);
  unsettled := pay.pay_mode = 'full' and (coalesce(pay.outstanding_cents, 0) > 0 or coalesce(pay.held_cents, 0) > 0 or pay.held_lessons > 0 or pay.waiting_invoice > 0 or pay.waiting_charge > 0 or pay.no_rate > 0);
  if unsettled and cfg.pay_rule = 'block' then
    raise exception 'PAY_UNSETTLED: this centre doesn''t allow ending a membership while tutor pay is unsettled. Settle it in Tutor pay first' using errcode = 'P0001'; end if;
  if unsettled and not coalesce(p_ack_pay, false) then
    raise exception 'PAY_NOT_ACKNOWLEDGED: tutor pay is not settled. Tick the box to confirm you know, then try again' using errcode = 'P0001'; end if;
  select * into lv from tutor_leaves where membership_id = p_member and status in ('requested', 'scheduled') for update;
  if found and lv.status = 'scheduled' then raise exception 'ALREADY_SCHEDULED: this tutor already has a last day (%). Cancel it first to change it', to_char(lv.last_day, 'DD Mon YYYY') using errcode = 'P0001'; end if;
  if found then
    update tutor_leaves set status = 'scheduled', last_day = p_last_day, reason = why, override_reason = ovr, pay_ack = coalesce(p_ack_pay, false) and unsettled,
           pay_outstanding_cents = case when org_can(p_org, 'run_tutor_pay') then pay.outstanding_cents end, pay_held_cents = case when org_can(p_org, 'run_tutor_pay') then pay.held_cents end,
           started_at = now(), started_by = auth.uid(), decided_at = now(), decided_by = auth.uid() where id = lv.id returning id into lid;
  else
    insert into tutor_leaves(org_id, membership_id, status, last_day, reason, override_reason, pay_ack, pay_outstanding_cents, pay_held_cents, started_at, started_by)
    values (p_org, p_member, 'scheduled', p_last_day, why, ovr, coalesce(p_ack_pay, false) and unsettled,
            case when org_can(p_org, 'run_tutor_pay') then pay.outstanding_cents end, case when org_can(p_org, 'run_tutor_pay') then pay.held_cents end, now(), auth.uid()) returning id into lid;
  end if;
  nl := td_leave_unassign(lid);
  select count(*) into ns from recurring_slots s where s.org_id = p_org and s.taught_by = p_member and s.active;
  update tutor_leaves set future_lessons = nl, lessons_unassigned = nl where id = lid;
  return jsonb_build_object('leave_id', lid, 'last_day', p_last_day, 'lessons_unassigned', nl, 'weekly_slots', ns, 'access_ends_on', p_last_day + 1);
end $$;

-- Take a scheduled end back (before the flip): the lessons nobody has picked up since go back to the tutor.
create or replace function public.staff_leave_cancel(p_org uuid, p_leave uuid, p_note text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare today date := td_leave_gate(p_org); lv tutor_leaves; n int;
begin
  perform td_leave_flip_due(p_org);
  select * into lv from tutor_leaves where id = p_leave and org_id = p_org for update;
  if not found then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  if lv.status <> 'scheduled' then raise exception 'NOT_SCHEDULED: this end is no longer waiting (it may already have happened)' using errcode = 'P0001'; end if;
  if length(coalesce(p_note, '')) > 300 then raise exception 'TOO_LONG: keep the note under 300 characters' using errcode = 'P0001'; end if;
  update tutor_leaves set status = 'cancelled', cancelled_at = now(), decided_at = now(), decided_by = auth.uid(), decision_note = nullif(trim(coalesce(p_note, '')), '') where id = lv.id;
  update lessons set taught_by = lv.membership_id, leave_id = null where org_id = p_org and leave_id = lv.id and taught_by is null and lesson_date >= today;
  get diagnostics n = row_count;
  update lessons set leave_id = null where org_id = p_org and leave_id = lv.id;
  return jsonb_build_object('restored_lessons', n);
end $$;

create or replace function public.staff_leave_decline(p_org uuid, p_leave uuid, p_note text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare today date := td_leave_gate(p_org); lv tutor_leaves;
begin
  select * into lv from tutor_leaves where id = p_leave and org_id = p_org for update;
  if not found then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  if lv.status <> 'requested' then raise exception 'NOT_REQUESTED: there is no open request to decline' using errcode = 'P0001'; end if;
  if length(coalesce(p_note, '')) > 300 then raise exception 'TOO_LONG: keep the note under 300 characters' using errcode = 'P0001'; end if;
  update tutor_leaves set status = 'declined', decided_at = now(), decided_by = auth.uid(), decision_note = nullif(trim(coalesce(p_note, '')), '') where id = lv.id;
  return jsonb_build_object('declined', true);
end $$;

-- The People tab's leave column: one row per tutor who has an open request, a scheduled end, or has left (the newest episode). No pay, no money.
create or replace function public.staff_leave_people(p_org uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare today date := td_leave_gate(p_org); rows jsonb; n_les int; n_slots int;
begin
  perform td_leave_flip_due(p_org);
  select coalesce(jsonb_agg(jsonb_build_object('member_id', x.membership_id, 'leave_id', x.id, 'state', x.status, 'last_day', x.last_day, 'requested_last_day', x.requested_last_day,
           'requested_at', x.requested_at, 'note', x.note, 'reason', x.reason, 'ended_at', x.ended_at) order by x.created_at), '[]'::jsonb) into rows
    from (select distinct on (l.membership_id) l.* from tutor_leaves l where l.org_id = p_org and l.status in ('requested', 'scheduled', 'ended') order by l.membership_id, l.created_at desc) x;
  select count(*) into n_les from lessons l where l.org_id = p_org and l.taught_by is null and l.leave_id is not null and l.lesson_date >= today and l.status <> 'cancelled';
  select count(*) into n_slots from recurring_slots s where s.org_id = p_org and s.taught_by is null and s.leave_id is not null and s.active;
  return jsonb_build_object('today', today, 'rows', rows, 'needs_lessons', n_les, 'needs_slots', n_slots);
end $$;

-- The "needs a tutor" list for the Timetable: lessons and weekly slots that lost their tutor because of a leave. Any owner or staff member may look.
create or replace function public.staff_needs_tutor(p_org uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare today date := staff_slots_gate(p_org, false); les jsonb; sl jsonb; n_les int; n_sl int;
begin
  perform td_leave_flip_due(p_org);
  select count(*) into n_les from lessons l where l.org_id = p_org and l.taught_by is null and l.leave_id is not null and l.lesson_date >= today and l.status <> 'cancelled';
  select coalesce(jsonb_agg(jsonb_build_object('lesson_id', y.id, 'date', y.lesson_date, 'start_time', y.start_time, 'end_time', y.end_time, 'student_name', y.sname,
           'subject', y.subject, 'former_tutor', y.tname, 'last_day', y.last_day) order by y.lesson_date, y.start_time, y.id), '[]'::jsonb) into les
    from (select l.id, l.lesson_date, l.start_time, l.end_time, l.subject, (select s.name from students s where s.id = l.student_id and s.org_id = l.org_id) as sname,
                 (select m.display_name from memberships m where m.id = tl.membership_id) as tname, tl.last_day
            from lessons l join tutor_leaves tl on tl.id = l.leave_id
           where l.org_id = p_org and l.taught_by is null and l.lesson_date >= today and l.status <> 'cancelled'
           order by l.lesson_date, l.start_time, l.id limit 200) y;
  select count(*) into n_sl from recurring_slots s where s.org_id = p_org and s.taught_by is null and s.leave_id is not null and s.active;
  select coalesce(jsonb_agg(jsonb_build_object('slot_id', y.id, 'weekday', y.weekday, 'start_time', y.start_time, 'end_time', y.end_time, 'student_name', y.sname,
           'former_tutor', y.tname, 'last_day', y.last_day) order by y.weekday, y.start_time, y.id), '[]'::jsonb) into sl
    from (select s.id, s.weekday, s.start_time, s.end_time, (select st.name from students st where st.id = s.student_id and st.org_id = s.org_id) as sname,
                 (select m.display_name from memberships m where m.id = tl.membership_id) as tname, tl.last_day
            from recurring_slots s join tutor_leaves tl on tl.id = s.leave_id
           where s.org_id = p_org and s.taught_by is null and s.active order by s.weekday, s.start_time, s.id limit 100) y;
  return jsonb_build_object('today', today, 'lessons_total', n_les, 'lessons', les, 'slots_total', n_sl, 'slots', sl);
end $$;

-- ---------------------------------------------------------------- 6. the tutor's side: ask to leave
-- Where does the caller stand in each centre they tutor at? (also runs the due flips for those centres)
create or replace function public.tutor_leave_state() returns jsonb
language plpgsql security definer set search_path = public as $$
declare r jsonb; o uuid;
begin
  if auth.uid() is null then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  for o in select distinct m.org_id from memberships m where m.user_id = auth.uid() and m.role = 'tutor' and m.status = 'active' loop perform td_leave_flip_due(o); end loop;
  select coalesce(jsonb_agg(jsonb_build_object('org_id', m.org_id, 'centre', og.trading_name, 'today', (now() at time zone og.timezone)::date,
           'state', coalesce(lv.status, 'none'), 'last_day', lv.last_day, 'requested_last_day', lv.requested_last_day, 'note', lv.note) order by og.trading_name), '[]'::jsonb) into r
    from memberships m join organisations og on og.id = m.org_id and og.kind = 'centre'
    left join lateral (select x.* from tutor_leaves x where x.membership_id = m.id and x.status in ('requested', 'scheduled') limit 1) lv on true
   where m.user_id = auth.uid() and m.role = 'tutor' and m.status = 'active';
  return r;
end $$;

create or replace function public.tutor_leave_request(p_org uuid, p_last_day date, p_note text default null) returns jsonb
language plpgsql security definer set search_path = public as $$
declare mm memberships; tz text; today date; why text := nullif(trim(coalesce(p_note, '')), ''); lid uuid;
begin
  if auth.uid() is null then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  select m.* into mm from memberships m join organisations o on o.id = m.org_id and o.kind = 'centre'
   where m.org_id = p_org and m.user_id = auth.uid() and m.role = 'tutor' and m.status = 'active';
  if not found then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  select timezone into tz from organisations where id = p_org;
  today := (now() at time zone tz)::date;
  if p_last_day is null or p_last_day < today then raise exception 'BAD_DATE: choose today or a later day' using errcode = 'P0001'; end if;
  if p_last_day > today + 366 then raise exception 'BAD_DATE: that is more than a year away' using errcode = 'P0001'; end if;
  if length(coalesce(why, '')) > 300 then raise exception 'TOO_LONG: keep the message under 300 characters' using errcode = 'P0001'; end if;
  if exists (select 1 from tutor_leaves where membership_id = mm.id and status in ('requested', 'scheduled')) then
    raise exception 'ALREADY_OPEN: you already have a request or a last day at this centre' using errcode = 'P0001'; end if;
  insert into tutor_leaves(org_id, membership_id, status, requested_last_day, requested_at, requested_by, note) values (p_org, mm.id, 'requested', p_last_day, now(), auth.uid(), why) returning id into lid;
  return jsonb_build_object('request_id', lid);
end $$;

create or replace function public.tutor_leave_withdraw(p_org uuid) returns jsonb
language plpgsql security definer set search_path = public as $$
declare n int;
begin
  if auth.uid() is null then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  update tutor_leaves set status = 'withdrawn', decided_at = now(), decided_by = auth.uid()
   where org_id = p_org and status = 'requested' and membership_id in (select m.id from memberships m where m.org_id = p_org and m.user_id = auth.uid() and m.role = 'tutor' and m.status = 'active');
  get diagnostics n = row_count;
  if n = 0 then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  return jsonb_build_object('withdrawn', true);
end $$;

-- ---------------------------------------------------------------- 7. after leaving: my own past pay (read-only, 12 months after the last day)
-- Same rules as tutor_my_pay_*: the centre's setting decides (off / monthly_total / per_lesson_and_total), only figures, never a fee, rate, invoice or family.
-- An ended tutor is no longer a member, and the pay calculation reads settings that only members may read. So the three past-pay functions below look the settings up
-- directly (td_settings_raw) and run the pay calculation as the centre's owner for those few statements (td_impersonate_owner / td_restore_claims). They return the
-- tutor's OWN figures only; nothing else the owner could see ever leaves them. Internal: no browser role may call these.
create or replace function public.td_settings_raw(p_org uuid, p_day date) returns jsonb
language sql stable security definer set search_path = public as $$
  select s.settings from org_settings s where s.org_id = p_org and s.effective_from <= p_day order by s.effective_from desc, s.version desc limit 1 $$;
create or replace function public.td_impersonate_owner(p_org uuid) returns text
language plpgsql security definer set search_path = public as $$
declare prev text := coalesce(current_setting('request.jwt.claims', true), ''); o uuid;
begin
  select m.user_id into o from memberships m where m.org_id = p_org and m.role = 'owner' and m.status = 'active' and m.user_id is not null order by m.created_at limit 1;
  if o is null then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  perform set_config('request.jwt.claims', json_build_object('sub', o::text, 'role', 'authenticated')::text, true);
  return prev;
end $$;
create or replace function public.td_restore_claims(p_prev text) returns void
language plpgsql security definer set search_path = public as $$
begin perform set_config('request.jwt.claims', coalesce(p_prev, ''), true); end $$;

create or replace function public.tutor_ended_pay_orgs()
returns table(g_org uuid, g_name text, g_mid uuid, g_today date, g_view text, g_cut int, g_left date, g_until date)
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  if auth.uid() is null then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  return query
  select o.id, o.trading_name, m.id, c.d,
         case when coalesce(cfg.s #>> '{tutor_pay,mode}', 'off') = 'full' and coalesce(cfg.s #>> '{tutor_pay,tutors_see_own_pay}', 'per_lesson_and_total') in ('monthly_total', 'per_lesson_and_total')
              then coalesce(cfg.s #>> '{tutor_pay,tutors_see_own_pay}', 'per_lesson_and_total') else 'off' end,
         case when (cfg.s #>> '{tutor_pay,cycle,cutoff_day}') ~ '^[0-9]{1,2}$' then (cfg.s #>> '{tutor_pay,cycle,cutoff_day}')::int else 31 end,
         lv.last_day, (lv.last_day + interval '12 months')::date
    from memberships m
    join organisations o on o.id = m.org_id and o.kind = 'centre'
    cross join lateral (select (now() at time zone o.timezone)::date as d) c
    cross join lateral (select td_settings_raw(o.id, c.d) as s) cfg
    cross join lateral (select x.last_day from tutor_leaves x where x.membership_id = m.id and x.status = 'ended' order by x.created_at desc limit 1) lv
   where m.user_id = auth.uid() and m.status = 'ended' and m.role = 'tutor' and (lv.last_day + interval '12 months')::date >= c.d;
end $$;

create or replace function public.tutor_ended_pay_centres()
returns table(org_id uuid, org_name text, left_on date, view_until date, pay_view text)
language plpgsql security definer set search_path = public, pg_temp as $$
begin
  return query select g.g_org, g.g_name, g.g_left, g.g_until, g.g_view from public.tutor_ended_pay_orgs() g order by g.g_name, g.g_org;
end $$;

create or replace function public.tutor_ended_pay_month(p_org uuid, p_month date default null)
returns table(org_id uuid, org_name text, period_from date, period_to date, pay_view text, lessons int, earned_cents bigint, adjustments_cents bigint,
              carry_cents bigint, total_cents bigint, pending_lessons int, run_recorded boolean)
language plpgsql security definer set search_path = public, pg_temp as $$
declare g record; pf date; pt date; rb bigint; ri bigint; nl int; np int; mo record; ab bigint; ai bigint; pb bigint; pn bigint; prev text;
begin
  select * into g from public.tutor_ended_pay_orgs() o where o.g_org = p_org;
  if not found or g.g_view = 'off' then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  select x.p_from, x.p_to into pf, pt from public.centre_tutor_period(coalesce(p_month, g.g_left), g.g_cut) x;
  prev := td_impersonate_owner(p_org);
  select coalesce(sum(x.released_before), 0), coalesce(sum(x.released_to - x.released_before), 0),
         count(*) filter (where x.lesson_status = 'done' and x.earn_on between pf and pt),
         count(*) filter (where x.state in ('held', 'waiting_invoice', 'waiting_charge', 'no_rate') and x.earn_on <= pt)
    into rb, ri, nl, np from public.centre_tutor_pay_rows(g.g_org, pf, pt, g.g_mid) x;
  select * into mo from public.centre_tutor_monthly(g.g_org, g.g_mid, pf, pt, g.g_cut);
  perform td_restore_claims(prev);
  select coalesce(sum(a.amount_cents) filter (where a.effective_on < pf), 0), coalesce(sum(a.amount_cents) filter (where a.effective_on between pf and pt), 0)
    into ab, ai from public.tutor_pay_adjustments a where a.org_id = g.g_org and a.membership_id = g.g_mid;
  select coalesce(sum(case when p.kind = 'payment' then p.amount_cents else -p.amount_cents end) filter (where p.period_to < pf), 0),
         coalesce(sum(case when p.kind = 'payment' then p.amount_cents else -p.amount_cents end) filter (where p.period_to = pt), 0)
    into pb, pn from public.tutor_pay_payments p where p.org_id = g.g_org and p.membership_id = g.g_mid;
  org_id := g.g_org; org_name := g.g_name; period_from := pf; period_to := pt; pay_view := g.g_view; lessons := nl;
  earned_cents := ri + mo.period_cents; adjustments_cents := ai; carry_cents := rb + mo.before_cents + ab - pb;
  total_cents := carry_cents + earned_cents + adjustments_cents; pending_lessons := np; run_recorded := pn > 0;
  return next;
end $$;

create or replace function public.tutor_ended_pay_lessons(p_org uuid, p_month date default null)
returns table(org_id uuid, lesson_id uuid, lesson_date date, pay_state text, pay_cents bigint)
language plpgsql security definer set search_path = public, pg_temp as $$
declare g record; pf date; pt date; prev text;
begin
  select * into g from public.tutor_ended_pay_orgs() o where o.g_org = p_org;
  if not found or g.g_view <> 'per_lesson_and_total' then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  select x.p_from, x.p_to into pf, pt from public.centre_tutor_period(coalesce(p_month, g.g_left), g.g_cut) x;
  prev := td_impersonate_owner(p_org);
  return query
    select g.g_org, x.lesson_id, x.lesson_date, case when x.state in ('payable', 'part') then 'amount' else 'pending' end,
           case when x.state = 'payable' then x.earn_cents when x.state = 'part' then x.released_to else null end
      from public.centre_tutor_pay_rows(g.g_org, pf, pt, g.g_mid) x
     where x.lesson_date between pf and pt and x.state in ('payable', 'part', 'held', 'waiting_invoice', 'waiting_charge', 'no_rate')
     order by x.lesson_date, x.lesson_id;
  perform td_restore_claims(prev);
end $$;

-- ---------------------------------------------------------------- 8. the settings check (b9_fix's version + the two tutors.* keys)
create or replace function public.org_validate_settings(s jsonb) returns void language plpgsql immutable set search_path = public as $$
declare k text; v jsonb; r record; bs text; tp text;
begin
  if coalesce((s->>'schema_version')::int, 0) <> 1 then raise exception 'Unknown settings schema_version'; end if;
  foreach k in array array['profile','calendar','billing','invoicing','payments','lessons','tutor_pay','data'] loop
    if jsonb_typeof(s->k) is distinct from 'object' then raise exception 'Settings section "%" is missing', k; end if;
  end loop;
  if (s#>>'{profile,gst_registered}')::boolean and not ((s#>>'{profile,gst_rate_bp}')::int between 0 and 5000) then
    raise exception 'GST rate must be between 0%% and 50%%'; end if;
  if s#>>'{billing,model}' not in ('prepaid_packages','fixed_in_advance','postpaid_lessons','pay_per_lesson') then
    raise exception 'Unknown billing model'; end if;
  if s#>>'{tutor_pay,mode}' not in ('off','report','full') then raise exception 'Unknown tutor pay mode'; end if;
  if s#>>'{tutor_pay,payable_when}' not in ('taught','parent_paid') then raise exception 'Unknown payable rule'; end if;
  if s#>>'{invoicing,grouping}' not in ('family','student') then raise exception 'Unknown invoice grouping'; end if;
  if s#>>'{lessons,attendance_by}' not in ('tutor','admin') then raise exception 'Unknown attendance setting'; end if;
  if s#>>'{lessons,cancellations_marked_by}' not in ('admin','tutor') then raise exception 'Unknown cancellation setting'; end if;
  if s#>>'{lessons,compensation_entered_by}' not in ('admin','tutor') then raise exception 'Unknown compensation setting'; end if;
  if s#>>'{lessons,trials_flagged_by}' not in ('admin','tutor') then raise exception 'Unknown trial setting'; end if;
  if s#>>'{lessons,attendance_window_days}' is not null and (s#>>'{lessons,attendance_window_days}' !~ '^[0-9]{1,3}$'
     or (s#>>'{lessons,attendance_window_days}')::int not between 1 and 60) then raise exception 'Attendance window must be 1-60 days'; end if;
  if not (s#>'{payments,modes}' ?| array['manual_paynow','statement_matching','hitpay','stripe']) then
    raise exception 'Pick at least one way for parents to pay'; end if;
  -- T4 S0 (centre money options). Every new key is optional, so settings saved before this migration stay valid;
  -- a key that is present must be right. assets/js/org-settings.js holds the labels and defaults (tests/org-settings.test.js compares the enums).
  if s#>>'{tutor_pay,rate_model}' is not null and s#>>'{tutor_pay,rate_model}' not in ('per_lesson','per_hour','per_student_lesson','monthly_fixed','percent_of_fee') then raise exception 'Unknown tutor pay rate'; end if;
  if s#>>'{tutor_pay,percent_base}' is not null and s#>>'{tutor_pay,percent_base}' not in ('billed_after_discounts','list_price') then raise exception 'Unknown percentage pay base'; end if;
  if s#>>'{tutor_pay,part_payments}' is not null and s#>>'{tutor_pay,part_payments}' not in ('after_full','pro_rata') then raise exception 'Unknown part-payment pay rule'; end if;
  if s#>>'{tutor_pay,cancelled_lessons}' is not null and s#>>'{tutor_pay,cancelled_lessons}' not in ('pay_if_charged','pay_rate','pay_nothing') then raise exception 'Unknown cancelled-lesson pay rule'; end if;
  if s#>>'{tutor_pay,group_count}' is not null and s#>>'{tutor_pay,group_count}' not in ('attended','enrolled') then raise exception 'Unknown group pay count'; end if;
  if s#>>'{billing,deposit,mode}' is not null and s#>>'{billing,deposit,mode}' not in ('none','fixed','percent_first_month') then raise exception 'Unknown deposit mode'; end if;
  if s#>>'{billing,deposit,due}' is not null and s#>>'{billing,deposit,due}' not in ('with_first_invoice','before_first_lesson') then raise exception 'Unknown deposit due rule'; end if;
  if s#>>'{billing,deposit,waived_by}' is not null and s#>>'{billing,deposit,waived_by}' not in ('owner','issue_invoices','nobody') then raise exception 'Unknown deposit waiver rule'; end if;
  if s#>>'{billing,deposit,release}' is not null and s#>>'{billing,deposit,release}' not in ('refund_full','refund_less_unpaid','admin_decides') then raise exception 'Unknown deposit release rule'; end if;
  if s#>>'{billing,deposit,refund_started_by}' is not null and s#>>'{billing,deposit,refund_started_by}' not in ('owner','issue_invoices','record_payments') then raise exception 'Unknown deposit refund starter'; end if;   -- B9-FIX D1
  if s#>>'{billing,deposit,refund_approved_by}' is not null and s#>>'{billing,deposit,refund_approved_by}' not in ('owner','staff','four_eyes') then raise exception 'Unknown deposit refund approver'; end if;
  if s#>>'{billing,late_fee,repeat}' is not null and s#>>'{billing,late_fee,repeat}' not in ('none','once','monthly') then raise exception 'Unknown late fee repeat'; end if;
  if s#>>'{billing,late_fee,type}' is not null and s#>>'{billing,late_fee,type}' not in ('fixed','percent') then raise exception 'Unknown late fee type'; end if;
  if s#>>'{billing,late_fee,show_as}' is not null and s#>>'{billing,late_fee,show_as}' not in ('next_invoice_line','own_invoice') then raise exception 'Unknown late fee placement'; end if;
  if s#>>'{billing,late_fee,waived_by}' is not null and s#>>'{billing,late_fee,waived_by}' not in ('owner','issue_invoices') then raise exception 'Unknown late fee waiver rule'; end if;
  if s#>>'{lessons,class_type}' is not null and s#>>'{lessons,class_type}' not in ('one_to_one','group','both') then raise exception 'Unknown class type'; end if;
  foreach k in array array['{billing,deposit,taxable}','{billing,deposit,top_up}','{billing,deposit,set_off_unpaid}','{billing,deposit,final_month}','{billing,trials,charged}'] loop
    v := s #> k::text[];
    if v is not null and jsonb_typeof(v) not in ('boolean','null') then raise exception 'Setting % must be yes or no', k; end if;
  end loop;
  for r in select * from (values
    ('{billing,deposit,percent_bp}', 0, 10000, 'Deposit percentage must be between 0% and 100%'),
    ('{billing,deposit,forfeit_notice_days}', 0, 90, 'Deposit notice must be 0-90 days'),
    ('{billing,late_fee,percent_bp}', 0, 10000, 'Late fee percentage must be between 0% and 100%'),
    ('{billing,late_fee,after_days}', 0, 365, 'Late fee grace period must be 0-365 days'),
    ('{billing,late_fee,cap_cents}', 0, 100000000, 'Late fee limit must be a whole number of cents, 0 to 100000000'),
    ('{billing,late_fee,amount_cents}', 0, 100000000, 'Late fee amount must be a whole number of cents, 0 to 100000000'),
    ('{billing,one_off_fees,deposit_cents}', 0, 100000000, 'Deposit amount must be a whole number of cents, 0 to 100000000'),
    ('{profile,next_invoice_number}', 1, 999999999, 'Next invoice number must be a whole number, 1 or more')
  ) as c(p, lo, hi, msg) loop
    v := s #> r.p::text[];
    if v is not null and jsonb_typeof(v) <> 'null' and not (case when jsonb_typeof(v) = 'number' and v::text ~ '^[0-9]{1,12}$'
         then (v#>>'{}')::bigint between r.lo and r.hi else false end) then
      raise exception '%', r.msg; end if;
  end loop;
  -- a percentage mode needs a real percentage (1 = 0.01%)
  if s#>>'{billing,deposit,mode}' = 'percent_first_month' and coalesce((s#>>'{billing,deposit,percent_bp}')::int, 0) < 1 then
    raise exception 'Deposit percentage must be between 0.01%% and 100%%'; end if;
  if s#>>'{billing,late_fee,type}' = 'percent' and coalesce((s#>>'{billing,late_fee,percent_bp}')::int, 0) < 1 then
    raise exception 'Late fee percentage must be between 0.01%% and 100%%'; end if;
  -- T6 step 2 (tutors change their own lessons). Every key is optional; a key that is present must be right. assets/js/org-settings.js has the labels and defaults.
  if s#>>'{lessons,timetable_editing}' is not null and s#>>'{lessons,timetable_editing}' not in ('admin_only','tutors_direct','tutors_propose') then raise exception 'Unknown timetable editing setting'; end if;
  if s#>>'{lessons,notify_family}' is not null and s#>>'{lessons,notify_family}' not in ('off','list_for_admin') then raise exception 'Unknown family notice setting'; end if;
  if s#>'{lessons,tutors_edit}' is not null and jsonb_typeof(s#>'{lessons,tutors_edit}') not in ('object','null') then raise exception 'Tutor editing switches are malformed'; end if;
  foreach k in array array['{lessons,tutors_edit,postpone}','{lessons,tutors_edit,cancel}','{lessons,tutors_edit,weekly_slots}','{lessons,tutors_edit,generate}','{lessons,tutors_edit,one_off}','{lessons,tutors_edit,link}'] loop
    v := s #> k::text[];
    if v is not null and jsonb_typeof(v) not in ('boolean','null') then raise exception 'Setting % must be yes or no', k; end if;
  end loop;
  for r in select * from (values
    ('{lessons,min_notice_hours}', 0, 168, 'Notice before a change must be 0-168 hours'),
    ('{lessons,max_changes_per_month}', 0, 500, 'Changes per tutor per month must be 0-500 (0 = no limit)'),
    ('{tutors,leave_min_notice_days}', 0, 365, 'Notice for a tutor leaving must be 0-365 days')
  ) as c(p, lo, hi, msg) loop
    v := s #> r.p::text[];
    if v is not null and jsonb_typeof(v) <> 'null' and not (case when jsonb_typeof(v) = 'number' and v::text ~ '^[0-9]{1,4}$'
         then (v#>>'{}')::bigint between r.lo and r.hi else false end) then
      raise exception '%', r.msg; end if;
  end loop;
  -- billing starts from: empty, or a real date between 2020-01-01 and 2100-01-01
  if s#>'{billing,starts_from}' is not null and jsonb_typeof(s#>'{billing,starts_from}') <> 'null' then
    if jsonb_typeof(s#>'{billing,starts_from}') <> 'string' then raise exception 'Billing start must be a date'; end if;
    bs := s#>>'{billing,starts_from}';
    if bs <> '' then
      if bs !~ '^[0-9]{4}-[0-9]{2}-[0-9]{2}$' then raise exception 'Billing start must be a date (YYYY-MM-DD)'; end if;
      begin perform make_date(substr(bs,1,4)::int, substr(bs,6,2)::int, substr(bs,9,2)::int);
      exception when others then raise exception 'Billing start must be a real date'; end;
      if bs < '2020-01-01' or bs > '2100-01-01' then raise exception 'Billing start must be between 2020 and 2100'; end if;
    end if;
  end if;
  -- T7.3 (invoice, receipt and reminder emails to families). Every key is optional; a key that is present must be right. assets/js/org-settings.js has the labels and
  -- defaults and assets/js/invoice-email-core.js the placeholder list (tests/org-settings.test.js and tests/invoice-email-core.test.js compare them with this).
  if s#>'{email}' is not null and jsonb_typeof(s#>'{email}') not in ('object','null') then raise exception 'Email settings are malformed'; end if;
  if s#>>'{email,mode}' is not null and s#>>'{email,mode}' not in ('off','staff_send','auto_on_issue') then raise exception 'Unknown email sending setting'; end if;
  foreach k in array array['{email,receipts}','{email,late_fee_notice}','{email,reminders,enabled}'] loop
    v := s #> k::text[];
    if v is not null and jsonb_typeof(v) not in ('boolean','null') then raise exception 'Setting % must be yes or no', k; end if;
  end loop;
  for r in select * from (values
    ('{email,reminders,first_after_days}', 1, 90, 'Send the first reminder 1-90 days after the due date'),
    ('{email,reminders,repeat_days}', 0, 90, 'Repeat reminders every 0-90 days (0 = only one reminder)'),
    ('{email,reminders,max_count}', 1, 10, 'Send 1-10 reminders at most'),
    ('{email,daily_cap}', 1, 300, 'Emails per day must be 1-300'),
    ('{email,per_hour}', 1, 300, 'Emails per hour must be 1-300')
  ) as c(p, lo, hi, msg) loop
    v := s #> r.p::text[];
    if v is not null and jsonb_typeof(v) <> 'null' and not (case when jsonb_typeof(v) = 'number' and v::text ~ '^[0-9]{1,4}$'
         then (v#>>'{}')::bigint between r.lo and r.hi else false end) then
      raise exception '%', r.msg; end if;
  end loop;
  -- the wording: plain text, a limited set of fields in {braces}
  if s#>'{email,templates}' is not null and jsonb_typeof(s#>'{email,templates}') not in ('object','null') then raise exception 'Email wording is malformed'; end if;
  foreach k in array array['invoice','receipt','reminder','late_fee'] loop
    foreach tp in array array['subject','body'] loop
      v := s #> array['email','templates',k,tp];
      if v is not null and jsonb_typeof(v) <> 'null' then
        if jsonb_typeof(v) <> 'string' then raise exception 'Email wording must be text'; end if;
        if length(v#>>'{}') > (case tp when 'subject' then 120 else 1000 end) then raise exception 'Email wording is too long (subject 120, message 1000 characters)'; end if;
        if regexp_replace(v#>>'{}', '\{(name|centre|number|amount|due_date|link|contact|paid_on|days_overdue)\}', '', 'g') ~ '[{}]' then
          raise exception 'Email wording can only use {name} {centre} {number} {amount} {due_date} {link} {contact} {paid_on} {days_overdue}'; end if;
      end if;
    end loop;
  end loop;
  if s#>>'{email,mode}' is not null and s#>>'{email,mode}' <> 'off' and coalesce((s#>>'{invoicing,delivery,share_link}')::boolean, true) = false then
    raise exception 'Emailing invoices needs the shareable invoice link switched on'; end if;
  if nullif(trim(coalesce(s#>>'{profile,reply_to_email}', '')), '') is not null and trim(s#>>'{profile,reply_to_email}') !~ '^[^@\s<>,;]+@[^@\s<>,;]+\.[^@\s<>,;]+$' then
    raise exception 'The reply-to email address doesn''t look right'; end if;
  -- T18 step 4 (make-up credits). Every key is optional; a key that is present must be right. assets/js/org-settings.js has the labels and defaults.
  if s#>>'{billing,credits,rule}' is not null and s#>>'{billing,credits,rule}' not in ('none','one_per_missed') then raise exception 'Unknown make-up credit rule'; end if;
  if s#>>'{billing,credits,earn_absences}' is not null and s#>>'{billing,credits,earn_absences}' not in ('none','notice_only','notice_and_late','all_missed') then raise exception 'Unknown rule for credits from absences'; end if;
  if s#>>'{billing,credits,earn_tutor_cancel}' is not null and s#>>'{billing,credits,earn_tutor_cancel}' not in ('staff_decide','automatic') then raise exception 'Unknown rule for credits from tutor cancellations'; end if;
  if s#>>'{billing,credits,grant_by}' is not null and s#>>'{billing,credits,grant_by}' not in ('manage_timetable','owner') then raise exception 'Unknown rule for who grants credits'; end if;
  if s#>>'{billing,credits,book_by}' is not null and s#>>'{billing,credits,book_by}' not in ('manage_timetable','owner') then raise exception 'Unknown rule for who books make-ups'; end if;
  if s#>>'{billing,credits,makeup_price}' is not null and s#>>'{billing,credits,makeup_price}' not in ('free','if_missed_not_charged') then raise exception 'Unknown make-up price rule'; end if;
  v := s #> '{billing,credits,earn_holiday}';
  if v is not null and jsonb_typeof(v) not in ('boolean','null') then raise exception 'Setting {billing,credits,earn_holiday} must be yes or no'; end if;
  v := s #> '{billing,credit_expiry_days}';
  if v is not null and jsonb_typeof(v) <> 'null' and not (case when jsonb_typeof(v) = 'number' and v::text ~ '^[0-9]{1,4}$' then (v#>>'{}')::bigint between 0 and 3650 else false end) then
    raise exception 'Credits must expire after 0-3650 days (0 = never)'; end if;
  -- T6 step 6: how many days a tutor's request waits for an answer (optional, default 14). assets/js/org-settings.js has the label.
  v := s #> '{lessons,request_expiry_days}';
  if v is not null and jsonb_typeof(v) <> 'null' and not (case when jsonb_typeof(v) = 'number' and v::text ~ '^[0-9]{1,3}$'
       then (v#>>'{}')::bigint between 1 and 90 else false end) then
    raise exception 'A request must wait 1-90 days for an answer'; end if;
  -- T3.10 (staff add PAST lessons). Optional; a key that is present must be right. assets/js/org-settings.js has the label and default (31).
  v := s #> '{lessons,backfill_allowed_days}';
  if v is not null and jsonb_typeof(v) <> 'null' and not (case when jsonb_typeof(v) = 'number' and v::text ~ '^[0-9]{1,3}$'
       then (v#>>'{}')::bigint between 0 and 366 else false end) then
    raise exception 'Days staff may add past lessons must be 0-366 (0 = off)'; end if;
  -- T41 (WhatsApp to families and staff). Every key is optional; a key that is present must be right. EVERYTHING defaults to off. assets/js/org-settings.js has the labels and defaults and
  -- assets/js/whatsapp-core.js the field lists (tests/org-settings.test.js and tests/whatsapp-core.test.js compare them with this).
  if s#>'{whatsapp}' is not null and jsonb_typeof(s#>'{whatsapp}') not in ('object','null') then raise exception 'WhatsApp settings are malformed'; end if;
  foreach k in array array['{whatsapp,enabled}','{whatsapp,test_mode}','{whatsapp,lesson_reminder,enabled}','{whatsapp,overdue,enabled}','{whatsapp,receipt,enabled}','{whatsapp,absence,enabled}',
      '{whatsapp,staff_alert,enabled}','{whatsapp,staff_alert,on_move}','{whatsapp,staff_alert,on_cancel}','{whatsapp,staff_alert,on_add}','{whatsapp,quiet_hours,enabled}'] loop
    v := s #> k::text[];
    if v is not null and jsonb_typeof(v) not in ('boolean','null') then raise exception 'Setting % must be yes or no', k; end if;
  end loop;
  if s#>>'{whatsapp,invoice,mode}' is not null and s#>>'{whatsapp,invoice,mode}' not in ('off','staff_send','auto_on_issue') then raise exception 'Unknown WhatsApp invoice sending setting'; end if;
  for r in select * from (values
    ('{whatsapp,lesson_reminder,hours_before}', 1, 72, 'Send the lesson reminder 1-72 hours before the lesson'),
    ('{whatsapp,overdue,first_after_days}', 1, 90, 'Send the first WhatsApp reminder 1-90 days after the due date'),
    ('{whatsapp,overdue,repeat_days}', 0, 90, 'Repeat WhatsApp reminders every 0-90 days (0 = only one reminder)'),
    ('{whatsapp,overdue,max_count}', 1, 10, 'Send 1-10 WhatsApp reminders at most'),
    ('{whatsapp,daily_cap}', 1, 1000, 'WhatsApp messages per day must be 1-1000'),
    ('{whatsapp,per_hour}', 1, 1000, 'WhatsApp messages per hour must be 1-1000')
  ) as c(p, lo, hi, msg) loop
    v := s #> r.p::text[];
    if v is not null and jsonb_typeof(v) <> 'null' and not (case when jsonb_typeof(v) = 'number' and v::text ~ '^[0-9]{1,4}$'
         then (v#>>'{}')::bigint between r.lo and r.hi else false end) then
      raise exception '%', r.msg; end if;
  end loop;
  foreach k in array array['from','to'] loop
    v := s #> array['whatsapp','quiet_hours',k];
    if v is not null and jsonb_typeof(v) <> 'null' and (jsonb_typeof(v) <> 'string' or (v#>>'{}') !~ '^([01][0-9]|2[0-3]):[0-5][0-9]$') then
      raise exception 'Quiet hours must be times like 21:00 and 08:00'; end if;
  end loop;
  v := s #> '{whatsapp,staff_alert,number}';
  if v is not null and jsonb_typeof(v) <> 'null' and (jsonb_typeof(v) <> 'string' or ((v#>>'{}') <> '' and (v#>>'{}') !~ '^\+[1-9][0-9]{7,14}$')) then
    raise exception 'The staff alert number must start with + and the country code, like +6591234567'; end if;
  -- the centre's own template names and which {field} fills each {{n}} of the template (positional variables)
  if s#>'{whatsapp,templates}' is not null and jsonb_typeof(s#>'{whatsapp,templates}') not in ('object','null') then raise exception 'WhatsApp template settings are malformed'; end if;
  foreach k in array array['lesson_reminder','invoice','overdue','receipt','absence','staff_alert'] loop
    v := s #> array['whatsapp','templates',k];
    if v is not null and jsonb_typeof(v) <> 'null' then
      if jsonb_typeof(v) <> 'object' then raise exception 'WhatsApp template settings are malformed'; end if;
      tp := v->>'name';
      if tp is not null and tp !~ '^[a-z0-9_]{0,80}$' then raise exception 'A WhatsApp template name uses only small letters, numbers and underscores'; end if;
      tp := v->>'language';
      if tp is not null and tp !~ '^([a-z]{2}(_[A-Z]{2})?)?$' then raise exception 'A WhatsApp template language looks like en or en_GB'; end if;
      if v->'vars' is not null and jsonb_typeof(v->'vars') <> 'null' then
        if jsonb_typeof(v->'vars') <> 'array' or jsonb_array_length(v->'vars') > 8 then raise exception 'A WhatsApp template can fill 0-8 fields'; end if;
        if exists (select 1 from jsonb_array_elements(v->'vars') e where jsonb_typeof(e) <> 'string' or not ((e#>>'{}') = any (public.wa_allowed_fields(k)))) then
          raise exception 'WhatsApp wording can only use these fields for %: %', replace(k, '_', ' '), array_to_string(public.wa_allowed_fields(k), ' '); end if;
      end if;
    end if;
  end loop;
  if coalesce((s#>>'{whatsapp,enabled}')::boolean, false) and (coalesce(s#>>'{whatsapp,invoice,mode}', 'off') <> 'off' or coalesce((s#>>'{whatsapp,overdue,enabled}')::boolean, false))
     and coalesce((s#>>'{invoicing,delivery,share_link}')::boolean, true) = false then
    raise exception 'WhatsApp invoice messages need the shareable invoice link switched on'; end if;
  -- T6.5 (a tutor changes or stops their own weekly slot from a day; tutors tapping to contact parents). Every key is optional; a key that is present must be right.
  -- assets/js/org-settings.js has the labels and defaults (tests/org-settings.test.js compares the values with this). Read as of TODAY.
  if s#>'{tutor_edit}' is not null and jsonb_typeof(s#>'{tutor_edit}') not in ('object','null') then raise exception 'Tutor weekly-slot settings are malformed'; end if;
  if s#>'{tutors}' is not null and jsonb_typeof(s#>'{tutors}') not in ('object','null') then raise exception 'Tutor settings are malformed'; end if;
  foreach k in array array['{tutor_edit,change_notice_days}','{tutor_edit,stop_notice_days}'] loop
    v := s #> k::text[];
    if v is not null and jsonb_typeof(v) <> 'null' and not (case when jsonb_typeof(v) = 'number' and v::text ~ '^[0-9]{1,3}$' then (v#>>'{}')::bigint between 0 and 180 else false end) then
      raise exception 'Notice for a tutor''s weekly-slot change or stop must be 0-180 days'; end if;
  end loop;
  if coalesce(nullif(s#>>'{tutor_edit,stop_notice_days}', '')::int, 14) < coalesce(nullif(s#>>'{tutor_edit,change_notice_days}', '')::int, 7) then
    raise exception 'Stopping a weekly slot needs at least as many days of notice as changing it'; end if;
  if s#>>'{tutor_edit,inside_notice}' is not null and s#>>'{tutor_edit,inside_notice}' not in ('request','refuse') then raise exception 'Unknown rule for a weekly-slot change inside the notice'; end if;
  if s#>>'{tutors,may_contact_parents}' is not null and s#>>'{tutors,may_contact_parents}' not in ('off','tap_to_contact') then raise exception 'Unknown rule for tutors contacting parents'; end if;
  if s#>>'{tutors,leave_requires_pay_settled}' is not null and s#>>'{tutors,leave_requires_pay_settled}' not in ('warn','block') then raise exception 'Unknown rule for a tutor leaving while pay is unsettled'; end if;   -- T24c.5
end $$;

-- ---------------------------------------------------------------- 9. org_invite: an ended tutor invited again is re-linked (payout_permission's version + this)
create or replace function public.org_invite(p_org uuid, p_email text, p_name text, p_role text, p_perms text[], p_employment text)
returns uuid language plpgsql security definer set search_path = public as $$
declare m uuid; bad text; prev uuid;
begin
  if not org_can(p_org, 'owner') then raise exception 'Only the owner can add people' using errcode = '42501'; end if;
  if p_role not in ('staff','tutor') then raise exception 'Invite staff or tutors (parents come later)'; end if;
  select x into bad from unnest(coalesce(p_perms, '{}')) x
   where x not in ('manage_timetable','manage_students','manage_tutors','issue_invoices','record_payments','view_revenue','run_tutor_pay','view_audit_log','view_payout_details') limit 1;
  if bad is not null then raise exception 'Unknown permission %', bad; end if;
  -- T24c.5: the same person coming BACK to a centre they left: their old membership (same id, so the same tutor identity, lessons and pay history) becomes active again
  if p_role = 'tutor' then
    select m.id into prev from memberships m where m.org_id = p_org and m.role = 'tutor' and m.status = 'ended'
       and (lower(m.invited_email) = lower(trim(p_email)) or exists (select 1 from auth.users u where u.id = m.user_id and lower(u.email) = lower(trim(p_email))))
     order by m.created_at limit 1;
    if prev is not null then
      update memberships set status = 'active', display_name = trim(p_name), employment_type = p_employment, invited_email = lower(trim(p_email)) where id = prev;
      return prev;
    end if;
  end if;
  if exists (select 1 from memberships where org_id = p_org and lower(invited_email) = lower(trim(p_email))) then
    raise exception 'Already invited'; end if;
  insert into memberships(org_id, invited_email, display_name, role, permissions, employment_type, status)
  values (p_org, lower(trim(p_email)), trim(p_name), p_role, case when p_role = 'staff' then coalesce(p_perms, '{}') else '{}' end,
          case when p_role = 'tutor' then p_employment end, 'invited') returning id into m;
  return m;
end $$;

-- ---------------------------------------------------------------- 10. the data export lists the new table (ux2_export's catalogue + tutor_leaves)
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
  ('households', 'include', 'org_id', 'id', 'uuid', null, array['id','name','phone_key','created_at'], null),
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
     'TutorDeck''s billing-provider record for the centre (Stripe customer and subscription ids). You can see these in your own Stripe account; the fee history is in the plan and monthly fee files.')
  ) v(tbl, mode, org_col, key_col, key_type, filter, cols, reason)
$$;

-- ---------------------------------------------------------------- 11. who may call what
do $$
declare f text;
begin
  foreach f in array array['staff_leave_preview(uuid,uuid,date)', 'staff_leave_start(uuid,uuid,date,text,text,boolean)', 'staff_leave_cancel(uuid,uuid,text)', 'staff_leave_decline(uuid,uuid,text)',
    'staff_leave_people(uuid)', 'staff_needs_tutor(uuid)', 'tutor_leave_state()', 'tutor_leave_request(uuid,date,text)', 'tutor_leave_withdraw(uuid)',
    'tutor_ended_pay_centres()', 'tutor_ended_pay_month(uuid,date)', 'tutor_ended_pay_lessons(uuid,date)'] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
  -- internal: no browser role may call these (the daily job and the functions above do)
  foreach f in array array['td_leave_gate(uuid)', 'td_leave_pay(uuid,uuid,date)', 'td_leave_cfg(uuid,date)', 'td_leave_unassign(uuid)', 'td_leave_flip_due(uuid)', 'tutor_ended_pay_orgs()', 'td_settings_raw(uuid,date)', 'td_impersonate_owner(uuid)', 'td_restore_claims(text)',
    'tutor_leave_audit()', 'memberships_leave_guard()', 'lessons_leave_guard()', 'slots_leave_guard()'] loop
    execute format('revoke all on function public.%s from public, anon, authenticated', f);
  end loop;
end $$;
