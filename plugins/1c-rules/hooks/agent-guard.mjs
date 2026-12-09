import { existsSync, readFileSync } from 'node:fs';
import { basename, dirname, isAbsolute, join, resolve } from 'node:path';
import { fileURLToPath } from 'node:url';
import { decideSupport, devEnvValue, findDevEnvFile } from './support-guard.mjs';
import { editTargets, verificationGate } from './verification-gate.mjs';
import { checkCode, formatFindings } from './code-check.mjs';
import { previewModules } from './edit-delta.mjs';

const HERE = dirname(fileURLToPath(import.meta.url));
const RULES = JSON.parse(readFileSync(join(HERE, 'dangerous-commands.json'), 'utf8'));
const argValue = (name) => (process.argv.includes(name) ? process.argv[process.argv.indexOf(name) + 1] || '' : '');
const HOST = argValue('--host') || 'claude-code';
const FORCED_EVENT = argValue('--event');
// --plugin: started from a marketplace plugin, not from the project's .ai-rules/hooks copy.
// Such a hook acts only inside a project with installed ai_rules_1c (.ai-rules.json) and
// stays silent when the installer already registered the project hooks for this host.
const PLUGIN = process.argv.includes('--plugin');
// --guard-only: dangerous commands and secret reads only (hosts without post/stop events).
const GUARD_ONLY = process.argv.includes('--guard-only');
const PRE_EVENTS = new Set(['pretooluse', 'beforeshellexecution', 'beforereadfile']);
const POST_EVENTS = new Set(['posttooluse', 'afterfileedit', 'aftermcpexecution']);
// Host lifecycle names → the shared Claude-style events (Gemini CLI, GitHub Copilot CLI).
const EVENT_ALIASES = { beforetool: 'pretooluse', aftertool: 'posttooluse', afteragent: 'stop', agentstop: 'stop' };
// Host tool names → names understood by verification-gate / edit-delta.
const TOOL_ALIASES = { run_shell_command: 'Bash', replace: 'Edit', create: 'Write' };
const NATIVE_TOOL_HOSTS = new Set(['claude-code', 'codex', 'cursor']);
const HOST_LABELS = { codex: 'Codex', gemini: 'Gemini CLI', qwen: 'Qwen Code', copilot: 'GitHub Copilot CLI', opencode: 'OpenCode', kilocode: 'Kilo Code' };
const INSTALLED_ROOT = basename(dirname(HERE)) === '.ai-rules' ? dirname(dirname(HERE)) : null;

function readStdin() {
  return new Promise((resolveInput) => {
    const chunks = [];
    process.stdin.on('data', (chunk) => chunks.push(chunk));
    process.stdin.on('end', () => resolveInput(Buffer.concat(chunks).toString('utf8')));
    process.stdin.on('error', () => resolveInput(''));
  });
}

// GitHub Copilot CLI sends camelCase fields and serialized tool arguments.
function normalizeInput(input) {
  const pairs = [['toolName', 'tool_name'], ['toolArgs', 'tool_input'], ['sessionId', 'session_id'], ['stopHookActive', 'stop_hook_active']];
  for (const [from, to] of pairs) {
    if (input[from] !== undefined && input[to] === undefined) input[to] = input[from];
  }
  if (typeof input.tool_input === 'string') {
    try { input.tool_input = JSON.parse(input.tool_input); } catch { /* not serialized MCP arguments */ }
  }
  const alias = NATIVE_TOOL_HOSTS.has(HOST) ? null : TOOL_ALIASES[String(input.tool_name || '').toLowerCase()];
  if (alias) input.tool_name = alias;
  return input;
}

function projectDirectory(input) {
  const candidate = input.cwd || input.tool_input?.working_directory || input.workspace_roots?.[0]
    || process.env.CLAUDE_PROJECT_DIR || process.env.CURSOR_PROJECT_DIR || process.cwd();
  return resolve(candidate);
}

function findUp(startDir, name) {
  let d = startDir;
  for (let i = 0; i < 20 && d; i++) {
    if (existsSync(join(d, name))) return d;
    const parent = dirname(d);
    if (parent === d) break;
    d = parent;
  }
  return null;
}

