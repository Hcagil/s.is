-- panel for another person: own rights list, own tables, per person. The owner's admin view objects are not used.

create table app_private.person_rights (
  user_id uuid not null references auth.users(id) on delete cascade,
  right_name text not null check (right_name in ('panel','reports')),
  created_at timestamptz not null default now(),
  primary key (user_id, right_name)
);
revoke all on app_private.person_rights from public, anon, authenticated;
alter table app_private.person_rights enable row level security;

-- no foreign key on purpose: the log outlives the account. It has no end date yet: waits for legal.
create table app_private.person_rights_log (
  id bigint generated always as identity primary key,
  at timestamptz not null default now(),
  action text not null check (action in ('grant','revoke')),
  user_id uuid not null,
  right_name text not null,
  by_uid uuid,
  by_role text not null default session_user
);
revoke all on app_private.person_rights_log from public, anon, authenticated;
alter table app_private.person_rights_log enable row level security;

-- one bridge account per person; the row stays after removal so the bridge account never gets app access
create table app_private.panel_people (
  bridge_uid uuid primary key references auth.users(id) on delete cascade,
  person_uid uuid unique references auth.users(id) on delete set null,
  created_at timestamptz not null default now(),
  check (person_uid is distinct from bridge_uid)
);
revoke all on app_private.panel_people from public, anon, authenticated;
alter table app_private.panel_people enable row level security;

create table app_private.panel_keys (
  person_uid uuid primary key references auth.users(id) on delete cascade,
  phone_pub bytea check (octet_length(phone_pub)=32),
  computer_pub bytea check (octet_length(computer_pub)=32),
  epoch integer not null default 0,
  last_up_seq bigint not null default 0,
  last_down_seq bigint not null default 0,
  updated_at timestamptz not null default now()
);
revoke all on app_private.panel_keys from public, anon, authenticated;
alter table app_private.panel_keys enable row level security;

create table app_private.panel_old_keys (
  person_uid uuid not null references auth.users(id) on delete cascade,
  pub bytea not null,
  primary key (person_uid, pub)
);
revoke all on app_private.panel_old_keys from public, anon, authenticated;
alter table app_private.panel_old_keys enable row level security;

-- one id counter for all people (it shows how busy others are): accepted
create table app_private.panel_items (
  id bigint generated always as identity primary key,
  person_uid uuid not null references auth.users(id) on delete cascade,
  dir text not null check (dir in ('down','up')),
  epoch integer not null,
  seq bigint not null check (seq > 0),
  body bytea not null check (octet_length(body) between 1073 and 65585 and (octet_length(body) - 49) % 1024 = 0),
  created_at timestamptz not null default now(),
  kind text check (kind in ('send','read')),
  check ((dir = 'up') = (kind is not null)),
  unique (person_uid, dir, epoch, seq)
);
create index panel_items_created_idx on app_private.panel_items (created_at);
revoke all on app_private.panel_items from public, anon, authenticated;
alter table app_private.panel_items enable row level security;

create table app_private.panel_calls (
  person_uid uuid not null references auth.users(id) on delete cascade,
  kind text not null check (kind in ('send','put','link','note','read','key')),
  called_at timestamptz not null default now()
);
create index panel_calls_idx on app_private.panel_calls (person_uid, kind, called_at);
revoke all on app_private.panel_calls from public, anon, authenticated;
alter table app_private.panel_calls enable row level security;

create table app_private.panel_notes (
  id bigint generated always as identity primary key,
  person_uid uuid not null references auth.users(id) on delete cascade,
  created_at timestamptz not null default now()
);
revoke all on app_private.panel_notes from public, anon, authenticated;
alter table app_private.panel_notes enable row level security;

create table app_private.panel_settings (
  name text primary key,
  value bigint not null check (value > 0)
);
revoke all on app_private.panel_settings from public, anon, authenticated;
alter table app_private.panel_settings enable row level security;

insert into app_private.panel_settings (name, value) values
  ('send_per_hour', 30),
  ('read_per_hour', 300),
  ('put_per_hour', 720),
  ('waiting_max', 50),
  ('link_per_day', 3),
  ('computer_key_per_day', 10),
  ('push_gap_seconds', 600),
  ('push_ttl_seconds', 21600),
  ('picture_bytes', 20971520),
  ('person_bytes', 83886080),
  ('all_bytes', 209715200),
  ('keep_days', 7);

-- one lock per person, the account row first so that deleting the account cannot deadlock with a send
create function app_private.panel_lock(p_person uuid) returns void
language plpgsql volatile security definer set search_path = '' as $$
begin
  perform 1 from auth.users u where u.id = p_person for key share;
  perform pg_advisory_xact_lock(hashtextextended('panel:' || p_person::text, 0));
end $$;
revoke all on function app_private.panel_lock(uuid) from public, anon, authenticated;

create function app_private.panel_setting(p_name text) returns bigint
language plpgsql stable security definer set search_path = '' as $$
declare
  v_value bigint;
