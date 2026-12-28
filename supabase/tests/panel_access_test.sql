begin;
select plan(133);
create or replace function test_as(uid uuid, sid text) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated', 'email', (select email from auth.users where id = uid), 'session_id', sid)::text, true);
  execute 'set local role authenticated';
end $$;
create or replace function try_exec(stmt text) returns text language plpgsql security invoker as $$
declare n bigint;
begin execute stmt; get diagnostics n = row_count; return 'ok:' || n;
exception when others then return 'err:' || sqlstate; end $$;
create or replace function bytes(n int) returns bytea language sql immutable as $$ select decode(repeat('ab', n), 'hex') $$;
create or replace function k(c text) returns bytea language sql immutable as $$ select decode(repeat(c, 32), 'hex') $$;
create or replace function ep(p uuid) returns int language sql security definer as $$ select epoch from app_private.panel_keys where person_uid = p $$;
create or replace function iid(p uuid, d text) returns bigint language sql security definer as $$ select max(id) from app_private.panel_items where person_uid = p and dir = d $$;
create or replace function u(x text) returns uuid language sql immutable as $$ select ('00000000-0000-0000-0000-000000000' || x)::uuid $$;
insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data)
 select u(x), x || '@mail.test', now(), json_build_object('full_name', x)::jsonb from unnest(array['b01','b02','b11','b12','b21','b22','b31']) x;
insert into app_private.allowlist(email) select x || '@mail.test' from unnest(array['b01','b02','b11','b12','b21','b22','b31']) x;
insert into app_private.owners(user_id) values (u('b01'));
insert into app_private.admin_view_bridge(user_id) values (u('b02'));
insert into auth.sessions (id,user_id,created_at,updated_at)
 select ('a1000000-0000-0000-0000-000000000' || x)::uuid, u(x), now(), now() from unnest(array['b01','b02','b11','b12','b21','b22','b31']) x;
create function as_x(x text) returns void language sql as $$ select test_as(u(x), 'a1000000-0000-0000-0000-000000000' || x) $$;
create function as_own() returns void language sql as $$ select as_x('b01') $$;
create function as_obr() returns void language sql as $$ select as_x('b02') $$;
create function as_p1() returns void language sql as $$ select as_x('b11') $$;
create function as_b1() returns void language sql as $$ select as_x('b12') $$;
create function as_p2() returns void language sql as $$ select as_x('b21') $$;
create function as_b2() returns void language sql as $$ select as_x('b22') $$;
create function as_str() returns void language sql as $$ select as_x('b31') $$;
grant execute on function test_as(uuid,text), try_exec(text), bytes(int), k(text), ep(uuid), iid(uuid,text), u(text), as_x(text), as_own(), as_obr(), as_p1(), as_b1(), as_p2(), as_b2(), as_str() to authenticated, anon;
select as_own(); select public.activate_session(); reset role;
select as_obr(); select public.activate_session(); reset role;
select as_p1(); select public.activate_session(); reset role;
select as_b1(); select public.activate_session(); reset role;
select as_p2(); select public.activate_session(); reset role;
select as_b2(); select public.activate_session(); reset role;
select as_str(); select public.activate_session(); reset role;
insert into app_private.panel_people(bridge_uid, person_uid) values (u('b12'), u('b11')), (u('b22'), u('b21'));
insert into app_private.person_rights(user_id, right_name) values (u('b11'),'panel'), (u('b21'),'panel'), (u('b31'),'reports');
-- Users, allowlist rows and sessions for: b41, b42, b51, b52, b61, b71, b72
insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data)
select u(x), x || '@mail.test', now(), json_build_object('full_name', x)::jsonb
from unnest(array['b41','b42','b51','b52','b61','b71','b72']) x;

insert into app_private.allowlist(email)
select x || '@mail.test'
from unnest(array['b41','b42','b51','b52','b61','b71','b72']) x;

insert into auth.sessions (id,user_id,created_at,updated_at)
select ('a1000000-0000-0000-0000-000000000' || x)::uuid, u(x), now(), now()
from unnest(array['b41','b42','b51','b52','b61','b71','b72']) x;

-- Signed‑in activation
select as_x('b41'); select public.activate_session(); reset role;
select as_x('b42'); select public.activate_session(); reset role;
select as_x('b51'); select public.activate_session(); reset role;
select as_x('b52'); select public.activate_session(); reset role;
select as_x('b61'); select public.activate_session(); reset role;
select as_x('b71'); select public.activate_session(); reset role;
select as_x('b72'); select public.activate_session(); reset role;

-- Panel people
insert into app_private.panel_people(bridge_uid, person_uid)
values (u('b42'),u('b41')),
       (u('b52'),u('b51')),
       (u('b72'),u('b71'));

-- Person rights
insert into app_private.person_rights(user_id, right_name)
values (u('b41'),'panel'),
       (u('b51'),'panel'),
       (u('b71'),'panel');

-- Panel set phone key and bridge set key
-- (b41,b42)
select as_x('b41'); select public.panel_set_phone_key(k('01')); reset role;
select as_x('b42'); select public.panel_bridge_set_key(k('02')); reset role;

-- (b51,b52)
select as_x('b51'); select public.panel_set_phone_key(k('01')); reset role;
select as_x('b52'); select public.panel_bridge_set_key(k('02')); reset role;

