begin;
select plan(5);
create function u(x text) returns uuid language sql immutable as $$ select ('00000000-0000-0000-0000-000000000' || x)::uuid $$;
insert into auth.users (id,email,email_confirmed_at,raw_user_meta_data) select u(x), x||'@sis.test', now(), '{}' from unnest(array['d41','d42','d43']) x;
create temp table g(name text primary key, id uuid);
with c as (insert into public.conversations(title,created_at) values ('G1', now()-interval '200 days') returning id) insert into g select 'G1', id from c;
with c as (insert into public.conversations(title,created_at) values ('G2', now()-interval '200 days') returning id) insert into g select 'G2', id from c;
insert into public.conversation_members(conversation_id,user_id,role,joined_at,history_from,left_at,left_reason)
  select g.id, u(m.who), 'member', now()-interval '200 days', '-infinity', null, null
  from g join (values ('G1','d42'), ('G2','d42'), ('G2','d43')) m(name,who) on m.name = g.name;
insert into public.messages(conversation_id,sender_id,body,created_at) select g.id, u('d43'), 'x', now()-interval '150 days' from g;
select app_private.cleanup_empty_groups(100);
select is((select count(*)::int from app_private.group_cleanup_log where conversation_id in (select id from g)), 0, 'while d42 is an ordinary account both groups stay');
insert into app_private.panel_people(bridge_uid,person_uid) values (u('d42'), u('d41'));
select app_private.cleanup_empty_groups(100);
select is((select count(*)::int from app_private.group_cleanup_log where conversation_id = (select id from g where name='G1')), 1, 'a group with only a computer account left is cleaned');
select is((select count(*)::int from public.messages where conversation_id = (select id from g where name='G1')), 0, 'its messages are gone');
select is((select count(*)::int from app_private.group_cleanup_log where conversation_id = (select id from g where name='G2')), 0, 'a group with a person stays');
select is((select count(*)::int from public.messages where conversation_id = (select id from g where name='G2')), 1, 'its message stays');
select * from finish();
rollback;
