import { createHash } from 'node:crypto';
import { spawnSync } from 'node:child_process';
import { mkdtempSync, readFileSync, rmdirSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { basename, dirname, join, resolve } from 'node:path';

function readBefore(file) {
  try { return readFileSync(file, 'utf8').replace(/\r\n?/gu, '\n'); }
  catch (e) { if (e.code === 'ENOENT') return ''; throw e; }
}

// Reconstruct only unambiguous edits. For other tool-specific writes the
// post hook enforces the same policy against the actually saved module.
export function* previewModules(input, cwd) {
  const args = input.tool_input || {};
  const name = String(input.tool_name || '').split(/__|:|^functions\./u).pop().toLowerCase();
  if (!/^(?:edit|write|multiedit|strreplace|editfile|write_file|edit_file|apply_patch)$/u.test(name)) return;
  const patch = args.command ?? args.patch ?? args.input ?? (typeof args === 'string' ? args : '');
  if (typeof patch === 'string' && patch.startsWith('*** Begin Patch')) {
    const sections = patch.replace(/\r\n?/gu, '\n').split(/^\*\*\* (Add File|Update File|Delete File|End Patch):? */gmu);
    for (let i = 1; i < sections.length; i += 2) {
      const kind = sections[i];
      const [path, ...body] = sections[i + 1].split('\n');
      if (!/\.bsl$/iu.test(path) || kind === 'Delete File') continue;
      const file = resolve(cwd, path);
      if (kind === 'Add File') {
        yield { file, source: body.filter(s => s.startsWith('+')).map(s => s.slice(1)).join('\n') };
        continue;
      }
      const lines = readBefore(file).split('\n');
      let pos = 0, valid = true;
      for (const hunk of body.join('\n').split(/^@@[^\n]*$/gmu)) {
        const parts = hunk.split('\n').filter(s => /^[ +\-]/u.test(s));
        if (!parts.length) continue;
        const old = parts.filter(s => s[0] !== '+').map(s => s.slice(1));
        const next = parts.filter(s => s[0] !== '-').map(s => s.slice(1));
        if (!old.length) { valid = false; break; }
        const at = lines.findIndex((s, n) => n >= pos && s === old[0] && old.every((v, k) => v === lines[n + k]));
        if (at < 0) { valid = false; break; }
        lines.splice(at, old.length, ...next);
        pos = at + next.length;
      }
      if (valid) yield { file, source: lines.join('\n') };
    }
    return;
  }
  for (const entry of args.file_edits ?? [args]) {
    const path = entry.file_path ?? entry.path ?? entry.filePath;
    if (typeof path !== 'string' || !/\.bsl$/iu.test(path)) continue;
    const file = resolve(cwd, path);
    if (typeof entry.content === 'string') { yield { file, source: entry.content }; continue; }
    let source = readBefore(file), valid = true;
    for (const edit of entry.edits ?? [entry]) {
      if (typeof edit.old_string !== 'string' || typeof edit.new_string !== 'string') { valid = false; break; }
      const old = edit.old_string.replace(/\r\n?/gu, '\n');
      const next = edit.new_string.replace(/\r\n?/gu, '\n');
      if (!old && !source) { source = next; continue; }
      if (!old || !source.includes(old)) { valid = false; break; }
      source = edit.replace_all ? source.split(old).join(next) : source.replace(old, () => next);
    }
    if (valid) yield { file, source };
  }
}

// The hook state contains fingerprints, never a second copy of the module.
export function lineHashes(text) {
  return text.replace(/^\uFEFF/u, '').replace(/\r\n?/gu, '\n').split('\n')
    .map(line => createHash('sha256').update(line).digest('base64'));
}

function git(cwd, args, input) {
  return spawnSync('git', ['--no-pager', '--literal-pathspecs', ...args], {
    cwd, input, encoding: 'utf8', windowsHide: true, maxBuffer: 32 * 1024 * 1024, timeout: 5000,
  });
}

function hunks(diff) {
  const ranges = [];
  for (const match of diff.matchAll(/^@@ -\d+(?:,\d+)? \+(\d+)(?:,(\d+))? @@/gmu)) {
    const start = Number(match[1]), count = Number(match[2] ?? 1);
    if (count) ranges.push([start, start + count - 1]);
  }
  return ranges;
}

// A single replacement needs no subprocess, including in a non-Git project.
// With shared lines in the middle, let Git separate disjoint hunks.
export function changedRanges(before, after) {
  let first = 0, oldEnd = before.length, newEnd = after.length;
  while (first < oldEnd && first < newEnd && before[first] === after[first]) first++;
  while (oldEnd > first && newEnd > first && before[oldEnd - 1] === after[newEnd - 1]) { oldEnd--; newEnd--; }
  if (first === newEnd) return [];
  const oldMiddle = new Set(before.slice(first, oldEnd));
  if (!after.slice(first, newEnd).some(hash => oldMiddle.has(hash))) return [[first + 1, newEnd]];
  const dir = mkdtempSync(join(tmpdir(), '1c-lines-'));
  const file = join(dir, 'before');
  try {
    writeFileSync(file, before.join('\n') + '\n');
    const result = git(dir, ['diff', '--no-index', '--no-ext-diff', '--no-textconv', '--no-color', '-U0', '--', 'before', '-'], after.join('\n') + '\n');
    return result.status === 1 ? hunks(result.stdout) : null;
  } finally {
    rmSync(file, { force: true });
    rmdirSync(dir);
  }
}

// Standalone post events and opaque shell writes may lack a before image.
// Use the worktree diff (including staged changes), or explicitly leave the
// changed scope unknown outside Git. A known pre-existing file stays existing.
export function worktreeDelta(file, existed) {
  const dir = dirname(file), name = basename(file);
  const unknown = { changed: null, isNew: false };
  const status = git(dir, ['status', '--porcelain=v1', '--untracked-files=all', '--', name]);
  if (status.status !== 0) return unknown;
  if (/^(?:\?\?|A.)/u.test(status.stdout)) {
    return existed ? unknown : { changed: [[1, Infinity]], isNew: true };
  }
  if (!status.stdout) return unknown; // ignored, or no visible diff
  const result = git(dir, ['diff', '--no-ext-diff', '--no-textconv', '--no-color', '-U0', 'HEAD', '--', name]);
  return result.status === 0 ? { changed: hunks(result.stdout), isNew: false } : unknown;
}

export function eventDelta(input, cwd, file, source) {
  const args = input.tool_input ?? {};
  const patch = args.command ?? args.input ?? args.patch ?? (typeof args === 'string' ? args : '');
  const samePath = path => {
    const resolved = resolve(cwd, path);
    return process.platform === 'win32' ? resolved.toLowerCase() === file.toLowerCase() : resolved === file;
  };
  if (typeof patch === 'string' && patch.startsWith('*** Begin Patch') &&
      [...patch.matchAll(/^\*\*\* Add File: (.+)$/gmu)].some(m => samePath(m[1].trimEnd()))) return { isNew: true };
  const response = input.tool_response;
  if (response?.type === 'create' && samePath(response.filePath ?? args.file_path ?? '')) return { isNew: true };
  const edits = input.edits ?? args.edits ?? [args];
  let before = source.replace(/\r\n?/gu, '\n');
  for (const edit of [...edits].reverse()) {
    if (typeof edit?.old_string !== 'string' || typeof edit.new_string !== 'string') return null;
    const next = edit.new_string.replace(/\r\n?/gu, '\n');
    const at = before.indexOf(next);
    if (!next || at < 0 || at !== before.lastIndexOf(next)) return null;
    before = before.slice(0, at) + edit.old_string.replace(/\r\n?/gu, '\n') + before.slice(at + next.length);
  }
  return edits.length ? { changed: changedRanges(lineHashes(before), lineHashes(source)) } : null;
}