-- (b71,b72)
select as_x('b71'); select public.panel_set_phone_key(k('01')); reset role;
select as_x('b72'); select public.panel_bridge_set_key(k('02')); reset role;

-- REMOVED actor b41
reset role;
delete from app_private.person_rights
where user_id = u('b41') and right_name = 'panel';

-- NOT INVITED actor b51
delete from app_private.allowlist
where email = 'b51@mail.test';
-- The database refuses this grant (PNLG1), so it goes past the check with triggers off: this actor must hold a right without an invite.
set local session_replication_role = replica;
insert into app_private.person_rights(user_id, right_name)
values (u('b51'),'panel');
set local session_replication_role = origin;

-- REPLACED SESSION actor b71
insert into auth.sessions (id,user_id,created_at,updated_at)
values ('a2000000-0000-0000-0000-000000000b71', u('b71'), now() + interval '1 minute', now() + interval '1 minute');
select test_as(u('b71'), 'a2000000-0000-0000-0000-000000000b71');
select public.activate_session(); reset role;

create table calls(kind text, stmt text);

insert into calls(kind, stmt) values
  ('phone', $q$select * from public.panel_set_phone_key(decode(repeat('33',32),'hex'))$q$),
  ('phone', $q$select * from public.panel_fetch(0)$q$),
  ('phone', $q$select * from public.panel_got(array[1]::bigint[])$q$),
  ('phone', $q$select * from public.panel_send(1,1,decode(repeat('ab',1073),'hex'),'send')$q$),
  ('comp', $q$select * from public.panel_bridge_state()$q$),
  ('comp', $q$select * from public.panel_bridge_set_key(decode(repeat('44',32),'hex'))$q$),
  ('comp', $q$select * from public.panel_bridge_put(1,1,decode(repeat('ab',100),'hex'))$q$),
  ('comp', $q$select * from public.panel_bridge_take(0)$q$),
  ('comp', $q$select * from public.panel_bridge_ack(array[1]::bigint[])$q$),
  ('comp', $q$select * from public.panel_bridge_notify()$q$),
  ('svc', $q$select * from public.panel_note_targets(1)$q$);

-- 2. Grant select on calls to authenticated, anon
grant select on calls to authenticated, anon;
-- supabase/tests/drafts_access.sql

-- PART A
select as_x('b31');
select is(try_exec(stmt), 'err:42501', 'b31 ' || stmt) from calls;
reset role;

select as_x('b61');
select is(try_exec(stmt), 'err:42501', 'b61 ' || stmt) from calls;
reset role;

select as_x('b41');
select is(try_exec(stmt), 'err:42501', 'b41 ' || stmt) from calls;
reset role;

select as_x('b42');
select is(try_exec(stmt), 'err:42501', 'b42 ' || stmt) from calls;
reset role;

select as_x('b51');
select is(try_exec(stmt), 'err:42501', 'b51 ' || stmt) from calls;
reset role;

select as_x('b52');
select is(try_exec(stmt), 'err:42501', 'b52 ' || stmt) from calls;
reset role;

select as_x('b71');
select is(try_exec(stmt), 'err:42501', 'b71 ' || stmt) from calls;
reset role;

select as_x('b01');
select is(try_exec(stmt), 'err:42501', 'b01 ' || stmt) from calls;
reset role;

select as_x('b02');
select is(try_exec(stmt), 'err:42501', 'b02 ' || stmt) from calls;
reset role;

-- PART B
select as_x('b31');
select is(try_exec('select * from public.panel_state()'), 'ok:0', 'b31 has no panel state');
reset role;

select as_x('b61');
select is(try_exec('select * from public.panel_state()'), 'ok:0', 'b61 has no panel state');
reset role;

select as_x('b41');
select is(try_exec('select * from public.panel_state()'), 'ok:0', 'b41 has no panel state');
reset role;

select as_x('b51');
select is(try_exec('select * from public.panel_state()'), 'ok:0', 'b51 has no panel state');
reset role;

select as_x('b71');
select is(try_exec('select * from public.panel_state()'), 'ok:0', 'b71 has no panel state');
reset role;

select as_x('b01');
select is(try_exec('select * from public.panel_state()'), 'ok:0', 'b01 has no panel state');
reset role;

select as_x('b02');
select is(try_exec('select * from public.panel_state()'), 'ok:0', 'b02 has no panel state');
reset role;

-- PART C
select as_x('b11');
select is(try_exec(stmt), 'err:42501', 'person b11 ' || stmt) from calls where kind in ('comp','svc');
reset role;

select as_x('b12');
select is(try_exec(stmt), 'err:42501', 'computer b12 ' || stmt) from calls where kind in ('phone','svc');
reset role;

set local role anon;
select is(try_exec(stmt), 'err:42501', 'anon ' || stmt) from calls;
reset role;

-- PART D (controls)
select as_x('b11');
select is(try_exec('select * from public.panel_state()'), 'ok:1', 'control: the person has a state');
select ok(try_exec(stmt) like 'ok:%', 'control ' || stmt) from calls where stmt like '%panel_fetch%';
reset role;

select as_x('b12');
select ok(try_exec(stmt) like 'ok:%', 'control ' || stmt) from calls where stmt like '%bridge_state%' or stmt like '%bridge_take%';
reset role;
select * from finish();
rollback;
