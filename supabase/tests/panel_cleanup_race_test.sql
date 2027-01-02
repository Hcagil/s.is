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
  perform extensions.dblink_exec('f', 'delete from auth.users where id in (''00000000-0000-0000-0000-000000000c11'', ''00000000-0000-0000-0000-000000000c12'', ''00000000-0000-0000-0000-000000000c13'')');
  perform extensions.dblink_exec('f', 'delete from app_private.allowlist where email in (''c11@sis.test'', ''c12@sis.test'')');
  perform extensions.dblink_exec('f', 'set storage.allow_delete_query = ''true''');
  perform extensions.dblink_exec('f', 'delete from storage.objects where name like ''00000000-0000-0000-0000-000000000c1%''');
  perform extensions.dblink_exec('f', 'delete from app_private.storage_removal_queue where path like ''00000000-0000-0000-0000-000000000c1%''');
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
  -- Old and fresh data
  perform extensions.dblink_exec('f', $q$insert into app_private.panel_items(person_uid,dir,epoch,seq,body,created_at)
    select '00000000-0000-0000-0000-000000000c11', 'down', (select epoch from app_private.panel_keys where person_uid = '00000000-0000-0000-0000-000000000c11'), v.seq, decode(repeat('ab',1073),'hex'), now() - v.age
    from (values (101, interval '8 days'), (102, interval '8 days'), (103, interval '0')) v(seq, age)$q$);
  perform extensions.dblink_exec('f', $q$insert into app_private.panel_calls(person_uid,kind,called_at)
    select '00000000-0000-0000-0000-000000000c11', 'link', now() - v.age from (values (interval '2 days'), (interval '2 days'), (interval '0')) v(age)$q$);
  perform extensions.dblink_exec('f', $q$insert into app_private.panel_notes(person_uid,created_at)
    select '00000000-0000-0000-0000-000000000c11', now() - v.age from (values (interval '2 hours'), (interval '2 hours'), (interval '0')) v(age)$q$);
  perform extensions.dblink_exec('f', $q$insert into storage.objects(bucket_id,name,owner_id,metadata,created_at)
    select b.id, '00000000-0000-0000-0000-000000000c11/'||v.n, '00000000-0000-0000-0000-000000000c11', '{"size":3}', now() - v.age
    from (values ('panel-files'), ('panel-pictures')) b(id)
    cross join (values ('old1', interval '8 days'), ('old2', interval '8 days'), ('old3', interval '8 days'), ('new', interval '0')) v(n, age)$q$);
  -- Bystander
  perform extensions.dblink_exec('f', $q$insert into auth.users(id,email,email_confirmed_at,raw_user_meta_data) values('00000000-0000-0000-0000-000000000c13','c13@sis.test',now(),'{}')$q$);
  perform extensions.dblink_exec('f', $q$insert into app_private.panel_items(person_uid,dir,epoch,seq,body,created_at) values('00000000-0000-0000-0000-000000000c13','down',1,1,decode(repeat('ab',1073),'hex'),now())$q$);
  perform extensions.dblink_exec('f', $q$insert into app_private.panel_calls(person_uid,kind,called_at) values('00000000-0000-0000-0000-000000000c13','link',now())$q$);
  perform extensions.dblink_exec('f', $q$insert into app_private.panel_notes(person_uid,created_at) values('00000000-0000-0000-0000-000000000c13',now())$q$);
  perform extensions.dblink_exec('f', $q$insert into storage.objects(bucket_id,name,owner_id,metadata,created_at)
    select b.id, '00000000-0000-0000-0000-000000000c13/new', '00000000-0000-0000-0000-000000000c13', '{"size":3}', now()
    from (values ('panel-files'), ('panel-pictures')) b(id)$q$);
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

create function meet(first_who text, first_q text, second_who text, second_q text, stop text, rows boolean default false)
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
  if rows then
    perform * from extensions.dblink('a', 'select set_config(''qa.row'', ''on'', true)') as t(x text);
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
    if rows then
      perform * from extensions.dblink('b', 'select set_config(''qa.row'', ''on'', true)') as t(x text);
    end if;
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

-- Race matrix
create function op_who(op text) returns text language sql as $f$
  select case when op in ('key','send') then '00000000-0000-0000-0000-000000000c11' end $f$;
