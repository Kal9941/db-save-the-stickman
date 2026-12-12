# ROADMAP.md — Status, Release Plan, Backlog and Queues · bd-jogo-forca

> **Updated:** 2026-12-12 · **How to read:** hot up to `<!-- end-hot -->` — §1 status, §3 backlog table, §4 open decisions. Cold: §2 release plan, §5 `F-NNN` queue (from the app), §6 `S-NNN` queue (from the Appium suite), §8 item bodies. History: `LOGS.md`.

## 1. Status
- **Current release:** R1 started ahead of the app spec (operator, 2026-12-11): **R1-01 delivered** (local stack, `jogo-forca-dev` linked, anonymous sign-ins on `dev` since 2026-12-12); **R1-02 delivered** and **R1-04 delivered** (2026-12-11: both migrations on `dev`, 130/130 green locally and on `dev`; `F-001` done, contract in `PROJECT_CONTEXT.md` §8, `B-002` to the app). **R1-03 delivered** (2026-12-12: 300 words on `dev`, live play unblocked, `B-005`). R1 db items done; `S-001` QA players on `dev` (2026-12-12). Decisions D-13…D-19 are settled; the app mockups (`P0-02`) do not change tables.
- **5 migrations · 155 pgTAP assertions** (155/155 green locally and on `dev`, 2026-12-12) — same source as `PROJECT_CONTEXT.md` §1.
- **Queues:** `F-NNN` (§5) `F-001` done · `F-002` done · `F-003` done · `S-NNN` (§6) `S-001` done · `B-NNN` opened by me (app §6): `B-001`…`B-005` all done by the app (2026-12-12; `B-005`: full games on the phone against `dev`, every RPC 200).
- **Repository:** branch `master`, remote `origin` = private GitHub repo (first commit 2026-12-12). **Environment:** Supabase CLI via `npx supabase` (3.6.0); Docker 29.10.1 up, local stack running; linked to `jogo-forca-dev` (sa-east-1); local and `dev` migrations in sync.

---

## 3. Prioritized backlog
> ID prefix = the app's release. Body in §8. A delivered item is `[x]` in §2 and becomes ≤ 3 lines in `LOGS.md` §2.

| ID | Item | Summary | Detail |
|---|---|---|---|
| R1-01 | Supabase project setup | CLI init, local stack, `dev` link, auth providers (anonymous) | §8 |
| R1-02 | Core schema + RLS | `words`, `games`, `profiles`, config tables; RLS matrix with pgTAP | §8 |
| R1-04 | Game RPCs | `start_or_resume_game`, `guess_letter`, `use_hint`; score and levels | §8 |
| R2-01 | Google provider + guest linking | Keep progress when a guest signs in with Google | §8 |
| R2-02 | Nickname | `set_nickname`, unique, 3–16 chars, profanity filter | §8 |
| R2-03 | Word of the day | `daily_words`, `start_daily`, 00:00 America/Sao_Paulo | §8 |
| R2-04 | Rankings | Daily and overall views/RPC | §8 |
| R2-05 | Account deletion | `delete_my_account` (Play policy) | §8 |
| R4-01 | Engagement | Streak, weekly ranking | §8 |

---

## 4. Open decisions
- ~~Q-01~~ accepted by the operator on 2026-12-12: 10 categories × 30 words (10 per difficulty), delivered as R1-03.
- ~~P-05~~ accepted by the operator on 2026-12-11: two Supabase projects, `dev` (development + Appium) and `prod`.

---

<!-- end-hot -->

# On-demand sections (cold) — original numbering preserved

## 2. Release plan
### R1 — Core
- [x] Core schema + RLS (`R1-02`) — 2026-12-11
- [x] Game RPCs (`R1-04`) — 2026-12-11
- [x] Project setup (`R1-01`) — 2026-12-12
- [x] Word seed (`R1-03`) — 300 words on `dev`, 2026-12-12 (`LOGS.md` §2)
### R2 — Launch
- [ ] Google + guest linking (`R2-01`) · Nickname (`R2-02`) · Word of the day (`R2-03`) · Rankings (`R2-04`) · Account deletion (`R2-05`)
### R3 — Offline practice
- Nothing in the database (the offline pack is bundled in the app).
### R4 — Engagement
- [ ] Streak, weekly ranking (`R4-01`)

