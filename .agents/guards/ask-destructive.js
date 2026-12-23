#!/usr/bin/env node
/**
 * `[R-DESTRUCT]`: Claude Code `PreToolUse` hook for the shell tools. A command that loses work or data makes the agent
 * stop and ask the operator (`permissionDecision: "ask"`); any other command goes on as usual.
 *
 * `.claude/settings.json`:
 *   { "hooks": { "PreToolUse": [ { "matcher": "Bash|PowerShell", "hooks": [ { "type": "command", "command": "node",
 *     "args": ["${CLAUDE_PROJECT_DIR}/.agents/guards/ask-destructive.js"] } ] } ] } }
 *
 * It does not ask when nothing is lost: a recursive delete inside the system's temporary folder, of folders a build
 * recreates or of `zz-*` throwaways; a reset of the local Supabase database (rebuilt from migrations and seed); text that
 * only mentions a command (commit message, heredoc written to a file, `echo`). A path it cannot resolve is asked about.
 *
 * It is a list of known patterns, not a sandbox: a script file, an alias or an API call gets past it. Production
 * credentials out of the agent's reach and tested backups remain the real protection. Add the project's own commands
 * to PATTERNS.
 */
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');

const REGENERABLE = /^(?:\.\/)?(?:[\w.-]+\/)*(?:node_modules|dist|build|out|target|coverage|\.cache|\.gradle|__pycache__|\.pytest_cache|\.mypy_cache|\.ruff_cache|test-results|playwright-report|\.features-gen|\.superpowers\/sdd|zz-[^/]+)(?:\/[\w.*-]+)*\/?$/;

const WORD = `(?:"[^"]*"|'[^']*'|[^\\s"'])+`; // a shell word, quoted parts included
const GIT = `\\bgit(?:\\.exe)?(?:\\s+(?:-[Cc]|--git-dir|--work-tree)\\s+${WORD}|\\s+-${WORD})*\\s+`; // git and its global options
const git = (rest) => new RegExp(GIT + rest);
const PATTERNS = [
  [git('reset\\b.*\\s--hard\\b'), 'git reset --hard discards uncommitted work'],
  [git('clean\\b(?!.*\\s(?:-\\w*n|--dry-run))(?=.*\\s(?:-\\w*f|--force))'), 'git clean deletes untracked files'],
  [git('push\\b.*\\s(?:--force\\S*|-\\w*f\\w*|\\+\\S+|:\\S+|--delete|-d|--mirror)(?=\\s|$)'), 'this push rewrites or deletes remote history'],
  [git('checkout\\b.*\\s(?:--\\s+\\S|\\.(?=\\s|$))'), 'git checkout of files discards uncommitted work'],
  [git('(?:checkout|switch)\\b.*\\s(?:-\\w*f\\w*|--force|--discard-changes)(?=\\s|$)'), 'a forced switch discards uncommitted work'],
  [git('worktree\\s+remove\\b.*\\s(?:-f+|--force)(?=\\s|$)'), 'the worktree may hold uncommitted work'],
  [git('restore\\b(?!.*\\s(?:--staged|-S)(?=\\s|$)(?!.*\\s(?:--worktree|-W)(?=\\s|$)))'), 'git restore discards uncommitted work'],
  [git('stash\\s+(?:drop|clear)\\b'), 'the stash is lost'],
  [git('branch\\b(?:.*\\s-\\w*D|(?=.*\\s(?:-\\w*d\\w*|--delete)(?=\\s|$))(?=.*\\s(?:-\\w*f\\w*|--force)(?=\\s|$)))'), 'the branch may hold unmerged commits'],
  [/\bcmd(?:\.exe)?\s+\/{1,2}c\b.*\b(?:rd|rmdir|del|erase)\b.*\s\/{1,2}s\b/i, 'recursive delete'],
  [git('(?:filter-branch|filter-repo)\\b'), 'this rewrites history'],
  [git('rm\\b(?!.*\\s--cached)(?=.*\\s(?:-\\w*f|--force))'), 'git rm --force discards uncommitted work'],
  [/\bsupabase\s+db\s+reset\b.*\s--(?:linked|db-url)\b|\bprisma\s+migrate\s+reset\b|\bdropdb\b/, 'this recreates or deletes the database'],
  [/\b(?:terraform|tofu|pulumi)\s+destroy\b|\bkubectl\s+delete\b/, 'this destroys infrastructure'],
  [/\bdocker(?:\s+|-)compose\b.*\sdown\b.*\s(?:-v|--volumes)(?=\s|$)|\bdocker\s+volume\s+(?:rm|prune)\b/, 'this deletes volumes'],
  [/\bgh\s+(?:repo|release)\s+delete\b|\bgh\s+api\b.*\s(?:-X\s*|--method[\s=]+)DELETE\b/i, 'this deletes it on GitHub'],
  [git('(?:update-ref\\b.*\\s-d\\b|reflog\\s+(?:expire|delete)\\b)'), 'commits may become unreachable'],
  [/\bdocker\s+system\s+prune\b.*\s--volumes\b/, 'this deletes volumes'],
  [/\bsupabase\s+projects\s+delete\b/, 'this deletes the project'],
  [/\brobocopy\b.*\s\/(?:mir|purge)\b/i, 'files missing in the source are deleted from the target'],
  [/\brsync\b(?!.*\s(?:-\w*n\w*|--dry-run)(?=\s|$)).*\s--delete/, 'files missing in the source are deleted from the target'],
];

