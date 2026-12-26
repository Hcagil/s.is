begin;
select plan(48);

-- Locked photos, files, places, contacts and stickers of a 1:1 chat
-- (20261230100000_locked_kinds.sql).
--
-- Contract:
--   A locked row may carry one path, exactly <chat id>/<message id>.bin, and no
--   other content column. set_lock_level writes only the caller's own device,
--   only from the session that published its keys; 1..99. A new session or new
--   keys put the level back to 1; the same keys again keep it. olm_identity
--   returns it. Once a 1:1 is locked, a plain photo, sticker, album card, poll,
--   contact or place is ENCR1 from a phone at level 2 and passes from one at
--   level 1; in a chat that is not locked it always passes.
--
--   ann, bob  AB, locked    cat  AC with ann, not locked    dee  no keys

create function u(n text) returns uuid language sql immutable as $$
  select ('00000000-0000-0000-0000-00001c2600' || case n
    when 'ann' then '01' when 'bob' then '02' when 'cat' then '03' when 'dee' then '04' end)::uuid
$$;
create function sid(n text) returns text language sql immutable as $$
  select '1c260000-0000-0000-0000-' || right(u(n)::text, 12)
$$;
create function k(n text) returns text language sql immutable as $$
  select rtrim(replace(encode(sha256(convert_to(n, 'UTF8')), 'base64'), E'\n', ''), '=')
$$;
create function sig(n text) returns text language sql immutable as $$
  select rtrim(replace(encode(sha512(convert_to(n, 'UTF8')), 'base64'), E'\n', ''), '=')
$$;
create function mid(n text) returns uuid language sql immutable as $$ select md5('lk-' || n)::uuid $$;

insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data)
  select u(n), 'lk-' || n || '@mail.test', now(), json_build_object('full_name', initcap(n))::jsonb
    from unnest(array['ann','bob','cat','dee']) n;
insert into app_private.allowlist(email) select email from auth.users where email like 'lk-%@mail.test';
insert into auth.sessions (id, user_id, created_at, updated_at)
  select sid(n)::uuid, u(n), now(), now() from unnest(array['ann','bob','cat','dee']) n;
insert into auth.sessions (id, user_id, created_at, updated_at)
  values ('1c26ffff-0000-0000-0000-000000000001', u('ann'), now() + interval '1 second', now());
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
create function lvl(n text) returns int language sql stable security definer as $$
  select lock_level from app_private.olm_devices where user_id = u(n)
$$;
create function setl(l int) returns text language sql as $$
  select try(format('select public.set_lock_level(%s::smallint)', coalesce(l::text, 'null')))
$$;
create temp table chats(name text primary key, id uuid);
grant select, insert on chats to authenticated;
create function c(n text) returns uuid language sql stable as $$ select id from chats where name = n $$;
-- A locked row with [path] and [extra] = [value] beside it.
create function locked(id uuid, conv uuid, path text, extra text default null, val text default null)
returns text language sql as $$
  select try(format('insert into public.messages(id, conversation_id, sender_id, body, ciphertext, olm_type, attachment_path%s)
    values (%L, %L, auth.uid(), ''🔒 Encrypted message'', ''QUFB'', 1, %L%s)',
    coalesce(', ' || extra, ''), id, conv, path, coalesce(', ' || val, '')))
$$;
create function plain(conv uuid, cols text, vals text, b text default '') returns text language sql as $$
  select try(format('insert into public.messages(conversation_id, sender_id, body, %s) values (%L, auth.uid(), %L, %s)',
    cols, conv, b, vals))
$$;

do $$
declare n text;
begin
  foreach n in array array['ann','bob','cat','dee'] loop
    perform as_(n);
    perform public.activate_session();
    execute 'reset role';
  end loop;
end $$;create function contact(conv uuid) returns text language sql as $$
  select try(format('select public.send_contact(%L, %L, ''Ann Lee'', ''+90 555'')', conv, gen_random_uuid()))
$$;
create function place(conv uuid) returns text language sql as $$
  select try(format('select public.send_location(%L, %L, 41.0::float8, 29.0::float8, ''Pier'', ''Iskele Sk. 1'')', conv, gen_random_uuid()))
$$;

select as_('ann'); select is(pub('ann'), 'ok', 'fixture: ann publishes'); reset role;
select as_('bob'); select is(pub('bob'), 'ok', 'fixture: bob publishes'); reset role;
select as_('cat'); select is(pub('cat'), 'ok', 'fixture: cat publishes'); reset role;
select as_('ann');
insert into chats select 'ab', public.start_direct_conversation(u('bob'));
insert into chats select 'ac', public.start_direct_conversation(u('cat'));
reset role;

-- The insert policy only takes a path whose object the sender uploaded.
insert into storage.objects(bucket_id, name, owner_id)
  select 'attachments', p, u('ann')::text from unnest(array[
    c('ab') || '/' || mid('1') || '.bin', c('ab') || '/' || mid('3') || '.bin', c('ab') || '/' || mid('3') || '.bin.t',
    c('ac') || '/' || mid('3') || '.bin', c('ab') || '/holiday.jpg', c('ab') || '/a.png', c('ab') || '/b.png',
    c('ac') || '/b.png']) p;

