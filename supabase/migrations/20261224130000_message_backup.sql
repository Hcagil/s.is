-- Message backup, the server part: each person's own copies of locked messages,
-- locked again on the phone with a key the server never has; old apps never call any of this.

-- One current version per person; only that one is written, older ones stay readable.
create table app_private.backup_versions (
  user_id uuid not null references auth.users(id) on delete cascade,
  version bigint generated always as identity, -- never reused, not even after an erase
  key_id bytea not null check (octet_length(key_id) = 16),
  is_current boolean not null default true,
  created_at timestamptz not null default now(),
  erase_at timestamptz, -- set = switched off; erased then, can be undone until then
  put_hour timestamptz, -- with put_rows: rows sent in that clock hour, for the hourly limit
  put_rows integer not null default 0,
  primary key (user_id, version),
  unique (user_id, key_id)
);
create unique index backup_versions_current_idx on app_private.backup_versions (user_id) where is_current;
alter table app_private.backup_versions enable row level security;  -- no policies: no access
revoke all on table app_private.backup_versions from public, anon, authenticated;

create table app_private.backup_rows (
  user_id uuid not null,
  version bigint not null,
  message_id uuid not null references public.messages(id) on delete cascade,
  actor uuid not null default '00000000-0000-0000-0000-000000000000', -- who reacted; zeros for the message itself
  kind text not null,
  hash bytea not null check (octet_length(hash) = 32), -- SHA-256 of the locked text this copy was made from
  data bytea not null check (octet_length(data) between 40 and 52000),
  saved_at timestamptz not null default now(),
  primary key (user_id, version, message_id, actor),
  constraint backup_rows_kind_check check (
    kind in ('message', 'reaction') and ((kind = 'message') = (actor = '00000000-0000-0000-0000-000000000000'))
  ), -- groups add a kind here later
  foreign key (user_id, version) references app_private.backup_versions(user_id, version) on delete cascade
);
create index backup_rows_message_idx on app_private.backup_rows (message_id);
alter table app_private.backup_rows alter column data set storage external;  -- locked bytes do not compress
alter table app_private.backup_rows enable row level security;  -- no policies: no access
revoke all on table app_private.backup_rows from public, anon, authenticated;

-- Who asked for a half and when, never the bytes; kept 90 days.
create table app_private.backup_half_reads (
  id bigint generated always as identity primary key,
  user_id uuid not null references auth.users(id) on delete cascade,
  session_id uuid,
  version bigint not null,
  result text not null check (result in ('ok', 'not_found', 'limit')),
  read_at timestamptz not null default now()
);
create index backup_half_reads_user_idx on app_private.backup_half_reads (user_id, read_at);
create index backup_half_reads_read_at_idx on app_private.backup_half_reads (read_at);
alter table app_private.backup_half_reads enable row level security;  -- no policies: no access
revoke all on table app_private.backup_half_reads from public, anon, authenticated;

-- The server's half of the key; the other half lies in the person's own cloud.
create table app_private.backup_halves (
  user_id uuid not null,
  half_id uuid not null,
  version bigint not null,
  half bytea not null check (octet_length(half) = 32),
  confirmed boolean not null default false,
  created_at timestamptz not null default now(),
  primary key (user_id, half_id),
  foreign key (user_id, version) references app_private.backup_versions(user_id, version) on delete cascade
);
create index backup_halves_version_idx on app_private.backup_halves (user_id, version);
alter table app_private.backup_halves enable row level security;  -- no policies: no access
revoke all on table app_private.backup_halves from public, anon, authenticated;

create function app_private.cleanup_backups() returns void
language plpgsql security definer set search_path = '' as $$
begin
  delete from app_private.backup_versions where erase_at <= now();
  delete from app_private.backup_half_reads where read_at < now() - interval '90 days';
end $$;
revoke all on function app_private.cleanup_backups() from public, anon, authenticated;
select cron.schedule('backup-cleanup', '47 3 * * *', 'select app_private.cleanup_backups()');

-- Deletes follow into the backup. Each trigger stands on its own: no existing function changes.
-- "Delete for everyone" empties the message row and keeps it, so the cascade never fires.
create function app_private.backup_message_deleted() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  delete from app_private.backup_rows where message_id = new.id;
  return null;
