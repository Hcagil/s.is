-- admin-files: private bucket for encrypted admin view files, owner and bridge only.
-- Size limit 25 MiB (26220800 bytes); files are never overwritten.
-- A 7-day sweep queues old files for removal.

insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('admin-files', 'admin-files', false, 26220800, array['application/octet-stream'])
on conflict (id) do nothing;

create function app_private.admin_files_upload_ok(object_name text, mime text) returns boolean
language plpgsql volatile security definer set search_path = '' as $$
declare uid uuid := auth.uid(); n10 int; nlive int;
begin
  if uid is null or mime is distinct from 'application/octet-stream'
     or object_name !~ '^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}/[0-9a-f]{32}$'
     or split_part(object_name, '/', 1) <> uid::text then return false; end if;
  perform pg_advisory_xact_lock(hashtextextended('admin_files_upload:' || uid::text, 0));
  select count(*) filter (where o.created_at >= now() - interval '10 minutes'), count(*) into n10, nlive from storage.objects o where o.bucket_id = 'admin-files' and o.owner_id = uid::text;
  return n10 < 10 and nlive < 20;
end $$;
revoke all on function app_private.admin_files_upload_ok(text, text) from public, anon;
grant execute on function app_private.admin_files_upload_ok(text, text) to authenticated;

-- one definer check: the bridge's own helper is not callable by authenticated, so policies call this wrapper
create function app_private.can_use_admin_files() returns boolean
language sql stable security definer set search_path = '' as $$
  select (app_private.has_app_access() and app_private.is_owner()) or app_private.is_admin_view_bridge()
$$;
revoke all on function app_private.can_use_admin_files() from public, anon;
grant execute on function app_private.can_use_admin_files() to authenticated;

create policy admin_files_insert on storage.objects for insert to authenticated
  with check (bucket_id = 'admin-files' and (select app_private.can_use_admin_files()) and owner_id = (select auth.uid())::text and app_private.admin_files_upload_ok(name, metadata->>'mimetype'));

create policy admin_files_select on storage.objects for select to authenticated
  using (bucket_id = 'admin-files' and (select app_private.can_use_admin_files()));

create policy admin_files_delete on storage.objects for delete to authenticated
  using (bucket_id = 'admin-files' and (select app_private.can_use_admin_files()));

create function app_private.queue_admin_files_expired(batch int default 500) returns int language plpgsql security definer set search_path = '' as $$
declare n int;
begin
  with o as (
    select ob.name from storage.objects ob
    where ob.bucket_id = 'admin-files'
      and ob.created_at < now() - interval '7 days'
      and not exists (select 1 from app_private.storage_removal_queue q where q.bucket = 'admin-files' and q.path = ob.name)
    order by ob.created_at
    limit least(greatest(batch, 1), 1000)
  ), ins as (
    insert into app_private.storage_removal_queue(bucket, path) select 'admin-files', o.name from o
    on conflict (bucket, path) do nothing returning 1
  ) select count(*) into n from ins;
  return n; end
$$;
revoke all on function app_private.queue_admin_files_expired(int) from public, anon, authenticated;
select cron.schedule('admin-files-cleanup', '17 * * * *', 'select app_private.queue_admin_files_expired()');

-- admin-files rows need no live-use check (only the 7-day job queues them).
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
  ids := array(select q.id from app_private.storage_removal_queue q where q.bucket in ('attachments', 'link-previews', 'avatars', 'admin-files') order by q.attempts, q.id limit greatest(least(batch, 200), 1) for update skip locked);
  update app_private.storage_removal_queue q set attempts = q.attempts + 1 where q.id = any(ids);
  return query select q.id, q.bucket, q.path from app_private.storage_removal_queue q where q.id = any(ids) order by q.id;
end;
$$;
revoke all on function public.sweeper_claim(int) from public, anon, authenticated;
grant execute on function public.sweeper_claim(int) to service_role;
