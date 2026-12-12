# R1-03 Word seed — design

> **Date:** 2026-12-12 · **Backlog:** `ROADMAP.md` R1-03 · **Decision:** app `Q-01` closed by the operator on 2026-12-12 · **Status:** approved by the operator on 2026-12-12
> **Sources:** app decisions D-11, D-13, D-14, D-15, D-17 (`app-jogo-forca/.agents/ROADMAP.md` §8 `P0-01`); R1-02 schema (`words`, `categories`); R1-04 RPCs; rules `[R-MIGR]`, `[R-TEST]`, `[R-COMMENT]`.

## 1. Intent
The database has no words (`dev`: 0 words, 0 categories, 0 games), so `start_or_resume_game` answers `JF008` and the app cannot be played for real. This item creates the first word pool. The operator's concern is **hint quality**: every word's hints must make sense and lead to the word, checked by an independent agent per word before anything is created in the database.

## 2. Goals, non-goals, anti-goals
- **Goals:** 300 pt-BR words in 10 categories × 30 (10 easy · 10 medium · 10 hard each); 3 hints per word, vaguest → clearest (D-15); each word evaluated blind by its own fresh agent; failures rewritten and re-evaluated; one migration with the approved pool, same in `dev` and `prod` (D-11); pgTAP checks on the pool.
- **Non-goals:** words for the offline pack (R3, bundled in the app, D-24); word of the day (R2-03); test fixtures for the Appium suite (`S-NNN`, dev-only); later batches (new migrations).
- **Anti-goals:** a hint that contains the word, its root or a translation; a hint about letters or length ("começa com B", "tem 5 letras"); wrong facts; misspelled pt-BR; offensive, sexual, violent or politically divisive words or hints; brand names; a word that is guessable from hint 1 alone; a word whose 3 hints do not lead to it.

## 3. Constraints
- Schema (R1-02): `words.word` uppercase with accents, only `A–Z`, accented vowels, `Ç`, `Ñ`, single space or hyphen between parts (`words_word_format`); `word` unique across all categories; `hints text[]` of exactly 3 non-empty texts; `difficulty` in `easy`/`medium`/`hard`; `categories.name` unique.
- Keyboard is A–Z (D-13): accented letters are revealed by their base key, so accents are fine.
- Levels 4–5 see only hints 1 and 2 (`level_config.max_hints = 2`): **hint 2 must be enough without hint 3**.
- The pool ships as a migration (D-11, `[R-MIGR]`), not in `seed.sql`; pushing to `dev` needs the operator's OK at the CLI prompt.

## 4. Approaches (operator picked A on 2026-12-12)
- **A — one fresh agent per word, blind first (picked).** The agent gets only the category and the three hints, guesses the word after hint 1, after hints 1–2 and after all three; then the word is revealed and it judges the hints. A failed word is rewritten and judged by another fresh agent, up to 2 rewrites; still failing → listed for the operator. Only approach that tests what matters to the player (do the hints lead to the word?). Cost: ~300 agents plus re-evaluations.
- **B — one agent per word, word visible.** Rejected: an evaluator who knows the answer finds any hint "makes sense"; it misses hints that do not lead to the word.
- **C — one agent per category.** Rejected: 10 agents instead of 300, but no per-word independent evaluation, which the operator asked for.

## 5. Categories and counts (operator, 2026-12-12)
`Animais` · `Frutas` · `Comidas` · `Profissões` · `Objetos da casa` · `Esportes` · `Países` · `Corpo humano` · `Natureza` · `Instrumentos musicais` — 30 words each: 10 `easy`, 10 `medium`, 10 `hard`.

