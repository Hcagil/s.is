begin;
grant select on auth.users to authenticated;
select plan(15);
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
create or replace function ep(p uuid) returns int language sql security definer as $$ select epoch from app_private.panel_keys where person_uid = p $$;
create or replace function iid(p uuid, d text) returns bigint language sql security definer as $$ select max(id) from app_private.panel_items where person_uid = p and dir = d $$;
create or replace function u(x text) returns uuid language sql immutable as $$ select ('00000000-0000-0000-0000-000000000' || x)::uuid $$;
insert into auth.users (id, email, email_confirmed_at, raw_user_meta_data)
 select u(x), x || '@mail.test', now(), json_build_object('full_name', x)::jsonb from unnest(array['b01','b02','b11','b12','b21','b22','b31']) x;
insert into app_private.allowlist(email) select x || '@mail.test' from unnest(array['b01','b02','b11','b12','b21','b22','b31']) x;
insert into app_private.owners(user_id) values (u('b01'));
insert into app_private.admin_view_bridge(user_id) values (u('b02'));
insert into auth.sessions (id,user_id,created_at,updated_at)
 select ('a1000000-0000-0000-0000-000000000' || x)::uuid, u(x), now(), now() from unnest(array['b01','b02','b11','b12','b21','b22','b31']) x;
create function as_x(x text) returns void language sql as $$ select test_as(u(x), 'a1000000-0000-0000-0000-000000000' || x) $$;
create function as_own() returns void language sql as $$ select as_x('b01') $$;
create function as_obr() returns void language sql as $$ select as_x('b02') $$;
create function as_p1() returns void language sql as $$ select as_x('b11') $$;
create function as_b1() returns void language sql as $$ select as_x('b12') $$;
create function as_p2() returns void language sql as $$ select as_x('b21') $$;
create function as_b2() returns void language sql as $$ select as_x('b22') $$;
create function as_str() returns void language sql as $$ select as_x('b31') $$;
grant execute on function test_as(uuid,text), try_exec(text), bytes(int), k(text), ep(uuid), iid(uuid,text), u(text), as_x(text), as_own(), as_obr(), as_p1(), as_b1(), as_p2(), as_b2(), as_str() to authenticated, anon;
select as_own(); select public.activate_session(); reset role;
select as_obr(); select public.activate_session(); reset role;
select as_p1(); select public.activate_session(); reset role;
select as_b1(); select public.activate_session(); reset role;
select as_p2(); select public.activate_session(); reset role;
select as_b2(); select public.activate_session(); reset role;
select as_str(); select public.activate_session(); reset role;
insert into app_private.panel_people(bridge_uid, person_uid) values (u('b12'), u('b11')), (u('b22'), u('b21'));
insert into app_private.person_rights(user_id, right_name) values (u('b11'),'panel'), (u('b21'),'panel'), (u('b31'),'reports');


CREATE FUNCTION delete_files()
RETURNS void
LANGUAGE plpgsql
SECURITY DEFINER
AS $$
BEGIN
    PERFORM set_config('storage.allow_delete_query', 'true', true);
    DELETE FROM storage.objects WHERE bucket_id LIKE 'panel-%';
    DELETE FROM app_private.storage_removal_queue;
END;
$$;

CREATE FUNCTION f(bucket text, person text, n int, bytes bigint, age interval)
RETURNS void
LANGUAGE sql
SECURITY DEFINER
AS $$
INSERT INTO storage.objects(bucket_id, name, owner_id, metadata, created_at)
VALUES (
    bucket,
    u(person)::text || '/' || md5(bucket || person || n::text),
    u(person)::text,
    jsonb_build_object('size', bytes, 'mimetype', 'application/octet-stream'),
    now() - age
);
$$;

CREATE FUNCTION up(bucket text, person text)
RETURNS text
LANGUAGE sql
VOLATILE
SECURITY DEFINER
AS $$
SELECT format(
    'insert into storage.objects(bucket_id,name,owner_id,metadata) values (%L,%L,(select auth.uid())::text,%L::jsonb)',
    bucket,
    u(person)::text || '/' || md5(random()::text),
    '{"size":3,"mimetype":"application/octet-stream"}'
);
$$;

