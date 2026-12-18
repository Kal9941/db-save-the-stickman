-- R1-04 guess_letter, finish, score and level (spec 2026-12-11-r1-04-game-rpcs-design.md §6.2, §6.4, §6.4.1).
begin;
set local role postgres;
create extension if not exists pgtap with schema extensions;
-- On a remote project the CLI connects as cli_login_postgres (no USAGE on extensions, search_path "$user", public):
-- run as postgres with extensions in search_path, as on the local stack.
set local search_path = public, extensions;

select plan(35);

-- Fixtures
update public.game_rules set min_action_interval_ms = 0, min_scored_game_ms = 0;
update public.words set active = false;
insert into public.categories (name) values ('Teste');
insert into public.words (word, category_id, difficulty, hints)
select w, (select id from public.categories where name = 'Teste'), d, array['d1', 'd2', 'd3']
from (values ('AÇAÍ', 'easy'), ('PÉ-DE-MOLEQUE', 'medium'), ('JABUTICABA', 'hard')) as t (w, d);

insert into auth.users (id, aud, role, email, is_anonymous)
select ('00000000-0000-0000-0000-00000000000' || n)::uuid, 'authenticated', 'authenticated', null, n = 1
from generate_series(1, 8) as n;

create temp table ids (k text primary key, id bigint);
create temp table st (k text primary key, v jsonb);
grant all on ids, st to authenticated;

-- Creates a game for user n on the given word, under key k
create function pg_temp.new_game(p_key text, p_user int, p_word text) returns void language sql as $$
  with g as (
    insert into public.games (user_id, word_id)
    select ('00000000-0000-0000-0000-00000000000' || p_user)::uuid, w.id from public.words w where w.word = p_word
    returning id
  )
  insert into ids select p_key, g.id from g;
$$;
create function pg_temp.gid(p_key text) returns bigint language sql as $$ select id from ids where k = p_key $$;
create function pg_temp.guess(p_key text, p_letter text) returns jsonb language sql as $$
  select public.guess_letter(pg_temp.gid(p_key), p_letter)
$$;

select pg_temp.new_game('a', 1, 'AÇAÍ');
select pg_temp.new_game('c', 3, 'AÇAÍ');
select pg_temp.new_game('d', 4, 'AÇAÍ');
select pg_temp.new_game('e', 5, 'AÇAÍ');
select pg_temp.new_game('f', 6, 'PÉ-DE-MOLEQUE');
select pg_temp.new_game('g', 7, 'AÇAÍ');
select pg_temp.new_game('h', 8, 'JABUTICABA');
update public.profiles set total_points = 95 where user_id = '00000000-0000-0000-0000-000000000003';
update public.profiles set level = 3 where user_id = '00000000-0000-0000-0000-000000000004';
update public.games set hints_used = 3 where id = pg_temp.gid('e');

-- anon and a session without a user
set local role anon;
select throws_ok(format('select public.guess_letter(%s, %L)', 1, 'A'), '42501', null, 'anon cannot execute guess_letter');
set local role postgres;
select set_config('request.jwt.claims', '{"role": "authenticated"}', true);
set local role authenticated;
select throws_ok($$select pg_temp.guess('a', 'A')$$, 'JF001', null, 'no user in the JWT gives JF001');

-- Player 1 (guest) on AÇAÍ
set local role postgres;
select set_config('request.jwt.claims', '{"sub": "00000000-0000-0000-0000-000000000001", "role": "authenticated"}', true);
set local role authenticated;
insert into st select 'a1', pg_temp.guess('a', 'A');
insert into st select 'a2', pg_temp.guess('a', ' i ');
insert into st select 'a3', pg_temp.guess('a', 'Z');

select is((select v ->> 'masked' from st where k = 'a1'), 'A_A_', 'a hit reveals every occurrence');
select is((select v -> 'guessedLetters' from st where k = 'a1'), '[{"letter": "A", "hit": true}]'::jsonb, 'hit recorded');
select is((select v ->> 'masked' from st where k = 'a2'), 'A_AÍ', 'lowercase padded input matches the accented letter');
select is((select (v ->> 'errorsLeft')::int from st where k = 'a3'), 4, 'a miss costs one error');
select is((select v -> 'guessedLetters' -> 2 from st where k = 'a3'), '{"letter": "Z", "hit": false}'::jsonb, 'miss recorded in order');
select ok((select not (v ? 'word') and not (v ? 'breakdown') from st where k = 'a3'), 'in-progress state has no word');

select throws_ok($$select pg_temp.guess('a', 'A')$$, 'JF005', null, 'repeated letter gives JF005');
select throws_ok($$select pg_temp.guess('a', 'AB')$$, 'JF004', null, 'two letters give JF004');
select throws_ok($$select pg_temp.guess('a', '')$$, 'JF004', null, 'empty letter gives JF004');
select throws_ok($$select pg_temp.guess('a', null)$$, 'JF004', null, 'null letter gives JF004');
select throws_ok($$select pg_temp.guess('a', 'Á')$$, 'JF004', null, 'accented letter gives JF004');
select throws_ok($$select pg_temp.guess('a', '1')$$, 'JF004', null, 'digit gives JF004');
select throws_ok($$select public.guess_letter(null, 'B')$$, 'JF002', null, 'null game id gives JF002');

insert into st select 'a4', pg_temp.guess('a', 'c');
select is((select v ->> 'status' from st where k = 'a4'), 'won', 'last missing letter wins');
select is((select v ->> 'word' from st where k = 'a4'), 'AÇAÍ', 'finished state reveals the word');
select is((select v -> 'breakdown' from st where k = 'a4'),
  '{"base": 10, "errorBonus": 12, "hintPenalty": 0, "total": 22}'::jsonb, 'easy with 1 error scores 10 + 12');