begin
  select s.value into strict v_value from app_private.panel_settings s where s.name = p_name;
  return v_value;
end $$;
revoke all on function app_private.panel_setting(text) from public, anon, authenticated;

-- the one named check of the rights list: app access (invite list + active session) and this right for this account
create function app_private.has_right(p_right text) returns boolean
language sql stable security definer set search_path = '' as $$
  select app_private.has_app_access()
     and exists (select 1 from app_private.person_rights r where r.user_id = auth.uid() and r.right_name = p_right);
$$;
revoke all on function app_private.has_right(text) from public, anon, authenticated;

-- the caller's id when the caller is a person with the panel right, else null
create function app_private.panel_me() returns uuid
language sql stable security definer set search_path = '' as $$
  select case when app_private.has_right('panel') then auth.uid() end;
$$;
revoke all on function app_private.panel_me() from public, anon, authenticated;
grant execute on function app_private.panel_me() to authenticated;

-- the person the caller is the bridge account of, only while that person holds the right and is invited, else null
create function app_private.panel_bridge_person() returns uuid
language sql stable security definer set search_path = '' as $$
  select pp.person_uid
    from app_private.panel_people pp
    join app_private.person_rights r on r.user_id = pp.person_uid and r.right_name = 'panel'
   where pp.bridge_uid = auth.uid()
     and app_private.is_allowed_user()
     and app_private.is_allowed(pp.person_uid)
     and exists (select 1 from app_private.active_sessions s
                   join auth.sessions x on x.id = s.session_id and x.user_id = s.user_id
                  where s.user_id = auth.uid() and s.session_id = app_private.jwt_session_id());
$$;
revoke all on function app_private.panel_bridge_person() from public, anon, authenticated;
grant execute on function app_private.panel_bridge_person() to authenticated;

-- phone side. No row from panel_state = a clear "no".
create function public.panel_state()
returns table(phone_pub bytea, computer_pub bytea, epoch integer)
language plpgsql volatile security definer set search_path = ''
as $$
#variable_conflict use_column
declare
  v_me uuid := app_private.panel_me();
begin
  if v_me is null then
    return;
  end if;
  return query select k.phone_pub, k.computer_pub, k.epoch from app_private.panel_keys k where k.person_uid = v_me;
  if not found then
    return query select null::bytea, null::bytea, 0;
  end if;
end;
$$;
revoke all on function public.panel_state() from public, anon;
grant execute on function public.panel_state() to authenticated;

-- what waits under an old key can't be read any more: rows go at once, files and pictures are queued for removal
create function app_private.panel_drop_waiting(p_person uuid) returns void
language plpgsql volatile security definer set search_path = '' as $$
begin
  delete from app_private.panel_items i where i.person_uid = p_person;
  insert into app_private.storage_removal_queue (bucket, path)
    select o.bucket_id, o.name from storage.objects o
     where o.bucket_id in ('panel-files', 'panel-pictures') and split_part(o.name, '/', 1) = p_person::text
    on conflict (bucket, path) do nothing;
end $$;
revoke all on function app_private.panel_drop_waiting(uuid) from public, anon, authenticated;

create function public.panel_set_phone_key(p_pub bytea)
returns integer
language plpgsql volatile security definer set search_path = ''
as $$
#variable_conflict use_column
declare
  v_me uuid := app_private.panel_me();
  v_epoch integer;
  v_old_phone bytea;
begin
  if v_me is null then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  if p_pub is null or octet_length(p_pub) <> 32 then
    raise exception 'invalid request' using errcode = '22023';
  end if;
  perform app_private.panel_lock(v_me);
  if app_private.panel_me() is null then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  select k.phone_pub, k.epoch into v_old_phone, v_epoch from app_private.panel_keys k where k.person_uid = v_me;
  if v_old_phone = p_pub then
    return v_epoch;
  end if;
  if exists (select 1 from app_private.panel_old_keys o where o.person_uid = v_me and o.pub = p_pub) then
    raise exception 'invalid request' using errcode = '22023';
  end if;
  delete from app_private.panel_calls c where c.person_uid = v_me and c.kind = 'link' and c.called_at < now() - interval '24 hours';
  if (select count(*) from app_private.panel_calls c where c.person_uid = v_me and c.kind = 'link') >= app_private.panel_setting('link_per_day') then
    raise exception 'too many requests' using errcode = 'RLMT1';
  end if;
  insert into app_private.panel_calls (person_uid, kind) values (v_me, 'link');
  if v_old_phone is not null then
    insert into app_private.panel_old_keys (person_uid, pub) values (v_me, v_old_phone) on conflict do nothing;
  end if;
  insert into app_private.panel_keys as k (person_uid, phone_pub, epoch) values (v_me, p_pub, 1)
    on conflict (person_uid) do update set
      phone_pub = excluded.phone_pub,
      epoch = k.epoch + 1,
      last_up_seq = 0,
      last_down_seq = 0,
      updated_at = now()
    returning k.epoch into v_epoch;
  if v_old_phone is not null then
    perform app_private.panel_drop_waiting(v_me);
  end if;
  return v_epoch;
