-- =============================================================================
-- CraftHive – 17: Automatic deletion of Verified Maker ID photos
-- (Data Privacy Act of 2012, RA 10173: keep personal data no longer than needed)
-- Run after 01–16, in Supabase → SQL Editor. Safe to run more than once.
--
-- What was wrong (found 10 December 2026):
-- 1. Two dates that drifted apart. The app, the admin screens and the dashboard
--    show seller.id_purge_date, but the nightly job only deletes what is queued
--    in private_file_purge, and only review_verification() wrote both. Any
--    other change never reached the queue: the seeded makers' IDs were never
--    queued, and a live ID whose purge date was set to 1 December was still in
--    Storage (queued for 9 January) while the app told its maker it was deleted.
-- 2. Deleting an account (auth.users → users → seller, on delete cascade)
--    removed the rows pointing at the ID and portfolio photos, but not the
--    photos: they stayed in Storage with nothing pointing at them.
-- 3. An ID uploaded but never sent (the app closed or lost its connection
--    before submit_verification) was never deleted either.
--
-- What this file does:
-- A. A trigger on seller makes seller.id_image_path + id_purge_date the one
--    source of truth. Whatever changes them (the app's functions, the table
--    editor, a seed, an account deletion) now updates the queue as well.
-- B. A trigger on seller_portfolio_image queues work photos that are removed.
-- C. sync_private_file_purge() repairs the queue from the seller table and
--    queues verification photos that nothing points to. It runs once at the
--    end of this file (catching up on everything above), every night five
--    minutes before the purge, and at the start of every purge run.
-- D. Every purge run is recorded in private_file_purge_run, as proof that the
--    deletion happens (accountability, RA 10173 section 21).
--
-- After running this file, redeploy the Edge Function:
--   supabase functions deploy purge-private-files --no-verify-jwt
-- Until then the nightly job in part E still keeps the queue right, and the
-- old function deletes what is due.
-- =============================================================================

-- New reasons a file can be queued for.
alter table public.private_file_purge drop constraint if exists private_file_purge_reason_check;
alter table public.private_file_purge add constraint private_file_purge_reason_check check (reason in (
  'seller_id',          -- ID photo, on seller.id_purge_date (30 days after the decision)
  'id_replaced',        -- an older ID photo, after a new application
  'id_removed',         -- seller.id_image_path was cleared by hand
  'portfolio_replaced', -- work photos left out of a new application
  'portfolio_removed',  -- a work photo row was deleted
  'account_deleted',    -- the maker's account was deleted
  'orphan'              -- a verification photo nothing points to (never sent)
));

-- How long an upload may wait for submit_verification before it counts as an orphan.
create or replace function public.orphan_grace()
returns interval language sql immutable set search_path = '' as $$ select interval '1 day' $$;

-- ---------------------------------------------------------------------------
-- A. seller → queue
-- ---------------------------------------------------------------------------
create or replace function public._seller_id_purge_sync()
returns trigger language plpgsql security definer set search_path = ''
as $$
declare
  v_old    text;
  v_reason text;
begin
  -- 1. An ID photo that is no longer the maker's current one: delete it the
  --    next night. Skipped when the purge job itself just deleted it (it
  --    clears id_image_path right after marking the file purged).
  if tg_op = 'DELETE' then
    v_old := old.id_image_path;
    v_reason := 'account_deleted';
  elsif tg_op = 'UPDATE' then
    if old.id_image_path is distinct from new.id_image_path then
      v_old := old.id_image_path;
      v_reason := case when new.id_image_path is null then 'id_removed' else 'id_replaced' end;
    end if;
  end if;

  if v_old is not null and not exists (
       select 1 from public.private_file_purge f where f.path = v_old and f.purged_at is not null) then
    insert into public.private_file_purge as f (path, purge_on, reason)
    values (v_old, current_date, v_reason)
    on conflict (path) do update set purge_on = least(f.purge_on, excluded.purge_on), reason = excluded.reason;
  end if;

  if tg_op = 'DELETE' then
    return old;
  end if;

  -- 2. The current ID photo follows seller.id_purge_date exactly.
  if new.id_image_path is not null then
    if new.id_purge_date is not null then
      -- Reviewed: delete it on the date the maker and the admins are shown.
      insert into public.private_file_purge as f (path, purge_on, reason)
      values (new.id_image_path, new.id_purge_date, 'seller_id')
      on conflict (path) do update
        set purge_on = excluded.purge_on, reason = 'seller_id', purged_at = null
        where f.purge_on is distinct from excluded.purge_on or f.reason <> 'seller_id' or f.purged_at is not null;
    else
      -- Waiting for review: the admins still need it.
      delete from public.private_file_purge f where f.path = new.id_image_path and f.purged_at is null;
    end if;
  end if;
  return new;
end;
$$;

drop trigger if exists seller_id_purge_sync on public.seller;
create trigger seller_id_purge_sync
  after insert or update of id_image_path, id_purge_date or delete on public.seller
  for each row execute function public._seller_id_purge_sync();

-- ---------------------------------------------------------------------------
-- B. seller_portfolio_image → queue
--    submit_verification() deletes and re-adds the rows it keeps, then takes
--    the kept photos off the queue again, so only dropped photos are deleted.
-- ---------------------------------------------------------------------------
create or replace function public._portfolio_purge_on_delete()
returns trigger language plpgsql security definer set search_path = ''
as $$
begin
  perform public._queue_purge(old.image_path, current_date, 'portfolio_removed');
  return old;
