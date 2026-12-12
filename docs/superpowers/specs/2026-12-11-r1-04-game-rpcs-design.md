# R1-04 Game RPCs — design

> **Date:** 2026-12-11 · **Backlog:** `ROADMAP.md` R1-04 · **Request:** `F-001` (app `P0-03` spec §6–§7) · **Status:** approved by the operator on 2026-12-11
> **Sources:** app decisions D-07, D-08, D-13, D-15…D-18 (`app-jogo-forca/.agents/ROADMAP.md` §8 `P0-01`); R1-02 design (`2026-12-11-r1-02-core-schema-design.md`); rules `[R-SEC]`, `[R-MIGR]`, `[R-TEST]`, `[R-DBTOAPP]`.

## 1. Intent
Let the app play a full ranked game against the database: start or resume, guess letters, buy hints, and get score and level when the game ends. The game runs in Postgres (D-08) because the app talks to Supabase directly and the database is the only trusted party: the client never sees the hidden word, never computes points and never writes a game row. The app's Game screen (R1-05) waits on this contract.

## 2. Goals, non-goals, anti-goals
- **Goals:** `start_or_resume_game()`, `guess_letter(p_game_id, p_letter)`, `use_hint(p_game_id)`, each returning the full visible game state; word pick by level mix without repeats (D-17); score (D-16) and never-decreasing level (D-17) applied on finish; one open game per player (D-18); stable error codes the app maps to pt-BR notices; a per-game minimum interval between actions; pgTAP proving allowed and denied paths.
- **Non-goals:** give-up RPC (operator: none in R1); word of the day and its ×2 multiplier (R2-03); rankings (R2-04); anti-farm beyond the per-game interval (revisit with R2-04); the word seed (R1-03, waits on `Q-01`).
- **Anti-goals:** any response, error message or hint that leaks an unrevealed letter, the word, its id or `normalized` while the game is in progress; any client path that writes `games` or `profiles` directly; a level going down; negative points.

## 3. Constraints
- Approach A of R1-02 stays: `words` and `games` have no client grants; only these functions touch them.
- Functions: `security definer`, `set search_path = ''`, fully qualified names, `auth.uid()` checked first; `revoke execute ... from public, anon` and `grant execute ... to authenticated` (guests are `authenticated` with `is_anonymous`, D-19; `anon` = no session). See `[R-ARCH]` grants lesson.
- Every change is a new migration; tests first (`[R-MIGR]`, `[R-TEST]`). Config values ship in the migration (D-11).

## 4. Approaches (operator picked A on 2026-12-11)
- **A — `jsonb` return + one private state builder (picked).** The three public RPCs validate, lock the game row (`select ... for update`), apply the action, and end with `private.game_state(game_id)`, the only code that builds the client view. `private` is a schema PostgREST does not expose. Keys in camelCase as the app proposed; nested `breakdown`/`profile` are natural; additive fields break nothing. Cost: the shape is not in the Postgres catalog — it lives in `PROJECT_CONTEXT.md` §8 and pgTAP checks the keys.
- **B — composite return type.** Rejected: `breakdown`/`profile` would still be `json` columns, and every new field means recreating the type and all three functions.
- **Rate limit (operator picked, 2026-12-11): minimum interval per game.** New column `games.last_action_at timestamptz` (null at creation) and `game_rules.min_action_interval_ms integer not null default 250`. `guess_letter` and `use_hint` reject an action less than that interval after `last_action_at`, then set it to `now()`. Alternatives rejected: a per-user event window (extra table and write per action), no limit in R1.

## 5. Schema change (one migration, additive)
- `alter table public.games add column last_action_at timestamptz;`
- `alter table public.game_rules add column min_action_interval_ms integer not null default 250 check (min_action_interval_ms >= 0);`
- `create schema private;` with `revoke all on schema private from public, anon, authenticated`.
- No contract the app already uses changes (B-001 tables keep their columns; `game_rules` only gains one).

## 6. Behaviour

### 6.1 `start_or_resume_game() → jsonb`
1. `auth.uid()` null → `JF001`.
2. If the caller has an `in_progress` game → return its state with `resumed: true`.
3. Otherwise pick a word (my call on the D-17 details):
   - draw the difficulty with weights `easy_pct`/`medium_pct`/`hard_pct` of the caller's `profiles.level`;
   - candidate = active word of that difficulty the caller never played (no `games` row with that `word_id`), random;
   - none → active unplayed word of any difficulty with weight > 0 at that level, random;
   - none (pool exhausted, D-17 allows repeats) → active word of the drawn difficulty the caller played least recently; then any active word;
   - no active word at all → `JF008`.
4. Insert the game; on a unique violation of `games_one_in_progress_per_user` (two concurrent starts) return the existing game instead. Return state with `resumed: false`.

### 6.2 `guess_letter(p_game_id bigint, p_letter text) → jsonb`
Checks, in this order: `JF001` not authenticated · `JF002` game missing or not the caller's (same code for both, no existence oracle) · `JF003` not `in_progress` · `JF004` letter not exactly one character `A`–`Z` after `upper(btrim())` (accented input rejected: the keyboard is A–Z, D-13) · `JF005` already in `guessed_letters` · `JF007` interval not elapsed.
Then: append the letter; if it is absent from `words.normalized`, `wrong_count + 1`. Won = every letter of `normalized` (spaces and hyphens excluded) is in `guessed_letters`; lost = `wrong_count >= max_errors`. On finish apply §6.4.

