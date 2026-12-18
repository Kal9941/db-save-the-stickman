-- F-012 closed ranking periods (D-45/D-46): lazy snapshots at 00:00 BRT boundaries, unseen turns, history.
begin;
set local role postgres;
create extension if not exists pgtap with schema extensions;
-- On a remote project the CLI connects as cli_login_postgres (no USAGE on extensions, search_path "$user", public):
-- run as postgres with extensions in search_path, as on the local stack.
set local search_path = public, extensions;

select plan(20);

-- Fixtures: only this test's games and periods; the baseline says yesterday-but-two was the last closed day,
-- and the current week and month have nothing to close.
delete from private.ranking_snapshots;
delete from private.ranking_periods;
delete from public.games;
update public.profiles set nickname = null;
insert into private.ranking_periods (period, period_start) values
  ('daily', private.brt_today() - 3),
  ('weekly', private.ranking_period_start('weekly', private.brt_today()) - 7),
  ('monthly', (private.ranking_period_start('monthly', private.brt_today()) - interval '1 month')::date);
insert into public.categories (name) values ('Teste períodos');
insert into public.words (word, category_id, difficulty, hints)
values ('PERIODO', (select id from public.categories where name = 'Teste períodos'), 'medium', array['d1', 'd2', 'd3']);

insert into auth.users (id, aud, role, email, is_anonymous)
select ('e1000000-0000-0000-0000-00000000000' || n)::uuid, 'authenticated', 'authenticated', 'per' || n || '@example.com', n = 5
from generate_series(1, 5) as n;
update public.profiles p set nickname = 'per' || right(p.user_id::text, 1)
where p.user_id::text like 'e1000000-0000-0000-0000-00000000000%' and right(p.user_id::text, 1) <> '5';

create function pg_temp.u(n int) returns uuid language sql as $$
  select ('e1000000-0000-0000-0000-00000000000' || n)::uuid
$$;
create function pg_temp.as_user(n int) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', pg_temp.u(n), 'role', 'authenticated')::text, true)
$$;
-- A finished game: user, points, BRT day offset, time of that day
create function pg_temp.game(n int, p_points int, p_days_ago int, p_at interval) returns void language sql as $$
  insert into public.games (user_id, word_id, status, points, started_at, finished_at)
  values (pg_temp.u(n), (select id from public.words where word = 'PERIODO'), 'won', p_points,
          private.brt_midnight(private.brt_today() - p_days_ago) + p_at - interval '1 minute',
          private.brt_midnight(private.brt_today() - p_days_ago) + p_at)
$$;
-- d2 = 2 days ago: per2 30 at 09:00, per1 30 at 10:00, per3 10 at 23:59; d1: per3 50 at 00:00; today: per4 99
select pg_temp.game(2, 30, 2, interval '9 hours');
select pg_temp.game(1, 30, 2, interval '10 hours');
select pg_temp.game(3, 10, 2, interval '23 hours 59 minutes');
select pg_temp.game(3, 50, 1, interval '0 hours');
select pg_temp.game(4, 99, 0, interval '0 hours');

create temp table st (k text primary key, v jsonb);
grant all on st to authenticated;
-- BRT days as text, readable by the client role (private is not)
create temp table dd as select n, to_char(private.brt_today() - n, 'YYYY-MM-DD') as d from generate_series(0, 40) n;
grant select on dd to authenticated;
create function pg_temp.d(p_days_ago int) returns text language sql as $$
  select dd.d from dd where dd.n = p_days_ago
$$;

-- Access
set local role authenticated;
select pg_temp.as_user(5);
select throws_ok($$ select public.ranking_unseen_turns() $$, 'JF015', null, 'turns_anon: guests have no turns');
select throws_ok($$ select public.ranking_history('daily') $$, 'JF015', null, 'history_anon: guests have no history');
select pg_temp.as_user(1);
select throws_ok($$ select public.ranking_history('overall') $$, 'JF016', null, 'history_bad_period');
select throws_ok($$ select public.mark_turns_seen('yearly', current_date) $$, 'JF016', null, 'mark_bad_period');

