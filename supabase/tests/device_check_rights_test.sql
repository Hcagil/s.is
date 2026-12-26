begin;
select plan(19);

create or replace function test_as(uid uuid, sid text) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', uid, 'role', 'authenticated', 'email',
      (select email from auth.users where id = uid), 'session_id', sid)::text, true);
  set local role authenticated;
end $$;

-- users
insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data) values
  ('00000000-0000-0000-0000-0000000d1001','owner@mail.test',now(),'{}'),
  ('00000000-0000-0000-0000-0000000d1002','listed2@mail.test',now(),'{}'),
  ('00000000-0000-0000-0000-0000000d1003','member3@mail.test',now(),'{}'),
  ('00000000-0000-0000-0000-0000000d1004','listed4@mail.test',now(),'{}'),
  ('00000000-0000-0000-0000-0000000d1005','bridge5@mail.test',now(),'{}');

-- allowlist
insert into app_private.allowlist(email) values
  ('owner@mail.test'),
  ('listed2@mail.test'),
  ('member3@mail.test'),
  ('listed4@mail.test'),
  ('bridge5@mail.test');

-- owners
insert into app_private.owners(user_id) values ('00000000-0000-0000-0000-0000000d1001');

-- device_check_users
insert into app_private.device_check_users(user_id) values
  ('00000000-0000-0000-0000-0000000d1002'),
  ('00000000-0000-0000-0000-0000000d1004'),
  ('00000000-0000-0000-0000-0000000d1005');

-- sessions
insert into auth.sessions (id,user_id,created_at,updated_at) values
  ('d1000000-0000-0000-0000-000000000001','00000000-0000-0000-0000-0000000d1001', now(), now()),
  ('d1000000-0000-0000-0000-000000000002','00000000-0000-0000-0000-0000000d1002', now(), now()),
  ('d1000000-0000-0000-0000-000000000003','00000000-0000-0000-0000-0000000d1003', now(), now()),
  ('d1000000-0000-0000-0000-000000000004','00000000-0000-0000-0000-0000000d1004', now(), now()),
  ('d1000000-0000-0000-0000-000000000005','00000000-0000-0000-0000-0000000d1005', now(), now());

-- activate sessions
select test_as('00000000-0000-0000-0000-0000000d1001','d1000000-0000-0000-0000-000000000001'); select public.activate_session(); reset role;
select test_as('00000000-0000-0000-0000-0000000d1002','d1000000-0000-0000-0000-000000000002'); select public.activate_session(); reset role;
select test_as('00000000-0000-0000-0000-0000000d1003','d1000000-0000-0000-0000-000000000003'); select public.activate_session(); reset role;
select test_as('00000000-0000-0000-0000-0000000d1004','d1000000-0000-0000-0000-000000000004'); select public.activate_session(); reset role;
select test_as('00000000-0000-0000-0000-0000000d1005','d1000000-0000-0000-0000-000000000005'); select public.activate_session(); reset role;

-- 1 owner true
select test_as('00000000-0000-0000-0000-0000000d1001','d1000000-0000-0000-0000-000000000001');
select is(public.device_check_allowed(), true, '1 owner true');
reset role;

-- 2 listed user 2 true
select test_as('00000000-0000-0000-0000-0000000d1002','d1000000-0000-0000-0000-000000000002');
select is(public.device_check_allowed(), true, '2 listed user 2 true');
reset role;

-- 3 user 3 false
select test_as('00000000-0000-0000-0000-0000000d1003','d1000000-0000-0000-0000-000000000003');
select is(public.device_check_allowed(), false, '3 user 3 false');
reset role;

-- 4 user 4 true (control)
select test_as('00000000-0000-0000-0000-0000000d1004','d1000000-0000-0000-0000-000000000004');
select is(public.device_check_allowed(), true, '4 user 4 true (control)');
reset role;

-- delete allowlist for user 4
delete from app_private.allowlist where email = 'listed4@mail.test';

-- 5 user 4 false
select test_as('00000000-0000-0000-0000-0000000d1004','d1000000-0000-0000-0000-000000000004');
select is(public.device_check_allowed(), false, '5 user 4 false after allowlist removal');
reset role;

