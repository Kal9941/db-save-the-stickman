-- R1-04 get_game: read-only state of one of the caller's games, so a lost response can be recovered
-- (operator, 2026-12-11, after the final review).
begin;
set local role postgres;
create extension if not exists pgtap with schema extensions;
-- On a remote project the CLI connects as cli_login_postgres (no USAGE on extensions, search_path "$user", public):
-- run as postgres with extensions in search_path, as on the local stack.
set local search_path = public, extensions;

select plan(10);

-- Fixtures
update public.game_rules set min_action_interval_ms = 0, min_scored_game_ms = 0;
update public.words set active = false;
insert into public.categories (name) values ('Teste');
insert into public.words (word, category_id, difficulty, hints)
values ('AÇAÍ', (select id from public.categories where name = 'Teste'), 'easy', array['d1', 'd2', 'd3']);

insert into auth.users (id, aud, role, email, is_anonymous)
select ('00000000-0000-0000-0000-00000000000' || n)::uuid, 'authenticated', 'authenticated', null, n = 1
from generate_series(1, 3) as n;

create temp table ids (k text primary key, id bigint);
create temp table st (k text primary key, v jsonb);
grant all on ids, st to authenticated;
create function pg_temp.new_game(p_key text, p_user int) returns void language sql as $$
  with g as (
    insert into public.games (user_id, word_id)
    select ('00000000-0000-0000-0000-00000000000' || p_user)::uuid, w.id from public.words w where w.word = 'AÇAÍ'
    returning id
  )
  insert into ids select p_key, g.id from g;
$$;
create function pg_temp.gid(p_key text) returns bigint language sql as $$ select id from ids where k = p_key $$;
create function pg_temp.as_user(p_user int) returns void language sql as $$
  select set_config('request.jwt.claims',
    format('{"sub": "00000000-0000-0000-0000-00000000000%s", "role": "authenticated"}', p_user), true);
$$;

select pg_temp.new_game('p1', 1);
select pg_temp.new_game('p3', 3);
update public.profiles set total_points = 95 where user_id = '00000000-0000-0000-0000-000000000003';

-- anon and a session without a user
set local role anon;
select throws_ok('select public.get_game(1)', '42501', null, 'anon cannot execute get_game');
set local role postgres;
select set_config('request.jwt.claims', '{"role": "authenticated"}', true);
set local role authenticated;
select throws_ok($$select public.get_game(pg_temp.gid('p1'))$$, 'JF001', null, 'no user in the JWT gives JF001');

-- Player 1: in progress, then after a win whose response was "lost"
set local role postgres;
select pg_temp.as_user(1);
set local role authenticated;
select public.guess_letter(pg_temp.gid('p1'), 'Z');
insert into st select 'last', public.guess_letter(pg_temp.gid('p1'), 'A');
select is(public.get_game(pg_temp.gid('p1')), (select v from st where k = 'last'), 'in-progress get_game equals the last RPC state');
select throws_ok($$select public.get_game(null)$$, 'JF002', null, 'null game id gives JF002');

select public.guess_letter(pg_temp.gid('p1'), l) from unnest(array['C', 'I']) as l;
set local role postgres;
update public.game_rules set min_action_interval_ms = 250;
update public.difficulty_points set base_points = 99 where difficulty = 'easy';
set local role authenticated;
select is(public.get_game(pg_temp.gid('p1')) ->> 'word', 'AÇAÍ', 'finished game shows the word');
select is((public.get_game(pg_temp.gid('p1')) -> 'breakdown' ->> 'total')::int, 22,
  'total comes from the stored points, not from rules changed later');
select is(public.get_game(pg_temp.gid('p1')) -> 'profile', '{"totalPoints": 22, "level": 1, "leveledUp": false, "wordsSolved": 1, "monthPoints": 22}'::jsonb,
  'finished game carries the profile');
select lives_ok($$select public.get_game(pg_temp.gid('p1')), public.get_game(pg_temp.gid('p1'))$$,
  'get_game is not rate limited');

-- Player 2 on player 1's game
set local role postgres;
select pg_temp.as_user(2);
set local role authenticated;
select throws_ok($$select public.get_game(pg_temp.gid('p1'))$$, 'JF002', null, 'another player''s game gives JF002');

-- Player 3 levels up (95 + 25)
set local role postgres;
update public.game_rules set min_action_interval_ms = 0, min_scored_game_ms = 0;
update public.difficulty_points set base_points = 10 where difficulty = 'easy';
select pg_temp.as_user(3);
set local role authenticated;
select public.guess_letter(pg_temp.gid('p3'), l) from unnest(array['A', 'C', 'I']) as l;
select is((public.get_game(pg_temp.gid('p3')) -> 'profile' ->> 'leveledUp')::boolean, true,
  'leveledUp is recovered after the fact');

select * from finish();
rollback;
