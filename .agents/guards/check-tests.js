#!/usr/bin/env node
/**
 * `[R-TESTGUARD]`: lists the existing tests a change touched: file deleted, existing lines changed or removed, skip mark
 * added. New tests and pure renames are not listed. It cannot tell a legitimate change from a loosened test: it shows
 * the reviewer where to look, so it exits 0 unless `--strict` is given.
 *
 * Usage: `node .agents/guards/check-tests.js [base] [--strict]`. Compares the working tree with the merge base of
 * `base` (default `HEAD` = what is not committed yet) and HEAD. On a pull request: `origin/<target>`, with full history
 * (`fetch-depth: 0`). Exit 1 = findings with `--strict`; exit 2 = could not compare.
 * Adjust TEST_FILE and SKIP_MARK to the project (`[R-ONLY]`).
 */
const { spawnSync } = require('node:child_process');

const TEST_FILE = /(?:^|\/)(?:tests?|__tests__|specs?|e2e|features|androidTest)\/(?!.*\.(?:md|txt)$)|\.(?:test|spec|cy)\.\w+$|\.feature$|(?:Test|Tests|IT)\.(?:kt|java|cs)$|(?:^|\/)test_[^/]+\.py$|_test\.\w+$/;
const SKIP_MARK = /\.(?:skip|fixme)\b|\bx(?:it|describe|test)\(|@(?:skip|wip|ignore|disabled)\b|\bpytest\.mark\.(?:skip|skipif|xfail)\b|\bunittest\.skip|\bt\.Skip/i;

const args = process.argv.slice(2);
const strict = args.includes('--strict');
const base = args.find((a) => !a.startsWith('--')) || 'HEAD';

function git(...a) {
  const r = spawnSync('git', ['-c', 'core.quotepath=off', ...a], { encoding: 'utf8', maxBuffer: 256 * 1024 * 1024 });
  return r.status === 0 ? r.stdout : null;
}
function stop(message) {
  console.error(`❌ check-tests — ${message}`);
  process.exit(2);
}

const root = git('rev-parse', '--show-toplevel');
if (root === null) stop('not a git repository');
process.chdir(root.trim());
const from = (git('merge-base', '--end-of-options', base, 'HEAD') || '').trim();
if (!from) stop(`base "${base}" not found, or no common history with HEAD (on CI: fetch-depth: 0)`);

const fields = (git('diff', '--name-status', '-M', '-z', from) ?? stop('git diff failed')).split('\0');
const findings = []; // { file, text }
for (let i = 0; i < fields.length - 1;) {
  const status = fields[i++][0];
  const old = fields[i++];
  const file = status === 'R' || status === 'C' ? fields[i++] : old;
  if (!TEST_FILE.test(old) && !TEST_FILE.test(file)) continue;
  if (status === 'D') {
    findings.push({ file, text: 'test file deleted' });
    continue;
  }
  const diff = (git('diff', '-M', '-U0', '--no-color', '--no-ext-diff', from, '--', old, file) ?? stop('git diff failed')).split('\n');
  const start = diff.findIndex((l) => l.startsWith('@@'));
  const body = start < 0 ? [] : diff.slice(start);
  const count = (sign, re) => body.filter((l) => l[0] === sign && l.slice(1).trim() && (!re || re.test(l))).length;
  const removed = count('-');
  const skips = count('+', SKIP_MARK) - count('-', SKIP_MARK);
  if (removed) findings.push({ file, text: `${removed} existing line(s) changed or removed` });
  if (skips > 0) findings.push({ file, text: `${skips} skip mark(s) added` });
}

if (!findings.length) console.log('✅ check-tests — no existing test changed');
else {
  const escape = (s) => s.replace(/%/g, '%25').replace(/\r/g, '%0D').replace(/\n/g, '%0A').replace(/:/g, '%3A').replace(/,/g, '%2C');
  console.log(`⚠️ check-tests — ${findings.length} change(s) to existing tests; each one needs its reason ([R-TESTGUARD]):`);
  for (const { file, text } of findings) {
    console.log(process.env.GITHUB_ACTIONS === 'true' ? `::warning file=${escape(file)}::${escape(file)} — ${text} ([R-TESTGUARD])` : ` - ${file} — ${text}`);
  }
}
process.exit(strict && findings.length ? 1 : 0);
