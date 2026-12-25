begin;
select plan(30);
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
create function hear(t text) returns boolean language plpgsql security invoker as $$ begin perform set_config('realtime.topic', t, true); return exists (select 1 from realtime.messages m where m.extension = 'broadcast' and m.event = 'fixture'); end $$;
grant execute on function hear(text) to authenticated, anon;
select as_b1();
select is((select count(*)::int from generate_series(1,50) g where putn(g,1073) = 'ok:1'), 50, 'fifty computer lines may wait');
select is(putn(51,1073), 'err:RLMT1', 'the 51st is refused');
reset role;

select as_p1();
select is(try_exec($q$select public.panel_got(array[iid(u('b11'),'down')])$q$), 'ok:1', 'the phone takes one');
reset role;

select as_b1();
select is(putn(52,1073), 'ok:1', 'one place is free again');
select is(putn(52,1073), 'err:22023', 'a repeated seq is refused');
reset role;

select is((select count(*)::int from app_private.panel_items where person_uid = u('b11') and dir = 'down' and seq = 52), 1, 'the line is stored once');

delete from app_private.panel_calls;
select as_p1();
select is((select count(*)::int from generate_series(1,50) g where snd(g,'read') = 'ok:1'), 50, 'fifty waiting reads may wait');
select is(snd(51,'read'), 'err:RLMT1', 'the 51st waiting read is refused');
select is(snd(52,'send'), 'ok:1', 'waiting reads do not stop a send');
reset role;

create temp table gone as select iid(u('b11'),'up') as id;
grant select on gone to authenticated;

select as_b1();
select is((select public.panel_bridge_ack(array[(select id from gone)])), 1, 'the computer acks a real row');
select is((select public.panel_bridge_ack(array[(select id from gone)])), 0, 'a repeated ack takes nothing');
reset role;

INSERT INTO realtime.messages (topic, extension, payload, event, private)
VALUES ('panel:' || u('b11'), 'broadcast', '{}'::jsonb, 'fixture', true),
       ('panel:' || u('b21'), 'broadcast', '{}'::jsonb, 'fixture', true);

select as_p1(); select is(hear('panel:' || u('b11')), true, 'as_p1 hears its own channel'); reset role;
select as_p2(); select is(hear('panel:' || u('b21')), true, 'as_p2 hears its own channel'); reset role;
select as_b1(); select is(hear('panel:' || u('b11')), false, 'as_b1 does not hear b11 channel'); reset role;
select as_b1(); select is(hear('panel:' || u('b21')), false, 'as_b1 does not hear b21 channel'); reset role;
select as_b1(); select is(hear('panel:' || u('b12')), false, 'as_b1 does not hear b12 channel'); reset role;
select as_b2(); select is(hear('panel:' || u('b21')), false, 'as_b2 does not hear b21 channel'); reset role;
select as_b2(); select is(hear('panel:' || u('b11')), false, 'as_b2 does not hear b11 channel'); reset role;
select as_b2(); select is(hear('panel:' || u('b22')), false, 'as_b2 does not hear b22 channel'); reset role;
delete from realtime.messages where event = 'fixture';

delete from app_private.storage_removal_queue;
insert into app_private.storage_removal_queue(bucket,path) values ('panel-files','qa/1'), ('panel-pictures','qa/2'), ('qa-unknown','qa/3');
select as_p1(); select is(try_exec($q$select * from public.sweeper_claim(10)$q$), 'err:42501', 'the person cannot claim'); reset role;
select as_b1(); select is(try_exec($q$select * from public.sweeper_claim(10)$q$), 'err:42501', 'the computer cannot claim'); reset role;
set local role service_role; select is((select string_agg(path, ',' order by path) from public.sweeper_claim(10)), 'qa/1,qa/2', 'the sweeper takes both panel buckets and nothing else'); reset role;
select is((select attempts from app_private.storage_removal_queue where path = 'qa/3'), 0, 'the unknown bucket is left alone');
delete from auth.users where id = u('b11');
select as_b1();
select is(try_exec($q$select * from public.panel_bridge_state()$q$), 'err:42501', 'a computer whose person is deleted cannot read the state');
select is(try_exec($q$select public.panel_bridge_set_key(k('05'))$q$), 'err:42501', 'a computer whose person is deleted cannot read the state');
select is(try_exec($q$select public.panel_bridge_put(1,900,bytes(1073))$q$), 'err:42501', 'a computer whose person is deleted cannot read the state');
select is(try_exec($q$select * from public.panel_bridge_take(0)$q$), 'err:42501', 'a computer whose person is deleted cannot read the state');
select is(try_exec($q$select public.panel_bridge_ack(array[1::bigint])$q$), 'err:42501', 'a computer whose person is deleted cannot read the state');
select is(try_exec($q$select public.panel_bridge_notify()$q$), 'err:42501', 'a computer whose person is deleted cannot read the state');
select is(try_exec(format('insert into storage.objects(bucket_id,name,owner_id,metadata) values (%L,%L,(select auth.uid())::text,%L::jsonb)', 'panel-files', u('b11')::text || '/' || repeat('a',32), '{"size":3,"mimetype":"application/octet-stream"}')), 'err:42501', 'no upload after the person is gone');
reset role;
select * from finish();
rollback;
