import test from 'node:test';
import assert from 'node:assert/strict';
import { search, snapshot, chartWindows, todayUTC, checkSources } from '../ui/market.js';

const day = delta => new Date(Date.parse(todayUTC()) + delta * 86400000).toISOString().slice(0, 10);
const table = (cols, ...data) => ({ columns: cols.split(' '), data });
const sber = { market: 'moex', ticker: 'SBER', selectedSecid: 'SBER', selectedBoard: 'TQBR', mode: 'quotes' };
const ofz = { market: 'bonds', ticker: 'ОФЗ 26238', selectedSecid: 'SU26238RMFS4', mode: 'quotes' };
const us = { market: 'us', ticker: 'AAPL', mode: 'quotes' };
const passport = {
  description: table('name value', ['SECID', 'SU26238RMFS4'], ['ISIN', 'RU000A1038V6'],
    ['COUPONFREQUENCY', '2'], ['COUPONDATE', '2027-06-02'], ['COUPONPERCENT', '15'], ['FACEVALUE', '777']),
  boards: table('market engine boardid is_primary', ['bonds', 'stock', 'TQOB', 1])
};
const yahoo = (meta = {}, timestamp = [1609344000, 1609423200, 1609461000], close = [100, 101, 102]) => ({
  chart: { result: [{ meta: { symbol: 'AAPL', longName: 'Apple', exchangeTimezoneName: 'America/New_York', ...meta },
    timestamp, indicators: { quote: [{ close }] } }] }
});

function mock(reply) {
  const calls = [];
  globalThis.__testHost = async (action, payload) => {
    const url = new URL(payload.url);
    calls.push(url);
    assert.equal(action, 'http');
    assert.equal(url.protocol, 'https:');
    assert.deepEqual(Object.keys(payload).sort(), ['headers', 'method', 'url']);
    assert.equal(payload.method, 'GET');
    assert.deepEqual(Object.keys(payload.headers), ['Accept']);
    const result = reply(url);
    if (typeof result === 'number') return { status: result, body: '' };
    return { status: 200, body: typeof result === 'string' ? result : JSON.stringify(result) };
  };
  return calls;
}

test('demo is offline, reproducible across runs, and cannot substitute a different instrument', async () => {
  const calls = mock(() => assert.fail('unexpected network access'));
  assert.equal((await search('bonds', 'OFZ-PD 26240', 'demo'))[0].secid, 'SU26240RMFS0');
  assert.equal((await search('bonds', 'Минфин', 'demo')).length, 2);
  assert.equal((await search('moex', ' sber.me ', 'demo'))[0].secid, 'SBER');
  const input = { ...ofz, mode: 'demo', tradeDate: '2026-01-11', debateRounds: 3, riskRounds: 2 };
  const { bond, charts, stock, research } = await snapshot(input);
  assert.equal(stock, null);
  assert.deepEqual(research, []);
  assert.equal(bond.educational, true);
  assert.equal(bond.priceDate, '2026-01-09');
  assert.equal(bond.modifiedDuration, 5);
  assert.match(bond.dataDelayNote, /дебатов: 3.*риска: 2/);
  assert.ok(bond.nextCoupon > input.tradeDate);
  assert.ok(bond.accruedInterest >= 0 && bond.accruedInterest < bond.couponValue);
  assert.deepEqual(charts.map(c => c.months), [3, 6, 12]);
  assert.ok(charts.every(c => c.priceTrend && c.yieldTrend && c.points.at(-1).close === bond.pricePercent));
  const other = await snapshot({ ...input, tradeDate: '2026-01-12' });
  assert.deepEqual(charts[0].points.at(-1), other.charts[0].points.at(-2));
  const apple = await snapshot({ ...us, mode: 'demo' });
  assert.equal(apple.stock.currency, 'USD');
  assert.equal(apple.charts[0].yieldTrend, null);
  await assert.rejects(snapshot({ ...input, ticker: '26240' }), /Выберите/);
  await assert.rejects(snapshot({ ...input, selectedSecid: null, ticker: 'ОФЗ' }), /Выберите/);
  await assert.rejects(snapshot({ ...us, mode: 'demo', ticker: 'AMZN' }), /учебном/);
  assert.equal(calls.length, 0);
});

