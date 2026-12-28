-- The hourly sweep (job panel-right-sweep) ends a panel right whose holder is no longer invited.
-- It commits per person, so every fixture here is committed over a second connection and wiped at the end.
-- f = fixtures, a = the session that holds a lock, s = the session under test, b = the cleanup job.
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
create function sweep() returns text language plpgsql as $f$
begin
  return extensions.dblink_exec('s', 'call app_private.end_uninvited_panels()');
exception when others then return 'err:' || sqlstate || ' ' || sqlerrm;
end $f$;
-- a real call of person x stays open on connection a and keeps that person's panel locked
create function hold(x text) returns void language plpgsql as $f$
begin
  perform rx('a', 'begin'); perform rx('a', as_sql(x));
  perform rx('a', $q$do $d$ begin perform public.panel_set_phone_key(decode(repeat('22', 32), 'hex')); end $d$$q$);
  perform rx('a', 'reset role');
end $f$;
-- Sends q on s while a holds a lock for at most sec seconds, then lets a commit.
-- waited: q stood at a lock. early: q was finished before a let go. mid: rights of e11 and e21 at that moment.
-- join_q: a asks for a row q already holds, which makes a real deadlock.
create function watch(q text, sec numeric, join_q text default null) returns table(res text, waited boolean, early boolean, took numeric, mid text, joined text) language plpgsql as $f$
declare spid int; t0 timestamptz;
begin
  waited := false;
  select t.p into spid from extensions.dblink('s', 'select pg_backend_pid()') as t(p int);
  perform extensions.dblink_send_query('s', q);
  for i in 1..100 loop
    waited := exists (select 1 from pg_locks where pid = spid and not granted);
    exit when waited or extensions.dblink_is_busy('s') = 0;
    perform pg_sleep(0.05);
  end loop;
  t0 := clock_timestamp();
  if join_q is not null then perform extensions.dblink_send_query('a', join_q); end if;
  while clock_timestamp() - t0 < sec * interval '1 second' and extensions.dblink_is_busy('s') = 1 loop
    perform pg_sleep(0.05);
  end loop;
  early := extensions.dblink_is_busy('s') = 0;
  took := extract(epoch from clock_timestamp() - t0);
  mid := has_right('e11') || ',' || has_right('e21');
  if join_q is not null then
    begin
      select string_agg(t.x, ',') into joined from extensions.dblink_get_result('a') as t(x text);
      perform * from extensions.dblink_get_result('a') as t(x text);
      joined := coalesce(joined, 'none');
    exception when others then joined := 'err:' || sqlstate;
      perform * from extensions.dblink_get_result('a', false) as t(x text);
    end;
  end if;
  perform extensions.dblink_exec('a', case when joined like 'err:%' then 'rollback' else 'commit' end);
  begin
    select t.x into res from extensions.dblink_get_result('s') as t(x text);
  exception when others then res := 'err:' || sqlstate || ' ' || sqlerrm;
  end;
  perform * from extensions.dblink_get_result('s', false) as t(x text);
  return next;
end $f$;
create table res(name text, res text, waited boolean, early boolean, took numeric, mid text, joined text);

-- CASE S1 (quiet run)
select setup();
select is(st('e11'), 'right=1 keys=2 items=2 queued=0', 'S1 before: e11 has a panel');
select uninvite('e11');
select uninvite('e21');
select is(has_right('e11') + has_right('e21'), 2::bigint, 'S1 both rights were left behind');
select is(sweep(), 'CALL', 'S1 sweep called');
select is(st('e11'), 'right=0 keys=0 items=0 queued=2', 'S1 e11 ended');
select is(st('e21'), 'right=0 keys=0 items=0 queued=2', 'S1 e21 ended');
select is(st('e31'), 'right=1 keys=2 items=2 queued=0', 'S1 an invited holder is untouched');
select is(has_right('e01'), 1::bigint, 'S1 the invited owner keeps the panel right');
select is((select count(*) from app_private.owners where user_id = u('e01')) + (select count(*) from app_private.admin_view_bridge where user_id = u('e02')), 2::bigint, 'S1 the owner and the owner''s computer account stay');
select is((select count(*) from app_private.person_rights where user_id = u('e41') and right_name = 'reports'), 1::bigint, 'S1 a reports right is never touched');
select is(try_as('e11', $q$public.panel_set_phone_key(decode(repeat('33', 32), 'hex'))$q$), 'err:42501', 'S1 the phone of e11 is refused');
select is(try_as('e12', 'public.panel_bridge_state()'), 'err:42501', 'S1 the computer of e11 is refused too');
select is(sweep(), 'CALL', 'S1 a second run has nothing to do');
select is(st('e31'), 'right=1 keys=2 items=2 queued=0', 'S1 an invited holder remains');

