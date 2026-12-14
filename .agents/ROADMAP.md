# ROADMAP.md — Status, Release Plan, Backlog and Queues · bd-jogo-forca

> **Updated:** 2026-12-13 · **How to read:** hot up to `<!-- end-hot -->` — §1 status, §3 backlog table, §4 open decisions. Cold: §2 release plan, §5 `F-NNN` queue (from the app), §6 `S-NNN` queue (from the Appium suite), §8 item bodies. History: `LOGS.md`.

## 1. Status
- **Current release:** R1 started ahead of the app spec (operator, 2026-12-11): **R1-01 delivered** (local stack, `jogo-forca-dev` linked, anonymous sign-ins on `dev` since 2026-12-12); **R1-02 delivered** and **R1-04 delivered** (2026-12-11: both migrations on `dev`, 130/130 green locally and on `dev`; `F-001` done, contract in `PROJECT_CONTEXT.md` §8, `B-002` to the app). **R1-03 delivered** (2026-12-12: 300 words on `dev`, live play unblocked, `B-005`). R1 db items done; `S-001` QA players on `dev` (2026-12-12). **R2 db (2026-12-13):** nickname, word of the day and rankings on `dev` (`F-005`..`F-007` done, `B-006`); `F-004` done (operator enabled Google on `dev`). Decisions D-13…D-19 are settled; the app mockups (`P0-02`) do not change tables.
- **9 migrations · 217 pgTAP assertions** (217/217 green locally and on `dev`, 2026-12-13) — same source as `PROJECT_CONTEXT.md` §1.
- **Queues:** `F-NNN` (§5) `F-001`..`F-003` done · `F-004`..`F-007` done · `S-NNN` (§6) `S-001`, `S-002` done · `B-NNN` opened by me (app §6): `B-001`…`B-005` done by the app (2026-12-12) · `B-006` done by the app (2026-12-14, R2 plans 1–3, checked on the phone).
- **Repository:** branch `master`, remote `origin` = private GitHub repo (first commit 2026-12-12). **Environment:** Supabase CLI via `npx supabase` (3.6.0); Docker 29.10.1 (down on 2026-12-14: start Docker Desktop before `supabase test db`); linked to `jogo-forca-dev` (sa-east-1); local and `dev` migrations in sync.

---

## 3. Prioritized backlog
> ID prefix = the app's release. Body in §8. A delivered item is `[x]` in §2 and becomes ≤ 3 lines in `LOGS.md` §2.

| ID | Item | Summary | Detail |
|---|---|---|---|
| R1-01 | Supabase project setup | CLI init, local stack, `dev` link, auth providers (anonymous) | §8 |
| R1-02 | Core schema + RLS | `words`, `games`, `profiles`, config tables; RLS matrix with pgTAP | §8 |
| R1-04 | Game RPCs | `start_or_resume_game`, `guess_letter`, `use_hint`; score and levels | §8 |
| R2-01 | Google provider + guest linking | Keep progress when a guest signs in with Google | §8 |
| R2-05 | Account deletion | `delete_my_account` (Play policy) | §8 |
| R4-01 | Engagement | Streak, weekly ranking | §8 |

---

## 4. Open decisions
- **Q-02** (final review, 2026-12-13): the word of the day uses the 100 medium words of the shared pool, one per day, never reused → pool empty around **2027-03** (from the first daily call on `dev`/`prod`); `daily_status` then answers `unavailable`. Decide before then: a daily-only pool or adding medium words (word generation cost: `AGENTS.md` §3.7).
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
- [x] Nickname (`R2-02`, `F-005`) · Word of the day (`R2-03`, `F-006`) · Rankings (`R2-04`, `F-007`) — on `dev` 2026-12-13 (`LOGS.md` §2)
- [x] Google + guest linking, db side (`R2-01`, `F-004`) — `has_open_game` + Google provider on `dev` (operator) 2026-12-13; app flow in the app's R2 plan 1
- [ ] Account deletion (`R2-05`)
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
- **ID:** `F-004`
- **Date / origin:** 2026-12-13 · `app-jogo-forca` R2 spec §6.2/§7 (`docs/superpowers/specs/2026-12-13-r2-accounts-rankings-design.md`), D-05/D-19/D-34
- **Type:** project config (Auth) + contract (additive field)
- **Request:** (1) Google provider on `dev` with the operator's Google Cloud **Web** client id (Android client `com.kal9941.forca.dev` accepted as audience) — the app signs in natively with an ID token. (2) Manual identity linking enabled, so `linkIdentityWithIdToken` turns the anonymous guest into the Google user (same `auth.uid()`); anonymous sign-ins stay on. (3) Linking a Google identity already owned by another user must fail with the standard `identity_already_exists` error (the app then switches account after a warning, D-34; no merge). (4) Read-only `profiles.has_open_game` (normal game `in_progress`) in the own-row select, so the app knows whether a guest would lose an open game. Cleanup of abandoned anonymous users after a switch is your call.
- **Status:** done on 2026-12-13 (LOGS.md §2) — db side: `profiles.has_open_game` (`20261213233145_r2_nickname.sql`); operator enabled the Google provider and manual linking on `dev` (`/auth/v1/settings` → `google: true`, `anonymous_users: true`; manual linking confirmed on by the operator, 2026-12-13). `identity_already_exists` is Supabase's standard error. Anonymous cleanup after a D-34 switch: none in R2 (separate proposal). `B-006`.
- **ID:** `F-005`
- **Date / origin:** 2026-12-13 · `app-jogo-forca` R2 spec §6.4/§7, D-23
- **Type:** contract (new field + RPC)
- **Request:** `profiles.nickname` (null by default, unique ignoring case) in the own-row select; `set_nickname(p_nickname)` for non-anonymous callers only → updated profile. Rules: 3–16 characters from letters, digits, `.` and `_`; basic profanity filter. Distinct `errcode`s for invalid format, taken, refused by the filter and anonymous caller (the app maps codes, never messages).
- **Status:** done on 2026-12-13 (LOGS.md §2) — `set_nickname`, errors `JF012`–`JF015`, contract in `PROJECT_CONTEXT.md` §8, `B-006`.
- **ID:** `F-006`
- **Date / origin:** 2026-12-13 · `app-jogo-forca` R2 spec §6.5/§7, D-20 (operator 2026-12-13: daily independent of the normal game)
- **Type:** contract (new tables/RPCs)
- **Request:** One medium word per America/Sao_Paulo date, same for everyone. **One open game per kind**: a player may have one normal and one daily game in progress at the same time; `start_or_resume_game` never returns a daily game. `start_daily()` (non-anonymous only) → `GameState` + `kind` (`normal`/`daily`), resumes the open daily or returns today's finished one; `guess_letter`/`use_hint`/`get_game` work on it. `daily_status()` → state (`available`/`in_progress`/`done`), errors left, points, position (null when the player has no nickname). ×2 applied at finish (`game_rules`). A daily game still open when the day turns is finished as **lost (0 pts)** and further moves are rejected with a distinct `errcode`. `qa_reset_player` also resets the QA account's daily attempt (suite).
- **Status:** done on 2026-12-13 (LOGS.md §2) — `start_daily`, `daily_status`, `kind` in `GameState`, `JF011`; the daily word leaves the normal draw (operator); contract in `PROJECT_CONTEXT.md` §8, `B-006`.
- **ID:** `F-007`
- **Date / origin:** 2026-12-13 · `app-jogo-forca` R2 spec §6.6/§7, D-22/D-35
- **Type:** contract (new RPC)
- **Request:** `get_ranking(p_kind, p_limit)` with `p_kind` `daily`/`overall`, login only → `rows` + `me`. Daily (today BRT, finished and won only): `{position, nickname, errors, hints, finishedAt}`, order solved → fewer errors → fewer hints → earlier finish (D-35). Overall: `{position, nickname, totalPoints}`, order total points desc → more words solved → earlier account. **Only players with a nickname are listed and counted** in positions; `me` has the same shape with position and nickname null when the caller has no nickname.
- **Status:** done on 2026-12-13 (LOGS.md §2) — `get_ranking(p_kind, p_limit)`, `JF016`; contract in `PROJECT_CONTEXT.md` §8, `B-006`.