-- Unseen turns: the first call closes d2 and d1 (not today), positions as at the boundary
insert into st select 'p1', public.ranking_unseen_turns();
select is((select jsonb_array_length(v) from st where k = 'p1'), 1, 'turns_only_ranked: per1 was ranked on d2 only');
select is((select v -> 0 from st where k = 'p1'),
          jsonb_build_object('period', 'daily', 'periodStart', pg_temp.d(2), 'position', 2, 'points', 30, 'players', 3),
          'turns_row: period, start, position, points and players of the closed day');
set local role postgres;
select is(array(select p.nickname from private.ranking_snapshots s join public.profiles p using (user_id)
                where s.period = 'daily' and s.period_start = private.brt_today() - 2 order by s.position),
          array['per2', 'per1', 'per3'], 'snapshot_order: points, then who reached them first; 00:00 of d1 not in d2');
select is((select array[s.position, s.points] from private.ranking_snapshots s
           where s.user_id = pg_temp.u(3) and s.period_start = private.brt_today() - 1), array[1, 50],
          'snapshot_next_day: the game at 00:00 belongs to the next day');
select ok(not exists (select 1 from private.ranking_periods where period = 'daily' and period_start = private.brt_today()),
          'snapshot_open: today is not closed');
select ok(not exists (select 1 from private.ranking_snapshots where period in ('weekly', 'monthly')),
          'snapshot_baseline: nothing before the baseline is reported');
select private.close_ranking_periods();
select is((select count(*)::int from private.ranking_snapshots), 4, 'snapshot_stable: closing again adds nothing');

-- Oldest first, then marking seen
set local role authenticated;
select pg_temp.as_user(3);
select is(array(select t ->> 'periodStart' from jsonb_array_elements(public.ranking_unseen_turns()) t),
          array[pg_temp.d(2), pg_temp.d(1)], 'turns_order: oldest first');
select public.mark_turns_seen('daily', pg_temp.d(2)::date);
select is(array(select t ->> 'periodStart' from jsonb_array_elements(public.ranking_unseen_turns()) t),
          array[pg_temp.d(1)], 'mark_seen: marks that turn only (nothing older left)');
select public.mark_turns_seen('daily', pg_temp.d(1)::date);
select is(public.ranking_unseen_turns(), '[]'::jsonb, 'mark_seen: empty after marking the last one');

-- History: newest first, best position, limits
insert into st select 'h3', public.ranking_history('daily');
select is(array(select r ->> 'periodStart' from st, jsonb_array_elements(v -> 'rows') r where k = 'h3'),
          array[pg_temp.d(1), pg_temp.d(2)], 'history_order: newest first');
select is((select v -> 'best' from st where k = 'h3'),
          jsonb_build_object('periodStart', pg_temp.d(1), 'position', 1, 'points', 50, 'players', 1),
          'history_best: the best position');
select is(public.ranking_history('weekly'), jsonb_build_object('rows', '[]'::jsonb, 'best', null),
          'history_empty: no closed week yet');
set local role postgres;
insert into private.ranking_periods (period, period_start, players)
select 'daily', private.brt_today() - 4 - i, 1 from generate_series(0, 34) i;
insert into private.ranking_snapshots (period, period_start, user_id, position, points)
select 'daily', private.brt_today() - 4 - i, pg_temp.u(1), 1, 5 from generate_series(0, 34) i;
set local role authenticated;
select pg_temp.as_user(1);
select is(jsonb_array_length(public.ranking_history('daily') -> 'rows'), 30, 'history_limit: 30 days at most');
select is(public.ranking_history('daily') #>> '{best,periodStart}', pg_temp.d(32), 'history_best_tie: same best position → the earliest shown');

set local role postgres;
select ok(not has_table_privilege('authenticated', 'private.ranking_snapshots', 'select'),
          'snapshots_private: clients cannot read the snapshot table');

select * from finish();
rollback;