-- CASE L1 (lock held 4 s: the sweep waits)
select setup();
select hold('e11');
select uninvite('e11');
select uninvite('e21');
insert into res select 'L1', w.* from watch('call app_private.end_uninvited_panels()', 4) w;
select is((select r.res from res r where name = 'L1'), 'CALL', 'L1 the sweep was called');
select ok((select waited and not early from res where name = 'L1'), 'L1 the sweep was still waiting after 4 s');
select is(has_right('e11') + has_right('e21'), 0::bigint, 'L1 both ended');

-- CASE L2
select setup();
select hold('e21');
select uninvite('e11');
select uninvite('e21');
insert into res select 'L2', w.* from watch('call app_private.end_uninvited_panels()', 4) w;
select is((select r.res from res r where name = 'L2'), 'CALL', 'L2 the sweep succeeded');
select is(has_right('e11') + has_right('e21'), 0::bigint, 'L2 both ended');
select ok((select bool_or((name = 'L1' and mid like '%,0') or (name = 'L2' and mid like '0,%')) from res where name in ('L1','L2')), 'L1/L2 the free holder had already ended while the sweep waited for the other');

-- CASE L3 (lock held 6 s: the sweep skips)
select setup();
select hold('e11');
select uninvite('e11');
select uninvite('e21');
insert into res select 'L3', w.* from watch('call app_private.end_uninvited_panels()', 6) w;
select is((select r.res from res r where name = 'L3'), 'CALL', 'L3 the sweep was called');
select ok((select waited and early and took between 4 and 5.9 from res where name = 'L3'), 'L3 the sweep gave up at 5 s: ' || (select took from res where name = 'L3'));
select is(has_right('e11'), 1::bigint, 'L3 the locked holder waits for the next run');
select is(has_right('e21'), 0::bigint, 'L3 the other holder ended');
select is(sweep(), 'CALL', 'L3 the next run ends it');
select is(has_right('e11'), 0::bigint, 'L3 the next run ends it');

-- CASE L4
select setup();
select hold('e21');
select uninvite('e11');
select uninvite('e21');
insert into res select 'L4', w.* from watch('call app_private.end_uninvited_panels()', 6) w;
select is((select r.res from res r where name = 'L4'), 'CALL', 'L4 the sweep was called');
select ok((select waited and early and took between 4 and 5.9 from res where name = 'L4'), 'L4 the sweep gave up at 5 s: ' || (select took from res where name = 'L4'));
select is(has_right('e21'), 1::bigint, 'L4 the locked holder waits for the next run');
select is(has_right('e11'), 0::bigint, 'L4 the other holder ended');
select is(sweep(), 'CALL', 'L4 the next run ends it');
select is(has_right('e21'), 0::bigint, 'L4 the next run ends it');

-- CASE M1 (invite removed while the holder is locked for 6 s)
select setup();
select hold('e11');
insert into res select 'M1', w.* from watch($q$delete from app_private.allowlist where email = 'e11@mail.test'$q$, 6) w;
select is((select r.res from res r where name = 'M1'), 'DELETE 1', 'M1 the removal does not fail');
select ok((select waited and early and took between 4 and 5.9 from res where name = 'M1'), 'M1 the removal gave up at 5 s');
select is(has_right('e11'), 1::bigint, 'M1 the right stays until the next run');
select is(try_as('e11', $q$public.panel_set_phone_key(decode(repeat('33', 32), 'hex'))$q$), 'err:42501', 'M1 but access is refused already');
select is(sweep(), 'CALL', 'M1 the next run ends it');
select is(has_right('e11'), 0::bigint, 'M1 the next run ends it');

-- CASE M2
select setup();
select hold('e11');
insert into res select 'M2', w.* from watch($q$delete from app_private.allowlist where email = 'e11@mail.test'$q$, 4) w;
select is((select r.res from res r where name = 'M2'), 'DELETE 1', 'M2 the removal does not fail');
select ok((select waited and not early from res where name = 'M2'), 'M2 the removal was still waiting after 4 s');
select is(has_right('e11'), 0::bigint, 'M2 the removal waited and ended the right itself');

-- CASE M3
select setup();
select hold('e11');
insert into res select 'M3', w.* from watch($q$update auth.users set email = 'e19@mail.test' where id = '00000000-0000-0000-0000-000000000e11'$q$, 6) w;
select is((select r.res from res r where name = 'M3'), 'UPDATE 1', 'M3 the update does not fail');
select ok((select waited and early and took between 4 and 5.9 from res where name = 'M3'), 'M3 the e-mail change gave up at 5 s');
select is(has_right('e11'), 1::bigint, 'M3 the right stays until the next run');
select is(try_as('e11', $q$public.panel_set_phone_key(decode(repeat('33', 32), 'hex'))$q$), 'err:42501', 'M3 but access is refused already');
select is(sweep(), 'CALL', 'M3 the next run ends it');
select is(has_right('e11'), 0::bigint, 'M3 the next run ends it');

