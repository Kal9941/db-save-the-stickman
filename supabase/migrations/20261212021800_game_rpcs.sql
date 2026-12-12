-- R1-04 Game RPCs: start_or_resume_game, guess_letter, use_hint (F-001).
-- Design: docs/superpowers/specs/2026-12-11-r1-04-game-rpcs-design.md (approved 2026-12-11).
-- Clients reach game data only through these RPCs (approach A of R1-02); helpers live in a schema PostgREST does not expose.
-- Errors use custom SQLSTATEs JF001..JF008 (spec §6.6); the app maps the code, never the message.

-- ---------------------------------------------------------------------------
-- Schema additions (spec §5)
-- ---------------------------------------------------------------------------
alter table public.games add column last_action_at timestamptz;
-- Set when the game ends, so get_game can still say whether that game raised the level.
alter table public.games add column leveled_up boolean;
alter table public.game_rules
  add column min_action_interval_ms integer not null default 250 check (min_action_interval_ms >= 0);

create schema private;
revoke all on schema private from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------

-- Draws a difficulty with the weights of the given level (D-17).
create function private.draw_difficulty(p_level smallint)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_easy smallint;
  v_medium smallint;
  v_roll double precision := random() * 100;
begin
  select lc.easy_pct, lc.medium_pct into v_easy, v_medium
  from public.level_config lc where lc.level = p_level;
  if not found then
    return 'easy';
  end if;
  if v_roll < v_easy then
    return 'easy';
  elsif v_roll < v_easy + v_medium then
    return 'medium';
  end if;
  return 'hard';
end;
$$;

-- Picks a word for the user (spec §6.1 step 3): unplayed of the drawn difficulty, then unplayed of any
-- difficulty allowed at the level, then the least recently played of the drawn difficulty, then any active word.
create function private.pick_word(p_user uuid, p_difficulty text, p_level smallint)
returns bigint
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_word bigint;
begin
  select w.id into v_word
  from public.words w
  where w.active and w.difficulty = p_difficulty
    and not exists (select 1 from public.games g where g.user_id = p_user and g.word_id = w.id)
  order by random() limit 1;
  if v_word is not null then
    return v_word;
  end if;

  select w.id into v_word
  from public.words w
  join public.level_config lc on lc.level = p_level
  where w.active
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
  where w.active and w.difficulty = p_difficulty
  order by lp.last_played nulls first, random() limit 1;
  if v_word is not null then
    return v_word;
  end if;

  select w.id into v_word from public.words w where w.active order by random() limit 1;
  return v_word;
end;
$$;

-- Score of a game with the rules in force (D-16, spec §6.4): a loss is all zeros; a win is worth at least min_solved_points.
create function private.score_breakdown(p_game_id bigint, p_won boolean)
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
begin
  if not p_won then
    return '{"base": 0, "errorBonus": 0, "hintPenalty": 0, "total": 0}'::jsonb;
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
  return jsonb_build_object('base', v_base, 'errorBonus', v_bonus, 'hintPenalty', v_penalty,
                            'total', greatest(v_base + v_bonus - v_penalty, v_min));
end;
$$;

-- Rejects an action closer than game_rules.min_action_interval_ms to the previous one on the same game (JF007),
-- then records this action. Called after every other check, so a recorded action is always applied.
create function private.check_rate_limit(p_game_id bigint)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_last timestamptz;
  v_interval integer;
begin
  select g.last_action_at into v_last from public.games g where g.id = p_game_id;
  select gr.min_action_interval_ms into v_interval from public.game_rules gr;
  if v_last is not null and clock_timestamp() < v_last + make_interval(secs => v_interval / 1000.0) then
    raise exception using errcode = 'JF007', message = 'too fast';
  end if;
  update public.games set last_action_at = clock_timestamp() where id = p_game_id;
end;
$$;

