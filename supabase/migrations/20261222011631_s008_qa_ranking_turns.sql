-- S-008 QA ranking turns (suite, app T-034): dev QA accounts only (private.test_players, empty in every migration).
-- A closed period is shown once per real turn; this makes yesterday (and last week) unseen again for the caller, as
-- many times as needed on the same day. Only the caller's own snapshots change; no game, score or live ranking does.

-- Lists exactly the seeded periods in ranking_unseen_turns: any other unseen turn of the caller is marked seen.
-- Fixed values: position 1, 120 points (daily) and 340 (weekly). Returns the same list as ranking_unseen_turns.
create function public.qa_seed_turns(p_weekly boolean default false)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_today date := private.brt_today();
  v_turn record;
begin
  if v_uid is null then
    raise exception using errcode = 'JF001', message = 'not authenticated';
  end if;
  if not exists (select 1 from private.test_players tp where tp.user_id = v_uid) then
    raise exception using errcode = 'JF009', message = 'not a test player';
  end if;

  -- Real snapshots first, so the seed never replaces the closing of a period
  perform private.close_ranking_periods();
  update private.ranking_snapshots s set seen_at = now() where s.user_id = v_uid and s.seen_at is null;

  for v_turn in
    select 'daily' as period, v_today - 1 as period_start, 120 as points
    union all
    select 'weekly', private.ranking_period_start('weekly', v_today) - 7, 340 where p_weekly
  loop
    -- players is shared by everyone ranked in the period: raised only when nobody was
    insert into private.ranking_periods as rp (period, period_start, players)
    values (v_turn.period, v_turn.period_start, 1)
    on conflict (period, period_start) do update set players = 1 where rp.players = 0;
    insert into private.ranking_snapshots (period, period_start, user_id, position, points)
    values (v_turn.period, v_turn.period_start, v_uid, 1, v_turn.points)
    on conflict (period, period_start, user_id)
    do update set position = excluded.position, points = excluded.points, seen_at = null;
  end loop;

  return public.ranking_unseen_turns();
end;
$$;

revoke execute on function public.qa_seed_turns(boolean) from public, anon;
grant execute on function public.qa_seed_turns(boolean) to authenticated;
