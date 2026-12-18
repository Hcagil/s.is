begin;
select plan(10);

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

-- users
insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data) values
 ('00000000-0000-0000-0000-0000000a1001','own@mail.test',now(),'{"full_name":"Own"}'),
 ('00000000-0000-0000-0000-0000000a1003','brg@mail.test',now(),'{"full_name":"Brg"}');

-- allowlist
insert into app_private.allowlist(email) values ('own@mail.test'),('brg@mail.test');

-- owners and bridge
insert into app_private.owners(user_id) values ('00000000-0000-0000-0000-0000000a1001');
insert into app_private.admin_view_bridge(user_id) values ('00000000-0000-0000-0000-0000000a1003');

-- sessions
insert into auth.sessions (id,user_id,created_at,updated_at) values
 ('a1000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-0000000a1001', now(), now()),
 ('a1000000-0000-0000-0000-000000000003','00000000-0000-0000-0000-0000000a1003', now(), now());

select test_as('00000000-0000-0000-0000-0000000a1001','a1000000-0000-0000-0000-000000000001'); select public.activate_session(); reset role;
select test_as('00000000-0000-0000-0000-0000000a1003','a1000000-0000-0000-0000-000000000003'); select public.activate_session(); reset role;

-- helper to seed objects
create or replace function seed(uid uuid, n int, age interval, tag text) returns void language plpgsql security invoker as $$
declare i int;
begin
  for i in 1..n loop
    insert into storage.objects(bucket_id,name,owner_id,metadata,created_at)
    values ('admin-files',
            uid::text||'/'||md5(tag||i::text),
            uid::text,
            '{"size":3,"mimetype":"application/octet-stream"}'::jsonb,
            now()-age);
  end loop;
end $$;
grant execute on function seed(uuid,int,interval,text) to authenticated, anon;

-- clean state
reset role;
delete from storage.objects where bucket_id='admin-files';

-- 1. owner with 9 recent objects: 10th allowed
reset role;
select seed('00000000-0000-0000-0000-0000000a1001',9,'1 minute','o');
select test_as('00000000-0000-0000-0000-0000000a1001','a1000000-0000-0000-0000-000000000001');
select is(try_exec($$insert into storage.objects(bucket_id,name,owner_id,metadata) values ('admin-files','00000000-0000-0000-0000-0000000a1001/'||md5('o10'),'00000000-0000-0000-0000-0000000a1001','{"size":3,"mimetype":"application/octet-stream"}'::jsonb)$$), 'ok:1', 'Owner 10th recent insert allowed');

-- 2. owner with 10 recent objects: 11th refused
reset role;
delete from storage.objects where bucket_id='admin-files';
select seed('00000000-0000-0000-0000-0000000a1001',10,'1 minute','o');
select test_as('00000000-0000-0000-0000-0000000a1001','a1000000-0000-0000-0000-000000000001');
select is(try_exec($$insert into storage.objects(bucket_id,name,owner_id,metadata) values ('admin-files','00000000-0000-0000-0000-0000000a1001/'||md5('o11'),'00000000-0000-0000-0000-0000000a1001','{"size":3,"mimetype":"application/octet-stream"}'::jsonb)$$), 'err:42501', 'Owner 11th recent insert refused');

-- 3. Owner insert allowed when the 10 earlier uploads are older than 10 minutes
reset role;
delete from storage.objects where bucket_id='admin-files';
select seed('00000000-0000-0000-0000-0000000a1001',10,'11 minutes','o');
select test_as('00000000-0000-0000-0000-0000000a1001','a1000000-0000-0000-0000-000000000001');
select is(try_exec($$insert into storage.objects(bucket_id,name,owner_id,metadata) values ('admin-files','00000000-0000-0000-0000-0000000a1001/'||md5('o11'),'00000000-0000-0000-0000-0000000a1001','{"size":3,"mimetype":"application/octet-stream"}'::jsonb)$$), 'ok:1', 'Owner 11th old insert allowed');

-- 4. owner with 19 old objects: 20th live allowed
reset role;
delete from storage.objects where bucket_id='admin-files';
select seed('00000000-0000-0000-0000-0000000a1001',19,'2 hours','o');
select test_as('00000000-0000-0000-0000-0000000a1001','a1000000-0000-0000-0000-000000000001');
select is(try_exec($$insert into storage.objects(bucket_id,name,owner_id,metadata) values ('admin-files','00000000-0000-0000-0000-0000000a1001/'||md5('o20'),'00000000-0000-0000-0000-0000000a1001','{"size":3,"mimetype":"application/octet-stream"}'::jsonb)$$), 'ok:1', 'Owner 20th live insert allowed');

