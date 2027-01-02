-- TEMPLATE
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
create function as_sql(who text) returns text language sql as $$
  select format('set local role authenticated; select set_config(''request.jwt.claims'', %L, true);',
                json_build_object('sub', who, 'role','authenticated','email', right(who,3)||'@mail.test','session_id', 'a1000000-0000-0000-0000-000000000'||right(who,3))::text)
$$;
create function wipe() returns void language plpgsql as $$
begin
  perform extensions.dblink_exec('f', 'delete from auth.users where id in (''00000000-0000-0000-0000-000000000c11'', ''00000000-0000-0000-0000-000000000c12'')');
  perform extensions.dblink_exec('f', 'delete from app_private.allowlist where email in (''c11@mail.test'', ''c12@mail.test'')');
end;
$$;
create function setup() returns void language plpgsql as $body$
declare
  s text;
begin
  perform wipe();
  s := 'insert into auth.users(id,email,email_confirmed_at,raw_user_meta_data) values(''00000000-0000-0000-0000-000000000c11'',''c11@mail.test'',now(),''{}''),(''00000000-0000-0000-0000-000000000c12'',''c12@mail.test'',now(),''{}'')';
  perform extensions.dblink_exec('f', s);
  perform extensions.dblink_exec('f', 'insert into app_private.allowlist(email) values(''c11@mail.test''),(''c12@mail.test'')');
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
  -- Additional setup for uninvited race
  perform extensions.dblink_exec('f', 'begin');
  perform extensions.dblink_exec('f', as_sql('00000000-0000-0000-0000-000000000c11'));
  perform extensions.dblink_exec('f', $q$do $d$ begin perform public.panel_send((select epoch from public.panel_state()),1,decode(repeat('ab',1073),'hex'),'send'); end $d$$q$);
  perform extensions.dblink_exec('f', 'commit');
end;
$body$;
create function left_rows() returns bigint language sql as $$
  select (select count(*) from app_private.panel_items where person_uid = '00000000-0000-0000-0000-000000000c11')
       + (select count(*) from app_private.panel_keys where person_uid = '00000000-0000-0000-0000-000000000c11' and (phone_pub is not null or computer_pub is not null));
$$;
-- Race function (modified)
CREATE OR REPLACE FUNCTION race(first_who text, first_q text, second_who text, second_q text) RETURNS text
LANGUAGE plpgsql AS $$
DECLARE r1 text; r2 text; bpid int; waited boolean := false;
BEGIN
  PERFORM rx('a','begin');
  PERFORM rx('a', as_sql(first_who));
  SELECT t.x INTO r1 FROM extensions.dblink('a', first_q) AS t(x text);
  PERFORM rx('b','begin');
  PERFORM rx('b', as_sql(second_who));
  SELECT t.p INTO bpid FROM extensions.dblink('b', 'select pg_backend_pid()') AS t(p int);
  PERFORM extensions.dblink_send_query('b', second_q);
  FOR i IN 1..100 LOOP
    waited := waited OR EXISTS (SELECT 1 FROM pg_locks WHERE pid = bpid AND NOT granted);
    EXIT WHEN extensions.dblink_is_busy('b') = 0
      OR EXISTS (SELECT 1 FROM pg_locks WHERE pid = bpid AND NOT granted);
    PERFORM pg_sleep(0.1);
  END LOOP;
  PERFORM rx('a','commit');
  SELECT t.x INTO r2 FROM extensions.dblink_get_result('b') AS t(x text);
  PERFORM * FROM extensions.dblink_get_result('b') AS t(x text);
  PERFORM rx('b','commit');
  RETURN coalesce(r1,'') || '/' || coalesce(r2,'') || ' waited=' || waited;
EXCEPTION WHEN others THEN
  PERFORM extensions.dblink_exec('a','rollback',false);
  PERFORM extensions.dblink_exec('b','rollback',false);
  -- a refused call leaves a result undrained on the connection: connect both again
  PERFORM extensions.dblink_disconnect('a');
  PERFORM extensions.dblink_disconnect('b');
  PERFORM extensions.dblink_connect('a', cs());
  PERFORM extensions.dblink_connect('b', cs());
  PERFORM rx('a','set lock_timeout = ''5s''');
  RETURN 'err:'||sqlstate||' '||sqlerrm || ' waited=' || waited;
END; $$;

create or replace function as_sql(who text) returns text language sql as $body$
  select case when who is null then 'set local lock_timeout = ''5s''' else format('select set_config(''request.jwt.claims'', %L, true); set local role authenticated;', json_build_object('sub', who, 'role','authenticated','email', right(who,3)||'@mail.test','session_id', 'a1000000-0000-0000-0000-000000000'||right(who,3))::text) end $body$;

