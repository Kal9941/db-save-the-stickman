# PROJECT_CONTEXT.md — Master Architecture and Domain Context · db-save-the-stickman

> **Updated:** 2026-12-23 · Working rules: `AGENTS.md` · Status, backlog and queues: `ROADMAP.md` · History: `LOGS.md`.
> **How to read:** hot up to `<!-- end-hot -->` (§1–§5) plus §10.0 `[HOT]`; the rest is cold, opened on demand through the **Map** below. Numbering preserved.

## Reading map (on demand)
> **Hot** = §1–§5 + §10.0 (index, `[HOT]`). **Cold** = §6–§9 and §10.1+; open with `Grep` (table, RPC, policy).

| Section (cold) | What it answers | Read when |
|---|---|---|
| §6 Business rules in SQL | how D-xx decisions are enforced (score, levels, daily word, resume) | the task touches that rule |
| §7 RLS matrix | per table: who can select/insert/update/delete | any policy change; an `F`/`S` about access |
| §8 Contracts per RPC `[ROUTE]` | parameters, return, errors (`errcode`), auth requirement | **always** before changing an RPC; the app and the suite read it here |
| §9 Environments and test data | `local` × `dev` × `prod`; fixed test words and accounts for the suite | `S-NNN`; seed changes; pushing to a remote |
| §10.1+ Inventory | each migration and test file and what it covers | duplicates before creating; impact of a change |

---

## 1. Overview and Canonical Count
Supabase database of the hangman game (`app-save-the-stickman`): schema, RLS, game logic in `security definer` RPCs, versioned pt-BR word seed. No own backend: the app talks to Supabase directly, so this repo is the security boundary (`AGENTS.md` `[R-SEC]`). Product decisions: `app-save-the-stickman/.agents/ROADMAP.md` §8 `P0-01`.

| Area | Qty | Scope | Notes |
|---|---|---|---|
| Migrations | 27 (2 private) | `supabase/migrations` | R1-02 core schema · R1-04 game RPCs · F-002 words_solved · R1-03 words · S-001 QA players · R2 nickname · R2 daily · R2 rankings · R2 daily unavailable · R4 streak + weekly · S-003 QA streak helpers · F-010 nickname filter · S-004 QA email helpers · word batch 2 · F-011 nickname changes · F-012 ranking periods · S-005 QA nickname changes · S-006 QA clear nickname · F-013 monthly level · public hardening · F-014 min app version · F-015 delete_my_account · Q-03 drop QA email helpers · S-007 QA disposable account · S-008 QA ranking turns · F-017 nickname reports · S-009 QA nickname reports — the first 26 applied locally, on `dev` and on `prod` (2026-12-23); S-009 locally and on `dev`, not on `prod`. The 2 word-pool migrations (R1-03, batch 2) are private: git-ignored, kept locally, applied like the others |

| Test type | Qty | Scope | Notes |
|---|---|---|---|
| pgTAP | 512 | `supabase/tests` | `schema` 32 · `rls` 21 · `game_start` 17 · `game_guess` 35 · `game_hint` 17 · `game_get` 10 · `words` 7 (private) · `qa_players` 24 · `nickname` 41 · `daily` 29 · `ranking` 18 · `ranking_periods` 20 · `streak` 30 · `qa_streak` 12 · `qa_email` 5 (removal check) · `monthly_level` 21 · `anti_farm` 17 · `app_version` 8 · `account_deletion` 17 · `nickname_reports` 60 · `qa_disposable` 24 · `qa_turns` 16 · `qa_reports` 31 — 512 green locally and on `dev` (2026-12-23) |
| `node:test` | 27 | word tooling: `supabase/words/lib.test.js` | `node --test supabase/words/lib.test.js` (a directory argument fails on Node 26) |
| **Total tests** | **539** | | <!-- R-COUNT --> |

---

## 2. Technology Stack
- Supabase (Postgres 17, region sa-east-1, Auth with anonymous + Google providers, PostgREST RPC), Supabase CLI (migrations, local stack on Docker), pgTAP (`supabase test db`).

---

## 3. Directory Structure
```text
db-save-the-stickman/
├── .agents/          ACF memory + generic skills + lint + check-private.sh (public-repo privacy check)
├── .github/workflows/ ci.yml (pgTAP + node:test) · keep-alive.yml (reads `game_rules` on `dev` and `prod` every other day, against the free-plan pause)
├── .agents/skills/request-monitor/  ACF queue watch (§6.4 of AGENTS.md)
└── supabase/         (R1) config.jsonc, migrations/, seed.sql, tests/
```

---

## 4. Environment Variables and Configuration
- Supabase CLI login and linked project ref are the operator's (never committed); `.env` / `supabase/.env` git-ignored. Service-role key never in the repo.
- GitHub repository secrets for `keep-alive.yml`: `DEV_SUPABASE_URL`, `DEV_SUPABASE_ANON_KEY`, `PROD_SUPABASE_URL`, `PROD_SUPABASE_ANON_KEY`. GitHub disables scheduled workflows of a public repo after 60 days without repository activity: re-enable it in the Actions tab.