end $$;
revoke all on function app_private.backup_message_deleted() from public, anon, authenticated;
create trigger backup_message_deleted after update of deleted on public.messages
  for each row when (old.deleted is null and new.deleted is not null)
  execute function app_private.backup_message_deleted();

-- A removed reaction is an update to null, a changed one new ciphertext; the same bytes again keep the row.
create function app_private.backup_reaction_changed() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  delete from app_private.backup_rows where message_id = old.message_id and actor = old.user_id;
  return null;
end $$;
revoke all on function app_private.backup_reaction_changed() from public, anon, authenticated;
create trigger backup_reaction_changed after update on public.message_reactions
  for each row when (old.ciphertext is not null and old.ciphertext is distinct from new.ciphertext)
  execute function app_private.backup_reaction_changed();
create trigger backup_reaction_removed after delete on public.message_reactions
  for each row when (old.ciphertext is not null)
  execute function app_private.backup_reaction_changed();

-- "Delete for me". The lock waits for a running backup_put of the same person, so its row is seen and deleted.
create function app_private.backup_message_hidden() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  perform pg_advisory_xact_lock(hashtextextended('backup:' || new.user_id::text, 0));
  delete from app_private.backup_rows where user_id = new.user_id and message_id = new.message_id;
  return null;
end $$;
revoke all on function app_private.backup_message_hidden() from public, anon, authenticated;
create trigger backup_message_hidden after insert on app_private.message_hides
  for each row execute function app_private.backup_message_hidden();

-- "Delete chat" only moves history_from. Same lock.
create function app_private.backup_chat_deleted() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  perform pg_advisory_xact_lock(hashtextextended('backup:' || new.user_id::text, 0));
  delete from app_private.backup_rows b using public.messages m
   where b.user_id = new.user_id
     and m.id = b.message_id
     and m.conversation_id = new.conversation_id
     and m.created_at < new.history_from;
  return null;
end $$;
revoke all on function app_private.backup_chat_deleted() from public, anon, authenticated;
create trigger backup_chat_deleted after update of history_from on public.conversation_members
  for each row when (new.history_from > old.history_from)
  execute function app_private.backup_chat_deleted();

-- Codes used here: 42501 not permitted, 22023 bad input, RLMT1 limit hit, BKUP1 the version is not the one the phone thinks.
create function app_private.backup_caller()
returns uuid stable language plpgsql security definer set search_path = '' as $$
begin
  if app_private.has_app_access() is not true or app_private.is_bot(auth.uid()) is not false then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  return auth.uid();
end; $$;
revoke all on function app_private.backup_caller() from public, anon, authenticated;

-- One writer per person; the hide triggers take the same lock.
create function app_private.backup_lock()
returns uuid volatile language plpgsql security definer set search_path = '' as $$
declare me uuid;
begin
  me := app_private.backup_caller();
  perform pg_advisory_xact_lock(hashtextextended('backup:' || me::text, 0));
  return me;
end; $$;
revoke all on function app_private.backup_lock() from public, anon, authenticated;

create function public.backup_state()
returns table(version bigint, key_id text, is_current boolean, created_at timestamptz, erase_at timestamptz, half_id uuid)
stable language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare me uuid;
begin
  me := app_private.backup_caller();
  return query
  select v.version, translate(encode(v.key_id, 'base64'), E'\n', ''), v.is_current, v.created_at, v.erase_at, h.half_id
  from app_private.backup_versions v
  left join app_private.backup_halves h on h.user_id = v.user_id and h.version = v.version and h.confirmed
  where v.user_id = me and (v.erase_at is null or v.erase_at > now())
  order by v.version desc;
end; $$;
revoke all on function public.backup_state() from public, anon;
grant execute on function public.backup_state() to authenticated;

-- p_seen = the current version the phone saw (null = none): a new version starts only if that is still true, so two phones never both win. An older version stays readable.
create function public.backup_start(p_key_id text, p_seen bigint default null)
returns bigint language plpgsql security definer set search_path = '' as $$
declare
  me uuid; k bytea; cur app_private.backup_versions%rowtype; created integer; live integer; new_version bigint;
