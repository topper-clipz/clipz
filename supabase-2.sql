-- Clipz, обновление 2: подписки, друзья, сообщения, аватарки
-- Supabase → SQL Editor → New query → вставить ВСЁ → Run

-- аватарки
alter table public.profiles add column if not exists avatar_url text;
drop policy if exists "profiles update own" on public.profiles;
create policy "profiles update own" on public.profiles for update to authenticated
  using (auth.uid() = id) with check (auth.uid() = id);

-- подписки на каналы
create table if not exists public.follows (
  follower_id uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  following_id uuid not null references public.profiles(id) on delete cascade,
  created_at timestamptz default now(),
  primary key (follower_id, following_id),
  check (follower_id <> following_id)
);
alter table public.follows enable row level security;
create policy "follows read"   on public.follows for select using (true);
create policy "follows insert" on public.follows for insert to authenticated with check (auth.uid() = follower_id);
create policy "follows delete" on public.follows for delete to authenticated using (auth.uid() = follower_id);

-- друзья (заявка → принять)
create table if not exists public.friendships (
  id uuid primary key default gen_random_uuid(),
  requester_id uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  addressee_id uuid not null references public.profiles(id) on delete cascade,
  status text not null default 'pending' check (status in ('pending', 'accepted')),
  created_at timestamptz default now(),
  check (requester_id <> addressee_id)
);
create unique index if not exists friendships_pair on public.friendships
  (least(requester_id, addressee_id), greatest(requester_id, addressee_id));
alter table public.friendships enable row level security;
create policy "friendships read"   on public.friendships for select to authenticated using (auth.uid() in (requester_id, addressee_id));
create policy "friendships send"   on public.friendships for insert to authenticated with check (auth.uid() = requester_id and status = 'pending');
create policy "friendships accept" on public.friendships for update to authenticated using (auth.uid() = addressee_id) with check (auth.uid() = addressee_id and status = 'accepted');
create policy "friendships delete" on public.friendships for delete to authenticated using (auth.uid() in (requester_id, addressee_id));

create or replace function public.are_friends(a uuid, b uuid) returns boolean
language sql stable security definer set search_path = public as $$
  select exists (
    select 1 from public.friendships
    where status = 'accepted'
      and ((requester_id = a and addressee_id = b) or (requester_id = b and addressee_id = a))
  );
$$;

-- личные сообщения (только между друзьями)
create table if not exists public.messages (
  id uuid primary key default gen_random_uuid(),
  sender_id uuid not null default auth.uid() references public.profiles(id) on delete cascade,
  receiver_id uuid not null references public.profiles(id) on delete cascade,
  body text not null check (char_length(body) between 1 and 2000),
  seen boolean not null default false,
  created_at timestamptz default now()
);
create index if not exists messages_pair on public.messages (sender_id, receiver_id, created_at);
create index if not exists messages_inbox on public.messages (receiver_id, seen);
alter table public.messages enable row level security;
create policy "messages read" on public.messages for select to authenticated using (auth.uid() in (sender_id, receiver_id));
create policy "messages send" on public.messages for insert to authenticated
  with check (auth.uid() = sender_id and public.are_friends(sender_id, receiver_id));
create policy "messages seen" on public.messages for update to authenticated
  using (auth.uid() = receiver_id) with check (auth.uid() = receiver_id);

-- доступ через API
grant select on public.follows to anon;
grant select, insert, update, delete on public.follows, public.friendships, public.messages to authenticated;
grant update on public.profiles to authenticated;

-- хранилище аватарок
insert into storage.buckets (id, name, public, file_size_limit, allowed_mime_types)
values ('avatars', 'avatars', true, 2097152, array['image/jpeg', 'image/png', 'image/webp'])
on conflict (id) do nothing;
create policy "avatars read"   on storage.objects for select using (bucket_id = 'avatars');
create policy "avatars upload" on storage.objects for insert to authenticated
  with check (bucket_id = 'avatars' and (storage.foldername(name))[1] = auth.uid()::text);

-- мгновенная доставка сообщений и заявок
alter publication supabase_realtime add table public.messages, public.friendships;
