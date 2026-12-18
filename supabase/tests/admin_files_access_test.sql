begin;
select plan(33);

-- storage.objects has a trigger that refuses direct DELETE unless this is set; RLS still decides which rows a delete reaches.
set local storage.allow_delete_query = 'true';

-- FIXTURE
create or replace function test_as(uid uuid, sid text) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated', 'email', (select email from auth.users where id = uid), 'session_id', sid)::text, true);
  execute 'set local role authenticated';
end $$;
create or replace function try_exec(stmt text) returns text language plpgsql security invoker as $$
declare n bigint;
begin execute stmt; get diagnostics n = row_count; return 'ok:' || n;
exception when others then return 'err:' || sqlstate; end $$;
grant execute on function test_as(uuid,text), try_exec(text) to authenticated, anon;
insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data) values
 ('00000000-0000-0000-0000-0000000a1001','own@mail.test',now(),'{"full_name":"Own"}'),
 ('00000000-0000-0000-0000-0000000a1002','mem@mail.test',now(),'{"full_name":"Mem"}'),
 ('00000000-0000-0000-0000-0000000a1003','brg@mail.test',now(),'{"full_name":"Brg"}'),
 ('00000000-0000-0000-0000-0000000a1005','nob@mail.test',now(),'{"full_name":"Nob"}');
insert into app_private.allowlist(email) values ('own@mail.test'),('mem@mail.test'),('brg@mail.test'),('nob@mail.test');
insert into app_private.owners(user_id) values ('00000000-0000-0000-0000-0000000a1001');
insert into app_private.admin_view_bridge(user_id) values ('00000000-0000-0000-0000-0000000a1003'),('00000000-0000-0000-0000-0000000a1005');
insert into auth.sessions (id,user_id,created_at,updated_at) values
 ('a1000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-0000000a1001', now(), now()),
 ('a1000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-0000000a1002', now(), now()),
 ('a1000000-0000-0000-0000-000000000003','00000000-0000-0000-0000-0000000a1003', now(), now()),
 ('a1000000-0000-0000-0000-000000000005','00000000-0000-0000-0000-0000000a1005', now(), now());
select test_as('00000000-0000-0000-0000-0000000a1001','a1000000-0000-0000-0000-000000000001'); select public.activate_session(); reset role;
select test_as('00000000-0000-0000-0000-0000000a1002','a1000000-0000-0000-0000-000000000002'); select public.activate_session(); reset role;
select test_as('00000000-0000-0000-0000-0000000a1003','a1000000-0000-0000-0000-000000000003'); select public.activate_session(); reset role;
-- (user 1005 'nob' is a bridge user whose session is NOT activated: never call activate_session for it.)

-- ASSERTIONS
-- 1-3. As postgres
reset role;
select is((select public from storage.buckets where id='admin-files'), false, 'Bucket admin-files is not public');
select is((select file_size_limit from storage.buckets where id='admin-files'), 26220800::bigint, 'File size limit is 26220800');
select is((select allowed_mime_types from storage.buckets where id='admin-files'), array['application/octet-stream']::text[], 'Allowed MIME types');

-- 4. owner inserts
select test_as('00000000-0000-0000-0000-0000000a1001','a1000000-0000-0000-0000-000000000001');
select is(try_exec($$insert into storage.objects(bucket_id,name,owner_id,metadata) values ('admin-files','00000000-0000-0000-0000-0000000a1001/'||md5('o1'),'00000000-0000-0000-0000-0000000a1001','{"size":3,"mimetype":"application/octet-stream"}'::jsonb)$$), 'ok:1', 'Owner can insert own file');

-- 5. bridge inserts
reset role;
select test_as('00000000-0000-0000-0000-0000000a1003','a1000000-0000-0000-0000-000000000003');
select is(try_exec($$insert into storage.objects(bucket_id,name,owner_id,metadata) values ('admin-files','00000000-0000-0000-0000-0000000a1003/'||md5('b1'),'00000000-0000-0000-0000-0000000a1003','{"size":3,"mimetype":"application/octet-stream"}'::jsonb)$$), 'ok:1', 'Bridge can insert own file');

