-- Group photos reuse the private, bounded owner folder and metadata-free JPEG pipeline.
alter table public.groups add column photo_path text;

create function public.get_my_groups_with_photos()
returns table(id uuid,name text,timezone text,owner_id uuid,created_at timestamptz,membership_id uuid,eligible_from date,photo_path text)
language sql stable security definer set search_path = '' as $$
 select g.id,g.name,g.timezone,g.owner_id,g.created_at,m.id,m.eligible_from,g.photo_path
 from public.groups g join public.group_memberships m on m.group_id=g.id
 where m.user_id=auth.uid() and m.ended_at is null order by g.created_at
$$;

create function public.set_group_photo(p_group_id uuid,p_path text default null) returns void
language plpgsql security definer set search_path = '' as $$
begin
 perform 1 from public.groups where id=p_group_id and owner_id=auth.uid() for update;
 if not found then raise exception 'owner_required'; end if;
 if p_path is not null then
   perform 1 from storage.objects where bucket_id='avatars' and name=p_path for update;
   if not found or split_part(p_path,'/',1)<>auth.uid()::text then raise exception 'invalid_photo'; end if;
   if exists(select 1 from private.avatar_gc where name=p_path) then raise exception 'photo_expired_upload_again'; end if;
 end if;
 update public.groups set photo_path=p_path where id=p_group_id;
end $$;

create function private.can_read_group_photo(path text) returns boolean
language sql stable security definer set search_path = '' as $$
 select exists(select 1 from public.groups g where g.photo_path=path and private.is_member(g.id))
$$;
revoke all on function private.can_read_group_photo(text) from public,anon;
grant execute on function private.can_read_group_photo(text) to authenticated;
create policy group_photo_member_read on storage.objects for select to authenticated
 using(bucket_id='avatars' and private.can_read_group_photo(name));

-- Keep referenced group photos; the same object lock/GC marker protects attachment races.
create or replace function public.avatar_cleanup_candidates() returns table(name text)
language plpgsql security definer set search_path = '' as $$
declare obj record;
begin
 for obj in select o.name from storage.objects o where o.bucket_id='avatars' and o.created_at<now()-interval '1 day'
   and not exists(select 1 from public.profiles p where p.avatar_path=o.name)
   and not exists(select 1 from public.groups g where g.photo_path=o.name)
   limit 1000 for update of o skip locked loop
   insert into private.avatar_gc(name) values(obj.name) on conflict do nothing;
 end loop;
 return query select gc.name from private.avatar_gc gc join storage.objects o on o.name=gc.name and o.bucket_id='avatars' limit 1000;
end $$;

create function public.get_group_week_days(p_group_id uuid)
returns table(membership_id uuid,day date,steps bigint,coverage text,eligible boolean)
language plpgsql stable security definer set search_path = '' as $$
declare g public.groups; today date; monday date;
begin
 if not private.is_member(p_group_id) then raise exception 'membership_required'; end if;
 select * into g from public.groups where id=p_group_id;
 today := (now() at time zone g.timezone)::date;
 monday := date_trunc('week',now() at time zone g.timezone)::date;
 return query
 select m.id,(monday+n.i),s.steps,s.coverage,
   (monday+n.i)>=greatest(m.eligible_from,(g.created_at at time zone g.timezone)::date) and (monday+n.i)<=today
 from public.group_memberships m cross join generate_series(0,6) as n(i)
 left join public.group_daily_steps s on s.membership_id=m.id and s.day=monday+n.i
   and s.day>=greatest(m.eligible_from,(g.created_at at time zone g.timezone)::date) and s.day<=today
 where m.group_id=p_group_id and m.ended_at is null order by m.id,n.i;
end $$;

revoke all on function public.get_my_groups_with_photos(),public.set_group_photo(uuid,text),public.get_group_week_days(uuid) from public,anon;
grant execute on function public.get_my_groups_with_photos(),public.set_group_photo(uuid,text),public.get_group_week_days(uuid) to authenticated;