-- 1 what a phone's app can open ---------------------------------------------
select ok(not has_function_privilege('anon', 'public.set_lock_level(smallint)', 'execute'), 'anon cannot set a level');
select is(lvl('ann'), 1, 'published keys start at level 1');
select as_('ann');
select is(setl(0), '22023', 'level 0 is no level');
select is(setl(100), '22023', 'nor is 100');
select is(setl(null), '22023', 'nor is null');
select is(setl(2), 'ok', 'ann sets level 2');
reset role;
select is(lvl('ann'), 2, 'it is stored');
select is(lvl('bob'), 1, 'and only for ann');
select as_('bob');
select is((select lock_level from public.olm_identity(u('ann')))::int, 2, 'bob''s phone is told');
reset role;
select as_('ann');
select is((select lock_level from public.olm_identity(u('bob')))::int, 1, 'and ann''s phone that bob''s app is older');
reset role;
select as_('dee'); select is(setl(2), '42501', 'without keys there is no level'); reset role;
select as_('ann'); select is(pub('ann'), 'ok', 'the same keys again'); reset role;
select is(lvl('ann'), 2, 'keep the level');
select as_('ann', '1c26ffff-0000-0000-0000-000000000001');
select is(setl(2), '42501', 'another session of ann cannot set it');
select is(public.activate_session(), true, 'fixture: ann signs in on a new phone');
select is(setl(2), '42501', 'nor before that phone published');
select is(pub('ann', 'ann-new'), 'ok', 'it publishes keys of its own');
reset role;
select is(lvl('ann'), 1, 'and starts at level 1 again: it may hold an older app');
select as_('ann', '1c26ffff-0000-0000-0000-000000000001');

-- 2 the path of a locked file ------------------------------------------------
select is(locked(mid('0'), c('ab'), c('ab') || '/' || mid('0') || '.bin'), '42501', 'a file nobody uploaded is refused');
select is(locked(mid('1'), c('ab'), c('ab') || '/' || mid('1') || '.bin'), 'ok', 'a locked row with its own file');
select is(locked(mid('2'), c('ab'), null), 'ok', 'and one without a file');
select is(locked(mid('3'), c('ab'), c('ab') || '/holiday.jpg'), '23514', 'a path that says something is refused');
select is(locked(mid('3'), c('ab'), c('ab') || '/' || mid('1') || '.bin'), '23514', 'another message''s file too');
select is(locked(mid('3'), c('ab'), c('ac') || '/' || mid('3') || '.bin'), '42501', 'another chat''s too');
select is(locked(mid('3'), c('ab'), c('ab') || '/' || mid('3') || '.bin.t'), '23514', 'the small copy is not the file');
select is(locked(mid('3'), c('ab'), c('ab') || '/' || mid('3') || '.bin', x.col, x.val), '23514', x.col || ' beside a locked file is refused')
  from (values ('attachment_name', '''plan.pdf'''), ('attachment_mime', '''image/png'''),
               ('attachment_size', '5'), ('attachment_preview', '''AAAA'''),
               ('photo_group', quote_literal(mid('g')))) x(col, val);

-- 3 nothing plain into a locked chat from an app that can lock it ----------
select is(contact(c('ab')), 'ok', 'level 1: a plain contact still goes, as before the update');
select is(plain(c('ab'), 'attachment_path', quote_literal(c('ab') || '/a.png')), 'ok', 'level 1: a plain photo too');
select is(setl(2), 'ok', 'ann''s app is updated');
select is(contact(c('ab')), 'ENCR1', 'level 2: a plain contact is refused');
select is(plain(c('ab'), 'attachment_path', quote_literal(c('ab') || '/b.png')), 'ENCR1', 'a plain photo');
select is(place(c('ab')), 'ENCR1', 'a plain place');
select is(plain(c('ab'), 'forwarded', 'false', 'words'), 'ENCR1', 'plain words');
select is(contact(c('ac')), 'ok', 'a chat that is not locked takes them');
select is(plain(c('ac'), 'attachment_path', quote_literal(c('ac') || '/b.png')), 'ok', 'photos too');
reset role;
select as_('bob');
select is(contact(c('ab')), 'ok', 'bob''s older app is not cut off');
reset role;

-- 4 deleting -----------------------------------------------------------------
select as_('ann', '1c26ffff-0000-0000-0000-000000000001');
select is(try(format('select public.delete_message(%L)', mid('1'))), 'ok', 'ann deletes the locked photo');
reset role;
select is((select concat_ws('|', ciphertext, attachment_path) from public.messages where id = mid('1')), '',
  'nothing of it stays on the row');

-- A new sign-in with the keys of before: the level starts over.
reset role;
insert into auth.sessions (id, user_id, created_at, updated_at)
  values ('1c26ffff-0000-0000-0000-000000000002', u('ann'), now() + interval '2 seconds', now());
update app_private.olm_devices set lock_level = 2 where user_id = u('ann');
select as_('ann', '1c26ffff-0000-0000-0000-000000000002');
select is(public.activate_session(), true, 'fixture: ann signs in again');
select is(pub('ann', 'ann-new'), 'ok', 'the same keys, from the new sign-in');
reset role;
select is(lvl('ann'), 1, 'start at level 1 too: the app may be older now');

select * from finish();
rollback;
