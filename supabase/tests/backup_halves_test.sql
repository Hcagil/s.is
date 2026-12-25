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

-- pgTAP tests for backup_half_put behaviour
-- Note: header.sql already executed, so we only add test cases here.

-- 1. Put half H1 with valid 32‑byte base64
reset role;
select as_('ann');
select start('h1');
reset role;
select as_('ann');
select public.backup_half_put(ver('ann','h1'), mid('H1'), b64(32));
reset role;
select is((select count(*) from app_private.backup_halves where version = ver('ann','h1') and half_id = mid('H1')), 1::bigint, 'Half H1 stored once');
reset role;
select is((select confirmed from app_private.backup_halves where version = ver('ann','h1') and half_id = mid('H1')), false, 'Half H1 not confirmed');
reset role;
select as_('ann');
select is((select half_id from public.backup_state()), null::uuid, 'State half_id is null after first put');

-- 1b. Same call again should be idempotent
reset role;
select as_('ann');
select public.backup_half_put(ver('ann','h1'), mid('H1'), b64(32));
reset role;
select is((select count(*) from app_private.backup_halves where version = ver('ann','h1') and half_id = mid('H1')), 1::bigint, 'Half H1 still one row after duplicate put');

-- 2. Put different bytes under same half id
select is(try(format('select public.backup_half_put(%s, %L, %L)', ver('ann','h1'), mid('H1'), b64(32,'cd'))), '22023', 'other bytes under a used id');
reset role;
select is((select confirmed from app_private.backup_halves where version = ver('ann','h1') and half_id = mid('H1')), false, 'Half H1 remains unconfirmed after byte change');
reset role;
select is((select half from app_private.backup_halves where version = ver('ann','h1') and half_id = mid('H1')), decode(b64(32),'base64'), 'Half H1 bytes updated');

-- 2b. Invalid byte lengths
select is(try(format('select public.backup_half_put(%s, %L, %L)', ver('ann','h1'), mid('H3'), b64(31))), '22023', 'Error on 31‑byte base64');
select is(try(format('select public.backup_half_put(%s, %L, %L)', ver('ann','h1'), mid('H3'), b64(33))), '22023', 'Error on 33‑byte base64');

-- 3. Confirm unknown half id
select is(try(format('select public.backup_half_put(%s, %L)', ver('ann','h1'), mid('H9'))), '22023', 'Confirm unknown half id fails');

-- 4. Confirm known half id H1
reset role;
select as_('ann');
select public.backup_half_put(ver('ann','h1'), mid('H1'));
reset role;
select as_('ann');
select is((select half_id from public.backup_state()), mid('H1'), 'State half_id set to H1 after confirm');
reset role;
select is((select confirmed from app_private.backup_halves where version = ver('ann','h1') and half_id = mid('H1')), true, 'Half H1 confirmed');
reset role;
select as_('ann');
select public.backup_half_put(ver('ann','h1'), mid('H1'));
reset role;
select is((select confirmed from app_private.backup_halves where version = ver('ann','h1') and half_id = mid('H1')), true, 'Confirming again is idempotent');

-- 5. Put second half H2 and confirm
reset role;
select as_('ann');
select public.backup_half_put(ver('ann','h1'), mid('H2'), b64(32, 'cd'));
reset role;
select is((select count(*) from app_private.backup_halves where version = ver('ann','h1')), 2::bigint, 'Two halves stored before confirm');
reset role;
select as_('ann');
select public.backup_half_put(ver('ann','h1'), mid('H2'));
reset role;
select as_('ann');
select is((select half_id from public.backup_state()), mid('H2'), 'State half_id updated to H2');
reset role;
select is((select count(*) from app_private.backup_halves where version = ver('ann','h1')), 1::bigint, 'Only confirmed half remains after confirm');

-- 6. Unconfirmed limit of 5
-- Put H11..H15
reset role;
select as_('ann');
select public.backup_half_put(ver('ann','h1'), mid('H11'), b64(32));
reset role;
select as_('ann');
select public.backup_half_put(ver('ann','h1'), mid('H12'), b64(32));
reset role;
select as_('ann');
select public.backup_half_put(ver('ann','h1'), mid('H13'), b64(32));
reset role;
select as_('ann');
select public.backup_half_put(ver('ann','h1'), mid('H14'), b64(32));
reset role;
select as_('ann');
select public.backup_half_put(ver('ann','h1'), mid('H15'), b64(32));
-- Age them
reset role;
update app_private.backup_halves
  set created_at = now() - make_interval(mins => 19) where half_id = mid('H11');
reset role;
update app_private.backup_halves
  set created_at = now() - make_interval(mins => 18) where half_id = mid('H12');
reset role;
update app_private.backup_halves
  set created_at = now() - make_interval(mins => 17) where half_id = mid('H13');
reset role;
update app_private.backup_halves
  set created_at = now() - make_interval(mins => 16) where half_id = mid('H14');
