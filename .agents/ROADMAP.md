# ROADMAP.md — Status, Release Plan, Backlog and Queues · bd-jogo-forca

> **Updated:** 2026-12-14 · **How to read:** hot up to `<!-- end-hot -->` — §1 status, §3 backlog table, §4 open decisions. Cold: §2 release plan, §5 `F-NNN` queue (from the app), §6 `S-NNN` queue (from the Appium suite), §8 item bodies. History: `LOGS.md`.

## 1. Status
- **Current release:** R1 and the R2 db side are done on `dev` (R1 2026-12-11/12; R2 nickname, word of the day, rankings and Google linking 2026-12-13; history in `LOGS.md` §2). R4 db side (streak, milestone bonus, weekly ranking) on `dev` 2026-12-14 (`F-009`). Next: `R2-05` account deletion, when the app asks. Decisions D-13…D-19 are settled; the app mockups (`P0-02`) do not change tables.
- **14 migrations · 284 pgTAP assertions** (284/284 green locally and on `dev`, 2026-12-18) — same source as `PROJECT_CONTEXT.md` §1.
- **Queues:** `F-NNN` (§5): `F-010` done 2026-12-17, awaiting the app's Ack · `F-009` done 2026-12-14, acknowledged · `S-NNN` (§6): `S-003` done 2026-12-15, awaiting the suite's Ack · `B-NNN` opened by me (app §6): `B-008` done by the app and acknowledged (R4 contract, 2026-12-14). Closed requests: `LOGS.md` §1.
- **Repository:** branch `master`, remote `origin` = private GitHub repo (first commit 2026-12-12). **Environment:** Supabase CLI via `npx supabase` (3.6.0); Docker 29.10.1 (down on 2026-12-14: start Docker Desktop before `supabase test db`); linked to `jogo-forca-dev` (sa-east-1); local and `dev` migrations in sync. `prod` (`jogo-forca-prod`) created 2026-12-17: 14 migrations applied (2026-12-18, word batch 2 + `S-004`; `B-009` to the app).

---

## 3. Prioritized backlog
> ID prefix = the app's release. Body in §8. A delivered item is `[x]` in §2 and becomes ≤ 3 lines in `LOGS.md` §2.

| ID | Item | Summary | Detail |
|---|---|---|---|
| R2-05 | Account deletion | `delete_my_account` (Play policy) | §8 |

---

## 4. Open decisions
- **Q-02** (final review, 2026-12-13): the word of the day uses the 300 medium words of the shared pool (word batch 2, 2026-12-18), one per day, never reused → pool empty around **2027-10** (from the first daily call on `dev`/`prod`); `daily_status` then answers `unavailable`. Decide before then: a daily-only pool or adding medium words (word generation cost: `AGENTS.md` §3.7).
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
- [x] Streak, milestone bonus, weekly ranking (`R4-01`, `F-009`) — on `dev` 2026-12-14 (`LOGS.md` §2)

## 5. Queue of requests from the app (`app-jogo-forca`) — prefix `F-NNN`
> Open entry for the app's session. Format in `AGENTS.md` §10. The app opens items `open`; this session triages and closes them; a closed item leaves after the app's `Ack` (`AGENTS.md` `[R-QUEUE]`).

### Requests
- **ID:** `F-009`
- **Date / origin:** 2026-12-14 · app R4-01 engagement (operator decisions 2026-12-14; mockups 29–31, page "R4 · engajamento")
- **Request:** daily streak with milestone bonus + weekly ranking. Server-authoritative (D-08): the app only shows what the RPCs return.
  - **Streak:** consecutive BRT days (`private.brt_today()`) with the **word of the day won**; a lost daily or a day without a won daily resets it (next win = 1). Non-anonymous only, like the daily (D-19).
  - **Milestone bonus** (config table, tunable): 3 → +10 · 7 → +25 · 15 → +50 · 30 → +100, then +100 every 30 days (60, 90…). Added **after** the ×2 (not multiplied) to the finishing daily game's `points`, so it counts for level, `total_points`, overall and weekly rankings. Bonuses already earned stay when the streak resets.
  - **`GameState.breakdown`** (finished daily): add `streakDays` (streak after this game; 0 when lost) and `streakBonus` (0 when no milestone); `total` already includes it.
  - **`daily_status`**: add `streak` (current count: today's win included when `done`/won; yesterday's count still alive before today is played; 0 when broken), `nextMilestone` and `nextBonus` (the next milestone above the count a win today would reach — e.g. streak 6, not played → 7 / 25; once today is `done` and won, the milestone strictly above `streak` — streak 7 → 15 / 50). Please send `streak`, `streakDays` and `streakBonus` as numbers (0), never JSON null.
  - **Weekly ranking:** `get_ranking('weekly')` = sum of `games.points` finished from Monday 00:00 BRT to now (all kinds), nickname-only like the others; row `{position, nickname, totalPoints}`, same `me`. Tie-break your call (suggestion: earlier reach is hard to know → words solved in the week, then account age, as overall).
  - pgTAP for the streak (day gap, loss reset, milestone at 3/7/15/30/60, bonus outside ×2), and the weekly window (Sunday 23:59 vs Monday 00:00 BRT). Then a `B-NNN` with the final contract.
