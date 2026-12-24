#!/usr/bin/env bash
# Generates reports/allure-report from the JUnit XML found in the given folders.
# The trend history comes from the published report (gh-pages); the first run has none.
# Usage: allure-report.sh <folder with JUnit XML>...
set -euo pipefail
ALLURE_VERSION=2.46.2 # pinned; needs Java (preinstalled on the GitHub runners)
results=reports/allure-results
remote=${ALLURE_REMOTE:-origin}

rm -rf "$results"
mkdir -p "$results"
# Numbered copies: two folders may hold files with the same name. A missing folder stops the script on purpose,
# because a report without one of the suites would look complete.
files=$(find "$@" -name '*.xml')
n=0
while IFS= read -r file; do
  n=$((n + 1))
  [ -z "$file" ] || cp "$file" "$results/$n-$(basename "$file")"
done <<<"$files"
# When no test ran, an empty report must not replace the published one.
if ! grep -rqs '<testcase' "$results"; then
  echo "::error title=Allure::no test results in $*"
  exit 1
fi

# ls-remote exits 2 only when the branch does not exist: any other failure must not silently drop the trend.
code=0
git ls-remote --exit-code --heads "$remote" gh-pages >/dev/null || code=$?
if [ "$code" -eq 0 ]; then
  git fetch --quiet --depth 1 "$remote" gh-pages
  git archive FETCH_HEAD history | tar -x -C "$results"
elif [ "$code" -ne 2 ]; then
  echo "::error title=Allure::could not read gh-pages (git exit $code)"
  exit "$code"
fi

if [ -n "${GITHUB_RUN_ID:-}" ]; then
  run_url="$GITHUB_SERVER_URL/$GITHUB_REPOSITORY/actions/runs/$GITHUB_RUN_ID"
  cat >"$results/executor.json" <<JSON
{"name":"GitHub Actions","type":"github","buildName":"#$GITHUB_RUN_NUMBER","buildOrder":$GITHUB_RUN_NUMBER,"buildUrl":"$run_url"}
JSON
  printf 'Commit=%s\nRun=%s\n' "$GITHUB_SHA" "$run_url" >"$results/environment.properties"
fi

npx --yes "allure-commandline@$ALLURE_VERSION" generate "$results" --clean -o reports/allure-report
