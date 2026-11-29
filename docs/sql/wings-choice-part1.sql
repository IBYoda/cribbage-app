-- WINGS CHOICE, part 1 (the only part): profiles.wings_choice. Run in the
-- Supabase Dashboard -> SQL Editor after docs/sql/wings-choice-precheck.sql
-- shows "before part 1" and no STOP.
--
-- STATUS: RUN 2026-11-28 (live; all checks passed)
--
-- DEPLOY ORDER: wings-choice-precheck.sql -> THIS FILE ->
-- wings-choice-precheck.sql again ("part 1 present") ->
-- wings-choice-verification.sql -> the regression suites
-- (slice-e-grants-verification.sql, nickname-rules-verification.sql) ->
-- the app (a later step).
--
-- NOT RE-RUNNABLE BY DESIGN: the guard STOPs if the column or the check
-- already exists. To undo: docs/sql/wings-choice-part1-rollback.sql.
--
-- WHAT IT ADDS (nothing else changes; no row is written):
--   public.profiles.wings_choice text, nullable, no default -- which wings a
--   player shows everywhere:
--     null       Automatic: the highest tier earned (as today; every
--                existing profile starts here)
--     'none'     No wings
--     a tier id  one of WINGS_TIERS in lib/wings.ts: white, bronze, silver,
--                gold, emerald, sapphire, ruby, diamond, prismatic, black
--   and the CHECK profiles_wings_choice_check allowing exactly those (a
--   CHECK passes null by itself). Exact, lower-case ids: 'WHITE', '' and
--   anything else are refused (23514).
--
-- WHAT IT DOES NOT ADD, on purpose (Walt, 2026-11-28):
--   - no trigger: whether a tier is EARNED is not checked here. The app
--     clamps what it shows to the tier earned (get_god_wins), so a stored
--     choice above it is simply ignored. profiles keeps exactly its two
--     triggers, profiles_nickname_lock (md5
--     215515390acc9b410afbd71b210d31e0) and profiles_nickname_rules (md5
--     f3782effb78974e2ef65f1d8db04aa5a), untouched. Neither reacts to this
--     column: they look only at the nickname, so a player inside the 7-day
--     nickname lock can still change their wings.
--   - no function and no function grant: the client-callable count stays 61.
--     get_god_wins and every other function are unchanged; the app reads the
--     choice straight from profiles.
--   - no grant and no policy: profiles' privileges are TABLE-level
--     (authenticated INSERT, SELECT, UPDATE; anon SELECT; no column-level
--     grant anywhere in public -- slice-e-grants-verification.sql T1 and T2,
--     re-run 2026-11-28; the guard below checks them again), so a new column
--     is covered by them as it stands. The existing policies then decide
--     the rows: any signed-in player reads every profile (so every player's
--     choice), a player inserts and updates their own row only, and anon
--     reads none (the SELECT policy needs auth.role() = 'authenticated').
--     Nobody can do anything they could not do before.
--   - the app's nickname upsert sends only id and nickname, so it never
--     touches the choice.
--
-- The ALTER takes a brief ACCESS EXCLUSIVE lock on profiles; adding a
-- nullable column without a default rewrites nothing, and validating the
-- check reads every row once (all null).

begin;

-- ---------------------------------------------------------------------------
-- 0. Guard.
-- ---------------------------------------------------------------------------
do $$
declare
  v_txt text;
  v_n int;
