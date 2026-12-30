-- Keeps player names in broadcasts private. Everybody can still browse and
-- watch matches, but sees teams only ("Helius scored"). Names and shirt numbers
-- are sent only to the coach who broadcast the match and to people who have the
-- link that coach shared.
--
-- Run once in the Supabase SQL editor (as the `postgres` role), then deploy
-- the matching watch.html and live-broadcast-module.js straight away. Do it when
-- no match is being played. Safe to re-run.
--
-- WHAT IT CHANGES
-- ----------------------------------------------------------------------------
--   1. Every live match gets a random share_key, part of the coach's link.
--   2. list_broadcasts() is the public list: teams, scores and times.
--   3. get_broadcast(match id, key) returns one match and its events, with
--      names only for the right key or the coach.
--   4. Reading live_matches and live_events directly is limited to the coach.
--      These are RESTRICTIVE policies, so they hold even next to an older
--      "anyone can read" policy.
--
-- Links shared before this have no key, so they show teams only. The coach can
-- send a new one from the watch page ("Share link with names").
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

alter table public.live_matches
  add column if not exists share_key uuid not null default gen_random_uuid();

drop function if exists public.get_broadcast(uuid);

create or replace function public.get_broadcast(p_match_id uuid, p_key uuid default null)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  m       public.live_matches%rowtype;
  v_owner boolean;
  v_names boolean;
begin
  select * into m from public.live_matches where id = p_match_id;
  if not found then
    return null;
  end if;

  v_owner := coalesce(m.coach_user_id = auth.uid(), false);
  v_names := v_owner or coalesce(m.share_key = p_key, false);

  return jsonb_build_object(
    'match', jsonb_build_object(
      'id',                 m.id,
      'team_name',          m.team_name,
      'opponent',           m.opponent,
      'is_live',            m.is_live,
      'score_home',         m.score_home,
      'score_away',         m.score_away,
      'match_time_seconds', m.match_time_seconds,
      'current_half',       m.current_half,
      'show_names',         v_names,
      'share_key',          case when v_owner then m.share_key end
    ),
    'events', coalesce((
      select jsonb_agg(to_jsonb(e) order by e.created_at desc)
        from (
          select ev.id, ev.event_type,
                 case when v_names then ev.player_name end as player_name,
                 ev.match_time_seconds, ev.detail, ev.created_at
            from public.live_events ev
           where ev.live_match_id = m.id
           order by ev.created_at desc
           limit 100
        ) e
    ), '[]'::jsonb)
  );
end;
$$;

revoke execute on function public.get_broadcast(uuid, uuid) from public;
grant execute on function public.get_broadcast(uuid, uuid) to anon, authenticated;

-- The public list. Never add player data or share_key to it.
create or replace function public.list_broadcasts(p_live boolean, p_since timestamptz default null)
returns table (
  id                 uuid,
  team_name          text,
  opponent           text,
  is_live            boolean,
  score_home         integer,
  score_away         integer,
  match_time_seconds integer,
  started_at         timestamptz,
  ended_at           timestamptz
)
language sql
stable
security definer
set search_path = ''
as $$
  select m.id, m.team_name::text, m.opponent::text, m.is_live,
         m.score_home::integer, m.score_away::integer, m.match_time_seconds::integer,
         m.started_at::timestamptz, m.ended_at::timestamptz
    from public.live_matches m
   where m.is_live = p_live
     and (p_since is null or m.ended_at >= p_since)
   order by coalesce(m.ended_at, m.started_at) desc
   limit 500;
$$;

revoke execute on function public.list_broadcasts(boolean, timestamptz) from public;
grant execute on function public.list_broadcasts(boolean, timestamptz) to anon, authenticated;

-- ===================================================== 2) no direct reading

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
