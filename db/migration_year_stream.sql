-- STD1 (year · stream · subject, bundle 1: database only). Design: docs/orchestrator/YEAR-STREAM-SUBJECT-DESIGN.md. Undo: db/migration_year_stream_down.sql.
--   * adds a nullable `stream` column to recurring_slots and lessons (1-20 characters when filled, never '')
--   * std_split_class(): the ONE decision function that says which words of a subject / level box are a stream (also used, as a temporary copy, by docs/orchestrator/std-live-preview.sql)
--   * std_backfill_streams(dry): moves a clearly recognised stream out of the subject / level box into `stream`. Never deletes or rewrites text it is unsure about.
--     Every changed row first gets a copy of its old subject + level in <table>_stream_backup (the undo restores from it). Safe to run twice (a row that has a stream is skipped);
--     run it again on the shipping day to catch rows the old screens wrote in between.
--   * touches ONLY lessons and recurring_slots: no money column, no invoice, no policy, no trigger, no organisation table (so it also runs on a database without the organisation chain).
-- Tutors' own rows stay protected by the policies those two tables already have (a new column inherits them). The backup tables have row-level security ON and no policy, and no grant:
-- nobody can read them through the API. The backup rows are removed with their lesson / slot (on delete cascade), so deleting an account still removes everything.
-- No UPDATE or DELETE without WHERE (the Supabase API refuses it).

alter table public.recurring_slots add column if not exists stream text;
alter table public.lessons         add column if not exists stream text;
do $m$
begin
  if not exists (select 1 from pg_constraint where conname = 'recurring_slots_stream_len' and conrelid = 'public.recurring_slots'::regclass) then
    alter table public.recurring_slots add constraint recurring_slots_stream_len check (stream is null or char_length(stream) between 1 and 20);
  end if;
  if not exists (select 1 from pg_constraint where conname = 'lessons_stream_len' and conrelid = 'public.lessons'::regclass) then
    alter table public.lessons add constraint lessons_stream_len check (stream is null or char_length(stream) between 1 and 20);
  end if;
end $m$;

create table if not exists public.recurring_slots_stream_backup (
  row_id      uuid primary key references public.recurring_slots(id) on delete cascade,
  old_subject text, old_level text,
  new_subject text, new_level text, new_stream text,
  rule        text not null,
  saved_at    timestamptz not null default now()
);
create table if not exists public.lessons_stream_backup (
  row_id      uuid primary key references public.lessons(id) on delete cascade,
  old_subject text, old_level text,
  new_subject text, new_level text, new_stream text,
  rule        text not null,
  saved_at    timestamptz not null default now()
);
alter table public.recurring_slots_stream_backup enable row level security;
alter table public.lessons_stream_backup         enable row level security;
revoke all on public.recurring_slots_stream_backup from public, anon, authenticated;
revoke all on public.lessons_stream_backup         from public, anon, authenticated;

-- The decision function (design Appendix A, hardened). Output: new subject, new level, stream, and ONE label saying which rule fired.
-- A stream CODE is G1-G3, H1-H3, SL, HL. A stream WORD is Core, Extended, Foundation, Standard.
--   MULTI_SKIPPED                  the subject holds several subjects ("A-Math G3 + Physics G2": a '+' anywhere): left exactly as typed (decision D8)
--   AMBIGUOUS_SEVERAL_SUBJECTS     the subject holds , ; & or /: left as typed
--   LEVEL_IS_STREAM                the level box is exactly a code or word ("G2", "core"): stream := it, level := NULL
--   LEVEL_YEAR_PLUS_STREAM         the level box is "<year> <code>" ("Sec 4 G3", "Sec 4 - G3", "Sec 4 (G3)"): stream := the code, level := the year
--   SUBJECT_HAS_STREAM             the subject starts or ends with a code and something remains ("G2 Math", "Math G2", "Physics (SL)", "Chemistry - H2"): stream := the code, subject := what remains
--   LEVEL_IS_STREAM+SUBJECT / LEVEL_YEAR_PLUS_STREAM+SUBJECT   both boxes carried the SAME code
--   AMBIGUOUS_CONFLICT             the two boxes carry different codes, or the rest of the subject still starts / ends with another code: left as typed
--   AMBIGUOUS_TOKEN_ONLY           the subject is only a code ("G2"), or what remains has no letter or digit: left as typed
--   AMBIGUOUS_WORD_IN_SUBJECT      a stream word inside the subject ("Standard Maths", "Extended Essay") and nothing else to go on: left as typed (decision D4; the owner decides)
--   UNCHANGED                      nothing recognised
-- Words are NEVER pulled out of a subject; a stream in the MIDDLE of a subject ("Maths G2 Paper 1") stays as typed (the safe direction).
create or replace function public.std_split_class(p_subject text, p_level text,
  out o_subject text, out o_level text, out o_stream text, out o_rule text)
language plpgsql immutable set search_path = public, pg_temp as $f$
declare
  s text := nullif(btrim(p_subject), '');
  l text := nullif(btrim(p_level), '');
  code constant text := '(G[1-3]|H[1-3]|SL|HL)';
  word constant text := '(Core|Extended|Foundation|Standard)';
  sep  constant text := '(?:\s*[:\-]\s*|\s+)';
  lsep constant text := '(?:\s*[,:\-]\s*|\s+)';
  m text[]; ls text; lrest text; ss text; srest text;
