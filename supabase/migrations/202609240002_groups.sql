create table private.limits (singleton boolean primary key default true check(singleton), groups_per_user int not null default 5, members_per_group int not null default 50);
insert into private.limits default values;
create table private.rate_limits(user_id uuid references auth.users on delete cascade, operation text, window_start timestamptz, count int not null, primary key(user_id,operation,window_start));
create function private.allow_request(op text, maximum integer) returns boolean language plpgsql security definer set search_path = '' as $$
declare n integer;
begin
  if auth.uid() is null then return false; end if;
  insert into private.rate_limits values(auth.uid(),op,date_trunc('hour',now()),1)
    on conflict(user_id,operation,window_start) do update set count = private.rate_limits.count + 1 returning count into n;
  return n <= maximum;
end $$;
create table public.groups (
  id uuid primary key default gen_random_uuid(), owner_id uuid not null references public.profiles on delete cascade,
  name text not null check(char_length(trim(name)) between 1 and 60), timezone text not null, created_at timestamptz not null default now()
);
create table public.group_memberships (
  id uuid primary key default gen_random_uuid(), group_id uuid not null references public.groups on delete cascade,
  user_id uuid not null references public.profiles on delete cascade, role text not null check(role in ('owner','member')),
  joined_at timestamptz not null default now(), eligible_from date not null,
  consent_version text not null check(consent_version = '2026-09-24'), ended_at timestamptz
);
create unique index membership_active on public.group_memberships(group_id,user_id) where ended_at is null;
create index membership_user on public.group_memberships(user_id,group_id) where ended_at is null;
create table private.group_invites (
  id uuid primary key default gen_random_uuid(), group_id uuid not null references public.groups on delete cascade,
  token_hash text unique not null, expires_at timestamptz not null, revoked_at timestamptz
);
alter table public.groups enable row level security;
alter table public.group_memberships enable row level security;
revoke all on public.groups, public.group_memberships from anon, authenticated;
-- All group reads use authorized projections. No direct membership writes are exposed.
create function private.is_member(gid uuid) returns boolean language sql stable security definer set search_path = '' as $$
 select exists(select 1 from public.group_memberships where group_id = gid and user_id = auth.uid() and ended_at is null)
$$;
create function private.can_view_profile(uid uuid) returns boolean language sql stable security definer set search_path = '' as $$
 select uid = auth.uid() or exists(select 1 from public.group_memberships a join public.group_memberships b on a.group_id=b.group_id
 where a.user_id = auth.uid() and b.user_id = uid and a.ended_at is null and b.ended_at is null)
$$;
grant usage on schema private to authenticated;
revoke all on function private.allow_request(text,integer),private.is_member(uuid),private.can_view_profile(uuid) from public;
grant execute on function private.can_view_profile(uuid) to authenticated;
create policy profile_peer on public.profiles for select to authenticated using(private.can_view_profile(id));
create policy avatar_peer_read on storage.objects for select to authenticated using(
  bucket_id = 'avatars' and exists(select 1 from public.profiles p where p.avatar_path = name and private.can_view_profile(p.id))
);
create function public.get_my_groups() returns table(id uuid, name text, timezone text, owner_id uuid, created_at timestamptz, membership_id uuid, eligible_from date)
language sql stable security definer set search_path = '' as $$
 select g.id,g.name,g.timezone,g.owner_id,g.created_at,m.id,m.eligible_from from public.groups g join public.group_memberships m on m.group_id=g.id
 where m.user_id=auth.uid() and m.ended_at is null order by g.created_at
$$;
create function public.create_group(p_name text, p_consent text) returns uuid language plpgsql security definer set search_path = '' as $$
declare gid uuid; tz text;
begin
  if auth.uid() is null or p_consent is distinct from '2026-09-24' then raise exception 'consent_required'; end if;
  select home_timezone into tz from public.user_settings where user_id=auth.uid() for update;
  if tz is null then raise exception 'profile_required'; end if;
  if (select count(*) from public.group_memberships where user_id=auth.uid() and ended_at is null) >= (select groups_per_user from private.limits) then raise exception 'group_limit'; end if;
  insert into public.groups(owner_id,name,timezone) values(auth.uid(),trim(p_name),tz) returning id into gid;
  insert into public.group_memberships(group_id,user_id,role,eligible_from,consent_version)
    values(gid,auth.uid(),'owner',(now() at time zone tz)::date,p_consent);
  return gid;
end $$;
create function public.create_or_rotate_invite(p_group_id uuid) returns text language plpgsql security definer set search_path = '' as $$
declare code text;
begin
  perform 1 from public.groups where id=p_group_id and owner_id=auth.uid() for update;
  if not found then raise exception 'owner_required'; end if;
  code := encode(extensions.gen_random_bytes(18),'hex');
  update private.group_invites set revoked_at=now() where group_id=p_group_id and revoked_at is null;
  insert into private.group_invites(group_id,token_hash,expires_at) values(p_group_id,encode(extensions.digest(code,'sha256'),'hex'),now()+interval '7 days');
  return code;
end $$;
create function public.revoke_invite(p_group_id uuid) returns void language plpgsql security definer set search_path = '' as $$
begin
  perform 1 from public.groups where id=p_group_id and owner_id=auth.uid() for update;
  if not found then raise exception 'owner_required'; end if;
  update private.group_invites set revoked_at=now() where group_id=p_group_id;