-- 6. mem inserts
reset role;
select test_as('00000000-0000-0000-0000-0000000a1002','a1000000-0000-0000-0000-000000000002');
select is(try_exec($$insert into storage.objects(bucket_id,name,owner_id,metadata) values ('admin-files','00000000-0000-0000-0000-0000000a1002/'||md5('m1'),'00000000-0000-0000-0000-0000000a1002','{"size":3,"mimetype":"application/octet-stream"}'::jsonb)$$), 'err:42501', 'Mem cannot insert');

-- 7. nob (unactivated bridge) inserts
reset role;
select test_as('00000000-0000-0000-0000-0000000a1005','a1000000-0000-0000-0000-000000000005');
select is(try_exec($$insert into storage.objects(bucket_id,name,owner_id,metadata) values ('admin-files','00000000-0000-0000-0000-0000000a1005/'||md5('n1'),'00000000-0000-0000-0000-0000000a1005','{"size":3,"mimetype":"application/octet-stream"}'::jsonb)$$), 'err:42501', 'Unactivated bridge cannot insert');

-- 8. anon inserts
reset role; set local role anon;
select is(try_exec($$insert into storage.objects(bucket_id,name,owner_id,metadata) values ('admin-files','00000000-0000-0000-0000-0000000a1001/'||md5('a1'),'00000000-0000-0000-0000-0000000a1001','{"size":3,"mimetype":"application/octet-stream"}'::jsonb)$$), 'err:42501', 'Anon cannot insert');

-- 9. owner inserts into another uid's folder
reset role;
select test_as('00000000-0000-0000-0000-0000000a1001','a1000000-0000-0000-0000-000000000001');
select is(try_exec($$insert into storage.objects(bucket_id,name,owner_id,metadata) values ('admin-files','00000000-0000-0000-0000-0000000a1003/'||md5('x1'),'00000000-0000-0000-0000-0000000a1001','{"size":3,"mimetype":"application/octet-stream"}'::jsonb)$$), 'err:42501', 'Owner cannot insert into another uid''s folder');

-- 10. owner inserts with wrong owner_id
select is(try_exec($$insert into storage.objects(bucket_id,name,owner_id,metadata) values ('admin-files','00000000-0000-0000-0000-0000000a1001/'||md5('x2'),'00000000-0000-0000-0000-0000000a1003','{"size":3,"mimetype":"application/octet-stream"}'::jsonb)$$), 'err:42501', 'Owner cannot set owner_id to another uid');

-- 11. owner inserts name without slash
select is(try_exec($$insert into storage.objects(bucket_id,name,owner_id,metadata) values ('admin-files','00000000-0000-0000-0000-0000000a1001/xyz','00000000-0000-0000-0000-0000000a1001','{"size":3,"mimetype":"application/octet-stream"}'::jsonb)$$), 'err:42501', 'Name must be uid/md5');

-- 12. owner inserts upper case md5
select is(try_exec($$insert into storage.objects(bucket_id,name,owner_id,metadata) values ('admin-files','00000000-0000-0000-0000-0000000a1001/'||upper(md5('x3')),'00000000-0000-0000-0000-0000000a1001','{"size":3,"mimetype":"application/octet-stream"}'::jsonb)$$), 'err:42501', 'MD5 must be lower case');

-- 13. owner inserts substr(md5,1,31)
select is(try_exec($$insert into storage.objects(bucket_id,name,owner_id,metadata) values ('admin-files','00000000-0000-0000-0000-0000000a1001/'||substr(md5('x4'),1,31),'00000000-0000-0000-0000-0000000a1001','{"size":3,"mimetype":"application/octet-stream"}'::jsonb)$$), 'err:42501', 'MD5 must be full length');

