begin;
select plan(33);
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
-- supabase/tests/drafts_owner.sql

create table ocalls(stmt text);

insert into ocalls(stmt) values
($q$select * from public.admin_view_state()$q$),
($q$select * from public.admin_view_set_phone_key(decode(repeat('01',32),'hex'))$q$),
($q$select * from public.admin_view_fetch(0)$q$),
($q$select * from public.admin_view_send(1,1,decode(repeat('ab',1073),'hex'),'send')$q$),
($q$select * from public.admin_view_endpoint()$q$),
($q$select * from public.admin_view_bridge_state()$q$),
($q$select * from public.admin_view_bridge_set_key(decode(repeat('02',32),'hex'))$q$),
($q$select * from public.admin_view_bridge_put(1,1,decode(repeat('ab',1073),'hex'))$q$),
($q$select * from public.admin_view_bridge_take(0)$q$),
($q$select * from public.admin_view_bridge_ack(array[1]::bigint[])$q$),
($q$select * from public.admin_view_bridge_notify('card',1,1,decode(repeat('ab',1073),'hex'))$q$),
($q$select * from public.admin_view_bridge_set_endpoint(1,1,decode(repeat('ab',1073),'hex'))$q$),
($q$select * from public.admin_answer('00000000-0000-0000-0000-000000000001', true)$q$),
($q$select * from public.admin_note_targets(1)$q$),
($q$select * from public.admin_job_claim('00000000-0000-0000-0000-000000000001',1)$q$);

grant select on ocalls to authenticated;
delete from ocalls where stmt in ('select * from public.admin_view_state()', 'select * from public.admin_view_endpoint()');
select as_x('b01'); select public.admin_view_set_phone_key(decode(repeat('0a',32),'hex')); reset role;
select as_x('b02'); select public.admin_view_bridge_set_key(decode(repeat('0b',32),'hex')); select public.admin_view_bridge_set_endpoint((select epoch from public.admin_view_bridge_state()),1,decode(repeat('ab',1073),'hex')); reset role;
select as_x('b01'); select is(try_exec('select * from public.admin_view_state()'), 'ok:1', 'control: the owner has a state'); select is(try_exec('select * from public.admin_view_endpoint()'), 'ok:1', 'control: the owner has an address'); reset role;
select as_x('b11'); select is(try_exec('select * from public.admin_view_state()'), 'ok:0', 'b11 sees no owner state'); select is(try_exec('select * from public.admin_view_endpoint()'), 'ok:0', 'b11 sees no owner address'); reset role;
select as_x('b12'); select is(try_exec('select * from public.admin_view_state()'), 'ok:0', 'b12 sees no owner state'); select is(try_exec('select * from public.admin_view_endpoint()'), 'ok:0', 'b12 sees no owner address'); reset role;

-- Test for b11
select as_x('b11');
select is(try_exec(stmt), 'err:42501', 'b11 ' || stmt) from ocalls;
reset role;

-- Test for b12
select as_x('b12');
select is(try_exec(stmt), 'err:42501', 'b12 ' || stmt) from ocalls;
reset role;

-- Control: owner can execute
select as_x('b01');
select ok(try_exec($q$select * from public.admin_view_set_phone_key(decode(repeat('01',32),'hex'))$q$) like 'ok:%', 'control: the owner can');
reset role;
select * from finish();
rollback;