-- 6 user 5 true (control)
select test_as('00000000-0000-0000-0000-0000000d1005','d1000000-0000-0000-0000-000000000005');
select is(public.device_check_allowed(), true, '6 user 5 true (control)');
reset role;

-- insert bridge
insert into app_private.admin_view_bridge(user_id) values ('00000000-0000-0000-0000-0000000d1005');

-- 7 user 5 false
select test_as('00000000-0000-0000-0000-0000000d1005','d1000000-0000-0000-0000-000000000005');
select is(public.device_check_allowed(), false, '7 user 5 false after bridge');
reset role;

-- 8 foreign session
select test_as('00000000-0000-0000-0000-0000000d1002','d1000000-0000-0000-0000-000000000001');
select is(public.device_check_allowed(), false, '8 foreign session false');
reset role;

-- 9 claims without session_id
select set_config('request.jwt.claims',
  json_build_object('sub', '00000000-0000-0000-0000-0000000d1002','role','authenticated')::text, true);
set local role authenticated;
select is(public.device_check_allowed(), false, '9 claims without session_id false');
reset role;

-- 10 empty claims
select set_config('request.jwt.claims', '', true);
set local role authenticated;
select is(public.device_check_allowed(), false, '10 empty claims false');
reset role;

-- 11 replace session for user 2
insert into auth.sessions (id,user_id,created_at,updated_at) values
  ('d1000000-0000-0000-0000-000000000006','00000000-0000-0000-0000-0000000d1002',
   now() + interval '1 minute', now() + interval '1 minute');
select test_as('00000000-0000-0000-0000-0000000d1002','d1000000-0000-0000-0000-000000000006');
select public.activate_session(); reset role;
-- old session
select test_as('00000000-0000-0000-0000-0000000d1002','d1000000-0000-0000-0000-000000000002');
select is(public.device_check_allowed(), false, '11 old session false');
reset role;
-- new session
select test_as('00000000-0000-0000-0000-0000000d1002','d1000000-0000-0000-0000-000000000006');
select is(public.device_check_allowed(), true, '12 new session true');
reset role;

-- 13 revoke new session
delete from auth.sessions where id = 'd1000000-0000-0000-0000-000000000006';
select test_as('00000000-0000-0000-0000-0000000d1002','d1000000-0000-0000-0000-000000000006');
select is(public.device_check_allowed(), false, '13 revoked session false');
reset role;

-- 14 owner replaced
insert into auth.sessions (id,user_id,created_at,updated_at) values
  ('d1000000-0000-0000-0000-000000000007','00000000-0000-0000-0000-0000000d1001',
   now() + interval '1 minute', now() + interval '1 minute');
select test_as('00000000-0000-0000-0000-0000000d1001','d1000000-0000-0000-0000-000000000007');
select public.activate_session(); reset role;
-- old session
select test_as('00000000-0000-0000-0000-0000000d1001','d1000000-0000-0000-0000-000000000001');
select is(public.device_check_allowed(), false, '14 old owner session false');
reset role;

-- 15 anon throws
set local role anon;
select throws_ok($$select public.device_check_allowed()$$, '42501', null, '15 anon cannot run it');
reset role;

-- 16 throws on device_check_users select
select test_as('00000000-0000-0000-0000-0000000d1003','d1000000-0000-0000-0000-000000000003');
select throws_ok($$select * from app_private.device_check_users$$, '42501', null, '16 select denied');
reset role;

-- 17 throws on insert
select test_as('00000000-0000-0000-0000-0000000d1003','d1000000-0000-0000-0000-000000000003');
select throws_ok($$insert into app_private.device_check_users(user_id) values ('00000000-0000-0000-0000-0000000d1003')$$, '42501', null, '17 insert denied');
reset role;

-- 18 throws on delete
select test_as('00000000-0000-0000-0000-0000000d1003','d1000000-0000-0000-0000-000000000003');
select throws_ok($$delete from app_private.device_check_users where user_id = '00000000-0000-0000-0000-0000000d1003'$$, '42501', null, '18 delete denied');
reset role;

-- 19 throws on update
select test_as('00000000-0000-0000-0000-0000000d1003','d1000000-0000-0000-0000-000000000003');
select throws_ok($$update app_private.device_check_users set user_id = user_id$$, '42501', null, '19 update denied');
reset role;

select * from finish(); rollback;
