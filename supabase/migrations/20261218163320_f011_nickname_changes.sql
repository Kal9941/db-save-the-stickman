-- F-011 nickname change limit (app R5-05, D-44). The first nickname (from null) is free; after that one free change,
-- further changes need a credit (bought later, app R6-07, through private.credit_nickname_change). Setting the same
-- nickname again, ignoring case (the uniqueness rule), never spends anything.

alter table public.profiles
  add column nickname_changes_left integer not null default 1 check (nickname_changes_left >= 0);
comment on column public.profiles.nickname_changes_left is
  'Nickname changes the owner may still make (F-011, D-44). Setting the first nickname does not spend; credits add 1.';
-- Existing players get the one free change from the default.

-- Same checks and order as F-010; the change limit (JF019) is checked after format, filter and before uniqueness,
-- so a refused name never costs a change (the unique violation rolls the decrement back).
create or replace function public.set_nickname(p_nickname text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_nick text := btrim(p_nickname);
  v_current text;
  v_left integer;
  v_spend integer;
  v_profile public.profiles;
begin
  if v_uid is null then
    raise exception using errcode = 'JF001', message = 'not authenticated';
  end if;
  if private.is_anonymous(v_uid) then
    raise exception using errcode = 'JF015', message = 'login required';
  end if;
  if v_nick is null or v_nick !~ '^[A-Za-z0-9._]{3,16}$' then
    raise exception using errcode = 'JF012', message = 'invalid nickname';
  end if;
  if private.is_blocked_nickname(v_nick) then
    raise exception using errcode = 'JF014', message = 'nickname not allowed';
  end if;

  select p.nickname, p.nickname_changes_left into v_current, v_left
  from public.profiles p where p.user_id = v_uid for update;
  if not found then
    raise exception using errcode = 'JF001', message = 'no profile for the caller';
  end if;
  v_spend := case when v_current is null or lower(v_current) = lower(v_nick) then 0 else 1 end;
  if v_spend = 1 and v_left < 1 then
    raise exception using errcode = 'JF019', message = 'no nickname changes left';
  end if;

  begin
    update public.profiles p
    set nickname = v_nick, nickname_changes_left = p.nickname_changes_left - v_spend
    where p.user_id = v_uid
    returning * into v_profile;
  exception when unique_violation then
    raise exception using errcode = 'JF013', message = 'nickname taken';
  end;

  return jsonb_build_object('totalPoints', v_profile.total_points, 'level', v_profile.level,
                            'wordsSolved', v_profile.words_solved, 'nickname', v_profile.nickname,
                            'nicknameChangesLeft', v_profile.nickname_changes_left);
end;
$$;

-- Credit for a bought change (R6-07): called by the purchase verification (Edge Function, service role), never by clients.
create function private.credit_nickname_change(p_user uuid)
returns integer
language sql
volatile
security definer
set search_path = ''
as $$
  update public.profiles p set nickname_changes_left = p.nickname_changes_left + 1
  where p.user_id = p_user
  returning p.nickname_changes_left
$$;

revoke execute on function private.credit_nickname_change(uuid) from public, anon, authenticated;