begin
  me := app_private.backup_lock();
  begin
    k := decode(p_key_id, 'base64');
  exception when data_exception then
    raise exception 'invalid key id' using errcode = '22023';
  end;
  if k is null or octet_length(k) <> 16 then raise exception 'invalid key id' using errcode = '22023'; end if;
  select * into cur from app_private.backup_versions v
  where v.user_id = me and v.is_current = true and (v.erase_at is null or v.erase_at > now()) limit 1;
  if cur.key_id = k and cur.erase_at is null then return cur.version; end if;
  if cur.version is distinct from p_seen or exists (select 1 from app_private.backup_versions v where v.user_id = me and v.key_id = k) then raise exception 'backup version changed' using errcode = 'BKUP1'; end if;
  select count(*) filter (where v.erase_at is null or v.erase_at > now()), count(*) filter (where v.created_at > now() - interval '24 hours') into live, created from app_private.backup_versions v where v.user_id = me;
  if live >= 5 or created >= 3 then raise exception 'too many backup versions' using errcode = 'RLMT1'; end if;
  update app_private.backup_versions set is_current = false where user_id = me and is_current = true;
  insert into app_private.backup_versions (user_id, key_id) values (me, k) returning version into new_version;
  return new_version;
end; $$;
revoke all on function public.backup_start(text, bigint) from public, anon;
grant execute on function public.backup_start(text, bigint) to authenticated;

-- Switching the backup off (null = every version) waits 7 days; p_undo takes it back until then. A second call does not move the date.
create function public.backup_close(p_version bigint default null, p_undo boolean default false)
returns void language plpgsql security definer set search_path = '' as $$
declare me uuid;
begin
  me := app_private.backup_lock();
  if p_undo is null then raise exception 'invalid input' using errcode = '22023'; end if;
  update app_private.backup_versions v
  set erase_at = case when p_undo then null else coalesce(erase_at, now() + interval '7 days') end
  where v.user_id = me and (p_version is null or v.version = p_version) and (v.erase_at is null or v.erase_at > now());
  if not found then raise exception 'backup version changed' using errcode = 'BKUP1'; end if;
end; $$;
revoke all on function public.backup_close(bigint, boolean) from public, anon;
grant execute on function public.backup_close(bigint, boolean) to authenticated;

-- Saves the phone's locked copies. Answers per row: saved, exists, stale (the text was edited since), refused. hash = SHA-256 of the ciphertext text as stored.
create function public.backup_put(p_version bigint, p_rows jsonb)
returns table(message uuid, actor uuid, result text)
language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  me uuid;
  this_hour timestamptz;
  n integer;
  total bigint;
  valid boolean;
  locked text;
  m public.messages;
  r record;
  nobody uuid := '00000000-0000-0000-0000-000000000000'::uuid;
  hourly_total bigint;
