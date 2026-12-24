-- S-009 / S-010 / S-011 QA nickname reports (suite, app T-039): QA accounts (private.test_players) seed a target player that can be
-- reported, put under review or stand beside an own refused nickname, as many times as needed on the same day.
-- repeatable read: on dev the suite creates guests all the time; the before/after comparison must not see them.
begin transaction isolation level repeatable read;
set local role postgres;
create extension if not exists pgtap with schema extensions;
-- On a remote project the CLI connects as cli_login_postgres (no USAGE on extensions, search_path "$user", public):
-- run as postgres with extensions in search_path, as on the local stack.
set local search_path = public, extensions;

select plan(47);

delete from public.games;
delete from auth.users where email like 'qa-report-%@example.com';
update public.profiles set nickname = null;
insert into public.categories (name) values ('Teste QA denuncia');
insert into public.words (word, category_id, difficulty, hints)
select w, (select id from public.categories where name = 'Teste QA denuncia'), 'medium', array['d1', 'd2', 'd3']
from unnest(array['PALAVRAQADENUNCIA', 'PALAVRAFORADALISTA']) w; -- the second one is for the seeded games (CI has no word pool)
insert into auth.users (id, aud, role, email, is_anonymous) values
  ('a9000000-0000-0000-0000-000000000001', 'authenticated', 'authenticated', 'rep-player@example.com', false),
  ('e9000000-0000-0000-0000-000000000001', 'authenticated', 'authenticated', 'qa-reports@example.com', false);
update public.profiles set nickname = 'zz_real', total_points = 30 where user_id = 'a9000000-0000-0000-0000-000000000001';
update public.profiles set total_points = 70, nickname_changes_left = 0 where user_id = 'e9000000-0000-0000-0000-000000000001';
insert into public.games (user_id, word_id, status, points, started_at, finished_at)
select 'a9000000-0000-0000-0000-000000000001', id, 'won', 30, now(), now() from public.words where word = 'PALAVRAQADENUNCIA';
insert into private.test_players (user_id, words) values ('e9000000-0000-0000-0000-000000000001', array['PALAVRAQADENUNCIA']);

-- Everything of players outside the seed: accounts, profiles, games, hides, reports
create function pg_temp.others() returns text language sql as $$
  with o as (select u.id from auth.users u
             where u.id <> 'e9000000-0000-0000-0000-000000000001' and coalesce(u.email, '') not like 'qa-report-%@example.com')
  select md5(concat_ws('#',
    (select string_agg(p::text, '|' order by p.user_id) from public.profiles p join o on o.id = p.user_id),
    (select string_agg(g::text, '|' order by g.id) from public.games g join o on o.id = g.user_id),
    (select string_agg(h::text, '|' order by h.user_id, h.hidden_user_id) from private.hidden_players h join o on o.id = h.user_id),
    (select string_agg(r::text, '|' order by r.user_id, r.nickname) from private.reported_nicknames r join o on o.id = r.user_id),
    (select count(*) from private.blocked_nicknames)))
$$;
create temp table st (k text primary key, v jsonb);
grant all on st to authenticated;
insert into st select 'others', to_jsonb(pg_temp.others());
create function pg_temp.as_user(p_user uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, true)
$$;
-- "status:nickname" of the target of the last seed, and the own row, in a ranking
create function pg_temp.target(p_kind text default 'daily') returns text language sql as $$
  select (r ->> 'status') || ':' || coalesce(r ->> 'nickname', '-')
  from jsonb_array_elements(public.get_ranking(p_kind) -> 'rows') r, st
  where st.k = 'seed' and r ->> 'ref' = st.v #>> '{target,ref}'
$$;
create function pg_temp.seed(p_state text) returns void language sql as $$
  insert into st values ('seed', public.qa_seed_reports(p_state)) on conflict (k) do update set v = excluded.v
$$;

set local role authenticated;

