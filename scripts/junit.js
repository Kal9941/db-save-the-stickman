// Turns the test output of this repository into JUnit XML that Allure can read.
//   node scripts/junit.js <pg_prove --verbose output> <node:test JUnit> <output folder>
// pgTAP has no JUnit of its own, and node:test writes its cases outside a <testsuite>, which Allure ignores.
'use strict';
const { existsSync, mkdirSync, readFileSync, writeFileSync } = require('node:fs');
const path = require('node:path');

const escape = (text) => text.replace(/[\x00-\x08\x0b\x0c\x0e-\x1f]/g, '')
  .replace(/&/g, '&amp;').replace(/</g, '&lt;').replace(/>/g, '&gt;').replace(/"/g, '&quot;');

function parse(tap) {
  const files = [];
  let file;
  for (const line of tap.split(/\r?\n/)) {
    if (/^Test Summary Report|^Files=/.test(line)) break;
    const header = line.match(/^(\S.*\.sql) \.+\s*$/);
    if (header) {
      file = { name: path.posix.basename(header[1]), plan: null, stopped: false, tests: [] };
      files.push(file);
      continue;
    }
    if (!file) continue;
    const plan = line.match(/^1\.\.(\d+)/);
    const result = line.match(/^(not )?ok (\d+)(?: - (.*?))?(?: # (SKIP|TODO)\b ?(.*))?$/);
    if (plan) file.plan = Number(plan[1]);
    else if (result) {
      const [, not, number, name, directive, reason] = result;
      file.tests.push({ name: name || `test ${number}`, ok: !not, directive, reason, detail: [] });
    } else if (line.startsWith('Dubious')) file.stopped = true;
    else if (line.startsWith('#') && file.tests.length) file.tests.at(-1).detail.push(line.slice(1));
  }
  return files;
}

function testCase(file, name, test) {
  const open = `    <testcase classname="${escape(file.name)}" name="${escape(name)}"`;
  if (test.directive) {
    const reason = test.directive === 'TODO' ? `todo: ${test.reason}` : test.reason;
    return `${open}><skipped message="${escape(reason)}"/></testcase>`;
  }
  if (test.ok) return `${open}/>`;
  return `${open}><failure message="${escape(test.message || test.name)}">${escape(test.detail.join('\n'))}</failure></testcase>`;
}

function fromPgProve(tap) {
  const files = parse(tap);
  const total = tap.match(/^Files=\d+, Tests=(\d+)/m);
  if (!total) throw new Error('no pg_prove summary in the output: the run did not reach its end');
  const read = files.reduce((sum, file) => sum + file.tests.length, 0);
  if (read !== Number(total[1])) throw new Error(`read ${read} tests, pg_prove counted ${total[1]}`);

  let failed = 0;
  const suites = files.map((file) => {
    const ran = file.tests.length;
    if (file.stopped || file.plan === null || ran !== file.plan) {
      let message = `planned ${file.plan} tests, ran ${ran}`;
      if (file.plan === null) message = 'stopped before its plan';
      else if (ran === file.plan) message = 'ended with an error after its last test';
      file.tests.push({ name: 'the file runs to its end', ok: false, message, detail: ['The error is in the log of the job.'] });
    }
    const seen = new Map();
    const cases = file.tests.map((test) => {
      // Allure takes two cases with one name for a retry of the same test.
      const times = (seen.get(test.name) || 0) + 1;
      seen.set(test.name, times);
      return testCase(file, times > 1 ? `${test.name} (${times})` : test.name, test);
    });
    const skipped = file.tests.filter((test) => test.directive).length;
    const failures = file.tests.filter((test) => !test.ok && !test.directive).length;
    failed += failures;
    return `  <testsuite name="${escape(file.name)}" tests="${cases.length}" failures="${failures}" skipped="${skipped}">\n`
      + `${cases.join('\n')}\n  </testsuite>\n`;
  });
  // pg_prove also refuses a run for reasons that no single test shows, such as numbers out of order.
  if (!failed && /^Result: FAIL/m.test(tap)) {
    suites.push('  <testsuite name="pg_prove" tests="1" failures="1" skipped="0">\n    <testcase classname="pg_prove" name="the run is accepted">'
      + `<failure message="pg_prove refused the run">${escape(tap.slice(tap.indexOf('Test Summary Report')))}</failure></testcase>\n  </testsuite>\n`);
  }
  return `<?xml version="1.0" encoding="utf-8"?>\n<testsuites>\n${suites.join('')}</testsuites>\n`;
}

function fromNodeTest(xml, suite) {
  return xml.replace('<testsuites>', `<testsuites>\n<testsuite name="${escape(suite)}">`)
    .replace(/<\/testsuites>\s*$/, '</testsuite>\n</testsuites>\n');
}

function main([tap, node, output]) {
  mkdirSync(output, { recursive: true });
  // The node:test part first: it is still worth keeping when the database run broke.
  if (existsSync(node)) writeFileSync(path.join(output, 'node-test.xml'), fromNodeTest(readFileSync(node, 'utf8'), 'node:test'));
  writeFileSync(path.join(output, 'pgtap.xml'), fromPgProve(readFileSync(tap, 'utf8')));
}

if (require.main === module) main(process.argv.slice(2));

module.exports = { fromPgProve, fromNodeTest };