end;
$$;
revoke all on function public.panel_set_phone_key(bytea) from public, anon;
grant execute on function public.panel_set_phone_key(bytea) to authenticated;

create function public.panel_fetch(p_after_id bigint)
returns table(id bigint, epoch integer, seq bigint, body bytea, created_at timestamptz)
language plpgsql volatile security definer set search_path = ''
as $$
#variable_conflict use_column
declare
  v_me uuid := app_private.panel_me();
begin
  if v_me is null then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  return query
    select i.id, i.epoch, i.seq, i.body, i.created_at
      from app_private.panel_items i
      join app_private.panel_keys k on k.person_uid = i.person_uid and k.epoch = i.epoch
     where i.person_uid = v_me and i.dir = 'down' and i.id > coalesce(p_after_id, 0)
     order by i.id
     limit 200;
end;
$$;
revoke all on function public.panel_fetch(bigint) from public, anon;
grant execute on function public.panel_fetch(bigint) to authenticated;

-- the phone says it has these: they leave the server at once
create function public.panel_got(p_ids bigint[])
returns integer
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_me uuid := app_private.panel_me();
  v_count integer;
begin
  if v_me is null then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  if p_ids is null or cardinality(p_ids) > 200 then
    raise exception 'invalid request' using errcode = '22023';
  end if;
  delete from app_private.panel_items i where i.person_uid = v_me and i.dir = 'down' and i.id = any(p_ids);
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;
revoke all on function public.panel_got(bigint[]) from public, anon;
grant execute on function public.panel_got(bigint[]) to authenticated;

-- p_kind 'send' or 'read': own hourly cap and own waiting count each, so reads never block an answer
create function public.panel_send(p_epoch integer, p_seq bigint, p_body bytea, p_kind text)
returns bigint
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_me uuid := app_private.panel_me();
  v_last bigint;
  v_id bigint;
begin
  if v_me is null then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  -- up to 16 KiB: 2,000 characters of comment can pass 8 KiB
  if p_kind is null or p_kind not in ('send', 'read') or p_body is null or octet_length(p_body) < 1073 or octet_length(p_body) > 16433 or (octet_length(p_body) - 49) % 1024 <> 0 or p_seq is null or p_seq <= 0 or p_epoch is null then
    raise exception 'invalid request' using errcode = '22023';
  end if;
  perform app_private.panel_lock(v_me);
  if app_private.panel_me() is null then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  delete from app_private.panel_calls c where c.person_uid = v_me and c.kind = p_kind and c.called_at < now() - interval '1 hour';
  if (select count(*) from app_private.panel_calls c where c.person_uid = v_me and c.kind = p_kind)
     >= app_private.panel_setting(case p_kind when 'read' then 'read_per_hour' else 'send_per_hour' end) then
    raise exception 'too many requests' using errcode = 'RLMT1';
  end if;
  insert into app_private.panel_calls (person_uid, kind) values (v_me, p_kind);
  select k.last_up_seq into v_last from app_private.panel_keys k
   where k.person_uid = v_me and k.phone_pub is not null and k.computer_pub is not null and k.epoch = p_epoch;
  if not found or p_seq <= v_last or p_seq > v_last + 1000000 then
    raise exception 'invalid request' using errcode = '22023';
  end if;
  if (select count(*) from app_private.panel_items i where i.person_uid = v_me and i.dir = 'up' and i.kind = p_kind) >= app_private.panel_setting('waiting_max') then
    raise exception 'too many requests' using errcode = 'RLMT1';
  end if;
  insert into app_private.panel_items (person_uid, dir, epoch, seq, body, kind) values (v_me, 'up', p_epoch, p_seq, p_body, p_kind) returning id into v_id;
  update app_private.panel_keys k set last_up_seq = p_seq where k.person_uid = v_me;
  return v_id;
end;
$$;
revoke all on function public.panel_send(integer, bigint, bytea, text) from public, anon;
grant execute on function public.panel_send(integer, bigint, bytea, text) to authenticated;

-- computer side: each person's own bridge account
create function public.panel_bridge_state()
returns table(phone_pub bytea, computer_pub bytea, epoch integer, person_uid uuid)
language plpgsql volatile security definer set search_path = ''
as $$
#variable_conflict use_column
declare
  v_p uuid := app_private.panel_bridge_person();
begin
  if v_p is null then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  return query select k.phone_pub, k.computer_pub, k.epoch, v_p from app_private.panel_keys k where k.person_uid = v_p;
  if not found then
    return query select null::bytea, null::bytea, 0, v_p;
  end if;
end;
$$;
revoke all on function public.panel_bridge_state() from public, anon;
grant execute on function public.panel_bridge_state() to authenticated;

create function public.panel_bridge_set_key(p_pub bytea)
returns integer
language plpgsql volatile security definer set search_path = ''
as $$
#variable_conflict use_column
declare
  v_me uuid := app_private.panel_bridge_person();
  v_epoch integer;
  v_old bytea;
