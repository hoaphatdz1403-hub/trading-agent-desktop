// Both packages are derived from the saved snapshot only. The host owns ZIP creation and saving.
import { host } from './host.js';
import { roles } from './engine.js';
import { quality, position, stageLine } from './quality.js';
import { xSummary } from './xsearch.js';

const disclaimer = 'Аналитика данных. Не является индивидуальной инвестиционной рекомендацией.';
const modelNotice = 'Вывод модели может содержать ошибки. Сверяйте числа с котировками и графиками, а утверждения с источниками.';
const partialNotice = 'Итоги неполные. Провайдер передал данные только для части вызовов.';
const planNotice = 'Расход лимита по этому отчёту учитывается отдельно от оплаты за вызовы вне подписки. Остаток лимита и возможные доплаты проверяйте у провайдера.';
const roleNames = new Map(roles.map(r => [r.id, r.title]));
const role = id => roleNames.get(id === 'social' ? 'sentiment' : id) ?? id;
const join = list => list.filter(v => v != null && v !== '').join(' · ');
const lines = values => (values ?? []).join('\n');
const missing = 'нет данных';
const numberFormat = new Intl.NumberFormat('ru-RU', { maximumFractionDigits: 8, useGrouping: false });
const timeFormat = new Intl.DateTimeFormat('ru-RU', {
  timeZone: 'Europe/Moscow', year: 'numeric', month: '2-digit', day: '2-digit', hour: '2-digit', minute: '2-digit'
});
const stamp = iso => Number.isFinite(Date.parse(iso)) ? timeFormat.format(new Date(iso)).replace(',', '') + ' МСК' : missing;
function day(value) {
  if (!/^\d{4}-\d\d-\d\d$/.test(value) || !Number.isFinite(Date.parse(value))) return value;
  const date = new Date(value);
  return date.toISOString().startsWith(value) ? date : value;
}
function label(value) {
  if (value == null) return missing;
  if (value instanceof Date) return value.toISOString().slice(0, 10);
  if (typeof value === 'number') return Number.isFinite(value) ? numberFormat.format(value) : missing;
  return String(value);
}

function usageRows(run) {
  const { callLog = [], estimatedCostUSD, request } = run;
  const plans = [...new Set(callLog.map(c => c.subscription).filter(Boolean))].sort();
  const rows = [];
  if (!plans.length) rows.push(['Оценка расходов, USD', estimatedCostUSD]);
  else if (estimatedCostUSD > 0 || callLog.some(c => !c.subscription)) rows.push(['Расходы вне подписки, USD', estimatedCostUSD]);
  for (const name of plans) {
    const calls = callLog.filter(c => c.subscription === name);
    let partial = false;
    function sum(field) {
      const values = calls.map(c => c[field]).filter(Number.isFinite);
      if (!values.length) return null;
      if (values.length < calls.length) partial = true;
      return values.reduce((a, b) => a + b, 0);
    }
    rows.push(['Подписка', name], ['Вызовов по подписке', calls.length], ['Входные токены', sum('inputTokens')],
      ['Выходные токены', sum('outputTokens')], ['Расход лимита, USD', sum('allowanceUSD')]);
    if (partial) rows.push(['Полнота данных', partialNotice]);
  }
  if (plans.length) rows.push(['Учёт подписки', planNotice]);
  if (request.budgetUSD != null && (!plans.length || request.budgetUSD > 0)) {
    rows.push([plans.length ? 'Бюджет вне подписки, USD' : 'Бюджет, USD', request.budgetUSD]);
  }
  const x = run.xReview;
  if (x) {
    rows.push(['Поиск в X', xSummary(x)]);
    if (x.attemptedAt) rows.push(['Начало поиска X', stamp(x.attemptedAt)], ['Стоимость X сверх бюджета, USD', x.costUSD],
      ['Поисков X по данным API', x.toolCalls], ['Прочитано X по данным API', x.postsRead],
      ['Входные токены X', x.inputTokens], ['Выходные токены X', x.outputTokens]);
  }
  return rows;
}

