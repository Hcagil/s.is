-- Private Chats step 6b: polls of a locked chat, of two people or a group.
--
-- The poll itself is an ordinary locked message: its question, answers and
-- settings are inside the ciphertext, so the server does not know that the
-- message is a poll. What a member says about it is one locked row here, and
-- everything they can say looks the same: a vote, a change, a retraction and
-- the sender closing the poll are all one ciphertext of one length.
--
--  * One row per member and message, replaced in place and never deleted by its
--    owner, so a retraction is not a DELETE (the publication carries none).
--  * Clients have no insert/update/delete grant. The only write path is
--    set_poll_vote_encrypted(), with the gate of set_reaction_encrypted
--    (check_locked, 20261228130000_group_locking.sql), and only on a message
--    that is locked itself, the same way.
--  * The server sees who said something about which locked message and when.
--  * polls, poll_options, poll_votes and their functions are unchanged.

create table public.locked_poll_votes (
  message_id      uuid not null references public.messages(id) on delete cascade,
  user_id         uuid not null references auth.users(id) on delete cascade,
  conversation_id uuid not null references public.conversations(id) on delete cascade,
  ciphertext      text not null check (char_length(ciphertext) between 1 and 1024),
  olm_type        smallint not null check (olm_type in (0, 1, 2)),
  updated_at      timestamptz not null default now(),
  primary key (message_id, user_id)
);
create index locked_poll_votes_conversation_idx
  on public.locked_poll_votes (conversation_id, updated_at);

alter table public.locked_poll_votes enable row level security;
revoke all on table public.locked_poll_votes from public, anon, authenticated;
grant select on public.locked_poll_votes to authenticated;

-- As for reactions: a current member who can still read the undeleted message.
create policy locked_poll_votes_read on public.locked_poll_votes for select to authenticated
  using ((select app_private.has_app_access())
         and conversation_id = any (app_private.my_conversation_ids())
         and app_private.reaction_readable(message_id));

-- 42501 for every refusal alike (no app access, message missing, deleted,
-- unreadable or not locked, not a member, a bot, a chat that cannot hold
-- ciphertext); 22023 for a malformed ciphertext; GKEY1 and GKEY2 when a group's
-- key is out of date. The same bytes again change nothing.
create function public.set_poll_vote_encrypted(message uuid, ciphertext text, olm_type smallint)
returns void language plpgsql security definer set search_path = '' as $$
declare
  m public.messages;
begin
  if not app_private.has_app_access() or app_private.is_bot(auth.uid()) then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  select * into m from public.messages x where x.id = message for update;
  if not found
     or m.deleted is not null
     or m.ciphertext is null
     or not app_private.is_member(m.conversation_id)
     or not app_private.message_readable(m) then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  if ciphertext is null or char_length(ciphertext) not between 1 and 1024
     or olm_type is null or olm_type not in (0, 1, 2)
     or (olm_type = 2) <> (m.olm_type = 2) then
    raise exception 'invalid ciphertext' using errcode = '22023';
  end if;
  -- A retry of a stored ballot is fine whatever changed since.
  if exists (select 1 from public.locked_poll_votes v
              where v.message_id = message and v.user_id = auth.uid()
                and v.ciphertext = set_poll_vote_encrypted.ciphertext) then
    return;
  end if;
  perform app_private.check_locked(m.conversation_id, ciphertext, olm_type);
  insert into public.locked_poll_votes (message_id, user_id, conversation_id, ciphertext, olm_type)
  values (message, auth.uid(), m.conversation_id, ciphertext, olm_type)
  on conflict (message_id, user_id)
  do update set ciphertext = excluded.ciphertext, olm_type = excluded.olm_type, updated_at = now();
end $$;
revoke all on function public.set_poll_vote_encrypted(uuid, text, smallint) from public, anon;
grant execute on function public.set_poll_vote_encrypted(uuid, text, smallint) to authenticated;

-- "Delete for everyone" empties the message row and keeps it, so the cascade
-- never fires. Stands on its own: delete_message is unchanged.
create function app_private.locked_poll_votes_message_deleted() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  delete from public.locked_poll_votes v where v.message_id = new.id;
  return null;
end $$;
revoke all on function app_private.locked_poll_votes_message_deleted() from public, anon, authenticated;
create trigger locked_poll_votes_message_deleted after update of deleted on public.messages
  for each row when (old.deleted is null and new.deleted is not null)
  execute function app_private.locked_poll_votes_message_deleted();

do $$
begin
  if exists (select 1 from pg_publication where pubname = 'supabase_realtime') then
    execute 'alter publication supabase_realtime add table public.locked_poll_votes';
  end if;
end $$;
