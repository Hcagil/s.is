begin; select * from no_plan(); create extension if not exists dblink with schema extensions; 
create function cs() returns text language sql as $$
  select format('host=%s port=%s dbname=%s user=postgres password=postgres',
                host(inet_server_addr()), inet_server_port(), current_database()) $$;
create function rx(c text, q text) returns void language sql as $$ select extensions.dblink_exec(c, q) $$;

select extensions.dblink_connect('f', cs());
select extensions.dblink_connect('a', cs());
select extensions.dblink_connect('b', cs());

-- set timeouts
select rx('a','set lock_timeout = ''5s''');
select rx('a','set statement_timeout = ''20s''');
select rx('b','set lock_timeout = ''5s''');
select rx('b','set statement_timeout = ''20s''');

-- literals
-- ann = '00000000-0000-0000-0000-0000b4d00001'
-- bob = '00000000-0000-0000-0000-0000b4d00002'
-- ann session = 'b4d00000-0000-0000-0000-000000000001'
-- bob session = 'b4d00000-0000-0000-0000-000000000002'
-- emails 'b4d-ann@mail.test', 'b4d-bob@mail.test'

-- cleanup
select rx('f', $q$
  delete from public.conversations c
    where exists (
      select 1 from public.conversation_members m
      where m.conversation_id = c.id
        and m.user_id in ('00000000-0000-0000-0000-0000b4d00001','00000000-0000-0000-0000-0000b4d00002')
    );
  delete from auth.users
    where id in ('00000000-0000-0000-0000-0000b4d00001','00000000-0000-0000-0000-0000b4d00002');
  delete from app_private.allowlist
    where email in ('b4d-ann@mail.test','b4d-bob@mail.test');
$q$);

-- insert users, allowlist, sessions, tag_finds
select rx('f', $q$
  insert into auth.users(id,email,email_confirmed_at,raw_user_meta_data)
    values
      ('00000000-0000-0000-0000-0000b4d00001','b4d-ann@mail.test',now(),'{"full_name":"Ann"}'),
      ('00000000-0000-0000-0000-0000b4d00002','b4d-bob@mail.test',now(),'{"full_name":"Bob"}');
  insert into app_private.allowlist(email)
    values ('b4d-ann@mail.test'), ('b4d-bob@mail.test');
  insert into auth.sessions(id,user_id,created_at,updated_at)
    values
      ('b4d00000-0000-0000-0000-000000000001','00000000-0000-0000-0000-0000b4d00001',now(),now()),
      ('b4d00000-0000-0000-0000-000000000002','00000000-0000-0000-0000-0000b4d00002',now(),now());
  insert into app_private.tag_finds(finder,found_id)
    values
      ('00000000-0000-0000-0000-0000b4d00001','00000000-0000-0000-0000-0000b4d00002');
$q$);

-- activate sessions and publish OLM keys for Ann
select rx('f', $q$
  begin;
  select set_config('request.jwt.claims',
    '{"sub":"00000000-0000-0000-0000-0000b4d00001","role":"authenticated","email":"b4d-ann@mail.test","session_id":"b4d00000-0000-0000-0000-000000000001"}',
    true);
  set local role authenticated;
  select public.activate_session();
  select public.publish_olm_keys(
    rtrim(replace(encode(sha256(convert_to('ann-I', 'UTF8')), 'base64'), E'\n', ''), '='),
    rtrim(replace(encode(sha256(convert_to('ann-S', 'UTF8')), 'base64'), E'\n', ''), '='),
    rtrim(replace(encode(sha512(convert_to('ann', 'UTF8')), 'base64'), E'\n', ''), '='),
    array[
      rtrim(replace(encode(sha256(convert_to('ann1', 'UTF8')), 'base64'), E'\n', ''), '='),
      rtrim(replace(encode(sha256(convert_to('ann2', 'UTF8')), 'base64'), E'\n', ''), '=')
    ],
    rtrim(replace(encode(sha256(convert_to('ann-F', 'UTF8')), 'base64'), E'\n', ''), '=')
  );
  commit;
$q$);

