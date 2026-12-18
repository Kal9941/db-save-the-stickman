-- R1-04 use_hint (spec 2026-12-11-r1-04-game-rpcs-design.md §6.3, §6.4.1).
begin;
set local role postgres;
create extension if not exists pgtap with schema extensions;
-- On a remote project the CLI connects as cli_login_postgres (no USAGE on extensions, search_path "$user", public):
-- run as postgres with extensions in search_path, as on the local stack.
set local search_path = public, extensions;

select plan(17);

-- Fixtures
update public.game_rules set min_action_interval_ms = 0, min_scored_game_ms = 0;
update public.words set active = false;
insert into public.categories (name) values ('Teste');
insert into public.words (word, category_id, difficulty, hints)
values ('AÇAÍ', (select id from public.categories where name = 'Teste'), 'easy', array['d1', 'd2', 'd3']);

insert into auth.users (id, aud, role, email, is_anonymous)
select ('00000000-0000-0000-0000-00000000000' || n)::uuid, 'authenticated', 'authenticated', null, n = 1
from generate_series(1, 6) as n;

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
create function pg_temp.hint(p_key text) returns jsonb language sql as $$ select public.use_hint(pg_temp.gid(p_key)) $$;
create function pg_temp.as_user(p_user int) returns void language sql as $$
  select set_config('request.jwt.claims',
    format('{"sub": "00000000-0000-0000-0000-00000000000%s", "role": "authenticated"}', p_user), true);
$$;

select pg_temp.new_game(k, n) from (values ('p1', 1), ('p2', 2), ('p3', 3), ('p5', 5), ('p6', 6)) as t (k, n);
update public.profiles set level = 4 where user_id = '00000000-0000-0000-0000-000000000002';

-- anon and a session without a user
set local role anon;
select throws_ok('select public.use_hint(1)', '42501', null, 'anon cannot execute use_hint');
set local role postgres;
select set_config('request.jwt.claims', '{"role": "authenticated"}', true);
set local role authenticated;
select throws_ok($$select pg_temp.hint('p1')$$, 'JF001', null, 'no user in the JWT gives JF001');

-- Player 1 (level 1): three hints in order, then none
set local role postgres;
select pg_temp.as_user(1);
set local role authenticated;
insert into st select 'h1', pg_temp.hint('p1');
insert into st select 'h2', pg_temp.hint('p1');
insert into st select 'h3', pg_temp.hint('p1');
select is((select v -> 'hintsShown' from st where k = 'h1'), '["d1"]'::jsonb, 'first hint is the vaguest');
select is((select v -> 'hintsShown' from st where k = 'h2'), '["d1", "d2"]'::jsonb, 'second hint appended');
select is((select v -> 'hintsShown' from st where k = 'h3'), '["d1", "d2", "d3"]'::jsonb, 'third hint appended');
select is(array(select (v ->> 'hintsAvailable')::int from st where k in ('h1', 'h2', 'h3') order by k),
  array[2, 1, 0], 'hintsAvailable counts down');
select throws_ok($$select pg_temp.hint('p1')$$, 'JF006', null, 'a fourth hint gives JF006');

-- Player 2 (level 4): two hints, the clearest withheld
set local role postgres;
select pg_temp.as_user(2);
set local role authenticated;
select pg_temp.hint('p2');
insert into st select 'p2', pg_temp.hint('p2');
select throws_ok($$select pg_temp.hint('p2')$$, 'JF006', null, 'level 4 stops at two hints');
select is((select v -> 'hintsShown' from st where k = 'p2'), '["d1", "d2"]'::jsonb, 'level 4 never sees the clearest hint');

-- Player 3: hint cost applied when the game ends
set local role postgres;
select pg_temp.as_user(3);
set local role authenticated;
select pg_temp.hint('p3');
select pg_temp.hint('p3');
select public.guess_letter(pg_temp.gid('p3'), l) from unnest(array['A', 'C']) as l;
insert into st select 'p3', public.guess_letter(pg_temp.gid('p3'), 'I');
select is((select (v -> 'breakdown' ->> 'hintPenalty')::int from st where k = 'p3'), 10, 'two hints cost 10');
select is((select (v -> 'breakdown' ->> 'total')::int from st where k = 'p3'), 15, 'easy, no errors, two hints scores 15');
select throws_ok($$select pg_temp.hint('p3')$$, 'JF003', null, 'hint on a finished game gives JF003');

-- Player 4 on player 3's game
set local role postgres;
select pg_temp.as_user(4);
set local role authenticated;
select throws_ok($$select pg_temp.hint('p3')$$, 'JF002', null, 'another player''s game gives JF002');

-- Player 5: rate limit shared with guesses
set local role postgres;
update public.game_rules set min_action_interval_ms = 250;
select pg_temp.as_user(5);
set local role authenticated;
select public.guess_letter(pg_temp.gid('p5'), 'A');
select throws_ok($$select pg_temp.hint('p5')$$, 'JF007', null, 'a hint right after a guess gives JF007');
set local role postgres;
select is((select hints_used from public.games where id = pg_temp.gid('p5')), 0::smallint, 'the rejected hint is not counted');

-- Player 6: max_hints lowered mid-game
update public.game_rules set min_action_interval_ms = 0, min_scored_game_ms = 0;
select pg_temp.as_user(6);
set local role authenticated;
select pg_temp.hint('p6');
select pg_temp.hint('p6');
set local role postgres;
update public.level_config set max_hints = 1 where level = 1;
select is((private.game_state(pg_temp.gid('p6')) ->> 'hintsAvailable')::int, 0, 'hintsAvailable never goes negative');
set local role authenticated;
select throws_ok($$select pg_temp.hint('p6')$$, 'JF006', null, 'no hint once over the lowered limit');

select * from finish();
rollback;