begin
  me := app_private.backup_lock();

  if p_rows is null then
    raise exception 'invalid rows' using errcode = '22023';
  end if;
  if jsonb_typeof(p_rows) <> 'array' then
    raise exception 'invalid rows' using errcode = '22023';
  end if;
  if jsonb_array_length(p_rows) not between 1 and 100 then
    raise exception 'invalid rows' using errcode = '22023';
  end if;
  if octet_length(p_rows::text) > 1600000 then -- before anything is decoded
    raise exception 'invalid rows' using errcode = '22023';
  end if;

  begin
    select
      sum(octet_length(decode(x.data, 'base64'))),
      bool_and(coalesce(
        x.message is not null
        and x.kind in ('message', 'reaction')
        and (x.kind = 'message') = (x.actor = nobody)
        and octet_length(decode(x.hash, 'base64')) = 32
        and octet_length(decode(x.data, 'base64')) between 40 and 52000,
        false
      ))
    into total, valid
    from jsonb_to_recordset(p_rows) as x(message uuid, kind text, actor uuid, hash text, data text);
  exception when data_exception then
    raise exception 'invalid rows' using errcode = '22023';
  end;
  if valid is not true or total > 1048576 then
    raise exception 'invalid rows' using errcode = '22023';
  end if;

  -- every row sent counts, saved or not; clock hour
  this_hour := date_trunc('hour', now());
  n := jsonb_array_length(p_rows);
  update app_private.backup_versions v
     set put_rows = case when v.put_hour = this_hour then v.put_rows else 0 end + n,
         put_hour = this_hour
   where v.user_id = me and v.version = p_version and v.is_current and v.erase_at is null;
  if not found then
    raise exception 'backup version changed' using errcode = 'BKUP1';
  end if;

  select sum(v.put_rows) into hourly_total
    from app_private.backup_versions v
   where v.user_id = me and v.put_hour = this_hour;
  if hourly_total > 20000 then
    raise exception 'too many rows' using errcode = 'RLMT1';
  end if;

  -- a delete either finished before (seen below) or waits and then deletes our row;
  -- id order, so two people saving the same messages never block each other
  perform 1
     from public.messages m
    where m.id in (select x.message from jsonb_to_recordset(p_rows) as x(message uuid))
    order by m.id
      for share of m;

  for r in
    select x.message, x.kind, x.actor, decode(x.hash, 'base64') as hash, decode(x.data, 'base64') as data
      from jsonb_to_recordset(p_rows) as x(message uuid, kind text, actor uuid, hash text, data text)
     order by x.message, x.actor
  loop
    locked := null;
    select msg.* into m from public.messages msg where msg.id = r.message;
    if found and m.deleted is null and app_private.message_readable(m) then
      if r.kind = 'message' then
        locked := m.ciphertext;
      elsif app_private.is_member(m.conversation_id) then
        select mr.ciphertext into locked
          from public.message_reactions mr
         where mr.message_id = r.message and mr.user_id = r.actor
           for share;
      end if;
    end if;
    message := r.message;
    actor := r.actor;
    if locked is null then -- missing, unreadable, deleted and not locked look the same
      result := 'refused';
    elsif sha256(convert_to(locked, 'UTF8')) <> r.hash then
      result := 'stale';
    else
      insert into app_private.backup_rows as b (user_id, version, message_id, actor, kind, hash, data)
      values (me, p_version, r.message, r.actor, r.kind, r.hash, r.data)
      on conflict (user_id, version, message_id, actor) do update
        set hash = excluded.hash, data = excluded.data, saved_at = now()
        where b.hash is distinct from excluded.hash;
      result := case when found then 'saved' else 'exists' end;
    end if;
    return next;
  end loop;
end;
$$;
revoke all on function public.backup_put(bigint, jsonb) from public, anon;
grant execute on function public.backup_put(bigint, jsonb) to authenticated;

-- Up to 200 rows in order of message and actor; fewer than 200 = the end. p_messages: only these. p_after_*: the last row of the page before. p_data false: ids and hashes only, for the phone's weekly compare.
create function public.backup_get(
  p_version bigint,
  p_messages uuid[] default null,
  p_after_message uuid default null,
  p_after_actor uuid default null,
  p_data boolean default true
) returns table(message uuid, conversation uuid, sender uuid, kind text, actor uuid, hash text, data text)
language plpgsql security definer stable set search_path = '' as $$
#variable_conflict use_column
declare
  me uuid;
begin
  me := app_private.backup_caller();
  if coalesce(cardinality(p_messages), 0) > 200
     or (p_after_message is null) <> (p_after_actor is null) then
    raise exception 'invalid input' using errcode = '22023';
  end if;
  if not exists (
    select 1 from app_private.backup_versions bv
     where bv.user_id = me and bv.version = p_version
       and (bv.erase_at is null or bv.erase_at > now())
  ) then
    raise exception 'backup version changed' using errcode = 'BKUP1';
  end if;
  return query
  select b.message_id, m.conversation_id, m.sender_id, b.kind, b.actor,
         translate(encode(b.hash, 'base64'), E'\n', ''),
         case when p_data then translate(encode(b.data, 'base64'), E'\n', '') end
    from app_private.backup_rows b
    join public.messages m on m.id = b.message_id
   where b.user_id = me
     and b.version = p_version
     and (p_messages is null or b.message_id = any(p_messages))
     and (p_after_message is null or (b.message_id, b.actor) > (p_after_message, p_after_actor))
     and m.deleted is null
     and case when b.kind = 'reaction' then app_private.reaction_readable(m.id)
              else app_private.message_readable(m) end
   order by b.message_id, b.actor
   limit 200;
end;
$$;
revoke all on function public.backup_get(bigint, uuid[], uuid, uuid, boolean) from public, anon;
grant execute on function public.backup_get(bigint, uuid[], uuid, uuid, boolean) to authenticated;

