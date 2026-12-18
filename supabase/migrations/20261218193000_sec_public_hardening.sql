-- Hardening before the repository goes public (red-team review 2026-12-18, operator decisions):
-- 1. Anti-farm. A won game scores 0, with breakdown.noScore naming why, when
--      'too_fast'  it lasted less than game_rules.min_scored_game_ms (normal and daily games; the daily streak still
--                  counts, its bonus does not);
--      'repeat'    it is a normal game on a word this player already won with points (any kind);
--      'daily_cap' the player already has game_rules.max_scored_games_per_day normal games scored today (BRT).
--    The reason is stored in games.no_score when the game finishes, so get_game rebuilds the same breakdown.
--    A game that scored 0 never burns its word: only wins with points count as 'repeat'.
-- 2. S-004 QA email helpers: signed-in QA accounts only (private.test_players), never the anon key.
--    Errors: JF001 not authenticated, JF009 not a test player, then JF018 not a test email as before.

alter table public.game_rules
  add column min_scored_game_ms integer not null default 3000 check (min_scored_game_ms >= 0),
  add column max_scored_games_per_day integer not null default 50 check (max_scored_games_per_day > 0);
comment on column public.game_rules.min_scored_game_ms is 'Anti-farm: a win faster than this (started_at → finish) scores 0.';
comment on column public.game_rules.max_scored_games_per_day is 'Anti-farm: normal games scored per player per BRT day.';

alter table public.games add column no_score text check (no_score in ('too_fast', 'repeat', 'daily_cap'));
comment on column public.games.no_score is 'Anti-farm: why a won game scored 0 (null = it scored normally).';

-- Why a win of this in-progress game would score 0, or null when it scores normally.
create function private.no_score_reason(p_game_id bigint)
returns text
language sql
stable
security definer
set search_path = ''
as $$
  select case
    when now() - g.started_at < make_interval(secs => gr.min_scored_game_ms / 1000.0) then 'too_fast'
    when g.kind = 'normal' and exists (
      select 1 from public.games o
      where o.user_id = g.user_id and o.word_id = g.word_id and o.id <> g.id and o.status = 'won' and o.points > 0
    ) then 'repeat'
    when g.kind = 'normal' and (
      select count(*) from public.games o
      where o.user_id = g.user_id and o.kind = 'normal' and o.id <> g.id and o.status = 'won' and o.points > 0
        and o.finished_at >= private.brt_midnight(private.brt_today())
    ) >= gr.max_scored_games_per_day then 'daily_cap'
  end
  from public.games g cross join public.game_rules gr
  where g.id = p_game_id
$$;

create or replace function private.score_breakdown(p_game_id bigint, p_won boolean)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_base integer;
  v_bonus integer;
  v_penalty integer;
  v_min integer;
  v_mult integer;
  v_kind text;
  v_no_score text;
begin
  select g.kind, gr.daily_multiplier,
         case when not p_won then null when g.status = 'in_progress' then private.no_score_reason(g.id) else g.no_score end
  into v_kind, v_mult, v_no_score
  from public.games g cross join public.game_rules gr where g.id = p_game_id;
  if not p_won or v_no_score is not null then
    return jsonb_build_object('base', 0, 'errorBonus', 0, 'hintPenalty', 0, 'total', 0)
           || case when v_kind = 'daily' then jsonb_build_object('dailyMultiplier', v_mult) else '{}'::jsonb end
           || case when v_no_score is not null then jsonb_build_object('noScore', v_no_score) else '{}'::jsonb end;
  end if;
  select dp.base_points,
         least(gr.error_bonus * greatest(gr.max_errors - g.wrong_count, 0), gr.max_error_bonus),
         gr.hint_cost * g.hints_used,
         gr.min_solved_points
  into v_base, v_bonus, v_penalty, v_min
  from public.games g
  join public.words w on w.id = g.word_id
  join public.difficulty_points dp on dp.difficulty = w.difficulty
  cross join public.game_rules gr
  where g.id = p_game_id;
  if v_kind = 'daily' then
    return jsonb_build_object('base', v_base, 'errorBonus', v_bonus, 'hintPenalty', v_penalty, 'dailyMultiplier', v_mult,
                              'total', greatest(v_base + v_bonus - v_penalty, v_min) * v_mult);
  end if;
  return jsonb_build_object('base', v_base, 'errorBonus', v_bonus, 'hintPenalty', v_penalty,
                            'total', greatest(v_base + v_bonus - v_penalty, v_min));