end;
$$;

drop trigger if exists portfolio_purge_on_delete on public.seller_portfolio_image;
create trigger portfolio_purge_on_delete
  after delete on public.seller_portfolio_image
  for each row execute function public._portfolio_purge_on_delete();

-- ---------------------------------------------------------------------------
-- C. Repair and catch up (service role and the nightly job only)
-- ---------------------------------------------------------------------------
create or replace function public.sync_private_file_purge()
returns jsonb language plpgsql security definer set search_path = ''
as $$
declare
  v_ids     int;
  v_waiting int;
  v_orphans int;
begin
  -- 1. Every reviewed ID still on file is queued for exactly its seller.id_purge_date.
  with up as (
    insert into public.private_file_purge as f (path, purge_on, reason)
    select distinct on (s.id_image_path) s.id_image_path, s.id_purge_date, 'seller_id'
    from public.seller s
    where s.id_image_path is not null and s.id_purge_date is not null
    order by s.id_image_path, s.id_purge_date
    on conflict (path) do update
      set purge_on = excluded.purge_on, reason = 'seller_id', purged_at = null
      where f.purge_on is distinct from excluded.purge_on or f.reason <> 'seller_id' or f.purged_at is not null
    returning 1)
  select count(*) into v_ids from up;

  -- 2. IDs waiting for review are not deleted while the admins still need them.
  with del as (
    delete from public.private_file_purge f
    using public.seller s
    where f.path = s.id_image_path and s.id_purge_date is null and f.purged_at is null
    returning 1)
  select count(*) into v_waiting from del;

  -- 3. Verification photos nothing points to: uploads that were never sent,
  --    and photos of deleted accounts.
  with orphan as (
    select o.name from storage.objects o
    where o.bucket_id = 'private-files'
      and (storage.foldername(o.name))[2] = 'verification'
      and o.created_at < now() - public.orphan_grace()
      and not exists (select 1 from public.seller s where s.id_image_path = o.name)
      and not exists (select 1 from public.seller_portfolio_image p where p.image_path = o.name)
      and not exists (select 1 from public.private_file_purge f where f.path = o.name and f.purged_at is null)
  ), up as (
    insert into public.private_file_purge as f (path, purge_on, reason)
    select o.name, current_date, 'orphan' from orphan o
    on conflict (path) do update set purge_on = current_date, reason = 'orphan', purged_at = null
    returning 1)
  select count(*) into v_orphans from up;

  return jsonb_build_object('ids_requeued', v_ids, 'waiting_unqueued', v_waiting, 'orphans_queued', v_orphans);
end;
$$;

-- ---------------------------------------------------------------------------
-- D. Record of each purge run (kept for one year)
-- ---------------------------------------------------------------------------
create table if not exists public.private_file_purge_run (
  run_id  bigint generated always as identity primary key,
  ran_at  timestamptz not null default now(),
  queued  jsonb,                     -- what sync_private_file_purge() changed
  due     int not null default 0,    -- files that were due
  purged  int not null default 0,    -- files deleted and marked purged
  failed  int not null default 0,    -- files left queued for the next night
  error   varchar(300)
);
alter table public.private_file_purge_run enable row level security;
-- No policies: only the functions below and the service role touch this table.

create or replace function public.log_private_file_purge_run(p_queued jsonb, p_due int, p_purged int, p_failed int, p_error text default null)
returns void language plpgsql security definer set search_path = ''
as $$
begin
  insert into public.private_file_purge_run (queued, due, purged, failed, error)
  values (p_queued, coalesce(p_due, 0), coalesce(p_purged, 0), coalesce(p_failed, 0), left(p_error, 300));
  delete from public.private_file_purge_run where ran_at < now() - interval '1 year';
end;
$$;

revoke execute on function public._seller_id_purge_sync(), public._portfolio_purge_on_delete(),
  public.sync_private_file_purge(), public.log_private_file_purge_run(jsonb, int, int, int, text)
  from public, anon, authenticated;
grant execute on function public.sync_private_file_purge(),
  public.log_private_file_purge_run(jsonb, int, int, int, text) to service_role;

-- ---------------------------------------------------------------------------
-- E. Nightly repair, five minutes before the purge job from 16_security_fixes.sql
--    (19:05 UTC = 3:05 AM Philippine time).
-- ---------------------------------------------------------------------------
select cron.unschedule('sync-private-file-purge') where exists (select 1 from cron.job where jobname = 'sync-private-file-purge');
select cron.schedule('sync-private-file-purge', '5 19 * * *', $cron$ select public.sync_private_file_purge(); $cron$);

-- ---------------------------------------------------------------------------
-- F. Catch up now. IDs whose date has passed are deleted at the next purge run.
-- ---------------------------------------------------------------------------
select public.sync_private_file_purge();

-- To check (SQL Editor):
--   select s.id_purge_date, f.purge_on, f.purged_at from public.seller s
--     left join public.private_file_purge f on f.path = s.id_image_path
--    where s.id_image_path is not null;          -- the two dates always match
--   select * from public.private_file_purge_run order by ran_at desc limit 10;
