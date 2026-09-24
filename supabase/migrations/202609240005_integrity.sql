alter table public.user_settings drop constraint user_settings_daily_goal_check;
alter table public.user_settings add constraint user_settings_daily_goal_check check(daily_goal>0);
-- One phone may share current-day snapshots to five groups per minute; unchanged
-- historical snapshots are acknowledged locally and are not repeatedly submitted.
create or replace function private.allow_request(op text, maximum integer) returns boolean language plpgsql security definer set search_path = '' as $$
declare n integer; cap integer := case when op='snapshots' then 600 else maximum end;
begin
  if auth.uid() is null then return false; end if;
  insert into private.rate_limits values(auth.uid(),op,date_trunc('hour',now()),1)
    on conflict(user_id,operation,window_start) do update set count=private.rate_limits.count+1 returning count into n;
  return n<=cap;
end $$;
create table private.avatar_gc(name text primary key, marked_at timestamptz not null default now());
create or replace function public.avatar_cleanup_candidates() returns table(name text)
language plpgsql volatile security definer set search_path = '' as $$
declare obj record;
begin
  for obj in select o.name from storage.objects o where o.bucket_id='avatars' and o.created_at<now()-interval '1 day'
    and not exists(select 1 from public.profiles p where p.avatar_path=o.name) limit 1000 for update of o skip locked loop
    insert into private.avatar_gc(name) values(obj.name) on conflict do nothing;
  end loop;
  return query select gc.name from private.avatar_gc gc join storage.objects o on o.name=gc.name and o.bucket_id='avatars' limit 1000;
end $$;
create or replace function public.set_avatar_internal(p_path text) returns void language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null then raise exception 'authentication_required'; end if;
  if p_path is not null then
    perform 1 from storage.objects where bucket_id='avatars' and name=p_path for update;
    if not found or split_part(p_path,'/',1)<>auth.uid()::text then raise exception 'invalid_avatar'; end if;
    if exists(select 1 from private.avatar_gc where name=p_path) then raise exception 'avatar_expired_upload_again'; end if;
  end if;
  update public.profiles set avatar_path=p_path,updated_at=now() where id=auth.uid();
end $$;
-- Keep avatar objects flat and bounded so deletion can always enumerate all bytes.
create function private.can_insert_avatar(path text) returns boolean language sql stable security definer set search_path = '' as $$
 select path ~ ('^'||auth.uid()::text||'/[a-fA-F0-9-]{36}[.]jpg$')
   and (select count(*) from storage.objects where bucket_id='avatars' and (storage.foldername(name))[1]=auth.uid()::text)<20
$$;
revoke all on function private.can_insert_avatar(text) from public;
grant execute on function private.can_insert_avatar(text) to authenticated;
create policy avatar_bounded_paths on storage.objects as restrictive for insert to authenticated
 with check(bucket_id<>'avatars' or private.can_insert_avatar(name));
select cron.schedule('pedometer-avatar-gc-records','45 * * * *', $$delete from private.avatar_gc g where not exists(select 1 from storage.objects o where o.bucket_id='avatars' and o.name=g.name);$$);
