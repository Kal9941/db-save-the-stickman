-- R2 F-006 word of the day (D-20; spec docs/superpowers/specs/2026-12-13-r2-db-design.md §5.1-§5.3).
-- One medium word per America/Sao_Paulo date, same for everyone, chosen lazily by the first call of the day and then
-- removed from the normal draw (operator, 2026-12-13). One open game per kind: a daily game runs in parallel with the
-- normal one. x2 (game_rules.daily_multiplier) at finish. Day turn is lazy: moves on a past day's open daily game raise
-- JF011; start_daily, daily_status and get_game store it as lost with 0 points (a raise would roll that back).

-- ---------------------------------------------------------------------------
-- Schema
-- ---------------------------------------------------------------------------

alter table public.games
  add column kind text not null default 'normal' check (kind in ('normal', 'daily')),
  add column daily_date date,
  add constraint games_daily_date_matches_kind check ((kind = 'daily') = (daily_date is not null));
comment on column public.games.daily_date is 'BRT date of a daily game (D-20); null for normal games.';

drop index public.games_one_in_progress_per_user;
create unique index games_one_in_progress_per_kind on public.games (user_id, kind) where status = 'in_progress';
create unique index games_one_daily_per_day on public.games (user_id, daily_date) where kind = 'daily';

create table public.daily_words (
  day date primary key,
  word_id bigint not null unique references public.words (id)
);
comment on table public.daily_words is 'Word of the day per BRT date (D-20). Closed to clients; a word listed here never returns to the normal draw.';
alter table public.daily_words enable row level security;
revoke all on table public.daily_words from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------

create function private.brt_today()
returns date
language sql
stable
set search_path = ''
as $$
  select (now() at time zone 'America/Sao_Paulo')::date
$$;

-- Today's daily word id, chosen on first use among active medium words never used as a daily word (null if none left).
create function private.ensure_daily_word()
returns bigint
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_word bigint;
begin
  insert into public.daily_words (day, word_id)
  select private.brt_today(), w.id
  from public.words w
  where w.active and not w.test_only and w.difficulty = 'medium'
    and not exists (select 1 from public.daily_words dw where dw.word_id = w.id)
  order by random() limit 1
  on conflict do nothing;
  select dw.word_id into v_word from public.daily_words dw where dw.day = private.brt_today();
  return v_word;
end;
$$;

-- Stores every open daily game of a past day as lost with 0 points (no multiplier, no profile change).
create function private.expire_stale_daily(p_user uuid)
returns void
language sql
volatile
security definer
set search_path = ''
as $$
  update public.games
  set status = 'lost', points = 0, finished_at = now(), leveled_up = false
  where user_id = p_user and kind = 'daily' and status = 'in_progress' and daily_date < private.brt_today()
$$;

-- Position of a player in a day's daily ranking (D-35): won games of players with a nickname only.
create function private.daily_position(p_user uuid, p_day date)
returns integer
language sql
stable
security definer
set search_path = ''
as $$
  select r.pos::integer from (
    select g.user_id, row_number() over (order by g.wrong_count, g.hints_used, g.finished_at, g.id) as pos
    from public.games g join public.profiles p on p.user_id = g.user_id
    where g.kind = 'daily' and g.daily_date = p_day and g.status = 'won' and p.nickname is not null
  ) r where r.user_id = p_user
$$;

revoke execute on function private.brt_today(), private.ensure_daily_word(), private.expire_stale_daily(uuid),
  private.daily_position(uuid, date) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Changed game helpers
-- ---------------------------------------------------------------------------

-- Daily games: total x game_rules.daily_multiplier, with dailyMultiplier in the breakdown.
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
begin
  select g.kind, gr.daily_multiplier into v_kind, v_mult
  from public.games g cross join public.game_rules gr where g.id = p_game_id;
  if not p_won then
    return '{"base": 0, "errorBonus": 0, "hintPenalty": 0, "total": 0}'::jsonb
           || case when v_kind = 'daily' then jsonb_build_object('dailyMultiplier', v_mult) else '{}'::jsonb end;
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

-- Same state as R1 plus 'kind'.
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
                                         || jsonb_build_object('total', v_game.points))
  end;
end;
$$;

