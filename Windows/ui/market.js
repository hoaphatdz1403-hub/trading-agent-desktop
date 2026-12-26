// Public market data. Only the native host performs network requests.
import { publicMarket } from './public.js';
import { host } from './host.js';

const DAY = 86_400_000;
const isoDay = ms => new Date(ms).toISOString().slice(0, 10);
const shiftDay = (day, delta) => isoDay(Date.parse(day) + delta * DAY);
const byDate = (a, b) => a.date.localeCompare(b.date);
const number = value => {
  const n = typeof value === 'string' && value.trim() ? Number(value) : value;
  return Number.isFinite(n) ? n : null;
};
const text = value => typeof value === 'string' ? value.trim() || null : null;

export function todayUTC() { return isoDay(Date.now()); }

function cleanDate(value) {
  const day = text(value)?.slice(0, 10);
  if (!day || !/^\d{4}-\d\d-\d\d$/.test(day) || day.startsWith('0000')) return null;
  const ms = Date.parse(day);
  return Number.isFinite(ms) && isoDay(ms) === day ? day : null;
}

export function marketDay(market, ms = Date.now()) {
  return isoDay(ms + (market === 'moex' || market === 'bonds' ? 3 * 3600000 : 0));
}

function asOf(value, today) {
  const day = value ?? today;
  if (!day || cleanDate(day) !== day || day > today) {
    throw new Error('Проверьте дату анализа. Будущие даты недоступны.');
  }
  return day;
}

function exchangeCalendar(zone) {
  const formatter = new Intl.DateTimeFormat('sv-SE', {
    timeZone: zone, year: 'numeric', month: '2-digit', day: '2-digit'
  });
  return ms => formatter.format(ms);
}

function monthsBefore(day, months) {
  // Clamp the day at month end, including February in leap years.
  const date = new Date(day);
  const n = date.getUTCDate();
  date.setUTCMonth(date.getUTCMonth() - months + 1, 0);
  date.setUTCDate(Math.min(n, date.getUTCDate()));
  return isoDay(date);
}

function trend(points, field) {
  const pairs = points.filter(p => Number.isFinite(p[field]))
    .map(p => ({ x: Date.parse(p.date) / DAY, y: p[field], date: p.date }));
  const n = pairs.length;
  if (n < 8) return null;
  // Center calendar days before fitting. Intercept is relative to the Unix epoch.
  const meanX = pairs.reduce((s, p) => s + p.x, 0) / n;
  const meanY = pairs.reduce((s, p) => s + p.y, 0) / n;
  const variance = pairs.reduce((s, p) => s + (p.x - meanX) ** 2, 0);
  if (!variance) return null;
  const covariance = pairs.reduce((s, p) => s + (p.x - meanX) * (p.y - meanY), 0);
  const slopePerDay = covariance / variance;
  const intercept = meanY - slopePerDay * meanX;
  const total = pairs.reduce((s, p) => s + (p.y - meanY) ** 2, 0);
  const residual = pairs.reduce((s, p) => s + (p.y - (meanY + slopePerDay * (p.x - meanX))) ** 2, 0);
  if (![total, residual, intercept].every(Number.isFinite)) return null;
  return {
    slopePerDay, intercept, rSquared: total ? Math.max(0, 1 - residual / total) : 0,
    sigma: Math.sqrt(residual / (n - 2)), sampleCount: n,
    startDate: pairs[0].date, endDate: pairs[n - 1].date
  };
}

export function chartWindows(history, end) {
  const sessions = new Map();
  for (const p of history) {
    if (!p.date || cleanDate(p.date) !== p.date || p.date > end) continue;
    const point = sessions.get(p.date) ?? { date: p.date, close: null, yield: null };
    if (Number.isFinite(p.close)) point.close = p.close;
    if (Number.isFinite(p.yield)) point.yield = p.yield;
    if (point.close != null || point.yield != null) sessions.set(p.date, point);
  }
  const ordered = Array.from(sessions.values()).sort(byDate);
  return [3, 6, 12].map(months => {
    const start = monthsBefore(end, months);
    const points = ordered.filter(p => p.date >= start);
    return { months, points, priceTrend: trend(points, 'close'), yieldTrend: trend(points, 'yield') };
  });
}

// Same reproducible teaching data as DemoCatalog.swift. No live fallback.
const demoBonds = [
  { secid: 'SU26238RMFS4', shortName: 'ОФЗ 26238', name: 'ОФЗ-ПД 26238 учебный выпуск', isin: 'RU000A1038V6' },
  { secid: 'SU26240RMFS0', shortName: 'ОФЗ 26240', name: 'ОФЗ-ПД 26240 учебный выпуск', isin: 'RU000A103BR0' }
];

function demoSearch(market, query) {
  if (market !== 'bonds') {
    const moex = market === 'moex';
    const secid = moex ? 'SBER' : 'AAPL';
    return query === secid ? [{ secid, shortName: moex ? 'Сбербанк' : 'Apple', name: secid, traded: true }] : [];
  }
  const normalize = s => s.toUpperCase().replace(/OFZ/g, 'ОФЗ').replace(/PD/g, 'ПД').replace(/[\s-]/g, '');
  const term = normalize(query);
  if (term.length < 2) return [];
  return demoBonds.map(hit => ({ ...hit, issuer: 'Минфин России', board: 'TQOB', traded: true }))
    .filter(hit => [hit.secid, hit.shortName, hit.name, hit.isin, hit.issuer].some(s => normalize(s).includes(term)));
}

