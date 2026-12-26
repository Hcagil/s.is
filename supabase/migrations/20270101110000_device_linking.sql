-- Several devices per person, step 2: adding one by scanning a code.
--
--   1. begin    the computer sends its two public keys and the hash of a secret
--               it keeps, and gets a link id. It shows a code with the id, the
--               keys and a second secret for the phone's answer.
--   2. approve  the main phone scans the code, signs, and says yes. It takes the
--               keys from the code, not from here.
--   3. claim    the computer asks with its own secret. The device-link function
--               makes a session, bind_device_link ties it to the device, and only
--               then does the session leave the function.
--
-- begin and claim have no account behind them, so they go through the function
-- (service role) and say nothing about anybody: a code that is unknown, used,
-- too old or asked for with another secret is 'gone', all the same. The secret
-- of the claim is not in the code, so who sees the screen cannot claim.
-- A code lives 5 minutes and binds one device once.
-- Errors: DLNK1 the code is gone, DLNK2 four devices already, RLMT1 too many
-- calls, 42501 not permitted, 22023 bad input.

create table app_private.device_links (
  id             uuid primary key default gen_random_uuid(),
  claim_hash     text not null check (claim_hash ~ '^[0-9a-f]{64}$'),
  identity_key   text not null check (identity_key ~ '^[A-Za-z0-9+/]{43}$'),
  signing_key    text not null check (signing_key ~ '^[A-Za-z0-9+/]{43}$' and signing_key <> identity_key),
  name           text not null check (char_length(btrim(name)) between 1 and 64 and name !~ '[[:cntrl:]]'),
  kind           text not null check (kind in ('computer', 'phone', 'tablet')),
  expires_at     timestamptz not null default clock_timestamp() + interval '5 minutes',
  user_id        uuid references auth.users(id) on delete cascade,
  main_identity  text,
  main_signature text check (main_signature ~ '^[A-Za-z0-9+/]{86}$'),
  answer         text check (char_length(answer) between 1 and 4096),
  approved_at    timestamptz,
  taken_at       timestamptz,
  check ((approved_at is null) = (user_id is null)
     and (user_id is null) = (main_identity is null)
     and (user_id is null) = (main_signature is null))
);
create index device_links_user_idx on app_private.device_links (user_id);
create index device_links_expires_idx on app_private.device_links (expires_at);
alter table app_private.device_links enable row level security;
revoke all on app_private.device_links from public, anon, authenticated;

-- Counted calls: by person and device, or by the hash of an address.
create table app_private.device_calls (
  user_id   uuid references auth.users(id) on delete cascade,
  who       text not null,
  kind      text not null,
  called_at timestamptz not null default clock_timestamp()
);
create index device_calls_idx on app_private.device_calls (kind, who, called_at);
create index device_calls_user_idx on app_private.device_calls (user_id);
alter table app_private.device_calls enable row level security;
revoke all on app_private.device_calls from public, anon, authenticated;

-- Counts this call and refuses it (RLMT1) over [most] in an hour.
create function app_private.count_device_call(p_kind text, p_who text, most int) returns void
language plpgsql security definer set search_path = '' as $$
declare
  n int;
begin
  perform pg_advisory_xact_lock(hashtextextended('device_call:' || p_kind || ':' || p_who, 0));
  delete from app_private.device_calls c
   where c.kind = p_kind and c.who = p_who and c.called_at < now() - interval '1 hour';
  insert into app_private.device_calls(user_id, who, kind) values (auth.uid(), p_who, p_kind);
  select count(*) into n from app_private.device_calls c where c.kind = p_kind and c.who = p_who;
  if n > most then
    raise exception 'too many requests' using errcode = 'RLMT1';
  end if;
end $$;
revoke all on function app_private.count_device_call(text, text, int) from public, anon, authenticated;

-- "Look at your devices again", to the person's own devices and to everybody
-- they share a chat of people with. No name, no key: only whose list changed.
create function app_private.notify_devices_changed(p_user uuid) returns void
language plpgsql security definer set search_path = '' as $$
declare
  u uuid;
begin
  for u in select p_user union
           (select y.user_id from public.conversation_members x
              join public.conversation_members y on y.conversation_id = x.conversation_id
             where x.user_id = p_user and x.left_at is null and y.left_at is null
               and not app_private.is_bot(y.user_id)
             limit 1000) loop
    perform realtime.send(jsonb_build_object('user_id', p_user), 'devices_changed', 'chats:' || u::text, true);
  end loop;
