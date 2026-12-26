-- Notifications of locked group messages: the push names the sender (the phone
-- opens a message only as theirs) and carries the session's key while it still
-- waits for this phone, locked for it alone, so that the first message of a new
-- session can be shown too. Only the sender's own hand-out is sent: what another
-- member hands on is checked in the app.
--
-- Two new columns need a new function; the rest is 20261224110000's (and
-- 20261128130000's) as it was. sender_key now also comes with a key that starts
-- an Olm session.
drop function public.push_targets(uuid);
drop function app_private.push_targets_for_message(uuid);

create function app_private.push_targets_for_message(message_id uuid)
 RETURNS TABLE(user_id uuid, token text, platform text, conversation_id uuid, title text, body text, shows_itself boolean, sender text, chat text, badge integer, thumb_path text, thumb_video boolean, ciphertext text, olm_type smallint, sender_key text, sender_id uuid, encrypted boolean, key_ciphertext text, key_olm_type smallint)
 LANGUAGE sql
 STABLE SECURITY DEFINER
 SET search_path TO ''
AS $function$
  select d.user_id, d.token, d.platform, m.conversation_id,
         case coalesce(ns.preview, 'full')
           when 'none' then 'SIS'
           when 'sender' then coalesce(p.display_name, case when m.sender_id = '00000000-0000-0000-0000-00000000515e' then 'SIS' else (case when rp.app_language = 'en' then 'Someone' else 'Biri' end) end)
           else coalesce(p.display_name, case when m.sender_id = '00000000-0000-0000-0000-00000000515e' then 'SIS' else (case when rp.app_language = 'en' then 'Someone' else 'Biri' end) end) || coalesce(' @ ' || c.title, '')
         end,
         case
           when coalesce(ns.preview, 'full') <> 'full' or m.ciphertext is not null then (case when rp.app_language = 'en' then 'New message' else 'Yeni mesaj' end)
           when m.sticker_id is not null then (case when rp.app_language = 'en' then 'Sticker' else 'Çıkartma' end)
           when m.sticker_album then (case when rp.app_language = 'en' then 'Sticker album' else 'Çıkartma albümü' end)
           when m.poll then (case when rp.app_language = 'en' then 'Poll: ' else 'Anket: ' end) || case when char_length(btrim(m.body)) <= 120 then btrim(m.body) else left(btrim(m.body), 119) || '…' end
           when m.location_lat is not null then (case when rp.app_language = 'en' then 'Location' else 'Konum' end)
           when m.contact then (case when rp.app_language = 'en' then 'Contact: ' else 'Kişi: ' end) || left(split_part(btrim(m.body), E'\n', 1), 60)
           when m.attachment_mime = 'audio/mp4'
                and m.attachment_duration_ms is not null
                and btrim(m.body) = ''
             then (case when rp.app_language = 'en' then 'Voice message' else 'Sesli mesaj' end)
           when m.attachment_duration_ms is not null and btrim(m.body) = ''
             then 'Video'
           when m.attachment_name is not null and btrim(m.body) = ''
             then (case when rp.app_language = 'en' then 'File: ' else 'Dosya: ' end) || case when char_length(m.attachment_name) <= 100 then m.attachment_name
                                else left(m.attachment_name, 99) || '…' end
           when btrim(m.body) = '' and m.attachment_path is not null then (case when rp.app_language = 'en' then 'Photo' else 'Fotoğraf' end)
           else case when char_length(btrim(m.body)) <= 120 then btrim(m.body)
                        else left(btrim(m.body), 119) || '…' end
         end,
         d.shows_itself,
         case when coalesce(ns.preview, 'full') = 'none' then null
              else coalesce(p.display_name, case when m.sender_id = '00000000-0000-0000-0000-00000000515e' then 'SIS' else (case when rp.app_language = 'en' then 'Someone' else 'Biri' end) end) end,
         case when coalesce(ns.preview, 'full') = 'none' then null
              else c.title end,
         app_private.unread_total(cm.user_id),
         case when coalesce(ns.preview, 'full') = 'full'
                and m.sticker_id is null
                and m.attachment_path is not null
                and (m.attachment_name is null
                     or (m.attachment_mime ~ '^video/' and m.attachment_duration_ms is not null))
                and exists (select 1 from storage.objects o
                             where o.bucket_id = 'attachments'
                               and o.name = m.attachment_path || '.t'
                               and o.owner_id = m.sender_id::text)
              then m.attachment_path || '.t' end,
         coalesce(m.attachment_mime ~ '^video/' and m.attachment_duration_ms is not null, false),
         case when coalesce(ns.preview, 'full') = 'full' then m.ciphertext end,
         case when coalesce(ns.preview, 'full') = 'full' then m.olm_type end,
         case when coalesce(ns.preview, 'full') = 'full'
                and m.ciphertext is not null and (m.olm_type = 0 or g.olm_type = 0)
              then k.identity_key end,
         case when coalesce(ns.preview, 'full') = 'full'
                and m.ciphertext is not null
                and (m.olm_type = 2 or (m.olm_type = 0 and k.identity_key is not null))
              then m.sender_id end,
         m.ciphertext is not null,
         case when coalesce(ns.preview, 'full') = 'full' then g.ciphertext end,
         case when coalesce(ns.preview, 'full') = 'full' then g.olm_type end
    from public.messages m
    join public.conversations c on c.id = m.conversation_id
    join public.conversation_members cm
      on cm.conversation_id = m.conversation_id and cm.user_id <> m.sender_id
     and cm.left_at is null
    join app_private.device_tokens d on d.user_id = cm.user_id
    join app_private.active_sessions s
      on s.user_id = cm.user_id and s.session_id = d.session_id
    join auth.sessions x on x.id = s.session_id and x.user_id = s.user_id
    left join public.profiles p on p.user_id = m.sender_id
    left join public.profiles rp on rp.user_id = cm.user_id
    left join lateral (
      select od.identity_key
        from app_private.olm_devices od
        join app_private.active_sessions s2
          on s2.user_id = od.user_id and s2.session_id = od.session_id
        join auth.sessions x2 on x2.id = s2.session_id and x2.user_id = s2.user_id
       where od.user_id = m.sender_id
         and not app_private.is_bot(m.sender_id)
         and app_private.is_allowed(m.sender_id)
    ) k on true
    left join lateral (
      select gk.ciphertext, gk.olm_type
        from app_private.group_key_shares gk
        join app_private.olm_devices rd
          on rd.user_id = gk.to_user and rd.identity_key = gk.to_identity and rd.session_id = d.session_id
       where m.olm_type = 2
         and gk.session_id = app_private.group_session_of(m.ciphertext, m.olm_type)
         and gk.to_user = cm.user_id and gk.from_user = m.sender_id and gk.ciphertext is not null
    ) g on true
    left join public.notification_settings ns on ns.user_id = cm.user_id
   where m.id = message_id
     and m.deleted is null
     and app_private.is_allowed(cm.user_id)
     and coalesce(ns.enabled, true)
     and not exists (
       select 1 from public.chat_archives a
        where a.user_id = cm.user_id and a.conversation_id = m.conversation_id)
     and not exists (
       select 1 from public.notification_mutes mu
        where mu.user_id = cm.user_id
          and (mu.until is null or mu.until > now())
          and ((mu.kind = 'conversation' and mu.target = m.conversation_id)
            or (mu.kind = 'person' and mu.target = m.sender_id)))
$function$;
revoke all on function app_private.push_targets_for_message(uuid) from public, anon, authenticated;

create function public.push_targets(message_id uuid)
 RETURNS TABLE(user_id uuid, token text, platform text, conversation_id uuid, title text, body text, shows_itself boolean, sender text, chat text, badge integer, thumb_path text, thumb_video boolean, ciphertext text, olm_type smallint, sender_key text, sender_id uuid, encrypted boolean, key_ciphertext text, key_olm_type smallint)
 LANGUAGE plpgsql
 SECURITY DEFINER
 SET search_path TO ''
AS $function$
begin
  insert into app_private.push_sent(message_id)
  select m.id from public.messages m
   where m.id = push_targets.message_id
     and m.created_at > now() - interval '2 minutes'
  on conflict do nothing;
  if not found then
    return;
  end if;
  return query select * from app_private.push_targets_for_message(push_targets.message_id);
end $function$;
revoke all on function public.push_targets(uuid) from public, anon, authenticated;
grant execute on function public.push_targets(uuid) to service_role;
