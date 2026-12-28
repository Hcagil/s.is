-- The hourly sweep of two holders against the hourly cleanup: each is stopped at every table while the other starts.
begin; select * from no_plan(); create extension if not exists dblink with schema extensions;
create function cs() returns text language sql as $$
  select format('host=%s port=%s dbname=%s user=postgres password=postgres',
                host(inet_server_addr()), inet_server_port(), current_database()) $$;
create function rx(c text, q text) returns void language sql as $$ select extensions.dblink_exec(c, q) $$;
select extensions.dblink_connect(c, cs()) from unnest(array['f','a','s','b']) c;
create function u(x text) returns uuid language sql immutable as $$ select ('00000000-0000-0000-0000-000000000' || x)::uuid $$;
-- the real job must not run in the middle of a case
select rx('f', $q$do $d$ begin perform cron.alter_job((select jobid from cron.job where jobname = 'panel-right-sweep'), active := false); end $d$$q$);

create function as_sql(x text) returns text language sql as $f$
  select format('select set_config(''request.jwt.claims'', %L, true); set local role authenticated;',
    json_build_object('sub', u(x), 'role', 'authenticated', 'email', x || '@mail.test', 'session_id', 'a1000000-0000-0000-0000-000000000' || x)::text) $f$;
-- one call as person x on connection c, committed
create function act(c text, x text, call text) returns void language plpgsql as $f$
begin
  perform rx(c, 'begin'); perform rx(c, as_sql(x));
  perform rx(c, format('do $d$ begin perform %s; end $d$', call));
  perform rx(c, 'commit');
end $f$;
-- the same call, only its outcome
create function try_as(x text, call text) returns text language plpgsql as $f$
begin
  perform act('f', x, call); return 'ok';
exception when others then
  perform extensions.dblink_exec('f', 'rollback', false); return 'err:' || sqlstate;
end $f$;
create function wipe() returns void language plpgsql as $f$
begin
  -- triggers off for the owner row: they would create staff conversations that stay behind for the other tests
  perform rx('f', $q$set session_replication_role = replica; delete from app_private.owners where user_id::text like '00000000-0000-0000-0000-000000000e%'; set session_replication_role = origin$q$);
  perform rx('f', $q$delete from app_private.admin_view_bridge where user_id::text like '00000000-0000-0000-0000-000000000e%'$q$);
  perform rx('f', $q$delete from auth.users where id::text like '00000000-0000-0000-0000-000000000e%'$q$);
  perform rx('f', $q$delete from app_private.allowlist where email ~ '^e[0-9]{2}@mail[.]test$'$q$);
  perform rx('f', $q$set storage.allow_delete_query = 'true'$q$);
  perform rx('f', $q$delete from storage.objects where name like '00000000-0000-0000-0000-000000000e%'$q$);
  perform rx('f', $q$delete from app_private.storage_removal_queue where path like '00000000-0000-0000-0000-000000000e%'$q$);
end $f$;
create function setup() returns void language plpgsql as $body$
declare
    p text;
