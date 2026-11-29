-- B10-FIX F1: Statements "Which family paid?" (bundle 9 round 3, finding 1). The suggested invoices of a bank line carried no family, so the screen
-- (statement-core familyGroups) saw one group and never asked. stmt_queue (last defined in migration_statement_matching.sql, replaced by no later
-- migration) now gives every suggested invoice 'household_id' and 'household' (the family name), and every open invoice 'household_id'. Nothing else changes.
-- B10-FIX F8: the notice "Refund approval is back to 'the owner approves'" (org_notifications, kind four_eyes_fallback) stayed on the owner's Money page on every load even
-- after the owner chose "someone other than the person who asks" again and the second approvers exist. New org_notice_tidy(org) marks the CALLER'S OWN such notices read
-- when the setting in force today is four_eyes again AND org_four_eyes_ready(org) holds; the Money page calls it before it lists the notices. Dismissing with "Got it" works as before.
-- Undo: migration_b10_fix_down.sql puts the previous stmt_queue back and drops org_notice_tidy. Only the caller's own notification rows are ever marked read (never deleted).

create or replace function public.stmt_queue(p_org uuid) returns jsonb
language plpgsql stable security definer set search_path = public, pg_temp as $$
declare today date := stmt_gate(p_org); s jsonb := org_settings_on(p_org, today);
begin
  -- B10-FIX: every suggested invoice carries its family (household_id + household name), so the screen can ask which family paid
  return jsonb_build_object(
    'settings', jsonb_build_object('auto_confirm', coalesce(s#>>'{payments,statement,auto_confirm}', 'exact_only'),
      'window_before_days', coalesce((s#>>'{payments,statement,window_before_days}')::int, 7), 'window_after_days', coalesce((s#>>'{payments,statement,window_after_days}')::int, 90),
      'partial_payments', coalesce((s#>>'{payments,partial_payments}')::boolean, true), 'overpayments', centre_overpay_mode(s)),
    'review_total', (select count(*) from statement_lines where org_id = p_org),
    'review', coalesce((select jsonb_agg(r order by r->>'line_date', (r->>'row_no')::int) from (
        select jsonb_build_object('id', l.id, 'line_date', l.line_date, 'row_no', l.row_no, 'cents', l.cents, 'ref_text', l.ref_text, 'payer_text', l.payer_text, 'bank_ref', l.bank_ref, 'stub', l.stub,
          'rule', l.sugg_rule, 'exact', l.sugg_exact, 'reason', l.reason, 'purge_after', l.purge_after,
          'household', (select h.name from households h where h.id = l.sugg_household and h.org_id = p_org),
          'invoices', coalesce((select jsonb_agg(jsonb_build_object('id', i.id, 'number', i.number_text, 'balance_cents', b.balance_cents, 'due_date', i.due_date,
                                   'household_id', centre_invoice_household(i.id), 'household', (select h.name from households h where h.id = centre_invoice_household(i.id) and h.org_id = p_org)) order by i.issue_date, i.number_seq)
                                 from centre_invoices i, lateral centre_balance_rows(p_org, array[i.id]) b where i.org_id = p_org and i.id = any(l.sugg_invoice_ids)), '[]'::jsonb)) r
          from statement_lines l where l.org_id = p_org order by l.line_date, l.row_no limit 500) q), '[]'::jsonb),
    'matched', coalesce((select jsonb_agg(jsonb_build_object('id', m.id, 'line_date', m.line_date, 'cents', m.cents, 'kind', m.kind, 'rule', m.rule, 'auto', m.auto, 'confirmed_at', m.confirmed_at,
          'payment_id', m.payment_id, 'reversed', m.reversed_at is not null,
          'payment_reversed', m.payment_id is not null and exists (select 1 from centre_payments x where x.reverses_payment_id = m.payment_id and x.org_id = p_org),
          'household', (select h.name from households h where h.id = m.household_id and h.org_id = p_org),
          'invoices', coalesce((select jsonb_agg(i.number_text order by i.issue_date, i.number_seq) from centre_payment_allocations a join centre_invoices i on i.id = a.invoice_id and i.org_id = p_org
                                 where a.payment_id = m.payment_id and a.org_id = p_org and a.cents > 0), '[]'::jsonb)) order by m.confirmed_at desc)
        from (select * from statement_matches where org_id = p_org order by confirmed_at desc limit 200) m), '[]'::jsonb),
    'batches', coalesce((select jsonb_agg(jsonb_build_object('id', b.id, 'account', b.account_label, 'date_from', b.date_from, 'date_to', b.date_to, 'lines', b.n_lines, 'new', b.n_new,
          'duplicates', b.n_duplicate, 'skipped', b.n_skipped, 'auto', b.n_auto, 'review', b.n_review, 'imported_at', b.imported_at) order by b.imported_at desc)
        from (select * from statement_batches where org_id = p_org order by imported_at desc limit 50) b), '[]'::jsonb),
    'payers', coalesce((select jsonb_agg(jsonb_build_object('id', p.id, 'payer', p.payer_key, 'household', h.name, 'times_used', p.times_used, 'last_used', p.last_used) order by p.last_used desc)
        from statement_payer_links p join households h on h.id = p.household_id and h.org_id = p_org where p.org_id = p_org), '[]'::jsonb),
    'mappings', coalesce((select jsonb_agg(jsonb_build_object('id', x.id, 'name', x.name, 'version', x.version, 'mapping', x.mapping) order by x.name)
        from (select distinct on (name) * from statement_mappings where org_id = p_org order by name, version desc) x), '[]'::jsonb),
    'open_invoices', coalesce((select jsonb_agg(jsonb_build_object('id', i.id, 'number', i.number_text, 'household', h.name, 'household_id', h.id, 'balance_cents', b.balance_cents, 'due_date', i.due_date) order by i.issue_date, i.number_seq)
        from centre_invoices i left join households h on h.id = centre_invoice_household(i.id) and h.org_id = p_org,
             lateral centre_balance_rows(p_org, array[i.id]) b
        where i.org_id = p_org and i.status = 'issued' and i.kind <> 'credit_note' and b.balance_cents > 0), '[]'::jsonb));
end $$;

create or replace function public.org_notice_tidy(p_org uuid) returns integer
language plpgsql security definer set search_path = public as $$
declare today date; n integer := 0;
begin
  if auth.uid() is null or not org_can_read(p_org) or org_is_solo(p_org) then raise exception 'NOT_FOUND' using errcode = 'P0001'; end if;
  today := (now() at time zone coalesce((select o.timezone from organisations o where o.id = p_org), 'Asia/Singapore'))::date;
  if org_settings_on(p_org, today) #>> '{billing,deposit,refund_approved_by}' = 'four_eyes' and org_four_eyes_ready(p_org) then
    update org_notifications set read_at = now() where org_id = p_org and user_id = auth.uid() and kind = 'four_eyes_fallback' and read_at is null;
    get diagnostics n = row_count;
  end if;
  return n;
end $$;
revoke all on function public.org_notice_tidy(uuid) from public, anon;
grant execute on function public.org_notice_tidy(uuid) to authenticated;
