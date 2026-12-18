begin;
select plan(10);

-- users ----------------------------------------------------
insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data)
  select ('00000000-0000-0000-0000-0000000b800' || n)::uuid,
         w || '@sis.test',
         now(),
         json_build_object('full_name', initcap(w))::jsonb
    from unnest(array['ann','bob']) with ordinality as t(w, n);

-- allowlist ------------------------------------------------
insert into app_private.allowlist(email)
  select email from auth.users where email like '%@sis.test';

-- helper functions -----------------------------------------
create or replace function sc_uid(n int) returns uuid language sql as $$
  select ('00000000-0000-0000-0000-0000000b800' || n)::uuid
$$;
create or replace function sc_sess(n int, phone text) returns uuid language sql as $$
  select ('b8000000-0000-0000-0000-0000000000' || n || phone)::uuid
$$;
create or replace function sc_tok(n int) returns text language sql as $$
  select 'sis-fcm-token-of-member-' || n
$$;
create or replace function sc_dev(n int) returns text language sql as $$
  select encode(extensions.digest(sc_tok(n), 'sha256'), 'hex')
$$;
create or replace function sc_as(n int, phone text) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', sc_uid(n), 'role', 'authenticated',
      'email', (select email from auth.users where id = sc_uid(n)),
      'session_id', sc_sess(n, phone))::text, true);
  execute 'set local role authenticated';
end $$;
create or replace function sc_call(n int, dev text, conv uuid, act text, mid uuid, body text)
returns text language plpgsql as $$
begin
  return public.notification_action(sc_uid(n), dev, conv, act, mid, body);
exception when others then
  return sqlstate;
end $$;
grant execute on function sc_uid(int), sc_sess(int, text), sc_tok(int), sc_dev(int)
  to anon, authenticated, service_role;

-- tag_finds ------------------------------------------------
insert into app_private.tag_finds(finder, found_id)
  select sc_uid(2), id
    from auth.users
   where email like '%@sis.test'
     and id <> sc_uid(2);

-- sessions -------------------------------------------------
insert into auth.sessions (id, user_id, created_at, updated_at)
  select sc_sess(n, 'a'), sc_uid(n), now() - interval '2 hours', now()
    from generate_series(1, 2) n
  union all
  select sc_sess(2, 'b'), sc_uid(2), now(), now();

-- activate sessions and register device tokens -------------
do $$
declare n int;
begin
  for n in 1..2 loop
    perform sc_as(n, 'a');
    if not public.activate_session() then raise exception 'activate % failed', n; end if;
    perform public.register_device_token(sc_tok(n), 'android', true);
    reset role;
  end loop;
end $$;

-- bob starts groups ----------------------------------------
select sc_as(2, 'a');
select isnt(public.start_group_conversation('pgtap-sc-staff', array[sc_uid(1)]), null,
          'bob starts the staff group');
select isnt(public.start_group_conversation('pgtap-sc-normal', array[sc_uid(1)]), null,
          'bob starts the normal group');
reset role;

-- temp tables for groups -----------------------------------
create temp table _staff as
  select id from public.conversations
   where btrim(coalesce(title,'')) = 'pgtap-sc-staff';
create temp table _normal as
  select id from public.conversations
   where btrim(coalesce(title,'')) = 'pgtap-sc-normal';
grant select on _staff, _normal to anon, authenticated, service_role;

-- bob inserts a message into each group --------------------
select sc_as(2, 'a');
insert into public.messages(conversation_id, sender_id, body)
  select id, sc_uid(2), 'pgtap sc message' from _staff;
insert into public.messages(conversation_id, sender_id, body)
  select id, sc_uid(2), 'pgtap sc message' from _normal;
reset role;

-- supabase/tests/sc_part2.sql
-- The second half of the notification_action test, focusing on staff chat behaviour
-- and normal chat behaviour after the first half has set up the environment.

-- 1. Control: staff group, still ordinary
set local role service_role;
select is(
  sc_call(
    1,
    sc_dev(1),
    (select id from _staff),
    'mark_read',
    null,
    null
  ),
  'done',
  'control: ann marks the group read before it is a staff chat'
);

-- 2. Control reply
select is(
  sc_call(
    1,
    sc_dev(1),
    (select id from _staff),
    'reply',
    'b8000000-0000-0000-0000-0000000a0001',
    'hi'
  ),
  'done',
  'control: ann replies in the group before it is a staff chat'
);

-- Reset role to superuser to modify chat properties
reset role;
-- Mark the staff chat as an admin chat
update public.conversations
set admin_chat = true
where id = (select id from _staff);
-- Set ann's last_read_at back to 1 hour ago
update public.conversation_members
set last_read_at = now() - interval '1 hour'
where conversation_id = (select id from _staff)
  and user_id = sc_uid(1);

-- 3. Service role: mark_read on staff chat should be refused
set local role service_role;
select is(
  sc_call(
    1,
    sc_dev(1),
    (select id from _staff),
    'mark_read',
    null,
    null
  ),
  '42501',
  'staff chat: mark_read is refused'
);

-- 4. After reset role, ann's last_read_at should still be 1 hour ago
reset role;
select is(
  (select last_read_at
   from public.conversation_members
   where conversation_id = (select id from _staff)
     and user_id = sc_uid(1)),
  now() - interval '1 hour',
  'staff chat: ann''s last_read_at in _staff is still now() - interval ''1 hour'''
);

-- 5. Service role: reply on staff chat should be refused
set local role service_role;
select is(
  sc_call(
    1,
    sc_dev(1),
    (select id from _staff),
    'reply',
    'b8000000-0000-0000-0000-0000000a0002',
    'hello'
  ),
  '42501',
  'staff chat: reply is refused'
);

-- 6. After reset role, the refused reply should not be stored
reset role;
select is(
  (select count(*)
   from public.messages
   where id = 'b8000000-0000-0000-0000-0000000a0002'),
  0::bigint,
  'staff chat: the refused reply was not stored'
);

-- 7. Service role: mark_read on normal chat should still work
set local role service_role;
select is(
  sc_call(
    1,
    sc_dev(1),
    (select id from _normal),
    'mark_read',
    null,
    null
  ),
  'done',
  'normal chat: mark_read still works'
);

-- 8. Service role: reply on normal chat should still work
select is(
  sc_call(
    1,
    sc_dev(1),
    (select id from _normal),
    'reply',
    'b8000000-0000-0000-0000-0000000a0003',
    'hi'
  ),
  'done',
  'normal chat: reply still works'
);

-- Finish the test
reset role;
select * from finish();
rollback;