begin
  if exists (select 1 from pg_attribute a
             where a.attrelid = 'public.profiles'::regclass and a.attname = 'wings_choice' and not a.attisdropped)
     or exists (select 1 from pg_constraint c
                where c.conrelid = 'public.profiles'::regclass and c.conname = 'profiles_wings_choice_check') then
    raise exception 'STOP: profiles.wings_choice or profiles_wings_choice_check already exists (part 1 has run). This file is not re-runnable; run wings-choice-precheck.sql. Nothing was changed.';
  end if;

  if current_user <> (select pg_get_userbyid(c.relowner)::text from pg_class c where c.oid = 'public.profiles'::regclass) then
    raise exception 'STOP: run this as the owner of public.profiles (%), not %. Nothing was changed.',
      (select pg_get_userbyid(c.relowner)::text from pg_class c where c.oid = 'public.profiles'::regclass), current_user;
  end if;

  -- The two triggers, exactly, and their bodies.
  select string_agg(tg.tgname::text, ', ' order by tg.tgname) into v_txt
  from pg_trigger tg where tg.tgrelid = 'public.profiles'::regclass and not tg.tgisinternal;
  if v_txt is distinct from 'profiles_nickname_lock, profiles_nickname_rules' then
    raise exception 'STOP: profiles has the triggers "%"; expected profiles_nickname_lock, profiles_nickname_rules. Nothing was changed.', coalesce(v_txt, 'none');
  end if;
  select md5(replace(p.prosrc, E'\r', '')) into v_txt from pg_proc p where p.oid = to_regprocedure('public.profiles_nickname_lock()');
  if v_txt is distinct from '215515390acc9b410afbd71b210d31e0' then
    raise exception 'STOP: profiles_nickname_lock''s body is "%" (expected md5 215515390acc9b410afbd71b210d31e0). Nothing was changed.', coalesce(v_txt, 'missing');
  end if;
  select md5(replace(p.prosrc, E'\r', '')) into v_txt from pg_proc p where p.oid = to_regprocedure('public.profiles_nickname_rules()');
  if v_txt is distinct from 'f3782effb78974e2ef65f1d8db04aa5a' then
    raise exception 'STOP: profiles_nickname_rules''s body is "%" (expected md5 f3782effb78974e2ef65f1d8db04aa5a). Nothing was changed.', coalesce(v_txt, 'missing');
  end if;

  -- Row level security on, and the policies by what they do.
  if not (select c.relrowsecurity from pg_class c where c.oid = 'public.profiles'::regclass) then
    raise exception 'STOP: row level security is off on profiles. Nothing was changed.';
  end if;
  select string_agg(pol.policyname || ' | ' || pol.cmd || ' | ' || pol.permissive || ' | ' || coalesce(pol.qual, '-') || ' | ' || coalesce(pol.with_check, '-'), '; ' order by pol.cmd, pol.policyname)
  into v_txt
  from pg_policies pol where pol.schemaname = 'public' and pol.tablename = 'profiles';
  if exists (select 1 from pg_policies pol
             where pol.schemaname = 'public' and pol.tablename = 'profiles'
               and (pol.cmd = 'ALL' or pol.permissive <> 'PERMISSIVE'))
     or (select count(*) from pg_policies pol where pol.schemaname = 'public' and pol.tablename = 'profiles' and pol.cmd = 'SELECT') <> 1
     or not exists (select 1 from pg_policies pol
                    where pol.schemaname = 'public' and pol.tablename = 'profiles' and pol.cmd = 'SELECT'
                      and strpos(pol.qual, 'auth.role()') > 0 and strpos(pol.qual, '''authenticated''') > 0)
     or (select count(*) from pg_policies pol where pol.schemaname = 'public' and pol.tablename = 'profiles' and pol.cmd = 'INSERT') <> 1
     or not exists (select 1 from pg_policies pol
                    where pol.schemaname = 'public' and pol.tablename = 'profiles' and pol.cmd = 'INSERT'
                      and lower(regexp_replace(coalesce(pol.with_check, ''), '[[:space:]()]', '', 'g'))
                          in ('auth.uid=id', 'id=auth.uid', 'selectauth.uidasuid=id', 'id=selectauth.uidasuid'))
     or (select count(*) from pg_policies pol where pol.schemaname = 'public' and pol.tablename = 'profiles' and pol.cmd = 'UPDATE') <> 1
     or not exists (select 1 from pg_policies pol
                    where pol.schemaname = 'public' and pol.tablename = 'profiles' and pol.cmd = 'UPDATE'
                      and lower(regexp_replace(coalesce(pol.qual, ''), '[[:space:]()]', '', 'g'))
                          in ('auth.uid=id', 'id=auth.uid', 'selectauth.uidasuid=id', 'id=selectauth.uidasuid')
                      and (pol.with_check is null
                           or lower(regexp_replace(pol.with_check, '[[:space:]()]', '', 'g'))
                              in ('auth.uid=id', 'id=auth.uid', 'selectauth.uidasuid=id', 'id=selectauth.uidasuid'))) then
    raise exception 'STOP: profiles'' policies are "%"; expected no ALL or restrictive policy, one SELECT using auth.role() = ''authenticated'', one INSERT with check auth.uid() = id, one UPDATE using auth.uid() = id. Nothing was changed.', coalesce(v_txt, 'none');
  end if;

  -- Table-level privileges, exactly, and no column-level grant on profiles.
  select coalesce((select string_agg(a.privilege_type, ', ' order by a.privilege_type)
                   from pg_class c, aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) a
                   where c.oid = 'public.profiles'::regclass
                     and a.grantee = (select r.oid from pg_roles r where r.rolname = 'authenticated')), '')
         || ' / ' ||
         coalesce((select string_agg(a.privilege_type, ', ' order by a.privilege_type)
                   from pg_class c, aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) a
                   where c.oid = 'public.profiles'::regclass
                     and a.grantee = (select r.oid from pg_roles r where r.rolname = 'anon')), '')
         || ' / ' ||
         coalesce((select string_agg(a.privilege_type, ', ' order by a.privilege_type)
                   from pg_class c, aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) a
                   where c.oid = 'public.profiles'::regclass and a.grantee = 0), '')
  into v_txt;
  if v_txt is distinct from 'INSERT, SELECT, UPDATE / SELECT / ' then
    raise exception 'STOP: profiles'' table privileges (authenticated / anon / PUBLIC) are "%"; expected "INSERT, SELECT, UPDATE / SELECT / ". Nothing was changed.', v_txt;
  end if;
  select string_agg(a.attname::text, ', ' order by a.attnum) into v_txt
  from pg_attribute a
  where a.attrelid = 'public.profiles'::regclass and a.attnum > 0 and not a.attisdropped and a.attacl is not null;
  if v_txt is not null then
    raise exception 'STOP: profiles has column-level grants on "%"; this file was written for table-level grants only. Nothing was changed.', v_txt;
  end if;

  -- The client-callable count: 61, and part 1 keeps it.
  select count(distinct p.proname) into v_n
  from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
  where ns.nspname = 'public' and p.prokind in ('f', 'p')
    and not exists (select 1 from pg_depend d where d.classid = 'pg_proc'::regclass and d.objid = p.oid and d.deptype = 'e')
    and has_function_privilege('authenticated', p.oid, 'EXECUTE');
  if v_n <> 61 then
    raise exception 'STOP: authenticated may execute % functions in public (expected 61). Nothing was changed.', v_n;
  end if;
