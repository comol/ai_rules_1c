import { createHash } from 'node:crypto';
import { existsSync, mkdirSync, readFileSync, readdirSync, realpathSync, renameSync, rmSync, statSync, writeFileSync } from 'node:fs';
import { basename, dirname, isAbsolute, join, resolve, sep } from 'node:path';
import { devEnvValue } from './support-guard.mjs';

const SOURCE = /\.(?:bsl|xml)$/iu;
const EDIT = /^(?:edit|write|multiedit|strreplace|editfile|write_file|edit_file|apply_patch)$/iu;
const SHELL = /^(?:bash|shell|powershell|exec_command|shell_command)$/iu;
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
  const command = String(input.command ?? args?.command ?? args?.cmd ?? '');
  if (name === 'apply_patch' || SHELL.test(name)) {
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
  const snapshots = () => entries().filter(n => /^shell-\d+\.json$/u.test(n));
  const checkedPath = path => resolveChecked(path, root, cwd, devEnvValue(envFile, 'EXPORT_PATH'));

  function track(path) {
    if (typeof path !== 'string' || !SOURCE.test(path)) return;
    const target = canonical(resolve(cwd, path));
    const bytes = contents(target);
    if (bytes) save(record(target), { path: target, hash: digest(bytes) });
  }

  // Share a baseline across a batch of shell commands. Concurrent first hooks
  // publish distinct snapshots. A missing post-event is reconciled at Stop.
  function reconcileShell(endBatch) {
    const saved = snapshots();
    if (!saved.length || (!endBatch && existsSync(scanned))) return;
    const now = sourceStamps(root, envFile);
    for (const name of saved) {
      const baseline = join(dir, name);
      const before = readJson(baseline, null);
      if (!before) continue;
      for (const [path, stamp] of Object.entries(now)) {
        if (before[path] !== stamp) track(path);
      }
      if (endBatch) rmSync(baseline, { force: true });
    }
    if (!endBatch) save(scanned, true);
  }

  if (event === 'pretooluse') {
    if (SHELL.test(name)) {
      if (!snapshots().length) save(join(dir, 'shell-' + process.pid + '.json'), sourceStamps(root, envFile));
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
      if (SHELL.test(name) && snapshots().length) {
        rmSync(scanned, { force: true });
      } else {
        for (const path of editTargets(input, event)) track(path);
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
  for (const name of entries().filter(n => n.startsWith('check-') && n.endsWith('.json'))) {
    rmSync(join(dir, name), { force: true });
  }
  const pending = paths().filter(path => {
    const bytes = contents(path);
    return bytes && digest(bytes) !== readJson(receipt(path), null);
  });
  if (!pending.length) {
    rmSync(attemptsFile, { force: true });
    return null;
  }
  const setting = devEnvValue(envFile, 'FIX_MAX_RETRIES');
  const limit = /^-?\d+$/u.test(setting) ? Math.min(10, Math.max(1, Number(setting))) : 3;
  const attempts = readJson(attemptsFile, 0);
  const files = pending.join(', ');
  if (attempts < limit) {
    save(attemptsFile, attempts + 1);
    const reason = `[1c-verify] Не проверено: ${files}. Проверьте сохранённые BSL через syntaxcheck_file и XML через verify_xml. Попытка ${attempts + 1}/${limit}.` +
      (attempts + 1 === limit ? ' Если подтверждения не будет, сообщите пользователю, какие файлы остались без проверки.' : '');
    return host === 'cursor' ? { followup_message: reason } : { decision: 'block', reason };
  }
  const reason = `[1c-verify] Лимит повторов исчерпан. Не проверено: ${files}.`;
  if (host === 'cursor') { process.stderr.write(reason + '\n'); return {}; }
  return { continue: false, stopReason: reason, systemMessage: reason };
}
