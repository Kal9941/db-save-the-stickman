#!/usr/bin/env bash
# Pre-commit privacy check for a public repository (AGENTS.md [R-PRIVATE]). Exit 1 on any finding.
# 1) no tracked file matches .gitignore; 2) every sensitive path class is ignored; 3) no secret in the staged diff.
cd "$(git rev-parse --show-toplevel)" || exit 1
fail=0

tracked=$(git ls-files -ci --exclude-standard)
if [ -n "$tracked" ]; then
  echo "FAIL tracked files that .gitignore should exclude (git rm --cached them):"; echo "$tracked"; fail=1
fi

for p in .env .env.local supabase/.env supabase/.temp/project-ref supabase/.branches/x supabase/snippets/x.sql \
         secrets.properties env.local.json service-account.json credentials.json key.pem release.keystore \
         supabase/dev/qa.local.sql db.dump .claude/settings.local.json x.local.sql users.csv .pgpass \
         supabase/migrations/20261212101922_r1_words.sql supabase/migrations/20261218123320_words_batch2.sql \
         supabase/migrations/20261224000000_f018_words_en_es.sql \
         supabase/tests/words.test.sql supabase/words/r1-words.json docs/words/x.md; do
  git check-ignore -q --no-index "$p" || { echo "FAIL not ignored: $p"; fail=1; }
done

# Secrets and project-specific identifiers in what is about to be committed
if git diff --cached -U0 -- . ':!.agents/check-private.sh' | grep -nE '^\+.*(sb_secret_[A-Za-z0-9]|sb_publishable_[A-Za-z0-9]|eyJ[A-Za-z0-9_-]{20,}\.|[a-z]{20}\.supabase\.co|-----BEGIN [A-Z ]*PRIVATE KEY|SUPABASE_ACCESS_TOKEN=|sbp_[A-Za-z0-9]{20,})'; then
  echo "FAIL secret or project identifier in the staged diff (lines above)"; fail=1
fi

# Personal emails in what is about to be committed (fixtures use example.com; the README author line is allowed)
if git diff --cached -U0 -- . ':!.agents/check-private.sh' ':!README.md' | grep -nE '^\+.*[A-Za-z0-9._%+-]+@(gmail|outlook|hotmail|yahoo|icloud|live)\.[a-z.]+'; then
  echo "FAIL personal email address in the staged diff (lines above)"; fail=1
fi

[ $fail -eq 0 ] && echo "OK privacy check: nothing sensitive tracked or staged"
exit $fail
