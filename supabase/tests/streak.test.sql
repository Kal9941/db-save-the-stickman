-- F-009 engagement (app R4-01): daily streak of won words of the day with a milestone bonus added after the x2, and the
-- weekly ranking (Monday 00:00 BRT to now). The streak is a snapshot stored on each finished daily game
-- (games.streak_days), so a finished game keeps the breakdown it was played with.
begin;
set local role postgres;
create extension if not exists pgtap with schema extensions;
-- On a remote project the CLI connects as cli_login_postgres (no USAGE on extensions, search_path "$user", public):
-- run as postgres with extensions in search_path, as on the local stack.
set local search_path = public, extensions;

select plan(30);

-- Config
select has_table('public', 'streak_milestones', 'public.streak_milestones exists');
select results_eq($$ select days, bonus from public.streak_milestones order by days $$,
                  $$ values (3, 10), (7, 25), (15, 50), (30, 100) $$, 'streak_milestones: 3/7/15/30 → +10/+25/+50/+100');
select ok(has_table_privilege('authenticated', 'public.streak_milestones', 'select')
          and not has_table_privilege('authenticated', 'public.streak_milestones', 'insert'),
          'streak_milestones: readable, not writable by clients');
select is(array[private.streak_bonus(1), private.streak_bonus(2), private.streak_bonus(3), private.streak_bonus(4),
                private.streak_bonus(7), private.streak_bonus(15), private.streak_bonus(30), private.streak_bonus(45),
                private.streak_bonus(60), private.streak_bonus(90)],
          array[0, 0, 10, 0, 25, 50, 100, 0, 100, 100], 'streak_bonus: milestones, then +100 every 30 days');
select is(array[(private.next_streak_milestone(1) ->> 'days')::int, (private.next_streak_milestone(3) ->> 'days')::int,
                (private.next_streak_milestone(4) ->> 'days')::int, (private.next_streak_milestone(16) ->> 'days')::int,
                (private.next_streak_milestone(31) ->> 'days')::int, (private.next_streak_milestone(61) ->> 'days')::int,
                (private.next_streak_milestone(31) ->> 'bonus')::int],
          array[3, 3, 7, 30, 60, 90, 100], 'next_streak_milestone: smallest milestone at or above the reach');

