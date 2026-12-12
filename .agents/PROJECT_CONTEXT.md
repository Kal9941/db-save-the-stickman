# PROJECT_CONTEXT.md — Master Architecture and Domain Context · bd-jogo-forca

> **Updated:** 2026-12-11 · Working rules: `AGENTS.md` · Status, backlog and queues: `ROADMAP.md` · History: `LOGS.md`.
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
Supabase database of the hangman game (`app-jogo-forca`): schema, RLS, game logic in `security definer` RPCs, versioned pt-BR word seed. No own backend: the app talks to Supabase directly, so this repo is the security boundary (`AGENTS.md` `[R-SEC]`). Product decisions: `app-jogo-forca/.agents/ROADMAP.md` §8 `P0-01`.

| Area | Qty | Scope | Notes |
|---|---|---|---|
| Migrations | 3 | `supabase/migrations` | R1-02 core schema · R1-04 game RPCs · F-002 words_solved — applied locally and on `dev` |
| pgTAP assertions | 155 | `supabase/tests` | `schema` 32 · `rls` 21 · `game_start` 17 · `game_guess` 35 · `game_hint` 17 · `game_get` 10 · `words` 7 · `qa_players` 16 — green locally and on `dev` (2026-12-12) |
| **Total tests** | **155** | | |
| Word tooling (`node:test`) | 23 | `supabase/words/lib.test.js` | `node --test supabase/words/lib.test.js` (a directory argument fails on Node 26) |

---

## 2. Technology Stack
- Supabase (Postgres 17, region sa-east-1, Auth with anonymous + Google providers, PostgREST RPC), Supabase CLI (migrations, local stack on Docker), pgTAP (`supabase test db`).

---

## 3. Directory Structure
```text
bd-jogo-forca/
├── .agents/          ACF memory + generic skills + lint
├── .claude/skills/monitor-pedidos/   local skill: F/S queue watch
└── supabase/         (R1) config.jsonc, migrations/, seed.sql, tests/
```

---

## 4. Environment Variables and Configuration
- Supabase CLI login and linked project ref are the operator's (never committed); `.env` / `supabase/.env` git-ignored. Service-role key never in the repo.

---

## 5. Architecture
- Tables in `public` with RLS on; **approach A** (operator, 2026-12-11): `words` and `games` closed to every client role, game state only from `security definer` RPCs with `search_path = ''`; clients read their own `profiles` row and the config tables. Design: `docs/superpowers/specs/2026-12-11-r1-02-core-schema-design.md`.
- R1-02 tables: `categories`, `words` (`normalized` generated, 3 hints), `difficulty_points`, `game_rules` (single row), `level_config` (`max_hints` 3 → 2 from L4), `profiles` (trigger on `auth.users`), `games` (one `in_progress` per user). R1-04 (2026-12-11): RPCs `start_or_resume_game`, `guess_letter`, `use_hint`, `get_game` (`jsonb` from `private.game_state`, helpers in schema `private`). Planned: `daily_words` (R2); RPCs `start_daily`, `get_ranking`, `set_nickname`, `delete_my_account` (R2).

---

<!-- end-hot -->

# On-demand sections (cold) — open through the Map; §10.0 is the only hot block below this point

## 6. Business rules in SQL
- D-07/D-16: `game_rules` (5 errors, +3 per error left up to 15, hint −5, solved ≥ 1, daily ×2) and `difficulty_points` (10/20/30); computed by `private.score_breakdown` when the game ends (loss = all zeros), stored in `games.points`; profile level = `greatest(old, level for total_points)`, recorded in `games.leveled_up`. Rules are read live on every action (loss is `wrong_count >= max_errors`, counters clamped at 0).
- R1-04 rate limit (operator 2026-12-11): `game_rules.min_action_interval_ms` (250) between guesses/hints on the same game, from `games.last_action_at` with `clock_timestamp()` → `JF007`.
- D-17 pick (`private.pick_word`): difficulty drawn by the level mix → unplayed word of it → unplayed of any difficulty allowed at the level → least recently played of the drawn difficulty → any active word; none → `JF008`.
- D-13: `words.normalized` = `translate()` of the accented uppercase word; key presses match against it.
- D-15/D-17: 3 hints per word; `level_config.max_hints` = 3 (L1–L3), 2 (L4–L5, clearest hint withheld — operator 2026-12-11).
- D-18: partial unique index `games_one_in_progress_per_user`.
- D-19: `handle_new_user` trigger creates a profile for every auth user, anonymous included.

## 7. RLS matrix
| Table | anon | authenticated (guest) | authenticated (Google) | Notes |
|---|---|---|---|---|
| `difficulty_points`, `game_rules`, `level_config`, `categories` | select | select | select | no writes by clients |
| `profiles` | — | select own row | select own row | written only by trigger/RPCs; `words_solved` (F-002) included |
| `words` | — | — | — | no grant, no policy (approach A) |
| `games` | — | — | — | no grant, no policy; state via RPCs (R1-04) |
| RPCs `start_or_resume_game`, `guess_letter`, `use_hint`, `get_game` | — | execute | execute | `security definer`; caller = `auth.uid()` |
| schema `private` (helpers) | — | — | — | no usage, no execute; not exposed by PostgREST |

