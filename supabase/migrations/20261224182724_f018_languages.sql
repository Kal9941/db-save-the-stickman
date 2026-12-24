-- F-018 (delivery 1) play in Portuguese, English and Spanish (app R6-09, D-61..D-66).
-- language ('pt' | 'en' | 'es') on categories, words and the word of the day; everything that exists is Portuguese.
-- start_or_resume_game, start_daily and daily_status take p_language, default 'pt': one function each (no overload), so
-- installed versions, which send nothing, keep playing in Portuguese (D-38). The game state returns language.
-- An open game, or the daily attempt of the day, is returned as it is whatever language is asked. Points, level,
-- streak and rankings stay single (D-62). Error: JF026 unknown language. The words come in later migrations.

alter table public.categories
  add column language text not null default 'pt' check (language in ('pt', 'en', 'es')),
  drop constraint categories_name_key,
  add constraint categories_language_name_key unique (language, name),
  add constraint categories_id_language_key unique (id, language);

-- A word always has the language of its category
alter table public.words
  add column language text not null default 'pt',
  drop constraint words_word_key,
  add constraint words_language_word_key unique (language, word),
  add constraint words_id_language_key unique (id, language),
  drop constraint words_category_id_fkey,
  add constraint words_category_id_fkey foreign key (category_id, language) references public.categories (id, language);

-- One word per day and language
alter table public.daily_words
  add column language text not null default 'pt',
  drop constraint daily_words_pkey,
  add primary key (day, language),
  drop constraint daily_words_word_id_fkey,
  add constraint daily_words_word_id_fkey foreign key (word_id, language) references public.words (id, language);

create function private.check_language(p_language text)
returns void
language plpgsql
immutable
set search_path = ''
as $$
begin
  if p_language is null or p_language not in ('pt', 'en', 'es') then
    raise exception using errcode = 'JF026', message = 'unknown language';
  end if;
end;
$$;

-- ---------------------------------------------------------------------------
-- Draws: same rules (D-17, F-006), inside one language
-- ---------------------------------------------------------------------------

drop function private.pick_word(uuid, text, smallint);
create function private.pick_word(p_user uuid, p_difficulty text, p_level smallint, p_language text default 'pt')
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
    join public.words w on w.word = u.word and w.language = p_language and w.active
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
  where w.active and w.language = p_language and not w.test_only and w.difficulty = p_difficulty
    and not exists (select 1 from public.daily_words dw where dw.word_id = w.id)
    and not exists (select 1 from public.games g where g.user_id = p_user and g.word_id = w.id)
  order by random() limit 1;
  if v_word is not null then
    return v_word;
  end if;

  select w.id into v_word
  from public.words w
  join public.level_config lc on lc.level = p_level
  where w.active and w.language = p_language and not w.test_only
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
  where w.active and w.language = p_language and not w.test_only and w.difficulty = p_difficulty
    and not exists (select 1 from public.daily_words dw where dw.word_id = w.id)
  order by lp.last_played nulls first, random() limit 1;
  if v_word is not null then
    return v_word;
  end if;

  select w.id into v_word from public.words w
  where w.active and w.language = p_language and not w.test_only and not exists (select 1 from public.daily_words dw where dw.word_id = w.id)
  order by random() limit 1;
  return v_word;
end;
$$;

drop function private.ensure_daily_word();
create function private.ensure_daily_word(p_language text default 'pt')
returns bigint
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_word bigint;
begin
  insert into public.daily_words (day, language, word_id)
  select private.brt_today(), p_language, w.id
  from public.words w
  where w.active and w.language = p_language and not w.test_only and w.difficulty = 'medium'
    and not exists (select 1 from public.daily_words dw where dw.word_id = w.id)
  order by random() limit 1
  on conflict do nothing;
  select dw.word_id into v_word from public.daily_words dw where dw.day = private.brt_today() and dw.language = p_language;
  return v_word;
end;
$$;

-- Same as F-009, plus language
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
    'language', v_word.language,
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

-- ---------------------------------------------------------------------------
-- RPCs: dropped and created again because the parameter list changes
-- ---------------------------------------------------------------------------

