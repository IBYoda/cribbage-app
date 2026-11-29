-- WINGS CHOICE, part 1 ROLLBACK: drops profiles_wings_choice_check and the
-- column profiles.wings_choice, leaving profiles exactly as before part 1.
-- Run in the Supabase Dashboard -> SQL Editor, only to undo
-- docs/sql/wings-choice-part1.sql.
--
-- STATUS: written, NOT RUN.
-- WARNING: running this deletes every player's saved wings choice.
--
-- IT DELETES EVERYONE'S WINGS CHOICE, for good. Dropping the column throws
-- away every player's stored choice ('none' and every picked tier); there is
-- no copy and no way to bring them back. Afterwards everyone is on
-- Automatic again (the highest tier earned), as before the slice. The
-- NOTICE before the drop says how many choices are being deleted.
--
-- Roll the APP back first: once it reads wings_choice, an app still asking
-- for the column after this file has run gets an error on that read.
--
-- Part 1 added nothing else (no trigger, function, grant or policy), so
-- there is nothing else to restore. profiles_nickname_lock and
-- profiles_nickname_rules were never touched; the guard checks them anyway.
--
-- GUARD: STOPs (nothing changed) unless the column and the check both exist
-- and the two triggers are exactly as before. After:
-- wings-choice-precheck.sql shows "before part 1".

begin;

do $$
declare
  v_txt text;
  v_n int;
begin
  if current_user <> (select pg_get_userbyid(c.relowner)::text from pg_class c where c.oid = 'public.profiles'::regclass) then
    raise exception 'STOP: run this as the owner of public.profiles, not %. Nothing was changed.', current_user;
  end if;
  if not exists (select 1 from pg_attribute a
                 where a.attrelid = 'public.profiles'::regclass and a.attname = 'wings_choice' and not a.attisdropped)
     or not exists (select 1 from pg_constraint c
                    where c.conrelid = 'public.profiles'::regclass and c.conname = 'profiles_wings_choice_check') then
    raise exception 'STOP: profiles.wings_choice or profiles_wings_choice_check is missing (part 1 is not in, or half of it). Run wings-choice-precheck.sql. Nothing was changed.';
  end if;
  select string_agg(tg.tgname::text, ', ' order by tg.tgname) into v_txt
  from pg_trigger tg where tg.tgrelid = 'public.profiles'::regclass and not tg.tgisinternal;
  if v_txt is distinct from 'profiles_nickname_lock, profiles_nickname_rules'
     or (select md5(replace(p.prosrc, E'\r', '')) from pg_proc p where p.oid = to_regprocedure('public.profiles_nickname_lock()'))
        is distinct from '215515390acc9b410afbd71b210d31e0'
     or (select md5(replace(p.prosrc, E'\r', '')) from pg_proc p where p.oid = to_regprocedure('public.profiles_nickname_rules()'))
        is distinct from 'f3782effb78974e2ef65f1d8db04aa5a' then
    raise exception 'STOP: profiles'' triggers are "%" or their bodies changed (expected profiles_nickname_lock 215515390acc9b410afbd71b210d31e0, profiles_nickname_rules f3782effb78974e2ef65f1d8db04aa5a). Nothing was changed.', coalesce(v_txt, 'none');
  end if;
  execute 'select count(*) from public.profiles where wings_choice is not null' into v_n;
  raise notice 'wings-choice rollback: deleting % stored wings choices (every non-null wings_choice).', v_n;
end;
$$;

alter table public.profiles drop constraint profiles_wings_choice_check;
alter table public.profiles drop column wings_choice;

do $$
declare
  v_txt text;
begin
  if exists (select 1 from pg_attribute a
             where a.attrelid = 'public.profiles'::regclass and a.attname = 'wings_choice' and not a.attisdropped)
     or exists (select 1 from pg_constraint c
                where c.conrelid = 'public.profiles'::regclass and c.conname = 'profiles_wings_choice_check') then
    raise exception 'STOP: profiles.wings_choice or its check is still there. Everything in this file is rolled back.';
  end if;
  select string_agg(tg.tgname::text, ', ' order by tg.tgname) into v_txt
  from pg_trigger tg where tg.tgrelid = 'public.profiles'::regclass and not tg.tgisinternal;
  if v_txt is distinct from 'profiles_nickname_lock, profiles_nickname_rules' then
    raise exception 'STOP: after the rollback profiles has the triggers "%". Everything in this file is rolled back.', coalesce(v_txt, 'none');
  end if;
end;
$$;

commit;
