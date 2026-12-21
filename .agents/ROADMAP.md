# ROADMAP.md — Status, Release Plan, Backlog and Queues · bd-jogo-forca

> **Updated:** 2026-12-14 · **How to read:** hot up to `<!-- end-hot -->` — §1 status, §3 backlog table, §4 open decisions. Cold: §2 release plan, §5 `F-NNN` queue (from the app), §6 `S-NNN` queue (from the Appium suite), §8 item bodies. History: `LOGS.md`.

## 1. Status
- **Current release:** R1 and the R2 db side are done on `dev` (R1 2026-12-11/12; R2 nickname, word of the day, rankings and Google linking 2026-12-13; history in `LOGS.md` §2). R4 db side (streak, milestone bonus, weekly ranking) on `dev` 2026-12-14 (`F-009`). R6 db side 2026-12-20: `F-014` minimum app version, `F-015`/`R2-05` account deletion on `dev`. Decisions D-13…D-19 are settled; the app mockups (`P0-02`) do not change tables.
- **24 migrations (2 private) · 404 pgTAP assertions** (404/404 green locally and on `dev`, 2026-12-21)
- Public hardening (operator 2026-12-18, before the repo goes public): red-team review (mine + an independent subagent) → anti-farm migration `20261218193000_sec_public_hardening.sql` on `dev` and `prod`, QA email helpers for signed-in QA accounts only, word pool private (git-ignored: 2 migrations, `words.test.sql`, `supabase/words/*.json`, `docs/words/`), history rewritten without it, commits re-authored to the GitHub noreply address, published as the new public repo `Kal9941/db-save-the-stickman`; `B-013` done by the app (0.7.6.1), acknowledged.
  - Not done (low): `guess_letter`/`use_hint` lock the row by id before checking the owner; daily-word sharing between two accounts is inherent. — same source as `PROJECT_CONTEXT.md` §1.
- **Queues:** `F-NNN` (§5): none open · `S-NNN` (§6): `S-007` (disposable signed-in account) done 2026-12-21, waiting for the suite's Ack (F-009…F-013, S-003…S-006 archived 2026-12-18; F-014…F-016 archived 2026-12-20) · `B-NNN` opened by me (app §6): `B-007`, `B-008`, `B-010`…`B-013` done and acknowledged; `B-009` (`prod` environment) done 2026-12-21, acknowledged (Google sign-in on `prod` still open in the app's `R6-01`) · `B-014` (email login dropped) done (app 0.7.7.3, D-56), acknowledged. Closed requests: `LOGS.md` §1.
- **Repository:** branch `master`, remote `origin` = public GitHub repo `Kal9941/db-save-the-stickman` (history rewritten 2026-12-18 without the private word pool; the old private repo was deleted).
  - **Environment:** Supabase CLI via `npx supabase` (3.6.0); Docker 29.10.1 (down on 2026-12-14: start Docker Desktop before `supabase test db`); linked to `jogo-forca-dev` (sa-east-1); local and `dev` migrations in sync (24, 2026-12-21), `prod` has the first 23. `prod` (`jogo-forca-prod`) created 2026-12-17: first 23 migrations applied (F-014/F-015/Q-03 on 2026-12-21, operator request; next ones only when the operator asks) (read-only check: 900 words, empty QA allow-lists, ranking baseline only at that check; the app's `prod` smoke ran on 2026-12-21, `B-009`).

---

## 3. Prioritized backlog
> ID prefix = the app's release. Body in §8. A delivered item is `[x]` in §2 and becomes ≤ 3 lines in `LOGS.md` §2.

| ID | Item | Summary | Detail |
|---|---|---|---|
| — | (empty: next items come from the app's requests) | | |

---

## 4. Open decisions
- ~~Q-03~~ done on 2026-12-20 (operator OK): S-004 QA email helpers removed by `20261221021951_q03_drop_qa_email_helpers.sql` on `dev` (2026-12-20) and `prod` (2026-12-21); `JF018` retired.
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
- [x] Account deletion (`R2-05`, `F-015`, 2026-12-20)
### R3 — Offline practice
- Nothing in the database (the offline pack is bundled in the app).
### R4 — Engagement
- [x] Streak, milestone bonus, weekly ranking (`R4-01`, `F-009`) — on `dev` 2026-12-14 (`LOGS.md` §2)

## 5. Queue of requests from the app (`app-jogo-forca`) — prefix `F-NNN`
> Open entry for the app's session. Format in `AGENTS.md` §10. The app opens items `open`; this session triages and closes them; a closed item leaves after the app's `Ack` (`AGENTS.md` `[R-QUEUE]`).

### Requests
- (none open; closed and acknowledged requests are in `LOGS.md` §1)

## 6. Queue of requests from the Appium suite (`appium-jogo-forca`) — prefix `S-NNN`
> Open entry for the suite's session: test data, fixed words, test accounts, dev-only seeds. Bugs seen by the suite go to the app (`Q-NNN`), not here.

### Requests
- **ID:** `S-007`
- **Date / origin:** 2026-12-21 · suite, app `T-031` item 2 (account deletion, `F-015`).
- **Request:** on `dev`, a disposable **signed-in** (non-anonymous) account the suite can delete through the app and get again on every run, without touching the shared QA account. Sign-ups are off and the `S-004` helpers are gone, so the suite cannot create one. Suggestion: a second allow-listed QA account plus a way for the main QA account to recreate it (same email and password) after `delete_my_account()`; the mechanism is yours to choose. Credentials only in the suite's `env.local.json`.
- **Validate:** app signed in with it → "Apagar conta" → "Conta apagada.", guest on Home, no `profiles` row left (the suite needs a way to check it); the next run signs in with it again.
- **Status:** done on 2026-12-21 — RPC `qa_recreate_account()` on `dev` (operator chose a migration; contract in `PROJECT_CONTEXT.md` §8, steps and address in §9).
  - Call it signed in as the main QA account: it recreates `qa-disposable@example.com` with that account's own password and answers `{email, hadUser, hadProfile}` about before the call, so calling it after the deletion is the check (both `false`).
  - Validated: pgTAP 404/404 locally and on `dev`; on the local stack, two full cycles through the API (password sign-in, game, `delete_my_account`, sign-in refused, recreate). **Not validated:** password sign-in with it on `dev` and the app's screens (yours).

(closed and acknowledged requests are in `LOGS.md` §1)

## 8. Backlog item details


