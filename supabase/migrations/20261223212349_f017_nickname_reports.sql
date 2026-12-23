-- F-017 report and hide nicknames (app R6-08, D-60).
-- Players: report_nickname (hides + reports), hide_player, show_player; get_ranking rows gain ref and status.
-- 3 different reporters of the same player + nickname put it under review: hidden from everyone but its owner until the
-- operator decides. A nickname is compared by lower(), like its uniqueness, so a case change does not end a review.
-- Operator (SQL editor only): private.nickname_review_list, private.approve_nickname, private.refuse_nickname.
-- Errors: JF022 nickname changed or player gone · JF023 own row · JF024 daily report limit.

alter table public.profiles
  add column public_ref uuid not null default gen_random_uuid() unique,
  add column nickname_removed boolean not null default false;
comment on column public.profiles.public_ref is
  'Random id other players see in rankings (F-017); never the auth user id.';
comment on column public.profiles.nickname_removed is
  'True from the operator refusing the nickname until a new one is saved (F-017).';

-- ---------------------------------------------------------------------------
-- Tables (private: no client access; every user row goes with the account)
-- ---------------------------------------------------------------------------

create table private.hidden_players (
  user_id uuid not null references auth.users (id) on delete cascade,
  hidden_user_id uuid not null references auth.users (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (user_id, hidden_user_id),
  check (user_id <> hidden_user_id)
);
create index hidden_players_hidden_idx on private.hidden_players (hidden_user_id);
comment on table private.hidden_players is 'Players hidden by user_id in the rankings (F-017).';

-- The state is stored, not derived from the reports: an open review survives a reporter deleting the account.
create table private.reported_nicknames (
  user_id uuid not null references auth.users (id) on delete cascade,
  nickname text not null check (nickname = lower(nickname)),
  shown_as text not null,
  state text not null default 'reported' check (state in ('reported', 'review', 'approved', 'refused')),
  first_reported_at timestamptz not null default now(),
  last_reported_at timestamptz not null default now(),
  decided_at timestamptz,
  primary key (user_id, nickname)
);
create index reported_nicknames_nickname_idx on private.reported_nicknames (nickname);
comment on table private.reported_nicknames is 'Each reported nickname of each player and its moderation state (F-017).';

create table private.nickname_reports (
  user_id uuid not null,
  nickname text not null,
  reporter_id uuid not null references auth.users (id) on delete cascade,
  created_at timestamptz not null default now(),
  primary key (user_id, nickname, reporter_id),
  foreign key (user_id, nickname) references private.reported_nicknames (user_id, nickname) on delete cascade
);
create index nickname_reports_reporter_idx on private.nickname_reports (reporter_id, created_at);
comment on table private.nickname_reports is 'Who reported which nickname (F-017); never shown to any player.';

create table private.blocked_nicknames (
  nickname_key text primary key,
  created_at timestamptz not null default now()
);
comment on table private.blocked_nicknames is
  'Nicknames refused by the operator (F-017), as private.nickname_key: the whole name, any case, separators or leet.';

alter table private.hidden_players enable row level security;
alter table private.reported_nicknames enable row level security;
alter table private.nickname_reports enable row level security;
alter table private.blocked_nicknames enable row level security;

-- ---------------------------------------------------------------------------
-- Nickname filter and set_nickname
-- ---------------------------------------------------------------------------

-- F-010 filter plus the refused nicknames
create or replace function private.is_blocked_nickname(p_nickname text)
returns boolean
language sql
stable
set search_path = ''
as $$
  select exists (
    select 1
    from private.blocked_terms bt,
         lateral (select private.nickname_key(p_nickname) as k,
                         regexp_replace(bt.term, '(.)', '\1+', 'g') as pattern) m
    where case when bt.whole_only then regexp_replace(m.k, '[^a-z]', '', 'g') ~ ('^' || m.pattern || '$')
               else m.k ~ m.pattern end
  ) or exists (
    select 1 from private.blocked_nicknames bn where bn.nickname_key = private.nickname_key(p_nickname)
  )
$$;

-- Same as F-013; saving a nickname also ends nickname_removed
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

  perform private.sync_month(v_uid);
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
    set nickname = v_nick, nickname_removed = false, nickname_changes_left = p.nickname_changes_left - v_spend
    where p.user_id = v_uid
    returning * into v_profile;
  exception when unique_violation then
    raise exception using errcode = 'JF013', message = 'nickname taken';
  end;

  return jsonb_build_object('totalPoints', v_profile.total_points, 'level', v_profile.level,
                            'wordsSolved', v_profile.words_solved, 'nickname', v_profile.nickname,
                            'nicknameChangesLeft', v_profile.nickname_changes_left,
                            'monthPoints', v_profile.month_points);
end;
$$;

-- ---------------------------------------------------------------------------
-- Rankings
-- ---------------------------------------------------------------------------

-- One ranking row as the caller sees it: the own row is always visible, hidden (by the caller) wins over review
create function private.ranking_row(p_caller uuid, p_user uuid, p_nickname text, p_pos bigint, p_points integer)
returns jsonb
language sql
stable
security definer
set search_path = ''
as $$
  select jsonb_build_object('position', p_pos, 'nickname', case when s.status = 'visible' then p_nickname end,
                            'totalPoints', p_points, 'ref', p.public_ref, 'status', s.status)
  from public.profiles p,
       lateral (select case
         when p_user = p_caller then 'visible'
         when exists (select 1 from private.hidden_players h
                      where h.user_id = p_caller and h.hidden_user_id = p_user) then 'hidden'
         when exists (select 1 from private.reported_nicknames rn
                      where rn.user_id = p_user and rn.nickname = lower(p_nickname) and rn.state = 'review') then 'review'
         else 'visible' end as status) s
  where p.user_id = p_user
$$;

-- Same as F-012; rows through private.ranking_row, me gains nicknameRemoved
create or replace function public.get_ranking(p_kind text, p_limit integer default 50)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_rows jsonb;
  v_me jsonb;
  v_nick text;
  v_points integer;
  v_from timestamptz;
begin
  if v_uid is null then
    raise exception using errcode = 'JF001', message = 'not authenticated';
  end if;
  if private.is_anonymous(v_uid) then
    raise exception using errcode = 'JF015', message = 'login required';
  end if;
  if p_kind is null or p_kind not in ('daily', 'weekly', 'monthly', 'overall')
     or p_limit is null or p_limit not between 1 and 100 then
    raise exception using errcode = 'JF016', message = 'invalid ranking argument';
  end if;
  select p.nickname, p.total_points into v_nick, v_points from public.profiles p where p.user_id = v_uid;

  if p_kind = 'overall' then
    with ranked as (
      select p.user_id, p.nickname, p.total_points as points,
             row_number() over (order by p.total_points desc, p.words_solved desc, p.created_at, p.user_id) as pos
      from public.profiles p
      where p.nickname is not null
    )
    select
      coalesce((select jsonb_agg(private.ranking_row(v_uid, r.user_id, r.nickname, r.pos, r.points)
                                 order by r.pos)
                from ranked r where r.pos <= p_limit), '[]'::jsonb),
      (select jsonb_build_object('position', r.pos, 'nickname', r.nickname, 'totalPoints', r.points)
       from ranked r where r.user_id = v_uid)
    into v_rows, v_me;
  else
    v_from := private.brt_midnight(private.ranking_period_start(p_kind, private.brt_today()));
    with ranked as (
      select * from private.ranking_standings(v_from, 'infinity')
    )
    select
      coalesce((select jsonb_agg(private.ranking_row(v_uid, r.user_id, r.nickname, r.pos, r.points)
                                 order by r.pos)
                from ranked r where r.pos <= p_limit), '[]'::jsonb),
      (select jsonb_build_object('position', r.pos, 'nickname', r.nickname, 'totalPoints', r.points)
       from ranked r where r.user_id = v_uid)
    into v_rows, v_me;
    v_points := (select coalesce(sum(g.points), 0)::integer from public.games g
                 where g.user_id = v_uid and g.status <> 'in_progress' and g.finished_at >= v_from);
  end if;
  v_me := coalesce(v_me, jsonb_build_object('position', null, 'nickname', v_nick, 'totalPoints', v_points));

  v_me := v_me || jsonb_build_object('nicknameRemoved', coalesce(
    (select p.nickname_removed from public.profiles p where p.user_id = v_uid), false));

  return jsonb_build_object('rows', v_rows, 'me', v_me);
end;
$$;

-- ---------------------------------------------------------------------------
-- Player RPCs (accounts only)
-- ---------------------------------------------------------------------------

-- The player behind a ranking ref, never the caller
create function private.player_by_ref(p_caller uuid, p_ref uuid)
returns uuid
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_user uuid;
begin
  select p.user_id into v_user from public.profiles p where p.public_ref = p_ref;
  if v_user is null then
    raise exception using errcode = 'JF022', message = 'nickname changed or player gone';
  end if;
  if v_user = p_caller then
    raise exception using errcode = 'JF023', message = 'not allowed on the own row';
  end if;
  return v_user;
end;
$$;

create function public.hide_player(p_ref uuid)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_account();
  v_user uuid := private.player_by_ref(v_uid, p_ref);
begin
  insert into private.hidden_players (user_id, hidden_user_id) values (v_uid, v_user) on conflict do nothing;
end;
$$;

create function public.show_player(p_ref uuid)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_account();
  v_user uuid := private.player_by_ref(v_uid, p_ref);
begin
  delete from private.hidden_players h where h.user_id = v_uid and h.hidden_user_id = v_user;
end;
$$;

-- Hides the player and reports the nickname the caller saw. A repeat succeeds and counts nothing. No result: nothing
-- tells the caller how many reports there are.
create function public.report_nickname(p_ref uuid, p_nickname text)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_account();
  v_user uuid := private.player_by_ref(v_uid, p_ref);
  v_shown text;
  v_nick text := lower(btrim(p_nickname));
begin
  select p.nickname into v_shown from public.profiles p where p.user_id = v_user;
  if v_nick is null or lower(v_shown) is distinct from v_nick then
    raise exception using errcode = 'JF022', message = 'nickname changed or player gone';
  end if;

  insert into private.hidden_players (user_id, hidden_user_id) values (v_uid, v_user) on conflict do nothing;

  -- one report at a time per reporter: the repeat check and the daily count below cannot race
  perform pg_advisory_xact_lock(hashtextextended('private.nickname_reports:' || v_uid, 0));
  if exists (select 1 from private.nickname_reports r
             where r.user_id = v_user and r.nickname = v_nick and r.reporter_id = v_uid) then
    return;
  end if;
  if (select count(*) from private.nickname_reports r
      where r.reporter_id = v_uid and r.created_at >= private.brt_midnight(private.brt_today())) >= 20 then
    raise exception using errcode = 'JF024', message = 'daily report limit reached';
  end if;

  -- the upsert locks the nickname row, so simultaneous reporters are counted one after the other
  insert into private.reported_nicknames (user_id, nickname, shown_as) values (v_user, v_nick, v_shown)
  on conflict (user_id, nickname) do update set last_reported_at = now();
  insert into private.nickname_reports (user_id, nickname, reporter_id) values (v_user, v_nick, v_uid);

  update private.reported_nicknames rn set state = 'review'
  where rn.user_id = v_user and rn.nickname = v_nick and rn.state = 'reported'
    and (select count(*) from private.nickname_reports r where r.user_id = v_user and r.nickname = v_nick) >= 3
    and not exists (select 1 from private.reported_nicknames ok where ok.nickname = v_nick and ok.state = 'approved');
end;
$$;

-- ---------------------------------------------------------------------------
-- Operator side (SQL editor as postgres; no client grant)
-- ---------------------------------------------------------------------------

-- select * from private.nickname_review_list;
create view private.nickname_review_list with (security_invoker = true) as
select rn.shown_as as nickname, rn.state,
       (select count(*) from private.nickname_reports r
        where r.user_id = rn.user_id and r.nickname = rn.nickname)::integer as reporters,
       rn.first_reported_at, rn.last_reported_at, rn.decided_at,
       exists (select 1 from public.profiles p
               where p.user_id = rn.user_id and lower(p.nickname) = rn.nickname) as in_use
from private.reported_nicknames rn
order by array_position(array['review', 'reported', 'approved', 'refused'], rn.state), rn.last_reported_at desc;
comment on view private.nickname_review_list is
  'Reported nicknames for the operator (F-017): open reviews first; decide with approve_nickname / refuse_nickname.';

-- select private.approve_nickname('name'); the nickname shows again and no report opens a review of it any more
create function private.approve_nickname(p_nickname text)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
begin
  update private.reported_nicknames rn set state = 'approved', decided_at = now()
  where rn.nickname = lower(btrim(p_nickname)) and rn.state <> 'refused';
  if not found then
    raise exception using errcode = 'P0002', message = 'no reported nickname to approve with this name';
  end if;
end;
$$;

-- select private.refuse_nickname('name'); blocks the name and erases it from whoever uses it now (points kept, next
-- choice free because the nickname is null). True when it was in use, false when its player had already changed it.
create function private.refuse_nickname(p_nickname text)
returns boolean
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_nick text := lower(btrim(p_nickname));
begin
  update private.reported_nicknames rn set state = 'refused', decided_at = now() where rn.nickname = v_nick;
  if not found then
    raise exception using errcode = 'P0002', message = 'no reported nickname with this name';
  end if;
  insert into private.blocked_nicknames (nickname_key) values (private.nickname_key(v_nick)) on conflict do nothing;
  update public.profiles p set nickname = null, nickname_removed = true where lower(p.nickname) = v_nick;
  return found;
end;
$$;

-- ---------------------------------------------------------------------------
-- Access
-- ---------------------------------------------------------------------------

revoke all on table private.hidden_players, private.reported_nicknames, private.nickname_reports,
  private.blocked_nicknames, private.nickname_review_list from public, anon, authenticated;
revoke execute on function private.ranking_row(uuid, uuid, text, bigint, integer), private.player_by_ref(uuid, uuid),
  private.approve_nickname(text), private.refuse_nickname(text) from public, anon, authenticated;
revoke execute on function public.report_nickname(uuid, text), public.hide_player(uuid), public.show_player(uuid)
  from public, anon, authenticated;
grant execute on function public.report_nickname(uuid, text), public.hide_player(uuid), public.show_player(uuid)
  to authenticated;
