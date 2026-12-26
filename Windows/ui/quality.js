// A pure view over the saved snapshot. Opening an archive and exporting a report
// must never launch a new model request or change an old assessment.
const names = {
  market: 'Техник', news: 'Новости', sentiment: 'Сентимент', fundamentals: 'Фундаментал',
  bull: 'Бык', bear: 'Медведь', research_manager: 'Исследовательский менеджер', trader: 'Трейдер',
  aggressive: 'Агрессивный риск', neutral: 'Нейтральный риск', conservative: 'Консервативный риск',
  portfolio_manager: 'Портфельный менеджер'
};
const labels = { BUY:'Покупать', OVERWEIGHT:'Наращивать', HOLD:'Держать', UNDERWEIGHT:'Сокращать', SELL:'Продавать' };
const analysts = ['market','news','sentiment','fundamentals'];
const risk = ['aggressive','neutral','conservative'];
const fmt = n => n.toLocaleString('ru-RU',{maximumFractionDigits:6});
const num = Number.isFinite;
const title = id => Object.hasOwn(names,id) ? names[id] : id;
const list = a => Array.isArray(a) ? a : [];
const has = s => typeof s === 'string' && !!s.trim();

// Deliberately ignore prose, conditional statements, and lists of possible votes.
function fields(text) {
  const result = [];
  for (const line of String(text || '').replaceAll('*','').split(/\r?\n/)) {
    const match = /^[ \t#]*(Rating|Recommendation|Оценка|Рекомендация|Action|Действие|FINAL TRANSACTION PROPOSAL)\s*[:—-]\s*(Buy|Overweight|Hold|Underweight|Sell)\b(.*)$/i.exec(line);
    if (!match) continue;
    const [,key,value,suffix] = match;
    if (suffix.trim() && (!/^[.,;(]/.test(suffix.trim()) || /\b(?:Buy|Overweight|Hold|Underweight|Sell)\b/i.test(suffix))) continue;
    const action = /^(action|действие|final)/i.test(key), code = value.toUpperCase();
    if (action && /WEIGHT$/.test(code)) continue;
    result.push({ action, code, label: labels[code], literal:key + ': ' + value });
  }
  return result;
}

export function explicit(text, action = false) {
  return fields(text).filter(v => v.action === action).at(-1);
}

function separate(a) {
  return has(a?.stance) && a.stance !== 'Исследовательская оценка';
}

export function position(a) {
  if (!a || a.status !== 'готово') return '';
  if (separate(a)) return a.stance + (num(a.confidence) ? ' · Уверенность ' + a.confidence : '');
  const found = explicit(a.body, a.role === 'trader');
  return found ? (found.action ? 'Действие в тексте' : 'Оценка в тексте') + ' · ' + found.label + ' (' + found.literal + ')' : '';
}

export function decision(run, text) {
  const initial = explicit(run.agents.find(a => a.role === 'research_manager')?.body);
  const final = explicit(text);
  const changed = run.bond && initial && final && initial.code !== final.code;
  const review = changed && !/^[ \t#]*Основание изменения\s*:[ \t]*\S[^\r\n]{14,}/im.test(String(text).replaceAll('*',''));
  const note = review ? 'Требуется ручная проверка. Изменение оценки ' + initial.code + ' → ' + final.code + ' не обосновано отдельно.' : '';
  return { stance: review ? 'Требуется ручная проверка' : final?.label || 'Исследовательская оценка',
    rating: review ? 'REVIEW' : final?.code, note };
}

export function stageLine(e) {
  const time = Number.isFinite(Date.parse(e.at)) ? new Date(e.at).toLocaleTimeString('ru-RU',{ timeZone:'Europe/Moscow' }) : '—';
  return [time, e.phase === 'start' ? 'Начало' : e.outcome === 'failed' ? 'Ошибка' : e.outcome === 'stopped' ? 'Остановка' : 'Конец',
    title(e.role), e.round > 1 ? 'раунд ' + e.round : ''].filter(Boolean).join(' · ');
}

function timeline(events, reports, bond, issues, notes) {
  if (!events.length) {
    notes.push('Журнала этапов нет. По порядку карточек нельзя установить последовательность работы.');
    return;
  }
  const start = new Map(), end = new Map(), open = new Set();
  let mismatch = false;
  events.forEach(({ role, phase },i) => {
    if (phase === 'start') {
      if (open.has(role)) mismatch = true;
      if (!start.has(role)) start.set(role,i);
      open.add(role);
    } else {
      if (!open.delete(role)) mismatch = true;
      end.set(role,i);
    }
  });
  if (open.size || mismatch || reports.some(a => !start.has(a.role) || !end.has(a.role)))
    issues.push('В журнале этапов не хватает парных отметок начала и завершения.');
  const guards = [[analysts,'bull'], [analysts,'bear'], [['bull','bear'],'research_manager'], [['research_manager'],'trader'],
    ...risk.map(id => [['trader'],id]), [risk,'portfolio_manager']];
  if (bond) guards.unshift([['market','news'],'fundamentals']);
  for (const [before,after] of guards) {
    const late = before.filter(id => end.get(id) > start.get(after));
    if (late.length) issues.push('Этап «' + title(after) + '» начался до завершения работы других участников — ' + late.map(title).join(', ') + '.');
  }
}

function checkBond(run, issues, notes) {
  const b = run.bond;
  if (b.hasTechnicalDefault) issues.push('Есть признак технического дефолта. Сам по себе он не подтверждает окончательный дефолт. Проверьте выплаты и устранение просрочки.');
  if (b.hasDefault) issues.push('В карточке отмечен дефолт. График выплат не подтверждает фактическое возмещение.');
  if (b.floatingCoupon && (!num(b.couponPercent) || !num(b.couponValue)))
    issues.push('Нет полных данных о плавающем купоне. Сверьте формулу и дату фиксации с документами выпуска.');
  if (!num(b.pricePercent)) issues.push('Нет числового значения цены в карточке.');
  const lines = String(run.agents.find(a => a.role === 'market')?.body || '').replaceAll('*','');
  const quote = lines.match(/^\s*(?:Последняя цена|Цена закрытия)\s+(?:на\s+)?(\d{4}-\d\d-\d\d)\s*[—–:-]\s*(\d+(?:[.,]\d+)?)(?=\s*[%.,;\n]|$)/im);
  if (quote && quote[1] === b.priceDate && num(b.pricePercent) && Math.abs(Number(quote[2].replace(',','.')) - b.pricePercent) > .005001)
    issues.push('Техник указывает ' + quote[2] + '%, в карточке ' + fmt(b.pricePercent) + '% за ' + b.priceDate + '. Сверьте время и тип цены.');
  const clean = b.faceValue > 0 && num(b.pricePercent) ? b.faceValue * b.pricePercent / 100 : null;
  if (num(clean) && num(b.cleanPrice) && Math.abs(clean - b.cleanPrice) > .010001) issues.push('Чистая цена в карточке отличается от пересчёта доли номинала.');
  if (num(clean) && num(b.accruedInterest)) {
    if (!b.currency || !b.settlementCurrency || b.currency !== b.settlementCurrency)
      notes.push('Совпадение валюты номинала и НКД не подтверждено. Полная цена не пересчитывалась.');
    else if (!b.priceDate || b.priceDate !== b.accruedDate || (run.request.tradeDate && run.request.tradeDate !== b.priceDate))
      notes.push('Даты цены, НКД и анализа не совпадают или не установлены. Полная цена не пересчитывалась.');
    else {
      const full = clean + b.accruedInterest;
      notes.push('За одну бумагу без комиссий · ' + fmt(clean) + ' + ' + fmt(b.accruedInterest) + ' НКД = ' + fmt(full) + ' ' + b.currency + '.');
      if (num(b.dirtyPrice) && Math.abs(full - b.dirtyPrice) > .010001)
        issues.push('Полная цена в карточке ' + fmt(b.dirtyPrice) + ' отличается от расчёта ' + fmt(full) + ' ' + b.currency + '.');
    }
  }
  const points = list(run.charts).flatMap(w => list(w.points)).sort((a,b) => String(a.date).localeCompare(String(b.date)));
  const price = points.filter(p => num(p.close)).at(-1), yieldPt = points.filter(p => num(p.yield)).at(-1);
  if (!price || !yieldPt) issues.push('На графике нет данных ' + (!price ? 'о цене.' : 'о доходности.'));
  else if (price.date !== yieldPt.date) issues.push('Последние даты в рядах различаются. Цена — ' + price.date + ', доходность — ' + yieldPt.date + '.');
  if (b.priceDate && b.yieldDate && b.priceDate !== b.yieldDate)
    issues.push('В карточке цена на ' + b.priceDate + ', доходность на ' + b.yieldDate + '.');
  for (const [name,point,key,date,value] of [['Цена',price,'close',b.priceDate,b.pricePercent],['Доходность',yieldPt,'yield',b.yieldDate,b.yieldPercent]]) {
    if (point && num(value) && (date && date !== point.date || Math.abs(value - point[key]) > .005001))
      issues.push(name + ' в карточке — ' + fmt(value) + '% (' + (date || 'дата не указана') + '), на графике — ' +
        fmt(point[key]) + '% (' + point.date + '). Сделка и закрытие могут различаться.');
  }
  if (run.request.tradeDate && [b.priceDate,b.yieldDate,price?.date,yieldPt?.date].some(day => day > run.request.tradeDate))
    issues.push('Есть наблюдения позже даты анализа.');
}

export function quality(run) {
  const { request:q, agents, versions } = run;
  const issues = [], notes = [];
  const selected = list(q.analysts).map(id => id === 'social' ? 'sentiment' : id);
  const expected = q.mode === 'quotes' ? [] : Object.keys(names).filter(id => !analysts.includes(id) || selected.includes(id));
  const reports = agents.filter(a => expected.includes(a.role) && a.status === 'готово' && has(a.body));
  const missing = expected.filter(id => !reports.some(a => a.role === id));
  const positions = reports.filter(separate).length;
  const cited = reports.filter(a => !separate(a) && position(a)).length;
  const events = list(run.pipeline).filter(e => e?.role && ['start','end'].includes(e.phase));
  if (['stopped','cancelled','failed'].includes(run.status)) issues.push('Анализ прерван. Сохранённые материалы неполны. ' + (run.error || ''));
  if (missing.length) issues.push('Отчёты отсутствуют или пропущены — ' + missing.map(title).join(', ') + '.');
  if (positions < reports.length) notes.push('В карточках отдельно показаны явные оценки и действия из текста. Уверенность по ним не вычислялась.');
  if (expected.length && !has(versions.at(-1)?.text)) issues.push('Нет итогового заключения.');
  if (num(q.budgetUSD) && run.estimatedCostUSD > q.budgetUSD)
    issues.push('Оценка расходов ' + fmt(run.estimatedCostUSD) + ' USD выше бюджета ' + fmt(q.budgetUSD) + ' USD. Поиск в X учитывается отдельно.');
  if (list(run.callLog).some(c => c.status !== 'ok' || /резерв/.test(c.detail))) issues.push('Есть вызовы без подтверждённой стоимости или результата. Сверьте списания у провайдера.');
  if (run.bond) checkBond(run,issues,notes);
  for (const feed of list(run.feeds)) {
    const issue = feed.status !== 'ok';
    (issue ? issues : notes).push(feed.source + ' · ' + feed.message);
  }
  if (run.bond && q.mode === 'live') {
    notes.push('Биржевая карточка и заголовки не подтверждают условия выпуска. Первичные документы и санкционные списки не проверялись.');
    if (q.webSearch === false) notes.push('Поиск новостей об облигации выключен.');
  }
  for (const [index,turn] of list(run.questions).entries()) {
    const answers = list(turn.answers);
    if (answers.some(a => a.error || !has(a.text)) || (!answers.length && !has(turn.conductorSummary)))
      issues.push('Вопрос ' + (index + 1) + ' · есть пропуски в ответах.');
  }
  const x = run.xReview;
  if (x?.status === 'unavailable' || x?.status === 'empty') issues.push('Поиск в X · ' + x.message);
  if (x?.attemptedAt && !num(x.costUSD)) issues.push('Стоимость поиска в X неизвестна. Сверьте расходы в xAI.');
  if (q.mode === 'live' && selected.includes('sentiment') && !list(run.research).some(r => r.analyst === 'social' && has(r.excerpt)))
    issues.push('Нет подтверждённых публикаций. Отсутствие выборки не означает нейтрального настроя.');
  const manager = explicit(agents.find(a => a.role === 'research_manager')?.body);
  const trade = explicit(agents.find(a => a.role === 'trader')?.body,true);
  if (manager && trade && manager.code !== trade.code)
    issues.push('Исследовательский менеджер — ' + manager.code + ', трейдер — ' + trade.code + '. У оценки пять градаций, у действия три. Сверьте основания итоговой оценки.');
  for (const a of reports) {
    const labels = fields(a.body);
    const rating = labels.filter(v => !v.action).at(-1), action = labels.filter(v => v.action).at(-1);
    if (rating && action && rating.code !== action.code) issues.push(title(a.role) + ' · в тексте различаются поля оценки и действия.');
  }
  const initial = explicit(versions[0]?.text), last = explicit(versions.at(-1)?.text);
  if (initial && last && initial.code !== last.code) notes.push('После пересмотра оценка изменилась с ' + initial.code + ' на ' + last.code + '.');
  const review = decision(run,versions.at(-1)?.text);
  if (review.note) issues.push(review.note);
  else if (q.mode === 'live' && versions.length && !last) issues.push('В заключении нет однозначно обозначенной итоговой оценки.');
  else if (manager && last && manager.code !== last.code)
    notes.push('Оценка исследования ' + manager.code + ' отличается от итоговой ' + last.code + '. Проверьте основание изменения.');
  if (expected.length) timeline(events,reports,run.bond,issues,notes);
  const stats = expected.length ? 'Отчёты ' + reports.length + '/' + expected.length + ' · Позиции ' + positions + '/' + reports.length + ' · Из текста ' + cited : 'Котировки без ИИ';
  return { stats, issues, notes, events, positions, cited, reports: reports.length, expected: expected.length };
}
