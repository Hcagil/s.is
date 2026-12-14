-- admin-apple is deployed without JWT: the dispatch trigger now sends a shared secret (Vault 'apple_secret') that the function checks.
-- Until the release step stores that secret the header is left out, which the not-yet-updated function still accepts.
create or replace function app_private.admin_jobs_dispatch() returns trigger
language plpgsql security definer set search_path = '' as $$
declare url text;
  secret text;
begin
  select decrypted_secret into url
    from vault.decrypted_secrets
   where name = 'admin_apple_url';
  select decrypted_secret into secret
    from vault.decrypted_secrets
   where name = 'apple_secret';
  if url is not null then
    perform net.http_post(
      url := url,
      body := jsonb_build_object('job_id', new.id),
      headers := jsonb_build_object('content-type', 'application/json')
        || case when secret is null then '{}'::jsonb
                else jsonb_build_object('x-admin-apple-secret', secret) end,
      timeout_milliseconds := 5000);
  end if;
  return null;
exception when others then
  raise warning 'admin_jobs_dispatch failed';
  return null;
end $$;
revoke all on function app_private.admin_jobs_dispatch() from public, anon, authenticated;
