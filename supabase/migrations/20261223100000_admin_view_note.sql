-- admin view notes: one sealed 1073-byte block per push, claimed once by the push function; tables are private (RLS on, no grants).
-- 1: kinds of admin note, each with its own time-to-live
create table app_private.admin_note_kinds(kind text primary key check (kind ~ '^[a-z][a-z_]{0,23}$'), ttl_seconds integer not null check (ttl_seconds between 60 and 86400));
-- 1: seed the first kind
insert into app_private.admin_note_kinds (kind, ttl_seconds) values ('status', 21600);
-- 1: keep the table private from API roles
revoke all on app_private.admin_note_kinds from public, anon, authenticated;
-- 1: enable RLS with no policies
alter table app_private.admin_note_kinds enable row level security;
-- 2: sealed note blocks, one per push
create table app_private.admin_view_notes(id bigint generated always as identity primary key, epoch integer not null, n bigint not null check (n > 0), kind text not null references app_private.admin_note_kinds(kind), body bytea not null check (octet_length(body) = 1073), created_at timestamptz not null default now());
-- 2: index for lookups by creation time
create index admin_view_notes_created_idx on app_private.admin_view_notes(created_at);
-- 2: keep the table private from API roles
revoke all on app_private.admin_view_notes from public, anon, authenticated;
-- 2: enable RLS with no policies
alter table app_private.admin_view_notes enable row level security;
-- 3: per-key note epoch and last claimed note sequence
alter table app_private.admin_view_keys add column note_epoch integer not null default 0, add column last_note_seq bigint not null default 0;
-- 4: drop the old kind check so it can be replaced
alter table app_private.admin_view_calls drop constraint admin_view_calls_kind_check;
-- 4: add the new check including 'bridge_note'
alter table app_private.admin_view_calls add constraint admin_view_calls_kind_check check (kind in ('owner_send','bridge_put','owner_read','bridge_note'));

-- Errors: 42501 not permitted, 22023 bad input, RLMT1 limit hit.
create or replace function public.admin_view_bridge_notify(p_kind text, p_epoch integer, p_n bigint, p_body bytea)
returns bigint
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_me uuid := auth.uid();
  v_n integer;
  v_id bigint;
  v_last bigint;
  v_keys_row app_private.admin_view_keys%rowtype;
begin
  if not app_private.is_admin_view_bridge() then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  if p_kind is null or not exists (select 1 from app_private.admin_note_kinds k where k.kind = p_kind) or p_body is null or octet_length(p_body) <> 1073 or p_n is null or p_n <= 0 or p_epoch is null then
    raise exception 'invalid request' using errcode = '22023';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('admin_view', 0));
  delete from app_private.admin_view_calls c where c.user_id = v_me and c.kind = 'bridge_note' and c.called_at < now() - interval '1 hour';
  insert into app_private.admin_view_calls(user_id, kind) values (v_me, 'bridge_note');
  select count(*) into v_n from app_private.admin_view_calls c where c.user_id = v_me and c.kind = 'bridge_note' and c.called_at >= now() - interval '1 hour';
  if v_n > 12 then
    raise exception 'too many requests' using errcode = 'RLMT1';
  end if;
  select * into v_keys_row from app_private.admin_view_keys where only_row = true;
  if v_keys_row.phone_pub is null or v_keys_row.computer_pub is null or v_keys_row.owner_uid is null or v_keys_row.epoch <> p_epoch then
    raise exception 'invalid request' using errcode = '22023';
  end if;
  v_last := case when v_keys_row.note_epoch <> v_keys_row.epoch then 0 else v_keys_row.last_note_seq end;
  if p_n <= v_last or p_n > v_last + 1000000 then
    raise exception 'invalid request' using errcode = '22023';
  end if;
  update app_private.admin_view_keys set note_epoch = p_epoch, last_note_seq = p_n where only_row = true;
  insert into app_private.admin_view_notes(epoch, n, kind, body) values (p_epoch, p_n, p_kind, p_body) returning id into v_id;
  return v_id;
end;
$$;
revoke all on function public.admin_view_bridge_notify(text, integer, bigint, bytea) from public, anon;
grant execute on function public.admin_view_bridge_notify(text, integer, bigint, bytea) to authenticated;

create or replace function app_private.admin_note_dispatch() returns trigger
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
      body := jsonb_build_object('admin_note', jsonb_build_object('id', new.id)),
      headers := '{"content-type": "application/json"}'::jsonb,
      timeout_milliseconds := 5000);
  end if;
  return null;
exception when others then
  raise warning 'admin_note_dispatch failed';
  return null;
end $$;
revoke all on function app_private.admin_note_dispatch() from public, anon, authenticated;

create trigger admin_note_dispatch after insert on app_private.admin_view_notes for each row execute function app_private.admin_note_dispatch();

create or replace function app_private.cleanup_admin_view() returns integer
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_n integer;
begin
  delete from app_private.admin_view_items where created_at < now() - interval '7 days';
  get diagnostics v_n = row_count;
  delete from app_private.admin_view_calls where called_at < now() - interval '1 hour';
  delete from app_private.admin_view_notes where created_at < now() - interval '1 hour';
  return v_n;
end;
$$;
revoke all on function app_private.cleanup_admin_view() from public, anon, authenticated;

-- Claim-once: only the push function (service role) may call it; 0 rows when the note is gone, older than 2 minutes, or the owner has no live device.
create function public.admin_note_targets(p_note_id bigint)
returns table(user_id uuid, token text, platform text, epoch integer, n bigint, ct text, ttl_seconds integer)
language plpgsql
volatile
security definer
set search_path = ''
as $$
#variable_conflict use_column
begin
  return query
  with claimed as (
    delete from app_private.admin_view_notes nt
     where nt.id = p_note_id
       and nt.created_at > now() - interval '2 minutes'
    returning nt.id, nt.epoch, nt.n, nt.kind, nt.body
  )
  select d.user_id, d.token, d.platform, c.epoch, c.n,
         translate(encode(c.body, 'base64'), E'\n', ''), nk.ttl_seconds
    from claimed c
    join app_private.admin_note_kinds nk on nk.kind = c.kind
    join app_private.admin_view_keys k on k.only_row = true and k.epoch = c.epoch
    join app_private.owners ow on ow.user_id = k.owner_uid
    join app_private.device_tokens d on d.user_id = k.owner_uid
    join app_private.active_sessions s on s.user_id = d.user_id and s.session_id = d.session_id
    join auth.sessions x on x.id = s.session_id and x.user_id = s.user_id
    left join public.notification_settings ns on ns.user_id = d.user_id
   where app_private.is_allowed(k.owner_uid)
     and not exists (select 1 from app_private.admin_view_bridge b where b.user_id = k.owner_uid)
     and coalesce(ns.enabled, true);
end;
$$;
revoke all on function public.admin_note_targets(bigint) from public, anon, authenticated;
grant execute on function public.admin_note_targets(bigint) to service_role;