function report(run) {
  const { request: q, bond, stock, charts = [], versions = [], agents = [], questions = [], callLog = [] } = run;
  const item = bond ?? stock ?? {};
  const instrument = bond?.shortName || stock?.symbol || bond?.secid || q.ticker;
  const market = { us: 'США', moex: 'Мосбиржа', bonds: 'Облигации' }[q.market];
  const mode = run.educational || q.mode === 'demo' ? 'Учебные данные · без вызова ИИ' :
    q.mode === 'quotes' ? 'Котировки' : 'Анализ с ИИ';
  const priceLabel = bond ? 'Цена, % номинала' : 'Цена, ' + (stock?.currency || missing);
  const facts = bond ? [['Код выпуска', item.secid], ['Название', item.shortName], ['Эмитент', item.issuer ?? q.selectedIssuer]] :
    [['Тикер', item.symbol], ['Название', item.name]];
  facts.push(['ISIN', item.isin ?? q.selectedISIN], ['Режим торгов', item.board ?? q.selectedBoard],
    ['Дата и время цены', item.tradeTime ? join([item.priceDate, item.tradeTime + ' МСК']) : day(item.priceDate)],
    [priceLabel, bond ? item.pricePercent : item.price]);
  if (bond) facts.push(
    ['Доходность, %', bond.yieldPercent], ['Событие доходности', bond.yieldEvent], ['Номинал', bond.faceValue],
    ['Валюта номинала', bond.currency], ['Чистая цена', bond.cleanPrice], ['Полная цена', bond.dirtyPrice],
    ['Дата доходности', day(bond.yieldDate)], ['Формула купона', bond.couponDetails],
    ['Технический дефолт', bond.hasTechnicalDefault == null ? null : bond.hasTechnicalDefault ? 'Есть' : 'Нет'],
    ['Признак дефолта', bond.hasDefault == null ? null : bond.hasDefault ? 'Есть' : 'Нет'],
    ['Валюта НКД', bond.settlementCurrency], ['Дата НКД', day(bond.accruedDate)], ['НКД', bond.accruedInterest], ['Ставка купона, %', bond.couponPercent],
    ['Сумма купона', bond.couponValue], ['Следующая выплата', day(bond.nextCoupon)], ['Оферта', day(bond.offerDate)],
    ['Погашение', day(bond.maturity)], ['Дюрация, дни', bond.durationDays],
    ['Модифицированная дюрация, годы', bond.modifiedDuration], ['G-спред, б.п.', bond.gSpread], ['Z-спред, б.п.', bond.zSpread]);
  else if (stock) {
    facts.push(['Предыдущее закрытие', stock.previousClose]);
    if (Number.isFinite(stock.price) && stock.previousClose > 0) facts.push(['Изменение, %', (stock.price / stock.previousClose - 1) * 100]);
  }
  const details = [
    ['Дата отчёта', stamp(run.createdAt)], ['Рынок', market], ['Режим', mode], ['Запрос', q.ticker],
    ['Дата запроса данных', day(q.tradeDate) ?? 'На момент запуска'], ['Источник цены', item.priceSource],
    ['Условия получения данных', item.dataDelayNote], ['Статус данных', run.dataStatus], ['Обработка', run.aiStatus],
    ...usageRows(run)
  ];
  if (q.modelLabel) details.push(['Модель', q.modelLabel]);
  if (q.mode !== 'quotes') {
    details.push(['Аналитики', (q.analysts ?? []).map(role).join(', ') || 'Не выбраны'],
      ['Раунды дебатов', q.debateRounds], ['Раунды риска', q.riskRounds]);
    if (q.market === 'bonds') details.push(['Поиск новостей по выпуску', q.webSearch ? 'Включён' : 'Отключён']);
  }
  if (run.progress || run.status) details.push(['Статус отчёта', run.progress || run.status]);
  if (run.error) details.push(['Ошибка', run.error]);

  // The same trading day can appear in three windows. Retain each field independently.
  const days = new Map();
  for (const window of [...charts].sort((a, b) => b.months - a.months)) {
    for (const p of window.points) {
      const old = days.get(p.date);
      days.set(p.date, { close: p.close ?? old?.close, yield: p.yield ?? old?.yield });
    }
  }
  const sessions = [...days.keys()].sort().map(key => {
    const p = days.get(key);
    return bond ? [day(key), p.close, p.yield] : [day(key), p.close];
  });
  const sessionHeader = bond ? ['Дата', 'Цена, %', 'Доходность, %'] : ['Дата', priceLabel];
  const trendHeader = ['Мес.', 'Показатель', 'Начало', 'Конец', 'Точек', 'Наклон в день', 'R²', '±2σ'];
  const trends = [];
  for (const w of charts) {
    for (const [name, fit] of [['Цена', w.priceTrend], ['Доходность', w.yieldTrend]]) {
      if (fit) trends.push([w.months, name, day(fit.startDate), day(fit.endDate), fit.sampleCount, fit.slopePerDay,
        fit.rSquared, Number.isFinite(fit.sigma) ? fit.sigma * 2 : null]);
    }
  }
  const calls = callLog.map(c => [stamp(c.at), role(c.role), c.model, c.status, c.detail]);
  const callHeader = ['Время', 'Роль', 'Модель', 'Статус', 'Сведения'];
  const latest = versions.at(-1);
  const summary = latest ? [['Оценка', latest.stance], ['Итог', latest.text]] : [];
  if (q.mode === 'live') summary.push(['Проверка вывода', modelNotice]);
  const review = quality(run);
  const checks = [['Проверка анализа', review.stats],
    ...review.issues.map(line => ['К проверке', line]), ...review.notes.map(line => ['Примечание', line]),
    ...review.events.map(event => ['Журнал этапов · МСК', stageLine(event)])];
  return { instrument, mode, market, facts, details, checks, sessions, sessionHeader, trendHeader, trends, calls, callHeader,
    latest, summary, versions, agents, questions, callLog, research: run.research ?? [], created: stamp(run.createdAt) };
}

