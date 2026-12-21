-- A release note stays in the chat and counts as unread, but sends no phone push.
-- broadcast_release_note no longer posts to notify-on-message itself, and it claims the
-- message in push_sent, so a call to push_targets for it returns nobody. Other messages
-- still push. deliver_release_notes is untouched: the messages_notify trigger skips system chats.

create or replace function app_private.broadcast_release_note()
returns trigger language plpgsql security definer set search_path = '' as $$
declare
  sender constant uuid := '00000000-0000-0000-0000-00000000515e';
  u record;
  cid uuid;
  mid uuid;
begin
  if btrim(new.note, E' \t\r\n') = '' then
    return null;
  end if;

  for u in select au.id from auth.users au
           where au.id <> sender
             and app_private.is_allowed(au.id)
             and not app_private.is_bot(au.id)
  loop
    -- One member's failure must not stop the others or the release_notes insert.
    begin
      -- Same lock key as deliver_release_notes: the two never interleave.
      perform pg_advisory_xact_lock(hashtextextended('release_notes:' || u.id::text, 0));

      if not exists (select 1 from app_private.release_note_sent s
                      where s.user_id = u.id and s.build = new.build)
      then
        insert into public.conversations(direct_key, system)
        values ('system:' || u.id::text, true)
        on conflict (direct_key) do nothing
        returning id into cid;

        if cid is null then
          select c.id into cid from public.conversations c
           where c.direct_key = 'system:' || u.id::text;
        else
          insert into public.conversation_members(conversation_id, user_id)
          values (cid, u.id);
        end if;

        insert into public.messages(conversation_id, sender_id, body, created_at)
        values (cid, sender, btrim(new.note, E' \t\r\n'), clock_timestamp())
        returning id into mid;

        insert into app_private.push_sent(message_id) values (mid) on conflict do nothing;

        insert into app_private.release_note_sent(user_id, build)
        values (u.id, new.build);
      end if;
    exception when others then
      raise warning 'broadcast_release_note: %', sqlerrm;
    end;
  end loop;

  return null;
end $$;
revoke all on function app_private.broadcast_release_note() from public, anon, authenticated;
