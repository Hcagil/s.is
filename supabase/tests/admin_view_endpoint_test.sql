begin;
select plan(40);

create or replace function test_as(uid uuid, sid text) returns void language plpgsql as $$
begin
  execute 'reset role';
  perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated', 'email', (select email from auth.users where id = uid), 'session_id', sid)::text, true);
  execute 'set local role authenticated';
end $$;
create or replace function try_exec(stmt text) returns text language plpgsql security invoker as $$
declare n bigint;
begin execute stmt; get diagnostics n = row_count; return 'ok:' || n;
exception when others then return 'err:' || sqlstate; end $$;
create or replace function bytes(n int) returns bytea language sql immutable as $$ select decode(repeat('ab', n), 'hex') $$;
create or replace function k(c text) returns bytea language sql immutable as $$ select decode(repeat(c, 32), 'hex') $$;
grant execute on function try_exec(text), bytes(int), k(text) to authenticated, anon;

-- existing users
insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data) values
 ('00000000-0000-0000-0000-0000000a1001','own@mail.test',now(),'{"full_name":"Own"}'),
 ('00000000-0000-0000-0000-0000000a1003','brg@mail.test',now(),'{"full_name":"Brg"}'),
 ('00000000-0000-0000-0000-0000000a1002','oth@mail.test',now(),'{"full_name":"Oth"}');

insert into app_private.allowlist(email) values ('own@mail.test'),('brg@mail.test'),('oth@mail.test');
insert into app_private.owners(user_id) values ('00000000-0000-0000-0000-0000000a1001');
insert into app_private.admin_view_bridge(user_id) values ('00000000-0000-0000-0000-0000000a1003');

-- sessions
insert into auth.sessions (id,user_id,created_at,updated_at) values
 ('a1000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-0000000a1001', now(), now()),
 ('a1000000-0000-0000-0000-000000000004','00000000-0000-0000-0000-0000000a1003', now(), now()),
 ('a1000000-0000-0000-0000-000000000009','00000000-0000-0000-0000-0000000a1001', now(), now()), -- idle
 ('a1000000-0000-0000-0000-000000000003','00000000-0000-0000-0000-0000000a1002', now(), now()); -- oth

select test_as('00000000-0000-0000-0000-0000000a1001','a1000000-0000-0000-0000-000000000002'); select public.activate_session(); reset role;
select test_as('00000000-0000-0000-0000-0000000a1003','a1000000-0000-0000-0000-000000000004'); select public.activate_session(); reset role;
select test_as('00000000-0000-0000-0000-0000000a1002','a1000000-0000-0000-0000-000000000003'); select public.activate_session(); reset role;

create function as_own() returns void language sql as $$ select test_as('00000000-0000-0000-0000-0000000a1001','a1000000-0000-0000-0000-000000000002') $$;
create function as_brg() returns void language sql as $$ select test_as('00000000-0000-0000-0000-0000000a1003','a1000000-0000-0000-0000-000000000004') $$;
create function as_oth() returns void language sql as $$ select test_as('00000000-0000-0000-0000-0000000a1002','a1000000-0000-0000-0000-000000000003') $$;
create function as_own_idle() returns void language sql as $$ select test_as('00000000-0000-0000-0000-0000000a1001','a1000000-0000-0000-0000-000000000009') $$;
create function as_anon() returns void language plpgsql as $$ begin execute 'set local role anon'; end $$;

grant execute on function as_own(), as_brg(), as_oth(), as_own_idle() to authenticated;
grant execute on function as_anon() to anon;

-- SETUP
reset role;
select as_brg();
select public.admin_view_bridge_set_key(k('cc'));
reset role;

-- Step A
reset role;
create temp table e0 as select epoch from app_private.admin_view_keys;
grant select on e0 to authenticated;
select as_brg();
select alike(try_exec('select public.admin_view_bridge_set_endpoint(' || (select epoch from e0) || ', 50, bytes(1073))'), 'err:%', 'refused while the phone key is missing');
reset role;

select as_own();
select public.admin_view_set_phone_key(k('11'));
reset role;

-- Assertions

-- B
reset role;
select as_anon();
select is(try_exec('select public.admin_view_bridge_set_endpoint(1,100,bytes(1073))'), 'err:42501', 'anon cannot write');
select is(try_exec('select * from public.admin_view_endpoint()'), 'err:42501', 'anon cannot read');
reset role;

-- C
reset role;
select as_own();
select is(try_exec('select public.admin_view_bridge_set_endpoint(1,100,bytes(1073))'), 'err:42501', 'own cannot write');
select as_oth();
select is(try_exec('select public.admin_view_bridge_set_endpoint(1,100,bytes(1073))'), 'err:42501', 'oth cannot write');
reset role;

