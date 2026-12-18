-- S-004 QA email helpers (suite, app T-018, R5-03 email + password): for allow-listed test addresses only, read the
-- last 6-digit code Auth issued (recovered from its sha224 hash) and delete the test account. Every other address is
-- refused, and the allow-list is empty in migrations, so prod always refuses.
begin;
set local role postgres;
create extension if not exists pgtap with schema extensions;
-- On a remote project the CLI connects as cli_login_postgres (no USAGE on extensions, search_path "$user", public):
-- run as postgres with extensions in search_path, as on the local stack.
set local search_path = public, extensions;

select plan(15);

select has_table('private', 'qa_email_patterns', 'private.qa_email_patterns exists');
select ok(not has_function_privilege('anon', 'public.qa_last_email_code(text)', 'execute')
          and not has_function_privilege('anon', 'public.qa_delete_email_account(text)', 'execute'),
          'hardening: the helpers are not callable with the anon key alone');

-- Callers: a signed-in QA account (private.test_players) and a signed-in ordinary player
insert into auth.users (id, aud, role, email, is_anonymous) values
  ('d1000000-0000-0000-0000-0000000000a1', 'authenticated', 'authenticated', 'qa-runner@example.com', false),
  ('d1000000-0000-0000-0000-0000000000a2', 'authenticated', 'authenticated', 'player@example.com', false);
insert into private.test_players (user_id, words) values ('d1000000-0000-0000-0000-0000000000a1', array['QA']);
create function pg_temp.as_user(p_uid text) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p_uid, 'role', 'authenticated')::text, true)
$$;

-- An ordinary signed-in player is refused before the allow-list is even read
select pg_temp.as_user('d1000000-0000-0000-0000-0000000000a2');
set local role authenticated;
select throws_ok($$ select public.qa_last_email_code('qa+1@example.com') $$, 'JF009', null,
                 'hardening: an account outside private.test_players cannot read codes');
set local role postgres;

-- Empty allow-list (as in every migration, so on prod): every address is refused
select pg_temp.as_user('d1000000-0000-0000-0000-0000000000a1');
set local role authenticated;
select throws_ok($$ select public.qa_last_email_code('qa+1@example.com') $$, 'JF018', null,
                 'empty allow-list: no code is ever returned');
select throws_ok($$ select public.qa_delete_email_account('qa+1@example.com') $$, 'JF018', null,
                 'empty allow-list: no account is ever deleted');
set local role postgres;

-- Fixtures: the dev allow-list and Auth rows as GoTrue writes them (token = hex sha224(email || code), 'pkce_' prefix
-- for the PKCE flow; email change tokens hash the new address)
insert into private.qa_email_patterns (pattern) values ('qa+%@example.com');

create function pg_temp.h(p_email text, p_code text) returns text language sql as $$
  select encode(sha224(convert_to(p_email || p_code, 'UTF8')), 'hex')
$$;

insert into auth.users (id, aud, role, email, is_anonymous, confirmation_token, confirmation_sent_at) values
  ('d1000000-0000-0000-0000-000000000001', 'authenticated', 'authenticated', 'qa+1@example.com', false,
   pg_temp.h('qa+1@example.com', '123456'), now() - interval '1 minute');
insert into auth.users (id, aud, role, email, is_anonymous, recovery_token, recovery_sent_at) values
  ('d1000000-0000-0000-0000-000000000002', 'authenticated', 'authenticated', 'qa+2@example.com', false,
   'pkce_' || pg_temp.h('qa+2@example.com', '000042'), now());
insert into auth.users (id, aud, role, email, is_anonymous, email_change, email_change_token_new, email_change_sent_at)
values ('d1000000-0000-0000-0000-000000000003', 'authenticated', 'authenticated', null, true,
        'qa+3@example.com', pg_temp.h('qa+3@example.com', '987654'), now());
insert into auth.users (id, aud, role, email, is_anonymous, confirmation_token, confirmation_sent_at) values
  ('d1000000-0000-0000-0000-000000000004', 'authenticated', 'authenticated', 'qa+4@example.com', false,
   pg_temp.h('qa+4@example.com', '222222'), now() - interval '1 hour'),
  ('d1000000-0000-0000-0000-000000000005', 'authenticated', 'authenticated', 'other@example.com', false,
   pg_temp.h('other@example.com', '333333'), now());
insert into auth.one_time_tokens (id, user_id, token_type, token_hash, relates_to, created_at, updated_at) values
  ('d2000000-0000-0000-0000-000000000004', 'd1000000-0000-0000-0000-000000000004', 'recovery_token',
   pg_temp.h('qa+4@example.com', '555555'), 'qa+4@example.com', now(), now());

set local role authenticated;
select is(public.qa_last_email_code('qa+1@example.com'), '123456', 'code: signup confirmation');
select is(public.qa_last_email_code('  QA+1@Example.com '), '123456', 'code: the address is matched ignoring case and spaces');
select is(public.qa_last_email_code('qa+2@example.com'), '000042', 'code: password recovery, PKCE prefix, leading zeros');
select is(public.qa_last_email_code('qa+3@example.com'), '987654', 'code: email added to a guest (email change)');
select is(public.qa_last_email_code('qa+4@example.com'), '555555', 'code: the most recent token wins');
select is(public.qa_last_email_code('qa+9@example.com'), null, 'code: null when no code was issued');
select throws_ok($$ select public.qa_last_email_code('other@example.com') $$, 'JF018', null,
                 'code: an address outside the allow-list is refused even when it has a code');

select is(public.qa_delete_email_account('qa+1@example.com'), true, 'delete: a test account is removed');
set local role postgres;
select is((select count(*)::int from auth.users u where u.id = 'd1000000-0000-0000-0000-000000000001')
          + (select count(*)::int from public.profiles p where p.user_id = 'd1000000-0000-0000-0000-000000000001'),
          0, 'delete: the auth user and its profile are gone');
set local role authenticated;
select is(public.qa_delete_email_account('qa+9@example.com'), false, 'delete: false when there is no such account');

select * from finish();
rollback;
