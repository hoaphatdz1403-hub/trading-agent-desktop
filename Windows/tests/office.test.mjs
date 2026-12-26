import test from 'node:test';
import assert from 'node:assert/strict';
import { officeFiles, exportReport } from '../ui/office.js';
import { analyze } from '../ui/engine.js';

const createdAt = '2025-01-10T21:30:00Z';
const disclaimer = 'Аналитика данных. Не является индивидуальной инвестиционной рекомендацией.';
function sample() {
  const request = { market: 'bonds', mode: 'live', ticker: '26238', tradeDate: '2025-01-10', selectedSecid: 'SU26238RMFS4',
    analysts: ['news', 'market'], debateRounds: 1, riskRounds: 1, budgetUSD: 0, webSearch: true };
  const bond = { secid: request.selectedSecid, shortName: 'ОФЗ 26238', isin: 'RU000A1038V6', priceDate: '2025-01-10',
    pricePercent: 49.263, yieldPercent: 17.03, currency: 'RUB', issuer: 'Минфин России', tradeTime: '14:30:00',
    maturity: '2041-05-15', board: 'TQOB', priceSource: 'MOEX ISS · TQOB · history.CLOSE', dataDelayNote: 'Задержка' };
  const versions = ['Оценка до уточнения', 'После уточнения учитывается срок погашения.'].map((text, i) => ({
    createdAt, kind: i ? 'revised' : 'original', stance: 'Исследовательская оценка', text, reasons: ['Основание'],
    risks: ['Изменение ставок'], gaps: ['Нет оферты'], reviewConditions: ['Новая котировка']
  }));
  const charts = [
    { months: 12, points: [{ date: '2025-01-10', close: 49.263 }, { date: '2025-01-09', close: 48.431, yield: 17.301 }] },
    { months: 3, points: [{ date: '2025-01-10', yield: 17.03 }],
      priceTrend: { startDate: '2024-10-10', endDate: '2025-01-10', sampleCount: 62, slopePerDay: 0.25, rSquared: 0.9, sigma: 1.8 } }
  ];
  const agents = [{ role: 'market', status: 'готово', model: 'Модель', sources: ['Источник A & B'],
    confidence: 90, horizon: '12 месяцев', summary: 'Краткий вывод', body: 'Динамика цены. Проверка < 100 и > 0.',
    arguments: ['Аргумент'], failedModels: ['Недоступная модель'] }];
  const questions = [{ createdAt, text: '=1+2\nУчтено ли погашение?', mode: 'roles', roles: ['market'],
    answers: [{ role: 'market', text: 'Ответ на вопрос\u0001 с символами XML & < >. 📊', model: 'Модель' }],
    conductorSummary: 'Сводка всех ответов' }];
  const research = [{ analyst: 'news', title: 'Учебный обзор', url: 'https://example.org/?a=1&b=2',
    date: '2025-01-10', publisher: 'Издание', excerpt: 'Пример публикации' }];
  const callLog = [{ at: createdAt, role: 'market', model: 'Модель', status: 'ok', detail: 'Без расходов' }];
  return { request, bond, versions, charts, agents, questions, research, callLog, createdAt,
    dataStatus: 'источник ответил', aiStatus: 'готово', estimatedCostUSD: 0, educational: false };
}

for (const format of ['docx', 'xlsx']) {
  test(format + ' preserves all versions, agents, publications and dialogue without invoking the network', () => {
    const input = sample(), copy = structuredClone(input);
    const { title, files } = officeFiles(input, format);
    assert.equal(title, 'ОФЗ 26238 · 2025-01-10');
    assert.deepEqual(input, copy);
    for (const path of ['[Content_Types].xml', '_rels/.rels', format === 'docx' ? 'word/document.xml' : 'xl/workbook.xml']) {
      assert.ok(files[path]);
    }
    for (const [name, xml] of Object.entries(files)) {
      assert.match(name, /^[A-Za-z0-9_\[\]./-]+\.(xml|rels)$/);
      assert.match(xml, /^<\?xml version="1.0" encoding="UTF-8"/);
      assert.doesNotMatch(xml, /[\u0000-\u0008\u000b\u000c\u000e-\u001f\ud800-\udfff\ufffe\uffff]/u);
    }
    const xml = Object.values(files).join('');
    for (const value of ['SU26238RMFS4', 'TQOB', 'RU000A1038V6', 'Оценка до уточнения', 'После уточнения',
      'Ответ на вопрос', 'Сводка всех ответов', 'Изменение ставок', 'Нет оферты', 'Новая котировка',
      'Учебный обзор', 'https://example.org/?a=1&amp;b=2', 'Без расходов', 'Источник A &amp; B', '=1+2', '📊',
      '&lt; 100 и &gt; 0.', '11.01.2025 00:30 МСК', 'Техник', 'Краткий вывод', 'Аргумент', 'Недоступная модель',
      'Оценка расходов, USD', 'Вывод модели может содержать ошибки', '14:30:00 МСК', disclaimer]) {
      assert.ok(xml.includes(value), 'missing ' + value);
    }
    assert.doesNotMatch(xml, /<f>|Расход лимита, USD/);
    assert.equal((xml.match(/TargetMode="External"/g) ?? []).length, 1);
  });

  test(format + ' separates plan allowance from charges, flags partial usage, never repeats tokens on wrap', () => {
    const run = sample();
    const entry = { ...run.callLog[0], subscription: 'OpenCode Go' };
    run.callLog = [{ ...entry, inputTokens: 12340, outputTokens: 5400, allowanceUSD: 0.125 },
      { ...entry, inputTokens: 5, outputTokens: 32, allowanceUSD: 0.0625 }];
    const main = format === 'docx' ? 'word/document.xml' : 'xl/worksheets/sheet1.xml';
    const first = officeFiles(run, format).files[main];
    assert.match(first, /OpenCode Go/);
    assert.match(first, /Расход лимита, USD/);
    assert.ok(first.includes(format === 'docx' ? '0,1875' : '<v>0.1875</v>'));
    assert.ok(first.includes('12345') && first.includes('5432'));
    assert.doesNotMatch(first, /Итоги неполные|Расходы вне подписки|Оценка расходов, USD/);
    run.callLog.push(entry, { ...entry, subscription: 'NanoGPT', inputTokens: 2233, outputTokens: 51 },
      { ...entry, subscription: null, inputTokens: 76543, outputTokens: 4321, detail: 'Ответ API '.repeat(200) });
    run.estimatedCostUSD = 0.4375;
    const files = officeFiles(run, format).files;
    const mixed = files[main];
    assert.match(mixed, /Итоги неполные/);
    assert.match(mixed, /Расходы вне подписки, USD/);
    assert.match(mixed, /NanoGPT/);
    assert.ok(mixed.includes(format === 'docx' ? '0,4375' : '<v>0.4375</v>'));
    assert.equal(Object.values(files).join('').split('76543').length, 2);
  });

  test(format + ' does not activate non-web links or embedded credentials', () => {
    const input = sample();
    input.research = ['javascript:alert(1)', 'file:///ignored', 'https://user@example.org/', 'https://user:pass@example.org/']
      .map(url => ({ ...input.research[0], url }));
    const { files } = officeFiles(input, format);
    assert.ok(!Object.values(files).join('').includes('TargetMode="External"'));
  });
}

