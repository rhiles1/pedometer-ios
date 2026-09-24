create table public.step_sources (
  id uuid primary key default gen_random_uuid(), user_id uuid not null references auth.users on delete cascade,
  installation_id uuid not null, proof_hash text not null, created_at timestamptz not null default now(),
  is_replacement boolean not null, revoked_at timestamptz
);
create unique index primary_phone on public.step_sources(user_id) where revoked_at is null;
alter table public.step_sources enable row level security;
revoke all on public.step_sources from anon,authenticated;
create table public.group_daily_steps (
  membership_id uuid not null references public.group_memberships on delete cascade,
  day date not null, source_id uuid not null references public.step_sources on delete cascade,
  interval_start timestamptz not null, interval_end timestamptz not null,
  steps bigint not null check(steps between 0 and 300000),
  measured_through timestamptz not null, queried_at timestamptz not null,
  revision bigint not null check(revision > 0), received_at timestamptz not null default now(),
  coverage text not null check(coverage in ('complete','partial','transition')),
  primary key(membership_id,day)
);
alter table public.group_daily_steps enable row level security;
revoke all on public.group_daily_steps from anon,authenticated;

create function public.register_primary_source(p_installation_id uuid,p_device_token text,p_replace boolean default false)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare current_source public.step_sources; result public.step_sources; was_replacement boolean;
begin
  if auth.uid() is null or length(p_device_token) < 64 or length(p_device_token) > 128 then raise exception 'invalid_device_registration'; end if;
  perform 1 from public.user_settings where user_id=auth.uid() for update;
  if not found then raise exception 'profile_required'; end if;
  select * into current_source from public.step_sources where user_id=auth.uid() and revoked_at is null for update;
  if found then
    if current_source.installation_id=p_installation_id and current_source.proof_hash=encode(extensions.digest(p_device_token,'sha256'),'hex') then
      return jsonb_build_object('source_id',current_source.id,'can_upload',true,'starts_after',case when current_source.is_replacement then current_source.created_at else null end);
    end if;
    if not p_replace then return jsonb_build_object('can_upload',false); end if;
  end if;
  was_replacement := exists(select 1 from public.step_sources where user_id=auth.uid());
  update public.step_sources set revoked_at=now() where user_id=auth.uid() and revoked_at is null;
  update public.group_daily_steps s set coverage='transition'
    from public.group_memberships m, public.groups g
    where s.membership_id=m.id and m.group_id=g.id and m.user_id=auth.uid() and s.day=(now() at time zone g.timezone)::date;
  insert into public.step_sources(user_id,installation_id,proof_hash,is_replacement)
    values(auth.uid(),p_installation_id,encode(extensions.digest(p_device_token,'sha256'),'hex'),was_replacement) returning * into result;
  return jsonb_build_object('source_id',result.id,'can_upload',true,'starts_after',case when was_replacement then result.created_at else null end);
end $$;

create function public.upsert_group_step_snapshots(p_source_id uuid,p_device_token text,p_batch jsonb)
returns jsonb language plpgsql security definer set search_path = '' as $$
declare src public.step_sources; item jsonb; m public.group_memberships; g public.groups; d date;
  start_at timestamptz; end_at timestamptz; measured timestamptz; queried timestamptz; n bigint; rev bigint; prior public.group_daily_steps;
  result jsonb := '[]'::jsonb; cov text;
