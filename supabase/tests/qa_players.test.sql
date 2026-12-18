-- S-001 QA players: a private allow-list (empty in every migration, filled only on dev) gives listed players a fixed
-- word sequence and lets them reset their own points; test-only words never reach normal players (operator, 2026-12-12).
begin;
set local role postgres;
create extension if not exists pgtap with schema extensions;
-- On a remote project the CLI connects as cli_login_postgres (no USAGE on extensions, search_path "$user", public):
-- run as postgres with extensions in search_path, as on the local stack.
set local search_path = public, extensions;

select plan(24);

-- Schema
select col_default_is('public', 'words', 'test_only', 'false', 'words.test_only defaults to false');
select has_table('private', 'test_players', 'private.test_players exists');
select ok(not has_table_privilege('authenticated', 'private.test_players', 'select'), 'clients cannot read the allow-list');

-- Fixtures: one normal word and two test-only words are the only active ones
update public.words set active = false;
insert into public.categories (name) values ('Teste QA pgTAP');
insert into public.words (word, category_id, difficulty, hints, test_only)
select w, (select id from public.categories where name = 'Teste QA pgTAP'), d, array['d1', 'd2', 'd3'], t
from (values ('AÇAÍ', 'easy', false), ('PÉ-DE-MOLEQUE', 'easy', true), ('JABUTICABA', 'hard', true)) as v (w, d, t);

insert into auth.users (id, aud, role, email, is_anonymous) values
  ('aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa', 'authenticated', 'authenticated', null, true),
  ('eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee', 'authenticated', 'authenticated', 'qa@example.com', false);
insert into private.test_players (user_id, words) values
  ('eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee', array['JABUTICABA', 'PÉ-DE-MOLEQUE']);

create temp table st (k text primary key, v jsonb);
grant all on st to authenticated;

-- A normal player never draws a test-only word, even in the fallbacks
set local role postgres;
select set_config('request.jwt.claims', '{"sub": "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa", "role": "authenticated"}', true);
set local role authenticated;
insert into st select 'normal', public.start_or_resume_game();
set local role postgres;
select is(
  (select w.word from public.games g join public.words w on w.id = g.word_id
    where g.user_id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa'),
  'AÇAÍ', 'a normal player gets the normal word'
);
update public.words set active = false where word = 'AÇAÍ';
delete from public.games where user_id = 'aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa';
select set_config('request.jwt.claims', '{"sub": "aaaaaaaa-aaaa-aaaa-aaaa-aaaaaaaaaaaa", "role": "authenticated"}', true);
set local role authenticated;
select throws_ok('select public.start_or_resume_game()', 'JF008', null,
  'with only test-only words left, a normal player gets JF008');

-- A normal player cannot reset
select throws_ok('select public.qa_reset_player(10)', 'JF009', null, 'qa_reset_player refuses unlisted players');

-- The listed player plays the list in order
set local role postgres;
select set_config('request.jwt.claims', '{"sub": "eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee", "role": "authenticated"}', true);
set local role authenticated;
insert into st select 'qa1', public.start_or_resume_game();
set local role postgres;
select is(
  (select w.word from public.games g join public.words w on w.id = g.word_id where g.id = (select (v ->> 'gameId')::bigint from st where k = 'qa1')),
  'JABUTICABA', 'the listed player gets the first listed word'
);
update public.games set status = 'lost', finished_at = now(), points = 0
 where id = (select (v ->> 'gameId')::bigint from st where k = 'qa1');
select set_config('request.jwt.claims', '{"sub": "eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee", "role": "authenticated"}', true);
set local role authenticated;
insert into st select 'qa2', public.start_or_resume_game();
set local role postgres;
select is(
  (select w.word from public.games g join public.words w on w.id = g.word_id where g.id = (select (v ->> 'gameId')::bigint from st where k = 'qa2')),
  'PÉ-DE-MOLEQUE', 'then the second listed word'
);

update public.profiles set nickname_changes_left = 0 where user_id = 'eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee';

-- Reset: points and level set, games cleared, the sequence restarts
select set_config('request.jwt.claims', '{"sub": "eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee", "role": "authenticated"}', true);
set local role authenticated;
select throws_ok('select public.qa_reset_player(-1)', 'JF010', null, 'negative points give JF010');
insert into st select 'reset', public.qa_reset_player(95);
set local role postgres;
select is((select v -> 'totalPoints' from st where k = 'reset'), '95'::jsonb, 'reset returns the new total');
select is(
  (select total_points from public.profiles where user_id = 'eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee'), 95,
  'profile total_points set'
);
select is(
  (select level from public.profiles where user_id = 'eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee'),
  (select max(level) from public.level_config where min_points <= 95),
  'profile level matches the points'
);
select is(
  (select count(*)::int from public.games where user_id = 'eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee'), 0,
  'reset clears the player''s games'
);
select is(
  (select nickname_changes_left from public.profiles where user_id = 'eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee'), 1,
  'reset restores the free nickname change (S-005)'
);
select set_config('request.jwt.claims', '{"sub": "eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee", "role": "authenticated"}', true);
set local role authenticated;
insert into st select 'qa3', public.start_or_resume_game();
set local role postgres;
select is(
  (select w.word from public.games g join public.words w on w.id = g.word_id where g.id = (select (v ->> 'gameId')::bigint from st where k = 'qa3')),
  'JABUTICABA', 'after a reset the sequence restarts'
);

-- S-005: set the nickname changes left
select set_config('request.jwt.claims', '{"sub": "eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee", "role": "authenticated"}', true);
set local role authenticated;
select is(public.qa_set_nickname_changes(0), 0, 'qa_set_nickname_changes returns the new value');
select is((select p.nickname_changes_left from public.profiles p), 0, 'qa_set_nickname_changes sets the caller''s profile');
select throws_ok('select public.qa_set_nickname_changes(-1)', 'JF020', null, 'a negative value gives JF020');
select set_config('request.jwt.claims', '{"sub": "00000000-0000-0000-0000-0000000000ab", "role": "authenticated"}', true);
select throws_ok('select public.qa_set_nickname_changes(1)', 'JF009', null, 'qa_set_nickname_changes refuses unlisted players');
select throws_ok('select public.qa_clear_nickname()', 'JF009', null, 'qa_clear_nickname refuses unlisted players');
set local role postgres;
update public.profiles set nickname = 'qa_nome', nickname_changes_left = 0 where user_id = 'eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee';
select set_config('request.jwt.claims', '{"sub": "eeeeeeee-eeee-eeee-eeee-eeeeeeeeeeee", "role": "authenticated"}', true);
set local role authenticated;
select public.qa_clear_nickname();
select is((select p.nickname from public.profiles p), null, 'qa_clear_nickname clears the caller''s nickname (S-006)');
select is(public.set_nickname('qa_nome_2') ->> 'nicknameChangesLeft', '0', 'after clearing, the next nickname is a free first choice');
set local role postgres;

-- Grants
select ok(not has_function_privilege('anon', 'public.qa_reset_player(integer)', 'execute'), 'anon cannot execute qa_reset_player');
select ok(has_function_privilege('authenticated', 'public.qa_reset_player(integer)', 'execute'), 'authenticated can execute qa_reset_player');

select * from finish();
rollback;
