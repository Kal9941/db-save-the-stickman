#!/usr/bin/env node
/**
 * `[R-COMMIT]`: every commit of a branch, and the pull request title and body, follow Conventional Commits and carry no
 * AI attribution. The title matters most: with a squash merge it becomes the commit on the main branch.
 *
 * Usage: `node .agents/guards/check-commits.js [base] [--allow-attribution]`. Checks `base..HEAD` (default
 * `origin/main`), merge commits left out. On a pull request, pass the title and the body in PR_TITLE and PR_BODY, with
 * full history (`fetch-depth: 0`). Exit 1 = findings; exit 2 = could not compare.
 */
const { spawnSync } = require('node:child_process');

const HEADER = /^(?:build|chore|ci|docs|feat|fix|perf|refactor|revert|style|test)(?:\([^()\s][^()]*\))?!?: \S|^Revert "/;
const ATTRIBUTION = /^\s*(?:Co-Authored-By:.*\b(?:claude|anthropic|copilot|cursor|gemini|openai|codex)\b|Claude-Session:|\W*Generated (?:with|by) \W*(?:claude|copilot|cursor|gemini|codex)|https:\/\/claude\.ai\/code\/)/im;

const args = process.argv.slice(2);
const allowAttribution = args.includes('--allow-attribution');
const base = args.find((a) => !a.startsWith('--')) || 'origin/main';

const log = spawnSync('git', ['log', '--no-merges', '--format=%h%x1f%B%x1e', '--end-of-options', `${base}..HEAD`], { encoding: 'utf8', maxBuffer: 64 * 1024 * 1024 });
if (log.status !== 0) {
  console.error(`❌ check-commits — cannot compare with "${base}" (on CI: fetch-depth: 0)`);
  process.exit(2);
}
const commits = log.stdout.split('\x1e').map((c) => c.trim()).filter(Boolean).map((c) => c.split('\x1f'));

const findings = [];
const checkHeader = (where, text) => {
  const header = text.split('\n')[0];
  if (!HEADER.test(header)) findings.push(`${where}: "${header}" is not \`<type>(<scope>): <title>\``);
};
const checkAttribution = (where, text) => {
  if (!allowAttribution && ATTRIBUTION.test(text)) findings.push(`${where}: AI attribution in the message`);
};
for (const [hash, message] of commits) {
  checkHeader(hash, message);
  checkAttribution(hash, message);
}
if (process.env.PR_TITLE) checkHeader('PR title', process.env.PR_TITLE);
if (process.env.PR_BODY) checkAttribution('PR body', process.env.PR_BODY);

if (findings.length) {
  console.error(`❌ check-commits — ${findings.length} problem(s) ([R-COMMIT]):`);
  for (const f of findings) console.error(` - ${f}`);
  process.exit(1);
}
console.log(`✅ check-commits — ${commits.length} commit(s) OK`);
