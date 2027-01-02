begin;
select plan(23);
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
-- supabase/tests/drafts_iso.sql

-- setup
select as_x('b11'); select public.panel_set_phone_key(k('01')); reset role;
select as_x('b12'); select public.panel_bridge_set_key(k('02')); reset role;
select as_x('b21'); select public.panel_set_phone_key(k('03')); reset role;
select as_x('b22'); select public.panel_bridge_set_key(k('04')); reset role;

-- b11 send
select as_x('b11'); select public.panel_send((select epoch from public.panel_state()),1,bytes(1073),'send'); reset role;

-- b12 bridge put
select as_x('b12'); select public.panel_bridge_put((select epoch from public.panel_bridge_state()),1,bytes(1073)); reset role;

-- assertions
select as_x('b21'); select is(try_exec('select * from public.panel_fetch(0)'),'ok:0','b21 fetches nothing of b11'); reset role;
select as_x('b21'); select is((select public.panel_got(array[iid(u('b11'),'down')])),0,'b21 cannot confirm b11 rows'); reset role;
select as_x('b22'); select is(try_exec('select * from public.panel_bridge_take(0)'),'ok:0','b22 takes nothing of b11'); reset role;
select as_x('b22'); select is((select public.panel_bridge_ack(array[iid(u('b11'),'up')])),0,'b22 cannot ack b11 rows'); reset role;
select as_x('b21'); select is((select computer_pub from public.panel_state()), k('04'), 'b21 sees its own computer key'); reset role;
select as_x('b22'); select is((select person_uid from public.panel_bridge_state()), u('b21'), 'b22 is tied to b21'); reset role;
select as_x('b12'); select is((select phone_pub from public.panel_bridge_state()), k('01'), 'b12 sees b11 key'); reset role;

-- b21 set new phone key
select as_x('b21'); select public.panel_set_phone_key(k('05')); reset role;

-- without switching user
select is((select count(*)::int from app_private.panel_items where person_uid = u('b11')), 2, 'a new key of b21 leaves b11 rows');
select is((select phone_pub from app_private.panel_keys where person_uid = u('b11')), k('01'), 'b11 key unchanged');

-- control fetches
select as_x('b11'); select is(try_exec('select * from public.panel_fetch(0)'),'ok:1','control: b11 fetches its row'); reset role;
select as_x('b12'); select is(try_exec('select * from public.panel_bridge_take(0)'),'ok:1','control: b12 takes its row'); reset role;

-- table access checks for each user
-- b11
select as_x('b11'); select is(try_exec('select * from app_private.panel_items'),'err:42501','b11 no direct panel_items'); reset role;
select as_x('b11'); select is(try_exec('select * from app_private.panel_keys'),'err:42501','b11 no direct panel_keys'); reset role;
select as_x('b11'); select is(try_exec('select * from app_private.panel_people'),'err:42501','b11 no direct panel_people'); reset role;
select as_x('b11'); select is(try_exec('select * from app_private.person_rights'),'err:42501','b11 no direct person_rights'); reset role;
-- b12
select as_x('b12'); select is(try_exec('select * from app_private.panel_items'),'err:42501','b12 no direct panel_items'); reset role;
select as_x('b12'); select is(try_exec('select * from app_private.panel_keys'),'err:42501','b12 no direct panel_keys'); reset role;
select as_x('b12'); select is(try_exec('select * from app_private.panel_people'),'err:42501','b12 no direct panel_people'); reset role;
select as_x('b12'); select is(try_exec('select * from app_private.person_rights'),'err:42501','b12 no direct person_rights'); reset role;
-- b21
select as_x('b21'); select is(try_exec('select * from app_private.panel_items'),'err:42501','b21 no direct panel_items'); reset role;
select as_x('b21'); select is(try_exec('select * from app_private.panel_keys'),'err:42501','b21 no direct panel_keys'); reset role;
select as_x('b21'); select is(try_exec('select * from app_private.panel_people'),'err:42501','b21 no direct panel_people'); reset role;
select as_x('b21'); select is(try_exec('select * from app_private.person_rights'),'err:42501','b21 no direct person_rights'); reset role;
select * from finish();
rollback;
