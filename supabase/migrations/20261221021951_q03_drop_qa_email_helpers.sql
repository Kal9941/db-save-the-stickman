-- Q-03 (2026-12-20, app B-014/D-56): email + password login is hidden in the app and no app or suite scenario reads
-- Auth email codes any more, so the S-004 QA email helpers, their gate and their allow-list are removed. The QA account
-- still signs in with email + password (D-36), which needs no helper. Errcode JF018 is retired.
drop function public.qa_last_email_code(text);
drop function public.qa_delete_email_account(text);
drop function private.require_test_player();
drop function private.is_qa_email(text);
drop table private.qa_email_patterns;