begin
  if v_me is null then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  if p_pub is null or octet_length(p_pub) <> 32 then
    raise exception 'invalid request' using errcode = '22023';
  end if;
  perform app_private.panel_lock(v_me);
  if app_private.panel_bridge_person() is null then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  select k.computer_pub, k.epoch into v_old, v_epoch from app_private.panel_keys k where k.person_uid = v_me;
  if v_old = p_pub then
    return v_epoch;
  end if;
  if exists (select 1 from app_private.panel_old_keys o where o.person_uid = v_me and o.pub = p_pub) then
    raise exception 'invalid request' using errcode = '22023';
  end if;
  delete from app_private.panel_calls c where c.person_uid = v_me and c.kind = 'key' and c.called_at < now() - interval '24 hours';
  if (select count(*) from app_private.panel_calls c where c.person_uid = v_me and c.kind = 'key') >= app_private.panel_setting('computer_key_per_day') then
    raise exception 'too many requests' using errcode = 'RLMT1';
  end if;
  insert into app_private.panel_calls (person_uid, kind) values (v_me, 'key');
  if v_old is not null then
    insert into app_private.panel_old_keys (person_uid, pub) values (v_me, v_old) on conflict do nothing;
  end if;
  insert into app_private.panel_keys as k (person_uid, computer_pub, epoch) values (v_me, p_pub, 1)
    on conflict (person_uid) do update set
      computer_pub = excluded.computer_pub,
      epoch = k.epoch + 1,
      last_up_seq = 0,
      last_down_seq = 0,
      updated_at = now()
    returning k.epoch into v_epoch;
  if v_old is not null then
    perform app_private.panel_drop_waiting(v_me);
  end if;
  return v_epoch;
end;
$$;
revoke all on function public.panel_bridge_set_key(bytea) from public, anon;
grant execute on function public.panel_bridge_set_key(bytea) to authenticated;

create function public.panel_bridge_put(p_epoch integer, p_seq bigint, p_body bytea)
returns bigint
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_me uuid := app_private.panel_bridge_person();
  v_last bigint;
  v_id bigint;
begin
  if v_me is null then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  if p_body is null or octet_length(p_body) < 1073 or octet_length(p_body) > 65585 or (octet_length(p_body) - 49) % 1024 <> 0 or p_seq is null or p_seq <= 0 or p_epoch is null then
    raise exception 'invalid request' using errcode = '22023';
  end if;
  perform app_private.panel_lock(v_me);
  if app_private.panel_bridge_person() is null then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  delete from app_private.panel_calls c where c.person_uid = v_me and c.kind = 'put' and c.called_at < now() - interval '1 hour';
  if (select count(*) from app_private.panel_calls c where c.person_uid = v_me and c.kind = 'put') >= app_private.panel_setting('put_per_hour') then
    raise exception 'too many requests' using errcode = 'RLMT1';
  end if;
  insert into app_private.panel_calls (person_uid, kind) values (v_me, 'put');
  select k.last_down_seq into v_last from app_private.panel_keys k
   where k.person_uid = v_me and k.phone_pub is not null and k.computer_pub is not null and k.epoch = p_epoch;
  if not found or p_seq <= v_last or p_seq > v_last + 1000000 then
    raise exception 'invalid request' using errcode = '22023';
  end if;
  if (select count(*) from app_private.panel_items i where i.person_uid = v_me and i.dir = 'down') >= app_private.panel_setting('waiting_max') then
    raise exception 'too many requests' using errcode = 'RLMT1';
  end if;
  insert into app_private.panel_items (person_uid, dir, epoch, seq, body) values (v_me, 'down', p_epoch, p_seq, p_body) returning id into v_id;
  update app_private.panel_keys k set last_down_seq = p_seq where k.person_uid = v_me;
  return v_id;
end;
$$;
revoke all on function public.panel_bridge_put(integer, bigint, bytea) from public, anon;
grant execute on function public.panel_bridge_put(integer, bigint, bytea) to authenticated;

-- kind is only a hint from the phone; the computer trusts the sealed body
create function public.panel_bridge_take(p_after_id bigint)
returns table(id bigint, epoch integer, seq bigint, body bytea, created_at timestamptz, kind text)
language plpgsql volatile security definer set search_path = ''
as $$
#variable_conflict use_column
declare
  v_p uuid := app_private.panel_bridge_person();
begin
  if v_p is null then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  return query
    select i.id, i.epoch, i.seq, i.body, i.created_at, i.kind
      from app_private.panel_items i
      join app_private.panel_keys k on k.person_uid = i.person_uid and k.epoch = i.epoch
     where i.person_uid = v_p and i.dir = 'up' and i.id > coalesce(p_after_id, 0)
     order by i.id
     limit 200;
end;
$$;
revoke all on function public.panel_bridge_take(bigint) from public, anon;
grant execute on function public.panel_bridge_take(bigint) to authenticated;

