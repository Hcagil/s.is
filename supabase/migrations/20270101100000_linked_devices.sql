-- Several devices per person, step 1: linked devices and the access rule.
--
-- The main phone stays what it was: one row in active_sessions, one in
-- olm_devices. A linked device (a computer) has its own row here, its own
-- session and its own keys. Everything is behind a switch that is off; with it
-- off no session but the main phone's has access, as before.
--
--  * A linked device has access while its row names the keys of the phone the
--    person uses now: a new main phone shuts every linked device out until it
--    approves it again. The keys count only once they belong to the session
--    that is active, so this holds from the moment the new phone signs in.
--  * A session is the main phone's or a linked device's, never both and never
--    one after the other. That does not depend on the switch.
--  * A linked device and its sign-in go together: when one ends, so does the
--    other.

create table app_private.device_switch (
  only_row       boolean primary key default true check (only_row),
  linked_devices boolean not null default false
);
insert into app_private.device_switch default values;
alter table app_private.device_switch enable row level security;
revoke all on app_private.device_switch from public, anon, authenticated;

create function app_private.linked_devices_on() returns boolean
language sql stable security definer set search_path = '' as $$
  select coalesce((select s.linked_devices from app_private.device_switch s), false)
$$;
revoke all on function app_private.linked_devices_on() from public, anon, authenticated;

-- main_signature: the main phone's signature over
--   sis-device-v1|<user>|<device>|<identity key>|<signing key>|<main identity key>
-- so a phone that locks for a device checks who added it; this server cannot
-- make that signature. device_signature: the device's own, over the statement
-- every phone signs (sis-olm-v1|<user>|<identity key>|<signing key>); null
-- until the device has published its keys. Until then it is listed to nobody
-- but its owner and has no access.
create table app_private.linked_devices (
  id               uuid primary key,
  user_id          uuid not null references auth.users(id) on delete cascade,
  session_id       uuid not null unique references auth.sessions(id) on delete cascade,
  name             text not null check (char_length(btrim(name)) between 1 and 64 and name !~ '[[:cntrl:]]'),
  kind             text not null check (kind in ('computer', 'phone', 'tablet')),
  identity_key     text not null unique check (identity_key ~ '^[A-Za-z0-9+/]{43}$'),
  signing_key      text not null check (signing_key ~ '^[A-Za-z0-9+/]{43}$' and signing_key <> identity_key),
  device_signature text check (device_signature ~ '^[A-Za-z0-9+/]{86}$'),
  main_identity    text not null check (main_identity ~ '^[A-Za-z0-9+/]{43}$' and main_identity <> identity_key),
  main_signature   text not null check (main_signature ~ '^[A-Za-z0-9+/]{86}$'),
  lock_level       smallint not null default 4 check (lock_level between 4 and 99),
  fallback_key     text check (fallback_key ~ '^[A-Za-z0-9+/]{43}$'),
  fallback_used    boolean not null default false,
  added_at         timestamptz not null default now(),
  published_at     timestamptz,
  last_seen_at     timestamptz,
  check ((published_at is null) = (device_signature is null))
);
create index linked_devices_user_idx on app_private.linked_devices (user_id);
alter table app_private.linked_devices enable row level security;
revoke all on app_private.linked_devices from public, anon, authenticated;

-- As olm_one_time_keys: a claimed key stays, so the same key is never free twice.
create table app_private.linked_device_keys (
  id         bigint generated always as identity primary key,
  device_id  uuid not null references app_private.linked_devices(id) on delete cascade,
  key        text not null check (key ~ '^[A-Za-z0-9+/]{43}$'),
  created_at timestamptz not null default now(),
  claimed_at timestamptz,
  unique (device_id, key)
);
create index linked_device_keys_free_idx on app_private.linked_device_keys (device_id, id) where claimed_at is null;
alter table app_private.linked_device_keys enable row level security;
revoke all on app_private.linked_device_keys from public, anon, authenticated;

-- The keys of devices that were removed: they are never linked again, and a
-- group session one of them was handed is not used for another message.
create table app_private.removed_devices (
  user_id      uuid not null references auth.users(id) on delete cascade,
  identity_key text not null,
  removed_at   timestamptz not null default clock_timestamp(),
  primary key (user_id, identity_key)
);
create index removed_devices_key_idx on app_private.removed_devices (identity_key);
alter table app_private.removed_devices enable row level security;
revoke all on app_private.removed_devices from public, anon, authenticated;