reset role;
update app_private.backup_halves
  set created_at = now() - make_interval(mins => 15) where half_id = mid('H15');
-- Put H16, should evict oldest (H11)
reset role;
select as_('ann');
select public.backup_half_put(ver('ann','h1'), mid('H16'), b64(32));
reset role;
select is((select count(*) from app_private.backup_halves where version = ver('ann','h1') and confirmed = false), 5::bigint, 'Five unconfirmed rows after eviction');
reset role;
select is((select exists(select 1 from app_private.backup_halves where half_id = mid('H11'))), false, 'Oldest half H11 evicted');
reset role;
select is((select exists(select 1 from app_private.backup_halves where half_id = mid('H16'))), true, 'New half H16 present');

-- 7. Non‑current version handling (continued)
reset role;
select as_('ann');
select ok(start('h2', ver('ann','h1')) > 0, 'second version');
select is(try(format('select public.backup_half_put(%s, %L, %L)', ver('ann','h1'), mid('H1'), b64(32))), 'BKUP1', 'put on old version');
select is(try(format('select public.backup_half_put(%s, %L)', ver('ann','h1'), mid('H2'))), 'BKUP1', 'confirm on old version');
select is(try(format('select public.backup_half_put(%s, %L, %L)', 999999999::bigint, mid('H1'), b64(32))), 'BKUP1', 'put on old version 999999999');
reset role;
select as_('bob');
select is(try(format('select public.backup_half_put(%s, %L, %L)', ver('ann','h2'), mid('H1'), b64(32))), 'BKUP1', 'put on new version');


reset role;
select as_('cat');
select start('r1');
select public.backup_half_put(ver('cat','r1'), mid('H1'), b64(32));
reset role;
create function hg(id text) returns text language sql as $$ select result || ':' || coalesce(half,'-') from public.backup_half_get(ver('cat','r1'), mid(id)) $$;
grant execute on function hg(text) to authenticated;

-- 1
select is(hg('H1'), 'ok:'||b64(32), 'hg H1 first read ok');
select is(hg('H2'), 'not_found:-', 'hg H2 not found');
select is(hg('H1'), 'ok:'||b64(32), 'hg H1 second read ok');

-- 2
select is(hg('H1'), 'limit:-', 'hg H1 third read limit');
select is(hg('H1'), 'limit:-', 'hg H1 fourth read limit');
reset role;
select is((select string_agg(result, ',' order by id) from app_private.backup_half_reads where user_id=u('cat')), 'ok,not_found,ok,limit', 'read results order');
select is((select count(*) from app_private.backup_half_reads where session_id = sid('cat')::uuid and version = ver('cat','r1')), 4::bigint, 'session_id and version match');

-- 3
reset role;
update app_private.backup_half_reads set read_at = read_at - interval '61 minutes';
select as_('cat');
select is(hg('H1'), 'ok:'||b64(32), 'hg H1 after 61 minutes ok');

-- 4
reset role;
delete from app_private.backup_half_reads;
select as_('cat');
select is(hg('H1'), 'ok:'||b64(32), 'hg H1 first after delete ok');
reset role;
update app_private.backup_half_reads set read_at = read_at - interval '2 hours';
select as_('cat');
select is(hg('H1'), 'ok:'||b64(32), 'hg H1 after 2 hours ok');
select is(hg('H1'), 'ok:'||b64(32), 'hg H1 second after 2 hours ok');
reset role;
update app_private.backup_half_reads set read_at = read_at - interval '2 hours';
select as_('cat');
select is(hg('H1'), 'ok:'||b64(32), 'hg H1 third after 2 hours ok');
select is(hg('H1'), 'ok:'||b64(32), 'hg H1 fourth after 2 hours ok');
reset role;
update app_private.backup_half_reads set read_at = read_at - interval '2 hours';
select as_('cat');
select is(hg('H1'), 'ok:'||b64(32), 'hg H1 fifth after 2 hours ok');
select is(hg('H1'), 'ok:'||b64(32), 'hg H1 sixth after 2 hours ok');
select is(hg('H1'), 'ok:'||b64(32), 'hg H1 seventh after 2 hours ok');
reset role;
update app_private.backup_half_reads set read_at = read_at - interval '2 hours';
select as_('cat');
select is(hg('H1'), 'ok:'||b64(32), 'hg H1 eighth after 2 hours ok');
select is(hg('H1'), 'ok:'||b64(32), 'hg H1 ninth after 2 hours ok');
select is(hg('H1'), 'limit:-', 'hg H1 tenth after 2 hours limit');

-- 5
reset role;
update app_private.backup_half_reads set read_at = read_at - interval '25 hours';
select as_('cat');
select is(hg('H1'), 'ok:'||b64(32), 'hg H1 after 25 hours ok');


reset role;
select * from finish();
rollback;