function demoSnapshot(request, hit, end) {
  const bonds = request.market === 'bonds';
  const second = hit.secid === 'SU26240RMFS0';
  const start = bonds ? (second ? 92.4 : 68.5) : (hit.secid === 'SBER' ? 280 : 180);
  const round = n => Math.round(n * 100) / 100;
  const history = [];
  const until = Date.parse(end);
  for (let ms = until - 366 * DAY; ms <= until; ms += DAY) {
    if ([0, 6].includes(new Date(ms).getUTCDay())) continue;
    const day = (ms - Date.UTC(2001, 0, 1)) / DAY;
    const step = 220 * (1 + Math.sin(day / 220));
    const wave = Math.sin(day / 11) * 0.35;
    const close = round(start + (bonds ? -0.012 : 0.04) * step + wave);
    history.push({ date: isoDay(ms), close, yield: bonds ? round(14.8 + 0.004 * step + wave * 0.05) : null });
  }
  const last = history.at(-1);
  const common = {
    educational: true, priceSource: 'Учебный набор · без вызова ИИ', priceDate: last.date,
    currency: request.market === 'us' ? 'USD' : 'RUB'
  };
  if (!bonds) {
    const stock = {
      ...common, symbol: hit.secid, name: hit.shortName + ' учебный', price: last.close,
      previousClose: history.at(-2).close, dataDelayNote: 'Учебный ряд. Это не биржевая котировка.'
    };
    return { stock, history };
  }
  const maturity = second ? '2036-07-30' : '2041-05-15';
  const couponValue = second ? 34.9 : 35.4;
  const modifiedDuration = second ? 6.2 : 5;
  const remaining = (Date.parse(maturity) - until) / DAY;
  const toCoupon = (remaining - 1) % 182 + 1;
  const bond = {
    ...common, secid: hit.secid, shortName: hit.shortName, issuer: hit.issuer, isin: hit.isin,
    pricePercent: last.close, couponPercent: second ? 7 : 7.1, couponValue, faceValue: 1000, maturity,
    settlementCurrency: 'RUB', accruedDate: last.date, yieldDate: last.date,
    accruedInterest: remaining > 0 ? couponValue * (182 - toCoupon) / 182 : null,
    nextCoupon: remaining > 0 ? shiftDay(end, toCoupon) : null,
    yieldPercent: last.yield, yieldEvent: 'учебная доходность к погашению',
    durationDays: modifiedDuration * (1 + last.yield / 200) * 365, modifiedDuration,
    dataDelayNote: `Учебный ряд. Раунды дебатов: ${request.debateRounds}, раунды риска: ${request.riskRounds}.`
  };
  return { bond, history };
}

function checkCancelled(signal) {
  if (signal?.aborted) throw new Error('Запрос отменён.');
}

async function get(url, signal, accept = 'application/json') {
  checkCancelled(signal);
  const { status, body } = await host('http', { url, method: 'GET', headers: { Accept: accept } });
  checkCancelled(signal);
  if (status !== 200) {
    const message = status === 429 ? 'Источник ограничил частоту запросов.' : 'Источник не вернул данные.';
    throw Object.assign(new Error(`HTTP ${status}. ${message}`), { status });
  }
  return body;
}

async function json(url, signal) {
  const body = await get(url, signal);
  try {
    const result = JSON.parse(body);
    if (result && typeof result === 'object' && !Array.isArray(result)) return result;
  } catch { /* Report a data error without echoing the server response. */ }
  throw new Error('Источник вернул данные неизвестного формата.');
}

function normalize(market, ticker) {
  const code = (text(ticker) ?? '').toUpperCase();
  return market === 'moex' ? code.replace(/\.ME$/, '') : code;
}

function validateMarket(market, mode) {
  if (!['us', 'moex', 'bonds'].includes(market)) throw new Error('Выберите рынок.');
  if (!['demo', 'quotes', 'live'].includes(mode)) throw new Error('Выберите режим анализа.');
}

export async function search(market, ticker, mode, signal, tradeDate) {
  checkCancelled(signal);
  validateMarket(market, mode);
  const code = normalize(market, ticker);
  if (!code) return [];
  if (mode === 'demo') return demoSearch(market, code);
  if (market !== 'us') {
    const today = marketDay(market);
    const end = asOf(tradeDate, today);
    try { return await moexSearch(market, code, signal); }
    catch (error) {
      requireRecoverable(error, signal);
      return reserve.lookup(market, code, issueOf(market, code), end, today, signal);
    }
  }
  try {
    const { meta } = await yahoo(code, { range: '5d' }, signal);
    if (!meta.symbol) return [];
    return [{
      secid: code, shortName: text(meta.shortName) ?? code, name: text(meta.longName) ?? text(meta.shortName) ?? code,
      issuer: text(meta.longName), board: text(meta.fullExchangeName), traded: number(meta.regularMarketPrice) != null
    }];
  } catch (error) {
    if (error.status === 404) return [];
    throw error;
  }
}

export async function checkSources(signal) {
  const sources = [
    ['MOEX ISS', async () => {
      retryISS = 0; // A manual connectivity check always starts with ISS.
      let data;
      try { data = await iss('index.json', { 'iss.only': 'engines' }, signal); }
      catch (error) {
        requireRecoverable(error, signal);
        const today = marketDay('moex');
        const result = await reserve.quote({market:'moex', code:'SBER', board:'TQBR', today, end:today},signal);
        return 'Прямой доступ недоступен. Проверена котировка SBER · ' + result.stock.priceSource;
      }
      if (!rows(data, 'engines').length) throw new Error('Нет справочника рынков.');
      return 'Есть связь. Данные могут задерживаться.';
    }],
    ['Yahoo Finance', async () => {
      if (!(await search('us', 'AAPL', 'quotes', signal)).length) throw new Error('Нет данных AAPL.');
      return 'Есть связь.';
    }]
  ];
  const results = await Promise.all(sources.map(async ([name, probe]) => {
    const start = Date.now();
    try { return `${name} · ${await probe()} (${Date.now() - start} мс)`; }
    catch (error) { checkCancelled(signal); return `${name} · ${error.message}`; }
  }));
  return results.join('\n');
}

