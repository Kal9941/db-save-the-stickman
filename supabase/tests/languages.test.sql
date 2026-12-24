-- F-018 play in Portuguese, English and Spanish (app R6-09, D-61..D-66): language on categories, words and the word of
-- the day; p_language on start_or_resume_game, start_daily and daily_status; no language = Portuguese (D-38).
begin;
set local role postgres;
create extension if not exists pgtap with schema extensions;
-- On a remote project the CLI connects as cli_login_postgres (no USAGE on extensions, search_path "$user", public):
-- run as postgres with extensions in search_path, as on the local stack.
set local search_path = public, extensions;

select plan(41);

-- Schema
select col_default_is('public', 'categories', 'language', 'pt', 'categories.language defaults to pt');
select col_default_is('public', 'words', 'language', 'pt', 'words.language defaults to pt');
select col_default_is('public', 'daily_words', 'language', 'pt', 'daily_words.language defaults to pt');

-- Fixtures: one easy and one medium word per language; HOTEL exists in the three
delete from public.games;
delete from public.daily_words;
update public.game_rules set min_action_interval_ms = 0;
update public.words set active = false;
insert into public.categories (name, language) values ('Teste idiomas', 'pt'), ('Teste idiomas', 'en'), ('Teste idiomas', 'es'),
  ('Test languages', 'en');
create function pg_temp.word(p_word text, p_lang text, p_difficulty text, p_test boolean default false, p_category text default 'Teste idiomas')
returns void language sql as $$
  insert into public.words (word, language, category_id, difficulty, hints, test_only)
  values (p_word, p_lang, (select id from public.categories where name = p_category and language = p_lang), p_difficulty,
          array['d1', 'd2', 'd3'], p_test)
$$;
update public.words set word = 'XX ' || word where word in ('HOTEL', 'QUADRADINHO') and language = 'pt';
select pg_temp.word('HOTEL', 'pt', 'easy'), pg_temp.word('HOTEL', 'en', 'easy'), pg_temp.word('HOTEL', 'es', 'easy');
select pg_temp.word('QUADRADINHO', 'pt', 'medium'), pg_temp.word('WINDOWSILL', 'en', 'medium', false, 'Test languages'),
       pg_temp.word('MAÑANITA', 'es', 'medium');
select pg_temp.word('QALISTAUM', 'pt', 'easy', true), pg_temp.word('QALISTADOIS', 'pt', 'easy', true),
       pg_temp.word('QALISTONE', 'en', 'easy', true);

select throws_ok($$ select pg_temp.word('HOTEL', 'en', 'easy') $$, '23505', null, 'a word is unique inside its language');
select throws_ok($$ insert into public.categories (name, language) values ('Teste idiomas', 'es') $$, '23505', null,
                 'a category name is unique inside its language');
select throws_ok($$ insert into public.words (word, language, category_id, difficulty, hints)
                    select 'CASTILLO', 'es', id, 'easy', array['a', 'b', 'c'] from public.categories
                    where name = 'Test languages' $$, '23503', null, 'a word cannot use a category of another language');
select throws_ok($$ insert into public.categories (name, language) values ('Test', 'fr') $$, '23514', null, 'only pt, en and es');
select throws_ok($$ insert into public.daily_words (day, language, word_id)
                    select date '2020-01-01', 'es', id from public.words where word = 'WINDOWSILL' $$, '23503', null,
                 'a daily word has the language of its word');

-- Access: one function each, authenticated only
select is((select count(*)::int from pg_proc p where p.pronamespace = 'public'::regnamespace
           and p.proname in ('start_or_resume_game', 'start_daily', 'daily_status')), 3, 'one function each, no overload');
select ok((select bool_and(has_function_privilege('authenticated', f, 'execute') and not has_function_privilege('anon', f, 'execute'))
           from unnest(array['public.start_or_resume_game(text)', 'public.start_daily(text)', 'public.daily_status(text)']) f),
          'authenticated only');
select ok(not exists (select 1 from unnest(array['private.pick_word(uuid, text, smallint, text)', 'private.ensure_daily_word(text)',
                                                 'private.check_language(text)']) f,
                                    unnest(array['anon', 'authenticated']) r where has_function_privilege(r, f, 'execute')),
          'clients cannot call the helpers');

insert into auth.users (id, aud, role, email, is_anonymous)
select ('f1800000-0000-0000-0000-00000000000' || n)::uuid, 'authenticated', 'authenticated', 'lang' || n || '@example.com', false
from generate_series(1, 5) n;
insert into private.test_players (user_id, words, daily_word)
values ('f1800000-0000-0000-0000-000000000005', array['QALISTAUM', 'QALISTADOIS', 'QALISTONE'], 'QALISTADOIS');
create temp table st (k text primary key, v jsonb);
grant all on st to authenticated;
create function pg_temp.as_user(n int) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', ('f1800000-0000-0000-0000-00000000000' || n)::uuid,
                                                            'role', 'authenticated')::text, true)
$$;
create function pg_temp.id(p_k text) returns bigint language sql as $$ select (v ->> 'gameId')::bigint from st where k = p_k $$;
create function pg_temp.word_of(p_k text) returns text language sql as $$
  select w.language || ':' || w.word from public.games g join public.words w on w.id = g.word_id where g.id = pg_temp.id(p_k)
$$;
create function pg_temp.close_games() returns void language sql as $$
  update public.games set status = 'lost', points = 0, finished_at = now() where status = 'in_progress'
$$;

