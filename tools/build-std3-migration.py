#!/usr/bin/env python3
"""Builds db/migration_std3_centre.sql (+ _down) from the CURRENT (latest in the chain) definitions of the functions it changes.

Why a script: Year · Stream · Subject for centres touches ~25 replaced-function chains. Copying each by hand is how a chain silently loses a rule.
Instead, take the definitions from a database where every earlier migration is applied (tests/sql/run.sh, first part), patch them with exact-text
replacements that must each match exactly once, and write both files. Run it again after any earlier link changes:

    PGHOST=/var/lib/postgresql PGPORT=54329 PGUSER=postgres python3 tools/build-std3-migration.py <database with the whole chain applied up to year_stream>
"""
import subprocess, sys, os, re

DB = sys.argv[1] if len(sys.argv) > 1 else "td_full"
ROOT = os.path.dirname(os.path.dirname(os.path.abspath(__file__)))

def defn(sig):
    out = subprocess.run(["psql", "-qAt", "-d", DB, "-c", "select pg_get_functiondef('public.%s'::regprocedure)" % sig], capture_output=True, text=True)
    if out.returncode or not out.stdout.strip():
        sys.exit("cannot read %s: %s" % (sig, out.stderr))
    return out.stdout.strip() + ";\n"

def rep(text, old, new, label, count=1):
    n = text.count(old)
    if n != count:
        sys.exit("PATCH MISS in %s: expected %d match(es), found %d for: %s" % (label, count, n, old[:90]))
    return text.replace(old, new)

# ---------------------------------------------------------------------------------------------------------------- the functions and their patches
SIG = {
 "org_validate_settings": "org_validate_settings(jsonb)",
 "staff_save_slot_core": "staff_save_slot_core(uuid,uuid,uuid[],integer,time without time zone,time without time zone,uuid,text,numeric)",
 "staff_save_slot": "staff_save_slot(uuid,uuid,uuid[],integer,time without time zone,time without time zone,uuid,text,numeric)",
 "staff_generate_core": "staff_generate_core(uuid,date,date,boolean,uuid[])",
 "staff_slot_student_core": "staff_slot_student_core(uuid,uuid,uuid,text,date,boolean)",
 "staff_book_makeup": "staff_book_makeup(uuid,date,time without time zone,time without time zone,uuid)",
 "staff_past_lessons_plan": "staff_past_lessons_plan(uuid,uuid,uuid,jsonb,boolean,boolean,date)",
 "staff_past_lessons_pattern": "staff_past_lessons_pattern(uuid,uuid,date,date)",
 "staff_add_past_lessons": "staff_add_past_lessons(uuid,uuid,uuid,jsonb,text,boolean,text,boolean,boolean)",
 "tutor_own_generate": "tutor_own_generate(uuid,uuid,date,date,boolean,integer,text)",
 "tutor_slot_change_do": "tutor_slot_change_do(uuid,date,integer,time without time zone,time without time zone,text,boolean)",
 "staff_slots": "staff_slots(uuid,uuid,text,integer,integer)",
 "staff_timetable": "staff_timetable(uuid,date,date,uuid,uuid,uuid,integer,boolean,integer)",
 "staff_lessons": "staff_lessons(uuid,date,date,uuid,text,integer,integer)",
 "staff_pending_charges": "staff_pending_charges(uuid,integer,integer)",
 "tutor_my_schedule": "tutor_my_schedule(date,date)",
 "tutor_my_slots": "tutor_my_slots()",
 "tutor_my_lessons": "tutor_my_lessons(date,date)",
 "centre_invoice_run_rows": "centre_invoice_run_rows(uuid,date,date)",
 "wa_claim": "wa_claim(uuid,integer)",
}
OLD = {k: defn(v) for k, v in SIG.items()}
NEW = {}

def patch(name, pairs):
    t = OLD[name]
    for old, new, *cnt in pairs:
        t = rep(t, old, new, name, cnt[0] if cnt else 1)
    NEW[name] = t

