-- Synthetic fixtures only; local test database. Everything rolls back.
begin;
insert into auth.users(id) values ('00000000-0000-0000-0000-000000000001'), ('00000000-0000-0000-0000-000000000002');
set local role authenticated;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-000000000001';
select public.setup_profile('Test Alice', 'America/New_York', 8000, '2026-09-24');
do $$ begin
  if (select count(*) from public.profiles) <> 1 then raise exception 'self profile invisible'; end if;
  if (select count(*) from public.user_settings) <> 1 then raise exception 'self settings invisible'; end if;
end $$;
set local request.jwt.claim.sub = '00000000-0000-0000-0000-000000000002';
do $$ begin
  if (select count(*) from public.profiles) <> 0 then raise exception 'profile leaked to unrelated account'; end if;
  if (select count(*) from public.user_settings) <> 0 then raise exception 'settings leaked to unrelated account'; end if;
  begin
    insert into public.profiles(id,display_name) values(auth.uid(),'Bad direct write');
    raise exception 'direct write unexpectedly allowed';
  exception when insufficient_privilege then null; end;
end $$;
set local role anon;
do $$ begin
  begin perform * from public.profiles; raise exception 'anonymous profile access'; exception when insufficient_privilege then null; end;
end $$;
rollback;
