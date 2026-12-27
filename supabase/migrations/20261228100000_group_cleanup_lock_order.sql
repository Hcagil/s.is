-- backup_put locks messages in id order. The group cleanup job now locks every message it will delete in that
-- same order, over all its groups, before it writes anything: the two can no longer deadlock each other.
create or replace function app_private.cleanup_empty_groups(batch int default 50)
returns int
language plpgsql
security definer
set search_path = ''
as $$
declare
  g record;
  n_msgs int;
  n_files int;
  ids uuid[];
  done int := 0;
begin
  ids := array(
    select c.id
    from public.conversations c
    where c.title is not null
      and not c.system
      and not exists (
        select 1
        from public.conversation_members cm
        where cm.conversation_id = c.id
          and cm.left_at is null
          and not app_private.is_bot(cm.user_id)
      )
      and coalesce(
        (select max(cm.left_at)
         from public.conversation_members cm
         where cm.conversation_id = c.id),
        c.created_at
      ) <= now() - interval '90 days'
      and (
        c.avatar_path is not null
        or exists (
          select 1
          from public.messages m
          where m.conversation_id = c.id
        )
      )
    order by c.id
    limit batch
    for update of c
    skip locked
  );
  -- same order as backup_put, over all groups, before any write
  perform 1 from public.messages m where m.conversation_id = any(ids) order by m.id for update;
  for g in
    select c.id, c.avatar_path
    from public.conversations c
    where c.id = any(ids)
    order by c.id
  loop
    -- a. Queue message attachments and link previews
    insert into app_private.storage_removal_queue(bucket, path)
      select 'attachments', m.attachment_path
      from public.messages m
      where m.conversation_id = g.id
        and m.attachment_path is not null
      union
      select 'attachments', m.attachment_path || '.t'
      from public.messages m
      where m.conversation_id = g.id
        and m.attachment_path is not null
      union
      select 'attachments', m.attachment_path || '.s'
      from public.messages m
      where m.conversation_id = g.id
        and m.attachment_path is not null
      union
      select 'link-previews', g.id::text || '/' || m.id::text || '.jpg'
      from public.messages m
      where m.conversation_id = g.id
        and (m.link_preview is not null or m.edited_at is not null)
    on conflict (bucket, path) do nothing;
    get diagnostics n_files = row_count;

    -- b. Queue avatar if present
    if g.avatar_path is not null then
      insert into app_private.storage_removal_queue(bucket, path)
        values ('avatars', g.avatar_path)
      on conflict (bucket, path) do nothing;
      update public.conversations
      set avatar_path = null
      where id = g.id;
    end if;

    -- c. Delete polls and reactions (poll options and votes cascade)
    delete from public.polls
    where message_id in (
      select id from public.messages where conversation_id = g.id
    );
    delete from public.message_reactions
    where message_id in (
      select id from public.messages where conversation_id = g.id
    );

    -- d. Delete messages
    delete from public.messages where conversation_id = g.id;
    get diagnostics n_msgs = row_count;

    -- e. Log the cleanup
    insert into app_private.group_cleanup_log(
      conversation_id, messages_removed, files_queued, avatar_queued
    ) values (
      g.id, n_msgs, n_files, g.avatar_path is not null
    );

    done := done + 1;
  end loop;

  return done;
end $$;

revoke all on function app_private.cleanup_empty_groups(int) from public, anon, authenticated;
