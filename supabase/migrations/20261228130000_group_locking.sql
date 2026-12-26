-- Private Chats step 5, server side: groups of people are locked too.
--
-- Each member's phone makes one Megolm session per group and hands its key to
-- every other member's phone, locked for that phone alone (Olm). The server
-- keeps the announcement of a session (signed by the phone that made it), the
-- locked keys until they are fetched, and which session a message was locked
-- with. It never sees a key or a text.
--
--  * A group is locked once every member who is signed in has an app at level 3;
--    the first locked message sets encrypted_at. From then on nothing plain gets
--    in. A chat with a bot, a system, admin, staff or debug chat is never locked,
--    and no bot can join a locked group.
--  * A message is refused (GKEY1) when its session is older than the last member
--    who left: the sender's phone makes a new session, so who left cannot read on.
--  * It is refused (GKEY2) while a member's phone that has keys was not handed the
--    session's key: nobody gets a message they cannot open.
--  * A member who cannot open a message asks (want_group_keys); the phone that
--    made the session answers, and no other: a key handed on by somebody else
--    would leave the asker with only that person's word for whose it is.

create table app_private.group_sessions (
  session_id      text primary key check (session_id ~ '^[A-Za-z0-9+/]{43}$'),
  conversation_id uuid not null references public.conversations(id) on delete cascade,
  sender_id       uuid not null references auth.users(id) on delete cascade,
  identity_key    text not null,
  signing_key     text not null,
  signature       text not null check (signature ~ '^[A-Za-z0-9+/]{86}$'),
  created_at      timestamptz not null default clock_timestamp()
);
create index group_sessions_conversation_idx on app_private.group_sessions (conversation_id, sender_id, created_at desc);
create index group_sessions_sender_idx on app_private.group_sessions (sender_id, created_at);
alter table app_private.group_sessions enable row level security;
revoke all on app_private.group_sessions from public, anon, authenticated;

-- One key handed to one phone. The ciphertext goes once it was fetched and kept.
create table app_private.group_key_shares (
  session_id   text not null references app_private.group_sessions(session_id) on delete cascade,
  to_user      uuid not null references auth.users(id) on delete cascade,
  to_identity  text not null,
  from_user    uuid not null references auth.users(id) on delete cascade,
  ciphertext   text check (char_length(ciphertext) between 1 and 4096),
  olm_type     smallint check (olm_type in (0, 1)),
  created_at   timestamptz not null default clock_timestamp(),
  primary key (session_id, to_user, to_identity, from_user)
);
create index group_key_shares_waiting_idx on app_private.group_key_shares (to_user, created_at) where ciphertext is not null;
create index group_key_shares_from_idx on app_private.group_key_shares (from_user);
alter table app_private.group_key_shares enable row level security;
revoke all on app_private.group_key_shares from public, anon, authenticated;

create table app_private.group_key_wants (
  session_id   text not null references app_private.group_sessions(session_id) on delete cascade,
  user_id      uuid not null references auth.users(id) on delete cascade,
  identity_key text not null,
  asked_at     timestamptz not null default clock_timestamp(),
  primary key (session_id, user_id)
);
create index group_key_wants_user_idx on app_private.group_key_wants (user_id);
alter table app_private.group_key_wants enable row level security;
revoke all on app_private.group_key_wants from public, anon, authenticated;

-- olm_type 2 is a group message: '<session id>:<base64 of the Megolm message>'.
-- (Base64 has no colon, so the two forms cannot be taken for each other.)
create function app_private.group_session_of(ciphertext text, olm_type smallint) returns text
language sql immutable set search_path = '' as $$
  select case when olm_type = 2 then split_part(ciphertext, ':', 1) end
$$;
revoke all on function app_private.group_session_of(text, smallint) from public, anon;
grant execute on function app_private.group_session_of(text, smallint) to authenticated;
create index messages_group_session_idx on public.messages
  (app_private.group_session_of(ciphertext, olm_type), created_at) where olm_type = 2;
create index message_reactions_group_session_idx on public.message_reactions
  (app_private.group_session_of(ciphertext, olm_type)) where olm_type = 2;
