-- S-008 QA ranking turns (suite, app T-034): QA accounts (private.test_players) can seed unseen closed ranking
-- periods for themselves, as many times as needed on the same day; nobody else's snapshot changes.
begin;
set local role postgres;
create extension if not exists pgtap with schema extensions;
-- On a remote project the CLI connects as cli_login_postgres (no USAGE on extensions, search_path "$user", public):
-- run as postgres with extensions in search_path, as on the local stack.
set local search_path = public, extensions;

select plan(16);

insert into auth.users (id, aud, role, email, is_anonymous) values
  ('a8000000-0000-0000-0000-000000000001', 'authenticated', 'authenticated', 'turn-player@example.com', false),
  ('e8000000-0000-0000-0000-000000000001', 'authenticated', 'authenticated', 'qa-turns@example.com', false);
insert into private.test_players (user_id, words) values ('e8000000-0000-0000-0000-000000000001', array['PITOMBA']);

-- Yesterday closed with nobody ranked; last week closed with 3 players, one of them the normal player (unseen);
-- the QA account has an older real turn it has not seen
select private.close_ranking_periods();
create temp table dd as select private.brt_today() as today, private.brt_today() - 1 as yesterday,
  private.ranking_period_start('weekly', private.brt_today()) - 7 as last_week;
grant select on dd to authenticated;
insert into private.ranking_periods (period, period_start)
select 'daily', yesterday from dd union all select 'daily', yesterday - 1 from dd union all select 'weekly', last_week from dd
on conflict do nothing;
delete from private.ranking_snapshots s using dd where s.period = 'daily' and s.period_start = dd.yesterday;
update private.ranking_periods rp set players = 0 from dd where rp.period = 'daily' and rp.period_start = dd.yesterday;
update private.ranking_periods rp set players = 3 from dd where rp.period = 'weekly' and rp.period_start = dd.last_week;
insert into private.ranking_snapshots (period, period_start, user_id, position, points)
select 'weekly', last_week, 'a8000000-0000-0000-0000-000000000001'::uuid, 2, 40 from dd
union all select 'daily', yesterday - 1, 'e8000000-0000-0000-0000-000000000001'::uuid, 4, 5 from dd;

create function pg_temp.others() returns text language sql as $$
  select md5(coalesce(string_agg(s::text, '|' order by s.period, s.period_start, s.user_id), ''))
  from private.ranking_snapshots s where s.user_id <> 'e8000000-0000-0000-0000-000000000001'
$$;
create temp table st (k text primary key, v jsonb);
grant all on st to authenticated;
insert into st select 'others', to_jsonb(pg_temp.others());
create function pg_temp.as_user(p_user uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, true)
$$;
create function pg_temp.turn(p_period text, p_start date, p_points int, p_players int) returns jsonb language sql as $$
  select jsonb_build_object('period', p_period, 'periodStart', to_char(p_start, 'YYYY-MM-DD'), 'position', 1,
                            'points', p_points, 'players', p_players)
$$;

set local role authenticated;

-- Denied paths
select set_config('request.jwt.claims', '', true);
select throws_ok($$ select public.qa_seed_turns() $$, 'JF001', null, 'qa_seed_turns: no session gives JF001');
select pg_temp.as_user('a8000000-0000-0000-0000-000000000001');
select throws_ok($$ select public.qa_seed_turns(true) $$, 'JF009', null, 'qa_seed_turns refuses unlisted players');

-- Daily alone
select pg_temp.as_user('e8000000-0000-0000-0000-000000000001');
insert into st select 'daily', public.qa_seed_turns();
select is((select v from st where k = 'daily'), (select jsonb_build_array(pg_temp.turn('daily', yesterday, 120, 1)) from dd),
          'daily alone: yesterday only (older unseen turns are cleared), players at least 1');
select is(public.ranking_unseen_turns(), (select v from st where k = 'daily'), 'the seed returns what ranking_unseen_turns lists');
select is(public.ranking_history('daily') #> '{rows,0}', (select (v -> 0) - 'period' from st where k = 'daily'),
          'ranking_history has the same daily values');

-- Seen, then again on the same day
select public.mark_turns_seen('daily', (select yesterday from dd));
select is(public.ranking_unseen_turns(), '[]'::jsonb, 'mark_turns_seen consumes the seeded turn');
select is(public.qa_seed_turns(), (select v from st where k = 'daily'), 'seeding again lists it again');

-- Daily and weekly: oldest first by the end of the period (on a Monday both end together: daily first)
insert into st select 'both', public.qa_seed_turns(true);
select is((select v from st where k = 'both'),
          (select case when extract(isodow from today) = 1
                    then jsonb_build_array(pg_temp.turn('daily', yesterday, 120, 1), pg_temp.turn('weekly', last_week, 340, 3))
                    else jsonb_build_array(pg_temp.turn('weekly', last_week, 340, 3), pg_temp.turn('daily', yesterday, 120, 1)) end
           from dd), 'daily and weekly: exactly the two, in the order of ranking_unseen_turns');
select is(public.ranking_unseen_turns(), (select v from st where k = 'both'), 'ranking_unseen_turns lists the same two');
select is(public.ranking_history('weekly') #> '{rows,0}',
          (select pg_temp.turn('weekly', last_week, 340, 3) - 'period' from dd), 'ranking_history has the same weekly values');
select public.mark_turns_seen('daily', (select yesterday from dd));
select public.mark_turns_seen('weekly', (select last_week from dd));
select is(public.ranking_unseen_turns(), '[]'::jsonb, 'both seen: nothing left');

-- After qa_reset_player, and a daily-only seed after an unseen weekly one
select public.qa_reset_player(0);
select is(public.qa_seed_turns(true), (select v from st where k = 'both'), 'repeatable after qa_reset_player');
select is(public.qa_seed_turns(false), (select v from st where k = 'daily'), 'daily alone clears an unseen weekly turn');

-- Nobody else is touched
set local role postgres;
select is(to_jsonb(pg_temp.others()), (select v from st where k = 'others'), 'no other player''s snapshot changed');
select is((select rp.players from private.ranking_periods rp, dd where rp.period = 'weekly' and rp.period_start = dd.last_week), 3,
          'the player count of a period with ranked players is kept');
select ok(not has_function_privilege('anon', 'public.qa_seed_turns(boolean)', 'execute')
          and has_function_privilege('authenticated', 'public.qa_seed_turns(boolean)', 'execute'),
          'qa_seed_turns: authenticated only');

select * from finish();
rollback;
