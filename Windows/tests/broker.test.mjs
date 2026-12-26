import test from 'node:test';
import assert from 'node:assert/strict';
import { parseBroker, ofzHits, directoryHits } from '../ui/broker.js';

const onDate = { today: '2025-02-01', end: '2025-02-01' };
const share = { ...onDate, code: 'SBER', market: 'moex', board: 'TQBR', isin: 'RU0009029540' };
const issue = { ...onDate, code: 'SU26238RMFS4', market: 'bonds', board: 'TQOB', isin: 'RU000A1038V6' };
const uid = '00000000-1111-2222-3333-444444444444';
const rub = value => ({ currency: 'RUB', value });
const observation = (time, amount) => ({ amount, time, unixtime: Date.parse(time) / 1000 });
function page({ code, market, board, isin }, change = () => {}) {
  const isBond = market === 'bonds';
  const section = isBond ? 'bonds' : 'stocks';
  const price = isBond ? 605.12 : 240;
  const route = { actualPath: '/invest/' + section + '/' + code + '/', params: { ticker: code } };
  const symbol = {
    ticker: code, isin, symbolType: isBond ? 'Bond' : 'Stock', classCode: board, bcsClassCode: board,
    currency: 'RUB', exchange: 'moex_weekend_plus', exchangeShowName: 'Московская биржа',
    isOTC: false, noTrade: false, showName: 'Пример', issuer: { name: 'Эмитент' },
    securityUids: { instrumentUid: uid, priceInstrumentUid: uid }
  };
  const card = {
    symbol, instrumentStatus: 'DealerTrading', prices: { last: rub(price) }, price: rub(111),
    historicalPrices: [observation('2025-01-01T00:00:00+03:00', 300), observation('2025-02-01T00:00:00+03:00', price)]
  };
  if (isBond) Object.assign(card, {
    pricesRelative: { last: { value: 60.512 } }, pricesNoNkd: { last: rub(price) },
    faceValue: 1000, faceValueOriginal: 1000, faceValueOriginalCurrency: 'RUB', serial: false,
    indexedNominalFlag: false, nkd: 9.81, couponOriginal: rub(37), couponValue: 37, couponPercent: 7.4,
    yieldToMaturity: 11.5, totalYield: 8.1, matDate: '2041-05-15T00:00:00+03:00', endDate: '2025-06-02T00:00:00Z'
  });
  change(card, route);
  const stores = {
    router: { currentRoute: route }, investSecurity: { [code]: card },
    investSecurityRecommendations: { [code]: [{ prices: { last: rub(999) } }] }
  };
  return '<script id="__TRAMVAI_STATE__" type="application/json">' + JSON.stringify({ stores }) + '</script>';
}

test('broker quote comes from the selected instrument and includes attribution without an invented trade time', () => {
  const { hit, stock, bond, history } = parseBroker(page(share), share);
  assert.equal(hit.secid, share.code);
  assert.equal(stock.board, share.board);
  assert.equal(stock.isin, share.isin);
  assert.equal(stock.price, 240);
  assert.equal(stock.currency, 'RUB');
  assert.equal(stock.priceDate, share.today);
  assert.equal(stock.tradeTime, null);
  assert.equal(stock.previousClose, null);
  assert.equal(bond, null);
  assert.match(stock.priceSource, /Т-Инвестиции.*TQBR.*prices.last/);
  assert.match(stock.dataDelayNote, /брокера.*DealerTrading.*месячным/);
  assert.ok(stock.dataDelayNote.endsWith('https://www.tbank.ru/invest/stocks/SBER/'));
  assert.deepEqual(history.map(p => p.close), [300, 240]);
});

test('broker checks the selected instrument, route, exchange, identifiers, trading flags, and numeric RUB price', () => {
  const html = page(share);
  for (const data of [html + html, html.replace('__TRAMVAI_STATE__', 'other'),
    html.replace('"investSecurity"', '"other"'), html.replace('"value":240', '"value":1e999'),
    html.replace('</script>', ''), html.replace('"stores"', 'undefined')]) {
    assert.throws(() => parseBroker(data, share));
  }
  for (const other of [{ code: 'SBERP' }, { board: 'TQOB' }, { isin: 'RU0009029557' }, { market: 'bonds' }, { market: 'us' }]) {
    assert.throws(() => parseBroker(html, { ...share, ...other }));
  }
  for (const change of [
    (_, route) => route.params.ticker = 'SBERP', (_, route) => route.actualPath = '/invest/stocks/SBERP/',
    c => c.symbol.ticker = 'SBERP', c => c.symbol.symbolType = 'Bond', c => c.symbol.isin = 'broken',
    c => c.symbol.bcsClassCode = 'TQCB', c => c.symbol.securityUids.priceInstrumentUid = uid.replace(/4$/, '0'),
    c => c.symbol.exchange = 'spb', c => c.symbol.exchange = 'moex_otc', c => c.symbol.isOTC = 0,
    c => c.symbol.noTrade = true, c => c.symbol.showName = '', c => c.symbol.currency = 'CNY',
    c => c.prices.last = rub(true), c => c.prices.last = rub('240'), c => c.prices.last = rub(0),
    c => c.prices.last.currency = 'USD'
  ]) assert.throws(() => parseBroker(page(share, change), share));
});

