create extension if not exists pgcrypto with schema extensions;
create schema if not exists private;
revoke all on schema private from public, anon, authenticated;

create table public.profiles (
  id uuid primary key references auth.users on delete cascade,
  display_name text not null check (char_length(trim(display_name)) between 1 and 60),
  avatar_path text,
  updated_at timestamptz not null default now()
);
create table public.user_settings (
  user_id uuid primary key references auth.users on delete cascade,
  home_timezone text not null,
  daily_goal integer not null check (daily_goal between 1 and 100000),
  cloud_consent_version text not null check (cloud_consent_version = '2026-09-24'),
  consented_at timestamptz not null default now()
);
alter table public.profiles enable row level security;
alter table public.user_settings enable row level security;
revoke all on public.profiles, public.user_settings from anon, authenticated;
grant select on public.profiles, public.user_settings to authenticated;
create policy profile_self on public.profiles for select to authenticated using (id = auth.uid());
create policy settings_self on public.user_settings for select to authenticated using (user_id = auth.uid());

create function public.setup_profile(p_name text, p_timezone text, p_goal integer, p_consent text)
returns public.profiles language plpgsql security definer set search_path = '' as $$
declare result public.profiles;
begin
  if auth.uid() is null then raise exception 'authentication_required'; end if;
  if p_consent is distinct from '2026-09-24' then raise exception 'consent_required'; end if;
  if not exists(select 1 from pg_timezone_names where name = p_timezone) then raise exception 'invalid_timezone'; end if;
  insert into public.user_settings(user_id, home_timezone, daily_goal, cloud_consent_version)
    values(auth.uid(), p_timezone, p_goal, p_consent)
    on conflict(user_id) do update set daily_goal = excluded.daily_goal;
  insert into public.profiles(id, display_name) values(auth.uid(), trim(p_name))
    on conflict(id) do update set display_name = excluded.display_name, updated_at = now()
    returning * into result;
  return result;
end $$;
create function public.set_avatar(p_path text) returns void language plpgsql security definer set search_path = '' as $$
begin
  if auth.uid() is null then raise exception 'authentication_required'; end if;
  if p_path is not null and (split_part(p_path, '/', 1) <> auth.uid()::text or
    not exists(select 1 from storage.objects where bucket_id = 'avatars' and name = p_path)) then
    raise exception 'invalid_avatar';
  end if;
  update public.profiles set avatar_path = p_path, updated_at = now() where id = auth.uid();
end $$;
revoke all on function public.setup_profile(text,text,integer,text), public.set_avatar(text) from public, anon;
grant execute on function public.setup_profile(text,text,integer,text), public.set_avatar(text) to authenticated;

insert into storage.buckets(id, name, public, file_size_limit, allowed_mime_types)
values ('avatars', 'avatars', false, 1048576, array['image/jpeg']) on conflict(id) do nothing;
create policy avatar_owner_read on storage.objects for select to authenticated
  using(bucket_id = 'avatars' and (storage.foldername(name))[1] = auth.uid()::text);
create policy avatar_owner_insert on storage.objects for insert to authenticated
  with check(bucket_id = 'avatars' and (storage.foldername(name))[1] = auth.uid()::text);
create policy avatar_owner_delete on storage.objects for delete to authenticated
  using(bucket_id = 'avatars' and (storage.foldername(name))[1] = auth.uid()::text);
