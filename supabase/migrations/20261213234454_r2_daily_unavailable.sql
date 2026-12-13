-- R2 F-006 follow-up (final review, 2026-12-13): the medium pool runs out about 100 days after launch (one daily word
-- per day, never reused). daily_status now answers state 'unavailable' when today has no daily word and none is left,
-- instead of 'available' followed by JF008 on start_daily. Additive value of the existing 'state' key.

create or replace function public.daily_status()
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_today date := private.brt_today();
  v_game public.games;
  v_max_errors smallint;
  v_word bigint;
begin
  if v_uid is null then
    raise exception using errcode = 'JF001', message = 'not authenticated';
  end if;
  if private.is_anonymous(v_uid) then
    raise exception using errcode = 'JF015', message = 'login required';
  end if;
  perform private.expire_stale_daily(v_uid);
  v_word := private.ensure_daily_word();

  select * into v_game from public.games g where g.user_id = v_uid and g.kind = 'daily' and g.daily_date = v_today;
  if not found then
    return jsonb_build_object('state', case when v_word is null then 'unavailable' else 'available' end,
                              'gameId', null, 'errorsLeft', null, 'won', null, 'points', null, 'position', null,
                              'word', null);
  end if;
  select gr.max_errors into v_max_errors from public.game_rules gr;
  if v_game.status = 'in_progress' then
    return jsonb_build_object('state', 'in_progress', 'gameId', v_game.id,
                              'errorsLeft', greatest(v_max_errors - v_game.wrong_count, 0), 'won', null, 'points', null,
                              'position', null, 'word', null);
  end if;
  return jsonb_build_object('state', 'done', 'gameId', v_game.id, 'errorsLeft', greatest(v_max_errors - v_game.wrong_count, 0),
                            'won', v_game.status = 'won', 'points', v_game.points,
                            'position', private.daily_position(v_uid, v_today),
                            'word', (select w.word from public.words w where w.id = v_game.word_id));
end;
$$;
