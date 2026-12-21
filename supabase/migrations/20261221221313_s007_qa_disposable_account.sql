-- S-007 (suite, app T-031; operator 2026-12-21): the account-deletion scenario needs a signed-in account it can delete
-- through the app and get again on every run. The QA account listed in private.qa_disposable_accounts recreates ONE
-- fixed address with its own password. This migration leaves the list EMPTY (filled only on dev by a dev-only script),
-- so on prod the function always answers JF009. No address, password or id is a parameter; the password is never returned.
create table private.qa_disposable_accounts (
  owner_id uuid primary key references auth.users (id) on delete cascade,
  -- example.com is reserved (RFC 2606): the function can never replace a real person's account
  email text not null unique check (email ~ '^[a-z0-9._-]+@example\.com$')
);
comment on table private.qa_disposable_accounts is
  'S-007 allow-list: QA account (owner) and the one disposable address it may recreate. Filled only on dev.';
revoke all on private.qa_disposable_accounts from public, anon, authenticated;

create function public.qa_recreate_account()
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_email text;
  v_password text;
  v_old uuid;
  v_had_profile boolean;
  v_new uuid := gen_random_uuid();
begin
  if v_uid is null then
    raise exception using errcode = 'JF001', message = 'not authenticated';
  end if;
  -- The row lock serializes parallel calls of the same owner
  select d.email into v_email from private.qa_disposable_accounts d where d.owner_id = v_uid for update;
  if v_email is null then
    raise exception using errcode = 'JF009', message = 'not a test player';
  end if;
  select u.encrypted_password into v_password from auth.users u where u.id = v_uid;
  select u.id into v_old from auth.users u where u.email = v_email and not u.is_sso_user;
  if coalesce(v_password, '') = '' or v_old = v_uid then
    raise exception using errcode = 'JF021', message = 'disposable account misconfigured';
  end if;

  v_had_profile := exists (select 1 from public.profiles p where p.user_id = v_old);
  delete from auth.users u where u.id = v_old;

  -- Auth reads the token columns as non-null strings: null there breaks the password sign-in
  insert into auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
                          raw_app_meta_data, raw_user_meta_data, created_at, updated_at, is_anonymous,
                          confirmation_token, recovery_token, email_change_token_new, email_change)
  values ('00000000-0000-0000-0000-000000000000', v_new, 'authenticated', 'authenticated', v_email, v_password, now(),
          '{"provider": "email", "providers": ["email"]}', '{}', now(), now(), false, '', '', '', '');
  insert into auth.identities (provider_id, user_id, identity_data, provider, created_at, updated_at)
  values (v_new::text, v_new,
          jsonb_build_object('sub', v_new::text, 'email', v_email, 'email_verified', true), 'email', now(), now());

  return jsonb_build_object('email', v_email, 'hadUser', v_old is not null, 'hadProfile', v_had_profile);
end;
$$;

comment on function public.qa_recreate_account() is
  'QA only (S-007): recreates the caller''s disposable account; hadUser/hadProfile tell what existed before the call.';

revoke execute on function public.qa_recreate_account() from public, anon, authenticated;
grant execute on function public.qa_recreate_account() to authenticated;