end $$;
revoke all on function app_private.notify_devices_changed(uuid) from public, anon, authenticated;

-- 1. The computer's request. [p_from] is a hash of its address, for the limit.
create function public.begin_device_link(p_identity_key text, p_signing_key text, p_claim_hash text,
                                         p_name text, p_kind text, p_from text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  l app_private.device_links;
begin
  if not app_private.linked_devices_on() then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  if p_from is null or p_from !~ '^[0-9a-f]{64}$' then
    raise exception 'invalid request' using errcode = '22023';
  end if;
  perform app_private.count_device_call('begin', p_from, 30);
  delete from app_private.device_links d where d.expires_at < now() - interval '1 hour';
  if (select count(*) from app_private.device_links) >= 20000 then
    raise exception 'too many requests' using errcode = 'RLMT1';
  end if;
  begin
    insert into app_private.device_links(claim_hash, identity_key, signing_key, name, kind)
      values (p_claim_hash, p_identity_key, p_signing_key, btrim(p_name), p_kind) returning * into l;
  exception when check_violation or not_null_violation then
    raise exception 'invalid request' using errcode = '22023';
  end;
  return jsonb_build_object('link', l.id, 'expires_at', l.expires_at);
end $$;
revoke all on function public.begin_device_link(text, text, text, text, text, text) from public, anon, authenticated;
grant execute on function public.begin_device_link(text, text, text, text, text, text) to service_role;

-- The gate of the main phone's calls: signed in as the main phone, its keys
-- published by this very session, and an app that knows several devices.
create function app_private.main_phone_gate() returns app_private.olm_devices
language plpgsql stable security definer set search_path = '' as $$
declare
  dev app_private.olm_devices;
begin
  if app_private.linked_devices_on() and app_private.has_main_access() and not app_private.is_bot(auth.uid()) then
    select * into dev from app_private.olm_devices d
     where d.user_id = auth.uid() and d.session_id = app_private.jwt_session_id() and d.lock_level >= 4;
    if found then
      return dev;
    end if;
  end if;
  raise exception 'not permitted' using errcode = '42501';
end $$;
revoke all on function app_private.main_phone_gate() from public, anon, authenticated;

-- What the main phone shows before it asks for a yes. No row: the code is gone.
create function public.device_link_info(p_link uuid)
returns table (name text, kind text, expires_at timestamptz)
language plpgsql security definer set search_path = '' as $$
begin
  perform app_private.main_phone_gate();
  perform app_private.count_device_call('link_info', auth.uid()::text, 60);
  return query select l.name, l.kind, l.expires_at from app_private.device_links l
    where l.id = p_link and l.approved_at is null and l.expires_at > clock_timestamp();
end $$;
revoke all on function public.device_link_info(uuid) from public, anon;
grant execute on function public.device_link_info(uuid) to authenticated;

-- 2. The main phone's yes. The device's id is the link's id, so the phone knows
-- it before it signs. [p_answer] is locked for the computer with the secret of
-- the code; it is passed on unread.
create function public.approve_device_link(p_link uuid, p_identity_key text, p_signing_key text,
                                           p_main_signature text, p_answer text default null) returns void
language plpgsql security definer set search_path = '' as $$
declare
  me   uuid := auth.uid();
  main app_private.olm_devices := app_private.main_phone_gate();
  l    app_private.device_links;
begin
  if p_main_signature is null or p_main_signature !~ '^[A-Za-z0-9+/]{86}$'
     or char_length(p_answer) not between 1 and 4096 then
    raise exception 'invalid request' using errcode = '22023';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('devices:' || me::text, 0));
  perform app_private.count_device_call('approve', me::text, 20);
  select * into l from app_private.device_links d where d.id = p_link for update;
  if not found or l.approved_at is not null or l.expires_at <= clock_timestamp()
     or l.identity_key is distinct from p_identity_key or l.signing_key is distinct from p_signing_key
     or exists (select 1 from app_private.linked_devices d where d.identity_key = l.identity_key)
     or exists (select 1 from app_private.removed_devices d where d.identity_key = l.identity_key)
     or exists (select 1 from app_private.olm_devices d where d.identity_key = l.identity_key) then
    raise exception 'the code is gone' using errcode = 'DLNK1';
  end if;
  if (select count(*) from app_private.linked_devices d where d.user_id = me)
     + (select count(*) from app_private.device_links d
         where d.user_id = me and d.expires_at > clock_timestamp()) >= 4 then
    raise exception 'too many devices' using errcode = 'DLNK2';
  end if;
  -- A yes in the last seconds leaves the computer a minute to fetch it.
  update app_private.device_links d
     set user_id = me, main_identity = main.identity_key, main_signature = p_main_signature,
         answer = p_answer, approved_at = clock_timestamp(),
         expires_at = greatest(d.expires_at, clock_timestamp() + interval '1 minute')
   where d.id = p_link;
