-- R1-02 Core schema + RLS for the hangman game.
-- Design: docs/superpowers/specs/2026-12-11-r1-02-core-schema-design.md (approved 2026-12-11).
-- Access model (approach A): words and games are closed to every client role; the app gets game state
-- only from security definer RPCs (R1-04). Clients read their own profile and the config tables.

-- Future objects created by postgres in public start closed to clients; each migration grants what it needs.
alter default privileges for role postgres in schema public revoke all on tables from anon, authenticated;
alter default privileges for role postgres in schema public revoke all on sequences from anon, authenticated;
alter default privileges for role postgres in schema public revoke execute on functions from anon, authenticated;
-- PUBLIC keeps the global default EXECUTE on functions (a per-schema revoke cannot remove it):
-- every new function must still run `revoke execute ... from public` explicitly.

-- ---------------------------------------------------------------------------
-- Config (D-07, D-16, D-17): tunable without an app release
-- ---------------------------------------------------------------------------
create table public.difficulty_points (
  difficulty text primary key check (difficulty in ('easy', 'medium', 'hard')),
  base_points integer not null check (base_points > 0)
);
comment on table public.difficulty_points is 'Base points of a solved word by difficulty (D-16).';

create table public.game_rules (
  id boolean primary key default true check (id),
  max_errors smallint not null check (max_errors > 0),
  error_bonus integer not null check (error_bonus >= 0),
  max_error_bonus integer not null check (max_error_bonus >= 0),
  hint_cost integer not null check (hint_cost >= 0),
  min_solved_points integer not null check (min_solved_points >= 0),
  daily_multiplier integer not null check (daily_multiplier >= 1)
);
comment on table public.game_rules is 'Single-row game rules: errors allowed (D-07), score bonuses and costs (D-16).';

create table public.level_config (
  level smallint primary key check (level >= 1),
  min_points integer not null unique check (min_points >= 0),
  easy_pct smallint not null check (easy_pct between 0 and 100),
  medium_pct smallint not null check (medium_pct between 0 and 100),
  hard_pct smallint not null check (hard_pct between 0 and 100),
  max_hints smallint not null check (max_hints between 0 and 3),
  constraint level_config_mix_sums_100 check (easy_pct + medium_pct + hard_pct = 100)
);
comment on table public.level_config is 'Levels by accumulated points, difficulty mix and hints offered per level (D-17).';
comment on column public.level_config.max_hints is 'Hints offered per word; from level 4 the clearest hint is not offered (operator, 2026-12-11).';

insert into public.difficulty_points (difficulty, base_points) values
  ('easy', 10), ('medium', 20), ('hard', 30);

insert into public.game_rules (max_errors, error_bonus, max_error_bonus, hint_cost, min_solved_points, daily_multiplier)
values (5, 3, 15, 5, 1, 2);

insert into public.level_config (level, min_points, easy_pct, medium_pct, hard_pct, max_hints) values
  (1, 0, 80, 20, 0, 3),
  (2, 100, 50, 40, 10, 3),
  (3, 300, 30, 50, 20, 3),
  (4, 700, 10, 50, 40, 2),
  (5, 1500, 0, 40, 60, 2);

-- ---------------------------------------------------------------------------
-- Words (D-13, D-14, D-15)
-- ---------------------------------------------------------------------------
create table public.categories (
  id smallint generated always as identity primary key,
  name text not null unique check (length(btrim(name)) > 0)
);
comment on table public.categories is 'Word categories, always shown to the player (D-14). Names in pt-BR.';

