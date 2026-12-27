begin;
select plan(3);

-- Helper functions
create function u(x text) returns uuid language sql immutable as $$ select ('00000000-0000-0000-0000-000000000' || x)::uuid $$;
insert into auth.users (id,email,email_confirmed_at,raw_user_meta_data)
  select u(x), x||'@sis.test', now(), '{}' from unnest(array['d31','d32','d33']) x;
insert into app_private.allowlist(email) select x||'@sis.test' from unnest(array['d31','d32','d33']) x;
insert into auth.sessions(id,user_id,created_at,updated_at)
  select ('a1000000-0000-0000-0000-000000000'||x)::uuid, u(x), now(), now() from unnest(array['d31','d32','d33']) x;
create function as_x(x text) returns void language plpgsql as $$ begin
  perform set_config('request.jwt.claims',
    json_build_object('sub',u(x),'role','authenticated','email',x||'@sis.test','session_id','a1000000-0000-0000-0000-000000000'||x)::text, true);
  execute 'set local role authenticated';
end $$;
grant execute on function u(text), as_x(text) to authenticated;
select as_x('d31'); select public.activate_session(); reset role;
select as_x('d32'); select public.activate_session(); reset role;
select as_x('d33'); select public.activate_session(); reset role;
-- activate_session is assumed to exist in the test environment

-- PART 1: backup functions
-- A panel computer account is refused by two locks (is_bot and has_app_access).
-- This tests the result: it goes red only when both are gone. is_bot alone is
-- covered by panel_computer_group_cleanup_test.sql.

-- Count backup functions
select cmp_ok((select count(*)::int from pg_proc p
               where p.pronamespace='public'::regnamespace
                 and p.proname like 'backup\_%'), '>=', 7,
              'There are at least 7 backup functions');

-- calls_refused function
create or replace function pg_temp.calls_refused() returns text language plpgsql as $$
declare
  rec record;
  arglist text;
  err text := '';
begin
  for rec in
    select proname, proargtypes
    from pg_proc
    where pronamespace='public'::regnamespace
      and proname like 'backup\_%'
    order by proname
  loop
    select coalesce(string_agg('null::' || format_type(t.typ, null), ', ' order by t.n), '')
      into arglist
      from unnest(rec.proargtypes::oid[]) with ordinality t(typ, n);
    begin
      execute format('select * from public.%I(%s)', rec.proname, arglist);
    exception
      when others then
        if sqlstate = '42501' then
          err := err || rec.proname || ',';
        end if;
    end;
  end loop;
  return rtrim(err, ',');
end;
$$;
grant execute on function pg_temp.calls_refused() to authenticated;

create or replace function pg_temp.all_names() returns text language sql as $$
  select string_agg(proname, ',' order by proname)
  from pg_proc
  where pronamespace='public'::regnamespace
    and proname like 'backup\_%';
$$;
grant execute on function pg_temp.all_names() to authenticated;

-- Test ordinary account
select as_x('d32');
select is(pg_temp.calls_refused(), '', 'an ordinary account is refused by no backup function');
reset role;

-- Make d32 a panel computer account
insert into app_private.panel_people(bridge_uid,person_uid)
  values (u('d32'), u('d31'));

-- Test panel computer account
select as_x('d32');
select is(pg_temp.calls_refused(), pg_temp.all_names(),
          'the panel computer account is refused by every backup function');
reset role;

select * from finish();
rollback;