-- Normal draw: words used as a daily word are excluded from every path except the QA allow-list.
create or replace function private.pick_word(p_user uuid, p_difficulty text, p_level smallint)
returns bigint
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_word bigint;
begin
  if exists (select 1 from private.test_players tp where tp.user_id = p_user) then
    select w.id into v_word
    from private.test_players tp
    cross join lateral unnest(tp.words) with ordinality as u (word, ord)
    join public.words w on w.word = u.word and w.active
    left join (
      select g.word_id, max(g.started_at) as last_played
      from public.games g where g.user_id = p_user group by g.word_id
    ) lp on lp.word_id = w.id
    where tp.user_id = p_user
    order by lp.last_played nulls first, u.ord
    limit 1;
    return v_word;
  end if;

  select w.id into v_word
  from public.words w
  where w.active and not w.test_only and w.difficulty = p_difficulty
    and not exists (select 1 from public.daily_words dw where dw.word_id = w.id)
    and not exists (select 1 from public.games g where g.user_id = p_user and g.word_id = w.id)
  order by random() limit 1;
  if v_word is not null then
    return v_word;
  end if;

  select w.id into v_word
  from public.words w
  join public.level_config lc on lc.level = p_level
  where w.active and not w.test_only
    and not exists (select 1 from public.daily_words dw where dw.word_id = w.id)
    and ((w.difficulty = 'easy' and lc.easy_pct > 0)
      or (w.difficulty = 'medium' and lc.medium_pct > 0)
      or (w.difficulty = 'hard' and lc.hard_pct > 0))
    and not exists (select 1 from public.games g where g.user_id = p_user and g.word_id = w.id)
  order by random() limit 1;
  if v_word is not null then
    return v_word;
  end if;

  select w.id into v_word
  from public.words w
  left join (
    select g.word_id, max(g.started_at) as last_played
    from public.games g where g.user_id = p_user group by g.word_id
  ) lp on lp.word_id = w.id
  where w.active and not w.test_only and w.difficulty = p_difficulty
    and not exists (select 1 from public.daily_words dw where dw.word_id = w.id)
  order by lp.last_played nulls first, random() limit 1;
  if v_word is not null then
    return v_word;
  end if;

  select w.id into v_word from public.words w
  where w.active and not w.test_only and not exists (select 1 from public.daily_words dw where dw.word_id = w.id)
  order by random() limit 1;
  return v_word;
end;
$$;

-- has_open_game tracks the normal game only.
create or replace function private.finish_game(p_game_id bigint, p_won boolean)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_total integer := (private.score_breakdown(p_game_id, p_won) ->> 'total')::integer;
  v_user uuid;
  v_kind text;
  v_points integer;
  v_old_level smallint;
  v_new_level smallint;
  v_solved integer;
begin
  select g.user_id, g.kind into v_user, v_kind from public.games g where g.id = p_game_id;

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
      leveled_up = v_new_level > v_old_level
  where id = p_game_id;

  return jsonb_build_object('totalPoints', v_points, 'level', v_new_level, 'leveledUp', v_new_level > v_old_level,
                            'wordsSolved', v_solved);
end;
$$;

-- ---------------------------------------------------------------------------
-- Changed RPCs (signatures unchanged)
-- ---------------------------------------------------------------------------

-- Normal games only: a daily game is never returned here.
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