create function public.panel_bridge_notify()
returns boolean
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_p uuid := app_private.panel_bridge_person();
begin
  if v_p is null then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  perform app_private.panel_lock(v_p);
  if app_private.panel_bridge_person() is null then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  delete from app_private.panel_calls c where c.person_uid = v_p and c.kind = 'note' and c.called_at < now() - interval '1 day';
  if exists (select 1 from app_private.panel_calls c where c.person_uid = v_p and c.kind = 'note' and c.called_at > now() - make_interval(secs => app_private.panel_setting('push_gap_seconds'))) then
    return false;
  end if;
  insert into app_private.panel_calls (person_uid, kind) values (v_p, 'note');
  insert into app_private.panel_notes (person_uid) values (v_p);
  return true;
end;
$$;
revoke all on function public.panel_bridge_notify() from public, anon;
grant execute on function public.panel_bridge_notify() to authenticated;

create function public.panel_bridge_ack(p_ids bigint[])
returns integer
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_me uuid := app_private.panel_bridge_person();
  v_count integer;
begin
  if v_me is null then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  if p_ids is null or cardinality(p_ids) > 200 then
    raise exception 'invalid request' using errcode = '22023';
  end if;
  delete from app_private.panel_items i where i.person_uid = v_me and i.dir = 'up' and i.id = any(p_ids);
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;
revoke all on function public.panel_bridge_ack(bigint[]) from public, anon;
grant execute on function public.panel_bridge_ack(bigint[]) to authenticated;

-- the rights list: every change is logged; removal deletes waiting rows, files and keys at once
create function app_private.person_rights_no_update() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  raise exception 'rights rows are not updated' using errcode = '42501';
end $$;
revoke all on function app_private.person_rights_no_update() from public, anon, authenticated;
create trigger person_rights_no_update before update on app_private.person_rights
  for each row execute function app_private.person_rights_no_update();

create function app_private.person_rights_changed() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'INSERT' then
    insert into app_private.person_rights_log (action, user_id, right_name, by_uid) values ('grant', new.user_id, new.right_name, auth.uid());
    return null;
  end if;
  -- same lock first, so a send or key change running beside the removal is over or waits
  if old.right_name = 'panel' then
    perform app_private.panel_lock(old.user_id);
  end if;
  insert into app_private.person_rights_log (action, user_id, right_name, by_uid) values ('revoke', old.user_id, old.right_name, auth.uid());
  if old.right_name = 'panel' then
    insert into app_private.panel_old_keys (person_uid, pub)
      select k.person_uid, p.pub
        from app_private.panel_keys k
       cross join lateral (values (k.phone_pub), (k.computer_pub)) p(pub)
       where k.person_uid = old.user_id and p.pub is not null
         and exists (select 1 from auth.users u where u.id = k.person_uid)
      on conflict do nothing;
    -- the keys row stays: the key counter never restarts
    update app_private.panel_keys set phone_pub = null, computer_pub = null, epoch = epoch + 1, last_up_seq = 0, last_down_seq = 0, updated_at = now()
     where person_uid = old.user_id;
    perform app_private.panel_drop_waiting(old.user_id);
    delete from app_private.panel_notes where person_uid = old.user_id;
  end if;
  return null;
end $$;
revoke all on function app_private.person_rights_changed() from public, anon, authenticated;
create trigger person_rights_changed after insert or delete on app_private.person_rights
  for each row execute function app_private.person_rights_changed();

-- only one direction is checked: adding a panel computer account to the owner's tables by hand takes database rights (accepted)
create function app_private.panel_people_check() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  -- a set person_uid never changes; only the foreign key clears it, when the account is already gone
  if tg_op = 'UPDATE' and old.person_uid is not null and new.person_uid is distinct from old.person_uid then
    if new.person_uid is null and not exists (select 1 from auth.users u where u.id = old.person_uid) then
      return new;
    end if;
    raise exception 'invalid bridge account' using errcode = '22023';
  end if;
  if tg_op = 'UPDATE' and new.person_uid is null then
    return new;
  end if;
  if (tg_op = 'UPDATE' and new.bridge_uid <> old.bridge_uid)
     or exists (select 1 from app_private.owners o where o.user_id = new.bridge_uid)
     or exists (select 1 from app_private.admin_view_bridge a where a.user_id = new.bridge_uid)
     or exists (select 1 from app_private.person_rights r where r.user_id = new.bridge_uid)
     or exists (select 1 from app_private.panel_people p where p.person_uid = new.bridge_uid and p.bridge_uid <> new.bridge_uid)
     or exists (select 1 from app_private.panel_people p where p.bridge_uid = new.person_uid) then
    raise exception 'invalid bridge account' using errcode = '22023';
  end if;
  return new;
end $$;
revoke all on function app_private.panel_people_check() from public, anon, authenticated;
create trigger panel_people_check before insert or update on app_private.panel_people
  for each row execute function app_private.panel_people_check();

