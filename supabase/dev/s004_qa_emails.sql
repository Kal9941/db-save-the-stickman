-- S-004 (suite, app T-018): QA test addresses on dev only. Run on dev, never on prod (prod keeps the allow-list empty,
-- so qa_last_email_code / qa_delete_email_account refuse every address there).
-- The committed pattern is a placeholder: the suite's real test domain (one the custom SMTP accepts, e.g. the
-- operator's own domain with plus addressing) goes in a git-ignored copy, supabase/dev/s004_qa_emails.local.sql.
insert into private.qa_email_patterns (pattern) values ('qa+%@example.com')
on conflict (pattern) do nothing;
