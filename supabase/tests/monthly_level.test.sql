-- F-013 monthly level (D-52): month_points, level from the month once game_rules.monthly_level_from is reached,
-- month reset at 00:00 BRT of day 1 (sync_month on start/finish, daily pg_cron job), total_points lifetime.
begin;
set local role postgres;
create extension if not exists pgtap with schema extensions;
-- On a remote project the CLI connects as cli_login_postgres (no USAGE on extensions, search_path "$user", public):
-- run as postgres with extensions in search_path, as on the local stack.
set local search_path = public, extensions;

select plan(21);

-- Schema and job
select has_column('public', 'profiles', 'month_points', 'profiles.month_points exists');
select col_default_is('public', 'profiles', 'month_points', '0', 'profiles.month_points defaults to 0');
select is((select gr.monthly_level_from from public.game_rules gr), date '2027-01-01', 'the monthly level starts on 2027-01-01');
select is((select j.schedule from cron.job j where j.jobname = 'reset-month-points'), '0 3 * * *',
          'month_job: a daily job at 03:00 UTC = 00:00 BRT');

-- Fixtures: one word per difficulty; users m1..m5 (Google)
update public.game_rules set min_action_interval_ms = 0, min_scored_game_ms = 0;
update public.words set active = false;
insert into public.categories (name) values ('Teste nível mensal');
insert into public.words (word, category_id, difficulty, hints)
select w, (select id from public.categories where name = 'Teste nível mensal'), d, array['d1', 'd2', 'd3']
from (values ('FACIL', 'easy'), ('MEDIO', 'medium'), ('DIFICIL', 'hard')) as t (w, d);
insert into auth.users (id, aud, role, email, is_anonymous)
select ('e2000000-0000-0000-0000-00000000000' || n)::uuid, 'authenticated', 'authenticated', 'mes' || n || '@example.com', false
from generate_series(1, 5) as n;

create function pg_temp.u(n int) returns uuid language sql as $$
  select ('e2000000-0000-0000-0000-00000000000' || n)::uuid
$$;
create temp table st (k text primary key, v jsonb);
grant all on st to authenticated;
-- An open normal game on the medium word; its winning total is stored under 's<n>'
create function pg_temp.open_game(n int) returns bigint language plpgsql as $$
declare
  v_game bigint;
begin
  insert into public.games (user_id, word_id) values (pg_temp.u(n), (select id from public.words where word = 'MEDIO'))
  returning id into v_game;
  insert into st values ('s' || n, private.score_breakdown(v_game, true) -> 'total'), ('id' || n, to_jsonb(v_game));
  return v_game;