-- Fixtures: one medium word (the daily word on a fresh stack; on dev the day's word may already exist)
update public.game_rules set min_action_interval_ms = 0, min_scored_game_ms = 0;
update public.words set active = false;
insert into public.categories (name) values ('Teste sequência');
insert into public.words (word, category_id, difficulty, hints)
values ('JENIPAPO', (select id from public.categories where name = 'Teste sequência'), 'medium', array['s1', 's2', 's3']);

-- Google players with a nickname: u1..u10 (streak), w1, w2, w4, w5 (weekly); w3 without a nickname
insert into auth.users (id, aud, role, email, is_anonymous)
select ('f0000000-0000-0000-0000-0000000000' || lpad(n::text, 2, '0'))::uuid, 'authenticated', 'authenticated',
       'streak' || n || '@example.com', false
from generate_series(1, 15) n;
update public.profiles p set nickname = 'stk' || right(p.user_id::text, 2)
where p.user_id::text like 'f0000000-0000-0000-0000-0000000000%' and p.user_id <> 'f0000000-0000-0000-0000-000000000013';

create temp table st (k text primary key, v jsonb);
grant all on st to authenticated;

create function pg_temp.u(n int) returns uuid language sql as $$
  select ('f0000000-0000-0000-0000-0000000000' || lpad(n::text, 2, '0'))::uuid
$$;
create function pg_temp.as_user(n int) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', pg_temp.u(n), 'role', 'authenticated')::text, true)
$$;
-- A finished daily game p_days_ago days ago with a stored streak snapshot (fixture word; no profile points)
create function pg_temp.past_daily(n int, p_days_ago int, p_status text, p_streak int) returns void language sql as $$
  insert into public.games (user_id, word_id, status, points, finished_at, kind, daily_date, streak_days, streak_bonus)
  values (pg_temp.u(n), (select id from public.words where word = 'JENIPAPO'), p_status,
          case when p_status = 'won' then 40 else 0 end, now() - make_interval(days => p_days_ago), 'daily',
          private.brt_today() - p_days_ago, p_streak, 0)
$$;
-- A finished normal game with the given points and finish time
create function pg_temp.past_normal(n int, p_points int, p_at timestamptz, p_status text default 'won') returns void
language sql as $$
  insert into public.games (user_id, word_id, status, points, started_at, finished_at)
  values (pg_temp.u(n), (select id from public.words where word = 'JENIPAPO'), p_status, p_points, p_at, p_at)
$$;

select pg_temp.past_daily(2, 1, 'won', 2);
select pg_temp.past_daily(3, 1, 'won', 6);
select pg_temp.past_daily(4, 1, 'won', 14);
select pg_temp.past_daily(5, 1, 'won', 29);
select pg_temp.past_daily(6, 1, 'won', 59);
select pg_temp.past_daily(7, 2, 'won', 5);
select pg_temp.past_daily(8, 1, 'won', 4);
select pg_temp.past_daily(9, 1, 'won', 2);
-- u10: yesterday's daily game still open (expires as lost at the next daily call)
insert into public.games (user_id, word_id, kind, daily_date)
values (pg_temp.u(10), (select id from public.words where word = 'JENIPAPO'), 'daily', private.brt_today() - 1);

-- Today's daily word, the letters that win it and the x2 total of a clean win
select private.ensure_daily_word();
insert into st select 'win', to_jsonb(array(
  select distinct ch from public.words w, unnest(string_to_array(regexp_replace(w.normalized, '[ -]', '', 'g'), null)) ch
  where w.id = (select dw.word_id from public.daily_words dw where dw.day = private.brt_today() and dw.language = 'pt')));
insert into st select 'miss', to_jsonb(array(
  select l from unnest(string_to_array('ABCDEFGHIJKLMNOPQRSTUVWXYZ', null)) l
  where l <> all (array(select jsonb_array_elements_text(v) from st where k = 'win'))));
insert into st
select 'clean', to_jsonb((greatest(dp.base_points + least(gr.error_bonus * gr.max_errors, gr.max_error_bonus), gr.min_solved_points)
                          * gr.daily_multiplier))
from public.difficulty_points dp cross join public.game_rules gr
where dp.difficulty = (select w.difficulty from public.words w join public.daily_words dw on dw.word_id = w.id
                       where dw.day = private.brt_today() and dw.language = 'pt');

create function pg_temp.letters(p_key text) returns text[] language sql as $$
  select array(select jsonb_array_elements_text(v) from st where k = p_key)
$$;
create function pg_temp.clean() returns int language sql as $$ select (v #>> '{}')::int from st where k = 'clean' $$;
-- Starts the caller's daily game and plays it to the end with the given letters
create function pg_temp.play_daily(p_letters text[]) returns jsonb language plpgsql as $$
declare
  v_id bigint := (public.start_daily() ->> 'gameId')::bigint;
  v_letter text;
  v_state jsonb;
begin
  foreach v_letter in array p_letters loop
    v_state := public.guess_letter(v_id, v_letter);
    exit when v_state ->> 'status' <> 'in_progress';
  end loop;
  return v_state;
end;
$$;
create function pg_temp.streak(p_state jsonb) returns int[] language sql as $$
  select array[(p_state #>> '{breakdown,streakDays}')::int, (p_state #>> '{breakdown,streakBonus}')::int]
$$;
create function pg_temp.pos(p_nick text) returns int language sql as $$
  select (r ->> 'position')::int from st, jsonb_array_elements(v -> 'rows') r where k = 'w11' and r ->> 'nickname' = p_nick
$$;
-- Ids clients cannot look up themselves: u3's game of yesterday and a finished normal game of u1
insert into st select 'u3_yesterday', to_jsonb(g.id) from public.games g
where g.user_id = pg_temp.u(3) and g.daily_date = private.brt_today() - 1;
select pg_temp.past_normal(1, 20, now() - interval '1 hour');
insert into st select 'u1_normal', to_jsonb(g.id) from public.games g where g.user_id = pg_temp.u(1) and g.kind = 'normal';
create function pg_temp.id(p_key text) returns bigint language sql as $$ select (v #>> '{}')::bigint from st where k = p_key $$;

set local role authenticated;

-- u1: first win ever → streak 1, no bonus
select pg_temp.as_user(1);
insert into st select 'u1', pg_temp.play_daily(pg_temp.letters('win'));
select is(pg_temp.streak((select v from st where k = 'u1')), array[1, 0], 'streak_first: first won daily → streak 1, no bonus');

-- u2: won yesterday at 2 → today's win reaches the 3-day milestone
select pg_temp.as_user(2);
insert into st select 'u2', pg_temp.play_daily(pg_temp.letters('win'));
select is(pg_temp.streak((select v from st where k = 'u2')), array[3, 10], 'streak_milestone_3: day 3 → +10');
select is((select (v #>> '{breakdown,total}')::int from st where k = 'u2'), pg_temp.clean() + 10,
          'streak_bonus_after_x2: total = clean daily total (already x2) + bonus, the bonus is not multiplied');
select is((select (v #>> '{profile,totalPoints}')::int from st where k = 'u2'), pg_temp.clean() + 10,
          'streak_bonus_counts: the bonus reaches profile total points');
select is((select array[(r ->> 'streak')::int, (r ->> 'nextMilestone')::int, (r ->> 'nextBonus')::int] from public.daily_status() r),
          array[3, 7, 25], 'daily_status_streak: after today''s win, streak 3 and the next milestone 7 (+25)');

-- u3: won yesterday at 6 → before playing the streak is alive (6) and a win today reaches 7
select pg_temp.as_user(3);
select is((select array[(r ->> 'streak')::int, (r ->> 'nextMilestone')::int, (r ->> 'nextBonus')::int] from public.daily_status() r),
          array[6, 7, 25], 'daily_status_streak: yesterday''s streak is alive before today is played');
insert into st select 'u3', pg_temp.play_daily(pg_temp.letters('win'));
select is(pg_temp.streak((select v from st where k = 'u3')), array[7, 25], 'streak_milestone_7: day 7 → +25');
select is((public.get_game(pg_temp.id('u3_yesterday')) #>> '{breakdown,streakDays}')::int,
          6, 'streak_snapshot: yesterday''s finished game keeps its own streak in the breakdown');

select pg_temp.as_user(4);
select is(pg_temp.streak(pg_temp.play_daily(pg_temp.letters('win'))), array[15, 50], 'streak_milestone_15: day 15 → +50');
select pg_temp.as_user(5);
select is(pg_temp.streak(pg_temp.play_daily(pg_temp.letters('win'))), array[30, 100], 'streak_milestone_30: day 30 → +100');
select pg_temp.as_user(6);
select is(pg_temp.streak(pg_temp.play_daily(pg_temp.letters('win'))), array[60, 100], 'streak_milestone_60: day 60 → +100 (every 30 days)');

-- u7: last win two days ago → the streak is broken; today's win starts again at 1
select pg_temp.as_user(7);
select is((select array[(r ->> 'streak')::int, (r ->> 'nextMilestone')::int, (r ->> 'nextBonus')::int] from public.daily_status() r),
          array[0, 3, 10], 'streak_gap: a day without a won daily breaks the streak');
select is(pg_temp.streak(pg_temp.play_daily(pg_temp.letters('win'))), array[1, 0], 'streak_gap: the next win is day 1');

-- u8: won yesterday at 4, loses today → 0, no bonus
select pg_temp.as_user(8);
insert into st select 'u8', pg_temp.play_daily(pg_temp.letters('miss'));
select is(pg_temp.streak((select v from st where k = 'u8')) || (select (v #>> '{breakdown,total}')::int from st where k = 'u8'),
          array[0, 0, 0], 'streak_loss: a lost daily → streak 0, bonus 0, total 0');
select is((select array[(r ->> 'streak')::int, (r ->> 'nextMilestone')::int] from public.daily_status() r),
          array[0, 3], 'streak_loss: daily_status shows the broken streak');

-- u9: won yesterday at 2, today's game still open → streak 2 still alive
select pg_temp.as_user(9);
select public.start_daily();
select is((public.daily_status() ->> 'streak')::int, 2, 'daily_status_streak: an open daily game keeps yesterday''s streak');

-- u10: yesterday's open daily game expires as lost with streak 0
select pg_temp.as_user(10);
select is((public.daily_status() ->> 'streak')::int, 0, 'streak_expired: an expired daily game counts as a loss');
set local role postgres;
select is((select array[g.streak_days, g.streak_bonus, g.points] from public.games g
           where g.user_id = pg_temp.u(10) and g.daily_date = private.brt_today() - 1),
          array[0, 0, 0], 'streak_expired: the expired game stores streak 0, bonus 0, 0 points');

-- Normal games carry no streak keys
set local role authenticated;
select pg_temp.as_user(1);
select ok(not (public.get_game(pg_temp.id('u1_normal')) -> 'breakdown' ? 'streakDays'),
          'streak_normal: a normal game has no streak in its breakdown');

-- Weekly ranking: games finished from Monday 00:00 BRT; Sunday 23:59 BRT is last week
set local role postgres;
select is(to_char(private.brt_week_start() at time zone 'America/Sao_Paulo', 'ID HH24:MI'), '1 00:00',
          'brt_week_start: Monday 00:00 in America/Sao_Paulo');
select pg_temp.past_normal(11, 1000, private.brt_week_start() - interval '1 minute');
select pg_temp.past_normal(11, 30, private.brt_week_start());
select pg_temp.past_normal(12, 500, private.brt_week_start() + interval '1 minute');
select pg_temp.past_normal(13, 900, private.brt_week_start() + interval '1 minute');
select pg_temp.past_normal(14, 100, private.brt_week_start() + interval '2 minutes');
select pg_temp.past_normal(14, 100, private.brt_week_start() + interval '3 minutes');
select pg_temp.past_normal(15, 200, private.brt_week_start() + interval '2 minutes');

set local role authenticated;
select pg_temp.as_user(11);
insert into st select 'w11', public.get_ranking('weekly', 100);
select is((select (v #>> '{me,totalPoints}')::int from st where k = 'w11'), 30,
          'weekly_window: Monday 00:00 BRT counts, Sunday 23:59 does not');
select ok(pg_temp.pos('stk12') < pg_temp.pos('stk11'), 'weekly_order: more weekly points first');
select ok(pg_temp.pos('stk15') < pg_temp.pos('stk14'), 'weekly_tiebreak: same points → who reached the total first (F-012)');
select ok(not exists (select 1 from st, jsonb_array_elements(v -> 'rows') r where k = 'w11' and r ->> 'nickname' is null),
          'weekly_nickname_only: players without a nickname are not listed');
select pg_temp.as_user(13);
select is((select array[r #>> '{me,position}', r #>> '{me,totalPoints}'] from public.get_ranking('weekly') r),
          array[null, '900'], 'weekly_me: without a nickname, position null and the weekly points');

select * from finish();
rollback;