// Yahoo Finance chart timestamps belong to the exchange's calendar day.
async function yahoo(code, period, signal) {
  if (!/^[A-Z0-9][A-Z0-9.-]{0,14}$/.test(code)) throw new Error('Укажите тикер США, например AAPL.');
  const query = new URLSearchParams({ ...period, interval: '1d', events: 'div' });
  const { chart } = await json(`https://query1.finance.yahoo.com/v8/finance/chart/${code}?${query}`, signal);
  const result = chart?.result?.[0];
  if (chart?.error || !result?.meta) throw new Error(`Yahoo Finance не вернул котировки ${code}.`);
  if (result.meta.symbol != null && text(result.meta.symbol)?.toUpperCase() !== code) {
    throw new Error(`Yahoo Finance вернул другой тикер вместо ${code}.`);
  }
  return result;
}

async function yahooSnapshot(code, end, current, signal) {
  // period2 is exclusive.
  const seconds = Date.parse(end) / 1000;
  const period = current ? { range: '2y' } : { period1: seconds - 400 * 86400, period2: seconds + 86400 };
  const { timestamp, indicators, meta } = await yahoo(code, period, signal);
  const closes = indicators?.quote?.[0]?.close;
  let exchangeDay;
  try { exchangeDay = exchangeCalendar(meta.exchangeTimezoneName || 'UTC'); }
  catch { exchangeDay = exchangeCalendar('UTC'); }
  const sessions = new Map();
  let latest = '';
  function add(stamp, price, live) {
    if (!Number.isSafeInteger(stamp) || stamp <= 0 || stamp > 253402300799 || !(price > 0) || !Number.isFinite(price)) return;
    const date = exchangeDay(stamp * 1000);
    if (date > end || (live && date < latest)) return;
    if (date > latest) latest = date;
    sessions.set(date, { date, close: price, yield: null });
  }
  if (Array.isArray(timestamp) && Array.isArray(closes)) timestamp.forEach((t, i) => add(t, closes[i], false));
  if (current) add(meta.regularMarketTime, meta.regularMarketPrice, true);
  const history = Array.from(sessions.values()).sort(byDate);
  const last = history.at(-1);
  if (!last) throw new Error(`Нет цены ${code} на дату ${end} или раньше.`);
  const stock = {
    symbol: code, name: text(meta.longName) ?? text(meta.shortName) ?? code, currency: text(meta.currency),
    price: last.close, priceDate: last.date, priceSource: 'Yahoo Finance chart',
    previousClose: history.at(-2)?.close ?? null, educational: false,
    dataDelayNote: 'Котировка Yahoo Finance. Для прошедшей даты берётся закрытие этого дня или ближайшего предыдущего.'
  };
  return { stock, history };
}

// MOEX ISS returns tables with per-response column ordering.
const reserve = publicMarket(get);
let retryISS = 0;
function requireRecoverable(error, signal) {
  checkCancelled(signal);
  if (error?.status !== 0 && !(error?.status >= 500 && error.status <= 599)) throw error;
}

async function iss(path, params, signal) {
  checkCancelled(signal);
  if (performance.now() < retryISS)
    throw Object.assign(new Error('Нет связи с Мосбиржей.'), {status:0});
  const query = new URLSearchParams({ ...params, 'iss.meta': 'off' });
  try { return await json(`https://iss.moex.com/iss/${path}?${query}`, signal); }
  catch (error) {
    requireRecoverable(error, signal);
    retryISS = performance.now() + 20000;
    throw error;
  }
}

function rows(payload, key) {
  const table = payload[key];
  if (!table) return [];
  if (!Array.isArray(table.columns) || !Array.isArray(table.data) ||
      !table.columns.every(c => typeof c === 'string') || !table.data.every(Array.isArray)) {
    throw new Error('Не удалось прочитать таблицу MOEX ISS.');
  }
  const columns = table.columns.map(c => c.toUpperCase());
  return table.data.map(row => Object.fromEntries(columns.map((c, i) => [c, row[i]])));
}

const moexID = /^[A-Z0-9][A-Z0-9_.-]{0,31}$/i;
const currency = value => ['SUR','RUR'].includes(value) ? 'RUB' : text(value);
const marketName = market => market === 'bonds' ? 'bonds' : 'shares';

function issueOf(market, code) {
  return market === 'bonds' ? /^(?:ОФЗ|OFZ)?\s*-?\s*(?:П[ДК]|ИН|PD|PK|IN)?\s*(\d{5})$/.exec(code)?.[1] : null;
}

async function moexSearch(market, code, signal) {
  if (code.length < 2) return [];
  const bonds = market === 'bonds';
  const issue = issueOf(market, code);
  const data = await iss('securities.json', {
    q: issue ?? code, engine: 'stock', market: marketName(market), limit: 50,
    'securities.columns': 'secid,shortname,name,isin,type,group,primary_boardid,emitent_title,is_traded'
  }, signal);
  const hits = new Map();
  for (const row of rows(data, 'securities')) {
    const group = text(row.GROUP)?.toLowerCase();
    if (group && (!group.startsWith('stock_') || !group.includes(bonds ? 'bond' : 'share'))) continue;
    const secid = text(row.SECID);
    if (!secid || !moexID.test(secid) || hits.has(secid)) continue;
    hits.set(secid, {
      secid, shortName: text(row.SHORTNAME) ?? secid, name: text(row.NAME) ?? secid,
      isin: text(row.ISIN), issuer: text(row.EMITENT_TITLE), board: text(row.PRIMARY_BOARDID),
      traded: number(row.IS_TRADED) === 1
    });
  }
  const all = Array.from(hits.values());
  const exact = all.filter(h => h.secid.toUpperCase() === code || h.isin?.toUpperCase() === code || (issue && h.secid.startsWith('SU' + issue)));
  return (exact.length ? exact : all).sort((a, b) => b.traded - a.traded || a.shortName.localeCompare(b.shortName, 'ru'));
}

