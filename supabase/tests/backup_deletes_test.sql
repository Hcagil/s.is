begin;
select * from no_plan();

create function u(n text) returns uuid language sql immutable as $$
  select ('00000000-0000-0000-0000-0000b4c000' || case n
    when 'ann' then '01'
    when 'bob' then '02'
    when 'cat' then '03'
    when 'rev' then '04'
    when 'bot' then '05'
    when 'brg' then '06'
  end)::uuid
$$;
create function sid(n text) returns text language sql immutable as $$
  select 'b4c00000-0000-0000-0000-' || right(u(n)::text, 12)
$$;
create function mid(n text) returns uuid language sql immutable as $$ select md5('b4c-msg-' || n)::uuid $$;
create function ph() returns text language sql immutable as $$ select '🔒 Encrypted message' $$;
create function k(n text) returns text language sql immutable as $$
  select rtrim(replace(encode(sha256(convert_to(n, 'UTF8')), 'base64'), E'\n', ''), '=')
$$;
create function sig(n text) returns text language sql immutable as $$
  select rtrim(replace(encode(sha512(convert_to(n, 'UTF8')), 'base64'), E'\n', ''), '=')
$$;
create function ct(n int, c text default 'A') returns text language sql immutable as $$ select repeat(c, n) $$;
insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data)
  select u(n), 'b4c-' || n || '@mail.test', now(), json_build_object('full_name', initcap(n))::jsonb
    from unnest(array['ann','bob','cat','rev','bot','brg']) n;
insert into app_private.allowlist(email) select email from auth.users where email like 'b4c-%@mail.test';
insert into auth.sessions (id, user_id, created_at, updated_at)
  select sid(n)::uuid, u(n), now(), now() from unnest(array['ann','bob','cat','rev','bot','brg']) n;
insert into app_private.tag_finds(finder, found_id) values
  (u('ann'), u('bob')),
  (u('ann'), u('cat')),
  (u('ann'), u('rev')),
  (u('ann'), u('bot')),
  (u('ann'), u('brg')),
  (u('bob'), u('cat'));
create function as_(n text) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims',
    json_build_object('sub', u(n), 'role', 'authenticated',
      'email', (select email from auth.users where id = u(n)), 'session_id', sid(n))::text, true);
  execute 'set local role authenticated';
end $$;
create function commit_check() returns void language plpgsql as $$
begin set constraints all immediate; set constraints all deferred; end $$;
create function try(q text) returns text language plpgsql as $$
begin execute q; perform commit_check(); return 'ok';
exception when others then return sqlstate; end $$;
do $$
declare n text;
begin
  foreach n in array array['ann','bob','cat','rev','bot','brg'] loop
    perform as_(n);
    if not public.activate_session() then raise exception 'activate % failed', n; end if;
    if n <> 'bot' then
      perform public.publish_olm_keys(k(n || '-I'), k(n || '-S'), sig(n), array[k(n || '1'), k(n || '2')], k(n || '-F'));
    end if;
    execute 'reset role';
  end loop;
end $$;
insert into app_private.olm_devices(user_id, identity_key, signing_key, device_signature, fallback_key, session_id)
  values (u('bot'), k('bot-I'), k('bot-S'), sig('bot'), k('bot-F'), sid('bot')::uuid);
insert into public.conversations(id, title) values ('b4c0c000-0000-0000-0000-00000000dbdb', 'b4c debug');
insert into app_private.bot_accounts(user_id, debug_conversation, enabled)
  values (u('bot'), 'b4c0c000-0000-0000-0000-00000000dbdb', true);
insert into app_private.bot_contacts(bot_id, contact_id) values (u('bot'), u('ann'));
insert into app_private.admin_view_bridge(user_id) values (u('brg'));
create table public.b4c_ids(name text primary key, id uuid);
grant select, insert on public.b4c_ids to authenticated, anon;
create function g(n text) returns uuid language sql stable as $$ select id from public.b4c_ids where name = n $$;
create function zero() returns uuid language sql immutable as $$ select '00000000-0000-0000-0000-000000000000'::uuid $$;
create function b64(n int, x text default 'ab') returns text language sql immutable as $$
  select replace(encode(decode(repeat(x, n), 'hex'), 'base64'), E'\n', '')