end $$;
revoke all on function public.approve_device_link(uuid, text, text, text, text) from public, anon;
grant execute on function public.approve_device_link(uuid, text, text, text, text) to authenticated;

-- 3a. The computer asks. 'waiting', 'approved' (then the function makes the
-- session) or 'gone'. One at a time; if the function fails on the way the
-- computer may ask again after 20 seconds.
create function public.take_device_link(p_link uuid, p_claim_hash text) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  l app_private.device_links;
begin
  select * into l from app_private.device_links d
   where d.id = p_link and d.claim_hash = p_claim_hash and d.expires_at > clock_timestamp() for update;
  if not found or not app_private.linked_devices_on() then
    return jsonb_build_object('state', 'gone');
  end if;
  if l.approved_at is null or l.taken_at > clock_timestamp() - interval '20 seconds' then
    return jsonb_build_object('state', 'waiting');
  end if;
  update app_private.device_links d set taken_at = clock_timestamp() where d.id = p_link;
  return jsonb_build_object('state', 'approved',
    'email', (select u.email from auth.users u where u.id = l.user_id));
end $$;
revoke all on function public.take_device_link(uuid, text) from public, anon, authenticated;
grant execute on function public.take_device_link(uuid, text) to service_role;

-- 3b. Ties the new session to the device; the code is used up. Null when it
-- cannot be done (the code is gone, the person has a new phone, lost access or
-- has four devices): then the session ends here, before anybody had it.
create function public.bind_device_link(p_link uuid, p_claim_hash text, p_session uuid) returns jsonb
language plpgsql security definer set search_path = '' as $$
declare
  who uuid;
  l   app_private.device_links;
begin
  select x.user_id into who from auth.sessions x
   where x.id = p_session and x.created_at > now() - interval '10 minutes';
  if who is null
     or exists (select 1 from app_private.active_sessions s where s.session_id = p_session)
     or exists (select 1 from app_private.linked_devices d where d.session_id = p_session) then
    return null;
  end if;
  perform pg_advisory_xact_lock(hashtextextended('devices:' || who::text, 0));
  delete from app_private.device_links d
   where d.id = p_link and d.claim_hash = p_claim_hash and d.user_id = who and d.taken_at is not null
     and d.expires_at > clock_timestamp()
  returning * into l;
  if found and app_private.linked_devices_on() and app_private.is_allowed(who) and not app_private.is_bot(who)
     and (select count(*) from app_private.linked_devices d where d.user_id = who) < 4
     and exists (select 1 from app_private.olm_devices d
                   join app_private.active_sessions s on s.user_id = d.user_id and s.session_id = d.session_id
                  where d.user_id = who and d.identity_key = l.main_identity) then
    insert into app_private.linked_devices(id, user_id, session_id, name, kind, identity_key, signing_key,
                                           main_identity, main_signature)
      values (l.id, who, p_session, l.name, l.kind, l.identity_key, l.signing_key, l.main_identity, l.main_signature)
      on conflict do nothing;
    if found then
      perform realtime.send(jsonb_build_object('user_id', who), 'devices_changed', 'chats:' || who::text, true);
      return jsonb_build_object('device', l.id, 'user_id', who, 'answer', l.answer);
    end if;
  end if;
  delete from auth.sessions x where x.id = p_session;
  return null;
end $$;
revoke all on function public.bind_device_link(uuid, text, uuid) from public, anon, authenticated;
grant execute on function public.bind_device_link(uuid, text, uuid) to service_role;