end $$;
create function public.preview_invite(p_code text) returns jsonb language plpgsql security definer set search_path = '' as $$
declare result jsonb;
begin
  if not private.allow_request('invite',30) then return jsonb_build_object('error','Too many attempts. Try next hour.'); end if;
  select jsonb_build_object('id',g.id,'name',g.name,'timezone',g.timezone) into result
    from private.group_invites i join public.groups g on g.id=i.group_id
    where i.token_hash=encode(extensions.digest(trim(p_code),'sha256'),'hex') and i.revoked_at is null and i.expires_at > now();
  return coalesce(result,jsonb_build_object('error','This invite is invalid, expired, or revoked.'));
end $$;
create function public.join_group(p_code text,p_consent text) returns jsonb language plpgsql security definer set search_path = '' as $$
declare g public.groups; mid uuid;
begin
  if p_consent is distinct from '2026-09-24' then raise exception 'consent_required'; end if;
  if not private.allow_request('invite',30) then return jsonb_build_object('error','Too many attempts. Try next hour.'); end if;
  -- Serialize this user's group limit, then this group's member limit and invite revocation.
  perform 1 from public.user_settings where user_id=auth.uid() for update;
  if not found then return jsonb_build_object('error','Save your profile first.'); end if;
  select gr.* into g from public.groups gr join private.group_invites i on i.group_id=gr.id
    where i.token_hash=encode(extensions.digest(trim(p_code),'sha256'),'hex') and i.revoked_at is null and i.expires_at>now() for update of gr;
  if not found then return jsonb_build_object('error','This invite is invalid, expired, or revoked.'); end if;
  -- Recheck after acquiring group lock, including a concurrent rotation.
  if not exists(select 1 from private.group_invites where group_id=g.id and token_hash=encode(extensions.digest(trim(p_code),'sha256'),'hex') and revoked_at is null and expires_at>now()) then return jsonb_build_object('error','Invite revoked.'); end if;
  select id into mid from public.group_memberships where group_id=g.id and user_id=auth.uid() and ended_at is null;
  if mid is not null then return jsonb_build_object('id',g.id,'membership_id',mid); end if;
  if (select count(*) from public.group_memberships where user_id=auth.uid() and ended_at is null) >= (select groups_per_user from private.limits) then return jsonb_build_object('error','You have reached the group limit.'); end if;
  if (select count(*) from public.group_memberships where group_id=g.id and ended_at is null) >= (select members_per_group from private.limits) then return jsonb_build_object('error','This group is full.'); end if;
  insert into public.group_memberships(group_id,user_id,role,eligible_from,consent_version)
    values(g.id,auth.uid(),'member',greatest((now() at time zone g.timezone)::date,(g.created_at at time zone g.timezone)::date),p_consent) returning id into mid;
  return jsonb_build_object('id',g.id,'membership_id',mid);
end $$;
create function public.get_group_members(p_group_id uuid) returns table(id uuid,user_id uuid,role text,display_name text,avatar_path text)
language plpgsql stable security definer set search_path = '' as $$
begin
  if not private.is_member(p_group_id) then raise exception 'membership_required'; end if;
  return query select m.id,m.user_id,m.role,p.display_name,p.avatar_path from public.group_memberships m join public.profiles p on p.id=m.user_id where m.group_id=p_group_id and m.ended_at is null order by p.display_name,m.id;
end $$;
create function public.rename_group(p_group_id uuid,p_name text) returns void language plpgsql security definer set search_path = '' as $$
begin
  update public.groups set name=trim(p_name) where id=p_group_id and owner_id=auth.uid();
  if not found then raise exception 'owner_required'; end if;
end $$;
create function public.leave_group(p_group_id uuid) returns void language plpgsql security definer set search_path = '' as $$
begin
  perform 1 from public.groups where id=p_group_id for update;
  if exists(select 1 from public.groups where id=p_group_id and owner_id=auth.uid()) then raise exception 'owner_must_delete_group'; end if;
  update public.group_memberships set ended_at=now() where group_id=p_group_id and user_id=auth.uid() and ended_at is null;
end $$;
create function public.remove_member(p_group_id uuid,p_member_id uuid) returns void language plpgsql security definer set search_path = '' as $$
begin
  perform 1 from public.groups where id=p_group_id and owner_id=auth.uid() for update;
  if not found then raise exception 'owner_required'; end if;
  update public.group_memberships set ended_at=now() where id=p_member_id and group_id=p_group_id and role<>'owner' and ended_at is null;
end $$;
create function public.delete_group(p_group_id uuid) returns void language plpgsql security definer set search_path = '' as $$
begin
  delete from public.groups where id=p_group_id and owner_id=auth.uid();
  if not found then raise exception 'owner_required'; end if;
end $$;
-- Explicit grants; privileged functions are never anonymously executable.
do $$ declare f record; begin
  for f in select p.oid::regprocedure as signature from pg_proc p join pg_namespace n on n.oid=p.pronamespace where n.nspname='public' and p.proname in
  ('get_my_groups','create_group','create_or_rotate_invite','revoke_invite','preview_invite','join_group','get_group_members','rename_group','leave_group','remove_member','delete_group') loop
    execute format('revoke all on function %s from public,anon',f.signature);
    execute format('grant execute on function %s to authenticated',f.signature);
  end loop;
end $$;