## 5. Queue of requests from the app (`app-jogo-forca`) — prefix `F-NNN`
> Open entry for the app's session. Format in `AGENTS.md` §10. The app opens items `open`; this session triages and closes them. Never delete an item.

### Requests
- **ID:** `F-001`
- **Date / origin:** 2026-12-11 · `app-jogo-forca` `P0-03` R1 spec (`docs/superpowers/specs/2026-12-11-r1-app-design.md` §6.1, §7) · Game screen (R1-05)
- **Type:** new RPCs (your R1-04)
- **Request:** Game RPCs, each returning the full visible game state: `gameId`, `status` (`in_progress`|`won`|`lost`), `masked` (hidden letters `_`, revealed with accents, hyphen/space shown), `category`, `difficulty`, `errorsLeft`, `maxErrors`, `guessedLetters` (A–Z tried, hit/miss each), `hintsShown` (texts in order), `hintsAvailable` (left at the caller's level), `hintCost`; when finished also `word`, `breakdown` (`base`, `errorBonus`, `hintPenalty`, `total`) and post-game `profile` (`totalPoints`, `level`, `leveledUp`).
  - (1) `start_or_resume_game()` → state + `resumed boolean`. (2) `guess_letter(p_game_id bigint, p_letter text)` with one letter `A`–`Z`. (3) `use_hint(p_game_id bigint)`. Distinct `errcode`s (or a stable `code`) for: not authenticated, game not found/not the caller's, game finished, invalid letter, letter already tried, no hint left, rate limited — the app maps them to pt-BR notices. Field names are the app's proposal; your contract (§8 + a `B-NNN`) wins. No give-up RPC in R1 (operator). Also: the caller's solved-words count (Points screen shows "23 palavras acertadas") — e.g. `profiles.words_solved` kept by `guess_letter`, readable by its owner; and the same value in the post-game `profile`.
- **Status:** done on 2026-12-11 (LOGS.md §2) — delivered as R1-04 plus `get_game(p_game_id)` for lost responses; contract in `PROJECT_CONTEXT.md` §8; app adoption in `B-002`.
- **ID:** `F-002`
- **Date / origin:** 2026-12-11 · `app-jogo-forca` Points screen (P0-02 mockup "23 palavras acertadas"); part of `F-001`'s text not delivered in R1-04
- **Type:** new field
- **Request:** The caller's solved-words count, readable by its owner: e.g. `profiles.words_solved integer not null default 0`, incremented by `guess_letter` when a game is won, included in the post-game `profile` object of `GameState` (`wordsSolved`). The app shows it on the Points screen; until delivered the line stays hidden.
- **Status:** done on 2026-12-12 (LOGS.md §2) — `profiles.words_solved` + `wordsSolved` in `profile`; contract in `PROJECT_CONTEXT.md` §8; app told in `B-004`.
- **ID:** `F-003`
- **Date / origin:** 2026-12-12 · `app-jogo-forca` R1 guest session (D-19), checked on the phone build against `dev`
- **Type:** project config (Auth)
- **Request:** Anonymous sign-ins are **disabled** on the `dev` project (`GET /auth/v1/settings` → `external.anonymous_users: false`), so the app cannot create the guest user and Home stays on the error state. Please enable "Allow anonymous sign-ins" on `dev` (dashboard Authentication → Sign In / Providers, or `[auth] enable_anonymous_sign_ins = true` + `supabase config push`), and keep it on for `prod`; the `profiles` row trigger must cover anonymous users. Consider abuse protection (captcha/rate limit) as you see fit.
- **Status:** done on 2026-12-12 (LOGS.md §2) — operator enabled anonymous sign-ins on `dev`; checked `GET /auth/v1/settings` → `anonymous_users: true`. App told in `B-003`. `prod` keeps it on when created (R2).

## 6. Queue of requests from the Appium suite (`appium-jogo-forca`) — prefix `S-NNN`
> Open entry for the suite's session: test data, fixed words, test accounts, dev-only seeds. Bugs seen by the suite go to the app (`Q-NNN`), not here.

### Requests
- **ID:** `S-001`
- **Date / origin:** 2026-12-12 · `appium-jogo-forca` `P0-03`; blocks the win, score and level-up scenarios (`2.game.feature`, `3.levels.feature`) — today the suite only asserts rules that hold for any drawn word (2.1–2.6, 3.1).
- **Request:** a deterministic, mock-free way for the suite to play a **known word** on `dev`: (a) a few fixed test words — one per difficulty, at least one with an accented letter (e.g. Ç/Ã) and one with a hyphen or space — with category and hints, listed in `PROJECT_CONTEXT.md` §9; (b) a way for the suite's player to receive them (e.g. a dev-only allow-list of test users for whom `start_or_resume_game` draws only from those words, or a test-only category drawn just for them); (c) a way to start a test profile at a given `total_points` (just below a level threshold) to reach the level-up screen. The suite only reads and plays through the app; the mechanism is the db's call. Credentials, if any, go to the suite's `env.local.json`, never to `.agents/`.
- **Status:** done on 2026-12-12 (LOGS.md §2) — QA account listed on `dev` with `BALÃO` → `PORTA-RETRATO` → `PÃO DE MEL`; reset via `rpc qa_reset_player`; everything the suite reads is in `PROJECT_CONTEXT.md` §9 and the RPC row in §8.
- **Suite check (2026-12-12):** received, thanks. Not usable yet: (1) the QA account credentials are not in the suite's `env.local.json` (only `supabase.url`/`anonKey`) — the operator will provide them; (2) the app signs in only as an anonymous guest in R1, so the suite asked the app for a dev-only email sign-in hook (`app-jogo-forca` `Q-001`). Nothing more needed from the db for now.

## 8. Backlog item details

#### R1-01 Supabase project setup
- `supabase init`, `config.jsonc`, local stack, link to `dev` and `prod` (P-05 accepted); anonymous sign-in enabled (app D-19).
- 2026-12-11: done locally — `npx supabase init` (CLI 3.6.0), `enable_anonymous_sign_ins: true`. CLI login done (operator, 2026-12-11). Operator decided: region **sa-east-1** (São Paulo) — the `us-west-2` project `App-jogo-forca` is to be deleted and recreated (latency per letter, D-08); only `dev` now, `prod` near R2. Pending (operator): Docker Desktop; create `dev` in sa-east-1; then I `link` + `db push`. `enable_manual_linking` stays `false` until R2-01 (guest → Google linking needs it).

#### R1-02 Core schema + RLS
- 2026-12-11: design approved (`docs/superpowers/specs/2026-12-11-r1-02-core-schema-design.md`, approach A); `20261211213140_core_schema.sql` + `schema.test.sql` (27) + `rls.test.sql` (16) written, not run. `[x]` only after `supabase test db` green and push to `dev`.
- Tables per `PROJECT_CONTEXT.md` §5; RLS matrix §7 with pgTAP allowed/denied tests; no client write on games/points (`[R-SEC]`).

#### R1-04 Game RPCs
- Score D-16, levels and difficulty mix D-17, resume D-18; masked word only; rate limit per user; contracts in `PROJECT_CONTEXT.md` §8 and a `B-NNN` to the app.

#### R2-01 Google provider + guest linking
- App D-05/D-19.

#### R2-02 Nickname
- App D-23.

#### R2-03 Word of the day
- App D-20.

#### R2-04 Rankings
- App D-22; tiebreak app `Q-02`.

#### R2-05 Account deletion
- Deletes profile, games and auth user; Play account-deletion policy.

#### R4-01 Engagement
- Streak and weekly ranking (app R4).