-- The linked device's own keys. The first call makes it a device others lock
-- for (and tells them); later calls top up its one-time keys. An empty list
-- only reports how many are free. Same limits as publish_olm_keys.
create function public.publish_device_keys(p_device_signature text, p_one_time_keys text[],
                                           p_fallback_key text default null, p_lock_level smallint default 4)
returns integer language plpgsql security definer set search_path = '' as $$
declare
  dev app_private.linked_devices;
  n   int;
begin
  select * into dev from app_private.linked_devices d where d.id = app_private.my_linked_device() for update;
  if not found then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  perform app_private.count_device_call('publish', dev.id::text, 30);
  if p_device_signature is null or p_device_signature !~ '^[A-Za-z0-9+/]{86}$'
     or p_one_time_keys is null or cardinality(p_one_time_keys) > 100
     or p_lock_level is null or p_lock_level not between 4 and 99
     or exists (select 1 from unnest(p_one_time_keys) k where k is null or k !~ '^[A-Za-z0-9+/]{43}$' or k = dev.identity_key)
     or (select count(distinct k) from unnest(p_one_time_keys) k) <> cardinality(p_one_time_keys)
     or p_fallback_key !~ '^[A-Za-z0-9+/]{43}$' or p_fallback_key = dev.identity_key
     or p_fallback_key = any(p_one_time_keys) then
    raise exception 'invalid request' using errcode = '22023';
  end if;
  update app_private.linked_devices d set
    device_signature = p_device_signature, lock_level = p_lock_level,
    published_at = coalesce(d.published_at, clock_timestamp()), last_seen_at = clock_timestamp(),
    fallback_key = coalesce(p_fallback_key, d.fallback_key),
    fallback_used = case when p_fallback_key is not null then false else d.fallback_used end
   where d.id = dev.id;
  delete from app_private.linked_device_keys k where k.device_id = dev.id and k.claimed_at < now() - interval '1 year';
  insert into app_private.linked_device_keys(device_id, key)
    select dev.id, k from unnest(p_one_time_keys) k on conflict (device_id, key) do nothing;
  select count(*) into n from app_private.linked_device_keys k where k.device_id = dev.id and k.claimed_at is null;
  if n > 100 then
    raise exception 'invalid request' using errcode = '22023';
  end if;
  if dev.published_at is null then
    perform app_private.notify_devices_changed(dev.user_id);
  end if;
  return n;
end $$;
revoke all on function public.publish_device_keys(text, text[], text, smallint) from public, anon;
grant execute on function public.publish_device_keys(text, text[], text, smallint) to authenticated;

-- What the server holds for the calling linked device (olm_key_status for the phone).
create function public.device_key_status()
returns table (device_id uuid, identity_key text, published boolean, one_time_keys integer,
               has_fallback boolean, fallback_used boolean)
language plpgsql stable security definer set search_path = '' as $$
begin
  if app_private.my_linked_device() is null then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  return query
    select d.id, d.identity_key, d.published_at is not null,
           (select count(*)::int from app_private.linked_device_keys k where k.device_id = d.id and k.claimed_at is null),
           d.fallback_key is not null, d.fallback_used
      from app_private.linked_devices d where d.id = app_private.my_linked_device();
end $$;
revoke all on function public.device_key_status() from public, anon;
grant execute on function public.device_key_status() to authenticated;

-- Whether this server takes several devices. The app asks before it shows anything of it.
create function public.several_devices_on() returns boolean
language sql stable security definer set search_path = '' as $$
  select app_private.linked_devices_on() and app_private.has_app_access()
$$;
revoke all on function public.several_devices_on() from public, anon;
grant execute on function public.several_devices_on() to authenticated;

-- A device that was bound but never published (its computer lost the answer), old
-- codes and old counts go.
create function app_private.cleanup_devices() returns void
language plpgsql security definer set search_path = '' as $$
begin
  delete from app_private.linked_devices d where d.published_at is null and d.added_at < now() - interval '1 hour';
  delete from app_private.device_links d where d.expires_at < now();
  delete from app_private.device_calls c where c.called_at < now() - interval '1 hour';
end $$;
revoke all on function app_private.cleanup_devices() from public, anon, authenticated;
select cron.schedule('device-cleanup', '27 * * * *', 'select app_private.cleanup_devices()');
