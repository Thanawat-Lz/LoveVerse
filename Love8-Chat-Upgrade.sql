-- Love8 chat upgrade: read receipts + Realtime typing indicator support
-- Run after the original LoveVerse-Supabase-Setup.sql in Supabase SQL Editor.
-- No existing messages are modified or deleted.

create table if not exists public.couple_message_reads (
  message_id uuid not null references public.couple_messages(id) on delete cascade,
  pair_id uuid not null references public.couple_pairs(id) on delete cascade,
  user_id uuid not null references auth.users(id) on delete cascade,
  read_at timestamptz not null default now(),
  primary key (message_id, user_id)
);

create index if not exists couple_message_reads_pair_idx
  on public.couple_message_reads(pair_id, read_at desc);

alter table public.couple_message_reads enable row level security;

revoke all on public.couple_message_reads from anon;
grant select, insert, update on public.couple_message_reads to authenticated;

drop policy if exists "pair members can read chat receipts" on public.couple_message_reads;
create policy "pair members can read chat receipts"
on public.couple_message_reads for select to authenticated
using (pair_id = public.my_couple_pair_id());

drop policy if exists "users can mark own messages as read" on public.couple_message_reads;
create policy "users can mark own messages as read"
on public.couple_message_reads for insert to authenticated
with check (
  pair_id = public.my_couple_pair_id()
  and user_id = auth.uid()
  and exists (select 1 from public.couple_messages m
              where m.id = couple_message_reads.message_id and m.pair_id = couple_message_reads.pair_id
                and m.sender_id <> auth.uid())
);

drop policy if exists "users can update own read receipts" on public.couple_message_reads;
create policy "users can update own read receipts"
on public.couple_message_reads for update to authenticated
using (pair_id = public.my_couple_pair_id() and user_id = auth.uid())
with check (
  pair_id = public.my_couple_pair_id() and user_id = auth.uid()
  and exists (select 1 from public.couple_messages m
              where m.id = couple_message_reads.message_id and m.pair_id = couple_message_reads.pair_id
                and m.sender_id <> auth.uid())
);

do $$
begin
  if not exists (select 1 from pg_publication_tables
                 where pubname = 'supabase_realtime'
                   and schemaname = 'public'
                   and tablename = 'couple_message_reads') then
    alter publication supabase_realtime add table public.couple_message_reads;
  end if;
end;
$$;

-- Typing events use a dedicated private Realtime channel (not the public data channel).
drop policy if exists "paired users can receive Love8 typing events" on realtime.messages;
create policy "paired users can receive Love8 typing events"
on realtime.messages for select to authenticated
using (
  extension = 'broadcast'
  and realtime.topic() = 'love8-typing-' || public.my_couple_pair_id()::text
);

drop policy if exists "paired users can send Love8 typing events" on realtime.messages;
create policy "paired users can send Love8 typing events"
on realtime.messages for insert to authenticated
with check (
  extension = 'broadcast'
  and realtime.topic() = 'love8-typing-' || public.my_couple_pair_id()::text
);

-- Allow each member to delete only messages they personally sent.
grant delete on public.couple_messages to authenticated;
drop policy if exists "users can delete own couple messages" on public.couple_messages;
create policy "users can delete own couple messages"
on public.couple_messages for delete to authenticated
using (sender_id = auth.uid() and pair_id = public.my_couple_pair_id());

-- Allow deletion of chat-image objects only inside the current user's pair/user folder.
drop policy if exists "users can delete own love8 chat images" on storage.objects;
create policy "users can delete own love8 chat images"
on storage.objects for delete to authenticated
using (
  bucket_id = 'couple-gallery'
  and (storage.foldername(name))[1] = public.my_couple_pair_id()::text
  and (storage.foldername(name))[2] = auth.uid()::text
);
