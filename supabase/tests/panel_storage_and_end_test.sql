begin;
select plan(31);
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
create function up(bkt text, folder text, leaf text, mime text) returns text language sql as $$ select try_exec(format('insert into storage.objects(bucket_id,name,owner_id,metadata) values (%L,%L,(select auth.uid())::text,%L::jsonb)', bkt, u(folder)::text || '/' || leaf, json_build_object('size', 3, 'mimetype', mime)::text)) $$;
create function seen(bkt text) returns text language sql as $$ select try_exec(format('select 1 from storage.objects where bucket_id = %L', bkt)) $$;
create function hear(t text) returns boolean language plpgsql security invoker as $$ begin perform set_config('realtime.topic', t, true); return exists (select 1 from realtime.messages m where m.extension = 'broadcast' and m.event = 'fixture'); end $$;
grant execute on function up(text,text,text,text), seen(text), hear(text) to authenticated, anon;
insert into realtime.messages (topic, extension, payload, event, private) values ('panel:' || u('b11'), 'broadcast', '{}'::jsonb, 'fixture', true);
select as_x('b11'); select is(up('panel-pictures','b11',repeat('a',32),'application/octet-stream'), 'ok:1', 'the person uploads a picture'); select is(up('panel-pictures','b21',repeat('b',32),'application/octet-stream'), 'err:42501', 'not into another folder'); select is(up('panel-files','b11',repeat('c',32),'application/octet-stream'), 'err:42501', 'the person cannot upload a file'); select is(up('panel-pictures','b11','photo.jpg','application/octet-stream'), 'err:42501', 'a free name is refused'); select is(up('panel-pictures','b11',repeat('d',32),'image/jpeg'), 'err:42501', 'another mime type is refused'); select is(up('admin-files','b11',repeat('e',32),'application/octet-stream'), 'err:42501', 'no upload into the owner bucket'); reset role;
select as_x('b12'); select is(up('panel-files','b11',repeat('1',32),'application/octet-stream'), 'ok:1', 'the computer uploads a file'); select is(up('panel-files','b21',repeat('2',32),'application/octet-stream'), 'err:42501', 'the computer not into another folder'); select is(up('panel-pictures','b11',repeat('3',32),'application/octet-stream'), 'err:42501', 'the computer cannot upload a picture'); select is(seen('panel-pictures'), 'ok:1', 'the computer reads the picture'); reset role;
select as_x('b11'); select is(seen('panel-files'), 'ok:1', 'the person reads the file'); select is(try_exec($q$update storage.objects set metadata = '{}'::jsonb where bucket_id in ('panel-files','panel-pictures')$q$), 'ok:0', 'no overwrite'); select ok(hear('panel:' || u('b11')), 'the person hears its channel'); reset role;

select as_x('b21'); select is(seen('panel-files'), 'ok:0', 'b21 sees no file'); select is(seen('panel-pictures'), 'ok:0', 'b21 sees no picture'); select is(hear('panel:' || u('b11')), false, 'b21 hears nothing'); reset role;
select as_x('b22'); select is(seen('panel-files'), 'ok:0', 'b22 sees no file'); select is(hear('panel:' || u('b11')), false, 'b22 hears nothing'); reset role;
select as_x('b01'); select is(seen('panel-files'), 'ok:0', 'the owner sees no file'); select is(hear('panel:' || u('b11')), false, 'the owner hears nothing'); reset role;
select as_x('b31'); select is(seen('panel-pictures'), 'ok:0', 'no right sees no picture'); select is(hear('panel:' || u('b11')), false, 'no right hears nothing'); reset role;
update app_private.panel_items set created_at = now();
select as_x('b11'); select public.panel_set_phone_key(k('01')); reset role;
select as_x('b12'); select public.panel_bridge_set_key(k('02')); reset role;
select as_x('b11'); select public.panel_send((select epoch from public.panel_state()),1,bytes(1073),'send'); select public.panel_send((select epoch from public.panel_state()),2,bytes(1073),'send'); reset role;
update app_private.panel_items set created_at = now() - interval '8 days' where seq = 1;
update storage.objects set created_at = now() - interval '8 days' where bucket_id = 'panel-files';
select app_private.cleanup_panel();
select is((select string_agg(seq::text, ',') from app_private.panel_items where person_uid = u('b11')), '2', 'the eight day old row goes, the new one stays');
select is((select count(*)::int from app_private.storage_removal_queue where bucket = 'panel-files'), 1, 'the old file is queued');
select is((select count(*)::int from app_private.storage_removal_queue where bucket = 'panel-pictures'), 0, 'the new picture stays');
select as_x('b12'); reset role; select is(app_private.has_app_access(), false, 'a computer account has no app access'); delete from auth.users where id = u('b11');
select is((select count(*)::int from app_private.panel_items where person_uid = u('b11')) + (select count(*)::int from app_private.panel_keys where person_uid = u('b11')) + (select count(*)::int from app_private.panel_people where person_uid = u('b11')) + (select count(*)::int from app_private.person_rights where user_id = u('b11')), 0, 'a deleted account leaves no rows, keys or rights');
select is((select count(*)::int from app_private.storage_removal_queue where bucket = 'panel-pictures'), 1, 'its picture is queued');
select as_x('b12'); select is(try_exec('select * from public.panel_bridge_take(0)'), 'err:42501', 'its computer is refused'); reset role;
delete from auth.users where id = u('b22');
select is((select count(*)::int from app_private.panel_people where bridge_uid = u('b22')), 0, 'a deleted computer account is unlinked');
select as_x('b12'); select is(try_exec('select * from public.conversations'), 'ok:0', 'a computer account sees no chats'); reset role;

select * from finish();
rollback;