-- One session, one role. The lock is taken by both sides, so the two checks
-- cannot pass each other.
create function app_private.one_role_per_session() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  perform pg_advisory_xact_lock(hashtextextended('session_role:' || new.user_id::text, 0));
  if tg_table_name = 'active_sessions' then
    if exists (select 1 from app_private.linked_devices l where l.session_id = new.session_id) then
      raise exception 'not permitted' using errcode = '42501';
    end if;
  elsif exists (select 1 from app_private.active_sessions s where s.session_id = new.session_id) then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  return new;
end $$;
revoke all on function app_private.one_role_per_session() from public, anon, authenticated;
create trigger one_role_per_session before insert or update of session_id, user_id on app_private.active_sessions
  for each row execute function app_private.one_role_per_session();
create trigger one_role_per_session before insert or update of session_id, user_id on app_private.linked_devices
  for each row execute function app_private.one_role_per_session();

-- However the row goes, the sign-in goes in the same transaction (and with it
-- the refresh token). The other way round the foreign key does it.
create function app_private.linked_device_gone() returns trigger
language plpgsql security definer set search_path = '' as $$
begin
  delete from auth.sessions x where x.id = old.session_id;
  insert into app_private.removed_devices(user_id, identity_key)
    select u.id, old.identity_key from auth.users u where u.id = old.user_id
    on conflict do nothing;
  return null;
end $$;
revoke all on function app_private.linked_device_gone() from public, anon, authenticated;
create trigger linked_device_gone after delete on app_private.linked_devices
  for each row execute function app_private.linked_device_gone();

-- Access ----------------------------------------------------------------------

-- The main phone: what has_app_access() was until now.
create function app_private.has_main_access() returns boolean
language sql stable security definer set search_path = '' as $$
  select app_private.is_allowed_user()
     and exists (select 1 from app_private.active_sessions s join auth.sessions x on x.id = s.session_id and x.user_id = s.user_id where s.user_id = auth.uid() and s.session_id = app_private.jwt_session_id())
     and not exists (select 1 from app_private.bot_accounts b where b.user_id = auth.uid() and not b.enabled)
     and not exists (select 1 from app_private.admin_view_bridge a where a.user_id = auth.uid());
$$;
revoke all on function app_private.has_main_access() from public, anon;
grant execute on function app_private.has_main_access() to authenticated;

-- The linked devices that count now: signed in, and approved by the phone whose
-- keys belong to the person's active session.
create view app_private.approved_devices as
  select l.*
    from app_private.linked_devices l
    join auth.sessions x on x.id = l.session_id and x.user_id = l.user_id
    join app_private.olm_devices d on d.user_id = l.user_id and d.identity_key = l.main_identity
    join app_private.active_sessions s on s.user_id = d.user_id and s.session_id = d.session_id
   where app_private.linked_devices_on();
revoke all on app_private.approved_devices from public, anon, authenticated;

-- The calling linked device, if it is approved (null: not one, or not now).
create function app_private.my_linked_device() returns uuid
language sql stable security definer set search_path = '' as $$
  select l.id from app_private.approved_devices l
   where l.user_id = auth.uid() and l.session_id = app_private.jwt_session_id()
     and app_private.is_allowed_user()
     and not app_private.is_bot(auth.uid())
$$;
revoke all on function app_private.my_linked_device() from public, anon, authenticated;

-- Whether the caller's session belongs to a linked device at all, approved or
-- not, switch on or off.
create function app_private.is_linked_session() returns boolean
language sql stable security definer set search_path = '' as $$
  select exists (select 1 from app_private.linked_devices l where l.session_id = app_private.jwt_session_id())
$$;
revoke all on function app_private.is_linked_session() from public, anon, authenticated;

-- The one gate of reads, writes, live events and files: the main phone, or an
-- approved linked device that has published its keys. (tool/private_check.sql
-- knows this body by its hash.)
create or replace function app_private.has_app_access() returns boolean
language sql stable security definer set search_path = '' as $$
  select app_private.has_main_access()
      or exists (select 1 from app_private.linked_devices l
                  where l.id = app_private.my_linked_device() and l.published_at is not null)
$$;