create index locked_poll_votes_group_session_idx on public.locked_poll_votes
  (app_private.group_session_of(ciphertext, olm_type)) where olm_type = 2;

alter table public.messages drop constraint messages_ciphertext_check;
alter table public.messages add constraint messages_ciphertext_check check (
  (ciphertext is null) = (olm_type is null)
  and (ciphertext is null or (
    char_length(ciphertext) between 1 and 65536
    and olm_type in (0, 1, 2)
    and (olm_type = 2) = (ciphertext ~ '^[A-Za-z0-9+/]{43}:')
    and body = '🔒 Encrypted message'
    and link_preview is null
    and (attachment_path is null
         or attachment_path = conversation_id::text || '/' || id::text || '.bin')
    and attachment_preview is null
    and attachment_name is null and attachment_mime is null
    and attachment_size is null and attachment_duration_ms is null
    and attachment_waveform is null and voice_transcript is null
    and not poll and not contact and photo_group is null
    and sticker_id is null and sticker_album_id is null and not sticker_album
    and location_lat is null and admin_msg is null)));

alter table public.message_reactions drop constraint message_reactions_lock_check;
alter table public.message_reactions add constraint message_reactions_lock_check check (
  (ciphertext is null) = (olm_type is null)
  and not (emoji is not null and ciphertext is not null)
  and (ciphertext is null or (
    char_length(ciphertext) between 1 and 1024
    and olm_type in (0, 1, 2)
    and (olm_type = 2) = (ciphertext ~ '^[A-Za-z0-9+/]{43}:'))));

-- A group of people only: titled, open, no bot in it, and none of the special chats.
create function app_private.is_people_group(conv uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.conversations c
     where c.id = conv and c.title is not null and c.direct_key is null
       and not c.system and not c.admin_chat and not c.staff_b_chat and not c.debug_chat
       and not exists (select 1 from app_private.bot_accounts b where b.debug_conversation = conv)
       and not exists (select 1 from public.conversation_members cm
                        where cm.conversation_id = conv and cm.left_at is null
                          and app_private.is_bot(cm.user_id)))
$$;
revoke all on function app_private.is_people_group(uuid) from public, anon, authenticated;

-- The current members and the keys of the phone each is signed in on (null: none).
create function app_private.group_phones(conv uuid)
returns table (user_id uuid, signed_in boolean, identity_key text, signing_key text,
               device_signature text, lock_level smallint)
language sql stable security definer set search_path = '' as $$
  select cm.user_id, x.id is not null, d.identity_key, d.signing_key, d.device_signature, d.lock_level
    from public.conversation_members cm
    left join app_private.active_sessions s on s.user_id = cm.user_id
    left join auth.sessions x on x.id = s.session_id and x.user_id = s.user_id
    left join app_private.olm_devices d on d.user_id = cm.user_id and d.session_id = x.id
   where cm.conversation_id = conv and cm.left_at is null
$$;
revoke all on function app_private.group_phones(uuid) from public, anon, authenticated;

