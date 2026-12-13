-- R2 F-005 nickname (D-23) and F-004 profiles.has_open_game (spec docs/superpowers/specs/2026-12-13-r2-db-design.md).
-- Errors: JF012 invalid format · JF013 taken · JF014 refused by the filter · JF015 login required (guest caller).

-- ---------------------------------------------------------------------------
-- Schema
-- ---------------------------------------------------------------------------

alter table public.profiles
  add column nickname text,
  add column has_open_game boolean not null default false;
comment on column public.profiles.nickname is 'Public name in rankings (D-23); null until set through set_nickname. Unique ignoring case.';
comment on column public.profiles.has_open_game is 'True while the player has a normal game in progress; kept by the game RPCs (F-004, D-34 warning).';

create unique index profiles_nickname_lower_key on public.profiles (lower(nickname));

update public.profiles p
set has_open_game = exists (select 1 from public.games g where g.user_id = p.user_id and g.status = 'in_progress');

-- Basic profanity filter (D-23): normalized terms (lowercase, no accents); a nickname is refused when its normalized
-- form, with '.' and '_' removed, contains a term. Terms are pt-BR and kept long enough to avoid common false hits.
create table private.blocked_terms (
  term text primary key check (term = lower(term) and length(term) >= 4)
);
insert into private.blocked_terms (term) values
  ('arrombado'), ('buceta'), ('cacete'), ('caralho'), ('fodase'), ('foder'), ('hitler'), ('merda'),
  ('nazista'), ('piroca'), ('porra'), ('viado');

-- ---------------------------------------------------------------------------
-- Helpers
-- ---------------------------------------------------------------------------

-- Lowercase without accents (same map as private.game_state).
create function private.normalize_text(p_text text)
returns text
language sql
immutable
set search_path = ''
as $$
  select translate(lower(p_text), 'áàâãäéèêëíìîïóòôõöúùûüçñ', 'aaaaaeeeeiiiiooooouuuucn')
$$;

-- True for guests (anonymous auth users) and unknown ids: auth.users is the source of truth, not the JWT claim.
create function private.is_anonymous(p_user uuid)
returns boolean
language sql
stable
security definer
set search_path = ''
as $$
  select coalesce((select u.is_anonymous from auth.users u where u.id = p_user), true)
$$;

-- ---------------------------------------------------------------------------
-- RPCs
-- ---------------------------------------------------------------------------

-- Sets the caller's nickname (D-23): non-anonymous only, 3-16 of [A-Za-z0-9._], unique ignoring case, filtered.
create function public.set_nickname(p_nickname text)
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_nick text := btrim(p_nickname);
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
  if exists (select 1 from private.blocked_terms bt
             where strpos(replace(replace(private.normalize_text(v_nick), '.', ''), '_', ''), bt.term) > 0) then
    raise exception using errcode = 'JF014', message = 'nickname not allowed';
  end if;

  begin
    update public.profiles p set nickname = v_nick where p.user_id = v_uid returning * into v_profile;
  exception when unique_violation then
    raise exception using errcode = 'JF013', message = 'nickname taken';
  end;
  if v_profile.user_id is null then
    raise exception using errcode = 'JF001', message = 'no profile for the caller';
  end if;

  return jsonb_build_object('totalPoints', v_profile.total_points, 'level', v_profile.level,
                            'wordsSolved', v_profile.words_solved, 'nickname', v_profile.nickname);
end;
$$;

revoke execute on function public.set_nickname(text) from public, anon, authenticated;
grant execute on function public.set_nickname(text) to authenticated;
revoke execute on function private.normalize_text(text), private.is_anonymous(uuid) from public, anon, authenticated;

-- ---------------------------------------------------------------------------
-- has_open_game kept by the game RPCs
-- ---------------------------------------------------------------------------

create or replace function public.start_or_resume_game()
returns jsonb
language plpgsql
volatile
security definer
set search_path = ''
as $$
declare
  v_uid uuid := auth.uid();
  v_level smallint;
  v_word bigint;
  v_game bigint;
begin
  if v_uid is null then
    raise exception using errcode = 'JF001', message = 'not authenticated';
  end if;

  select g.id into v_game from public.games g where g.user_id = v_uid and g.status = 'in_progress';
  if v_game is not null then
    return private.game_state(v_game) || '{"resumed": true}'::jsonb;
  end if;

  select p.level into v_level from public.profiles p where p.user_id = v_uid;
  if not found then
    raise exception using errcode = 'JF001', message = 'no profile for the caller';
  end if;

  v_word := private.pick_word(v_uid, private.draw_difficulty(v_level), v_level);
  if v_word is null then
    raise exception using errcode = 'JF008', message = 'no word available';
  end if;

  begin
    insert into public.games (user_id, word_id) values (v_uid, v_word) returning id into v_game;
  exception when unique_violation then
    -- A concurrent call created the open game first: resume it.
    select g.id into v_game from public.games g where g.user_id = v_uid and g.status = 'in_progress';
    return private.game_state(v_game) || '{"resumed": true}'::jsonb;
  end;
  update public.profiles set has_open_game = true where user_id = v_uid;

  return private.game_state(v_game) || '{"resumed": false}'::jsonb;
end;
$$;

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
      words_solved = words_solved + case when p_won then 1 else 0 end,
      has_open_game = false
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

  select max(lc.level) into v_level from public.level_config lc where lc.min_points <= p_total_points;
  delete from public.games g where g.user_id = v_uid;
  update public.profiles p set total_points = p_total_points, level = v_level, words_solved = 0, has_open_game = false
   where p.user_id = v_uid;
  return jsonb_build_object('totalPoints', p_total_points, 'level', v_level, 'wordsSolved', 0);
end;
$$;
