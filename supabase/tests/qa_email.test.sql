-- S-004 QA email helpers removed (2026-12-20, db Q-03, app B-014/D-56): email + password login is hidden in the app and
-- no app or suite scenario reads Auth email codes any more, so the helpers and their allow-list are gone.
begin;
set local role postgres;
create extension if not exists pgtap with schema extensions;
-- On a remote project the CLI connects as cli_login_postgres (no USAGE on extensions, search_path "$user", public):
-- run as postgres with extensions in search_path, as on the local stack.
set local search_path = public, extensions;

select plan(5);

select hasnt_function('public', 'qa_last_email_code', array['text'], 'qa_last_email_code is gone');
select hasnt_function('public', 'qa_delete_email_account', array['text'], 'qa_delete_email_account is gone');
select hasnt_function('private', 'is_qa_email', array['text'], 'private.is_qa_email is gone');
select hasnt_function('private', 'require_test_player', array[]::text[], 'private.require_test_player is gone');
select hasnt_table('private', 'qa_email_patterns', 'private.qa_email_patterns is gone');

select * from finish();
rollback;
