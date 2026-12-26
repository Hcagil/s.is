begin;
select plan(52);

-- Ballots on the locked polls of a 1:1 chat and a group (20261230110000_locked_polls.sql).
--
-- Contract:
--   set_poll_vote_encrypted keeps one row per member and locked message and
--   replaces it in place; the same bytes again change nothing. 42501 for every
--   refusal alike: not a member, message missing, hidden, deleted or not locked,
--   a member without live keys; 22023 for a malformed ciphertext. Clients only
--   read, and only what they may read of the message. Deleting the message
--   for everyone removes its rows. The table holds ids, a time and ciphertext.
--
--   In a group a ballot is locked with the voter's own announced session, which
--   must be current (GKEY1) and handed to every phone (GKEY2), as a message.
--
--   ann, bob  AB, locked    cat  AC with ann, not locked    dee  no keys
--   ann, bob, cat  G, a group

create function u(n text) returns uuid language sql immutable as $$
  select ('00000000-0000-0000-0000-00001d2600' || case n
    when 'ann' then '01' when 'bob' then '02' when 'cat' then '03' when 'dee' then '04' end)::uuid
$$;
create function sid(n text) returns text language sql immutable as $$
  select '1d260000-0000-0000-0000-' || right(u(n)::text, 12)
$$;
create function k(n text) returns text language sql immutable as $$
  select rtrim(replace(encode(sha256(convert_to(n, 'UTF8')), 'base64'), E'\n', ''), '=')
$$;
create function sig(n text) returns text language sql immutable as $$
  select rtrim(replace(encode(sha512(convert_to(n, 'UTF8')), 'base64'), E'\n', ''), '=')
$$;
create function mid(n text) returns uuid language sql immutable as $$ select md5('lp-' || n)::uuid $$;

insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data)
  select u(n), 'lp-' || n || '@mail.test', now(), json_build_object('full_name', initcap(n))::jsonb
    from unnest(array['ann','bob','cat','dee']) n;
insert into app_private.allowlist(email) select email from auth.users where email like 'lp-%@mail.test';
insert into auth.sessions (id, user_id, created_at, updated_at)
  select sid(n)::uuid, u(n), now(), now() from unnest(array['ann','bob','cat','dee']) n;
insert into app_private.tag_finds(finder, found_id) values
  (u('ann'), u('bob')), (u('ann'), u('cat')), (u('ann'), u('dee'));

create function as_(n text, s text default null) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', u(n), 'role', 'authenticated',
      'email', (select email from auth.users where id = u(n)), 'session_id', coalesce(s, sid(n)))::text, true);
  execute 'set local role authenticated';
end $$;
create function try(q text) returns text language plpgsql as $$
begin execute q; return 'ok'; exception when others then return sqlstate; end $$;
create function pub(n text, i text default null) returns text language sql as $$
  select try(format('select public.publish_olm_keys(%L, %L, %L, array[%L], %L)',
    k(coalesce(i, n || '-I')), k(n || '-S'), sig(n), k(n || coalesce(i, '') || '1'), k(n || '-F')))
$$;
create temp table chats(name text primary key, id uuid);
grant select, insert on chats to authenticated;
create function c(n text) returns uuid language sql stable as $$ select id from chats where name = n $$;
create function say(m uuid, b text default 'QUFB', t int default 1) returns text language sql as $$
  select try(format('select public.set_poll_vote_encrypted(%L, %L, %L::smallint)', m, b, t))
