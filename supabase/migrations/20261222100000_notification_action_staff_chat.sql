-- notification_action as in 20261031120000, plus: a staff chat (admin_chat) refuses mark_read and reply (42501).
create or replace function public.notification_action(
  p_user         uuid,
  p_device       text,
  p_conversation uuid,
  p_action       text,
  p_id           uuid,
  p_body         text
) returns text language plpgsql security definer set search_path = '' as $$
declare
  b       text := btrim(p_body);
  n       int;
  result  text := 'done';
begin
  if p_action is null or p_action not in ('mark_read', 'reply') then
    raise exception 'invalid action' using errcode = '22023';
  end if;
  if p_action = 'reply'
     and (p_id is null or b is null or char_length(b) not between 1 and 4000) then
    raise exception 'invalid reply' using errcode = '22023';
  end if;

  perform app_private.act_as(p_user, p_device);
  if not app_private.has_app_access() then
    raise exception 'not permitted' using errcode = '42501';
  end if;

  -- A staff chat takes no notification action: no read mark, no reply.
  if app_private.is_admin_chat(p_conversation) then
    raise exception 'not permitted' using errcode = '42501';
  end if;

  -- One member's actions are counted one at a time (as messages_bot_rate), so
  -- two parallel calls cannot both see 19 and pass.
  perform pg_advisory_xact_lock(hashtextextended('notification_action:' || p_user::text, 0));
  delete from app_private.notification_action_log l
   where l.user_id = p_user and l.at < now() - interval '1 minute';
  select count(*) into n from app_private.notification_action_log l
   where l.user_id = p_user;
  if n >= 20 then
    raise exception 'rate limited' using errcode = 'P0429';
  end if;
  insert into app_private.notification_action_log(user_id) values (p_user);

  if p_action = 'reply' then
    if not app_private.is_member(p_conversation)
       or app_private.is_system_conversation(p_conversation) then
      raise exception 'not permitted' using errcode = '42501';
    end if;
    if exists (select 1 from public.conversations c
                where c.id = p_conversation and c.encrypted_at is not null) then
      raise exception 'not permitted' using errcode = '42501';
    end if;
    insert into public.messages(id, conversation_id, sender_id, body)
    values (p_id, p_conversation, p_user, b)
    on conflict (id) do nothing;
    if not found then
      if not exists (select 1 from public.messages m
                      where m.id = p_id and m.sender_id = p_user
                        and m.conversation_id = p_conversation and m.body = b) then
        raise exception 'id in use' using errcode = '23505';
      end if;
      result := 'duplicate';
    end if;
  end if;

  -- Replying reads the chat, as it does in the app. Also the whole of
  -- 'mark_read'; it raises 42501 itself for a non-member.
  perform public.mark_read(p_conversation);
  return result;
end $$;