-- CASE M4
select setup();
select hold('e11');
insert into res select 'M4', w.* from watch($q$update auth.users set email = 'e19@mail.test' where id = '00000000-0000-0000-0000-000000000e11'$q$, 4) w;
select is((select r.res from res r where name = 'M4'), 'UPDATE 1', 'M4 the update does not fail');
select ok((select waited and not early from res where name = 'M4'), 'M4 the e-mail change was still waiting after 4 s');
select is(has_right('e11'), 0::bigint, 'M4 the e-mail change waited and ended the right itself');

-- CASE F1 and F2 (any error at one person skips only that person): a trigger makes the end of one right fail.
-- It is dropped after the rollback: this session's read locks would block the drop.
select rx('f', 'create schema qa_sweep');
create function fail_for(x text) returns void language sql as $f$
  select rx('f', format($q$create or replace function qa_sweep.fail() returns trigger language plpgsql as $t$
begin
  if right(old.user_id::text, 3) = %L then raise exception 'qa: this right cannot end' using errcode = '22012'; end if;
  return old;
end $t$$q$, x)) $f$;
select fail_for('none');
select rx('f', 'create trigger qa_fail before delete on app_private.person_rights for each row execute function qa_sweep.fail()');
select setup();
select uninvite('e11');
select uninvite('e21');
select fail_for('e11');
select is(sweep(), 'CALL', 'F1 an error at e11 does not fail the run');
select is(has_right('e11'), 1::bigint, 'F1 the failing person is skipped');
select is(st('e21'), 'right=0 keys=0 items=0 queued=2', 'F1 the other holder ended completely');
select fail_for('none');
select is(sweep(), 'CALL', 'F1 the next run succeeds');
select is(st('e11'), 'right=0 keys=0 items=0 queued=2', 'F1 the next run ends the skipped person');
select setup();
select uninvite('e11');
select uninvite('e21');
select fail_for('e21');
select is(sweep(), 'CALL', 'F2 an error at e21 does not fail the run');
select is(has_right('e21'), 1::bigint, 'F2 the failing person is skipped');
select is(st('e11'), 'right=0 keys=0 items=0 queued=2', 'F2 the other holder ended completely');
select fail_for('none');
select is(sweep(), 'CALL', 'F2 the next run succeeds');
select is(st('e21'), 'right=0 keys=0 items=0 queued=2', 'F2 the next run ends the skipped person');

-- CASE D1 (the sweep against a removal by hand in a session that already has the lock)
select setup();
select hold('e11');
select uninvite('e11');
select uninvite('e21');
insert into res select 'D1', w.* from watch('call app_private.end_uninvited_panels()', 6, $q$delete from app_private.person_rights where user_id = '00000000-0000-0000-0000-000000000e11' and right_name = 'panel'$q$) w;
select is((select r.res from res r where name = 'D1'), 'CALL', 'D1 the sweep call succeeded');
select ok((select joined not like 'err:%' from res where name = 'D1'), 'D1 the removal by hand is not the victim: ' || (select joined from res where name = 'D1'));
select is(has_right('e21'), 0::bigint, 'D1 the other holder ended');
select is(sweep(), 'CALL', 'D1 the sweep after removal succeeded');
select is(has_right('e11'), 0::bigint, 'D1 the right for e11 is removed');

-- CASE D2 (a real deadlock with an e-mail change)
select setup();
select hold('e11');
insert into res select 'D2', w.* from watch($q$update auth.users set email = 'e19@mail.test' where id = '00000000-0000-0000-0000-000000000e11'$q$, 6, $q$select id::text from auth.users where id = '00000000-0000-0000-0000-000000000e11' for share$q$) w;
select is((select r.res from res r where name = 'D2'), 'UPDATE 1', 'D2 the e-mail change does not fail from a deadlock');
select ok((select waited and early and took < 4 from res where name = 'D2'), 'D2 it was a deadlock and not the 5 s limit: ' || (select took from res where name = 'D2'));
select is(has_right('e11'), 1::bigint, 'D2 the right stays until the next run');
select is(sweep(), 'CALL', 'D2 the sweep after deadlock succeeded');
select is(has_right('e11'), 0::bigint, 'D2 the right for e11 is removed');

