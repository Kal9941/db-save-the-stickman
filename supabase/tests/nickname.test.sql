-- F-005 nickname (D-23), F-004 profiles.has_open_game (spec 2026-12-13-r2-db-design.md §5.1, §5.3), F-011 change limit (D-44).
begin;
set local role postgres;
create extension if not exists pgtap with schema extensions;
-- On a remote project the CLI connects as cli_login_postgres (no USAGE on extensions, search_path "$user", public):
-- run as postgres with extensions in search_path, as on the local stack.
set local search_path = public, extensions;

select plan(43);

-- Schema
select has_column('public', 'profiles', 'nickname', 'profiles.nickname exists');
select col_is_null('public', 'profiles', 'nickname', 'profiles.nickname is nullable');
select has_column('public', 'profiles', 'has_open_game', 'profiles.has_open_game exists');
select col_default_is('public', 'profiles', 'has_open_game', 'false', 'profiles.has_open_game defaults to false');
select col_default_is('public', 'profiles', 'nickname_changes_left', '1', 'profiles.nickname_changes_left defaults to 1');

-- Fixtures: A and B are Google users, G is a guest
update public.game_rules set min_action_interval_ms = 0, min_scored_game_ms = 0;
update public.words set active = false;
insert into public.categories (name) values ('Teste apelido');
insert into public.words (word, category_id, difficulty, hints)
select w, (select id from public.categories where name = 'Teste apelido'), d, array['d1', 'd2', 'd3']
from (values ('AÇAÍ', 'easy'), ('PÉ-DE-MOLEQUE', 'medium'), ('JABUTICABA', 'hard')) as t (w, d);

insert into auth.users (id, aud, role, email, is_anonymous) values
  ('a0000000-0000-0000-0000-000000000001', 'authenticated', 'authenticated', 'a@example.com', false),
  ('b0000000-0000-0000-0000-000000000002', 'authenticated', 'authenticated', 'b@example.com', false),
  ('c0000000-0000-0000-0000-000000000003', 'authenticated', 'authenticated', null, true),
  ('d0000000-0000-0000-0000-000000000004', 'authenticated', 'authenticated', 'd@example.com', false),
  ('e0000000-0000-0000-0000-000000000005', 'authenticated', 'authenticated', 'e@example.com', false);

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
select is((select p.nickname_changes_left from public.profiles p), 1,
          'nick_first_free: the first nickname, the same one again and a case change spend nothing');
select ok(not has_column_privilege('authenticated', 'public.profiles', 'nickname', 'update'),
          'nick_no_write: clients cannot update the nickname column directly');

select pg_temp.as_user('b0000000-0000-0000-0000-000000000002');
select throws_ok($$ select public.set_nickname('Ana_1') $$, 'JF013', null, 'nick_taken: uniqueness ignores case');
select throws_ok($$ select public.set_nickname('ab') $$, 'JF012', null, 'nick_invalid: 2 characters');
select throws_ok($$ select public.set_nickname('abcdefghijklmnopq') $$, 'JF012', null, 'nick_invalid: 17 characters');
select throws_ok($$ select public.set_nickname('ana maria') $$, 'JF012', null, 'nick_invalid: inner space');
select throws_ok($$ select public.set_nickname('joão') $$, 'JF012', null, 'nick_accent: accented letters are outside the charset');
set local role postgres;
insert into st select 'term', to_jsonb((select bt.term from private.blocked_terms bt where not bt.whole_only
                                         order by bt.term limit 1));
set local role authenticated;
select throws_ok(format('select public.set_nickname(%L)', 'x' || (select v ->> 0 from st where k = 'term') || '1'),
                 'JF014', null, 'nick_blocked: a nickname containing a blocked term is refused');

-- F-010 stronger filter: leet digits, separators, repeated letters, English terms, whole-nickname short terms
select throws_ok($$ select public.set_nickname('p0rr4') $$, 'JF014', null, 'nick_leet: digits mapped to letters (p0rr4)');
select throws_ok($$ select public.set_nickname('porrrra') $$, 'JF014', null, 'nick_repeat: repeated letters (porrrra)');
select throws_ok($$ select public.set_nickname('p.o.r.r.a') $$, 'JF014', null, 'nick_dots: separators removed (p.o.r.r.a)');
select throws_ok($$ select public.set_nickname('merrrda_x') $$, 'JF014', null, 'nick_repeat: a single letter of the term repeated (merrrda)');
select throws_ok($$ select public.set_nickname('fuck_you') $$, 'JF014', null, 'nick_english: common English profanity');
select throws_ok($$ select public.set_nickname('n1gger_x') $$, 'JF014', null, 'nick_slur: slur with a digit variant');
select throws_ok($$ select public.set_nickname('fdp_99') $$, 'JF014', null, 'nick_whole: a short term as the whole nickname, digits ignored');