test('windows clamp month-end, merge dates by field, exclude future and fit actual calendar days', () => {
  const points = Array.from({ length: 8 }, (_, i) => ({
    date: new Date(Date.UTC(2024, 1, 29 + i * 2)).toISOString().slice(0, 10), close: 10 + i
  }));
  const history = [...points.reverse(), { date: '2024-02-29', yield: 5 }, { date: '2024-02-28', close: 9 },
    { date: '2024-06-01', close: 999 }, { date: '2024-02-30', close: 998 }];
  const [quarter, half] = chartWindows(history, '2024-05-31');
  assert.deepEqual(quarter.points[0], { date: '2024-02-29', close: 10, yield: 5 });
  assert.equal(quarter.points.length, 8);
  assert.equal(half.points.length, 9);
  assert.equal(quarter.priceTrend.slopePerDay, 0.5);
  assert.equal(quarter.priceTrend.rSquared, 1);
  assert.equal(quarter.priceTrend.sigma, 0);
  assert.equal(quarter.priceTrend.intercept + quarter.priceTrend.slopePerDay * Date.parse('2024-02-29') / 86400000, 10);
  assert.equal(quarter.yieldTrend, null);
});

test('invalid dates, tickers and boards fail before sending requests', async () => {
  const calls = mock(() => assert.fail('unexpected request'));
  for (const tradeDate of ['2023-02-29', '2025-02-31', '2025-11-03Z', day(1)]) {
    await assert.rejects(snapshot({ ...us, tradeDate }), /дату анализа/);
  }
  await assert.rejects(search('us', '../AAPL', 'quotes'), /тикер/);
  await assert.rejects(snapshot({ ...sber, selectedBoard: '../' }), /режим/);
  await assert.rejects(snapshot({ ...sber, selectedSecid: 'SBER/extra' }), /код/);
  assert.equal(calls.length, 0);
});

test('Yahoo handles exact symbols, NY calendar, stale/missing live timestamps and historic period2', async () => {
  const calls = mock(() => yahoo({ regularMarketPrice: 999 }));
  assert.equal((await search('us', ' aapl ', 'quotes'))[0].name, 'Apple');
  const current = (await snapshot(us)).stock;
  assert.equal(current.price, 102);
  assert.equal(current.previousClose, 100);
  assert.equal(current.priceDate, '2020-12-31');
  assert.equal(calls[1].searchParams.get('range'), '2y');
  const historical = mock(() => yahoo({ regularMarketPrice: 900, regularMarketTime: 1609513200 },
    [1609423200, 1609513200], [101, 901]));
  const past = await snapshot({ ...us, tradeDate: '2020-12-31' });
  assert.equal(past.stock.price, 101);
  assert.equal(past.charts[0].points.length, 1);
  assert.equal(historical[0].searchParams.get('period2'), '1609459200');
  assert.ok(!historical[0].searchParams.has('range'));
  mock(() => yahoo({ regularMarketPrice: 999, regularMarketTime: 1609344000 }));
  assert.equal((await snapshot(us)).stock.price, 102);
  mock(() => yahoo({ symbol: 'MSFT' }));
  await assert.rejects(snapshot(us), /другой тикер/);
  mock(() => 404);
  assert.deepEqual(await search('us', 'AAPL', 'quotes'), []);
  mock(() => 429);
  await assert.rejects(snapshot(us), /429/);
});