-- Whether a locked message may go into the group now: it is locked already, or
-- everyone who is signed in has an app that opens it.
create function app_private.group_lockable(conv uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select app_private.is_people_group(conv)
     and (exists (select 1 from public.conversations c where c.id = conv and c.encrypted_at is not null)
          or not exists (select 1 from app_private.group_phones(conv) p
                          where p.signed_in and coalesce(p.lock_level, 0) < 3))
$$;
revoke all on function app_private.group_lockable(uuid) from public, anon, authenticated;

-- Raises unless [session] is [who]'s own, made for [conv] after the last member
-- left, and handed to every other member's phone that can open it.
create function app_private.check_group_session(conv uuid, who uuid, session text) returns void
language plpgsql security definer set search_path = '' as $$
declare
  gs app_private.group_sessions;
begin
  select * into gs from app_private.group_sessions g
   where g.session_id = session and g.conversation_id = conv and g.sender_id = who;
  if not found or not app_private.group_lockable(conv) then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  if not exists (select 1 from app_private.group_phones(conv) p
                  where p.user_id = who and p.identity_key = gs.identity_key)
     or exists (select 1 from public.conversation_members cm
                 where cm.conversation_id = conv and cm.left_at >= gs.created_at)
     or exists (select 1 from app_private.group_key_shares k
                 where k.session_id = session
                   and not exists (select 1 from public.conversation_members cm
                                    where cm.conversation_id = conv and cm.user_id = k.to_user
                                      and cm.left_at is null)) then
    raise exception 'group session is old' using errcode = 'GKEY1';
  end if;
  if exists (select 1 from app_private.group_phones(conv) p
              where p.user_id <> who and p.identity_key is not null and p.lock_level >= 3
                and not exists (select 1 from app_private.group_key_shares k
                                 where k.session_id = session and k.to_user = p.user_id
                                   and k.to_identity = p.identity_key)) then
    raise exception 'group key not handed out' using errcode = 'GKEY2';
  end if;
end $$;
revoke all on function app_private.check_group_session(uuid, uuid, text) from public, anon, authenticated;

create or replace function app_private.messages_ciphertext_guard() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.ciphertext is not null then
    if app_private.is_bot(new.sender_id) then
      raise exception 'not permitted' using errcode = '42501';
    end if;
    if new.olm_type = 2 then
      -- A retry of a stored message is told that it is stored (23505), whatever changed since.
      if exists (select 1 from public.messages m where m.id = new.id) then
        return new;
      end if;
      -- One at a time with a member joining or leaving (they take the same lock).
      perform pg_advisory_xact_lock_shared(hashtextextended('group_admin:' || new.conversation_id::text, 0));
      perform app_private.check_group_session(new.conversation_id, new.sender_id,
        app_private.group_session_of(new.ciphertext, new.olm_type));
    elsif not app_private.chat_lockable(new.conversation_id) then
      raise exception 'not permitted' using errcode = '42501';
    end if;
    update public.conversations set encrypted_at = coalesce(encrypted_at, now())
     where id = new.conversation_id and encrypted_at is null;
    return new;
  end if;
  if new.admin_msg is null
     and app_private.is_member(new.conversation_id)
     and exists (select 1 from public.conversations c
                  where c.id = new.conversation_id and c.encrypted_at is not null)
     and ((new.attachment_path is null and new.sticker_id is null and not new.sticker_album
           and not new.poll and not new.contact and new.location_lat is null)
          or exists (select 1 from public.conversations c
                      where c.id = new.conversation_id and c.title is not null)
          or exists (select 1 from app_private.olm_devices d
                      where d.user_id = new.sender_id
                        and d.session_id = app_private.jwt_session_id()
                        and d.lock_level >= 2)) then
    raise exception 'conversation is encrypted' using errcode = 'ENCR1';
  end if;
  return new;
end $$;

create function app_private.no_bot_in_locked_group() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.left_at is null and app_private.is_bot(new.user_id)
     and exists (select 1 from public.conversations c
                  where c.id = new.conversation_id and c.title is not null and c.encrypted_at is not null) then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  return new;
end $$;
revoke all on function app_private.no_bot_in_locked_group() from public, anon, authenticated;
create trigger no_bot_in_locked_group before insert or update of user_id, conversation_id, left_at
  on public.conversation_members for each row execute function app_private.no_bot_in_locked_group();

-- The gate of every call below: a signed-in person who is in the group now.
create function app_private.group_key_gate(conv uuid) returns void
language plpgsql stable security definer set search_path = '' as $$
begin
  if not app_private.has_app_access() or app_private.is_bot(auth.uid())
     or not app_private.is_member(conv) or not app_private.is_people_group(conv) then
    raise exception 'not permitted' using errcode = '42501';
  end if;
end $$;
revoke all on function app_private.group_key_gate(uuid) from public, anon, authenticated;

-- What the sender's phone needs before it locks: is the group locked or may it be,
-- when someone last left, and every other member's phone.
create function public.group_key_roster(conversation uuid) returns jsonb
language plpgsql stable security definer set search_path = '' as $$
begin
  if not app_private.has_app_access() or not app_private.is_member(conversation) then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  if app_private.is_bot(auth.uid()) or not app_private.is_people_group(conversation) then
    return jsonb_build_object('lockable', false, 'locked', false, 'members', '[]'::jsonb);
  end if;
  return jsonb_build_object(
    'lockable', app_private.group_lockable(conversation),
    'locked', (select c.encrypted_at is not null from public.conversations c where c.id = conversation),
    'last_left', (select max(cm.left_at) from public.conversation_members cm where cm.conversation_id = conversation),
    'members', coalesce((
      select jsonb_agg(jsonb_build_object(
               'user_id', p.user_id, 'identity_key', p.identity_key, 'signing_key', p.signing_key,
               'device_signature', p.device_signature, 'lock_level', p.lock_level) order by p.user_id)
        from app_private.group_phones(conversation) p where p.user_id <> auth.uid()), '[]'::jsonb));
end $$;
revoke all on function public.group_key_roster(uuid) from public, anon;
grant execute on function public.group_key_roster(uuid) to authenticated;

-- Stores [shares] ([{user_id, identity_key, ciphertext, olm_type}]) of one session.
-- A phone that is no longer the member's is skipped: the caller looks again.
create function app_private.put_group_shares(session text, conv uuid, shares jsonb) returns void
language plpgsql security definer set search_path = '' as $$
declare
  s record;
begin
  if shares is null or jsonb_typeof(shares) <> 'array' or jsonb_array_length(shares) > 1000 then
    raise exception 'invalid request' using errcode = '22023';
  end if;
  for s in select * from jsonb_to_recordset(shares)
             as x(user_id uuid, identity_key text, ciphertext text, olm_type smallint) loop
    if s.user_id is null or s.user_id = auth.uid() or s.identity_key is null
       or s.ciphertext is null or s.olm_type is null then
      raise exception 'invalid request' using errcode = '22023';
    end if;
    if not exists (select 1 from app_private.group_phones(conv) p
                    where p.user_id = s.user_id and p.identity_key = s.identity_key) then
      continue;
    end if;
    insert into app_private.group_key_shares(session_id, to_user, to_identity, from_user, ciphertext, olm_type)
      values (session, s.user_id, s.identity_key, auth.uid(), s.ciphertext, s.olm_type)
      on conflict (session_id, to_user, to_identity, from_user)
      do update set ciphertext = excluded.ciphertext, olm_type = excluded.olm_type, created_at = clock_timestamp();
    delete from app_private.group_key_wants w
     where w.session_id = session and w.user_id = s.user_id and w.identity_key = s.identity_key;
    perform realtime.send(jsonb_build_object('conversation_id', conv), 'group_keys', 'chats:' || s.user_id::text, true);
  end loop;
end $$;
revoke all on function app_private.put_group_shares(text, uuid, jsonb) from public, anon, authenticated;

-- Announces the caller's new session with the keys it was handed out with. The
-- same call again (a lost answer) changes nothing.
create function public.start_group_session(conversation uuid, session text, signature text, shares jsonb) returns void
language plpgsql security definer set search_path = '' as $$
declare
  me  uuid := auth.uid();
  dev app_private.olm_devices;
  n   int;
begin
  perform app_private.group_key_gate(conversation);
  perform pg_advisory_xact_lock_shared(hashtextextended('group_admin:' || conversation::text, 0));
  if not app_private.group_lockable(conversation) then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  select * into dev from app_private.olm_devices d
   where d.user_id = me and d.session_id = app_private.jwt_session_id() and d.lock_level >= 3;
  if not found then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('start_group_session:' || me::text, 0));
  select count(*) into n from app_private.group_sessions g
   where g.sender_id = me and g.created_at > now() - interval '1 hour';
  if n >= 300 then
    raise exception 'too many requests' using errcode = 'RLMT1';
  end if;
  insert into app_private.group_sessions(session_id, conversation_id, sender_id, identity_key, signing_key, signature)
    values (session, conversation, me, dev.identity_key, dev.signing_key, signature)
    on conflict (session_id) do nothing;
  if not exists (select 1 from app_private.group_sessions g
                  where g.session_id = session and g.conversation_id = conversation and g.sender_id = me) then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  perform app_private.put_group_shares(session, conversation, shares);
