begin;
select plan(27);

-- helpers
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
 ('00000000-0000-0000-0000-0000000a3001','own@mail.test',now(),'{"full_name":"Own"}'),
 ('00000000-0000-0000-0000-0000000a3003','brg@mail.test',now(),'{"full_name":"Brg"}'),
 ('00000000-0000-0000-0000-0000000a3004','mem@mail.test',now(),'{"full_name":"Mem"}'),
 ('00000000-0000-0000-0000-0000000a3005','revoked@mail.test',now(),'{"full_name":"Rev"}'),
 ('00000000-0000-0000-0000-0000000a3006','nal@mail.test',now(),'{"full_name":"Nal"}');

-- allowlist
insert into app_private.allowlist(email) values ('own@mail.test'),('brg@mail.test'),('mem@mail.test');

-- owners
insert into app_private.owners(user_id) values ('00000000-0000-0000-0000-0000000a3001');

-- bridge
insert into app_private.admin_view_bridge(user_id) values ('00000000-0000-0000-0000-0000000a3003');

-- sessions
insert into auth.sessions (id,user_id,created_at,updated_at) values
 ('a3000000-0000-0000-0000-00000000000a','00000000-0000-0000-0000-0000000a3001', now(), now()),
 ('a3000000-0000-0000-0000-00000000000c','00000000-0000-0000-0000-0000000a3003', now(), now()),
 ('a3000000-0000-0000-0000-00000000000d','00000000-0000-0000-0000-0000000a3004', now(), now()),
 ('a3000000-0000-0000-0000-00000000000e','00000000-0000-0000-0000-0000000a3005', now(), now()),
 ('a3000000-0000-0000-0000-00000000000f','00000000-0000-0000-0000-0000000a3006', now(), now());

-- activate sessions
select test_as('00000000-0000-0000-0000-0000000a3001','a3000000-0000-0000-0000-00000000000a'); select public.activate_session(); reset role;
select test_as('00000000-0000-0000-0000-0000000a3003','a3000000-0000-0000-0000-00000000000c'); select public.activate_session(); reset role;
select test_as('00000000-0000-0000-0000-0000000a3004','a3000000-0000-0000-0000-00000000000d'); select public.activate_session(); reset role;
select test_as('00000000-0000-0000-0000-0000000a3005','a3000000-0000-0000-0000-00000000000e'); select public.activate_session(); reset role;
select test_as('00000000-0000-0000-0000-0000000a3006','a3000000-0000-0000-0000-00000000000f'); select public.activate_session(); reset role;

-- helper functions
create function as_own() returns void language sql as $$ select test_as('00000000-0000-0000-0000-0000000a3001','a3000000-0000-0000-0000-00000000000a') $$;
create function as_brg() returns void language sql as $$ select test_as('00000000-0000-0000-0000-0000000a3003','a3000000-0000-0000-0000-00000000000c') $$;
create function as_mem() returns void language sql as $$ select test_as('00000000-0000-0000-0000-0000000a3004','a3000000-0000-0000-0000-00000000000d') $$;
create function as_rev() returns void language sql as $$ select test_as('00000000-0000-0000-0000-0000000a3005','a3000000-0000-0000-0000-00000000000e') $$;
create function as_nal() returns void language sql as $$ select test_as('00000000-0000-0000-0000-0000000a3006','a3000000-0000-0000-0000-00000000000f') $$;
grant execute on function as_own(), as_brg(), as_mem(), as_rev(), as_nal() to authenticated;

-- set keys
select as_own(); select public.admin_view_set_phone_key(k('11')); reset role;
select as_brg(); select public.admin_view_bridge_set_key(k('cc')); reset role;

select is((select epoch from app_private.admin_view_keys), 1, 'fixture: epoch is 1');