-- activate sessions and publish OLM keys for Bob
select rx('f', $q$
  begin;
  select set_config('request.jwt.claims',
    '{"sub":"00000000-0000-0000-0000-0000b4d00002","role":"authenticated","email":"b4d-bob@mail.test","session_id":"b4d00000-0000-0000-0000-000000000002"}',
    true);
  set local role authenticated;
  select public.activate_session();
  select public.publish_olm_keys(
    rtrim(replace(encode(sha256(convert_to('bob-I', 'UTF8')), 'base64'), E'\n', ''), '='),
    rtrim(replace(encode(sha256(convert_to('bob-S', 'UTF8')), 'base64'), E'\n', ''), '='),
    rtrim(replace(encode(sha512(convert_to('bob', 'UTF8')), 'base64'), E'\n', ''), '='),
    array[
      rtrim(replace(encode(sha256(convert_to('bob1', 'UTF8')), 'base64'), E'\n', ''), '='),
      rtrim(replace(encode(sha256(convert_to('bob2', 'UTF8')), 'base64'), E'\n', ''), '=')
    ],
    rtrim(replace(encode(sha256(convert_to('bob-F', 'UTF8')), 'base64'), E'\n', ''), '=')
  );
  commit;
$q$);

-- Ann starts a chat with Bob and a backup
select rx('f', $q$
  begin;
  select set_config('request.jwt.claims',
    '{"sub":"00000000-0000-0000-0000-0000b4d00001","role":"authenticated","email":"b4d-ann@mail.test","session_id":"b4d00000-0000-0000-0000-000000000001"}',
    true);
  set local role authenticated;
  select public.start_direct_conversation('00000000-0000-0000-0000-0000b4d00002');
  select public.backup_start(
    encode(substring(sha256(convert_to('b4d','UTF8')) from 1 for 16), 'base64')
  );
  commit;
$q$);

-- In this session: create race_chat table and perform checks
create table race_chat as
  select m.conversation_id as id
  from public.conversation_members m
  where m.user_id = '00000000-0000-0000-0000-0000b4d00001';

select is((select count(*) from race_chat), 1::bigint, 'fixture: one chat');
select is((select count(*) from app_private.backup_versions where user_id = '00000000-0000-0000-0000-0000b4d00001'),
          1::bigint, 'fixture: one backup version');

CREATE OR REPLACE FUNCTION mid(n int) RETURNS uuid
LANGUAGE sql AS $$
  SELECT md5('b4d-msg-'||n)::uuid;
$$;

CREATE OR REPLACE FUNCTION newmsg(n int) RETURNS void
LANGUAGE plpgsql AS $$
BEGIN
  PERFORM rx('f',
    format(
      'begin; %s insert into public.messages(id, conversation_id, sender_id, body, ciphertext, olm_type) values (%L, %L, ''00000000-0000-0000-0000-0000b4d00002'', ''🔒 Encrypted message'', ''AAAAAAAAAA'', 0); commit;',
      as_sql('bob'),
      mid(n),
      (SELECT id FROM race_chat)
    )
  );
END;
$$;

CREATE OR REPLACE FUNCTION del_q(kind text, n int) RETURNS text
LANGUAGE sql AS $$
  SELECT CASE kind
           WHEN 'hide' THEN format('select public.hide_message(%L)::text', mid(n))
           WHEN 'everyone' THEN format('select public.delete_message(%L)::text', mid(n))
           WHEN 'chat' THEN format('select public.hide_chat(%L)::text', (SELECT id FROM race_chat))
         END;
$$;

CREATE OR REPLACE FUNCTION as_sql(who text) RETURNS text LANGUAGE sql AS $$
  SELECT format(
    'select set_config(''request.jwt.claims'', %L, true); set local role authenticated;',
    jsonb_build_object(
      'sub', CASE who
              WHEN 'ann' THEN '00000000-0000-0000-0000-0000b4d00001'
              WHEN 'bob' THEN '00000000-0000-0000-0000-0000b4d00002'
            END,
      'role', 'authenticated',
      'email', CASE who
                WHEN 'ann' THEN 'b4d-ann@mail.test'
                WHEN 'bob' THEN 'b4d-bob@mail.test'
              END,
      'session_id', CASE who
                     WHEN 'ann' THEN 'b4d00000-0000-0000-0000-000000000001'
                     WHEN 'bob' THEN 'b4d00000-0000-0000-0000-000000000002'
                   END
    )::text
  );
$$;

