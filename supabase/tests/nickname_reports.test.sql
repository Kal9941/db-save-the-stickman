-- F-017 report and hide nicknames (app R6-08, D-60): report_nickname, hide_player, show_player, ranking row status,
-- review after 3 reporters, operator approve/refuse.
begin;
set local role postgres;
create extension if not exists pgtap with schema extensions;
-- On a remote project the CLI connects as cli_login_postgres (no USAGE on extensions, search_path "$user", public):
-- run as postgres with extensions in search_path, as on the local stack.
set local search_path = public, extensions;

select plan(68);

-- Fixtures: p1..p6 are accounts ranked in that order today, p7 is a guest; nobody else has a nickname or a game here
delete from public.games;
update public.profiles set nickname = null;
insert into public.categories (name) values ('Teste denuncia');
insert into public.words (word, category_id, difficulty, hints)
values ('DENUNCIA', (select id from public.categories where name = 'Teste denuncia'), 'medium', array['d1', 'd2', 'd3']);
create function pg_temp.u(n int) returns uuid language sql immutable as $$
  select ('f1700000-0000-0000-0000-00000000000' || n)::uuid
$$;
insert into auth.users (id, aud, role, email, is_anonymous)
select pg_temp.u(n), 'authenticated', 'authenticated', 'rep' || n || '@example.com', n = 7 from generate_series(1, 7) n;
update public.profiles p set nickname = 'Zrep_' || n, total_points = 1000 - n
from generate_series(1, 6) n where p.user_id = pg_temp.u(n);
insert into public.games (user_id, word_id, status, points, started_at, finished_at)
select pg_temp.u(n), (select id from public.words where word = 'DENUNCIA'), 'won', 100 - n, now(), now()
from generate_series(1, 6) n;

create function pg_temp.as_user(n int) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', pg_temp.u(n), 'role', 'authenticated')::text, true)
$$;
-- refs readable by the client role
create temp table refs as select n, p.public_ref as ref from generate_series(1, 6) n
  join public.profiles p on p.user_id = pg_temp.u(n);
grant select on refs to authenticated;
create function pg_temp.ref(p_n int) returns uuid language sql as $$ select r.ref from refs r where r.n = p_n $$;
-- the caller's daily ranking row at a position, and "status:nickname" of it
create function pg_temp.row_at(p_pos int, p_kind text default 'daily') returns jsonb language sql as $$
  select r from jsonb_array_elements(public.get_ranking(p_kind) -> 'rows') r where (r ->> 'position')::int = p_pos
$$;
create function pg_temp.seen(p_pos int, p_kind text default 'daily') returns text language sql as $$
  select (pg_temp.row_at(p_pos, p_kind) ->> 'status') || ':' || coalesce(pg_temp.row_at(p_pos, p_kind) ->> 'nickname', '-')
$$;

-- Access: tables, functions, anon, guest, no session
select ok(not exists (
  select 1 from unnest(array['hidden_players', 'reported_nicknames', 'nickname_reports', 'blocked_nicknames',
                             'nickname_review_list']) t,
                unnest(array['anon', 'authenticated']) r, unnest(array['select', 'insert', 'update', 'delete']) a
  where has_table_privilege(r, 'private.' || t, a)), 'clients have no grant on the moderation tables and list');
select is((select count(*)::int from pg_class c join pg_namespace n on n.oid = c.relnamespace
           where n.nspname = 'private' and c.relrowsecurity
             and c.relname in ('hidden_players', 'reported_nicknames', 'nickname_reports', 'blocked_nicknames')), 4,
          'RLS is on for the 4 new tables');
select ok(not exists (
  select 1 from unnest(array['private.approve_nickname(text)', 'private.refuse_nickname(text)']) f,
                unnest(array['anon', 'authenticated']) r where has_function_privilege(r, f, 'execute')),
  'clients cannot approve or refuse');
select ok(not exists (
  select 1 from unnest(array['public.report_nickname(uuid, text)', 'public.hide_player(uuid)',
                             'public.show_player(uuid)']) f where has_function_privilege('anon', f, 'execute')),
  'anon cannot call the 3 RPCs');
select ok(not has_column_privilege('authenticated', 'public.profiles', 'nickname_removed', 'update')
          and not has_column_privilege('authenticated', 'public.profiles', 'public_ref', 'update'),
          'clients cannot write the new profile columns');

