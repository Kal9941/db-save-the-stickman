-- F-007 rankings (D-22; spec 2026-12-13-r2-db-design.md §5.3) and F-012 (D-45/D-46): daily and monthly by points,
-- overall kept for older APKs; players with a nickname only.
begin;
set local role postgres;
create extension if not exists pgtap with schema extensions;
-- On a remote project the CLI connects as cli_login_postgres (no USAGE on extensions, search_path "$user", public):
-- run as postgres with extensions in search_path, as on the local stack.
set local search_path = public, extensions;

select plan(18);

-- Fixtures: finished games inserted directly; only these profiles exist in the test transaction's view of rankings
delete from public.games;
update public.profiles set nickname = null;
insert into public.categories (name) values ('Teste ranking');
insert into public.words (word, category_id, difficulty, hints)
values ('RANKING', (select id from public.categories where name = 'Teste ranking'), 'medium', array['d1', 'd2', 'd3']);

insert into auth.users (id, aud, role, email, is_anonymous)
select ('00000000-0000-0000-0000-00000000000' || n)::uuid, 'authenticated', 'authenticated', n || '@example.com', n = 8
from generate_series(1, 9) as n;

-- user: nickname, total points, words solved, account age
update public.profiles p set nickname = v.nick, total_points = v.pts, words_solved = v.ws, created_at = now() - v.age
from (values
  (1, 'ana', 100, 5, interval '10 days'),
  (2, 'bia', 100, 7, interval '1 day'),
  (3, 'caio', 50, 2, interval '5 days'),
  (4, 'davi', 100, 5, interval '2 days'),
  (5, null, 500, 9, interval '20 days'),
  (6, 'eva', 10, 1, interval '3 days'),
  (7, 'fabio', 0, 0, interval '4 days'),
  (9, 'gil', 0, 0, interval '6 days')
) as v (n, nick, pts, ws, age)
where p.user_id = ('00000000-0000-0000-0000-00000000000' || v.n)::uuid;
-- the remaining profiles of other users (none outside the fixture in this transaction) have no nickname

-- daily games: user, BRT day offset, status, errors, hints, minutes after 01:00 BRT of that day
insert into public.games (user_id, word_id, kind, daily_date, status, wrong_count, hints_used, points, started_at, finished_at)
select ('00000000-0000-0000-0000-00000000000' || v.n)::uuid, (select id from public.words where word = 'RANKING'), 'daily',
       private.brt_today() - v.day_off, v.st, v.err, v.hints, case when v.st = 'won' then 20 else 0 end,
       private.brt_midnight(private.brt_today() - v.day_off),
       private.brt_midnight(private.brt_today() - v.day_off) + interval '1 hour' + v.mins * interval '1 minute'
from (values
  (1, 0, 'won', 1, 0, 0),
  (2, 0, 'won', 0, 1, 5),
  (3, 0, 'won', 0, 0, 10),
  (4, 0, 'won', 0, 0, 20),
  (5, 0, 'won', 0, 0, -30),
  (6, 0, 'lost', 6, 0, 1),
  (7, 1, 'won', 0, 0, 2)
) as v (n, day_off, st, err, hints, mins);
-- caio also finished a normal game today (the daily ranking sums every kind); gil: one game each side of 1st 00:00 BRT
insert into public.games (user_id, word_id, kind, status, points, started_at, finished_at)
select ('00000000-0000-0000-0000-00000000000' || v.n)::uuid, (select id from public.words where word = 'RANKING'), 'normal',
       'won', v.pts, v.fin - interval '1 minute', v.fin
from (values
  (3, 15, private.brt_midnight(private.brt_today()) + interval '2 hours'),
  (9, 1000, private.brt_midnight(date_trunc('month', private.brt_today()::timestamp)::date) - interval '1 minute'),
  (9, 7, private.brt_midnight(date_trunc('month', private.brt_today()::timestamp)::date))
) as v (n, pts, fin);

create function pg_temp.as_user(p_n int) returns void language sql as $$
  select set_config('request.jwt.claims',
    json_build_object('sub', ('00000000-0000-0000-0000-00000000000' || p_n)::uuid, 'role', 'authenticated')::text, true)