-- lock order (items, then queue, then notes); a new statement in any of the four keeps it:
-- send and put: account row, panel:<id>, calls, items, keys; key change: account row, panel:<id>, calls, keys, items, queue
-- removal: rights row, account row, panel:<id>, keys, items, queue, notes
-- the invite list and an e-mail change come first to their own row (e-mail: no key update), then remove in that order
-- cleanup: items, calls, queue, notes; it takes neither account row nor panel:<id>, and skips rows others hold
create function app_private.cleanup_panel() returns integer
language plpgsql security definer set search_path = '' as $$
declare
  v_n integer;
  v_keep interval := make_interval(days => app_private.panel_setting('keep_days')::int);
begin
  -- a row another call holds is left for the next hour: waiting for it could close a lock circle
  delete from app_private.panel_items where id in (select x.id from app_private.panel_items x where x.created_at < now() - v_keep for update skip locked);
  get diagnostics v_n = row_count;
  delete from app_private.panel_calls where ctid = any(array(select x.ctid from app_private.panel_calls x where x.called_at < now() - interval '24 hours' for update skip locked));
  insert into app_private.storage_removal_queue (bucket, path)
    select o.bucket_id, o.name from storage.objects o
     where o.bucket_id in ('panel-files', 'panel-pictures') and o.created_at < now() - v_keep
    on conflict (bucket, path) do nothing;
  -- a burst above a person's caps (uploads started together): removal starts at the cap plus one largest file,
  -- so the last accepted file stays; the oldest stay, the newest go
  with f as (
    select o.bucket_id, o.name, split_part(o.name, '/', 1) as who, o.created_at, coalesce((o.metadata->>'size')::bigint, 0) as size
      from storage.objects o where o.bucket_id in ('panel-files', 'panel-pictures') and o.created_at >= now() - v_keep
       and not exists (select 1 from app_private.storage_removal_queue r where r.bucket = o.bucket_id and r.path = o.name)),
  p as (
    select f.*, (f.bucket_id = 'panel-pictures' and sum(f.size) over (partition by f.who, f.bucket_id order by f.created_at, f.name) > app_private.panel_setting('picture_bytes') + (select b.file_size_limit from storage.buckets b where b.id = 'panel-pictures')) as over_pic
      from f),
  t as (
    select p.*, sum(case when p.over_pic then 0 else p.size end) over (partition by p.who order by p.created_at, p.name) as total
      from p)
  insert into app_private.storage_removal_queue (bucket, path)
    select t.bucket_id, t.name from t where t.over_pic or t.total > app_private.panel_setting('person_bytes') + (select b.file_size_limit from storage.buckets b where b.id = 'panel-files')
    on conflict (bucket, path) do nothing;
  delete from app_private.panel_notes where id in (select x.id from app_private.panel_notes x where x.created_at < now() - interval '1 hour' for update skip locked);
  return v_n;
end $$;
revoke all on function app_private.cleanup_panel() from public, anon, authenticated;

-- a panel right whose holder is no longer allowed ends like losing the right (an address leaves the invite list,
-- or an account e-mail changes); coming back needs a new grant, key and comparison
create function app_private.panel_uninvited() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  if tg_op = 'UPDATE' then
    if new.email = old.email then
      return null;
    end if;
  end if;
  delete from app_private.person_rights r
   where r.right_name = 'panel' and not app_private.is_allowed(r.user_id);
  return null;
end $$;
revoke all on function app_private.panel_uninvited() from public, anon, authenticated;
create trigger panel_uninvited after delete or update on app_private.allowlist
  for each row execute function app_private.panel_uninvited();
create trigger panel_email_changed after update of email on auth.users
  for each row when (old.email is distinct from new.email)
  execute function app_private.panel_uninvited();
select cron.schedule('panel-cleanup', '43 * * * *', 'select app_private.cleanup_panel()');

-- the panel's bridge accounts are automation accounts: no app path, not a person, not in the tester list.
-- The three functions below are the current ones plus one panel_people line each.
create or replace function app_private.has_app_access()
returns boolean
language sql stable security definer set search_path = ''
as $$
  select app_private.is_allowed_user()
     and exists (select 1 from app_private.active_sessions s join auth.sessions x on x.id = s.session_id and x.user_id = s.user_id where s.user_id = auth.uid() and s.session_id = app_private.jwt_session_id())
     and not exists (select 1 from app_private.bot_accounts b where b.user_id = auth.uid() and not b.enabled)
     and not exists (select 1 from app_private.admin_view_bridge a where a.user_id = auth.uid())
     and not exists (select 1 from app_private.panel_people p where p.bridge_uid = auth.uid());
$$;
revoke all on function app_private.has_app_access() from public, anon, authenticated;
grant execute on function app_private.has_app_access() to authenticated;

create or replace function app_private.is_bot(uid uuid) returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from app_private.bot_accounts where user_id = uid)
      or exists (select 1 from app_private.admin_view_bridge where user_id = uid)
      or exists (select 1 from app_private.panel_people where bridge_uid = uid)
