-- R1-02 access matrix: allowed and denied paths per client role ([R-SEC], [R-TEST]).
-- words and games are closed to clients (approach A); game state reaches the app only through RPCs (R1-04).
begin;
set local role postgres;
create extension if not exists pgtap with schema extensions;
-- On a remote project the CLI connects as cli_login_postgres (no USAGE on extensions, search_path "$user", public):
-- run as postgres with extensions in search_path, as on the local stack.
set local search_path = public, extensions;

select plan(21);

-- R1-04 execute grants: RPCs for authenticated only; private helpers for no client role
select ok(not has_function_privilege('anon', 'public.start_or_resume_game(text)', 'execute'), 'anon cannot execute start_or_resume_game');
select ok(has_function_privilege('authenticated', 'public.start_or_resume_game(text)', 'execute'), 'authenticated can execute start_or_resume_game');
select ok(not has_schema_privilege('authenticated', 'private', 'usage'), 'authenticated has no usage on private');
select ok(not has_function_privilege('authenticated', 'private.game_state(bigint)', 'execute'), 'authenticated cannot execute private.game_state');

-- Two players: A (guest) and B; profiles come from the auth.users trigger
insert into auth.users (id, aud, role, email, is_anonymous) values
  ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'authenticated', 'authenticated', null, true),
  ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb', 'authenticated', 'authenticated', 'b@example.com', false);

-- anon
set local role anon;

select throws_ok('select * from public.profiles', '42501', null, 'anon cannot read profiles');
select is((select count(*) from public.difficulty_points), 3::bigint, 'anon reads difficulty_points');
select lives_ok('select * from public.categories', 'anon reads categories');
select throws_ok('select * from public.words', '42501', null, 'anon cannot read words');
select throws_ok('select * from public.games', '42501', null, 'anon cannot read games');

-- authenticated as A
set local role postgres;
select set_config('request.jwt.claims', '{"sub": "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa", "role": "authenticated"}', true);
set local role authenticated;

select results_eq(
  'select user_id from public.profiles',
  $$values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'::uuid)$$,
  'A sees only their own profile'
);
select lives_ok('select words_solved from public.profiles', 'A reads their own words_solved (F-002)');
select throws_ok('update public.profiles set total_points = 9999', '42501', null, 'A cannot change their own points');
select throws_ok(
  $$insert into public.profiles (user_id) values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa')$$,
  '42501', null, 'A cannot insert a profile'
);
select throws_ok('delete from public.profiles', '42501', null, 'A cannot delete profiles');
select throws_ok('select * from public.words', '42501', null, 'A cannot read words');
select throws_ok(
  $$insert into public.words (word, category_id, difficulty, hints) values ('CASA', 1, 'easy', array['a', 'b', 'c'])$$,
  '42501', null, 'A cannot insert words'
);
select throws_ok('select * from public.games', '42501', null, 'A cannot read games');
select throws_ok(
  $$insert into public.games (user_id, word_id) values ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 1)$$,
  '42501', null, 'A cannot insert games'
);
select throws_ok('update public.game_rules set hint_cost = 0', '42501', null, 'A cannot change game rules');
select is((select count(*) from public.level_config), 5::bigint, 'A reads level_config');

-- authenticated as B
set local role postgres;
select set_config('request.jwt.claims', '{"sub": "bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb", "role": "authenticated"}', true);
set local role authenticated;

select results_eq(
  'select user_id from public.profiles',
  $$values ('bbbbbbbb-bbbb-bbbb-bbbb-bbbbbbbbbbbb'::uuid)$$,
  'B sees only their own profile'
);

select * from finish();
rollback;
