-- The computer's sign of life: the bridge stamps one row with the server's clock, the linked phone reads only its age.

create table app_private.admin_view_alive (
  only_row boolean primary key default true check (only_row),
  seen_at timestamptz not null
);
revoke all on app_private.admin_view_alive from public, anon, authenticated;
alter table app_private.admin_view_alive enable row level security;

-- Called by the computer at the end of a good round, about every 20 seconds. Errors: 42501 not permitted.
create function public.admin_view_bridge_alive()
returns void
language plpgsql volatile security definer set search_path = ''
as $$
begin
  if not app_private.is_admin_view_bridge() then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  insert into app_private.admin_view_alive(seen_at) values (now()) on conflict (only_row) do update set seen_at = excluded.seen_at;
end;
$$;
revoke all on function public.admin_view_bridge_alive() from public, anon;
grant execute on function public.admin_view_bridge_alive() to authenticated;

-- As before, plus computer_age_s: seconds since the last stamp by the server's clock; null = never stamped, or not the account that linked the phone.
drop function public.admin_view_state();
create function public.admin_view_state()
returns table(phone_pub bytea, computer_pub bytea, epoch integer, computer_age_s integer)
language plpgsql volatile security definer set search_path = ''
as $$
#variable_conflict use_column
begin
  if not (app_private.is_owner() and app_private.has_app_access()) then
    return;
  end if;
  return query select k.phone_pub, k.computer_pub, k.epoch, (select greatest(0, floor(extract(epoch from now() - a.seen_at)))::integer from app_private.admin_view_alive a where k.owner_uid = auth.uid()) from app_private.admin_view_keys k;
  if not found then
    return query select null::bytea, null::bytea, 0, null::integer;
  end if;
end;
$$;
revoke all on function public.admin_view_state() from public, anon;
grant execute on function public.admin_view_state() to authenticated;