$$;
create function hsh(t text) returns text language sql immutable as $$
  select replace(encode(sha256(convert_to(t,'UTF8')),'base64'), E'\n','')
$$;
create function key(k text) returns text language sql immutable as $$
  select encode(substring(sha256(convert_to(k,'UTF8')) from 1 for 16), 'base64')
$$;
create function msg_ct(m uuid) returns text language sql security definer as $$
  select ciphertext from public.messages where id = m
$$;
create function re_ct(m uuid, who text) returns text language sql security definer as $$
  select ciphertext from public.message_reactions where message_id = m and user_id = u(who)
$$;
create function mrow(m uuid, n int default 40, x text default 'ab') returns jsonb language sql stable as $$
  select jsonb_build_object(
    'message', m,
    'kind', 'message',
    'actor', zero(),
    'hash', hsh(msg_ct(m)),
    'data', b64(n, x)
  )
$$;
create function rrow(m uuid, who text, n int default 40, x text default 'ab') returns jsonb language sql stable as $$
  select jsonb_build_object(
    'message', m,
    'kind', 'reaction',
    'actor', u(who),
    'hash', hsh(re_ct(m, who)),
    'data', b64(n, x)
  )
$$;
create function start(k text, seen bigint default null) returns bigint language sql as $$
  select public.backup_start(key(k), seen)
$$;
create function ver(who text, k text) returns bigint language sql security definer as $$
  select version from app_private.backup_versions where user_id = u(who) and key_id = decode(key(k),'base64')
$$;
create function put(v bigint, r jsonb) returns text language plpgsql as $$
begin
  return string_agg(result, ',' order by message, actor)
    from public.backup_put(v, r);
exception when others then return sqlstate;
end $$;
create function nrows(who text, m uuid default null) returns bigint language sql security definer as $$
  select count(*) from app_private.backup_rows where user_id = u(who) and (m is null or message_id = m)
$$;

grant execute on function u(text), sid(text), mid(text), ph(), ct(int,text), as_(text), commit_check(), try(text), g(text), zero(), b64(int,text), hsh(text), key(text), msg_ct(uuid), re_ct(uuid,text), mrow(uuid,int,text), rrow(uuid,text,int,text), start(text,bigint), ver(text,text), put(bigint,jsonb), nrows(text,uuid) to authenticated, anon;
-- Setup chats
select as_('ann');
insert into public.b4c_ids values ('AB', public.start_direct_conversation(u('bob'))), ('AC', public.start_direct_conversation(u('cat')));
reset role;

-- Insert messages
select as_('ann');
insert into public.messages(id, conversation_id, sender_id, body, ciphertext, olm_type)
  values (mid('M1'), g('AB'), auth.uid(), ph(), ct(10,'A'), 0);
reset role;
select as_('bob');
insert into public.messages(id, conversation_id, sender_id, body, ciphertext, olm_type)
  values (mid('M2'), g('AB'), auth.uid(), ph(), ct(10,'B'), 0);
reset role;
select as_('ann');
insert into public.messages(id, conversation_id, sender_id, body, ciphertext, olm_type)
  values (mid('P1'), g('AC'), auth.uid(), 'plain', null, null);
reset role;

-- Locked reaction
select as_('ann');
select public.set_reaction_encrypted(mid('M2'), ct(10,'R'), 0::smallint);
reset role;

