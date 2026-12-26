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

-- Second half of the pgTAP test

-- Run the six scenarios
SELECT newmsg(1);
SELECT is(
  race('ann', del_q('hide',1), 'ann', put_q(1)),
  '/refused',
  'n=1 race(ann, hide, ann, put_q(1)) -> /refused'
);
SELECT is(
  (SELECT COUNT(*) FROM app_private.backup_rows WHERE message_id = mid(1)),
  0::bigint,
  'n=1 backup_rows count'
);

SELECT newmsg(2);
SELECT is(
  race('ann', put_q(2), 'ann', del_q('hide',2)),
  'saved/',
  'n=2 race(ann, put_q(2), ann, hide) -> saved/'
);
SELECT is(
  (SELECT COUNT(*) FROM app_private.backup_rows WHERE message_id = mid(2)),
  0::bigint,
  'n=2 backup_rows count'
);

SELECT newmsg(3);
SELECT is(
  race('bob', del_q('everyone',3), 'ann', put_q(3)),
  '/refused',
  'n=3 race(bob, everyone, ann, put_q(3)) -> /refused'
);
SELECT is(
  (SELECT COUNT(*) FROM app_private.backup_rows WHERE message_id = mid(3)),
  0::bigint,
  'n=3 backup_rows count'
);

SELECT newmsg(4);
SELECT is(
  race('ann', put_q(4), 'bob', del_q('everyone',4)),
  'saved/',
  'n=4 race(ann, put_q(4), bob, everyone) -> saved/'
);
SELECT is(
  (SELECT COUNT(*) FROM app_private.backup_rows WHERE message_id = mid(4)),
  0::bigint,
  'n=4 backup_rows count'
);

SELECT newmsg(5);
SELECT is(
  race('ann', del_q('chat',5), 'ann', put_q(5)),
  '/refused',
  'n=5 race(ann, chat, ann, put_q(5)) -> /refused'
);
SELECT is(
  (SELECT COUNT(*) FROM app_private.backup_rows WHERE message_id = mid(5)),
  0::bigint,
  'n=5 backup_rows count'
);

SELECT newmsg(6);
SELECT is(
  race('ann', put_q(6), 'ann', del_q('chat',6)),
  'saved/',
  'n=6 race(ann, put_q(6), ann, chat) -> saved/'
);
SELECT is(
  (SELECT COUNT(*) FROM app_private.backup_rows WHERE message_id = mid(6)),
  0::bigint,
  'n=6 backup_rows count'
);

-- A message committed after put has taken its first locks, deleted for everyone while put runs.
create function late() returns text language plpgsql as $f$
declare na int; nb int; la uuid; lb uuid; ver bigint; bpid int; res text; q text; rows jsonb;
begin
  if mid(71) < mid(72) then
    na := 71; nb := 72;
  else
    na := 72; nb := 71;
  end if;
  la := mid(na);
  lb := mid(nb);
  select version into ver from app_private.backup_versions where user_id = '00000000-0000-0000-0000-0000b4d00001';
  perform newmsg(na);
  perform extensions.dblink_connect('h', cs());
  perform rx('h','begin');
  perform rx('h', format('insert into app_private.backup_rows(user_id,version,message_id,actor,kind,hash,data,saved_at) values (%L,%s,%L,%L,''message'',decode(repeat(''ab'',32),''hex''),decode(repeat(''ab'',40),''hex''),now())', '00000000-0000-0000-0000-0000b4d00001', ver, la, '00000000-0000-0000-0000-000000000000'));
  rows := jsonb_build_array(
    jsonb_build_object(
      'message', la,
      'kind', 'message',
      'actor', '00000000-0000-0000-0000-000000000000',
      'hash', encode(sha256(convert_to('AAAAAAAAAA','UTF8')),'base64'),
      'data', replace(encode(decode(repeat('ab',40),'hex'),'base64'),E'\n','')
    ),
    jsonb_build_object(
      'message', lb,
      'kind', 'message',
      'actor', '00000000-0000-0000-0000-000000000000',
      'hash', encode(sha256(convert_to('AAAAAAAAAA','UTF8')),'base64'),
      'data', replace(encode(decode(repeat('ab',40),'hex'),'base64'),E'\n','')
    )
  );
  q := format('select string_agg(result, '','' order by message) from public.backup_put(%s, %L::jsonb)', ver, rows::text);
  perform rx('b','begin');
  perform rx('b', as_sql('ann'));
  select t.p into bpid from extensions.dblink('b','select pg_backend_pid()') as t(p int);
  perform extensions.dblink_send_query('b', q);
  for i in 1..100 loop
    exit when exists(select 1 from pg_locks where pid = bpid and not granted);
    perform pg_sleep(0.1);
  end loop;
  perform newmsg(nb);
  perform rx('a','begin');
  perform rx('a', as_sql('bob'));
  perform t.x from extensions.dblink('a', format('select public.delete_message(%L)::text', lb)) as t(x text);
  perform rx('h','rollback');
  perform pg_sleep(1.0);
  perform rx('a','commit');
  select t.x into res from extensions.dblink_get_result('b') as t(x text);
  perform * from extensions.dblink_get_result('b') as t(x text);
  perform rx('b','commit');
  return res;
exception when others then
  perform extensions.dblink_exec('h','rollback',false); perform extensions.dblink_exec('a','rollback',false); perform extensions.dblink_exec('b','rollback',false);
  return 'err:' || sqlerrm;
end $f$;
select ok(late() in ('saved,saved','saved,refused'), 'late message: put answered for both');
select is((select count(*) from app_private.backup_rows where message_id = greatest(mid(71), mid(72))), 0::bigint, 'late message deleted for everyone while put runs: no row stays');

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