### 6.3 `use_hint(p_game_id bigint) → jsonb`
Checks: `JF001` · `JF002` · `JF003` · `JF006` `hints_used >= max_hints` of the caller's level · `JF007`. Then `hints_used + 1`. Hints are revealed in array order (vaguest first, D-15); at L4–L5 `max_hints = 2`, so the clearest one is never shown. No points change during the game; the cost is applied at the end.

### 6.3.1 `get_game(p_game_id bigint) → jsonb` (operator, 2026-12-11, after the final review)
Read-only, not rate limited: `JF001` · `JF002` (missing or not the caller's). Returns the game's state; a finished game also carries `profile {totalPoints, level, leveledUp}` (current profile; `leveledUp` stored in the new column `games.leveled_up` when the game ends) and `breakdown.total` read from `games.points`. Lets the app recover a response lost on the network (e.g. retry after `JF003`).

### 6.4 Finishing (inside the same transaction)
- Won: `base` = `difficulty_points.base_points`; `errorBonus` = `least(error_bonus × (max_errors − wrong_count), max_error_bonus)`; `hintPenalty` = `hint_cost × hints_used`; `total` = `greatest(base + errorBonus − hintPenalty, min_solved_points)`.
- Lost: `total` = 0; `breakdown` returns all four fields as 0 (my call: the app shows "0 pontos" without a misleading subtotal).
- `games.points = total`, `status`, `finished_at = now()`.
- `profiles.total_points += total`; `level = greatest(level, max(level_config.level where min_points <= total_points))`; `leveledUp` = new level > old level.

### 6.4.1 Config changes during a game (my call)
Rules are read live from `game_rules`, `level_config` and `difficulty_points` on every action, no per-game snapshot (D-11 lets the operator tune them): loss uses `>=`, `errorsLeft` and `hintsAvailable` are clamped at 0, and points use the values in force when the game ends. A mid-game change is rare; this keeps the schema small and no game can get stuck (there is no give-up RPC).

### 6.5 State (`private.game_state`) — keys
`gameId` · `status` · `masked` (one character per character of `word`: the original accented letter if its normalized letter was guessed, `_` otherwise; space and hyphen always shown) · `category` (name) · `difficulty` · `errorsLeft` (`max_errors` − `wrong_count`, ≥ 0) · `maxErrors` · `guessedLetters` (array of `{letter, hit}` in guess order) · `hintsShown` (texts, in order) · `hintsAvailable` (`max_hints` − `hints_used`, ≥ 0) · `hintCost`. Only when finished: `word`, `breakdown {base, errorBonus, hintPenalty, total}`, `profile {totalPoints, level, leveledUp}`. `start_or_resume_game` adds `resumed`. `profile`/`leveledUp` are returned only by the call that finished the game (a finished game is never resumed).

### 6.6 Error codes
Raised with a custom SQLSTATE (PostgREST returns it in `code`, HTTP 400) and an English `message`; the app maps the code, never the message.

| Code | Meaning | Raised by |
|---|---|---|
| `JF001` | not authenticated | all |
| `JF002` | game not found or not the caller's | guess, hint |
| `JF003` | game already finished | guess, hint |
| `JF004` | invalid letter | guess |
| `JF005` | letter already tried | guess |
| `JF006` | no hint left at this level | hint |
| `JF007` | too fast (rate limited) | guess, hint |
| `JF008` | no word available | start |

## 7. Tests (pgTAP, written before the migration)
Test words, categories and users are inserted inside each test transaction (no seed yet). Files: `supabase/tests/game_rpcs.test.sql` (behaviour) plus additions to `schema.test.sql`/`rls.test.sql` for the new columns and grants.
- **Allowed:** guest starts a game; second call resumes it (`resumed`); hit reveals all accented occurrences (`AÇAÍ` + `A` → `A_A_`); miss decrements `errorsLeft`; win computes the breakdown and raises `total_points` and level (`leveledUp`); loss scores 0; hints in order, cost applied at the end; L4 caller gets 2 hints max; no-repeat pick, then repeat when the pool is exhausted; mix weights respected for a 100 % level (e.g. L1 never draws `hard`).
- **Denied:** `anon` cannot execute any RPC; each `JF00x` raised in its case; user B gets `JF002` on A's game; `JF007` when acting twice within the interval; clients still cannot select `games`/`words` or execute `private.*`.
- **Leak check:** in-progress state has no `word`, the `masked` string has no unrevealed letter, and no key carries `word_id` or `normalized`.

## 8. Delivery and validation
- One migration `<ts>_game_rpcs.sql`; local `supabase db reset && supabase test db` green → push to `dev` (operator confirms the CLI prompt) → `supabase test db --remote` green.
- Docs in the same change: `PROJECT_CONTEXT.md` §5, §6, §7, §8 (contract), §10; `F-001` → `done on YYYY-MM-DD (LOGS.md §2)`; `B-002` to the app with the final contract (`[R-DBTOAPP]`).
- Until R1-03 the `dev` project has no words: `start_or_resume_game` answers `JF008` there; the app can still integrate against error handling, and full play needs the seed.

## 9. Left to the builder
Function and helper internals; index names; exact pgTAP plan counts; how randomness is made testable (e.g. a private pick function the tests call with a fixed difficulty, or `setseed`); English error message texts.