end;
$$;

-- ---------------------------------------------------------------------------
-- 1. The column and its check.
-- ---------------------------------------------------------------------------
alter table public.profiles add column wings_choice text;

alter table public.profiles add constraint profiles_wings_choice_check
  check (wings_choice in ('none', 'white', 'bronze', 'silver', 'gold', 'emerald',
                          'sapphire', 'ruby', 'diamond', 'prismatic', 'black'));

comment on column public.profiles.wings_choice is
  'Wings chooser: which wings this player shows everywhere. null = Automatic (the highest tier earned); ''none'' = No wings; else a tier id of lib/wings.ts WINGS_TIERS. Not checked against the tier earned: the app clamps what it shows to it. Covered by profiles'' table-level grants and own-row policies. See docs/sql/wings-choice-part1.sql.';

-- ---------------------------------------------------------------------------
-- 2. After: the column and check as written, nothing else changed.
-- ---------------------------------------------------------------------------
do $$
declare
  v_txt text;
  v_n int;
  v_got text[];
begin
  select format_type(a.atttypid, a.atttypmod) || ' | ' || a.attnotnull::text || ' | '
         || coalesce(pg_get_expr(d.adbin, d.adrelid), '(none)') || ' | ' || (a.attacl is not null)::text
  into v_txt
  from pg_attribute a left join pg_attrdef d on d.adrelid = a.attrelid and d.adnum = a.attnum
  where a.attrelid = 'public.profiles'::regclass and a.attname = 'wings_choice' and not a.attisdropped;
  if v_txt is distinct from 'text | false | (none) | false' then
    raise exception 'STOP: profiles.wings_choice is "%" (expected text | false | (none) | false). Everything in this file is rolled back.', coalesce(v_txt, 'missing');
  end if;

  select array(select m[1] from regexp_matches(pg_get_constraintdef(c.oid), '''([^'']*)''', 'g') as m order by 1)
  into v_got
  from pg_constraint c
  where c.conrelid = 'public.profiles'::regclass and c.conname = 'profiles_wings_choice_check'
    and c.contype = 'c' and c.convalidated
    and c.conkey = array[(select a.attnum from pg_attribute a
                          where a.attrelid = 'public.profiles'::regclass and a.attname = 'wings_choice')]::int2[];
  if v_got is distinct from array['black', 'bronze', 'diamond', 'emerald', 'gold', 'none', 'prismatic', 'ruby', 'sapphire', 'silver', 'white'] then
    raise exception 'STOP: profiles_wings_choice_check is not the validated check on wings_choice with the eleven values (got %). Everything in this file is rolled back.', coalesce(array_to_string(v_got, ', '), 'none');
  end if;

  select string_agg(tg.tgname::text, ', ' order by tg.tgname) into v_txt
  from pg_trigger tg where tg.tgrelid = 'public.profiles'::regclass and not tg.tgisinternal;
  if v_txt is distinct from 'profiles_nickname_lock, profiles_nickname_rules'
     or (select md5(replace(p.prosrc, E'\r', '')) from pg_proc p where p.oid = to_regprocedure('public.profiles_nickname_lock()'))
        is distinct from '215515390acc9b410afbd71b210d31e0'
     or (select md5(replace(p.prosrc, E'\r', '')) from pg_proc p where p.oid = to_regprocedure('public.profiles_nickname_rules()'))
        is distinct from 'f3782effb78974e2ef65f1d8db04aa5a' then
    raise exception 'STOP: profiles'' triggers ("%") or their bodies changed. Everything in this file is rolled back.', coalesce(v_txt, 'none');
  end if;

  if exists (select 1 from pg_attribute a
             where a.attrelid = 'public.profiles'::regclass and a.attnum > 0 and not a.attisdropped and a.attacl is not null) then
    raise exception 'STOP: a column-level grant appeared on profiles. Everything in this file is rolled back.';
  end if;

  select count(distinct p.proname) into v_n
  from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
  where ns.nspname = 'public' and p.prokind in ('f', 'p')
    and not exists (select 1 from pg_depend d where d.classid = 'pg_proc'::regclass and d.objid = p.oid and d.deptype = 'e')
    and has_function_privilege('authenticated', p.oid, 'EXECUTE');
  if v_n <> 61 then
    raise exception 'STOP: authenticated may now execute % functions in public (expected 61). Everything in this file is rolled back.', v_n;
  end if;

  select count(*) into v_n from public.profiles pr where pr.wings_choice is not null;
  if v_n <> 0 then
    raise exception 'STOP: % profiles have a wings_choice right after part 1 (expected none). Everything in this file is rolled back.', v_n;
  end if;
end;
$$;

commit;