end $$;
revoke all on function public.start_group_session(uuid, text, text, jsonb) from public, anon;
grant execute on function public.start_group_session(uuid, text, text, jsonb) to authenticated;

-- Hands the caller's own announced session's key to more phones.
create function public.share_group_keys(session text, shares jsonb) returns void
language plpgsql security definer set search_path = '' as $$
declare
  gs app_private.group_sessions;
begin
  select * into gs from app_private.group_sessions g where g.session_id = session;
  if not found or gs.sender_id is distinct from auth.uid() then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  perform app_private.group_key_gate(gs.conversation_id);
  perform app_private.put_group_shares(session, gs.conversation_id, shares);
end $$;
revoke all on function public.share_group_keys(text, jsonb) from public, anon;
grant execute on function public.share_group_keys(text, jsonb) to authenticated;

-- The keys waiting for this phone, oldest first.
create function public.my_group_keys(p_limit int default 200)
returns table (session_id text, conversation_id uuid, sender_id uuid, signing_key text, signature text,
               from_user uuid, ciphertext text, olm_type smallint, created_at timestamptz)
language plpgsql stable security definer set search_path = '' as $$
begin
  if not app_private.has_app_access() or app_private.is_bot(auth.uid()) then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  return query
    select g.session_id, g.conversation_id, g.sender_id, g.signing_key, g.signature,
           k.from_user, k.ciphertext, k.olm_type, k.created_at
      from app_private.group_key_shares k
      join app_private.group_sessions g on g.session_id = k.session_id
      join app_private.olm_devices d on d.user_id = k.to_user and d.identity_key = k.to_identity
     where k.to_user = auth.uid() and k.ciphertext is not null
       and d.session_id = app_private.jwt_session_id()
     order by k.created_at limit least(greatest(coalesce(p_limit, 200), 1), 500);
