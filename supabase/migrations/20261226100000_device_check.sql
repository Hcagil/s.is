-- Temporary: removed together with the device check page. Rows are added by hand on the server.
create table app_private.device_check_users (
  user_id uuid primary key references auth.users(id) on delete cascade,
  created_at timestamptz not null default now()
);
revoke all on app_private.device_check_users from public, anon, authenticated;
alter table app_private.device_check_users enable row level security;

create function public.device_check_allowed()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(
    app_private.has_app_access()
    and (
      app_private.is_owner()
      or exists (
        select 1
        from app_private.device_check_users as u
        where u.user_id = (select auth.uid())
      )
    ),
    false
  );
$$;
revoke all on function public.device_check_allowed() from public, anon;
grant execute on function public.device_check_allowed() to authenticated;