end;
$$;

-- F-013 version + the anti-farm reason stored on the game; a too-fast daily win keeps its streak day, not the bonus.
create or replace function private.finish_game(p_game_id bigint, p_won boolean)
returns jsonb
language plpgsql
security definer
set search_path = ''
as $$
declare
  v_breakdown jsonb := private.score_breakdown(p_game_id, p_won);
  v_total integer := (v_breakdown ->> 'total')::integer;
  v_no_score text := v_breakdown ->> 'noScore';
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
    v_bonus := case when v_no_score is null then private.streak_bonus(v_streak) else 0 end;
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
      leveled_up = v_new_level > v_old_level, streak_days = v_streak, streak_bonus = v_bonus, no_score = v_no_score
  where id = p_game_id;

  return jsonb_build_object('totalPoints', v_points, 'level', v_new_level, 'leveledUp', v_new_level > v_old_level,
                            'wordsSolved', v_solved, 'monthPoints', v_month);
end;
$$;

-- QA guard shared by the S-004 helpers: a signed-in account listed in private.test_players.
create function private.require_test_player()
returns void
language plpgsql
stable
security definer
set search_path = ''
as $$
begin
  if auth.uid() is null then
    raise exception using errcode = 'JF001', message = 'not authenticated';
  end if;
  if not exists (select 1 from private.test_players tp where tp.user_id = auth.uid()) then
    raise exception using errcode = 'JF009', message = 'not a test player';
  end if;
end;
$$;

create or replace function public.qa_last_email_code(p_email text)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_email text := lower(btrim(p_email));
  v_hash text;
  v_hashed_email text;
begin
  perform private.require_test_player();
  if p_email is null or not private.is_qa_email(p_email) then
    raise exception using errcode = 'JF018', message = 'not a test email';
  end if;

  select c.h, c.e into v_hash, v_hashed_email
  from (
    select ott.token_hash as h, ott.relates_to as e, ott.created_at as t
    from auth.one_time_tokens ott where lower(ott.relates_to) = v_email
    union all
    select u.confirmation_token, u.email, u.confirmation_sent_at
    from auth.users u where lower(u.email) = v_email and coalesce(u.confirmation_token, '') <> ''
    union all
    select u.recovery_token, u.email, u.recovery_sent_at
    from auth.users u where lower(u.email) = v_email and coalesce(u.recovery_token, '') <> ''
    union all
    select u.email_change_token_new, u.email_change, u.email_change_sent_at
    from auth.users u where lower(u.email_change) = v_email and coalesce(u.email_change_token_new, '') <> ''
  ) c
  order by c.t desc nulls last
  limit 1;

  if v_hash is null then
    return null;
  end if;
  v_hash := regexp_replace(v_hash, '^pkce_', '');

  return (
    select g.code
    from (select to_char(n, 'FM000000') as code from generate_series(0, 999999) as n) g
    where encode(pg_catalog.sha224(convert_to(v_hashed_email || g.code, 'UTF8')), 'hex') = v_hash
    limit 1
  );
end;
$$;

create or replace function public.qa_delete_email_account(p_email text)
returns boolean
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_deleted integer;
begin
  perform private.require_test_player();
  if p_email is null or not private.is_qa_email(p_email) then
    raise exception using errcode = 'JF018', message = 'not a test email';
  end if;
  delete from auth.users u where lower(u.email) = lower(btrim(p_email));
  get diagnostics v_deleted = row_count;
  return v_deleted > 0;
end;
$$;

revoke execute on function private.no_score_reason(bigint), private.require_test_player() from public, anon, authenticated;
revoke execute on function public.qa_last_email_code(text), public.qa_delete_email_account(text) from public, anon;
grant execute on function public.qa_last_email_code(text), public.qa_delete_email_account(text) to authenticated;