-- Test cases
select as_('ann');
select ok(start('ann1') > 0, 'fixture: ann has a version');
select is(
  put(ver('ann','ann1'), jsonb_build_array(
    mrow(mid('M1')),
    mrow(mid('M2')),
    rrow(mid('M2'),'ann')
  )),
  'saved,saved,saved',
  'fixture: ann saves two messages and a reaction'
);
reset role;
select is(nrows('ann'), 3::bigint, 'fixture: three rows stored');
select is(
  (select count(*) from public.messages where id in (mid('M1'), mid('M2'), mid('P1'))),
  3::bigint,
  'fixture: three messages'
);
-- supabase/tests/backup_deletes_cases.sql
-- pgTAP cases only. Appended after existing fixture header.

-- S1: insert 3 locked messages
-- start from no backup: remove the fixture header's version (rows go by cascade)
delete from app_private.backup_versions where user_id = u('ann');
insert into public.messages(id, conversation_id, sender_id, body, ciphertext, olm_type, created_at)
  values (mid('M3'), g('AC'), u('ann'), ph(), ct(10,'C'), 0, now()),
         (mid('M4'), g('AB'), u('ann'), ph(), ct(10,'C'), 0, now()),
         (mid('M5'), g('AB'), u('ann'), ph(), ct(10,'C'), 0, now() + interval '1 hour');

-- S2: bob reactions
reset role; select as_('bob');
select public.set_reaction_encrypted(mid('M1'), ct(10,'T'), 0::smallint);
select public.set_reaction_encrypted(mid('M2'), ct(10,'U'), 0::smallint);

-- S3: ann versions
reset role; select as_('ann');
select ok(start('a1') > 0, 'ann v1');
select ok(
  put(ver('ann','a1'),
      jsonb_build_array(
        mrow(mid('M1')),
        rrow(mid('M1'),'bob'),
        mrow(mid('M2')),
        rrow(mid('M2'),'ann'),
        rrow(mid('M2'),'bob'),
        mrow(mid('M3')),
        mrow(mid('M4')),
        mrow(mid('M5'))
      )
  ) !~ 'refused|stale|^[0-9A-Z]{5}$',
  'ann v1 saved'
);
select ok(start('a2', ver('ann','a1')) > 0, 'ann v2');
select ok(
  put(ver('ann','a2'),
      jsonb_build_array(
        mrow(mid('M1')),
        rrow(mid('M1'),'bob'),
        mrow(mid('M2')),
        rrow(mid('M2'),'ann'),
        rrow(mid('M2'),'bob'),
        mrow(mid('M3')),
        mrow(mid('M4')),
        mrow(mid('M5'))
      )
  ) !~ 'refused|stale|^[0-9A-Z]{5}$',
  'ann v2 saved'
);

-- S4: bob version and half
reset role; select as_('bob');
select ok(start('b1') > 0, 'bob v1');
select ok(
  put(ver('bob','b1'),
      jsonb_build_array(
        mrow(mid('M1')),
        rrow(mid('M1'),'bob'),
        mrow(mid('M2')),
        rrow(mid('M2'),'ann'),
        rrow(mid('M2'),'bob'),
        mrow(mid('M4')),
        mrow(mid('M5'))
      )
  ) !~ 'refused|stale|^[0-9A-Z]{5}$',
  'bob v1 saved'
);
select public.backup_half_put(ver('bob','b1'), mid('H1'), b64(32));
select is(
  (select result from public.backup_half_get(ver('bob','b1'), mid('H1'))),
  'ok',
  'bob reads half'
);

-- S5: counts
select is(nrows('ann'), 16::bigint, 'ann row count after inserts');
select is(nrows('bob'), 7::bigint, 'bob row count after inserts');

-- S6: ann reaction on M2
reset role; select as_('ann');
select public.set_reaction_encrypted(mid('M2'), ct(10,'R'), 0::smallint);
select is(nrows('ann',mid('M2')), 6::bigint, 'ann M2 after reaction R');
select is(nrows('bob',mid('M2')), 3::bigint, 'bob M2 after reaction R');

-- S7: ann reaction changed to S
reset role; select as_('ann');
select public.set_reaction_encrypted(mid('M2'), ct(10,'S'), 0::smallint);
select is(nrows('ann',mid('M2')), 4::bigint, 'ann M2 after reaction S');
select is(nrows('bob',mid('M2')), 2::bigint, 'bob M2 after reaction S');

