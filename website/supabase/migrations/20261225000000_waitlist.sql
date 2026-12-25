-- Waitlist table + RLS + IP rate limiting for the waitlist Edge Function.

create table if not exists public.waitlist (
  id uuid primary key default gen_random_uuid(),
  email text not null unique,
  source text,
  platform text,
  created_at timestamptz not null default now()
);

-- Defense in depth: prevent case-variant duplicates at the database level.
create unique index if not exists waitlist_email_lower_idx
  on public.waitlist (lower(email));

alter table public.waitlist enable row level security;

revoke all on public.waitlist from anon, authenticated;
grant insert on public.waitlist to anon;

drop policy if exists "anon can join waitlist" on public.waitlist;
create policy "anon can join waitlist"
  on public.waitlist
  for insert
  to anon
  with check (true);

-- Rate-limit buckets keyed by client IP and fixed window.
create table if not exists public.waitlist_rate_limit (
  ip text not null,
  window_start timestamptz not null,
  count integer not null default 1,
  primary key (ip, window_start)
);

alter table public.waitlist_rate_limit enable row level security;
revoke all on public.waitlist_rate_limit from anon, authenticated;

create or replace function public.claim_waitlist_rate_limit(
  p_ip text,
  p_limit integer default 5,
  p_window_seconds integer default 600
)
returns boolean
language plpgsql
security definer
set search_path = public
as $$
declare
  v_window timestamptz :=
    to_timestamp(floor(extract(epoch from now()) / p_window_seconds) * p_window_seconds);
  v_count integer;
begin
  -- Opportunistic cleanup of old buckets.
  delete from public.waitlist_rate_limit
  where window_start < now() - interval '1 day';

  insert into public.waitlist_rate_limit (ip, window_start, count)
  values (p_ip, v_window, 1)
  on conflict (ip, window_start)
  do update set count = public.waitlist_rate_limit.count + 1
  returning count into v_count;

  return v_count <= p_limit;
end;
$$;

revoke all on function public.claim_waitlist_rate_limit(text, integer, integer)
  from public, anon, authenticated;
grant execute on function public.claim_waitlist_rate_limit(text, integer, integer)
  to service_role;
