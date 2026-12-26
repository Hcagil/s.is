begin;
select plan(76);

-- Locked groups (20261230130000_group_locking.sql).
--
-- Contract:
--   A group of people is locked once everyone signed in has an app at level 3;
--   the first locked message sets encrypted_at and nothing plain gets in after.
--   A message needs the sender's own announced session, made after the last
--   member left (else GKEY1) and handed to every phone that can open it (else
--   GKEY2). Keys go only to the current phones of current members, are listed
--   only for that phone and lose their ciphertext once kept. A member may ask
--   for the key of a message they may read; only the maker is asked and only the
--   maker can answer. No bot gets in.
--
--   ann admin, bob, cat   the group    dee joins later    eve outsider
--   old  app at level 2 in group G2    bot  enabled bot

create function u(n text) returns uuid language sql immutable as $$
  select ('00000000-0000-0000-0000-00001c2616' || case n
    when 'ann' then '01' when 'bob' then '02' when 'cat' then '03' when 'dee' then '04'
    when 'eve' then '05' when 'old' then '06' when 'bot' then '07' when 'off' then '08' end)::uuid
$$;
create function sid(n text) returns text language sql immutable as $$
  select '1c261600-0000-0000-0000-' || right(u(n)::text, 12)
$$;
create function k(n text) returns text language sql immutable as $$
  select rtrim(replace(encode(sha256(convert_to(n, 'UTF8')), 'base64'), E'\n', ''), '=')
$$;
create function sig(n text) returns text language sql immutable as $$
  select rtrim(replace(encode(sha512(convert_to(n, 'UTF8')), 'base64'), E'\n', ''), '=')
$$;
create function mid(n text) returns uuid language sql immutable as $$ select md5('gl-' || n)::uuid $$;

insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data)
  select u(n), 'gl-' || n || '@mail.test', now(), json_build_object('full_name', initcap(n))::jsonb
    from unnest(array['ann','bob','cat','dee','eve','old','bot','off']) n;
insert into app_private.allowlist(email) select email from auth.users where email like 'gl-%@mail.test';
insert into auth.sessions (id, user_id, created_at, updated_at)
  select sid(n)::uuid, u(n), now(), now() from unnest(array['ann','bob','cat','dee','eve','old','bot']) n;
insert into app_private.tag_finds(finder, found_id)
  select u('ann'), u(n) from unnest(array['bob','cat','dee','eve','old','bot','off']) n;

create function as_(n text) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', u(n), 'role', 'authenticated',
      'email', (select email from auth.users where id = u(n)), 'session_id', sid(n))::text, true);
  execute 'set local role authenticated';
end $$;
create function try(q text) returns text language plpgsql as $$
begin execute q; return 'ok'; exception when others then return sqlstate; end $$;
do $$
declare n text;
begin
  foreach n in array array['ann','bob','cat','dee','eve','old','bot'] loop
    perform as_(n);
    perform public.activate_session();
    if n <> 'bot' then
      perform public.publish_olm_keys(k(n || '-I'), k(n || '-S'), sig(n), array[k(n || '1')], k(n || '-F'));
      perform public.set_lock_level((case when n = 'old' then 2 else 3 end)::smallint);
    end if;
    execute 'reset role';
  end loop;
end $$;
create temp table chats(name text primary key, id uuid);
grant select, insert on chats to authenticated;
create function c(n text) returns uuid language sql stable as $$ select id from chats where name = n $$;
select as_('ann');
insert into chats select 'g', public.start_group_conversation('Hikers', array[u('bob'), u('cat'), u('off')]);
insert into chats select 'g2', public.start_group_conversation('Mixed', array[u('bob'), u('old')]);
reset role;
insert into public.conversations(id, title) values ('1c26160d-0000-0000-0000-000000000001', 'gl debug');
insert into app_private.bot_accounts(user_id, debug_conversation, enabled)
  values (u('bot'), '1c26160d-0000-0000-0000-000000000001', true);

create function share(variadic who text[]) returns jsonb language sql stable as $$
  select coalesce(jsonb_agg(jsonb_build_object('user_id', u(n), 'identity_key', k(n || '-I'),
           'ciphertext', 'S2V5', 'olm_type', 1)), '[]'::jsonb) from unnest(who) n
$$;
create function start(conv uuid, s text, shares jsonb) returns text language sql as $$
  select try(format('select public.start_group_session(%L, %L, %L, %L::jsonb)', conv, k(s), sig(s), shares))
