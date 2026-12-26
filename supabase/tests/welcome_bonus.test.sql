-- F-020 welcome bonus (app R6-10, D-69): once per player, guests included; counts in total, month, level and rankings,
-- never as a game.
begin transaction isolation level repeatable read;
set local role postgres;
create extension if not exists pgtap with schema extensions;
-- On a remote project the CLI connects as cli_login_postgres (no USAGE on extensions, search_path "$user", public):
-- run as postgres with extensions in search_path, as on the local stack.
set local search_path = public, extensions;

select plan(37);

-- Fixtures: only this test's players are ranked. 1 = guest, 2 and 3 = accounts with a nickname, 4 = QA account
delete from private.ranking_snapshots;
delete from private.ranking_periods;
delete from public.games;
update public.profiles set nickname = null;
insert into private.ranking_periods (period, period_start) values
  ('daily', private.brt_today() - 2),
  ('weekly', private.ranking_period_start('weekly', private.brt_today()) - 7),
  ('monthly', (private.ranking_period_start('monthly', private.brt_today()) - interval '1 month')::date);
insert into public.categories (name) values ('Teste bonus');
insert into public.words (word, category_id, difficulty, hints)
values ('BOASVINDAS', (select id from public.categories where name = 'Teste bonus'), 'medium', array['d1', 'd2', 'd3']);
insert into auth.users (id, aud, role, email, is_anonymous)
select ('f2000000-0000-0000-0000-00000000000' || n)::uuid, 'authenticated', 'authenticated',
       case when n > 1 then 'bonus' || n || '@example.com' end, n = 1
from generate_series(1, 4) as n;
create function pg_temp.u(n int) returns uuid language sql as $$
  select ('f2000000-0000-0000-0000-00000000000' || n)::uuid
$$;
create function pg_temp.as_user(n int) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', pg_temp.u(n), 'role', 'authenticated')::text, true)
$$;
update public.profiles set nickname = 'bonus2' where user_id = pg_temp.u(2);
update public.profiles set nickname = 'bonus3' where user_id = pg_temp.u(3);
insert into private.test_players (user_id, words) values (pg_temp.u(4), array['QA']);

-- Config and access
select is((select welcome_bonus_points from public.game_rules), 20, 'the bonus is 20 points');
select throws_ok('update public.game_rules set welcome_bonus_points = 0', '23514', null, 'the bonus is at least 1 point');
select is_definer('public', 'claim_welcome_bonus', array[]::text[], 'claim_welcome_bonus() is security definer');
select ok(not has_function_privilege('anon', 'public.claim_welcome_bonus()', 'execute'), 'anon cannot claim');
select ok(has_function_privilege('authenticated', 'public.claim_welcome_bonus()', 'execute'), 'a signed-in user can claim');
set local role anon;
select is((select welcome_bonus_points from public.game_rules), 20, 'anon reads the amount');
select set_config('request.jwt.claims', json_build_object('role', 'authenticated')::text, true);
set local role authenticated;
select throws_ok('select public.claim_welcome_bonus()', 'JF001', null, 'no user id in the session: JF001');
select set_config('request.jwt.claims',
  json_build_object('sub', 'f2000000-0000-0000-0000-0000000000ff', 'role', 'authenticated')::text, true);
select throws_ok('select public.claim_welcome_bonus()', 'JF001', null, 'a deleted account (stale session): JF001');

-- Guest: first claim, repeated claim, own profile
select pg_temp.as_user(1);
select is((select welcome_bonus from public.profiles), null, 'before the claim the own profile shows no bonus');
select is(public.claim_welcome_bonus(),
  '{"granted": true, "amount": 20, "totalPoints": 20, "level": 1, "monthPoints": 20}'::jsonb, 'a guest receives the bonus');
select is(public.claim_welcome_bonus(),
  '{"granted": false, "amount": 20, "totalPoints": 20, "level": 1, "monthPoints": 20}'::jsonb,
  'a second claim grants nothing and is not an error');
select results_eq('select welcome_bonus, total_points, month_points, words_solved, has_open_game from public.profiles',
  'values (20, 20, 20, 0, false)', 'the own profile shows the bonus; no solved word, no open game');
select throws_ok('update public.profiles set welcome_bonus = null', '42501', null, 'a client cannot clear the bonus');
set local role postgres;
select is((select count(*)::integer from public.games where user_id = pg_temp.u(1)), 0, 'the bonus is not a game');
select is((select welcome_bonus from public.profiles where user_id = pg_temp.u(2)), null, 'other players are untouched');

-- A changed amount: who received keeps what was received
update public.game_rules set welcome_bonus_points = 30;
select pg_temp.as_user(1);
set local role authenticated;
select is(public.claim_welcome_bonus() ->> 'amount', '20', 'a repeat answers the amount received, not the current one');
set local role postgres;
update public.game_rules set welcome_bonus_points = 20;

-- Guest links an account: same user, the bonus stays and shows in the ranking
update auth.users set is_anonymous = false, email = 'bonus1@example.com' where id = pg_temp.u(1);
update public.profiles set nickname = 'bonus1' where user_id = pg_temp.u(1);
set local role authenticated;
select is(public.claim_welcome_bonus() ->> 'granted', 'false', 'after linking, the bonus is not granted again');
select is(public.get_ranking('daily') -> 'me', '{"position": 1, "nickname": "bonus1", "totalPoints": 20, "nicknameRemoved": false}'::jsonb,
  'daily ranking counts the bonus');