set local role postgres;
update public.profiles set nickname_changes_left = 100 where user_id = 'b0000000-0000-0000-0000-000000000002';
set local role authenticated;
create function pg_temp.refused(p_nicks text[]) returns text[] language plpgsql as $$
declare
  v_nick text;
  v_refused text[] := '{}';
begin
  foreach v_nick in array p_nicks loop
    begin
      perform public.set_nickname(v_nick);
    exception when others then
      v_refused := v_refused || (v_nick || ':' || sqlstate);
    end;
  end loop;
  return v_refused;
end;
$$;
select is(pg_temp.refused(array['Marcos', 'Bruna_22', 'ana.paula', 'Joao_Pedro', 'Temporada', 'Corporal', 'Computador',
                                'Dickson', 'Hancock', 'Picasso', 'Mateus_10', 'Vitoria', 'Cassio', 'Esporadico']),
          '{}'::text[], 'nick_false_hit: ordinary names and words that contain no whole term are accepted');
-- F-018 Spanish terms and more English ones
select is((select count(*)::int from unnest(pg_temp.refused(array['pendejo_1', 'C4bron', 'g1l1pollas', 'maricon', 'hijueputa',
                                'Verga_9', 'culo', 'puto', 'cocksucker', 'd1ckhead', 'twat', 'rapist', 'blowjob', 'spic_9'])) r
           where r like '%:JF014'), 14, 'nick_f018: Spanish and English terms are refused by the filter');
select is(pg_temp.refused(array['Vergara', 'Calculo', 'Ridiculo', 'Computo', 'Pijama', 'Maricarmen', 'Therapist', 'Saltwater',
                                'Raccoon', 'Spicy', 'Grape', 'Canal', 'OpenIsland', 'Kike', 'kkkkk', 'Concha', 'Zorrilla', 'Prickly']),
          '{}'::text[], 'nick_f018_false_hit: names and words that only contain a short term are accepted');

set local role postgres;
select throws_ok($$ insert into private.blocked_terms (term) values ('abc') $$, '23514', null,
                 'terms_short: a term shorter than 4 letters needs whole_only');
select ok(not has_function_privilege('authenticated', 'private.is_blocked_nickname(text)', 'execute'),
          'terms_private: clients cannot call the filter helper');
set local role authenticated;

select pg_temp.as_user('c0000000-0000-0000-0000-000000000003');
select throws_ok($$ select public.set_nickname('convidado') $$, 'JF015', null, 'nick_anon: guests cannot set a nickname');

-- F-011 change limit: the first nickname is free, then one free change, then credits only
select pg_temp.as_user('d0000000-0000-0000-0000-000000000004');
select is(public.set_nickname('dani_1') ->> 'nicknameChangesLeft', '1', 'nick_limit_first: the first nickname keeps the free change');
select is(public.set_nickname('dani_2') ->> 'nicknameChangesLeft', '0', 'nick_limit_spend: a change spends the free change');
select throws_ok($$ select public.set_nickname('dani_3') $$, 'JF019', null, 'nick_limit_none: no change left refuses');
select is((select p.nickname from public.profiles p), 'dani_2', 'nick_limit_none: the nickname stays unchanged');
select is(public.set_nickname('dani_2') ->> 'nicknameChangesLeft', '0', 'nick_limit_same: the same nickname at 0 is accepted');
select is(array(select k from jsonb_object_keys(public.set_nickname('dani_2')) k order by k collate "C"),
          array['level', 'monthPoints', 'nickname', 'nicknameChangesLeft', 'totalPoints', 'wordsSolved'], 'set_nickname reply keys');
set local role postgres;
select is(private.credit_nickname_change('d0000000-0000-0000-0000-000000000004'), 1, 'nick_credit: a credit adds one change');
select ok(not has_function_privilege('authenticated', 'private.credit_nickname_change(uuid)', 'execute'),
          'nick_credit_private: clients cannot credit changes');
set local role authenticated;
select is(public.set_nickname('dani_3') ->> 'nickname', 'dani_3', 'nick_credit: the credited change works');

select pg_temp.as_user('e0000000-0000-0000-0000-000000000005');
select public.set_nickname('eva_1');
select throws_ok($$ select public.set_nickname('dani_3') $$, 'JF013', null, 'nick_limit_taken: a taken name is refused');
select is((select p.nickname_changes_left from public.profiles p), 1, 'nick_limit_taken: a refused name spends nothing');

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
