-- WINGS CHOICE: VERIFICATION (docs/sql/wings-choice-part1.sql).
--
-- Run in the Supabase Dashboard -> SQL Editor after part 1. The whole file
-- is ONE DO block.
--
-- STATUS: RUN 2026-11-28 (live; all checks passed)
--
-- DEPLOY ORDER: precheck -> part 1 -> precheck again -> THIS FILE -> the
-- regression suites (slice-e-grants-verification.sql: T1 and T2 must still
-- pass, part 1 grants nothing; nickname-rules-verification.sql: the
-- nickname rules, untouched) -> the app (a later step).
--
-- It WRITES -- temporary functions in pg_temp (wc_as: runs one statement as
-- a client role and returns its result or its error), four temporary
-- accounts in auth.users and their profiles -- and then deliberately raises
-- an exception at the very end, which rolls EVERY write back. A check that
-- fails raises its own exception at once, which rolls everything back the
-- same way. It always "fails": the message is the verdict.
--   "ALL 11 CHECKS PASSED (rolled back)." is a pass.
--   Anything starting "FAIL" or "SETUP" is not a pass.
-- Re-runnable, because nothing it does survives. Impersonation:
-- request.jwt.claims plus "set local role", inside wc_as; "reset role" to
-- act as the owner.
--
-- TEST NAMES: every nickname starts with a random base of 8 letters from
-- "bcdfghjkpqxz" (no letter the nickname skeleton maps, so it can't collide
-- with a real player; checked at SETUP), shown below as <b>.
--
-- PEOPLE: A (<b>Ann), B (nickname '', no lock), L (<b>Locked, inside the
-- 7-day nickname lock), N (a new account with no profile row).
--
-- THE ELEVEN VALUES: null (Automatic), 'none' (No wings), and the ten tier
-- ids of lib/wings.ts WINGS_TIERS: white, bronze, silver, gold, emerald,
-- sapphire, ruby, diamond, prismatic, black.
--
-- WHAT IT CHECKS
--   K1  profiles.wings_choice: text, nullable, no default, no column-level
--       grant; profiles_wings_choice_check: a validated CHECK on that column
--       alone whose quoted values are exactly 'none' and the ten tier ids.
--   K2  untouched: profiles' triggers are exactly profiles_nickname_lock,
--       profiles_nickname_rules (enabled, BEFORE INSERT OR UPDATE ROW, each
--       on its own function), bodies md5 215515390acc9b410afbd71b210d31e0
--       and f3782effb78974e2ef65f1d8db04aa5a.
--   K3  grants unchanged: profiles' table privileges authenticated INSERT,
--       SELECT, UPDATE / anon SELECT / PUBLIC none; no column-level grant on
--       any profiles column; authenticated may execute exactly 61 functions
--       in public (distinct names; slice-e-grants-verification.sql X1 has
--       the list).
--   C1  THE CHECK: as the owner, A's choice set to each of the eleven
--       values -> stored exactly; 'purple', 'WHITE', '', ' white', 'White'
--       -> 23514, the stored value unchanged; A (signed in) sets 'purple'
--       -> 23514 too.
--   C2  OWN ROW, EVERYONE READS: B holds 'gold' (set by the owner). A,
--       signed in, sets their own to 'emerald' -> saved; A reads B's
--       'gold'; B reads A's 'emerald'. A sets null (Automatic) and 'none'
--       -> saved. A (no God wins) sets 'black' -> saved: earning is not
--       checked here, the app clamps what it shows.
--   C3  NOT ANOTHER PLAYER'S: A's UPDATE of B's choice -> no row, no
--       error, B still 'gold'; A's upsert of B's row with a choice ->
--       refused (row level security), B still 'gold'.
--   C4  ANON: reads no profile (count 0, or refused) and so no choice; its
--       UPDATE and its upsert of A's choice -> refused or no row; A's
--       choice unchanged.
--   C5  THE APP'S SAVES LEAVE IT: A holds 'emerald'. The app's nickname
--       upsert (id and nickname only: insert ... on conflict (id) do update
--       set id, nickname) re-saving A's nickname, then a new nickname
--       (<b>Ann2), and the Profile page's avatar-only update -> all saved,
--       the choice still 'emerald'.
--   C6  A NEW ACCOUNT: N (no row) saves <b>Newbie through the app's upsert
--       -> a new row, wings_choice null (Automatic).
--   C7  NICKNAMES STILL GUARDED: L (locked) tries <b>Other -> P0001
--       nickname_locked (the lock), L's nickname unchanged; B tries <b>$
--       -> P0001 nickname_invalid (the rules); B saves <b>Bee -> saved,
--       B's choice still 'gold'.
--   C8  A LOCKED PLAYER'S WINGS: L, inside the nickname lock, sets 'silver'
--       -> saved; L's nickname and nickname_changed_at unchanged.