begin
    perform wipe();

    perform rx('f', $q$insert into auth.users(id, email, email_confirmed_at, raw_user_meta_data)
    select ('00000000-0000-0000-0000-000000000' || x)::uuid,
           x || '@mail.test',
           now(),
           '{}'::jsonb
    from unnest(array['e01','e02','e11','e12','e21','e22','e31','e32','e41']) as x$q$);

    perform rx('f', $q$insert into app_private.allowlist(email)
    select x || '@mail.test'
    from unnest(array['e01','e11','e12','e21','e22','e31','e32']) as x$q$);

    perform rx('f', $q$insert into auth.sessions(id, user_id, created_at, updated_at)
    select ('a1000000-0000-0000-0000-000000000' || x)::uuid,
           ('00000000-0000-0000-0000-000000000' || x)::uuid,
           now(),
           now()
    from unnest(array['e11','e12','e21','e22','e31','e32']) as x$q$);

    perform rx('f', $q$set session_replication_role = replica; insert into app_private.owners(user_id)
    values (('00000000-0000-0000-0000-000000000' || 'e01')::uuid); set session_replication_role = origin$q$);

    perform rx('f', $q$insert into app_private.admin_view_bridge(user_id)
    values (('00000000-0000-0000-0000-000000000' || 'e02')::uuid)$q$);

    perform rx('f', $q$insert into app_private.panel_people(bridge_uid, person_uid)
    values
        (('00000000-0000-0000-0000-000000000' || 'e12')::uuid, ('00000000-0000-0000-0000-000000000' || 'e11')::uuid),
        (('00000000-0000-0000-0000-000000000' || 'e22')::uuid, ('00000000-0000-0000-0000-000000000' || 'e21')::uuid),
        (('00000000-0000-0000-0000-000000000' || 'e32')::uuid, ('00000000-0000-0000-0000-000000000' || 'e31')::uuid)$q$);

    perform rx('f', $q$insert into app_private.person_rights(user_id, right_name)
    values
        (('00000000-0000-0000-0000-000000000' || 'e01')::uuid, 'panel'),
        (('00000000-0000-0000-0000-000000000' || 'e11')::uuid, 'panel'),
        (('00000000-0000-0000-0000-000000000' || 'e21')::uuid, 'panel'),
        (('00000000-0000-0000-0000-000000000' || 'e31')::uuid, 'panel'),
        (('00000000-0000-0000-0000-000000000' || 'e41')::uuid, 'reports')$q$);

    foreach p in array array['e1','e2','e3'] loop
        perform act('f', p || '1', 'public.activate_session()');
        perform act('f', p || '2', 'public.activate_session()');
        perform act('f', p || '1', $q$public.panel_set_phone_key(decode(repeat('11', 32), 'hex'))$q$);
        perform act('f', p || '2', $q$public.panel_bridge_set_key(decode(repeat('cc', 32), 'hex'))$q$);
        perform act('f', p || '1', $q$public.panel_send((select epoch from public.panel_state()), 1, decode(repeat('ab', 1073), 'hex'), 'send')$q$);
        perform act('f', p || '2', $q$public.panel_bridge_put((select epoch from public.panel_bridge_state()), 1, decode(repeat('ab', 1073), 'hex'))$q$);
    end loop;

    perform rx('f', $q$
        insert into storage.objects(bucket_id, name, owner_id, metadata)
        select b,
               '00000000-0000-0000-0000-000000000' || x || '/one',
               '00000000-0000-0000-0000-000000000' || x,
               '{"size":3}'::jsonb
        from unnest(array['panel-files','panel-pictures']) as b,
             unnest(array['e11','e21','e31']) as x
    $q$);
end;
$body$;
-- the invite disappears without its triggers: what two events at the same moment leave behind
create function uninvite(x text) returns void language sql as $f$
  select rx('f', format('set session_replication_role = replica; delete from app_private.allowlist where email = %L; set session_replication_role = origin', x || '@mail.test')) $f$;
create function has_right(x text) returns bigint language sql as $f$
  select count(*) from app_private.person_rights where user_id = u(x) and right_name = 'panel' $f$;
create function st(x text) returns text language sql as $f$
  select format('right=%s keys=%s items=%s queued=%s', has_right(x),
    (select coalesce(sum((phone_pub is not null)::int + (computer_pub is not null)::int), 0) from app_private.panel_keys where person_uid = u(x)),
    (select count(*) from app_private.panel_items where person_uid = u(x)),
    (select count(*) from app_private.storage_removal_queue where path like u(x)::text || '/%')) $f$;
-- Harness: statement triggers that can hold a connection at a gate
select rx('f', 'create schema qa_race');
select rx('f', $q$create function qa_race.gate() returns trigger language plpgsql as $f$
begin
  if current_setting('qa.stop', true) = TG_TABLE_NAME||':'||TG_WHEN then
    perform pg_advisory_xact_lock_shared(4242);
  end if;
  return null;
end $f$$q$);
-- Row gate: holds a connection before its second queued row
select rx('f', $q$create function qa_race.row_gate() returns trigger language plpgsql as $f$
begin
  if current_setting('qa.row', true) = 'on' then
    if coalesce(nullif(current_setting('qa.n', true),''),'0')::int = 1 then
      perform pg_advisory_xact_lock_shared(4242);
    end if;
    perform set_config('qa.n', (coalesce(nullif(current_setting('qa.n', true),''),'0')::int+1)::text, true);
  end if;
  return new;
end $f$$q$);
select rx('f', $q$create function qa_race.try(q text) returns text language plpgsql security invoker as $f$
begin
  execute q;
  return 'ok';
exception when others then
  return sqlstate||' '||sqlerrm;
end $f$$q$);
select rx('f', 'grant usage on schema qa_race to authenticated');
select rx('f', 'grant execute on all functions in schema qa_race to authenticated');
select rx('f', $q$do $d$
declare t text;
begin
  foreach t in array array['panel_items','panel_calls','panel_notes','panel_keys','storage_removal_queue','person_rights'] loop
    execute format('create trigger qa_b before insert or update or delete on app_private.%I for each statement execute function qa_race.gate()', t);
    execute format('create trigger qa_a after insert or update or delete on app_private.%I for each statement execute function qa_race.gate()', t);
  end loop;
end $d$$q$);
select rx('f', 'create trigger qa_r before insert on app_private.storage_removal_queue for each row execute function qa_race.row_gate()');