$$;
create function send(id text, conv uuid, s text, t int default 2) returns text language sql as $$
  select try(format('insert into public.messages(id, conversation_id, sender_id, body, ciphertext, olm_type)
    values (%L, %L, auth.uid(), ''🔒 Encrypted message'', %L, %s)', mid(id), conv, k(s) || ':TWVn', t))
$$;
create function plain(conv uuid, x text default 'words') returns text language sql as $$
  select try(format('insert into public.messages(conversation_id, sender_id, body) values (%L, auth.uid(), %L)', conv, x))
$$;

-- 1 privileges ---------------------------------------------------------------
select ok(not has_function_privilege('anon', f, 'execute') and has_function_privilege('authenticated', f, 'execute'), f)
  from unnest(array['public.group_key_roster(uuid)', 'public.start_group_session(uuid,text,text,jsonb)',
    'public.share_group_keys(text,jsonb)', 'public.my_group_keys(int)', 'public.group_keys_done(jsonb)',
    'public.want_group_keys(text[])', 'public.group_key_requests()']) f;
select ok(not has_table_privilege('authenticated', t, 'select'), t || ' is not readable')
  from unnest(array['app_private.group_sessions', 'app_private.group_key_shares', 'app_private.group_key_wants']) t;

-- 2 before the lock ------------------------------------------------------------
select as_('ann');
select is((public.group_key_roster(c('g')) ->> 'lockable'), 'true', 'everyone signed in can open it: the group may be locked');
select is((public.group_key_roster(c('g')) ->> 'locked'), 'false', 'and is not yet');
select is(jsonb_array_length(public.group_key_roster(c('g')) -> 'members'), 3, 'the roster has the other members');
select is((public.group_key_roster(c('g2')) ->> 'lockable'), 'false', 'one older app keeps a group as it was');
select is(plain(c('g')), 'ok', 'plain words still go');
select is(start(c('g2'), 'a-x', share('bob', 'old')), '42501', 'no session for a group that cannot be locked');
select is(start(c('g'), 'a-1', share('bob')), 'ok', 'ann starts a session');
select is(start(c('g'), 'a-1', share('bob')), 'ok', 'the same again after a lost answer');
select is(send('1', c('g'), 'a-1'), 'GKEY2', 'a message waits until every phone has the key');
select is(try(format('select public.share_group_keys(%L, %L::jsonb)', k('a-1'), share('cat'))), 'ok', 'cat gets it too');
select is(send('1', c('g'), 'a-1', 1), '42501', 'a group message is of its own type');
select is(send('1', c('g'), 'a-1'), 'ok', 'and it goes; the member who never signed in holds nobody up');
select is((public.group_key_roster(c('g')) ->> 'locked'), 'true', 'the group is locked now');

-- 3 nothing plain, nobody else's session -----------------------------------------
select is(plain(c('g')), 'ENCR1', 'plain words are refused');
select is(try(format('select public.send_contact(%L, %L, ''Ann'', ''+90 555'')', c('g'), gen_random_uuid())), 'ENCR1', 'a plain contact too');
select is(plain(c('g2')), 'ok', 'the other group is untouched');
reset role;
select as_('bob');
select is(send('b0', c('g'), 'a-1'), '42501', 'bob cannot send with ann''s session');
select is(start(c('g'), 'a-1', '[]'), '42501', 'nor claim it as his');
reset role;
select as_('eve');
select is(try(format('select public.group_key_roster(%L)', c('g'))), '42501', 'an outsider sees no roster');
select is(start(c('g'), 'e-1', share('bob')), '42501', 'and starts nothing');
select is(try(format('select public.want_group_keys(array[%L])', k('a-1'))), 'ok', 'asking for a key');
reset role;
select is((select count(*)::int from app_private.group_key_wants where user_id = u('eve')), 0, 'leaves no trace for an outsider');

-- 4 fetching ----------------------------------------------------------------------
select as_('bob');
select is((select array_agg(session_id) from public.my_group_keys()), array[k('a-1')], 'bob''s phone finds its key');
select is((select sender_id from public.my_group_keys()), u('ann'), 'made by ann');
select lives_ok(format('select public.group_keys_done(%L::jsonb)',
  jsonb_build_array(jsonb_build_object('session_id', k('a-1'), 'from_user', u('ann'), 'opened', true))), 'kept');
select is((select count(*)::int from public.my_group_keys()), 0, 'it is not offered again');
reset role;
select is((select count(*)::int from app_private.group_key_shares where to_user = u('bob') and ciphertext is not null), 0,
  'and the server holds it no longer');
select as_('ann'); select is(send('2', c('g'), 'a-1'), 'ok', 'the next message needs no new key'); reset role;

-- 5 a member leaves -----------------------------------------------------------------
select as_('ann');
select is(try(format('select public.remove_member(%L, %L)', c('g'), u('cat'))), 'ok', 'ann removes cat');
select is(send('3', c('g'), 'a-1'), 'GKEY1', 'the session cat knows is refused');
select is(send('1', c('g'), 'a-1'), '23505', 'a retry of a message that is stored is told so, not refused');
select is(start(c('g'), 'a-2', share('bob', 'cat')), 'ok', 'a new one');
select is(send('3', c('g'), 'a-2'), 'ok', 'takes the message');
reset role;
select is((select count(*)::int from app_private.group_key_shares where session_id = k('a-2') and to_user = u('cat')), 0,
  'and cat was not handed its key, though the phone tried');

-- 6 a member joins and asks -----------------------------------------------------------
select as_('ann');
select is(try(format('select public.add_members(%L, array[%L]::uuid[], true)', c('g'), u('dee'))), 'ok', 'dee joins and may see what was said');
select is(send('4', c('g'), 'a-2'), 'GKEY2', 'no message before dee''s phone has the key');
reset role;
select as_('dee');
select is(try(format('select public.want_group_keys(array[%L, %L])', k('a-1'), k('nothing'))), 'ok', 'dee asks for the old one');
reset role;
select as_('ann');
select is((select array_agg(user_id) from public.group_key_requests()), array[u('dee')], 'ann''s phone is asked');
reset role;
select as_('bob');
select is((select count(*)::int from public.group_key_requests()), 0, 'bob''s is not');
select is(try(format('select public.share_group_keys(%L, %L::jsonb)', k('a-2'), share('dee'))), '42501', 'and cannot hand on the current one');
select is(try(format('select public.share_group_keys(%L, %L::jsonb)', k('a-1'), share('dee'))), '42501', 'nor the old one');
reset role;
select as_('ann');
select is((select first from public.group_key_requests()), k('a-1') || ':TWVn', 'from the first message dee may read');
select is(try(format('select public.share_group_keys(%L, %L::jsonb)', k('a-1'), share('dee'))), 'ok', 'ann''s phone answers');
select is((select count(*)::int from public.group_key_requests()), 0, 'and the question is settled');
reset role;

-- 7 editing, reactions, deleting -------------------------------------------------------
select as_('ann');
select is(try(format('select public.share_group_keys(%L, %L::jsonb)', k('a-2'), share('dee'))), 'ok', 'dee gets the current one');
select is(try(format('select public.edit_message_encrypted(%L, %L, 2::smallint)', mid('1'), k('a-2') || ':TmV3')), 'ok', 'an edit is locked with it');
select is(try(format('select public.edit_message_encrypted(%L, %L, 2::smallint)', mid('1'), k('a-1') || ':TmV3')), 'GKEY1', 'not with the old one');
select is(try(format('select public.set_reaction_encrypted(%L, %L, 2::smallint)', mid('3'), k('a-2') || ':TmV3')), 'ok', 'a reaction too');
select is(try(format('select public.set_reaction(%L, null)', mid('3'))), 'ok', 'and it can be taken back');
select is(try(format('select public.delete_message(%L)', mid('1'))), 'ok', 'a message can be deleted');

-- A new phone of bob: the old keys do not follow, the next message waits for the new one.
reset role;
update app_private.olm_devices set identity_key = k('bob-I2') where user_id = u('bob');
update app_private.olm_devices set lock_level = 3 where user_id = u('bob'); -- new keys put it back to 1
select as_('bob');
select is(try(format('select public.want_group_keys(array[%L])', k('a-2'))), 'ok', 'bob''s new phone asks');
reset role;
select as_('ann');
select is((select count(*)::int from public.group_key_requests()), 0, 'nobody is asked to hand it a key the old one had');
select is(send('5', c('g'), 'a-2'), 'GKEY2', 'and the next message waits for its own');

-- 8 no bot ---------------------------------------------------------------------------------
reset role;
select is(try(format('insert into public.conversation_members(conversation_id, user_id) values (%L, %L)', c('g'), u('bot'))), '42501',
  'no bot joins a locked group');
-- Without the general guard of bots, which refuses this too: the group's own rule must hold alone.
set constraints all immediate;
alter table public.conversation_members disable trigger conversation_members_bot_guard;
insert into public.conversation_members(conversation_id, user_id, left_at, left_reason) values (c('g'), u('bot'), now(), 'left');
select is(try(format('update public.conversation_members set left_at = null, left_reason = null where conversation_id = %L and user_id = %L', c('g'), u('bot'))), '42501',
  'and one that left does not come back');
set constraints all immediate;
alter table public.conversation_members enable trigger conversation_members_bot_guard;
set constraints all deferred;

-- The earliest use of a session, not the earliest row: an edit gives an old message a later place.
reset role;
select is(app_private.group_message_index(k('a-1') || ':' || encode('\x03080512'::bytea, 'base64')), 5, 'a place in the session is read');
select is(app_private.group_message_index(k('a-1') || ':' || encode('\x0308ac0212'::bytea, 'base64')), 300, 'a high one too');
insert into app_private.group_sessions(session_id, conversation_id, sender_id, identity_key, signing_key, signature)
  values (k('a-9'), c('g'), u('ann'), k('ann-I'), k('ann-S'), sig('a-9'));
insert into public.message_reactions(message_id, conversation_id, user_id, emoji, ciphertext, olm_type)
  values (mid('3'), c('g'), u('ann'), null, k('a-9') || ':AwgCEg==', 2)
  on conflict (message_id, user_id) do update set emoji = null, ciphertext = excluded.ciphertext, olm_type = 2;
select as_('dee');
select is(try(format('select public.want_group_keys(array[%L])', k('a-9'))), 'ok', 'a key only a reaction was locked with can be asked for');
reset role;
select as_('ann');
select is((select first from public.group_key_requests() r where r.session_id = k('a-9')), k('a-9') || ':AwgCEg==', 'and is answered from there');
reset role;

-- 9 key claims for a group ------------------------------------------------------------------
insert into app_private.olm_claims(claimer, target) select u('ann'), u('off') from generate_series(1, 5);
insert into app_private.olm_claims(claimer, target) select u('ann'), u('dee') from generate_series(1, 60);
select as_('ann');
select is(try(format('select public.claim_olm_keys(%L)', u('bob'))), 'ok', 'past 60 an hour for people of a common group');
select is(try(format('select public.claim_olm_keys(%L)', u('eve'))), 'ok', 'which leaves the others'' 60 alone');
reset role;
insert into app_private.olm_claims(claimer, target) select u('ann'), u('eve') from generate_series(1, 60);
update app_private.olm_claims set target = u('bot') where claimer = u('ann') and target = u('eve');
select as_('ann');
select is(try(format('select public.claim_olm_keys(%L)', u('eve'))), 'RLMT1', 'those end at 60');
select is(try(format('select public.claim_olm_keys(%L)', u('bob'))), 'ok', 'the group''s do not');
reset role;
insert into app_private.olm_claims(claimer, target) select u('ann'), u('dee') from generate_series(1, 1000);
select as_('ann');
select is(try(format('select public.claim_olm_keys(%L)', u('bob'))), 'RLMT1', 'but at 1000');
reset role;

-- A key waits for the phone it was locked for, not for whoever signs in as its owner.
reset role;
update app_private.group_key_shares set ciphertext = 'S2V5', olm_type = 1 where to_user = u('cat') and session_id = k('a-1');
select as_('cat');
select is((select count(*)::int from public.my_group_keys() where session_id = k('a-1')), 1, 'fixture: a key waits for cat''s phone');
reset role;
insert into auth.sessions (id, user_id, created_at, updated_at)
  values ('1c26ffff-0000-0000-0000-0000000000ca', u('cat'), now() + interval '1 hour', now());
select as_('cat');
select set_config('request.jwt.claims', jsonb_set(current_setting('request.jwt.claims')::jsonb, '{session_id}',
  '"1c26ffff-0000-0000-0000-0000000000ca"')::text, true) is not null and public.activate_session();
select is((select count(*)::int from public.my_group_keys()), 0, 'another sign-in of cat, with no keys of its own yet, gets none');
reset role;

select * from finish();
rollback;