-- D
reset role;
select as_brg();
select is(try_exec('select public.admin_view_bridge_set_endpoint(1,100,bytes(1073))'), 'ok:1', 'bridge writes endpoint seq 100');
select as_own();
select is(try_exec('select * from public.admin_view_endpoint()'), 'ok:1', 'own reads endpoint');
select is((select epoch from public.admin_view_endpoint()), 1, 'epoch 1');
select is((select seq from public.admin_view_endpoint()), 100::bigint, 'seq 100');
select is((select body from public.admin_view_endpoint()), bytes(1073), 'body 1073 bytes');

-- E
reset role;
select as_oth();
select is(try_exec('select * from public.admin_view_endpoint()'), 'ok:0', 'oth reads nothing');
select as_own_idle();
select isnt(try_exec('select * from public.admin_view_endpoint()'), 'ok:1', 'own_idle reads nothing');
select as_brg();
select isnt(try_exec('select * from public.admin_view_endpoint()'), 'ok:1', 'bridge reads nothing');

-- F
reset role;
select as_brg();
select alike(try_exec('select public.admin_view_bridge_set_endpoint(1,100,bytes(1073))'), 'err:%', 'equal seq refused');
select alike(try_exec('select public.admin_view_bridge_set_endpoint(1,99,bytes(1073))'), 'err:%', 'lower seq refused');
select alike(try_exec('select public.admin_view_bridge_set_endpoint(2,101,bytes(1073))'), 'err:%', 'wrong epoch refused');
select alike(try_exec('select public.admin_view_bridge_set_endpoint(1,101,bytes(1072))'), 'err:%', 'short body refused');
select alike(try_exec('select public.admin_view_bridge_set_endpoint(1,101,bytes(1074))'), 'err:%', 'long body refused');
select as_own();
select is((select seq from public.admin_view_endpoint()), 100::bigint, 'refused writes left seq 100');

-- G
reset role;
select as_brg();
select is(try_exec('select public.admin_view_bridge_set_endpoint(1,101,bytes(1073))'), 'ok:1', 'bridge writes higher seq');
select as_own();
select is((select seq from public.admin_view_endpoint()), 101::bigint, 'seq updated to 101');

-- H
reset role;
select as_brg();
select is(try_exec('select public.admin_view_bridge_set_endpoint(1,102,null)'), 'ok:1', 'bridge clears endpoint');
select as_own();
select is(try_exec('select * from public.admin_view_endpoint()'), 'ok:0', 'own sees no endpoint');

-- I
reset role;
select as_brg();
select is(try_exec('select public.admin_view_bridge_set_endpoint(1,103,bytes(1073))'), 'ok:1', 'bridge writes older epoch endpoint');
select is(try_exec('select public.admin_view_bridge_set_key(k(''dd''))'), 'ok:1', 'bridge sets new key, epoch 2');
select as_own();
select is(try_exec('select * from public.admin_view_endpoint()'), 'ok:0', 'own sees no endpoint from older epoch');

-- J
reset role;
select as_brg();
select is(try_exec('select public.admin_view_bridge_set_endpoint(2,5,bytes(1073))'), 'ok:1', 'bridge writes new epoch endpoint');
select as_own();
select is((select epoch from public.admin_view_endpoint()), 2, 'own sees new epoch 2');
select is((select seq from public.admin_view_endpoint()), 5::bigint, 'own sees seq 5');

reset role;
-- K
select as_brg();
select is(try_exec('select public.admin_view_bridge_set_endpoint(2,5,bytes(1073))'), 'err:22023', 'same epoch equal seq refused 22023');
select is(try_exec('select public.admin_view_bridge_set_endpoint(2,4,bytes(1073))'), 'err:22023', 'same epoch lower seq refused 22023');
select is(try_exec('select public.admin_view_bridge_set_key(k(''ee''))'), 'ok:1', 'bridge sets new key, epoch 3');
select alike(try_exec('select public.admin_view_bridge_set_endpoint(3,0,bytes(1073))'), 'err:%', 'seq 0 refused in a new epoch');
select is(try_exec('select public.admin_view_bridge_set_endpoint(3,1,bytes(1073))'), 'ok:1', 'seq 1 accepted in a new epoch');
select as_own();
select is((select seq from public.admin_view_endpoint()), 1::bigint, 'own sees seq 1 in epoch 3');

select as_brg();
select alike(try_exec('select public.admin_view_bridge_set_endpoint(null,2,bytes(1073))'), 'err:%', 'null epoch refused');
select is(try_exec('select public.admin_view_bridge_set_endpoint(3,2,bytes(1073))'), 'ok:1', 'same call with epoch 3 is accepted (control)');
select as_own();
select is((select seq from public.admin_view_endpoint()), 2::bigint, 'only the epoch 3 write landed, seq 2');
select is(try_exec('select * from public.admin_view_endpoint()'), 'ok:1', 'own reads the endpoint before removal (control)');
reset role;
delete from app_private.allowlist where email = 'own@mail.test';
select as_own();
select is(try_exec('select * from public.admin_view_endpoint()'), 'ok:0', 'owner off the allowlist reads nothing with an active session');
reset role;
select * from finish(); rollback;
