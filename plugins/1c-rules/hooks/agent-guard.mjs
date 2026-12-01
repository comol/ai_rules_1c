import { createHash } from 'node:crypto';
import { mkdirSync, readFileSync, renameSync, writeFileSync } from 'node:fs';
import { basename, dirname, isAbsolute, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { decideSupport, devEnvValue, findDevEnvFile } from './support-guard.mjs';

const HERE = dirname(fileURLToPath(import.meta.url));
const RULES = JSON.parse(readFileSync(join(HERE, 'dangerous-commands.json'), 'utf8'));
const HOST = process.argv.includes('--host') ? process.argv[process.argv.indexOf('--host') + 1] : 'claude-code';
const FORCED_EVENT = process.argv.includes('--event') ? process.argv[process.argv.indexOf('--event') + 1] : '';
const PRE_EVENTS = new Set(['pretooluse', 'beforeshellexecution', 'beforereadfile']);
const POST_EVENTS = new Set(['posttooluse', 'afterfileedit', 'aftermcpexecution']);
const STOP_EVENTS = new Set(['stop']);

function readStdin() {
  return new Promise((resolveInput) => {
    const chunks = [];
    process.stdin.on('data', (chunk) => chunks.push(chunk));
    process.stdin.on('end', () => resolveInput(Buffer.concat(chunks).toString('utf8')));
    process.stdin.on('error', () => resolveInput(''));
  });
}

function projectDirectory(input) {
  const candidate = input.cwd || input.tool_input?.working_directory || input.workspace_roots?.[0]
    || process.env.CLAUDE_PROJECT_DIR || process.env.CURSOR_PROJECT_DIR || process.cwd();
  return resolve(candidate);
}

function commandText(input) {
  return String(input.command ?? input.tool_input?.command ?? input.tool_input?.input ?? '');
}

function collectPaths(value, out = [], depth = 0) {
  if (!value || depth > 6) return out;
  if (Array.isArray(value)) {
    for (const item of value) collectPaths(item, out, depth + 1);
    return out;
  }
  if (typeof value !== 'object') return out;
  for (const [key, item] of Object.entries(value)) {
    if (['file_path', 'filePath', 'path', 'filename', 'modulePath', 'xmlPath'].includes(key) && typeof item === 'string') {
      out.push(item);
    } else if (item && typeof item === 'object') {
      collectPaths(item, out, depth + 1);
    }
  }
  return out;
}

function absolutePath(pathValue, cwd) {
  return isAbsolute(pathValue) ? resolve(pathValue) : resolve(cwd, pathValue);
}

function isSecretPath(pathValue) {
  const name = basename(pathValue).toLowerCase();
  return name === '.env' || name === '.dev.env' || (/^\.(?:dev\.)?env\./.test(name) && !name.endsWith('.example'));
}

function deny(reason) {
  if (HOST === 'cursor') {
    return { permission: 'deny', user_message: reason, agent_message: reason };
  }
  return {
    hookSpecificOutput: {
      hookEventName: 'PreToolUse',
      permissionDecision: 'deny',
      permissionDecisionReason: reason,
    },
  };
}

function ask(reason) {
  if (HOST === 'cursor') {
    return { permission: 'ask', user_message: reason, agent_message: reason };
  }
  if (HOST === 'codex') return deny(`${reason} Codex не поддерживает подтверждение из PreToolUse: пользователь может выполнить проверенную команду самостоятельно.`);
  return {
    hookSpecificOutput: {
      hookEventName: 'PreToolUse',
      permissionDecision: 'ask',
      permissionDecisionReason: reason,
    },
  };
}

function message(text) {
  if (HOST === 'cursor') return { permission: 'allow', user_message: text, agent_message: text };
  return { systemMessage: text };
}

function commandDecision(input, cwd, envFile) {
  const command = commandText(input);
  for (const pathValue of collectPaths(input.tool_input).concat(collectPaths(input.file_path ? { file_path: input.file_path } : {}))) {
    if (isSecretPath(pathValue)) return deny(`[1c-safety] Чтение или изменение ${basename(pathValue)} запрещено: файл может содержать секреты.`);
  }
  if (!command) return null;
  const role = devEnvValue(envFile, 'INFOBASE_ROLE').toLowerCase();
  const confirmed = process.env.ONEC_IB_CONFIRMED === 'yes';
  for (const rule of RULES.rules) {
    if (rule.whenNonTestInfobase) {
      if (role === 'test' || confirmed) continue;
      if (new RegExp(rule.pattern, 'iu').test(command)) {
        const reason = `[1c-safety] ${rule.reason}`;
        return role === 'prod' ? deny(reason) : ask(reason);
      }
      continue;
    }
    if (new RegExp(rule.pattern, 'iu').test(command)) return deny(`[1c-safety] ${rule.reason}`);
  }
  return null;
}

function supportDecision(input, cwd, envFile) {
  const mode = devEnvValue(envFile, 'SUPPORT_GUARD').toLowerCase();
  if (mode === 'off') return null;
  const paths = collectPaths(input.tool_input).concat(collectPaths(input.file_path ? { file_path: input.file_path } : {}));
  for (const pathValue of paths) {
    const target = absolutePath(pathValue, cwd);
    const result = decideSupport(target, 'editable');
    if (result.status === 'allow') continue;
    const text = `[support-guard] ${result.reason}. Цель: ${target}. Рекомендуемый путь — расширение конфигурации; не обходите проверку записью через shell.`;
    return mode === 'deny' ? deny(text) : message(`ПРЕДУПРЕЖДЕНИЕ: ${text}`);
  }
  return null;
}

function sessionKey(input) {
  return [input.session_id || input.conversation_id || 'default', input.turn_id || input.generation_id || ''].join('-');
}

function statePath(cwd, input) {
  const digest = createHash('sha256').update(sessionKey(input)).digest('hex').slice(0, 24);
  return join(cwd, '.ai-rules', 'hooks', 'state', `${digest}.json`);
}

function readState(cwd, input) {
  try {
    const value = JSON.parse(readFileSync(statePath(cwd, input), 'utf8'));
    return { attempts: Number(value.attempts) || 0, files: value.files && typeof value.files === 'object' ? value.files : {} };
  } catch {
    return { attempts: 0, files: {} };
  }
}

function writeState(cwd, input, state) {
  const target = statePath(cwd, input);
  mkdirSync(dirname(target), { recursive: true });
  const temporary = `${target}.${process.pid}.tmp`;
  writeFileSync(temporary, `${JSON.stringify(state, null, 2)}\n`, 'utf8');
  renameSync(temporary, target);
}

function fileHash(pathValue) {
  try {
    return createHash('sha256').update(readFileSync(pathValue)).digest('hex');
  } catch {
    return null;
  }
}

function normalizeFileKey(pathValue) {
  const normalized = resolve(pathValue);
  return process.platform === 'win32' ? normalized.toLowerCase() : normalized;
}

function changedPaths(input) {
  const paths = collectPaths(input.tool_input).concat(collectPaths(input.file_path ? { file_path: input.file_path } : {}));
  const patch = String(input.tool_input?.command || '');
  for (const match of patch.matchAll(/^\*\*\*\s+(?:Add|Update|Delete) File:\s+(.+)$/gmu)) paths.push(match[1].trim());
  return paths;
}

function validationKind(toolName) {
  const name = String(toolName || '').toLowerCase();
  if (name.includes('verify_xml')) return 'xml';
  if (name.includes('syntaxcheck_file') || name.includes('onec_bsl_check')) return 'bsl';
  return '';
}

function responseObject(input) {
  let response = input.tool_response ?? input.tool_output ?? input.result_json ?? input.output;
  if (typeof response === 'string') {
    try { response = JSON.parse(response); } catch { return response; }
  }
  return response;
}

function responseSuccessful(input) {
  if (input.error_message || input.failure_type) return false;
  let failed = false;
  function visit(value, depth = 0) {
    if (failed || depth > 8 || value === null || value === undefined) return;
    if (typeof value === 'string') {
      if (/"(?:success|ok)"\s*:\s*false|"isError"\s*:\s*true|"errorCount"\s*:\s*[1-9]/u.test(value)) failed = true;
      return;
    }
    if (Array.isArray(value)) { for (const item of value) visit(item, depth + 1); return; }
    if (typeof value !== 'object') return;
    for (const [key, item] of Object.entries(value)) {
      if ((key === 'success' || key === 'ok') && item === false) failed = true;
      if ((key === 'isError' || key === 'is_error') && item === true) failed = true;
      if (key === 'errorCount' && Number(item) > 0) failed = true;
      if (key === 'errors' && Array.isArray(item) && item.length > 0) failed = true;
      visit(item, depth + 1);
    }
  }
  visit(responseObject(input));
  return !failed;
}

function recordPost(input, cwd) {
  const state = readState(cwd, input);
  for (const pathValue of changedPaths(input)) {
    if (!/\.(?:bsl|xml)$/iu.test(pathValue)) continue;
    const target = absolutePath(pathValue, cwd);
    const key = normalizeFileKey(target);
    state.attempts = 0;
    state.files[key] = { path: target, hash: fileHash(target), verifiedHash: null };
  }
  const kind = validationKind(input.tool_name);
  if (kind && responseSuccessful(input)) {
    const checkedPaths = collectPaths(input.tool_input);
    for (const pathValue of checkedPaths) {
      const target = absolutePath(pathValue, cwd);
      const key = normalizeFileKey(target);
      const current = state.files[key];
      if (current && current.path.toLowerCase().endsWith(`.${kind}`)) {
        current.hash = fileHash(target);
        current.verifiedHash = current.hash;
      }
    }
  }
  writeState(cwd, input, state);
  return null;
}

function stopDecision(input, cwd, envFile) {
  const state = readState(cwd, input);
  const pending = [];
  for (const [key, item] of Object.entries(state.files)) {
    const hash = fileHash(item.path);
    item.hash = hash;
    if (hash !== item.verifiedHash) pending.push(item);
  }
  if (pending.length === 0) {
    writeState(cwd, input, state);
    return null;
  }
  const configured = Number(devEnvValue(envFile, 'FIX_MAX_RETRIES'));
  const maxRetries = Number.isInteger(configured) && configured >= 1 && configured <= 10 ? configured : 3;
  state.attempts = Math.max(state.attempts + 1, Number(input.loop_count) + 1 || 0);
  writeState(cwd, input, state);
  const files = pending.map((item) => item.path).join(', ');
  const reason = `[1c-verify] Не завершайте работу: проверьте сохранённые файлы (${files}) через syntaxcheck_file для BSL и verify_xml для XML. Успешная проверка должна относиться к текущему содержимому. Попытка ${state.attempts}/${maxRetries}.`;
  if (state.attempts <= maxRetries) {
    if (HOST === 'cursor') return { followup_message: reason };
    return { decision: 'block', reason };
  }
  if (HOST === 'cursor') {
    process.stderr.write(`[1c-verify] Лимит ${maxRetries} повторов исчерпан. Файлы остались без подтверждённой проверки: ${files}.\n`);
    return null;
  }
  return message(`[1c-verify] Лимит ${maxRetries} повторов исчерпан. Файлы остались без подтверждённой проверки: ${files}. Не сообщайте, что проверка пройдена.`);
}

const raw = await readStdin();
let input = {};
try { input = raw.trim() ? JSON.parse(raw.replace(/^\uFEFF/, '')) : {}; } catch { input = {}; }
const event = (FORCED_EVENT || input.hook_event_name || '').toLowerCase();
const cwd = projectDirectory(input);
const envFile = findDevEnvFile(cwd);
let output = null;
try {
  if (PRE_EVENTS.has(event)) output = commandDecision(input, cwd, envFile) || supportDecision(input, cwd, envFile);
  else if (POST_EVENTS.has(event)) output = recordPost(input, cwd);
  else if (STOP_EVENTS.has(event)) output = stopDecision(input, cwd, envFile);
} catch (error) {
  const text = `[1c-hooks] Ошибка обработчика: ${String(error?.message || error).split('\n')[0]}`;
  output = PRE_EVENTS.has(event) ? deny(text) : message(text);
}
if (output) process.stdout.write(`${JSON.stringify(output)}\n`);
