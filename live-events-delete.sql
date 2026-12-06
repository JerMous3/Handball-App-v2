-- Lets the coach remove events from their own live match, so an event that is
-- deleted or undone in the tracker also disappears from the watch page.
-- Run once in the Supabase SQL editor (as the `postgres` role). Safe to re-run.
--
-- WHAT IT CHANGES
-- ----------------------------------------------------------------------------
--   1. The coach broadcasting a match can delete that match's live_events.
--      Nobody else can delete them.
--   2. The coach can read back the events of their own live matches. The
--      tracker reads the id of each event it inserts, to know which row to
--      delete later. (If supporters can already read all live events, this
--      changes nothing.)
--
-- The watch page listens for deleted rows over Realtime. live_events is
-- already in the supabase_realtime publication (new events show up live), and
-- that also carries deletes, so nothing else needs to be turned on.

-- ============================================================ 1) delete

drop policy if exists "Coach can delete own live events" on public.live_events;
create policy "Coach can delete own live events"
  on public.live_events
  for delete
  to authenticated
  using (
    exists (
      select 1
        from public.live_matches m
       where m.id = live_events.live_match_id
         and m.coach_user_id = (select auth.uid())
    )
  );

grant delete on public.live_events to authenticated;

-- ============================================================== 2) read

drop policy if exists "Coach can read own live events" on public.live_events;
create policy "Coach can read own live events"
  on public.live_events
  for select
  to authenticated
  using (
    exists (
      select 1
        from public.live_matches m
       where m.id = live_events.live_match_id
         and m.coach_user_id = (select auth.uid())
    )
  );

-- ============================================================ verification
--
--   select policyname, cmd from pg_policies
--    where schemaname = 'public' and tablename = 'live_events';
--   (expect "Coach can delete own live events" / DELETE and
--    "Coach can read own live events" / SELECT among the existing policies)
