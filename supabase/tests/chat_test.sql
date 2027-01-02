begin;
select plan(37);

-- fixtures: two allowlisted members (ann, bob) and one stranger -------------
insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data) values
  ('00000000-0000-0000-0000-0000000000a1', 'ann@example.com', now(), '{"full_name":"Ann"}'),
  ('00000000-0000-0000-0000-0000000000b1', 'bob@example.com', now(), '{"full_name":"Bob"}'),
  ('00000000-0000-0000-0000-0000000000c1', 'cat@example.com', now(), '{"full_name":"Cat"}'),
  ('00000000-0000-0000-0000-0000000000d1', 'dan@example.com', now(), '{"full_name":"Dan"}');
insert into app_private.allowlist(email) values ('ann@example.com'), ('bob@example.com'), ('dan@example.com');
-- v0.22.0: starting a conversation needs reach. Seed exactly the pairs the
-- fixtures start, as tag finds (not contacts, which would also open rows and
-- pictures and hide regressions elsewhere).
insert into app_private.tag_finds(finder, found_id) values
  ('00000000-0000-0000-0000-0000000000d1', '00000000-0000-0000-0000-0000000000b1'),
  ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000b1'),
  ('00000000-0000-0000-0000-0000000000a1', '00000000-0000-0000-0000-0000000000c1');
insert into auth.sessions (id, user_id, created_at, updated_at) values
  ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', '00000000-0000-0000-0000-0000000000a1', now(), now()),
  ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', '00000000-0000-0000-0000-0000000000b1', now(), now()),
  ('cccccccc-cccc-cccc-cccc-cccccccccccc', '00000000-0000-0000-0000-0000000000c1', now(), now()),
  ('dddddddd-dddd-dddd-dddd-dddddddddddd', '00000000-0000-0000-0000-0000000000d1', now(), now());

create or replace function test_as(uid uuid, sid text) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', uid, 'role', 'authenticated',
      'email', (select email from auth.users where id = uid), 'session_id', sid)::text, true);
  execute 'set local role authenticated';
end $$;