do $$
declare
  v_checks int := 0;
  v_expect int := 11;
  v_a uuid := gen_random_uuid();
  v_b uuid := gen_random_uuid();
  v_l uuid := gen_random_uuid();
  v_n uuid := gen_random_uuid();
  v_people uuid[];
  v_pid uuid;
  v_base text;
  v_name text;
  v_txt text;
  v_txt2 text;
  v_bad text;
  v_got text[];
  v_val text;
  v_i int;
  v_r text[];
  v_when timestamptz;
  v_when2 timestamptz;
  c_values constant text[] := array['none', 'white', 'bronze', 'silver', 'gold', 'emerald',
                                    'sapphire', 'ruby', 'diamond', 'prismatic', 'black'];
begin
  -- ==== MODE ======================================================================
  if not exists (select 1 from pg_attribute a
                 where a.attrelid = 'public.profiles'::regclass and a.attname = 'wings_choice' and not a.attisdropped) then
    raise exception 'SETUP: part 1 is not in (no profiles.wings_choice). Run docs/sql/wings-choice-part1.sql first.';
  end if;

  -- wc_as(role, user, sql): runs one statement as that client role (the
  -- user as auth.uid(), or nobody when null) and returns
  -- {sqlstate, message, detail, hint, first column of the first row} --
  -- the error fields null when it worked. Every statement passed here
  -- returns a row or nothing (select, or RETURNING). Rolled back with
  -- everything else.
  create function pg_temp.wc_as(p_role text, p_uid uuid, p_sql text)
  returns text[]
  language plpgsql
  as $f$
  declare
    v_res text;
    v_state text;
    v_msg text;
    v_detail text;
    v_hint text;
  begin
    perform set_config('request.jwt.claims',
      case when p_uid is null then json_build_object('role', p_role)::text
           else json_build_object('sub', p_uid, 'role', p_role)::text end, true);
    begin
      execute format('set local role %I', p_role);
      execute p_sql into v_res;
      execute 'reset role';
    exception when others then
      get stacked diagnostics v_state = returned_sqlstate, v_msg = message_text,
                              v_detail = pg_exception_detail, v_hint = pg_exception_hint;
    end;
    execute 'reset role';
    return array[v_state, v_msg, v_detail, v_hint, v_res];
  end;
  $f$;

  -- ==== K: CATALOG ================================================================
  -- [K1] The column and its check.
  v_bad := '';
  select format_type(a.atttypid, a.atttypmod) || ' | ' || a.attnotnull::text || ' | '
         || coalesce(pg_get_expr(d.adbin, d.adrelid), '(none)') || ' | ' || (a.attacl is not null)::text
  into v_txt
  from pg_attribute a left join pg_attrdef d on d.adrelid = a.attrelid and d.adnum = a.attnum
  where a.attrelid = 'public.profiles'::regclass and a.attname = 'wings_choice' and not a.attisdropped;
  if v_txt is distinct from 'text | false | (none) | false' then
    v_bad := v_bad || 'column is "' || coalesce(v_txt, 'missing') || '" (want text | false | (none) | false); ';
  end if;
  select array(select m[1] from regexp_matches(pg_get_constraintdef(c.oid), '''([^'']*)''', 'g') as m order by 1)
  into v_got
  from pg_constraint c
  where c.conrelid = 'public.profiles'::regclass and c.conname = 'profiles_wings_choice_check'
    and c.contype = 'c' and c.convalidated
    and c.conkey = array[(select a.attnum from pg_attribute a
                          where a.attrelid = 'public.profiles'::regclass and a.attname = 'wings_choice')]::int2[];
  if v_got is distinct from array(select x from unnest(c_values) as x order by 1) then
    v_bad := v_bad || 'check is not the validated check on wings_choice with the eleven values (got '
             || coalesce(array_to_string(v_got, ', '), 'none') || '); ';
  end if;
  if v_bad <> '' then
    raise exception 'FAIL [K1] %', v_bad;
  end if;
  v_checks := v_checks + 1;

  -- [K2] The two triggers, untouched.
  v_bad := '';
  select string_agg(tg.tgname::text, ', ' order by tg.tgname) into v_txt
  from pg_trigger tg where tg.tgrelid = 'public.profiles'::regclass and not tg.tgisinternal;
  if v_txt is distinct from 'profiles_nickname_lock, profiles_nickname_rules' then
    v_bad := v_bad || 'profiles triggers "' || coalesce(v_txt, 'none') || '"; ';
  end if;
  select md5(replace(p.prosrc, E'\r', '')) into v_txt from pg_proc p where p.oid = to_regprocedure('public.profiles_nickname_lock()');
  if v_txt is distinct from '215515390acc9b410afbd71b210d31e0' then
    v_bad := v_bad || 'profiles_nickname_lock md5 ' || coalesce(v_txt, 'missing') || '; ';
  end if;
  select md5(replace(p.prosrc, E'\r', '')) into v_txt from pg_proc p where p.oid = to_regprocedure('public.profiles_nickname_rules()');
  if v_txt is distinct from 'f3782effb78974e2ef65f1d8db04aa5a' then
    v_bad := v_bad || 'profiles_nickname_rules md5 ' || coalesce(v_txt, 'missing') || '; ';
  end if;
  select count(*) into v_i
  from pg_trigger tg
  where tg.tgrelid = 'public.profiles'::regclass and not tg.tgisinternal and tg.tgenabled = 'O'
    and (tg.tgtype & 1) = 1 and (tg.tgtype & 2) = 2 and (tg.tgtype & 28) = 4 + 16
    and ((tg.tgname = 'profiles_nickname_lock' and tg.tgfoid = to_regprocedure('public.profiles_nickname_lock()'))
         or (tg.tgname = 'profiles_nickname_rules' and tg.tgfoid = to_regprocedure('public.profiles_nickname_rules()')));
  if v_i <> 2 then
    v_bad := v_bad || 'only ' || v_i || ' of the two triggers are enabled BEFORE INSERT OR UPDATE ROW on their own functions; ';
  end if;
  if v_bad <> '' then
    raise exception 'FAIL [K2] %', v_bad;
  end if;
  v_checks := v_checks + 1;

  -- [K3] Grants unchanged.
  v_bad := '';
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
    v_bad := v_bad || 'profiles table privileges "' || v_txt || '" (want "INSERT, SELECT, UPDATE / SELECT / "); ';
  end if;
  select string_agg(a.attname::text, ', ' order by a.attnum) into v_txt
  from pg_attribute a
  where a.attrelid = 'public.profiles'::regclass and a.attnum > 0 and not a.attisdropped and a.attacl is not null;
  if v_txt is not null then
    v_bad := v_bad || 'column-level grants on ' || v_txt || '; ';
  end if;
  select count(distinct p.proname) into v_i
  from pg_proc p join pg_namespace ns on ns.oid = p.pronamespace
  where ns.nspname = 'public' and p.prokind in ('f', 'p')
    and not exists (select 1 from pg_depend d where d.classid = 'pg_proc'::regclass and d.objid = p.oid and d.deptype = 'e')
    and has_function_privilege('authenticated', p.oid, 'EXECUTE');
  if v_i <> 61 then
    v_bad := v_bad || 'authenticated may execute ' || v_i || ' functions (want 61); ';
  end if;
  if v_bad <> '' then
    raise exception 'FAIL [K3] %', v_bad;
  end if;
  v_checks := v_checks + 1;

  -- ==== SETUP, as the owner =========================================================
  -- The random base, and proof no real nickname's skeleton contains it.
  for v_i in 1 .. 20 loop
    select string_agg(substr('bcdfghjkpqxz', 1 + floor(random() * 12)::int, 1), '') into v_base from generate_series(1, 8);
    exit when not exists (
      select 1 from public.profiles pr
      where strpos(replace(replace(translate(translate(lower(translate(btrim(pr.nickname), 'I|1!', 'llll')), ' .-_''', ''), '0', 'o'), 'rn', 'm'), 'vv', 'w'), v_base) > 0);
    v_base := null;
  end loop;
  if v_base is null then
    raise exception 'SETUP: could not pick a test base no nickname contains (20 tries).';
  end if;

  v_people := array[v_a, v_b, v_l, v_n];
  begin
    foreach v_pid in array v_people loop
      insert into auth.users (id, instance_id, aud, role, email, created_at, updated_at)
      values (v_pid, '00000000-0000-0000-0000-000000000000', 'authenticated', 'authenticated',
              'wc-' || v_pid::text || '@verification.invalid', now() - interval '1 hour', now());
    end loop;
    -- As the owner (exempt from the nickname rules and the lock). N gets no
    -- row at all (deleted, in case something creates one for a new account).
    foreach v_pid in array v_people loop
      insert into public.profiles (id, nickname)
      values (v_pid, case v_pid
                       when v_a then v_base || 'Ann'
                       when v_l then v_base || 'Locked'
                       else '' end)
      on conflict (id) do update set nickname = excluded.nickname, nickname_changed_at = null, wings_choice = null;
    end loop;
    update public.profiles set nickname_changed_at = now() where id = v_l;
    delete from public.profiles where id = v_n;
  exception when others then
    raise exception 'SETUP: could not create the temporary accounts and profiles: % (%).', sqlerrm, sqlstate;
  end;
  if exists (select 1 from public.profiles pr where pr.id in (v_a, v_b, v_l) and pr.wings_choice is not null) then
    raise exception 'SETUP: a new profile did not start on Automatic (wings_choice null).';
  end if;

  -- ==== C: BEHAVIOUR ================================================================
  -- [C1] The check: the eleven values (and null) stored exactly; others refused.
  v_bad := '';
  foreach v_val in array array[null::text] || c_values loop
    begin
      update public.profiles set wings_choice = v_val where id = v_a;
    exception when others then
      v_bad := v_bad || coalesce(quote_literal(v_val), 'null') || ' refused ' || sqlstate || ' (want stored); ';
    end;
    select pr.wings_choice into v_txt from public.profiles pr where pr.id = v_a;
    if v_txt is distinct from v_val then
      v_bad := v_bad || coalesce(quote_literal(v_val), 'null') || ' stored as ' || coalesce(quote_literal(v_txt), 'null') || '; ';
    end if;
  end loop;
  update public.profiles set wings_choice = 'gold' where id = v_a;
  foreach v_val in array array['purple', 'WHITE', '', ' white', 'White'] loop
    v_txt2 := null;
    begin
      update public.profiles set wings_choice = v_val where id = v_a;
    exception when others then
      v_txt2 := sqlstate;
    end;
    if v_txt2 is distinct from '23514' then
      v_bad := v_bad || quote_literal(v_val) || ': ' || coalesce(v_txt2, 'stored') || ' (want 23514); ';
    end if;
    select pr.wings_choice into v_txt from public.profiles pr where pr.id = v_a;
    if v_txt is distinct from 'gold' then
      v_bad := v_bad || quote_literal(v_val) || ' left the choice as ' || coalesce(quote_literal(v_txt), 'null') || '; ';
    end if;
  end loop;
  v_r := pg_temp.wc_as('authenticated', v_a,
           format('update public.profiles set wings_choice = %L where id = %L returning wings_choice', 'purple', v_a));
  if v_r[1] is distinct from '23514' then
    v_bad := v_bad || 'A''s own ''purple'': ' || coalesce(v_r[1], 'stored') || ' (want 23514); ';
  end if;
  if v_bad <> '' then
    raise exception 'FAIL [C1] the check: %', v_bad;
  end if;
  v_checks := v_checks + 1;

  -- [C2] A player sets their own; everyone reads everyone's.
  v_bad := '';
  update public.profiles set wings_choice = 'gold' where id = v_b;
  update public.profiles set wings_choice = null where id = v_a;
  v_r := pg_temp.wc_as('authenticated', v_a,
           format('update public.profiles set wings_choice = %L where id = %L returning wings_choice', 'emerald', v_a));
  if v_r[1] is not null or v_r[5] is distinct from 'emerald' then
    v_bad := v_bad || 'A setting ''emerald'': ' || coalesce(v_r[1] || ' ' || v_r[2], 'returned ' || coalesce(v_r[5], 'no row')) || '; ';
  end if;
  if (select pr.wings_choice from public.profiles pr where pr.id = v_a) is distinct from 'emerald' then
    v_bad := v_bad || 'A''s ''emerald'' not stored; ';
  end if;
  v_r := pg_temp.wc_as('authenticated', v_a, format('select wings_choice from public.profiles where id = %L', v_b));
  if v_r[1] is not null or v_r[5] is distinct from 'gold' then
    v_bad := v_bad || 'A reading B''s: ' || coalesce(v_r[1], coalesce(v_r[5], 'null')) || ' (want gold); ';
  end if;
  v_r := pg_temp.wc_as('authenticated', v_b, format('select wings_choice from public.profiles where id = %L', v_a));
  if v_r[1] is not null or v_r[5] is distinct from 'emerald' then
    v_bad := v_bad || 'B reading A''s: ' || coalesce(v_r[1], coalesce(v_r[5], 'null')) || ' (want emerald); ';
  end if;
  foreach v_val in array array[null::text, 'none', 'black'] loop
    v_r := pg_temp.wc_as('authenticated', v_a,
             format('update public.profiles set wings_choice = %L where id = %L returning coalesce(wings_choice, %L)', v_val, v_a, '(null)'));
    if v_r[1] is not null or v_r[5] is distinct from coalesce(v_val, '(null)') then
      v_bad := v_bad || 'A setting ' || coalesce(quote_literal(v_val), 'null') || ': '
               || coalesce(v_r[1] || ' ' || v_r[2], 'returned ' || coalesce(v_r[5], 'no row')) || '; ';
    end if;
    if (select pr.wings_choice from public.profiles pr where pr.id = v_a) is distinct from v_val then
      v_bad := v_bad || 'A''s ' || coalesce(quote_literal(v_val), 'null') || ' not stored; ';
    end if;
  end loop;
  if v_bad <> '' then
    raise exception 'FAIL [C2] own row / reading others: %', v_bad;
  end if;
  v_checks := v_checks + 1;

  -- [C3] Not another player's row.
  v_bad := '';
  v_r := pg_temp.wc_as('authenticated', v_a,
           format('update public.profiles set wings_choice = %L where id = %L returning id::text', 'black', v_b));
  if v_r[1] is not null or v_r[5] is not null then
    v_bad := v_bad || 'A''s update of B: ' || coalesce(v_r[1] || ' ' || v_r[2], 'updated ' || v_r[5]) || ' (want no row, no error); ';
  end if;
  v_r := pg_temp.wc_as('authenticated', v_a,
           format('insert into public.profiles as pr (id, nickname, wings_choice) values (%L, %L, %L) '
                  'on conflict (id) do update set wings_choice = excluded.wings_choice returning pr.wings_choice',
                  v_b, '', 'black'));
  if v_r[1] is null then
    v_bad := v_bad || 'A''s upsert of B''s row was not refused (returned ' || coalesce(v_r[5], 'no row') || '); ';
  end if;
  if (select pr.wings_choice from public.profiles pr where pr.id = v_b) is distinct from 'gold' then
    v_bad := v_bad || 'B''s choice is now ' || coalesce((select pr.wings_choice from public.profiles pr where pr.id = v_b), 'null') || ' (want gold); ';
  end if;
  if v_bad <> '' then
    raise exception 'FAIL [C3] another player''s row: %', v_bad;
  end if;
  v_checks := v_checks + 1;

  -- [C4] Anon reads nothing and sets nothing.
  v_bad := '';
  update public.profiles set wings_choice = 'emerald' where id = v_a;
  v_r := pg_temp.wc_as('anon', null, format('select count(*)::text from public.profiles where id = %L', v_a));
  if v_r[1] is null and v_r[5] is distinct from '0' then
    v_bad := v_bad || 'anon sees ' || coalesce(v_r[5], '?') || ' of A''s profile rows (want 0 or refused); ';
  end if;
  v_r := pg_temp.wc_as('anon', null, format('select wings_choice from public.profiles where id = %L', v_a));
  if v_r[5] is not null then
    v_bad := v_bad || 'anon read A''s choice ' || v_r[5] || '; ';
  end if;
  v_r := pg_temp.wc_as('anon', null,
           format('update public.profiles set wings_choice = %L where id = %L returning id::text', 'black', v_a));
  if v_r[1] is null and v_r[5] is not null then
    v_bad := v_bad || 'anon updated A''s choice; ';
  end if;
  v_r := pg_temp.wc_as('anon', null,
           format('insert into public.profiles as pr (id, nickname, wings_choice) values (%L, %L, %L) '
                  'on conflict (id) do update set wings_choice = excluded.wings_choice returning pr.wings_choice',
                  v_a, v_base || 'Ann', 'black'));
  if v_r[1] is null then
    v_bad := v_bad || 'anon''s upsert of A''s row was not refused (returned ' || coalesce(v_r[5], 'no row') || '); ';
  end if;
  if (select pr.wings_choice from public.profiles pr where pr.id = v_a) is distinct from 'emerald' then
    v_bad := v_bad || 'A''s choice is now ' || coalesce((select pr.wings_choice from public.profiles pr where pr.id = v_a), 'null') || ' (want emerald); ';
  end if;
  if v_bad <> '' then
    raise exception 'FAIL [C4] anon: %', v_bad;
  end if;
  v_checks := v_checks + 1;

  -- [C5] The app's own saves leave the choice alone.
  v_bad := '';
  foreach v_name in array array[v_base || 'Ann', v_base || 'Ann2'] loop
    v_r := pg_temp.wc_as('authenticated', v_a,
             format('insert into public.profiles as pr (id, nickname) values (%L, %L) '
                    'on conflict (id) do update set id = excluded.id, nickname = excluded.nickname returning pr.wings_choice',
                    v_a, v_name));
    if v_r[1] is not null then
      v_bad := v_bad || 'the upsert of ' || quote_literal(v_name) || ' refused ' || v_r[1] || '/' || coalesce(v_r[3], '-') || ' "' || coalesce(v_r[2], '') || '"; ';
    elsif v_r[5] is distinct from 'emerald' then
      v_bad := v_bad || 'the upsert of ' || quote_literal(v_name) || ' returned choice ' || coalesce(v_r[5], 'null') || '; ';
    end if;
    select pr.nickname, pr.wings_choice into v_txt, v_txt2 from public.profiles pr where pr.id = v_a;
    if v_txt is distinct from v_name or v_txt2 is distinct from 'emerald' then
      v_bad := v_bad || 'after ' || quote_literal(v_name) || ': nickname ' || coalesce(quote_literal(v_txt), 'null')
               || ', choice ' || coalesce(v_txt2, 'null') || '; ';
    end if;
  end loop;
  v_r := pg_temp.wc_as('authenticated', v_a,
           format('update public.profiles set avatar_url = avatar_url where id = %L returning wings_choice', v_a));
  if v_r[1] is not null or v_r[5] is distinct from 'emerald' then
    v_bad := v_bad || 'the avatar-only update: ' || coalesce(v_r[1] || ' ' || v_r[2], 'choice ' || coalesce(v_r[5], 'null')) || '; ';
  end if;
  if v_bad <> '' then
    raise exception 'FAIL [C5] the app''s saves: %', v_bad;
  end if;
  v_checks := v_checks + 1;

  -- [C6] A new account starts on Automatic.
  v_bad := '';
  v_r := pg_temp.wc_as('authenticated', v_n,
           format('insert into public.profiles as pr (id, nickname) values (%L, %L) '
                  'on conflict (id) do update set id = excluded.id, nickname = excluded.nickname returning coalesce(pr.wings_choice, %L)',
                  v_n, v_base || 'Newbie', '(null)'));
  if v_r[1] is not null then
    v_bad := v_bad || 'N''s first save refused ' || v_r[1] || '/' || coalesce(v_r[3], '-') || ' "' || coalesce(v_r[2], '') || '"; ';
  end if;
  select pr.nickname, coalesce(pr.wings_choice, '(null)') into v_txt, v_txt2 from public.profiles pr where pr.id = v_n;
  if v_txt is distinct from v_base || 'Newbie' or v_txt2 is distinct from '(null)' then
    v_bad := v_bad || 'N''s row: nickname ' || coalesce(quote_literal(v_txt), 'no row') || ', choice ' || coalesce(v_txt2, 'no row') || '; ';
  end if;
  if v_bad <> '' then
    raise exception 'FAIL [C6] a new account: %', v_bad;
  end if;
  v_checks := v_checks + 1;

  -- [C7] The nickname lock and rules still guard nickname saves.
  v_bad := '';
  v_r := pg_temp.wc_as('authenticated', v_l,
           format('insert into public.profiles as pr (id, nickname) values (%L, %L) '
                  'on conflict (id) do update set id = excluded.id, nickname = excluded.nickname returning pr.nickname',
                  v_l, v_base || 'Other'));
  if v_r[1] is distinct from 'P0001' or v_r[3] is distinct from 'nickname_locked' then
    v_bad := v_bad || 'L''s change: ' || coalesce(v_r[1], 'saved') || '/' || coalesce(v_r[3], '-') || ' (want P0001/nickname_locked); ';
  end if;
  if (select pr.nickname from public.profiles pr where pr.id = v_l) is distinct from v_base || 'Locked' then
    v_bad := v_bad || 'L''s nickname changed; ';
  end if;
  v_r := pg_temp.wc_as('authenticated', v_b,
           format('insert into public.profiles as pr (id, nickname) values (%L, %L) '
                  'on conflict (id) do update set id = excluded.id, nickname = excluded.nickname returning pr.nickname',
                  v_b, v_base || '$'));
  if v_r[1] is distinct from 'P0001' or v_r[3] is distinct from 'nickname_invalid' then
    v_bad := v_bad || 'B''s <b>$: ' || coalesce(v_r[1], 'saved') || '/' || coalesce(v_r[3], '-') || ' (want P0001/nickname_invalid); ';
  end if;
  v_r := pg_temp.wc_as('authenticated', v_b,
           format('insert into public.profiles as pr (id, nickname) values (%L, %L) '
                  'on conflict (id) do update set id = excluded.id, nickname = excluded.nickname returning pr.nickname',
                  v_b, v_base || 'Bee'));
  if v_r[1] is not null then
    v_bad := v_bad || 'B''s <b>Bee refused ' || v_r[1] || '/' || coalesce(v_r[3], '-') || ' "' || coalesce(v_r[2], '') || '"; ';
  end if;
  select pr.nickname, pr.wings_choice into v_txt, v_txt2 from public.profiles pr where pr.id = v_b;
  if v_txt is distinct from v_base || 'Bee' or v_txt2 is distinct from 'gold' then
    v_bad := v_bad || 'B after <b>Bee: nickname ' || coalesce(quote_literal(v_txt), 'null') || ', choice ' || coalesce(v_txt2, 'null') || ' (want gold); ';
  end if;
  if v_bad <> '' then
    raise exception 'FAIL [C7] nickname saves: %', v_bad;
  end if;
  v_checks := v_checks + 1;

  -- [C8] A player inside the nickname lock still changes their wings.
  v_bad := '';
  select pr.nickname_changed_at into v_when from public.profiles pr where pr.id = v_l;
  v_r := pg_temp.wc_as('authenticated', v_l,
           format('update public.profiles set wings_choice = %L where id = %L returning wings_choice', 'silver', v_l));
  if v_r[1] is not null or v_r[5] is distinct from 'silver' then
    v_bad := v_bad || 'L setting ''silver'': ' || coalesce(v_r[1] || '/' || coalesce(v_r[3], '-') || ' ' || v_r[2], 'returned ' || coalesce(v_r[5], 'no row')) || '; ';
  end if;
  select pr.nickname, pr.nickname_changed_at, pr.wings_choice into v_txt, v_when2, v_txt2 from public.profiles pr where pr.id = v_l;
  if v_txt is distinct from v_base || 'Locked' or v_when2 is distinct from v_when or v_txt2 is distinct from 'silver' then
    v_bad := v_bad || 'L after: nickname ' || coalesce(quote_literal(v_txt), 'null') || ', lock moved ' || (v_when2 is distinct from v_when)::text
             || ', choice ' || coalesce(v_txt2, 'null') || '; ';
  end if;
  if v_bad <> '' then
    raise exception 'FAIL [C8] a locked player''s wings: %', v_bad;
  end if;
  v_checks := v_checks + 1;

  -- ==== VERDICT =====================================================================
  -- 3 catalog (K1-K3) + 8 behaviour (C1-C8).
  if v_checks <> v_expect then
    raise exception 'FAIL: % checks ran, expected %.', v_checks, v_expect;
  end if;

  -- Everything above is rolled back by this final exception: it is the verdict.
  raise exception 'ALL % CHECKS PASSED (rolled back).', v_checks;
end;
$$;
