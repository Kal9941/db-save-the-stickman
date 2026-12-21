-- F-014 minimum app version (app R6-06, D-37/D-48): game_rules.min_version_code, read by every client at start,
-- written only by the operator/db.
begin;
set local role postgres;
create extension if not exists pgtap with schema extensions;
-- On a remote project the CLI connects as cli_login_postgres (no USAGE on extensions, search_path "$user", public):
-- run as postgres with extensions in search_path, as on the local stack.
set local search_path = public, extensions;

select plan(8);

select has_column('public', 'game_rules', 'min_version_code', 'game_rules has min_version_code');
select col_type_is('public', 'game_rules', 'min_version_code', 'integer', 'min_version_code is an integer');
select col_not_null('public', 'game_rules', 'min_version_code', 'min_version_code is not null');
select is((select min_version_code from public.game_rules), 1, 'minimum app version starts at 1 (nobody blocked)');

set local role anon;
select is((select min_version_code from public.game_rules), 1, 'anon reads the minimum app version');
set local role postgres;

select set_config('request.jwt.claims',
                  json_build_object('sub', 'e1400000-0000-0000-0000-000000000001', 'role', 'authenticated')::text, true);
set local role authenticated;
select is((select min_version_code from public.game_rules), 1, 'authenticated reads the minimum app version');
select throws_ok('update public.game_rules set min_version_code = 99', '42501', null,
                 'a client cannot change the minimum app version');
set local role postgres;

select throws_ok('update public.game_rules set min_version_code = 0', '23514', null,
                 'the minimum app version is at least 1');

select * from finish();
rollback;
