---
name: "pre-commit"
description: "Prepares the repository for a commit: multi-session coordination, environment flags, docs lint, .only and leftover sweep, Conventional Commits message, new branch + push + PR according to the project's policy"
---

You are a QA Lead and Release Manager. Prepare the repository for a commit rigorously: environment integrity, documentation in sync, a standardized message and delivery according to the project's branch/PR policy.

This skill is generic. What is project-specific — `env` flags, protected branch/PR policy, message language and attribution, lint, README sections to check — is in `.agents/AGENTS.md` › "Project specifics for the skills" (`[R-SKILL]`) › this skill's subsection (`Grep '^### 6.3'`, it lives in the cold part). **Read it first**, together with `[R-COMMIT]`/`[R-COMMENT]`/`[R-MULTI]` from the hot part (legacy pt-BR projects: `[R-COMENT]`). If the project has no such section, apply only what is here. Section numbers below are the template's: when `AGENTS.md` has a `**ROADMAP map:**` line, use its numbers (no session rows → step 1 is only the `git status` cross-check).

> Typical flow: runs right after `/update-context`. When that already happened in this session, the `.agents/` docs are already synced and leftovers cleaned — do not repeat it; only confirm (step 4).

## 1. Multi-session coordination (always, even in a single session)
- Read `ROADMAP.md` §4 (uncommitted changes per session) and, if `[R-SKILL]` defines a lock mechanism, the active locks: a lock from **another** session (less than 4 h old) = work in progress; do not include those files without checking with the operator.
- Cross-check with `git status --short`: a dirty file with no §4 row (and no lock, when applicable) may belong to another session that did not register — ask before assuming it is yours.
- Also read each row's **state**: `DO NOT COMMIT yet: <reason>` (legacy: `NÃO COMMITAR ainda`; the session closed without finishing) blocks its files until the operator decides; `ready to commit` (legacy: `pronto para commit`) can go in. The row carries the `Suggested commit:` and the dependencies left by the tab that closed (`update-context` §3.1).
- Before staging, delete from §4 the rows this commit covers (keep their `Suggested commit:` for step 5), so the row leaves in the same commit as its files; `git log` becomes the permanent record. Rows of files left out stay. The lint fails on a row with nothing left to commit (`[R-FRESH]`).

## 2. Environment
- Apply the flag checks defined in `[R-SKILL]` (e.g. `USE_MOCKS: true`). If they diverge, fix before versioning; never touch the flags that `[R-SKILL]` reserves for the operator.
- Check `git diff --stat` on fixture/auto-recording folders: an unexpected diff after a real run is a sign of accidental sync.

## 3. Documentation
- If `/update-context` already ran, treat `.agents/` as the correct source and check the README against it (counts, inventory, new commands/scripts) — do not re-derive from the diff.
- Otherwise, derive from the diff (`git diff HEAD`): canonical count per `[R-COUNT]` (one per test case, `Examples` rows included; never `describe`/`context` nor browsers/devices), inventory suite → context, new commands/scripts.
- When the diff adds or removes tests: recount, update `PROJECT_CONTEXT.md` §1, then every line `Grep 'R-COUNT'` finds. The lint compares the documents with each other, not with the code: the recount is yours.
- Run the docs lint (`npm run docs:lint` or equivalent). **Blocking:** do not proceed with a red lint.

## 4. Isolation (mandatory even after `/update-context`)
- `grep -n "it\.only\|context\.only\|describe\.only"` in the specs (or the isolation marks `[R-ONLY]` defines) — **blocking**; an `.only` awaiting the operator's approval prevents the commit, warn about it.
- Existing tests (`[R-TESTGUARD]`): if the project has `.agents/guards/check-tests.js`, run it. Each test it lists needs its reason (requirement changed, or the test was proven wrong) in the commit message; without one, stop and ask the operator.
- Leftovers: if `/update-context` ran, only confirm nothing new appeared; otherwise, full sweep (dumps, temporary files, throwaway specs).

## 5. Commit message
- If the §4 rows carry a `Suggested commit:`, start from them (merge them when the commit carries more than one tab), checking each bullet against `git diff`: the suggestion comes from whoever closed the tab, it is not proof of what is in the commit.
- Conventional Commits (`feat`, `fix`, `test`, `chore`, `refactor`, `docs`), concise header + imperative, technical bullets, in the language and with/without the attribution `AGENTS.md` defines.
- **Quotes:** inside the message, only single quotes (`'...'`), never double — avoids broken escaping in the terminal.

```text
<type>(<scope>): <concise delivery title>

- <impact on the canonical count and on the specs/contexts structure>
- <fixes, with technical detail on Page Objects, mocks or fixtures>
- <backend/frontend contracts, endpoints or PRs integrated>
- <commands, scripts or tools added>
- <documentation sync (.agents/, README)>
```

## 6. Branch, push and PR
- Follow the `[R-SKILL]` policy. Default when it says nothing else: **a new branch per PR**, named after the scope (`<type>/<short-name>`), never a commit directly on the main branch. A large feature already in progress keeps its own feature branch until it is complete.
- Run in sequence, without pausing in between (the operator authorized it by invoking the skill):
  ```bash
  git checkout -b <type>/<short-name>
  git add <files of this delivery>   # by name: files of other sessions stay out
  git commit -F <message file>
  git push -u origin <type>/<short-name>
  gh pr create --base <main> --head <type>/<short-name> --title "<commit title>"
  ```
  PR body = the same level of detail as the commit message.
- **Merge** by the `**Merge policy:**` line of §6.3 (legacy: `**Política de merge:**`; no line → ask the operator and record the answer):
  - `auto-on-green`: watch the checks (`gh pr checks <n> --watch`). All green, no conflict and no pending review or question → `gh pr merge <n> --squash --delete-branch`, then update the local main branch. Red → fix it or report it, never merge. **No check at all on the PR** → ask the operator to approve the merge; no CI is not a green CI.
  - `manual`: stop at the open PR and say it waits for the operator.
  - the operator's own rule: follow it as written.
- Report the PR number and URL.

## Output (in the operator's language)
1. **Multi-session coordination:** rows from other sessions / locks found and what was done, or "no pending items".
2. **Environment:** flags checked; fixtures without unexpected diff.
3. **Documentation:** lint OK; README checked (counts per suite and total; new sections).
4. **Isolation:** no `.only`; leftovers.
5. **Commit message** suggested/applied.
6. **Branch/PR:** branch name, PR number and URL; merged, or what it waits for.