-- 14. owner inserts md5 with trailing 'a'
select is(try_exec($$insert into storage.objects(bucket_id,name,owner_id,metadata) values ('admin-files','00000000-0000-0000-0000-0000000a1001/'||md5('x5')||'a','00000000-0000-0000-0000-0000000a1001','{"size":3,"mimetype":"application/octet-stream"}'::jsonb)$$), 'err:42501', 'MD5 must be exact');

-- 15. owner inserts with wrong mimetype
select is(try_exec($$insert into storage.objects(bucket_id,name,owner_id,metadata) values ('admin-files','00000000-0000-0000-0000-0000000a1001/'||md5('x6'),'00000000-0000-0000-0000-0000000a1001','{"size":3,"mimetype":"image/png"}'::jsonb)$$), 'err:42501', 'Mimetype must be application/octet-stream');

-- 15b. a normal member can still use other buckets (avatars)
select is(try_exec($$insert into storage.objects(bucket_id,name,owner_id,metadata) values ('avatars','profile/00000000-0000-0000-0000-0000000a1001/p.jpg','00000000-0000-0000-0000-0000000a1001','{"size":3,"mimetype":"image/jpeg"}'::jsonb)$$), 'ok:1', 'Owner can still insert into avatars (other buckets unaffected)');

-- 16. owner sees bridge's object
select is((select count(*) from storage.objects where bucket_id='admin-files' and name='00000000-0000-0000-0000-0000000a1003/'||md5('b1')), 1::bigint, 'Owner sees bridge''s object');

-- 17. bridge sees owner''s object
reset role;
select test_as('00000000-0000-0000-0000-0000000a1003','a1000000-0000-0000-0000-000000000003');
select is((select count(*) from storage.objects where bucket_id='admin-files' and name='00000000-0000-0000-0000-0000000a1001/'||md5('o1')), 1::bigint, 'Bridge sees owner''s object');

-- 18. mem sees 0 rows
reset role;
select test_as('00000000-0000-0000-0000-0000000a1002','a1000000-0000-0000-0000-000000000002');
select is((select count(*) from storage.objects where bucket_id='admin-files'), 0::bigint, 'Mem sees no objects');

-- 19. anon sees 0 rows
reset role; set local role anon;
select is((select count(*) from storage.objects where bucket_id='admin-files'), 0::bigint, 'Anon sees no objects');

-- 20. owner and bridge update (no rows affected)
reset role;
select test_as('00000000-0000-0000-0000-0000000a1001','a1000000-0000-0000-0000-000000000001');
select is(try_exec($$update storage.objects set name = name where bucket_id='admin-files'$$), 'ok:0', 'Owner update does nothing');
reset role;
select test_as('00000000-0000-0000-0000-0000000a1003','a1000000-0000-0000-0000-000000000003');
select is(try_exec($$update storage.objects set name = name where bucket_id='admin-files'$$), 'ok:0', 'Bridge update does nothing');

-- 21. mem delete
reset role;
select test_as('00000000-0000-0000-0000-0000000a1002','a1000000-0000-0000-0000-000000000002');
select is(try_exec($$delete from storage.objects where bucket_id='admin-files'$$), 'ok:0', 'Mem delete does nothing');
reset role;
select is((select count(*) from storage.objects where bucket_id='admin-files'), 2::bigint, 'Postgres sees two objects');

-- 22. owner deletes bridge's object, bridge deletes owner''s object
reset role;
select test_as('00000000-0000-0000-0000-0000000a1001','a1000000-0000-0000-0000-000000000001');
select is(try_exec($$delete from storage.objects where name='00000000-0000-0000-0000-0000000a1003/'||md5('b1')$$), 'ok:1', 'Owner deletes bridge''s object');
reset role;
select test_as('00000000-0000-0000-0000-0000000a1003','a1000000-0000-0000-0000-000000000003');
select is(try_exec($$delete from storage.objects where name='00000000-0000-0000-0000-0000000a1001/'||md5('o1')$$), 'ok:1', 'Bridge deletes owner''s object');
reset role;
select is((select count(*) from storage.objects where bucket_id='admin-files'), 0::bigint, 'All objects deleted');