drop function public.start_or_resume_game();
create function public.start_or_resume_game(p_language text default 'pt')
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
  perform private.check_language(p_language);

  select g.id into v_game from public.games g where g.user_id = v_uid and g.kind = 'normal' and g.status = 'in_progress';
  if v_game is not null then
    return private.game_state(v_game) || '{"resumed": true}'::jsonb;
  end if;

  perform private.sync_month(v_uid);
  select p.level into v_level from public.profiles p where p.user_id = v_uid;
  if not found then
    raise exception using errcode = 'JF001', message = 'no profile for the caller';
  end if;

  v_word := private.pick_word(v_uid, private.draw_difficulty(v_level), v_level, p_language);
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

-- A QA account gets its fixed daily word, or the first word of its list in the language asked (S-003)
drop function public.start_daily();
create function public.start_daily(p_language text default 'pt')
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
  perform private.check_language(p_language);
  perform private.expire_stale_daily(v_uid);

  select g.id into v_game from public.games g where g.user_id = v_uid and g.kind = 'daily' and g.daily_date = v_today;
  if v_game is not null then
    return private.game_state(v_game) || '{"resumed": true}'::jsonb;
  end if;

  select w.id into v_word
  from private.test_players tp join public.words w on w.word = any (array[tp.daily_word] || tp.words)
    and w.language = p_language and w.test_only
  where tp.user_id = v_uid and tp.daily_word is not null
  order by array_position(array[tp.daily_word] || tp.words, w.word) limit 1;
  if v_word is null then
    v_word := private.ensure_daily_word(p_language);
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

drop function public.daily_status();
create function public.daily_status(p_language text default 'pt')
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
  perform private.check_language(p_language);
  perform private.expire_stale_daily(v_uid);
  v_word := private.ensure_daily_word(p_language);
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

-- ---------------------------------------------------------------------------
-- Nickname filter (D-40): Spanish terms and more English ones. whole_only = short, or common inside ordinary words
-- and names (Vergara, Calculo, Therapist). Existing nicknames are not re-checked.
-- ---------------------------------------------------------------------------

insert into private.blocked_terms (term) values
  ('pendejo'), ('cabron'), ('gilipollas'), ('maricon'), ('mierda'), ('joder'), ('hijoputa'), ('hijodeputa'),
  ('hijueputa'), ('malparido'), ('gonorrea'), ('chingar'), ('chingada'), ('chupapija'), ('mamaguevo'), ('mamahuevo'),
  ('carajo'), ('cojones'), ('follar'), ('putita'), ('sudaca'), ('negrata'), ('retrasado'), ('subnormal'),
  ('mongolico'), ('cocksuck'), ('dickhead'), ('jackass'), ('bollocks'), ('blowjob'), ('handjob'), ('jizz'),
  ('vagina'), ('pedophile'), ('paedophile'), ('molester'), ('wetback'), ('pornhub')
on conflict (term) do nothing;

insert into private.blocked_terms (term, whole_only) values
  ('verga', true), ('culo', true), ('culero', true), ('polla', true), ('pija', true), ('puto', true), ('putos', true), ('putas', true),
  ('zorra', true), ('perra', true), ('cono', true), ('marica', true), ('mamon', true), ('travelo', true), ('pinche', true), ('violador', true),
  ('twat', true), ('prick', true), ('arse', true), ('cum', true), ('penis', true), ('rapist', true), ('rape', true), ('boner', true),
  ('tits', true), ('boobs', true), ('spic', true), ('chink', true), ('gook', true), ('coon', true), ('dyke', true), ('paki', true),
  ('anal', true), ('anus', true), ('porn', true), ('wank', true)
on conflict (term) do nothing;

-- ---------------------------------------------------------------------------
-- Access
-- ---------------------------------------------------------------------------

revoke execute on function private.check_language(text), private.pick_word(uuid, text, smallint, text),
  private.ensure_daily_word(text) from public, anon, authenticated;
revoke execute on function public.start_or_resume_game(text), public.start_daily(text), public.daily_status(text)
  from public, anon, authenticated;
grant execute on function public.start_or_resume_game(text), public.start_daily(text), public.daily_status(text)
  to authenticated;