async function security(secid, market, selectedBoard, signal) {
  if (typeof secid !== 'string' || !moexID.test(secid)) throw new Error('Проверьте код инструмента Мосбиржи.');
  let board = selectedBoard;
  const description = Object.create(null);
  if (!board || market === 'bonds') {
    const data = await iss(`securities/${secid}.json`, { 'iss.only': 'description,boards' }, signal);
    for (const row of rows(data, 'description')) {
      if (text(row.NAME) && row.VALUE != null) description[row.NAME.toUpperCase()] = text(String(row.VALUE));
    }
    if (description.SECID && description.SECID !== secid) throw new Error('ISS вернул паспорт другого инструмента.');
    if (!board) {
      const boards = rows(data, 'boards').filter(r => r.MARKET === market && r.ENGINE === 'stock');
      const primary = boards.find(r => number(r.IS_PRIMARY) === 1);
      board = primary?.BOARDID ?? (boards.length === 1 ? boards[0].BOARDID : null);
    }
  }
  if (!text(board) || !/^[A-Za-z0-9_]{1,16}$/.test(board)) {
    throw new Error(`Основной режим торгов ${secid} не найден. Проверьте рынок и выбранный инструмент.`);
  }
  return { board, description };
}

function validateIdentity(row, secid, board) {
  if ((row.SECID ?? secid) !== secid || (row.BOARDID ?? board) !== board) {
    throw new Error('ISS вернул данные другой бумаги или режима торгов.');
  }
}

async function moexHistory({ path, secid, board, bonds, end, signal }) {
  const from = shiftDay(end, -400);
  const sessions = new Map();
  let start = 0;
  let total = null;
  while (true) {
    const data = await iss('history/' + path, { from, till: end, start }, signal);
    const page = rows(data, 'history');
    const cursor = rows(data, 'history.cursor')[0];
    const reported = number(cursor?.TOTAL);
    if (reported != null && (!Number.isInteger(reported) || reported < start || (total != null && reported < total))) {
      throw new Error(`ISS вернул неполную историю ${secid}.`);
    }
    total = reported ?? total;
    // Never present a repeated or truncated page as the most recent session.
    if ((number(cursor?.INDEX) ?? start) !== start || (!page.length && total > start)) {
      throw new Error(`ISS вернул неполную историю ${secid}.`);
    }
    for (const row of page) {
      validateIdentity(row, secid, board);
      const date = cleanDate(row.TRADEDATE);
      if (!date || date < from || date > end) continue;
      // Only CLOSE pairs with YIELDCLOSE for bonds.
      const field = !bonds && number(row.LEGALCLOSEPRICE) > 0 ? 'LEGALCLOSEPRICE' : 'CLOSE';
      const close = number(row[field]);
      if (!(close > 0)) continue;
      sessions.set(date, { date, close, yield: bonds ? number(row.YIELDCLOSE) : null, field, row });
    }
    start += page.length;
    if (total != null ? start >= total : page.length < 100) break;
    if (start >= 2000) throw new Error(`ISS не завершил выдачу истории ${secid}.`);
  }
  return Array.from(sessions.values()).sort(byDate);
}

function tradeTime(value) {
  const raw = text(value);
  const time = raw?.length >= 19 ? raw.slice(11, 19) : raw;
  return /^(?:[01]\d|2[0-3]):[0-5]\d:[0-5]\d$/.test(time) ? time : null;
}

async function currentPrices({ path, secid, board, end, signal }, since) {
  const data = await iss(path, { 'iss.only': 'securities,marketdata,marketdata_yields,dataversion' }, signal);
  const [terms, market, yields, version] = ['securities', 'marketdata', 'marketdata_yields', 'dataversion']
    .map(key => rows(data, key)[0] ?? {});
  for (const row of [terms, market, yields]) validateIdentity(row, secid, board);
  // SYSTIME and UPDATETIME do not date LAST. Weekend trading may have a future session date.
  const tradeDay = cleanDate(market.LASTTRADEDATE) ?? cleanDate(market.TRADEDATE) ??
    cleanDate(version.TRADE_DATE) ?? cleanDate(version.TRADE_SESSION_DATE);
  function quote(price, date, time) {
    if (!(price > 0) || !date || date < (since ?? '') || date > end) return null;
    return { price, date, time };
  }
  const trade = number(market.NUMTRADES) === 0 ? null : quote(number(market.LAST), tradeDay, tradeTime(market.TIME));
  const calculation = quote(number(yields.PRICE), cleanDate(yields.TRADEMOMENT), tradeTime(yields.TRADEMOMENT));
  return { terms, market, yields, trade, calculation };
}

function yieldLabel(yields) {
  const date = cleanDate(yields.YIELDDATE);
  const label = yields.YIELDDATETYPE === 'MATDATE' ? 'к погашению' : yields.YIELDDATETYPE === 'OFFERDATE' ? 'к оферте' : 'ISS';
  return 'Эффективная доходность ' + label + (date ? ` (${date})` : '');
}