reset role; select as_mem(); select is(try_exec($$select public.admin_view_bridge_notify('status',1,1,bytes(1073))$$), 'err:42501', 'mem: refused');
reset role; select as_rev(); select is(try_exec($$select public.admin_view_bridge_notify('status',1,1,bytes(1073))$$), 'err:42501', 'rev: refused');
reset role; select as_nal(); select is(try_exec($$select public.admin_view_bridge_notify('status',1,1,bytes(1073))$$), 'err:42501', 'nal: refused');
reset role; select as_own(); select is(try_exec($$select public.admin_view_bridge_notify('status',1,1,bytes(1073))$$), 'err:42501', 'own: refused');
reset role; select as_brg(); select is(try_exec($$select public.admin_view_bridge_notify('status',1,1,bytes(1073))$$), 'ok:1', 'brg: ok');

select ok(not has_function_privilege('anon','public.admin_view_bridge_notify(text,integer,bigint,bytea)','execute'), 'anon cannot execute');
reset role;
delete from app_private.admin_view_calls;
select as_brg();

select is(
  try_exec($$select public.admin_view_bridge_notify('status',1,2,bytes(1072))$$),
  'err:22023',
  'body too small'
);

select is(
  try_exec($$select public.admin_view_bridge_notify('status',1,2,bytes(1074))$$),
  'err:22023',
  'body too large'
);

select is(
  try_exec($$select public.admin_view_bridge_notify('status',1,2,bytes(2097))$$),
  'err:22023',
  'body far too large'
);

select is(
  try_exec($$select public.admin_view_bridge_notify('nope',1,2,bytes(1073))$$),
  'err:22023',
  'invalid kind'
);

select is(
  try_exec($$select public.admin_view_bridge_notify('status',1,0,bytes(1073))$$),
  'err:22023',
  'n zero'
);

select is(
  try_exec($$select public.admin_view_bridge_notify('status',1,-5,bytes(1073))$$),
  'err:22023',
  'n negative'
);

select is(
  try_exec($$select public.admin_view_bridge_notify('status',2,2,bytes(1073))$$),
  'err:22023',
  'epoch too high'
);

select is(
  try_exec($$select public.admin_view_bridge_notify('status',null::int,2,bytes(1073))$$),
  'err:22023',
  'epoch null'
);

select is(
  try_exec($$select public.admin_view_bridge_notify('status',1,null::bigint,bytes(1073))$$),
  'err:22023',
  'n null'
);

select is(
  try_exec($$select public.admin_view_bridge_notify(null::text,1,2,bytes(1073))$$),
  'err:22023',
  'kind null'
);

select is(
  try_exec($$select public.admin_view_bridge_notify('status',1,2,bytes(1073))$$),
  'ok:1',
  'good twin'
);

select is(
  try_exec($$select public.admin_view_bridge_notify('status',1,2,bytes(1073))$$),
  'err:22023',
  'n <= last'
);

select is(
  try_exec($$select public.admin_view_bridge_notify('status',1,1,bytes(1073))$$),
  'err:22023',
  'n too low'
);

select is(
  try_exec($$select public.admin_view_bridge_notify('status',1,1000003,bytes(1073))$$),
  'err:22023',
  'n beyond upper bound'
);

select is(
  try_exec($$select public.admin_view_bridge_notify('status',1,1000002,bytes(1073))$$),
  'ok:1',
  'n at upper bound'
);
reset role;
create temp table keep_owner as select owner_uid from app_private.admin_view_keys;
update app_private.admin_view_keys set owner_uid = null;

select as_brg();
select is(try_exec('select public.admin_view_bridge_notify(''status'',1,1000003,bytes(1073))'), 'err:22023', 'null owner uid refused');
reset role;

update app_private.admin_view_keys set owner_uid = (select owner_uid from keep_owner);
select as_brg();
select is(try_exec('select public.admin_view_bridge_notify(''status'',1,1000003,bytes(1073))'), 'ok:1', 'owner restored: the same call is fine');
reset role;

update app_private.admin_view_keys set last_note_seq = 50, note_epoch = 7;
select as_brg();
select is(try_exec('select public.admin_view_bridge_notify(''status'',1,1,bytes(1073))'), 'ok:1', 'note_epoch differs from epoch: last counts as 0');
reset role;

select is((select last_note_seq from app_private.admin_view_keys), 1::bigint, 'last_note_seq follows the new call');
select is((select note_epoch from app_private.admin_view_keys), 1, 'note_epoch follows epoch');
select * from finish(); rollback;