CREATE OR REPLACE FUNCTION put_q(n int) RETURNS text LANGUAGE sql AS $$
  SELECT format(
    'select coalesce((select string_agg(result, '','') from public.backup_put(%s, %L::jsonb)), ''none'')',
    (SELECT version FROM app_private.backup_versions WHERE user_id = '00000000-0000-0000-0000-0000b4d00001'),
    jsonb_build_array(
      jsonb_build_object(
        'message', mid(n),
        'kind', 'message',
        'actor', '00000000-0000-0000-0000-000000000000',
        'hash', encode(sha256(convert_to('AAAAAAAAAA','UTF8')),'base64'),
        'data', replace(encode(decode(repeat('ab',40),'hex'),'base64'), E'\n','')
      )
    )::text
  );
$$;

CREATE OR REPLACE FUNCTION race(
  first_who text,
  first_q text,
  second_who text,
  second_q text
) RETURNS text
LANGUAGE plpgsql AS $$
DECLARE
  r1 text;
  r2 text;
  bpid int;
BEGIN
  PERFORM rx('a','begin');
  PERFORM rx('a', as_sql(first_who));
  SELECT t.x INTO r1 FROM extensions.dblink('a', first_q) AS t(x text);

  PERFORM rx('b','begin');
  PERFORM rx('b', as_sql(second_who));
  SELECT t.p INTO bpid FROM extensions.dblink('b', 'select pg_backend_pid()') AS t(p int);
  PERFORM extensions.dblink_send_query('b', second_q);

  FOR i IN 1..100 LOOP
    EXIT WHEN extensions.dblink_is_busy('b') = 0
      OR EXISTS (
        SELECT 1 FROM pg_locks
        WHERE pid = bpid AND NOT granted
      );
    PERFORM pg_sleep(0.1);
  END LOOP;

  PERFORM rx('a','commit');
  SELECT t.x INTO r2 FROM extensions.dblink_get_result('b') AS t(x text);
  PERFORM * FROM extensions.dblink_get_result('b') AS t(x text);
  PERFORM rx('b','commit');

  RETURN coalesce(r1,'') || '/' || coalesce(r2,'');
EXCEPTION WHEN others THEN
  PERFORM extensions.dblink_exec('a','rollback',false);
  PERFORM extensions.dblink_exec('b','rollback',false);
  RETURN 'err:'||sqlstate||' '||sqlerrm;
END;
$$;

-- Unverified names (not in the preamble or task text): conversation_members.joined_at and messages.created_at. Check them against the schema.
select extensions.dblink_connect('c', cs());
select rx('c','set lock_timeout = ''10s''');
select rx('c','set statement_timeout = ''20s''');

create or replace function cleanup_round(first uuid, second uuid) returns text
language plpgsql as $fn$
declare
  chat uuid;
  ver text;
  items jsonb;
  held text;
  r1 text;
  r2 text;