-- Two steps: first the server's half under a new id; then, once the phone has read the other half back from the person's cloud, the same call without p_half confirms it. The old pair works until then.
create function public.backup_half_put(p_version bigint, p_half_id uuid, p_half text default null)
returns void language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  me uuid;
  decoded bytea;
begin
  me := app_private.backup_lock();
  if p_half_id is null then
    raise exception 'invalid half' using errcode = '22023';
  end if;
  if not exists (
    select 1 from app_private.backup_versions v
     where v.user_id = me and v.version = p_version and v.is_current and v.erase_at is null
  ) then
    raise exception 'backup version changed' using errcode = 'BKUP1';
  end if;

  if p_half is null then
    update app_private.backup_halves h set confirmed = true
     where h.user_id = me and h.half_id = p_half_id and h.version = p_version;
    if not found then
      raise exception 'unknown half' using errcode = '22023';
    end if;
    delete from app_private.backup_halves h
     where h.user_id = me and h.version = p_version and h.half_id <> p_half_id;
    return;
  end if;

  begin
    decoded := decode(p_half, 'base64');
  exception when data_exception then
    raise exception 'invalid half' using errcode = '22023';
  end;
  if decoded is null or octet_length(decoded) <> 32 then
    raise exception 'invalid half' using errcode = '22023';
  end if;

  insert into app_private.backup_halves (user_id, half_id, version, half)
  values (me, p_half_id, p_version, decoded)
  on conflict (user_id, half_id) do nothing;
  if not found then
    if not exists (select 1 from app_private.backup_halves h where h.user_id = me and h.half_id = p_half_id and h.version = p_version and h.half = decoded) then
      raise exception 'invalid half' using errcode = '22023';
    end if;
  end if;

  -- tries that never finished do not pile up
  delete from app_private.backup_halves h
   where h.user_id = me and h.version = p_version and not h.confirmed and h.half_id <> p_half_id
     and h.half_id not in (
       select o.half_id from app_private.backup_halves o
        where o.user_id = me and o.version = p_version and not o.confirmed and o.half_id <> p_half_id
        order by o.created_at desc, o.half_id
        limit 4);
end;
$$;
revoke all on function public.backup_half_put(bigint, uuid, text) from public, anon;
grant execute on function public.backup_half_put(bigint, uuid, text) to authenticated;

-- 3 reads an hour, 10 a day. Answers ok, not_found or limit instead of raising: an error would also undo the log line.
create function public.backup_half_get(p_version bigint, p_half_id uuid)
returns table(result text, half text) language plpgsql security definer set search_path = '' as $$
#variable_conflict use_column
declare
  me uuid;
  day_reads bigint;
  hour_reads bigint;
  found_half bytea;
  answer text;
begin
  me := app_private.backup_lock();
  if p_version is null or p_half_id is null then
    raise exception 'invalid input' using errcode = '22023';
  end if;
  select count(*), count(*) filter (where read_at > now() - interval '1 hour')
    into day_reads, hour_reads
    from app_private.backup_half_reads r
   where r.user_id = me and r.result <> 'limit' and r.read_at > now() - interval '24 hours';

  if hour_reads >= 3 or day_reads >= 10 then
    answer := 'limit';
    -- hammering must not fill the log
    if not exists (select 1 from app_private.backup_half_reads r
                    where r.user_id = me and r.result = 'limit' and r.read_at > now() - interval '1 hour') then
      insert into app_private.backup_half_reads (user_id, session_id, version, result)
      values (me, app_private.jwt_session_id(), p_version, answer);
    end if;
  else
    select h.half into found_half
      from app_private.backup_halves h
      join app_private.backup_versions v on v.user_id = h.user_id and v.version = h.version
     where h.user_id = me and h.version = p_version and h.half_id = p_half_id
       and (v.erase_at is null or v.erase_at > now());
    answer := case when found_half is not null then 'ok' else 'not_found' end;
    insert into app_private.backup_half_reads (user_id, session_id, version, result)
    values (me, app_private.jwt_session_id(), p_version, answer);
  end if;
  result := answer;
  half := translate(encode(found_half, 'base64'), E'\n', '');
  return next;
end;
$$;
revoke all on function public.backup_half_get(bigint, uuid) from public, anon;
grant execute on function public.backup_half_get(bigint, uuid) to authenticated;
