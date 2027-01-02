begin;
select plan(19);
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
select as_x('b11'); select public.panel_set_phone_key(k('01')); reset role;
select as_x('b12'); select public.panel_bridge_set_key(k('02')); reset role;
create function snd(n int, knd text) returns text language sql as $$ select try_exec(format($q$select public.panel_send((select epoch from public.panel_state()),%s,bytes(1073),%L)$q$, n, knd)) $$;
create function putn(n int, len int) returns text language sql as $$ select try_exec(format($q$select public.panel_bridge_put((select epoch from public.panel_bridge_state()),%s,bytes(%s))$q$, n, len)) $$;
grant execute on function snd(int,text), putn(int,int) to authenticated;
select as_x('b11'); select is((select count(*)::int from generate_series(1,30) g where snd(g,'send') = 'ok:1'), 30, '30 sends in an hour pass'); select is(snd(31,'send'), 'err:RLMT1', 'the 31st send is refused'); select is(snd(32,'read'), 'ok:1', 'a read still passes when sends are used up'); reset role;
delete from app_private.panel_calls;
select as_x('b11'); select is((select count(*)::int from generate_series(100,119) g where snd(g,'send') = 'ok:1'), 20, 'fifty sends may wait'); select is(snd(120,'send'), 'err:RLMT1', 'the 51st waiting send is refused'); select is(snd(121,'read'), 'ok:1', 'waiting sends do not stop a read'); reset role;
delete from app_private.panel_items; delete from app_private.panel_calls;
insert into app_private.panel_calls(person_uid, kind) select u('b11'), 'read' from generate_series(1,299);
select as_x('b11'); select is(snd(200,'read'), 'ok:1', 'the 300th read passes'); select is(snd(201,'read'), 'err:RLMT1', 'the 301st read is refused'); reset role;
insert into app_private.panel_calls(person_uid, kind) select u('b11'), 'put' from generate_series(1,718);
select as_x('b12'); select is(putn(1,65586), 'err:22023', 'a computer line one byte too long is refused'); select is(putn(1,66609), 'err:22023', 'a computer line one step too long is refused'); select is(putn(1,65585), 'ok:1', 'the largest computer line passes'); select is(putn(2,1073), 'ok:1', 'the 720th put passes'); select is(putn(3,1073), 'err:RLMT1', 'the 721st put is refused'); reset role;
select as_x('b11'); select is(try_exec($q$select public.panel_got((select array_agg(g::bigint) from generate_series(1,201) g))$q$), 'err:22023', '201 ids at once are refused'); select is(try_exec($q$select public.panel_got((select array_agg(g::bigint) from generate_series(1,200) g))$q$), 'ok:1', '200 ids at once pass'); reset role;
delete from app_private.panel_calls;
select as_x('b11'); select is(try_exec($q$select public.panel_set_phone_key(k('06'))$q$), 'ok:1', 'second new phone key today'); select is(try_exec($q$select public.panel_set_phone_key(k('07'))$q$), 'ok:1', 'third new phone key today'); reset role;
select as_x('b11'); select is(try_exec($q$select public.panel_set_phone_key(k('08'))$q$), 'ok:1', 'the third key change since the count was cleared'); select is(try_exec($q$select public.panel_set_phone_key(k('09'))$q$), 'err:RLMT1', 'a fourth new phone key in a day is refused'); reset role;

select * from finish();
rollback;
