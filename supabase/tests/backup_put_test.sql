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
create function urow(i int, n int default 40) returns jsonb language sql stable as $$
  select jsonb_build_object('message', md5('u'||i)::uuid, 'kind','message','actor',zero(),'hash',hsh('x'),'data',b64(n)) $$;
create function pv(j jsonb) returns text language sql as $$ select put(ver('ann','ann1'), j) $$;
grant execute on function urow(int,int), pv(jsonb) to authenticated;
select as_('ann');
select is(pv('[]'::jsonb), '22023', 'empty array');
select is(pv((select jsonb_agg(urow(i)) from generate_series(1,101) i)), '22023', '101 rows');
select is(pv(jsonb_build_array(urow(1,39))), '22023', 'single row n=39');
select is(pv(jsonb_build_array(urow(1,52001))), '22023', 'single row n=52001');
select is(pv(jsonb_build_array(urow(1,40))), 'refused', 'single row n=40');
select is(pv(jsonb_build_array(urow(1,52000))), 'refused', 'single row n=52000');
select is(pv((select jsonb_agg(urow(i,52000)) from generate_series(1,20) i) || jsonb_build_array(urow(21,8577))), '22023', '20 rows + 1 row');
select is(pv(jsonb_build_array(urow(1) || jsonb_build_object('pad', repeat('x',1700000)))), '22023', 'pad 1700000');
select is(pv(jsonb_build_array(urow(1) || jsonb_build_object('pad', repeat('x',1500000)))), 'refused', 'pad 1500000');
select is(pv(jsonb_build_array(urow(1) || jsonb_build_object('hash', encode(decode(repeat('ab',31),'hex'),'base64')))), '22023', 'hash 31');
select is(pv(jsonb_build_array(urow(1) || jsonb_build_object('hash', encode(decode(repeat('ab',33),'hex'),'base64')))), '22023', 'hash 33');
select is(pv(jsonb_build_array(urow(1) || jsonb_build_object('actor', u('ann')))), '22023', 'actor ann');
select is(pv(jsonb_build_array(urow(1) || jsonb_build_object('kind', 'reaction'))), '22023', 'kind reaction');
select is(pv(jsonb_build_array(urow(1) || jsonb_build_object('kind', 'photo'))), '22023', 'kind photo');
select is(pv(jsonb_build_array(urow(1) || jsonb_build_object('kind','photo','actor',u('ann')))), '22023', 'unknown kind with a person as actor');
select is(pv(jsonb_build_array(urow(1) - 'data')), '22023', 'missing data');
select is(pv('{}'::jsonb), '22023', 'empty object');
select ok(pv((select jsonb_agg(urow(i)) from generate_series(1,100) i)) ~ '^refused(,refused)+$', '100 rows all refused');
select ok(pv((select jsonb_agg(urow(i,52000)) from generate_series(1,20) i) || jsonb_build_array(urow(21,8576))) ~ '^refused(,refused)+$', '20 rows + 1 row all refused');
select is(pv(jsonb_build_array(mrow(mid('M1'),40,'cd'), urow(1,39))), '22023', 'mrow + urow');
reset role;

-- backup_put_results_cases.sql
-- Test cases for backup_put results

-- 1. ann: put with M1 data, check stored data
select as_('ann');
select is(
  pv(jsonb_build_array(mrow(mid('M1'),40,'cd'))),
  'exists',
  'ann: put M1 with data returns exists'
);
reset role;
select is(
  (select encode(data,'hex') from app_private.backup_rows where message_id=mid('M1')),
  repeat('ab',40),
  'ann: stored data for M1 matches expected hex'
);

-- 2. ann: stale hash
select as_('ann');
select is(
  pv(jsonb_build_array(mrow(mid('M1')) || jsonb_build_object('hash', hsh('other')))),
  'stale',
  'ann: put with stale hash returns stale'
);
reset role;

