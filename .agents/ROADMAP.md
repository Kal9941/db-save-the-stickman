# ROADMAP.md — Status, Release Plan, Backlog and Queues · bd-jogo-forca

> **Updated:** 2026-12-14 · **How to read:** hot up to `<!-- end-hot -->` — §1 status, §3 backlog table, §4 open decisions. Cold: §2 release plan, §5 `F-NNN` queue (from the app), §6 `S-NNN` queue (from the Appium suite), §8 item bodies. History: `LOGS.md`.

## 1. Status
- **Current release:** R1 and the R2 db side are done on `dev` (R1 2026-12-11/12; R2 nickname, word of the day, rankings and Google linking 2026-12-13; history in `LOGS.md` §2). R4 db side (streak, milestone bonus, weekly ranking) on `dev` 2026-12-14 (`F-009`). R6 db side 2026-12-20: `F-014` minimum app version, `F-015`/`R2-05` account deletion on `dev`. Decisions D-13…D-19 are settled; the app mockups (`P0-02`) do not change tables.
- **22 migrations (2 private) · 390 pgTAP assertions** (390/390 green locally and on `dev`, 2026-12-20)
- Public hardening (operator 2026-12-18, before the repo goes public): red-team review (mine + an independent subagent) → anti-farm migration `20261218193000_sec_public_hardening.sql` on `dev` and `prod`, QA email helpers for signed-in QA accounts only, word pool private (git-ignored: 2 migrations, `words.test.sql`, `supabase/words/*.json`, `docs/words/`), history rewritten without it, commits re-authored to the GitHub noreply address, published as the new public repo `Kal9941/db-save-the-stickman`; `B-013` done by the app (0.7.6.1), acknowledged.
  - Not done (low): `guess_letter`/`use_hint` lock the row by id before checking the owner; daily-word sharing between two accounts is inherent. — same source as `PROJECT_CONTEXT.md` §1.
- **Queues:** `F-NNN` (§5): `F-016` in triage, **priority** (Auth SMTP fails on email change, app `Q-006`) · `S-NNN` (§6): none open (F-009…F-013, S-003…S-006 archived 2026-12-18; F-014, F-015 archived 2026-12-20) · `B-NNN` opened by me (app §6): `B-007`, `B-008`, `B-010`…`B-013` done and acknowledged; `B-009` (`prod` environment) `in triage` on the app side, waiting for the operator's `prod` keys. Closed requests: `LOGS.md` §1.
- **Repository:** branch `master`, remote `origin` = public GitHub repo `Kal9941/db-save-the-stickman` (history rewritten 2026-12-18 without the private word pool; the old private repo was deleted).
  - **Environment:** Supabase CLI via `npx supabase` (3.6.0); Docker 29.10.1 (down on 2026-12-14: start Docker Desktop before `supabase test db`); linked to `jogo-forca-dev` (sa-east-1); local and `dev` migrations in sync (22, 2026-12-20). `prod` (`jogo-forca-prod`) created 2026-12-17: the first 20 migrations applied (F-014/F-015 not yet; only when the operator asks) (2026-12-18, read-only check: 900 words, empty QA allow-lists, ranking baseline only; `B-009` to the app).

---

## 3. Prioritized backlog
> ID prefix = the app's release. Body in §8. A delivered item is `[x]` in §2 and becomes ≤ 3 lines in `LOGS.md` §2.

| ID | Item | Summary | Detail |
|---|---|---|---|
| — | (empty: next items come from the app's requests) | | |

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
- [x] Account deletion (`R2-05`, `F-015`, 2026-12-20)
### R3 — Offline practice
- Nothing in the database (the offline pack is bundled in the app).
### R4 — Engagement
- [x] Streak, milestone bonus, weekly ranking (`R4-01`, `F-009`) — on `dev` 2026-12-14 (`LOGS.md` §2)

## 5. Queue of requests from the app (`app-jogo-forca`) — prefix `F-NNN`
> Open entry for the app's session. Format in `AGENTS.md` §10. The app opens items `open`; this session triages and closes them; a closed item leaves after the app's `Ack` (`AGENTS.md` `[R-QUEUE]`).

### Requests
- **ID:** `F-016`
- **Date / origin:** 2026-12-20 · app `Q-006` (suite `A-005`, operator by hand on the phone, APK 0.7.6.1); **priority** (operator). Blocks `R5-03` / `T-018`.
- **Type:** Auth config fix (`dev`; check `prod`, same SMTP account).
- **Request:** on `dev`, `auth.updateUser { email }` for an anonymous user fails with `HTTP 500 unexpected_failure` "Error sending email change email". Reproduced by REST on 2026-12-20 ~22:55 BRT (fresh guest from `/auth/v1/signup`, `PUT /auth/v1/user` `{"email":"…@example.com"}`; `error_id` `01a29649-aa3a-7039-ab99-7df57c2d7c33`); the app saw the same at 22:32:22 and 22:38:52 BRT. The SMTP send fails, so no code ever leaves.
- **Fix wanted:** read the `dev` Auth logs for that `error_id` and fix the cause (custom SMTP: Gmail app password revoked/expired, sender address, host/port 465 vs 587, or the "Change Email Address" template), then confirm `prod`'s SMTP the same way before the Play launch. Tell the app the server reason, if any is worth a clearer message.
- **Status:** in triage (2026-12-20, db) — cause found in the `dev` Auth logs (`request_id` `01a29649-…`, 01:49:01Z): Gmail SMTP answered `535 5.7.8 Username and Password not accepted` (BadCredentials): the Gmail app password in the custom SMTP settings was revoked or changed. Not a template, host or port problem; nothing to fix in this repository.
  - **Waiting for the operator:** create a new app password on the game's Gmail account (2-step verification on), paste it in `dev` Dashboard → Authentication → SMTP Settings (and in `prod`, if `prod` uses the same account), then I re-test with a fresh guest. App message: the server reason is a config failure, not a user error; a generic "não foi possível enviar o e-mail, tente mais tarde" fits.

## 6. Queue of requests from the Appium suite (`appium-jogo-forca`) — prefix `S-NNN`
> Open entry for the suite's session: test data, fixed words, test accounts, dev-only seeds. Bugs seen by the suite go to the app (`Q-NNN`), not here.

### Requests
- (none open; closed and acknowledged requests are in `LOGS.md` §1)

## 8. Backlog item details