# 1 settings ---------------------------------------------------------------------------------------------------------------------------------------------
patch("org_validate_settings", [(
  "\nend $function$;\n",
  """  -- STD3: which stream chips the centre offers (read as of today; a missing key means the standard list)
  if s#>>'{classes,stream_mode}' is not null and s#>>'{classes,stream_mode}' not in ('off','standard','own') then raise exception 'Unknown rule for streams on classes'; end if;
  if jsonb_typeof(s#>'{classes,own_streams}') is not null and jsonb_typeof(s#>'{classes,own_streams}') not in ('string','null') then raise exception 'Your own stream list must be text, separated by commas'; end if;
  if jsonb_typeof(s#>'{classes,own_streams}') = 'string' and (s#>>'{classes,own_streams}') <> '' then
    if exists (select 1 from regexp_split_to_table(s#>>'{classes,own_streams}', ',') x
                where btrim(regexp_replace(x, '\\s+', ' ', 'g')) = '' or char_length(btrim(regexp_replace(x, '\\s+', ' ', 'g'))) > 20)
       or (select count(*) from regexp_split_to_table(s#>>'{classes,own_streams}', ',') x) > 30 then
      raise exception 'Your own stream list: up to 30 names, each 1-20 characters, separated by commas'; end if;
  end if;
  if s#>>'{classes,stream_mode}' = 'own' and not exists (select 1 from regexp_split_to_table(coalesce(s#>>'{classes,own_streams}', ''), ',') x where btrim(x) <> '') then
    raise exception 'Type at least one stream for your own list, or pick the standard list'; end if;
end $function$;
""")])