-- PART 1: meet_sweep function
create function meet_sweep(first_op text, stop text)
  returns table(stood boolean, met boolean, sweep_res text, cleanup_res text)
  language plpgsql as $body$
declare
  c1 text;
  c2 text;
  p1 int;
  p2 int;
  s_done boolean := false;
  b_done boolean := false;
begin
  -- 1. Determine connections
  c1 := case first_op when 'cleanup' then 'b' else 's' end;
  c2 := case first_op when 'cleanup' then 's' else 'b' end;

  -- 2. Begin transaction on f and acquire advisory lock
  perform rx('f', 'begin');
  perform * from extensions.dblink('f', 'select pg_advisory_xact_lock(4242)::text') as t(x text);

  -- 3. Set stop condition
  if stop = 'row' then
    perform rx(c1, 'set qa.row = ''on''');
  else
    perform rx(c1, format('set qa.stop = %L', stop));
  end if;

  -- 4. Get backend pids
  select t.p into p1 from extensions.dblink(c1, 'select pg_backend_pid()') as t(p int);
  select t.p into p2 from extensions.dblink(c2, 'select pg_backend_pid()') as t(p int);

  -- 5. Send first query
  if c1 = 'b' then
    perform extensions.dblink_send_query(c1, $q$select qa_race.try('select app_private.cleanup_panel()')$q$);
  else
    perform extensions.dblink_send_query(c1, 'call app_private.end_uninvited_panels()');
  end if;

  -- 6. Wait for first query to finish or lock released
  for i in 1..100 loop
    exit when extensions.dblink_is_busy(c1) = 0
      or exists (select 1 from pg_locks where pid = p1 and not granted);
    perform pg_sleep(0.02);
  end loop;

  -- 7. Check if advisory lock still held
  stood := exists (
    select 1
    from pg_locks
    where pid = p1
      and not granted
      and locktype = 'advisory'
      and objid = 4242
  );

  -- 8. Send second query
  if c2 = 'b' then
    perform extensions.dblink_send_query(c2, $q$select qa_race.try('select app_private.cleanup_panel()')$q$);
  else
    perform extensions.dblink_send_query(c2, 'call app_private.end_uninvited_panels()');
  end if;

  -- Wait for second query
  for i in 1..100 loop
    exit when extensions.dblink_is_busy(c2) = 0
      or exists (select 1 from pg_locks where pid = p2 and not granted);
    perform pg_sleep(0.02);
  end loop;

  met := exists (
    select 1
    from pg_locks
    where pid = p2
      and not granted
  );

  -- 9. Commit transaction on f
  perform rx('f', 'commit');

  -- 10. Retrieve results
  for i in 1..500 loop
    if not s_done and extensions.dblink_is_busy('s') = 0 then
      begin
        select t.x into sweep_res
        from extensions.dblink_get_result('s') as t(x text);
      exception
        when others then
          sweep_res := 'err:' || sqlstate;
      end;
      perform * from extensions.dblink_get_result('s', false) as t(x text);
      s_done := true;
    end if;

    if not b_done and extensions.dblink_is_busy('b') = 0 then
      begin
        select t.x into cleanup_res
        from extensions.dblink_get_result('b') as t(x text);
      exception
        when others then
          cleanup_res := 'err:' || sqlstate;
      end;
      perform * from extensions.dblink_get_result('b', false) as t(x text);
      b_done := true;
    end if;

    exit when s_done and b_done;
    perform pg_sleep(0.02);
  end loop;

  -- 11. Handle hung cases
  if not s_done then
    sweep_res := 'hung';
  end if;
  if not b_done then
    cleanup_res := 'hung';
  end if;

  -- 12. Reset stop and row settings
  perform rx(c1, 'set qa.stop = ''''');
  perform rx(c1, 'set qa.row = ''''');

  -- 13. Return result
  return next;
end;
$body$;

-- PART 2: run_sweep_matrix function and results table
create temp table results(
  first_op text,
  stop text,
  stood boolean,
  met boolean,
  sweep_res text,
  cleanup_res text,
  e11 text,
  e21 text,
  e31 text
);

create function run_sweep_matrix() returns void language plpgsql as $$
declare
  r record;
