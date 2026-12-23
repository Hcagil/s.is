-- Add nullable endpoint columns to admin_view_keys
alter table app_private.admin_view_keys add column endpoint bytea check (endpoint is null or octet_length(endpoint) = 1073), add column endpoint_epoch integer, add column endpoint_seq bigint;

-- Set the endpoint via bridge (null body clears it)
create or replace function public.admin_view_bridge_set_endpoint(p_epoch integer, p_seq bigint, p_body bytea)
returns void
language plpgsql volatile security definer set search_path = ''
as $$
begin
  if not app_private.is_admin_view_bridge() then
    raise exception 'not permitted' using errcode = '42501';
  end if;
  if p_epoch is null or (p_body is not null and (octet_length(p_body) <> 1073 or p_seq is null or p_seq <= 0)) then
    raise exception 'invalid request' using errcode = '22023';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('admin_view', 0));
  if p_body is null then
    update app_private.admin_view_keys set endpoint = null, endpoint_epoch = null, endpoint_seq = null, updated_at = now() where only_row = true;
    return;
  end if;
  if not exists (select 1 from app_private.admin_view_keys k where k.only_row = true and k.phone_pub is not null and k.computer_pub is not null and k.epoch = p_epoch) then
    raise exception 'invalid request' using errcode = '22023';
  end if;
  if exists (select 1 from app_private.admin_view_keys k where k.only_row = true and k.endpoint_epoch = p_epoch and k.endpoint_seq is not null and p_seq <= k.endpoint_seq) then
    raise exception 'invalid request' using errcode = '22023';
  end if;
  update app_private.admin_view_keys set endpoint = p_body, endpoint_epoch = p_epoch, endpoint_seq = p_seq, updated_at = now() where only_row = true;
end;
$$;
revoke all on function public.admin_view_bridge_set_endpoint(integer, bigint, bytea) from public, anon;
grant execute on function public.admin_view_bridge_set_endpoint(integer, bigint, bytea) to authenticated;

-- Read the endpoint (owner only; empty when none or from an older epoch)
create or replace function public.admin_view_endpoint()
returns table(epoch integer, seq bigint, body bytea)
language plpgsql volatile security definer set search_path = ''
as $$
#variable_conflict use_column
begin
  if not (app_private.is_owner() and app_private.has_app_access()) then
    return;
  end if;
  return query select k.endpoint_epoch, k.endpoint_seq, k.endpoint from app_private.admin_view_keys k where k.endpoint is not null and k.endpoint_epoch = k.epoch;
end;
$$;
revoke all on function public.admin_view_endpoint() from public, anon;
grant execute on function public.admin_view_endpoint() to authenticated;
