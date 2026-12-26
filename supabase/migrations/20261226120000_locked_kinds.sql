-- Private Chats step 6, server side: photos, videos, voice notes, files, places,
-- contacts and stickers of a direct chat travel locked, like its texts.
--
-- A locked row holds what the server needs to deliver it and nothing else: the
-- ciphertext and, when there is a file, one storage path made of the chat's and
-- the message's own ids. Kind, name, type, length, caption, album, place and
-- the file's key are inside the ciphertext. The file itself is locked on the
-- phone with a key of its own.
--
--  * lock_level says what a phone's app can open: 1 texts and reactions, 2 every
--    kind. The app sets it after publishing its keys (set_lock_level); a new
--    sign-in or new keys put it back to 1, so an older app is never sent
--    something it cannot open. olm_identity hands it to the sender.
--  * messages_ciphertext_guard also refuses a PLAIN photo, file, place, contact,
--    poll or sticker into a chat that is locked (ENCR1), but only from a phone
--    at level 2: older apps keep sending as before until they are updated.

alter table app_private.olm_devices
  add column lock_level smallint not null default 1 check (lock_level between 1 and 99);

create function app_private.olm_devices_lock_level_reset() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.session_id is distinct from old.session_id
     or new.identity_key is distinct from old.identity_key then
    new.lock_level := 1;
  end if;
  return new;
end $$;
revoke all on function app_private.olm_devices_lock_level_reset() from public, anon, authenticated;
create trigger olm_devices_lock_level_reset before update on app_private.olm_devices
  for each row execute function app_private.olm_devices_lock_level_reset();

-- What this phone's app can open. 42501 when this session is not the one that
-- published the keys; 22023 for a level that does not exist.
create function public.set_lock_level(p_level smallint) returns void
language plpgsql security definer set search_path = '' as $$
begin
  if not app_private.has_app_access() or app_private.is_bot(auth.uid()) then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  if p_level is null or p_level not between 1 and 99 then
    raise exception 'invalid request' using errcode = '22023';
  end if;
  update app_private.olm_devices set lock_level = p_level
   where user_id = auth.uid() and session_id = app_private.jwt_session_id();
  if not found then
    raise exception 'not permitted' using errcode = '42501';
  end if;
end $$;
revoke all on function public.set_lock_level(smallint) from public, anon;
grant execute on function public.set_lock_level(smallint) to authenticated;

-- olm_identity as in 20261031120000, plus lock_level (older apps ignore it).
drop function public.olm_identity(uuid);
create function public.olm_identity(target uuid)
returns table (identity_key text, signing_key text, device_signature text, lock_level smallint)
language plpgsql stable security definer set search_path = '' as $$
declare
  me  uuid := auth.uid();
  dev app_private.olm_devices%rowtype;
begin
  if app_private.is_bot(me) or not app_private.has_app_access() then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  if target is null or target = me or not app_private.is_allowed(target)
     or not app_private.can_reach(target) then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  if app_private.is_bot(target) then
    return;
  end if;
  select d.* into dev
    from app_private.olm_devices d
    join app_private.active_sessions s on s.user_id = d.user_id and s.session_id = d.session_id
    join auth.sessions x on x.id = s.session_id and x.user_id = s.user_id
   where d.user_id = target;
  if not found then
    return;
  end if;
  return query select dev.identity_key, dev.signing_key, dev.device_signature, dev.lock_level;
end $$;
revoke all on function public.olm_identity(uuid) from public, anon;
grant execute on function public.olm_identity(uuid) to authenticated;

-- As in 20261031120000, but a locked row may carry one file under a path that
-- says nothing: <chat id>/<message id>.bin
alter table public.messages drop constraint messages_ciphertext_check;
alter table public.messages add constraint messages_ciphertext_check check (
  (ciphertext is null) = (olm_type is null)
  and (ciphertext is null or (
    char_length(ciphertext) between 1 and 65536
    and olm_type in (0, 1)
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

create or replace function app_private.messages_ciphertext_guard() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if new.ciphertext is not null then
    if app_private.is_bot(new.sender_id)
       or not app_private.chat_lockable(new.conversation_id) then
      raise exception 'not permitted' using errcode = '42501';
    end if;
    update public.conversations set encrypted_at = coalesce(encrypted_at, now())
     where id = new.conversation_id;
    return new;
  end if;
  if new.admin_msg is null
     and app_private.is_member(new.conversation_id)
     and exists (select 1 from public.conversations c
                  where c.id = new.conversation_id and c.encrypted_at is not null)
     and ((new.attachment_path is null and new.sticker_id is null and not new.sticker_album
           and not new.poll and not new.contact and new.location_lat is null)
          or exists (select 1 from app_private.olm_devices d
                      where d.user_id = new.sender_id
                        and d.session_id = app_private.jwt_session_id()
                        and d.lock_level >= 2)) then
    raise exception 'conversation is encrypted' using errcode = 'ENCR1';
  end if;
  return new;
end $$;