begin
  if jsonb_typeof(p_batch) is distinct from 'array' or jsonb_array_length(p_batch)>100 or octet_length(p_batch::text)>100000 then raise exception 'invalid_batch'; end if;
  select * into src from public.step_sources where id=p_source_id and user_id=auth.uid() and revoked_at is null
    and proof_hash=encode(extensions.digest(p_device_token,'sha256'),'hex') for share;
  if not found then raise exception 'source_revoked_or_not_primary'; end if;
  if not private.allow_request('snapshots',240) then raise exception 'rate_limited'; end if;
  for item in select value from jsonb_array_elements(p_batch) loop
    select * into m from public.group_memberships where id=(item->>'membership_id')::uuid and user_id=auth.uid() and ended_at is null;
    if not found then raise exception 'membership_revoked'; end if;
    select * into g from public.groups where id=m.group_id for share;
    perform 1 from public.group_memberships where id=m.id and ended_at is null for share;
    if not found then raise exception 'membership_revoked'; end if;
    d := (item->>'day')::date;
    start_at := greatest(d::timestamp at time zone g.timezone,g.created_at);
    end_at := (d+1)::timestamp at time zone g.timezone;
    if d < m.eligible_from or d < (g.created_at at time zone g.timezone)::date or d > (now() at time zone g.timezone)::date or end_at < now()-interval '30 days' then raise exception 'ineligible_day'; end if;
    if src.is_replacement and d <= (src.created_at at time zone g.timezone)::date then raise exception 'source_starts_next_midnight'; end if;
    if (item->>'interval_start')::timestamptz is distinct from start_at or (item->>'interval_end')::timestamptz is distinct from end_at then raise exception 'invalid_boundaries'; end if;
    measured := (item->>'measured_through')::timestamptz; queried := (item->>'queried_at')::timestamptz;
    n := (item->>'steps')::bigint; rev := (item->>'revision')::bigint; cov := item->>'coverage';
    if n is null or n<0 or n>300000 or rev is null or rev<1 or measured is null or queried is null or
      measured<start_at or measured>end_at or measured>now()+interval '2 minutes' or queried<measured or queried>now()+interval '2 minutes' or
      cov is null or cov not in ('complete','partial') or (cov='complete' and measured<>end_at) then raise exception 'invalid_measurement'; end if;
    select * into prior from public.group_daily_steps where membership_id=m.id and day=d for update;
    if found and prior.source_id<>src.id then raise exception 'overlapping_source'; end if;
    -- Replays and older revisions retain count AND original freshness/receipt timestamps.
    if not found or rev>prior.revision then
      insert into public.group_daily_steps(membership_id,day,source_id,interval_start,interval_end,steps,measured_through,queried_at,revision,coverage)
        values(m.id,d,src.id,start_at,end_at,n,measured,queried,rev,cov)
        on conflict(membership_id,day) do update set steps=excluded.steps,measured_through=excluded.measured_through,
          queried_at=excluded.queried_at,revision=excluded.revision,received_at=now(),coverage=excluded.coverage
        where public.group_daily_steps.source_id=excluded.source_id and public.group_daily_steps.revision<excluded.revision;
    end if;
    select * into prior from public.group_daily_steps where membership_id=m.id and day=d;
    result := result || jsonb_build_array(jsonb_build_object('membership_id',m.id,'day',d,'source_id',prior.source_id,'revision',prior.revision,'received_at',prior.received_at));
  end loop;
  return result;
end $$;

create function public.get_group_leaderboard(p_group_id uuid,p_period text)
returns table(membership_id uuid,user_id uuid,display_name text,avatar_path text,steps bigint,rank bigint,measured_through timestamptz,received_at timestamptz,days_received integer,days_expected integer,incomplete_days integer)
language plpgsql stable security definer set search_path = '' as $$
declare g public.groups; today date; first_day date;
begin
  if not private.is_member(p_group_id) then raise exception 'membership_required'; end if;
  select * into g from public.groups where id=p_group_id;
  today := (now() at time zone g.timezone)::date;
  if p_period='today' then first_day:=today;
  elsif p_period='week' then first_day:=date_trunc('week',now() at time zone g.timezone)::date;
  else raise exception 'invalid_period'; end if;
  return query with totals as (
    select m.id mid,m.user_id uid,p.display_name pname,p.avatar_path path,
      sum(s.steps)::bigint total,max(s.measured_through) measured,max(s.received_at) received,count(s.day)::integer got,
      (today-greatest(first_day,m.eligible_from,(g.created_at at time zone g.timezone)::date)+1)::integer expected,
      count(s.day) filter(where (s.day<today and s.coverage<>'complete') or s.coverage='transition')::integer incomplete
    from public.group_memberships m join public.profiles p on p.id=m.user_id
    left join public.group_daily_steps s on s.membership_id=m.id and s.day>=greatest(first_day,m.eligible_from) and s.day<=today
    where m.group_id=p_group_id and m.ended_at is null group by m.id,p.id
  ), ranked as (select mid,rank() over(order by total desc) rnk from totals where total is not null)
  select t.mid,t.uid,t.pname,t.path,t.total,r.rnk,t.measured,t.received,t.got,t.expected,t.incomplete
    from totals t left join ranked r using(mid) order by r.rnk nulls last,t.pname,t.uid;
end $$;

create function private.erase_departed_steps() returns trigger language plpgsql security definer set search_path = '' as $$
begin
  if new.ended_at is not null then delete from public.group_daily_steps where membership_id=new.id; end if;
  return new;
end $$;
create trigger erase_departed_steps after update of ended_at on public.group_memberships for each row execute function private.erase_departed_steps();
revoke all on function private.erase_departed_steps() from public;
revoke all on function public.register_primary_source(uuid,text,boolean),public.upsert_group_step_snapshots(uuid,text,jsonb),public.get_group_leaderboard(uuid,text) from public,anon;
grant execute on function public.register_primary_source(uuid,text,boolean),public.upsert_group_step_snapshots(uuid,text,jsonb),public.get_group_leaderboard(uuid,text) to authenticated;

create extension if not exists pg_cron;
select cron.schedule('pedometer-retention','15 * * * *', $$delete from public.group_daily_steps where interval_end < now()-interval '30 days'; delete from private.rate_limits where window_start<now()-interval '2 days';$$);
