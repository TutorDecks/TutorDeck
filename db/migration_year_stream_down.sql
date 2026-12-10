-- Undo of db/migration_year_stream.sql (STD1). Gives every changed row its old subject + level back from the backup; a row edited since (or created by the new screens with a stream)
-- keeps ALL its text: the stream is folded into the level box ("Sec 2" + "G2" -> "Sec 2 G2"; no level -> "G2"), exactly where the old screens kept it. Then drops the column, the check
-- and the backup tables. Drops only what the migration created. Safe to run twice and on a database that never had it.
do $d$
declare t text;
begin
  foreach t in array array['lessons', 'recurring_slots'] loop
    if exists (select 1 from information_schema.columns where table_schema = 'public' and table_name = t and column_name = 'stream') then
      if to_regclass('public.' || t || '_stream_backup') is not null then
        execute format('update public.%1$I x set subject = b.old_subject, level = b.old_level, stream = null
                          from public.%1$I_stream_backup b
                         where b.row_id = x.id and x.stream is not distinct from b.new_stream and x.subject is not distinct from b.new_subject and x.level is not distinct from b.new_level', t);
      end if;
      execute format('update public.%1$I set level = case when nullif(btrim(level), '''') is null then stream else btrim(level) || '' '' || stream end, stream = null where stream is not null', t);
    end if;
  end loop;
end $d$;
drop table if exists public.recurring_slots_stream_backup;
drop table if exists public.lessons_stream_backup;
alter table public.recurring_slots drop constraint if exists recurring_slots_stream_len;
alter table public.lessons         drop constraint if exists lessons_stream_len;
alter table public.recurring_slots drop column if exists stream;
alter table public.lessons         drop column if exists stream;
drop function if exists public.std_backfill_streams(boolean);
drop function if exists public.std_split_class(text, text);
