begin;
select plan(12);

-- Push targets of a locked group message (20261230140000_group_push.sql).
--   Every member with preview full gets the ciphertext, olm_type 2 and the
--   sender's id, under the title an ordinary group message has. While the
--   session's key waits for that phone it comes too (key_ciphertext,
--   key_olm_type), with sender_key when it starts an Olm session (type 0).
--   Preview sender or none: none of these.
--
--   ann sends    bob key of type 0    cat key of type 1    dee preview 'sender'

create function u(n text) returns uuid language sql immutable as $$
  select ('00000000-0000-0000-0000-00001c2617' || case n
    when 'ann' then '01' when 'bob' then '02' when 'cat' then '03' when 'dee' then '04'
    when 'eve' then '05' when 'old' then '06' when 'bot' then '07' when 'off' then '08' end)::uuid
$$;
create function sid(n text) returns text language sql immutable as $$
  select '1c261700-0000-0000-0000-' || right(u(n)::text, 12)
$$;
create function k(n text) returns text language sql immutable as $$
  select rtrim(replace(encode(sha256(convert_to(n, 'UTF8')), 'base64'), E'\n', ''), '=')
$$;
create function sig(n text) returns text language sql immutable as $$
  select rtrim(replace(encode(sha512(convert_to(n, 'UTF8')), 'base64'), E'\n', ''), '=')
$$;
create function mid(n text) returns uuid language sql immutable as $$ select md5('gp-' || n)::uuid $$;

insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data)
  select u(n), 'gp-' || n || '@mail.test', now(), json_build_object('full_name', initcap(n))::jsonb
    from unnest(array['ann','bob','cat','dee']) n;
insert into app_private.allowlist(email) select email from auth.users where email like 'gp-%@mail.test';
insert into auth.sessions (id, user_id, created_at, updated_at)
  select sid(n)::uuid, u(n), now(), now() from unnest(array['ann','bob','cat','dee']) n;
insert into app_private.tag_finds(finder, found_id)
  select u('ann'), u(n) from unnest(array['bob','cat','dee']) n;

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
  foreach n in array array['ann','bob','cat','dee'] loop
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
insert into chats select 'g', public.start_group_conversation('Hikers', array[u('bob'), u('cat'), u('dee')]);
reset role;

create function share(variadic who text[]) returns jsonb language sql stable as $$
  select coalesce(jsonb_agg(jsonb_build_object('user_id', u(n), 'identity_key', k(n || '-I'),
           'ciphertext', 'S2V5' || n, 'olm_type', case n when 'bob' then 0 else 1 end)), '[]'::jsonb) from unnest(who) n
$$;
create function start(conv uuid, s text, shares jsonb) returns text language sql as $$
  select try(format('select public.start_group_session(%L, %L, %L, %L::jsonb)', conv, k(s), sig(s), shares))
$$;
create function send(id text, conv uuid, s text, t int default 2) returns text language sql as $$
  select try(format('insert into public.messages(id, conversation_id, sender_id, body, ciphertext, olm_type)
    values (%L, %L, auth.uid(), ''🔒 Encrypted message'', %L, %s)', mid(id), conv, k(s) || ':TWVn', t))
$$;


reset role;
do $$
declare n text;
begin
  foreach n in array array['bob','cat','dee'] loop
    perform as_(n);
    perform public.register_device_token('gp-token-' || n, 'android', true);
    if n = 'dee' then insert into public.notification_settings(preview) values ('sender'); end if;
    execute 'reset role';
  end loop;
end $$;
select as_('ann');
select is(start(c('g'), 'a-1', share('bob', 'cat', 'dee')), 'ok', 'ann hands out a session');
select is(send('1', c('g'), 'a-1'), 'ok', 'fixture: her message');
reset role;
-- the row of [n]: "olm_type|sender_key|sender_id|key_ciphertext|key_olm_type"
create function pt(m text, n text) returns text language sql stable as $$
  select concat_ws('|', coalesce(olm_type::text, '-'), coalesce(sender_key, '-'), coalesce(sender_id::text, '-'),
                   coalesce(key_ciphertext, '-'), coalesce(key_olm_type::text, '-'))
    from app_private.push_targets_for_message(mid(m)) where user_id = u(n)
$$;
select is(pt('1', 'bob'), '2|' || k('ann-I') || '|' || u('ann') || '|S2V5bob|0', 'a key that starts an Olm session comes with the sender''s identity key');
select is(pt('1', 'cat'), '2|-|' || u('ann') || '|S2V5cat|1', 'one of a running session without it');
select is(pt('1', 'dee'), '-|-|-|-|-', 'preview sender: nothing of the message');
select is((select title || '/' || sender || '/' || chat from app_private.push_targets_for_message(mid('1')) where user_id = u('bob')),
  'Ann @ Hikers/Ann/Hikers', 'title, sender and group as for any group message');
select is((select ciphertext from app_private.push_targets_for_message(mid('1')) where user_id = u('cat')), k('a-1') || ':TWVn', 'the ciphertext as stored');

-- a fetched key is not sent again
select as_('cat');
select public.group_keys_done(jsonb_build_array(jsonb_build_object('session_id', k('a-1'), 'from_user', u('ann'), 'opened', true)));
reset role;
select is(pt('1', 'cat'), '2|-|' || u('ann') || '|-|-', 'once fetched, the key stays away');

-- a key locked for an earlier phone of bob's is no use to this one
update app_private.group_key_shares set to_identity = k('old phone') where to_user = u('bob');
select is(pt('1', 'bob'), '2|-|' || u('ann') || '|-|-', 'a key for another phone is not sent');
update app_private.group_key_shares set to_identity = k('bob-I'), from_user = u('cat') where to_user = u('bob');
select is(pt('1', 'bob'), '2|-|' || u('ann') || '|-|-', 'nor one that another member handed on');

select is((select count(*)::int from app_private.push_targets_for_message(mid('1'))), 3, 'one row per phone');
select ok(not has_function_privilege('authenticated', 'public.push_targets(uuid)', 'execute')
          and has_function_privilege('service_role', 'public.push_targets(uuid)', 'execute'), 'only the sender of pushes may ask');

select * from finish();
rollback;
