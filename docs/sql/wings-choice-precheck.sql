-- WINGS CHOICE: PRECHECK (READ-ONLY). Run in the Supabase Dashboard -> SQL
-- Editor before docs/sql/wings-choice-part1.sql, and again after it. ONE
-- statement; it only reads the catalog and counts profiles. Paste the whole
-- result back.
--
-- STATUS: RUN 2026-11-28 (live; all checks passed)
--
-- Every row has a section, an item, a value and a note. A note starting
-- "STOP" means: do not run the next file; paste the result back. The first
-- row ("state") says where the slice stands:
--   before part 1   -> run wings-choice-part1.sql next
--   part 1 present  -> the column is in (part 1 is the only part); run
--                      wings-choice-verification.sql
--   a mixed state   -> STOP
--
-- WHAT PART 1 ADDS: profiles.wings_choice text, nullable, no default (null =
-- Automatic: the highest tier earned), and the CHECK
-- profiles_wings_choice_check allowing null, 'none' (No wings) or one of the
-- ten tier ids of lib/wings.ts (WINGS_TIERS): white, bronze, silver, gold,
-- emerald, sapphire, ruby, diamond, prismatic, black. No trigger, no
-- function, no grant, no policy: the app clamps what it shows to the tier
-- earned, so a stored choice above it is simply ignored.
--
-- SECTIONS
--   state     the summary above.
--   column    profiles.wings_choice and profiles_wings_choice_check: absent
--             before; after, text, nullable, no default, and a validated
--             CHECK on that column alone whose quoted values are exactly
--             'none' plus the ten tier ids.
--   fp        profiles_nickname_lock (md5 215515390acc9b410afbd71b210d31e0)
--             and profiles_nickname_rules (md5
--             f3782effb78974e2ef65f1d8db04aa5a), carriage returns removed:
--             the same in BOTH states. Part 1 touches neither.
--   trigger   every trigger on public.profiles: exactly
--             profiles_nickname_lock, profiles_nickname_rules, each an
--             enabled BEFORE INSERT OR UPDATE ROW trigger on its own
--             function, in both states. Anything else: STOP.
--   owner     the owner of public.profiles and the role running this (part
--             1 must run as the owner).
--   rls       row level security is on for profiles. The policies, by what
--             they do, not by name (permissive, no ALL policy, no
--             restrictive one):
--               SELECT exactly one, using auth.role() = 'authenticated'
--                      (every signed-in player reads every profile -- so
--                      every column, the new one included);
--               INSERT exactly one, with check auth.uid() = id;
--               UPDATE exactly one, using auth.uid() = id (with check none
--                      or the same), so a player writes their own row only;
--               DELETE INFO (expected none).
--             A new column is covered by these as it stands: nothing to add.
--   grants    profiles' TABLE-level privileges: authenticated INSERT,
--             SELECT, UPDATE; anon SELECT (RLS gives anon no row: the SELECT
--             policy needs auth.role() = 'authenticated'); PUBLIC none --
--             what slice-e-grants-verification.sql T1 expects. And NO
--             column-level grant on any profiles column (its T2): grants are
--             table-level, so the new column needs none and part 1 adds
--             none. The functions authenticated may execute in public
--             (distinct names): 61, the same in both states.
--   data      INFO: how many profiles; after part 1, how many have each
--             choice (all null right after part 1). Realtime: whether
--             profiles is in the supabase_realtime publication (a new column
--             is published with the rest; every signed-in player can read it
--             anyway).

