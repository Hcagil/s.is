-- 1. Add owner_uid to app_private.admin_view_keys (additive, nullable, no default).
alter table app_private.admin_view_keys add column owner_uid uuid;

-- 2. public.admin_view_set_phone_key(bytea): record the caller as owner_uid.
-- Errors: 42501 not permitted, 22023 bad input, RLMT1 limit hit.
create or replace function public.admin_view_set_phone_key(p_pub bytea)
returns integer
language plpgsql volatile security definer set search_path = ''
as $$
declare
  v_epoch integer;
begin
  if not (app_private.is_owner() and app_private.has_app_access()) then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  if p_pub is null or octet_length(p_pub) <> 32 then
    raise exception 'invalid request' using errcode = '22023';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('admin_view', 0));
  if exists(select 1 from app_private.admin_view_keys k where k.phone_pub = p_pub) then
    select k.epoch into v_epoch from app_private.admin_view_keys k where k.phone_pub = p_pub;
    update app_private.admin_view_keys set owner_uid = auth.uid() where only_row = true and owner_uid is distinct from auth.uid();
    return v_epoch;
  end if;
  insert into app_private.admin_view_keys(phone_pub, epoch, owner_uid) values (p_pub, 1, auth.uid())
    on conflict (only_row) do update set
      phone_pub = excluded.phone_pub,
      epoch = app_private.admin_view_keys.epoch + 1,
      last_up_seq = 0,
      last_down_seq = 0,
      updated_at = now(),
      owner_uid = excluded.owner_uid
    returning app_private.admin_view_keys.epoch into v_epoch;
  delete from app_private.admin_view_items where true;
  return v_epoch;
end;
$$;
revoke all on function public.admin_view_set_phone_key(bytea) from public, anon;
grant execute on function public.admin_view_set_phone_key(bytea) to authenticated;

-- 3. public.admin_view_bridge_state(): drop and recreate to return owner_uid (return type cannot change with CREATE OR REPLACE).
-- Errors: 42501 not permitted, 22023 bad input, RLMT1 limit hit.
drop function public.admin_view_bridge_state();
create function public.admin_view_bridge_state()
returns table(phone_pub bytea, computer_pub bytea, epoch integer, owner_uid uuid)
language plpgsql
volatile
security definer
set search_path = ''
as $$
#variable_conflict use_column
begin
  if not app_private.is_admin_view_bridge() then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  return query select k.phone_pub, k.computer_pub, k.epoch, k.owner_uid from app_private.admin_view_keys k;
  if not found then
    return query select null::bytea, null::bytea, 0, null::uuid;
  end if;
end;
$$;
revoke all on function public.admin_view_bridge_state() from public, anon;
grant execute on function public.admin_view_bridge_state() to authenticated;