-- Unknown language
set local role authenticated;
select pg_temp.as_user(1);
select throws_ok($$ select public.start_or_resume_game('fr') $$, 'JF026', null, 'start: unknown language');
select throws_ok($$ select public.start_daily('fr') $$, 'JF026', null, 'daily: unknown language');
select throws_ok($$ select public.daily_status('fr') $$, 'JF026', null, 'daily status: unknown language');
select throws_ok($$ select public.start_or_resume_game(null) $$, 'JF026', null, 'start: null language');
select throws_ok($$ select public.start_or_resume_game('EN') $$, 'JF026', null, 'start: the code is lowercase');

-- Normal games
insert into st values ('a1', public.start_or_resume_game());
select is((select v ->> 'language' from st where k = 'a1'), 'pt', 'no language sent: Portuguese, as in installed versions');
insert into st values ('a2', public.start_or_resume_game('en'));
select is((select v - 'resumed' from st where k = 'a2'), (select v - 'resumed' from st where k = 'a1'),
          'an open game is returned as it is, whatever is asked');
select is((select v ->> 'resumed' from st where k = 'a2'), 'true', 'it is resumed');
set local role postgres;
select ok(pg_temp.word_of('a1') like 'pt:%', 'the word is Portuguese');
select pg_temp.close_games();
set local role authenticated;
insert into st values ('a3', public.start_or_resume_game('en'));
select is((select v ->> 'language' from st where k = 'a3'), 'en', 'the next game is in the language asked');
select is(public.get_game(pg_temp.id('a3')) ->> 'language', 'en', 'get_game returns the language');
set local role postgres;
select ok(pg_temp.word_of('a3') like 'en:%', 'the word is English');
select pg_temp.close_games();

-- D-17 inside each language: the other word first, then the least recently played, never another language
select is(array(select w.word from public.words w where w.language = 'en' and w.active and not w.test_only
                  and w.id = private.pick_word('f1800000-0000-0000-0000-000000000001', 'easy', 1::smallint, 'en')
                  and not exists (select 1 from public.games g where g.word_id = w.id)),
          array(select w.word from public.words w where w.language = 'en' and w.active and not w.test_only
                  and not exists (select 1 from public.games g where g.word_id = w.id)), 'no repeat while the language has words left');
insert into public.games (user_id, word_id, status, points, finished_at)
select 'f1800000-0000-0000-0000-000000000001', w.id, 'lost', 0, now() from public.words w
where w.language = 'en' and w.active and not w.test_only;
select is((select w.language from public.words w
           where w.id = private.pick_word('f1800000-0000-0000-0000-000000000001', 'easy', 1::smallint, 'en')), 'en',
          'pool over: repeats inside the language');

-- N reveals Ñ
update public.words set active = false where word = 'HOTEL' and language = 'es';
set local role authenticated;
select pg_temp.as_user(2);
insert into st values ('es', public.start_or_resume_game('es'));
select is(public.guess_letter(pg_temp.id('es'), 'N') ->> 'masked', '__Ñ_N___', 'N reveals both N and Ñ');
set local role postgres;

-- Word of the day
set local role authenticated;
select pg_temp.as_user(1);
select is(public.daily_status('en') ->> 'state', 'available', 'daily en: available');
insert into st values ('d1', public.start_daily('en'));
select is((select v ->> 'language' from st where k = 'd1'), 'en', 'daily started in English');
insert into st values ('d2', public.start_daily('es'));
select is((select v - 'resumed' from st where k = 'd2'), (select v - 'resumed' from st where k = 'd1'),
          'another language shows the same attempt');
select is(public.daily_status('es') ->> 'gameId', (select v ->> 'gameId' from st where k = 'd1'), 'daily status shows it too');
set local role postgres;
select pg_temp.close_games();
set local role authenticated;
select is(public.start_daily() ->> 'gameId', (select v ->> 'gameId' from st where k = 'd1'),
          'no second attempt after it ends, in any language');
select is(public.daily_status() ->> 'state', 'done', 'done for the day in every language');
select pg_temp.as_user(2);
insert into st values ('d3', public.start_daily('en'));
select pg_temp.as_user(3);
insert into st values ('d4', public.start_daily());
select is((select v ->> 'language' from st where k = 'd4'), 'pt', 'daily with no language: Portuguese');
set local role postgres;
select is(pg_temp.word_of('d3'), pg_temp.word_of('d1'), 'the same word for everyone in that language');
select is(pg_temp.word_of('d4'), 'pt:QUADRADINHO', 'the Portuguese word of the day is another one');
select is((select array_agg(dw.language order by dw.language) from public.daily_words dw where dw.day = private.brt_today()),
          array['en', 'es', 'pt'], 'one word per language and day');
delete from public.daily_words where language = 'es';
update public.words set active = false where language = 'es';
set local role authenticated;
select pg_temp.as_user(4);
select is(public.daily_status('es') ->> 'state', 'unavailable', 'a language without words: unavailable');
select throws_ok($$ select public.start_daily('es') $$, 'JF008', null, 'a language without words: JF008');

-- QA account: its words by language
select pg_temp.as_user(5);
insert into st values ('q1', public.start_or_resume_game('en'));
insert into st values ('q2', public.start_daily('en'));
set local role postgres;
select is(array[pg_temp.word_of('q1'), pg_temp.word_of('q2')], array['en:QALISTONE', 'en:QALISTONE'], 'QA: English words of the list');
delete from public.games where user_id = 'f1800000-0000-0000-0000-000000000005';
set local role authenticated;
insert into st values ('q3', public.start_or_resume_game());
insert into st values ('q4', public.start_daily());
set local role postgres;
select is(array[pg_temp.word_of('q3'), pg_temp.word_of('q4')], array['pt:QALISTAUM', 'pt:QALISTADOIS'],
          'QA: Portuguese order and fixed daily word kept');
select pg_temp.close_games();
set local role authenticated;
select throws_ok($$ select public.start_or_resume_game('es') $$, 'JF008', null, 'QA: no word of the list in that language');

select * from finish();
rollback;