function yieldNote(yields, quote) {
  const when = quote.date + (quote.time ? ` ${quote.time} МСК` : '');
  const parts = [`Отдельный расчёт ISS (marketdata_yields) за ${when}`, `цена ${quote.price}% номинала`];
  for (const [label, field, unit] of [
    [yieldLabel(yields), 'EFFECTIVEYIELD', '%'], ['Дюрация', 'DURATION', ' дн.'],
    ['G-спред', 'GSPREADBP', ' б.п.'], ['Z-спред', 'ZSPREADBP', ' б.п.']
  ]) {
    const value = number(yields[field]);
    if (value != null) parts.push(`${label} ${value}${unit}`);
  }
  return parts.join(' · ');
}

function stockFacts(common, description, last, history, live) {
  const { terms = {}, trade } = live ?? {};
  let previousClose = history.at(-2)?.close ?? null;
  if (trade) {
    const date = cleanDate(terms.PREVDATE);
    const price = number(terms.PREVLEGALCLOSEPRICE);
    if (date && date < trade.date && date >= (history.at(-2)?.date ?? '') && price > 0) previousClose = price;
  }
  return {
    ...common, name: text(terms.SHORTNAME) ?? text(last?.row.SHORTNAME) ?? description.SHORTNAME ?? common.symbol,
    currency: currency(terms.CURRENCYID) ?? currency(last?.row.CURRENCYID) ?? (common.board === 'TQBR' ? 'RUB' : null),
    price: history.at(-1).close, previousClose,
    dataDelayNote: trade ? 'Последняя сделка Мосбиржи. Данные могут поступать с задержкой.' :
      'Итоги торгов Мосбиржи за последний доступный день.'
  };
}

function bondFacts(common, description, last, live, issuer) {
  // Mutable terms of past issues must come from the historical row, never today's directory.
  const row = last?.row ?? {};
  const flag = value => number(value) === 1 ? true : number(value) === 0 ? false : null;
  const bond = {
    ...common, shortName: description.SHORTNAME ?? text(row.SHORTNAME),
    issuer: description.EMITENT_TITLE ?? description.EMITENT ?? issuer,
    pricePercent: last?.close, accruedInterest: number(row.ACCINT), couponPercent: number(row.COUPONPERCENT),
    couponValue: number(row.COUPONVALUE), maturity: cleanDate(row.MATDATE), offerDate: cleanDate(row.OFFERDATE),
    yieldPercent: last?.yield, yieldEvent: last?.yield != null ? 'Доходность последней сделки дня' : null,
    durationDays: number(row.DURATION), faceValue: number(row.FACEVALUE),
    currency: currency(row.FACEUNIT) ?? currency(description.FACEUNIT),
    settlementCurrency: currency(row.CURRENCYID) ?? currency(row.FACEUNIT),
    accruedDate: last?.date, yieldDate: last?.yield != null ? last.date : null,
    hasDefault: flag(row.HASDEFAULT), hasTechnicalDefault: flag(row.HASTECHNICALDEFAULT),
    dataDelayNote: 'Итоги торгов на выбранную дату или ближайший предыдущий торговый день.'
  };
  if (!live) return bond;
  const { terms, market, yields, trade, calculation } = live;
  bond.hasDefault = flag(description.HASDEFAULT) ?? bond.hasDefault;
  bond.hasTechnicalDefault = flag(description.HASTECHNICALDEFAULT) ?? bond.hasTechnicalDefault;
  bond.bondType = text(description.BOND_TYPE);
  bond.couponDetails = text(description.COUPON_DETAILS);
  bond.floatingCoupon = /плавающ|floating/i.test([bond.bondType,bond.couponDetails].join(' '));
  bond.shortName = text(terms.SHORTNAME) ?? bond.shortName;
  bond.nextCoupon = cleanDate(terms.NEXTCOUPON) ?? cleanDate(description.COUPONDATE) ?? cleanDate(description.NEXTCOUPON);
  bond.couponValue = number(terms.COUPONVALUE) ?? number(description.COUPONVALUE) ?? bond.couponValue;
  bond.couponPercent = number(terms.COUPONPERCENT) ?? number(description.COUPONPERCENT) ?? bond.couponPercent;
  bond.maturity = cleanDate(terms.MATDATE) ?? cleanDate(description.MATDATE) ?? bond.maturity;
  bond.offerDate = cleanDate(terms.OFFERDATE) ?? cleanDate(description.OFFERDATE);
  const quote = trade ?? calculation;
  if (!quote) {
    bond.dataDelayNote = 'Свежей сделки нет. Цена взята из итогов торгов, условия выпуска — из текущего справочника.';
  } else {
    // The two feeds update independently. Even the same price may recur at a different time.
    const paired = !trade || (trade.time != null && trade.time === calculation?.time &&
      trade.date === calculation.date && trade.price === calculation.price);
    const effective = paired ? number(yields.EFFECTIVEYIELD) : null;
    bond.pricePercent = quote.price;
    bond.faceValue = number(terms.FACEVALUE) ?? number(description.FACEVALUE);
    bond.currency = currency(terms.FACEUNIT) ?? currency(description.FACEUNIT);
    bond.settlementCurrency = currency(terms.CURRENCYID) ?? currency(terms.FACEUNIT);
    bond.accruedDate = marketDay('bonds');
    bond.accruedInterest = number(terms.ACCRUEDINT);
    bond.yieldPercent = effective ?? (trade ? number(market.YIELD) : null);
    bond.yieldDate = bond.yieldPercent != null ? quote.date : null;
    bond.yieldEvent = effective != null ? yieldLabel(yields) : bond.yieldPercent != null ? 'Доходность последней сделки' : null;
    bond.durationDays = (paired ? number(yields.DURATION) : null) ?? (trade ? number(market.DURATION) : null);
    bond.dataDelayNote = 'Данные MOEX ISS могут поступать с задержкой.';
    if (paired) {
      bond.gSpread = number(yields.GSPREADBP);
      bond.zSpread = number(yields.ZSPREADBP);
    } else if (calculation) bond.dataDelayNote += '\n' + yieldNote(yields, calculation);
  }
  const period = number(terms.COUPONPERIOD);
  const payments = number(description.COUPONFREQUENCY) ?? (period > 0 ? Math.round(365 / period) : null);
  if (payments > 0 && bond.durationDays != null && bond.durationDays >= 0 && bond.yieldPercent != null) {
    const divisor = 1 + bond.yieldPercent / 100 / payments;
    const duration = bond.durationDays / 365 / divisor;
    if (divisor > 0 && Number.isFinite(duration)) bond.modifiedDuration = duration;
  }
  return bond;
}