- **Status:** done on 2026-12-14 (LOGS.md §2) — operator approved the design (streak computed from the games) on 2026-12-14; `20261215020317_r4_streak_weekly.sql` on `dev`, 247/247 locally and on `dev`; contract in `PROJECT_CONTEXT.md` §8 (`daily_status`, `get_ranking`, `GameState.breakdown`); weekly tie-break: words solved in the week → account age. App adoption: `B-008`.
- **Ack:** 2026-12-14 (app: contract matches `5c27609`, `B-008` done; suite `T-013`)

- **ID:** `F-010`
- **Date / origin:** 2026-12-17 · app R5-01 nickname filter (operator decision D-40; spec `app-jogo-forca/docs/superpowers/specs/2026-12-17-r5-improvements-design.md` part 1)
- **Request:** stronger nickname filter in `set_nickname`, still db-only (the app keeps no copy of the list). Same error `JF014`; no app-visible contract change expected.
  - **Normalization before matching:** keep the current one (lowercase, accents removed, `.`/`_` removed) and add the map `0→o 1→i 3→e 4→a 5→s 7→t` plus collapsing runs of the same letter (`porrrra` → `porra`), applied to the nickname (and to the terms, so the list stays readable).
  - **Bigger `private.blocked_terms`:** pt-BR insults and sexual terms, slurs and prejudice terms (race, gender, sexuality, religion, disability), common English profanity. Length ≥ 4 stays the false-hit guard; shorter terms only as whole-nickname matches if you see the need (your call).
  - **Existing nicknames are not re-checked** (ranking is `dev`-only; `prod` starts empty).
  - **pgTAP:** refused — `p0rr4`, `porrrra`, `p.o.r.r.a`, one English term, one slur variant with a digit; accepted — a list of ordinary pt-BR names/nicknames that contain no term (false-hit guard), e.g. `Marcos`, `Bruna_22`, `ana.paula`. Then close with the note (contract unchanged or what changed).
- **Status:** done on 2026-12-17 (LOGS.md §1) — `20261217225319_f010_nickname_filter.sql` on `dev`, `nickname.test.sql` 18 → 28, 269/269 locally and on `dev`; filter described in `PROJECT_CONTEXT.md` §6 (D-23). Contract unchanged (`JF014`). Deviation, on purpose: repeated letters are matched by turning each term into a pattern where every letter may repeat (`porra` → `p+o+r+r+a+`) instead of collapsing the terms (`pora` would hit `temporada`, `corporal`); short or ambiguous terms (`fdp`, `krl`, `puta`, `dick`…) are `whole_only`. Known false hit kept from R2: `viado` inside `aviador`.
- **Ack:** 2026-12-17 (app: contract unchanged, `JF014` already mapped; suite `T-015`, no new APK)

## 6. Queue of requests from the Appium suite (`appium-jogo-forca`) — prefix `S-NNN`
> Open entry for the suite's session: test data, fixed words, test accounts, dev-only seeds. Bugs seen by the suite go to the app (`Q-NNN`), not here.