$$;
create function pg_temp.nicks(p_ranking jsonb) returns text[] language sql as $$
  select array(select r ->> 'nickname' from jsonb_array_elements(p_ranking -> 'rows') r)
$$;

-- Access and arguments
select pg_temp.as_user(8);
set local role authenticated;
select throws_ok($$ select public.get_ranking('daily') $$, 'JF015', null, 'rank_anon: guests cannot read rankings');
select pg_temp.as_user(1);
select throws_ok($$ select public.get_ranking('yearly') $$, 'JF016', null, 'rank_bad_args: unknown kind');
select throws_ok($$ select public.get_ranking('daily', 0) $$, 'JF016', null, 'rank_bad_args: limit 0');
select throws_ok($$ select public.get_ranking('daily', 101) $$, 'JF016', null, 'rank_bad_args: limit 101');

-- Daily (F-012): points of every game finished today BRT; ties → who reached the total first; nickname only
select is(pg_temp.nicks(public.get_ranking('daily')), array['caio', 'ana', 'bia', 'davi', 'eva'],
          'rank_daily_sum + rank_tie: normal + daily points, ties by reach time; yesterday and no-nickname absent');
select is(array(select (r ->> 'position')::int from jsonb_array_elements(public.get_ranking('daily') -> 'rows') r),
          array[1, 2, 3, 4, 5], 'rank_no_nick: positions stay contiguous without the unnamed player');
select is(array(select k from jsonb_object_keys(public.get_ranking('daily') #> '{rows,0}') k order by k collate "C"),
          array['nickname', 'position', 'ref', 'status', 'totalPoints'], 'daily row has exactly the contract keys');
select is((select array[r ->> 'position', r ->> 'nickname', r ->> 'totalPoints'] from (select public.get_ranking('daily') -> 'me' as r) x),
          array['2', 'ana', '20'], 'me carries the caller''s daily row');
select pg_temp.as_user(3);
select is((public.get_ranking('daily') #>> '{rows,0,totalPoints}')::int, 35, 'rank_daily_sum: caio = daily 20 + normal 15');
select pg_temp.as_user(5);
select is((select array[r ->> 'position', r ->> 'nickname'] from (select public.get_ranking('daily') -> 'me' as r) x),
          array[null, null]::text[], 'rank_no_nick: a caller without nickname has no position');
select pg_temp.as_user(6);
select is(public.get_ranking('daily') #>> '{me,totalPoints}', '0', 'rank_zero: a lost game today ranks with 0 points');

-- Monthly (F-012): from day 1 00:00 BRT; the last minute of the previous month does not count
select pg_temp.as_user(9);
select is((public.get_ranking('monthly') #>> '{me,totalPoints}')::int, 7, 'rank_month_boundary: day 1 00:00 counts, 23:59 before does not');
select is(array(select k from jsonb_object_keys(public.get_ranking('monthly') #> '{rows,0}') k order by k collate "C"),
          array['nickname', 'position', 'ref', 'status', 'totalPoints'], 'monthly row has exactly the contract keys');

-- Overall: points desc, more words solved, earlier account
select pg_temp.as_user(3);
select is(pg_temp.nicks(public.get_ranking('overall')), array['bia', 'ana', 'davi', 'caio', 'eva', 'gil', 'fabio'],
          'rank_overall_order: points, then words solved, then earlier account; nickname only');
select is(array(select k from jsonb_object_keys(public.get_ranking('overall') #> '{rows,0}') k order by k collate "C"),
          array['nickname', 'position', 'ref', 'status', 'totalPoints'], 'overall row has exactly the contract keys');
select is(jsonb_array_length(public.get_ranking('overall', 2) -> 'rows'), 2, 'rank_limit: p_limit caps the rows');
select is((public.get_ranking('overall', 2) #>> '{me,position}')::int, 4, 'rank_limit: me keeps its true position outside the limit');
select is((public.get_ranking('overall', 2) #>> '{me,totalPoints}')::int, 50, 'me carries the caller''s total points');

select * from finish();
rollback;
