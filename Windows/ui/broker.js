// Parse only the route's instrument in the inert JSON state. A page can also
// contain prices for unrelated securities, recommendations and advertisements.
const stateTag = '<script id="__TRAMVAI_STATE__" type="application/json">';
const identifier = /^(?!SK-|XAI-|OC_SK_|GHP_)[A-Z0-9][A-Z0-9_.-]{0,23}$/;
const isinPattern = /^[A-Z]{2}[A-Z0-9]{9}[0-9]$/;
const uuid = /^[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}$/i;
const positive = value => Number.isFinite(value) && value > 0;
const label = value => typeof value === 'string' ? value.trim() || null : null;

function readStores(html) {
  const start = html.indexOf(stateTag);
  const content = start + stateTag.length;
  const end = html.indexOf('</script>', content);
  if (start < 0 || end < 0 || html.indexOf(stateTag, content) !== -1) return null;
  try { return JSON.parse(html.slice(content, end))?.stores; }
  catch { return null; }
}

// Preserve the calendar date in the supplied offset, including Moscow midnight.
function calendarDay(value) {
  if (typeof value !== 'string' || value.startsWith('0000') ||
      !/^\d{4}-\d{2}-\d{2}(?:T(?:[01]\d|2[0-3]):[0-5]\d:[0-5]\d(?:\.\d+)?(?:Z|[+-]\d{2}:\d{2}))?$/.test(value)) return null;
  const day = value.slice(0, 10);
  return Number.isFinite(Date.parse(value)) && new Date(day).toISOString().slice(0, 10) === day ? day : null;
}

// The card has no verified last trade timestamp. Accept a date only when the
// final observation matches the quote and the monthly series is consistent.
function observations(rows, price, today) {
  const invalid = 'Т-Инвестиции не подтвердили свежую дату котировки.';
  if (!Array.isArray(rows) || rows.at(-1)?.amount !== price) throw new Error(invalid);
  let previous = '';
  const points = [];
  const now = Date.now();
  for (const row of rows) {
    const date = calendarDay(row?.time);
    if (!date || row.time.length === 10 || date > today || date.slice(0, 7) <= previous ||
        !Number.isSafeInteger(row.unixtime) || Date.parse(row.time) !== row.unixtime * 1000 ||
        row.unixtime * 1000 > now || !positive(row.amount) || (row.currency != null && row.currency !== 'RUB')) {
      throw new Error(invalid);
    }
    previous = date.slice(0, 7);
    points.push({ date, close: row.amount, yield: null });
  }
  if (Date.parse(today) - Date.parse(points.at(-1).date) > 7 * 86400000) throw new Error(invalid);
  return points;
}

function verifiedBond(card, common, hit, cash, points) {
  const percent = card.pricesRelative?.last;
  const clean = card.pricesNoNkd?.last;
  const face = card.faceValue;
  const coupon = card.couponOriginal;
  if (!positive(percent?.value) || percent.currency != null || !positive(face) ||
      card.faceValueOriginalCurrency !== 'RUB' || clean?.currency !== 'RUB' || clean.value !== cash ||
      Math.abs(face * percent.value / 100 - cash) > 0.0050001 ||
      (coupon != null && (coupon.currency !== 'RUB' || !Number.isFinite(coupon.value) || coupon.value !== card.couponValue)) ||
      [card.nkd, card.couponValue, card.couponPercent].some(n => n != null && (!Number.isFinite(n) || n < 0))) {
    throw new Error('Не удалось сверить процент номинала и рублёвые параметры облигации.');
  }
  const maturity = card.perpetual === true ? null : calendarDay(card.matDate);
  const next = calendarDay(card.endDate);
  const ytm = maturity && Number.isFinite(card.yieldToMaturity) ? card.yieldToMaturity : null;
  const bond = {
    ...common, secid: hit.secid, shortName: hit.shortName, issuer: hit.issuer,
    priceSource: common.priceSource + ' · pricesRelative.last', pricePercent: percent.value,
    cleanPrice: cash, faceValue: face, settlementCurrency: 'RUB', accruedInterest: card.nkd ?? null,
    couponPercent: card.couponPercent ?? null, couponValue: card.couponValue ?? null,
    nextCoupon: next && next >= common.priceDate && (!maturity || next <= maturity) ? next : null,
    maturity, offerDate: calendarDay(card.offerDate), yieldPercent: ytm,
    yieldEvent: ytm == null ? null : 'Доходность к погашению по данным Т-Инвестиций'
  };
  // Amounts are clean RUB. Translating the series to percentages is safe only
  // for unchanged principal. The last quoted percentage can have extra digits.
  let history = [];
  if (card.serial === false && card.indexedNominalFlag === false &&
      (card.isSubstitutionBond == null || card.isSubstitutionBond === false) && card.faceValueOriginal === face) {
    history = points.map(p => ({ ...p, close: p.close / face * 100 }));
    if (history.every(p => positive(p.close))) history.at(-1).close = percent.value;
    else history = [];
  }
  return { hit, stock: null, bond, history };
}

