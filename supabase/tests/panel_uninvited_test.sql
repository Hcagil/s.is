begin;
select plan(14);

-- helper functions (same as in panel_storage_and_end_test.sql)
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
create or replace function u(x text) returns uuid language sql immutable as $$ select ('00000000-0000-0000-0000-000000000' || x)::uuid $$;
create or replace function as_x(x text) returns void language sql as $$ select test_as(u(x), 'a1000000-0000-0000-0000-000000000' || x) $$;
grant execute on function test_as(uuid,text), try_exec(text), bytes(int), k(text), u(text), as_x(text) to authenticated, anon;

-- create state helper
create or replace function state(x text) returns text language sql as $$ 
select format('right=%s keys=%s items=%s queued=%s',
  (select count(*) from app_private.person_rights where user_id = u(x) and right_name='panel'),
  (select coalesce(sum((phone_pub is not null)::int + (computer_pub is not null)::int),0) from app_private.panel_keys where person_uid = u(x)),
  (select count(*) from app_private.panel_items where person_uid = u(x)),
  (select count(*) from app_private.storage_removal_queue where path like u(x)::text || '/%')
) $$;

-- users and allowlist
insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data)
 select u(x), x || '@mail.test', now(), json_build_object('full_name', x)::jsonb
 from unnest(array['d11','d12','d21','d22','d31','d32','d41','d42','d51','d52','d61']) x;
insert into app_private.allowlist(email)
 select x || '@mail.test' from unnest(array['d11','d12','d21','d22','d31','d32','d41','d42','d51','d52']) x; -- d61 not invited

-- sessions
insert into auth.sessions (id,user_id,created_at,updated_at)
 select ('a1000000-0000-0000-0000-000000000' || x)::uuid, u(x), now(), now()
 from unnest(array['d11','d12','d21','d22','d31','d32','d41','d42','d51','d52','d61']) x;

-- activate sessions for all except d61
select as_x('d11'); select public.activate_session(); reset role;
select as_x('d12'); select public.activate_session(); reset role;
select as_x('d21'); select public.activate_session(); reset role;
select as_x('d22'); select public.activate_session(); reset role;
select as_x('d31'); select public.activate_session(); reset role;
select as_x('d32'); select public.activate_session(); reset role;
select as_x('d41'); select public.activate_session(); reset role;
select as_x('d42'); select public.activate_session(); reset role;
select as_x('d51'); select public.activate_session(); reset role;
select as_x('d52'); select public.activate_session(); reset role;
-- d61 session not activated

-- panel_people pairs
insert into app_private.panel_people(bridge_uid, person_uid)
 values (u('d12'), u('d11')),
        (u('d22'), u('d21')),
        (u('d32'), u('d31')),
        (u('d42'), u('d41')),
        (u('d52'), u('d51'));

-- person rights
insert into app_private.person_rights(user_id, right_name)
 values (u('d11'),'panel'),
        (u('d21'),'panel'),
        (u('d31'),'panel'),
        (u('d41'),'panel'),
        (u('d51'),'panel');

-- helper up function
create or replace function up(bkt text, folder text, leaf text, mime text) returns void language plpgsql as $$
declare r text;
begin
 r := try_exec(format('insert into storage.objects(bucket_id,name,owner_id,metadata) values (%L,%L,(select auth.uid())::text,%L::jsonb)', bkt, u(folder)::text || '/' || leaf, json_build_object('size', 3, 'mimetype', mime)::text));
 if r <> 'ok:1' then raise exception 'upload %: %', leaf, r; end if;
end $$;
grant execute on function up(text,text,text,text) to authenticated, anon;

-- perform actions for each pair
-- d11/d12
select as_x('d11'); select public.panel_set_phone_key(k('01')); reset role;
select as_x('d12'); select public.panel_bridge_set_key(k('02')); reset role;
select as_x('d11'); select public.panel_send((select epoch from public.panel_state()),1,bytes(1073),'send'); 
select up('panel-pictures','d11',repeat('a',32),'application/octet-stream'); reset role;
select as_x('d12'); select public.panel_bridge_put((select epoch from public.panel_bridge_state()),1,bytes(1073)); 
select up('panel-files','d11',repeat('b',32),'application/octet-stream'); reset role;

-- d21/d22
select as_x('d21'); select public.panel_set_phone_key(k('01')); reset role;
select as_x('d22'); select public.panel_bridge_set_key(k('02')); reset role;
select as_x('d21'); select public.panel_send((select epoch from public.panel_state()),1,bytes(1073),'send'); 
select up('panel-pictures','d21',repeat('a',32),'application/octet-stream'); reset role;
select as_x('d22'); select public.panel_bridge_put((select epoch from public.panel_bridge_state()),1,bytes(1073)); 
select up('panel-files','d21',repeat('b',32),'application/octet-stream'); reset role;

