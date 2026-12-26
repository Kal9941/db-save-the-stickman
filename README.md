# 🗄️ Save the Stickman DB — Postgres backend for an Android hangman

![Supabase CLI](https://img.shields.io/badge/Supabase%20CLI-3.6.0-3FCF8E?style=for-the-badge&logo=supabase&logoColor=white)
![PostgreSQL](https://img.shields.io/badge/PostgreSQL-17-4169E1?style=for-the-badge&logo=postgresql&logoColor=white)
![pgTAP](https://img.shields.io/badge/pgTAP-626%20assertions-2E7D32?style=for-the-badge) <!-- R-COUNT: pgTAP -->
![RLS](https://img.shields.io/badge/RLS-default%20deny-B71C1C?style=for-the-badge)
[![AI Governance](https://img.shields.io/badge/AI%20Governance-ACF-1B2A4A?style=for-the-badge)](#-ai-agent-governance-agents)
[![CI](https://img.shields.io/github/actions/workflow/status/Kal9941/db-save-the-stickman/ci.yml?branch=main&style=for-the-badge&label=CI)](https://github.com/Kal9941/db-save-the-stickman/actions/workflows/ci.yml)
[![License: MIT](https://img.shields.io/badge/License-MIT-yellow?style=for-the-badge)](LICENSE)

> **668 tests** (626 pgTAP + 42 `node:test`) · Supabase (Postgres 17, RLS, `security definer` RPCs) · the database behind "Salve o Boneco": the hidden word, the score and the levels live here, never on the device. <!-- R-COUNT --> <!-- R-COUNT: pgTAP --> <!-- R-COUNT: node:test -->

[![Allure Report](https://img.shields.io/badge/Allure%20report-view%20live%20%E2%86%92-FF6A00?style=for-the-badge)](https://kal9941.github.io/db-save-the-stickman/)

> **Language Note:** code, docs and commits are in English; seed words and hints are pt-BR.

## ⚡ Executive Summary
| Capability | Implementation | Result |
|---|---|---|
| Hidden word never leaves the server | game state built by `private.game_state`; the word appears only once the game ends | covered by `game_guess`/`game_get` pgTAP |
| Clients cannot write game or score rows | RLS on every `public` table, default deny; writes only through `security definer` RPCs with `set search_path = ''` | `rls.test.sql` (21 assertions) |
| Game RPCs | `start_or_resume_game`, `guess_letter`, `use_hint`, `get_game` returning one JSON game state; errors `JF001`–`JF008` | 79 assertions across 4 files |
| Score and levels | points by difficulty, hint cost, level mix for word picking, `words_solved` counter | `game_guess`, `game_start` |
| Rate limit | minimum interval per game (`game_rules.min_action_interval_ms`, 250 ms) → `JF007` | `game_guess` |
| Streak and weekly ranking | consecutive days with the word of the day won, milestone bonus (3/7/15/30, then every 30 days) stored on each finished game; weekly ranking from Monday 00:00 BRT | `streak.test.sql` (30 assertions) |
| Word pool | 900 pt-BR words (10 categories × 30 easy/30 medium/30 hard) + 600 English and 600 Spanish (20 per difficulty), each word's hints evaluated blind by an independent AI session. **Private:** the words, hints and their migrations are not in this repository, so it cannot be used to solve games; the tooling in `supabase/words/` is | `words.test.sql` (11 assertions, private) |
| Anti-farm | a win scores 0 (`breakdown.noScore`) when faster than 3 s, on a word already won with points, or past 50 scored games a day | `anti_farm.test.sql` |
| Offline practice pack | 150 more words (10 categories × 5/5/5) bundled in the app, never sharing a word with the online pool; hints evaluated blind in batches | `supabase/words/practice-words.json`, `validate.js --exclude` |
| Account deletion | `delete_my_account()`: a signed-in player (guest or linked) deletes the account and every row tied to it at once (Play policy) | `account_deletion.test.sql` (16 assertions) |
| Minimum app version | `game_rules.min_version_code`, readable by every client, written only by the operator: older APKs get a blocking update screen | `app_version.test.sql` (8 assertions) |

## 🔍 Code Tour
| Path | What it holds |
|---|---|
| `supabase/migrations/` | schema + RLS, game RPCs, rankings, streak, QA helpers, account deletion (34 migrations, 4 of them private; never edited once applied) |
| `supabase/tests/` | pgTAP suites, one file per area |
| `supabase/words/` | word pool tooling: validator, blind hint evaluator, migration generator, the pool and its evaluation records |
| `scripts/` | test results to JUnit, Allure report and its publication |
| `docs/superpowers/` | design specs and implementation plans |
| `docs/words/` | the human-readable word review |
| `.agents/` | agent rules, context, roadmap and delivery log |

## 🏗️ Architecture
The Android app ([`app-save-the-stickman`](https://github.com/Kal9941/app-save-the-stickman)) calls PostgREST RPCs with the user's JWT (anonymous guest sessions included). Every RPC is `security definer`, checks `auth.uid()`, and works on fully qualified names; helper logic lives in a `private` schema that no client role can reach. Clients only `select` their own rows where reading is allowed.

## 🧪 Test Distribution
| Suite | Tests | Covers |
|---|---|---|
| `schema.test.sql` | 32 | tables, columns, defaults, constraints, private schema |
| `rls.test.sql` | 21 | policies and grants per role |
| `game_start.test.sql` | 17 | start/resume, word picking by level |
| `game_guess.test.sql` | 35 | guesses, win/lose, score, level up, rate limit |
| `game_hint.test.sql` | 17 | hint cost and order |
| `game_get.test.sql` | 10 | read-only recovery of a game state |
| `words.test.sql` | 11 | private (not in this repository): the seeded pools, 900 Portuguese, 600 English and 600 Spanish words, counts, format, hints never contain their word |
| `qa_players.test.sql` | 24 | QA allow-list: fixed word order, `qa_reset_player`, `qa_set_nickname_changes`, `qa_clear_nickname`, test-only words never reach normal players |
| `nickname.test.sql` | 43 | nickname format, uniqueness, profanity filter (leet, repeats, English, whole-nickname terms, false-hit guard), guests refused, change limit and credits |
| `daily.test.sql` | 29 | word of the day: one per BRT day, parallel to the normal game, ×2, day turn |
| `ranking.test.sql` | 18 | daily, weekly and monthly rankings by points (reach-first ties), overall for older APKs, nickname-only positions |
| `monthly_level.test.sql` | 21 | monthly level: month points, level band per month from 2027-01-01, reset at day 1 00:00 BRT, total points lifetime |
| `ranking_periods.test.sql` | 20 | closed periods: snapshots at 00:00 BRT, unseen turns, mark seen, history |
| `streak.test.sql` | 30 | daily streak, milestone bonus after the ×2, weekly ranking window |
| `qa_streak.test.sql` | 12 | QA helpers: seeded streak history, fixed QA daily word |
| `qa_email.test.sql` | 5 | the former QA email helpers are gone (email login hidden in the app; players link with Google only) |
| `anti_farm.test.sql` | 17 | anti-farm: too fast, repeated word, daily cap, stored reason, daily streak kept without bonus |
| `qa_disposable.test.sql` | 24 | QA helper: only the listed QA account recreates its one disposable `example.com` account; nobody else touched |
| `qa_turns.test.sql` | 16 | QA helper: unseen closed ranking periods on demand for the listed QA account; no other snapshot changed |
| `nickname_reports.test.sql` | 68 | report and hide nicknames: guests refused, one report per player, review after 3 reporters, operator approve/refuse, daily and weekly limits |
| `qa_reports.test.sql` | 47 | QA helper: a target player to report, under review, beside an own refused nickname or with the daily or weekly report limit used; nobody else touched |
| `languages.test.sql` | 41 | Portuguese, English and Spanish: words and daily word per language, old calls stay Portuguese, one daily attempt in total |
| `account_deletion.test.sql` | 17 | account deletion: guest and linked, every own row gone (auth user, identity, profile, games, ranking history), nothing of others touched |
| `welcome_bonus.test.sql` | 37 | welcome bonus: once per player, guests included, counted in totals, level, rankings and closed periods, never as a game |
| `guide_words.test.sql` | 6 | words of the guided first game: never drawn; a game already open with one ends normally |
| `app_version.test.sql` | 8 | minimum app version: readable by anon and signed-in clients, never writable by them |
| `supabase/words/lib.test.js` | 33 | pool validation, evaluator scoring, SQL generation |
| `scripts/junit.test.js` | 9 | pgTAP output to JUnit: failures, skips, files that stop halfway |
| **Total** | **668** | 626 pgTAP + 42 `node:test` <!-- R-COUNT --> |

## ⚙️ Getting Started
Requires Docker and Node.

```bash
npx supabase start
npx supabase db reset
npx supabase test db
node --test supabase/words/lib.test.js scripts/junit.test.js
```

On a public clone the database starts with no playable words (the word pool is private), so `words.test.sql` is absent (the other 615 assertions run, all green) and the game RPCs answer `JF008` (no word available) until you insert words of your own; every other suite builds its own fixture words.

## 🔄 CI/CD
[GitHub Actions](.github/workflows/ci.yml) starts the local stack (database, Auth and REST), applies every migration from scratch and runs the pgTAP suites and the `node:test` tooling tests on every push to `main` and every pull request — the public-clone run described above. A push to `main` publishes every assertion, with its history, as an [Allure report](https://kal9941.github.io/db-save-the-stickman/): 657 of the 668 tests, because the 11 of `words.test.sql` are private. pgTAP does not time its assertions, so their duration is empty there. Migrations still reach the `dev` project only after a green local run. A second workflow, [keep-alive](.github/workflows/keep-alive.yml), reads one public config row of each hosted project every other day, so the free plan does not pause them. <!-- R-COUNT -->

## 🤖 AI Agent Governance (`.agents/`)
Agent work follows the Agents Context Framework (ACF, DEV profile): rules, context, plan and history in four files, read hot/cold.

| File | Holds |
|---|---|
| `AGENTS.md` | operating rules and lessons |
| `PROJECT_CONTEXT.md` | stack, schema, RPC contract, environments, inventory |
| `ROADMAP.md` | status, release plan, backlog, request queues with the app and the test suite |
| `LOGS.md` | what was delivered and validated |

Skills: `init-project-context`, `update-context`, `pre-commit`, `request-monitor`. Docs lint: `node .agents/lint-agents.js`.

## 🔮 Roadmap

* [x] **R1 — Core:** project setup (local stack, `dev` project, guest sign-ins), core schema + RLS, game RPCs, solved-words count, 300-word seed (900 since 2026-12-18).
* [x] **R2 — Launch:** Google login + guest linking (db side), nickname, word of the day, rankings and account deletion.
* [x] **R3 — Offline practice:** the 150-word practice pack the app bundles (private since 2026-12-18, like the online pool); nothing in the database.
* [x] **R4 — Engagement:** daily streak with milestone bonus, weekly ranking (db side); since then daily/monthly rankings with turns and history, and a level that restarts every month (from 2027-01).

### ✅ Implemented
R1-01 project setup · R1-02 core schema + RLS · R1-04 game RPCs · F-002 solved-words count · R1-03 word seed · R2-02 nickname · R2-03 word of the day · R2-04 rankings · R2-01 Google login (db side) · F-008 offline practice pack · R4-01 streak + weekly ranking · F-010 nickname filter · F-011 nickname change limit · F-012 daily/monthly rankings and turns · F-013 monthly level · email QA helpers (removed 2026-12-20) · public hardening (anti-farm, private word pool) · R2-05 / F-015 account deletion · F-014 minimum app version · F-017 report and hide nicknames.

### ⬜ Pending
Nothing on the db side; next items come from the app's requests.

---

## 👤 Author
**Klismam Monteiro** — QA Automation Engineer
* **LinkedIn:** [klismam-monteiro](https://www.linkedin.com/in/klismam-monteiro-17bb37201)
* **GitHub:** [@Kal9941](https://github.com/Kal9941)
* **Email:** [klismammonteiro1994@gmail.com](mailto:klismammonteiro1994@gmail.com)

**License:** distributed under the MIT License — see [LICENSE](LICENSE).
