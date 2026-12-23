-- A release note stays in the chat and counts as unread, but sends no phone push.
-- broadcast_release_note no longer posts to notify-on-message itself, and it claims the
-- message in push_sent, so a call to push_targets for it returns nobody. Other messages
-- still push. deliver_release_notes claims its notes the same way (backstop).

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

-- deliver_release_notes as in 20261023120000_release_note_broadcast.sql, plus: each note
-- message is claimed in push_sent, so push_targets names nobody for it.
create or replace function public.deliver_release_notes(installed_build integer)
returns integer language plpgsql security definer set search_path = '' as $$
declare
  me     uuid := auth.uid();
  sender constant uuid := '00000000-0000-0000-0000-00000000515e';
  served integer;
  cid    uuid;
  n      record;
  mid    uuid;
  sent   integer := 0;
begin
  if app_private.is_bot(auth.uid()) then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  if not app_private.has_app_access() then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  if installed_build is null or installed_build < 1 then
    raise exception 'invalid build' using errcode = '22023';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('release_notes:' || me::text, 0));

  select d.last_build into served from app_private.release_note_delivery d
   where d.user_id = me;
  if served is not null and installed_build <= served then
    return 0;
  end if;

  for n in
    select r.note from public.release_notes r
     where btrim(r.note, E' \t\r\n') <> ''
       and r.build <= installed_build
       and not exists (select 1 from app_private.release_note_sent x2
                        where x2.user_id = me and x2.build = r.build)
       and case when served is null
                then r.build = (select max(x.build) from public.release_notes x
                                 where btrim(x.note, E' \t\r\n') <> '' and x.build <= installed_build)
                else r.build > served end
     order by r.build
  loop
    if cid is null then
      insert into public.conversations(direct_key, system)
      values ('system:' || me::text, true)
      on conflict (direct_key) do nothing
      returning id into cid;
      if cid is null then
        select c.id into cid from public.conversations c
         where c.direct_key = 'system:' || me::text;
      else
        insert into public.conversation_members(conversation_id, user_id)
        values (cid, me);
      end if;
    end if;
    -- clock_timestamp, not now(): distinct times keep the notes in order.
    insert into public.messages(conversation_id, sender_id, body, created_at)
    values (cid, sender, btrim(n.note, E' \t\r\n'), clock_timestamp())
    returning id into mid;

    insert into app_private.push_sent(message_id) values (mid) on conflict do nothing;
    sent := sent + 1;
  end loop;

  insert into app_private.release_note_delivery(user_id, last_build)
  values (me, installed_build)
  on conflict (user_id) do update
    set last_build = greatest(app_private.release_note_delivery.last_build, excluded.last_build);
  return sent;
end $$;
revoke all on function public.deliver_release_notes(integer) from public, anon;
grant execute on function public.deliver_release_notes(integer) to authenticated;
