begin;
select plan(16);

-- storage.objects has a trigger that refuses direct DELETE unless this is set; RLS still decides which rows a delete reaches.
set local storage.allow_delete_query = 'true';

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

-- users
insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data) values
 ('00000000-0000-0000-0000-0000000a1001','own@mail.test',now(),'{"full_name":"Own"}');

-- allowlist
insert into app_private.allowlist(email) values ('own@mail.test');

-- owners
insert into app_private.owners(user_id) values ('00000000-0000-0000-0000-0000000a1001');

-- sessions
insert into auth.sessions (id,user_id,created_at,updated_at) values
 ('a1000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-0000000a1001', now(), now());

-- helper to set role
create or replace function test_as(uid uuid, sid text) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated', 'email', (select email from auth.users where id = uid), 'session_id', sid)::text, true);
  execute 'set local role authenticated';
end $$;
grant execute on function test_as(uuid,text) to authenticated, anon;

-- helper to try exec
create or replace function try_exec(stmt text) returns text language plpgsql security invoker as $$
declare n bigint;
begin execute stmt; get diagnostics n = row_count; return 'ok:' || n;
exception when others then return 'err:' || sqlstate; end $$;
grant execute on function try_exec(text) to authenticated, anon;

-- clean state
reset role;
delete from storage.objects where bucket_id='admin-files';
delete from app_private.storage_removal_queue;

-- fixture objects
-- admin-files: old1 (9 days), old2 (8 days), young (6 days)
insert into storage.objects(bucket_id,name,owner_id,metadata,created_at)
values
 ('admin-files','00000000-0000-0000-0000-0000000a1001/'||md5('old1'),'00000000-0000-0000-0000-0000000a1001',
  '{"size":3,"mimetype":"application/octet-stream"}'::jsonb, now()-interval '9 days'),
 ('admin-files','00000000-0000-0000-0000-0000000a1001/'||md5('old2'),'00000000-0000-0000-0000-0000000a1001',
  '{"size":3,"mimetype":"application/octet-stream"}'::jsonb, now()-interval '8 days'),
 ('admin-files','00000000-0000-0000-0000-0000000a1001/'||md5('young'),'00000000-0000-0000-0000-0000000a1001',
  '{"size":3,"mimetype":"application/octet-stream"}'::jsonb, now()-interval '6 days');

-- attachments: x/...
insert into storage.objects(bucket_id,name,owner_id,metadata,created_at)
values
 ('attachments','x/'||md5('att'),'00000000-0000-0000-0000-0000000a1001',
  '{"size":3,"mimetype":"application/octet-stream"}'::jsonb, now()-interval '8 days');

-- avatars: profile/<uid>/...
insert into storage.objects(bucket_id,name,owner_id,metadata,created_at)
values
 ('avatars','profile/00000000-0000-0000-0000-0000000a1001/'||md5('av'),'00000000-0000-0000-0000-0000000a1001',
  '{"size":3,"mimetype":"image/jpeg"}'::jsonb, now()-interval '8 days');

-- 1. queue one
reset role;
select is(app_private.queue_admin_files_expired(1), 1, 'batch 1 queues one');
select is((select count(*) from app_private.storage_removal_queue where bucket='admin-files'), 1::bigint, 'only one queued');
select is((select path from app_private.storage_removal_queue where bucket='admin-files'), '00000000-0000-0000-0000-0000000a1001/'||md5('old1'), 'oldest queued');

-- 2. batch 0 acts as 1
reset role;
select is(app_private.queue_admin_files_expired(0), 1, 'batch 0 queues one');
select is((select count(*) from app_private.storage_removal_queue where bucket='admin-files'), 2::bigint, 'now two queued');
select is((select count(*) from app_private.storage_removal_queue where bucket='admin-files' and path='00000000-0000-0000-0000-0000000a1001/'||md5('old2')), 1::bigint, 'old2 queued');

-- 3. idempotent
reset role;
select is(app_private.queue_admin_files_expired(), 0, 'no new rows queued');
select is((select count(*) from app_private.storage_removal_queue where bucket='admin-files'), 2::bigint, 'still two');

-- 4. other buckets not queued
reset role;
select is((select count(*) from app_private.storage_removal_queue where bucket<>'admin-files'), 0::bigint, 'no other buckets queued');
select is((select count(*) from app_private.storage_removal_queue where bucket='admin-files'), 2::bigint, 'admin-files count 2');
select is((select exists(select 1 from app_private.storage_removal_queue where bucket='admin-files' and path='00000000-0000-0000-0000-0000000a1001/'||md5('young'))), false, 'young not queued');

-- 5. authenticated cannot run
reset role;
select test_as('00000000-0000-0000-0000-0000000a1001','a1000000-0000-0000-0000-000000000001');
select is(try_exec('select app_private.queue_admin_files_expired()'), 'err:42501', 'authenticated denied');

-- 6. sweeper_claim
reset role;
insert into app_private.storage_removal_queue(bucket,path) values
 ('admin-files','z/1'),
 ('attachments','z/2'),
 ('avatars','z/3'),
 ('link-previews','z/4'),
 ('other-bucket','z/5'),
 ('chat-media','z/6');

reset role;
set local role service_role;
select is((select array_agg(distinct bucket order by bucket) from public.sweeper_claim(100)), array['admin-files','attachments','avatars','link-previews']::text[], 'sweeper_claim hands out only the four buckets');
select is((select count(*) from public.sweeper_claim(100) where path in ('z/5','z/6')), 0::bigint, 'other buckets not returned');
reset role;
select is((select count(*) from app_private.storage_removal_queue where bucket in ('other-bucket','chat-media')), 2::bigint, 'other buckets stay queued');

-- 7. authenticated cannot claim
reset role;
select test_as('00000000-0000-0000-0000-0000000a1001','a1000000-0000-0000-0000-000000000001');
select is(try_exec('select * from public.sweeper_claim(10)'), 'err:42501', 'authenticated denied');

select * from finish();
rollback;