begin
  -- STD1
  o_subject := p_subject; o_level := p_level; o_stream := null; o_rule := 'UNCHANGED';
  if s ~ '\+' then o_rule := 'MULTI_SKIPPED'; return; end if;
  if s ~ '[,;&/]' then o_rule := 'AMBIGUOUS_SEVERAL_SUBJECTS'; return; end if;
  -- (a) the level box
  if l is not null then
    if l ~* ('^(' || code || '|' || word || ')$') then
      ls := case when l ~* ('^' || code || '$') then upper(l) else initcap(l) end; o_rule := 'LEVEL_IS_STREAM';
    else
      m := regexp_match(l, '^(\S.*?)' || lsep || code || '$', 'i');
      if m is null then m := regexp_match(l, '^(\S.*?)\s*\(\s*' || code || '\s*\)$', 'i'); end if;
      if m is not null then lrest := btrim(m[1]); ls := upper(m[2]); o_rule := 'LEVEL_YEAR_PLUS_STREAM'; end if;
    end if;
  end if;
  -- (b) the subject box (letter codes only; words are never moved out of a subject)
  if s is not null then
    m := regexp_match(s, '^' || code || sep || '(\S.*)$', 'i');
    if m is null then m := regexp_match(s, '^\(\s*' || code || '\s*\)\s*(\S.*)$', 'i'); end if;
    if m is not null then
      ss := upper(m[1]); srest := btrim(m[2]);
    else
      m := regexp_match(s, '^(\S.*?)' || sep || code || '$', 'i');
      if m is null then m := regexp_match(s, '^(\S.*?)\s*\(\s*' || code || '\s*\)$', 'i'); end if;
      if m is not null then ss := upper(m[2]); srest := btrim(m[1]); end if;
    end if;
  end if;
  if ss is null and s ~* ('^' || code || '$') then o_rule := 'AMBIGUOUS_TOKEN_ONLY'; return; end if;
  if ss is not null then
    if srest !~ '[[:alnum:]]' then o_rule := 'AMBIGUOUS_TOKEN_ONLY'; return; end if;
    if srest ~* ('^' || code || '(' || sep || '|$)') or srest ~* ('(^|' || sep || ')' || code || '$') then o_rule := 'AMBIGUOUS_CONFLICT'; return; end if;
  end if;
  if ss is null and ls is null and s ~* ('\m' || word || '\M') then o_rule := 'AMBIGUOUS_WORD_IN_SUBJECT'; return; end if;
  -- (c) combine
  if ls is not null and ss is not null and ls <> ss then o_rule := 'AMBIGUOUS_CONFLICT'; return; end if;
  if ls is null and ss is null then return; end if;
  o_stream := coalesce(ls, ss);
  if ss is not null then o_subject := srest; o_rule := case when ls is null then 'SUBJECT_HAS_STREAM' else o_rule || '+SUBJECT' end; end if;
  if ls is not null then o_level := lrest; end if;
end $f$;
revoke all on function public.std_split_class(text, text) from public, anon, authenticated;

-- The backfill. p_dry = true only counts (changes nothing). Returns one line per table and rule.
create or replace function public.std_backfill_streams(p_dry boolean default false)
returns table(tbl text, rule text, n bigint)
language plpgsql set search_path = public, pg_temp as $f$
begin
  -- STD1
  if to_regclass('pg_temp._std_todo') is not null then drop table pg_temp._std_todo; end if;
  create temp table _std_todo (tbl text, id uuid, old_subject text, old_level text, new_subject text, new_level text, new_stream text, rule text) on commit drop;
  insert into _std_todo
    select 'recurring_slots', x.id, x.subject, x.level, r.o_subject, r.o_level, r.o_stream, r.o_rule
    from public.recurring_slots x cross join lateral public.std_split_class(x.subject, x.level) r where x.stream is null and r.o_stream is not null;
  insert into _std_todo
    select 'lessons', x.id, x.subject, x.level, r.o_subject, r.o_level, r.o_stream, r.o_rule
    from public.lessons x cross join lateral public.std_split_class(x.subject, x.level) r where x.stream is null and r.o_stream is not null;
  if not p_dry then
    insert into public.recurring_slots_stream_backup(row_id, old_subject, old_level, new_subject, new_level, new_stream, rule)
      select t.id, t.old_subject, t.old_level, t.new_subject, t.new_level, t.new_stream, t.rule from _std_todo t where t.tbl = 'recurring_slots' on conflict (row_id) do nothing;
    insert into public.lessons_stream_backup(row_id, old_subject, old_level, new_subject, new_level, new_stream, rule)
      select t.id, t.old_subject, t.old_level, t.new_subject, t.new_level, t.new_stream, t.rule from _std_todo t where t.tbl = 'lessons' on conflict (row_id) do nothing;
    update public.recurring_slots x set subject = t.new_subject, level = t.new_level, stream = t.new_stream
      from _std_todo t where t.tbl = 'recurring_slots' and t.id = x.id and x.stream is null;
    update public.lessons x set subject = t.new_subject, level = t.new_level, stream = t.new_stream
      from _std_todo t where t.tbl = 'lessons' and t.id = x.id and x.stream is null;
  end if;
  return query select t.tbl, t.rule, count(*) from _std_todo t group by t.tbl, t.rule order by t.tbl, t.rule;
  drop table pg_temp._std_todo;
end $f$;
revoke all on function public.std_backfill_streams(boolean) from public, anon, authenticated;

-- run it (rows that already have a stream are skipped, so a second run only handles what the old screens wrote since)
do $b$
begin
  perform count(*) from public.std_backfill_streams(false);
end $b$;