test('MOEX search filters stock groups, deduplicates codes and resolves ISIN or issue number', async () => {
  const calls = mock(() => ({
    securities: table('secid group primary_boardid is_traded isin emitent_title',
      ['FIXSBER', 'stock_index', 'INPF', 1], ['SU26238RMFS4', 'stock_bonds', 'TQOB', 1, 'RU000A1038V6', 'Минфин'],
      ['SBERP', 'stock_shares', 'TQBR', 0], ['SBER', 'stock_shares', 'TQBR', 1, 'RU0009029540'],
      ['SBER', 'stock_shares', 'SMAL', 1], ['RU123', 'stock_bonds', 'TQCB', 0])
  }));
  const shares = await search('moex', 'sber.me', 'quotes');
  assert.deepEqual(shares.map(s => s.secid), ['SBER']);
  assert.equal(shares[0].board, 'TQBR');
  const bonds = await search('bonds', 'ОФЗ-ПД 26238', 'live');
  assert.equal(calls[1].searchParams.get('q'), '26238');
  assert.equal(bonds.length, 1);
  assert.equal(bonds[0].issuer, 'Минфин');
  assert.deepEqual(await search('bonds', 'ru000a1038v6', 'quotes'), bonds);
  assert.deepEqual((await search('moex', 'сбер', 'quotes')).map(s => s.secid), ['SBER', 'SBERP']);
});

test('MOEX history paginates, selects primary board and rejects repeated pages, mismatches or cancellation', async () => {
  const calls = mock(url => {
    if (url.pathname === '/iss/securities/SBER.json') return {
      description: table('name value', ['ISIN', 'RU0009029540']),
      boards: table('market engine boardid is_primary', ['shares', 'stock', 'SMAL', 0], ['shares', 'stock', 'TQBR', 1])
    };
    assert.match(url.pathname, /history.*shares\/boards\/TQBR\/securities\/SBER.json$/);
    const start = Number(url.searchParams.get('start'));
    return {
      history: table('TRADEDATE CLOSE LEGALCLOSEPRICE', ...(start ?
        [['2022-01-07', null, 120], ['2022-01-08', 900]] : [['2022-01-05', 100], ['2022-01-06', 111, 110]])),
      'history.cursor': table('INDEX TOTAL PAGESIZE', [start, 4, 2])
    };
  });
  const req = { ...sber, tradeDate: '2022-01-07' };
  const { stock, charts } = await snapshot({ ...req, selectedBoard: null });
  assert.equal(stock.price, 120);
  assert.equal(stock.previousClose, 110);
  assert.equal(stock.isin, 'RU0009029540');
  assert.match(stock.priceSource, /history.LEGALCLOSEPRICE/);
  assert.equal(charts[0].points.length, 3);
  assert.equal(calls.length, 3);
  const page = { history: table('TRADEDATE CLOSE', ['2022-01-05', 120]), 'history.cursor': table('INDEX TOTAL', [0, 2]) };
  mock(() => page);
  await assert.rejects(snapshot(req), /неполную историю/);
  mock(() => ({ history: table('TRADEDATE CLOSE SECID', ['2022-01-05', 120, 'SBERP']) }));
  await assert.rejects(snapshot(req), /другой бумаги/);
  const abort = new AbortController();
  const cancelled = mock(() => { abort.abort(); return page; });
  await assert.rejects(snapshot(req, abort.signal), /отменён/);
  assert.equal(cancelled.length, 1);
});

test('current shares prefer dated LAST and previous legal close but ignore stale or undated trades', async () => {
  for (const [count, date, price] of [[1, day(0), 267.52], [0, day(0), 120], [1, '', 120], [1, day(-2), 120]]) {
    mock(url => url.pathname.includes('/history/') ?
      { history: table('TRADEDATE CLOSE', [day(-1), 120]) } : {
        securities: table('CURRENCYID PREVDATE PREVLEGALCLOSEPRICE', ['SUR', day(-1), 270.02]),
        marketdata: table('LAST NUMTRADES TIME SYSTIME', [267.52, count, '18:59:28', day(0) + ' 19:00:00']),
        dataversion: table('trade_date', [date])
      });
    const { stock, charts } = await snapshot(sber);
    assert.equal(stock.price, price);
    assert.equal(stock.currency, 'RUB');
    assert.equal(stock.previousClose, price === 120 ? null : 270.02);
    assert.equal(stock.tradeTime, price === 120 ? null : '18:59:28');
    assert.equal(charts[0].points.at(-1).close, price);
  }
});