# 2 writers ----------------------------------------------------------------------------------------------------------------------------------------------
# staff_save_slot_core + staff_save_slot: a new LAST parameter p_stream. null = keep the slot's stream on a change / none on an add; '' = clear it.
patch("staff_save_slot_core", [
  ("p_rate numeric DEFAULT NULL::numeric)\n", "p_rate numeric DEFAULT NULL::numeric, p_stream text DEFAULT NULL::text)\n"),
  ("        auto boolean; assigned jsonb := '[]'::jsonb; sname text; tname text;\n", "        auto boolean; assigned jsonb := '[]'::jsonb; sname text; tname text; strm text;\n"),
  ("  r := round(p_rate, 2);\n", "  r := round(p_rate, 2);\n  strm := std3_stream_in(p_org, today, p_stream);                                    -- STD3: cleaned, 20 characters at most, refused while the centre has streams off\n"),
  ("insert into recurring_slots(tutor_id, org_id, student_id, weekday, start_time, end_time, subject, rate, level, split, taught_by, session_key)\n      select owner_uid, p_org, s.id, p_weekday, p_start, p_end, subj, r, s.level, 1, p_tutor, key from students",
   "insert into recurring_slots(tutor_id, org_id, student_id, weekday, start_time, end_time, subject, stream, rate, level, split, taught_by, session_key)\n      select owner_uid, p_org, s.id, p_weekday, p_start, p_end, subj, strm, r, s.level, 1, p_tutor, key from students"),
  ("subject = subj, rate = coalesce(r, rate), taught_by = p_tutor\n", "subject = subj, stream = case when p_stream is null then stream else strm end, rate = coalesce(r, rate), taught_by = p_tutor\n"),
])
patch("staff_save_slot", [
  ("p_rate numeric DEFAULT NULL::numeric)\n", "p_rate numeric DEFAULT NULL::numeric, p_stream text DEFAULT NULL::text)\n"),
  ("p_tutor, p_subject, p_rate);", "p_tutor, p_subject, p_rate, p_stream);"),
])
patch("staff_generate_core", [
  ("sl.subject, sl.level, sl.rate, sl.split,", "sl.subject, sl.stream, sl.level, sl.rate, sl.split,"),
  ("end_time, subject, level, rate, split, amount,", "end_time, subject, stream, level, rate, split, amount,"),
  ("end_time, subject, level, rate, coalesce(split, 1),", "end_time, subject, stream, level, rate, coalesce(split, 1),"),
])
patch("staff_slot_student_core", [
  ("end_time, subject, rate, level, split, taught_by, session_key, starts_on)", "end_time, subject, stream, rate, level, split, taught_by, session_key, starts_on)"),
  ("sl.end_time, sl.subject, sl.rate, st.level, 1,", "sl.end_time, sl.subject, sl.stream, sl.rate, st.level, 1,"),
])
patch("staff_book_makeup", [
  ("end_time, subject, level, rate, split, amount, status, paid, one_off, taught_by,", "end_time, subject, stream, level, rate, split, amount, status, paid, one_off, taught_by,"),
  ("p_end, t.subject, t.level, t.rate,", "p_end, t.subject, t.stream, t.level, t.rate,"),
])
patch("tutor_own_generate", [
  ("sl.subject, sl.level, sl.rate, sl.split, sl.price_pending as ppend,", "sl.subject, sl.stream, sl.level, sl.rate, sl.split, sl.price_pending as ppend,"),
  ("end_time, subject, level, rate, split, amount,", "end_time, subject, stream, level, rate, split, amount,"),
  ("end_time, subject, level, rate, coalesce(split, 1),", "end_time, subject, stream, level, rate, coalesce(split, 1),"),
])
patch("tutor_slot_change_do", [
  ("end_time, subject, rate, level, split, active, taught_by,", "end_time, subject, stream, rate, level, split, active, taught_by,"),
  ("p_end, sl.subject, sl.rate, sl.level,", "p_end, sl.subject, sl.stream, sl.rate, sl.level,"),
])
# past lessons: a typed stream per item (or the form's), else the weekly slot's / the last lesson's when the subject is taken from there
patch("staff_past_lessons_plan", [
  ("v_rate numeric; subj text;", "v_rate numeric; subj text; strm text;"),
  ("      subj := nullif(trim(coalesce(it->>'subject', '')), '');\n      if subj is null then\n",
   "      subj := nullif(trim(coalesce(it->>'subject', '')), '');\n      strm := std3_stream_in(p_org, p_today, it->>'stream');                                  -- STD3\n      if subj is null then\n"),
  ("        subj := coalesce(sl.subject, lastl.subject);\n", "        subj := coalesce(sl.subject, lastl.subject);\n        if strm is null then strm := coalesce(sl.stream, lastl.stream); end if;\n"),
  ("'subject', subj, 'state', stt,", "'subject', subj, 'stream', strm, 'state', stt,"),
])
patch("staff_past_lessons_pattern", [("'subject', x.subject, 'rate'", "'subject', x.subject, 'stream', x.stream, 'rate'")])
patch("staff_add_past_lessons", [
  ("end_time, subject, level, rate, split, amount, status, paid, one_off, taught_by)", "end_time, subject, stream, level, rate, split, amount, status, paid, one_off, taught_by)"),
  ("(r->>'end')::time, r->>'subject', st.level,", "(r->>'end')::time, r->>'subject', r->>'stream', st.level,"),
])

