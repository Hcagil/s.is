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

-- supabase/tests/cases_versions.sql

reset role;
select as_('ann');

-- 1. ann: state count 0.
select is((select count(*) from public.backup_state()), 0::bigint, 'ann state count 0');

-- 2. ann start('k1') ok(>0). start('k1') equals ver('ann','k1'); start('k1', 999) equals it too; state count 1; is_current true; erase_at null; half_id null; key_id = key('k1').
select ok(start('k1') > 0, 'ann start k1 ok');
select is(ver('ann','k1'), start('k1'), 'ann ver k1 equals start k1');
select is(ver('ann','k1'), start('k1', 999), 'ann ver k1 equals start k1 with seen 999');
select is((select count(*) from public.backup_state()), 1::bigint, 'ann state count 1');
select ok((select is_current from public.backup_state() where version = ver('ann','k1')), 'ann state is_current true');
select is((select erase_at from public.backup_state() where version = ver('ann','k1')), null::timestamptz, 'ann erase_at null');
select is((select half_id from public.backup_state() where version = ver('ann','k1')), null::uuid, 'ann half_id null');
select is((select key_id from public.backup_state() where version = ver('ann','k1')), key('k1'), 'ann key_id matches key k1');

-- 3. try start('k2') without seen = 'BKUP1'; with seen 999999 = 'BKUP1'.
select is(try(format('select start(%L)', 'k2')), 'BKUP1', 'start k2 without seen BKUP1');
select is(try(format('select start(%L, %s)', 'k2', 999999)), 'BKUP1', 'start k2 with seen 999999 BKUP1');

-- 4. start('k2', ver('ann','k1')) ok; state count 2; current row's version = ver('ann','k2'); k1 row is_current false; first row of state (limit 1) is k2.
select ok(start('k2', ver('ann','k1')) > 0, 'ann start k2 with ver k1 ok');
select is((select count(*) from public.backup_state()), 2::bigint, 'ann state count 2');
select is((select version from public.backup_state() where is_current), ver('ann','k2'), 'ann current version is k2');
select ok((select is_current from public.backup_state() where version = ver('ann','k1')) = false, 'ann k1 is_current false');
select is((select version from public.backup_state() limit 1), ver('ann','k2'), 'ann first row is k2');

-- 5. try start('k1', ver k2) = 'BKUP1'.
select is(try(format('select start(%L)','k1')), 'BKUP1', 'go back: start with older key without seen returns BKUP1');
select is(try(format('select start(%L, %s)','k1',999999)), 'BKUP1', 'go back: start with wrong seen returns BKUP1');
reset role;
update app_private.backup_versions set erase_at = now() + interval '7 days' where key_id = decode(key('k1'),'base64') and user_id = u('ann');
select as_('ann');
select is(try(format('select start(%L, %s)','k1',ver('ann','k2'))), 'BKUP1', 'go back: start with closing key returns BKUP1');
reset role;
update app_private.backup_versions set erase_at = null where key_id = decode(key('k1'),'base64') and user_id = u('ann');
select as_('ann');
select is(start('k1', ver('ann','k2')), ver('ann','k1'), 'go back: start makes k1 current');
select is((select count(*) from public.backup_state()), 2::bigint, 'go back: total versions count is 2');
select is((select version from public.backup_state() where is_current), ver('ann','k1'), 'go back: current version is k1');
select is((select is_current from public.backup_state() where version = ver('ann','k2')), false, 'go back: k2 is not current');
select is(start('k2', ver('ann','k1')), ver('ann','k2'), 'go back: start makes k2 current');
select is(start('k1', ver('ann','k2')), ver('ann','k1'), 'go back: start makes k1 current again');
select is(start('k2', ver('ann','k1')), ver('ann','k2'), 'go back: start makes k2 current again');
select is((select count(*) from public.backup_state()), 2::bigint, 'go back: total versions count remains 2');
select is((select version from public.backup_state() where is_current), ver('ann','k2'), 'go back: current version is k2');

-- 6. '22023' for try(format('select public.backup_start(%L)', encode(decode(repeat('ab',15),'hex'),'base64'))), same with 17, and try('select public.backup_start(null)'); then state count still 2.
select is(try(format('select public.backup_start(%L)', encode(decode(repeat('ab',15),'hex'),'base64'))), '22023', 'invalid key length 15 BKUP1');
select is(try(format('select public.backup_start(%L)', encode(decode(repeat('ab',17),'hex'),'base64'))), '22023', 'invalid key length 17 BKUP1');
select is(try('select public.backup_start(null)'), '22023', 'null key BKUP1');
select is((select count(*) from public.backup_state()), 2::bigint, 'ann state count still 2 after invalid starts');

-- 7. bob: try start('b1', ver('ann','k2')) = 'BKUP1'.
reset role;
select as_('bob');
select is(try(format('select start(%L, %s)', 'b1', ver('ann','k2'))), 'BKUP1', 'bob start b1 with ann k2 BKUP1');
reset role;
select as_('ann');

