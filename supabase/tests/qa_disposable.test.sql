-- S-007 disposable signed-in account (suite, app T-031): only the QA account listed in private.qa_disposable_accounts
-- recreates one fixed address with its own password; the answer tells whether the previous account still existed.
begin;
set local role postgres;
create extension if not exists pgtap with schema extensions;
-- On a remote project the CLI connects as cli_login_postgres (no USAGE on extensions, search_path "$user", public):
-- run as postgres with extensions in search_path, as on the local stack.
set local search_path = public, extensions;

select plan(24);

select is_definer('public', 'qa_recreate_account', array[]::text[], 'qa_recreate_account() is security definer');
select ok(not has_function_privilege('anon', 'public.qa_recreate_account()', 'execute'),
          'anon cannot execute qa_recreate_account');
select ok(has_function_privilege('authenticated', 'public.qa_recreate_account()', 'execute'),
          'authenticated can execute qa_recreate_account');
select ok(not has_table_privilege('anon', 'private.qa_disposable_accounts', 'select, insert, update, delete')
      and not has_table_privilege('authenticated', 'private.qa_disposable_accounts', 'select, insert, update, delete'),
          'clients have no access to the allow-list');

-- Fixtures: QA owner, an unlisted player, a listed account without a password
insert into auth.users (id, aud, role, email, encrypted_password, is_anonymous) values
  ('57000000-0000-0000-0000-00000000000a', 'authenticated', 'authenticated', 's007-owner@example.com', 'hash-owner', false),
  ('57000000-0000-0000-0000-00000000000b', 'authenticated', 'authenticated', 's007-other@example.com', 'hash-other', false),
  ('57000000-0000-0000-0000-00000000000c', 'authenticated', 'authenticated', null, null, true);
insert into private.qa_disposable_accounts (owner_id, email) values
  ('57000000-0000-0000-0000-00000000000a', 's007-disposable@example.com'),
  ('57000000-0000-0000-0000-00000000000c', 's007-nopass@example.com');
select throws_ok($$insert into private.qa_disposable_accounts (owner_id, email)
  values ('57000000-0000-0000-0000-00000000000b', 'someone@example.org')$$, '23514', null,
  'only example.com addresses are accepted: never a real person''s account');

create temporary table st (k text primary key, v jsonb);
grant all on st to authenticated;
create function pg_temp.as_user(p_uid text) returns void language sql as $$
  select set_config('request.jwt.claims', json_build_object('sub', p_uid, 'role', 'authenticated')::text, true)
$$;
create function pg_temp.disposable() returns uuid language sql as $$
  select id from auth.users where email = 's007-disposable@example.com'
$$;

-- Denied paths
select set_config('request.jwt.claims', json_build_object('role', 'authenticated')::text, true);
set local role authenticated;
select throws_ok('select public.qa_recreate_account()', 'JF001', null, 'no user id in the session: JF001');
set local role postgres;
select pg_temp.as_user('57000000-0000-0000-0000-00000000000b');
set local role authenticated;
select throws_ok('select public.qa_recreate_account()', 'JF009', null, 'an unlisted player is refused: JF009');
set local role postgres;
select pg_temp.as_user('57000000-0000-0000-0000-00000000000c');
set local role authenticated;
select throws_ok('select public.qa_recreate_account()', 'JF021', null, 'an owner without a password is refused: JF021');
set local role postgres;
select is((select count(*)::integer from auth.users where email in ('s007-disposable@example.com', 's007-nopass@example.com')),
          0, 'the refused calls created nothing');

-- First creation
select pg_temp.as_user('57000000-0000-0000-0000-00000000000a');
set local role authenticated;
insert into st select 'first', public.qa_recreate_account();
set local role postgres;
select is((select v from st where k = 'first'),
          '{"email": "s007-disposable@example.com", "hadUser": false, "hadProfile": false}'::jsonb,
          'first call: created, nothing existed before');
select ok((select not is_anonymous and email_confirmed_at is not null and aud = 'authenticated' and role = 'authenticated'
           from auth.users where id = pg_temp.disposable()), 'the account is signed-in (non-anonymous) and confirmed');
select is((select encrypted_password::text from auth.users where id = pg_temp.disposable()), 'hash-owner',
          'it has the owner''s password');
select is((select count(*)::integer from auth.identities where user_id = pg_temp.disposable() and provider = 'email'), 1,
          'it has one email identity');
select is((select total_points from public.profiles where user_id = pg_temp.disposable()), 0,
          'it has a fresh profile');
insert into st select 'id1', to_jsonb(pg_temp.disposable());

-- The disposable account deletes itself through the app's RPC, and has no QA power
select pg_temp.as_user((select v #>> '{}' from st where k = 'id1'));
set local role authenticated;
select throws_ok('select public.qa_recreate_account()', 'JF009', null, 'the disposable account cannot recreate itself');
select is(public.delete_my_account(), true, 'the disposable account deletes itself');
set local role postgres;
select is((select count(*)::integer from public.profiles where user_id = (select (v #>> '{}')::uuid from st where k = 'id1')),
          0, 'no profile row is left');

-- After the deletion: the answer proves it, and the account is back
select pg_temp.as_user('57000000-0000-0000-0000-00000000000a');
set local role authenticated;
insert into st select 'second', public.qa_recreate_account();
insert into st select 'third', public.qa_recreate_account();
set local role postgres;
select is((select v - 'email' from st where k = 'second'), '{"hadUser": false, "hadProfile": false}'::jsonb,
          'after delete_my_account: neither the user nor the profile existed');
select is((select v - 'email' from st where k = 'third'), '{"hadUser": true, "hadProfile": true}'::jsonb,
          'without a deletion: both still existed');
select is((select count(*)::integer from auth.users where email = 's007-disposable@example.com'), 1,
          'recreating replaces: one account for the address');
select isnt(pg_temp.disposable(), (select (v #>> '{}')::uuid from st where k = 'id1'), 'it is a new user each time');

-- Nobody else is touched
select is((select count(*)::integer from auth.users where id::text like '57000000-0000-0000-0000-00000000000_'), 3,
          'the owner and the other players are untouched');
select is((select count(*)::integer from public.profiles where user_id::text like '57000000-0000-0000-0000-00000000000_'), 3,
          'their profiles are untouched');

-- An allow-list row pointing at the owner's own address never deletes the owner
update private.qa_disposable_accounts set email = 's007-owner@example.com'
 where owner_id = '57000000-0000-0000-0000-00000000000a';
set local role authenticated;
select throws_ok('select public.qa_recreate_account()', 'JF021', null, 'the owner''s own address is refused: JF021');
set local role postgres;

select * from finish();
rollback;
