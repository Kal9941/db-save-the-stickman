-- F-015 / R2-05 account deletion (app R6-03, D-50, Play account-deletion policy): the signed-in caller (guest or
-- linked) deletes everything of its own at once. Every user row cascades from auth.users: auth identities, sessions
-- and refresh tokens (Auth schema), public.profiles -> public.games, private.ranking_snapshots, private.test_players.
create or replace function public.delete_my_account()
returns boolean
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_deleted integer;
begin
  if v_uid is null then
    raise exception using errcode = 'JF001', message = 'not authenticated';
  end if;
  delete from auth.users u where u.id = v_uid;
  get diagnostics v_deleted = row_count;
  return v_deleted > 0;
end;
$$;

comment on function public.delete_my_account() is
  'Deletes the caller''s account and every row tied to it (F-015, D-50); false when it was already deleted.';

revoke execute on function public.delete_my_account() from public, anon;
grant execute on function public.delete_my_account() to authenticated;
