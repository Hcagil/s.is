-- Who may be given a panel right (error PNLG1), and the hourly job that ends one.
begin;
select plan(14);

create function u(x text) returns uuid language sql immutable as $$ select ('00000000-0000-0000-0000-000000000' || x)::uuid $$;
create function grant_right(x text, r text) returns text language plpgsql as $$
begin
  insert into app_private.person_rights(user_id, right_name) values (u(x), r);
  return 'stored';
exception when others then return sqlstate || ' ' || sqlerrm; end $$;
create function rights(x text) returns bigint language sql as $$ select count(*) from app_private.person_rights where user_id = u(x) $$;
-- f11 invited and confirmed, f12 confirmed but not invited, f13 invited but never signed in (e-mail not confirmed), f14 neither
insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data)
  select u(x), x || '@mail.test', case when x in ('f11','f12') then now() end, '{}'::jsonb from unnest(array['f11','f12','f13','f14']) x;
insert into app_private.allowlist(email) values ('f11@mail.test'), ('f13@mail.test');

-- 1. Grant panel right to an invited and confirmed user
select is(
  grant_right('f11','panel'),
  'stored',
  'f11 is invited and confirmed, so panel right is stored'
);

-- 2. Verify that f11 now has one right
select is(
  rights('f11'),
  1::bigint,
  'f11 has exactly one right after grant'
);

-- 3. Attempt to grant panel right to a non‑invited but confirmed user
select is(
  grant_right('f12','panel'),
  'PNLG1 panel right refused: only an invited person with a confirmed e-mail may get it, and this account is not invited: invite its e-mail address first',
  'f12 is not invited, so panel right is refused'
);

-- 4. Verify that f12 has no rights
select is(
  rights('f12'),
  0::bigint,
  'f12 has no rights after failed grant'
);

-- 5. Attempt to grant panel right to an invited but unconfirmed user
select is(
  grant_right('f13','panel'),
  'PNLG1 panel right refused: only an invited person with a confirmed e-mail may get it, and this e-mail is not confirmed: wait for the first sign-in',
  'f13 is invited but email not confirmed, so panel right is refused'
);

-- 6. Verify that f13 has no rights
select is(
  rights('f13'),
  0::bigint,
  'f13 has no rights after failed grant'
);

-- 7. Grant panel right to a user with no invitation or confirmation
select ok(
  grant_right('f14','panel') like 'PNLG1 %',
  'f14 is not invited and not confirmed, so error PNLG1 is returned'
);

-- 8. Verify that f14 has no rights
select is(
  rights('f14'),
  0::bigint,
  'f14 has no rights after failed grant'
);

-- 9. Grant a different right to f12, which should succeed
select is(
  grant_right('f12','reports'),
  'stored',
  'granting reports right to f12 succeeds, panel check is not applied'
);

-- 10. Confirm f13 email and grant panel right again
update auth.users set email_confirmed_at = now() where id = u('f13');
select is(
  grant_right('f13','panel'),
  'stored',
  'after email confirmation, f13 can receive panel right'
);

-- 11. Check that the hourly sweep job exists with correct schedule
select is(
  (
    select array_agg(concat_ws('|', jobname, schedule, command, username, database, active))
    from cron.job
    where command like '%end_uninvited_panels%'
  ),
  array['panel-right-sweep|13 * * * *|call app_private.end_uninvited_panels()|postgres|' || current_database() || '|t'],
  'the hourly job exists once, minute 13, as postgres'
);

-- 12. Verify only one sweep job is present
select is(
  (select count(*) from cron.job where jobname = 'panel-right-sweep'),
  1::bigint,
  'only one panel-right-sweep job is scheduled'
);

-- 13. Ensure no app role can execute the sweep
select is(
  (
    select string_agg(r, ',')
    from unnest(array['anon','authenticated','service_role','authenticator']) r
    where has_function_privilege(r, 'app_private.end_uninvited_panels()', 'execute')
  ),
  null,
  'no app role may run the sweep'
);

-- 14. Attempt to run the sweep as a signed‑in user
set local role authenticated;
select throws_ok(
  'call app_private.end_uninvited_panels()',
  '42501',
  null,
  'a signed‑in user cannot run the sweep'
);
reset role;

select * from finish();
rollback;
