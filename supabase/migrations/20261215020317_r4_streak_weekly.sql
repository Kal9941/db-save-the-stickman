-- F-009 engagement (app R4-01, operator decisions 2026-12-14): daily streak with a milestone bonus and the weekly ranking.
-- The streak counts consecutive BRT days with the word of the day won. It is never kept as a running counter: each
-- finished daily game stores its own snapshot (streak_days, streak_bonus), computed from the previous day's game, so a
-- finished game keeps the breakdown it was played with and a reset of games resets the streak with them.

-- Milestones (tunable): 3 → +10 · 7 → +25 · 15 → +50 · 30 → +100; past the last one, +streak_repeat_bonus every
-- streak_repeat_days days (60, 90, …).
create table public.streak_milestones (
  days integer primary key check (days > 0),
  bonus integer not null check (bonus >= 0)
);
alter table public.streak_milestones enable row level security;
create policy "streak_milestones readable by clients" on public.streak_milestones for select to anon, authenticated using (true);
grant select on public.streak_milestones to anon, authenticated;
insert into public.streak_milestones (days, bonus) values (3, 10), (7, 25), (15, 50), (30, 100);

alter table public.game_rules
  add column streak_repeat_days integer not null default 30 check (streak_repeat_days > 0),
  add column streak_repeat_bonus integer not null default 100 check (streak_repeat_bonus >= 0);

alter table public.games
  add column streak_days integer check (streak_days >= 0),
  add column streak_bonus integer check (streak_bonus >= 0),
  add constraint games_streak_daily_only check (kind = 'daily' or (streak_days is null and streak_bonus is null));

-- Weekly ranking reads games finished since Monday
create index games_finished_at_idx on public.games (finished_at) where status <> 'in_progress';

-- Backfill the snapshot of daily games finished before this migration (no bonus paid retroactively)
do $$
declare
  r record;
  v_user uuid;
  v_day date;
  v_streak integer := 0;
begin
  for r in select g.id, g.user_id, g.daily_date, g.status from public.games g
           where g.kind = 'daily' and g.status <> 'in_progress' order by g.user_id, g.daily_date loop
    if r.status = 'won' then
      v_streak := case when r.user_id = v_user and r.daily_date = v_day + 1 and v_streak > 0 then v_streak + 1 else 1 end;
    else
      v_streak := 0;
    end if;
    update public.games set streak_days = v_streak, streak_bonus = 0 where id = r.id;
    v_user := r.user_id;
    v_day := r.daily_date;
  end loop;
end;
$$;

-- Bonus earned by reaching p_days
create function private.streak_bonus(p_days integer)
returns integer
language sql
stable
security definer
set search_path = ''
as $$
  select case
    when p_days is null or p_days <= 0 then 0
    when exists (select 1 from public.streak_milestones m where m.days = p_days)
      then (select m.bonus from public.streak_milestones m where m.days = p_days)
    when p_days > coalesce((select max(m.days) from public.streak_milestones m), 0) and p_days % gr.streak_repeat_days = 0
      then gr.streak_repeat_bonus
    else 0
  end
  from public.game_rules gr
$$;

-- Smallest milestone at or above p_reach → {days, bonus}
create function private.next_streak_milestone(p_reach integer)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(
    (select jsonb_build_object('days', m.days, 'bonus', m.bonus) from public.streak_milestones m
     where m.days >= greatest(p_reach, 1) order by m.days limit 1),
    (select jsonb_build_object('days', ((greatest(p_reach, 1) + gr.streak_repeat_days - 1) / gr.streak_repeat_days)
                                       * gr.streak_repeat_days,
                               'bonus', gr.streak_repeat_bonus)
     from public.game_rules gr))
$$;

