-- F-006 word of the day (D-20; spec 2026-12-13-r2-db-design.md §5.1-§5.3): one medium word per BRT date, one daily
-- game per player and day, parallel to the normal game, x2 at finish, lazy expiry at the day turn (JF011).
begin;
set local role postgres;
create extension if not exists pgtap with schema extensions;
-- On a remote project the CLI connects as cli_login_postgres (no USAGE on extensions, search_path "$user", public):
-- run as postgres with extensions in search_path, as on the local stack.
set local search_path = public, extensions;

select plan(29);

-- Schema
select has_column('public', 'games', 'kind', 'games.kind exists');
select has_table('public', 'daily_words', 'public.daily_words exists');
select ok(not has_table_privilege('authenticated', 'public.daily_words', 'select'), 'daily_closed: clients cannot read daily_words');

-- Fixtures: two medium words (the daily one is drawn among them), one easy, one hard
update public.game_rules set min_action_interval_ms = 0, min_scored_game_ms = 0;
update public.words set active = false;
insert into public.categories (name) values ('Teste diária');
insert into public.words (word, category_id, difficulty, hints)
select w, (select id from public.categories where name = 'Teste diária'), d, array['d1', 'd2', 'd3']
from (values ('AÇAÍ', 'easy'), ('PÉ-DE-MOLEQUE', 'medium'), ('CAJU', 'medium'), ('BACABA', 'hard')) as t (w, d);

-- A, B: Google with nickname · C: Google without nickname · G: guest · Q: Google QA player
insert into auth.users (id, aud, role, email, is_anonymous) values
  ('a0000000-0000-0000-0000-000000000001', 'authenticated', 'authenticated', 'a@example.com', false),
  ('b0000000-0000-0000-0000-000000000002', 'authenticated', 'authenticated', 'b@example.com', false),
  ('c0000000-0000-0000-0000-000000000003', 'authenticated', 'authenticated', 'c@example.com', false),
  ('d0000000-0000-0000-0000-000000000004', 'authenticated', 'authenticated', null, true),
  ('e0000000-0000-0000-0000-000000000005', 'authenticated', 'authenticated', 'qa@example.com', false);
update public.profiles set nickname = 'ana' where user_id = 'a0000000-0000-0000-0000-000000000001';
update public.profiles set nickname = 'bia' where user_id = 'b0000000-0000-0000-0000-000000000002';
insert into private.test_players (user_id, words) values ('e0000000-0000-0000-0000-000000000005', array['AÇAÍ']);

create temp table st (k text primary key, v jsonb);
grant all on st to authenticated;

create function pg_temp.as_user(p_user uuid) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p_user, 'role', 'authenticated')::text, true)
$$;
create function pg_temp.gid(p_key text) returns bigint language sql as $$
  select (v ->> 'gameId')::bigint from st where k = p_key
$$;
-- Guesses the given letters on game p_key until it ends
create function pg_temp.play(p_key text, p_letters text[]) returns jsonb language plpgsql as $$
declare
  v_letter text;
  v_state jsonb;
begin
  foreach v_letter in array p_letters loop
    v_state := public.guess_letter(pg_temp.gid(p_key), v_letter);
    exit when v_state ->> 'status' <> 'in_progress';
  end loop;
  return v_state;
end;
$$;
-- Letters absent from every fixture word
insert into st values ('miss', '["F", "G", "H", "K", "N", "R", "S", "T", "V", "W", "X", "Y", "Z"]');
create function pg_temp.miss() returns text[] language sql as $$
  select array(select jsonb_array_elements_text(v) from st where k = 'miss')
$$;

-- Guests are locked out
select pg_temp.as_user('d0000000-0000-0000-0000-000000000004');
set local role authenticated;
select throws_ok($$ select public.start_daily() $$, 'JF015', null, 'daily_anon: a guest cannot start the daily game');
select throws_ok($$ select public.daily_status() $$, 'JF015', null, 'daily_anon: a guest cannot read the daily status');

