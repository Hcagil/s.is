-- panel_cleanup_race_test.sql
begin; select * from no_plan(); create extension if not exists dblink with schema extensions;
create function cs() returns text language sql as $$
  select format('host=%s port=%s dbname=%s user=postgres password=postgres',
                host(inet_server_addr()), inet_server_port(), current_database()) $$;
create function rx(c text, q text) returns void language sql as $$ select extensions.dblink_exec(c, q) $$;
select extensions.dblink_connect('f', cs());
select extensions.dblink_connect('a', cs());
select extensions.dblink_connect('b', cs());
select rx('a','set lock_timeout = ''5s''');

-- Helpers
create function as_sql(who text) returns text language sql as $body$
  select case when who is null then 'set local lock_timeout = ''5s''' else format('select set_config(''request.jwt.claims'', %L, true); set local role authenticated;', json_build_object('sub', who, 'role','authenticated','email', right(who,3)||'@sis.test','session_id', 'a1000000-0000-0000-0000-000000000'||right(who,3))::text) end $body$;
create function wipe() returns void language plpgsql as $$
begin
  perform extensions.dblink_exec('f', 'delete from auth.users where id in (''00000000-0000-0000-0000-000000000c11'', ''00000000-0000-0000-0000-000000000c12'')');
  perform extensions.dblink_exec('f', 'delete from app_private.allowlist where email in (''c11@sis.test'', ''c12@sis.test'')');
end;
$$;
create function setup() returns void language plpgsql as $body$
declare
  s text;
begin
  perform wipe();
  s := 'insert into auth.users(id,email,email_confirmed_at,raw_user_meta_data) values(''00000000-0000-0000-0000-000000000c11'',''c11@sis.test'',now(),''{}''),(''00000000-0000-0000-0000-000000000c12'',''c12@sis.test'',now(),''{}'')';
  perform extensions.dblink_exec('f', s);
  perform extensions.dblink_exec('f', 'insert into app_private.allowlist(email) values(''c11@sis.test''),(''c12@sis.test'')');
  perform extensions.dblink_exec('f', 'insert into auth.sessions(id,user_id,created_at,updated_at) values(''a1000000-0000-0000-0000-000000000c11'',''00000000-0000-0000-0000-000000000c11'',now(),now()),(''a1000000-0000-0000-0000-000000000c12'',''00000000-0000-0000-0000-000000000c12'',now(),now())');
  perform extensions.dblink_exec('f', 'insert into app_private.panel_people(bridge_uid,person_uid) values(''00000000-0000-0000-0000-000000000c12'',''00000000-0000-0000-0000-000000000c11'')');
  perform extensions.dblink_exec('f', 'insert into app_private.person_rights(user_id,right_name) values(''00000000-0000-0000-0000-000000000c11'',''panel'')');
  -- P connection
  perform extensions.dblink_exec('f', 'begin');
  perform extensions.dblink_exec('f', as_sql('00000000-0000-0000-0000-000000000c11'));
  perform extensions.dblink_exec('f', $q$do $d$ begin perform public.activate_session(); end $d$$q$);
  perform extensions.dblink_exec('f', 'commit');
  -- B connection
  perform extensions.dblink_exec('f', 'begin');
  perform extensions.dblink_exec('f', as_sql('00000000-0000-0000-0000-000000000c12'));
  perform extensions.dblink_exec('f', $q$do $d$ begin perform public.activate_session(); end $d$$q$);
  perform extensions.dblink_exec('f', 'commit');
  -- Set keys
  perform extensions.dblink_exec('f', 'begin');
  perform extensions.dblink_exec('f', as_sql('00000000-0000-0000-0000-000000000c11'));
  perform extensions.dblink_exec('f', $q$do $d$ begin perform public.panel_set_phone_key(decode(repeat('11',32),'hex')); end $d$$q$);
  perform extensions.dblink_exec('f', 'commit');
  perform extensions.dblink_exec('f', 'begin');
  perform extensions.dblink_exec('f', as_sql('00000000-0000-0000-0000-000000000c12'));
  perform extensions.dblink_exec('f', $q$do $d$ begin perform public.panel_bridge_set_key(decode(repeat('cc',32),'hex')); end $d$$q$);
  perform extensions.dblink_exec('f', 'commit');
end;
$body$;

create function q_send() returns text language sql as $f$ select $s$select public.panel_send((select epoch from public.panel_state()),1,decode(repeat('ab',1073),'hex'),'send')::text$s$::text $f$;
create function q_revoke() returns text language sql as $f$ select $s$delete from app_private.person_rights where user_id = '00000000-0000-0000-0000-000000000c11' returning 'revoked' $s$::text $f$;
create function q_key() returns text language sql as $f$ select $s$select public.panel_set_phone_key(decode(repeat('22',32),'hex'))::text $s$::text $f$;

