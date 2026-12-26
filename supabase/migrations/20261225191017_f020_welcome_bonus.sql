-- F-020 welcome bonus (app R6-10, D-69): who finishes the guided first game gets game_rules.welcome_bonus_points once,
-- guests included. It counts in total_points, month_points, level and every ranking on the day it is granted, but it is
-- not a game: words_solved, streak, daily_cap and word repetition ignore it. The server cannot prove the guide was
-- played, and a new account can receive it again: accepted (F-020).

alter table public.game_rules
  add column welcome_bonus_points integer not null default 20 check (welcome_bonus_points >= 1);
comment on column public.game_rules.welcome_bonus_points is
  'Points granted once per player by claim_welcome_bonus (F-020, D-69).';

alter table public.profiles
  add column welcome_bonus integer check (welcome_bonus >= 1),
  add column welcome_bonus_at timestamptz,
  add constraint profiles_welcome_bonus_pair check ((welcome_bonus is null) = (welcome_bonus_at is null));
comment on column public.profiles.welcome_bonus is
  'Welcome bonus received, in points; null = not received yet (F-020).';
comment on column public.profiles.welcome_bonus_at is
  'When the welcome bonus was granted: the moment it counts for in the rankings (F-020).';

-- Grants the bonus once. The conditional update locks the row, so of two simultaneous calls only one grants it.
create function public.claim_welcome_bonus()
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_profile public.profiles;
  v_granted boolean;
begin
  if v_uid is null then
    raise exception using errcode = 'JF001', message = 'not authenticated';
  end if;

  perform private.sync_month(v_uid);
  update public.profiles p
  set welcome_bonus = gr.welcome_bonus_points, welcome_bonus_at = now(),
      total_points = p.total_points + gr.welcome_bonus_points,
      month_points = p.month_points + gr.welcome_bonus_points,
      level = greatest(p.level, private.level_for_points(
        case when private.monthly_level_active() then p.month_points else p.total_points end + gr.welcome_bonus_points))
  from public.game_rules gr
  where p.user_id = v_uid and p.welcome_bonus is null;
  v_granted := found;

  select * into v_profile from public.profiles p where p.user_id = v_uid;
  if not found then
    raise exception using errcode = 'JF001', message = 'not authenticated';
  end if;
  return jsonb_build_object('granted', v_granted, 'amount', v_profile.welcome_bonus,
                            'totalPoints', v_profile.total_points, 'level', v_profile.level,
                            'monthPoints', v_profile.month_points);
end;
$$;

-- F-012 standings + the welcome bonus as one more scoring event at the moment it was granted
create or replace function private.ranking_standings(p_from timestamptz, p_to timestamptz)
returns table (user_id uuid, nickname text, points integer, pos bigint)
language sql
stable
security definer
set search_path = ''
as $$
  with events as (
    select g.user_id, g.points, g.finished_at as at
    from public.games g
    where g.status <> 'in_progress' and g.finished_at >= p_from and g.finished_at < p_to
    union all
    select b.user_id, b.welcome_bonus, b.welcome_bonus_at
    from public.profiles b
    where b.welcome_bonus_at >= p_from and b.welcome_bonus_at < p_to
  ), totals as (
    select e.user_id, sum(e.points)::integer as points,
           coalesce(max(e.at) filter (where e.points > 0), max(e.at)) as reached_at
    from events e
    group by e.user_id
  )
  select p.user_id, p.nickname, t.points,
         row_number() over (order by t.points desc, t.reached_at, p.created_at, p.user_id) as pos
  from totals t join public.profiles p on p.user_id = t.user_id
  where p.nickname is not null
$$;

-- Same as F-017; the own points of a player without a position include the bonus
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
                 where g.user_id = v_uid and g.status <> 'in_progress' and g.finished_at >= v_from)
                + (select coalesce(sum(p.welcome_bonus), 0)::integer from public.profiles p
                   where p.user_id = v_uid and p.welcome_bonus_at >= v_from);
  end if;
  v_me := coalesce(v_me, jsonb_build_object('position', null, 'nickname', v_nick, 'totalPoints', v_points));

  v_me := v_me || jsonb_build_object('nicknameRemoved', coalesce(
    (select p.nickname_removed from public.profiles p where p.user_id = v_uid), false));

  return jsonb_build_object('rows', v_rows, 'me', v_me);
end;
$$;

-- Same as F-013; also clears the welcome bonus, so the suite can repeat the scenario
create or replace function public.qa_reset_player(p_total_points integer)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_level smallint;
begin
  if v_uid is null then
    raise exception using errcode = 'JF001', message = 'not authenticated';
  end if;
  if not exists (select 1 from private.test_players tp where tp.user_id = v_uid) then
    raise exception using errcode = 'JF009', message = 'not a test player';
  end if;
  if p_total_points is null or p_total_points < 0 then
    raise exception using errcode = 'JF010', message = 'invalid points';
  end if;

  v_level := private.level_for_points(p_total_points);
  delete from public.games g where g.user_id = v_uid;
  update public.profiles p
  set total_points = p_total_points, month_points = p_total_points,
      month_start = private.ranking_period_start('monthly', private.brt_today()), level = v_level,
      words_solved = 0, has_open_game = false, nickname_changes_left = 1,
      welcome_bonus = null, welcome_bonus_at = null
  where p.user_id = v_uid;
  return jsonb_build_object('totalPoints', p_total_points, 'level', v_level, 'wordsSolved', 0,
                            'monthPoints', p_total_points);
end;
$$;

revoke execute on function public.claim_welcome_bonus() from public, anon, authenticated;
grant execute on function public.claim_welcome_bonus() to authenticated;