### Requests
- **ID:** `S-004`
- **Date / origin:** 2026-12-18 · suite, app `T-018` (R5-03 email + password accounts, D-42) items (2)–(5): create account → 6-digit code, sign in, forgot password → code + new password, address already taken. The suite cannot read an email inbox (operator decision 2026-12-18: a QA helper in the db, not a real inbox).
- **Request:** dev-only QA helpers, test addresses only (e.g. a fixed QA domain/prefix such as `qa+<id>@…`, same guard spirit as `private.test_players`):
  - `qa_last_email_code(p_email)` → the last 6-digit code issued for that address (signup confirmation and password recovery), or null; never for a non-test address.
  - `qa_delete_email_account(p_email)` → removes that test auth user and its profile, so each run creates a fresh account (no growth in `dev`, no real address ever stored).
  - Both refuse on `prod`; callable with the anon key + a QA guard like the other `qa_*` helpers.
- **Validate:** suite writes the `T-018` (2)–(5) scenarios with a disposable test address per run, reads the code through the helper, deletes the account in the scenario's cleanup.
- **Status:** done on 2026-12-18 — option (A) on `dev` and `prod` (`20261218115535_s004_qa_email_helpers.sql`, `qa_email.test.sql` 15, 284/284 locally and on `dev`; worst case ~1 s local, ~1.8 s on `dev`, anon timeout 3 s).
  - `dev` allow-list = the operator's dedicated Gmail with plus addressing (`<account>+%@gmail.com`, only in git-ignored `supabase/dev/s004_qa_emails.local.sql`; the operator hands the account to the suite's env).
  - End to end on `dev` via REST: code read (~0.9 s), `email_change` verified on the same user, password set, sign-in, delete `true`, non-test `JF018`. `prod` refuses (empty allow-list). Not validated: the suite's own run of `T-018`.
  - App told in `B-010`. Finding:
  - (A) recover the code by matching the stored hash against the 1,000,000 possible codes inside the helper (no dashboard change, real SMTP keeps working; depends on an Auth internal hashing format);
  - (B) a Send Email Hook on `dev` that stores codes (dashboard change by the operator; the hook replaces SMTP, so real emails stop on `dev` unless it also forwards them);
  - (C) no db helper: the suite uses `auth.admin.generateLink` with a `dev` service-role key kept in its git-ignored env.
  - Guard in every option: a QA address allow-list (domain/prefix) empty in migrations and filled only by a `supabase/dev/*` script, so `prod` always refuses. `qa_delete_email_account` is straightforward (same guard).
- **Ack:** 2026-12-18 (suite: adopted; `T-018` (2)–(5) start once the operator puts the dedicated QA inbox in the suite's git-ignored `env.local.json` `qa.emailInbox`)
- **ID:** `S-003`
- **Date / origin:** 2026-12-15 · suite, app `T-013` (R4-01 streak) items (1) and (2): the positive streak paths cannot be reached by the suite.
- **Request:** dev-only QA helpers, QA accounts only (`private.test_players`), like `qa_reset_player`:
  - (a) seed a won-daily history: N consecutive won daily games ending yesterday (BRT), so `daily_status.streak` = N before today is played (e.g. N = 2 → a win today reaches the 3-day milestone, +10);
  - (b) today's daily word for the calling QA account (or a fixed QA daily word), so the suite can **win** the daily on purpose (today it is random, D-20) and assert `result_text_streak`, `result_text_streak_next` and the total with `breakdown.streakBonus`.
  - Names and shape are your call; please send the contract back here. `qa_reset_player` should keep clearing everything (a) creates.
- **Status:** done on 2026-12-15 (LOGS.md §1) — `20261215031108_qa_streak_helpers.sql` on `dev`, 259/259 locally and on `dev`. Contract (also `PROJECT_CONTEXT.md` §8/§9):
  - (a) `rpc qa_seed_streak(p_days)` (QA only, 0–365): replaces your daily games before today with `p_days` won ones ending yesterday, 0 points → `{streak, nextMilestone, nextBonus}`; errors `JF009` not QA, `JF017` bad count. Then `daily_status.streak` = N; N = 2 → today's win: `streakDays` 3, `streakBonus` 10, `total` = ×2 total + 10.
  - (b) the QA account's daily word is always `PORTA-RETRATO` (medium; hints in §9), set on `dev`; normal players keep the shared word. `qa_reset_player` clears the seeded games. Order per run: `qa_reset_player` → `qa_seed_streak(N)` → `start_daily` → win.
- **Ack:** 2026-12-15 (suite: new 5.7, 5.8 green 2x on `dev` — streak 2 card, day-3 win +10 inside the total, `T-013` closed)

## 8. Backlog item details

#### R2-05 Account deletion
- Deletes profile, games and auth user; Play account-deletion policy.

