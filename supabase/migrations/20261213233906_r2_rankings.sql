-- R2 F-007 rankings (D-22, D-35; spec docs/superpowers/specs/2026-12-13-r2-db-design.md §5.3).
-- Only players with a nickname are listed and counted in positions (operator, 2026-12-13).
-- daily: today's (BRT) won daily games, fewer errors -> fewer hints -> earlier finish (same order as private.daily_position).
-- overall: total points desc -> more words solved -> earlier account.
-- Errors: JF015 login required (guest caller) · JF016 invalid argument.

create function public.get_ranking(p_kind text, p_limit integer default 50)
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
begin
  if v_uid is null then
    raise exception using errcode = 'JF001', message = 'not authenticated';
  end if;
  if private.is_anonymous(v_uid) then
    raise exception using errcode = 'JF015', message = 'login required';
  end if;
  if p_kind is null or p_kind not in ('daily', 'overall') or p_limit is null or p_limit not between 1 and 100 then
    raise exception using errcode = 'JF016', message = 'invalid ranking argument';
  end if;
  select p.nickname, p.total_points into v_nick, v_points from public.profiles p where p.user_id = v_uid;

  if p_kind = 'daily' then
    with ranked as (
      select g.user_id, p.nickname, g.wrong_count, g.hints_used, g.finished_at,
             row_number() over (order by g.wrong_count, g.hints_used, g.finished_at, g.id) as pos
      from public.games g join public.profiles p on p.user_id = g.user_id
      where g.kind = 'daily' and g.daily_date = private.brt_today() and g.status = 'won' and p.nickname is not null
    )
    select
      coalesce((select jsonb_agg(jsonb_build_object('position', r.pos, 'nickname', r.nickname, 'errors', r.wrong_count,
                                                    'hints', r.hints_used, 'finishedAt', r.finished_at) order by r.pos)
                from ranked r where r.pos <= p_limit), '[]'::jsonb),
      (select jsonb_build_object('position', r.pos, 'nickname', r.nickname, 'errors', r.wrong_count,
                                 'hints', r.hints_used, 'finishedAt', r.finished_at)
       from ranked r where r.user_id = v_uid)
    into v_rows, v_me;
    v_me := coalesce(v_me, jsonb_build_object('position', null, 'nickname', v_nick, 'errors', null, 'hints', null,
                                              'finishedAt', null));
  else
    with ranked as (
      select p.user_id, p.nickname, p.total_points,
             row_number() over (order by p.total_points desc, p.words_solved desc, p.created_at, p.user_id) as pos
      from public.profiles p
      where p.nickname is not null
    )
    select
      coalesce((select jsonb_agg(jsonb_build_object('position', r.pos, 'nickname', r.nickname, 'totalPoints', r.total_points)
                                 order by r.pos)
                from ranked r where r.pos <= p_limit), '[]'::jsonb),
      (select jsonb_build_object('position', r.pos, 'nickname', r.nickname, 'totalPoints', r.total_points)
       from ranked r where r.user_id = v_uid)
    into v_rows, v_me;
    v_me := coalesce(v_me, jsonb_build_object('position', null, 'nickname', v_nick, 'totalPoints', v_points));
  end if;

  return jsonb_build_object('rows', v_rows, 'me', v_me);
end;
$$;

revoke execute on function public.get_ranking(text, integer) from public, anon, authenticated;
grant execute on function public.get_ranking(text, integer) to authenticated;