-- Current streak: today's finished daily game decides (won → its streak, lost → 0); before today is played,
-- yesterday's won game keeps its streak alive; otherwise 0
create function private.current_streak(p_user uuid)
returns integer
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce(
    (select case when g.status = 'won' then coalesce(g.streak_days, 0) else 0 end from public.games g
     where g.user_id = p_user and g.kind = 'daily' and g.daily_date = private.brt_today() and g.status <> 'in_progress'),
    (select coalesce(g.streak_days, 0) from public.games g
     where g.user_id = p_user and g.kind = 'daily' and g.daily_date = private.brt_today() - 1 and g.status = 'won'),
    0)
$$;

-- Monday 00:00 America/Sao_Paulo of the current week
create function private.brt_week_start()
returns timestamptz
language sql
stable
set search_path = ''
as $$
  select date_trunc('week', now() at time zone 'America/Sao_Paulo') at time zone 'America/Sao_Paulo'
$$;

revoke execute on function private.streak_bonus(integer), private.next_streak_milestone(integer),
  private.current_streak(uuid), private.brt_week_start() from public;

-- Daily games store the streak snapshot; the bonus is added after the x2 (score_breakdown total is unchanged)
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

  select p.level into v_old_level from public.profiles p where p.user_id = v_user;
  update public.profiles
  set total_points = total_points + v_total,
      words_solved = words_solved + case when p_won then 1 else 0 end,
      has_open_game = case when v_kind = 'normal' then false else has_open_game end
  where user_id = v_user
  returning total_points, words_solved into v_points, v_solved;

  select greatest(v_old_level, coalesce(max(lc.level), v_old_level)) into v_new_level
  from public.level_config lc where lc.min_points <= v_points;
  update public.profiles set level = v_new_level where user_id = v_user;

  update public.games
  set status = case when p_won then 'won' else 'lost' end, points = v_total, finished_at = now(),
      leveled_up = v_new_level > v_old_level, streak_days = v_streak, streak_bonus = v_bonus
  where id = p_game_id;

  return jsonb_build_object('totalPoints', v_points, 'level', v_new_level, 'leveledUp', v_new_level > v_old_level,
                            'wordsSolved', v_solved);
end;
$$;

-- A daily game left open at the day turn is a loss: streak 0
create or replace function private.expire_stale_daily(p_user uuid)
returns void
language sql
security definer
set search_path = ''
as $$
  update public.games
  set status = 'lost', points = 0, finished_at = now(), leveled_up = false, streak_days = 0, streak_bonus = 0
  where user_id = p_user and kind = 'daily' and status = 'in_progress' and daily_date < private.brt_today()
$$;

-- breakdown of a finished daily game gains streakDays and streakBonus (stored snapshot)
create or replace function private.game_state(p_game_id bigint)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_game public.games;
  v_word public.words;
  v_category text;
  v_max_errors smallint;
  v_hint_cost integer;
  v_max_hints smallint;
  v_masked text;
  v_guessed jsonb;