$$;
revoke all on function app_private.is_bot(uuid) from public, anon;
grant execute on function app_private.is_bot(uuid) to authenticated;

create or replace function app_private.admin_cmd_list(conv uuid) returns text
language plpgsql security definer set search_path = '' as $$
declare r jsonb;
begin
  select jsonb_build_object(
    'k','list',
    'n', count(*),
    'ios', coalesce(jsonb_agg(a.email order by a.email) filter (where t.platform = 'ios'), '[]'::jsonb),
    'and', coalesce(jsonb_agg(a.email order by a.email) filter (where t.platform = 'android'), '[]'::jsonb),
    'oth', coalesce(jsonb_agg(a.email order by a.email) filter (where t.platform is null), '[]'::jsonb))
    into r
    from app_private.allowlist a left join app_private.tester_platform t on t.email = a.email
   where not exists (select 1 from auth.users u join app_private.admin_view_bridge b on b.user_id = u.id
                      where lower(u.email) = a.email)
     and not exists (select 1 from auth.users u join app_private.panel_people p on p.bridge_uid = u.id
                      where lower(u.email) = a.email);
  perform app_private.admin_reply(conv, r);
  return 'ok';
end $$;
revoke all on function app_private.admin_cmd_list(uuid) from public, anon, authenticated;

-- the current sweeper_claim; only the two panel buckets are added to the list it hands out
create or replace function public.sweeper_claim(batch int)
  returns table(id bigint, bucket text, path text)
  language plpgsql
  security definer
  set search_path = ''
as $$
#variable_conflict use_column
declare
  ids bigint[];
begin
  -- a path a live message (or group / profile picture) still uses is never removed: drop it from the queue
  delete from app_private.storage_removal_queue q where (
    (q.bucket = 'attachments' and exists (select 1 from public.messages m where m.attachment_path = case when q.path ~ '\.[ts]$' then left(q.path, -2) else q.path end))
    or (q.bucket = 'link-previews' and exists (select 1 from public.messages m where m.link_preview is not null and q.path = m.conversation_id::text || '/' || m.id::text || '.jpg'))
    or (q.bucket = 'avatars' and (exists (select 1 from public.conversations c where c.avatar_path = q.path) or exists (select 1 from public.profiles p where p.avatar_path = q.path))));
  -- only buckets re-checked above are handed out; other rows stay queued. A 0-row result means nothing claimable is left.
  ids := array(select q.id from app_private.storage_removal_queue q where q.bucket in ('attachments', 'link-previews', 'avatars', 'admin-files', 'panel-files', 'panel-pictures') order by q.attempts, q.id limit greatest(least(batch, 200), 1) for update skip locked);
  update app_private.storage_removal_queue q set attempts = q.attempts + 1 where q.id = any(ids);
  return query select q.id, q.bucket, q.path from app_private.storage_removal_queue q where q.id = any(ids) order by q.id;
end;
$$;
revoke all on function public.sweeper_claim(int) from public, anon, authenticated;
grant execute on function public.sweeper_claim(int) to service_role;

-- files: computer -> phone and phone -> computer, sealed bytes only, folder = the person's id.
-- Bucket size limits are enforced by the storage service; 2200000 = a 2 MB picture plus sealing room.
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('panel-files', 'panel-files', false, 26220800, array['application/octet-stream']),
       ('panel-pictures', 'panel-pictures', false, 2200000, array['application/octet-stream'])
on conflict (id) do nothing;

create function app_private.panel_upload_ok(p_bucket text, object_name text, mime text) returns boolean
language plpgsql volatile security definer set search_path = '' as $$
declare
  v_person uuid := case p_bucket when 'panel-pictures' then app_private.panel_me() when 'panel-files' then app_private.panel_bridge_person() end;
  n10 int;
  nlive int;
  bytes_person bigint;
  bytes_all bigint;
begin
  if v_person is null or mime is distinct from 'application/octet-stream'
     or object_name !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{32}$'
     or split_part(object_name, '/', 1) <> v_person::text then return false; end if;
  -- one lock for all uploads, because of the shared cap
  perform pg_advisory_xact_lock(hashtextextended('panel_upload', 0));
  -- files queued for removal no longer count against the caps; the 10-minute rate still counts them
  select count(*) filter (where o.created_at >= now() - interval '10 minutes'), count(*) filter (where not exists (select 1 from app_private.storage_removal_queue r where r.bucket = o.bucket_id and r.path = o.name)) into n10, nlive
    from storage.objects o where o.bucket_id = p_bucket and split_part(o.name, '/', 1) = v_person::text;
  if n10 >= 10 or nlive >= app_private.panel_setting('waiting_max') then return false; end if;
  select coalesce(sum((o.metadata->>'size')::bigint), 0) into bytes_person
    from storage.objects o where o.bucket_id in ('panel-files', 'panel-pictures') and split_part(o.name, '/', 1) = v_person::text and not exists (select 1 from app_private.storage_removal_queue r where r.bucket = o.bucket_id and r.path = o.name);
  if bytes_person >= app_private.panel_setting('person_bytes') then return false; end if;
  if p_bucket = 'panel-pictures' and (select coalesce(sum((o.metadata->>'size')::bigint), 0) from storage.objects o where o.bucket_id = 'panel-pictures' and split_part(o.name, '/', 1) = v_person::text and not exists (select 1 from app_private.storage_removal_queue r where r.bucket = o.bucket_id and r.path = o.name)) >= app_private.panel_setting('picture_bytes') then return false; end if;
  -- in the shared sum each person counts at most with their own cap
  select coalesce(sum(person_bytes), 0) into bytes_all
    from (
      select least(coalesce(sum((o.metadata->>'size')::bigint), 0), app_private.panel_setting('person_bytes')) as person_bytes
      from storage.objects o
      where o.bucket_id in ('panel-files', 'panel-pictures') and not exists (select 1 from app_private.storage_removal_queue r where r.bucket = o.bucket_id and r.path = o.name)
      group by split_part(o.name, '/', 1)
    ) sub;
  return bytes_all < app_private.panel_setting('all_bytes');