end $$;
revoke all on function public.my_group_keys(int) from public, anon;
grant execute on function public.my_group_keys(int) to authenticated;

-- This phone kept (or could not open) these keys: [{session_id, from_user, opened}].
-- The ciphertext goes; one that did not open is asked for again.
create function public.group_keys_done(done jsonb) returns void
language plpgsql security definer set search_path = '' as $$
declare
  me text;
begin
  if not app_private.has_app_access() then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  select d.identity_key into me from app_private.olm_devices d
   where d.user_id = auth.uid() and d.session_id = app_private.jwt_session_id();
  if me is null or jsonb_typeof(done) is distinct from 'array' or jsonb_array_length(done) > 500 then
    raise exception 'invalid request' using errcode = '22023';
  end if;
  update app_private.group_key_shares k set ciphertext = null, olm_type = null
    from jsonb_to_recordset(done) as x(session_id text, from_user uuid, opened boolean)
   where k.session_id = x.session_id and k.from_user = x.from_user
     and k.to_user = auth.uid() and k.to_identity = me;
end $$;
revoke all on function public.group_keys_done(jsonb) from public, anon;
grant execute on function public.group_keys_done(jsonb) to authenticated;

-- The place of a message in its session: every phone reads it from the message
-- the same way (version byte, field tag, number). Null for anything else.
create function app_private.group_message_index(ciphertext text) returns int
language plpgsql immutable set search_path = '' as $$
declare
  b bytea := decode(substr(ciphertext, 45, 8), 'base64');
  n int := get_byte(b, 2);
begin
  return case when n < 128 then n else n - 128 + get_byte(b, 3) * 128 end;
exception when others then
  return null;
end $$;
revoke all on function app_private.group_message_index(text) from public, anon, authenticated;

-- What was locked with a session and [who] may read: messages, reactions, poll votes.
create function app_private.group_session_uses(session text, conv uuid, who uuid)
returns table (ciphertext text)
language sql stable security definer set search_path = '' as $$
  select u.ciphertext from (
    select m.id as message_id, m.ciphertext from public.messages m
     where m.olm_type = 2 and app_private.group_session_of(m.ciphertext, m.olm_type) = session
    union all
    select x.message_id, x.ciphertext from public.message_reactions x
     where x.olm_type = 2 and app_private.group_session_of(x.ciphertext, x.olm_type) = session
    union all
    select v.message_id, v.ciphertext from public.locked_poll_votes v
     where v.olm_type = 2 and app_private.group_session_of(v.ciphertext, v.olm_type) = session) u
    join public.messages m on m.id = u.message_id and m.conversation_id = conv and m.deleted is null
    join public.conversation_members cm
      on cm.conversation_id = conv and cm.user_id = who and cm.left_at is null
     and m.created_at >= cm.history_from