begin
  select * into v_game from public.games where id = p_game_id;
  select * into v_word from public.words where id = v_game.word_id;
  select c.name into v_category from public.categories c where c.id = v_word.category_id;
  select gr.max_errors, gr.hint_cost into v_max_errors, v_hint_cost from public.game_rules gr;
  select lc.max_hints into v_max_hints
  from public.profiles p join public.level_config lc on lc.level = p.level
  where p.user_id = v_game.user_id;

  select string_agg(
    case
      when ch in (' ', '-') then ch
      when translate(ch, 'ÁÀÂÃÄÉÈÊËÍÌÎÏÓÒÔÕÖÚÙÛÜÇÑ', 'AAAAAEEEEIIIIOOOOOUUUUCN') = any (v_game.guessed_letters) then ch
      else '_'
    end, '' order by i)
  into v_masked
  from unnest(string_to_array(v_word.word, null)) with ordinality as t (ch, i);

  select coalesce(jsonb_agg(jsonb_build_object('letter', l, 'hit', strpos(v_word.normalized, l) > 0) order by i), '[]'::jsonb)
  into v_guessed
  from unnest(v_game.guessed_letters) with ordinality as t (l, i);

  return jsonb_build_object(
    'gameId', v_game.id,
    'kind', v_game.kind,
    'status', v_game.status,
    'masked', v_masked,
    'category', v_category,
    'difficulty', v_word.difficulty,
    'errorsLeft', greatest(v_max_errors - v_game.wrong_count, 0),
    'maxErrors', v_max_errors,
    'guessedLetters', v_guessed,
    'hintsShown', to_jsonb(v_word.hints[1:v_game.hints_used]),
    'hintsAvailable', greatest(coalesce(v_max_hints, 0) - v_game.hints_used, 0),
    'hintCost', v_hint_cost
  ) || case
    when v_game.status = 'in_progress' then '{}'::jsonb
    else jsonb_build_object('word', v_word.word,
                            -- total is the stored score: rules tuned later must not change a finished game
                            'breakdown', private.score_breakdown(v_game.id, v_game.status = 'won')
                                         || case when v_game.kind = 'daily'
                                                 then jsonb_build_object('streakDays', coalesce(v_game.streak_days, 0),
                                                                         'streakBonus', coalesce(v_game.streak_bonus, 0))
                                                 else '{}'::jsonb end
                                         || jsonb_build_object('total', v_game.points))
  end;
end;
$$;

-- daily_status gains streak, nextMilestone and nextBonus (the milestone a win on the next playable day reaches)
create or replace function public.daily_status()
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_today date := private.brt_today();
  v_game public.games;
  v_max_errors smallint;
  v_word bigint;
  v_streak integer;
  v_next jsonb;
  v_extra jsonb;
begin
  if v_uid is null then
    raise exception using errcode = 'JF001', message = 'not authenticated';
  end if;
  if private.is_anonymous(v_uid) then
    raise exception using errcode = 'JF015', message = 'login required';
  end if;
  perform private.expire_stale_daily(v_uid);
  v_word := private.ensure_daily_word();
  v_streak := private.current_streak(v_uid);
  v_next := private.next_streak_milestone(v_streak + 1);
  v_extra := jsonb_build_object('streak', v_streak, 'nextMilestone', (v_next ->> 'days')::integer,
                                'nextBonus', (v_next ->> 'bonus')::integer);

  select * into v_game from public.games g where g.user_id = v_uid and g.kind = 'daily' and g.daily_date = v_today;
  if not found then
    return jsonb_build_object('state', case when v_word is null then 'unavailable' else 'available' end,
                              'gameId', null, 'errorsLeft', null, 'won', null, 'points', null, 'position', null,
                              'word', null) || v_extra;
  end if;
  select gr.max_errors into v_max_errors from public.game_rules gr;
  if v_game.status = 'in_progress' then
    return jsonb_build_object('state', 'in_progress', 'gameId', v_game.id,
                              'errorsLeft', greatest(v_max_errors - v_game.wrong_count, 0), 'won', null, 'points', null,
                              'position', null, 'word', null) || v_extra;
  end if;
  return jsonb_build_object('state', 'done', 'gameId', v_game.id, 'errorsLeft', greatest(v_max_errors - v_game.wrong_count, 0),
                            'won', v_game.status = 'won', 'points', v_game.points,
                            'position', private.daily_position(v_uid, v_today),
                            'word', (select w.word from public.words w where w.id = v_game.word_id)) || v_extra;
end;
$$;

-- get_ranking gains 'weekly': points of games finished since Monday 00:00 BRT (all kinds), nickname only;
-- tie-break: words solved in the week, then account age
create or replace function public.get_ranking(p_kind text, p_limit integer default 50)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_rows jsonb;
  v_me jsonb;
  v_nick text;
  v_points integer;
  v_week_start timestamptz;
