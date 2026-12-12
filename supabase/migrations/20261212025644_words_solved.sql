-- F-002: solved-words count on the profile, for the app's Points screen (operator approved 2026-12-11).
-- Readable by its owner through the existing own-row select on profiles (B-001); written only by private.finish_game.

alter table public.profiles add column words_solved integer not null default 0 check (words_solved >= 0);

-- Backfill from games already won.
update public.profiles p
set words_solved = (select count(*) from public.games g where g.user_id = p.user_id and g.status = 'won');

-- Same bodies as 20261212021800_game_rpcs.sql plus words_solved; create or replace keeps the existing grants.
create or replace function private.finish_game(p_game_id bigint, p_won boolean)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_total integer := (private.score_breakdown(p_game_id, p_won) ->> 'total')::integer;
  v_user uuid;
  v_points integer;
  v_old_level smallint;
  v_new_level smallint;
  v_solved integer;
begin
  select g.user_id into v_user from public.games g where g.id = p_game_id;

  select p.level into v_old_level from public.profiles p where p.user_id = v_user;
  update public.profiles
  set total_points = total_points + v_total,
      words_solved = words_solved + case when p_won then 1 else 0 end
  where user_id = v_user
  returning total_points, words_solved into v_points, v_solved;

  select greatest(v_old_level, coalesce(max(lc.level), v_old_level)) into v_new_level
  from public.level_config lc where lc.min_points <= v_points;
  update public.profiles set level = v_new_level where user_id = v_user;

  update public.games
  set status = case when p_won then 'won' else 'lost' end, points = v_total, finished_at = now(),
      leveled_up = v_new_level > v_old_level
  where id = p_game_id;

  return jsonb_build_object('totalPoints', v_points, 'level', v_new_level, 'leveledUp', v_new_level > v_old_level,
                            'wordsSolved', v_solved);
end;
$$;

create or replace function public.get_game(p_game_id bigint)
returns jsonb
language plpgsql
stable
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_game public.games;
begin
  if v_uid is null then
    raise exception using errcode = 'JF001', message = 'not authenticated';
  end if;
  select * into v_game from public.games g where g.id = p_game_id and g.user_id = v_uid;
  if not found then
    raise exception using errcode = 'JF002', message = 'game not found';
  end if;
  if v_game.status = 'in_progress' then
    return private.game_state(p_game_id);
  end if;
  return private.game_state(p_game_id) || (
    select jsonb_build_object('profile',
      jsonb_build_object('totalPoints', p.total_points, 'level', p.level, 'leveledUp', v_game.leveled_up,
                         'wordsSolved', p.words_solved))
    from public.profiles p where p.user_id = v_uid
  );
end;
$$;