-- As in 20260921120000 and 20261202120000, but a linked device never claims.
create or replace function public.activate_session() returns boolean
language plpgsql security definer set search_path = '' as $$
declare
  sid     uuid := app_private.jwt_session_id();
  created timestamptz;
begin
  if auth.uid() is null or sid is null or not app_private.is_allowed_user() then
    return false;
  end if;
  perform pg_advisory_xact_lock(hashtextextended('session_role:' || auth.uid()::text, 0));
  if app_private.is_linked_session() then
    return false;
  end if;
  select s.created_at into created
    from auth.sessions s
   where s.id = sid and s.user_id = auth.uid();
  if not found then
    return false;
  end if;
  insert into app_private.active_sessions(user_id, session_id, session_created_at)
  values (auth.uid(), sid, created)
  on conflict (user_id) do update
    set session_id = excluded.session_id, session_created_at = excluded.session_created_at
    where app_private.active_sessions.session_id <> excluded.session_id
      and excluded.session_created_at > app_private.active_sessions.session_created_at;
  return exists (select 1 from app_private.active_sessions
                 where user_id = auth.uid() and session_id = sid);
end $$;

-- Two more answers, only for a linked device: 'linked' (approved) and
-- 'link_waiting' (its person has a new main phone, which has not approved it).
create or replace function public.activate_session_status() returns text
language plpgsql security definer set search_path = '' as $$
declare
  sid     uuid := app_private.jwt_session_id();
  created timestamptz;
begin
  if auth.uid() is not null and not app_private.is_allowed_user() then
    return 'not_allowed';
  end if;
  if auth.uid() is null or sid is null then
    return 'replaced';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('session_role:' || auth.uid()::text, 0));
  if app_private.is_linked_session() then
    return case when not app_private.linked_devices_on() then 'replaced'
                when app_private.my_linked_device() is not null then 'linked'
                else 'link_waiting' end;
  end if;
  select s.created_at into created
    from auth.sessions s
   where s.id = sid and s.user_id = auth.uid();
  if not found then
    return 'replaced';
  end if;
  insert into app_private.active_sessions(user_id, session_id, session_created_at)
  values (auth.uid(), sid, created)
  on conflict (user_id) do update
    set session_id = excluded.session_id, session_created_at = excluded.session_created_at
    where app_private.active_sessions.session_id <> excluded.session_id
      and excluded.session_created_at > app_private.active_sessions.session_created_at;
  return case when exists (select 1 from app_private.active_sessions
                 where user_id = auth.uid() and session_id = sid) then 'active' else 'replaced' end;
end $$;

-- Calls that keep one thing per person for the phone: its keys, its push
-- address, its group keys, its backup, its panel key, its model and version. A
-- linked device is refused there; it has its own calls where it needs them.
-- Only the gate changes, so each keeps the body it has.
do $$
declare
  f regprocedure;
  d text;
begin
  foreach f in array array[
    'public.publish_olm_keys(text,text,text,text[],text)',
    'public.claim_olm_keys(uuid)',
    'public.olm_key_status()',
    'public.set_lock_level(smallint)',
    'app_private.group_key_gate(uuid)',
    'public.group_key_roster(uuid)',
    'public.my_group_keys(integer)',
    'public.group_keys_done(jsonb)',
    'public.want_group_keys(text[])',
    'public.group_key_requests()',
    'public.register_device_token(text,text,boolean,boolean)',
    'public.report_device_info(text,text,text,integer,text)',
    'public.deliver_release_notes(integer)',
    'app_private.backup_caller()',
    'app_private.can_use_admin_files()',
    'public.admin_view_state()',
    'public.admin_view_endpoint()',
    'public.admin_view_fetch(bigint)',
    'public.admin_view_send(integer,bigint,bytea,text)',
    'public.admin_view_set_phone_key(bytea)']::regprocedure[] loop
    d := pg_get_functiondef(f);
    if (length(d) - length(replace(d, 'app_private.has_app_access()', ''))) / length('app_private.has_app_access()') <> 1 then
      raise exception 'unexpected gate in %', f;
    end if;
    execute replace(d, 'app_private.has_app_access()', 'app_private.has_main_access()');
  end loop;
end $$;
alter policy admin_view_receive on realtime.messages
  using (extension = 'broadcast' and realtime.topic() = 'admin_view'
         and (select app_private.has_main_access()) and (select app_private.is_owner()));