select is(public.get_ranking('weekly') #>> '{me,totalPoints}', '20', 'weekly ranking counts the bonus');
select is(public.get_ranking('monthly') #>> '{me,totalPoints}', '20', 'monthly ranking counts the bonus');
select is(public.get_ranking('overall') #>> '{me,totalPoints}', '20', 'overall ranking counts the bonus');

-- Without a nickname the own points still show the bonus
set local role postgres;
update public.profiles set nickname = null where user_id = pg_temp.u(1);
set local role authenticated;
select is(public.get_ranking('daily') -> 'me', '{"position": null, "nickname": null, "totalPoints": 20, "nicknameRemoved": false}'::jsonb,
  'without a nickname: not ranked, own points include the bonus');

-- Bonus + game are summed; ties go to who reached the total first (the bonus counts as that moment)
set local role postgres;
insert into public.games (user_id, word_id, status, points, started_at, finished_at)
select pg_temp.u(v.n), (select id from public.words where word = 'BOASVINDAS'), 'won', v.points,
       v.at - interval '1 minute', v.at
from (values (2, 10, private.brt_midnight(private.brt_today())),
             (3, 30, private.brt_midnight(private.brt_today()) + interval '2 seconds')) as v (n, points, at);
update public.profiles set welcome_bonus = 20, welcome_bonus_at = private.brt_midnight(private.brt_today()) + interval '1 second'
where user_id = pg_temp.u(2);
select results_eq(
  $$ select nickname, points, pos from private.ranking_standings(private.brt_midnight(private.brt_today()), 'infinity') order by pos $$,
  $$ values ('bonus2'::text, 30, 1::bigint), ('bonus3', 30, 2) $$, 'game + bonus summed; the bonus came first: wins the tie');
update public.profiles set welcome_bonus_at = private.brt_midnight(private.brt_today()) + interval '3 seconds'
where user_id = pg_temp.u(2);
select results_eq(
  $$ select nickname, points, pos from private.ranking_standings(private.brt_midnight(private.brt_today()), 'infinity') order by pos $$,
  $$ values ('bonus3'::text, 30, 1::bigint), ('bonus2', 30, 2) $$, 'the bonus came last: loses the tie');

-- Closed periods: yesterday's bonus is in yesterday's snapshot and history, not in today
delete from public.games;
update public.profiles set welcome_bonus_at = private.brt_midnight(private.brt_today()) - interval '1 second'
where user_id = pg_temp.u(2);
select pg_temp.as_user(2);
set local role authenticated;
select is(public.get_ranking('daily') #>> '{me,totalPoints}', '0', 'yesterday''s bonus is not in today''s ranking');
select is((select jsonb_agg(t - 'periodStart') from jsonb_array_elements(public.ranking_unseen_turns()) t where t ->> 'period' = 'daily'),
  '[{"period": "daily", "position": 1, "points": 20, "players": 1}]'::jsonb, 'the turn notice counts the bonus');
select is(public.ranking_history('daily') #>> '{best,points}', '20', 'the history counts the bonus');

-- Level: the bonus can raise it, by the rule in force
set local role postgres;
update public.game_rules set monthly_level_from = private.brt_today() + 1;
update public.profiles set total_points = (select min_points from public.level_config where level = 2) - 1, month_points = 0
where user_id = pg_temp.u(3);
select pg_temp.as_user(3);
set local role authenticated;
select is(public.claim_welcome_bonus() ->> 'level', '2', 'lifetime rule: the bonus raises the level');
set local role postgres;
update public.game_rules set monthly_level_from = private.brt_today();
update public.profiles set level = 1, welcome_bonus = null, welcome_bonus_at = null, total_points = 5000, month_points = 500,
  month_start = (private.ranking_period_start('monthly', private.brt_today()) - interval '1 month')::date
where user_id = pg_temp.u(3);
set local role authenticated;
select is(public.claim_welcome_bonus(),
  '{"granted": true, "amount": 20, "totalPoints": 5020, "level": 1, "monthPoints": 20}'::jsonb,
  'monthly rule: last month is reset first, the level follows the month');
set local role postgres;
update public.profiles set level = 3, welcome_bonus = null, welcome_bonus_at = null where user_id = pg_temp.u(3);
set local role authenticated;
select is(public.claim_welcome_bonus() ->> 'level', '3', 'the bonus never lowers the level');

-- QA reset clears it
select pg_temp.as_user(4);
select is(public.claim_welcome_bonus() ->> 'granted', 'true', 'QA account receives the bonus');
select lives_ok('select public.qa_reset_player(0)', 'QA account resets');
select results_eq('select welcome_bonus, welcome_bonus_at, total_points from public.profiles',
  'values (null::integer, null::timestamptz, 0)', 'qa_reset_player clears the bonus');
select is(public.get_ranking('daily') #>> '{me,totalPoints}', '0', 'after the reset the ranking has no bonus');
select is(public.claim_welcome_bonus() ->> 'granted', 'true', 'after the reset the bonus can be received again');

-- Integrity and deletion
set local role postgres;
select throws_ok(format('update public.profiles set welcome_bonus_at = null where user_id = %L', pg_temp.u(4)), '23514', null,
  'amount and moment go together');
set local role authenticated;
select public.delete_my_account();
set local role postgres;
select is((select count(*)::integer from public.profiles where user_id = pg_temp.u(4)), 0, 'delete_my_account removes the bonus');

select * from finish();
rollback;
