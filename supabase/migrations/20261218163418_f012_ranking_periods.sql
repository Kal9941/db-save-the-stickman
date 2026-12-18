-- F-012 rankings Diário · Semanal · Mensal (app R5-06, D-45/D-46). Every period starts at 00:00 America/Sao_Paulo.
-- Standings: sum of games.points of every finished game (normal and daily, as stored) in the period; players with a
-- nickname only; ties → who reached that total first (finished_at of the last game that added points), then account age.
-- Closed periods are snapshotted lazily, by the first ranking_unseen_turns / ranking_history call after a boundary,
-- from the games finished before that boundary, so the result does not depend on when the snapshot is taken.

-- ---------------------------------------------------------------------------
-- Period helpers (dates are BRT calendar days; a period is [start, next start))
-- ---------------------------------------------------------------------------

create function private.ranking_period_start(p_period text, p_day date)
returns date
language sql
immutable
set search_path = ''
as $$
  select case p_period
    when 'daily' then p_day
    when 'weekly' then date_trunc('week', p_day::timestamp)::date
    when 'monthly' then date_trunc('month', p_day::timestamp)::date
  end
$$;

create function private.ranking_period_next(p_period text, p_start date)
returns date
language sql
immutable
set search_path = ''
as $$
  select case p_period
    when 'daily' then p_start + 1
    when 'weekly' then p_start + 7
    when 'monthly' then (p_start + interval '1 month')::date
  end
$$;

-- 00:00 BRT of a calendar day
create function private.brt_midnight(p_day date)
returns timestamptz
language sql
immutable
set search_path = ''
as $$
  select p_day::timestamp at time zone 'America/Sao_Paulo'
$$;

-- Standings of the games finished in [p_from, p_to); players with a nickname only
create function private.ranking_standings(p_from timestamptz, p_to timestamptz)
returns table (user_id uuid, nickname text, points integer, pos bigint)
language sql
stable
security definer
set search_path = ''
as $$
  with totals as (
    select g.user_id, sum(g.points)::integer as points,
           coalesce(max(g.finished_at) filter (where g.points > 0), max(g.finished_at)) as reached_at
    from public.games g
    where g.status <> 'in_progress' and g.finished_at >= p_from and g.finished_at < p_to
    group by g.user_id
  )
  select p.user_id, p.nickname, t.points,
         row_number() over (order by t.points desc, t.reached_at, p.created_at, p.user_id) as pos
  from totals t join public.profiles p on p.user_id = t.user_id
  where p.nickname is not null
$$;

-- ---------------------------------------------------------------------------
-- Snapshots of closed periods
-- ---------------------------------------------------------------------------

-- One row per closed period; the newest row of each period is the last one closed. The rows inserted here at
-- migration time are the baseline (no snapshot): only periods closed after this ships are reported.
create table private.ranking_periods (
  period text not null check (period in ('daily', 'weekly', 'monthly')),
  period_start date not null,
  players integer not null default 0,
  closed_at timestamptz not null default now(),
  primary key (period, period_start)
);
comment on table private.ranking_periods is 'Closed ranking periods (F-012); the first row of each period is the baseline.';

create table private.ranking_snapshots (
  period text not null,
  period_start date not null,
  user_id uuid not null references auth.users (id) on delete cascade,
  position integer not null,
  points integer not null,
  seen_at timestamptz,
  primary key (period, period_start, user_id),
  foreign key (period, period_start) references private.ranking_periods (period, period_start) on delete cascade
);
create index ranking_snapshots_user_idx on private.ranking_snapshots (user_id, period, period_start desc);
comment on table private.ranking_snapshots is
  'Final position and points of each ranked player in a closed period (F-012); seen_at set by mark_turns_seen.';

insert into private.ranking_periods (period, period_start)
select v.period, private.ranking_period_start(v.period, private.brt_today()) - case v.period
         when 'daily' then interval '1 day' when 'weekly' then interval '7 days' else interval '1 month' end
from (values ('daily'), ('weekly'), ('monthly')) as v (period)
on conflict do nothing;

-- Closes every period that ended since the last closed one (several if nobody called for a while) and drops old
-- snapshots (kept: 60 days, 26 weeks, 24 months; the app shows at most 30 / 12 / 12).
create function private.close_ranking_periods()
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_period text;
  v_start date;
  v_current date;
  v_players integer;
begin
  perform pg_advisory_xact_lock(hashtext('private.close_ranking_periods'));
  foreach v_period in array array['daily', 'weekly', 'monthly'] loop
    v_current := private.ranking_period_start(v_period, private.brt_today());
    select max(rp.period_start) into v_start from private.ranking_periods rp where rp.period = v_period;
    if v_start is null then
      v_start := v_current;
    else
      v_start := private.ranking_period_next(v_period, v_start);
    end if;
    while v_start < v_current loop
      insert into private.ranking_periods (period, period_start) values (v_period, v_start);
      insert into private.ranking_snapshots (period, period_start, user_id, position, points)
      select v_period, v_start, s.user_id, s.pos, s.points
      from private.ranking_standings(private.brt_midnight(v_start),
                                     private.brt_midnight(private.ranking_period_next(v_period, v_start))) s;
      get diagnostics v_players = row_count;
      update private.ranking_periods rp set players = v_players
      where rp.period = v_period and rp.period_start = v_start;
      v_start := private.ranking_period_next(v_period, v_start);
    end loop;
  end loop;

  delete from private.ranking_snapshots s
  where s.period_start < case s.period
    when 'daily' then private.brt_today() - 60
    when 'weekly' then private.brt_today() - 26 * 7
    else (private.brt_today() - interval '24 months')::date end;