-- Closes a game: status, points, profile total and level (never down, D-17). Returns the post-game profile.
create function private.finish_game(p_game_id bigint, p_won boolean)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_total integer := (private.score_breakdown(p_game_id, p_won) ->> 'total')::integer;
  v_user uuid;
  v_points integer;
  v_old_level smallint;
  v_new_level smallint;
begin
  select g.user_id into v_user from public.games g where g.id = p_game_id;

  select p.level into v_old_level from public.profiles p where p.user_id = v_user;
  update public.profiles set total_points = total_points + v_total
  where user_id = v_user
  returning total_points into v_points;

  select greatest(v_old_level, coalesce(max(lc.level), v_old_level)) into v_new_level
  from public.level_config lc where lc.min_points <= v_points;
  update public.profiles set level = v_new_level where user_id = v_user;

  update public.games
  set status = case when p_won then 'won' else 'lost' end, points = v_total, finished_at = now(),
      leveled_up = v_new_level > v_old_level
  where id = p_game_id;

  return jsonb_build_object('totalPoints', v_points, 'level', v_new_level, 'leveledUp', v_new_level > v_old_level);
end;
$$;

-- Builds the client view of a game (spec §6.5). The only code that turns a game row into what the app sees:
-- the word and its normalized form never leave it while the game is in progress.
create function private.game_state(p_game_id bigint)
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

-- ---------------------------------------------------------------------------
-- RPCs
-- ---------------------------------------------------------------------------

-- Returns the caller's open game (D-18) or creates one with a word picked by their level mix (D-17).
create function public.start_or_resume_game()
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

  select g.id into v_game from public.games g where g.user_id = v_uid and g.status = 'in_progress';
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
    select g.id into v_game from public.games g where g.user_id = v_uid and g.status = 'in_progress';
    return private.game_state(v_game) || '{"resumed": true}'::jsonb;
  end;

  return private.game_state(v_game) || '{"resumed": false}'::jsonb;
end;
$$;

-- Applies one letter to the caller's open game (spec §6.2); finishes it on win or loss.
create function public.guess_letter(p_game_id bigint, p_letter text)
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

-- Reveals the next hint of the caller's open game (spec §6.3), up to max_hints of their level (D-15, D-17).
-- The cost is applied when the game ends.
create function public.use_hint(p_game_id bigint)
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

-- Read-only state of one of the caller's games, for a response lost on the network (operator, 2026-12-11):
-- a finished game also carries the current profile and whether that game raised the level. Not rate limited.
create function public.get_game(p_game_id bigint)
returns jsonb
language plpgsql
stable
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
  select * into v_game from public.games g where g.id = p_game_id and g.user_id = v_uid;
  if not found then
    raise exception using errcode = 'JF002', message = 'game not found';
  end if;
  if v_game.status = 'in_progress' then
    return private.game_state(p_game_id);
  end if;
  return private.game_state(p_game_id) || (
    select jsonb_build_object('profile',
      jsonb_build_object('totalPoints', p.total_points, 'level', p.level, 'leveledUp', v_game.leveled_up))
    from public.profiles p where p.user_id = v_uid
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- Execute grants ([R-SEC], [R-ARCH] grants lesson): nothing for PUBLIC/anon; the RPCs for authenticated
-- (guests included, D-19); helpers for no client role.
-- ---------------------------------------------------------------------------
revoke execute on function
  private.draw_difficulty(smallint),
  private.pick_word(uuid, text, smallint),
  private.game_state(bigint),
  private.score_breakdown(bigint, boolean),
  private.check_rate_limit(bigint),
  private.finish_game(bigint, boolean),
  public.start_or_resume_game(),
  public.guess_letter(bigint, text),
  public.use_hint(bigint),
  public.get_game(bigint)
from public, anon, authenticated;

grant execute on function
  public.start_or_resume_game(), public.guess_letter(bigint, text), public.use_hint(bigint), public.get_game(bigint)
to authenticated;
