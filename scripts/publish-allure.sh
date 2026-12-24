#!/usr/bin/env bash
# Replaces the gh-pages branch with reports/allure-report as a single commit, so the repository does
# not grow with each publication (the trend travels inside the report, in history/).
# Usage: publish-allure.sh <remote url>
set -euo pipefail
remote=$1
cd reports/allure-report
[ -f index.html ] && [ -d history ] || { echo "::error title=Allure::not a complete report"; exit 1; }

touch .nojekyll # Pages serves the files as they are
rm -rf .git
git init --quiet --initial-branch=gh-pages
git add --all
git -c user.name='github-actions[bot]' -c user.email='41898282+github-actions[bot]@users.noreply.github.com' \
  commit --quiet -m "docs: publish Allure report of ${GITHUB_SHA:-local}"
git push --quiet --force "$remote" gh-pages