async function moexSnapshot(request, hit, end, current, signal) {
  const market = marketName(request.market);
  const bonds = market === 'bonds';
  const secid = hit.secid;
  const { board, description } = await security(secid, market, hit.board, signal);
  const path = `engines/stock/markets/${market}/boards/${board}/securities/${secid}.json`;
  const context = { path, secid, board, bonds, end, signal };
  const sessions = await moexHistory(context);
  const last = sessions.at(-1);
  const live = current ? await currentPrices(context, last?.date) : null;
  const isins = [hit.isin, description.ISIN, live?.terms.ISIN].map(text).filter(Boolean);
  if (new Set(isins).size > 1) throw new Error(`ISIN в котировке ${secid} не совпадает с выбранной бумагой.`);
  const quote = live?.trade ?? (bonds ? live?.calculation : null);
  if (!last && !quote) throw new Error(`ISS не вернул цену ${secid} на ${end} или раньше в режиме ${board}.`);
  const history = sessions.map(({ date, close, yield: y }) => ({ date, close, yield: y }));
  const field = quote ? (live.trade ? 'marketdata.LAST' : 'marketdata_yields.PRICE') : 'history.' + last.field;
  const common = {
    ...(bonds ? { secid } : { symbol: secid }), board, isin: isins[0] ?? null, educational: false, tradeTime: quote?.time ?? null,
    priceDate: quote?.date ?? last.date, priceSource: `MOEX ISS · ${board} · ${field}`
  };
  const bond = bonds ? bondFacts(common, description, last, live, hit.issuer) : null;
  if (bond && bond.faceValue > 0 && Number.isFinite(bond.pricePercent)) {
    bond.cleanPrice = bond.faceValue * bond.pricePercent / 100;
    if (bond.priceDate === end && bond.accruedDate === end && bond.currency && bond.currency === bond.settlementCurrency && Number.isFinite(bond.accruedInterest))
      bond.dirtyPrice = bond.cleanPrice + bond.accruedInterest;
  }
  if (quote) {
    if (last?.date === quote.date) history.pop();
    history.push({ date: quote.date, close: quote.price, yield: bond?.yieldPercent ?? null });
  }
  const stock = bonds ? null : stockFacts(common, description, last, history, live);
  return { stock, bond, history };
}

// Public feeds receive only normalized identifiers, validated issuer names and dates.
function researchSubject(request, facts, end) {
  const market = request.market;
  const code = (facts.secid ?? facts.symbol).toUpperCase();
  if (!moexID.test(code) || (request.selectedSecid && request.selectedSecid.toUpperCase() !== code)) return null;
  const issue = market === 'bonds' ? /^SU(\d{5})RMFS\d$/.exec(code)?.[1] : null;
  const raw = facts.shortName ?? facts.name ?? '';
  const validName = /^[А-Яа-яЁёA-Za-z0-9][А-Яа-яЁёA-Za-z0-9 ._-]{2,47}$/.test(raw);
  const name = issue ? 'ОФЗ ' + issue : validName ? raw : code;
  const from = shiftDay(end, market === 'bonds' ? -90 : -30);
  return { code, name, issue, market, from, end };
}

function feedURL({ market, code, issue, name, from, end }, news) {
  const us = market === 'us';
  if (!news) return us ? `https://api.stocktwits.com/api/2/streams/symbol/${code}.json` :
    `https://smart-lab.ru/rss/tag/${encodeURIComponent(name)}/`;
  const terms = issue ? `intitle:${issue} ОФЗ` : us ? `intitle:${code} stock` :
    `"${name}" OR "${code}" ${market === 'bonds' ? 'облигации' : 'акции'}`;
  const params = new URLSearchParams({
    q: `${terms} after:${from} before:${shiftDay(end, 1)}`,
    hl: us ? 'en-US' : 'ru', gl: us ? 'US' : 'RU', ceid: us ? 'US:en' : 'RU:ru'
  });
  return 'https://news.google.com/rss/search?' + params;
}

function parseRSS(body) {
  if (/<!DOCTYPE/i.test(body)) throw new Error('Недопустимая разметка RSS.');
  const doc = new DOMParser().parseFromString(body, 'application/xml');
  if (doc.querySelector('parsererror')) throw new Error('Не удалось разобрать RSS.');
  return Array.from(doc.querySelectorAll('item'), item => {
    const field = key => item.querySelector(key)?.textContent.trim() ?? '';
    return { title: field('title'), link: field('link'), date: field('pubDate'),
      source: field('source'), body: field('description') };
  });
}

const escapeTerm = s => s.replace(/\./g, '\\.');