function verdictFields(v) {
  return [['Вывод', v.text], ['Основания', lines(v.reasons)], ['Риски', lines(v.risks)],
    ['Пробелы в данных', lines(v.gaps)], ['Условия пересмотра', lines(v.reviewConditions)]].filter(([, value]) => value);
}
function recipients(turn) {
  if (turn.mode === 'all') return 'Все агенты';
  if (turn.mode === 'conductor') return 'По выбору дирижёра';
  return (turn.roles ?? []).map(role).join(', ');
}

// OPC relationships are generated exclusively from internal part names or explicit public links.
const xml = '<?xml version="1.0" encoding="UTF-8" standalone="yes"?>';
const ns = 'http://schemas.openxmlformats.org';
const office = ns + '/officeDocument/2006/relationships';
const wordNS = ns + '/wordprocessingml/2006/main';
const sheetNS = ns + '/spreadsheetml/2006/main';
function escapeXML(value) {
  return String(value).replace(/[\u0000-\u0008\u000b\u000c\u000e-\u001f\ud800-\udfff\ufffe\uffff]/gu, '')
    .replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;').replaceAll('"', '&quot;');
}
function publicURL(value) {
  if (typeof value !== 'string' || !/^https?:\/\//i.test(value) || /[\s\\\p{Cc}]/u.test(value)) return null;
  try {
    const url = new URL(value);
    return url.hostname && !url.username && !url.password ? url.href : null;
  } catch { return null; }
}
function relationships(links) {
  return xml + `<Relationships xmlns="${ns}/package/2006/relationships">` +
    links.map(([type, path], i) => `<Relationship Id="rId${i+1}" Type="${office}/${type}" Target="${escapeXML(path)}"${type === 'hyperlink' ? ' TargetMode="External"' : ''}/>`).join('') +
    '</Relationships>';
}
function packageFiles(main, parts) {
  const overrides = Object.entries(parts).map(([path, type]) =>
    `<Override PartName="/${path}" ContentType="application/vnd.openxmlformats-officedocument.${type}+xml"/>`).join('');
  return {
    '[Content_Types].xml': xml + `<Types xmlns="${ns}/package/2006/content-types">
      <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
      <Default Extension="xml" ContentType="application/xml"/>${overrides}</Types>`,
    '_rels/.rels': relationships([['officeDocument', main]])
  };
}


export function officeFiles(run, format) {
  if (!['docx', 'xlsx'].includes(format)) throw new Error('Выберите формат DOCX или XLSX.');
  const data = report(run);
  const date = run.bond?.priceDate ?? run.stock?.priceDate ?? run.createdAt?.slice(0, 10);
  const stem = String(data.instrument || 'Отчёт').replace(/[^\p{L}\p{Nd} _.·()-]/gu, '-').slice(0, 85).replace(/^[. ]+|[. ]+$/g, '');
  const title = join([stem || 'Отчёт', /^\d{4}-\d\d-\d\d$/.test(date) ? date : null]);
  return { title, files: format === 'docx' ? word(data) : excel(data) };
}

export async function exportReport(run, format, saveAs = false) {
  return host('export', { ...officeFiles(run, format), format, saveAs });
}


// Word. The 9,600-twip table grid fits A4 between the document margins.
function wordStyles() {
  function style(id, size, color, { bold = false, before = 0, after = 0, keep = false, align = 'left', outline } = {}) {
    return `<w:style w:type="paragraph" w:styleId="${id}"${id === 'Normal' ? ' w:default="1"' : ''}>
      <w:name w:val="${id}"/><w:pPr>${keep ? '<w:keepNext/>' : ''}<w:widowControl/>
      <w:spacing w:before="${before}" w:after="${after}" w:line="260" w:lineRule="auto"/>
      <w:jc w:val="${align}"/>${outline == null ? '' : `<w:outlineLvl w:val="${outline}"/>`}</w:pPr>
      <w:rPr><w:rFonts w:ascii="Arial" w:hAnsi="Arial"/>${bold ? '<w:b/>' : ''}
      <w:color w:val="${color}"/><w:sz w:val="${size}"/><w:lang w:val="ru-RU"/></w:rPr></w:style>`;
  }
  return xml + `<w:styles xmlns:w="${wordNS}">` + [
    style('Normal', 21, '172533', { after: 110 }),
    style('Title', 40, '153B57', { bold: true, after: 80, keep: true }),
    style('Heading1', 28, '153B57', { bold: true, before: 250, after: 100, keep: true, outline: 0 }),
    style('Heading2', 22, '0C625F', { bold: true, before: 150, after: 70, keep: true, outline: 1 }),
    style('Details', 19, '405A70', { after: 90 }),
    style('Value', 18, '172533'), style('Number', 18, '172533', { align: 'right' }),
    style('Column', 18, 'FFFFFF', { bold: true, keep: true }),
    style('Notice', 18, '183C5A', { bold: true, align: 'center' })
  ].join('') + '</w:styles>';
}
function paragraph(value, style = 'Normal', linkId) {
  const content = label(value).split(/\r\n?|\n/).map(s => `<w:t xml:space="preserve">${escapeXML(s)}</w:t>`).join('<w:br/>');
  const run = linkId ? `<w:hyperlink r:id="rId${linkId}"><w:r><w:rPr><w:color w:val="1366A3"/><w:u w:val="single"/></w:rPr>${content}</w:r></w:hyperlink>` :
    `<w:r>${content}</w:r>`;
  return `<w:p><w:pPr><w:pStyle w:val="${style}"/></w:pPr>${run}</w:p>`;
}
function wordTable(headers, widths, rows) {
  if (!rows.length) return '';
  const borders = ['top', 'left', 'bottom', 'right', 'insideH', 'insideV']
    .map(side => `<w:${side} w:val="single" w:sz="4" w:color="D7E2E9"/>`).join('');
  const grid = widths.map(w => `<w:gridCol w:w="${w}"/>`).join('');
  let table = `<w:tbl><w:tblPr><w:tblW w:w="9600" w:type="dxa"/><w:tblBorders>${borders}</w:tblBorders>
    <w:tblLayout w:type="fixed"/><w:tblCellMar><w:top w:w="46" w:type="dxa"/><w:left w:w="85" w:type="dxa"/>
    <w:bottom w:w="46" w:type="dxa"/><w:right w:w="85" w:type="dxa"/></w:tblCellMar></w:tblPr>
    <w:tblGrid>${grid}</w:tblGrid>`;
  for (const [i, cells] of [headers, ...rows].entries()) {
    const fill = i === 0 ? '183C5A' : i % 2 ? 'FFFFFF' : 'F0F5F8';
    const keep = cells.every(c => label(c).length < 450 && label(c).split('\n').length < 10);
    table += `<w:tr><w:trPr>${keep ? '<w:cantSplit/>' : ''}${i ? '' : '<w:tblHeader/>'}</w:trPr>`;
    cells.forEach((value, j) => {
      const style = i === 0 ? 'Column' : Number.isFinite(value) && widths.length > 2 ? 'Number' : 'Value';
      table += `<w:tc><w:tcPr><w:tcW w:w="${widths[j]}" w:type="dxa"/><w:shd w:val="clear" w:fill="${fill}"/>
        <w:vAlign w:val="center"/></w:tcPr>${paragraph(value, style)}</w:tc>`;
    });
    table += '</w:tr>';
  }
  return table + '</w:tbl>';
}
function word(d) {
  const files = packageFiles('word/document.xml', {
    'word/document.xml': 'wordprocessingml.document.main', 'word/styles.xml': 'wordprocessingml.styles',
    'word/footer1.xml': 'wordprocessingml.footer'
  });
  const links = [['styles', 'styles.xml'], ['footer', 'footer1.xml']];
  files['word/styles.xml'] = wordStyles();
  files['word/footer1.xml'] = xml + `<w:ftr xmlns:w="${wordNS}">${paragraph(disclaimer, 'Notice')}
    <w:p><w:pPr><w:pStyle w:val="Details"/><w:jc w:val="center"/></w:pPr>
    <w:r><w:t xml:space="preserve">Trading Agent · ${escapeXML(d.mode)} · </w:t></w:r>
    <w:fldSimple w:instr="PAGE"/><w:r><w:t xml:space="preserve"> / </w:t></w:r><w:fldSimple w:instr="NUMPAGES"/></w:p></w:ftr>`;
  const body = [];
  const add = (value, style, id) => body.push(paragraph(value, style, id));
  const heading = title => add(title, 'Heading1');
  const subheading = title => add(title, 'Heading2');
  const details = value => add(value, 'Details');
  add('Отчёт по ' + d.instrument, 'Title');
  details(join([d.mode, d.market, d.created]));
  if (d.latest) {
    heading('Итоговая оценка');
    if (d.mode === 'Анализ с ИИ') details(modelNotice);
    subheading(d.latest.stance);
    add(d.latest.text);
  }
  heading('Проверка анализа');
  for (const [name,value] of d.checks) {
    if (name === 'Проверка анализа') subheading(value);
    else if (name === 'К проверке') add(name + ' · ' + value);
    else details(name + ' · ' + value);
  }
  heading('Параметры инструмента');
  body.push(wordTable(['Показатель', 'Значение'], [3900, 5700], d.facts));
  heading('Источники и расходы');
  body.push(wordTable(['Параметр', 'Данные отчёта'], [3900, 5700], d.details));
  if (d.trends.length) {
    heading('Линейная динамика');
    body.push(wordTable(d.trendHeader, [700, 1470, 1430, 1430, 850, 1370, 1150, 1200], d.trends));
  }
  d.versions.forEach((v, index) => {
    heading('Версия ' + (index + 1));
    details(join([stamp(v.createdAt), v.stance, v === d.latest ? 'Итоговая оценка приведена в начале отчёта' : '']));
    for (const [name, value] of verdictFields(v)) {
      if (v === d.latest && name === 'Вывод') continue;
      subheading(name);
      add(value);
    }
  });
  if (d.agents.length) heading('Позиции агентов');
  for (const a of d.agents) {
    subheading(role(a.role));
    details(join([a.status, a.model, position(a) || a.stance, a.horizon]));
    if (a.summary && a.summary !== a.body) details(a.summary);
    if (a.body) add(a.body);
    if (a.arguments?.length) details(lines(a.arguments));
    if (a.sources?.length) details('Источники · ' + a.sources.join(', '));
    if (a.failedModels?.length) details('Неудачные вызовы · ' + a.failedModels.join(', '));
  }
  if (d.questions.length) heading('Вопросы и ответы');
  for (const turn of d.questions) {
    subheading(turn.text);
    details(join([stamp(turn.createdAt), recipients(turn)]));
    for (const answer of turn.answers) {
      subheading(role(answer.role));
      add(answer.text);
      details(answer.model);
    }
    if (turn.conductorSummary) { subheading('Сводка дирижёра'); add(turn.conductorSummary); }
  }
  if (d.research.length) heading('Публикации');
  for (const item of d.research) {
    subheading(item.title);
    details(join([role(item.analyst), item.publisher, item.date]));
    if (item.excerpt) add(item.excerpt);
    const url = publicURL(item.url);
    add(item.url, 'Details', url ? links.push(['hyperlink', url]) : null);
  }
  if (d.calls.length) {
    heading('Журнал вызовов');
    const rows = d.calls.map((cells, i) => {
      const c = d.callLog[i];
      const usage = join([c.subscription, c.inputTokens != null ? 'Вход ' + c.inputTokens : '',
        c.outputTokens != null ? 'Выход ' + c.outputTokens : '',
        c.allowanceUSD != null ? 'Лимит ' + label(c.allowanceUSD) + ' USD' : '']);
      return [...cells.slice(0, 4), [c.detail, usage].filter(Boolean).join('\n')];
    });
    body.push(wordTable(d.callHeader, [2050, 1750, 1800, 1100, 2900], rows));
  }
  if (d.sessions.length) {
    heading('Данные графиков');
    const bonds = d.sessionHeader.length === 3;
    if (bonds) details('Цена указана в процентах от номинала.');
    const widths = bonds ? [1620, 1380, 1800] : [2050, 2750];
    const rows = [];
    for (let i = 0; i < d.sessions.length; i += 2) {
      rows.push(d.sessions[i].concat(d.sessions[i+1] ?? widths.map(() => '')));
    }
    body.push(wordTable(d.sessionHeader.concat(d.sessionHeader), widths.concat(widths), rows));
  }
  files['word/_rels/document.xml.rels'] = relationships(links);
  files['word/document.xml'] = xml + `<w:document xmlns:w="${wordNS}" xmlns:r="${office}"><w:body>${body.join('')}
    <w:sectPr><w:footerReference w:type="default" r:id="rId2"/><w:pgSz w:w="11906" w:h="16838"/>
    <w:pgMar w:top="1080" w:right="1153" w:bottom="1260" w:left="1153" w:header="480" w:footer="480" w:gutter="0"/>
    </w:sectPr></w:body></w:document>`;
  return files;
}


// Excel. Keep the familiar sheet order while leaving out empty sections.
function sheets(d) {
  const tabs = [];
  function tab(name, widths, headers, rows) {
    if (rows.length) tabs.push({ name, widths, headers, rows });
  }
  tab('Сводка', [38, 82], ['Показатель', 'Значение'], [...d.summary, ...d.facts, ...d.details]);
  tab('История', d.sessionHeader.length === 2 ? [36, 58] : [28, 34, 34], d.sessionHeader, d.sessions);
  tab('Тренды', [10, 23, 19, 19, 12, 22, 18, 18], d.trendHeader, d.trends);
  tab('Выводы', [12, 26, 24, 23, 78], ['Версия', 'Время', 'Оценка', 'Раздел', 'Текст'],
    d.versions.flatMap((v, i) => verdictFields(v).map(([name, value]) => [i + 1, stamp(v.createdAt), v.stance, name, value])));
  const agentCols = [
    ['Роль', 26, a => role(a.role)], ['Статус', 16, a => a.status], ['Модель', 23, a => a.model],
    ['Позиция', 30, a => a.stance || position(a)], ['Текст', 82, a => a.body || a.summary], ['Источники', 36, a => lines(a.sources)],
    ['Аргументы', 44, a => lines(a.arguments)], ['Резюме', 50, a => a.body && a.summary !== a.body ? a.summary : ''],
    ['Горизонт', 22, a => a.horizon], ['Уверенность', 18, a => a.confidence], ['Неудачные вызовы', 30, a => lines(a.failedModels)]
  ].filter(([, , field], i) => i < 7 || d.agents.some(a => field(a) != null && field(a) !== ''));
  tab('Агенты', agentCols.map(c => c[1]), agentCols.map(c => c[0]),
    d.agents.map(a => agentCols.map(([, , field]) => field(a))));
  const discussion = [];
  d.questions.forEach((turn, i) => {
    const prefix = [i + 1, stamp(turn.createdAt)];
    discussion.push([...prefix, 'Вопрос', recipients(turn), turn.text]);
    for (const a of turn.answers) discussion.push([...prefix, role(a.role), a.model, a.text]);
    if (turn.conductorSummary) discussion.push([...prefix, 'Дирижёр', 'Сводка', turn.conductorSummary]);
  });
  tab('Вопросы', [12, 25, 25, 32, 77], ['Номер', 'Время', 'Участник', 'Адресаты или модель', 'Текст'], discussion);
  tab('Публикации', [18, 20, 22, 42, 55, 42], ['Аналитик', 'Дата', 'Источник', 'Заголовок', 'Фрагмент', 'Ссылка'],
    d.research.map(p => [role(p.analyst), day(p.date), p.publisher, p.title, p.excerpt, p.url]));
  const logWidths = [26, 28, 23, 19, 70];
  const logHeaders = [...d.callHeader];
  const usage = d.callLog.some(c => c.subscription || c.inputTokens != null || c.outputTokens != null);
  if (usage) {
    logWidths.push(21, 19, 19);
    logHeaders.push('Подписка', 'Входные токены', 'Выходные токены');
  }
  const plans = d.callLog.some(c => c.subscription);
  if (plans) { logWidths.push(22); logHeaders.push('Расход лимита, USD'); }
  tab('Вызовы', logWidths, logHeaders, d.calls.map((row, i) => {
    const c = d.callLog[i];
    const values = usage ? [...row, c.subscription ?? '', c.inputTokens, c.outputTokens] : [...row];
    if (plans) values.push(c.subscription ? c.allowanceUSD : '');
    return values;
  }));
  tab('Проверка анализа', [30, 94], ['Раздел', 'Результат'], d.checks);
  return tabs;
}

function excelStyles() {
  const fonts = [['213748', 11], ['FFFFFF', 14], ['183C5A', 11], ['843610', 11], ['1366A3', 11]]
    .map(([color, size], i) => `<font>${i === 4 ? '<u/>' : i ? '<b/>' : ''}<sz val="${size}"/><color rgb="FF${color}"/><name val="Arial"/></font>`).join('');
  const fills = ['183C5A', 'D6E8F2', 'EFF5F8', 'FFF1D9']
    .map(c => `<fill><patternFill patternType="solid"><fgColor rgb="FF${c}"/><bgColor indexed="64"/></patternFill></fill>`).join('');
  const formats = [[0,0,0], [1,2,0], [2,3,0], [3,5,0], [0,0,164], [0,0,165], [0,4,0], [0,4,164], [0,4,165], [4,0,0], [4,4,0]];
  const xfs = formats.map(([font, fill, format]) =>
    `<xf numFmtId="${format}" fontId="${font}" fillId="${fill}" borderId="0" xfId="0" applyFill="1" applyFont="1" applyNumberFormat="1" applyAlignment="1">
    <alignment vertical="center" wrapText="1" indent="1"/></xf>`).join('');
  return xml + `<styleSheet xmlns="${sheetNS}">
    <numFmts count="2"><numFmt numFmtId="164" formatCode="0.00######"/><numFmt numFmtId="165" formatCode="dd.mm.yyyy"/></numFmts>
    <fonts count="5">${fonts}</fonts><fills count="6"><fill><patternFill patternType="none"/></fill>
    <fill><patternFill patternType="gray125"/></fill>${fills}</fills>
    <borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders>
    <cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>
    <cellXfs count="${formats.length}">${xfs}</cellXfs>
    <cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles></styleSheet>`;
}

const column = i => String.fromCharCode(65 + i);
const capacity = width => Math.max(6, Math.floor(width * 0.75) - 3);
function pieces(value, width) {
  if (typeof value !== 'string') return [value];
  // Aim below Excel's row-height and cell-size limits even for a long, unbroken model reply.
  const max = capacity(width);
  const parts = [];
  let chunk = '', chars = 0, count = 1;
  for (const ch of value.replace(/\r\n?/g, '\n')) {
    if (count > 15) { parts.push(chunk); chunk = ''; count = 1; chars = 0; }
    chunk += ch;
    if (ch === '\n' || ++chars >= max) { count++; chars = 0; }
  }
  parts.push(chunk);
  return parts;
}
function worksheet(tab, title, links) {
  const { widths, headers, rows } = tab;
  const last = column(widths.length - 1);
  const titleWidth = widths.reduce((a, b) => a + b, 0);
  const columns = widths.map((w, i) => `<col min="${i+1}" max="${i+1}" width="${w}" customWidth="1"/>`).join('');
  const linkColumn = headers.indexOf('Ссылка');
  const hyperlinks = [];
  const data = [];
  function append(values, style, link = null) {
    const index = data.length + 1;
    let height = 1;
    const even = index % 2 === 0;
    const normal = even ? 6 : 0;
    const content = values.map((value, j) => {
      const address = column(j) + index;
      if (Number.isFinite(value)) {
        const id = Number.isInteger(value) ? normal : even ? 7 : 4;
        return `<c r="${address}" s="${id}"><v>${value}</v></c>`;
      }
      if (value instanceof Date && value.getUTCFullYear() >= 1900) {
        // Excel's 1900 date system includes a fictitious 29 February.
        const serial = value.getTime() / 86400000 + (value.getTime() < Date.UTC(1900, 2, 1) ? 25568 : 25569);
        return `<c r="${address}" s="${even ? 8 : 5}"><v>${serial}</v></c>`;
      }
      let id = style ?? normal;
      if (link && j === linkColumn) {
        const rid = links.push(['hyperlink', link]);
        hyperlinks.push(`<hyperlink ref="${address}" r:id="rId${rid}"/>`);
        id = even ? 10 : 9;
      }
      const text = label(value);
      const limit = capacity(style === 1 || style === 3 ? titleWidth : widths[j]);
      const needed = text.split('\n').reduce((n, line) => n + Math.max(1, Math.ceil(line.length / limit)), 0);
      height = Math.max(height, needed);
      // A leading =, +, - or @ from a user or model never creates a formula.
      return `<c r="${address}" s="${id}" t="inlineStr"><is><t xml:space="preserve">${escapeXML(text)}</t></is></c>`;
    }).join('');
    const points = Math.min(405, height * 17 + (style ? 16 : 8));
    data.push(`<row r="${index}" ht="${points}" customHeight="1">${content}</row>`);
  }
  append([title], 1);
  append(headers, 2);
  for (const row of rows) {
    const link = linkColumn < 0 ? null : publicURL(row[linkColumn]);
    const chunks = row.map((value, j) => pieces(value, widths[j]));
    const count = Math.max(...chunks.map(parts => parts.length));
    for (let part = 0; part < count; part++) {
      const values = chunks.map((parts, j) => {
        if (part < parts.length) return parts[part];
        // Only repeat context columns. Never duplicate charges or token counts when a log wraps.
        if (parts.length === 1 && j < 4 && j !== row.length - 1 && label(parts[0]).length <= 40) return parts[0];
        return '';
      });
      append(values, null, part === 0 ? link : null);
    }
  }
  const end = data.length;
  append([disclaimer], 3);
  return xml + `<worksheet xmlns="${sheetNS}" xmlns:r="${office}"><sheetPr><pageSetUpPr fitToPage="1"/></sheetPr>
    <sheetViews><sheetView workbookViewId="0" showGridLines="0"><pane ySplit="2" topLeftCell="A3" activePane="bottomLeft" state="frozen"/></sheetView></sheetViews>
    <cols>${columns}</cols><sheetData>${data.join('')}</sheetData><autoFilter ref="A2:${last}${end}"/>
    <mergeCells count="2"><mergeCell ref="A1:${last}1"/><mergeCell ref="A${end+1}:${last}${end+1}"/></mergeCells>
    ${hyperlinks.length ? '<hyperlinks>' + hyperlinks.join('') + '</hyperlinks>' : ''}
    <pageMargins left="0.35" right="0.35" top="0.4" bottom="0.75" header="0.2" footer="0.3"/>
    <pageSetup paperSize="9" orientation="${titleWidth > 100 ? 'landscape' : 'portrait'}" fitToWidth="1" fitToHeight="0"/>
    <headerFooter><oddFooter>&amp;C&amp;B${disclaimer}&amp;R&amp;P / &amp;N</oddFooter></headerFooter></worksheet>`;
}

function excel(d) {
  const tabs = sheets(d);
  const paths = tabs.map((_, i) => `worksheets/sheet${i+1}.xml`);
  const files = packageFiles('xl/workbook.xml', {
    'xl/workbook.xml': 'spreadsheetml.sheet.main', 'xl/styles.xml': 'spreadsheetml.styles',
    ...Object.fromEntries(paths.map(path => ['xl/' + path, 'spreadsheetml.worksheet']))
  });
  files['xl/styles.xml'] = excelStyles();
  files['xl/_rels/workbook.xml.rels'] = relationships([...paths.map(path => ['worksheet', path]), ['styles', 'styles.xml']]);
  const names = [], printTitles = [];
  tabs.forEach((tab, i) => {
    names.push(`<sheet name="${escapeXML(tab.name)}" sheetId="${i+1}" r:id="rId${i+1}"/>`);
    printTitles.push(`<definedName name="_xlnm.Print_Titles" localSheetId="${i}">'${tab.name}'!$1:$2</definedName>`);
    const links = [];
    files['xl/' + paths[i]] = worksheet(tab, join([d.instrument, d.mode, tab.name]), links);
    if (links.length) files[`xl/worksheets/_rels/sheet${i+1}.xml.rels`] = relationships(links);
  });
  files['xl/workbook.xml'] = xml + `<workbook xmlns="${sheetNS}" xmlns:r="${office}"><sheets>${names.join('')}</sheets>
    <definedNames>${printTitles.join('')}</definedNames></workbook>`;
  return files;
}