## 8. Contracts per RPC `[ROUTE]`
| `[ROUTE]` | Contract (params → return · errors) | Source (item/`F`) |
|---|---|---|
| `start_or_resume_game()` | → `GameState` + `resumed boolean` · `JF001`, `JF008` | R1-04 · `F-001` |
| `guess_letter(p_game_id bigint, p_letter text)` | one letter A–Z (trimmed, case-insensitive) → `GameState`; finished adds `profile` · `JF001`–`JF005`, `JF007` | R1-04 · `F-001` |
| `use_hint(p_game_id bigint)` | → `GameState` with the next hint appended · `JF001`–`JF003`, `JF006`, `JF007` | R1-04 · `F-001` |
| `get_game(p_game_id bigint)` | read-only, not rate limited → `GameState`; finished adds `profile` · `JF001`, `JF002` | R1-04 (lost-response recovery) |
| `qa_reset_player(p_total_points integer)` | QA accounts only (`private.test_players`): sets own `total_points` (level follows), `words_solved` 0, deletes own games so the word list restarts → `{totalPoints, level, wordsSolved}` · `JF001`, `JF009`, `JF010` | S-001 |

- **`GameState` (jsonb):** `gameId` · `status` (`in_progress`/`won`/`lost`) · `masked` (`_` per hidden letter, accented letters when revealed, space/hyphen always shown) · `category` · `difficulty` · `errorsLeft` · `maxErrors` · `guessedLetters` (`[{letter, hit}]` in guess order) · `hintsShown` (texts in order) · `hintsAvailable` · `hintCost`; finished only: `word`, `breakdown {base, errorBonus, hintPenalty, total}`; `profile {totalPoints, level, leveledUp, wordsSolved}` from the finishing call and from `get_game` (`wordsSolved` = won games, F-002).
- **Errors** (SQLSTATE in PostgREST `code`, HTTP 400; map the code, never the message): `JF001` not authenticated · `JF002` game not found or not the caller's · `JF003` game finished · `JF004` invalid letter · `JF005` letter already tried · `JF006` no hint left · `JF007` too fast · `JF008` no word available · `JF009` not a test player · `JF010` invalid points.
- Design: `docs/superpowers/specs/2026-12-11-r1-04-game-rpcs-design.md`.

## 9. Environments and test data
- Decided (P-05, operator 2026-12-11): region sa-east-1; `dev` created now (`jogo-forca-dev`, linked to this repo 2026-12-11), `prod` near R2. `dev` project (development + Appium, seeded fixed words) and `prod` project; local stack for tests.
- Word pool on `dev` (R1-03, 2026-12-12): 300 active words, 10 categories × 10 easy/10 medium/10 hard; source `supabase/words/r1-words.json`. Game tests deactivate it inside their transaction and use their own fixtures.
- Fixed test words and accounts for the suite (S-001, `dev` only, script `supabase/dev/s001_qa_players.sql`): category `Teste QA`, `test_only` words in this order for the QA account: `BALÃO` (easy, Ã; hints 'Objeto de festa' · 'Enche-se de ar ou gás' · 'Estoura se apertar demais'), `PORTA-RETRATO` (medium, hyphen; 'Fica em cima da estante' · 'Tem moldura e vidro' · 'Guarda uma foto de família'), `PÃO DE MEL` (hard, spaces + Ã; 'Doce de padaria' · 'Coberto de chocolate' · 'Leva mel e especiarias na massa'). QA account: email/password user on `dev` (credentials only in the suite's `env.local.json`). Each run: `rpc qa_reset_player(p_total_points)` first (e.g. 99: level 2 at 100; thresholds 100 · 300 · 700 · 1500 in `public.level_config`), then play; the list restarts after every reset.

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
| `migrations/20261212101922_r1_words.sql` · `tests/words.test.sql` | migration · pgTAP | 300 words, 10 per category × difficulty, hints never contain their word | `R1-03` |
| `words/` (`lib.js`, `validate.js`, `build-migration.js`, `evaluate.js`, `r1-words.json`, `r1-evaluation*.json`) | tooling · data | pool validation, blind hint evaluation (one `claude -p` session per word), migration generator; review in `docs/words/2026-12-12-r1-word-review.md` | `R1-03` |
| `tests/game_start.test.sql` | pgTAP (17) | start/resume, state keys, no leak, difficulty draw, word pick, `JF008` | R1-04 |
| `tests/game_guess.test.sql` | pgTAP (35) | guesses, accents, separators, score, level, `JF001`–`JF005`/`JF007`, live rules | R1-04 |
| `tests/game_hint.test.sql` | pgTAP (17) | hint order, L4 limit, cost, `JF006`/`JF007` | R1-04 |
| `tests/game_get.test.sql` | pgTAP (10) | read-only recovery, stored total, `leveledUp` after the fact | R1-04 |

### 10.1 Migrations
| # | File | What it does |
|---|---|---|
| 1 | `20261211213140_core_schema.sql` | R1-02 core schema + RLS (applied locally and on `dev`, 2026-12-11) |
| 2 | `20261212021800_game_rpcs.sql` | R1-04 game RPCs (applied locally and on `dev`, 2026-12-11) |
| 3 | `20261212025644_words_solved.sql` | F-002 solved-words count (applied locally and on `dev`, 2026-12-12) |
| 5 | `20261212115304_qa_players.sql` | S-001 QA players (applied locally and on `dev`, 2026-12-12) |
| 4 | `20261212101922_r1_words.sql` | R1-03 word seed: 10 categories × 30 words (generated by `supabase/words/build-migration.js`; applied locally and on `dev`, 2026-12-12) |
