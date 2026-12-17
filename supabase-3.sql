-- Clipz, обновление 3: репосты и снежинки (серии общения с друзьями)
-- Supabase → SQL Editor → New query → вставить ВСЁ → Run

-- репосты
create table if not exists public.reposts (
  user_id uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  video_id uuid not null references public.videos(id) on delete cascade,
  created_at timestamptz default now(),
  primary key (user_id, video_id)
);
create index if not exists reposts_video on public.reposts (video_id);
create index if not exists reposts_user on public.reposts (user_id, created_at desc);
alter table public.reposts enable row level security;
drop policy if exists "reposts read" on public.reposts;
drop policy if exists "reposts insert" on public.reposts;
drop policy if exists "reposts delete" on public.reposts;
create policy "reposts read" on public.reposts for select using (true);
create policy "reposts insert" on public.reposts for insert to authenticated
  with check (auth.uid() = user_id
    and not exists (select 1 from public.videos v where v.id = video_id and v.user_id = auth.uid()));
create policy "reposts delete" on public.reposts for delete to authenticated using (auth.uid() = user_id);
grant select on public.reposts to anon;
grant select, insert, delete on public.reposts to authenticated;

-- снежинки: сколько дней подряд вы с другом оба писали друг другу
-- days — длина серии, today_done — сегодня оба уже написали
create or replace function public.friend_streaks(tz text default 'Europe/Kyiv')
returns table (friend_id uuid, days int, today_done boolean)
language sql stable security invoker set search_path = public as $$
  with d as (
    select case when m.sender_id = auth.uid() then m.receiver_id else m.sender_id end as f,
           (m.created_at at time zone tz)::date as day,
           bool_or(m.sender_id = auth.uid()) as i_sent,
           bool_or(m.receiver_id = auth.uid()) as they_sent
    from public.messages m
    where auth.uid() in (m.sender_id, m.receiver_id)
      and m.created_at > now() - interval '400 days'
    group by 1, 2
  ),
  pairs as (select f, day from d where i_sent and they_sent),
  g as (select f, day, day - (row_number() over (partition by f order by day))::int as grp from pairs),
  runs as (select f, max(day) as last_day, count(*)::int as n from g group by f, grp)
  select f, n, last_day = (now() at time zone tz)::date
  from runs
  where last_day >= (now() at time zone tz)::date - 1
$$;
grant execute on function public.friend_streaks(text) to authenticated;