end;
$$;

-- ---------------------------------------------------------------------------
-- get_ranking: daily by points, weekly and monthly with the reach-first tie-break; 'overall' kept for older APKs
-- ---------------------------------------------------------------------------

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
      coalesce((select jsonb_agg(jsonb_build_object('position', r.pos, 'nickname', r.nickname, 'totalPoints', r.points)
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
      coalesce((select jsonb_agg(jsonb_build_object('position', r.pos, 'nickname', r.nickname, 'totalPoints', r.points)
                                 order by r.pos)
                from ranked r where r.pos <= p_limit), '[]'::jsonb),
      (select jsonb_build_object('position', r.pos, 'nickname', r.nickname, 'totalPoints', r.points)
       from ranked r where r.user_id = v_uid)
    into v_rows, v_me;
    v_points := (select coalesce(sum(g.points), 0)::integer from public.games g
                 where g.user_id = v_uid and g.status <> 'in_progress' and g.finished_at >= v_from);
  end if;
  v_me := coalesce(v_me, jsonb_build_object('position', null, 'nickname', v_nick, 'totalPoints', v_points));

  return jsonb_build_object('rows', v_rows, 'me', v_me);
end;
$$;

-- ---------------------------------------------------------------------------
-- Turn notices and history (caller only, accounts only)
-- ---------------------------------------------------------------------------

create function private.require_account()
returns uuid
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
begin
  if v_uid is null then
    raise exception using errcode = 'JF001', message = 'not authenticated';
  end if;
  if private.is_anonymous(v_uid) then
    raise exception using errcode = 'JF015', message = 'login required';
  end if;
  return v_uid;
end;
$$;

-- Closed periods the caller was ranked in and has not seen, oldest first (by the end of the period)
create function public.ranking_unseen_turns()
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_account();
begin
  perform private.close_ranking_periods();
  return coalesce((
    select jsonb_agg(jsonb_build_object('period', s.period, 'periodStart', to_char(s.period_start, 'YYYY-MM-DD'),
                                        'position', s.position, 'points', s.points, 'players', rp.players)
                     order by private.ranking_period_next(s.period, s.period_start),
                              array_position(array['daily', 'weekly', 'monthly'], s.period))
    from private.ranking_snapshots s
    join private.ranking_periods rp on rp.period = s.period and rp.period_start = s.period_start
    where s.user_id = v_uid and s.seen_at is null), '[]'::jsonb);
end;
$$;

-- Marks that turn and every older one of the same period as seen
create function public.mark_turns_seen(p_period text, p_period_start date)
returns void
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_account();
begin
  if p_period is null or p_period not in ('daily', 'weekly', 'monthly') or p_period_start is null then
    raise exception using errcode = 'JF016', message = 'invalid ranking argument';
  end if;
  update private.ranking_snapshots s set seen_at = now()
  where s.user_id = v_uid and s.period = p_period and s.period_start <= p_period_start and s.seen_at is null;
end;
$$;

-- The caller's closed periods, newest first (30 days / 12 weeks / 12 months), and the best position (earliest on ties)
create function public.ranking_history(p_period text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := private.require_account();
  v_limit integer;
begin
  if p_period is null or p_period not in ('daily', 'weekly', 'monthly') then
    raise exception using errcode = 'JF016', message = 'invalid ranking argument';
  end if;
  v_limit := case p_period when 'daily' then 30 else 12 end;
  perform private.close_ranking_periods();
  return (
    with mine as (
      select s.period_start, s.position, s.points, rp.players
      from private.ranking_snapshots s
      join private.ranking_periods rp on rp.period = s.period and rp.period_start = s.period_start
      where s.user_id = v_uid and s.period = p_period
      order by s.period_start desc
      limit v_limit
    )
    select jsonb_build_object(
      'rows', coalesce((select jsonb_agg(jsonb_build_object('periodStart', to_char(m.period_start, 'YYYY-MM-DD'),
                                                            'position', m.position, 'points', m.points,
                                                            'players', m.players) order by m.period_start desc)
                        from mine m), '[]'::jsonb),
      'best', (select jsonb_build_object('periodStart', to_char(m.period_start, 'YYYY-MM-DD'), 'position', m.position,
                                         'points', m.points, 'players', m.players)
               from mine m order by m.position, m.period_start limit 1))
  );
end;
$$;

-- ---------------------------------------------------------------------------
-- Access
-- ---------------------------------------------------------------------------

revoke all on table private.ranking_periods, private.ranking_snapshots from public, anon, authenticated;
revoke execute on function private.ranking_period_start(text, date), private.ranking_period_next(text, date),
  private.brt_midnight(date), private.ranking_standings(timestamptz, timestamptz), private.close_ranking_periods(),
  private.require_account() from public, anon, authenticated;
revoke execute on function public.ranking_unseen_turns(), public.mark_turns_seen(text, date), public.ranking_history(text)
  from public, anon, authenticated;
grant execute on function public.ranking_unseen_turns(), public.mark_turns_seen(text, date), public.ranking_history(text)
  to authenticated;