-- 8. ann start('k3', ver k2) ok; try start('k4', ver k3) = 'RLMT1'. reset role; update app_private.backup_versions set created_at = now() - interval '23 hours 59 minutes' where user_id = u('ann'); as ann: still 'RLMT1'. reset role; same update with interval '24 hours 1 minute'; as ann start('k4', ver k3) ok.
select ok(start('k3', ver('ann','k2')) > 0, 'ann start k3 with ver k2 ok');
select is(try(format('select start(%L, %s)', 'k4', ver('ann','k3'))), 'RLMT1', 'ann start k4 with ver k3 RLMT1');
reset role;
update app_private.backup_versions set created_at = now() - interval '23 hours 59 minutes' where user_id = u('ann');
select as_('ann');
select is(try(format('select start(%L, %s)', 'k4', ver('ann','k3'))), 'RLMT1', 'ann start k4 after 23h59 still RLMT1');
reset role;
update app_private.backup_versions set created_at = now() - interval '24 hours 1 minute' where user_id = u('ann');
select as_('ann');
select ok(start('k4', ver('ann','k3')) > 0, 'ann start k4 after 24h1m ok');

-- 9. ann start('k5', ver k4) ok. reset role; age all ann rows to now() - interval '25 hours'; as ann try start('k6', ver k5) = 'RLMT1'; state count 5.
select ok(start('k5', ver('ann','k4')) > 0, 'ann start k5 with ver k4 ok');
reset role;
update app_private.backup_versions set created_at = now() - interval '25 hours' where user_id = u('ann');
select as_('ann');
select is(try(format('select start(%L, %s)', 'k6', ver('ann','k5'))), 'RLMT1', 'ann start k6 with ver k5 RLMT1');
select is((select count(*) from public.backup_state()), 5::bigint, 'ann state count 5');
select is(start('k1', ver('ann','k5')), ver('ann','k1'), 'limit: go back works at five versions');
select is((select count(*) from public.backup_state()), 5::bigint, 'limit: go back adds no version');
select is(try(format('select start(%L, %s)','k3',ver('ann','k1'))), 'ok', 'limit: go back to k3 ok');
select is(try(format('select start(%L, %s)','k5',ver('ann','k3'))), 'ok', 'limit: go back to k5 ok');
select is(try(format('select start(%L, %s)','k6',ver('ann','k5'))), 'RLMT1', 'limit: a new key is still refused after going back');


-- Test case 1: cat starts two versions and inserts a row directly
reset role;
select as_('cat');
select start('c1');
select start('c2', ver('cat','c1'));

reset role;
reset role;
insert into app_private.backup_rows(user_id, version, message_id, actor, kind, hash, data, saved_at)
  values (u('cat'), ver('cat','c1'), mid('M1'), zero(), 'message',
          decode(repeat('ab',32),'hex'), decode(repeat('ab',40),'hex'), now());
reset role;

-- Test case 2: close c1 and check state
reset role;
select as_('cat');
select is(try('select public.backup_close(ver(''cat'',''c1''))'), 'ok', 'cat closes c1');
select is((select count(*) from public.backup_state()), 2::bigint, 'state shows 2 rows after closing c1');
reset role;
select is((select erase_at from app_private.backup_versions
           where user_id=u('cat') and version=ver('cat','c1')),
          now() + interval '7 days', 'c1 erase_at set to now + 7 days');
reset role;
select is((select erase_at from app_private.backup_versions
           where user_id=u('cat') and version=ver('cat','c2')),
          null::timestamptz, 'c2 erase_at remains null');

-- Test case 3: adjust erase_at and close again
reset role;
reset role;
update app_private.backup_versions
  set erase_at = erase_at - interval '1 day'
  where user_id=u('cat') and version=ver('cat','c1');
reset role;

reset role;
select as_('cat');
select is(try('select public.backup_close(ver(''cat'',''c1''))'), 'ok', 'cat closes c1 again');
reset role;
select is((select erase_at from app_private.backup_versions
           where user_id=u('cat') and version=ver('cat','c1')),
          now() + interval '6 days', 'erase_at unchanged after second close');

-- Test case 4: close with undo
reset role;
select as_('cat');
select is(try('select public.backup_close(ver(''cat'',''c1''), true)'), 'ok', 'cat closes c1 with undo');
reset role;
select is((select erase_at from app_private.backup_versions
           where user_id=u('cat') and version=ver('cat','c1')),
          null::timestamptz, 'c1 erase_at cleared after undo');

-- Test case 5: invalid version and bob cases
reset role;
select as_('cat');
select is(try('select public.backup_close(999999999)'), 'BKUP1', 'invalid version returns BKUP1');
reset role;
select as_('bob');
select is(try('select public.backup_close()'), 'BKUP1', 'bob with no versions returns BKUP1');
reset role;
select as_('bob');
select is(try('select public.backup_close(ver(''cat'',''c1''))'), 'BKUP1', 'bob closing cat’s version returns BKUP1');
reset role;
select as_('cat');
reset role;
select is((select erase_at from app_private.backup_versions
           where user_id=u('cat') and version=ver('cat','c1')),
          null::timestamptz, 'cat’s erase_at stays null after bob’s attempt');

