import test from 'node:test';
import assert from 'node:assert/strict';
import { parseAlmanac } from '../ui/almanac.js';

// Synthetic history only. The quote crosses midnight in Moscow.
const today = '2024-03-01';
const prior = '2024-02-29';
const shares = { market: 'moex', code: 'TEST', board: 'TQBR', isin: 'RU0000000011', today };
const bonds = { market: 'bonds', code: 'SU00000TEST0', board: 'TQOB', isin: 'RU0000000029', today };

function page({ code, board, isin, market }, edit = () => {}) {
  const isBond = market === 'bonds';
  const unit = isBond ? '%' : '₽';
  const asset_class = isBond ? 'bond' : 'stock';
  const instrument_type = isBond ? 'bond_government' : 'equity_common';
  const identity = { secid: code, ticker: code, board, market: isBond ? 'bonds' : 'shares', currency: 'RUB' };
  const terms = { source: 'moex', quality: 'ok', face_currency: 'SUR', face_value: 2000, coupon_value: 87.50,
    accrued_coupon_income: 9.75, coupon_rate: .0875, yield_to_maturity: .125, modified_duration: 4.2,
    next_coupon_date: '2024-06-01', maturity_date: '2099-01-01', fetched_at: '2024-02-29T21:00:01Z' };
  const profile = {
    instrument: { id: 17, ...identity, isin, short_name: 'Тест', display_name: 'Тестовая бумага',
      primary_market: identity.market, primary_board: board, is_active: true, asset_class, instrument_type,
      canonical_path: `/${isBond ? 'bonds' : 'stocks'}/${code.toLowerCase()}`,
      face_value: 2000, coupon_rate: 8.75, maturity_date: '2099-01-01' },
    issuer: { display_name: 'АО "Тест } "' },
    quote: { ...identity, instrument_id: 17, quote_id: 10, source: 'moex', quality: 'ok', freshness: 'live',
      last_price: 94.75, previous_close: 93.25, quote_time: '2024-02-29T21:00:00.123Z', trade_date: today, delay_minutes: 15 },
    asset_specific: { asset_class, instrument_type, bond: isBond ? terms : null }, quality: { status: 'stale' }
  };
  edit(profile);
  const payload = JSON.stringify(JSON.stringify({ v: profile, unrelated: { last_price: 777 } }));
  function row(date, close) {
    const values = [['Дата', date], ['Открытие', '93 ' + unit], ['Максимум', '95 ' + unit], ['Минимум', '90 ' + unit],
      ['Закрытие', close + '\u00a0' + unit], ['Изменение', '—'], ['Объём', '10']];
    return '<tr>' + values.map(([label, value]) =>
      `<td><span class="dt-label">${label}</span><span>${value}</span></td>`).join('') + '</tr>';
  }
  return `<script>self.__next_f.push([1,${payload}])</script>
    <table><caption class="dt-caption-hidden">${code}: цены по свечам графика (1 день)</caption>
    <tbody class="dt-tbody">${row('01.03.2024', '94,00')}${row('29.02.2024', '93,25')}${row('27.02.2024', '91,50')}${row('14.02.2024', '90,75')}</tbody></table>`;
}

test('TradeAlmanac stock snapshot uses Moscow time, replaces one open candle and attributes the source', () => {
  const { hit, stock, bond, history } = parseAlmanac(page(shares), shares);
  assert.equal(bond, null);
  assert.equal(hit.issuer, 'АО "Тест } "');
  assert.equal(hit.secid, shares.code);
  assert.equal(stock.priceDate, today);
  assert.equal(stock.tradeTime, '00:00:00');
  assert.equal(stock.price, 94.75);
  assert.equal(stock.previousClose, 93.25);
  assert.equal(stock.priceSource, 'MOEX через TradeAlmanac · TQBR · last_price');
  assert.ok(stock.dataDelayNote.includes('https://tradealmanac.com/ru/markets/ru/stocks/test/history'));
  assert.match(stock.dataDelayNote, /время обновления.*15 мин/);
  assert.deepEqual(history.map(p => p.close), [90.75, 91.5, 93.25, 94.75]);
  assert.equal(history.at(-1).date, today);
});