CREATE FUNCTION q(bucket text, person text)
RETURNS int
LANGUAGE sql
SECURITY DEFINER
AS $$
SELECT count(*)::int
FROM app_private.storage_removal_queue r
WHERE r.bucket = q.bucket
  AND r.path LIKE u(person)::text || '/%';
$$;

GRANT EXECUTE ON FUNCTION delete_files(),
    f(text,text,int,bigint,interval),
    up(text,text),
    q(text,text)
TO authenticated, anon;
-- Case A: new phone key
select as_p1(); select public.panel_set_phone_key(k('01')); reset role; select as_b1(); select public.panel_bridge_set_key(k('02')); reset role;
-- reset and delete
reset role; select delete_files();
-- seed files
select f('panel-pictures','b11',1,20971520,'1 hour');
select f('panel-files','b11',g,20971520,'1 hour') from generate_series(2,5) g;
select f('panel-pictures','b21',6,3,'1 hour');
select f('panel-files','b21',7,3,'1 hour');
-- control before key change
select as_p1(); select is(try_exec(up('panel-pictures','b11')), 'err:42501', 'new phone key: full before'); reset role;
select as_b1(); select is(try_exec(up('panel-files','b11')), 'err:42501', 'new phone key: full before'); reset role;
-- new key
select as_p1(); select public.panel_set_phone_key(k('03')); reset role;
-- check queued counts
select is(q('panel-pictures','b11'), 1, 'new phone key: pictures queued');
select is(q('panel-files','b11'), 4, 'new phone key: files queued');
select is(q('panel-pictures','b21') + q('panel-files','b21'), 0, 'new phone key: other person none');
-- control after key change
select as_p1(); select is(try_exec(up('panel-pictures','b11')), 'ok:1', 'new phone key: upload allowed'); reset role;
select as_b1(); select is(try_exec(up('panel-files','b11')), 'ok:1', 'new phone key: upload allowed'); reset role;

-- Case B: new computer key
-- reset and delete
reset role; select delete_files();
-- seed files
select f('panel-pictures','b11',1,20971520,'1 hour');
select f('panel-files','b11',g,20971520,'1 hour') from generate_series(2,5) g;
select f('panel-pictures','b21',6,3,'1 hour');
select f('panel-files','b21',7,3,'1 hour');
-- control before key change
select as_p1(); select is(try_exec(up('panel-pictures','b11')), 'err:42501', 'new computer key: full before'); reset role;
select as_b1(); select is(try_exec(up('panel-files','b11')), 'err:42501', 'new computer key: full before'); reset role;
-- new key
select as_b1(); select public.panel_bridge_set_key(k('04')); reset role;
-- check queued counts
select is(q('panel-pictures','b11'), 1, 'new computer key: pictures queued');
select is(q('panel-files','b11'), 4, 'new computer key: files queued');
select is(q('panel-pictures','b21') + q('panel-files','b21'), 0, 'new computer key: other person none');
-- control after key change
select as_p1(); select is(try_exec(up('panel-pictures','b11')), 'ok:1', 'new computer key: upload allowed'); reset role;
select as_b1(); select is(try_exec(up('panel-files','b11')), 'ok:1', 'new computer key: upload allowed'); reset role;

-- Case C: cleanup must not count files already waiting for deletion
reset role; select delete_files();
select f('panel-pictures','b11',1,20971520,'1 hour');
select f('panel-files','b11',g,20971520,'1 hour') from generate_series(2,5) g;
select as_p1(); select public.panel_set_phone_key(k('05')); reset role;
select f('panel-files','b11',9,26214400,'1 minute');
select app_private.cleanup_panel();
select is( (select count(*)::int from app_private.storage_removal_queue where path = u('b11')::text || '/' || md5('panel-files' || 'b11' || '9')), 0, 'cleanup keeps a new file when only already queued files fill the cap');

select * from finish();
rollback;