set local role authenticated;
select set_config('request.jwt.claims', json_build_object('role', 'authenticated')::text, true);
select throws_ok($$ select public.report_nickname(pg_temp.ref(1), 'Zrep_1') $$, 'JF001', null, 'report: no session');
select throws_ok($$ select public.hide_player(pg_temp.ref(1)) $$, 'JF001', null, 'hide: no session');
select throws_ok($$ select public.show_player(pg_temp.ref(1)) $$, 'JF001', null, 'show: no session');
select pg_temp.as_user(7);
select throws_ok($$ select public.report_nickname(pg_temp.ref(1), 'Zrep_1') $$, 'JF015', null, 'report: guest refused');
select throws_ok($$ select public.hide_player(pg_temp.ref(1)) $$, 'JF015', null, 'hide: guest refused');
select throws_ok($$ select public.show_player(pg_temp.ref(1)) $$, 'JF015', null, 'show: guest refused');

-- Ranking shape
select pg_temp.as_user(2);
select is(pg_temp.row_at(1), jsonb_build_object('position', 1, 'nickname', 'Zrep_1', 'totalPoints', 99,
          'ref', pg_temp.ref(1), 'status', 'visible'), 'row: ref and status added');
select ok(pg_temp.ref(1) <> pg_temp.u(1), 'ref is not the auth user id');
select is(public.get_ranking('daily') -> 'me', jsonb_build_object('position', 2, 'nickname', 'Zrep_2', 'totalPoints', 98,
          'nicknameRemoved', false), 'me: nicknameRemoved added');

-- Hide and show
select throws_ok($$ select public.hide_player(pg_temp.ref(2)) $$, 'JF023', null, 'hide: own row refused');
select throws_ok($$ select public.show_player(pg_temp.ref(2)) $$, 'JF023', null, 'show: own row refused');
select throws_ok($$ select public.hide_player(gen_random_uuid()) $$, 'JF022', null, 'hide: unknown player');
select throws_ok($$ select public.show_player(null) $$, 'JF022', null, 'show: null ref');
select lives_ok($$ select public.hide_player(pg_temp.ref(1)) $$, 'hide: ok');
select lives_ok($$ select public.hide_player(pg_temp.ref(1)) $$, 'hide: again is ok');
select is(pg_temp.row_at(1) - 'ref', jsonb_build_object('position', 1, 'nickname', null, 'totalPoints', 99,
          'status', 'hidden'), 'hidden row keeps position and points, loses the nickname');
select is(pg_temp.seen(1, 'overall'), 'hidden:-', 'hidden in the overall ranking too');
select pg_temp.as_user(3);
select is(pg_temp.seen(1), 'visible:Zrep_1', 'hidden only for the caller');
select pg_temp.as_user(2);
select lives_ok($$ select public.show_player(pg_temp.ref(1)) $$, 'show: ok');
select lives_ok($$ select public.show_player(pg_temp.ref(1)) $$, 'show: again is ok');
select is(pg_temp.seen(1), 'visible:Zrep_1', 'shown again');

