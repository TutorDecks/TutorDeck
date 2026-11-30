-- Bundle 12 (T58): four migrations after b10_fix. org_validate_settings(jsonb) is replaced by whatsapp, tutor_edit_slots and leave_centre; org_export_catalog() by whatsapp,
-- leave_centre and family_tools. Each later file carries the CUMULATIVE version of the one before, so applying them in order loses no rule and no export entry, and each undo
-- hands back the previous link. Run with -v stage=wa|te|lv|fam (the last link applied at that moment). Made-up data only.
\set ON_ERROR_STOP on
select set_config('t.stage', :'stage', false);
do $chain$
declare
  stage text := current_setting('t.stage');
  rank int := case stage when 'wa' then 1 when 'te' then 2 when 'lv' then 3 else 4 end;
  base jsonb := t.centre_settings();
  r record; refused boolean; n int := 0;
begin
  perform org_validate_settings(base);
  -- (label, document with one bad value, the link number that introduced the rule; 0 = older than the bundle, always refused)
  for r in select * from (values
    ('b9_fix deposit refund starter (older chain)',     base || '{"billing":{"deposit":{"refund_started_by":"zzz"}}}'::jsonb, 0),
    ('past lessons limit (older chain)',                 jsonb_set(base, '{lessons,backfill_allowed_days}', '999'), 0),
    ('T41 whatsapp.invoice.mode',                        base || '{"whatsapp":{"invoice":{"mode":"zzz"}}}'::jsonb, 1),
    ('T41 whatsapp.daily_cap',                           base || '{"whatsapp":{"daily_cap":0}}'::jsonb, 1),
    ('T41 whatsapp quiet hours',                         base || '{"whatsapp":{"quiet_hours":{"from":"25:00"}}}'::jsonb, 1),
    ('T6.5 tutor_edit.inside_notice',                    base || '{"tutor_edit":{"inside_notice":"zzz"}}'::jsonb, 2),
    ('T6.5 tutor_edit.change_notice_days',               base || '{"tutor_edit":{"change_notice_days":999}}'::jsonb, 2),
    ('T6.5 tutor_edit stop shorter than change',         base || '{"tutor_edit":{"change_notice_days":20,"stop_notice_days":3}}'::jsonb, 2),
    ('T6.5 tutors.may_contact_parents',                  base || '{"tutors":{"may_contact_parents":"zzz"}}'::jsonb, 2),
    ('T24c.5 tutors.leave_requires_pay_settled',         base || '{"tutors":{"leave_requires_pay_settled":"zzz"}}'::jsonb, 3),
    ('T24c.5 tutors.leave_min_notice_days',              base || '{"tutors":{"leave_min_notice_days":999}}'::jsonb, 3)
  ) as c(label, doc, intro) loop
    refused := false;
    begin perform org_validate_settings(r.doc); exception when others then refused := true; end;
    if refused <> (r.intro = 0 or r.intro <= rank) then
      raise exception 'FAIL (% stage): "%" refused=% expected=%', stage, r.label, refused, (r.intro = 0 or r.intro <= rank); end if;
    n := n + 1;
  end loop;
  -- a document carrying every good new value is accepted at the stage where all exist
  if rank = 4 then
    perform org_validate_settings(base || '{"whatsapp":{"enabled":true,"invoice":{"mode":"staff_send"}},"tutor_edit":{"change_notice_days":3,"stop_notice_days":10,"inside_notice":"refuse"},"tutors":{"may_contact_parents":"tap_to_contact","leave_min_notice_days":14,"leave_requires_pay_settled":"block"}}'::jsonb);
  end if;
  -- the organisation-aware wrapper still enforces the 1-argument rules
  refused := false;
  begin perform org_validate_settings(null::uuid, base || '{"billing":{"deposit":{"mode":"zzz"}}}'::jsonb); exception when others then refused := true; end;
  if not refused then raise exception 'FAIL (% stage): the wrapper lost the 1-argument rules', stage; end if;

  -- the export catalogue: every link's entries are there from its stage on, and the exclusions (with reasons) survive
  for r in select * from (values
    ('audit_log', 'exclude', 0), ('wa_queue', 'include', 1), ('wa_send_log', 'include', 1), ('wa_templates', 'include', 1),
    ('wa_secrets', 'exclude', 1), ('wa_connections', 'exclude', 1), ('tutor_leaves', 'include', 3),
    ('family_events', 'include', 4), ('family_hint_dismissals', 'exclude', 4)
  ) as c(tbl, mode, intro) loop
    if exists (select 1 from org_export_catalog() c where c.tbl = r.tbl and c.mode = r.mode and (r.mode = 'include' or length(coalesce(c.reason, '')) > 30)) <> (r.intro = 0 or r.intro <= rank) then
      raise exception 'FAIL (% stage): export entry % (%) present=% expected=%', stage, r.tbl, r.mode, not (r.intro = 0 or r.intro <= rank), (r.intro = 0 or r.intro <= rank); end if;
    n := n + 1;
  end loop;
  -- WhatsApp columns on guardians (link 1) and merged_into on households (link 4) both in the final catalogue
  if rank >= 1 and not exists (select 1 from org_export_catalog() c where c.tbl = 'guardians' and 'whatsapp_ok' = any (c.cols)) then raise exception 'FAIL (% stage): guardians lost the WhatsApp consent columns', stage; end if;
  if (rank >= 4) <> exists (select 1 from org_export_catalog() c where c.tbl = 'households' and 'merged_into' = any (c.cols)) then raise exception 'FAIL (% stage): households merged_into column', stage; end if;
  -- no table appears twice
  if exists (select 1 from org_export_catalog() group by tbl having count(*) > 1) then raise exception 'FAIL (% stage): a table is listed twice in the catalogue', stage; end if;
  raise notice 'PASS bundle 12 chain, stage %: % checks', stage, n;
end
$chain$;