export function parseBroker(html, { code, market, board, isin, end, today }) {
  if (!today || today !== end || calendarDay(today) !== today) {
    throw new Error('Карточка Т-Инвестиций доступна только для текущей даты.');
  }
  if (typeof html !== 'string' || typeof code !== 'string' || !identifier.test(code) ||
      !['bonds', 'moex'].includes(market)) throw new Error('Проверьте код российской бумаги.');
  const stores = readStores(html);
  const route = stores?.router?.currentRoute;
  const card = stores?.investSecurity?.[code];
  const symbol = card?.symbol;
  const ids = symbol?.securityUids;
  const isBond = market === 'bonds';
  const path = '/invest/' + (isBond ? 'bonds' : 'stocks') + '/' + code + '/';
  const known = isBond ? issues.find(([secid]) => secid === code) : null;
  const allowed = isBond ? ['TQOB', 'TQCB'] : ['TQBR'];
  if (!symbol || route?.actualPath !== path || route.params?.ticker !== code || symbol.ticker !== code ||
      symbol.symbolType !== (isBond ? 'Bond' : 'Stock') || !label(symbol.showName) || !label(card.instrumentStatus) ||
      typeof symbol.isin !== 'string' || !isinPattern.test(symbol.isin) || (isin != null && isin !== symbol.isin) ||
      (isBond && code.startsWith('RU') && symbol.isin !== code) ||
      (known && (symbol.isin !== known[1] || symbol.classCode !== 'TQOB')) ||
      (ids != null && (typeof ids.instrumentUid !== 'string' || !uuid.test(ids.instrumentUid) || ids.instrumentUid !== ids.priceInstrumentUid)) ||
      !allowed.includes(symbol.classCode) || symbol.bcsClassCode !== symbol.classCode ||
      (board != null && board !== symbol.classCode) || symbol.isOTC !== false || symbol.noTrade !== false ||
      symbol.exchangeShowName !== 'Московская биржа' || typeof symbol.exchange !== 'string' ||
      !/^moex(?:_|$)/.test(symbol.exchange) || /otc/i.test(symbol.exchange)) {
    throw new Error('Т-Инвестиции не подтвердили код, ISIN, тип бумаги или режим торгов Мосбиржи.');
  }
  const last = card.prices?.last;
  if (symbol.currency !== 'RUB' || last?.currency !== 'RUB' || !positive(last.value)) {
    throw new Error('В карточке Т-Инвестиций не подтверждена цена в рублях.');
  }
  const points = observations(card.historicalPrices, last.value, today);
  const name = label(symbol.showName);
  const hit = { secid: code, shortName: name, name, isin: symbol.isin,
    issuer: label(symbol.issuer?.name), board: symbol.classCode, traded: true };
  const common = {
    board: hit.board, isin: hit.isin, currency: 'RUB', tradeTime: null, educational: false,
    priceDate: points.at(-1).date, priceSource: 'Т-Инвестиции · публичная карточка · ' + hit.board
  };
  const result = isBond ? verifiedBond(card, common, hit, last.value, points) : {
    hit, bond: null, history: points, stock: { ...common, symbol: code, name, price: last.value,
      priceSource: common.priceSource + ' · prices.last', previousClose: null }
  };
  let note = 'Нет связи с MOEX ISS. Цена брокера может отличаться от биржевой.';
  if (card.instrumentStatus === 'DealerTrading') note += ' Дилерская котировка (DealerTrading).';
  note += ' Указана дата последней совпавшей точки графика. Точное время сделки неизвестно.';
  note += result.history.length ? ' График по месячным точкам.' : ' История недоступна.';
  (result.bond ?? result.stock).dataDelayNote = note + '\nhttps://www.tbank.ru' + path;
  return result;
}

