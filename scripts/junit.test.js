// Tests for the JUnit converter. pg_prove.tap is a real output of pg_prove 3.36: one green file, one with a failure,
// a skip and a todo, one that crashes in the middle and one that crashes before its plan.
'use strict';
const test = require('node:test');
const assert = require('node:assert/strict');
const { readFileSync } = require('node:fs');
const path = require('node:path');
const { fromPgProve, fromNodeTest } = require('./junit.js');

const TAP = readFileSync(path.join(__dirname, 'fixtures', 'pg_prove.tap'), 'utf8');
const count = (xml, tag) => xml.split(`<${tag}`).length - 1;
const caseOf = (xml, name) => xml.split('<testcase ').find((part) => part.includes(`name="${name}"`));

test('every assertion of every file becomes a test case', () => {
  const xml = fromPgProve(TAP);
  assert.equal(count(xml, 'testsuite '), 4);
  assert.match(xml, /<testsuite name="a_good.test.sql" tests="3" failures="0" skipped="0">/);
  assert.match(xml, /<testsuite name="b_bad.test.sql" tests="4" failures="1" skipped="2">/);
});

test('a failure carries what the test got and what it wanted', () => {
  const failed = caseOf(fromPgProve(TAP), 'one is two');
  assert.match(failed, /<failure message="one is two">/);
  assert.match(failed, /have: 1\n\s+want: 2/);
});

test('a skip and a todo are not failures', () => {
  const xml = fromPgProve(TAP);
  assert.match(caseOf(xml, 'test 3'), /<skipped message="no word pool"\/>/);
  assert.match(caseOf(xml, 'not yet'), /<skipped message="todo: later"\/>/);
});

test('a file that stops before its plan ends is a failure', () => {
  const xml = fromPgProve(TAP);
  assert.match(xml, /<testsuite name="c_crash.test.sql" tests="2" failures="1" skipped="0">/);
  assert.match(xml, /<failure message="planned 3 tests, ran 1">/);
  assert.match(xml, /<failure message="stopped before its plan">/);
});

test('a file with more tests than its plan is a failure', () => {
  const xml = fromPgProve('/t/x.test.sql .. \n1..1\nok 1 - a\nok 2 - b\nAll 1 subtests passed \n\nTest Summary Report\nFiles=1, Tests=2\nResult: FAIL\n');
  assert.match(xml, /<testsuite name="x.test.sql" tests="3" failures="1" skipped="0">/);
  assert.match(xml, /<failure message="planned 1 tests, ran 2">/);
});

test('a red run never becomes a green report', () => {
  const xml = fromPgProve('/t/x.test.sql .. \n1..2\nok 1 - a\nok 3 - b\n\nTest Summary Report\nFiles=1, Tests=2\nResult: FAIL\n');
  assert.match(xml, /<failure message="pg_prove refused the run">/);
});

test('repeated names stay apart and special characters are escaped', () => {
  const xml = fromPgProve(TAP);
  assert.ok(caseOf(xml, 'same name'));
  assert.ok(caseOf(xml, 'same name (2)'));
  assert.ok(caseOf(xml, 'first &lt;rule&gt; &amp; &quot;quotes&quot;'));
});

test('an output that does not add up is refused', () => {
  assert.throws(() => fromPgProve(TAP.replace('Tests=8', 'Tests=9')), /read 8 tests, pg_prove counted 9/);
  assert.throws(() => fromPgProve('Cannot connect to the database'), /no pg_prove summary/);
});

test('the tests of node:test get the suite that Allure needs', () => {
  const xml = fromNodeTest('<?xml version="1.0"?>\n<testsuites>\n\t<testcase name="a"/>\n</testsuites>\n', 'words');
  assert.match(xml, /<testsuites>\s*<testsuite name="words">\s*<testcase name="a"\/>\s*<\/testsuite>\s*<\/testsuites>/);
});