-- 3. ann: update ciphertext, then put with new data and stale hash
reset role;
update public.messages set ciphertext = ct(10,'Z') where id = mid('M1');
select as_('ann');
select is(
  pv(jsonb_build_array(mrow(mid('M1'),41,'ef'))),
  'saved',
  'ann: put with new data after ciphertext change returns saved'
);
select is(
  pv(jsonb_build_array(mrow(mid('M1')) || jsonb_build_object('hash', hsh(ct(10,'A'))))),
  'stale',
  'ann: put with stale hash after ciphertext change returns stale'
);
reset role;
select is(
  (select encode(data,'hex') from app_private.backup_rows where message_id=mid('M1')),
  repeat('ef',41),
  'ann: stored data for M1 after update matches expected hex'
);

-- 4. ann: urow(1) refused
select as_('ann');
select is(
  pv(jsonb_build_array(urow(1))),
  'refused',
  'ann: urow(1) returns refused'
);
select is(
  pv(jsonb_build_array(jsonb_build_object('message',mid('P1'),'kind','message','actor',zero(),'hash',hsh('plain'),'data',b64(40)))),
  'refused',
  'ann: put P1 row returns refused'
);
reset role;
select is(
  nrows('ann', mid('P1')),
  0::bigint,
  'ann: no rows stored for P1'
);

-- 5. bob: insert B4C and message X1, ann: put reaction refused
select as_('bob');
insert into public.b4c_ids values ('BC', public.start_direct_conversation(u('cat')));
insert into public.messages(id, conversation_id, sender_id, body, ciphertext, olm_type)
  values (mid('X1'), g('BC'), auth.uid(), ph(), ct(10,'X'), 0);
reset role;
select as_('ann');
select is(
  pv(jsonb_build_array(mrow(mid('X1')) || jsonb_build_object('hash', hsh(ct(10,'X'))))),
  'refused',
  'ann: put reaction to X1 refused'
);

-- 6. ann: insert M6, delete, put reaction refused
reset role;
select as_('ann');
insert into public.messages(id, conversation_id, sender_id, body, ciphertext, olm_type)
  values (mid('M6'), g('AB'), auth.uid(), ph(), ct(10,'F'), 0);
select public.delete_message(mid('M6'));
select is(
  pv(jsonb_build_array(jsonb_build_object('message',mid('M6'),'kind','message','actor',zero(),'hash',hsh(ct(10,'F')),'data',b64(40)))),
  'refused',
  'ann: put after delete returns refused'
);

-- 7. ann: insert M7, put mixed rows, check saved and refused
reset role;
select as_('ann');
insert into public.messages(id, conversation_id, sender_id, body, ciphertext, olm_type)
  values (mid('M7'), g('AB'), auth.uid(), ph(), ct(10,'G'), 0);
select is(
  pv(jsonb_build_array(urow(2), mrow(mid('M7')))),
  'refused,saved',
  'ann: mixed put returns saved and refused'
);
reset role;
select is(
  nrows('ann', mid('M7')),
  1::bigint,
  'ann: only one row stored for M7'
);

-- 8. ann: backup_put returns ordered answers
reset role;
select as_('ann');
select is(
  (select array_agg(message) from public.backup_put(ver('ann','ann1'), jsonb_build_array(urow(9), urow(8), urow(7)))),
  (select array_agg(x order by x) from unnest(array[md5('u7')::uuid, md5('u8')::uuid, md5('u9')::uuid]) x),
  'answers are ordered by message'
);

-- 9. reaction with message hash stale, reaction nobody set refused
reset role;
select as_('ann');
select is(
  pv(jsonb_build_array(rrow(mid('M2'),'ann') || jsonb_build_object('hash', hsh(msg_ct(mid('M2')))))),
  'stale',
  'ann: reaction with correct hash returns stale'
);
select is(
  pv(jsonb_build_array(rrow(mid('M2'),'bob') || jsonb_build_object('hash', hsh('x')))),
  'refused',
  'ann: reaction with wrong hash returns refused'
);

-- 10. ann: set reaction encrypted, put reaction saved
reset role;
select as_('ann');
select public.set_reaction_encrypted(mid('P1'), ct(10,'Q'), 0::smallint);
select is(
  pv(jsonb_build_array(rrow(mid('P1'),'ann'))),
  'saved',
  'ann: put reaction after encryption saved'
);

