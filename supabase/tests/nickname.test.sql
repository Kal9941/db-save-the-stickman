-- F-005 nickname (D-23) and F-004 profiles.has_open_game (spec 2026-12-13-r2-db-design.md §5.1, §5.3).
begin;
set local role postgres;
create extension if not exists pgtap with schema extensions;
-- On a remote project the CLI connects as cli_login_postgres (no USAGE on extensions, search_path "$user", public):
-- run as postgres with extensions in search_path, as on the local stack.
set local search_path = public, extensions;

select plan(18);

-- Schema
select has_column('public', 'profiles', 'nickname', 'profiles.nickname exists');
select col_is_null('public', 'profiles', 'nickname', 'profiles.nickname is nullable');
select has_column('public', 'profiles', 'has_open_game', 'profiles.has_open_game exists');
select col_default_is('public', 'profiles', 'has_open_game', 'false', 'profiles.has_open_game defaults to false');

-- Fixtures: A and B are Google users, G is a guest
update public.game_rules set min_action_interval_ms = 0;
update public.words set active = false;
insert into public.categories (name) values ('Teste apelido');
insert into public.words (word, category_id, difficulty, hints)
select w, (select id from public.categories where name = 'Teste apelido'), d, array['d1', 'd2', 'd3']
from (values ('AÇAÍ', 'easy'), ('PÉ-DE-MOLEQUE', 'medium'), ('JABUTICABA', 'hard')) as t (w, d);

insert into auth.users (id, aud, role, email, is_anonymous) values
  ('a0000000-0000-0000-0000-000000000001', 'authenticated', 'authenticated', 'a@example.com', false),
  ('b0000000-0000-0000-0000-000000000002', 'authenticated', 'authenticated', 'b@example.com', false),
  ('c0000000-0000-0000-0000-000000000003', 'authenticated', 'authenticated', null, true);

create temp table st (k text primary key, v jsonb);
grant all on st to authenticated;

create function pg_temp.as_user(p_user uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, true)
$$;

-- Nickname rules
select pg_temp.as_user('a0000000-0000-0000-0000-000000000001');
set local role authenticated;
select is(public.set_nickname('ana_1') ->> 'nickname', 'ana_1', 'nick_ok: a valid nickname is saved and returned');
select is(public.set_nickname('  ana_1  ') ->> 'nickname', 'ana_1', 'nick_trim: surrounding spaces are trimmed');
select is(public.set_nickname('ANA_1') ->> 'nickname', 'ANA_1', 'nick_own_case: the owner may change the case of their nickname');
select is((select p.nickname from public.profiles p), 'ANA_1', 'the owner reads their nickname through the own-row select');
select ok(not has_column_privilege('authenticated', 'public.profiles', 'nickname', 'update'),
          'nick_no_write: clients cannot update the nickname column directly');

select pg_temp.as_user('b0000000-0000-0000-0000-000000000002');
select throws_ok($$ select public.set_nickname('Ana_1') $$, 'JF013', null, 'nick_taken: uniqueness ignores case');
select throws_ok($$ select public.set_nickname('ab') $$, 'JF012', null, 'nick_invalid: 2 characters');
select throws_ok($$ select public.set_nickname('abcdefghijklmnopq') $$, 'JF012', null, 'nick_invalid: 17 characters');
select throws_ok($$ select public.set_nickname('ana maria') $$, 'JF012', null, 'nick_invalid: inner space');
select throws_ok($$ select public.set_nickname('joão') $$, 'JF012', null, 'nick_accent: accented letters are outside the charset');
set local role postgres;
insert into st select 'term', to_jsonb((select bt.term from private.blocked_terms bt order by bt.term limit 1));
set local role authenticated;
select throws_ok(format('select public.set_nickname(%L)', 'x' || (select v ->> 0 from st where k = 'term') || '1'),
                 'JF014', null, 'nick_blocked: a nickname containing a blocked term is refused');

select pg_temp.as_user('c0000000-0000-0000-0000-000000000003');
select throws_ok($$ select public.set_nickname('convidado') $$, 'JF015', null, 'nick_anon: guests cannot set a nickname');

-- has_open_game follows the normal game
select pg_temp.as_user('a0000000-0000-0000-0000-000000000001');
insert into st select 'game', public.start_or_resume_game();
select is((select p.has_open_game from public.profiles p), true, 'open_flag: starting a game sets has_open_game');

-- Letters absent from every fixture word until the game is lost
do $$
declare
  v_letter text;
  v_state jsonb;
begin
  foreach v_letter in array array['F', 'G', 'H', 'K', 'N', 'R', 'S', 'V', 'W', 'X', 'Y', 'Z'] loop
    v_state := public.guess_letter((select (v ->> 'gameId')::bigint from st where k = 'game'), v_letter);
    exit when v_state ->> 'status' <> 'in_progress';
  end loop;
end;
$$;
select is((select p.has_open_game from public.profiles p), false, 'open_flag: finishing the game clears has_open_game');

select * from finish();
rollback;
