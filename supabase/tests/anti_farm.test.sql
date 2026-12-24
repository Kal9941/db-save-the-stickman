-- Anti-farm (public hardening 2026-12-18): a won game scores 0 with breakdown.noScore when it was too fast, repeats a
-- word already won with points (normal games), or passes the daily cap of scored normal games; the reason is stored.
begin;
set local role postgres;
create extension if not exists pgtap with schema extensions;
-- On a remote project the CLI connects as cli_login_postgres (no USAGE on extensions, search_path "$user", public):
-- run as postgres with extensions in search_path, as on the local stack.
set local search_path = public, extensions;

select plan(17);

select is((select array[gr.min_scored_game_ms, gr.max_scored_games_per_day] from public.game_rules gr), array[3000, 50],
          'defaults: 3 s minimum, 50 scored normal games per BRT day');
select has_column('public', 'games', 'no_score', 'games.no_score stores why a win scored 0');
select ok(not has_function_privilege('authenticated', 'private.no_score_reason(bigint)', 'execute'),
          'private.no_score_reason is not callable by clients');

-- Fixtures: one medium word W1..W3, users f1..f4 (Google)
update public.words set active = false;
insert into public.categories (name) values ('Teste anti-farm');
insert into public.words (word, category_id, difficulty, hints)
select w, (select id from public.categories where name = 'Teste anti-farm'), 'medium', array['d1', 'd2', 'd3']
from (values ('PALAVRAUM'), ('PALAVRADOIS'), ('PALAVRATRES')) as t (w);
insert into auth.users (id, aud, role, email, is_anonymous)
select ('f3000000-0000-0000-0000-00000000000' || n)::uuid, 'authenticated', 'authenticated', 'farm' || n || '@example.com', false
from generate_series(1, 4) as n;
create function pg_temp.u(n int) returns uuid language sql as $$
  select ('f3000000-0000-0000-0000-00000000000' || n)::uuid
$$;
create function pg_temp.w(p text) returns bigint language sql as $$ select id from public.words where word = p $$;
create temp table st (k text primary key, v jsonb);
grant all on st to authenticated;
-- A normal game started p_ago ago, finished as a win; its breakdown under key p_key
create function pg_temp.win(p_key text, n int, p_word text, p_ago interval) returns jsonb language plpgsql as $$
declare
  v_game bigint;
begin
  insert into public.games (user_id, word_id, started_at) values (pg_temp.u(n), pg_temp.w(p_word), now() - p_ago)
  returning id into v_game;
  insert into st values ('id_' || p_key, to_jsonb(v_game));
  insert into st values (p_key, private.score_breakdown(v_game, true));
  perform private.finish_game(v_game, true);
  return (select v from st where k = p_key);
end;
$$;
create function pg_temp.b(p_key text) returns jsonb language sql as $$ select v from st where k = p_key $$;
create function pg_temp.pts(p_key text) returns int language sql as $$
  select g.points from public.games g where g.id = (select (v #>> '{}')::bigint from st where k = 'id_' || p_key)
$$;

-- too_fast
select pg_temp.win('fast', 1, 'PALAVRAUM', interval '1 second');
select is(array[pg_temp.b('fast') ->> 'noScore', pg_temp.b('fast') ->> 'total'], array['too_fast', '0'],
          'too_fast: a win under 3 s scores 0 and says why');
select is(pg_temp.pts('fast'), 0, 'too_fast: the stored points are 0');
select is((select p.total_points from public.profiles p where p.user_id = pg_temp.u(1)), 0, 'too_fast: no profile points');

-- a 0-point win does not burn the word: winning it again properly scores
select pg_temp.win('again', 1, 'PALAVRAUM', interval '1 minute');
select is(pg_temp.b('again') ->> 'noScore', null, 'a word won with 0 points still scores on a later proper win');
select ok(pg_temp.pts('again') > 0, 'the proper win stores its points');

-- repeat
select pg_temp.win('repeat', 1, 'PALAVRAUM', interval '1 minute');
select is(array[pg_temp.b('repeat') ->> 'noScore', pg_temp.b('repeat') ->> 'total'], array['repeat', '0'],
          'repeat: a word already won with points scores 0 the next time');
select pg_temp.win('other_user', 2, 'PALAVRAUM', interval '1 minute');
select ok(pg_temp.pts('other_user') > 0, 'repeat is per player: another player still scores that word');

-- daily_cap (cap lowered to 2 for the test)
update public.game_rules set max_scored_games_per_day = 2;
select pg_temp.win('cap1', 3, 'PALAVRAUM', interval '1 minute');
select pg_temp.win('cap2', 3, 'PALAVRADOIS', interval '1 minute');
select pg_temp.win('cap3', 3, 'PALAVRATRES', interval '1 minute');
select is(array[pg_temp.pts('cap1') > 0, pg_temp.pts('cap2') > 0], array[true, true], 'daily_cap: games up to the cap score');
select is(pg_temp.b('cap3') ->> 'noScore', 'daily_cap', 'daily_cap: the next normal game of the day scores 0');
update public.game_rules set max_scored_games_per_day = 50;

-- get_game rebuilds the stored reason (not today's rules)
select set_config('request.jwt.claims', json_build_object('sub', pg_temp.u(1), 'role', 'authenticated')::text, true);
set local role authenticated;
insert into st select 'gg', public.get_game((select (v #>> '{}')::bigint from st where k = 'id_repeat'));
set local role postgres;
select is((select v #>> '{breakdown,noScore}' from st where k = 'gg'), 'repeat', 'get_game: the finished game keeps its noScore');
update public.game_rules set min_scored_game_ms = 0;
set local role authenticated;
select is((public.get_game((select (v #>> '{}')::bigint from st where k = 'id_fast')) #>> '{breakdown,noScore}'), 'too_fast',
          'get_game: a rule tuned later does not change a finished game');
set local role postgres;
update public.game_rules set min_scored_game_ms = 3000;

-- daily game: too_fast scores 0 and drops the streak bonus, the streak day still counts
insert into public.daily_words (day, word_id) values (private.brt_today(), pg_temp.w('PALAVRADOIS'))
on conflict (day, language) do update set word_id = excluded.word_id;
insert into public.games (user_id, word_id, kind, daily_date, status, points, finished_at, started_at, streak_days)
values (pg_temp.u(4), pg_temp.w('PALAVRATRES'), 'daily', private.brt_today() - 1, 'won', 40, now() - interval '1 day',
        now() - interval '1 day', 2);
insert into public.games (user_id, word_id, kind, daily_date, started_at)
values (pg_temp.u(4), pg_temp.w('PALAVRADOIS'), 'daily', private.brt_today(), now() - interval '1 second');
select private.finish_game((select g.id from public.games g where g.user_id = pg_temp.u(4) and g.status = 'in_progress'), true);
select is((select array[g.points, g.streak_days, g.streak_bonus] from public.games g
           where g.user_id = pg_temp.u(4) and g.daily_date = private.brt_today()), array[0, 3, 0],
          'daily too_fast: 0 points, streak day 3 kept, no milestone bonus');
select is((select g.no_score from public.games g where g.user_id = pg_temp.u(4) and g.daily_date = private.brt_today()),
          'too_fast', 'daily too_fast: the reason is stored');
select is((select count(*)::int from public.games g where g.user_id = pg_temp.u(4) and g.daily_date = private.brt_today()
           and g.kind = 'daily' and g.no_score = 'repeat'), 0, 'repeat never applies to the daily game');

select * from finish();
rollback;