-- Harness: statement triggers that can hold a connection at a gate
select rx('f', 'create schema qa_race');
select rx('f', $q$create function qa_race.gate() returns trigger language plpgsql as $f$
begin
  if current_setting('qa.stop', true) = TG_TABLE_NAME||':'||TG_WHEN then
    perform pg_advisory_xact_lock_shared(4242);
  end if;
  return null;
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

create function meet(first_who text, first_q text, second_who text, second_q text, stop text)
returns table(stood boolean, first_res text, second_res text) language plpgsql as $body$
declare
  apid int;
  bpid int;
  a_done boolean := false;
  b_done boolean := second_q is null;
begin
  perform rx('f','begin');
  perform * from extensions.dblink('f', 'select pg_advisory_xact_lock(4242)') as t(x text);

  perform rx('a','begin');
  perform rx('a','set local lock_timeout = ''5s''');
  perform rx('a', as_sql(first_who));
  if stop is not null then
    perform * from extensions.dblink('a', format('select set_config(''qa.stop'', %L, true)', stop)) as t(x text);
  end if;
  select t.p into apid from extensions.dblink('a', 'select pg_backend_pid()') as t(p int);
  perform extensions.dblink_send_query('a', format('select qa_race.try(%L)', first_q));
  for i in 1..250 loop
    exit when extensions.dblink_is_busy('a') = 0
      or exists (select 1 from pg_locks where pid = apid and not granted);
    perform pg_sleep(0.02);
  end loop;
  stood := exists (select 1 from pg_locks where pid = apid and not granted and locktype = 'advisory' and objid = 4242);

  if second_q is not null then
    perform rx('b','begin');
    perform rx('b','set local lock_timeout = ''5s''');
    perform rx('b', as_sql(second_who));
    select t.p into bpid from extensions.dblink('b', 'select pg_backend_pid()') as t(p int);
    perform extensions.dblink_send_query('b', format('select qa_race.try(%L)', second_q));
    for i in 1..250 loop
      exit when extensions.dblink_is_busy('b') = 0
        or exists (select 1 from pg_locks where pid = bpid and not granted);
      perform pg_sleep(0.02);
    end loop;
  end if;

  -- release the gate
  perform rx('f','commit');

  for i in 1..1000 loop
    if not a_done and extensions.dblink_is_busy('a') = 0 then
      select t.x into first_res from extensions.dblink_get_result('a') as t(x text);
      perform * from extensions.dblink_get_result('a') as t(x text);
      perform rx('a','commit');
      a_done := true;
    end if;
    if not b_done and extensions.dblink_is_busy('b') = 0 then
      select t.x into second_res from extensions.dblink_get_result('b') as t(x text);
      perform * from extensions.dblink_get_result('b') as t(x text);
      perform rx('b','commit');
      b_done := true;
    end if;
    exit when a_done and b_done;
    perform pg_sleep(0.02);
  end loop;

  -- a hung connection cannot be used again: connect it again
  if not a_done then
    first_res := 'hung';
    perform extensions.dblink_disconnect('a');
    perform extensions.dblink_connect('a', cs());
  end if;
  if not b_done then
    second_res := 'hung';
    perform extensions.dblink_disconnect('b');
    perform extensions.dblink_connect('b', cs());
  end if;
  return next;
end;
$body$;

-- Proof 1: the first call stands at the gate and goes on after the release
select setup();
select rx('f', $q$insert into app_private.panel_notes(person_uid,created_at) values ('00000000-0000-0000-0000-000000000c11', now()-interval '2 hours')$q$);
create temp table meet_stop as
  select * from meet(null, 'select app_private.cleanup_panel()', null, null, 'panel_notes:AFTER');
select is((select row(stood, first_res)::text from meet_stop), row(true, 'ok'::text)::text,
          'gate: the call stood at the gate and finished after the release');

-- Proof 2: without a stop the call does not stand
select setup();
select rx('f', $q$insert into app_private.panel_notes(person_uid,created_at) values ('00000000-0000-0000-0000-000000000c11', now()-interval '2 hours')$q$);
create temp table meet_free as
  select * from meet(null, 'select app_private.cleanup_panel()', null, null, null);
select is((select row(stood, first_res)::text from meet_free), row(false, 'ok'::text)::text,
          'gate: with no stop the call did not stand and finished');

-- Proof 3: the harness leaves nothing behind
select rx('f', $q$do $d$
declare t text;
begin
  foreach t in array array['panel_items','panel_calls','panel_notes','panel_keys','storage_removal_queue','person_rights'] loop
    execute format('drop trigger qa_b on app_private.%I', t);
    execute format('drop trigger qa_a on app_private.%I', t);
  end loop;
end $d$$q$);
select rx('f', 'drop schema qa_race cascade');
select is((select t.n from extensions.dblink('f', $q$select (select count(*) from pg_trigger where tgname in ('qa_a','qa_b')) + (select count(*) from pg_namespace where nspname = 'qa_race')$q$) as t(n bigint)),
          0::bigint, 'gate: no qa triggers or schema are left');

select wipe();
select * from finish();
rollback;
