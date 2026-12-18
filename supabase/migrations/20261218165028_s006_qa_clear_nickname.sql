-- S-006 (suite, app T-020 (3)): the first-choice nickname dialog needs a signed-in account without a nickname.
-- QA accounts only (private.test_players, empty on prod); the suite sets a name again through set_nickname (free).
create function public.qa_clear_nickname()
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception using errcode = 'JF001', message = 'not authenticated';
  end if;
  if not exists (select 1 from private.test_players tp where tp.user_id = v_uid) then
    raise exception using errcode = 'JF009', message = 'not a test player';
  end if;
  update public.profiles p set nickname = null where p.user_id = v_uid;
end;
$$;

revoke execute on function public.qa_clear_nickname() from public, anon, authenticated;
grant execute on function public.qa_clear_nickname() to authenticated;
