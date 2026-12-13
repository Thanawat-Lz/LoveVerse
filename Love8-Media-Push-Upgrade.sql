-- Love8 media chat + opt-in web push subscriptions
-- Run after LoveVerse-Supabase-Setup.sql and Love8-Chat-Upgrade.sql.
-- Images reuse the existing private couple-gallery bucket and folder policy.

create table if not exists public.couple_message_attachments (
  id uuid primary key default gen_random_uuid(),
  pair_id uuid not null references public.couple_pairs(id) on delete cascade,
  message_id uuid not null unique references public.couple_messages(id) on delete cascade,
  uploaded_by uuid not null references auth.users(id) on delete cascade,
  storage_path text not null unique,
  mime_type text not null check (mime_type in ('image/jpeg','image/png','image/webp','image/gif')),
  file_size bigint not null check (file_size between 1 and 5242880),
  created_at timestamptz not null default now()
);

create index if not exists couple_message_attachments_pair_created_idx
  on public.couple_message_attachments(pair_id, created_at desc);

alter table public.couple_message_attachments enable row level security;
revoke all on public.couple_message_attachments from anon;
grant select, insert, delete on public.couple_message_attachments to authenticated;

drop policy if exists "pair can read message attachments" on public.couple_message_attachments;
create policy "pair can read message attachments"
on public.couple_message_attachments for select to authenticated
using (pair_id = public.my_couple_pair_id());

drop policy if exists "members can add own message attachments" on public.couple_message_attachments;
create policy "members can add own message attachments"
on public.couple_message_attachments for insert to authenticated
with check (
  pair_id = public.my_couple_pair_id()
  and uploaded_by = auth.uid()
  and exists (
    select 1 from public.couple_messages m
    where m.id = couple_message_attachments.message_id
      and m.pair_id = couple_message_attachments.pair_id
      and m.sender_id = auth.uid()
  )
  and (storage_path like pair_id::text || '/' || auth.uid()::text || '/%')
);

drop policy if exists "uploaders can delete own message attachments" on public.couple_message_attachments;
create policy "uploaders can delete own message attachments"
on public.couple_message_attachments for delete to authenticated
using (pair_id = public.my_couple_pair_id() and uploaded_by = auth.uid());

-- One subscription per browser endpoint. A user can manage only their own devices.
create table if not exists public.couple_push_subscriptions (
  id uuid primary key default gen_random_uuid(),
  pair_id uuid not null references public.couple_pairs(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  endpoint text not null unique,
  p256dh text not null,
  auth text not null,
  updated_at timestamptz not null default now()
);

create index if not exists couple_push_subscriptions_pair_user_idx
  on public.couple_push_subscriptions(pair_id, user_id);

alter table public.couple_push_subscriptions enable row level security;
revoke all on public.couple_push_subscriptions from anon;
grant select, insert, update, delete on public.couple_push_subscriptions to authenticated;

drop policy if exists "users can manage own push subscriptions" on public.couple_push_subscriptions;
create policy "users can manage own push subscriptions"
on public.couple_push_subscriptions for all to authenticated
using (user_id = auth.uid() and pair_id = public.my_couple_pair_id())
with check (user_id = auth.uid() and pair_id = public.my_couple_pair_id());

-- Ensure attachment metadata is available through Realtime for live chat refresh.
do $$
begin
  if not exists (
    select 1 from pg_publication_tables
    where pubname = 'supabase_realtime' and schemaname = 'public'
      and tablename = 'couple_message_attachments'
  ) then
    alter publication supabase_realtime add table public.couple_message_attachments;
  end if;
end;
$$;
