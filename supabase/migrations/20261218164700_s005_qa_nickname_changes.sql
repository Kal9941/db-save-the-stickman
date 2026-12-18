-- S-005 (suite, app T-020): QA helpers for the F-011 nickname change limit. QA accounts only (private.test_players,
-- empty on prod), like qa_reset_player.

-- qa_reset_player also restores the default nickname change (every scenario starts from 1)
create or replace function public.qa_reset_player(p_total_points integer)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_level smallint;
begin
  if v_uid is null then
    raise exception using errcode = 'JF001', message = 'not authenticated';
  end if;
  if not exists (select 1 from private.test_players tp where tp.user_id = v_uid) then
    raise exception using errcode = 'JF009', message = 'not a test player';
  end if;
  if p_total_points is null or p_total_points < 0 then
    raise exception using errcode = 'JF010', message = 'invalid points';
  end if;

  select max(lc.level) into v_level from public.level_config lc where lc.min_points <= p_total_points;
  delete from public.games g where g.user_id = v_uid;
  update public.profiles p
  set total_points = p_total_points, level = v_level, words_solved = 0, has_open_game = false, nickname_changes_left = 1
  where p.user_id = v_uid;
  return jsonb_build_object('totalPoints', p_total_points, 'level', v_level, 'wordsSolved', 0);
end;
$$;

-- Sets the caller's nickname_changes_left (0 reaches the paid dialog directly) → the new value
create function public.qa_set_nickname_changes(p_left integer)
returns integer
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception using errcode = 'JF001', message = 'not authenticated';
  end if;
  if not exists (select 1 from private.test_players tp where tp.user_id = v_uid) then
    raise exception using errcode = 'JF009', message = 'not a test player';
  end if;
  if p_left is null or p_left not between 0 and 100 then
    raise exception using errcode = 'JF020', message = 'invalid nickname changes';
  end if;
  update public.profiles p set nickname_changes_left = p_left where p.user_id = v_uid;
  return p_left;
end;
$$;

revoke execute on function public.qa_set_nickname_changes(integer) from public, anon, authenticated;
grant execute on function public.qa_set_nickname_changes(integer) to authenticated;
