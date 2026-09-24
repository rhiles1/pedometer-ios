create table public.account_deletion_jobs (
  user_id uuid primary key, encrypted_token text, apple_revoked boolean not null default false,
  created_at timestamptz not null default now()
);
alter table public.account_deletion_jobs enable row level security;
revoke all on public.account_deletion_jobs from anon,authenticated;
grant all on public.account_deletion_jobs to service_role;
create function public.avatar_cleanup_candidates() returns table(name text)
language sql stable security definer set search_path = '' as $$
 select o.name from storage.objects o where o.bucket_id='avatars' and o.created_at<now()-interval '1 day'
 and not exists(select 1 from public.profiles p where p.avatar_path=o.name) limit 1000
$$;
revoke all on function public.avatar_cleanup_candidates() from public,anon,authenticated;
grant execute on function public.avatar_cleanup_candidates() to service_role;
-- PostgREST can omit an optional Swift value when removing a picture.
alter function public.set_avatar(text) rename to set_avatar_internal;
create function public.set_avatar(p_path text default null) returns void language sql security definer set search_path = '' as $$select public.set_avatar_internal(p_path)$$;
revoke all on function public.set_avatar_internal(text),public.set_avatar(text) from public,anon,authenticated;
grant execute on function public.set_avatar(text) to authenticated;

-- Block activity while a durable account deletion is in progress.
create function private.reject_deleting_user() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if exists(select 1 from public.account_deletion_jobs where user_id=auth.uid()) then raise exception 'account_deletion_pending'; end if;
  return new;
end $$;
revoke all on function private.reject_deleting_user() from public;
create trigger reject_profile_during_deletion before insert or update on public.profiles for each row execute function private.reject_deleting_user();
create trigger reject_steps_during_deletion before insert or update on public.group_daily_steps for each row execute function private.reject_deleting_user();
create policy avatar_no_insert_during_deletion on storage.objects as restrictive for insert to authenticated
 with check(bucket_id<>'avatars' or not exists(select 1 from public.account_deletion_jobs where user_id=auth.uid()));
-- The restrictive storage policy uses a projection, not a grant on private jobs.
create function private.is_deleting_self() returns boolean language sql stable security definer set search_path = '' as $$
 select exists(select 1 from public.account_deletion_jobs where user_id=auth.uid())
$$;
revoke all on function private.is_deleting_self() from public;
grant execute on function private.is_deleting_self() to authenticated;
drop policy avatar_no_insert_during_deletion on storage.objects;
create policy avatar_no_insert_during_deletion on storage.objects as restrictive for insert to authenticated with check(bucket_id<>'avatars' or not private.is_deleting_self());

-- Reap low-value attempt counters; the job itself is the retry authority.
-- pg_net scheduler is installed now; real URL/secret are provided separately through Vault.
create extension if not exists pg_net with schema extensions;
select cron.schedule('pedometer-maintenance','35 * * * *', $schedule$
  select net.http_post(
    url := (select decrypted_secret from vault.decrypted_secrets where name='pedometer_maintenance_url'),
    headers := jsonb_build_object('Content-Type','application/json','Authorization','Bearer '||(select decrypted_secret from vault.decrypted_secrets where name='pedometer_maintenance_secret')),
    body := '{}'::jsonb
  ) where exists(select 1 from vault.decrypted_secrets where name='pedometer_maintenance_url')
    and exists(select 1 from vault.decrypted_secrets where name='pedometer_maintenance_secret');
$schedule$);