const bondHistory = { history: table('TRADEDATE CLOSE LEGALCLOSEPRICE YIELDCLOSE ACCINT DURATION FACEVALUE COUPONPERCENT COUPONVALUE OFFERDATE',
  [day(-1), 49.263, 49.176, 17.03, 3.11, 2517, 1000, 7, 35, '2030-02-01']) };

test('historical bonds never use mutable terms from today or legal close paired with trade yield', async () => {
  const calls = mock(url => url.pathname.startsWith('/iss/securities/') ? passport : bondHistory);
  const { bond, charts } = await snapshot({ ...ofz, tradeDate: day(-1) });
  assert.equal(calls.length, 2);
  assert.equal(bond.faceValue, 1000);
  assert.equal(bond.couponPercent, 7);
  assert.equal(bond.couponValue, 35);
  assert.equal(bond.offerDate, '2030-02-01');
  assert.equal(bond.accruedInterest, 3.11);
  assert.equal(bond.pricePercent, 49.263);
  assert.equal(bond.yieldPercent, 17.03);
  assert.ok(bond.nextCoupon == null && bond.modifiedDuration == null);
  assert.match(bond.priceSource, /history.CLOSE$/);
  assert.equal(charts[0].points[0].yield, 17.03);
});

function bondFixture(last, moment, board = 'TQOB') {
  return mock(url => {
    if (url.pathname.startsWith('/iss/securities/')) return passport;
    assert.match(url.pathname, /bonds\/boards\/TQOB\/securities\/SU26238RMFS4.json$/);
    if (url.pathname.includes('/history/')) return bondHistory;
    return {
      securities: table('SECID BOARDID ISIN FACEVALUE FACEUNIT ACCRUEDINT COUPONVALUE COUPONPERCENT MATDATE',
        ['SU26238RMFS4', 'TQOB', 'RU000A1038V6', 1000, 'SUR', 3.89, 35.4, 7.1, '2041-05-15']),
      marketdata: table('SECID BOARDID LAST TIME YIELD DURATION', ['SU26238RMFS4', 'TQOB', last, '18:59:08', 17.3, 2492]),
      dataversion: table('trade_date', [day(0)]),
      marketdata_yields: table('SECID BOARDID TRADEMOMENT PRICE YIELDDATETYPE YIELDDATE EFFECTIVEYIELD DURATION GSPREADBP ZSPREADBP',
        ['SU26238RMFS4', board, moment, 48.495, 'MATDATE', '2041-05-15', 17.295, 2491, -35, -31])
    };
  });
}

test('bond spreads and duration match the exact trade or appear separately, never borrowed by equal price', async () => {
  for (const price of [48.494, 48.495]) {
    bondFixture(price, day(0) + ' 19:00:54');
    const { bond, charts } = await snapshot(ofz);
    assert.equal(bond.pricePercent, price);
    assert.equal(bond.yieldPercent, 17.3);
    assert.equal(bond.durationDays, 2492);
    assert.equal(bond.modifiedDuration, (2492 / 365) / (1 + 17.3 / 200));
    assert.equal(bond.currency, 'RUB');
    assert.equal(bond.tradeTime, '18:59:08');
    assert.equal(bond.nextCoupon, '2027-06-02');
    assert.ok(bond.gSpread == null && bond.zSpread == null);
    for (const part of ['48.495', '17.295', '19:00:54', day(0), '2041-05-15', '-35', '-31']) {
      assert.ok(bond.dataDelayNote.includes(part), part);
    }
    assert.equal(charts[0].points.at(-1).yield, 17.3);
  }
  for (const last of [48.495, null]) {
    bondFixture(last, day(0) + ' 18:59:08');
    const { bond } = await snapshot(ofz);
    assert.equal(bond.gSpread, -35);
    assert.equal(bond.zSpread, -31);
    assert.equal(bond.durationDays, 2491);
    assert.equal(bond.yieldPercent, 17.295);
    assert.match(bond.yieldEvent, /к погашению/);
    assert.ok(bond.priceSource.endsWith(last ? 'marketdata.LAST' : 'marketdata_yields.PRICE'));
  }
  bondFixture(null, day(1) + ' 18:59:08');
  const stale = (await snapshot(ofz)).bond;
  assert.equal(stale.priceDate, day(-1));
  assert.equal(stale.pricePercent, 49.263);
  assert.equal(stale.yieldPercent, 17.03);
  assert.equal(stale.accruedInterest, 3.11);
  bondFixture(48.495, day(0) + ' 18:59:08', 'OTHER');
  await assert.rejects(snapshot(ofz), /режима торгов/);
  bondFixture(48.495, day(0) + ' 18:59:08');
  await assert.rejects(snapshot({ ...ofz, selectedISIN: 'OTHER' }), /ISIN/);
});

