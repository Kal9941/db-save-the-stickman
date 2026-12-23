-- F-015 / R2-05 account deletion (app R6-03, D-50, Play policy): delete_my_account() removes every row of the caller
-- at once (auth user, identities, profile, games, ranking snapshots, QA allow-list) and nothing of anyone else.
begin;
set local role postgres;
create extension if not exists pgtap with schema extensions;
-- On a remote project the CLI connects as cli_login_postgres (no USAGE on extensions, search_path "$user", public):
-- run as postgres with extensions in search_path, as on the local stack.
set local search_path = public, extensions;

select plan(17);

select has_function('public', 'delete_my_account', array[]::text[], 'delete_my_account() exists');
select is_definer('public', 'delete_my_account', array[]::text[], 'delete_my_account() is security definer');
select ok(not has_function_privilege('anon', 'public.delete_my_account()', 'execute'),
          'anon (no session) cannot call delete_my_account');
select ok(has_function_privilege('authenticated', 'public.delete_my_account()', 'execute'),
          'a signed-in user (guest or linked) can call delete_my_account');

-- Fixtures: guest A and linked B, each with a game, a ranking snapshot and a QA allow-list row; B has an identity
update public.words set active = false;
insert into public.categories (name) values ('Teste exclusao');
insert into public.words (word, category_id, difficulty, hints)
values ('PALAVRAEXCLUIR', (select id from public.categories where name = 'Teste exclusao'), 'medium',
        array['d1', 'd2', 'd3']);
insert into auth.users (id, aud, role, email, is_anonymous) values
  ('e1500000-0000-0000-0000-00000000000a', 'authenticated', 'authenticated', null, true),
  ('e1500000-0000-0000-0000-00000000000b', 'authenticated', 'authenticated', 'linked@example.com', false);
insert into auth.identities (provider_id, user_id, identity_data, provider)
values ('google-b', 'e1500000-0000-0000-0000-00000000000b', '{"sub": "google-b"}', 'google');
insert into public.games (user_id, word_id)
select u, (select id from public.words where word = 'PALAVRAEXCLUIR')
from unnest(array['e1500000-0000-0000-0000-00000000000a', 'e1500000-0000-0000-0000-00000000000b']::uuid[]) as u;
insert into private.ranking_periods (period, period_start) values ('daily', date '2026-12-01');
insert into private.ranking_snapshots (period, period_start, user_id, position, points) values
  ('daily', date '2026-12-01', 'e1500000-0000-0000-0000-00000000000a', 1, 50),
  ('daily', date '2026-12-01', 'e1500000-0000-0000-0000-00000000000b', 2, 40);
insert into private.test_players (user_id, words) values
  ('e1500000-0000-0000-0000-00000000000a', array['QA']), ('e1500000-0000-0000-0000-00000000000b', array['QA']);
-- F-017: each one hid and reported the other (3 rows per player: hide sent, report sent, name reported)
insert into private.hidden_players (user_id, hidden_user_id) values
  ('e1500000-0000-0000-0000-00000000000a', 'e1500000-0000-0000-0000-00000000000b'),
  ('e1500000-0000-0000-0000-00000000000b', 'e1500000-0000-0000-0000-00000000000a');
insert into private.reported_nicknames (user_id, nickname, shown_as) values
  ('e1500000-0000-0000-0000-00000000000a', 'nick_a', 'nick_a'),
  ('e1500000-0000-0000-0000-00000000000b', 'nick_b', 'nick_b');
insert into private.nickname_reports (user_id, nickname, reporter_id) values
  ('e1500000-0000-0000-0000-00000000000a', 'nick_a', 'e1500000-0000-0000-0000-00000000000b'),
  ('e1500000-0000-0000-0000-00000000000b', 'nick_b', 'e1500000-0000-0000-0000-00000000000a');
create function pg_temp.as_user(p_uid text) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p_uid, 'role', 'authenticated')::text, true)
$$;
create function pg_temp.rows_of(p_uid uuid) returns integer language sql as $$
  select ((select count(*) from auth.users where id = p_uid)
        + (select count(*) from auth.identities where user_id = p_uid)
        + (select count(*) from public.profiles where user_id = p_uid)
        + (select count(*) from public.games where user_id = p_uid)
        + (select count(*) from private.ranking_snapshots where user_id = p_uid)
        + (select count(*) from private.test_players where user_id = p_uid)
        + (select count(*) from private.hidden_players where p_uid in (user_id, hidden_user_id))
        + (select count(*) from private.reported_nicknames where user_id = p_uid)
        + (select count(*) from private.nickname_reports where p_uid in (user_id, reporter_id)))::integer
$$;

-- A signed-in role without a user id is refused
select set_config('request.jwt.claims', json_build_object('role', 'authenticated')::text, true);
set local role authenticated;
select throws_ok('select public.delete_my_account()', 'JF001', null, 'no user id in the session: JF001');
set local role postgres;

-- Guest A deletes its account
select pg_temp.as_user('e1500000-0000-0000-0000-00000000000a');
set local role authenticated;
select is(public.delete_my_account(), true, 'guest A deletes its account: true');
set local role postgres;
select is((select count(*)::integer from auth.users where id = 'e1500000-0000-0000-0000-00000000000a'), 0,
          'A: auth user deleted');
select is((select count(*)::integer from public.profiles where user_id = 'e1500000-0000-0000-0000-00000000000a'), 0,
          'A: profile (nickname, points) deleted');
select is((select count(*)::integer from public.games where user_id = 'e1500000-0000-0000-0000-00000000000a'), 0,
          'A: games deleted');
select is((select count(*)::integer from private.ranking_snapshots
           where user_id = 'e1500000-0000-0000-0000-00000000000a'), 0, 'A: ranking history deleted');
select is((select count(*)::integer from private.test_players
           where user_id = 'e1500000-0000-0000-0000-00000000000a'), 0, 'A: QA allow-list row deleted');
select is(pg_temp.rows_of('e1500000-0000-0000-0000-00000000000a'), 0, 'A: hides and reports, sent and received, deleted');
select is(pg_temp.rows_of('e1500000-0000-0000-0000-00000000000b'), 7,
          'nothing else of B was touched (its reported name stays, only the rows shared with A are gone)');

-- A stale session of the deleted account: nothing left to delete
select pg_temp.as_user('e1500000-0000-0000-0000-00000000000a');
set local role authenticated;
select is(public.delete_my_account(), false, 'a stale session of a deleted account: false, nothing deleted');
set local role postgres;

-- Linked B deletes its account: the Google identity goes too
select pg_temp.as_user('e1500000-0000-0000-0000-00000000000b');
set local role authenticated;
select is(public.delete_my_account(), true, 'linked B deletes its account: true');
set local role postgres;
select is(pg_temp.rows_of('e1500000-0000-0000-0000-00000000000b'), 0,
          'B: auth user, identity, profile, game, snapshot, QA row and reported name deleted');
select is((select count(*)::integer from private.ranking_periods where period_start = date '2026-12-01'), 1,
          'the closed period itself stays');

select * from finish();
rollback;
