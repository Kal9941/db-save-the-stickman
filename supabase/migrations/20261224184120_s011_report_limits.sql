-- S-011 lower report limits (operator 2026-12-24, changes the 20 a day of F-017, D-60): report_nickname accepts 3 new
-- reports per account and BRT day (JF024) and 7 per week from Monday 00:00 BRT (JF027, answered when both are reached).
-- qa_seed_reports: 'limit' = the 3 of today used, new state 'week_limit' = the 7 of the week used. The rest of both
-- functions is unchanged.

create or replace function public.report_nickname(p_ref uuid, p_nickname text)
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
  v_day integer;
  v_week integer;
begin
  select p.nickname into v_shown from public.profiles p where p.user_id = v_user;
  if v_nick is null or lower(v_shown) is distinct from v_nick then
    raise exception using errcode = 'JF022', message = 'nickname changed or player gone';
  end if;

  insert into private.hidden_players (user_id, hidden_user_id) values (v_uid, v_user) on conflict do nothing;

  -- one report at a time per reporter: the repeat check and the counts below cannot race
  perform pg_advisory_xact_lock(hashtextextended('private.nickname_reports:' || v_uid, 0));
  if exists (select 1 from private.nickname_reports r
             where r.user_id = v_user and r.nickname = v_nick and r.reporter_id = v_uid) then
    return;
  end if;
  -- the week starts on Monday 00:00 BRT, as in the weekly ranking; it is checked first, so it answers when both are reached
  select count(*) filter (where r.created_at >= private.brt_midnight(private.brt_today())), count(*)
  into v_day, v_week
  from private.nickname_reports r
  where r.reporter_id = v_uid
    and r.created_at >= private.brt_midnight(private.ranking_period_start('weekly', private.brt_today()));
  if v_week >= 7 then
    raise exception using errcode = 'JF027', message = 'weekly report limit reached';
  end if;
  if v_day >= 3 then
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

create or replace function public.qa_seed_reports(p_state text default 'visible')
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  c_target_email constant text := 'qa-report-target@example.com';
  c_target_nick constant text := 'qa_alvo_denuncia';
  v_uid uuid := auth.uid();
  v_target uuid := gen_random_uuid();
  v_word bigint;
  v_ref uuid;
  v_me public.profiles;
begin
  if v_uid is null then
    raise exception using errcode = 'JF001', message = 'not authenticated';
  end if;
  if not exists (select 1 from private.test_players tp where tp.user_id = v_uid) then
    raise exception using errcode = 'JF009', message = 'not a test player';
  end if;
  if p_state is null or p_state not in ('visible', 'review', 'refused', 'limit', 'week_limit') then
    raise exception using errcode = 'JF025', message = 'invalid report state';
  end if;
  perform pg_advisory_xact_lock(hashtextextended('public.qa_seed_reports', 0));

  delete from auth.users u
  where u.email in (c_target_email, 'qa-report-1@example.com', 'qa-report-2@example.com', 'qa-report-3@example.com');

  -- Auth reads the token columns as non-null strings (S-007); on_auth_user_created adds the profiles
  insert into auth.users (instance_id, id, aud, role, email, encrypted_password, email_confirmed_at,
                          raw_app_meta_data, raw_user_meta_data, created_at, updated_at, is_anonymous,
                          confirmation_token, recovery_token, email_change_token_new, email_change)
  select '00000000-0000-0000-0000-000000000000', a.id, 'authenticated', 'authenticated', a.email, '', now(),
         '{"provider": "email", "providers": ["email"]}', '{}', now(), now(), false, '', '', '', ''
  from (select v_target as id, c_target_email as email
        union all
        select gen_random_uuid(), 'qa-report-' || n || '@example.com'
        from generate_series(1, case p_state when 'review' then 3 when 'limit' then 1 when 'week_limit' then 1 else 0 end) n) a;

  begin
    update public.profiles p set nickname = c_target_nick where p.user_id = v_target returning p.public_ref into v_ref;
  exception when unique_violation then
    raise exception using errcode = 'JF013', message = 'nickname taken';
  end;

  -- Points of today: high for the target (top 50), low for the caller, once a day. Not a word of the QA list, whose
  -- order depends on the games played. Only the rankings see these points: the profile totals do not change.
  select w.id into v_word from public.words w
  where not w.test_only
    and not exists (select 1 from private.test_players tp where tp.user_id = v_uid and w.word = any (tp.words))
  order by w.id limit 1;
  insert into public.games (user_id, word_id, status, points, started_at, finished_at)
  select v.user_id, v_word, 'won', v.points, now() - interval '1 minute', now()
  from (values (v_target, 500), (v_uid, 10)) as v (user_id, points)
  where v.user_id = v_target or not exists (
    select 1 from public.games g
    where g.user_id = v_uid and g.points > 0 and g.finished_at >= private.brt_midnight(private.brt_today()));

  if p_state = 'review' then
    insert into private.reported_nicknames (user_id, nickname, shown_as, state)
    values (v_target, lower(c_target_nick), c_target_nick, 'review');
    insert into private.nickname_reports (user_id, nickname, reporter_id)
    select v_target, lower(c_target_nick), u.id from auth.users u
    where u.email in ('qa-report-1@example.com', 'qa-report-2@example.com', 'qa-report-3@example.com');
  end if;

  -- The caller's reports of today, 3 (daily limit) or 7 (weekly limit, which answers first), on made-up nicknames of one filler account (no nickname, so not ranked)
  if p_state in ('limit', 'week_limit') then
    insert into private.reported_nicknames (user_id, nickname, shown_as)
    select u.id, 'qa_limite_' || n, 'qa_limite_' || n
    from auth.users u, generate_series(1, case p_state when 'limit' then 3 else 7 end) n where u.email = 'qa-report-1@example.com';
    insert into private.nickname_reports (user_id, nickname, reporter_id)
    select u.id, 'qa_limite_' || n, v_uid
    from auth.users u, generate_series(1, case p_state when 'limit' then 3 else 7 end) n where u.email = 'qa-report-1@example.com';
  end if;

  -- The caller needs a nickname to be ranked; 'refused' takes it away
  update public.profiles p
  set nickname = case when p_state = 'refused' then null
                      else coalesce(p.nickname, 'qa_' || left(replace(p.public_ref::text, '-', ''), 12)) end,
      nickname_removed = p_state = 'refused'
  where p.user_id = v_uid
  returning * into v_me;

  return jsonb_build_object('state', p_state,
                            'target', jsonb_build_object('nickname', c_target_nick, 'ref', v_ref),
                            'me', jsonb_build_object('nickname', v_me.nickname, 'nicknameRemoved', v_me.nickname_removed));
end;
$$;

comment on function public.qa_seed_reports(text) is
  'QA only (S-009, S-010, S-011): recreates the report target (visible, under review, or with the caller at the daily or weekly report limit) or removes the caller''s own nickname.';