$$;
revoke all on function app_private.group_session_uses(text, uuid, uuid) from public, anon, authenticated;

-- Asks for the keys of sessions this phone cannot open. Only for sessions of a
-- message, reaction or vote the caller may read; anything else is left out silently.
create function public.want_group_keys(sessions text[]) returns void
language plpgsql security definer set search_path = '' as $$
declare
  me  uuid := auth.uid();
  key text;
  g   app_private.group_sessions;
begin
  if not app_private.has_app_access() or app_private.is_bot(me) then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  select d.identity_key into key from app_private.olm_devices d
   where d.user_id = me and d.session_id = app_private.jwt_session_id() and d.lock_level >= 3;
  if key is null then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  if coalesce(array_length(sessions, 1), 0) > 500 then
    raise exception 'invalid request' using errcode = '22023';
  end if;
  for g in select * from app_private.group_sessions s
            where s.session_id = any(sessions) and s.sender_id <> me
              and app_private.is_member(s.conversation_id) loop
    if not exists (select 1 from app_private.group_session_uses(g.session_id, g.conversation_id, me)) then
      continue;
    end if;
    insert into app_private.group_key_wants(session_id, user_id, identity_key) values (g.session_id, me, key)
      on conflict (session_id, user_id) do update set identity_key = excluded.identity_key,
        asked_at = case when app_private.group_key_wants.identity_key = excluded.identity_key
                        then app_private.group_key_wants.asked_at else clock_timestamp() end;
    perform realtime.send(jsonb_build_object('conversation_id', g.conversation_id), 'group_key_wanted',
                          'chats:' || g.sender_id::text, true);
  end loop;
end $$;
revoke all on function public.want_group_keys(text[]) from public, anon;
grant execute on function public.want_group_keys(text[]) to authenticated;

-- What others ask of this phone, for the sessions it made. [first] is
-- the earliest thing locked with it that the asker may read: its index is where the
-- handed key starts. A member gets a key once: a new phone reads what comes from now
-- on (its backup has the rest), so nobody gets old messages by claiming to be one.
create function public.group_key_requests()
returns table (session_id text, conversation_id uuid, sender_id uuid, user_id uuid, identity_key text,
               signing_key text, device_signature text, first text)
language plpgsql stable security definer set search_path = '' as $$
begin
  if not app_private.has_app_access() or app_private.is_bot(auth.uid()) then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  return query
    select g.session_id, g.conversation_id, g.sender_id, w.user_id, w.identity_key, p.signing_key, p.device_signature,
           f.ciphertext
      from app_private.group_key_wants w
      join app_private.group_sessions g on g.session_id = w.session_id
      cross join lateral app_private.group_phones(g.conversation_id) p
      cross join lateral (
        select u.ciphertext from app_private.group_session_uses(g.session_id, g.conversation_id, w.user_id) u
         where app_private.group_message_index(u.ciphertext) is not null
         order by app_private.group_message_index(u.ciphertext) limit 1) f
     where w.user_id <> auth.uid() and g.sender_id = auth.uid()
       and not exists (select 1 from app_private.group_key_shares k
                        where k.session_id = g.session_id and k.to_user = w.user_id and k.to_identity <> w.identity_key)
       and p.user_id = w.user_id and p.identity_key = w.identity_key
       and app_private.is_member(g.conversation_id)
     order by w.asked_at limit 200;
end $$;
revoke all on function public.group_key_requests() from public, anon;
grant execute on function public.group_key_requests() to authenticated;

-- The locked edit and the locked reaction take a group's message too: the same
-- rules, and the session checked as for a new message.
create function app_private.check_locked(conv uuid, ciphertext text, olm_type smallint) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if app_private.is_bot(auth.uid()) then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  if (olm_type = 2) <> (ciphertext ~ '^[A-Za-z0-9+/]{43}:') then
    raise exception 'invalid ciphertext' using errcode = '22023';
  end if;
  if olm_type = 2 then
    perform app_private.check_group_session(conv, auth.uid(), app_private.group_session_of(ciphertext, olm_type));
  elsif not app_private.chat_lockable(conv) then
    raise exception 'not permitted' using errcode = '42501';
  end if;
