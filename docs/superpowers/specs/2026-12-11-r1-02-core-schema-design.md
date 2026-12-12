# R1-02 Core schema + RLS — design

> **Date:** 2026-12-11 · **Backlog:** `ROADMAP.md` R1-02 · **Status:** approved by the operator on 2026-12-11
> **Sources:** app decisions D-07, D-08, D-13…D-19 (`app-jogo-forca/.agents/ROADMAP.md` §8 `P0-01`); rules `[R-SEC]`, `[R-MIGR]`, `[R-TEST]` (`.agents/AGENTS.md`).

## 1. Intent
Have the database ready before the app finishes its mockups (`P0-02`), so the app only has to connect once its spec (`P0-03`) is done. The game rules that shape tables are already decided; the mockups only shape screens. The database is the security boundary (no own backend, D-03): the hidden word must never reach the client before the game ends (D-08).

## 2. Goals, non-goals, anti-goals
- **Goals:** tables for words, categories, profiles, games and tunable config (D-16/D-17); RLS on every table; profile created for every auth user, guest included (D-19); one open game per player (D-18); pgTAP tests proving allowed and denied access.
- **Non-goals (other items):** game RPCs and score/level computation (R1-04); the ~300-word seed (R1-03, waits on app `Q-01`); nickname, word of the day, rankings, account deletion (R2); guest → Google linking config (R2-01).
- **Anti-goals:** any path where a client reads `words.word`, `words.hints`, `words.normalized` or a game's `word_id` while the game is in progress; any client write on games, points or level.

## 3. Constraints
- Supabase Postgres 17 (local `config.jsonc`), Supabase CLI 3.6.0 via `npx`; every change is a new migration (`[R-MIGR]`).
- Config values are product decisions: they ship in the migration (same in `dev` and `prod`, D-11), not in `seed.sql`.
- Validation needs Docker (`supabase db reset && supabase test db`); not installed yet — see §8.

## 4. Approaches (operator picked A on 2026-12-11)
- **A — RPC-only access to game data (picked).** `words` and `games` have no client grants and no policies; the app gets game state only from RPC results. Clients read directly only their own profile and the config/category tables. Smallest attack surface; cost: each new screen needing game data needs an RPC or view.
- **B — RLS reads + RPC writes.** Clients select their own games directly. Rejected: secret columns would need a split table or column grants — more places to get wrong in the only security layer.
- **Guess storage (my call):** guessed letters and used hints as array columns on `games`, not a row per guess (≤ 26 letters; one write per guess).

## 5. Schema (decided parts)
All tables in `public`, RLS enabled. Free-text enums are `text` + `check` (my call: easier to extend than Postgres enums).

| Table | Columns (key ones) | Notes |
|---|---|---|
| `categories` | `id smallint identity pk`, `name text unique not null` | pt-BR names (D-14); list from app `Q-01` |
| `words` | `id bigint identity pk`, `word text not null unique` (uppercase, with accents), `normalized text generated always as (translate(word, 'ÁÀÂÃÄÉÈÊËÍÌÎÏÓÒÔÕÖÚÙÛÜÇÑ', 'AAAAAEEEEIIIIOOOOOUUUUCN')) stored`, `category_id fk`, `difficulty text check in ('easy','medium','hard')`, `hints text[] not null check (cardinality(hints) = 3)` (vaguest → clearest, D-15), `active boolean default true`, `created_at` | `word` check: only `A–Z`, accented vowels, `Ç`, `Ñ`, space, hyphen (D-13); `normalized` drives letter matching |
| `game_rules` | single row (`id boolean pk default true check (id)`): `max_errors 5` (D-07), `error_bonus 3`, `max_error_bonus 15`, `hint_cost 5`, `min_solved_points 1`, `daily_multiplier 2` (D-16) | tunable without an app release |
| `difficulty_points` | `difficulty text pk`, `base_points int` — easy 10 · medium 20 · hard 30 (D-16) | |
| `level_config` | `level smallint pk` 1–5, `min_points int` (0·100·300·700·1500), `easy_pct`, `medium_pct`, `hard_pct` (check sum = 100), `max_hints smallint` (3 for L1–L3, **2 for L4–L5**) | D-17; operator decided 2026-12-11: from L4 the clearest hint is not offered |
| `profiles` | `user_id uuid pk fk auth.users on delete cascade`, `total_points int default 0 check ≥ 0`, `level smallint default 1 fk level_config`, `created_at` | created by an `after insert on auth.users` trigger (`security definer`, `search_path = ''`), guests included (D-19); nickname comes in R2-02 |
| `games` | `id bigint identity pk`, `user_id uuid fk profiles on delete cascade`, `word_id bigint fk words`, `status text check in ('in_progress','won','lost')`, `guessed_letters text[] default '{}'`, `wrong_count smallint default 0`, `hints_used smallint default 0`, `points int` (null until finished), `started_at`, `finished_at` | partial unique index `(user_id) where status = 'in_progress'` (D-18); index `(user_id, word_id)` for the no-repeat pick (D-17) |

## 6. Access (RLS matrix → `PROJECT_CONTEXT.md` §7)
- `revoke all` on every table from `anon` and `authenticated`, then grant back only `select` where listed (Supabase grants all by default; RLS alone is not relied on).
- `profiles`: `select` for `authenticated` where `user_id = (select auth.uid())`. No insert/update/delete.
- `categories`, `game_rules`, `difficulty_points`, `level_config`: `select` for `anon` and `authenticated` (no secrets; the app can show rules/levels).
- `words`, `games`: no grant, no policy → denied to every client role. Only `security definer` functions (R1-04) touch them.

## 7. Tests (pgTAP, written before the migration)
- Structure: tables/columns exist; RLS enabled on all six tables; config rows match D-16/D-17 values.
- Constraints: `normalized` strips accents (`AÇAÍ` → `ACAI`); 2 or 4 hints rejected; invalid characters rejected; second `in_progress` game for the same user rejected; `level_config` percentages sum to 100.
- Trigger: inserting an auth user (guest) creates a profile with 0 points, level 1.
- Access, allowed: user A selects own profile; anon/authenticated select config.
- Access, denied: anon selects no profile; user A does not see B's profile; authenticated cannot update own `total_points`; anon/authenticated get permission denied on `words` and `games` (select and insert).

## 8. Delivery and validation
- Files: `supabase/tests/schema.test.sql`, `supabase/tests/rls.test.sql`, one migration `<ts>_core_schema.sql`.
- Validation (`supabase db reset && supabase test db`) is **blocked until Docker Desktop is installed**; files may be written before, but R1-02 is only `[x]` after green locally and pushed to `dev` (`[R-ENV]`, AGENTS §6.2).
- Docs in the same change: `PROJECT_CONTEXT.md` §5, §7, §10; no `B-NNN` yet (no RPC contract; R1-04 opens it).

## 9. Left to the builder
Index and constraint names; column defaults for timestamps (`now()`); exact pgTAP plan counts; comments on tables/columns.