---

## 5. Architecture
- Tables in `public` with RLS on; **approach A** (operator, 2026-12-11): `words` and `games` closed to every client role, game state only from `security definer` RPCs with `search_path = ''`; clients read their own `profiles` row and the config tables. Design: `docs/superpowers/specs/2026-12-11-r1-02-core-schema-design.md`.
- R1-02 tables: `categories`, `words` (`normalized` generated, 3 hints), `difficulty_points`, `game_rules` (single row), `level_config` (`max_hints` 3 → 2 from L4), `profiles` (trigger on `auth.users`), `games` (one `in_progress` per user). R1-04 (2026-12-11): RPCs `start_or_resume_game`, `guess_letter`, `use_hint`, `get_game` (`jsonb` from `private.game_state`, helpers in schema `private`). R2 (2026-12-13, `F-004`..`F-007`): `profiles.nickname`/`has_open_game`, `games.kind`/`daily_date`, `daily_words`, `private.blocked_terms`; RPCs `set_nickname`, `start_daily`, `daily_status`, `get_ranking`. Design: `docs/superpowers/specs/2026-12-13-r2-db-design.md`. F-014/F-015 (2026-12-20): `game_rules.min_version_code`, RPC `delete_my_account`. F-017 (2026-12-23): `profiles.public_ref`/`nickname_removed`, 4 `private` moderation tables, RPCs `report_nickname`, `hide_player`, `show_player`.

---

<!-- end-hot -->

# On-demand sections (cold) — open through the Map; §10.0 is the only hot block below this point

