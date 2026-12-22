import { createHash } from 'node:crypto';
import { existsSync, mkdirSync, readFileSync, readdirSync, realpathSync, renameSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { basename, dirname, isAbsolute, join, resolve, sep } from 'node:path';
import { devEnvValue } from './support-guard.mjs';
import { checkCode, formatFindings } from './code-check.mjs';
import { changedRanges, eventDelta, lineHashes, worktreeDelta } from './edit-delta.mjs';

const SOURCE = /\.(?:bsl|xml)$/iu;
const EDIT = /^(?:edit|write|multiedit|strreplace|editfile|write_file|edit_file|apply_patch)$/iu;
const SHELL = /^(?:bash|shell|powershell|exec_command|shell_command)$/iu;
const NATIVE_SHELL_SNAPSHOT = /^shell-native-\d+\.json$/u;
const DEFERRED_SHELL_SNAPSHOT = 'shell-deferred.json';
const blocking = (severity) => /^(?:1|blocker|critical|error)$/iu.test(String(severity));
const digest = (bytes) => createHash('sha256').update(bytes).digest('hex');

function readJson(file, absent) {
  try { return JSON.parse(readFileSync(file, 'utf8')); }
  catch (error) { if (error.code === 'ENOENT') return absent; throw error; }
}

function save(file, value) {
  mkdirSync(dirname(file), { recursive: true });
  const temporary = file + '.' + process.pid + '.tmp';
  writeFileSync(temporary, JSON.stringify(value), 'utf8');
  renameSync(temporary, file);
}

function canonical(file) {
  let path = resolve(file);
  if (existsSync(path)) path = realpathSync.native(path);
  return process.platform === 'win32' ? path.toLowerCase() : path;
}

function contents(file) {
  try { return readFileSync(file); }
  catch (error) { if (error.code === 'ENOENT') return null; throw error; }
}

// Capture file identities before shell execution. This also sees scripts, variables,
// generated files and ignored/untracked exports in workspaces without a Git index.
function sourceStamps(root, envFile) {
  const stamps = Object.create(null);
  function walk(dir) {
    let entries;
    try { entries = readdirSync(dir, { withFileTypes: true }); }
    catch (error) { if (error.code === 'ENOENT' || error.code === 'ENOTDIR') return; throw error; }
    for (const entry of entries) {
      const path = join(dir, entry.name);
      if (entry.isDirectory()) {
        if (!['.git', '.ai-rules', 'node_modules'].includes(entry.name)) walk(path);
      } else if (entry.isFile() && SOURCE.test(path)) {
        const stat = statSync(path, { bigint: true, throwIfNoEntry: false });
        if (stat) stamps[path] = [stat.ino, stat.size, stat.mtimeNs, stat.ctimeNs].join('/');
      }
    }
  }
  walk(root);
  const project = canonical(root);
  for (const key of ['EXPORT_PATH', 'EXTENSIONS_PATH']) {
    const configured = devEnvValue(envFile, key);
    if (!configured) continue;
    const target = canonical(resolve(root, configured));
    if (target !== project && !target.startsWith(project + sep)) walk(target);
  }
  return stamps;
}

function parseJson(value) {
  if (typeof value !== 'string') return value;
  try { return JSON.parse(value); } catch { return null; }
}

function hasShellOutput(value) {
  if (value == null) return false;
  if (typeof value === 'string') return value.trim().length > 0;
  if (Array.isArray(value)) return value.some(hasShellOutput);
  if (typeof value === 'object') {
    if (value.isImage || value.type === 'image' || value.persistedOutputPath) return true;
    return ['stdout', 'stderr', 'output', 'text', 'content', 'result', 'data', 'message',
      'structuredContent', 'structured_content', 'value'].some(field => hasShellOutput(value[field]));
  }
  return Boolean(value);
}

// Claude Code v2.1.352+ can background a long shell command and deliver an
// early empty successful PostToolUse before late BSL/XML writes land on disk.
function mayContinueInBackground(input) {
  if (input.error_message || input.failure_type) return false;
  let raw = input.tool_response ?? input.tool_output ?? input.output;
  if (raw === false) return false;
  if (typeof raw === 'string') {
    const trimmed = raw.trim();
    if (!trimmed) raw = null;
    else if (trimmed[0] === '{' || trimmed[0] === '[') {
      const parsed = parseJson(trimmed);
      if (parsed !== null) raw = parsed;
    }
  }
  if (raw && typeof raw === 'object' && !Array.isArray(raw)) {
    if (raw.isError || raw.is_error || raw.error || raw.success === false || raw.ok === false ||
        raw.status === 'error' || raw.interrupted === true) return false;
    if ((raw.exitCode != null && raw.exitCode !== 0) || (raw.exit_code != null && raw.exit_code !== 0)) return false;
    if (raw.backgroundTaskId || raw.background_task_id || raw.backgrounded === true ||
        raw.isBackground === true || raw.background === true) return true;
  }
  if (input.tool_input?.run_in_background === true) return true;
  return !hasShellOutput(raw);
}

// Only unwrap host/MCP envelopes. Arbitrary message text and a successful
// transport are insufficient evidence that the validator accepted the file.
function reportFrom(raw) {
  const value = parseJson(raw);
  if (!value || typeof value !== 'object' || value.isError || value.is_error ||
      value.error || value.success === false || value.ok === false || value.status === 'error') return null;
  for (const field of ['structuredContent', 'structured_content', 'value']) {
    if (value[field] != null) return reportFrom(value[field]);
  }
  const blocks = Array.isArray(value) ? value : value.content;
  if (Array.isArray(blocks)) {
    const reports = blocks.filter(block => block?.type === 'text').map(block => parseJson(block.text)).filter(Boolean);
    return reports.length === 1 ? reportFrom(reports[0]) : null;
  }
  return value;
}

function cleanSyntax(report) {
  if (!Array.isArray(report?.diagnostics) || !report.summary || report.errorCount > 0 ||
      report.errors?.length || report.request_rewrite?.applied || report.filters?.line_filter_applied) return false;
  const counts = report.summary.by_severity;
  return (!report.summary.truncated || !!counts) &&
    !Object.entries(counts ?? {}).some(([severity, count]) => blocking(severity) && count > 0) &&
    report.diagnostics.every(item => item?.severity != null && !blocking(item.severity));
}

function resolveChecked(path, root, cwd, exportPath) {
  if (typeof path !== 'string' || !path) return null;
  const candidates = [resolve(cwd, path), resolve(root, path)];
  if (!isAbsolute(path)) {
    if (exportPath) candidates.push(resolve(root, exportPath, path));
    if (path.split(/[\\/]/u)[0] === basename(root)) candidates.push(resolve(dirname(root), path));
  }
  const found = [...new Set(candidates.filter(existsSync).map(canonical))];
  return found.length === 1 ? found[0] : null;
}

function validatorName(name) {
  return /(?:^|__|:)\s*(syntaxcheck_file|onec_bsl_check|verify_xml)$/iu.exec(name)?.[1]?.toLowerCase();
}

export function editTargets(input, event) {
  if (event === 'afterfileedit') return [input.file_path];
  const args = input.tool_input;
  const name = String(input.tool_name || '').split(/__|:|^functions\./u).pop().trim();
  const command = String(input.command ?? args?.command ?? args?.cmd ?? args?.patch ?? args?.input ?? (typeof args === 'string' ? args : ''));
  if (name === 'apply_patch' || SHELL.test(name) || (EDIT.test(name) && command.startsWith('*** Begin Patch'))) {
    const paths = Array.from(command.matchAll(/^\*\*\* (?:Add File|Update File|Delete File|Move to): (.+)$/gmu), m => m[1].trim());
    // Some hosts deliver only a shell post-event. Recognize literal destinations
    // there as well. Paired events use the actual disk delta.
    if (SHELL.test(name)) {
      for (const m of command.matchAll(/(?:\b(?:Set-Content|Add-Content|Out-File)\s+(?:-(?:LiteralPath|Path|FilePath)\s+)?|>>?\s*)(?:"([^"\r\n]+)"|'([^'\r\n]+)'|([^\s;|&<>]+))/giu)) {
        paths.push(m[1] ?? m[2] ?? m[3]);
      }
    }
    return paths;
  }
  if (!EDIT.test(name)) return [];
  return [args, ...(Array.isArray(args?.file_edits) ? args.file_edits : [])]
    .map(edit => edit?.file_path ?? edit?.path ?? edit?.filePath);
}

export function verificationGate(input, event, host, root, envFile) {
  const cwd = resolve(root, input.cwd || '.', input.tool_input?.workdir || input.tool_input?.working_directory || '.');
  const session = host === 'cursor' ? input.conversation_id || input.session_id : input.session_id;
  const dir = join(root, '.ai-rules', 'hooks', 'state', digest(host + '/' + (session || 'default')));
  const attemptsFile = join(dir, 'attempts.json');
  const name = String(input.tool_name || '').replace(/^functions\./u, '');
  const kind = validatorName(name);
  const args = input.tool_input || {};
  const scanned = join(dir, 'shell-scanned');
  const checkPrefix = 'check-' + digest(JSON.stringify([kind, args.file_path, args.paths, args.lines])) + '-';
  const check = join(dir, checkPrefix + digest(String(input.tool_use_id || process.pid)) + '.json');
  const record = path => join(dir, 'file-' + digest(path) + '.json');
  const receipt = path => join(dir, 'verified-' + digest(path) + '.json');
  const entries = () => existsSync(dir) ? readdirSync(dir) : [];
  const paths = () => entries().filter(n => /^file-[a-f0-9]+\.json$/u.test(n)).map(n => readJson(join(dir, n)).path);
  const shellCall = 'shell-' + (input.tool_use_id ? digest(String(input.tool_use_id)) : process.pid) + '.json';
  const snapshots = (includeDeferred = false) => entries().filter(n =>
    /^shell-[a-f0-9]+\.json$/u.test(n) ||
    (includeDeferred && (NATIVE_SHELL_SNAPSHOT.test(n) || n === DEFERRED_SHELL_SNAPSHOT)));
  const checkedPath = path => resolveChecked(path, root, cwd, devEnvValue(envFile, 'EXPORT_PATH'));
  const beforeFile = path => join(dir, 'before-' + digest(JSON.stringify([path, input.tool_use_id || ''])) + '.json');
  const edits = [...new Set(editTargets(input, event).filter(p => typeof p === 'string' && SOURCE.test(p))
    .map(p => canonical(resolve(cwd, p))))];
  const findings = [];

  function track(target, existed, inspect = false) {
    const bytes = contents(target);
    if (!bytes) return;
    const hash = digest(bytes);
    const stored = host === 'cursor' ? readJson(record(target), {}) : {};
    const previous = stored.hash === hash ? stored : {};
    save(record(target), { ...previous, path: target, hash });
    if (!inspect) return;
    // afterFileEdit has no response field for the model. Capture its precise
    // edit data for the sibling postToolUse (either order) or the next Stop.
    if (event === 'afterfileedit' && previous.deliveredHash === hash) return;
    const source = bytes.toString('utf8');
    const snapshot = beforeFile(target);
    const before = readJson(snapshot, undefined);
    let delta;
    if (before === null || existed === false) delta = { isNew: true };
    else if (Array.isArray(before)) delta = { changed: /\.bsl$/iu.test(target) ? changedRanges(before, lineHashes(source)) : [] };
    else delta = eventDelta(input, cwd, target, source) ?? worktreeDelta(target, existed);
    if (before !== undefined && event !== 'afterfileedit') rmSync(snapshot, { force: true });
    const diffCheck = devEnvValue(envFile, 'DIFF_CHECK_HOOK').toLowerCase() === 'on';
    const exportPath = diffCheck && devEnvValue(envFile, 'EXPORT_PATH');
    const exportRoot = exportPath ? resolve(root, exportPath) : root;
    const checked = checkCode({ file: target, source, ...delta, diffCheck, exportRoot });
    if (event === 'afterfileedit') {
      if (checked.length) save(record(target), { path: target, hash, queued: checked });
      return;
    }
    if (!delta.isNew && delta.changed == null && !previous.queued?.length) {
      checked.push({ id: 'changed-lines', severity: 'info', file: target, line: 1,
        message: 'Не удалось определить изменённые строки. Проверка по строкам неполна.' });
    }
    for (const f of previous.hash === hash ? previous.queued ?? [] : []) {
      if (!checked.some(c => c.id === f.id && c.line === f.line)) checked.push(f);
    }
    findings.push(...checked);
    if (host === 'cursor') save(record(target), { path: target, hash, deliveredHash: hash });
  }

  // A shell call can finish while another generator is still writing.
  // Consume only its own snapshot. Stop reconciles interrupted and deferred calls.
  function reconcileShell(endBatch, inspect = false, saved = snapshots(true)) {
    const hasDeferred = saved.includes(DEFERRED_SHELL_SNAPSHOT);
    if (!saved.length || (!endBatch && !hasDeferred && existsSync(scanned))) return null;
    const now = sourceStamps(root, envFile);
    const seen = new Set();
    for (const name of saved) {
      const baseline = join(dir, name);
      const before = readJson(baseline, null);
      if (!before) continue;
      for (const [path, stamp] of Object.entries(now)) {
        if (before[path] === stamp) continue;
        const target = canonical(path);
        if (!seen.has(target)) {
          track(target, Object.hasOwn(before, path), inspect);
          seen.add(target);
        }
      }
      if (endBatch) rmSync(baseline, { force: true });
    }
    if (!endBatch && !hasDeferred) save(scanned, true);
    return now;
  }

  if (event === 'beforeshellexecution') {
    // Cursor can omit both the call ID and the post-event. Keep the earliest
    // native baseline until Stop, independent of any paired shell calls.
    if (!entries().some(n => NATIVE_SHELL_SNAPSHOT.test(n))) {
      save(join(dir, `shell-native-${process.pid}.json`), sourceStamps(root, envFile));
    }
    rmSync(scanned, { force: true });
    return null;
  }
  if (event === 'pretooluse') {
    for (const target of edits) {
      const bytes = contents(target);
      save(beforeFile(target), bytes ? (/\.bsl$/iu.test(target) ? lineHashes(bytes.toString('utf8')) : []) : null);
    }
    if (SHELL.test(name)) {
      save(join(dir, shellCall), sourceStamps(root, envFile));
      rmSync(scanned, { force: true });
    }
    if (kind && kind !== 'verify_xml') {
      const hashes = {};
      for (const p of kind === 'onec_bsl_check' ? args.paths ?? [] : [args.file_path]) {
        const path = checkedPath(p);
        const bytes = path && contents(path);
        if (bytes) hashes[path] = digest(bytes);
      }
      save(check, hashes);
    }
    return null;
  }
  if (event !== 'stop') {
    if (!kind) {
      const saved = SHELL.test(name) ? snapshots() : [];
      if (saved.length) {
        const paired = input.tool_use_id ? saved.filter(n => n === shellCall) : saved;
        const consumed = !!input.tool_use_id || paired.length === 1;
        const now = reconcileShell(consumed, true, paired);
        if (consumed && now && host === 'claude-code' && event === 'posttooluse' && mayContinueInBackground(input)) {
          // Keep the earliest post-call baseline until Stop so late writes from
          // an auto-backgrounded command are caught without re-reporting files
          // already tracked above or masking an earlier backgrounded call.
          const deferred = join(dir, DEFERRED_SHELL_SNAPSHOT);
          if (!existsSync(deferred)) save(deferred, now);
          rmSync(scanned, { force: true });
        }
        if (!paired.length) for (const target of edits) track(target, undefined, true);
      } else {
        for (const target of edits) track(target, undefined, event === 'posttooluse' || event === 'afterfileedit');
      }
      if (findings.length) {
        const text = formatFindings(findings);
        if (host === 'cursor') return { additional_context: text };
        const feedback = { hookSpecificOutput: { hookEventName: 'PostToolUse', additionalContext: text } };
        if (findings.some(f => f.severity === 'deny')) return { ...feedback, decision: 'block', reason: text };
        return feedback;
      }
      return null;
    }

    reconcileShell(false);
    const report = input.error_message || input.failure_type ? null :
      reportFrom(input.tool_response ?? input.tool_output ?? input.result_json ?? input.output);
    if (kind === 'verify_xml') {
      const result = report?.data ?? report;
      if (typeof args.xml_content !== 'string' || !['valid', 'invalid', 'error', 'not_found'].includes(result?.status)) return null;
      const valid = result.status === 'valid' && !result.errors?.length;
      const normalizeXml = text => text.replace(/^\uFEFF/u, '').replace(/\r\n?/gu, '\n');
      const expected = normalizeXml(args.xml_content);
      for (const path of paths().filter(p => /\.xml$/iu.test(p))) {
        const bytes = contents(path);
        if (bytes && normalizeXml(bytes.toString('utf8')) === expected) save(receipt(path), valid ? digest(bytes) : null);
      }
    } else {
      // Cursor can deliver the same response twice. Its afterMCPExecution has
      // no call ID. Every matching in-flight revision must agree in that case.
      const starts = input.tool_use_id && existsSync(check) ? [readJson(check)] :
        entries().filter(n => n.startsWith(checkPrefix) && n.endsWith('.json')).map(n => readJson(join(dir, n)));
      const results = [];
      if (kind === 'syntaxcheck_file' && !args.lines && Array.isArray(report?.diagnostics)) {
        results.push([args.file_path, cleanSyntax(report)]);
      }
      if (kind === 'onec_bsl_check' && report?.ok && Array.isArray(report.files)) {
        for (const file of report.files) {
          const items = file.result?.items ?? file.result;
          if (args.paths?.includes(file.path)) results.push([file.path, file.ok === true && Array.isArray(items) &&
            items.every(d => d?.severity != null && !blocking(d.severity))]);
        }
      }
      for (const [p, valid] of results) {
        const path = checkedPath(p);
        if (!path || !/\.bsl$/iu.test(path)) continue;
        const edited = readJson(record(path), null);
        const bytes = edited && contents(path);
        const hash = bytes && digest(bytes);
        const sameVersion = starts.length ? starts.every(start => start[path] === hash) : hash === edited?.hash;
        if (hash && sameVersion) save(receipt(path), valid ? hash : null);
      }
    }
    return null;
  }

  reconcileShell(true);
  rmSync(scanned, { force: true });
  for (const name of entries().filter(n => /^(check|before)-.*\.json$/u.test(n))) {
    rmSync(join(dir, name), { force: true });
  }
  const pending = paths().filter(path => {
    const bytes = contents(path);
    if (host === 'cursor') {
      const state = readJson(record(path));
      if (state.queued?.length && bytes && state.hash === digest(bytes)) {
        findings.push(...state.queued.filter(f => f.severity !== 'deny'));
        save(record(path), { path, hash: state.hash, deliveredHash: state.hash });
      }
    }
    if (bytes && /\.bsl$/iu.test(path)) findings.push(...checkCode({ file: path, source: bytes.toString('utf8') }));
    return bytes && digest(bytes) !== readJson(receipt(path), null);
  });
  // Cursor sometimes sends afterFileEdit without postToolUse. Its Stop
  // followup would start a new turn even when all checks already passed.
  if (!pending.length && findings.length && findings.every(f => f.advisory)) {
    process.stderr.write(formatFindings(findings) + '\n');
    findings.length = 0;
  }
  if (!pending.length && !findings.length) {
    rmSync(attemptsFile, { force: true });
    return null;
  }
  const setting = devEnvValue(envFile, 'FIX_MAX_RETRIES');
  const limit = /^-?\d+$/u.test(setting) ? Math.min(10, Math.max(1, Number(setting))) : 3;
  const attempts = readJson(attemptsFile, 0);
  const problem = [
    findings.length ? formatFindings(findings) : '',
    pending.length ? 'Не проверено: ' + pending.join(', ') + '. Проверьте сохранённые BSL через syntaxcheck_file и XML через verify_xml.' : '',
  ].filter(Boolean).join('\n');
  if (attempts < limit) {
    save(attemptsFile, attempts + 1);
    const reason = `[1c-verify] ${problem} Попытка ${attempts + 1}/${limit}.` +
      (attempts + 1 === limit ? ' Если подтверждения не будет, сообщите пользователю, какие файлы остались без проверки.' : '');
    return host === 'cursor' ? { followup_message: reason } : { decision: 'block', reason };
  }
  const reason = `[1c-verify] Лимит повторов исчерпан. ${problem}`;
  if (host === 'cursor') {
    process.stderr.write(reason + '\n');
    return {};
  }
  return { continue: false, stopReason: reason, systemMessage: reason };
}