-- ann and bob each claim their device
select test_as('00000000-0000-0000-0000-0000000000a1', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa');
select is(public.activate_session(), true, 'ann is active');
reset role;
select test_as('00000000-0000-0000-0000-0000000000b1', 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb');
select is(public.activate_session(), true, 'bob is active');
reset role;
select test_as('00000000-0000-0000-0000-0000000000d1', 'dddddddd-dddd-dddd-dddd-dddddddddddd');
select is(public.activate_session(), true, 'dan is active');
reset role;

-- 1 anonymous reaches nothing ----------------------------------------------
set local role anon;
select throws_ok($$select count(*) from public.messages$$, '42501', null, 'anon cannot read messages');
select throws_ok($$select count(*) from public.conversations$$, '42501', null, 'anon cannot read conversations');
select throws_ok($$select count(*) from public.conversation_members$$, '42501', null, 'anon cannot read conversation_members');
select throws_ok($$select public.start_direct_conversation('00000000-0000-0000-0000-0000000000b1')$$,
                 'permission denied for function start_direct_conversation', 'anon cannot start a conversation');
reset role;

-- 2 ann starts a chat with bob ---------------------------------------------
select test_as('00000000-0000-0000-0000-0000000000a1', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa');
select lives_ok($$select public.start_direct_conversation('00000000-0000-0000-0000-0000000000b1')$$,
                'ann starts a conversation with bob');
select is((select count(*) from public.conversations), 1::bigint, 'ann sees her conversation');
select is((select count(*) from public.conversation_members), 2::bigint, 'both members are recorded');
-- starting again returns the SAME conversation, never a second one
select is(public.start_direct_conversation('00000000-0000-0000-0000-0000000000b1'),
          (select id from public.conversations), 'starting again reuses the same conversation');
select is((select count(*) from public.conversations), 1::bigint, 'no duplicate 1:1 conversation');
-- a chat with a stranger, or with yourself, is refused
select throws_ok($$select public.start_direct_conversation('00000000-0000-0000-0000-0000000000c1')$$,
                 '42501', null, 'cannot start a conversation with an unallowlisted user');
select throws_ok($$select public.start_direct_conversation('00000000-0000-0000-0000-0000000000a1')$$,
                 '42501', null, 'cannot start a conversation with yourself');
-- ann sends, and cannot forge a sender
insert into public.messages(conversation_id, sender_id, body)
  values ((select id from public.conversations), '00000000-0000-0000-0000-0000000000a1', 'hello bob');
select is((select body from public.messages), 'hello bob', 'ann reads back her message');
select throws_ok(
  format($$insert into public.messages(conversation_id, sender_id, body) values (%L, %L, 'forged')$$,
         (select id from public.conversations), '00000000-0000-0000-0000-0000000000b1'),
  '42501', null, 'cannot send a message as somebody else');
select throws_ok(
  format($$insert into public.messages(conversation_id, sender_id, body, created_at) values (%L, %L, 'backdated', '2000-01-01')$$,
         (select id from public.conversations), '00000000-0000-0000-0000-0000000000a1'),
  '42501', null, 'a member cannot choose created_at');
-- A member may propose the message id (20260928170000_message_client_id.sql):
-- a retried send is then the same row, never a second one. Collisions and
-- every refusal around it are in message_client_id_test.sql.
select lives_ok(
  format($$insert into public.messages(id, conversation_id, sender_id, body) values ('0c11e470-0000-4000-8000-000000000001', %L, %L, 'chosen id')$$,
         (select id from public.conversations), '00000000-0000-0000-0000-0000000000a1'),
  'a member may choose the message id');
select throws_ok($$update public.messages set body = 'edited'$$, '42501', null, 'messages cannot be edited');
select throws_ok($$delete from public.messages$$, '42501', null, 'messages cannot be deleted');
reset role;
-- Captured with RLS bypassed, so the non-member below attacks a real id.
-- Scoped to ann's conversation on purpose: this database is not necessarily
-- empty (the integration tests leave their own rows behind), and an unscoped
-- select here returns more than one row.
create temp table _conv as
  select c.id from public.conversations c
   where exists (
     select 1 from public.conversation_members m
      where m.conversation_id = c.id
        and m.user_id = '00000000-0000-0000-0000-0000000000a1');
grant select on _conv to authenticated;

-- 3 bob, the other member, sees the conversation and the message ------------
select test_as('00000000-0000-0000-0000-0000000000b1', 'bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb');
select is((select count(*) from public.messages), 2::bigint, 'bob reads both messages sent to him');
reset role;

-- 4 the stranger sees nothing, even by guessing the conversation id ---------
select test_as('00000000-0000-0000-0000-0000000000c1', 'cccccccc-cccc-cccc-cccc-cccccccccccc');
select is((select count(*) from public.messages), 0::bigint, 'a non-member reads no messages');
select is((select count(*) from public.conversations), 0::bigint, 'a non-member sees no conversations');
select throws_ok(
  format($$insert into public.messages(conversation_id, sender_id, body) values (%L, %L, 'intruding')$$,
         (select id from _conv), '00000000-0000-0000-0000-0000000000c1'),
  '42501', null, 'a non-member cannot post into a conversation');
reset role;

-- 4b an allowlisted, ACTIVE user who is simply not a member -----------------
-- This is the case that tests the membership half of every policy. With only
-- an unallowlisted stranger, has_app_access() alone satisfies all of it and
-- `and app_private.is_member(...)` could be deleted with the suite still green.
select test_as('00000000-0000-0000-0000-0000000000d1', 'dddddddd-dddd-dddd-dddd-dddddddddddd');
select is((select count(*) from public.conversations), 0::bigint, 'an active non-member sees no conversations');
select is((select count(*) from public.conversation_members), 0::bigint, 'an active non-member sees no membership rows');
select is((select count(*) from public.messages), 0::bigint, 'an active non-member reads no messages');
select throws_ok(
  format($$insert into public.messages(conversation_id, sender_id, body) values (%L, %L, 'gatecrashing')$$,
         (select id from _conv), '00000000-0000-0000-0000-0000000000d1'),
  '42501', null, 'an active non-member cannot post into a conversation');
-- membership is server-authored: neither table accepts a client write at all
select throws_ok($$insert into public.conversations(direct_key) values ('forged')$$,
                 '42501', null, 'a client cannot create a conversation directly');
select throws_ok(
  format($$insert into public.conversation_members(conversation_id, user_id) values (%L, %L)$$,
         (select id from _conv), '00000000-0000-0000-0000-0000000000d1'),
  '42501', null, 'a client cannot add itself to a conversation');
select throws_ok($$truncate public.messages$$, '42501', null, 'messages cannot be truncated');
select throws_ok($$truncate public.conversations$$, '42501', null, 'conversations cannot be truncated');
select throws_ok($$truncate public.conversation_members$$, '42501', null, 'conversation_members cannot be truncated');
select throws_ok($$select app_private.is_member((select id from _conv))$$,
                 '42501', null, 'app_private is unreachable from the client');
reset role;

-- 4c Realtime publishes inserts and updates, never deletes, and only the
-- tables a chat follows ---------------------------------------------------------
-- realtime.apply_rls does not evaluate RLS for DELETE, so a published delete
-- would reach every subscriber regardless of membership. A deletion for
-- everyone is delivered as an UPDATE (the wiped row), which IS published and
-- still respects the read policy per subscriber.
select is((select array_agg(schemaname || '.' || tablename order by tablename)::text
             from pg_publication_tables where pubname = 'supabase_realtime'),
          '{public.locked_poll_votes,public.message_reactions,public.messages,public.poll_options,public.polls}',
          'only messages, message_reactions, polls, poll_options and locked_poll_votes are published to Realtime');
select is((select pubinsert and pubupdate and not pubdelete and not pubtruncate
             from pg_publication where pubname = 'supabase_realtime'),
          true, 'Realtime publishes inserts and updates, never deletes or truncates');

-- 5 losing the active session closes chat too -------------------------------
delete from auth.sessions where id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
select test_as('00000000-0000-0000-0000-0000000000a1', 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa');
select is((select count(*) from public.messages), 0::bigint, 'a revoked session loses chat access');
reset role;

select * from finish();
rollback;