test('public check distinguishes unknown payload from reachable data', async () => {
  mock(url => url.hostname === 'iss.moex.com' ? { engines: table('id', [1]) } : yahoo());
  const ok = await checkSources();
  assert.match(ok, /MOEX ISS · Есть связь/);
  assert.match(ok, /Yahoo Finance · Есть связь/);
  mock(() => ({}));
  assert.doesNotMatch(await checkSources(), /Есть связь/);
});

test('US social feed keeps only relevant recent single-symbol posts even if Google fails', async () => {
  const post = { body: '$AAPL earnings ahead', created_at: '2025-05-10T01:30:00Z', id: 7,
    user: { username: 'reader' }, symbols: [{ symbol: 'AAPL' }], entities: { sentiment: { basic: 'Bullish' } } };
  const calls = mock(url => {
    if (url.hostname === 'query1.finance.yahoo.com') return yahoo();
    if (url.hostname === 'news.google.com') return 429;
    return { symbol: { symbol: 'AAPL' }, messages: [
      post, { ...post, id: 8 }, { ...post, id: 9, body: '$AAPL future', created_at: '2025-05-10T05:30:00Z' },
      { ...post, body: '$AAPLX higher', id: 10 }, { ...post, id: 11, body: '$AAPL invalid link', user: { username: '../bad' } },
      { ...post, id: 12, body: '$AAPL $MSFT buy', symbols: [{ symbol: 'AAPL' }, { symbol: 'MSFT' }] }
    ] };
  });
  const { research } = await snapshot({ ...us, mode: 'live', tradeDate: '2025-05-09', analysts: ['social', 'news'] });
  assert.ok(calls.some(url => url.hostname === 'api.stocktwits.com' && url.pathname.endsWith('/AAPL.json')));
  assert.equal(research.length, 1);
  assert.equal(research[0].date, '2025-05-09');
  assert.match(research[0].title, /роста/);
  assert.equal(research[0].url, 'https://stocktwits.com/reader/message/7');
});

test('RSS selection respects market-day cutoff, article URLs, duplicates and opt-in bond news', async t => {
  const request = { ...ofz, ticker: 'private-input', mode: 'live', tradeDate: '2025-05-09', analysts: ['news'] };
  const article = { title: 'Аукцион ОФЗ 26238 - Газета', source: 'Газета', pubDate: 'Fri, 09 May 2025 07:00:00 GMT',
    link: 'https://news.google.com/rss/articles/Article1?oc=5' };
  const blog = { title: 'Риск ОФЗ 26238', description: '<b>Купон</b> и ставка.', link: '/blog/256.php',
    pubDate: 'Fri, 09 May 2025 22:00:00 +0300' };
  const records = {
    news: [article, { ...article, link: 'https://news.google.com/rss/articles/Copy' },
      { ...article, title: 'Аукцион ОФЗ 26240', link: 'https://news.google.com/rss/articles/Other' },
      { ...article, title: 'ОФЗ 26238 торги', link: 'https://news.google.com@elsewhere.invalid/' },
      { ...article, title: 'Будущая ОФЗ 26238', pubDate: 'Fri, 09 May 2025 21:01:00 GMT', link: 'https://news.google.com/rss/articles/Future' }],
    social: [blog, { ...blog, title: 'Облигации 262380', link: '/blog/1.php' },
      { ...blog, title: 'ОФЗ 26238 аукцион', link: 'javascript:alert(1)' }]
  };
  // Node has no DOMParser. Stub only the browser XML interface, leave all filtering to market.js.
  const original = globalThis.DOMParser;
  t.after(() => { if (original) globalThis.DOMParser = original; else delete globalThis.DOMParser; });
  globalThis.DOMParser = class {
    parseFromString(body) {
      return { querySelector: () => null, querySelectorAll: () => records[body].map(row => ({
        querySelector: key => ({ textContent: row[key] ?? '' })
      })) };
    }
  };
  const calls = mock(url => {
    if (url.hostname === 'iss.moex.com') return url.pathname.startsWith('/iss/securities/') ?
      passport : { history: table('TRADEDATE CLOSE', ['2025-05-08', 75]) };
    return url.hostname === 'news.google.com' ? 'news' : 'social';
  });
  assert.deepEqual((await snapshot(request)).research, []);
  assert.equal(calls.length, 2);
  const { research } = await snapshot({ ...request, webSearch: true, analysts: ['news', 'social'] });
  assert.ok(calls.every(url => !url.href.includes('private-input')));
  assert.match(calls.find(u => u.hostname === 'news.google.com').searchParams.get('q'), /26238.*before:2025-05-10/);
  assert.match(decodeURIComponent(calls.find(u => u.hostname === 'smart-lab.ru').pathname), /ОФЗ 26238/);
  assert.deepEqual(research.map(r => r.title), ['Аукцион ОФЗ 26238', 'Риск ОФЗ 26238']);
  assert.equal(research[1].url, 'https://smart-lab.ru/blog/256.php');
  assert.equal(research[1].excerpt, 'Купон и ставка.');
});

