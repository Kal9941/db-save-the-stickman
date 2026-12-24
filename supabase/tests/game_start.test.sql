-- R1-04 start_or_resume_game, game state builder and word pick (spec 2026-12-11-r1-04-game-rpcs-design.md §6.1, §6.5).
begin;
set local role postgres;
create extension if not exists pgtap with schema extensions;
-- On a remote project the CLI connects as cli_login_postgres (no USAGE on extensions, search_path "$user", public):
-- run as postgres with extensions in search_path, as on the local stack.
set local search_path = public, extensions;

select plan(17);

-- Fixtures: only the test words are active, so the pick is deterministic per difficulty
update public.words set active = false;
insert into public.categories (name) values ('Teste');
insert into public.words (word, category_id, difficulty, hints)
select w, (select id from public.categories where name = 'Teste'), d, array['d1', 'd2', 'd3']
from (values ('AÇAÍ', 'easy'), ('PÉ-DE-MOLEQUE', 'medium'), ('JABUTICABA', 'hard')) as t (w, d);

insert into auth.users (id, aud, role, email, is_anonymous) values
  ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'authenticated', 'authenticated', null, true),
  ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 'authenticated', 'authenticated', 'b@example.com', false),
  ('cccccccc-cccc-cccc-cccc-cccccccccccc', 'authenticated', 'authenticated', 'c@example.com', false),
  ('dddddddd-dddd-dddd-dddd-dddddddddddd', 'authenticated', 'authenticated', 'd@example.com', false);

create temp table st (k text primary key, v jsonb);
grant all on st to authenticated;

-- anon and a session without a user
set local role anon;
select throws_ok('select public.start_or_resume_game()', '42501', null, 'anon cannot execute start_or_resume_game');

set local role postgres;
select set_config('request.jwt.claims', '{"role": "authenticated"}', true);
set local role authenticated;
select throws_ok('select public.start_or_resume_game()', 'JF001', null, 'no user in the JWT gives JF001');

-- A (guest) starts, then resumes
set local role postgres;
select set_config('request.jwt.claims', '{"sub": "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa", "role": "authenticated"}', true);
set local role authenticated;
insert into st select 'first', public.start_or_resume_game();
insert into st select 'second', public.start_or_resume_game();

select is((select v ->> 'resumed' from st where k = 'first'), 'false', 'first call creates a game');
select is((select v ->> 'resumed' from st where k = 'second'), 'true', 'second call resumes it');
select is(
  (select v -> 'gameId' from st where k = 'second'), (select v -> 'gameId' from st where k = 'first'),
  'resumed game is the same game'
);
select is(
  (select array(select k2 from jsonb_object_keys(v) as k2 order by k2 collate "C") from st where k = 'first'),
  array['category', 'difficulty', 'errorsLeft', 'gameId', 'guessedLetters', 'hintCost', 'hintsAvailable',
        'hintsShown', 'kind', 'language', 'masked', 'maxErrors', 'resumed', 'status'],
  'in-progress state has exactly the contract keys'
);
select is(
  (select jsonb_build_object('status', v -> 'status', 'errorsLeft', v -> 'errorsLeft', 'maxErrors', v -> 'maxErrors',
     'hintsAvailable', v -> 'hintsAvailable', 'hintCost', v -> 'hintCost', 'guessedLetters', v -> 'guessedLetters',
     'hintsShown', v -> 'hintsShown') from st where k = 'first'),
  '{"status": "in_progress", "errorsLeft": 5, "maxErrors": 5, "hintsAvailable": 3, "hintCost": 5,
    "guessedLetters": [], "hintsShown": []}'::jsonb,
  'new game starts with full errors and hints'
);
select ok((select not (v ? 'word') and not (v ? 'wordId') and not (v ? 'normalized') from st where k = 'first'),
  'in-progress state does not carry the word');
select matches((select v ->> 'masked' from st where k = 'first'), '^[_ -]+$', 'masked word reveals no letter');
select is((select v ->> 'category' from st where k = 'first'), 'Teste', 'state carries the category name');

-- State builder: separators are always shown
set local role postgres;
insert into public.games (user_id, word_id)
values ('dddddddd-dddd-dddd-dddd-dddddddddddd', (select id from public.words where word = 'PÉ-DE-MOLEQUE'));
select is(
  private.game_state((select id from public.games where user_id = 'dddddddd-dddd-dddd-dddd-dddddddddddd')) ->> 'masked',
  '__-__-_______', 'hyphens are shown from the start'
);

-- Difficulty draw follows the level mix (L1 80/20/0, L5 0/40/60)
select ok(not exists (select 1 from generate_series(1, 200) where private.draw_difficulty(1::smallint) = 'hard'),
  'level 1 never draws hard');
select ok(not exists (select 1 from generate_series(1, 200) where private.draw_difficulty(5::smallint) = 'easy'),
  'level 5 never draws easy');

-- Word pick: unplayed first, then any allowed difficulty, then repeats
select is(private.pick_word('cccccccc-cccc-cccc-cccc-cccccccccccc', 'easy', 1::smallint),
  (select id from public.words where word = 'AÇAÍ'), 'picks an unplayed word of the drawn difficulty');
insert into public.games (user_id, word_id, status, points, finished_at)
values ('cccccccc-cccc-cccc-cccc-cccccccccccc', (select id from public.words where word = 'AÇAÍ'), 'won', 10, now());
select is(private.pick_word('cccccccc-cccc-cccc-cccc-cccccccccccc', 'easy', 1::smallint),
  (select id from public.words where word = 'PÉ-DE-MOLEQUE'),
  'falls back to an unplayed word of another difficulty allowed at the level');
insert into public.games (user_id, word_id, status, points, finished_at)
select 'cccccccc-cccc-cccc-cccc-cccccccccccc', id, 'lost', 0, now() from public.words where word in ('PÉ-DE-MOLEQUE', 'JABUTICABA');
select is(private.pick_word('cccccccc-cccc-cccc-cccc-cccccccccccc', 'easy', 1::smallint),
  (select id from public.words where word = 'AÇAÍ'), 'repeats a word once the pool is exhausted');

-- No active word at all
update public.words set active = false;
select set_config('request.jwt.claims', '{"sub": "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb", "role": "authenticated"}', true);
set local role authenticated;
select throws_ok('select public.start_or_resume_game()', 'JF008', null, 'no active word gives JF008');

select * from finish();
rollback;