end $$;
revoke all on function app_private.check_locked(uuid, text, smallint) from public, anon, authenticated;

create or replace function public.edit_message_encrypted(p_id uuid, p_ciphertext text, p_olm_type smallint)
 RETURNS messages
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  m public.messages;
begin
  if not app_private.has_app_access() then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  select * into m from public.messages where id = p_id for update;
  if not found
     or m.sender_id <> auth.uid()
     or not app_private.is_member(m.conversation_id)
     or m.deleted is not null
     or m.forwarded
     or m.created_at < now() - interval '6 hours'
     or m.ciphertext is null then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  if p_ciphertext is null or char_length(p_ciphertext) not between 1 and 65536
     or p_olm_type is null or p_olm_type not in (0, 1, 2)
     or (p_olm_type = 2) <> (m.olm_type = 2) then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  perform app_private.check_locked(m.conversation_id, p_ciphertext, p_olm_type);
  update public.messages
     set ciphertext = p_ciphertext, olm_type = p_olm_type, edited_at = now()
   where id = p_id
  returning * into m;
  return m;
end $function$;

create or replace function public.set_reaction_encrypted(message uuid, ciphertext text, olm_type smallint)
 RETURNS void
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  m public.messages;
  old_ct text;
begin
  if not app_private.has_app_access() then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  select * into m from public.messages where id = message for update;
  if not found or m.deleted is not null or not app_private.is_member(m.conversation_id) or not app_private.message_readable(m) or app_private.is_system_conversation(m.conversation_id) then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  if ciphertext is null or char_length(ciphertext) not between 1 and 1024 or olm_type is null or olm_type not in (0, 1, 2) then
    raise exception 'invalid ciphertext' using errcode = '22023';
  end if;
  perform app_private.check_locked(m.conversation_id, ciphertext, olm_type);
  update public.conversations set encrypted_at = coalesce(encrypted_at, now()) where id = m.conversation_id;
  select r.ciphertext into old_ct from public.message_reactions r where r.message_id = message and r.user_id = auth.uid() for update;
  insert into public.message_reactions(message_id, user_id, conversation_id, ciphertext, olm_type)
  values (message, auth.uid(), m.conversation_id, ciphertext, olm_type)
  on conflict (message_id, user_id)
  do update set emoji = null, ciphertext = excluded.ciphertext, olm_type = excluded.olm_type, updated_at = now();
  -- A network retry inside one tap reuses the same bytes and sends nothing.
  if old_ct is distinct from ciphertext and m.sender_id <> auth.uid() then
    perform app_private.notify_reaction(message, auth.uid());
  end if;
end $function$;

create or replace function public.relock_reaction(message uuid, ciphertext text, olm_type smallint)
 RETURNS boolean
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
declare
  m public.messages;
  n int;
begin
  if not app_private.has_app_access() then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  select * into m from public.messages where id = message for update;
  if not found or m.deleted is not null or not app_private.is_member(m.conversation_id) or not app_private.message_readable(m) or app_private.is_system_conversation(m.conversation_id) then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  if relock_reaction.ciphertext is null or char_length(relock_reaction.ciphertext) not between 1 and 1024 or relock_reaction.olm_type is null or relock_reaction.olm_type not in (0, 1, 2) then
    raise exception 'invalid ciphertext' using errcode = '22023';
  end if;
  perform app_private.check_locked(m.conversation_id, relock_reaction.ciphertext, relock_reaction.olm_type);
  update public.message_reactions r set emoji = null, ciphertext = relock_reaction.ciphertext, olm_type = relock_reaction.olm_type, updated_at = now() where r.message_id = message and r.user_id = auth.uid() and r.emoji is not null;
  get diagnostics n = row_count;
  if n = 1 then
    update public.conversations set encrypted_at = coalesce(encrypted_at, now()) where id = m.conversation_id;
  end if;
  return n = 1;
end $function$;