## 6. Word and hint rules (my calls)
- **Difficulty:** `easy` = everyday word a child knows, about 4–7 letters; `medium` = well known but longer or less frequent, about 6–10 letters; `hard` = less common, long, compound, or with rare letters (K, W, Y, Ç, X, Z), still known to an adult Brazilian. Proper nouns only in `Países`.
- **Hints:** pt-BR, at most 60 characters, a description (never the word, its root, a derived word or a translation, never letters/length), each one narrower than the previous; hint 1 places the word in a broad space, hint 2 should be enough for a player who also sees the revealed letters, hint 3 nearly gives it away.

## 7. Evaluation (one fresh agent per word)
- **Mechanism (my call):** Claude Code subagents dispatched from the working session (no API key or extra setup). Each is a fresh `general-purpose` agent on Sonnet (good pt-BR at a fraction of the most capable model's cost; the operator may change it), told to use **no tools** and answer only from its prompt; while evaluations run, the word list lives in the session scratchpad, not in the repo, so a stray file read cannot reveal the answer. Phase 1 is the first prompt; phase 2 goes to **the same agent** as a second turn (it has seen its own blind guesses, and the word was never in the first prompt). I write each verdict to `r1-evaluation.json` as it returns. Waves of about 10 in parallel.
- **Independence:** each agent sees only one word's material; no other words or earlier verdicts. A rewrite is judged by a new agent.
- **Phase 1 (blind):** input = category + the word's pattern as the player sees it (one `_` per letter, spaces and hyphens shown, e.g. `__-__-_______`) + hints. Output = top-3 guesses after hint 1, after hints 1–2, after hints 1–3.
- **Phase 2 (revealed):** input adds the word and its difficulty. Output = verdict per check below, a suggested difficulty and short reasons.
- **Pass rules** (guesses compared after removing accents and case):
  1. word in the top 3 after all three hints;
  2. word in the top 3 after hints 1–2 (levels 4–5 never see hint 3);
  3. for `medium` and `hard` words, the word is **not** the first guess after hint 1 alone (with the pattern, an easy word may be; my call, so easy words stay easy);
  4. phase 2: facts correct, pt-BR spelling and accents correct, order vaguest → clearest, no anti-goal from §2, category right.
- **Difficulty mismatch** (agent suggests another level): not a failure; I move the word if the category's 10/10/10 split allows, otherwise keep it and list it for the operator.
- **Failure:** I rewrite the hints (or swap the word) and send it to a new agent; at most 2 rewrites per slot; still failing → the slot gets a different word, evaluated the same way, and the case is listed for the operator. The pool is always exactly 300 (10/10/10 per category) before the migration is generated; the pgTAP counts stay exact.

## 8. Files and flow
1. `supabase/words/r1-words.json` — source of truth: `[{category, word, difficulty, hints: [h1, h2, h3]}]`, written by me per category.
2. `supabase/words/r1-evaluation.json` — every agent verdict per word and attempt (kept for audit).
3. `docs/words/2026-12-12-r1-word-review.md` — short report for the operator: counts, pass rate, every rewrite, words still failing, difficulty moves.
4. Operator reviews the report and the list; on approval, a script `supabase/words/build-migration.js` (Node, like `lint-agents.js`) generates `supabase/migrations/<ts>_r1_words.sql` from the JSON (categories + words, idempotent `on conflict do nothing`).
5. `supabase/tests/words.test.sql` (pgTAP, written before the migration): 10 categories; 300 active words; 30 per category; 10 per difficulty per category; every word passes the schema format; no hint contains the word's normalized form (`translate(upper(hint))`); no duplicate hint within a word.
6. Local `db reset && test db` green → operator's OK → push to `dev` → `test db --remote` green → `PROJECT_CONTEXT.md` §6/§9/§10, `ROADMAP.md`, `LOGS.md`, `B-NNN` to the app (live play unblocked).

## 8.1 Out of scope
The `prod` project does not exist yet (P-05: created near R2); applying this migration there belongs to that setup.

## 9. Left to the builder
Exact agent prompt wording; JSON field names beyond those above; wave size; migration timestamp; how the report is laid out; the JSON → SQL escaping.
