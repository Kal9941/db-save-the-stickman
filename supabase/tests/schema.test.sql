-- R1-02 core schema: structure, config values, constraints and the new-user trigger.
-- Design: docs/superpowers/specs/2026-12-11-r1-02-core-schema-design.md
begin;
set local role postgres;
create extension if not exists pgtap with schema extensions;
-- On a remote project the CLI connects as cli_login_postgres (no USAGE on extensions, search_path "$user", public):
-- run as postgres with extensions in search_path, as on the local stack.
set local search_path = public, extensions;

select plan(32);

-- R1-04 additions: rate-limit column and interval, private schema for game helpers
select has_column('public', 'games', 'last_action_at', 'games has last_action_at');
select has_column('public', 'game_rules', 'min_action_interval_ms', 'game_rules has min_action_interval_ms');
select is((select min_action_interval_ms from public.game_rules), 250, 'minimum action interval is 250 ms');
select has_schema('private', 'private schema exists');
-- F-002: solved-words count on the profile
select col_default_is('public', 'profiles', 'words_solved', '0', 'profiles.words_solved defaults to 0');

-- Tables
select has_table('public', 'categories', 'categories exists');
select has_table('public', 'words', 'words exists');
select has_table('public', 'difficulty_points', 'difficulty_points exists');
select has_table('public', 'game_rules', 'game_rules exists');
select has_table('public', 'level_config', 'level_config exists');
select has_table('public', 'profiles', 'profiles exists');
select has_table('public', 'games', 'games exists');

-- RLS on every table in public ([R-SEC])
select is(
  (select count(*) from pg_class c join pg_namespace n on n.oid = c.relnamespace
    where n.nspname = 'public' and c.relkind = 'r' and not c.relrowsecurity),
  0::bigint,
  'RLS is enabled on every table in public'
);

-- Config values (D-07, D-16, D-17)
select results_eq(
  'select difficulty, base_points from public.difficulty_points order by base_points',
  $$values ('easy', 10), ('medium', 20), ('hard', 30)$$,
  'base points by difficulty match D-16'
);
select results_eq(
  'select level, min_points, easy_pct, medium_pct, hard_pct, max_hints from public.level_config order by level',
  $$values (1::smallint, 0, 80::smallint, 20::smallint, 0::smallint, 3::smallint),
           (2::smallint, 100, 50::smallint, 40::smallint, 10::smallint, 3::smallint),
           (3::smallint, 300, 30::smallint, 50::smallint, 20::smallint, 3::smallint),
           (4::smallint, 700, 10::smallint, 50::smallint, 40::smallint, 2::smallint),
           (5::smallint, 1500, 0::smallint, 40::smallint, 60::smallint, 2::smallint)$$,
  'levels, difficulty mix and max hints match D-17'
);
select results_eq(
  'select max_errors, error_bonus, max_error_bonus, hint_cost, min_solved_points, daily_multiplier from public.game_rules',
  $$values (5::smallint, 3, 15, 5, 1, 2)$$,
  'game rules match D-07 and D-16'
);
select throws_ok(
  $$insert into public.level_config (level, min_points, easy_pct, medium_pct, hard_pct, max_hints)
    values (6, 3000, 50, 40, 20, 2)$$,
  '23514',
  null,
  'a difficulty mix that does not sum to 100 is rejected'
);

-- Words: accent normalization (D-13) and format
insert into public.categories (name) values ('Fruta');
insert into public.words (word, category_id, difficulty, hints) values
  ('AÇAÍ', (select id from public.categories where name = 'Fruta'), 'easy', array['Dica 1', 'Dica 2', 'Dica 3']),
  ('PÃO DE AÇÚCAR', (select id from public.categories where name = 'Fruta'), 'hard', array['Dica 1', 'Dica 2', 'Dica 3']),
  ('GUARDA-CHUVA', (select id from public.categories where name = 'Fruta'), 'medium', array['Dica 1', 'Dica 2', 'Dica 3']);

