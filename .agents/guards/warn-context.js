#!/usr/bin/env node
/**
 * Claude Code `UserPromptSubmit` hook: tells the operator when the session context gets long. Every request reads the whole
 * context again, so a long session costs more per answer than a new one that starts from `.agents/`.
 *
 * `.claude/settings.json`:
 *   { "hooks": { "UserPromptSubmit": [ { "hooks": [ { "type": "command", "command": "node",
 *     "args": ["${CLAUDE_PROJECT_DIR}/.agents/guards/warn-context.js"] } ] } ] } }
 *
 * Warns at FIRST tokens and then at every STEP. Only the operator sees the message (`systemMessage`): it blocks nothing and
 * adds nothing to the model's context. The size comes from the last reply in the transcript, which may lag a little.
 */
const fs = require('node:fs');
const os = require('node:os');
const path = require('node:path');

const FIRST = 200_000;
const STEP = 100_000;
const TAIL = 4 * 1024 * 1024; // bytes read from the end of the transcript

/** Context size at the last reply of the main session, or null (no reply yet, or none since a compaction). */
function contextTokens(file) {
  const fd = fs.openSync(file, 'r');
  let text;
  try {
    const { size } = fs.fstatSync(fd);
    const buffer = Buffer.alloc(Math.min(size, TAIL));
    fs.readSync(fd, buffer, 0, buffer.length, size - buffer.length);
    text = buffer.toString('utf8');
  } finally {
    fs.closeSync(fd);
  }
  for (const line of text.split('\n').reverse()) {
    let entry;
    try {
      entry = JSON.parse(line);
    } catch {
      continue; // cut by the tail, or still being written
    }
    if (entry.subtype === 'compact_boundary') return null;
    const usage = entry.type === 'assistant' && !entry.isSidechain && entry.message?.usage;
    if (!usage) continue;
    const total = ['input_tokens', 'cache_read_input_tokens', 'cache_creation_input_tokens', 'output_tokens'].reduce((sum, k) => sum + (usage[k] || 0), 0);
    if (total) return total;
  }
  return null;
}

try {
  const call = JSON.parse(fs.readFileSync(0, 'utf8'));
  const tokens = contextTokens(call.transcript_path);
  if (tokens !== null) {
    const state = path.join(os.tmpdir(), `acf-context-${String(call.session_id).replace(/[^\w-]/g, '')}`);
    const before = fs.existsSync(state) ? Number(fs.readFileSync(state, 'utf8')) : 0;
    const step = tokens < FIRST ? 0 : Math.floor((tokens - FIRST) / STEP) + 1;
    if (step !== before) fs.writeFileSync(state, String(step));
    if (step > before) {
      const size = `${Math.floor(tokens / 1000)}k`;
      const pt = Intl.DateTimeFormat().resolvedOptions().locale.startsWith('pt');
      process.stdout.write(JSON.stringify({
        systemMessage: pt
          ? `[ACF] Contexto em ${size} tokens. Ao fechar a tarefa atual, rode /update-context e abra outra sessão: cada resposta relê tudo isso.`
          : `[ACF] Context at ${size} tokens. When the current task is done, run /update-context and start a new session: every answer reads all of it again.`,
      }));
    }
  }
} catch {
  // a warning must never get in the way of the prompt
}