create function q_send() returns text language sql as $f$ select $s$select public.panel_send((select epoch from public.panel_state()),2,decode(repeat('ab',1073),'hex'),'send')::text$s$::text $f$;
create function q_remove() returns text language sql as $f$ select $s$delete from app_private.allowlist where email = 'c11@mail.test' returning 'removed'$s$::text $f$;
create function q_email() returns text language sql as $f$ select $s$update auth.users set email = 'c19@mail.test' where id = '00000000-0000-0000-0000-000000000c11' returning 'changed'$s$::text $f$;
create function state() returns text language sql as $f$ select format('right=%s left=%s', (select count(*) from app_private.person_rights where user_id = '00000000-0000-0000-0000-000000000c11'), left_rows()) $f$;
create function q_key() returns text language sql as $f$ select $s$select public.panel_set_phone_key(decode(repeat('22',32),'hex'))::text $s$::text $f$;
create table res(v text);

-- Test cases
select setup(); truncate res;
insert into res select race(null, q_remove(), '00000000-0000-0000-0000-000000000c11', q_send());
select ok((select v !~ '^err:' or v like 'err:42501%' from res), 'R1 no deadlock or timeout: ' || (select v from res));
select ok((select v like '%waited=true' from res), 'R1 the second waited at a lock');
select is(state(), 'right=0 left=0', 'R1 nothing left');

select setup(); truncate res;
insert into res select race('00000000-0000-0000-0000-000000000c11', q_send(), null, q_remove());
select ok((select v !~ '^err:' or v like 'err:42501%' from res), 'R2 no deadlock or timeout: ' || (select v from res));
select ok((select v like '%waited=true' from res), 'R2 the second waited at a lock');
select is(state(), 'right=0 left=0', 'R2 nothing left');

select setup(); truncate res;
insert into res select race(null, q_remove(), '00000000-0000-0000-0000-000000000c11', q_key());
select ok((select v !~ '^err:' or v like 'err:42501%' from res), 'R3 no deadlock or timeout: ' || (select v from res));
select ok((select v like '%waited=true' from res), 'R3 the second waited at a lock');
select is(state(), 'right=0 left=0', 'R3 nothing left');

select setup(); truncate res;
insert into res select race('00000000-0000-0000-0000-000000000c11', q_key(), null, q_remove());
select ok((select v !~ '^err:' or v like 'err:42501%' from res), 'R4 no deadlock or timeout: ' || (select v from res));
select ok((select v like '%waited=true' from res), 'R4 the second waited at a lock');
select is(state(), 'right=0 left=0', 'R4 nothing left');

select setup(); truncate res;
insert into res select race(null, q_email(), '00000000-0000-0000-0000-000000000c11', q_send());
select ok((select v !~ '^err:' or v like 'err:42501%' from res), 'E1 no deadlock or timeout: ' || (select v from res));
select ok((select v like '%waited=true' from res), 'E1 the second waited at a lock');
select is(state(), 'right=0 left=0', 'E1 nothing left');

select setup(); truncate res;
insert into res select race('00000000-0000-0000-0000-000000000c11', q_send(), null, q_email());
select ok((select v !~ '^err:' or v like 'err:42501%' from res), 'E2 no deadlock or timeout: ' || (select v from res));
select ok((select v like '%waited=true' from res), 'E2 the second waited at a lock');
select is(state(), 'right=0 left=0', 'E2 nothing left');

select setup(); truncate res;
insert into res select race(null, q_email(), '00000000-0000-0000-0000-000000000c11', q_key());
select ok((select v !~ '^err:' or v like 'err:42501%' from res), 'E3 no deadlock or timeout: ' || (select v from res));
select ok((select v like '%waited=true' from res), 'E3 the second waited at a lock');
select is(state(), 'right=0 left=0', 'E3 nothing left');

select setup(); truncate res;
insert into res select race('00000000-0000-0000-0000-000000000c11', q_key(), null, q_email());
select ok((select v !~ '^err:' or v like 'err:42501%' from res), 'E4 no deadlock or timeout: ' || (select v from res));
select ok((select v like '%waited=true' from res), 'E4 the second waited at a lock');
select is(state(), 'right=0 left=0', 'E4 nothing left');

-- Additional check after E4
select setup();
select extensions.dblink_connect('g', replace(cs(), 'user=postgres', 'user=supabase_auth_admin'));
select rx('g', $s$update auth.users set email = 'c19@mail.test' where id = '00000000-0000-0000-0000-000000000c11'$s$);
select is(state(), 'right=0 left=0', 'A1 change by the sign-in service role ends the right');
select extensions.dblink_disconnect('g');

select wipe();
select * from finish();
rollback;