-- NEG1 owner with no active session is refused
reset role;
insert into auth.sessions (id,user_id,created_at,updated_at) values ('a1000000-0000-0000-0000-000000000007','00000000-0000-0000-0000-0000000a1001', now(), now());
select test_as('00000000-0000-0000-0000-0000000a1001','a1000000-0000-0000-0000-000000000007');
select is(try_exec($$insert into storage.objects(bucket_id,name,owner_id,metadata) values ('admin-files','00000000-0000-0000-0000-0000000a1001/'||md5('s1'),'00000000-0000-0000-0000-0000000a1001','{"size":3,"mimetype":"application/octet-stream"}'::jsonb)$$), 'err:42501', 'Owner with a session that was never activated cannot insert');

-- NEG2 owner off the allowlist is refused; control: back on the list it works
reset role;
delete from app_private.allowlist where email = 'own@mail.test';
select test_as('00000000-0000-0000-0000-0000000a1001','a1000000-0000-0000-0000-000000000001');
select is(try_exec($$insert into storage.objects(bucket_id,name,owner_id,metadata) values ('admin-files','00000000-0000-0000-0000-0000000a1001/'||md5('r1'),'00000000-0000-0000-0000-0000000a1001','{"size":3,"mimetype":"application/octet-stream"}'::jsonb)$$), 'err:42501', 'Owner removed from the allowlist cannot insert');
reset role;
insert into app_private.allowlist(email) values ('own@mail.test');
select test_as('00000000-0000-0000-0000-0000000a1001','a1000000-0000-0000-0000-000000000001');
select is(try_exec($$insert into storage.objects(bucket_id,name,owner_id,metadata) values ('admin-files','00000000-0000-0000-0000-0000000a1001/'||md5('r2'),'00000000-0000-0000-0000-0000000a1001','{"size":3,"mimetype":"application/octet-stream"}'::jsonb)$$), 'ok:1', 'Owner back on the allowlist can insert again');

-- NEG3 bridge off the allowlist is refused
reset role;
delete from app_private.allowlist where email = 'brg@mail.test';
select test_as('00000000-0000-0000-0000-0000000a1003','a1000000-0000-0000-0000-000000000003');
select is(try_exec($$insert into storage.objects(bucket_id,name,owner_id,metadata) values ('admin-files','00000000-0000-0000-0000-0000000a1003/'||md5('r3'),'00000000-0000-0000-0000-0000000a1003','{"size":3,"mimetype":"application/octet-stream"}'::jsonb)$$), 'err:42501', 'Bridge removed from the allowlist cannot insert');
reset role;
insert into app_private.allowlist(email) values ('brg@mail.test');
select test_as('00000000-0000-0000-0000-0000000a1003','a1000000-0000-0000-0000-000000000003');
select is(try_exec($$insert into storage.objects(bucket_id,name,owner_id,metadata) values ('admin-files','00000000-0000-0000-0000-0000000a1003/'||md5('r4'),'00000000-0000-0000-0000-0000000a1003','{"size":3,"mimetype":"application/octet-stream"}'::jsonb)$$), 'ok:1', 'Bridge back on the allowlist can insert again');

-- NEG4 unlinked bridge is refused
reset role;
delete from app_private.admin_view_bridge where user_id = '00000000-0000-0000-0000-0000000a1003';
select test_as('00000000-0000-0000-0000-0000000a1003','a1000000-0000-0000-0000-000000000003');
select is(try_exec($$insert into storage.objects(bucket_id,name,owner_id,metadata) values ('admin-files','00000000-0000-0000-0000-0000000a1003/'||md5('r5'),'00000000-0000-0000-0000-0000000a1003','{"size":3,"mimetype":"application/octet-stream"}'::jsonb)$$), 'err:42501', 'Unlinked bridge cannot insert');

select * from finish();
rollback;