-- Denied paths
select set_config('request.jwt.claims', '', true);
select throws_ok($$ select public.qa_seed_reports() $$, 'JF001', null, 'no session gives JF001');
select pg_temp.as_user('a9000000-0000-0000-0000-000000000001');
select throws_ok($$ select public.qa_seed_reports('review') $$, 'JF009', null, 'unlisted players are refused');
select pg_temp.as_user('e9000000-0000-0000-0000-000000000001');
select throws_ok($$ select public.qa_seed_reports('other') $$, 'JF025', null, 'unknown state');
select throws_ok($$ select public.qa_seed_reports(null) $$, 'JF025', null, 'null state');

-- Visible target, own row ranked
select pg_temp.seed('visible');
select is((select v #>> '{target,nickname}' from st where k = 'seed'), 'qa_alvo_denuncia', 'returns the target nickname');
select is(pg_temp.target('daily'), 'visible:qa_alvo_denuncia', 'daily: target visible');
select is(pg_temp.target('weekly'), 'visible:qa_alvo_denuncia', 'weekly: target visible');
select is(pg_temp.target('monthly'), 'visible:qa_alvo_denuncia', 'monthly: target visible');
select is((select v #>> '{me,nickname}' from st where k = 'seed'), public.get_ranking('daily') #>> '{me,nickname}',
          'returns the own nickname, given when there was none');
select ok((public.get_ranking('daily') #>> '{me,totalPoints}')::int > 0
          and (public.get_ranking('daily') #>> '{me,position}') is not null, 'the QA account is ranked today');
select is((select p.total_points from public.profiles p), 70, 'the QA profile points do not change');

-- Report, then seed again
select public.report_nickname((select (v #>> '{target,ref}')::uuid from st where k = 'seed'), 'qa_alvo_denuncia');
select is(pg_temp.target(), 'hidden:-', 'reported: hidden for the QA account');
select pg_temp.seed('visible');
select is(pg_temp.target(), 'visible:qa_alvo_denuncia', 'seeding again: visible');
set local role postgres;
select is((select count(*)::int from private.nickname_review_list where nickname like 'qa_%'), 0, 'no report left');
select is((select count(*)::int from public.games where user_id = 'e9000000-0000-0000-0000-000000000001'), 1,
          'the QA account gets one game a day, not one per call');
select ok(not exists (select 1 from public.games g join public.words w on w.id = g.word_id
                      where g.user_id = 'e9000000-0000-0000-0000-000000000001' and w.word = 'PALAVRAQADENUNCIA'),
          'the seeded game never uses a word of the QA list (its order is kept)');
set local role authenticated;

-- Under review
select pg_temp.seed('review');
select is(pg_temp.target(), 'review:-', 'review: under review for the QA account');
set local role postgres;
select is((select array[state, reporters::text] from private.nickname_review_list where nickname = 'qa_alvo_denuncia'),
          array['review', '3'], 'review: 3 different reporters');
select ok(not exists (select 1 from private.nickname_reports where reporter_id = 'e9000000-0000-0000-0000-000000000001'),
          'review: the QA account is not one of them');
select is((select count(*)::int from public.profiles p join auth.users u on u.id = p.user_id
           where u.email like 'qa-report-%@example.com' and p.nickname is not null), 1, 'the reporters are not ranked');
select ok((select bool_and(coalesce(u.encrypted_password, '') = '') from auth.users u
           where u.email like 'qa-report-%@example.com'), 'nobody can sign in as the seeded players');
set local role authenticated;

-- Refused own nickname
select pg_temp.seed('refused');
select is(pg_temp.target(), 'visible:qa_alvo_denuncia', 'refused: the target is clean again');
select ok((public.get_ranking('daily') #>> '{me,nicknameRemoved}')::boolean
          and public.get_ranking('daily') #>> '{me,nickname}' is null, 'refused: nicknameRemoved, nickname null');
select is((select p.total_points from public.profiles p), 70, 'refused: points kept');
select is(public.set_nickname('qa_novo_1') ->> 'nicknameChangesLeft', '0', 'refused: the next nickname is free');
select is(public.get_ranking('daily') #>> '{me,nicknameRemoved}', 'false', 'refused: over after the new nickname');

-- Daily limit already used (S-010)
insert into st values ('visible', public.qa_seed_reports('visible'));
select pg_temp.seed('limit');
select is((select v #- '{target,ref}' from st where k = 'seed'),
          (select v #- '{target,ref}' || '{"state": "limit"}' from st where k = 'visible'), 'limit: same answer as visible');
select is(pg_temp.target(), 'visible:qa_alvo_denuncia', 'limit: the target is visible');
select ok((public.get_ranking('daily') #>> '{me,position}') is not null, 'limit: the own row is ranked');
select throws_ok($$ select public.report_nickname((select (v #>> '{target,ref}')::uuid from st where k = 'seed'), 'qa_alvo_denuncia') $$,
                 'JF024', null, 'limit: the next report is refused');
select is(pg_temp.target(), 'visible:qa_alvo_denuncia', 'limit: the refused report hides nothing');
set local role postgres;
select is((select array[count(*), count(*) filter (where u.email = 'qa-report-1@example.com')]::int[]
           from private.nickname_reports r join auth.users u on u.id = r.user_id
           where r.reporter_id = 'e9000000-0000-0000-0000-000000000001'), array[3, 3],
          'limit: 3 reports, all of the filler account');
select is((select count(*)::int from public.profiles p join auth.users u on u.id = p.user_id
           where u.email like 'qa-report-%@example.com' and p.nickname is not null), 1, 'limit: the filler is not ranked');
set local role authenticated;
select pg_temp.seed('visible');
select lives_ok($$ select public.report_nickname((select (v #>> '{target,ref}')::uuid from st where k = 'seed'), 'qa_alvo_denuncia') $$,
                'limit: over after the next seed');
select is(pg_temp.target(), 'hidden:-', 'limit: reporting works again on the same day');

-- Weekly limit already used (S-011)
select pg_temp.seed('week_limit');
select is((select v #- '{target,ref}' from st where k = 'seed'),
          (select v #- '{target,ref}' || '{"state": "week_limit"}' from st where k = 'visible'), 'week_limit: same answer as visible');
select throws_ok($$ select public.report_nickname((select (v #>> '{target,ref}')::uuid from st where k = 'seed'), 'qa_alvo_denuncia') $$,
                 'JF027', null, 'week_limit: the next report gets the weekly error');
select is(pg_temp.target(), 'visible:qa_alvo_denuncia', 'week_limit: the refused report hides nothing');
set local role postgres;
select is((select count(*)::int from private.nickname_reports where reporter_id = 'e9000000-0000-0000-0000-000000000001'), 7,
          'week_limit: 7 reports');
set local role authenticated;
select pg_temp.seed('limit');
select throws_ok($$ select public.report_nickname((select (v #>> '{target,ref}')::uuid from st where k = 'seed'), 'qa_alvo_denuncia') $$,
                 'JF024', null, 'limit after week_limit: the daily error again');
select pg_temp.seed('visible');
select lives_ok($$ select public.report_nickname((select (v #>> '{target,ref}')::uuid from st where k = 'seed'), 'qa_alvo_denuncia') $$,
                'week_limit: over after the next seed');
select is(pg_temp.target(), 'hidden:-', 'week_limit: reporting works again in the same week');

-- Many runs on the same day
select lives_ok($$ do $x$ begin for i in 1..25 loop
  perform public.report_nickname((public.qa_seed_reports() #>> '{target,ref}')::uuid, 'qa_alvo_denuncia');
end loop; end $x$ $$, '25 seed + report runs on the same day: no JF024 or JF027');

-- Nobody else is touched
set local role postgres;
select is((select count(*)::int from auth.users where email like 'qa-report-%@example.com'), 1,
          'the reporters are removed by the next seed');
select is(to_jsonb(pg_temp.others()), (select v from st where k = 'others'), 'no other player changed, no name blocked');
update public.profiles set nickname = null where nickname = 'qa_alvo_denuncia';
update public.profiles set nickname = 'QA_alvo_denuncia' where user_id = 'a9000000-0000-0000-0000-000000000001';
set local role authenticated;
select throws_ok($$ select public.qa_seed_reports() $$, 'JF013', null, 'a real player using the target nickname is not touched');
set local role postgres;
select ok(not has_function_privilege('anon', 'public.qa_seed_reports(text)', 'execute')
          and has_function_privilege('authenticated', 'public.qa_seed_reports(text)', 'execute'), 'authenticated only');

select * from finish();
rollback;
