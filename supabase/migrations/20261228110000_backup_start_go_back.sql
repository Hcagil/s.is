-- backup_start: a key of an own open older version makes that version current again (a person changing back and forth between two phones).
create or replace function public.backup_start(p_key_id text, p_seen bigint default null)
returns bigint language plpgsql security definer set search_path = '' as $$
declare
  me uuid; k bytea; cur app_private.backup_versions%rowtype; created integer; live integer; new_version bigint; old_v app_private.backup_versions%rowtype;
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
  if cur.version is distinct from p_seen then raise exception 'backup version changed' using errcode = 'BKUP1'; end if;
  -- an own key used before: an open version becomes current again (not counted as new); a closing one stays refused
  select * into old_v from app_private.backup_versions v where v.user_id = me and v.key_id = k;
  if found then
    if old_v.erase_at is not null then raise exception 'backup version changed' using errcode = 'BKUP1'; end if;
    update app_private.backup_versions set is_current = false where user_id = me and is_current = true;
    update app_private.backup_versions set is_current = true where user_id = me and version = old_v.version;
    return old_v.version;
  end if;
  select count(*) filter (where v.erase_at is null or v.erase_at > now()), count(*) filter (where v.created_at > now() - interval '24 hours') into live, created from app_private.backup_versions v where v.user_id = me;
  if live >= 5 or created >= 3 then raise exception 'too many backup versions' using errcode = 'RLMT1'; end if;
  update app_private.backup_versions set is_current = false where user_id = me and is_current = true;
  insert into app_private.backup_versions (user_id, key_id) values (me, k) returning version into new_version;
  return new_version;
end; $$;
revoke all on function public.backup_start(text, bigint) from public, anon;
grant execute on function public.backup_start(text, bigint) to authenticated;