## 6. Business rules in SQL
- D-07/D-16: `game_rules` (5 errors, +3 per error left up to 15, hint −5, solved ≥ 1, daily ×2) and `difficulty_points` (10/20/30); computed by `private.score_breakdown` when the game ends (loss = all zeros), stored in `games.points`; profile level = `greatest(old, level for total_points)`, recorded in `games.leveled_up`. Rules are read live on every action (loss is `wrong_count >= max_errors`, counters clamped at 0).
- Anti-farm (public hardening, operator 2026-12-18): a won game scores 0 and `breakdown` gains `noScore` when `too_fast` (lasted < `game_rules.min_scored_game_ms`, 3000; normal and daily — a daily keeps its streak day, not the milestone bonus), `repeat` (normal game on a word the player already won with points, any kind) or `daily_cap` (the player already has `game_rules.max_scored_games_per_day`, 50, normal games scored this BRT day). Zeroed parts: base/errorBonus/hintPenalty/total 0. Stored in `games.no_score`, so `get_game` rebuilds it; a 0-point win never burns its word.
- R1-04 rate limit (operator 2026-12-11): `game_rules.min_action_interval_ms` (250) between guesses/hints on the same game, from `games.last_action_at` with `clock_timestamp()` → `JF007`.
- D-17 pick (`private.pick_word`): difficulty drawn by the level mix → unplayed word of it → unplayed of any difficulty allowed at the level → least recently played of the drawn difficulty → any active word; none → `JF008`.
- D-13: `words.normalized` = `translate()` of the accented uppercase word; key presses match against it.
- D-15/D-17: 3 hints per word; `level_config.max_hints` = 3 (L1–L3), 2 (L4–L5, clearest hint withheld — operator 2026-12-11).
- F-013 monthly level (D-52): from `game_rules.monthly_level_from` (2027-01-01 BRT) `profiles.level` = band of `profiles.month_points` (games finished since 00:00 BRT of day 1, same sum as `get_ranking('monthly')`), same thresholds; before it, level from `total_points` (lifetime, never reset). Level never drops within a month. `private.sync_month` resets a stale month (month_points 0, level 1 once active) in `start_or_resume_game`, `finish_game`, `get_game`, `set_nickname`; `pg_cron` job `reset-month-points` (`0 3 * * *` UTC = 00:00 BRT) runs `private.reset_months()` for every profile, so the owner's `select` never shows last month. A game counts for the month it finishes in; its difficulty stays the one drawn at start.
- D-18 / D-20: one open game **per kind** (`games_one_in_progress_per_kind` on `(user_id, kind)`); one daily game per player and BRT day (`games_one_daily_per_day`).
- D-20 word of the day: chosen lazily by the first `start_daily`/`daily_status` of a BRT date (`private.brt_today()`), random active non-test medium word never used as daily; stored in `daily_words` and excluded from every normal draw path (operator 2026-12-13). Daily total = normal total × `daily_multiplier`, counts for points, level, `words_solved`. Day turn is lazy: `guess_letter`/`use_hint` on a past day's open daily game → `JF011`; `start_daily`/`daily_status`/`get_game` store it as lost, 0 pts (`private.expire_stale_daily`).
- D-23 nickname: trimmed, `^[A-Za-z0-9._]{3,16}$`, unique on `lower(nickname)`, refused (`JF014`) by `private.is_blocked_nickname`: key = lowercase, no accents, no `.`/`_`, leet `0→o 1→i 3→e 4→a 5→s 7→t` (`private.nickname_key`); each `private.blocked_terms` term is a pattern where every letter may repeat (`porra` → `p+o+r+r+a+`, never reduced to `pora`); `whole_only` terms (short ones, or common inside ordinary words: `puta`, `dick`) match only the whole nickname with non-letters removed (F-010, 2026-12-17; existing nicknames not re-checked); non-anonymous callers only (`auth.users.is_anonymous` via `private.is_anonymous`).
- D-22/D-35 rankings: only players with a nickname are listed and counted; daily = today's won daily games by errors → hints → finish time; overall = points desc → words solved desc → account age; weekly (F-009) = points of games finished since Monday 00:00 BRT (`private.brt_week_start`, all kinds) desc → words solved in the week desc → account age.
- F-009 streak: consecutive BRT days with the daily game won; each finished daily game stores a snapshot `games.streak_days`/`streak_bonus` (yesterday's won snapshot + 1, a loss or expiry = 0); bonus from `streak_milestones` (3/7/15/30) then `game_rules.streak_repeat_bonus` every `streak_repeat_days` (60, 90…), added to `points` after the ×2; current streak = today's finished game, else yesterday's won one (`private.current_streak`).
- F-017 nickname reports (D-60): a nickname is compared by `lower()`; 3 different reporters of the same player + nickname → `private.reported_nicknames.state` `review` (stored, so it survives a reporter leaving); limit 20 new reports per account and BRT day; an approved nickname never goes to review again, whoever uses it; a refused one is erased from whoever uses it and blocked through `private.blocked_nicknames` (whole name by `private.nickname_key`: case, `.`/`_` and leet ignored), part of `private.is_blocked_nickname`. The next choice is free because the nickname is null.
- F-004: `profiles.has_open_game` = a normal game is in progress (set by `start_or_resume_game`, cleared by `finish_game`/`qa_reset_player`).
- D-19: `handle_new_user` trigger creates a profile for every auth user, anonymous included.

## 7. RLS matrix
| Table | anon | authenticated (guest) | authenticated (Google) | Notes |
|---|---|---|---|---|
| `difficulty_points`, `game_rules`, `level_config`, `categories`, `streak_milestones` | select | select | select | no writes by clients |
| `profiles` | — | select own row | select own row | written only by trigger/RPCs; `words_solved` (F-002), `nickname` (F-005), `has_open_game` (F-004), `nickname_changes_left` (F-011), `month_points` / `month_start` (F-013), `public_ref` / `nickname_removed` (F-017) included |
| `daily_words` | — | — | — | RLS on, no grant (F-006) |
| `words` | — | — | — | no grant, no policy (approach A) |
| `games` | — | — | — | no grant, no policy; state via RPCs (R1-04) |
| RPCs `start_or_resume_game`, `guess_letter`, `use_hint`, `get_game` | — | execute | execute | `security definer`; caller = `auth.uid()` |
| RPCs `set_nickname`, `start_daily`, `daily_status`, `get_ranking`, `ranking_unseen_turns`, `mark_turns_seen`, `ranking_history` | — | execute → `JF015` | execute | non-anonymous only (R2) |
| RPCs `report_nickname`, `hide_player`, `show_player` | — | execute → `JF015` | execute | non-anonymous only (F-017) |
| `private.hidden_players`, `reported_nicknames`, `nickname_reports`, `blocked_nicknames`, view `nickname_review_list` | — | — | — | RLS on, no grant; operator only, SQL editor (F-017) |
| schema `private` (helpers) | — | — | — | no usage, no execute; not exposed by PostgREST |

## 8. Contracts per RPC `[ROUTE]`
| `[ROUTE]` | Contract (params → return · errors) | Source (item/`F`) |
|---|---|---|
| `start_or_resume_game()` | normal games only (never returns a daily game) → `GameState` + `resumed boolean` · `JF001`, `JF008` | R1-04 · `F-001` · `F-006` |
| `guess_letter(p_game_id bigint, p_letter text)` | one letter A–Z (trimmed, case-insensitive) → `GameState`; finished adds `profile` · `JF001`–`JF005`, `JF007`, `JF011` (daily of a past day) | R1-04 · `F-001` |
| `use_hint(p_game_id bigint)` | → `GameState` with the next hint appended · `JF001`–`JF003`, `JF006`, `JF007`, `JF011` | R1-04 · `F-001` |
| `get_game(p_game_id bigint)` | not rate limited; first stores the caller's stale daily games as lost → `GameState`; finished adds `profile` · `JF001`, `JF002` | R1-04 (lost-response recovery) · `F-006` |
| `set_nickname(p_nickname text)` | non-anonymous → `{totalPoints, level, wordsSolved, nickname, nicknameChangesLeft, monthPoints}`; the first nickname and the same one again (ignoring case) are free, any other change spends 1 of `profiles.nickname_changes_left` (default 1; `private.credit_nickname_change(user)` +1 for R6-07, not callable by clients) · `JF001`, `JF012` format, `JF013` taken, `JF014` not allowed (filter: §6 D-23), `JF015` guest, `JF019` no change left (checked after format and filter; a refused name spends nothing) | `F-005` · `F-010` · `F-011` |
| `start_daily()` | non-anonymous; today's daily game: resumes the open one, returns the finished one, or creates it (a QA account with `test_players.daily_word` gets that test word, S-003) → `GameState` (`kind` = `daily`) + `resumed` · `JF001`, `JF008`, `JF015` | `F-006` |
| `daily_status()` | non-anonymous → `{state: available\|unavailable\|in_progress\|done, gameId, errorsLeft, won, points, position, word, streak, nextMilestone, nextBonus}` (`unavailable` = no daily word today and none left in the pool; `word`, `won`, `points`, `position` only when `done`; `position` null without nickname or when lost; `streak` = current streak, `nextMilestone`/`nextBonus` = first milestone at or above `streak + 1`) · `JF001`, `JF015` | `F-006` · `F-009` |
| `get_ranking(p_kind text, p_limit integer default 50)` | non-anonymous; `p_kind` `daily`/`weekly`/`monthly` (+ `overall` = all-time, kept for older APKs), `p_limit` 1–100 → `{rows, me}`, row `{position, nickname, totalPoints, ref, status}` (F-017: `ref` = random uuid of the player, never the auth user id; `status` `visible` \| `hidden` (by the caller, wins) \| `review`; `nickname` null unless `visible`; the own row is always `visible`); daily/weekly/monthly = sum of `games.points` of every game finished since 00:00 BRT of the day / Monday / day 1, ties → who reached the total first (last game that added points), then account age; `me` = `{position, nickname, totalPoints, nicknameRemoved}`, `position` null when not ranked, `nickname` null without one, `nicknameRemoved` true from the operator's refusal until a new nickname is saved · `JF001`, `JF015`, `JF016` | `F-007` · `F-009` · `F-012` · `F-017` |
| `report_nickname(p_ref uuid, p_nickname text)` | non-anonymous; hides the player for the caller and reports the nickname the caller saw (case ignored) → no result; a repeat succeeds and counts nothing; when an error is raised nothing is hidden · `JF001`, `JF015`, `JF022` nickname changed or player gone, `JF023` own row, `JF024` 20 new reports today | `F-017` |
| `hide_player(p_ref uuid)` · `show_player(p_ref uuid)` | non-anonymous, idempotent → no result · `JF001`, `JF015`, `JF022` player gone, `JF023` own row | `F-017` |
| `ranking_unseen_turns()` · `mark_turns_seen(p_period text, p_period_start date)` · `ranking_history(p_period text)` | non-anonymous, caller only; closed periods snapshotted lazily on the first call after a 00:00 BRT boundary (from games finished before it), reported only for periods closed after F-012 shipped · unseen: `[{period, periodStart 'YYYY-MM-DD', position, points, players}]` oldest first · mark: that turn and older ones of the same period, no result · history: `{rows: [{periodStart, position, points, players}] newest first (30 days / 12 weeks / 12 months), best: same shape or null (best position among the rows, earliest on ties)}` · `JF001`, `JF015`, `JF016` bad period | `F-012` |
| `qa_reset_player(p_total_points integer)` | QA accounts only (`private.test_players`): sets own `total_points` (level follows), `words_solved` 0, deletes own games so the word list restarts, `nickname_changes_left` back to 1 (S-005), `month_points` = the same points (F-013) → `{totalPoints, level, wordsSolved, monthPoints}` · `JF001`, `JF009`, `JF010` | S-001 · S-005 |
| `qa_set_nickname_changes(p_left integer)` | QA accounts only: sets own `nickname_changes_left` (0–100; 0 reaches the paid dialog) → the new value · `JF001`, `JF009`, `JF020` | S-005 |
| `qa_clear_nickname()` | QA accounts only: sets own nickname to null (the next `set_nickname` is a free first choice) → no result · `JF001`, `JF009` | S-006 |
| `qa_recreate_account()` | the QA account listed in `private.qa_disposable_accounts` only: deletes its disposable account if it still exists and creates it again (new user id, fresh profile, email confirmed, **same password as the caller**) → `{email, hadUser, hadProfile}`, the last two about **before** the call (both `false` = the deletion worked) · `JF001`, `JF009` not listed, `JF021` misconfigured | S-007 |
| `qa_seed_turns(p_weekly boolean default false)` | QA accounts only: makes yesterday's closed daily period unseen for the caller (position 1, 120 points) and, with `true`, last week's too (position 1, 340 points); any other unseen turn of the caller is marked seen; repeatable; no other player's snapshot changes → same list as `ranking_unseen_turns` · `JF001`, `JF009` | S-008 |
| `qa_seed_reports(p_state text default 'visible')` | QA accounts only; recreates the target player `qa_alvo_denuncia` (500 points today, no reports; new `ref` on each call) → `{state, target: {nickname, ref}, me: {nickname, nicknameRemoved}}`. `visible` = clean target · `review` = target reported by 3 QA reporters · `refused` = clean target and the caller's nickname removed as `private.refuse_nickname` leaves it, without blocking the name. The caller gets one 10-point game a day when it has no points today (rankings only, profile totals unchanged) and, except in `refused`, a `qa_...` nickname when it has none · `JF001`, `JF009`, `JF013` a real player uses the target nickname, `JF025` invalid state | S-009 |
| `qa_seed_streak(p_days integer)` | QA accounts only: replaces the caller's daily games before today with `p_days` (0–365) won ones on the days before today (streak snapshots 1..N, 0 points; today's game kept) → `{streak, nextMilestone, nextBonus}` · `JF001`, `JF008`, `JF009`, `JF017` | S-003 |
| `delete_my_account()` | signed-in caller, guest or linked (`authenticated`; never the anon key alone) → `true` when the account was deleted, `false` when it was already gone (stale session). Deletes the `auth.users` row of `auth.uid()`; everything cascades from it: Auth identities/sessions/refresh tokens, `profiles` (nickname, points, level), `games`, `ranking_snapshots` (history), `test_players`. Closed ranking periods stay (other players' positions are not renumbered). After it the app signs out and starts as a new guest · `JF001` | F-015 · R2-05 · D-50 |
| table `public.game_rules`, column `min_version_code` (integer, ≥ 1) | read with `select min_version_code from game_rules` (single row; `anon` and `authenticated`) → the lowest Android `versionCode` allowed to play; below it the app blocks with "Atualize o app". `1` on `dev`/`prod` (nobody blocked). Changed only by the operator/db (migration or SQL editor); clients cannot write it | F-014 · D-37/D-48 |

- **`GameState` (jsonb):** `gameId` · `kind` (`normal`/`daily`, F-006) · `status` (`in_progress`/`won`/`lost`) · `masked` (`_` per hidden letter, accented letters when revealed, space/hyphen always shown) · `category` · `difficulty` · `errorsLeft` · `maxErrors` · `guessedLetters` (`[{letter, hit}]` in guess order) · `hintsShown` (texts in order) · `hintsAvailable` · `hintCost`; finished only: `word`, `breakdown {base, errorBonus, hintPenalty, total}` (+ `dailyMultiplier`, `streakDays`, `streakBonus` on daily games, F-009; `total` = multiplied total + `streakBonus`); `profile {totalPoints, level, leveledUp, wordsSolved, monthPoints}` from the finishing call and from `get_game` (`wordsSolved` = won games, F-002).
- **Errors** (SQLSTATE in PostgREST `code`, HTTP 400; map the code, never the message): `JF001` not authenticated · `JF002` game not found or not the caller's · `JF003` game finished · `JF004` invalid letter · `JF005` letter already tried · `JF006` no hint left · `JF007` too fast · `JF008` no word available · `JF009` not a test player · `JF010` invalid points · `JF011` daily game expired · `JF012` nickname invalid · `JF013` nickname taken · `JF014` nickname not allowed · `JF015` login required (guest) · `JF016` invalid ranking argument · `JF017` invalid streak days (QA) · `JF018` retired 2026-12-20 (QA email helpers removed, Q-03) · `JF019` no nickname changes left · `JF020` invalid nickname changes (QA) · `JF021` disposable account misconfigured (QA) · `JF022` nickname changed or player gone · `JF023` not allowed on the own row · `JF024` daily report limit · `JF025` invalid report state (QA).
- Design: `docs/superpowers/specs/2026-12-11-r1-04-game-rpcs-design.md` · R2: `docs/superpowers/specs/2026-12-13-r2-db-design.md`.

## 9. Environments and test data
- Decided (P-05, operator 2026-12-11): region sa-east-1; `dev` created now (`jogo-forca-dev`, linked to this repo 2026-12-11), `prod` near R2. `dev` project (development + Appium, seeded fixed words) and `prod` project; local stack for tests.
- `prod` (`jogo-forca-prod`, sa-east-1, created by the operator 2026-12-17): all 12 migrations applied 2026-12-17 (repo `7fb134b`) through a temporary link (the repo stays linked to `dev`); no `seed.sql`, no `supabase/dev/*` script: 300 active words (900 after word batch 2, 2026-12-18: 14 migrations, read-only check), 0 `test_only` words, empty `private.test_players`, RLS on every `public` table (read-only check). Auth providers, the Google OAuth clients and the app's `prod` keys are the operator's, in the dashboard; never in the repo. Checked 2026-12-17 (`/auth/v1/settings`): anonymous on, Google on, email provider on — required by app `R5-03` (D-42, email + password linked to the guest, 6-digit code; no db change: the converted user keeps its id and `private.is_anonymous` turns false); anon role without a session gets 401 on RPCs.
  - 2026-12-23: all 26 migrations (S-007, S-008, F-017; operator request); read-only check: in sync, QA allow-lists empty, distinct `ref` per profile, RLS and grants of F-017 right; no pgTAP on `prod`.
  - 2026-12-21: 23 migrations, all but S-007 and the later S-008 (`db push --remote=<ref>`, no relink needed). Future migrations: `dev` first, `prod` only when the operator asks (`[R-ENV]`).
- **Dropped 2026-12-20 (operator, `F-016`, `B-014`): email + password login hidden in the app (D-56), players link with Google only; Email provider stays **on in `dev` with sign-ups off** (QA account password sign-in, D-36; no SMTP), **off on `prod`** after checking no real email user.**
  - Former setup — Email Auth on `dev` (operator, 2026-12-18; app `R5-03`, `B-010`): custom SMTP = Gmail account dedicated to the game; confirmations on; OTP 6 digits; resend 60 s; password min. 8 + lower/upper/digit/symbol (operator decision: keep it; the app validates it before the code); templates "Change Email Address" / "Reset Password" send `{{ .Token }}`. QA addresses for `S-004`: that account with plus addressing, pattern only in git-ignored `supabase/dev/s004_qa_emails.local.sql`. `prod`: same setup by the operator 2026-12-18 (checked read-only with `config diff --remote` and `/auth/v1/settings`: same SMTP account and sender, confirmations on, 60 s, 6 digits, min. 8 + 4 classes, anonymous/email/Google on; templates and email rate limit not readable by the CLI); no QA allow-list on `prod`.
- Word pool on `dev` and `prod` (R1-03 2026-12-12 + word batch 2 2026-12-18): 900 active words, 10 categories × 30 easy/30 medium/30 hard; sources `supabase/words/r1-words.json` + `batch2-words.json` (disjoint, also from `practice-words.json`). Game tests deactivate it inside their transaction and use their own fixtures.
- Fixed test words and accounts for the suite (S-001, `dev` only, script `supabase/dev/s001_qa_players.sql`): category `Teste QA`, `test_only` words in this order for the QA account: `BALÃO` (easy, Ã; hints 'Objeto de festa' · 'Enche-se de ar ou gás' · 'Estoura se apertar demais'), `PORTA-RETRATO` (medium, hyphen; 'Fica em cima da estante' · 'Tem moldura e vidro' · 'Guarda uma foto de família'), `PÃO DE MEL` (hard, spaces + Ã; 'Doce de padaria' · 'Coberto de chocolate' · 'Leva mel e especiarias na massa'). QA account: email/password user on `dev` (credentials only in the suite's `env.local.json`). Each run: `rpc qa_reset_player(p_total_points)` first (e.g. 99: level 2 at 100; thresholds 100 · 300 · 700 · 1500 in `public.level_config`), then play; the list restarts after every reset.

- Streak for the suite (S-003, `dev`, 2026-12-15): the QA account's daily game is always `PORTA-RETRATO` (`test_players.daily_word`, same hints as above), never the shared daily word; `rpc qa_seed_streak(N)` gives `daily_status.streak` = N before today is played (N = 2 → a win today reaches day 3, +10); `qa_reset_player` clears it.
- Ranking turn cards for the suite (S-008, `dev`): signed in as the QA account, `rpc qa_seed_turns` (daily alone) or `{"p_weekly": true}` (daily + weekly) before opening the app; compare the card with `ranking_unseen_turns`/`ranking_history`. Order = end of the period: the weekly card comes first, except on Mondays (both ended together: daily first). `players` is the real count of the period, at least 1.
- Nickname reports for the suite (S-009, `dev`): signed in as the QA account, `rpc qa_seed_reports` with `{"p_state": "visible"}`, `"review"` or `"refused"` before opening the ranking; any call cleans what the last one left, so end a run with `visible`. The target (`qa-report-target@example.com`) stays in the `dev` rankings with 500 points until the periods end, one position above players with fewer points.
- Disposable signed-in account for the suite (S-007, `dev` only, script `supabase/dev/s007_qa_disposable.sql`): `qa-disposable@example.com`, same password as the QA account. Each run: signed in as the QA account, `rpc qa_recreate_account` → sign in as the disposable account → delete it in the app → as the QA account, `rpc qa_recreate_account` again: `hadUser` and `hadProfile` `false` prove the deletion, and the account is ready for the next run.
- Auth rate limit for the suite (S-002, operator 2026-12-13): `dev` anonymous sign-ins **300/hour per IP** (every scenario signs in a fresh guest); local `config.jsonc` mirrors it; `prod` keeps the Supabase default.
- Reviewing reported nicknames (F-017, operator, SQL editor of `prod`, weekly): `select * from private.nickname_review_list;` (open reviews first), then `select private.approve_nickname('<name>');` or `select private.refuse_nickname('<name>');` (true = erased, false = the player had already changed it, only blocked). A refusal has no undo function.
- Account deletion requested by email/web (F-015, R6-03 public deletion page): the operator identifies the account on `prod` (Dashboard → Authentication → Users by email for a linked account; a guest account by nickname: `select user_id from public.profiles where lower(nickname) = lower('<nickname>')`), then deletes it with Dashboard → Authentication → Users → Delete user, or in the SQL editor `delete from auth.users where id = '<user id>';`, which cascades exactly as `delete_my_account()` does. A guest without a nickname cannot be identified from outside: deleting it is done in the app (Settings → delete account) or by uninstalling (the anonymous session is lost).

## 10. Canonical inventory of migrations and tests
### 10.0 Index `[HOT]`
| File | Kind | Covers | Item · request |
|---|---|---|---|
| `migrations/20261211213140_core_schema.sql` | migration | 7 tables, RLS, grants, profile trigger, D-16/D-17 config | R1-02 |
| `tests/schema.test.sql` | pgTAP (32) | tables, RLS on, config values, word/game constraints, trigger; R1-04 columns + `private` | R1-02 · R1-04 |
| `tests/rls.test.sql` | pgTAP (21) | anon/A/B allowed and denied paths; RPC/private execute grants | R1-02 · R1-04 |
| `migrations/20261212021800_game_rpcs.sql` | migration | 4 RPCs, `private` helpers, `games.last_action_at`/`leveled_up`, `game_rules.min_action_interval_ms` | R1-04 · `F-001` |
| `migrations/20261212025644_words_solved.sql` | migration | `profiles.words_solved` (backfilled), `finish_game`/`get_game` return `wordsSolved` | `F-002` |
| `migrations/20261212115304_qa_players.sql` · `tests/qa_players.test.sql` · `dev/s001_qa_players.sql` | migration · pgTAP · dev-only data | `words.test_only`, `private.test_players` allow-list (empty in migrations), `pick_word` list path, `qa_reset_player` | `S-001` |
| `migrations/20261212101922_r1_words.sql` · `tests/words.test.sql` (private, git-ignored) | migration · pgTAP | 300 words (R1-03); the test checks the full pool: 900 words, 30 per category × difficulty, hints never contain their word | `R1-03` |
| `migrations/20261218123320_words_batch2.sql` · `words/batch2-words.json` · `words/batch2-evaluation.json` (private, git-ignored) | migration · data | word batch 2: 600 words, 20/20/20 per category, every word passed the blind evaluation (5 rounds, haiku) | operator 2026-12-18 |
| `migrations/20261218115535_s004_qa_email_helpers.sql` (**removed by Q-03 2026-12-20**, `20261221021951_q03_drop_qa_email_helpers.sql`; `tests/qa_email.test.sql` (5) now proves the removal; `dev/s004_qa_emails.sql` deleted) | migration · pgTAP · dev-only data | `private.qa_email_patterns` allow-list (empty in migrations), `qa_last_email_code` (recovers the 6-digit code from GoTrue's `sha224(email+code)`; worst case ~1 s local / ~1.8 s `dev` vs anon 3 s timeout), `qa_delete_email_account`, `JF018` | `S-004` |
| `words/` (`lib.js`, `validate.js`, `build-migration.js`, `evaluate.js`, `r1-words.json`, `r1-evaluation*.json`; the `*.json` data is private) | tooling · data | pool validation, blind hint evaluation (one `claude -p` session per word), migration generator; review in `docs/words/2026-12-12-r1-word-review.md` | `R1-03` |
| `words/practice-words.json` · `words/practice-evaluation.json` | data (no migration) | offline practice pack `{version, words}`: 150 words, 10 categories × 5/5/5, disjoint from the online pool (D-24); bundled by the app, never in `dev`/`prod` tables | `F-008` |
| `tests/game_start.test.sql` | pgTAP (17) | start/resume, state keys, no leak, difficulty draw, word pick, `JF008` | R1-04 |
| `tests/game_guess.test.sql` | pgTAP (35) | guesses, accents, separators, score, level, `JF001`–`JF005`/`JF007`, live rules | R1-04 |
| `tests/game_hint.test.sql` | pgTAP (17) | hint order, L4 limit, cost, `JF006`/`JF007` | R1-04 |
| `tests/game_get.test.sql` | pgTAP (10) | read-only recovery, stored total, `leveledUp` after the fact | R1-04 |
| `migrations/20261213233145_r2_nickname.sql` · `tests/nickname.test.sql` (41) | migration · pgTAP | `profiles.nickname`/`has_open_game`, `private.blocked_terms`, `is_anonymous`, `set_nickname` | `F-005` · `F-004` |
| `migrations/20261217225319_f010_nickname_filter.sql` | migration | `blocked_terms.whole_only` + larger list (pt-BR, slurs, English), `nickname_key`, `is_blocked_nickname`, `set_nickname` on the new filter (tests in `nickname.test.sql`) | `F-010` |
| `migrations/20261213233540_r2_daily.sql` · `20261213234454_r2_daily_unavailable.sql` · `tests/daily.test.sql` (29) | migration · pgTAP | `games.kind`/`daily_date`, per-kind open game, `daily_words`, ×2, lazy day turn, `start_daily`, `daily_status` (+ `unavailable` when the pool is empty) | `F-006` |
| `migrations/20261213233906_r2_rankings.sql` · `tests/ranking.test.sql` (18) | migration · pgTAP | `get_ranking` daily/overall, nickname-only positions | `F-007` |
| `migrations/20261218163320_f011_nickname_changes.sql` (tests in `nickname.test.sql`) | migration | `profiles.nickname_changes_left`, `set_nickname` spends on a change, `private.credit_nickname_change`, `JF019` | `F-011` |
| `migrations/20261218163418_f012_ranking_periods.sql` · `tests/ranking_periods.test.sql` (20) | migration · pgTAP | `get_ranking` daily/weekly/monthly by points (reach-first ties), `private.ranking_standings`, `ranking_periods`/`ranking_snapshots` (lazy close, 60 d / 26 w / 24 m kept), `ranking_unseen_turns`, `mark_turns_seen`, `ranking_history` | `F-012` |
| `migrations/20261218193000_sec_public_hardening.sql` · `tests/anti_farm.test.sql` (17) | migration · pgTAP | anti-farm (`no_score_reason`, `score_breakdown`/`finish_game` with `noScore`, `games.no_score`, `game_rules.min_scored_game_ms`/`max_scored_games_per_day`); S-004 helpers behind `private.require_test_player` | public hardening |
| `migrations/20261221013941_f014_min_app_version.sql` · `tests/app_version.test.sql` (8) | migration · pgTAP | `game_rules.min_version_code` (default 1, ≥ 1), read by `anon`/`authenticated`, no client write | `F-014` |
| `migrations/20261221221313_s007_qa_disposable_account.sql` · `tests/qa_disposable.test.sql` (24) · `dev/s007_qa_disposable.sql` | migration · pgTAP · dev-only data | `private.qa_disposable_accounts` allow-list (empty in migrations, `example.com` only), `qa_recreate_account`, `JF021` | `S-007` |
| `migrations/20261222011631_s008_qa_ranking_turns.sql` · `tests/qa_turns.test.sql` (16) | migration · pgTAP | `qa_seed_turns` (caller's own `ranking_snapshots` only) | `S-008` |
| `migrations/20261221013945_f015_delete_my_account.sql` · `tests/account_deletion.test.sql` (17) | migration · pgTAP | `delete_my_account()` (cascade from `auth.users`; only the caller's rows) | `F-015` · R2-05 |
| `migrations/20261223221102_s009_qa_nickname_reports.sql` · `tests/qa_reports.test.sql` (31) | migration · pgTAP | `qa_seed_reports` (target visible / under review, own nickname refused), `JF025` | `S-009` |
| `migrations/20261223212349_f017_nickname_reports.sql` · `tests/nickname_reports.test.sql` (60) | migration · pgTAP | hide/report/show RPCs, `get_ranking` `ref`/`status`/`nicknameRemoved`, review after 3 reporters, operator list/approve/refuse, `JF022`–`JF024` | `F-017` |
| `migrations/20261218174548_f013_monthly_level.sql` · `tests/monthly_level.test.sql` (21) | migration · pgTAP | `profiles.month_points`/`month_start`, `game_rules.monthly_level_from`, `sync_month`, `reset_months` + `pg_cron` job, `finish_game`/`start_or_resume_game`/`get_game`/`set_nickname`/`qa_reset_player` on the month | `F-013` |
| `migrations/20261215020317_r4_streak_weekly.sql` · `tests/streak.test.sql` (30) | migration · pgTAP | `streak_milestones`, `games.streak_days`/`streak_bonus` snapshot, bonus after ×2, `daily_status` streak keys, `get_ranking('weekly')` | `F-009` |
| `migrations/20261215031108_qa_streak_helpers.sql` · `tests/qa_streak.test.sql` (12) | migration · pgTAP | `test_players.daily_word` in `start_daily`, `qa_seed_streak` | `S-003` |

### 10.1 Migrations
| # | File | What it does |
|---|---|---|
| 1 | `20261211213140_core_schema.sql` | R1-02 core schema + RLS (applied locally and on `dev`, 2026-12-11) |
| 2 | `20261212021800_game_rpcs.sql` | R1-04 game RPCs (applied locally and on `dev`, 2026-12-11) |
| 3 | `20261212025644_words_solved.sql` | F-002 solved-words count (applied locally and on `dev`, 2026-12-12) |
| 5 | `20261212115304_qa_players.sql` | S-001 QA players (applied locally and on `dev`, 2026-12-12) |
| 4 | `20261212101922_r1_words.sql` | R1-03 word seed: 10 categories × 30 words (generated by `supabase/words/build-migration.js`; applied locally and on `dev`, 2026-12-12) |
| 6 | `20261213233145_r2_nickname.sql` | F-005 nickname + F-004 `has_open_game` (applied locally and on `dev`, 2026-12-13) |
| 7 | `20261213233540_r2_daily.sql` | F-006 word of the day (applied locally and on `dev`, 2026-12-13) |
| 8 | `20261213233906_r2_rankings.sql` | F-007 rankings (applied locally and on `dev`, 2026-12-13) |
| 9 | `20261213234454_r2_daily_unavailable.sql` | F-006 follow-up: `daily_status` `unavailable` when no medium word is left (final review; applied locally and on `dev`, 2026-12-13) |
| 10 | `20261215020317_r4_streak_weekly.sql` | F-009 streak + milestone bonus + weekly ranking (applied locally and on `dev`, 2026-12-14) |
| 11 | `20261215031108_qa_streak_helpers.sql` | S-003 QA streak helpers (applied locally and on `dev`, 2026-12-15) |
