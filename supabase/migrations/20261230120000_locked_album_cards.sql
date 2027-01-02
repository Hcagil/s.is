-- Sticker album cards in a private chat. The card is locked like every other
-- message there, so its row no longer names the album that the other member may
-- then read. The owner's phone opens the album to that one chat instead, just
-- before the card is sent, and closes it when its last card there is deleted.
--
--  * app_private.sticker_album_grants: which album is open to which direct
--    chat. Nothing about the message: not its id, not a time.
--  * album_shared_to_me also counts such a grant, so album_stickers,
--    add_shared_album, add_shared_album_to_favourites and the pictures of the
--    album's stickers work for the other member as they do for a plain card.

create table app_private.sticker_album_grants (
  album_id        uuid not null references public.sticker_albums(id) on delete cascade,
  conversation_id uuid not null references public.conversations(id) on delete cascade,
  primary key (album_id, conversation_id)
);
create index sticker_album_grants_conversation_idx on app_private.sticker_album_grants(conversation_id);
alter table app_private.sticker_album_grants enable row level security;  -- no policies: used by the functions only
revoke all on app_private.sticker_album_grants from public, anon, authenticated;

-- As in 20261017120000, plus the grants. Current members only.
create or replace function app_private.album_shared_to_me(p_album uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from public.messages m
                  where m.sticker_album_id = p_album
                    and m.deleted is null
                    and app_private.is_member(m.conversation_id))
      or exists (select 1 from app_private.sticker_album_grants g
                  where g.album_id = p_album
                    and app_private.is_member(g.conversation_id))
$$;
revoke all on function app_private.album_shared_to_me(uuid) from public, anon;
grant execute on function app_private.album_shared_to_me(uuid) to authenticated;

-- Opens the caller's own album (it must hold a sticker) to the other member of
-- a direct chat that can hold locked messages. Again: nothing happens. 42501
-- for every refusal, 22023 for an empty album.
create function public.open_sticker_album(p_album uuid, p_conversation uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform app_private.sticker_gate();
  if not exists (select 1 from public.sticker_albums
                  where id = p_album and owner_id = auth.uid())
     or not app_private.is_member(p_conversation)
     or not app_private.chat_lockable(p_conversation) then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  if not exists (select 1 from public.sticker_album_items where album_id = p_album) then
    raise exception 'empty album' using errcode = '22023';
  end if;
  insert into app_private.sticker_album_grants(album_id, conversation_id)
  values (p_album, p_conversation) on conflict do nothing;
end $$;
revoke all on function public.open_sticker_album(uuid, uuid) from public, anon;
grant execute on function public.open_sticker_album(uuid, uuid) to authenticated;

-- Closes it again. What the other member already added stays theirs. Not the
-- caller's album, or not open: nothing happens.
create function public.close_sticker_album(p_album uuid, p_conversation uuid) returns void
language plpgsql security definer set search_path = '' as $$
begin
  perform app_private.sticker_gate();
  delete from app_private.sticker_album_grants g
   using public.sticker_albums a
   where g.album_id = p_album and g.conversation_id = p_conversation
     and a.id = g.album_id and a.owner_id = auth.uid();
end $$;
revoke all on function public.close_sticker_album(uuid, uuid) from public, anon;
grant execute on function public.close_sticker_album(uuid, uuid) to authenticated;
