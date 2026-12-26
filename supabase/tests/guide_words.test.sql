-- F-021 words of the guided first game (app R6-10): never drawn; a game already open with a withdrawn word ends normally.
begin;
set local role postgres;
create extension if not exists pgtap with schema extensions;
-- On a remote project the CLI connects as cli_login_postgres (no USAGE on extensions, search_path "$user", public):
-- run as postgres with extensions in search_path, as on the local stack.
set local search_path = public, extensions;

select plan(6);

-- True without checking anything where the private word pool is missing (CI)
select is((select count(*)::integer from public.words
           where active and (language, word) in (('pt', 'MAÇÃ'), ('en', 'APPLE'), ('es', 'ARAÑA'))), 0,
          'the words of the guide are out of the draw');

-- A single word in the pool, withdrawn while player 1 has it open
update public.words set active = false;
update public.game_rules set min_action_interval_ms = 0, min_scored_game_ms = 0;
insert into public.categories (name) values ('Teste guia');
insert into public.words (word, category_id, difficulty, hints)
values ('GUIA', (select id from public.categories where name = 'Teste guia'), 'easy', array['d1', 'd2', 'd3']);
insert into auth.users (id, aud, role, is_anonymous)
select ('f2100000-0000-0000-0000-00000000000' || n)::uuid, 'authenticated', 'authenticated', true
from generate_series(1, 2) as n;
create function pg_temp.as_user(n int) returns void language sql as $$
  select set_config('request.jwt.claims',
                    json_build_object('sub', 'f2100000-0000-0000-0000-00000000000' || n, 'role', 'authenticated')::text, true)
$$;
create temp table st (k text primary key, v jsonb);
grant all on st to authenticated;

select pg_temp.as_user(1);
set local role authenticated;
insert into st select 'open', public.start_or_resume_game();
set local role postgres;
update public.words set active = false where word = 'GUIA';
set local role authenticated;
select is(public.start_or_resume_game() ->> 'gameId', (select v ->> 'gameId' from st where k = 'open'),
          'the open game is resumed after its word is withdrawn');
insert into st
select l, public.guess_letter((select (v ->> 'gameId')::bigint from st where k = 'open'), l)
from unnest(array['G', 'U', 'I', 'A']) as l;
select is((select v ->> 'status' from st where k = 'A'), 'won', 'it ends normally');
select ok((select (v #>> '{profile,totalPoints}')::integer from st where k = 'A') > 0, 'and scores');
select is(public.get_game((select (v ->> 'gameId')::bigint from st where k = 'open')) ->> 'word', 'GUIA',
          'the finished game stays readable');
select pg_temp.as_user(2);
select throws_ok('select public.start_or_resume_game()', 'JF008', null, 'nobody draws it again');

select * from finish();
rollback;
