-- F-013 monthly level (app R5-07, D-52). From game_rules.monthly_level_from (2027-01-01 BRT) the level is the band of
-- the points earned in the current BRT month (same sum as get_ranking('monthly')), with the level_config thresholds;
-- before that the old rule (level from total_points) stays. total_points stays lifetime.
-- profiles.month_points / month_start are kept right across 00:00 BRT of day 1 by a daily pg_cron job (00:00 BRT,
-- idempotent) and by private.sync_month on every start, finish, get_game and set_nickname.

alter table public.game_rules
  add column monthly_level_from date not null default date '2027-01-01';
comment on column public.game_rules.monthly_level_from is
  'BRT day from which the level follows month_points instead of total_points (F-013, D-52).';

alter table public.profiles
  add column month_points integer not null default 0 check (month_points >= 0),
  add column month_start date not null
    default (date_trunc('month', now() at time zone 'America/Sao_Paulo'))::date;
comment on column public.profiles.month_points is
  'Points of the games finished since month_start (00:00 BRT of day 1); reset at each month (F-013).';
comment on column public.profiles.month_start is 'BRT month that month_points belongs to (F-013).';

-- Backfill: the current month's points, the same sum as the monthly ranking
update public.profiles p
set month_points = coalesce((
  select sum(g.points) from public.games g
  where g.user_id = p.user_id and g.status <> 'in_progress' and g.finished_at >= private.brt_midnight(p.month_start)), 0);

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------

create function private.monthly_level_active()
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select private.brt_today() >= (select gr.monthly_level_from from public.game_rules gr)
$$;

create function private.level_for_points(p_points integer)
returns smallint
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(max(lc.level), 1)::smallint from public.level_config lc where lc.min_points <= p_points
$$;

-- Resets a profile whose month_points belong to a past month (no-op otherwise)
create function private.sync_month(p_user uuid)
returns void
language sql
volatile
security definer
set search_path = ''
as $$
  update public.profiles p
  set month_points = 0,
      month_start = private.ranking_period_start('monthly', private.brt_today()),
      level = case when private.monthly_level_active() then private.level_for_points(0) else p.level end
  where p.user_id = p_user and p.month_start < private.ranking_period_start('monthly', private.brt_today())
$$;

-- Same for every profile (daily pg_cron job)
create function private.reset_months()
returns integer
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_count integer;
begin
  update public.profiles p
  set month_points = 0,
      month_start = private.ranking_period_start('monthly', private.brt_today()),
      level = case when private.monthly_level_active() then private.level_for_points(0) else p.level end
  where p.month_start < private.ranking_period_start('monthly', private.brt_today());
  get diagnostics v_count = row_count;
  return v_count;
end;
$$;

-- ---------------------------------------------------------------------------
-- Game functions
-- ---------------------------------------------------------------------------

-- finish_game: syncs the month first, adds to total_points and month_points; level from month points once active.
-- A game counts for the month it finishes in. leveledUp is relative to the month (old level after the sync).
create or replace function private.finish_game(p_game_id bigint, p_won boolean)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_total integer := (private.score_breakdown(p_game_id, p_won) ->> 'total')::integer;
  v_user uuid;
  v_kind text;
  v_day date;
  v_streak integer;
  v_bonus integer;
  v_points integer;
  v_month integer;
  v_old_level smallint;
  v_new_level smallint;
  v_solved integer;
begin
  select g.user_id, g.kind, g.daily_date into v_user, v_kind, v_day from public.games g where g.id = p_game_id;

  if v_kind = 'daily' then
    if p_won then
      select coalesce(g.streak_days, 0) + 1 into v_streak from public.games g
      where g.user_id = v_user and g.kind = 'daily' and g.daily_date = v_day - 1 and g.status = 'won';
      v_streak := coalesce(v_streak, 1);
    else
      v_streak := 0;
    end if;
    v_bonus := private.streak_bonus(v_streak);
    v_total := v_total + v_bonus;
  end if;

  perform private.sync_month(v_user);
  select p.level into v_old_level from public.profiles p where p.user_id = v_user;
  update public.profiles
  set total_points = total_points + v_total,
      month_points = month_points + v_total,
      words_solved = words_solved + case when p_won then 1 else 0 end,
      has_open_game = case when v_kind = 'normal' then false else has_open_game end
  where user_id = v_user
  returning total_points, month_points, words_solved into v_points, v_month, v_solved;

  v_new_level := greatest(v_old_level, private.level_for_points(
    case when private.monthly_level_active() then v_month else v_points end));
  update public.profiles set level = v_new_level where user_id = v_user;

  update public.games
  set status = case when p_won then 'won' else 'lost' end, points = v_total, finished_at = now(),
      leveled_up = v_new_level > v_old_level, streak_days = v_streak, streak_bonus = v_bonus
  where id = p_game_id;

  return jsonb_build_object('totalPoints', v_points, 'level', v_new_level, 'leveledUp', v_new_level > v_old_level,
                            'wordsSolved', v_solved, 'monthPoints', v_month);
end;
$$;

-- start_or_resume_game: the month is synced before the level drives the difficulty mix (otherwise as R2)
create or replace function public.start_or_resume_game()
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_level smallint;
  v_word bigint;
  v_game bigint;
