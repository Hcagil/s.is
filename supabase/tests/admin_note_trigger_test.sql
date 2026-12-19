begin;
select plan(20);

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

create temp table q0 as select coalesce(max(id), 0) as n from net.http_request_queue;
select lives_ok($$insert into app_private.admin_view_notes(epoch,n,kind,body) values (1,1,'status',bytes(1073))$$, 'with no notify URL secret, inserting a note still succeeds');
select is((select count(*) from net.http_request_queue where id > (select n from q0)), 0::bigint, 'and nothing is posted');
select isnt(vault.create_secret('https://an-test.local/notify', 'notify_on_message_url'), null, 'fixture: the URL is configured');
insert into app_private.admin_view_notes(epoch,n,kind,body) values (1,2,'status',bytes(1073));
select is((select count(*) from net.http_request_queue where id > (select n from q0)), 1::bigint, 'a new note posts exactly one request');
select is((select url from net.http_request_queue where id > (select n from q0)), 'https://an-test.local/notify', 'to the notify URL secret');
select is((select convert_from(body, 'utf8')::jsonb from net.http_request_queue where id > (select n from q0)), jsonb_build_object('admin_note', jsonb_build_object('id', (select id from app_private.admin_view_notes where n = 2))), 'with body {admin_note:{id}} only');
select vault.update_secret(
  (select id from vault.secrets where name ~ 'notify_on_message_url'),
  'not a url');
select lives_ok($$insert into app_private.admin_view_notes(epoch,n,kind,body) values (1,3,'status',bytes(1073))$$, 'pg_net refusing the URL does not fail the note insert');
select is((select count(*) from app_private.admin_view_notes where n = 3), 1::bigint, 'and the note is kept');
select ok((select relrowsecurity from pg_class where oid = 'app_private.admin_view_notes'::regclass), 'admin_view_notes has row level security');
select ok((select relrowsecurity from pg_class where oid = 'app_private.admin_note_kinds'::regclass), 'admin_note_kinds has row level security');

select ok(not (has_table_privilege('anon', 'app_private.admin_view_notes', 'select') or has_table_privilege('authenticated', 'app_private.admin_view_notes', 'select') or has_table_privilege('authenticated', 'app_private.admin_view_notes', 'insert') or has_table_privilege('authenticated', 'app_private.admin_view_notes', 'update') or has_table_privilege('authenticated', 'app_private.admin_view_notes', 'delete') or has_table_privilege('anon', 'app_private.admin_view_notes', 'insert')), 'no client grants on app_private.admin_view_notes');
select ok(not (has_table_privilege('anon', 'app_private.admin_note_kinds', 'select') or has_table_privilege('authenticated', 'app_private.admin_note_kinds', 'select') or has_table_privilege('authenticated', 'app_private.admin_note_kinds', 'insert') or has_table_privilege('authenticated', 'app_private.admin_note_kinds', 'update') or has_table_privilege('authenticated', 'app_private.admin_note_kinds', 'delete') or has_table_privilege('anon', 'app_private.admin_note_kinds', 'insert')), 'no client grants on app_private.admin_note_kinds');

insert into app_private.admin_view_notes(epoch,n,kind,body,created_at) values
  (1,101,'status',bytes(1073), now() - interval '61 minutes'),
  (1,102,'status',bytes(1073), now() - interval '59 minutes');

select app_private.cleanup_admin_view();

select is((select count(*) from app_private.admin_view_notes where n = 101), 0::bigint, 'a note older than an hour is cleaned');
select is((select count(*) from app_private.admin_view_notes where n = 102), 1::bigint, 'a note younger than an hour stays');

select lives_ok($$insert into app_private.admin_view_calls(user_id, kind) values ('00000000-0000-0000-0000-0000000a3001', 'owner_send')$$, 'call kind owner_send is still accepted');
select lives_ok($$insert into app_private.admin_view_calls(user_id, kind) values ('00000000-0000-0000-0000-0000000a3001', 'bridge_put')$$, 'call kind bridge_put is still accepted');
select lives_ok($$insert into app_private.admin_view_calls(user_id, kind) values ('00000000-0000-0000-0000-0000000a3001', 'owner_read')$$, 'call kind owner_read is still accepted');
select lives_ok($$insert into app_private.admin_view_calls(user_id, kind) values ('00000000-0000-0000-0000-0000000a3001', 'bridge_note')$$, 'call kind bridge_note is still accepted');

select throws_ok($$insert into app_private.admin_view_calls(user_id, kind) values ('00000000-0000-0000-0000-0000000a3001', 'bogus')$$, '23514', null, 'an unknown call kind is refused');

select is((select count(*) from app_private.admin_note_kinds where kind = 'status'), 1::bigint, 'the status note kind exists');
select * from finish(); rollback;