// Identifiers only. Source https://smart-lab.ru/q/ofz/ (26 December 2026).
const issues = `SU26207RMFS9 RU000A0JS3W6
SU26212RMFS9 RU000A0JTK38
SU26218RMFS6 RU000A0JVW48
SU26221RMFS0 RU000A0JXFM1
SU26224RMFS4 RU000A0ZYUA9
SU26225RMFS1 RU000A0ZYUB7
SU26228RMFS5 RU000A100A82
SU26230RMFS1 RU000A100EF5
SU26231RMFS9 RU000A100MY9
SU26232RMFS7 RU000A1014N4
SU26233RMFS5 RU000A101F94
SU26235RMFS0 RU000A1028E3
SU26236RMFS8 RU000A102BT8
SU26237RMFS6 RU000A1038Z7
SU26238RMFS4 RU000A1038V6
SU26239RMFS2 RU000A103901
SU26240RMFS0 RU000A103BR0
SU26241RMFS8 RU000A105FZ9
SU26242RMFS6 RU000A105RV3
SU26243RMFS4 RU000A106E90
SU26244RMFS2 RU000A1074G2
SU26245RMFS9 RU000A108EG6
SU26246RMFS7 RU000A108EE1
SU26247RMFS5 RU000A108EF8
SU26248RMFS3 RU000A108EH4
SU26249RMFS1 RU000A10BVC8
SU26250RMFS9 RU000A10BVH7
SU26251RMFS7 RU000A10CKT3
SU26252RMFS5 RU000A10D4Y2
SU26253RMFS3 RU000A10D517
SU26254RMFS1 RU000A10D533
SU29007RMFS0 RU000A0JV4M0
SU29008RMFS8 RU000A0JV4P3
SU29009RMFS6 RU000A0JV4N8
SU29010RMFS4 RU000A0JV4Q1
SU29013RMFS8 RU000A101KT1
SU29015RMFS3 RU000A1025A7
SU29017RMFS9 RU000A1028D5
SU29018RMFS7 RU000A102A31
SU29019RMFS5 RU000A102A49
SU29020RMFS3 RU000A102BV4
SU29021RMFS1 RU000A105B11
SU29022RMFS9 RU000A105G16
SU29023RMFS7 RU000A105L19
SU29024RMFS5 RU000A1066D5
SU29025RMFS2 RU000A106Z61
SU29026RMFS0 RU000A10A7D2
SU29027RMFS8 RU000A10AA93
SU29028RMFS6 RU000A10D4Z9
SU29029RMFS4 RU000A10D525
SU29030RMFS2 RU000A10FR81
SU29031RMFS0 RU000A10FRA1
SU29032RMFS8 RU000A10GRG6
SU46012RMFS9 RU0002868001
SU46020RMFS2 RU000A0GN9A7
SU52002RMFS1 RU000A0ZYZ26
SU52003RMFS9 RU000A102069
SU52004RMFS7 RU000A103MX5
SU52005RMFS4 RU000A105XV1
SU52006RMFS2 RU000A10GKX6`.split('\n').map(line => line.split(' '));

export function ofzHits(query, issue) {
  return issues.filter(([code, isin]) => issue != null ? code.slice(2, 7) === issue : query === code || query === isin)
    .map(([secid, isin]) => {
      const name = 'ОФЗ ' + secid.slice(2, 7);
      return { secid, shortName: name, name, isin, issuer: null, board: 'TQOB', traded: true };
    });
}

export function directoryHits(html, market, query, issue) {
  if (!['moex', 'bonds'].includes(market) || typeof query !== 'string' || query.length < 2 || query.length > 120) return [];
  const shares = market === 'moex';
  const pattern = shares
    ? /href="\/forum\/([A-Z0-9_.-]{1,24})" title="Форум акций [^"]{1,180}">([^<>]{1,120})<\/a>/g
    : /href="\/q\/bonds\/([A-Z0-9_.-]{1,24})\/" title="[^"]{1,260}\(([A-Z]{2}[A-Z0-9]{9}\d)\)">([^<>]{1,120})<\/a>/g;
  const hits = new Map();
  for (const match of html.matchAll(pattern)) {
    const secid = match[1];
    const isin = shares ? null : match[2];
    const name = match.at(-1).trim();
    if (!name || !identifier.test(secid) || hits.has(secid)) continue;
    if (secid !== query && isin !== query && !name.toUpperCase().includes(issue ?? query)) continue;
    hits.set(secid, { secid, shortName: name, name, isin, issuer: null, board: null, traded: true });
    if (hits.size === 50) break;
  }
  return [...hits.values()];
}