select is((select v -> 'profile' from st where k = 'a4'),
  '{"totalPoints": 22, "level": 1, "leveledUp": false, "wordsSolved": 1, "monthPoints": 22}'::jsonb, 'profile updated after the win');
select throws_ok($$select pg_temp.guess('a', 'B')$$, 'JF003', null, 'guess on a finished game gives JF003');
select ok((select (v ->> 'resumed') = 'false' and (v ->> 'gameId')::bigint <> pg_temp.gid('a')
           from (select public.start_or_resume_game() as v) s), 'after a finished game a new one starts');

-- Player 2 on player 1's game
set local role postgres;
select set_config('request.jwt.claims', '{"sub": "00000000-0000-0000-0000-000000000002", "role": "authenticated"}', true);
set local role authenticated;
select throws_ok($$select pg_temp.guess('a', 'B')$$, 'JF002', null, 'another player''s game gives JF002');

-- Player 3 levels up (95 + 25 = 120 >= 100)
set local role postgres;
select set_config('request.jwt.claims', '{"sub": "00000000-0000-0000-0000-000000000003", "role": "authenticated"}', true);
set local role authenticated;
select pg_temp.guess('c', 'A');
select pg_temp.guess('c', 'C');
insert into st select 'c', pg_temp.guess('c', 'I');
select is((select (v -> 'breakdown' ->> 'total')::int from st where k = 'c'), 25, 'no errors scores 10 + 15');
select is((select v -> 'profile' from st where k = 'c'),
  '{"totalPoints": 120, "level": 2, "leveledUp": true, "wordsSolved": 1, "monthPoints": 25}'::jsonb, 'crossing 100 points levels up');

-- Player 4 (level 3, 0 points) loses: 0 points, level never drops
set local role postgres;
select set_config('request.jwt.claims', '{"sub": "00000000-0000-0000-0000-000000000004", "role": "authenticated"}', true);
set local role authenticated;
select pg_temp.guess('d', l) from unnest(array['B', 'D', 'E', 'F']) as l;
insert into st select 'd', pg_temp.guess('d', 'G');
select is((select v ->> 'status' from st where k = 'd'), 'lost', 'fifth miss loses');
select is((select v -> 'breakdown' from st where k = 'd'),
  '{"base": 0, "errorBonus": 0, "hintPenalty": 0, "total": 0}'::jsonb, 'a loss scores 0 with a zero breakdown');
select is((select v -> 'profile' from st where k = 'd'),
  '{"totalPoints": 0, "level": 3, "leveledUp": false, "wordsSolved": 0, "monthPoints": 0}'::jsonb, 'level never drops and a loss solves nothing');
select is((select v ->> 'word' from st where k = 'd'), 'AÇAÍ', 'a lost game reveals the word');

-- Player 5: 4 errors and 3 hints on easy (10 + 3 - 15) → minimum 1
set local role postgres;
select set_config('request.jwt.claims', '{"sub": "00000000-0000-0000-0000-000000000005", "role": "authenticated"}', true);
set local role authenticated;
select pg_temp.guess('e', l) from unnest(array['B', 'D', 'E', 'F', 'A', 'C']) as l;
insert into st select 'e', pg_temp.guess('e', 'I');
select is((select (v -> 'breakdown' ->> 'total')::int from st where k = 'e'), 1, 'a solved word is worth at least 1');

-- Player 6: separators are not guessed
set local role postgres;
select set_config('request.jwt.claims', '{"sub": "00000000-0000-0000-0000-000000000006", "role": "authenticated"}', true);
set local role authenticated;
select pg_temp.guess('f', l) from unnest(array['P', 'E', 'D', 'M', 'O', 'L', 'Q']) as l;
insert into st select 'f', pg_temp.guess('f', 'U');
select is((select v ->> 'status' from st where k = 'f'), 'won', 'hyphenated word is won without guessing the hyphen');
select is((select v ->> 'masked' from st where k = 'f'), 'PÉ-DE-MOLEQUE', 'finished masked shows the whole word');

-- Player 7: rate limit
set local role postgres;
update public.game_rules set min_action_interval_ms = 250;
select set_config('request.jwt.claims', '{"sub": "00000000-0000-0000-0000-000000000007", "role": "authenticated"}', true);
set local role authenticated;
select pg_temp.guess('g', 'A');
select throws_ok($$select pg_temp.guess('g', 'C')$$, 'JF007', null, 'a second guess within the interval gives JF007');
set local role postgres;
select is((select guessed_letters from public.games where id = pg_temp.gid('g')), array['A'], 'the rejected guess is not stored');

-- Player 8: rules lowered mid-game never leave the game stuck
update public.game_rules set min_action_interval_ms = 0, min_scored_game_ms = 0;
select set_config('request.jwt.claims', '{"sub": "00000000-0000-0000-0000-000000000008", "role": "authenticated"}', true);
set local role authenticated;
select pg_temp.guess('h', l) from unnest(array['X', 'Y', 'Z']) as l;
set local role postgres;
update public.game_rules set max_errors = 2;
set local role authenticated;
insert into st select 'h', pg_temp.guess('h', 'W');
select is((select v ->> 'status' from st where k = 'h'), 'lost', 'a miss past a lowered max_errors loses');
select is((select (v ->> 'errorsLeft')::int from st where k = 'h'), 0, 'errorsLeft never goes negative');

select * from finish();
rollback;