create function op_q(op text) returns text language sql as $f$
  select case op when 'cleanup' then 'select app_private.cleanup_panel()' when 'key' then q_key()
    when 'removal' then q_revoke() when 'send' then q_send() end $f$;
create function final_cleanup() returns void language sql as $f$
  select rx('f', 'do $d$ begin perform app_private.cleanup_panel(); end $d$') $f$;

create function fp() returns text language sql as $f$
  select t.v from extensions.dblink('f', $q$select concat_ws(',',
    (select count(*) from app_private.panel_items where person_uid = '00000000-0000-0000-0000-000000000c11'),
    (select count(*) from app_private.panel_calls where person_uid = '00000000-0000-0000-0000-000000000c11'),
    (select count(*) from app_private.panel_notes where person_uid = '00000000-0000-0000-0000-000000000c11'),
    (select count(*) from app_private.panel_keys where person_uid = '00000000-0000-0000-0000-000000000c11' and phone_pub is not null),
    (select count(*) from app_private.person_rights where user_id = '00000000-0000-0000-0000-000000000c11'),
    (select count(*) from app_private.storage_removal_queue where path like '00000000-0000-0000-0000-000000000c11/%'),
    (select count(*) from app_private.panel_items where person_uid = '00000000-0000-0000-0000-000000000c13'),
    (select count(*) from app_private.panel_calls where person_uid = '00000000-0000-0000-0000-000000000c13'),
    (select count(*) from app_private.panel_notes where person_uid = '00000000-0000-0000-0000-000000000c13'),
    (select count(*) from app_private.storage_removal_queue where path like '00000000-0000-0000-0000-000000000c13/%'))$q$) as t(v text) $f$;

create function bad() returns text language sql as $f$
  select t.v from extensions.dblink('f', $q$select concat_ws(',',
    case when exists (select 1 from app_private.panel_items where person_uid = '00000000-0000-0000-0000-000000000c11' and created_at < now()-interval '7 days') then 'old item' end,
    case when exists (select 1 from app_private.panel_calls where person_uid = '00000000-0000-0000-0000-000000000c11' and called_at < now()-interval '24 hours') then 'old call' end,
    case when exists (select 1 from app_private.panel_notes where person_uid = '00000000-0000-0000-0000-000000000c11' and created_at < now()-interval '1 hour') then 'old note' end,
    case when exists (select 1 from storage.objects o where o.bucket_id in ('panel-files','panel-pictures') and o.name like '00000000-0000-0000-0000-000000000c1%' and o.created_at < now()-interval '7 days'
      and not exists (select 1 from app_private.storage_removal_queue r where r.bucket = o.bucket_id and r.path = o.name)) then 'old file not queued' end,
    case when exists (select 1 from app_private.storage_removal_queue r where r.path like '00000000-0000-0000-0000-000000000c1%'
      and not exists (select 1 from storage.objects o where o.bucket_id = r.bucket and o.name = r.path)) then 'queue row without file' end,
    case when (select count(*) from app_private.panel_items where person_uid = '00000000-0000-0000-0000-000000000c13') <> 1 then 'bystander item' end,
    case when (select count(*) from app_private.panel_calls where person_uid = '00000000-0000-0000-0000-000000000c13') <> 1 then 'bystander call' end,
    case when (select count(*) from app_private.panel_notes where person_uid = '00000000-0000-0000-0000-000000000c13') <> 1 then 'bystander note' end,
    case when (select count(*) from storage.objects where bucket_id in ('panel-files','panel-pictures') and name = '00000000-0000-0000-0000-000000000c13/new') <> 2 then 'bystander file' end,
    case when exists (select 1 from app_private.storage_removal_queue where path like '00000000-0000-0000-0000-000000000c13/%') then 'bystander queued' end)$q$) as t(v text) $f$;

create temp table matrix as
  select p.first_op, p.second_op, t.tbl||':'||w.side as stop
  from (values ('cleanup','key'),('key','cleanup'),('cleanup','removal'),('removal','cleanup'),('cleanup','send'),('send','cleanup'),('cleanup','cleanup')) p(first_op, second_op)
  cross join unnest(array['panel_items','panel_calls','panel_notes','panel_keys','storage_removal_queue','person_rights']) t(tbl)
  cross join (values ('BEFORE'),('AFTER')) w(side);