test('TradeAlmanac bond snapshot checks yield and coupon units, dates and nominal currency', () => {
  const { stock, bond, history } = parseAlmanac(page(bonds), bonds);
  assert.equal(stock, null);
  assert.equal(bond.currency, 'RUB');
  assert.equal(bond.pricePercent, 94.75);
  assert.equal(bond.couponPercent, 8.75);
  assert.equal(bond.yieldPercent, 12.5);
  assert.equal(bond.couponValue, 87.5);
  assert.equal(bond.accruedInterest, 9.75);
  assert.equal(bond.modifiedDuration, 4.2);
  assert.equal(bond.nextCoupon, '2024-06-01');
  assert.equal(bond.cleanPrice, 1895);
  assert.equal(bond.dirtyPrice, 1904.75);
  assert.deepEqual(history.map(p => p.yield), [null, null, null, 12.5]);
  const early = page(bonds, p => p.asset_specific.bond.fetched_at = '2024-02-29T20:59:59Z');
  const mixed = parseAlmanac(early, bonds);
  assert.equal(mixed.bond.dirtyPrice, undefined);
  assert.equal(mixed.bond.yieldDate, prior);
  assert.equal(mixed.history.at(-1).yield, null);
});

test('TradeAlmanac historical requests exclude later bars and all current terms, apply a seven-day cutoff', () => {
  const { stock } = parseAlmanac(page(shares), { ...shares, end: prior });
  assert.equal(stock.priceDate, prior);
  assert.equal(stock.price, 93.25);
  assert.equal(stock.previousClose, 91.5);
  assert.equal(stock.tradeTime, null);
  const { bond, history } = parseAlmanac(page(bonds), { ...bonds, end: '2024-02-28' });
  assert.equal(bond.priceDate, '2024-02-27');
  assert.equal(bond.pricePercent, 91.5);
  assert.ok(history.every(p => p.date <= bond.priceDate && p.yield === null));
  for (const key of ['yieldPercent', 'faceValue', 'couponValue', 'couponPercent', 'maturity', 'accruedInterest',
    'offerDate', 'nextCoupon', 'modifiedDuration', 'tradeTime']) assert.equal(bond[key], null, key);
  for (const end of ['2024-02-30', '2024-03-02', '2024-02-13', '2024-02-26'])
    assert.throws(() => parseAlmanac(page(shares), { ...shares, end }), /TradeAlmanac/);
  assert.throws(() => parseAlmanac(page(shares), { ...shares, today: '2024-03-09' }), /семи дней/);
});

test('TradeAlmanac rejects mismatched instrument, board, ISIN, quote source, currency or timestamp', () => {
  const html = page(shares);
  for (const overrides of [{ market: 'us' }, { market: 'bonds' }, { code: 'ELSE' }, { isin: bonds.isin }, { board: 'TQCB' }])
    assert.throws(() => parseAlmanac(html, { ...shares, ...overrides }), /TradeAlmanac/);
  for (const edit of [
    p => p.instrument.isin = 'RU0000000012', p => p.instrument.primary_board = 'TQCB',
    p => p.instrument.instrument_type = 'etf', p => p.instrument.is_active = false, p => p.quote.secid = 'ELSE',
    p => p.instrument.source = { source: 'broker' }, p => p.quote.instrument_id = 18, p => p.quote.source = 'broker', p => p.quote.currency = 'USD',
    p => p.quote.quality = 'bad', p => p.quote.last_price = true, p => p.quote.last_price = -1,
    p => p.quote.previous_close = 0, p => p.quote.trade_date = prior,
    p => p.quote.quote_time = '2024-02-30T12:00:00Z', p => p.quote.quote_time = '2024-03-01T24:00:00Z',
    p => p.quote.quote_time = '2024-03-01T09:00:00', p => p.quote.quote_time = '2999-03-01T10:00:00Z'
  ]) assert.throws(() => parseAlmanac(page(shares, edit), { ...shares, isin: null }), /TradeAlmanac/, String(edit));
  for (const change of [{ face_currency: 'CNY' }, { face_value: 200 }, { coupon_rate: 8.75 }, { source: 'other' },
    { accrued_coupon_income: -1 }, { yield_to_maturity: true }, { next_coupon_date: '2024-02-31' }]) {
    const bad = page(bonds, p => Object.assign(p.asset_specific.bond, change));
    assert.throws(() => parseAlmanac(bad, bonds), /TradeAlmanac/);
  }
});

test('TradeAlmanac rejects ambiguous profiles and malformed, misordered, mislabeled or impossible candles', () => {
  const html = page(shares);
  assert.throws(() => parseAlmanac(html + html, shares), /TradeAlmanac/);
  for (const [before, after] of [
    ['TEST: цены', 'OTHER: цены'], ['1 день', '1 час'], ['₽', '%'], ['01.03.2024', '29.02.2024'],
    ['29.02.2024', '31.02.2024'], ['Закрытие', 'Оборот'], ['93,25', '99,75'], ['93,25', '0'],
    ['93,25', '9e1'], ['93,25', '9 3,25'], ['</tbody>', ''], ['</script>', ''], ['94.75', '1e999']
  ]) {
    assert.ok(html.includes(before));
    assert.throws(() => parseAlmanac(html.replace(before, after), shares), /TradeAlmanac/, before);
  }
});