# 3 readers (jsonb answers just gain a 'stream' key) ------------------------------------------------------------------------------------------------------
patch("staff_slots", [
  ("min(sl.subject) as subject, min(sl.rate) as rate,", "min(sl.subject) as subject, min(sl.stream) as stream, min(sl.rate) as rate,"),
  ("'minutes', (extract(epoch from (p.end_time - p.start_time)) / 60)::int, 'subject', p.subject,", "'minutes', (extract(epoch from (p.end_time - p.start_time)) / 60)::int, 'subject', p.subject, 'stream', p.stream,"),
])
patch("staff_timetable", [
  ("l.end_time, l.subject, l.status, l.attendance, l.trial, l.postponed,", "l.end_time, l.subject, l.stream, l.status, l.attendance, l.trial, l.postponed,"),
  ("'student_level', slevel, 'subject', subject,", "'student_level', slevel, 'subject', subject, 'stream', stream,"),
])
patch("staff_lessons", [
  ("l.end_time, l.subject, l.status, l.attendance, l.trial, l.remarks,", "l.end_time, l.subject, l.stream, l.status, l.attendance, l.trial, l.remarks,"),
  ("'student_level', slevel, 'subject', subject,", "'student_level', slevel, 'subject', subject, 'stream', stream,"),
])
patch("staff_pending_charges", [
  ("'student_level', q.slevel, 'subject', q.subject,", "'student_level', q.slevel, 'subject', q.subject, 'stream', q.stream,"),
  ("l.end_time, l.subject, l.attendance, l.remarks,", "l.end_time, l.subject, l.stream, l.attendance, l.remarks,"),
])
patch("tutor_my_schedule", [("'subject', l.subject,", "'subject', l.subject, 'stream', l.stream,")])
# readers that RETURN TABLE: the new column goes LAST (the old function is dropped first; see the grants below)
patch("tutor_my_lessons", [
  ("can_flag_trial boolean, tutor_sets_compensation boolean, charge_pending boolean)", "can_flag_trial boolean, tutor_sets_compensation boolean, charge_pending boolean, stream text)"),
  ("l.subject as subj, ", "l.subject as subj, l.stream as lstream, "),
  ("and no_comp)\n  from flags", "and no_comp),\n         lstream\n  from flags"),
])
patch("tutor_my_slots", [
  ("stopped_from date, change_notice_days integer, stop_notice_days integer, inside_notice text)", "stopped_from date, change_notice_days integer, stop_notice_days integer, inside_notice text, stream text)"),
  ("(c.er->>'stop_days')::int, c.er->>'inside'\n", "(c.er->>'stop_days')::int, c.er->>'inside', sl.stream\n"),
])

# 4 what parents read: the invoice line and the WhatsApp subject -------------------------------------------------------------------------------------------
patch("centre_invoice_run_rows", [
  ("l.subject as subj,\n", "l.subject as subj, coalesce(l.stream, upper((regexp_match(l.level, '(?:^|\\s)(G[1-3]|H[1-3]|SL|HL)$', 'i'))[1])) as strm,\n           coalesce(nullif(std3_year(l.level), ''), (select std3_year(s9.level) from students s9 where s9.id = l.student_id and s9.org_id = l.org_id)) as yr,\n"),
  ("left(coalesce(nullif(trim(b.subj), ''), 'Lesson'), 60) ||", "left(coalesce(std3_subject_label(b.subj, b.strm), 'Lesson'), 60) || case when nullif(b.yr, '') is not null then ' · ' || b.yr else '' end ||"),
])
patch("wa_claim", [
  ("select ls.id, ls.lesson_date, ls.start_time, ls.subject, ls.status,", "select ls.id, ls.lesson_date, ls.start_time, ls.subject, ls.stream, ls.status,"),
  ("'subject', coalesce(l.subject, ''));", "'subject', coalesce(std3_subject_label(l.subject, l.stream), ''));"),
])