begin
  select id into chat from race_chat;

  perform rx('f', format($q$
    insert into public.conversations(id, title, created_at)
      values
        (%1$L, 'b4d group', now() - interval '200 days'),
        (%2$L, 'b4d group', now() - interval '200 days');
    insert into public.conversation_members(conversation_id, user_id, role, joined_at, history_from, left_at, left_reason)
      select g.id, u.id, 'member', now() - interval '200 days', '-infinity', now() - interval '100 days', 'left'
      from (values (%1$L::uuid), (%2$L::uuid)) as g(id)
      cross join (values ('00000000-0000-0000-0000-0000b4d00001'::uuid), ('00000000-0000-0000-0000-0000b4d00002'::uuid)) as u(id);
    -- locked rows are put in directly: the app's guard refuses a superuser insert
    set session_replication_role = replica;
    insert into public.messages(id, conversation_id, sender_id, body, ciphertext, olm_type, created_at)
      values
        ('11111111-0000-4000-8000-000000000001', %1$L, '00000000-0000-0000-0000-0000b4d00002', '🔒 Encrypted message', 'AAAAAAAAAA', 0, now() - interval '150 days'),
        ('22222222-0000-4000-8000-000000000002', %3$L, '00000000-0000-0000-0000-0000b4d00002', '🔒 Encrypted message', 'AAAAAAAAAA', 0, now()),
        ('33333333-0000-4000-8000-000000000003', %2$L, '00000000-0000-0000-0000-0000b4d00002', '🔒 Encrypted message', 'AAAAAAAAAA', 0, now() - interval '150 days');
    set session_replication_role = origin;
  $q$, first, second, chat));

  select version::text into ver
    from app_private.backup_versions
    where user_id = '00000000-0000-0000-0000-0000b4d00001';

  select jsonb_agg(
    jsonb_build_object(
      'message', m.id,
      'kind', 'message',
      'actor', '00000000-0000-0000-0000-000000000000',
      'hash', encode(sha256(convert_to('AAAAAAAAAA','UTF8')),'base64'),
      'data', replace(encode(decode(repeat('ab',40),'hex'),'base64'), E'\n','')
    )
  ) into items
  from unnest(array[
    '11111111-0000-4000-8000-000000000001',
    '22222222-0000-4000-8000-000000000002',
    '33333333-0000-4000-8000-000000000003'
  ]::uuid[]) as m(id);

  perform rx('a','begin');
  select t.x into held
    from extensions.dblink('a', 'select id::text from public.messages where id = ''22222222-0000-4000-8000-000000000002'' for update') as t(x text);

  perform rx('b','begin');
  perform rx('b', as_sql('ann'));
  perform extensions.dblink_send_query('b', format(
    'select coalesce(string_agg(result, '','' order by message), ''none'') from public.backup_put(%s, %L::jsonb)',
    ver, items::text));
  perform pg_sleep(1);

  perform extensions.dblink_send_query('c', 'select app_private.cleanup_empty_groups(50)::text');
  perform pg_sleep(1.5);

  perform rx('a','commit');

  begin
    select t.x into r1 from extensions.dblink_get_result('b') as t(x text);
  exception when others then
    r1 := 'err:'||sqlstate||' '||sqlerrm;
  end;
  -- b must commit before the job can finish: it holds the message locks
  begin
    perform * from extensions.dblink_get_result('b') as t(x text);
  exception when others then
    r1 := coalesce(r1,'')||' err:'||sqlstate||' '||sqlerrm;
  end;
  begin
    perform rx('b','commit');
  exception when others then
    r1 := coalesce(r1,'')||' err:'||sqlstate||' '||sqlerrm;
  end;
  begin
    select t.x into r2 from extensions.dblink_get_result('c') as t(x text);
  exception when others then
    r2 := 'err:'||sqlstate||' '||sqlerrm;
  end;

  begin
    perform * from extensions.dblink_get_result('c') as t(x text);
  exception when others then
    r2 := coalesce(r2,'')||' err:'||sqlstate||' '||sqlerrm;
  end;


  perform rx('f', format($q$
    delete from public.messages
      where id in ('11111111-0000-4000-8000-000000000001',
                   '22222222-0000-4000-8000-000000000002',
                   '33333333-0000-4000-8000-000000000003');
    delete from public.conversations where id in (%1$L, %2$L);
  $q$, first, second));

  return 'put='||coalesce(r1,'null')||' job='||coalesce(r2,'null');
end;
$fn$;

create temp table rr(name text, out text);

insert into rr select 'A', cleanup_round('00000000-0000-4000-8000-00000000000a', '00000000-0000-4000-8000-00000000000b');
insert into rr select 'B', cleanup_round('00000000-0000-4000-8000-00000000000b', '00000000-0000-4000-8000-00000000000a');

select diag(name||' '||out) from rr;

select is((select count(*) from rr where out like '%40P01%' or out ilike '%deadlock%'),
          0::bigint, 'cleanup job and backup_put at once: no deadlock');

select ok((select count(*) = 2
                  and bool_and(out like 'put=% job=%' and out not like '%err%' and out not like '%null%')
             from rr),
          'cleanup job and backup_put at once: both return a result');

select extensions.dblink_disconnect('c');
-- Clean up connections and data
SELECT extensions.dblink_disconnect('a');
SELECT extensions.dblink_disconnect('b');

SELECT rx('f',
  format(
    'DELETE FROM public.conversations WHERE id = %L; ' ||
    'DELETE FROM auth.users WHERE id IN (''00000000-0000-0000-0000-0000b4d00001'', ''00000000-0000-0000-0000-0000b4d00002''); ' ||
    'DELETE FROM app_private.allowlist WHERE email IN (''b4d-ann@mail.test'', ''b4d-bob@mail.test'');',
    (SELECT id FROM race_chat)
  )
);

SELECT extensions.dblink_disconnect('f');

SELECT is(
  (SELECT COUNT(*) FROM auth.users WHERE id IN ('00000000-0000-0000-0000-0000b4d00001','00000000-0000-0000-0000-0000b4d00002')),
  0::bigint,
  'committed fixtures removed'
);

SELECT * FROM finish();
ROLLBACK;