test('broker requires fresh, ordered monthly evidence for the last price and rejects past-date substitutions', () => {
  for (const change of [
    c => c.historicalPrices = [], c => c.historicalPrices.at(-1).amount++,
    c => c.historicalPrices[1].unixtime++, c => c.historicalPrices[0].currency = 'EUR',
    c => c.historicalPrices[0] = observation('2025-02-01T00:00:00Z', 200),
    c => c.historicalPrices[1] = observation('2025-02-02T00:00:00Z', 240),
    c => c.historicalPrices[0] = observation('2024-11-31T12:00:00Z', 200)
  ]) assert.throws(() => parseBroker(page(share, change), share), /дату/);
  const data = page(share);
  assert.throws(() => parseBroker(data, { ...share, end: '2025-01-31' }), /только/);
  assert.throws(() => parseBroker(data, { ...share, today: '2025-02-09', end: '2025-02-09' }), /дату/);
  assert.equal(parseBroker(data, { ...share, today: '2025-02-08', end: '2025-02-08' }).stock.priceDate, share.today);
});

test('broker bond price is a clean percentage. Moscow calendar dates and accrued interest remain separate', () => {
  const { bond, stock, history } = parseBroker(page(issue), issue);
  assert.equal(stock, null);
  assert.equal(bond.pricePercent, 60.512);
  assert.equal(bond.cleanPrice, 605.12);
  assert.equal(bond.accruedInterest, 9.81);
  assert.equal(bond.dirtyPrice, undefined);
  assert.equal(bond.maturity, '2041-05-15');
  assert.equal(bond.nextCoupon, '2025-06-02');
  assert.equal(bond.couponPercent, 7.4);
  assert.equal(bond.couponValue, 37);
  assert.equal(bond.yieldPercent, 11.5);
  assert.equal(bond.tradeTime, null);
  assert.ok(bond.dataDelayNote.endsWith('https://www.tbank.ru/invest/bonds/SU26238RMFS4/'));
  assert.deepEqual(history.map(p => p.close), [30, 60.512]);
  assert.ok(history.every(p => p.yield === null));
  const perpetual = parseBroker(page(issue, c => c.perpetual = true), issue);
  assert.equal(perpetual.bond.yieldPercent, null);
  assert.equal(perpetual.bond.maturity, null);
});

test('broker checks known OFZ identifiers even without a selection and handles corporate bond codes', () => {
  const direct = { ...issue, board: null, isin: null };
  const wrong = { ...issue, isin: 'RU000A103BR0' };
  assert.throws(() => parseBroker(page(wrong), direct));
  assert.throws(() => parseBroker(page({ ...issue, board: 'TQCB' }), direct));
  const corporate = { ...issue, board: 'TQCB', code: 'RU000A000001', isin: 'RU000A000001' };
  const result = parseBroker(page(corporate), corporate);
  assert.equal(result.bond.board, 'TQCB');
  assert.equal(result.bond.isin, corporate.code);
  assert.throws(() => parseBroker(page({ ...corporate, isin: 'RU000A000002' }), { ...corporate, isin: null }));
});

test('broker rejects conflicting units and omits percent history for variable principal', () => {
  for (const change of [
    c => c.pricesRelative.last = rub(60.512), c => c.pricesRelative.last.value = 605.12,
    c => c.pricesNoNkd.last.value++, c => c.faceValueOriginalCurrency = 'CNY',
    c => c.couponOriginal.value++, c => c.couponPercent = '7', c => c.nkd = -1
  ]) assert.throws(() => parseBroker(page(issue, change), issue), /номинала/);
  for (const change of [c => c.serial = true, c => c.indexedNominalFlag = true,
    c => c.faceValueOriginal = 1200, c => c.isSubstitutionBond = true]) {
    const result = parseBroker(page(issue, change), issue);
    assert.equal(result.bond.pricePercent, 60.512);
    assert.deepEqual(result.history, []);
    assert.match(result.bond.dataDelayNote, /История недоступна/);
  }
});

test('OFZ aliases and public directory resolve exact identifiers, avoid duplicate or unrelated hits and cap results', () => {
  const [match] = ofzHits('ОФЗ 26238', '26238');
  assert.equal(match.secid, issue.code);
  assert.equal(match.board, 'TQOB');
  assert.deepEqual(ofzHits(issue.isin, null), [match]);
  assert.deepEqual(ofzHits(issue.code, null), [match]);
  assert.deepEqual(ofzHits('ОФЗ 00000', '00000'), []);
  const bondLink = '<a href="/q/bonds/SU26238RMFS4/" title="Описание (RU000A1038V6)">ОФЗ 26238</a>';
  const equity = '<a href="/forum/SBER" title="Форум акций Сбербанк">Сбербанк</a>';
  const html = (bondLink + equity).repeat(2);
  assert.deepEqual(directoryHits(html, 'moex', 'СБЕР', null).map(h => h.secid), [share.code]);
  assert.deepEqual(directoryHits(html, 'bonds', 'ОФЗ 26238', '26238').map(h => h.isin), [issue.isin]);
  assert.equal(directoryHits(html, 'bonds', issue.isin, null)[0].secid, issue.code);
  assert.deepEqual(directoryHits(html, 'moex', 'ОФЗ', null), []);
  const large = Array.from({ length: 80 }, (_, i) => equity.replace('/SBER"', '/K' + i + '"')).join('');
  assert.equal(directoryHits(large, 'moex', 'СБЕР', null).length, 50);
});