-- Whether two members are in one group of people now.
create function app_private.shares_people_group(a uuid, b uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (
    select 1 from public.conversation_members x
      join public.conversation_members y on y.conversation_id = x.conversation_id
     where x.user_id = a and y.user_id = b and a <> b
       and x.left_at is null and y.left_at is null
       and app_private.is_people_group(x.conversation_id))
$$;
revoke all on function app_private.shares_people_group(uuid, uuid) from public, anon, authenticated;

-- As before, with 1000 an hour for members of a common group next to the 60 for everyone else; 5 an hour for one person stays.
create or replace function public.claim_olm_keys(target uuid)
returns table (identity_key text, signing_key text, device_signature text,
               one_time_key text, is_fallback boolean)
language plpgsql volatile security definer set search_path = '' as $$
declare
  me     uuid := auth.uid();
  dev    app_private.olm_devices%rowtype;
  otk    text;
  n      int;
  n_pair int;
  together boolean;
begin
  if app_private.is_bot(me) or not app_private.has_app_access() then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  if target is null or target = me or not app_private.is_allowed(target)
     or not app_private.can_reach(target) then
    raise exception 'not permitted' using errcode = '42501';
  end if;

  perform pg_advisory_xact_lock(hashtextextended('claim_olm_keys:' || me::text, 0));

  -- Every call that passed the gates counts, even one that returns nothing.
  delete from app_private.olm_claims c where c.claimer = me and c.called_at < now() - interval '1 hour';
  insert into app_private.olm_claims(claimer, target) values (me, target);
  -- A member of a group both are in counts apart: a phone hands its group key to everyone there at once.
  together := app_private.shares_people_group(me, target);
  select count(*) into n from app_private.olm_claims c
   where c.claimer = me and app_private.shares_people_group(me, c.target) = together;
  select count(*) into n_pair from app_private.olm_claims c
   where c.claimer = me and c.target = claim_olm_keys.target;
  if n > (case when together then 1000 else 60 end) or n_pair > 5 then
    raise exception 'too many requests' using errcode = 'RLMT1';
  end if;

  if app_private.is_bot(target) then
    return;
  end if;

  -- Only a device bound to the target's live session. No live session at all is
  -- refused (42501); a stale device behind a live session hands out nothing.
  select d.* into dev
    from app_private.olm_devices d
    join app_private.active_sessions s on s.user_id = d.user_id and s.session_id = d.session_id
    join auth.sessions x on x.id = s.session_id and x.user_id = s.user_id
   where d.user_id = target;
  if not found then
    if not exists (select 1 from app_private.active_sessions s
                    join auth.sessions x on x.id = s.session_id and x.user_id = s.user_id
                   where s.user_id = target) then
      raise exception 'not permitted' using errcode = '42501';
    end if;
    return;
  end if;

  -- shortcut: if a parallel claim holds the first row, skip locked may fall
  -- through to the fallback key; the pool is topped up on the next app start.
  update app_private.olm_one_time_keys k set claimed_at = now()
   where k.id = (select f.id from app_private.olm_one_time_keys f
                  where f.user_id = target and f.claimed_at is null
                  order by f.id limit 1 for update skip locked)
  returning k.key into otk;
  if otk is not null then
    return query select dev.identity_key, dev.signing_key, dev.device_signature, otk, false;
    return;
  end if;

  if dev.fallback_key is not null then
    update app_private.olm_devices d set fallback_used = true where d.user_id = target;
    return query select dev.identity_key, dev.signing_key, dev.device_signature, dev.fallback_key, true;
  end if;
end $$;

-- As in 20261228120000, for a locked group too.
create or replace function public.open_sticker_album(p_album uuid, p_conversation uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform app_private.sticker_gate();
  if not exists (select 1 from public.sticker_albums
                  where id = p_album and owner_id = auth.uid())
     or not app_private.is_member(p_conversation)
     or not (app_private.chat_lockable(p_conversation)
             or app_private.group_lockable(p_conversation)) then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  if not exists (select 1 from public.sticker_album_items where album_id = p_album) then
    raise exception 'empty album' using errcode = '22023';
  end if;
  insert into app_private.sticker_album_grants(album_id, conversation_id)
  values (p_album, p_conversation) on conflict do nothing;
end $$;