# ---------------------------------------------------------------------------------------------------------------- the helpers (new)
HELPERS = r"""
-- ---------------------------------------------------------------- 1. helpers (new)
-- A stream as the database keeps it: spaces squeezed, the letter codes upper-cased (G1-G3, H1-H3, SL, HL), empty = null, 20 characters at most.
create or replace function public.std3_stream(p_stream text) returns text
language plpgsql immutable set search_path = public as $$
declare v text := nullif(btrim(regexp_replace(coalesce(p_stream, ''), '\s+', ' ', 'g')), '');
begin
  if v is null then return null; end if;
  if char_length(v) > 20 then raise exception 'BAD_STREAM: the stream is too long (20 characters at most)' using errcode = 'P0001'; end if;
  if v ~* '^(G[1-3]|H[1-3]|SL|HL)$' then v := upper(v); end if;
  return v;
end $$;

-- The same, for a person typing it at a centre: refused while that centre has streams switched off (classes.stream_mode = 'off', read as of the day).
create or replace function public.std3_stream_in(p_org uuid, p_day date, p_stream text) returns text
language plpgsql stable set search_path = public as $$
declare v text := std3_stream(p_stream);
begin
  if v is not null and coalesce(org_settings_on(p_org, coalesce(p_day, current_date)) #>> '{classes,stream_mode}', 'standard') = 'off' then
    raise exception 'STREAMS_OFF: this centre doesn''t use streams (Centre settings, Lessons)' using errcode = 'P0001'; end if;
  return v;
end $$;

-- A year without a stream code on it: "Sec 4 G3" -> "Sec 4", "G2" -> "" (the same rule as assets/js/stream-core.js, splitLevel).
create or replace function public.std3_year(p_level text) returns text
language sql immutable set search_path = public as $$
  select case when btrim(coalesce(p_level, '')) ~* '^(G[1-3]|H[1-3]|SL|HL|Core|Extended|Foundation|Standard)$' then ''
              else btrim(regexp_replace(btrim(regexp_replace(coalesce(p_level, ''), '\s+', ' ', 'g')), '\s+(G[1-3]|H[1-3]|SL|HL)$', '', 'i')) end
$$;

-- "Maths" + "G2" -> "Maths G2" (what a parent reads); a subject that already ends with the stream, or several subjects, are left as they are.
create or replace function public.std3_subject_label(p_subject text, p_stream text) returns text
language sql immutable set search_path = public as $$
  select case when nullif(btrim(coalesce(p_subject, '')), '') is null and nullif(btrim(coalesce(p_stream, '')), '') is null then null
              when nullif(btrim(coalesce(p_stream, '')), '') is null or p_subject ~ '\s\+\s' then nullif(btrim(coalesce(p_subject, '')), '')
              when btrim(coalesce(p_subject, '')) ~* ('(^|\s)' || regexp_replace(btrim(p_stream), '([^A-Za-z0-9 ])', '\\\1', 'g') || '$') then btrim(p_subject)
              else btrim(coalesce(nullif(btrim(coalesce(p_subject, '')), ''), 'Lesson') || ' ' || btrim(p_stream)) end
$$;
revoke all on function public.std3_stream(text), public.std3_stream_in(uuid, date, text), public.std3_year(text), public.std3_subject_label(text, text) from public, anon, authenticated;
"""

DROPS_NEW = [
  "staff_save_slot(uuid,uuid,uuid[],integer,time without time zone,time without time zone,uuid,text,numeric,text)",
  "staff_save_slot_core(uuid,uuid,uuid[],integer,time without time zone,time without time zone,uuid,text,numeric,text)",
  "tutor_my_lessons(date,date)", "tutor_my_slots()",
]
DROPS_OLD = [  # signatures that change: the old one goes first, and comes back in the _down
  "staff_save_slot(uuid,uuid,uuid[],integer,time without time zone,time without time zone,uuid,text,numeric)",
  "staff_save_slot_core(uuid,uuid,uuid[],integer,time without time zone,time without time zone,uuid,text,numeric)",
  "tutor_my_lessons(date,date)", "tutor_my_slots()",
]
def fn(n): return "public." + n

ORDER_UP = ["org_validate_settings", "staff_save_slot_core", "staff_save_slot", "staff_generate_core", "staff_slot_student_core", "staff_book_makeup",
            "staff_past_lessons_plan", "staff_past_lessons_pattern", "staff_add_past_lessons", "tutor_own_generate", "tutor_slot_change_do",
            "staff_slots", "staff_timetable", "staff_lessons", "staff_pending_charges", "tutor_my_schedule", "tutor_my_slots", "tutor_my_lessons",
            "centre_invoice_run_rows", "wa_claim"]