-- Test case 6: close all versions and test operations on closed version
reset role;
select as_('cat');
select is(try('select public.backup_close()'), 'ok', 'cat closes all versions');
reset role;
select is((select erase_at from app_private.backup_versions
           where user_id=u('cat') and version=ver('cat','c1')),
          now() + interval '7 days', 'c1 erase_at set to now + 7 days after close all');
reset role;
select is((select erase_at from app_private.backup_versions
           where user_id=u('cat') and version=ver('cat','c2')),
          now() + interval '7 days', 'c2 erase_at set to now + 7 days after close all');
select is((select count(*) from public.backup_state()), 2::bigint, 'state still lists 2 rows');

reset role;
select as_('cat');
select is(try('select * from public.backup_put(ver(''cat'',''c2''), jsonb_build_array(mrow(mid(''M1''))))'), 'BKUP1', 'put on closed c2 returns BKUP1');
reset role;
select as_('cat');
select is(try('select public.backup_half_put(ver(''cat'',''c2''), mid(''H1''), b64(32))'), 'BKUP1', 'half_put on closed c2 returns BKUP1');
reset role;
select as_('cat');
select is(try('select start(''c2'', ver(''cat'',''c2''))'), 'BKUP1', 'start on closed c2 returns BKUP1');

reset role;
select as_('cat');
select is(try('select count(*) from public.backup_get(ver(''cat'',''c1''))'), 'ok', 'count rows from closed c1 succeeds');

-- Test case 7: erase job effect
reset role;
reset role;
update app_private.backup_versions
  set erase_at = now() - interval '1 minute'
  where user_id=u('cat') and version=ver('cat','c1');
reset role;

reset role;
select as_('cat');
select is((select count(*) from public.backup_state()), 1::bigint, 'state no longer lists c1 after erase');
select is(try('select * from public.backup_get(ver(''cat'',''c1''))'), 'BKUP1', 'select from expired c1 returns BKUP1');

reset role;
select as_('cat');
create temp table t as select ver('cat','c1') v;
grant select on t to authenticated;

-- Test case 8: daily cleanup job
reset role;
reset role;
insert into app_private.backup_half_reads(user_id, session_id, version, result, read_at)
  values (u('cat'), gen_random_uuid(), ver('cat','c1'), 'ok', now() - interval '91 days'),
         (u('cat'), gen_random_uuid(), ver('cat','c1'), 'ok', now() - interval '89 days');

do $$ begin execute (select command from cron.job where jobname = 'backup-cleanup'); end $$;

reset role;
reset role;
select is((select count(*) from cron.job where jobname = 'backup-cleanup'), 1::bigint, 'cleanup job exists');
reset role;
select is((select schedule from cron.job where jobname = 'backup-cleanup'), '47 3 * * *', 'cleanup job schedule correct');
reset role;
select is((select count(*) from app_private.backup_versions where user_id=u('cat') and version=ver('cat','c1')), 0::bigint, 'c1 version row removed');
reset role;
select is((select count(*) from app_private.backup_rows where user_id=u('cat') and version=ver('cat','c1')), 0::bigint, 'c1 backup_rows removed');
reset role;
select is((select count(*) from app_private.backup_versions where user_id=u('cat') and version=ver('cat','c2')), 1::bigint, 'c2 version remains');
reset role;
select is((select count(*) from app_private.backup_half_reads where user_id=u('cat')), 1::bigint, 'only one half read of cat remains');

-- without a backup, delete for everyone answers as before
reset role;
select as_('bob');
insert into public.messages(id, conversation_id, sender_id, body, ciphertext, olm_type)
  values (mid('N1'), g('AB'), auth.uid(), ph(), ct(10,'N'), 0);
select lives_ok($$select public.delete_message(mid('N1'))$$, 'no backup: delete for everyone succeeds');
reset role;
select is((select count(*) from app_private.backup_versions where user_id = u('bob')), 0::bigint, 'bob has no backup');
select is((select deleted is not null and ciphertext is null from public.messages where id = mid('N1')), true,
  'no backup: the message is deleted');


-- undo on an open version is fine and changes nothing; unknown or foreign versions are refused
reset role;
select as_('bob');
select start('undo1');
reset role;
create temp table before_u as select * from app_private.backup_versions;
select as_('bob');
select is(try(format('select public.backup_close(%s, true)', ver('bob','undo1'))), 'ok', 'undo on an open version answers ok');
select is(try('select public.backup_close(999999999, true)'), 'BKUP1', 'undo of a version that does not exist');
select is(try(format('select public.backup_close(%s, true)', ver('ann','k1'))), 'BKUP1', 'undo of another person''s version');
reset role;
select is((select count(*) from (select * from app_private.backup_versions except select * from before_u) x), 0::bigint, 'undo changed no version');
select is((select count(*) from app_private.backup_versions), (select count(*) from before_u), 'and no version came or went');
reset role;
select * from finish();
rollback;
