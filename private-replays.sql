-- Stops anyone with the public key from listing every broadcast match and its
-- events (player names included). A match can then be read by its own coach,
-- or by somebody who has its watch link.
--
-- Run once in the Supabase SQL editor (as the `postgres` role), then deploy
-- the matching watch.html straight away. Do it when no match is being played:
-- between the two, followers of a live match can't see it. Safe to re-run.
--
-- WHAT IT CHANGES
-- ----------------------------------------------------------------------------
--   1. get_broadcast(match id) returns one match and its latest events. The
--      watch page uses it for the shared link. Match ids are random UUIDs, so
--      they can't be guessed or counted through.
--   2. Reading live_matches and live_events directly is limited to the coach
--      who broadcast the match. These are RESTRICTIVE policies, so they hold
--      even next to an older "anyone can read" policy.
--
-- Writing is unchanged: the tracker adds, updates and ends matches as before.

begin;

-- Without row level security the policies below would do nothing. Switching it
-- on here could block the coach from saving, so stop and look first.
do $$
begin
  if exists (
    select 1 from pg_class
     where oid in ('public.live_matches'::regclass, 'public.live_events'::regclass)
       and not relrowsecurity
  ) then
    raise exception 'Row level security is off on live_matches or live_events. Nothing was changed.';
  end if;
end;
$$;

-- ===================================================== 1) the shared link

create or replace function public.get_broadcast(p_match_id uuid)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object(
    'match', jsonb_build_object(
      'id',                 m.id,
      'team_name',          m.team_name,
      'opponent',           m.opponent,
      'is_live',            m.is_live,
      'score_home',         m.score_home,
      'score_away',         m.score_away,
      'match_time_seconds', m.match_time_seconds,
      'current_half',       m.current_half
    ),
    'events', coalesce((
      select jsonb_agg(to_jsonb(e) order by e.created_at desc)
        from (
          select ev.id, ev.event_type, ev.player_name,
                 ev.match_time_seconds, ev.detail, ev.created_at
            from public.live_events ev
           where ev.live_match_id = m.id
           order by ev.created_at desc
           limit 100
        ) e
    ), '[]'::jsonb)
  )
    from public.live_matches m
   where m.id = p_match_id;
$$;

revoke execute on function public.get_broadcast(uuid) from public;
grant execute on function public.get_broadcast(uuid) to anon, authenticated;

-- ===================================================== 2) no more listing

drop policy if exists "Coach can read own live matches" on public.live_matches;
create policy "Coach can read own live matches"
  on public.live_matches
  for select
  to authenticated
  using (coach_user_id = (select auth.uid()));

drop policy if exists "Only the coach reads live matches" on public.live_matches;
create policy "Only the coach reads live matches"
  on public.live_matches
  as restrictive
  for select
  to anon, authenticated
  using (coach_user_id = (select auth.uid()));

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

drop policy if exists "Only the coach reads live events" on public.live_events;
create policy "Only the coach reads live events"
  on public.live_events
  as restrictive
  for select
  to anon, authenticated
  using (
    exists (
      select 1
        from public.live_matches m
       where m.id = live_events.live_match_id
         and m.coach_user_id = (select auth.uid())
    )
  );

commit;

-- ============================================================ verification
--
--   select tablename, policyname, permissive, cmd from pg_policies
--    where schemaname = 'public'
--      and tablename in ('live_matches', 'live_events')
--    order by tablename, cmd;
--   (expect one RESTRICTIVE SELECT policy on each table)
--
-- ================================================================== undo
--
--   drop policy "Only the coach reads live matches" on public.live_matches;
--   drop policy "Only the coach reads live events" on public.live_events;