HEAD = """-- STD3 (branch claude/std3-centre-sync): Year · Stream · Subject for tuition CENTRES. LAST link of the chain, after year_stream.
-- Run on DEV with docs/orchestrator/dev-apply-pack-std3.sql; the LIVE pack carries it too (nothing on LIVE reads it until the centre migrations are there).
--
-- What it does (design: docs/orchestrator/YEAR-STREAM-SUBJECT-DESIGN.md, section 5 and decision D6):
--   * New centre setting classes.stream_mode ('standard' default | 'own' | 'off') and classes.own_streams (a comma list: up to 30 names, 1-20 characters each),
--     validated in org_validate_settings (read as of TODAY). 'off': staff can't type a stream (STREAMS_OFF); rows that already have one keep it.
--   * Staff slot form / past-lesson form can set a stream (staff_save_slot's new last parameter p_stream; a past-lesson item's "stream"). Every function that
--     COPIES a slot or lesson now copies the stream too (generate, add a student to a class, make-up, a tutor's own generate, a tutor's slot change from a day),
--     so a stream is never lost on the way.
--   * Staff lists and the tutor screens return it as a plain text label: staff_slots, staff_timetable, staff_lessons, staff_pending_charges, tutor_my_schedule,
--     tutor_my_slots and tutor_my_lessons (one new LAST column `stream`; explicit column lists stay, nothing about money is added).
--   * What parents read: a centre invoice line reads "Maths G2 · Sec 2 · Mon 05 Jan, 4:00pm" (subject + stream, then the year), the WhatsApp reminder's
--     {subject} blank is "Maths G2". Issued documents and lines never change; only lines made from now on.
--   * Not here (see the README): the import's optional stream column, the data export's dictionary, a stream-based fee or pay rule (never).
-- Replaced-function chain: every function below is the NEWEST version in the chain (read from a database with every earlier migration applied by
-- tools/build-std3-migration.py), with only the lines for the stream added. A later migration that replaces one of them must copy THIS version.
-- Safe to run twice. Undo: db/migration_std3_centre_down.sql (puts every function back exactly; drops the four helpers).
"""
GRANT_UP = """
-- ---------------------------------------------------------------- grants (a function dropped and made again starts with none)
do $$
declare f text;
begin
  foreach f in array array['staff_save_slot(uuid,uuid,uuid[],integer,time without time zone,time without time zone,uuid,text,numeric,text)',
                           'tutor_my_lessons(date,date)', 'tutor_my_slots()'] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
  execute 'revoke all on function public.staff_save_slot_core(uuid,uuid,uuid[],integer,time without time zone,time without time zone,uuid,text,numeric,text) from public, anon, authenticated';
end $$;
"""
up = HEAD + HELPERS + "\n-- ---------------------------------------------------------------- 2. the functions that change\n"
up += "".join("drop function if exists public.%s;\n" % d for d in DROPS_OLD)
up += "".join("\n" + NEW[n] for n in ORDER_UP)
up += GRANT_UP
open(os.path.join(ROOT, "db", "migration_std3_centre.sql"), "w").write(up)

down = HEAD.replace("LAST link of the chain, after year_stream.", "UNDO: puts every function back exactly as year_stream's chain left it.").split("-- What it does")[0]
down += "\n-- the new signatures go first\n" + "".join("drop function if exists public.%s;\n" % d for d in DROPS_NEW)
down += "".join("\n" + OLD[n] for n in ORDER_UP)
down += """
do $$
declare f text;
begin
  foreach f in array array['staff_save_slot(uuid,uuid,uuid[],integer,time without time zone,time without time zone,uuid,text,numeric)', 'tutor_my_lessons(date,date)', 'tutor_my_slots()'] loop
    execute format('revoke all on function public.%s from public, anon', f);
    execute format('grant execute on function public.%s to authenticated', f);
  end loop;
  execute 'revoke all on function public.staff_save_slot_core(uuid,uuid,uuid[],integer,time without time zone,time without time zone,uuid,text,numeric) from public, anon, authenticated';
end $$;
drop function if exists public.std3_subject_label(text, text);
drop function if exists public.std3_year(text);
drop function if exists public.std3_stream_in(uuid, date, text);
drop function if exists public.std3_stream(text);
"""
open(os.path.join(ROOT, "db", "migration_std3_centre_down.sql"), "w").write(down)
print("wrote db/migration_std3_centre.sql (%d bytes) and _down (%d bytes)" % (len(up), len(down)))
