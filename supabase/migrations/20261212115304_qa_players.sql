-- S-001 QA players (operator, 2026-12-12): a deterministic, mock-free way for the Appium suite to play known words.
-- Everything is gated by private.test_players, which this migration leaves EMPTY: rows (and the test-only words) are
-- added only on dev by a dev-only script, so on prod none of this has any effect.

-- Test-only words never enter a normal draw.
alter table public.words add column test_only boolean not null default false;
comment on column public.words.test_only is 'Fixed QA word (S-001): drawn only for players in private.test_players.';

create table private.test_players (
  user_id uuid primary key references auth.users (id) on delete cascade,
  words text[] not null check (cardinality(words) > 0)
);
comment on table private.test_players is
  'S-001 allow-list of QA accounts and their word sequence (words.word values, in order). Filled only on dev.';
revoke all on private.test_players from public, anon, authenticated;

-- Same rules as before for normal players, now excluding test_only words; a listed player gets the first word of
-- their list not played since the last reset, then the least recently played one.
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
    and not exists (select 1 from public.games g where g.user_id = p_user and g.word_id = w.id)
  order by random() limit 1;
  if v_word is not null then
    return v_word;
  end if;

  select w.id into v_word
  from public.words w
  join public.level_config lc on lc.level = p_level
  where w.active and not w.test_only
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
  order by lp.last_played nulls first, random() limit 1;
  if v_word is not null then
    return v_word;
  end if;

  select w.id into v_word from public.words w where w.active and not w.test_only order by random() limit 1;
  return v_word;
end;
$$;

-- QA only: a listed player sets their own total points (level follows) and clears their games, so the word sequence
-- restarts. Unlisted callers get JF009, so on prod (empty list) it does nothing.
create function public.qa_reset_player(p_total_points integer)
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
  update public.profiles p set total_points = p_total_points, level = v_level, words_solved = 0
   where p.user_id = v_uid;
  return jsonb_build_object('totalPoints', p_total_points, 'level', v_level, 'wordsSolved', 0);
end;
$$;

revoke execute on function public.qa_reset_player(integer) from public, anon, authenticated;
grant execute on function public.qa_reset_player(integer) to authenticated;