end;
$$;
create function pg_temp.s(n int) returns int language sql as $$ select (v #>> '{}')::int from st where k = 's' || n $$;
create function pg_temp.prof(n int, p_total int, p_month int, p_level int, p_month_start date) returns void language sql as $$
  update public.profiles set total_points = p_total, month_points = p_month, level = p_level, month_start = p_month_start
  where user_id = pg_temp.u(n)
$$;
create temp table cur as select private.ranking_period_start('monthly', private.brt_today()) as m;

-- Before monthly_level_from: the old rule (level from total_points), month_points still counted
select pg_temp.open_game(1);
select pg_temp.prof(1, 100 - pg_temp.s(1), 0, 1, (select m from cur));
insert into st select 'f1', private.finish_game((select id from public.games where user_id = pg_temp.u(1)), true);
select is((select array[(v ->> 'level')::int, (v ->> 'totalPoints')::int, (v ->> 'monthPoints')::int] from st where k = 'f1'),
          array[2, 100, pg_temp.s(1)], 'level_old_rule: before 2027-01-01 the level follows total_points');

-- From monthly_level_from: the band of month_points (99 → 1, 100 → 2), total_points irrelevant
update public.game_rules set monthly_level_from = date '2000-01-01';
select pg_temp.open_game(2);
select pg_temp.prof(2, 5000, 100 - pg_temp.s(2), 1, (select m from cur));
insert into st select 'f2', private.finish_game((select id from public.games where user_id = pg_temp.u(2)), true);
select is((select array[(v ->> 'level')::int, (v ->> 'monthPoints')::int] from st where k = 'f2'), array[2, 100],
          'level_month_100: 100 month points → level 2');
select is((select v ->> 'leveledUp' from st where k = 'f2'), 'true', 'level_up_month: the level-up is relative to the month');
select is((select v ->> 'totalPoints' from st where k = 'f2')::int, 5000 + pg_temp.s(2), 'total_lifetime: total_points keeps adding');
select pg_temp.open_game(3);
select pg_temp.prof(3, 5000, 99 - pg_temp.s(3), 1, (select m from cur));
insert into st select 'f3', private.finish_game((select id from public.games where user_id = pg_temp.u(3)), true);
select is((select array[(v ->> 'level')::int, (v ->> 'monthPoints')::int] from st where k = 'f3'), array[1, 99],
          'level_month_99: 99 month points → level 1 despite 5000 total');
select is((select v ->> 'leveledUp' from st where k = 'f3'), 'false', 'no level-up below the next band');

-- Month boundary: last month's points and level are dropped at 00:00 BRT of day 1; total_points stays
select pg_temp.prof(4, 900, 500, 3, ((select m from cur) - interval '1 month')::date);
select private.sync_month(pg_temp.u(4));
select is((select array[p.month_points, p.level, p.total_points] from public.profiles p where p.user_id = pg_temp.u(4)),
          array[0, 1, 900], 'month_reset: month points 0, level 1, total_points unchanged');
select is((select p.month_start from public.profiles p where p.user_id = pg_temp.u(4)), (select m from cur),
          'month_reset: month_start moves to the current month');
select pg_temp.open_game(5);
select pg_temp.prof(5, 900, 500, 3, ((select m from cur) - interval '1 month')::date);
insert into st select 'f5', private.finish_game((select id from public.games where user_id = pg_temp.u(5)), true);
select is((select (v ->> 'monthPoints')::int from st where k = 'f5'), pg_temp.s(5),
          'month_boundary: a game finished after day 1 00:00 counts only for the new month');
select is((select (v ->> 'level')::int from st where k = 'f5'), 1, 'month_boundary: the level restarts from the month');
select pg_temp.prof(4, 900, 500, 3, ((select m from cur) - interval '1 month')::date);
select ok(private.reset_months() >= 1, 'reset_months: the daily job resets every stale profile');
select is((select p.month_points from public.profiles p where p.user_id = pg_temp.u(4)), 0, 'reset_months: month points back to 0');

-- The difficulty mix follows the monthly level (level 1: no hard word), the start syncs a stale month first
select pg_temp.prof(4, 9000, 500, 5, ((select m from cur) - interval '1 month')::date);
select set_config('request.jwt.claims', json_build_object('sub', pg_temp.u(4), 'role', 'authenticated')::text, true);
set local role authenticated;
insert into st select 'g4', public.start_or_resume_game();
select is((st.v ->> 'difficulty') <> 'hard', true, 'difficulty_month: a level-1 month draws no hard word despite 9000 total')
from st where k = 'g4';
select is((select p.level from public.profiles p)::int, 1, 'start_sync: starting a game resets the stale month first');

-- monthPoints in the replies
select set_config('request.jwt.claims', json_build_object('sub', pg_temp.u(2), 'role', 'authenticated')::text, true);
select is((public.set_nickname('mes_dois') ->> 'monthPoints')::int, 100, 'set_nickname reply carries monthPoints');
select is((public.get_game((select (v #>> '{}')::bigint from st where k = 'id2')) #>> '{profile,monthPoints}')::int, 100,
          'get_game profile carries monthPoints');
select is((select p.month_points from public.profiles p), 100, 'the owner reads month_points through the own-row select');

select * from finish();
rollback;
