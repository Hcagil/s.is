-- the hourly sweep: the invite list now decides. A procedure with a commit per person, so only one person's locks are
-- held at a time (commit forbids security definer and a set clause, hence the full names). Any error on one person skips
-- only that person until the next run; a cancelled run or a lost connection still stops it (others does not catch those).
create or replace procedure app_private.end_uninvited_panels()
language plpgsql
as $$
declare
  v_id uuid;
begin
  for v_id in select r.user_id from app_private.person_rights r where r.right_name = 'panel' and not app_private.is_allowed(r.user_id)
  loop
    begin
      perform pg_catalog.set_config('lock_timeout', '5s', true);
      delete from app_private.person_rights r where r.user_id = v_id and r.right_name = 'panel' and not app_private.is_allowed(r.user_id);
    exception when others then
      raise warning 'panel right sweep: one person left for the next run (%)', sqlstate;
    end;
    commit;
  end loop;
end;
$$;
revoke all on procedure app_private.end_uninvited_panels() from public, anon, authenticated;

-- its own job, apart from the cleanup job, so their locks stay apart
select cron.schedule('panel-right-sweep', '13 * * * *', 'call app_private.end_uninvited_panels()');

-- an e-mail change or an invite removal must never fail because of this: on a lock problem the sweep does it later
create or replace function app_private.panel_uninvited() returns trigger
language plpgsql security definer set search_path = '' set lock_timeout = '5s' as $$
begin
  if tg_op = 'UPDATE' then
    if new.email = old.email then
      return null;
    end if;
  end if;
  begin
    delete from app_private.person_rights r
     where r.right_name = 'panel' and not app_private.is_allowed(r.user_id);
  exception when lock_not_available or deadlock_detected then
    raise warning 'panel right left for the hourly sweep (%)', sqlstate;
  end;
  return null;
end $$;
revoke all on function app_private.panel_uninvited() from public, anon, authenticated;

-- a panel right only for an invited account with a confirmed e-mail, else an error and nothing stored; a grant and an e-mail change of one account wait for each other
-- the invite row is locked too, so a removal that crosses the grant either comes first (error) or waits and then ends the right
create or replace function app_private.panel_grant_check() returns trigger
language plpgsql security definer set search_path = '' set lock_timeout = '5s' as $$
declare v_email text; v_confirmed timestamptz;
begin
  -- waits for an e-mail change of this account that is running, then reads the new address
  select u.email, u.email_confirmed_at into v_email, v_confirmed from auth.users u where u.id = new.user_id for share;
  perform 1 from app_private.allowlist a where a.email = lower(btrim(v_email)) for share;
  if not found then
    raise exception 'panel right refused: only an invited person with a confirmed e-mail may get it, and this account is not invited: invite its e-mail address first' using errcode = 'PNLG1';
  end if;
  if v_confirmed is null then
    raise exception 'panel right refused: only an invited person with a confirmed e-mail may get it, and this e-mail is not confirmed: wait for the first sign-in' using errcode = 'PNLG1';
  end if;
  return new;
end $$;
revoke all on function app_private.panel_grant_check() from public, anon, authenticated;
create trigger panel_grant_check before insert on app_private.person_rights for each row when (new.right_name = 'panel') execute function app_private.panel_grant_check();
