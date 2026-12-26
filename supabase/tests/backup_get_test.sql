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

-- Setup
reset role; select as_('ann');
select start('g1');
insert into public.messages(id, conversation_id, sender_id, body, ciphertext, olm_type)
  select md5('pg'||i)::uuid, g('AB'), auth.uid(), ph(), ct(10,'A'), 0
  from generate_series(1,205) i;
reset role;
create table public.pg_b as
  select id from (
    select md5('pg'||i)::uuid id from generate_series(1,205) i
  ) s order by id offset 199 limit 1;
grant select on public.pg_b to authenticated;
select as_('bob');
select public.set_reaction_encrypted(
  (select id from public.pg_b),
  ct(10,'R'), 0::smallint
);
reset role; select as_('ann');
select put(ver('ann','g1'), (
  select jsonb_agg(mrow(md5('pg'||i)::uuid))
  from generate_series(1,100) i
));
select put(ver('ann','g1'), (
  select jsonb_agg(mrow(md5('pg'||i)::uuid))
  from generate_series(101,200) i
));
select put(ver('ann','g1'), (
  select jsonb_agg(mrow(md5('pg'||i)::uuid))
  from generate_series(201,205) i
));
select is(
  put(ver('ann','g1'), jsonb_build_array(rrow((select id from public.pg_b),'bob'))),
  'saved',
  'reaction saved'
);
create temp table p1 as
  select row_number() over () n, * from public.backup_get(ver('ann','g1'));
create temp table p2 as
  select * from public.backup_get(ver('ann','g1'), null,
    (select id from public.pg_b), zero());

-- Assertions
-- a
select is((select count(*) from p1)::bigint, 200::bigint, 'p1 count = 200');
-- b
select is(
  (select array_agg(n order by message, actor) from p1),
  (select array_agg(n order by n) from p1),
  'p1 order by message,actor equals order by n'
);
-- c
select is(
  (select message from p1 where n = 200),
  (select id from public.pg_b),
  'p1 row 200 message = pg_b id'
);
select is(
  (select actor from p1 where n = 200),
  zero(),
  'p1 row 200 actor = zero()'
);
-- d
select is((select count(*) from p2)::bigint, 6::bigint, 'p2 count = 6');
-- e
select ok(
  exists(
    select 1 from p2
    where message = (select id from public.pg_b)
      and actor = u('bob')
      and kind = 'reaction'
  ),
  'p2 has reaction row for pg_b id by bob'
);
-- f
select is(
  (select count(*) from (
     select distinct message, actor from p1
     union all
     select distinct message, actor from p2
   ) sub)::bigint,
  206::bigint,
  'distinct (message,actor) count = 206'
);
-- g
select is(
  (select count(*) from public.backup_get(
     ver('ann','g1'), null,
     (select message from p2 order by message desc, actor desc limit 1),
     (select actor from p2 order by message desc, actor desc limit 1)
   ))::bigint,
  0::bigint,
  'backup_get with last p2 row returns 0'
);
-- h
select is(
  try(format('select * from public.backup_get(%s, null, %L, null)',
    ver('ann','g1'), mid('M1'))),
  '22023',
  'invalid message id returns 22023'
);
select is(
  try(format('select * from public.backup_get(%s, null, null, %L)',
    ver('ann','g1'), zero())),
  '22023',
  'invalid actor id returns 22023'
);
-- i
select is(
  try(format('select * from public.backup_get(%s, %L)',
    ver('ann','g1'),
    (select array_agg(md5('pg'||i)::uuid) from generate_series(1,200) i)
  )),
  'ok',
  'valid array of 200 ids returns ok'
);
select is(
  try(format('select * from public.backup_get(%s, %L)',
    ver('ann','g1'),
    (select array_agg(md5('pg'||i)::uuid) from generate_series(1,201) i)
  )),
  '22023',
  'array with 201 ids returns 22023'
);
-- j
select is(
  (select count(*) from public.backup_get(
     ver('ann','g1'), array[md5('pg1')::uuid]
   ))::bigint,
  (1 + (md5('pg1')::uuid = (select id from public.pg_b))::int)::bigint,
  'count with pg1 id matches expectation'
);
-- k
select is(
  (select count(*) from public.backup_get(
     ver('ann','g1'), array[mid('nothing')]
   ))::bigint,
  0::bigint,
  'count with non-existent id = 0'
);


-- supabase/tests/cases_getfilter.sql
-- pgTAP test file for backup_get behaviour