-- d31/d32
select as_x('d31'); select public.panel_set_phone_key(k('01')); reset role;
select as_x('d32'); select public.panel_bridge_set_key(k('02')); reset role;
select as_x('d31'); select public.panel_send((select epoch from public.panel_state()),1,bytes(1073),'send'); 
select up('panel-pictures','d31',repeat('a',32),'application/octet-stream'); reset role;
select as_x('d32'); select public.panel_bridge_put((select epoch from public.panel_bridge_state()),1,bytes(1073)); 
select up('panel-files','d31',repeat('b',32),'application/octet-stream'); reset role;

-- d41/d42
select as_x('d41'); select public.panel_set_phone_key(k('01')); reset role;
select as_x('d42'); select public.panel_bridge_set_key(k('02')); reset role;
select as_x('d41'); select public.panel_send((select epoch from public.panel_state()),1,bytes(1073),'send'); 
select up('panel-pictures','d41',repeat('a',32),'application/octet-stream'); reset role;
select as_x('d42'); select public.panel_bridge_put((select epoch from public.panel_bridge_state()),1,bytes(1073)); 
select up('panel-files','d41',repeat('b',32),'application/octet-stream'); reset role;

-- d51/d52
select as_x('d51'); select public.panel_set_phone_key(k('01')); reset role;
select as_x('d52'); select public.panel_bridge_set_key(k('02')); reset role;
select as_x('d51'); select public.panel_send((select epoch from public.panel_state()),1,bytes(1073),'send'); 
select up('panel-pictures','d51',repeat('a',32),'application/octet-stream'); reset role;
select as_x('d52'); select public.panel_bridge_put((select epoch from public.panel_bridge_state()),1,bytes(1073)); 
select up('panel-files','d51',repeat('b',32),'application/octet-stream'); reset role;

-- precondition assertions
select is(state('d11'), 'right=1 keys=2 items=2 queued=0', 'd11 intact');
select is(state('d21'), 'right=1 keys=2 items=2 queued=0', 'd21 intact');
select is(state('d31'), 'right=1 keys=2 items=2 queued=0', 'd31 intact');
select is(state('d41'), 'right=1 keys=2 items=2 queued=0', 'd41 intact');
select is(state('d51'), 'right=1 keys=2 items=2 queued=0', 'd51 intact');

-- 6: email change to uninvited
update auth.users set email='d21new@mail.test' where id=u('d21');
select is(state('d21'), 'right=0 keys=0 items=0 queued=2', 'd21 ended after email change');

-- 7: email change + remove from allowlist
update auth.users set email='d11new@mail.test' where id=u('d11');
delete from app_private.allowlist where email='d11@mail.test';
select is(state('d11'), 'right=0 keys=0 items=0 queued=2', 'd11 ended after removal');

-- 8: re-invite but no right back
insert into app_private.allowlist(email) values('d11new@mail.test');
select is(state('d11'), 'right=0 keys=0 items=0 queued=2', 'd11 still ended after re-invite');

-- 9: invite new email and change email to that
insert into app_private.allowlist(email) values('d31new@mail.test');
update auth.users set email='d31new@mail.test' where id=u('d31');
select is(state('d31'), 'right=1 keys=2 items=2 queued=0', 'd31 intact after re-invite and email change');

-- 10: remove original allowlist email
delete from app_private.allowlist where email='d31@mail.test';
select is(state('d31'), 'right=1 keys=2 items=2 queued=0', 'd31 still intact after removing old email');

-- 11: remove allowlist for d51
delete from app_private.allowlist where email='d51@mail.test';
select is(state('d51'), 'right=0 keys=0 items=0 queued=2', 'd51 ended after removal');

-- 12: holder never invited
insert into app_private.allowlist(email) values('spare@mail.test');
-- The database refuses this grant (PNLG1), so it goes past the check with triggers off: d61 must hold a right without an invite.
-- The hourly sweep of such a right is in panel_right_sweep_test.sql (it commits per person, so it cannot run inside this transaction).
set local session_replication_role = replica;
insert into app_private.person_rights(user_id,right_name) values(u('d61'),'panel');
set local session_replication_role = origin;
select is((select count(*)::int from app_private.person_rights where user_id=u('d61')), 1, 'd61 holds a right without an invite');
delete from app_private.allowlist where email='spare@mail.test';
select is((select count(*)::int from app_private.person_rights where user_id=u('d61')), 0, 'd61 lost right after allowlist removal');

-- 13: untouched
select is(state('d41'), 'right=1 keys=2 items=2 queued=0', 'd41 still intact');

select * from finish();
rollback;