begin
  if v_uid is null then
    raise exception using errcode = 'JF001', message = 'not authenticated';
  end if;
  if private.is_anonymous(v_uid) then
    raise exception using errcode = 'JF015', message = 'login required';
  end if;
  if p_kind is null or p_kind not in ('daily', 'overall', 'weekly') or p_limit is null or p_limit not between 1 and 100 then
    raise exception using errcode = 'JF016', message = 'invalid ranking argument';
  end if;
  select p.nickname, p.total_points into v_nick, v_points from public.profiles p where p.user_id = v_uid;

  if p_kind = 'daily' then
    with ranked as (
      select g.user_id, p.nickname, g.wrong_count, g.hints_used, g.finished_at,
             row_number() over (order by g.wrong_count, g.hints_used, g.finished_at, g.id) as pos
      from public.games g join public.profiles p on p.user_id = g.user_id
      where g.kind = 'daily' and g.daily_date = private.brt_today() and g.status = 'won' and p.nickname is not null
    )
    select
      coalesce((select jsonb_agg(jsonb_build_object('position', r.pos, 'nickname', r.nickname, 'errors', r.wrong_count,
                                                    'hints', r.hints_used, 'finishedAt', r.finished_at) order by r.pos)
                from ranked r where r.pos <= p_limit), '[]'::jsonb),
      (select jsonb_build_object('position', r.pos, 'nickname', r.nickname, 'errors', r.wrong_count,
                                 'hints', r.hints_used, 'finishedAt', r.finished_at)
       from ranked r where r.user_id = v_uid)
    into v_rows, v_me;
    v_me := coalesce(v_me, jsonb_build_object('position', null, 'nickname', v_nick, 'errors', null, 'hints', null,
                                              'finishedAt', null));
  elsif p_kind = 'weekly' then
    v_week_start := private.brt_week_start();
    with week as (
      select g.user_id, sum(g.points)::integer as points, count(*) filter (where g.status = 'won') as solved
      from public.games g
      where g.status <> 'in_progress' and g.finished_at >= v_week_start
      group by g.user_id
    ), ranked as (
      select p.user_id, p.nickname, w.points,
             row_number() over (order by w.points desc, w.solved desc, p.created_at, p.user_id) as pos
      from week w join public.profiles p on p.user_id = w.user_id
      where p.nickname is not null
    )
    select
      coalesce((select jsonb_agg(jsonb_build_object('position', r.pos, 'nickname', r.nickname, 'totalPoints', r.points)
                                 order by r.pos)
                from ranked r where r.pos <= p_limit), '[]'::jsonb),
      (select jsonb_build_object('position', r.pos, 'nickname', r.nickname, 'totalPoints', r.points)
       from ranked r where r.user_id = v_uid)
    into v_rows, v_me;
    v_me := coalesce(v_me, jsonb_build_object('position', null, 'nickname', v_nick, 'totalPoints',
                     (select coalesce(sum(g.points), 0)::integer from public.games g
                      where g.user_id = v_uid and g.status <> 'in_progress' and g.finished_at >= v_week_start)));
  else
    with ranked as (
      select p.user_id, p.nickname, p.total_points,
             row_number() over (order by p.total_points desc, p.words_solved desc, p.created_at, p.user_id) as pos
      from public.profiles p
      where p.nickname is not null
    )
    select
      coalesce((select jsonb_agg(jsonb_build_object('position', r.pos, 'nickname', r.nickname, 'totalPoints', r.total_points)
                                 order by r.pos)
                from ranked r where r.pos <= p_limit), '[]'::jsonb),
      (select jsonb_build_object('position', r.pos, 'nickname', r.nickname, 'totalPoints', r.total_points)
       from ranked r where r.user_id = v_uid)
    into v_rows, v_me;
    v_me := coalesce(v_me, jsonb_build_object('position', null, 'nickname', v_nick, 'totalPoints', v_points));
  end if;

  return jsonb_build_object('rows', v_rows, 'me', v_me);
end;
$$;