-- Helper function to insert a backup row
reset role;
create function plant(who text, k text, m uuid, a uuid, kd text) returns void language sql as $$
  insert into app_private.backup_rows(
    user_id, version, message_id, actor, kind, hash, data, saved_at
  ) values (
    u(who), ver(who,k), m, a, kd,
    decode(repeat('ab',32),'hex'),
    decode(repeat('ab',40),'hex'),
    now()
  )
$$;

-- 1. Start a backup and put a message
reset role;
select as_('cat');
select start('f1');
reset role;
select as_('ann');
insert into public.messages(
  id, conversation_id, sender_id, body, ciphertext, olm_type
) values (
  mid('C1'), g('AC'), auth.uid(), ph(), ct(10,'C'), 0
);
reset role;
select as_('cat');
select is(
  put(ver('cat','f1'), jsonb_build_array(mrow(mid('C1'),52000))),
  'saved',
  'message put into backup'
);

-- 2. Verify backup_get returns the message
reset role;
select as_('cat');
select is(
  (select count(*) from public.backup_get(ver('cat','f1'))),
  1::bigint,
  'backup_get count'
);
select is(
  (select message from public.backup_get(ver('cat','f1'))),
  mid('C1'),
  'backup_get message id'
);
select is(
  (select conversation from public.backup_get(ver('cat','f1'))),
  g('AC'),
  'backup_get conversation id'
);
select is(
  (select sender from public.backup_get(ver('cat','f1'))),
  u('ann'),
  'backup_get sender id'
);
select is(
  (select kind from public.backup_get(ver('cat','f1'))),
  'message',
  'backup_get kind'
);
select is(
  (select actor from public.backup_get(ver('cat','f1'))),
  zero(),
  'backup_get actor'
);
select is(
  (select hash from public.backup_get(ver('cat','f1'))),
  hsh(ct(10,'C')),
  'backup_get hash'
);
select is(
  (select data from public.backup_get(ver('cat','f1'))),
  b64(52000),
  'backup_get data'
);
select is(
  (select position(E'\n' in data) from public.backup_get(ver('cat','f1'))),
  0,
  'backup_get data contains no newline'
);

-- 3. Verify data is null when requested with null flags
reset role;
select as_('cat');
select is(
  (select data from public.backup_get(ver('cat','f1'), null, null, null, false)),
  null::text,
  'backup_get data is null with flag false'
);
select is(
  (select hash from public.backup_get(ver('cat','f1'), null, null, null, false)),
  hsh(ct(10,'C')),
  'backup_get hash unchanged with flag false'
);

-- 4. Plant a new row and verify count unchanged
reset role;
select plant('cat','f1', mid('M1'), zero(), 'message');
reset role;
select as_('cat');
select is(
  (select count(*) from public.backup_get(ver('cat','f1'))),
  1::bigint,
  'backup_get count after planting new row'
);

-- 5. Permission checks
reset role;
select as_('bob');
select is(
  try(format('select * from public.backup_get(%s)', ver('cat','f1'))),
  'BKUP1',
  'bob cannot access cat backup'
);
reset role;
select as_('cat');
select is(
  try('select * from public.backup_get(999999999)'),
  'BKUP1',
  'cat cannot access non-existent backup'
);

-- 6. Close backup and verify counts
reset role;
select as_('cat');
select public.backup_close();
select is(
  (select count(*) from public.backup_get(ver('cat','f1'))),
  1::bigint,
  'backup_get count after close'
);
select public.backup_close(null, true);

-- 7. Delete message and verify backup rows removed
reset role;
select as_('ann');
select public.delete_message(mid('C1'));
reset role;
select is(
  (select count(*) from app_private.backup_rows where message_id = mid('C1')),
  0::bigint,
  'backup rows removed after message delete'
);
select plant('cat','f1', mid('C1'), zero(), 'message');
reset role;
select as_('cat');
select is(
  (select count(*) from public.backup_get(ver('cat','f1'))),
  0::bigint,
  'backup_get count after planting deleted message'
);

-- 8. Reaction handling
reset role;
select as_('ann');
select public.delete_message(mid('M1'));
reset role;
insert into public.message_reactions(
  message_id, conversation_id, user_id, ciphertext, olm_type
) values (
  mid('M1'), g('AB'), u('bob'), ct(10,'D'), 0
);
reset role;
select as_('bob');
select start('bk1');
select is(
  put(ver('bob','bk1'), jsonb_build_array(rrow(mid('M1'),'bob'))),
  'refused',
  'reaction put refused'
);
reset role;
select plant('bob','bk1', mid('M1'), u('bob'), 'reaction');
reset role;
select as_('bob');
select is(
  (select count(*) from public.backup_get(ver('bob','bk1'))),
  0::bigint,
  'backup_get count after planting reaction'
);


reset role;
select * from finish();
rollback;
