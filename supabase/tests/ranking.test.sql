-- F-007 rankings (D-22, D-35; spec 2026-12-13-r2-db-design.md §5.3): daily and overall, players with a nickname only.
begin;
set local role postgres;
create extension if not exists pgtap with schema extensions;
-- On a remote project the CLI connects as cli_login_postgres (no USAGE on extensions, search_path "$user", public):
-- run as postgres with extensions in search_path, as on the local stack.
set local search_path = public, extensions;

select plan(15);

-- Fixtures: finished games inserted directly; only these profiles exist in the test transaction's view of rankings
delete from public.games;
update public.profiles set nickname = null;
insert into public.categories (name) values ('Teste ranking');
insert into public.words (word, category_id, difficulty, hints)
values ('RANKING', (select id from public.categories where name = 'Teste ranking'), 'medium', array['d1', 'd2', 'd3']);

insert into auth.users (id, aud, role, email, is_anonymous)
select ('00000000-0000-0000-0000-00000000000' || n)::uuid, 'authenticated', 'authenticated', n || '@example.com', n = 8
from generate_series(1, 8) as n;

-- user: nickname, total points, words solved, account age
update public.profiles p set nickname = v.nick, total_points = v.pts, words_solved = v.ws, created_at = now() - v.age
from (values
  (1, 'ana', 100, 5, interval '10 days'),
  (2, 'bia', 100, 7, interval '1 day'),
  (3, 'caio', 50, 2, interval '5 days'),
  (4, 'davi', 100, 5, interval '2 days'),
  (5, null, 500, 9, interval '20 days'),
  (6, 'eva', 10, 1, interval '3 days'),
  (7, 'fabio', 0, 0, interval '4 days')
) as v (n, nick, pts, ws, age)
where p.user_id = ('00000000-0000-0000-0000-00000000000' || v.n)::uuid;
-- the remaining profiles of other users (none outside the fixture in this transaction) have no nickname

-- daily games: user, BRT day offset, status, errors, hints, minutes after a base time
insert into public.games (user_id, word_id, kind, daily_date, status, wrong_count, hints_used, points, started_at, finished_at)
select ('00000000-0000-0000-0000-00000000000' || v.n)::uuid, (select id from public.words where word = 'RANKING'), 'daily',
       private.brt_today() - v.day_off, v.st, v.err, v.hints, case when v.st = 'won' then 20 else 0 end,
       now() - interval '2 hours', now() - interval '1 hour' + v.mins * interval '1 minute'
from (values
  (1, 0, 'won', 1, 0, 0),
  (2, 0, 'won', 0, 1, 5),
  (3, 0, 'won', 0, 0, 10),
  (4, 0, 'won', 0, 0, 20),
  (5, 0, 'won', 0, 0, -30),
  (6, 0, 'lost', 6, 0, 1),
  (7, 1, 'won', 0, 0, 2)
) as v (n, day_off, st, err, hints, mins);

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
select throws_ok($$ select public.get_ranking('monthly') $$, 'JF016', null, 'rank_bad_args: unknown kind');
select throws_ok($$ select public.get_ranking('daily', 0) $$, 'JF016', null, 'rank_bad_args: limit 0');
select throws_ok($$ select public.get_ranking('daily', 101) $$, 'JF016', null, 'rank_bad_args: limit 101');

-- Daily (D-35): fewer errors, fewer hints, earlier finish; won today only; nickname only
select is(pg_temp.nicks(public.get_ranking('daily')), array['caio', 'davi', 'bia', 'ana'],
          'rank_daily_order + rank_tie: errors, then hints, then earlier finish; lost, yesterday and no-nickname absent');
select is(array(select (r ->> 'position')::int from jsonb_array_elements(public.get_ranking('daily') -> 'rows') r),
          array[1, 2, 3, 4], 'rank_no_nick: positions stay contiguous without the unnamed player');
select is(array(select k from jsonb_object_keys(public.get_ranking('daily') #> '{rows,0}') k order by k collate "C"),
          array['errors', 'finishedAt', 'hints', 'nickname', 'position'], 'daily row has exactly the contract keys');
select is((select array[r ->> 'position', r ->> 'nickname', r ->> 'errors'] from (select public.get_ranking('daily') -> 'me' as r) x),
          array['4', 'ana', '1'], 'me carries the caller''s daily row');
select pg_temp.as_user(5);
select is((select array[r ->> 'position', r ->> 'nickname'] from (select public.get_ranking('daily') -> 'me' as r) x),
          array[null, null]::text[], 'rank_no_nick: a caller without nickname has no position');
select pg_temp.as_user(6);
select ok(public.get_ranking('daily') #>> '{me,position}' is null, 'rank_lost_absent: a lost daily game has no position');

-- Overall: points desc, more words solved, earlier account
select pg_temp.as_user(3);
select is(pg_temp.nicks(public.get_ranking('overall')), array['bia', 'ana', 'davi', 'caio', 'eva', 'fabio'],
          'rank_overall_order: points, then words solved, then earlier account; nickname only');
select is(array(select k from jsonb_object_keys(public.get_ranking('overall') #> '{rows,0}') k order by k collate "C"),
          array['nickname', 'position', 'totalPoints'], 'overall row has exactly the contract keys');
select is(jsonb_array_length(public.get_ranking('overall', 2) -> 'rows'), 2, 'rank_limit: p_limit caps the rows');
select is((public.get_ranking('overall', 2) #>> '{me,position}')::int, 4, 'rank_limit: me keeps its true position outside the limit');
select is((public.get_ranking('overall', 2) #>> '{me,totalPoints}')::int, 50, 'me carries the caller''s total points');

select * from finish();
rollback;
