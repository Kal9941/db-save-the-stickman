-- S-010 QA account at the daily report limit (suite, app T-039): qa_seed_reports gains the state 'limit' = clean target
-- and the caller's 20 reports of today already used (the next one gives JF024). Any later call clears them: the filler
-- account is deleted with its reports. The rest is the S-009 function unchanged; QA allow-list only (JF009 on prod).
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
  if p_state is null or p_state not in ('visible', 'review', 'refused', 'limit') then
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
        from generate_series(1, case p_state when 'review' then 3 when 'limit' then 1 else 0 end) n) a;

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

  -- The caller's 20 reports of today, on made-up nicknames of one filler account (no nickname, so not ranked)
  if p_state = 'limit' then
    insert into private.reported_nicknames (user_id, nickname, shown_as)
    select u.id, 'qa_limite_' || n, 'qa_limite_' || n
    from auth.users u, generate_series(1, 20) n where u.email = 'qa-report-1@example.com';
    insert into private.nickname_reports (user_id, nickname, reporter_id)
    select u.id, 'qa_limite_' || n, v_uid
    from auth.users u, generate_series(1, 20) n where u.email = 'qa-report-1@example.com';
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
  'QA only (S-009, S-010): recreates the report target (visible, under review, or with the caller at the daily report limit) or removes the caller''s own nickname.';