begin
  if v_uid is null then
    raise exception using errcode = 'JF001', message = 'not authenticated';
  end if;

  select g.id into v_game from public.games g where g.user_id = v_uid and g.kind = 'normal' and g.status = 'in_progress';
  if v_game is not null then
    return private.game_state(v_game) || '{"resumed": true}'::jsonb;
  end if;

  perform private.sync_month(v_uid);
  select p.level into v_level from public.profiles p where p.user_id = v_uid;
  if not found then
    raise exception using errcode = 'JF001', message = 'no profile for the caller';
  end if;

  v_word := private.pick_word(v_uid, private.draw_difficulty(v_level), v_level);
  if v_word is null then
    raise exception using errcode = 'JF008', message = 'no word available';
  end if;

  begin
    insert into public.games (user_id, word_id) values (v_uid, v_word) returning id into v_game;
  exception when unique_violation then
    -- A concurrent call created the open game first: resume it.
    select g.id into v_game from public.games g where g.user_id = v_uid and g.kind = 'normal' and g.status = 'in_progress';
    return private.game_state(v_game) || '{"resumed": true}'::jsonb;
  end;
  update public.profiles set has_open_game = true where user_id = v_uid;

  return private.game_state(v_game) || '{"resumed": false}'::jsonb;
end;
$$;

-- get_game: profile block gains monthPoints (month synced first)
create or replace function public.get_game(p_game_id bigint)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_game public.games;
begin
  if v_uid is null then
    raise exception using errcode = 'JF001', message = 'not authenticated';
  end if;
  perform private.expire_stale_daily(v_uid);
  select * into v_game from public.games g where g.id = p_game_id and g.user_id = v_uid;
  if not found then
    raise exception using errcode = 'JF002', message = 'game not found';
  end if;
  if v_game.status = 'in_progress' then
    return private.game_state(p_game_id);
  end if;
  perform private.sync_month(v_uid);
  return private.game_state(p_game_id) || (
    select jsonb_build_object('profile',
      jsonb_build_object('totalPoints', p.total_points, 'level', p.level, 'leveledUp', v_game.leveled_up,
                         'wordsSolved', p.words_solved, 'monthPoints', p.month_points))
    from public.profiles p where p.user_id = v_uid
  );
end;
$$;

-- set_nickname (F-011 rules unchanged): reply gains monthPoints
create or replace function public.set_nickname(p_nickname text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_nick text := btrim(p_nickname);
  v_current text;
  v_left integer;
  v_spend integer;
  v_profile public.profiles;
begin
  if v_uid is null then
    raise exception using errcode = 'JF001', message = 'not authenticated';
  end if;
  if private.is_anonymous(v_uid) then
    raise exception using errcode = 'JF015', message = 'login required';
  end if;
  if v_nick is null or v_nick !~ '^[A-Za-z0-9._]{3,16}$' then
    raise exception using errcode = 'JF012', message = 'invalid nickname';
  end if;
  if private.is_blocked_nickname(v_nick) then
    raise exception using errcode = 'JF014', message = 'nickname not allowed';
  end if;

  perform private.sync_month(v_uid);
  select p.nickname, p.nickname_changes_left into v_current, v_left
  from public.profiles p where p.user_id = v_uid for update;
  if not found then
    raise exception using errcode = 'JF001', message = 'no profile for the caller';
  end if;
  v_spend := case when v_current is null or lower(v_current) = lower(v_nick) then 0 else 1 end;
  if v_spend = 1 and v_left < 1 then
    raise exception using errcode = 'JF019', message = 'no nickname changes left';
  end if;

  begin
    update public.profiles p
    set nickname = v_nick, nickname_changes_left = p.nickname_changes_left - v_spend
    where p.user_id = v_uid
    returning * into v_profile;
  exception when unique_violation then
    raise exception using errcode = 'JF013', message = 'nickname taken';
  end;

  return jsonb_build_object('totalPoints', v_profile.total_points, 'level', v_profile.level,
                            'wordsSolved', v_profile.words_solved, 'nickname', v_profile.nickname,
                            'nicknameChangesLeft', v_profile.nickname_changes_left,
                            'monthPoints', v_profile.month_points);
end;
$$;

-- qa_reset_player (S-001/S-005): also sets month_points to the same value (the level follows the points in both rules)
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

  v_level := private.level_for_points(p_total_points);
  delete from public.games g where g.user_id = v_uid;
  update public.profiles p
  set total_points = p_total_points, month_points = p_total_points,
      month_start = private.ranking_period_start('monthly', private.brt_today()), level = v_level,
      words_solved = 0, has_open_game = false, nickname_changes_left = 1
  where p.user_id = v_uid;
  return jsonb_build_object('totalPoints', p_total_points, 'level', v_level, 'wordsSolved', 0,
                            'monthPoints', p_total_points);
end;
$$;

-- ---------------------------------------------------------------------------
-- Daily job at 00:00 BRT (03:00 UTC; Brazil has no daylight saving time since 2019)
-- ---------------------------------------------------------------------------

create extension if not exists pg_cron with schema pg_catalog;
select cron.schedule('reset-month-points', '0 3 * * *', 'select private.reset_months()');

revoke execute on function private.monthly_level_active(), private.level_for_points(integer), private.sync_month(uuid),
  private.reset_months() from public, anon, authenticated;