-- S8: bob removes reaction
reset role; select as_('bob');
select public.set_reaction(mid('M2'), null);
select is(nrows('ann',mid('M2')), 2::bigint, 'ann M2 after bob removes reaction');
select is(nrows('bob',mid('M2')), 1::bigint, 'bob M2 after bob removes reaction');

-- S9: ann deletes M1
reset role; select as_('ann');
select public.delete_message(mid('M1'));
select is(nrows('ann',mid('M1')), 0::bigint, 'ann M1 after delete');
select is(nrows('bob',mid('M1')), 0::bigint, 'bob M1 after delete');
select is(nrows('ann',mid('M2')), 2::bigint, 'ann M2 after delete');
select is(nrows('ann'), 8::bigint, 'ann total after delete');
select is(nrows('bob'), 3::bigint, 'bob total after delete');

-- S10: ann hides M4
reset role; select as_('ann');
select public.hide_message(mid('M4'));
select is(nrows('ann',mid('M4')), 0::bigint, 'ann M4 after hide');
select is(nrows('bob',mid('M4')), 1::bigint, 'bob M4 after hide');

-- S11: cat actions
reset role; select as_('cat');
select lives_ok($$select public.set_reaction_encrypted(mid('M3'), ct(10,'V'), 0::smallint)$$, 'cat set reaction on M3');
select lives_ok($$select public.set_reaction(mid('M3'), null)$$, 'cat remove reaction on M3');
select lives_ok($$select public.hide_message(mid('M3'))$$, 'cat hide M3');
select lives_ok($$select public.hide_chat(g('AC'))$$, 'cat hide chat AC');
select is(nrows('ann',mid('M3')), 2::bigint, 'ann M3 after cat actions');

-- S12: ann hides chat AB
reset role; select as_('ann');
select public.hide_chat(g('AB'));
select is(nrows('ann',mid('M2')), 0::bigint, 'ann M2 after hide chat AB');
select is(nrows('ann',mid('M5')), 2::bigint, 'ann M5 after hide chat AB');
select is(nrows('ann',mid('M3')), 2::bigint, 'ann M3 after hide chat AB');
select is(nrows('bob',mid('M2')), 1::bigint, 'bob M2 after hide chat AB');
select is(nrows('bob',mid('M5')), 1::bigint, 'bob M5 after hide chat AB');

-- S13: delete M3 from messages
reset role;
delete from public.messages where id = mid('M3');
select is(nrows('ann',mid('M3')), 0::bigint, 'ann M3 after physical delete');

-- S13b: a reaction row that is really deleted takes its backup row with it
reset role; select as_('ann');
select public.set_reaction_encrypted(mid('M5'), ct(10,'W'), 0::smallint);
select is(put(ver('ann','a2'), jsonb_build_array(rrow(mid('M5'),'ann'))), 'saved', 'ann saves her reaction on M5');
reset role;
select is(nrows('ann',mid('M5')), 3::bigint, 'ann M5 with reaction');
delete from public.message_reactions where message_id = mid('M5') and user_id = u('ann');
select is(nrows('ann',mid('M5')), 2::bigint, 'reaction row deleted: backup row gone, message rows stay');
-- S14: delete bob user
delete from auth.users where id = u('bob');
select is(nrows('bob'), 0::bigint, 'bob rows after user delete');
select is(
  (select count(*) from app_private.backup_versions where user_id = u('bob')),
  0::bigint,
  'bob backup_versions after user delete'
);
select is(
  (select count(*) from app_private.backup_halves where user_id = u('bob')),
  0::bigint,
  'bob backup_halves after user delete'
);
select is(
  (select count(*) from app_private.backup_half_reads where user_id = u('bob')),
  0::bigint,
  'bob backup_half_reads after user delete'
);

select * from finish();
rollback;
