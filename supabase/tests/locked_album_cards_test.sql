begin;
select plan(34);

-- Sticker albums opened to one private chat (20261226140000_locked_album_cards.sql).
--
--   ann  owner of A (one sticker), E (empty)
--   bob  AB with ann       cat  AC with ann, and in group G with ann and bob
--   dee  no chat with ann

create function u(n text) returns uuid language sql immutable as $$
  select ('00000000-0000-0000-0000-00001c2614' || case n
    when 'ann' then '01' when 'bob' then '02' when 'cat' then '03' when 'dee' then '04' end)::uuid
$$;
create function sid(n text) returns uuid language sql immutable as $$
  select ('1c261400-0000-0000-0000-' || right(u(n)::text, 12))::uuid
$$;
create function k(n text) returns text language sql immutable as $$
  select rtrim(replace(encode(sha256(convert_to(n, 'UTF8')), 'base64'), E'\n', ''), '=')
$$;
create function sig(n text) returns text language sql immutable as $$
  select rtrim(replace(encode(sha512(convert_to(n, 'UTF8')), 'base64'), E'\n', ''), '=')
$$;
insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data)
  select u(n), 'ac-' || n || '@mail.test', now(), json_build_object('full_name', initcap(n))::jsonb
    from unnest(array['ann','bob','cat','dee']) n;
insert into app_private.allowlist(email) select email from auth.users where email like 'ac-%@mail.test';
insert into auth.sessions (id, user_id, created_at, updated_at)
  select sid(n), u(n), now(), now() from unnest(array['ann','bob','cat','dee']) n;
insert into app_private.tag_finds(finder, found_id) values
  (u('ann'), u('bob')), (u('ann'), u('cat')), (u('ann'), u('dee'));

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
create function val(q text) returns text language plpgsql as $$
declare r text;
begin execute q into r; return coalesce(r, '<null>'); exception when others then return sqlstate; end $$;
create temp table ids(name text primary key, id uuid);
grant select, insert on ids to authenticated, anon;
create function g(n text) returns uuid language sql stable as $$ select id from ids where name = n $$;
create function opens(album text, chat uuid) returns text language sql as $$
  select try(format('select public.open_sticker_album(%L, %L)', g(album), chat))
$$;
create function closes(album text, chat uuid) returns text language sql as $$
  select try(format('select public.close_sticker_album(%L, %L)', g(album), chat))
$$;
create function reads() returns text language sql as $$
  select val(format('select string_agg(s::text, '','') from public.album_stickers(%L) s', g('A')))
$$;
create function file() returns bigint language sql stable as $$
  select count(*) from storage.objects where bucket_id = 'stickers' and name = g('S') || '.webp'
$$;

do $$
declare n text;
begin
  foreach n in array array['ann','bob','cat','dee'] loop
    perform as_(n);
    perform public.activate_session();
    perform public.publish_olm_keys(k(n || '-I'), k(n || '-S'), sig(n), array[k(n || '1')], k(n || '-F'));
    execute 'reset role';
  end loop;
end $$;

insert into ids values ('S', '1c2a0000-0000-0000-0000-000000000001'), ('S2', '1c2a0000-0000-0000-0000-000000000002');
insert into public.stickers(id, owner_id) values (g('S'), u('ann')), (g('S2'), u('ann'));
insert into storage.objects(bucket_id, name, owner_id, metadata)
values ('stickers', g('S') || '.webp', u('ann'), '{"size":3}'::jsonb);

select as_('ann');
insert into ids values ('AB', public.start_direct_conversation(u('bob')));
insert into ids values ('AC', public.start_direct_conversation(u('cat')));
insert into ids values ('G', public.start_group_conversation('Three', array[u('bob'), u('cat')]));
insert into ids values ('A', public.create_sticker_album('Cats')), ('E', public.create_sticker_album('Empty'));
select public.add_sticker_to_album(g('A'), g('S'));
select commit_check();
reset role;

-- 1 who may call it
select ok(not has_function_privilege('anon', 'public.open_sticker_album(uuid, uuid)', 'execute'), 'anon cannot open an album');
select ok(not has_function_privilege('anon', 'public.close_sticker_album(uuid, uuid)', 'execute'), 'nor close one');
select ok(not has_table_privilege('authenticated', 'app_private.sticker_album_grants', 'select'), 'members cannot read the list');
select is((select relrowsecurity from pg_class where oid = 'app_private.sticker_album_grants'::regclass), true, 'and RLS is on');

-- 2 before it is opened
select as_('bob');
select is(reads(), '42501', 'bob, who only knows the id, may not read the album');
select is(file(), 0::bigint, 'nor its sticker''s picture');
select is(opens('A', g('AB')), '42501', 'and cannot open somebody else''s album to himself');
reset role;

-- 3 what ann may open, and to whom
select as_('ann');
select is(opens('A', g('G')), '42501', 'not to a group');
select is(opens('A', gen_random_uuid()), '42501', 'nor to a chat that does not exist');
select is(opens('A', null), '42501', 'nor to none');
select is(opens('E', g('AB')), '22023', 'an empty album is refused');
reset role;
select as_('dee');
select is(opens('A', g('AB')), '42501', 'a stranger cannot open it into a chat of others');
reset role;
select is((select count(*) from app_private.sticker_album_grants where album_id in (g('A'), g('E'))), 0::bigint, 'nothing was opened by all that');
select as_('ann');
select is(opens('A', g('AB')), 'ok', 'to her chat with bob');
select is(opens('A', g('AB')), 'ok', 'twice is harmless (a retried send)');
reset role;

-- 4 the one member it was opened to
select as_('bob');
select is(reads(), g('S')::text, 'bob reads the album');
select is(file(), 1::bigint, 'and the picture');
select is(try(format('select public.add_sticker_favourite(%L)', g('S'))), 'ok', 'he may keep a sticker of it');
select is(try(format('select public.remove_sticker_favourite(%L)', g('S'))), 'ok', 'fixture: and lets it go again');
insert into ids values ('B', public.add_shared_album(g('A')));
select is((select name from public.sticker_albums where id = g('B')), 'Cats', 'he adds the album');
reset role;

-- 5 nobody else
select as_('cat');
select is(reads(), '42501', 'cat, in another chat and in a group with both, may not');
select is(file(), 0::bigint, 'nor see the picture');
select is(try(format('select public.add_shared_album(%L)', g('A'))), '42501', 'nor add it');
select is(try(format('select public.add_shared_album_to_favourites(%L)', g('A'))), '42501', 'nor to the favourites');
reset role;
select as_('dee');
select is(reads(), '42501', 'a stranger may not');
reset role;

-- 6 closing
select as_('bob');
select is(closes('A', g('AB')), 'ok', 'bob closing it');
select is(reads(), g('S')::text, 'changes nothing: it is not his');
reset role;
select as_('ann');
select is(closes('A', g('AB')), 'ok', 'ann closes it');
select public.add_sticker_to_album(g('A'), g('S2'));
reset role;
select as_('bob');
select is(reads(), '42501', 'bob may not read it any more');
select is((select count(*) from public.sticker_album_items where album_id = g('B')), 1::bigint, 'his own copy stays');
select is(file(), 1::bigint, 'with its picture');
reset role;

-- 7 it goes with the album
select as_('ann');
select is(opens('A', g('AC')), 'ok', 'opened to cat');
select is(try(format('select public.delete_sticker_album(%L)', g('A'))), 'ok', 'and the album deleted');
reset role;
select is((select count(*) from app_private.sticker_album_grants where album_id in (g('A'), g('E'))), 0::bigint, 'nothing is left');

select * from finish();
rollback;
