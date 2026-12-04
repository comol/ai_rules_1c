import { readFileSync } from 'node:fs';
import { basename, dirname, isAbsolute, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { decideSupport, devEnvValue, findDevEnvFile } from './support-guard.mjs';
import { editTargets, verificationGate } from './verification-gate.mjs';
import { checkCode, formatFindings } from './code-check.mjs';
import { previewModules } from './edit-delta.mjs';

const HERE = dirname(fileURLToPath(import.meta.url));
const RULES = JSON.parse(readFileSync(join(HERE, 'dangerous-commands.json'), 'utf8'));
const HOST = process.argv.includes('--host') ? process.argv[process.argv.indexOf('--host') + 1] : 'claude-code';
const FORCED_EVENT = process.argv.includes('--event') ? process.argv[process.argv.indexOf('--event') + 1] : '';
const PRE_EVENTS = new Set(['pretooluse', 'beforeshellexecution', 'beforereadfile']);
const POST_EVENTS = new Set(['posttooluse', 'afterfileedit', 'aftermcpexecution']);
const INSTALLED_ROOT = basename(dirname(HERE)) === '.ai-rules' ? dirname(dirname(HERE)) : null;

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
  return String(input.command ?? input.tool_input?.command ?? input.tool_input?.cmd ?? input.tool_input?.input ?? '');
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

function supportDecision(paths, cwd, envFile) {
  const mode = devEnvValue(envFile, 'SUPPORT_GUARD').toLowerCase();
  if (mode === 'off') return null;
  for (const pathValue of paths) {
    if (!pathValue) continue;
    const target = absolutePath(pathValue, cwd);
    const result = decideSupport(target, 'editable');
    if (result.status === 'allow') continue;
    const text = `[support-guard] ${result.reason}. Цель: ${target}. Рекомендуемый путь — расширение конфигурации; не обходите проверку записью через shell.`;
    return mode === 'deny' ? deny(text) : message(`ПРЕДУПРЕЖДЕНИЕ: ${text}`);
  }
  return null;
}

const raw = await readStdin();
let input = {};
try { input = raw.trim() ? JSON.parse(raw.replace(/^\uFEFF/, '')) : {}; } catch { input = {}; }
const event = (FORCED_EVENT || input.hook_event_name || '').toLowerCase();
if (typeof input.tool_input === 'string') {
  try { input.tool_input = JSON.parse(input.tool_input); } catch { /* not serialized MCP arguments */ }
}
const cwd = projectDirectory(input);
const root = INSTALLED_ROOT || input.workspace_roots?.[0] || cwd;
const envFile = findDevEnvFile(root);
let output = null;
try {
  if (PRE_EVENTS.has(event)) {
    output = commandDecision(input, cwd, envFile);
    if (!output && event === 'pretooluse') {
      const editDir = resolve(cwd, input.tool_input?.workdir || input.tool_input?.working_directory || '.');
      for (const module of previewModules(input, editDir)) {
        const denied = checkCode(module).filter(f => f.severity === 'deny');
        if (denied.length) { output = deny(formatFindings(denied)); break; }
      }
      output ??= supportDecision(editTargets(input, event), editDir, envFile);
      if (!output?.hookSpecificOutput?.permissionDecision && output?.permission !== 'deny') {
        verificationGate(input, event, HOST, root, envFile);
      }
    } else if (!output && event === 'beforeshellexecution') {
      verificationGate(input, event, HOST, root, envFile);
    }
    if (HOST === 'cursor' && !output) output = { permission: 'allow' };
  } else if (POST_EVENTS.has(event) || event === 'stop') {
    output = verificationGate(input, event, HOST, root, envFile);
  }
} catch (error) {
  const text = `[1c-hooks] Ошибка обработчика: ${String(error?.message || error).split('\n')[0]}. Проверка не подтверждена.`;
  if (PRE_EVENTS.has(event)) output = deny(text);
  else if (event === 'stop') {
    if (HOST === 'cursor') {
      if (input.loop_count > 0) process.stderr.write(text + '\n');
      else output = { followup_message: text };
    } else {
      output = input.stop_hook_active ? { continue: false, stopReason: text, systemMessage: text } : { decision: 'block', reason: text };
    }
  }
  else if (event === 'posttooluse') output = HOST === 'cursor' ? { additional_context: text } :
    { hookSpecificOutput: { hookEventName: 'PostToolUse', additionalContext: text } };
  else output = message(text);
}
if (output || HOST === 'cursor' || HOST === 'codex') process.stdout.write(`${JSON.stringify(output || {})}\n`);
