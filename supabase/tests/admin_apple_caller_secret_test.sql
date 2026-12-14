begin;
select plan(13);

delete from vault.secrets where name in ('admin_apple_url','apple_secret');

create temp table q0 as select coalesce(max(id),0) as n from net.http_request_queue;

select vault.create_secret('https://as-test.local/admin-apple','admin_apple_url');

-- 1 no apple_secret
update q0 set n = (select coalesce(max(id),0) from net.http_request_queue);
insert into app_private.admin_jobs(kind,email,email_masked) values ('add','c1@mail.test','c***@m***.test');
select is((select count(*) from net.http_request_queue where id > (select n from q0)), 1::bigint,
          'one request posted');
select ok(not ((select headers from net.http_request_queue where id > (select n from q0)) ? 'x-admin-apple-secret'),
          'no x-admin-apple-secret header');
select is((select url from net.http_request_queue where id > (select n from q0)), 'https://as-test.local/admin-apple',
          'correct URL');
select is((select convert_from(body,'utf8')::jsonb from net.http_request_queue where id > (select n from q0)),
          jsonb_build_object('job_id',(select id from app_private.admin_jobs where email='c1@mail.test')),
          'body contains job_id');

-- 2 create apple_secret
update q0 set n = (select coalesce(max(id),0) from net.http_request_queue);
select vault.create_secret('qa-apple-caller-0001','apple_secret');
insert into app_private.admin_jobs(kind,email,email_masked) values ('add','c2@mail.test','c***@m***.test');
select is((select headers->>'x-admin-apple-secret' from net.http_request_queue where id > (select n from q0)), 'qa-apple-caller-0001',
          'header contains secret value');
select is((select count(*) from net.http_request_queue where id > (select n from q0)), 1::bigint,
          'one request posted');

-- 3 update apple_secret
update q0 set n = (select coalesce(max(id),0) from net.http_request_queue);
select vault.update_secret((select id from vault.secrets where name='apple_secret'),'qa-apple-caller-0002');
insert into app_private.admin_jobs(kind,email,email_masked) values ('add','c3@mail.test','c***@m***.test');
select is((select headers->>'x-admin-apple-secret' from net.http_request_queue where id > (select n from q0)), 'qa-apple-caller-0002',
          'header updated to new secret');

-- 4 delete apple_secret
update q0 set n = (select coalesce(max(id),0) from net.http_request_queue);
delete from vault.secrets where name='apple_secret';
insert into app_private.admin_jobs(kind,email,email_masked) values ('add','c4@mail.test','c***@m***.test');
select is((select count(*) from net.http_request_queue where id > (select n from q0)), 1::bigint,
          'one request posted');
select ok(not ((select headers from net.http_request_queue where id > (select n from q0)) ? 'x-admin-apple-secret'),
          'no header when secret missing');

-- 5 delete admin_apple_url
update q0 set n = (select coalesce(max(id),0) from net.http_request_queue);
select vault.create_secret('qa-apple-caller-0004','apple_secret');
delete from vault.secrets where name='admin_apple_url';
select lives_ok($$insert into app_private.admin_jobs(kind,email,email_masked) values ('add','c5@mail.test','c***@m***.test')$$,
          'insert still succeeds without URL');
select is((select count(*) from net.http_request_queue where id > (select n from q0)), 0::bigint,
          'no request posted');

-- 6 invalid URL
update q0 set n = (select coalesce(max(id),0) from net.http_request_queue);
select vault.create_secret('not a url','admin_apple_url');
select lives_ok($$insert into app_private.admin_jobs(kind,email,email_masked) values ('add','c6@mail.test','c***@m***.test')$$,
          'insert succeeds with invalid URL');
select is((select state from app_private.admin_jobs where email='c6@mail.test'),'pending',
          'job remains pending');

select * from finish();
rollback;
