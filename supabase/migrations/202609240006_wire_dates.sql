-- Foundation/Supabase Swift encode ISO timestamps to millisecond precision.
-- Group creation can be a reporting boundary, so use that same canonical
-- precision at creation rather than comparing a rounded client timestamp to
-- Postgres microseconds. Daily midnight boundaries remain exact calendar values.
alter table public.groups alter column created_at type timestamptz(3) using created_at::timestamptz(3);