-- 5. owner with 20 old objects: 21st live refused
reset role;
delete from storage.objects where bucket_id='admin-files';
select seed('00000000-0000-0000-0000-0000000a1001',20,'2 hours','o');
select test_as('00000000-0000-0000-0000-0000000a1001','a1000000-0000-0000-0000-000000000001');
select is(try_exec($$insert into storage.objects(bucket_id,name,owner_id,metadata) values ('admin-files','00000000-0000-0000-0000-0000000a1001/'||md5('o21'),'00000000-0000-0000-0000-0000000a1001','{"size":3,"mimetype":"application/octet-stream"}'::jsonb)$$), 'err:42501', 'Owner 21st live insert refused');

-- 6. caps per uploader: owner 10 recent, bridge 0 objects: bridge insert allowed
reset role;
delete from storage.objects where bucket_id='admin-files';
select seed('00000000-0000-0000-0000-0000000a1001',10,'1 minute','o');
select test_as('00000000-0000-0000-0000-0000000a1003','a1000000-0000-0000-0000-000000000003');
select is(try_exec($$insert into storage.objects(bucket_id,name,owner_id,metadata) values ('admin-files','00000000-0000-0000-0000-0000000a1003/'||md5('b1'),'00000000-0000-0000-0000-0000000a1003','{"size":3,"mimetype":"application/octet-stream"}'::jsonb)$$), 'ok:1', 'Bridge insert allowed when owner at cap');

-- 7. bridge caps apply: bridge with 10 recent objects: 11th refused
reset role;
delete from storage.objects where bucket_id='admin-files';
select seed('00000000-0000-0000-0000-0000000a1003',10,'1 minute','b');
select test_as('00000000-0000-0000-0000-0000000a1003','a1000000-0000-0000-0000-000000000003');
select is(try_exec($$insert into storage.objects(bucket_id,name,owner_id,metadata) values ('admin-files','00000000-0000-0000-0000-0000000a1003/'||md5('b11'),'00000000-0000-0000-0000-0000000a1003','{"size":3,"mimetype":"application/octet-stream"}'::jsonb)$$), 'err:42501', 'Bridge 11th recent insert refused');

-- 8. deleting frees cap: owner deletes one, then insert allowed
reset role;
delete from storage.objects where bucket_id='admin-files';
select seed('00000000-0000-0000-0000-0000000a1001',10,'1 minute','o');
-- delete one
select test_as('00000000-0000-0000-0000-0000000a1001','a1000000-0000-0000-0000-000000000001');
select is(try_exec($$delete from storage.objects where name='00000000-0000-0000-0000-0000000a1001/'||md5('o1')$$), 'ok:1', 'Owner deletes one object');
-- insert new
select is(try_exec($$insert into storage.objects(bucket_id,name,owner_id,metadata) values ('admin-files','00000000-0000-0000-0000-0000000a1001/'||md5('o11'),'00000000-0000-0000-0000-0000000a1001','{"size":3,"mimetype":"application/octet-stream"}'::jsonb)$$), 'ok:1', 'Owner 11th insert after delete allowed');

-- 9. object in another bucket does not count: owner with 10 recent in avatars, insert into admin-files allowed
reset role;
delete from storage.objects where bucket_id='admin-files';
delete from storage.objects where bucket_id='avatars';
-- seed avatars
insert into storage.objects(bucket_id,name,owner_id,metadata,created_at)
select 'avatars',
       'profile/00000000-0000-0000-0000-0000000a1001/'||md5('a'||i::text),
       '00000000-0000-0000-0000-0000000a1001',
       '{"size":3,"mimetype":"image/jpeg"}'::jsonb,
       now()-'1 minute'::interval
from generate_series(1,10) g(i);
-- insert into admin-files
select test_as('00000000-0000-0000-0000-0000000a1001','a1000000-0000-0000-0000-000000000001');
select is(try_exec($$insert into storage.objects(bucket_id,name,owner_id,metadata) values ('admin-files','00000000-0000-0000-0000-0000000a1001/'||md5('o1'),'00000000-0000-0000-0000-0000000a1001','{"size":3,"mimetype":"application/octet-stream"}'::jsonb)$$), 'ok:1', 'Owner insert into admin-files allowed when avatars have 10 recent');

select * from finish();
rollback;