with
tiers(v) as (
  values ('none'), ('white'), ('bronze'), ('silver'), ('gold'), ('emerald'),
         ('sapphire'), ('ruby'), ('diamond'), ('prismatic'), ('black')
),
fns(o, name, sig, want) as (
  values
    (1, 'profiles_nickname_lock', 'public.profiles_nickname_lock()', '215515390acc9b410afbd71b210d31e0'),
    (2, 'profiles_nickname_rules', 'public.profiles_nickname_rules()', 'f3782effb78974e2ef65f1d8db04aa5a')
),
fn_state as (
  select f.o, f.name, f.sig, f.want, p.oid as fn_oid,
         md5(replace(p.prosrc, E'\r', '')) as m
  from fns f
  left join pg_proc p on p.oid = to_regprocedure(f.sig)
),
trg as (
  select tg.tgname::text as name,
         tg.tgenabled,
         tg.tgfoid,
         (tg.tgtype & 1) = 1 and (tg.tgtype & 2) = 2 and (tg.tgtype & 28) = 4 + 16 as before_ins_upd_row
  from pg_trigger tg
  where tg.tgrelid = 'public.profiles'::regclass and not tg.tgisinternal
),
col as (
  select format_type(a.atttypid, a.atttypmod) as typ,
         a.attnotnull as notnull,
         pg_get_expr(d.adbin, d.adrelid) as def,
         a.attacl is not null as has_acl,
         a.attnum
  from pg_attribute a
  left join pg_attrdef d on d.adrelid = a.attrelid and d.adnum = a.attnum
  where a.attrelid = 'public.profiles'::regclass and a.attname = 'wings_choice' and not a.attisdropped
),
con as (
  select c.oid, c.contype, c.convalidated, c.conkey, pg_get_constraintdef(c.oid) as def
  from pg_constraint c
  where c.conrelid = 'public.profiles'::regclass and c.conname = 'profiles_wings_choice_check'
),
con_values as (
  select array(select m[1] from con, regexp_matches(con.def, '''([^'']*)''', 'g') as m order by 1) as got,
         array(select t.v from tiers t order by 1) as want
),
flags as (
  select
    exists (select 1 from col) as has_col,
    exists (select 1 from con) as has_con,
    coalesce((select c.typ = 'text' and not c.notnull and (c.def is null or c.def = 'NULL::text') from col c), false) as col_ok,
    coalesce((select k.contype = 'c' and k.convalidated
                     and k.conkey = array[(select c.attnum from col c)]::int2[]
                     and (select v.got = v.want from con_values v)
              from con k), false) as con_ok
),
pol as (
  select p.policyname::text as name, p.cmd::text as cmd, p.permissive::text as permissive,
         array_to_string(p.roles, ',') as roles,
         p.qual, p.with_check,
         lower(regexp_replace(coalesce(p.qual, ''), '[[:space:]()]', '', 'g')) as q,
         lower(regexp_replace(coalesce(p.with_check, ''), '[[:space:]()]', '', 'g')) as w
  from pg_policies p
  where p.schemaname = 'public' and p.tablename = 'profiles'
),
own_row(f) as (
  values ('auth.uid=id'), ('id=auth.uid'), ('selectauth.uidasuid=id'), ('id=selectauth.uidasuid')
),
priv as (
  select
    coalesce((select string_agg(a.privilege_type, ', ' order by a.privilege_type)
              from pg_class c, aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) a
              where c.oid = 'public.profiles'::regclass
                and a.grantee = (select r.oid from pg_roles r where r.rolname = 'authenticated')), '') as auth_has,
    coalesce((select string_agg(a.privilege_type, ', ' order by a.privilege_type)
              from pg_class c, aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) a
              where c.oid = 'public.profiles'::regclass
                and a.grantee = (select r.oid from pg_roles r where r.rolname = 'anon')), '') as anon_has,
    coalesce((select string_agg(a.privilege_type, ', ' order by a.privilege_type)
              from pg_class c, aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) a
              where c.oid = 'public.profiles'::regclass and a.grantee = 0), '') as public_has,
    coalesce((select string_agg(a.privilege_type, ', ' order by a.privilege_type)
              from pg_class c, aclexplode(coalesce(c.relacl, acldefault('r', c.relowner))) a
              where c.oid = 'public.profiles'::regclass
                and a.grantee = (select r.oid from pg_roles r where r.rolname = 'service_role')), '') as service_has,
    (select string_agg(a.attname::text || ' ' || a.attacl::text, '; ' order by a.attnum)
     from pg_attribute a
     where a.attrelid = 'public.profiles'::regclass and a.attnum > 0 and not a.attisdropped and a.attacl is not null) as col_acls
),
client_fns as (
  select distinct p.proname::text as name
  from pg_proc p
  join pg_namespace ns on ns.oid = p.pronamespace
  where ns.nspname = 'public'
    and p.prokind in ('f', 'p')
    and not exists (select 1 from pg_depend d
                    where d.classid = 'pg_proc'::regclass and d.objid = p.oid and d.deptype = 'e')
    and has_function_privilege('authenticated', p.oid, 'EXECUTE')
)
select z.section::text as section, z.item::text as item, z.value::text as value, z.note::text as note
from (
  -- ==== state ====================================================================
  select 0 as s, 0 as o, 'state'::text as section, 'wings choice state'::text as item,
         ('column ' || case when f.has_col then 'present' else 'absent' end
          || ' | check ' || case when f.has_con then 'present' else 'absent' end
          || ' | as part 1 makes them ' || (f.col_ok and f.con_ok)::text)::text as value,
         (case
            when not f.has_col and not f.has_con
              then 'before part 1: run docs/sql/wings-choice-part1.sql next (if no other row says STOP)'
            when f.has_col and f.has_con and f.col_ok and f.con_ok
              then 'part 1 present: the column is in; run docs/sql/wings-choice-verification.sql'
            else 'STOP: a mixed state (the column without the check, or either not as part 1 makes it); paste the whole result back'
          end)::text as note
  from flags f

  union all
  -- ==== column ===================================================================
  select 1, 1, 'column', 'profiles.wings_choice (type | not null | default | column grant)',
         coalesce((select c.typ || ' | ' || c.notnull::text || ' | ' || coalesce(c.def, '(none)') || ' | ' || c.has_acl::text from col c), '(absent)'),
         case when not exists (select 1 from col) then 'before part 1: absent, as expected'
              when (select f.col_ok from flags f) and not (select c.has_acl from col c) then 'after part 1: as expected (text, nullable, no default, no column grant)'
              else 'STOP: expected text, nullable, no default and no column-level grant' end

  union all
  select 1, 2, 'column', 'profiles_wings_choice_check',
         coalesce((select k.def || ' (validated ' || k.convalidated::text || ')' from con k), '(absent)'),
         case when not exists (select 1 from con) then 'before part 1: absent, as expected'
              when (select f.con_ok from flags f) then 'after part 1: as expected (null, ''none'' or one of the ten tier ids, on wings_choice alone)'
              else 'STOP: not the check part 1 makes; quoted values ' || coalesce((select array_to_string(v.got, ', ') from con_values v), '-') end

  union all
  -- ==== fp =======================================================================
  select 2, f.o, 'fp', f.sig,
         coalesce('md5 ' || f.m, '(absent)'),
         case when f.fn_oid is null then 'STOP: missing (slice E part 2 and the nickname rules must be in)'
              when f.m = f.want then 'as expected (unchanged in both states)'
              else 'STOP: not the expected body (want ' || f.want || '). Capture it first: select pg_get_functiondef(''' || f.sig || '''::regprocedure);' end
  from fn_state f

  union all
  -- ==== trigger ==================================================================
  select 3, row_number() over (order by t.name)::int, 'trigger', 'profiles trigger ' || t.name,
         'enabled ' || t.tgenabled::text || ', BEFORE INSERT OR UPDATE ROW ' || t.before_ins_upd_row::text
           || ', function ' || t.tgfoid::regprocedure::text,
         case
           when t.name = 'profiles_nickname_lock' and t.tgenabled = 'O' and t.before_ins_upd_row
                and t.tgfoid = to_regprocedure('public.profiles_nickname_lock()')
             then 'as expected (slice E''s lock; fires first)'
           when t.name = 'profiles_nickname_rules' and t.tgenabled = 'O' and t.before_ins_upd_row
                and t.tgfoid = to_regprocedure('public.profiles_nickname_rules()')
             then 'as expected (the nickname rules; fire second)'
           else 'STOP: a trigger on profiles this slice does not know, or not as expected' end
  from trg t

  union all
  select 3, 99, 'trigger', 'profiles triggers (names)',
         coalesce((select string_agg(t.name, ', ' order by t.name) from trg t), '(none)'),
         case when coalesce((select string_agg(t.name, ', ' order by t.name) from trg t), '') = 'profiles_nickname_lock, profiles_nickname_rules'
              then 'as expected in both states (part 1 adds no trigger)'
              else 'STOP: expected exactly profiles_nickname_lock, profiles_nickname_rules' end

  union all
  -- ==== owner ====================================================================
  select 4, 1, 'owner', 'owner of public.profiles / this session''s role',
         (select pg_get_userbyid(c.relowner)::text from pg_class c where c.oid = 'public.profiles'::regclass) || ' / ' || current_user,
         case when (select pg_get_userbyid(c.relowner)::text from pg_class c where c.oid = 'public.profiles'::regclass) = current_user
              then 'as expected (part 1 alters the table as its owner)'
              else 'STOP: run part 1 as the owner of public.profiles' end

  union all
  -- ==== rls ======================================================================
  select 5, 1, 'rls', 'profiles row level security (enabled / forced)',
         (select c.relrowsecurity::text || ' / ' || c.relforcerowsecurity::text from pg_class c where c.oid = 'public.profiles'::regclass),
         case when (select c.relrowsecurity from pg_class c where c.oid = 'public.profiles'::regclass)
              then 'as expected (enabled; forced is INFO)'
              else 'STOP: row level security is off on profiles' end

  union all
  select 5, 2, 'rls', 'every profiles policy (name | cmd | permissive | roles | using | with check)',
         coalesce((select string_agg(p.name || ' | ' || p.cmd || ' | ' || p.permissive || ' | ' || p.roles || ' | '
                                     || coalesce(p.qual, '-') || ' | ' || coalesce(p.with_check, '-'), '; ' order by p.cmd, p.name) from pol p), '(none)'),
         case when exists (select 1 from pol p where p.cmd = 'ALL' or p.permissive <> 'PERMISSIVE')
              then 'STOP: an ALL or a restrictive policy on profiles: this slice was written for none'
              else 'INFO: checked one by one below' end

  union all
  select 5, 3, 'rls', 'SELECT policies: count / using auth.role() = ''authenticated''',
         (select count(*) from pol p where p.cmd = 'SELECT')::text || ' / '
           || exists (select 1 from pol p where p.cmd = 'SELECT' and strpos(p.qual, 'auth.role()') > 0 and strpos(p.qual, '''authenticated''') > 0)::text,
         case when (select count(*) from pol p where p.cmd in ('SELECT', 'ALL')) = 1
                   and exists (select 1 from pol p where p.cmd = 'SELECT' and p.permissive = 'PERMISSIVE'
                                 and strpos(p.qual, 'auth.role()') > 0 and strpos(p.qual, '''authenticated''') > 0)
              then 'as expected (any signed-in player reads every profile, every column; anon none)'
              else 'STOP: expected exactly one permissive SELECT policy using auth.role() = ''authenticated''' end

  union all
  select 5, 4, 'rls', 'INSERT policies: count / with check auth.uid() = id',
         (select count(*) from pol p where p.cmd = 'INSERT')::text || ' / '
           || exists (select 1 from pol p where p.cmd = 'INSERT' and p.w in (select f from own_row))::text,
         case when (select count(*) from pol p where p.cmd = 'INSERT') = 1
                   and exists (select 1 from pol p where p.cmd = 'INSERT' and p.permissive = 'PERMISSIVE' and p.w in (select f from own_row))
              then 'as expected (a player inserts their own row only)'
              else 'STOP: expected exactly one permissive INSERT policy with check auth.uid() = id' end

  union all
  select 5, 5, 'rls', 'UPDATE policies: count / using auth.uid() = id / with check none or the same',
         (select count(*) from pol p where p.cmd = 'UPDATE')::text || ' / '
           || exists (select 1 from pol p where p.cmd = 'UPDATE' and p.q in (select f from own_row))::text || ' / '
           || exists (select 1 from pol p where p.cmd = 'UPDATE' and (p.with_check is null or p.w in (select f from own_row)))::text,
         case when (select count(*) from pol p where p.cmd = 'UPDATE') = 1
                   and exists (select 1 from pol p where p.cmd = 'UPDATE' and p.permissive = 'PERMISSIVE'
                                 and p.q in (select f from own_row)
                                 and (p.with_check is null or p.w in (select f from own_row)))
              then 'as expected (a player updates their own row only, any column)'
              else 'STOP: expected exactly one permissive UPDATE policy using auth.uid() = id' end

  union all
  select 5, 6, 'rls', 'DELETE policies (count)',
         (select count(*) from pol p where p.cmd = 'DELETE')::text,
         'INFO: expected 0 (part 1 changes nothing here either way)'

  union all
  -- ==== grants ===================================================================
  select 6, 1, 'grants', 'profiles table-level privileges: authenticated / anon / PUBLIC / service_role',
         (select coalesce(nullif(p.auth_has, ''), 'none') || ' / ' || coalesce(nullif(p.anon_has, ''), 'none') || ' / '
                 || coalesce(nullif(p.public_has, ''), 'none') || ' / ' || coalesce(nullif(p.service_has, ''), 'none') from priv p),
         case when (select p.auth_has = 'INSERT, SELECT, UPDATE' and p.anon_has = 'SELECT' and p.public_has = '' from priv p)
              then 'as expected in both states (slice-e-grants T1; service_role is INFO; part 1 grants nothing)'
              else 'STOP: expected authenticated INSERT, SELECT, UPDATE; anon SELECT; PUBLIC none' end

  union all
  select 6, 2, 'grants', 'column-level grants on profiles columns',
         coalesce((select p.col_acls from priv p), '(none)'),
         case when (select p.col_acls from priv p) is null
              then 'as expected: TABLE-LEVEL grants only, so the new column needs no grant of its own (part 1 adds none)'
              else 'STOP: per-column grants exist; part 1 was written for table-level grants only -- paste this back' end

  union all
  select 6, 3, 'grants', 'functions authenticated may execute in public (distinct names)',
         (select count(*) from client_fns)::text,
         case when (select count(*) from client_fns) = 61
              then 'as expected: 61 in both states (part 1 adds no function)'
              else 'STOP: expected 61 (since moderation M7; slice-e-grants-verification.sql X1 lists them)' end

  union all
  -- ==== data =====================================================================
  select 7, 1, 'data', 'profiles (count)',
         (select count(*) from public.profiles)::text,
         'INFO'

  union all
  select 7, 10 + row_number() over (order by x.choice nulls first)::int, 'data',
         'wings_choice ' || coalesce(x.choice, 'null (Automatic)'),
         x.n::text,
         'INFO: after part 1 (all null right after it)'
  from (
    select (to_jsonb(pr) ->> 'wings_choice') as choice, count(*) as n
    from public.profiles pr
    where exists (select 1 from col)
    group by 1
  ) x

  union all
  select 7, 900, 'data', 'profiles in the supabase_realtime publication',
         exists (select 1 from pg_publication_tables pt
                 where pt.pubname = 'supabase_realtime' and pt.schemaname = 'public' and pt.tablename = 'profiles')::text,
         'INFO: if true, the new column is published with the rest (every signed-in player reads it anyway)'
) z
order by z.s, z.o;
