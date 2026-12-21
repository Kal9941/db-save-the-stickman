-- S-007 dev-only data. NEVER run on prod. Apply on dev with: npx supabase db query --remote --yes -f <this file>
-- Lets the QA account of S-001 (the only row of private.test_players) recreate its disposable account. Idempotent.
insert into private.qa_disposable_accounts (owner_id, email)
select tp.user_id, 'qa-disposable@example.com' from private.test_players tp
where (select count(*) from private.test_players) = 1
on conflict (owner_id) do update set email = excluded.email;