-- CASE D3 (a real deadlock with an invite removal)
select setup();
select hold('e11');
insert into res select 'D3', w.* from watch($q$delete from app_private.allowlist where email = 'e11@mail.test'$q$, 6, $q$select email from app_private.allowlist where email = 'e11@mail.test' for update$q$) w;
select is((select r.res from res r where name = 'D3'), 'DELETE 1', 'D3 the invite removal does not fail from a deadlock');
select ok((select waited and early and took < 4 from res where name = 'D3'), 'D3 it was a deadlock and not the 5 s limit: ' || (select took from res where name = 'D3'));
select is(has_right('e11'), 1::bigint, 'D3 the right stays until the next run');
select is(sweep(), 'CALL', 'D3 the sweep after deadlock succeeded');
select is(has_right('e11'), 0::bigint, 'D3 the right for e11 is removed');

-- CASE C1 (the hourly cleanup is running when the sweep starts, two holders)
select setup();
select rx('f', $q$update app_private.panel_items set created_at = now() - interval '8 days' where person_uid::text like '00000000-0000-0000-0000-000000000e%'$q$);
select uninvite('e11');
select uninvite('e21');
select rx('a', 'begin');
select rx('a', $q$do $d$ begin perform app_private.cleanup_panel(); end $d$$q$);
insert into res select 'C1', w.* from watch('call app_private.end_uninvited_panels()', 1) w;
select is((select r.res from res r where name = 'C1'), 'CALL', 'C1 the sweep call succeeded');
select ok((select waited from res where name = 'C1'), 'C1 the sweep really met the cleanup');
select is(has_right('e11') + has_right('e21'), 0::bigint, 'C1 both rights are removed');

-- CASE C2 (the sweep waits for e21 while the cleanup starts)
select setup();
select rx('f', $q$update app_private.panel_items set created_at = now() - interval '8 days' where person_uid::text like '00000000-0000-0000-0000-000000000e%'$q$);
select hold('e21');
select uninvite('e11');
select uninvite('e21');
create temp table c2 as select w.* from (select extensions.dblink_send_query('b', 'select pg_sleep(0.5); select app_private.cleanup_panel()::text')) q, lateral (select * from watch('call app_private.end_uninvited_panels()', 2)) w;
select is((select c2.res from c2), 'CALL', 'C2 the sweep succeeded');
create temp table c2b as select string_agg(t.x, ',') as r from extensions.dblink_get_result('b') as t(x text);
select is((select count(*) from c2b), 1::bigint, 'C2 the cleanup session answered');
select lives_ok($q$select * from extensions.dblink_get_result('b') as t(x text)$q$, 'C2 the cleanup did not fail');
select * from extensions.dblink_get_result('b', false) as t(x text);
select is(has_right('e11') + has_right('e21'), 0::bigint, 'C2 both rights are removed');

-- CASE X1 (the e-mail changes to e19 while the invite of e19 is removed; e-mail change first)
select setup();
select rx('f', $q$insert into app_private.allowlist(email) values ('e19@mail.test')$q$);
select rx('a', 'begin');
select rx('a', $q$update auth.users set email = 'e19@mail.test' where id = '00000000-0000-0000-0000-000000000e11'$q$);
insert into res select 'X1', w.* from watch($q$delete from app_private.allowlist where email = 'e19@mail.test'$q$, 1) w;
select is((select r.res from res r where name = 'X1'), 'DELETE 1', 'X1 the delete succeeded');
select is(try_as('e11', $q$public.panel_set_phone_key(decode(repeat('33', 32), 'hex'))$q$), 'err:42501', 'X1 access to the panel is refused already');
select diag('X1 the right before the sweep: ' || has_right('e11'));
select is(sweep(), 'CALL', 'X1 the sweep succeeded');
select is(has_right('e11'), 0::bigint, 'X1 no right survives the next run');

-- CASE X2 (the same two, the removal first)
select setup();
select rx('f', $q$insert into app_private.allowlist(email) values ('e19@mail.test')$q$);
select rx('a', 'begin');
select rx('a', $q$delete from app_private.allowlist where email = 'e19@mail.test'$q$);
insert into res select 'X2', w.* from watch($q$update auth.users set email = 'e19@mail.test' where id = '00000000-0000-0000-0000-000000000e11'$q$, 1) w;
select is((select r.res from res r where name = 'X2'), 'UPDATE 1', 'X2 the update succeeded');
select is(try_as('e11', $q$public.panel_set_phone_key(decode(repeat('33', 32), 'hex'))$q$), 'err:42501', 'X2 access to the panel is refused already');
select diag('X2 the right before the sweep: ' || has_right('e11'));
select is(sweep(), 'CALL', 'X2 the sweep succeeded');
select is(has_right('e11'), 0::bigint, 'X2 no right survives the next run');

select wipe();
select rx('f', $q$do $d$ begin perform cron.alter_job((select jobid from cron.job where jobname = 'panel-right-sweep'), active := true); end $d$$q$);
select * from finish(); rollback;
drop schema qa_sweep cascade;