create or replace function public.guess_letter(p_game_id bigint, p_letter text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_game public.games;
  v_normalized text;
  v_letter text := upper(btrim(p_letter));
  v_won boolean;
  v_max_errors smallint;
  v_profile jsonb;
begin
  if v_uid is null then
    raise exception using errcode = 'JF001', message = 'not authenticated';
  end if;

  select * into v_game from public.games g where g.id = p_game_id for update;
  if not found or v_game.user_id <> v_uid then
    raise exception using errcode = 'JF002', message = 'game not found';
  end if;
  if v_game.status <> 'in_progress' then
    raise exception using errcode = 'JF003', message = 'game already finished';
  end if;
  if v_game.kind = 'daily' and v_game.daily_date < private.brt_today() then
    raise exception using errcode = 'JF011', message = 'daily game expired';
  end if;
  if v_letter is null or length(v_letter) <> 1 or ascii(v_letter) not between 65 and 90 then
    raise exception using errcode = 'JF004', message = 'invalid letter';
  end if;
  if v_letter = any (v_game.guessed_letters) then
    raise exception using errcode = 'JF005', message = 'letter already tried';
  end if;
  perform private.check_rate_limit(p_game_id);

  select w.normalized into v_normalized from public.words w where w.id = v_game.word_id;
  update public.games
  set guessed_letters = array_append(guessed_letters, v_letter),
      wrong_count = wrong_count + case when strpos(v_normalized, v_letter) = 0 then 1 else 0 end
  where id = p_game_id
  returning * into v_game;

  select not exists (
    select 1 from unnest(string_to_array(regexp_replace(v_normalized, '[ -]', '', 'g'), null)) as ch
    where ch <> all (v_game.guessed_letters)
  ) into v_won;
  select gr.max_errors into v_max_errors from public.game_rules gr;

  if v_won or v_game.wrong_count >= v_max_errors then
    v_profile := private.finish_game(p_game_id, v_won);
    return private.game_state(p_game_id) || jsonb_build_object('profile', v_profile);
  end if;
  return private.game_state(p_game_id);
end;
$$;

create or replace function public.use_hint(p_game_id bigint)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_game public.games;
  v_max_hints smallint;
begin
  if v_uid is null then
    raise exception using errcode = 'JF001', message = 'not authenticated';
  end if;

  select * into v_game from public.games g where g.id = p_game_id for update;
  if not found or v_game.user_id <> v_uid then
    raise exception using errcode = 'JF002', message = 'game not found';
  end if;
  if v_game.status <> 'in_progress' then
    raise exception using errcode = 'JF003', message = 'game already finished';
  end if;
  if v_game.kind = 'daily' and v_game.daily_date < private.brt_today() then
    raise exception using errcode = 'JF011', message = 'daily game expired';
  end if;
  select lc.max_hints into v_max_hints
  from public.profiles p join public.level_config lc on lc.level = p.level
  where p.user_id = v_uid;
  if v_game.hints_used >= coalesce(v_max_hints, 0) then
    raise exception using errcode = 'JF006', message = 'no hint left';
  end if;
  perform private.check_rate_limit(p_game_id);

  update public.games set hints_used = hints_used + 1 where id = p_game_id;
  return private.game_state(p_game_id);
end;
$$;

-- Now volatile: stores the caller's stale daily games as lost before reading.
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
  return private.game_state(p_game_id) || (
    select jsonb_build_object('profile',
      jsonb_build_object('totalPoints', p.total_points, 'level', p.level, 'leveledUp', v_game.leveled_up,
                         'wordsSolved', p.words_solved))
    from public.profiles p where p.user_id = v_uid
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- New RPCs
-- ---------------------------------------------------------------------------

-- Today's daily game of the caller (non-anonymous only): resumes the open one, returns the finished one, or creates it.
create function public.start_daily()
returns jsonb
language plpgsql
volatile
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

  v_word := private.ensure_daily_word();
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

-- Home card: available | in_progress (errorsLeft) | done (won, points, position or null, word).
create function public.daily_status()
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_today date := private.brt_today();
  v_game public.games;
  v_max_errors smallint;
begin
  if v_uid is null then
    raise exception using errcode = 'JF001', message = 'not authenticated';
  end if;
  if private.is_anonymous(v_uid) then
    raise exception using errcode = 'JF015', message = 'login required';
  end if;
  perform private.expire_stale_daily(v_uid);
  perform private.ensure_daily_word();

  select * into v_game from public.games g where g.user_id = v_uid and g.kind = 'daily' and g.daily_date = v_today;
  if not found then
    return jsonb_build_object('state', 'available', 'gameId', null, 'errorsLeft', null, 'won', null, 'points', null,
                              'position', null, 'word', null);
  end if;
  select gr.max_errors into v_max_errors from public.game_rules gr;
  if v_game.status = 'in_progress' then
    return jsonb_build_object('state', 'in_progress', 'gameId', v_game.id,
                              'errorsLeft', greatest(v_max_errors - v_game.wrong_count, 0), 'won', null, 'points', null,
                              'position', null, 'word', null);
  end if;
  return jsonb_build_object('state', 'done', 'gameId', v_game.id, 'errorsLeft', greatest(v_max_errors - v_game.wrong_count, 0),
                            'won', v_game.status = 'won', 'points', v_game.points,
                            'position', private.daily_position(v_uid, v_today),
                            'word', (select w.word from public.words w where w.id = v_game.word_id));
end;
$$;

revoke execute on function public.start_daily(), public.daily_status() from public, anon, authenticated;
grant execute on function public.start_daily(), public.daily_status() to authenticated;