-- Reports: 3 different reporters open the review
select throws_ok($$ select public.report_nickname(pg_temp.ref(2), 'Zrep_2') $$, 'JF023', null, 'report: own row refused');
select throws_ok($$ select public.report_nickname(pg_temp.ref(1), 'other') $$, 'JF022', null, 'report: nickname changed');
select throws_ok($$ select public.report_nickname(pg_temp.ref(1), null) $$, 'JF022', null, 'report: null nickname');
select throws_ok($$ select public.report_nickname(gen_random_uuid(), 'Zrep_1') $$, 'JF022', null, 'report: player gone');
select lives_ok($$ select public.report_nickname(pg_temp.ref(1), 'Zrep_1') $$, 'report: ok');
select is(pg_temp.seen(1), 'hidden:-', 'a report also hides');
select lives_ok($$ select public.report_nickname(pg_temp.ref(1), 'zrep_1') $$, 'report: a repeat succeeds');
select pg_temp.as_user(3);
select public.report_nickname(pg_temp.ref(1), 'Zrep_1');
select pg_temp.as_user(5);
select is(pg_temp.seen(1), 'visible:Zrep_1', 'two reporters (one repeated): no review');
select pg_temp.as_user(4);
select public.report_nickname(pg_temp.ref(1), 'Zrep_1');
select pg_temp.as_user(5);
select is(pg_temp.seen(1), 'review:-', 'third reporter: review for everyone');
select pg_temp.as_user(2);
select is(pg_temp.seen(1), 'hidden:-', 'hidden wins over review');
select pg_temp.as_user(1);
select is(pg_temp.seen(1), 'visible:Zrep_1', 'the owner sees no sign of the review');
select is(public.get_ranking('daily') #>> '{me,nickname}', 'Zrep_1', 'me keeps the own nickname');
select public.set_nickname('ZREP_1');
select pg_temp.as_user(5);
select is(pg_temp.seen(1), 'review:-', 'a case change does not end the review');
set local role postgres;
select is((select array[l.nickname, l.reporters::text, l.state, l.in_use::text] from private.nickname_review_list l
           where lower(l.nickname) = 'zrep_1'), array['Zrep_1', '3', 'review', 'true'], 'operator list');

-- A reporter leaves: the open review stays
delete from auth.users where id = pg_temp.u(4);
set local role authenticated;
select is(pg_temp.seen(1), 'review:-', 'review stays open when a reporter leaves');

-- A nickname change ends it for the new name; refusing the old one only blocks it
select pg_temp.as_user(1);
select public.set_nickname('Znew_1');
select pg_temp.as_user(5);
select is(pg_temp.seen(1), 'visible:Znew_1', 'the new nickname shows normally');
set local role postgres;
select is(private.refuse_nickname('zrep_1'), false, 'refuse an old nickname: nothing erased');
select is((select p.nickname from public.profiles p where p.user_id = pg_temp.u(1)), 'Znew_1', 'the new nickname stays');
select ok(private.is_blocked_nickname('Z.rep_1'), 'the refused name is blocked, separators ignored');

-- Refusing the nickname in use
set local role authenticated;
select public.report_nickname(pg_temp.ref(6), 'Zrep_6');
set local role postgres;
update public.profiles set nickname_changes_left = 0 where user_id = pg_temp.u(6);
select is(private.refuse_nickname('Zrep_6'), true, 'refuse: nickname erased');
set local role authenticated;
select pg_temp.as_user(6);
select is(public.get_ranking('daily') -> 'me', jsonb_build_object('position', null, 'nickname', null, 'totalPoints', 94,
          'nicknameRemoved', true), 'me: nicknameRemoved, points kept');
select throws_ok($$ select public.set_nickname('zrep6') $$, 'JF014', null, 'the refused name cannot come back');
select is(public.set_nickname('Znew_6') ->> 'nicknameChangesLeft', '0', 'the next choice is free');
select is(public.get_ranking('daily') #>> '{me,nicknameRemoved}', 'false', 'nicknameRemoved ends with the new nickname');

-- Approving: reports no longer open a review
set local role postgres;
select throws_ok($$ select private.approve_nickname('nobody_1') $$, 'P0002', null, 'approve: unknown nickname');
select throws_ok($$ select private.refuse_nickname('nobody_1') $$, 'P0002', null, 'refuse: unknown nickname');
select throws_ok($$ select private.approve_nickname('Zrep_6') $$, 'P0002', null, 'approve: a refused nickname stays refused');
insert into private.reported_nicknames (user_id, nickname, shown_as, state)
values (pg_temp.u(5), 'zrep_5', 'Zrep_5', 'review');
select lives_ok($$ select private.approve_nickname('ZREP_5') $$, 'approve: ok');
set local role authenticated;
select pg_temp.as_user(1);
select public.report_nickname(pg_temp.ref(5), 'Zrep_5');
select pg_temp.as_user(2);
select public.report_nickname(pg_temp.ref(5), 'Zrep_5');
select pg_temp.as_user(3);
select public.report_nickname(pg_temp.ref(5), 'Zrep_5');
select pg_temp.as_user(6);
select is((select r ->> 'status' from jsonb_array_elements(public.get_ranking('daily') -> 'rows') r
           where r ->> 'ref' = pg_temp.ref(5)::text), 'visible', 'approved: 3 new reports open no review');

-- Limits (S-011): 3 new reports per account and BRT day, 7 per week (Monday 00:00 BRT, as in the weekly ranking).
-- "Today" is fixed on the Wednesday of last week for this transaction, so the result does not depend on the weekday of
-- the run (on a Monday the daily limit always comes first). A report made here has created_at = now(): it counts as today.
set local role postgres;
create temp table wed as select date_trunc('week', (now() at time zone 'America/Sao_Paulo'))::date - 5 as day;
grant select on wed to public;
do $do$ begin
  execute format('create or replace function private.brt_today() returns date language sql stable set search_path = '''' as $f$ select %L::date $f$',
                 (select day from wed));
end $do$;
select is(extract(isodow from private.brt_today())::int, 3, 'limits: today is a Wednesday in this test');
insert into auth.users (id, aud, role, email, is_anonymous)
select ('f1700000-0000-0000-0001-0000000000' || n)::uuid, 'authenticated', 'authenticated', 'lim' || n || '@example.com', false
from generate_series(10, 16) n;
insert into private.reported_nicknames (user_id, nickname, shown_as)
select ('f1700000-0000-0000-0001-0000000000' || n)::uuid, 'lim_' || n, 'lim_' || n from generate_series(10, 16) n;
-- replaces every report of p6: p_today reports today, p_week earlier this week (from Monday 00:00), p_old last week
create function pg_temp.used(p_today int, p_week int, p_old int) returns void language sql as $$
  delete from private.nickname_reports where reporter_id = pg_temp.u(6);
  delete from private.hidden_players where user_id = pg_temp.u(6);
  insert into private.nickname_reports (user_id, nickname, reporter_id, created_at)
  select ('f1700000-0000-0000-0001-0000000000' || (9 + n))::uuid, 'lim_' || (9 + n), pg_temp.u(6),
         case when n <= p_today then private.brt_midnight(wed.day)
              when n = p_today + 1 and p_week > 0 then private.brt_midnight(wed.day - 2)
              when n <= p_today + p_week then private.brt_midnight(wed.day) - interval '1 second'
              else private.brt_midnight(wed.day - 2) - interval '1 second' end
  from generate_series(1, p_today + p_week + p_old) n, wed;
$$;
create function pg_temp.status_of(p_n int) returns text language sql as $$
  select r ->> 'status' from jsonb_array_elements(public.get_ranking('daily') -> 'rows') r
  where r ->> 'ref' = pg_temp.ref(p_n)::text
$$;

select pg_temp.used(2, 0, 0);
set local role authenticated;
select lives_ok($$ select public.report_nickname(pg_temp.ref(5), 'Zrep_5') $$, 'day: the 3rd report is accepted');
select throws_ok($$ select public.report_nickname(pg_temp.ref(3), 'Zrep_3') $$, 'JF024', null, 'day: the 4th is refused');
select is(pg_temp.status_of(3), 'visible', 'day: a refused report hides nothing');
select lives_ok($$ select public.report_nickname(pg_temp.ref(5), 'Zrep_5') $$, 'day: a repeat still succeeds');
select lives_ok($$ select public.hide_player(pg_temp.ref(3)) $$, 'day: hiding without reporting has no limit');
set local role postgres;
select pg_temp.used(0, 3, 0);
set local role authenticated;
select lives_ok($$ select public.report_nickname(pg_temp.ref(3), 'Zrep_3') $$, 'day: starts over at 00:00 BRT');

set local role postgres;
select pg_temp.used(0, 6, 0);
set local role authenticated;
select lives_ok($$ select public.report_nickname(pg_temp.ref(5), 'Zrep_5') $$, 'week: the 7th report is accepted');
select throws_ok($$ select public.report_nickname(pg_temp.ref(3), 'Zrep_3') $$, 'JF027', null, 'week: the 8th is refused');
select is(pg_temp.status_of(3), 'visible', 'week: a refused report hides nothing');
select lives_ok($$ select public.report_nickname(pg_temp.ref(5), 'Zrep_5') $$, 'week: a repeat still succeeds');
set local role postgres;
select pg_temp.used(3, 4, 0);
set local role authenticated;
select throws_ok($$ select public.report_nickname(pg_temp.ref(3), 'Zrep_3') $$, 'JF027', null, 'both limits reached: the weekly one answers');
set local role postgres;
select pg_temp.used(0, 0, 7);
set local role authenticated;
select lives_ok($$ select public.report_nickname(pg_temp.ref(3), 'Zrep_3') $$, 'week: starts over on Monday 00:00 BRT');

select * from finish();
rollback;
