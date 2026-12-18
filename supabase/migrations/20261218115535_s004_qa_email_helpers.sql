-- S-004 QA email helpers (suite, app T-018, R5-03 email + password, D-42; operator 2026-12-18: a db helper, option A).
-- The suite cannot read an inbox. For test addresses only (private.qa_email_patterns, empty in every migration and
-- filled only by a supabase/dev script, so prod always refuses):
--   qa_last_email_code(p_email)      -> last 6-digit code Auth issued for that address, or null
--   qa_delete_email_account(p_email) -> deletes the test auth user (its profile and games cascade)
-- Auth never stores the code in clear: GoTrue keeps hex(sha224(email || code)) (prefixed 'pkce_' in the PKCE flow) in
-- auth.one_time_tokens and auth.users.*_token, so the code is recovered by matching that hash against the 1,000,000
-- possible 6-digit codes. Depends on GoTrue's token hash format: if Auth changes it, qa_email.test.sql still passes
-- (it builds the hashes itself) but the suite's T-018 scenarios fail and point here.
-- Error: JF018 not a test email.

create table private.qa_email_patterns (
  pattern text primary key check (pattern = lower(pattern) and pattern like '%@%')
);
comment on table private.qa_email_patterns is
  'S-004: LIKE patterns of QA test addresses (e.g. qa+%@domain). Empty in migrations; dev rows only from supabase/dev.';

create function private.is_qa_email(p_email text)
returns boolean
language sql
stable
set search_path = ''
as $$
  select exists (select 1 from private.qa_email_patterns qp where lower(btrim(p_email)) like qp.pattern)
$$;

create function public.qa_last_email_code(p_email text)
returns text
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_email text := lower(btrim(p_email));
  v_hash text;
  v_hashed_email text;
begin
  if p_email is null or not private.is_qa_email(p_email) then
    raise exception using errcode = 'JF018', message = 'not a test email';
  end if;

  select c.h, c.e into v_hash, v_hashed_email
  from (
    select ott.token_hash as h, ott.relates_to as e, ott.created_at as t
    from auth.one_time_tokens ott where lower(ott.relates_to) = v_email
    union all
    select u.confirmation_token, u.email, u.confirmation_sent_at
    from auth.users u where lower(u.email) = v_email and coalesce(u.confirmation_token, '') <> ''
    union all
    select u.recovery_token, u.email, u.recovery_sent_at
    from auth.users u where lower(u.email) = v_email and coalesce(u.recovery_token, '') <> ''
    union all
    select u.email_change_token_new, u.email_change, u.email_change_sent_at
    from auth.users u where lower(u.email_change) = v_email and coalesce(u.email_change_token_new, '') <> ''
  ) c
  order by c.t desc nulls last
  limit 1;

  if v_hash is null then
    return null;
  end if;
  v_hash := regexp_replace(v_hash, '^pkce_', '');

  return (
    select g.code
    from (select to_char(n, 'FM000000') as code from generate_series(0, 999999) as n) g
    where encode(pg_catalog.sha224(convert_to(v_hashed_email || g.code, 'UTF8')), 'hex') = v_hash
    limit 1
  );
end;
$$;

create function public.qa_delete_email_account(p_email text)
returns boolean
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_deleted integer;
begin
  if p_email is null or not private.is_qa_email(p_email) then
    raise exception using errcode = 'JF018', message = 'not a test email';
  end if;
  delete from auth.users u where lower(u.email) = lower(btrim(p_email));
  get diagnostics v_deleted = row_count;
  return v_deleted > 0;
end;
$$;

revoke execute on function private.is_qa_email(text) from public, anon, authenticated;
revoke execute on function public.qa_last_email_code(text), public.qa_delete_email_account(text) from public;
grant execute on function public.qa_last_email_code(text), public.qa_delete_email_account(text) to anon, authenticated;