insert into matrix values ('cleanup','removal','row'),('removal','cleanup','row'),('cleanup','key','row'),('key','cleanup','row');
create temp table results(first_op text, second_op text, stop text, stood boolean, first_res text, second_res text, fp text, bad text);

create function run_matrix() returns void language plpgsql as $body$
declare
  r record;
  m record;
begin
  for r in select * from matrix loop
    perform setup();
    select * into m from meet(op_who(r.first_op), op_q(r.first_op), op_who(r.second_op), op_q(r.second_op), nullif(r.stop,'row'), r.stop = 'row');
    perform final_cleanup();
    insert into results values (r.first_op, r.second_op, r.stop, m.stood, m.first_res, m.second_res, fp(), bad());
  end loop;
end;
$body$;

create function serial_fp(x text, y text) returns text language plpgsql as $body$
begin
  perform setup();
  perform * from meet(op_who(x), op_q(x), null, null, null);
  perform * from meet(op_who(y), op_q(y), null, null, null);
  perform final_cleanup();
  return fp();
end;
$body$;

create function allowed(res text, op text, other text) returns boolean language sql as $f$
  select coalesce(res = 'ok' or (res like '42501%' and op in ('send','key') and other = 'removal'), false) $f$;

create temp table ends as
  select p.first_op, p.second_op, serial_fp(p.first_op, p.second_op) as one, serial_fp(p.second_op, p.first_op) as two
  from (select distinct first_op, second_op from matrix) p;
select run_matrix();

create temp view offending as
  select r.first_op, r.second_op, r.stop,
         concat(r.stop, ': ', r.first_res, ' / ', r.second_res, ' / ', r.bad, ' / ', r.fp) as line
  from results r join ends e using (first_op, second_op)
  where not (allowed(r.first_res, r.first_op, r.second_op) and allowed(r.second_res, r.second_op, r.first_op)
             and coalesce(r.bad = '', false) and coalesce(r.fp in (e.one, e.two), false));

-- Statement stops
select is(coalesce((select string_agg(o.line, E'\n' order by o.stop) from offending o
                    where o.first_op = e.first_op and o.second_op = e.second_op and o.stop <> 'row'), ''),
          '', e.first_op||','||e.second_op||': every stop ends like a serial order')
from ends e order by e.first_op, e.second_op;
select ok(bool_or(stood), first_op||','||second_op||': the matrix really stopped somewhere')
from results where stop <> 'row' group by first_op, second_op order by first_op, second_op;
select diag(first_op||','||second_op||' stood at: '||coalesce(string_agg(stop, ' ' order by stop) filter (where stood), 'none'))
from results where stop <> 'row' group by first_op, second_op order by first_op, second_op;

-- Several files at once: stop after the first queued row
select is(coalesce((select string_agg(o.line, E'\n') from offending o
                    where o.first_op = r.first_op and o.second_op = r.second_op and o.stop = 'row'), ''),
          '', r.first_op||','||r.second_op||': stopped between queued rows, ends like a serial order')
from results r where r.stop = 'row' order by r.first_op, r.second_op;
select ok(stood, first_op||','||second_op||': the first call stopped after its first queued row')
from results where stop = 'row' order by first_op, second_op;

-- Proof 3: the harness leaves nothing behind
select rx('f', $q$do $d$
declare t text;
begin
  foreach t in array array['panel_items','panel_calls','panel_notes','panel_keys','storage_removal_queue','person_rights'] loop
    execute format('drop trigger qa_b on app_private.%I', t);
    execute format('drop trigger qa_a on app_private.%I', t);
  end loop;
end $d$$q$);
select rx('f', 'drop trigger qa_r on app_private.storage_removal_queue');
select rx('f', 'drop schema qa_race cascade');
select is((select t.n from extensions.dblink('f', $q$select (select count(*) from pg_trigger where tgname in ('qa_a','qa_b','qa_r')) + (select count(*) from pg_namespace where nspname = 'qa_race')$q$) as t(n bigint)),
          0::bigint, 'gate: no qa triggers or schema are left');

select wipe();
select * from finish();
rollback;