-- 11. bob group reaction flow
reset role;
select as_('ann');
insert into public.b4c_ids values ('G', public.start_group_conversation('b4c g', array[u('bob'), u('cat')]));
insert into public.messages(id, conversation_id, sender_id, body) values (mid('M11'), g('G'), auth.uid(), 'group one');
reset role;
select as_('bob');
select public.set_reaction(mid('M11'), '👍');
select start('bob1');
reset role;
update public.message_reactions set ciphertext = ct(10,'J'), olm_type = 0, emoji = null where message_id = mid('M11') and user_id = u('bob');
select as_('bob');
select is(put(ver('bob','bob1'), jsonb_build_array(jsonb_build_object('message',mid('M11'),'kind','reaction','actor',u('bob'),'hash',hsh(ct(10,'J')),'data',b64(40)))), 'saved', 'bob: locked reaction on a plain group message is saved');
select public.leave_group(g('G'));
select is((select count(*) from public.messages where id = mid('M11')), 1::bigint, 'fixture: the message is still readable after leaving');
select is(put(ver('bob','bob1'), jsonb_build_array(jsonb_build_object('message',mid('M11'),'kind','reaction','actor',u('bob'),'hash',hsh(ct(10,'J')),'data',b64(40)))), 'refused', 'bob: reaction needs current membership');
reset role;

-- 12. ann: backup_put with invalid version and close flow
select as_('ann');
select is(
  put(999999999, jsonb_build_array(urow(1))),
  'BKUP1',
  'ann: put with invalid version returns BKUP1'
);
select is(
  put(ver('bob','bob1'), jsonb_build_array(urow(1))),
  'BKUP1',
  'another person''s version'
);
select public.backup_close(ver('ann','ann1'));
select is(
  pv(jsonb_build_array(urow(1))),
  'BKUP1',
  'closing'
);
select public.backup_close(ver('ann','ann1'), true);
select is(
  pv(jsonb_build_array(urow(1))),
  'refused',
  'undo'
);
select start('ann2', ver('ann','ann1'));
select is(
  pv(jsonb_build_array(urow(1))),
  'BKUP1',
  'no longer current'
);
reset role;

-- 13. row rate limit
reset role;
delete from app_private.backup_versions where user_id = u('ann');
select as_('ann');
select start('r1');
do $$
begin
  for i in 1..100 loop
    perform put(ver('ann','r1'), (select jsonb_agg(urow(n)) from generate_series(1,100) n));
  end loop;
end
$$;
select start('r2', ver('ann','r1'));
do $$
begin
  for i in 1..99 loop
    perform put(ver('ann','r2'), (select jsonb_agg(urow(n)) from generate_series(1,100) n));
  end loop;
end
$$;
select ok(put(ver('ann','r2'), (select jsonb_agg(urow(n)) from generate_series(1,100) n)) like 'refused,%', 'row 20000 of the hour is accepted');
select is(put(ver('ann','r2'), jsonb_build_array(urow(1))), 'RLMT1', 'row 20001 is over the hourly limit, counted over all versions');
reset role;
update app_private.backup_versions set put_hour = put_hour - interval '1 hour' where user_id = u('ann');
select as_('ann');
select is(put(ver('ann','r2'), jsonb_build_array(urow(1))), 'refused', 'the next clock hour starts again');
do $$
begin
  for i in 1..99 loop
    perform put(ver('ann','r2'), (select jsonb_agg(urow(n)) from generate_series(1,100) n));
  end loop;
end
$$;
select ok(put(ver('ann','r2'), (select jsonb_agg(urow(n)) from generate_series(1,100) n)) like 'refused,%', 'a new clock hour has the full allowance again');
reset role;

reset role;
-- a locked reaction on a deleted message: no client can make one, so plant it as superuser
select as_('ann');
select public.delete_message(mid('M1'));
reset role;
insert into public.message_reactions(message_id, conversation_id, user_id, ciphertext, olm_type)
  values (mid('M1'), g('AB'), u('bob'), ct(10,'D'), 0);
select as_('bob');
select is(put(ver('bob','bob1'), jsonb_build_array(rrow(mid('M1'),'bob'))), 'refused',
  'a reaction on a deleted message is not saved');
reset role;
select * from finish();
rollback;