function stocktwits(body, code) {
  const root = JSON.parse(body);
  if (root?.symbol?.symbol !== code || !Array.isArray(root.messages)) throw new Error('Формат Stocktwits не распознан.');
  const tag = new RegExp('\\$' + escapeTerm(code) + '(?![A-Z0-9_.-])', 'i');
  const posts = [];
  for (const m of root.messages.slice(0, 60)) {
    const slug = m?.user?.username;
    if (typeof m?.body !== 'string' || !tag.test(m.body) || !Array.isArray(m.symbols) ||
        m.symbols.length !== 1 || m.symbols[0]?.symbol !== code || !Number.isSafeInteger(m.id) || m.id <= 0 ||
        typeof slug !== 'string' || !/^[A-Za-z0-9_]{1,50}$/.test(slug)) continue;
    const sentiment = m.entities?.sentiment?.basic;
    const label = sentiment === 'Bullish' ? 'метка автора «ожидание роста»' :
      sentiment === 'Bearish' ? 'метка автора «ожидание снижения»' : 'обсуждение акции';
    posts.push({ title: code + ' · ' + label, link: `https://stocktwits.com/${slug}/message/${m.id}`,
      date: m.created_at, body: m.body });
  }
  return posts;
}

function relevant({ market, code, name, issue }, value) {
  const term = s => new RegExp('(?<![\\p{L}\\p{N}])' + escapeTerm(s) + '(?![\\p{L}\\p{N}])', 'iu').test(value);
  if (issue) return term(code) || (term(issue) && /(?:^|[^\p{L}])(?:ОФЗ|ГКО|гособлигац|облигац|выпуск)/iu.test(value));
  if (market === 'bonds') return term(code) || term(name);
  if (market === 'us') {
    const marked = new RegExp('(?:\\(|\\$|NYSE:\\s*|NASDAQ:\\s*)' + escapeTerm(code) + '(?![A-Z0-9])', 'i');
    if (code.length <= 3 && !marked.test(value) && (code === name || !term(name))) return false;
    return term(code) && /\b(stock|invest|share|market|earnings|price|nasdaq|analyst|dividend|equity|rally|trade|trading|revenue|rating|buy|sell|bull|bear|profit|options?)/i.test(value);
  }
  const issuer = term(code) || term(name) || (code === 'SBER' && /(?<!\p{L})Сбер(?:а|у|ом|е|банк[а-я]*)?(?!\p{L})/iu.test(value));
  return issuer && /акци[яиойюе]|дивиденд|котиров|прибыл|отч[её]т|доходност|капитализац|портфел|бирж|рсбу|мсфо|покупа|прода[жю]|инвест|эмитент/i.test(value);
}