create table public.words (
  id bigint generated always as identity primary key,
  word text not null unique,
  normalized text generated always as (
    translate(word, 'ÁÀÂÃÄÉÈÊËÍÌÎÏÓÒÔÕÖÚÙÛÜÇÑ', 'AAAAAEEEEIIIIOOOOOUUUUCN')
  ) stored,
  category_id smallint not null references public.categories (id),
  difficulty text not null references public.difficulty_points (difficulty),
  hints text[] not null,
  active boolean not null default true,
  created_at timestamptz not null default now(),
  constraint words_word_format check (
    word ~ '^[A-ZÁÀÂÃÄÉÈÊËÍÌÎÏÓÒÔÕÖÚÙÛÜÇÑ]+([ -][A-ZÁÀÂÃÄÉÈÊËÍÌÎÏÓÒÔÕÖÚÙÛÜÇÑ]+)*$'
  ),
  constraint words_three_hints check (
    cardinality(hints) = 3 and array_position(hints, null) is null and '' <> all (hints)
  )
);
comment on table public.words is 'Hidden words. Closed to clients: only security definer RPCs read it (D-08).';
comment on column public.words.word is 'Uppercase, with accents, as shown at the end of the game; space and hyphen allowed (D-13).';
comment on column public.words.normalized is 'Accent-free form used to match A–Z key presses (D-13).';
comment on column public.words.hints is 'Exactly 3 hints, vaguest to clearest (D-15).';

create index words_active_difficulty_idx on public.words (difficulty) where active;
create index words_category_idx on public.words (category_id);

-- ---------------------------------------------------------------------------
-- Players (D-19) and games (D-18)
-- ---------------------------------------------------------------------------
create table public.profiles (
  user_id uuid primary key references auth.users (id) on delete cascade,
  total_points integer not null default 0 check (total_points >= 0),
  level smallint not null default 1 references public.level_config (level),
  created_at timestamptz not null default now()
);
comment on table public.profiles is 'One row per auth user, guests included (D-19). Points and level are written only by RPCs.';

create table public.games (
  id bigint generated always as identity primary key,
  user_id uuid not null references public.profiles (user_id) on delete cascade,
  word_id bigint not null references public.words (id),
  status text not null default 'in_progress' check (status in ('in_progress', 'won', 'lost')),
  guessed_letters text[] not null default '{}',
  wrong_count smallint not null default 0 check (wrong_count >= 0),
  hints_used smallint not null default 0 check (hints_used between 0 and 3),
  points integer check (points >= 0),
  started_at timestamptz not null default now(),
  finished_at timestamptz,
  constraint games_finished_at_matches_status check ((status = 'in_progress') = (finished_at is null)),
  constraint games_points_match_status check ((status = 'in_progress') = (points is null))
);
comment on table public.games is 'Games per player. Closed to clients: state is returned only by RPCs (D-08).';

create unique index games_one_in_progress_per_user on public.games (user_id) where status = 'in_progress';
create index games_user_word_idx on public.games (user_id, word_id);

-- Profile for every new auth user, anonymous ones included
create function public.handle_new_user()
returns trigger
language plpgsql
security definer
set search_path = ''
as $$
begin
  insert into public.profiles (user_id) values (new.id) on conflict (user_id) do nothing;
  return new;
end;
$$;
revoke execute on function public.handle_new_user() from public, anon, authenticated;

create trigger on_auth_user_created
  after insert on auth.users
  for each row execute function public.handle_new_user();

-- ---------------------------------------------------------------------------
-- Access ([R-SEC]): revoke the Supabase default grants, then grant back only reads
-- ---------------------------------------------------------------------------
alter table public.difficulty_points enable row level security;
alter table public.game_rules enable row level security;
alter table public.level_config enable row level security;
alter table public.categories enable row level security;
alter table public.words enable row level security;
alter table public.profiles enable row level security;
alter table public.games enable row level security;

revoke all on table
  public.difficulty_points, public.game_rules, public.level_config,
  public.categories, public.words, public.profiles, public.games
from anon, authenticated;
revoke all on all sequences in schema public from anon, authenticated;

grant select on table public.difficulty_points, public.game_rules, public.level_config, public.categories
  to anon, authenticated;
grant select on table public.profiles to authenticated;

create policy "difficulty_points readable by clients" on public.difficulty_points
  for select to anon, authenticated using (true);
create policy "game_rules readable by clients" on public.game_rules
  for select to anon, authenticated using (true);
create policy "level_config readable by clients" on public.level_config
  for select to anon, authenticated using (true);
create policy "categories readable by clients" on public.categories
  for select to anon, authenticated using (true);
create policy "profiles readable by their owner" on public.profiles
  for select to authenticated using (user_id = (select auth.uid()));