begin
  for r in
    select f.op, x.stop
    from (values ('cleanup'), ('sweep')) f(op)
    cross join (
      select t || ':' || w as stop
      from unnest(array['panel_items','panel_calls','panel_notes','panel_keys','storage_removal_queue','person_rights']) t
      cross join unnest(array['BEFORE','AFTER']) w
      union all
      select 'row'
    ) x
  loop
    perform setup();

    perform rx('f', $q$update app_private.panel_items set created_at = now() - interval '8 days' where right(person_uid::text, 3) in ('e11', 'e21')$q$);
    perform rx('f', $q$insert into app_private.panel_calls(person_uid, kind, called_at) select ('00000000-0000-0000-0000-000000000' || x)::uuid, 'link', now() - interval '2 days' from unnest(array['e11','e21']) x$q$);
    perform rx('f', $q$insert into app_private.panel_notes(person_uid, created_at) select ('00000000-0000-0000-0000-000000000' || x)::uuid, now() - interval '2 hours' from unnest(array['e11','e21']) x$q$);
    perform rx('f', $q$update storage.objects set created_at = now() - interval '8 days' where name ~ '^00000000-0000-0000-0000-000000000e[12]1/'$q$);
    perform uninvite('e11');
    perform uninvite('e21');

    insert into results
    select
      r.op,
      r.stop,
      m.stood,
      m.met,
      m.sweep_res,
      m.cleanup_res,
      null,
      null,
      null
    from meet_sweep(r.op, r.stop) m;

    update results
    set e11 = st('e11'),
        e21 = st('e21'),
        e31 = st('e31')
    where first_op = r.op and stop = r.stop;
  end loop;
end;
$$;

select run_sweep_matrix();

-- PART 3: Assertions
-- 1. Cleanup first: at every stop both holders end at once, nothing fails, the invited holder stays
select is(
  coalesce(
    (
      select string_agg(
        concat_ws(' | ', r.stop, r.sweep_res, r.cleanup_res, r.e11, r.e21, r.e31),
        E'\n' order by r.stop
      )
      from results r
      where r.first_op = 'cleanup'
        and row(r.sweep_res, r.cleanup_res, r.e11, r.e21, r.e31) is distinct from row('CALL'::text, 'ok'::text, 'right=0 keys=0 items=0 queued=2'::text, 'right=0 keys=0 items=0 queued=2'::text, 'right=1 keys=2 items=2 queued=0'::text)
    ),
    ''
  ),
  '',
  'cleanup first: at every stop both holders end at once, nothing fails, the invited holder stays'
);

select is(
  coalesce(
    (
      select string_agg(
        concat_ws(' | ', r.stop, r.sweep_res, r.cleanup_res, r.e11, r.e21, r.e31),
        E'\n' order by r.stop
      )
      from results r
      where r.first_op = 'sweep'
        and row(r.sweep_res, r.cleanup_res, r.e11, r.e21, r.e31) is distinct from row('CALL'::text, 'ok'::text, 'right=0 keys=0 items=0 queued=2'::text, 'right=0 keys=0 items=0 queued=2'::text, 'right=1 keys=2 items=2 queued=0'::text)
    ),
    ''
  ),
  '',
  'sweep first: at every stop both holders end at once, nothing fails, the invited holder stays'
);
select is((select count(*) from results), 26::bigint, 'both orders ran at all 13 stops');

-- 2. Diag for stood cases
select diag(
  'stood: ' ||
  (
    select string_agg(
      r.first_op || ' ' || r.stop || case when r.met then ' (met)' else '' end,
      ', ' order by r.first_op, r.stop
    )
    from results r
    where r.stood
  )
);

-- 3. Cleanup first: sweep really waited for a stopped cleanup
select ok(
  (
    select bool_or(r.stood and r.met)
    from results r
    where r.first_op = 'cleanup'
  ),
  'cleanup first: the sweep really waited for a stopped cleanup'
);

-- 4. Sweep first: cleanup really waited for a stopped sweep
select ok(
  (
    select bool_or(r.stood and r.met)
    from results r
    where r.first_op = 'sweep'
  ),
  'sweep first: the cleanup really waited for a stopped sweep'
);

select wipe();
select rx('f', $q$do $d$ begin perform cron.alter_job((select jobid from cron.job where jobname = 'panel-right-sweep'), active := true); end $d$$q$);
select * from finish(); rollback;
-- after the rollback: this session's read locks would block the drop (the triggers go with their functions)
drop schema qa_race cascade;