const SQL_PATTERNS = [ // tested on each statement, which may span lines
  [/\bDROP\s+(?:TABLE|DATABASE|SCHEMA)\b/i, 'DROP deletes data'],
  [/\bTRUNCATE\s+(?:TABLE\s+["\w]|["\w.]+\s*(?:$|[,"']|CASCADE\b|RESTART\b))/i, 'TRUNCATE deletes data'],
  [/\bDELETE\s+FROM\s+[\w."`\\]+(?![\w."`\\])(?![^"']*\bWHERE\b)/i, 'DELETE without WHERE empties the table'],
];

const TMP = os.tmpdir().replace(/\\/g, '/');
const TMP_ROOTS = [TMP, realpath(TMP), '/tmp'].map(comparable).filter((r) => r.length > 1);
const TMP_VARS = ['TEMP', 'TMP', 'TMPDIR'];
/** Commands whose quoted arguments are only text, unless a pipe hands that text to something that runs it. */
const TEXT_COMMAND = new RegExp(`^[\\s({]*(?:\\w+=\\S*\\s+)*(?:echo|printf|cat|grep|rg|gh|${GIT}(?:commit|tag|log|grep)|Write-Output|Write-Host|Select-String)\\s`);
const RUNS_INPUT = /\|[^|;&\n]*\b(?:(?:ba|z|da)?sh|pwsh|powershell|iex|Invoke-Expression|xargs|node|python3?|psql|mysql|mariadb|sqlite3)\b|<\(/;

function realpath(p) {
  try {
    return fs.realpathSync.native(p).replace(/\\/g, '/');
  } catch {
    return p;
  }
}

/** Normalized path to compare: no trailing slash; on Windows, `/c/x` = `C:\x` and case does not matter. */
function comparable(p) {
  const n = path.posix.normalize(p).replace(/(.)\/$/, '$1');
  return process.platform === 'win32' ? n.replace(/^\/([a-z])(?=\/)/i, '$1:').toLowerCase() : n;
}

/** The command on as few lines as the shell sees: an escaped line break only continues the line. */
const joinLines = (command, escape) => command.replace(escape === '`' ? /`\r?\n/g : /\\\r?\n/g, ' ');

/** The command without what is only text: comments, heredoc bodies and quoted arguments of TEXT_COMMAND. */
function withoutText(command, powershell) {
  const escape = powershell ? '`' : '\\';
  if (RUNS_INPUT.test(command)) return joinLines(command, escape);
  const source = command.replace(/((?:^|[\s;&|(])(?:cat|tee|git|gh)\b[^\n;&|]*<<-?\s*(["']?)(\w+)\2[^\n]*\n)([\s\S]*?)(\n?[ \t]*\3(?=[\s)]|$))/g,
    (all, head, quote, _tag, body, end) => (!quote && /\$\(|`/.test(body) ? all : head + end));
  let out = '';
  let start = 0; // where the current simple command starts in `out`
  let substitution = false; // the current command has a quoted `$(…)`: its quotes no longer delimit plain text
  for (let i = 0; i < source.length; i++) {
    const c = source[i];
    const lineBreak = c === escape && source.slice(i + 1).match(/^\r?\n/);
    if (lineBreak) {
      out += ' '; // the line goes on
      i += lineBreak[0].length;
    } else if (c === escape) {
      out += c + (source[++i] ?? '');
    } else if (c === '#' && /^$|\s/.test(source[i - 1] ?? '')) {
      while (i + 1 < source.length && source[i + 1] !== '\n') i++;
    } else if (c === '"' || c === "'") {
      const hereString = powershell && source[i - 1] === '@';
      let end = hereString ? source.indexOf(`\n${c}@`, i) + 1 : i + 1;
      if (!hereString) while (end < source.length && source[end] !== c) end += c === '"' && source[end] === escape ? 2 : 1;
      if (end <= i || end >= source.length) return joinLines(source, escape); // unbalanced: check it all
      const text = source.slice(i, end + 1);
      if (c === '"' && (text.includes('$(') || (!powershell && text.includes('`')))) substitution = true;
      out += !substitution && TEXT_COMMAND.test(out.slice(start)) ? c + c : text;
      i = end;
    } else {
      out += c;
      if (/[;&|\n]/.test(c)) {
        start = out.length;
        substitution = false;
      }
    }
  }
  return out;
}

/** Absolute path a shell word stands for, or null when that cannot be known from the command. */
function resolve(word, base, vars) {
  let known = true;
  const p = word.replace(/["']/g, '').replace(/\$\{(\w+)(?::\?[^}]*)?\}|\$(?:env:)?(\w+)/gi, (_, a, b) => {
    const value = vars.has(a || b) ? vars.get(a || b) : TMP_VARS.includes(a || b) ? TMP : null;
    if (value === null) known = false;
    return value;
  }).replace(/\\/g, '/');
  if (!known || !p || /[`${}()]|^[~-]/.test(p) || (/\s/.test(p) && !/["']/.test(word))) return null;
  if (/^(?:[a-z]:)?\//i.test(p)) return comparable(p);
  return base && comparable(`${base}/${p}`);
}

/** Records `NAME=value`. A name set twice, by a loop or by `read` is unknown (null). */
function assign(segment, base, vars) {
  for (const [, name, more, value] of segment.matchAll(/(?:^|[\s(])\$?(\w+)\s*?(\+?)=[ \t]*("[^"]*"|'[^']*'|\$\(mktemp -d\)|[^\s;&|]*)/g)) {
    const known = value === '$(mktemp -d)' ? `${TMP}/mktemp` : resolve(value, base, vars);
    vars.set(name, more || vars.has(name) ? null : known);
  }
  for (const [, names] of segment.matchAll(/\b(?:for|foreach|read)\b[\s(]+([^;\n]*)/g)) {
    for (const name of names.match(/\w+/g) || []) vars.set(name, null);
  }
}

/** A recursive delete of anything besides temporary folders, folders a build recreates and `zz-*` throwaways. */
function recursiveDelete(segment, base, vars, powershell) {
  const find = segment.match(/(?:^|[\s("'`{/])find\s+(.*\s-delete\b.*)$/);
  const cmdlet = segment.match(/\bRemove-Item\b(.*)$/i) || (powershell && segment.match(/(?:^|[\s("'{])(?:ri|rd|rmdir|del|erase)\s+(.*)$/i));
  const rimraf = segment.match(/(?:^[\s({]*|\bnpx\s+(?:-\S+\s+)*|\/)rimraf\s+(.*)$/); // always recursive
  const m = segment.match(/(?:^|[\s("'`{/])rm\s+(.*)$/) || cmdlet || find || rimraf;
  if (m && m === find && /\s-(?:empty|i?(?:name|path|regex|wholename))\b/.test(m[1])) return false; // only the files that match a filter
  if (!m || /\bgit\b[^"']*\srm\s/.test(segment)) return false; // git rm: see PATTERNS
  const words = m[1].replace(/\s-(?:ErrorAction|ea)\s+\S+/gi, '').replace(/(?:\d|&)?>>?\s*(?:&\d|\S+)|<\s*\S+/g, '')
    .match(/(?:"[^"]*"|'[^']*'|[^\s"'])+|["']/g) || [];
  const flag = powershell || m === cmdlet ? /^-(?:r|rf|fr|re\w*)(?::.*)?$/i : /^-(?:\w*r|-recursive$)/i; // PowerShell: not -Force or -Confirm
  if (m !== find && m !== rimraf && !words.some((w) => flag.test(w))) return false;
  const paths = m === find ? words.slice(0, words.findIndex((w) => w.startsWith('-'))) : words;
  const targets = paths.map((w) => (/[({]/.test(w) ? w : w.replace(/[)}]+$/, ''))).filter((w) => w.replace(/["']/g, '') && !w.startsWith('-'));
  return !targets.length || targets.some((w) => {
    const raw = w.replace(/["']/g, '').replace(/\\/g, '/');
    if (!raw.includes('..') && REGENERABLE.test(raw)) return false;
    const p = resolve(w, base, vars);
    return !p || !TMP_ROOTS.some((r) => p.startsWith(`${r}/`) && !/^[^/]*[*?[]/.test(p.slice(r.length + 1)));
  });
}

/** `git checkout <file>` without `--`: a word that exists on disk is a file, and its uncommitted changes are lost. */
function checkoutOfFile(segment, base, vars) {
  const m = segment.match(new RegExp(`${GIT}checkout\\s+(.*)$`));
  if (!m) return false;
  const words = m[1].match(new RegExp(WORD, 'g')) || [];
  if (words.some((w) => /^(?:-[bBtd]|--(?:orphan|track|detach|ours|theirs))$/.test(w))) return false;
  return words.some((w) => {
    const p = !w.startsWith('-') && base && resolve(w, base, vars);
    return p && fs.existsSync(p);
  });
}

/** Why the command needs the operator, or null. */
function reason(command, cwd, powershell) {
  const text = withoutText(command, powershell);
  const sql = text.split(';').map((s) => SQL_PATTERNS.find(([re]) => re.test(s))).find(Boolean);
  if (sql) return sql[1];
  const vars = new Map();
  let base = cwd ? cwd.replace(/\\/g, '/') : null; // folder relative targets start from; null = unknown
  let moved = false;
  const parts = text.split(/(&&|\|\||[;\n|]|(?<![<>&])&(?![&>]))/);
  for (let i = 0; i < parts.length; i += 2) {
    const segment = parts[i];
    if (moved && parts[i - 1] !== '&&') base = null; // the `cd` may have failed
    if (recursiveDelete(segment, base, vars, powershell)) return 'recursive delete';
    if (checkoutOfFile(segment, base, vars)) return 'git checkout of files discards uncommitted work';
    const hit = PATTERNS.find(([re]) => re.test(segment));
    if (hit) return hit[1];
    assign(segment, base, vars);
    if (/\b(?:cd|pushd|popd|Set-Location)\b/i.test(segment)) {
      const cd = segment.match(/^\s*(?:cd|pushd|Set-Location)\s+("[^"]*"|'[^']*'|\S+)\s*$/i);
      base = cd ? resolve(cd[1], base, vars) : null;
      moved = true;
    } else if (moved && segment.includes(')')) base = null; // end of a subshell
  }
  return null;
}

let input = '';
process.stdin.setEncoding('utf8');
process.stdin.on('data', (chunk) => { input += chunk; });
process.stdin.on('end', () => {
  let call;
  let command;
  try {
    call = JSON.parse(input);
    command = call.tool_input.command;
  } catch {
    console.error('ask-destructive: input is not a tool call; nothing checked');
    return;
  }
  const why = typeof command === 'string' ? reason(command, call.cwd, call.tool_name === 'PowerShell') : null;
  if (!why) return;
  process.stdout.write(JSON.stringify({
    hookSpecificOutput: { hookEventName: 'PreToolUse', permissionDecision: 'ask', permissionDecisionReason: `[R-DESTRUCT] ${why}. Approve only if this exact target may be lost.` },
  }));
});