-- A: open normal game first, then the daily one in parallel
select pg_temp.as_user('a0000000-0000-0000-0000-000000000001');
insert into st select 'an', public.start_or_resume_game();
select is(public.daily_status() ->> 'state', 'available', 'daily_status_states: available before starting');
insert into st select 'ad', public.start_daily();
select is((select v ->> 'kind' from st where k = 'ad'), 'daily', 'start_daily returns kind daily');
select is((select v ->> 'difficulty' from st where k = 'ad'), 'medium', 'the daily word is medium');
select is(public.start_or_resume_game() ->> 'gameId', (select v ->> 'gameId' from st where k = 'an'),
          'daily_parallel: start_or_resume_game resumes the normal game, never the daily one');
select is(public.start_daily() ->> 'gameId', (select v ->> 'gameId' from st where k = 'ad'),
          'daily_resume: a second start_daily resumes the same game');
select is((public.daily_status() ->> 'errorsLeft')::int, (select v ->> 'maxErrors' from st where k = 'ad')::int,
          'daily_status_states: in_progress carries errorsLeft');

set local role postgres;
select is((select count(*)::int from public.games where user_id = 'a0000000-0000-0000-0000-000000000001' and status = 'in_progress'),
          2, 'daily_parallel: one open normal and one open daily game at the same time');
insert into st select 'daily_word', to_jsonb(dw.word_id) from public.daily_words dw where dw.day = private.brt_today() and dw.language = 'pt';
-- On dev, real players may have won today's daily game already: A (no error, no hint) ranks after the ones who also
-- won with no error and no hint (earlier finish), ahead of the others
insert into st select 'pos_base', to_jsonb(count(*)) from public.games g join public.profiles p on p.user_id = g.user_id
where g.kind = 'daily' and g.daily_date = private.brt_today() and g.status = 'won' and p.nickname is not null
  and g.wrong_count = 0 and g.hints_used = 0;