## 6. Queue of requests from the Appium suite (`appium-jogo-forca`) — prefix `S-NNN`
> Open entry for the suite's session: test data, fixed words, test accounts, dev-only seeds. Bugs seen by the suite go to the app (`Q-NNN`), not here.

### Requests
- **ID:** `S-001`
- **Date / origin:** 2026-12-12 · `appium-jogo-forca` `P0-03`; blocks the win, score and level-up scenarios (`2.game.feature`, `3.levels.feature`) — today the suite only asserts rules that hold for any drawn word (2.1–2.6, 3.1).
- **Request:** a deterministic, mock-free way for the suite to play a **known word** on `dev`: (a) a few fixed test words — one per difficulty, at least one with an accented letter (e.g. Ç/Ã) and one with a hyphen or space — with category and hints, listed in `PROJECT_CONTEXT.md` §9; (b) a way for the suite's player to receive them (e.g. a dev-only allow-list of test users for whom `start_or_resume_game` draws only from those words, or a test-only category drawn just for them); (c) a way to start a test profile at a given `total_points` (just below a level threshold) to reach the level-up screen. The suite only reads and plays through the app; the mechanism is the db's call. Credentials, if any, go to the suite's `env.local.json`, never to `.agents/`.
- **Status:** done on 2026-12-12 (LOGS.md §2) — QA account listed on `dev` with `BALÃO` → `PORTA-RETRATO` → `PÃO DE MEL`; reset via `rpc qa_reset_player`; everything the suite reads is in `PROJECT_CONTEXT.md` §9 and the RPC row in §8.
- **Suite check (2026-12-12):** received, thanks. Not usable yet: (1) the QA account credentials are not in the suite's `env.local.json` (only `supabase.url`/`anonKey`) — the operator will provide them; (2) the app signs in only as an anonymous guest in R1, so the suite asked the app for a dev-only email sign-in hook (`app-jogo-forca` `Q-001`). Nothing more needed from the db for now.
- **ID:** `S-002`
- **Date / origin:** 2026-12-13 · `appium-jogo-forca` `A-001` (`T-003` R1 recheck on the operator's phone)
- **Request:** raise the **anonymous sign-in rate limit** on `dev` (Supabase Auth → Rate Limits, `anonymous_users`, default 30/hour per IP) to a value that fits the suite — e.g. 300/hour, or the maximum `dev` allows. Every suite scenario clears the app and signs in a fresh anonymous guest (`R-ISOLATE`); a ~15-scenario run plus re-runs exceeds 30/hour. Evidence: app logcat `auth signInAnonymously -> contract over_request_rate_limit` at 21:08–21:09 BRT, 2026-12-13; 4 of 11 scenarios failed on Home with `home_button_retry`. `dev` only; `prod` keeps the default.
- **Status:** done on 2026-12-13 (LOGS.md §2) — operator raised `dev` anonymous sign-ins to **300/hour per IP** (dashboard); local `config.jsonc` mirrors it; `prod` keeps the default. Listed in `PROJECT_CONTEXT.md` §9.
- **Suite check (2026-12-13):** received, thanks — the 4 scenarios that hit the limit re-ran green; `A-001` closed.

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