end $$;
revoke all on function app_private.panel_upload_ok(text, text, text) from public, anon;
grant execute on function app_private.panel_upload_ok(text, text, text) to authenticated;

create policy panel_files_insert on storage.objects for insert to authenticated
  with check (bucket_id in ('panel-files', 'panel-pictures') and owner_id = (select auth.uid())::text and app_private.panel_upload_ok(bucket_id, name, metadata->>'mimetype'));

create policy panel_files_select on storage.objects for select to authenticated
  using (bucket_id in ('panel-files', 'panel-pictures') and (split_part(name, '/', 1) = (select app_private.panel_me())::text or split_part(name, '/', 1) = (select app_private.panel_bridge_person())::text));

create policy panel_files_delete on storage.objects for delete to authenticated
  using (bucket_id in ('panel-files', 'panel-pictures') and (split_part(name, '/', 1) = (select app_private.panel_me())::text or split_part(name, '/', 1) = (select app_private.panel_bridge_person())::text));

-- live signal: the person's phone only, the row id only
create function app_private.panel_push() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  perform realtime.send(jsonb_build_object('id', new.id), 'down', 'panel:' || new.person_uid::text, true);
  return null;
end $$;
revoke all on function app_private.panel_push() from public, anon, authenticated;
create trigger panel_push_down after insert on app_private.panel_items
  for each row when (new.dir = 'down') execute function app_private.panel_push();

create policy panel_receive on realtime.messages for select to authenticated
  using (extension = 'broadcast' and realtime.topic() = 'panel:' || (select app_private.panel_me())::text);

-- push: only the note's row id leaves the database; the push function claims it once
create function app_private.panel_note_dispatch() returns trigger
language plpgsql security definer set search_path = '' as $$
declare
  url text;
begin
  select decrypted_secret into url
    from vault.decrypted_secrets
   where name = 'notify_on_message_url';
  if url is not null then
    perform net.http_post(
      url := url,
      body := jsonb_build_object('panel_note', jsonb_build_object('id', new.id)),
      headers := '{"content-type": "application/json"}'::jsonb,
      timeout_milliseconds := 5000);
  end if;
  return null;
exception when others then
  raise warning 'panel_note_dispatch failed';
  return null;
end $$;
revoke all on function app_private.panel_note_dispatch() from public, anon, authenticated;
create trigger panel_note_dispatch after insert on app_private.panel_notes for each row execute function app_private.panel_note_dispatch();

-- right, invite, session and phone are checked again at sending
create function public.panel_note_targets(p_note_id bigint)
returns table(user_id uuid, token text, platform text, lang text, ttl_seconds integer)
language plpgsql volatile security definer set search_path = '' as $$
#variable_conflict use_column
begin
  return query
  with claimed as (
    delete from app_private.panel_notes nt where nt.id = p_note_id and nt.created_at > now() - interval '2 minutes' returning nt.person_uid
  )
  select d.user_id, d.token, d.platform,
         case when p.app_language = 'en' then 'en' else 'tr' end,
         app_private.panel_setting('push_ttl_seconds')::int
    from claimed c
    join app_private.person_rights r on r.user_id = c.person_uid and r.right_name = 'panel'
    join app_private.panel_keys k on k.person_uid = c.person_uid and k.phone_pub is not null
    join app_private.device_tokens d on d.user_id = c.person_uid
    join app_private.active_sessions s on s.user_id = d.user_id and s.session_id = d.session_id
    join auth.sessions x on x.id = s.session_id and x.user_id = s.user_id
    left join public.profiles p on p.user_id = d.user_id
    left join public.notification_settings ns on ns.user_id = d.user_id
   where app_private.is_allowed(c.person_uid) and coalesce(ns.enabled, true);
end $$;
revoke all on function public.panel_note_targets(bigint) from public, anon, authenticated;
grant execute on function public.panel_note_targets(bigint) to service_role;

