-- OWNER REVENUE (the owner-only revenue chart, page centre-revenue). One function, read-only; no table, column, policy, trigger or data change.   undo: migration_owner_revenue_down.sql
-- Runs after the whole centre chain (needs centre_money, centre_invoice_run, centre_payments, centre_deposits, centre_tutor_pay). Safe to run twice.
-- Run on DEV first (previews use DEV); LIVE only when the bundle that carries the page ships.
--
-- WHO MAY CALL: the centre OWNER only. Staff (even with "View revenue" or "Run tutor pay") get NOT_ALLOWED; tutors, parents, switched-off members,
--   solo organisations, strangers and anonymous callers get NOT_FOUND. Tutors never see revenue, margin or pay in TutorDeck.
--
-- centre_owner_revenue(org, month) → the 12 calendar months ending with `month` (default: this month in the centre's time zone; a future month is
-- brought back to this month), and for the chosen month the outstanding amount, the margin and a breakdown by subject, year and tutor.
--   invoiced   = issued lesson and late-fee invoices by ISSUE date, BEFORE GST, minus credit notes (before GST) issued that month on those invoices.
--                Refundable deposits are never revenue (held for the family) and are left out, as in centre_revenue_totals.
--   collected  = money received by RECEIVED date (payments minus reversals), the same figure as centre_revenue_totals.received_cents: no deposits,
--                no family credit moved onto an invoice (that money was already counted when it came in). Cash, so it includes any GST.
--   tutor pay  = what tutors EARN for the lessons dated in the month (centre_tutor_pay_rows, the Tutor pay page's own calculation: rates in force
--                on the lesson date), plus monthly fixed amounts for the month and bonuses / deductions dated in it. Earned, not paid out: whether
--                the centre has paid the tutor yet doesn't change the margin. A lesson with no rate yet (or waiting for its charge or invoice)
--                counts 0 and is counted in unpriced_lessons so the page can say so.
--   margin     = invoiced − tutor pay (both before GST).
--   outstanding (chosen month only) = what families still owed at the END of that month on issued lesson and late-fee invoices issued up to then
--                (total − money received up to then − credit notes issued up to then; never below 0 per invoice).
--   breakdown  = the lessons DATED in the chosen month (taught or cancelled), grouped by subject, by year (the lesson's level box, else the
--                student's) and by tutor: lessons, billed (their invoice lines on issued invoices, before discounts and GST) and tutor pay.
-- Money is integer cents everywhere. VOLATILE only because it keeps the pay rows in a temp table for the call; it writes no table.
create or replace function public.centre_owner_revenue(p_org uuid, p_month date default null) returns jsonb
language plpgsql volatile security definer set search_path = public, pg_temp as $$
declare v_tz text; v_today date; v_m date; v_end date; v_from date; v_to date; v_mode text; v_months jsonb; v_sel jsonb; v_bd jsonb; v_unpriced int;
begin
  if auth.uid() is null then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  select o.timezone into v_tz from organisations o where o.id = p_org and o.kind = 'centre';
  if v_tz is null or not exists (select 1 from memberships m where m.org_id = p_org and m.user_id = auth.uid() and m.status = 'active' and m.role in ('owner', 'staff')) then
    raise exception 'NOT_FOUND' using errcode = 'P0001';
  end if;
  if not org_can(p_org, 'owner') then
    raise exception 'NOT_ALLOWED: only the centre owner can see revenue and margin' using errcode = '42501';
  end if;
  v_today := (now() at time zone v_tz)::date;
  v_m := least(date_trunc('month', coalesce(p_month, v_today))::date, date_trunc('month', v_today)::date);
  v_end := (v_m + interval '1 month')::date - 1;
  v_from := (v_m - interval '11 months')::date;
  v_to := greatest(v_end, v_today);                                            -- a lesson in the month that was marked after the month ended still counts
  v_mode := coalesce(org_settings_on(p_org, v_today) #>> '{tutor_pay,mode}', 'off');

  create temp table if not exists pg_temp.orv_pay (lesson_id uuid, membership_id uuid, lesson_date date, earn_cents bigint, state text) on commit drop;
  truncate pg_temp.orv_pay;
  insert into pg_temp.orv_pay
    select r.lesson_id, r.membership_id, r.lesson_date, r.earn_cents, r.state from centre_tutor_pay_rows(p_org, v_from, v_to) r where r.lesson_date between v_from and v_end;

  with mon as (
    select (v_from + make_interval(months => g))::date as ms, ((v_from + make_interval(months => g + 1))::date - 1) as me from generate_series(0, 11) g
  ), inv as (
    select date_trunc('month', i.issue_date)::date as ms,
           sum(case when i.kind = 'credit_note' then -i.net_cents else i.net_cents end)::bigint as c
      from centre_invoices i left join centre_invoices ci on ci.id = i.credits_invoice_id and ci.org_id = i.org_id
     where i.org_id = p_org and i.status = 'issued' and i.issue_date between v_from and v_end
       and (i.kind in ('lesson', 'late_fee') or (i.kind = 'credit_note' and coalesce(ci.kind, '') <> 'deposit'))
     group by 1
  ), rec as (
    select date_trunc('month', p.received_on)::date as ms,
           sum(case when p.method = 'family_credit' then 0 when p.kind = 'payment' then p.amount_cents else -p.amount_cents end)::bigint as c
      from centre_payments p where p.org_id = p_org and p.received_on between v_from and v_end group by 1
  ), dep as (
    select date_trunc('month', p.received_on)::date as ms, sum(a.cents)::bigint as c
      from centre_payment_allocations a join centre_payments p on p.id = a.payment_id and p.org_id = a.org_id
      join centre_invoices i on i.id = a.invoice_id and i.org_id = a.org_id and i.kind = 'deposit'
     where a.org_id = p_org and p.received_on between v_from and v_end group by 1
  ), earn as (
    select date_trunc('month', x.lesson_date)::date as ms, sum(coalesce(x.earn_cents, 0))::bigint as c from pg_temp.orv_pay x group by 1
  ), adj as (
    select date_trunc('month', a.effective_on)::date as ms, sum(a.amount_cents)::bigint as c
      from tutor_pay_adjustments a where a.org_id = p_org and a.effective_on between v_from and v_end group by 1
  ), fixed as (
    select mon.ms, sum(f.period_cents)::bigint as c
      from mon cross join (select distinct r.membership_id from tutor_pay_rates r where r.org_id = p_org and r.method = 'monthly_fixed') t
      cross join lateral centre_tutor_monthly(p_org, t.membership_id, mon.ms, mon.me, 31) f
     group by mon.ms
  ), rows as (
    select mon.ms, coalesce(inv.c, 0) as invoiced, coalesce(rec.c, 0) - coalesce(dep.c, 0) as collected,
           coalesce(earn.c, 0) + coalesce(adj.c, 0) + coalesce(fixed.c, 0) as pay
      from mon left join inv using (ms) left join rec using (ms) left join dep using (ms) left join earn using (ms) left join adj using (ms) left join fixed using (ms)
  )
  select jsonb_agg(jsonb_build_object('month', to_char(r.ms, 'YYYY-MM'), 'invoiced_cents', r.invoiced, 'collected_cents', r.collected,
                                      'tutor_pay_cents', r.pay, 'margin_cents', r.invoiced - r.pay) order by r.ms)
    into v_months from rows r;

  select count(*) into v_unpriced from pg_temp.orv_pay x where x.lesson_date between v_m and v_end and x.earn_cents is null;

  -- what families still owed at the end of the chosen month (lesson and late-fee invoices only; deposits are held money, not fees)
  with o as (
    select greatest(i.total_cents
             - coalesce((select sum(a.cents) from centre_payment_allocations a join centre_payments p on p.id = a.payment_id and p.org_id = a.org_id
                          where a.org_id = p_org and a.invoice_id = i.id and p.received_on <= v_end), 0)
             - coalesce((select sum(n.total_cents) from centre_invoices n where n.org_id = p_org and n.credits_invoice_id = i.id and n.status = 'issued' and n.issue_date <= v_end), 0), 0) as owed
      from centre_invoices i where i.org_id = p_org and i.status = 'issued' and i.kind in ('lesson', 'late_fee') and i.issue_date <= v_end
  )
  select jsonb_build_object('outstanding_cents', coalesce(sum(o.owed), 0)::bigint, 'invoices_owing', count(*) filter (where o.owed > 0)) into v_sel from o;

  -- the breakdown: lessons dated in the chosen month
  with l as (
    select l.id, coalesce(nullif(trim(l.subject), ''), '') as subj, coalesce(nullif(trim(l.level), ''), nullif(trim(s.level), ''), '') as yr,
           l.taught_by as mid, coalesce(nullif(trim(m.display_name), ''), '') as tutor,
           coalesce((select sum(ln.line_cents) from centre_invoice_lines ln join centre_invoices ci on ci.id = ln.invoice_id and ci.org_id = ln.org_id
                      where ln.org_id = p_org and ln.lesson_id = l.id and ci.status = 'issued' and ci.kind = 'lesson'), 0)::bigint as billed,
           coalesce((select x.earn_cents from pg_temp.orv_pay x where x.lesson_id = l.id), 0)::bigint as pay
      from lessons l left join students s on s.id = l.student_id
           left join memberships m on m.id = l.taught_by and m.org_id = p_org
     where l.org_id = p_org and l.lesson_date between v_m and v_end and l.status in ('done', 'cancelled')
  ), g as (
    select 'subject' as dim, subj as label, null::uuid as mid, count(*) as n, sum(billed) as billed, sum(pay) as pay from l group by subj
    union all select 'year', yr, null, count(*), sum(billed), sum(pay) from l group by yr
    union all select 'tutor', tutor, mid, count(*), sum(billed), sum(pay) from l group by mid, tutor
  )
  select jsonb_build_object(
    'subject', coalesce((select jsonb_agg(jsonb_build_object('label', g.label, 'lessons', g.n, 'billed_cents', g.billed, 'tutor_pay_cents', g.pay, 'margin_cents', g.billed - g.pay)
                                order by g.billed desc, g.label) from g where g.dim = 'subject'), '[]'::jsonb),
    'year',    coalesce((select jsonb_agg(jsonb_build_object('label', g.label, 'lessons', g.n, 'billed_cents', g.billed, 'tutor_pay_cents', g.pay, 'margin_cents', g.billed - g.pay)
                                order by g.billed desc, g.label) from g where g.dim = 'year'), '[]'::jsonb),
    'tutor',   coalesce((select jsonb_agg(jsonb_build_object('label', g.label, 'no_tutor', g.mid is null, 'lessons', g.n, 'billed_cents', g.billed, 'tutor_pay_cents', g.pay, 'margin_cents', g.billed - g.pay)
                                order by g.billed desc, g.label) from g where g.dim = 'tutor'), '[]'::jsonb),
    'lessons', (select count(*) from l), 'billed_cents', (select coalesce(sum(billed), 0) from l), 'tutor_pay_cents', (select coalesce(sum(pay), 0) from l))
    into v_bd;

  return jsonb_build_object(
    'month', to_char(v_m, 'YYYY-MM'), 'today', v_today, 'is_current', v_m = date_trunc('month', v_today)::date, 'tutor_pay_mode', v_mode,
    'months', v_months,
    'selected', (v_months -> 11) || v_sel || jsonb_build_object('unpriced_lessons', v_unpriced,
                   'margin_bp', case when ((v_months -> 11) ->> 'invoiced_cents')::bigint > 0
                                     then round(((v_months -> 11) ->> 'margin_cents')::numeric * 10000 / ((v_months -> 11) ->> 'invoiced_cents')::numeric)::int end),
    'breakdown', v_bd);
end $$;

revoke all on function public.centre_owner_revenue(uuid, date) from public, anon;
grant execute on function public.centre_owner_revenue(uuid, date) to authenticated, service_role;