select is((select normalized from public.words where word = 'AÇAÍ'), 'ACAI', 'normalized strips accents and cedilla');
select is((select normalized from public.words where word = 'PÃO DE AÇÚCAR'), 'PAO DE ACUCAR', 'normalized keeps spaces');
select is((select normalized from public.words where word = 'GUARDA-CHUVA'), 'GUARDA-CHUVA', 'normalized keeps hyphens');

select throws_ok(
  $$insert into public.words (word, category_id, difficulty, hints)
    values ('MANGA', (select id from public.categories where name = 'Fruta'), 'easy', array['Dica 1', 'Dica 2'])$$,
  '23514', null, 'a word with 2 hints is rejected'
);
select throws_ok(
  $$insert into public.words (word, category_id, difficulty, hints)
    values ('MANGA', (select id from public.categories where name = 'Fruta'), 'easy', array['D1', 'D2', 'D3', 'D4'])$$,
  '23514', null, 'a word with 4 hints is rejected'
);
select throws_ok(
  $$insert into public.words (word, category_id, difficulty, hints)
    values ('MANGA', (select id from public.categories where name = 'Fruta'), 'easy', array['Dica 1', '', 'Dica 3'])$$,
  '23514', null, 'an empty hint is rejected'
);
select throws_ok(
  $$insert into public.words (word, category_id, difficulty, hints)
    values ('manga', (select id from public.categories where name = 'Fruta'), 'easy', array['Dica 1', 'Dica 2', 'Dica 3'])$$,
  '23514', null, 'a lowercase word is rejected'
);
select throws_ok(
  $$insert into public.words (word, category_id, difficulty, hints)
    values ('MANGA1', (select id from public.categories where name = 'Fruta'), 'easy', array['Dica 1', 'Dica 2', 'Dica 3'])$$,
  '23514', null, 'a word with a digit is rejected'
);
select throws_ok(
  $$insert into public.words (word, category_id, difficulty, hints)
    values ('PÃO  DOCE', (select id from public.categories where name = 'Fruta'), 'easy', array['Dica 1', 'Dica 2', 'Dica 3'])$$,
  '23514', null, 'a word with a double space is rejected'
);

-- Profile created for every auth user, guest included (D-19)
insert into auth.users (id, aud, role, email, is_anonymous)
values ('11111111-1111-1111-1111-111111111111', 'authenticated', 'authenticated', null, true);

select results_eq(
  $$select total_points, level from public.profiles where user_id = '11111111-1111-1111-1111-111111111111'$$,
  $$values (0, 1::smallint)$$,
  'a new guest user gets a profile with 0 points at level 1'
);

-- One game in progress per player (D-18)
select lives_ok(
  $$insert into public.games (user_id, word_id, status, points, finished_at)
    values ('11111111-1111-1111-1111-111111111111', (select id from public.words where word = 'AÇAÍ'), 'won', 25, now())$$,
  'a finished game can be stored'
);
select lives_ok(
  $$insert into public.games (user_id, word_id)
    values ('11111111-1111-1111-1111-111111111111', (select id from public.words where word = 'GUARDA-CHUVA'))$$,
  'a game in progress can coexist with finished games'
);
select throws_ok(
  $$insert into public.games (user_id, word_id)
    values ('11111111-1111-1111-1111-111111111111', (select id from public.words where word = 'PÃO DE AÇÚCAR'))$$,
  '23505', null, 'a second game in progress for the same player is rejected'
);
select throws_ok(
  $$insert into public.games (user_id, word_id, status, finished_at)
    values ('11111111-1111-1111-1111-111111111111', (select id from public.words where word = 'AÇAÍ'), 'lost', null)$$,
  '23514', null, 'a finished game without finished_at and points is rejected'
);

-- The trigger function is not callable by clients
select ok(
  not has_function_privilege('authenticated', 'public.handle_new_user()', 'execute'),
  'authenticated cannot execute handle_new_user'
);

select * from finish();
rollback;
