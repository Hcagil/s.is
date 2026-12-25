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
create function all7(v bigint) returns text language plpgsql as $f$
begin
  return concat_ws(',',
    try('select * from public.backup_state()'),
    try(format('select public.backup_start(%L)', key('zz'))),
    try(format('select * from public.backup_put(%s, %L::jsonb)', v, jsonb_build_array(mrow(mid('M1'))))),
    try(format('select * from public.backup_get(%s)', v)),
    try(format('select public.backup_half_put(%s, %L, %L)', v, mid('H9'), b64(32))),
    try(format('select * from public.backup_half_get(%s, %L)', v, mid('H1'))),
    try(format('select public.backup_close(%s)', v)));
end $f$;
grant execute on function all7(bigint) to authenticated, anon;
select as_('ann');
select public.backup_half_put(ver('ann','ann1'), mid('H1'), b64(32));
reset role; select as_('cat');
select ok(start('c1') > 0, 'cat has her own version');
reset role; select as_('rev');
select ok(start('r1') > 0, 'rev has a version before sign-out');
reset role; select as_('bot');
-- (end of Block A)

-- 1) bot: every call refused
select is(all7(ver('ann','ann1')), '42501,42501,42501,42501,42501,42501,42501', 'bot: every call refused');

-- 2) bridge account: every call refused
reset role; select as_('brg');
select is(all7(ver('ann','ann1')), '42501,42501,42501,42501,42501,42501,42501', 'bridge account: every call refused');

-- 3) signed-out session: every call refused
reset role; delete from auth.sessions where id = sid('rev')::uuid;
select as_('rev');
select is(all7(ver('rev','r1')), '42501,42501,42501,42501,42501,42501,42501', 'signed-out session: every call refused');

-- 4) anon: every call refused
reset role; set local role anon;
select is(all7(ver('ann','ann1')), '42501,42501,42501,42501,42501,42501,42501', 'anon: every call refused');

-- 5) cat actions
reset role; select as_('cat');
-- v = ver('ann','ann1')
select is((select count(*) from public.backup_state() where version = ver('ann','ann1')), 0::bigint, 'cat does not see ann version in state');
select is(try(format('select * from public.backup_put(%s, %L::jsonb)', ver('ann','ann1'), jsonb_build_array(mrow(mid('M1'))))), 'BKUP1', 'cat put');
select is(try(format('select * from public.backup_get(%s)', ver('ann','ann1'))), 'BKUP1', 'cat get');
select is(try(format('select public.backup_half_put(%s, %L, %L)', ver('ann','ann1'), mid('H9'), b64(32))), 'BKUP1', 'cat half_put');
select is(try(format('select public.backup_close(%s)', ver('ann','ann1'))), 'BKUP1', 'cat close');
select is(try(format('select public.backup_close(%s, true)', ver('ann','ann1'))), 'BKUP1', 'cat close with force');
select is((select result || coalesce(half, '-') from public.backup_half_get(ver('ann','ann1'), mid('H1'))), 'not_found-', 'cat half_get on ann version answers not_found and no bytes');
select is((select count(*) from public.backup_half_get(ver('cat','c1'), mid('H1')) where half is not null), 0::bigint, 'cat cannot read ann half through her own version');
select is(put(ver('cat','c1'), jsonb_build_array(mrow(mid('M1')))), 'refused', 'cat cannot back up a message of a chat she is not in');

-- 6) superuser checks
reset role;
select is(nrows('ann'), 3::bigint, 'ann rows untouched');
select is(nrows('cat'), 0::bigint, 'cat saved nothing');
select is((select count(*) from app_private.backup_versions where user_id = u('ann') and erase_at is null), 1::bigint, 'ann version still open');
select is((select count(*) from app_private.backup_halves where user_id = u('ann')), 1::bigint, 'ann half untouched, none added');

-- rights_tail.sql

-- A) authenticated has no rights on backup tables
SELECT ok(
  NOT has_table_privilege('authenticated', 'app_private.' || t, 'select,insert,update,delete'),
  'authenticated has no right on ' || t
)
FROM unnest(array[
  'backup_versions',
  'backup_rows',
  'backup_halves',
  'backup_half_reads'
]) t;

-- B) anon has no rights on backup tables
SELECT ok(
  NOT has_table_privilege('anon', 'app_private.' || t, 'select,insert,update,delete'),
  'anon has no right on ' || t
)
FROM unnest(array[
  'backup_versions',
  'backup_rows',
  'backup_halves',
  'backup_half_reads'
]) t;

-- C) RLS is enabled on backup tables
SELECT ok(
  (SELECT relrowsecurity FROM pg_class WHERE oid = ('app_private.' || t)::regclass),
  'RLS on ' || t
)
FROM unnest(array[
  'backup_versions',
  'backup_rows',
  'backup_halves',
  'backup_half_reads'
]) t;

-- D) No backup tables in Realtime
SELECT is(
  (SELECT count(*) FROM pg_publication_tables WHERE tablename LIKE 'backup%'),
  0::bigint,
  'no backup table in Realtime'
);

-- E) anon cannot execute backup functions
SELECT ok(
  NOT has_function_privilege('anon', s, 'execute'),
  'anon cannot execute ' || s
)
FROM unnest(array[
  'public.backup_state()',
  'public.backup_start(text,bigint)',
  'public.backup_put(bigint,jsonb)',
  'public.backup_get(bigint,uuid[],uuid,uuid,boolean)',
  'public.backup_half_put(bigint,uuid,text)',
  'public.backup_half_get(bigint,uuid)',
  'public.backup_close(bigint,boolean)'
]) s;

-- F) authenticated may execute backup functions
SELECT ok(
  has_function_privilege('authenticated', s, 'execute'),
  'authenticated may execute ' || s
)
FROM unnest(array[
  'public.backup_state()',
  'public.backup_start(text,bigint)',
  'public.backup_put(bigint,jsonb)',
  'public.backup_get(bigint,uuid[],uuid,uuid,boolean)',
  'public.backup_half_put(bigint,uuid,text)',
  'public.backup_half_get(bigint,uuid)',
  'public.backup_close(bigint,boolean)'
]) s;

SELECT * FROM finish();
ROLLBACK;
