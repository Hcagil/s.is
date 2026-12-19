begin;
select plan(26);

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

-- Runs [stmt] as service_role (how the edge functions call the RPCs).
create or replace function svc(stmt text) returns text language plpgsql as $$
declare r text;
begin
  perform set_config('request.jwt.claims', '{"role":"service_role"}', true);
  execute 'set local role service_role';
  begin
    execute stmt into r;
  exception when others then
    execute 'reset role';
    perform set_config('request.jwt.claims', '', true);
    return 'err:' || sqlstate;
  end;
  execute 'reset role';
  perform set_config('request.jwt.claims', '', true);
  return coalesce(r, 'null');
end $$;
grant execute on function svc(text) to service_role;

-- helper definitions for pgTAP file
create function newnote(nn bigint) returns bigint language sql as $$ insert into app_private.admin_view_notes(epoch,n,kind,body) values (1,nn,'status',bytes(1073)) returning id $$;
create function claim(nid bigint) returns text language sql as $$ select svc(format('select count(*)::text from public.admin_note_targets(%s)', nid)) $$;
create function claim_row(nid bigint) returns text language sql as $$ select svc(format($f$select concat_ws('|', user_id, token, platform, epoch, n, ttl_seconds, (ct <> '')::text, (ct ~ '[\r\n]')::text) from public.admin_note_targets(%s)$f$, nid)) $$;

-- device tokens, each followed by reset role
select as_own();
select public.register_device_token('tok-own-android-0001','android',true,true);
reset role;
select as_mem();
select public.register_device_token('tok-mem-android-0001','android',true,true);
reset role;

reset role;
select ok(not has_function_privilege('anon','public.admin_note_targets(bigint)','execute'), 'anon cannot execute');
select ok(not has_function_privilege('authenticated','public.admin_note_targets(bigint)','execute'), 'authenticated cannot execute');
select ok(has_function_privilege('service_role','public.admin_note_targets(bigint)','execute'), 'service_role can execute');
create temp table n1 as select newnote(1) as id;
select is(claim_row((select id from n1)), '00000000-0000-0000-0000-0000000a3001|tok-own-android-0001|android|1|1|21600|true|false', 'the owner device is the only target: values, ct non-empty, no line break');
select is((select count(*) from app_private.admin_view_notes where id = (select id from n1)), 0::bigint, 'the note is gone after the claim');
select is(claim((select id from n1)), '0', 'a second claim returns no rows');
select is(claim(-1), '0', 'an unknown id returns no rows');
create temp table n2 as select newnote(2) as id;
select is((select count(*) from app_private.admin_view_notes where id = (select id from n2)), 1::bigint, 'fixture: a second note exists');
update app_private.admin_view_notes set created_at = now() - interval '119 seconds' where id = (select id from n2);
select is(claim((select id from n2)), '1', 'a note 119 seconds old is still claimed');
create temp table n3 as select newnote(3) as id;
update app_private.admin_view_notes set created_at = now() - interval '121 seconds' where id = (select id from n3);
select is(claim((select id from n3)), '0', 'a note 121 seconds old is refused');
-- case 1
delete from app_private.device_tokens where user_id = '00000000-0000-0000-0000-0000000a3001';
create temp table c1a as select newnote(20) as id;
select is(claim((select id from c1a)), '0', 'owner device deleted: refused');
select as_own(); select public.register_device_token('tok-own-android-0001','android',true,true); reset role;
create temp table c1b as select newnote(21) as id;
select is(claim((select id from c1b)), '1', 'owner device deleted: twin claims after restore');
-- case 2
update app_private.device_tokens set session_id = gen_random_uuid() where user_id = '00000000-0000-0000-0000-0000000a3001';
create temp table c2a as select newnote(22) as id;
select is(claim((select id from c2a)), '0', 'session replaced: refused');
update app_private.device_tokens set session_id = 'a3000000-0000-0000-0000-00000000000a' where user_id = '00000000-0000-0000-0000-0000000a3001';
create temp table c2b as select newnote(23) as id;
select is(claim((select id from c2b)), '1', 'session replaced: twin claims after restore');
-- case 3
delete from auth.sessions where id = 'a3000000-0000-0000-0000-00000000000a';
create temp table c3a as select newnote(24) as id;
select is(claim((select id from c3a)), '0', 'session gone: refused');
insert into auth.sessions (id,user_id,created_at,updated_at) values ('a3000000-0000-0000-0000-00000000000a','00000000-0000-0000-0000-0000000a3001', now(), now());
create temp table c3b as select newnote(25) as id;
select is(claim((select id from c3b)), '1', 'session gone: twin claims after restore');
-- case 4
insert into public.notification_settings(user_id, enabled) values ('00000000-0000-0000-0000-0000000a3001', false);
create temp table c4a as select newnote(26) as id;
select is(claim((select id from c4a)), '0', 'notifications off: refused');
update public.notification_settings set enabled = true where user_id = '00000000-0000-0000-0000-0000000a3001';
create temp table c4b as select newnote(27) as id;
select is(claim((select id from c4b)), '1', 'notifications off: twin claims after restore');
-- case 5
create temp table c5a as select newnote(28) as id;
update app_private.admin_view_keys set epoch = epoch + 1;
select is(claim((select id from c5a)), '0', 'epoch changed after insert: refused');
update app_private.admin_view_keys set epoch = epoch - 1;
create temp table c5b as select newnote(29) as id;
select is(claim((select id from c5b)), '1', 'epoch changed after insert: twin claims after restore');
-- case 6
update app_private.admin_view_keys set owner_uid = null;
create temp table c6a as select newnote(30) as id;
select is(claim((select id from c6a)), '0', 'owner uid empty: refused');
update app_private.admin_view_keys set owner_uid = '00000000-0000-0000-0000-0000000a3001';
create temp table c6b as select newnote(31) as id;
select is(claim((select id from c6b)), '1', 'owner uid empty: twin claims after restore');
-- case 7
delete from app_private.owners where user_id = '00000000-0000-0000-0000-0000000a3001';
create temp table c7a as select newnote(32) as id;
select is(claim((select id from c7a)), '0', 'removed owner: refused');
insert into app_private.owners(user_id) values ('00000000-0000-0000-0000-0000000a3001');
create temp table c7b as select newnote(33) as id;
select is(claim((select id from c7b)), '1', 'removed owner: twin claims after restore');
-- case 8
delete from app_private.allowlist where email = 'own@mail.test';
create temp table c8a as select newnote(34) as id;
select is(claim((select id from c8a)), '0', 'not on the allowlist: refused');
insert into app_private.allowlist(email) values ('own@mail.test');
create temp table c8b as select newnote(35) as id;
select is(claim((select id from c8b)), '1', 'not on the allowlist: twin claims after restore');
select * from finish(); rollback;
