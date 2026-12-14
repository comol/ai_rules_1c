import assert from 'node:assert/strict';
import { mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from 'node:fs';
import { tmpdir } from 'node:os';
import { dirname, join } from 'node:path';
import { test } from 'node:test';
import { checkCode } from '../../plugins/1c-rules/hooks/code-check.mjs';
import { changedRanges, lineHashes, previewModules } from '../../plugins/1c-rules/hooks/edit-delta.mjs';

const fixtures = JSON.parse(readFileSync(new URL('./code-rule-fixtures.json', import.meta.url), 'utf8').replace(/^\uFEFF/u, ''));
const registry = JSON.parse(readFileSync(new URL('../../plugins/1c-rules/hooks/code-rules.json', import.meta.url), 'utf8'));
const aliases = { 'query-without-allowed': 'query-allowed', 'global-execute': 'dynamic-code', 'global-evaluate': 'dynamic-code' };
const file = 'Модуль.bsl';
const example = id => fixtures.bsl.find(f => f.rule === id);

for (const pair of fixtures.bsl) {
  const id = aliases[pair.rule] || pair.rule;
  test(pair.rule + ' — находка на новой строке и чистый пример', () => {
    const findings = source => checkCode({ file, source, isNew: true }).filter(f => f.id === id);
    assert.equal(findings(pair.bad).length, 1);
    assert.deepEqual(findings(pair.good), []);
    const [finding] = findings(pair.bad);
    assert.ok(finding.line >= 1 && finding.line <= pair.bad.split('\n').length);
    const unrelated = checkCode({ file, source: pair.bad, changed: [[1, 1]] });
    assert.equal(unrelated.some(f => f.id === id), finding.severity === 'deny');
  });
}

test('Отдельные участки правки не захватывают старую находку между ними', () => {
  const source = example('get-object-in-loop').bad;
  const updated = '// первая правка\n' + source + '// последняя правка';
  const ranges = changedRanges(lineHashes(source), lineHashes(updated));
  assert.deepEqual(ranges, [[1, 1], [updated.split('\n').length, updated.split('\n').length]]);
  assert.deepEqual(checkCode({ file, source: updated, changed: ranges }), []);
});

test('Комментарии и строки с названиями глобальных вызовов', () => {
  const line = example('global-execute').bad.split('\n').find(s => s.includes('Выполнить(')).trim();
  assert.deepEqual(checkCode({ file, source: '// ' + line + '\n"' + line.replaceAll('"', '""') + '"', isNew: true }), []);
});

test('Поставляемый реестр определяет имена, сообщение и полный набор правил', () => {
  const names = new Set(fixtures.bsl.map(f => aliases[f.rule] || f.rule));
  names.add('extension-object-rights');
  assert.deepEqual(new Set(registry.rules.map(r => r.id)), names);
  const rule = registry.rules.find(r => r.id === 'dynamic-code');
  const custom = { ...rule, names: ['SyntheticCall'], statementNames: [], message: 'changed message' };
  const source = example('global-evaluate').bad.replaceAll('Вычислить(', 'SyntheticCall(');
  assert.deepEqual(checkCode({ file, source }), []);
  assert.equal(checkCode({ file, source }, { version: 1, rules: [custom] })[0].message, custom.message);
});

test('Новый собственный объект, право в роли, заимствованный и существующий объекты', t => {
  const dir = mkdtempSync(join(tmpdir(), '1c-rights-test-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const { files, objectPath, rightsPath } = fixtures.extension;
  const dumped = path => readFileSync(new URL('./fixtures/cfe-borrow/extension/' + path, import.meta.url), 'utf8');
  const write = (path, source = files[path]) => {
    const target = join(dir, path);
    mkdirSync(dirname(target), { recursive: true });
    writeFileSync(target, source);
  };
  write('Configuration.xml', dumped('Configuration.xml'));
  write(objectPath);
  const check = (path, isNew) => checkCode({ file: join(dir, path), source: files[path], isNew });
  assert.equal(check(objectPath, true)[0]?.id, 'extension-object-rights');
  assert.deepEqual(check(objectPath, false), []);
  const adopted = 'Catalogs/Zeta.xml';
  assert.deepEqual(checkCode({ file: join(dir, adopted), source: dumped(adopted), isNew: true }), []);
  write(rightsPath);
  assert.deepEqual(check(objectPath, true), []);
  rmSync(join(dir, 'Configuration.xml'));
  rmSync(join(dir, rightsPath));
  assert.deepEqual(check(objectPath, true), []);
});

test('Предварительная проверка правки Codex учитывает только итоговый модуль', t => {
  const dir = mkdtempSync(join(tmpdir(), '1c-patch-test-'));
  t.after(() => rmSync(dir, { recursive: true, force: true }));
  const pair = example('global-evaluate');
  writeFileSync(join(dir, file), pair.bad);
  const block = (source, sign) => source.trimEnd().split('\n').map(line => sign + line);
  const patch = ['*** Begin Patch', '*** Update File: ' + file, '@@', ...block(pair.bad, '-'),
    ...block(pair.good, '+'), '*** End Patch'].join('\n');
  const [preview] = previewModules({ tool_name: 'apply_patch', tool_input: { command: patch } }, dir);
  assert.deepEqual(checkCode(preview), []);
  assert.equal(preview.source.trimEnd(), pair.good.trimEnd());
});

test('Подсказки требуют включения и относятся только к изменённым строкам', t => {
  const exportRoot = mkdtempSync(join(tmpdir(), '1c-diff-test-'));
  t.after(() => rmSync(exportRoot, { recursive: true, force: true }));
  mkdirSync(join(exportRoot, 'Catalogs', 'Партнеры'), { recursive: true });
  const source = ['—', 'Outer(', ' Inner())', 'Справочники.ВыдуманноеИмя',
    'Справочники.ПАРТНЕРЫ', 'Documents.Missing', '// — Outer(Inner())', '"— Outer(Inner())"',
    'If (Outer())', 'A - B'].join('\n');
  const check = opts => checkCode({ file, source, exportRoot, ...opts });
  assert.deepEqual(check({ isNew: true }), []);
  assert.deepEqual(check({ diffCheck: true }), []);
  const result = check({ diffCheck: true, isNew: true });
  assert.deepEqual(result.map(f => [f.id, f.line]), [['code-dash', 1], ['nested-call', 3], ['unknown-object', 4]]);
  assert.ok(result.every(f => f.severity === 'warning'));
  assert.match(result[2].message, /ВыдуманноеИмя/u);
  assert.deepEqual(check({ diffCheck: true, changed: [[4, 5]] }), [result[2]]);
  assert.deepEqual(check({ diffCheck: true, changed: [[2, 2]] }), [result[1]]);
  assert.deepEqual(check({ diffCheck: true, changed: [[5, 10]] }), []);
});

test('Регистр имён методов и имена свойств формы', () => {
  const probe = { diffCheck: true, isNew: true, source: ['Procedure lowercase', 'Перем Заголовок'].join('\n') };
  assert.deepEqual(checkCode({ ...probe, file }).map(f => f.id), ['method-name']);
  for (const name of [
    'Forms/A/Module.bsl', 'Forms/A/Ext/Form/Module.bsl',
    'CommonForms/A/Module.bsl', 'CommonForms/A/Ext/Form/Module.bsl',
  ]) {
    assert.deepEqual(checkCode({ ...probe, file: join('src', name) }).map(f => f.id), ['method-name', 'form-name']);
  }
});