$$;
create function locked(id uuid, conv uuid) returns text language sql as $$
  select try(format('insert into public.messages(id, conversation_id, sender_id, body, ciphertext, olm_type)
    values (%L, %L, auth.uid(), ''🔒 Encrypted message'', ''QUFB'', 1)', id, conv))
$$;
create function seen() returns bigint language sql stable as $$ select count(*) from public.locked_poll_votes $$;

do $$
declare n text;
begin
  foreach n in array array['ann','bob','cat','dee'] loop
    perform as_(n);
    perform public.activate_session();
    execute 'reset role';
  end loop;
end $$;

select as_('ann'); select is(pub('ann'), 'ok', 'fixture: ann publishes'); reset role;
select as_('bob'); select is(pub('bob'), 'ok', 'fixture: bob publishes'); reset role;
select as_('cat'); select is(pub('cat'), 'ok', 'fixture: cat publishes'); reset role;
select as_('ann');
insert into chats select 'ab', public.start_direct_conversation(u('bob'));
insert into chats select 'ac', public.start_direct_conversation(u('cat'));
select is(try(format('insert into public.messages(id, conversation_id, sender_id, body) values (%L, %L, auth.uid(), ''hi'')',
  mid('plain'), c('ab'))), 'ok', 'fixture: a message from before the lock');
select is(locked(mid('1'), c('ab')), 'ok', 'fixture: a locked message');
select is(locked(mid('2'), c('ab')), 'ok', 'fixture: another');
reset role;

-- 1 rights --------------------------------------------------------------------
select ok(not has_function_privilege('anon', 'public.set_poll_vote_encrypted(uuid, text, smallint)', 'execute'), 'anon casts nothing');
select ok(has_function_privilege('authenticated', 'public.set_poll_vote_encrypted(uuid, text, smallint)', 'execute'), 'a member may');
select ok(not has_table_privilege(r, 'public.locked_poll_votes', p), r || ' has no ' || p)
  from (values ('authenticated', 'insert'), ('authenticated', 'update'), ('authenticated', 'delete'),
               ('authenticated', 'truncate'), ('anon', 'select'), ('anon', 'insert')) x(r, p);
select ok((select relrowsecurity from pg_class where oid = 'public.locked_poll_votes'::regclass), 'row level security is on');
select is((select count(*)::int from pg_publication_tables where pubname = 'supabase_realtime' and tablename = 'locked_poll_votes'), 1, 'it is live');
select is((select string_agg(column_name, ',' order by ordinal_position) from information_schema.columns where table_schema = 'public' and table_name = 'locked_poll_votes'),
  'message_id,user_id,conversation_id,ciphertext,olm_type,updated_at', 'and has no place for anything readable');

-- 2 casting -------------------------------------------------------------------
select as_('bob');
select is(say(mid('1'), 'Qk9C', 0), 'ok', 'bob casts');
reset role;
update public.locked_poll_votes set updated_at = now() - interval '1 minute';
select as_('bob');
select is(say(mid('1'), 'Qk9C', 0), 'ok', 'the same bytes again are fine');
select ok((select updated_at < now() from public.locked_poll_votes), 'and change nothing');
select is(say(mid('1'), 'Qk9CMg', 1), 'ok', 'other bytes');
select results_eq('select message_id, user_id, conversation_id, ciphertext, olm_type::int, updated_at = now() from public.locked_poll_votes',
  format('values (%L::uuid, %L::uuid, %L::uuid, %L, 1, true)', mid('1'), u('bob'), c('ab'), 'Qk9CMg'), 'replace the row');
select is(say(mid('1'), ''), '22023', 'an empty ciphertext is refused');
select is(say(mid('1'), null), '22023', 'none too');
select is(say(mid('1'), repeat('A', 1025)), '22023', 'and one too long');
select is(say(mid('1'), 'QUFB', 3), '22023', 'and an unknown type');
select is(say(mid('1'), k('s') || ':QUFB', 2), '22023', 'or a group''s here');
select is(say(mid('1'), 'QUFB', null), '22023', 'or none');
select is(say(mid('plain')), '42501', 'a message that is not locked takes none');
select is(say(gen_random_uuid()), '42501', 'nor does one that does not exist');
reset role;
select as_('ann');
select is(say(mid('1'), 'QU5O'), 'ok', 'ann casts on her own poll');
select is(seen(), 2::bigint, 'and reads both rows');
reset role;

-- 3 strangers -----------------------------------------------------------------
select as_('cat');
select is(seen(), 0::bigint, 'cat reads nothing');
select is(say(mid('1')), '42501', 'and casts nothing');
reset role;

-- 4 hidden, keys gone, deleted --------------------------------------------------
insert into app_private.message_hides(user_id, message_id) values (u('bob'), mid('1'));
select as_('bob');
select is(seen(), 0::bigint, 'a message bob hid shows him no ballots');
select is(say(mid('1')), '42501', 'and takes none from him');
reset role;
delete from app_private.message_hides where user_id = u('bob');
create temp table kept as select * from app_private.olm_devices where user_id = u('bob');
delete from app_private.olm_devices where user_id = u('bob');
select as_('ann');
select is(say(mid('1'), 'QU5OMg'), '42501', 'nothing while bob''s phone has no keys');
reset role;
insert into app_private.olm_devices select * from kept;
select as_('ann');
select is(say(mid('2')), 'ok', 'fixture: a ballot on the other message');
select is(try(format('select public.delete_message(%L)', mid('1'))), 'ok', 'ann deletes the poll');
select is(say(mid('1')), '42501', 'it takes no more ballots');
reset role;
select is((select string_agg(message_id::text, ',') from public.locked_poll_votes where conversation_id = c('ab')), mid('2')::text,
  'its ballots are gone, those of the other message are not');

-- 5 a group --------------------------------------------------------------------
create function share(variadic who text[]) returns jsonb language sql stable as $$
  select coalesce(jsonb_agg(jsonb_build_object('user_id', u(n), 'identity_key', k(n || '-I'),
           'ciphertext', 'S2V5', 'olm_type', 1)), '[]'::jsonb) from unnest(who) n
$$;
create function gsay(m uuid, s text, b text default 'QUFB', t int default 2) returns text language sql as $$
  select say(m, k(s) || ':' || b, t)
$$;
do $$
declare n text;
begin
  foreach n in array array['ann','bob','cat'] loop
    perform as_(n); perform public.set_lock_level(3::smallint); execute 'reset role';
  end loop;
end $$;
select as_('ann');
insert into chats select 'g', public.start_group_conversation('Lunch', array[u('bob'), u('cat')]);
select public.start_group_session(c('g'), k('s-ann'), sig('s-ann'), share('bob', 'cat'));
insert into public.messages(id, conversation_id, sender_id, body, ciphertext, olm_type)
  values (mid('g'), c('g'), auth.uid(), '🔒 Encrypted message', k('s-ann') || ':TWVn', 2);
select is(gsay(mid('g'), 's-ann'), 'ok', 'ann casts in the group');
reset role;
select as_('bob');
select is(gsay(mid('g'), 's-ann'), '42501', 'bob cannot cast with ann''s session');
select is(say(mid('g'), 'QUFB', 1), '22023', 'nor with a ballot for one phone');
select public.start_group_session(c('g'), k('s-bob'), sig('s-bob'), share('ann'));
select is(gsay(mid('g'), 's-bob'), 'GKEY2', 'his waits until every phone has the key');
select public.share_group_keys(k('s-bob'), share('cat'));
select is(gsay(mid('g'), 's-bob'), 'ok', 'and then goes');
reset role;
select as_('cat');
select is(seen(), 2::bigint, 'cat reads both');
reset role;
select as_('dee');
select is(seen(), 0::bigint, 'who is not in the group reads none');
select is(gsay(mid('g'), 's-bob'), '42501', 'and casts none');
reset role;
select as_('ann');
select public.remove_member(c('g'), u('cat'));
reset role;
select as_('bob');
select is(gsay(mid('g'), 's-bob', 'QkJC'), 'GKEY1', 'after cat left the old session is refused');
select is(gsay(mid('g'), 's-bob'), 'ok', 'a retry of the stored ballot is not');
reset role;
select as_('cat');
select is(seen(), 0::bigint, 'cat reads none any more');
reset role;

select * from finish();
rollback;
