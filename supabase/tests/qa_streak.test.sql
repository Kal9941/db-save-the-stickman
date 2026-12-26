-- S-003 QA streak helpers (suite, app T-013): QA accounts (private.test_players) can seed a won-daily history ending
-- yesterday (qa_seed_streak) and get a fixed daily word (test_players.daily_word) so the suite can win the daily game
-- on purpose; the real daily word is never revealed. Normal players are untouched.
begin;
set local role postgres;
create extension if not exists pgtap with schema extensions;
-- On a remote project the CLI connects as cli_login_postgres (no USAGE on extensions, search_path "$user", public):
-- run as postgres with extensions in search_path, as on the local stack.
set local search_path = public, extensions;

select plan(12);

select has_column('private', 'test_players', 'daily_word', 'private.test_players.daily_word exists');

-- Fixtures: one normal medium word (the shared daily word on a fresh stack) and one test-only medium word for QA
update public.game_rules set min_action_interval_ms = 0, min_scored_game_ms = 0;
update public.words set active = false;
insert into public.categories (name) values ('Teste QA sequência');
insert into public.words (word, category_id, difficulty, hints, test_only)
select w, (select id from public.categories where name = 'Teste QA sequência'), 'medium', array['q1', 'q2', 'q3'], t
from (values ('CAMBUCÁ', false), ('PITOMBA', true)) as v (w, t);

insert into auth.users (id, aud, role, email, is_anonymous) values
  ('a1000000-0000-0000-0000-000000000001', 'authenticated', 'authenticated', 'player@example.com', false),
  ('e1000000-0000-0000-0000-000000000001', 'authenticated', 'authenticated', 'qa-streak@example.com', false);
insert into private.test_players (user_id, words, daily_word)
values ('e1000000-0000-0000-0000-000000000001', array['PITOMBA'], 'PITOMBA');

create temp table st (k text primary key, v jsonb);
grant all on st to authenticated;
create function pg_temp.as_user(p_user uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, true)
$$;
create function pg_temp.daily_word_of(p_user uuid) returns text language sql as $$
  select w.word from public.games g join public.words w on w.id = g.word_id
  where g.user_id = p_user and g.kind = 'daily' and g.daily_date = private.brt_today()
$$;

set local role authenticated;

-- Only QA accounts, valid day counts
select pg_temp.as_user('a1000000-0000-0000-0000-000000000001');
select throws_ok($$ select public.qa_seed_streak(2) $$, 'JF009', null, 'qa_seed_streak refuses unlisted players');
select pg_temp.as_user('e1000000-0000-0000-0000-000000000001');
select throws_ok($$ select public.qa_seed_streak(-1) $$, 'JF017', null, 'qa_seed_streak: a negative day count gives JF017');

-- QA: two won daily games ending yesterday → streak 2, a win today reaches the 3-day milestone
insert into st select 'seed', public.qa_seed_streak(2);
select is((select array[(v ->> 'streak')::int, (v ->> 'nextMilestone')::int, (v ->> 'nextBonus')::int] from st where k = 'seed'),
          array[2, 3, 10], 'qa_seed_streak returns the streak and the next milestone');
select is((public.daily_status() ->> 'streak')::int, 2, 'daily_status sees the seeded streak before today is played');

set local role postgres;
select is((select array[count(*)::int, coalesce(sum(g.points), 0)::int, min(g.daily_date - private.brt_today()), max(g.daily_date - private.brt_today())]
           from public.games g where g.user_id = 'e1000000-0000-0000-0000-000000000001' and g.kind = 'daily' and g.status = 'won'),
          array[2, 0, -2, -1], 'qa_seed_streak: 2 won daily games on the 2 days before today, 0 points (rankings untouched)');

-- Fixed QA daily word vs. the shared one
set local role authenticated;
insert into st select 'qa_daily', public.start_daily();
select pg_temp.as_user('a1000000-0000-0000-0000-000000000001');
select public.start_daily();
set local role postgres;
select is(pg_temp.daily_word_of('e1000000-0000-0000-0000-000000000001'), 'PITOMBA',
          'start_daily gives the QA account its fixed daily word');
select is(pg_temp.daily_word_of('a1000000-0000-0000-0000-000000000001'),
          (select w.word from public.daily_words dw join public.words w on w.id = dw.word_id where dw.day = private.brt_today() and dw.language = 'pt'),
          'a normal player still gets the shared daily word');

-- The QA account wins on purpose: day 3 → +10
select pg_temp.as_user('e1000000-0000-0000-0000-000000000001');
set local role authenticated;
create function pg_temp.win(p_id bigint) returns jsonb language plpgsql as $$
declare
  v_letter text;
  v_state jsonb;
begin
  foreach v_letter in array array['P', 'I', 'T', 'O', 'M', 'B', 'A'] loop
    v_state := public.guess_letter(p_id, v_letter);
    exit when v_state ->> 'status' <> 'in_progress';
  end loop;
  return v_state;
end;
$$;
insert into st select 'won', pg_temp.win((select (v ->> 'gameId')::bigint from st where k = 'qa_daily'));
select is((select array[(v #>> '{breakdown,streakDays}')::int, (v #>> '{breakdown,streakBonus}')::int] from st where k = 'won'),
          array[3, 10], 'after qa_seed_streak(2), winning the fixed daily word reaches day 3 (+10)');

-- qa_reset_player clears everything qa_seed_streak created
select public.qa_reset_player(0);
set local role postgres;
select is((select count(*)::int from public.games where user_id = 'e1000000-0000-0000-0000-000000000001'), 0,
          'qa_reset_player clears the seeded daily games');
set local role authenticated;
select is((public.qa_seed_streak(0) ->> 'streak')::int, 0, 'qa_seed_streak(0) leaves no history: streak 0');

set local role postgres;
select ok(not has_function_privilege('anon', 'public.qa_seed_streak(integer)', 'execute')
          and has_function_privilege('authenticated', 'public.qa_seed_streak(integer)', 'execute'),
          'qa_seed_streak: authenticated only');

select * from finish();
rollback;