test('unselected MOEX queries resolve a unique result, ambiguous results never fetch quotes', async () => {
  const req = { ...sber, selectedSecid: null, selectedBoard: null, ticker: 'сбер', tradeDate: '2024-02-02' };
  const candidates = [['SBER', 'stock_shares', 'TQBR'], ['SBERP', 'stock_shares', 'TQBR']];
  const calls = mock(() => ({ securities: table('secid group primary_boardid', ...candidates) }));
  await assert.rejects(snapshot(req), /Выберите/);
  assert.equal(calls.length, 1);
  mock(url => {
    if (url.pathname === '/iss/securities.json') return { securities: table('secid group primary_boardid', candidates[0]) };
    assert.match(url.pathname, /TQBR\/securities\/SBER.json$/);
    return { history: table('TRADEDATE CLOSE', ['2024-02-01', '275.10']) };
  });
  const { stock } = await snapshot(req);
  assert.equal(stock.symbol, 'SBER');
  assert.equal(stock.price, 275.1);
  assert.equal(stock.priceDate, '2024-02-01');
});

test('fresh trades can populate an empty history and replace a same-day point without duplicating it', async () => {
  for (const rows of [[], [[day(-1), 250], [day(0), 260]]]) {
    mock(url => url.pathname.includes('/history/') ? { history: table('TRADEDATE CLOSE', ...rows) } : {
      marketdata: table('LAST LASTTRADEDATE TIME', [270, day(0), '12:00:30'])
    });
    const { stock, charts } = await snapshot(sber);
    assert.equal(stock.price, 270);
    assert.equal(stock.previousClose, rows.length ? 250 : null);
    assert.equal(charts[0].points.filter(p => p.date === day(0)).length, 1);
    assert.equal(charts[0].points.at(-1).close, stock.price);
  }
});

test('empty price history, malformed JSON, and truncated pages never yield synthetic quotes', async () => {
  const req = { ...sber, tradeDate: '2024-01-04' };
  mock(() => ({ history: table('TRADEDATE CLOSE', ['2024-01-04', null]) }));
  await assert.rejects(snapshot(req), /не вернул цену/);
  mock(() => '<html>upstream error</html>');
  await assert.rejects(snapshot(req), /формата/);
  mock(url => {
    const first = url.searchParams.get('start') === '0';
    return { history: table('TRADEDATE CLOSE', ...(first ? [['2024-01-01', 200]] : [])),
      'history.cursor': table('INDEX TOTAL', [first ? 0 : 1, first ? 2 : 1]) };
  });
  await assert.rejects(snapshot(req), /неполную историю/);
});
