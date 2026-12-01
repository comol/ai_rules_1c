import { readFileSync, readdirSync } from 'node:fs';
import { basename, dirname, join } from 'node:path';

let cachedRegistry;
function registryFromDisk() {
  if (cachedRegistry) return cachedRegistry;
  const registry = JSON.parse(readFileSync(new URL('./code-rules.json', import.meta.url), 'utf8'));
  const checks = new Set(['loop-member-call', 'select-without-modifier', 'new-extension-object-rights', 'global-call']);
  if (registry.version !== 1 || !Array.isArray(registry.rules) || registry.rules.some(r => !checks.has(r.check))) {
    throw new Error('Неизвестный формат code-rules.json');
  }
  cachedRegistry = registry;
  return registry;
}

const lower = value => value.toLowerCase();
const matches = (names, token) => names.some(name => lower(name) === token);
const words = /[\p{L}_][\p{L}\p{N}_]*/gu;

// Keep source locations through multiline strings. A comment, quoted date or
// doubled quote must never turn examples in a literal into executable BSL.
function tokenize(source) {
  const tokens = [];
  const pattern = /\/\/[^\n]*|"(?:[^"]|"")*(?:"|$)|'[^'\n]*'|[\p{L}_][\p{L}\p{N}_]*|\s+|./gu;
  let line = 1;
  for (const [raw] of source.matchAll(pattern)) {
    const start = line;
    line += raw.split('\n').length - 1;
    if (/^\s|^\/\//u.test(raw)) continue;
    tokens.push({ value: raw.startsWith('"') ? raw : lower(raw), start, end: line });
  }
  return tokens;
}

function checkCalls(tokens, rules, emit) {
  const loopRules = rules.filter(r => r.check === 'loop-member-call');
  const globals = rules.filter(r => r.check === 'global-call');
  const loopStarts = [];
  const types = new Map();
  let whileHeader = null;
  for (let i = 0; i < tokens.length; i++) {
    const { value, start } = tokens[i];
    const prev = tokens[i - 1]?.value;
    const next = tokens[i + 1]?.value;
    if (['процедура', 'функция', 'procedure', 'function'].includes(value)) {
      types.clear();
      loopStarts.length = 0;
    }
    if (value === 'пока' || value === 'while') whileHeader = start;
    if (value === 'цикл' || value === 'do') {
      loopStarts.push(whileHeader ?? start);
      whileHeader = null;
    }
    if (value === 'конеццикла' || value === 'enddo') loopStarts.pop();
    if (value === '=' && ['новый', 'new'].includes(next)) types.set(prev, tokens[i + 2]?.value);
    if (prev !== '.') {
      for (const rule of globals) {
        if (matches(rule.names, value) && (next === '(' || matches(rule.statementNames || [], value))) {
          emit(rule, start, tokens[i + 1]?.end ?? start);
        }
      }
    } else if ((loopStarts.length || whileHeader) && next === '(') {
      let receiverIndex = i - 2;
      if (tokens[receiverIndex]?.value === ')') {
        let depth = 1;
        while (receiverIndex > 0 && depth) {
          receiverIndex--;
          if (tokens[receiverIndex].value === '(') depth--;
          if (tokens[receiverIndex].value === ')') depth++;
        }
        receiverIndex--;
      }
      const receiver = tokens[receiverIndex]?.value;
      for (const rule of loopRules) {
        if (!matches(rule.members, value)) continue;
        if (rule.receiverType && !rule.receiverType.some(type => types.has(receiver)
          ? lower(type) === types.get(receiver)
          : receiver?.startsWith(lower(type)) || receiver?.endsWith(lower(type)))) continue;
        emit(rule, tokens[i - 2]?.start ?? start, tokens[i + 1].end, whileHeader ? [...loopStarts, whileHeader] : loopStarts);
      }
    }
  }
}

// Per statement, the first SELECT governs unions and nested SELECTs. Mask
// query-language strings and comments without moving their line boundaries.
function checkSelects(tokens, rule, emit) {
  for (let i = 0; i < tokens.length; i++) {
    if (!tokens[i].value.startsWith('"')) continue;
    // User messages can quote a query verbatim without executing it.
    if (tokens[i - 1]?.value === '(' && ['сообщить', 'message', 'предупреждение', 'warning',
      'сообщитьпользователю'].includes(tokens[i - 2]?.value)) continue;
    let raw = tokens[i].value.slice(1, -1);
    const start = tokens[i].start;
    while (tokens[i + 1]?.value === '+' && tokens[i + 2]?.value.startsWith('"')) {
      const next = tokens[i + 2];
      raw += '\n'.repeat(next.start - tokens[i].end) + next.value.slice(1, -1);
      i += 2;
    }
    const query = raw.replace(/""(?:[^"]|"""")*?""|\/\/[^\n]*/gu, s => s.replace(/[^\n]/gu, ' '))
      .replace(/^\s*\|/gmu, s => s.replace('|', ' '));
    let offset = start;
    for (const statement of query.split(';')) {
      const first = /^\s*(выбрать|select)(?![\p{L}\p{N}_])/iu.exec(statement);
      const terms = lower(statement).match(words) || [];
      if (first && terms.some(t => t === 'из' || t === 'from') && !matches(rule.modifiers, terms[1])) {
        const line = offset + first[0].split('\n').length - 1;
        emit(rule, line, offset + statement.trimEnd().split('\n').length - 1);
      }
      offset += statement.split('\n').length - 1;
    }
  }
}

// Read only the element paths used by Designer dumps. Ignore nested attribute
// rights, comments and restrictions when deciding about the top-level object.
function xmlLeaves(text, visit) {
  const path = [];
  for (const [part] of text.matchAll(/<!--[\s\S]*?-->|<!\[CDATA\[[\s\S]*?\]\]>|<\?[\s\S]*?\?>|<\/?[^>]+>|[^<]+/gu)) {
    if (/^<[!?]/u.test(part)) continue;
    if (part.startsWith('</')) { path.pop(); continue; }
    if (part.startsWith('<')) {
      if (!part.endsWith('/>')) path.push(part.slice(1).split(/[\s>]/u, 1)[0].split(':').pop());
    } else if (part.trim()) visit(path, part.trim());
  }
}

function readOptional(file) {
  try { return readFileSync(file, 'utf8'); }
  catch (e) { if (e.code === 'ENOENT') return ''; throw e; }
}

function hasRight(xml, objectName) {
  let byDefault = false, object = '', granted = false, explicit = false;
  xmlLeaves(xml, (path, value) => {
    switch (path.join('/')) {
      case 'Rights/setForNewObjects': byDefault = lower(value) === 'true'; break;
      case 'Rights/object/name': object = lower(value); break;
      case 'Rights/object/right/value':
        if (object === lower(objectName)) {
          explicit = true;
          if (lower(value) === 'true') granted = true;
        }
    }
  });
  return granted || (byDefault && !explicit);
}

function missingRights(file, source, rule) {
  const root = dirname(dirname(file));
  const name = basename(file).replace(/\.xml$/iu, '');
  let kind, adopted;
  xmlLeaves(source, (path, value) => {
    if (path.length !== 4 || path[0] !== 'MetaDataObject' || path[2] !== 'Properties') return;
    if (path[3] === 'Name' && lower(value) === lower(name)) kind = path[1];
    if (path[3] === 'ObjectBelonging') adopted = value === 'Adopted';
  });
  if (!rule.objectTypes.includes(kind) || adopted) return false;
  let extension = false;
  xmlLeaves(readOptional(join(root, 'Configuration.xml')), (path) => {
    if (path.join('/') === 'MetaDataObject/Configuration/Properties/ConfigurationExtensionPurpose') extension = true;
  });
  if (!extension) return false;
  const roles = join(root, 'Roles');
  let entries;
  try { entries = readdirSync(roles, { withFileTypes: true }); }
  catch (e) { if (e.code === 'ENOENT') return true; throw e; }
  return !entries.some(entry => entry.isDirectory() &&
    hasRight(readOptional(join(roles, entry.name, 'Ext', 'Rights.xml')), kind + '.' + name));
}

// changed = null when provenance is unknown, or a list of inclusive 1-based
// ranges. A new file is entirely changed. DSH may provide these directly.
export function checkCode({ file, source, changed = null, isNew = false }, registry = registryFromDisk()) {
  const findings = [];
  function emit(rule, start, end, context = []) {
    let line = start;
    if (rule.scope === 'changed' && !isNew) {
      const range = changed?.find(([a, b]) => a <= end && start <= b);
      if (range) line = Math.max(start, range[0]);
      else if (!changed?.some(([a, b]) => context.some(n => a <= n && n <= b))) return;
    }
    findings.push({ id: rule.id, severity: rule.severity, file, line, message: rule.message });
  }
  if (/\.bsl$/iu.test(file)) {
    const tokens = tokenize(source);
    checkCalls(tokens, registry.rules, emit);
    if (isNew || changed?.length) {
      for (const rule of registry.rules.filter(r => r.check === 'select-without-modifier')) checkSelects(tokens, rule, emit);
    }
  } else if (isNew && /\.xml$/iu.test(file)) {
    for (const rule of registry.rules.filter(r => r.check === 'new-extension-object-rights')) {
      if (missingRights(file, source, rule)) emit(rule, 1, 1);
    }
  }
  return findings;
}

export function formatFindings(findings) {
  // Keep mandatory findings ahead of advice within the host context budget.
  const sorted = [...findings].sort((a, b) => Number(b.severity === 'deny') - Number(a.severity === 'deny'));
  const lines = sorted.slice(0, 20).map(f => '[' + f.id + '] ' + f.file + ':' + f.line + ' — ' + f.message);
  if (sorted.length > lines.length) lines.push('Ещё находок: ' + (sorted.length - lines.length));
  return lines.join('\n');
}
