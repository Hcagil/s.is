begin;
select plan(20);

-- helpers from the template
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
grant execute on function try_exec(text), bytes(int), k(text) to authenticated, anon;

-- users
insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data) values
 ('00000000-0000-0000-0000-0000000a1001','own@mail.test',now(),'{"full_name":"Own"}'),
 ('00000000-0000-0000-0000-0000000a1003','brg@mail.test',now(),'{"full_name":"Brg"}'),
 ('00000000-0000-0000-0000-0000000a1005','oth@mail.test',now(),'{"full_name":"Oth"}');

-- allowlist
insert into app_private.allowlist(email) values ('own@mail.test'),('brg@mail.test'),('oth@mail.test');

-- owners and bridge
insert into app_private.owners(user_id) values ('00000000-0000-0000-0000-0000000a1001');
insert into app_private.admin_view_bridge(user_id) values ('00000000-0000-0000-0000-0000000a1003');

-- sessions
insert into auth.sessions (id,user_id,created_at,updated_at) values
 ('a1000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-0000000a1001', now(), now()),
 ('a1000000-0000-0000-0000-000000000004','00000000-0000-0000-0000-0000000a1003', now(), now()),
 ('a1000000-0000-0000-0000-000000000006','00000000-0000-0000-0000-0000000a1005', now(), now());

-- activate sessions
select test_as('00000000-0000-0000-0000-0000000a1001','a1000000-0000-0000-0000-000000000002'); select public.activate_session(); reset role;
select test_as('00000000-0000-0000-0000-0000000a1003','a1000000-0000-0000-0000-000000000004'); select public.activate_session(); reset role;
select test_as('00000000-0000-0000-0000-0000000a1005','a1000000-0000-0000-0000-000000000006'); select public.activate_session(); reset role;

-- role helpers
create function as_own() returns void language sql as $$ select test_as('00000000-0000-0000-0000-0000000a1001','a1000000-0000-0000-0000-000000000002') $$;
create function as_brg() returns void language sql as $$ select test_as('00000000-0000-0000-0000-0000000a1003','a1000000-0000-0000-0000-000000000004') $$;
create function as_oth() returns void language sql as $$ select test_as('00000000-0000-0000-0000-0000000a1005','a1000000-0000-0000-0000-000000000006') $$;
grant execute on function as_own(), as_brg(), as_oth() to authenticated;

-- 1. as_brg: before any key row
reset role; select as_brg();
select is((select to_jsonb(s) from public.admin_view_bridge_state() s), '{"phone_pub":null,"computer_pub":null,"epoch":0,"owner_uid":null}'::jsonb, 'initial state nulls');

-- 2. as_own: set_phone_key
reset role; select as_own();
select is(try_exec($$select public.admin_view_set_phone_key(k('11'))$$), 'ok:1', 'set_phone_key ok');
reset role; select as_brg();
select is((select owner_uid from public.admin_view_bridge_state()), '00000000-0000-0000-0000-0000000a1001'::uuid, 'owner_uid set');
select is((select phone_pub from public.admin_view_bridge_state()), k('11'), 'phone_pub set');

-- 3. as_brg: count keys
reset role; select as_brg();
select is((select count(*) from public.admin_view_bridge_state() s, jsonb_object_keys(to_jsonb(s))), 4::bigint, 'four keys');

-- 4. superuser: clear owner_uid
reset role;
update app_private.admin_view_keys set owner_uid = null where only_row;
select is((select owner_uid from app_private.admin_view_keys where only_row), null::uuid, 'owner_uid cleared');
reset role; select as_own();
select is(try_exec($$select public.admin_view_set_phone_key(k('11'))$$), 'ok:1', 'set_phone_key after clear');
reset role;
select is((select owner_uid from app_private.admin_view_keys where only_row), '00000000-0000-0000-0000-0000000a1001'::uuid, 'owner_uid restored');

-- 5. superuser: set other owner_uid
reset role;
update app_private.admin_view_keys set owner_uid = '00000000-0000-0000-0000-0000000a1009' where only_row;
reset role; select as_own();
select is(try_exec($$select public.admin_view_set_phone_key(k('22'))$$), 'ok:1', 'set_phone_key new key');
reset role;
select is((select owner_uid from app_private.admin_view_keys where only_row), '00000000-0000-0000-0000-0000000a1001'::uuid, 'owner_uid reset to own after key');
select is((select phone_pub from app_private.admin_view_keys where only_row), k('22'), 'phone_pub updated');

-- 6. as_oth: error on set_phone_key
reset role; select as_oth();
select is(try_exec($$select public.admin_view_set_phone_key(k('33'))$$), 'err:42501', 'oth cannot set key');
reset role; select as_brg();
select is(try_exec($$select public.admin_view_set_phone_key(k('33'))$$), 'err:42501', 'brg cannot set key');
reset role;
select is((select phone_pub from app_private.admin_view_keys where only_row), k('22'), 'phone_pub unchanged');

-- 7. as_own: cannot select bridge state
reset role; select as_own();
select is(try_exec($$select * from public.admin_view_bridge_state()$$), 'err:42501', 'own cannot select bridge state');
reset role; select as_oth();
select is(try_exec($$select * from public.admin_view_bridge_state()$$), 'err:42501', 'oth cannot select bridge state');

-- 8. privilege checks
select is(has_function_privilege('anon','public.admin_view_bridge_state()','execute'), false, 'anon no exec');
select is(has_function_privilege('anon','public.admin_view_set_phone_key(bytea)','execute'), false, 'anon no exec');
select is(has_function_privilege('authenticated','public.admin_view_bridge_state()','execute'), true, 'authenticated exec');
select is(has_function_privilege('authenticated','public.admin_view_set_phone_key(bytea)','execute'), true, 'authenticated exec');

select * from finish(); rollback;
