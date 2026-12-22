#!/usr/bin/env node
/**
 * `[R-DESTRUCT]`: Claude Code `PreToolUse` hook for the shell tools. A command that loses work or data makes the agent
 * stop and ask the operator (`permissionDecision: "ask"`); any other command goes on as usual.
 *
 * `.claude/settings.json`:
 *   { "hooks": { "PreToolUse": [ { "matcher": "Bash|PowerShell", "hooks": [ { "type": "command", "command": "node",
 *     "args": ["${CLAUDE_PROJECT_DIR}/.agents/guards/ask-destructive.js"] } ] } ] } }
 *
 * It is a list of known patterns, not a sandbox: a script file, an alias or an API call gets past it. Production
 * credentials out of the agent's reach and tested backups remain the real protection. Add the project's own commands
 * to PATTERNS.
 */
const REGENERABLE = /^(?:\.\/)?(?:[\w.-]+\/)*(?:node_modules|dist|build|out|target|coverage|\.cache|\.gradle|__pycache__|\.pytest_cache|\.mypy_cache|\.ruff_cache|test-results|playwright-report)\/?$/;

const git = (rest) => new RegExp(`\\bgit\\b(?:\\s+-\\S+|\\s+(?<=-[Cc]\\s+)\\S+)*\\s+${rest}`);
const PATTERNS = [
  [git('reset\\b.*\\s--hard\\b'), 'git reset --hard discards uncommitted work'],
  [git('clean\\b(?!.*\\s(?:-\\w*n|--dry-run))(?=.*\\s(?:-\\w*f|--force))'), 'git clean deletes untracked files'],
  [git('push\\b.*\\s(?:--force\\S*|-\\w*f\\w*|\\+\\S+|--delete|-d|--mirror)(?=\\s|$)'), 'this push rewrites or deletes remote history'],
  [git('checkout\\b.*\\s(?:--\\s+\\S|\\.(?=\\s|$))'), 'git checkout of files discards uncommitted work'],
  [git('restore\\b(?!.*\\s(?:--staged|-S)(?=\\s|$)(?!.*\\s(?:--worktree|-W)(?=\\s|$)))'), 'git restore discards uncommitted work'],
  [git('stash\\s+(?:drop|clear)\\b'), 'the stash is lost'],
  [git('branch\\b.*\\s-\\w*D'), 'the branch may hold unmerged commits'],
  [git('(?:filter-branch|filter-repo)\\b'), 'this rewrites history'],
  [/\bRemove-Item\b.*\s-Rec\w*/i, 'recursive delete'],
  [/\bDROP\s+(?:TABLE|DATABASE|SCHEMA)\b/i, 'DROP deletes data'],
  [/\bTRUNCATE\s+(?:TABLE\s+)?["\w]/i, 'TRUNCATE deletes data'],
  [/\bDELETE\s+FROM\s+[\w."]+(?![\s\S]*\bWHERE\b)/i, 'DELETE without WHERE empties the table'],
  [/\b(?:supabase\s+db|prisma\s+migrate)\s+reset\b|\bdropdb\b/, 'this recreates or deletes the database'],
  [/\b(?:terraform|tofu|pulumi)\s+destroy\b|\bkubectl\s+delete\b/, 'this destroys infrastructure'],
  [/\bdocker(?:\s+|-)compose\b.*\sdown\b.*\s(?:-v|--volumes)(?=\s|$)|\bdocker\s+volume\s+(?:rm|prune)\b/, 'this deletes volumes'],
  [/\bgh\s+(?:repo|release)\s+delete\b/, 'this deletes it on GitHub'],
];

/** `rm -r` of anything besides folders a build recreates. */
function recursiveRm(segment) {
  const m = segment.match(/(?:^|\s)rm\s+(.*)$/);
  if (!m) return false;
  const words = m[1].split(/\s+/).filter(Boolean);
  if (!words.some((w) => /^-\w*[rR]|^--recursive$/.test(w))) return false;
  return words.filter((w) => !w.startsWith('-')).some((w) => w.includes('..') || !REGENERABLE.test(w));
}

/** Why the command needs the operator, or null. */
function reason(command) {
  for (const segment of command.split(/&&|\|\||[;\n|]/)) {
    if (recursiveRm(segment)) return 'recursive delete';
    const hit = PATTERNS.find(([re]) => re.test(segment));
    if (hit) return hit[1];
  }
  return null;
}

let input = '';
process.stdin.setEncoding('utf8');
process.stdin.on('data', (chunk) => { input += chunk; });
process.stdin.on('end', () => {
  let command;
  try {
    command = JSON.parse(input).tool_input.command;
  } catch {
    console.error('ask-destructive: input is not a tool call; nothing checked');
    return;
  }
  const why = typeof command === 'string' ? reason(command) : null;
  if (!why) return;
  process.stdout.write(JSON.stringify({
    hookSpecificOutput: { hookEventName: 'PreToolUse', permissionDecision: 'ask', permissionDecisionReason: `[R-DESTRUCT] ${why}. Approve only if this exact target may be lost.` },
  }));
});