// Plugin copy: run only in an ai_rules_1c project and never twice next to the installer hooks.
function pluginActive(projectRoot) {
  if (!projectRoot) return false;
  try {
    const hooks = JSON.parse(readFileSync(join(projectRoot, '.ai-rules.json'), 'utf8').replace(/^\uFEFF/, '')).hooks;
    if (hooks?.enabled && Array.isArray(hooks.tools) && hooks.tools.includes(HOST)) return false;
  } catch { /* unreadable manifest: keep guarding */ }
  return true;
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
  if (HOST === 'gemini') return { decision: 'deny', reason };
  if (HOST === 'copilot') return { permissionDecision: 'deny', permissionDecisionReason: reason };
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
  if (HOST !== 'claude-code') {
    const label = HOST_LABELS[HOST] || HOST;
    return deny(`${reason} ${label} не поддерживает подтверждение из PreToolUse: пользователь может выполнить проверенную команду самостоятельно.`);
  }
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

function isDenied(output) {
  return output?.permission === 'deny' || output?.decision === 'deny' || output?.permissionDecision === 'deny'
    || Boolean(output?.hookSpecificOutput?.permissionDecision);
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

// Gemini CLI names its hook-specific events BeforeTool / AfterTool.
function adaptOutput(output) {
  if (HOST !== 'gemini' || !output?.hookSpecificOutput) return output;
  const names = { PreToolUse: 'BeforeTool', PostToolUse: 'AfterTool' };
  const eventName = output.hookSpecificOutput.hookEventName;
  return { ...output, hookSpecificOutput: { ...output.hookSpecificOutput, hookEventName: names[eventName] || eventName } };
}

const raw = await readStdin();
let input = {};
try { input = raw.trim() ? JSON.parse(raw.replace(/^\uFEFF/, '')) : {}; } catch { input = {}; }
input = normalizeInput(input);
const rawEvent = (FORCED_EVENT || input.hook_event_name || '').toLowerCase();
const event = EVENT_ALIASES[rawEvent] || rawEvent;
const cwd = projectDirectory(input);
const pluginRoot = PLUGIN ? findUp(input.workspace_roots?.[0] ? resolve(input.workspace_roots[0]) : cwd, '.ai-rules.json') : null;
const active = !PLUGIN || pluginActive(pluginRoot);
const root = INSTALLED_ROOT || pluginRoot || input.workspace_roots?.[0] || cwd;
const envFile = active ? findDevEnvFile(root) : null;
// The plugin support-guard.sh already covers raw edits when SUPPORT_GUARD_HOOK=on.
const supportByScript = PLUGIN && HOST === 'claude-code' && devEnvValue(envFile, 'SUPPORT_GUARD_HOOK').toLowerCase() === 'on';
let output = null;
try {
  if (!active) {
    output = null;
  } else if (PRE_EVENTS.has(event)) {
    output = commandDecision(input, cwd, envFile);
    if (!output && event === 'pretooluse' && !GUARD_ONLY) {
      const editDir = resolve(cwd, input.tool_input?.workdir || input.tool_input?.working_directory || '.');
      for (const module of previewModules(input, editDir)) {
        const denied = checkCode(module).filter(f => f.severity === 'deny');
        if (denied.length) { output = deny(formatFindings(denied)); break; }
      }
      if (!supportByScript) output ??= supportDecision(editTargets(input, event), editDir, envFile);
      if (!isDenied(output)) verificationGate(input, event, HOST, root, envFile);
    } else if (!output && event === 'beforeshellexecution') {
      verificationGate(input, event, HOST, root, envFile);
    }
  } else if (!GUARD_ONLY && (POST_EVENTS.has(event) || event === 'stop')) {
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
if (HOST === 'cursor' && PRE_EVENTS.has(event) && !output) output = { permission: 'allow' };
output = adaptOutput(output);
if (output || HOST === 'cursor' || HOST === 'codex') process.stdout.write(`${JSON.stringify(output || {})}\n`);