function clean(value, limit) {
  return value.slice(0, 4096).replace(/&amp;/g, '&').replace(/&nbsp;/g, ' ').replace(/&quot;/g, '"')
    .replace(/&#39;/g, "'").replace(/&lt;/g, '<').replace(/&gt;/g, '>')
    .replace(/<[^>]*>|https?:\/\/\S+|@\w+|[\p{Cc}\p{Cf}]+/gu, ' ').replace(/\s+/g, ' ').trim().slice(0, limit);
}

function selectResearch(subject, entries, analyst) {
  const news = analyst === 'news';
  const us = subject.market === 'us';
  const tradingDay = exchangeCalendar(us ? 'America/New_York' : 'Europe/Moscow');
  const results = [];
  const now = Date.now();
  for (const entry of entries) {
    if (typeof entry.date !== 'string' || !/(?:GMT|UTC|Z|[+-]\d{2}:?\d{2})$/i.test(entry.date)) continue;
    const published = Date.parse(entry.date);
    if (!Number.isFinite(published) || published > now) continue;
    const date = tradingDay(published);
    if (date < subject.from || date > subject.end) continue;
    let url = entry.link;
    if (news) {
      if (!/^https:\/\/news\.google\.com\/rss\/articles\/[A-Za-z0-9_-]+(?:\?oc=\d+)?$/.test(url)) continue;
    } else if (!us) {
      if (!/^(?:https:\/\/smart-lab\.ru)?\/blog\/\d+\.php$/.test(url)) continue;
      if (url.startsWith('/')) url = 'https://smart-lab.ru' + url;
    }
    const publisher = news ? clean(entry.source, 80) : us ? 'Stocktwits' : 'Smart-Lab · блоги';
    let title = clean(entry.title, 200);
    if (news && title.endsWith(' - ' + publisher)) title = title.slice(0, -publisher.length - 3).trim();
    if (!title || !publisher) continue;
    const excerpt = news ? 'Google News RSS. Доступен только заголовок.' : clean(entry.body, 360);
    if (news) {
      const year = /за (20\d{2}) год/i.exec(title)?.[1];
      if ((year && Number(year) < Number(date.slice(0, 4)) - 1) || /smart[ -]?lab|stocktwits|reddit/i.test(publisher) ||
          /форум|график цены|как купить|how to buy|stock quote|quote & news/i.test(title) || !relevant(subject, title)) continue;
    } else if (us ? excerpt.length <= subject.code.length + 5 : !relevant(subject, title + ' ' + excerpt.slice(0, 180))) continue;
    results.push({ published, item: { analyst, title, url, date, publisher, excerpt } });
  }
  const links = new Set(), texts = new Set(), selected = [];
  for (const { item } of results.sort((a, b) => b.published - a.published)) {
    const key = (!news && us ? item.excerpt : item.title).toLowerCase();
    if (links.has(item.url) || texts.has(key)) continue;
    links.add(item.url);
    texts.add(key);
    selected.push(item);
    if (selected.length === 6) break;
  }
  return selected;
}

function redditPosts(subject, body) {
  const rows = JSON.parse(body)?.data?.children;
  if (!Array.isArray(rows)) throw new Error('Формат Reddit не распознан.');
  const tradingDay = exchangeCalendar('Europe/Moscow');
  const results = [], seen = new Set();
  for (const row of rows.slice(0,50)) {
    const p = row?.data;
    if (row?.kind !== 't3' || !Number.isSafeInteger(p?.created_utc) || p.created_utc < 1 || p.created_utc > Date.now() / 1000) continue;
    const date = tradingDay(p.created_utc * 1000);
    if (date < subject.from || date > subject.end || seen.has(p.id) || !/^[a-z0-9]{1,16}$/i.test(p.id)) continue;
    const match = /^\/r\/(\w+)\/comments\/([A-Za-z0-9]+)\/[A-Za-z0-9_-]*\/?$/.exec(p.permalink);
    if (!match || match[2] !== p.id) continue;
    if (typeof p.title !== 'string') continue;
    const title = clean(p.title, 200), excerpt = clean(typeof p.selftext === 'string' ? p.selftext : '', 360);
    if (!title || /^\[(removed|deleted)\]$/i.test(excerpt) || !relevant(subject, title + ' ' + excerpt)) continue;
    results.push({ analyst:'social', title, excerpt:excerpt || title, date,
      publisher:'Reddit · r/' + match[1], url:'https://www.reddit.com' + p.permalink });
    seen.add(p.id);
    if (results.length === 6) break;
  }
  return results;
}

async function researchItems(request, facts, end, signal, result) {
  if (request.mode !== 'live' || facts.educational) return;
  const subject = researchSubject(request, facts, end);
  if (!subject) return;
  const sources = [];
  if (request.analysts?.includes('news') && (request.market !== 'bonds' || request.webSearch)) {
    sources.push(['Google News','news',feedURL(subject,true),parseRSS]);
  }
  if (request.analysts?.includes('social')) {
    if (request.market === 'us') sources.push(['Stocktwits','social',feedURL(subject,false),body => stocktwits(body,subject.code)]);
    else sources.push(['Smart-Lab','social',feedURL(subject,false),parseRSS]);
    if (request.market === 'bonds') {
      const params = new URLSearchParams({ q:subject.code + ' OR "' + subject.name + '"', sort:'new', limit:50, raw_json:1 });
      sources.push(['Reddit','social','https://www.reddit.com/search.json?' + params]);
    }
  }
  await Promise.all(sources.map(async ([source,analyst,url,parse], index) => {
    const feed = result.feeds[index] = { source, analyst, status:'pending', message:'Запрос не завершён.' };
    try {
      const accept = parse === parseRSS ? 'application/rss+xml, application/xml, text/xml' : 'application/json';
      const body = await get(url, signal, accept);
      if (!body || new TextEncoder().encode(body).length > 2_000_000) throw new Error('Неверный размер ответа.');
      const items = parse ? selectResearch(subject,parse(body),analyst) : redditPosts(subject,body);
      feed.status = items.length ? 'ok' : 'empty';
      feed.message = items.length ? 'Подходящих публикаций · ' + items.length : 'Подходящих публикаций за период нет.';
      result.research.push(...items);
    } catch (error) {
      // A failed optional feed must not discard quotes or a successful feed.
      checkCancelled(signal);
      feed.status = 'failed';
      feed.message = 'Источник недоступен или не вернул данные' + (error.status ? ' · HTTP ' + error.status : '') + '.';
    }
  }));
  result.research.sort((a,b) => a.analyst.localeCompare(b.analyst) || b.date.localeCompare(a.date));
}

export async function snapshot(request, signal, onQuotes) {
  checkCancelled(signal);
  const { market, mode, selectedSecid, selectedBoard, selectedISIN, selectedIssuer } = request;
  validateMarket(market, mode);
  const code = normalize(market, request.ticker);
  if (!code) throw new Error('Введите тикер или код инструмента.');
  const today = marketDay(market);
  const end = asOf(request.tradeDate, today);
  const current = end === today;
  let result;
  if (mode !== 'demo' && market === 'us') {
    if (selectedSecid && selectedSecid.toUpperCase() !== code) throw new Error('Проверьте выбранный тикер.');
    result = await yahooSnapshot(code, end, current, signal);
  } else {
    let hit;
    if (mode === 'demo' || !selectedSecid) {
      const hits = await search(market, code, mode, signal, end);
      if (!hits.length) throw new Error(mode === 'demo' ? 'В учебном наборе такого инструмента нет.' : 'Инструмент не найден.');
      hit = selectedSecid ? hits.find(h => h.secid === selectedSecid) : hits.length === 1 ? hits[0] : null;
      if (!hit) throw new Error('Выберите инструмент из результатов поиска.');
      if (mode !== 'demo') {
        hit.board = selectedBoard ?? hit.board;
        hit.issuer ??= selectedIssuer;
        if (selectedISIN && hit.isin && hit.isin !== selectedISIN) throw new Error('Проверьте ISIN выбранной бумаги.');
        hit.isin ??= selectedISIN;
      }
    } else {
      hit = { secid: selectedSecid, board: selectedBoard, isin: selectedISIN, issuer: selectedIssuer };
    }
    if (mode === 'demo') result = demoSnapshot(request, hit, end);
    else {
      try { result = await moexSnapshot(request, hit, end, current, signal); }
      catch (error) {
        requireRecoverable(error, signal);
        result = await reserve.quote({code:hit.secid, market, board:hit.board, isin:hit.isin, today, end}, signal);
      }
    }
  }
  checkCancelled(signal);
  const { stock = null, bond = null, history } = result;
  const charts = chartWindows(history, end);
  const snapshot = { stock, bond, charts, research: [], feeds: [] };
  onQuotes?.(snapshot);
  await researchItems(request, bond ?? stock, end, signal, snapshot);
  checkCancelled(signal);
  return snapshot;
}
