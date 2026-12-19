begin;
select plan(12);

-- helpers
create or replace function test_as(uid uuid, sid text) returns void language plpgsql as $$
begin
  perform set_config('request.jwt.claims', json_build_object('sub', uid, 'role', 'authenticated', 'email', (select email from auth.users where id = uid), 'session_id', sid)::text, true);
  execute 'set local role authenticated';
end $$;
create or replace function try_exec(stmt text) returns text language plpgsql security invoker as $$
declare n bigint;
begin execute stmt; get diagnostics n = row_count; return 'ok:' || n;
exception when others then return 'err:' || sqlstate; end $$;
create or replace function bytes(n int) returns bytea language sql immutable as $$ select decode(repeat('ab', n), 'hex') $$;
create or replace function k(c text) returns bytea language sql immutable as $$ select decode(repeat(c, 32), 'hex') $$;
grant execute on function try_exec(text), bytes(int), k(text) to authenticated, anon;

-- users
insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data) values
 ('00000000-0000-0000-0000-0000000a3001','own@mail.test',now(),'{"full_name":"Own"}'),
 ('00000000-0000-0000-0000-0000000a3003','brg@mail.test',now(),'{"full_name":"Brg"}'),
 ('00000000-0000-0000-0000-0000000a3004','mem@mail.test',now(),'{"full_name":"Mem"}'),
 ('00000000-0000-0000-0000-0000000a3005','revoked@mail.test',now(),'{"full_name":"Rev"}'),
 ('00000000-0000-0000-0000-0000000a3006','nal@mail.test',now(),'{"full_name":"Nal"}');

-- allowlist
insert into app_private.allowlist(email) values ('own@mail.test'),('brg@mail.test'),('mem@mail.test');

-- owners
insert into app_private.owners(user_id) values ('00000000-0000-0000-0000-0000000a3001');

-- bridge
insert into app_private.admin_view_bridge(user_id) values ('00000000-0000-0000-0000-0000000a3003');

-- sessions
insert into auth.sessions (id,user_id,created_at,updated_at) values
 ('a3000000-0000-0000-0000-00000000000a','00000000-0000-0000-0000-0000000a3001', now(), now()),
 ('a3000000-0000-0000-0000-00000000000c','00000000-0000-0000-0000-0000000a3003', now(), now()),
 ('a3000000-0000-0000-0000-00000000000d','00000000-0000-0000-0000-0000000a3004', now(), now()),
 ('a3000000-0000-0000-0000-00000000000e','00000000-0000-0000-0000-0000000a3005', now(), now()),
 ('a3000000-0000-0000-0000-00000000000f','00000000-0000-0000-0000-0000000a3006', now(), now());

-- activate sessions
select test_as('00000000-0000-0000-0000-0000000a3001','a3000000-0000-0000-0000-00000000000a'); select public.activate_session(); reset role;
select test_as('00000000-0000-0000-0000-0000000a3003','a3000000-0000-0000-0000-00000000000c'); select public.activate_session(); reset role;
select test_as('00000000-0000-0000-0000-0000000a3004','a3000000-0000-0000-0000-00000000000d'); select public.activate_session(); reset role;
select test_as('00000000-0000-0000-0000-0000000a3005','a3000000-0000-0000-0000-00000000000e'); select public.activate_session(); reset role;
select test_as('00000000-0000-0000-0000-0000000a3006','a3000000-0000-0000-0000-00000000000f'); select public.activate_session(); reset role;

-- helper functions
create function as_own() returns void language sql as $$ select test_as('00000000-0000-0000-0000-0000000a3001','a3000000-0000-0000-0000-00000000000a') $$;
create function as_brg() returns void language sql as $$ select test_as('00000000-0000-0000-0000-0000000a3003','a3000000-0000-0000-0000-00000000000c') $$;
create function as_mem() returns void language sql as $$ select test_as('00000000-0000-0000-0000-0000000a3004','a3000000-0000-0000-0000-00000000000d') $$;
create function as_rev() returns void language sql as $$ select test_as('00000000-0000-0000-0000-0000000a3005','a3000000-0000-0000-0000-00000000000e') $$;
create function as_nal() returns void language sql as $$ select test_as('00000000-0000-0000-0000-0000000a3006','a3000000-0000-0000-0000-00000000000f') $$;
grant execute on function as_own(), as_brg(), as_mem(), as_rev(), as_nal() to authenticated;

-- set keys
select as_own(); select public.admin_view_set_phone_key(k('11')); reset role;
select as_brg(); select public.admin_view_bridge_set_key(k('cc')); reset role;

reset role;
delete from app_private.admin_view_calls;
select as_brg();

select is(
  (
    select array_agg(
      try_exec(
        format(
          $f$select public.admin_view_bridge_notify('status',1,%s,bytes(1073))$f$,
          g
        )
      )
      order by g
    )
    from generate_series(1,12) g
  ),
  array_fill('ok:1'::text, array[12]),
  'twelve calls in an hour are fine'
);

select is(
  try_exec(
    format(
      $f$select public.admin_view_bridge_notify('status',1,%s,bytes(1073))$f$,
      13
    )
  ),
  'err:RLMT1',
  'the 13th call in an hour is refused'
);

select is(
  try_exec(
    format(
      $f$select public.admin_view_bridge_notify('status',1,%s,bytes(1073))$f$,
      13
    )
  ),
  'err:RLMT1',
  'still refused'
);

reset role;
update app_private.admin_view_calls
set called_at = now() - interval '61 minutes'
where ctid = (select min(ctid) from app_private.admin_view_calls);
select as_brg();

select is(
  try_exec(
    format(
      $f$select public.admin_view_bridge_notify('status',1,%s,bytes(1073))$f$,
      13
    )
  ),
  'ok:1',
  'a call older than an hour is not counted'
);

select is(
  try_exec(
    format(
      $f$select public.admin_view_bridge_notify('status',1,%s,bytes(1073))$f$,
      14
    )
  ),
  'err:RLMT1',
  'the cap holds again at twelve in the hour'
);

reset role;
select is(
  (select count(*) from app_private.admin_view_calls where kind = 'bridge_note' and called_at > now() - interval '1 hour'),
  12::bigint,
  'twelve counted calls in the hour'
);
reset role;
delete from app_private.admin_view_calls;
select as_brg();
select is(try_exec('select public.admin_view_bridge_notify(''status'',1,14,bytes(1073))'), 'ok:1', 'a note at epoch 1 n=14');
reset role;

select as_own();
select public.admin_view_set_phone_key(k('12'));
reset role;

select is((select epoch from app_private.admin_view_keys), 2, 'the owner re-key made epoch 2');

select as_brg();
select is(try_exec('select public.admin_view_bridge_notify(''status'',2,1,bytes(1073))'), 'ok:1', 'after the owner re-key n=1 is fine');
select is(try_exec('select public.admin_view_bridge_notify(''status'',1,6,bytes(1073))'), 'err:22023', 'the old epoch is refused');
reset role;

select as_brg();
select public.admin_view_bridge_set_key(k('dd'));
reset role;

select is((select epoch from app_private.admin_view_keys), 3, 'the bridge re-key made epoch 3');

select as_brg();
select is(try_exec('select public.admin_view_bridge_notify(''status'',3,1,bytes(1073))'), 'ok:1', 'after the bridge re-key n=1 is fine');
reset role;
select * from finish(); rollback;
