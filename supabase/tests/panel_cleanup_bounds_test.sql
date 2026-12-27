begin;
select plan(5);

-- Setup user
insert into auth.users(id,email,email_confirmed_at,raw_user_meta_data)
values('00000000-0000-0000-0000-000000000d21','d21@sis.test',now(),'{}');

-- A) panel_items
insert into app_private.panel_items(person_uid,dir,epoch,seq,body,created_at)
values
('00000000-0000-0000-0000-000000000d21','down',1,1,decode(repeat('ab',1073),'hex'),now()-interval '7 days'+interval '1 second'),
('00000000-0000-0000-0000-000000000d21','down',1,2,decode(repeat('ab',1073),'hex'),now()-interval '7 days'),
('00000000-0000-0000-0000-000000000d21','down',1,3,decode(repeat('ab',1073),'hex'),now()-interval '7 days'-interval '1 second');

-- B) panel_calls
insert into app_private.panel_calls(person_uid,kind,called_at)
values
('00000000-0000-0000-0000-000000000d21','link',now()-interval '24 hours'-interval '1 second'),
('00000000-0000-0000-0000-000000000d21','link',now()-interval '24 hours'),
('00000000-0000-0000-0000-000000000d21','link',now()-interval '24 hours'+interval '1 second');

-- C) storage.objects for two buckets
insert into storage.objects(bucket_id,name,owner_id,metadata,created_at)
values
('panel-files','00000000-0000-0000-0000-000000000d21/before','00000000-0000-0000-0000-000000000d21','{"size":3}',now()-interval '7 days'+interval '1 second'),
('panel-files','00000000-0000-0000-0000-000000000d21/at','00000000-0000-0000-0000-000000000d21','{"size":3}',now()-interval '7 days'),
('panel-files','00000000-0000-0000-0000-000000000d21/after','00000000-0000-0000-0000-000000000d21','{"size":3}',now()-interval '7 days'-interval '1 second'),
('panel-pictures','00000000-0000-0000-0000-000000000d21/before','00000000-0000-0000-0000-000000000d21','{"size":3}',now()-interval '7 days'+interval '1 second'),
('panel-pictures','00000000-0000-0000-0000-000000000d21/at','00000000-0000-0000-0000-000000000d21','{"size":3}',now()-interval '7 days'),
('panel-pictures','00000000-0000-0000-0000-000000000d21/after','00000000-0000-0000-0000-000000000d21','{"size":3}',now()-interval '7 days'-interval '1 second');

-- Insert test rows for panel_notes bounds
insert into app_private.panel_notes(person_uid,created_at)
values
('00000000-0000-0000-0000-000000000d21', now()-interval '1 hour'+interval '1 second'),
('00000000-0000-0000-0000-000000000d21', now()-interval '1 hour'),
('00000000-0000-0000-0000-000000000d21', now()-interval '1 hour'-interval '1 second');

-- Run cleanup
select app_private.cleanup_panel();

-- Verify panel_notes cleanup
select is(
  (select count(*)::int from app_private.panel_notes where person_uid='00000000-0000-0000-0000-000000000d21'),
  2,
  'panel_notes: rows older than 1 hour are removed, one second before and exactly at the limit stay'
);

-- A) Verify remaining panel_items
select is(
  (select string_agg(seq::text, ',' order by seq)
   from app_private.panel_items
   where person_uid='00000000-0000-0000-0000-000000000d21' and dir='down' and epoch=1),
  '1,2',
  'panel_items: rows older than 7 days are removed, exactly at limit stay'
);

-- B) Verify remaining panel_calls
select is(
  (select count(*)::int from app_private.panel_calls
   where person_uid='00000000-0000-0000-0000-000000000d21' and kind='link'),
  2,
  'panel_calls: rows older than 24h are removed, exactly at limit stay'
);

-- C) Verify storage_removal_queue entries
select is(
  (select string_agg(path, ',' order by path)
   from app_private.storage_removal_queue
   where bucket='panel-files' and path like '00000000-0000-0000-0000-000000000d21/%'),
  '00000000-0000-0000-0000-000000000d21/after',
  'storage_removal_queue: only expired objects queued for panel-files'
);
select is(
  (select string_agg(path, ',' order by path)
   from app_private.storage_removal_queue
   where bucket='panel-pictures' and path like '00000000-0000-0000-0000-000000000d21/%'),
  '00000000-0000-0000-0000-000000000d21/after',
  'storage_removal_queue: only expired objects queued for panel-pictures'
);

select * from finish();
rollback;
