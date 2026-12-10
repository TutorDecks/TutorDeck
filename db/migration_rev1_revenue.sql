-- =====================================================================================================
-- REV1 — centre revenue (Money > Revenue): one read-only function for the owner's revenue screen.   undo: migration_rev1_revenue_down.sql
-- =====================================================================================================
-- Run order everywhere: … → b14_fix → year_stream → std3_centre → rev1_revenue (LAST link). Needs centre_money, centre_invoice_run, centre_payments,
-- centre_deposits, centre_refunds (payment methods family_credit / deposit), centre_tutor_pay (tutor_pay_payments), tutor_access (lessons.taught_by,
-- session_id) and year_stream (std_split_class). Adds ONE function and no table, column, policy, trigger or data change. Replaces no function.
-- Safe to run twice. DEV first (docs/orchestrator/dev-apply-pack-rev1.sql); centre work: it stays on dev.
--
-- centre_revenue(p_org, p_month) -> jsonb. Who: the centre OWNER and STAFF with the permission `view_revenue` (the permission that already gives
--   centre_revenue_totals). Staff without it: NOT_ALLOWED. Tutors, parents, switched-off staff, solo owners, other centres, strangers, anonymous: NOT_FOUND.
--   Tutor PAY figures (the pay series, the month's pay, pay per tutor) are only filled in for callers who may also see tutor pay (`run_tutor_pay`,
--   the permission of Money > Tutor pay); for anyone else they are null and `can_see_pay` is false. Parents' payments and prices never reach a tutor:
--   a tutor gets NOT_FOUND from this function, whatever the centre's settings.
--
-- WHAT THE NUMBERS MEAN (months are calendar months; dates are already the centre's local dates; "today" is in the centre's time zone)
--   invoiced    issued LESSON and LATE-FEE invoices (total, GST included) minus the issued credit notes against them. A lesson invoice counts in its
--               billing month (period_start; issue date if none); a late fee in the month it was issued; a credit note in the month of the invoice
--               it credits (so a credit note issued later lowers that earlier month). Drafts and void documents never count. Refundable DEPOSIT
--               invoices (and credit notes against them) are NOT revenue and are left out; so are OPENING balances (debts carried over from
--               the centre's previous system). A cancelled lesson whose charge is still empty is never on an issued invoice, so it is never counted.
--   collected   money received from families in the month (by the payment's received date), minus reversals; NOT the internal moves (paid from
--               family credit or from a deposit), and NOT the part of a payment that paid a deposit invoice. Same rule as centre_revenue_totals.
--   outstanding what is still owed TODAY on the invoices counted as "invoiced" in that month (total − credit notes − payments, never below 0);
--               overdue = the part of it on invoices whose due date has passed.
--   tutor pay   what the centre recorded as PAID to tutors in the month (Money > Tutor pay, by the payment date), minus reversals.
--   margin      collected − tutor pay (cash in minus cash out to tutors, the same month). Not profit: rent and other costs are not in TutorDeck.
--   deposits    shown on their own: deposit money received in the month and deposits held today (never part of the numbers above).
--   breakdowns  the month's invoiced LESSON lines (before discounts, GST and credit notes) by subject, by the student's year (the year part of the
--               student's level: "Sec 2 G3" -> "Sec 2"), and by tutor (lessons taught that month, value of their invoiced lessons, pay recorded).
-- =====================================================================================================

create or replace function public.centre_revenue(p_org uuid, p_month date default null) returns jsonb
language plpgsql stable security definer set search_path = public as $$
declare tz text; today date; m0 date; m_end date; s0 date; pay_ok boolean; r jsonb;
begin
  -- REV1: who may ask
  if auth.uid() is null then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  select o.timezone into tz from organisations o where o.id = p_org and o.kind = 'centre';
  if tz is null or not exists (select 1 from memberships m where m.org_id = p_org and m.user_id = auth.uid() and m.status = 'active' and m.role in ('owner', 'staff')) then
    raise exception 'NOT_FOUND' using errcode = 'P0001';
  end if;
  if not org_can(p_org, 'view_revenue') then
    raise exception 'NOT_ALLOWED: your account can''t see revenue at this centre (ask the owner for the "View revenue" permission)' using errcode = '42501';
  end if;
  pay_ok := org_can(p_org, 'run_tutor_pay');
  today := (now() at time zone tz)::date;
  m0 := date_trunc('month', coalesce(p_month, today))::date;
  if m0 < date '2000-01-01' or m0 > (date_trunc('month', today) + interval '1 year')::date then
    raise exception 'BAD_MONTH: choose a month between 2000 and next year' using errcode = 'P0001';
  end if;
  m_end := (m0 + interval '1 month')::date;                 -- exclusive
  s0 := (m0 - interval '11 months')::date;                  -- the chart: 12 months ending with the chosen one

  with
  -- every issued revenue document with the month it counts in (a credit note takes the month of the invoice it credits)
  base as (
    select i.id, i.kind, date_trunc('month', case when i.kind = 'late_fee' then i.issue_date else coalesce(i.period_start, i.issue_date) end)::date as mk, i.total_cents, i.due_date
      from centre_invoices i
     where i.org_id = p_org and i.status = 'issued' and i.kind in ('lesson', 'late_fee')),
  docs as (
    select * from base
    union all
    select n.id, 'credit_note', b.mk, -n.total_cents, null::date
      from centre_invoices n join base b on b.id = n.credits_invoice_id
     where n.org_id = p_org and n.status = 'issued' and n.kind = 'credit_note'),
  months as (select generate_series(s0, m0, interval '1 month')::date as mk),
  inv as (select d.mk, sum(d.total_cents) as c from docs d where d.mk >= s0 and d.mk <= m0 group by d.mk),
  cash as (
    select date_trunc('month', p.received_on)::date as mk,
           sum(case when p.method in ('family_credit', 'deposit') then 0 when p.kind = 'payment' then p.amount_cents else -p.amount_cents end) as c
      from centre_payments p where p.org_id = p_org and p.received_on >= s0 and p.received_on < m_end group by 1),
  depin as (
    select date_trunc('month', p.received_on)::date as mk, sum(a.cents) as c
      from centre_payment_allocations a join centre_payments p on p.id = a.payment_id and p.org_id = a.org_id
      join centre_invoices i on i.id = a.invoice_id and i.org_id = a.org_id and i.kind = 'deposit'
     where a.org_id = p_org and p.received_on >= s0 and p.received_on < m_end and p.method not in ('family_credit', 'deposit') group by 1),
  pay as (
    select date_trunc('month', t.paid_on)::date as mk, sum(case when t.kind = 'payment' then t.amount_cents else -t.amount_cents end) as c
      from tutor_pay_payments t where t.org_id = p_org and t.paid_on >= s0 and t.paid_on < m_end group by 1),
  series as (
    select m.mk, coalesce(inv.c, 0) as invoiced, coalesce(cash.c, 0) - coalesce(depin.c, 0) as collected, case when pay_ok then coalesce(pay.c, 0) end as tpay
      from months m left join inv on inv.mk = m.mk left join cash on cash.mk = m.mk left join depin on depin.mk = m.mk left join pay on pay.mk = m.mk),
  -- the chosen month: what is still owed TODAY on its invoices (credit notes and payments of any date count)
  bal as (
    select d.id, d.due_date, b.balance_cents
      from docs d cross join lateral centre_balance_rows(p_org, array[d.id]) b
     where d.mk = m0 and d.kind <> 'credit_note'),
  -- breakdowns: the month's invoiced lesson lines
  lines as (
    select l.lesson_id, l.line_cents as cents, nullif(btrim(ls.subject), '') as subject, nullif(btrim((std_split_class(null, s.level)).o_level), '') as yr,
           ls.student_id, ls.taught_by
      from centre_invoice_lines l join docs d on d.id = l.invoice_id and d.kind = 'lesson' and d.mk = m0
      join lessons ls on ls.id = l.lesson_id and ls.org_id = l.org_id
      left join students s on s.id = ls.student_id and s.org_id = ls.org_id
     where l.org_id = p_org and l.lesson_id is not null),
  taught as (
    select l.taught_by as mid, count(distinct coalesce(l.session_id, l.id)) as n
      from lessons l where l.org_id = p_org and l.status = 'done' and l.taught_by is not null and l.lesson_date >= m0 and l.lesson_date < m_end group by 1),
  billed as (select taught_by as mid, sum(cents) as c from lines where taught_by is not null group by 1),
  paid as (
    select t.membership_id as mid, sum(case when t.kind = 'payment' then t.amount_cents else -t.amount_cents end) as c
      from tutor_pay_payments t where t.org_id = p_org and t.paid_on >= m0 and t.paid_on < m_end and t.membership_id is not null group by 1),
  ids as (select mid from taught union select mid from billed union select mid from paid where pay_ok)
  select jsonb_build_object(
    'today', to_char(today, 'YYYY-MM-DD'), 'month', to_char(m0, 'YYYY-MM-DD'), 'this_month', to_char(date_trunc('month', today), 'YYYY-MM-DD'),
    'can_see_pay', pay_ok,
    'series', (select jsonb_agg(jsonb_build_object('month', to_char(x.mk, 'YYYY-MM-DD'), 'invoiced_cents', x.invoiced, 'collected_cents', x.collected, 'tutor_pay_cents', x.tpay) order by x.mk) from series x),
    'summary', (select jsonb_build_object(
        'invoiced_cents', coalesce(sum(d.total_cents) filter (where d.kind <> 'credit_note'), 0),
        'credited_cents', coalesce(-sum(d.total_cents) filter (where d.kind = 'credit_note'), 0),
        'invoices', count(*) filter (where d.kind <> 'credit_note'))
        from docs d where d.mk = m0)
      || (select jsonb_build_object(
        'outstanding_cents', coalesce(sum(b.balance_cents), 0),
        'overdue_cents', coalesce(sum(b.balance_cents) filter (where b.due_date < today), 0),
        'overdue_invoices', count(*) filter (where b.balance_cents > 0 and b.due_date < today)) from bal b)
      || (select jsonb_build_object('collected_cents', x.collected, 'tutor_pay_cents', x.tpay) from series x where x.mk = m0),
    -- deposits, on their own (never revenue)
    'deposits', jsonb_build_object(
        'received_cents', coalesce((select x.c from depin x where x.mk = m0), 0),
        'held_cents', coalesce((select sum(g.cents) filter (where g.kind <> 'waived') from centre_deposit_ledger g where g.org_id = p_org), 0)),
    'by_subject', (select coalesce(jsonb_agg(jsonb_build_object('subject', x.subject, 'lessons', x.n, 'invoiced_cents', x.c) order by x.c desc, x.subject nulls last), '[]'::jsonb)
        from (select subject, count(distinct lesson_id) as n, sum(cents) as c from lines group by subject) x),
    'by_year', (select coalesce(jsonb_agg(jsonb_build_object('year', x.yr, 'students', x.st, 'lessons', x.n, 'invoiced_cents', x.c) order by x.c desc, x.yr nulls last), '[]'::jsonb)
        from (select yr, count(distinct student_id) as st, count(distinct lesson_id) as n, sum(cents) as c from lines group by yr) x),
    'by_tutor', (select coalesce(jsonb_agg(jsonb_build_object('membership_id', ids.mid, 'name', coalesce(mm.display_name, 'Former tutor'),
           'lessons_taught', coalesce(taught.n, 0), 'invoiced_cents', coalesce(billed.c, 0),
           'pay_cents', case when pay_ok then coalesce(paid.c, 0) end) order by coalesce(billed.c, 0) desc, coalesce(mm.display_name, 'Former tutor')), '[]'::jsonb)
        from ids left join memberships mm on mm.id = ids.mid and mm.org_id = p_org
        left join taught on taught.mid = ids.mid left join billed on billed.mid = ids.mid left join paid on paid.mid = ids.mid))
    into r;
  return r;
end $$;

revoke all on function public.centre_revenue(uuid, date) from public, anon;
grant execute on function public.centre_revenue(uuid, date) to authenticated, service_role;
