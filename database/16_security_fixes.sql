-- =============================================================================
-- CraftHive – 16: Security fixes (December 2026 review)
-- Run after 01–15, in Supabase → SQL Editor. Safe to run more than once.
--
-- 1. Username log-in no longer reveals emails. email_for_username could be
--    called by anyone, logged in or not, to turn a username into that person's
--    email address. Username log-in now goes through the username-login Edge
--    Function, which does the lookup on the server; the app never sees the email.
-- 2. id_retention_days gets a fixed search_path (Supabase security advisor).
-- 3. The 30-day deletion of Verified Maker ID photos (Data Privacy Act, RA 10173)
--    now actually runs: a daily job calls the purge-private-files Edge Function.
--    The job's secret is generated here and kept in Vault, so nobody has to copy
--    it by hand; the function checks it with purge_secret_matches().
-- =============================================================================

-- 1. Close the public email lookup (the username-login Edge Function uses the
--    service role and reads public.users directly).
revoke execute on function public.email_for_username(text) from public, anon, authenticated;

-- 2. Fixed search_path.
alter function public.id_retention_days() set search_path = '';

-- 3a. The purge function asks the database whether the caller's secret is right.
create or replace function public.purge_secret_matches(p_secret text)
returns boolean language sql stable security definer set search_path = ''
as $$
  select coalesce(p_secret, '') <> '' and exists (
    select 1 from vault.decrypted_secrets s
    where s.name = 'purge_cron_secret' and s.decrypted_secret = p_secret);
$$;
revoke execute on function public.purge_secret_matches(text) from public, anon, authenticated;
grant execute on function public.purge_secret_matches(text) to service_role;

-- 3b. Vault secrets for the daily job (created once; never printed).
do $$
begin
  if not exists (select 1 from vault.secrets where name = 'purge_cron_secret') then
    perform vault.create_secret(encode(extensions.gen_random_bytes(32), 'hex'), 'purge_cron_secret',
      'x-cron-secret header for the purge-private-files Edge Function');
  end if;
  if not exists (select 1 from vault.secrets where name = 'project_url') then
    perform vault.create_secret('https://cylnldryczotoagaxwvw.supabase.co', 'project_url',
      'Supabase project URL, used by scheduled jobs');
  end if;
end $$;

-- 3c. Every day at 19:15 UTC (3:15 AM Philippine time).
select cron.unschedule('purge-private-files') where exists (select 1 from cron.job where jobname = 'purge-private-files');
select cron.schedule('purge-private-files', '15 19 * * *', $cron$
  select net.http_post(
    url     := (select decrypted_secret from vault.decrypted_secrets where name = 'project_url') || '/functions/v1/purge-private-files',
    headers := jsonb_build_object('Content-Type', 'application/json',
                 'x-cron-secret', (select decrypted_secret from vault.decrypted_secrets where name = 'purge_cron_secret')),
    body    := '{}'::jsonb);
$cron$);