insert into st select 'win', to_jsonb(array(
  select distinct ch from public.words w, unnest(string_to_array(regexp_replace(w.normalized, '[ -]', '', 'g'), null)) ch
  where w.id = (select (v #>> '{}')::bigint from st where k = 'daily_word')));
insert into st
select 'expected', to_jsonb((greatest(dp.base_points + least(gr.error_bonus * gr.max_errors, gr.max_error_bonus), gr.min_solved_points)
                             * gr.daily_multiplier))
from public.difficulty_points dp cross join public.game_rules gr where dp.difficulty = 'medium';
create function pg_temp.win() returns text[] language sql as $$
  select array(select jsonb_array_elements_text(v) from st where k = 'win')
$$;

-- A wins the daily game with no error and no hint
select pg_temp.as_user('a0000000-0000-0000-0000-000000000001');
set local role authenticated;
insert into st select 'ad_end', pg_temp.play('ad', pg_temp.win());
select is((select (v #>> '{breakdown,total}')::int from st where k = 'ad_end'), (select (v #>> '{}')::int from st where k = 'expected'),
          'daily_x2: the daily total is the normal total times game_rules.daily_multiplier');
select is((select (v #>> '{breakdown,dailyMultiplier}')::int from st where k = 'ad_end'), 2, 'daily_x2: breakdown carries dailyMultiplier');
select is((select p.has_open_game from public.profiles p), true, 'finishing the daily game keeps has_open_game for the open normal game');
select is((select array[p.total_points, p.words_solved] from public.profiles p),
          array[(select (v #>> '{}')::int from st where k = 'expected'), 1], 'daily points and words solved count on the profile');
insert into st select 'a_status', public.daily_status();
select is((select array[v ->> 'state', v ->> 'position', (v ->> 'word' is not null)::text] from st where k = 'a_status'),
          array['done', ((select (v #>> '{}')::int from st where k = 'pos_base') + 1)::text, 'true'],
          'daily_status_states: done with position and word');
select is((select array[r ->> 'gameId', r ->> 'status'] from public.start_daily() as r),
          array[(select v ->> 'gameId' from st where k = 'ad'), 'won'], 'daily_resume: after finishing, start_daily returns the finished game');

-- C (no nickname) wins too: no position
select pg_temp.as_user('c0000000-0000-0000-0000-000000000003');
insert into st select 'cd', public.start_daily();
select pg_temp.play('cd', pg_temp.win());
select ok(public.daily_status() ->> 'position' is null, 'daily_status_states: no position without a nickname');

-- B: the daily word never comes up in normal games
select pg_temp.as_user('b0000000-0000-0000-0000-000000000002');
insert into st select 'bd', public.start_daily();
do $$
begin
  for i in 1..20 loop
    delete from st where k = 'bn';
    insert into st select 'bn', public.start_or_resume_game();
    perform pg_temp.play('bn', pg_temp.miss());
  end loop;
end;
$$;
set local role postgres;
select is((select count(*)::int from public.games g
           where g.user_id = 'b0000000-0000-0000-0000-000000000002' and g.kind = 'normal'
             and g.word_id = (select (v #>> '{}')::bigint from st where k = 'daily_word')),
          0, 'daily_excluded: a word used as daily word is never drawn for a normal game');

-- Day turn: B's open daily game belongs to yesterday
update public.games set daily_date = private.brt_today() - 1 where id = pg_temp.gid('bd');
select pg_temp.as_user('b0000000-0000-0000-0000-000000000002');
set local role authenticated;
select throws_ok($$ select public.guess_letter(pg_temp.gid('bd'), 'F') $$, 'JF011', null, 'daily_rollover: a move on yesterday''s game is rejected');
select throws_ok($$ select public.use_hint(pg_temp.gid('bd')) $$, 'JF011', null, 'daily_rollover: a hint on yesterday''s game is rejected');
select is(public.daily_status() ->> 'state', 'available', 'daily_rollover: today is available again');
set local role postgres;
select is((select array[g.status, g.points::text] from public.games g where g.id = pg_temp.gid('bd')),
          array['lost', '0'], 'daily_rollover: the stale game is stored as lost with 0 points');
select pg_temp.as_user('b0000000-0000-0000-0000-000000000002');
set local role authenticated;
select isnt(public.start_daily() ->> 'gameId', (select v ->> 'gameId' from st where k = 'bd'), 'daily_rollover: today''s game is a new one');

-- get_game on a stale daily game returns it finished as lost
select pg_temp.as_user('e0000000-0000-0000-0000-000000000005');
insert into st select 'qd', public.start_daily();
set local role postgres;
update public.games set daily_date = private.brt_today() - 1 where id = pg_temp.gid('qd');
set local role authenticated;
select is(public.get_game(pg_temp.gid('qd')) ->> 'status', 'lost', 'get_game finishes a stale daily game as lost');

-- QA reset also clears the daily attempt
insert into st select 'qd2', public.start_daily();
select public.qa_reset_player(0);
select is(public.start_daily() ->> 'resumed', 'false', 'qa_reset: the QA player can play today''s daily game again');

-- Pool exhausted: no medium word left for a day without a daily word
set local role postgres;
delete from public.daily_words;
update public.words set active = false where difficulty = 'medium';
delete from public.games where user_id = 'c0000000-0000-0000-0000-000000000003' and kind = 'daily';
select pg_temp.as_user('c0000000-0000-0000-0000-000000000003');
set local role authenticated;
select is(public.daily_status() ->> 'state', 'unavailable', 'daily_unavailable: no word left shows unavailable, not available');
select throws_ok($$ select public.start_daily() $$, 'JF008', null, 'daily_unavailable: start_daily answers JF008');

select * from finish();
rollback;
