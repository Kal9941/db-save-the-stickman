-- S-003 QA streak helpers (suite, app T-013 R4-01): dev QA accounts only (private.test_players, empty in every
-- migration). (a) qa_seed_streak seeds a won-daily history ending yesterday; (b) test_players.daily_word gives a QA
-- account a fixed test daily word, so the suite can win the daily game on purpose without the real daily word ever
-- being revealed (R-SEC). qa_reset_player already deletes every game of the caller, seeded ones included.

alter table private.test_players add column daily_word text;

-- start_daily: a QA account with daily_word plays that word; everyone else the shared daily word
create or replace function public.start_daily()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_today date := private.brt_today();
  v_word bigint;
  v_game bigint;
begin
  if v_uid is null then
    raise exception using errcode = 'JF001', message = 'not authenticated';
  end if;
  if private.is_anonymous(v_uid) then
    raise exception using errcode = 'JF015', message = 'login required';
  end if;
  perform private.expire_stale_daily(v_uid);

  select g.id into v_game from public.games g where g.user_id = v_uid and g.kind = 'daily' and g.daily_date = v_today;
  if v_game is not null then
    return private.game_state(v_game) || '{"resumed": true}'::jsonb;
  end if;

  select w.id into v_word
  from private.test_players tp join public.words w on w.word = tp.daily_word and w.test_only
  where tp.user_id = v_uid;
  if v_word is null then
    v_word := private.ensure_daily_word();
  end if;
  if v_word is null then
    raise exception using errcode = 'JF008', message = 'no word available';
  end if;

  begin
    insert into public.games (user_id, word_id, kind, daily_date) values (v_uid, v_word, 'daily', v_today)
    returning id into v_game;
  exception when unique_violation then
    select g.id into v_game from public.games g where g.user_id = v_uid and g.kind = 'daily' and g.daily_date = v_today;
    return private.game_state(v_game) || '{"resumed": true}'::jsonb;
  end;
  return private.game_state(v_game) || '{"resumed": false}'::jsonb;
end;
$$;

-- Replaces the caller's past daily games (before today) with p_days won ones on the p_days days before today:
-- streak snapshots 1..p_days, no bonus, 0 points (profile and rankings untouched). Today's game is kept.
create function public.qa_seed_streak(p_days integer)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_today date := private.brt_today();
  v_word bigint;
  v_streak integer;
  v_next jsonb;
begin
  if v_uid is null then
    raise exception using errcode = 'JF001', message = 'not authenticated';
  end if;
  if not exists (select 1 from private.test_players tp where tp.user_id = v_uid) then
    raise exception using errcode = 'JF009', message = 'not a test player';
  end if;
  if p_days is null or p_days not between 0 and 365 then
    raise exception using errcode = 'JF017', message = 'invalid streak days';
  end if;

  select w.id into v_word
  from private.test_players tp join public.words w on w.word = coalesce(tp.daily_word, tp.words[1]) and w.test_only
  where tp.user_id = v_uid;
  if v_word is null and p_days > 0 then
    raise exception using errcode = 'JF008', message = 'no word available';
  end if;

  delete from public.games g where g.user_id = v_uid and g.kind = 'daily' and g.daily_date < v_today;
  insert into public.games (user_id, word_id, status, points, started_at, finished_at, kind, daily_date, streak_days,
                            streak_bonus, leveled_up)
  select v_uid, v_word, 'won', 0, t.at, t.at, 'daily', t.day, p_days - t.back + 1, 0, false
  from generate_series(1, p_days) as b (back)
  cross join lateral (select b.back, v_today - b.back as day,
                             ((v_today - b.back)::timestamp + interval '12 hours') at time zone 'America/Sao_Paulo' as at) t;

  v_streak := private.current_streak(v_uid);
  v_next := private.next_streak_milestone(v_streak + 1);
  return jsonb_build_object('streak', v_streak, 'nextMilestone', (v_next ->> 'days')::integer,
                            'nextBonus', (v_next ->> 'bonus')::integer);
end;
$$;

revoke execute on function public.qa_seed_streak(integer) from public, anon;
grant execute on function public.qa_seed_streak(integer) to authenticated;