test('XLSX uses numeric dates and prices, distinct days, Russian headers and print settings', () => {
  const { files } = officeFiles(sample(), 'xlsx');
  const sheets = files['xl/workbook.xml'];
  for (const name of ['Сводка', 'История', 'Тренды', 'Выводы', 'Агенты', 'Вопросы', 'Публикации', 'Вызовы']) {
    assert.ok(sheets.includes('name="' + name + '"'));
  }
  const history = files['xl/worksheets/sheet2.xml'];
  assert.match(history, /<autoFilter ref="A2:C4"/);
  assert.match(history, /<c r="A4" s="8"><v>45667<\/v>/);
  assert.match(history, /<c r="B4" s="7"><v>49.263<\/v>/);
  assert.match(history, /<c r="C4" s="7"><v>17.03<\/v>/);
  assert.match(history, /state="frozen"/);
  assert.match(sheets, /_xlnm.Print_Titles/);
  assert.match(files['xl/worksheets/sheet6.xml'], /t="inlineStr"><is><t xml:space="preserve">=1\+2/);
  assert.match(files['xl/worksheets/sheet7.xml'], /<hyperlink ref="F3"/);
});

test('DOCX uses a valid WordprocessingML shading pattern for every table cell', () => {
  const document = officeFiles(sample(), 'docx').files['word/document.xml'];
  const fills = [...document.matchAll(/<w:shd [^>]+>/g)].map(m => m[0]);
  assert.ok(fills.length > 0);
  for (const tag of fills) {
    assert.match(tag, /w:val="clear"/);
    assert.match(tag, /w:fill="[A-F0-9]{6}"/);
  }
});

test('large model replies are not truncated in Excel and only user data becomes text', () => {
  const input = sample();
  input.agents[0].body = '📊1234567890'.repeat(4000);
  const sheet = officeFiles(input, 'xlsx').files['xl/worksheets/sheet5.xml'];
  assert.equal((sheet.match(/📊/gu) ?? []).length, 4000);
  assert.ok([...sheet.matchAll(/<t xml:space="preserve">([^<]*)<\/t>/g)].every(m => m[1].length < 32767));
});

test('demo integrates with both exports, and save-as passes only finished XML parts to the host', async t => {
  const calls = [];
  globalThis.__testHost = async (action, payload) => { calls.push({ action, payload }); return null; };
  t.after(() => { delete globalThis.__testHost; });
  const run = await analyze({ mode: 'demo', ticker: 'AAPL', market: 'us', tradeDate: '2025-05-09',
    debateRounds: 1, riskRounds: 1, analysts: ['market'] });
  const { files } = officeFiles(run, 'docx');
  assert.match(files['word/footer1.xml'], /Учебные данные/);
  assert.match(files['word/document.xml'], /Предыдущее закрытие/);
  assert.match(files['word/document.xml'], /Изменение, %/);
  assert.ok(!Object.values(files).join('').includes('Номинал'));
  assert.equal(await exportReport(run, 'xlsx', true), null);
  assert.equal(calls.length, 1);
  assert.equal(calls[0].action, 'export');
  assert.deepEqual(Object.keys(calls[0].payload).sort(), ['files', 'format', 'saveAs', 'title']);
  assert.equal(calls[0].payload.saveAs, true);
  assert.equal(calls[0].payload.title, 'AAPL · 2025-05-09');
  assert.throws(() => officeFiles(run, 'txt'), /формат/);
});
