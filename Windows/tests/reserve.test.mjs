import test from 'node:test';
import assert from 'node:assert/strict';
import { publicMarket } from '../ui/public.js';

const now = Date.parse('2024-02-29T21:10:00Z'); // 1 March, 00:10 in Moscow
const today = '2024-03-01';
const prior = '2024-02-29';
const iss = 'https://iss.moex.com/iss/';
const history = 'https://tradealmanac.com/ru/markets/ru/stocks/sber/history';
const broker = 'https://www.tbank.ru/invest/stocks/SBER/';
const directory = 'https://smart-lab.ru/q/shares/';
const request = { mode: 'quotes', market: 'moex', ticker: 'sber.me' };
const observed = '2024-02-29T21:05:00Z';
let sequence = 0;

// Separate module instances isolate both the ISS cooldown and the page cache.
async function client(t, reply) {
  const calls = [];
  let elapsed = 0;
  t.mock.method(Date, 'now', () => now + elapsed);
  t.mock.method(performance, 'now', () => elapsed);
  globalThis.__testHost = async (action, payload) => {
    const url = payload.url;
    calls.push(url);
    assert.equal(action, 'http');
    assert.deepEqual(payload, { url, method: 'GET', headers: { Accept:
      url.startsWith(iss) || url.startsWith('https://query1.finance.yahoo.com/') ? 'application/json' : 'text/html' } });
    const result = await reply(url);
    if (typeof result === 'number') return {status: result, body: ''};
    return {status: 200, body: typeof result === 'string' ? result : JSON.stringify(result)};
  };
  t.after(() => { delete globalThis.__testHost; });
  const api = await import('../ui/market.js?reserve=' + (++sequence));
  return { ...api, calls, advance(ms) { elapsed += ms; } };
}

// Minimal synthetic responses with deliberately different prices in each source.
function almanacPage() {
  const identity = { ticker: 'SBER', secid: 'SBER', board: 'TQBR', market: 'shares', currency: 'RUB' };
  const asset = { asset_class: 'stock', instrument_type: 'equity_common' };
  const v = {
    instrument: { id: 1, ...identity, ...asset, isin: 'RU0009029540', primary_board: 'TQBR',
      primary_market: 'shares', canonical_path: '/stocks/sber', is_active: true, short_name: 'Пример', display_name: 'Пример' },
    quote: { ...identity, instrument_id: 1, quote_id: 2, quote_time: observed, last_price: 101,
      previous_close: 99, source: 'moex', quality: 'ok', freshness: 'live', delay_minutes: 15 },
    asset_specific: asset, quality: { status: 'ok' }
  };
  const cells = ['Дата', 'Открытие', 'Максимум', 'Минимум', 'Закрытие', 'Изменение', 'Объём']
    .map((key, i) => '<td><span class="dt-label">' + key + '</span><span>' +
      ['29.02.2024', '98 ₽', '100 ₽', '95 ₽', '99 ₽', '—', '10'][i] + '</span></td>').join('');
  return '<script>self.__next_f.push([1,' + JSON.stringify(JSON.stringify({v})) + '])</script>' +
    '<table><caption class="dt-caption-hidden">SBER: цены по свечам графика (1 день)</caption>' +
    '<tbody class="dt-tbody"><tr>' + cells + '</tr></tbody></table>';
}

function brokerPage() {
  const symbol = { ticker: 'SBER', isin: 'RU0009029540', symbolType: 'Stock', currency: 'RUB',
    classCode: 'TQBR', bcsClassCode: 'TQBR', exchange: 'moex', exchangeShowName: 'Московская биржа',
    isOTC: false, noTrade: false, showName: 'Пример' };
  const time = today + 'T00:05:00+03:00';
  const card = { symbol, instrumentStatus: 'DealerTrading', prices: {last: {value: 111, currency: 'RUB'}},
    historicalPrices: [{ amount: 111, time, unixtime: Date.parse(time) / 1000 }] };
  const stores = { router: {currentRoute: {actualPath: '/invest/stocks/SBER/', params: {ticker: 'SBER'}}},
    investSecurity: {SBER: card} };
  return '<script id="__TRAMVAI_STATE__" type="application/json">' + JSON.stringify({stores}) + '</script>';
}

test('Moscow trading day applies to bonds and Russian equities across leap day and midnight', async t => {
  const { marketDay, calls, snapshot } = await client(t, () => 0);
  for (const market of ['moex', 'bonds']) {
    assert.equal(marketDay(market, Date.parse('2024-02-29T20:59:59Z')), prior);
    assert.equal(marketDay(market, Date.parse('2024-02-29T21:00:00Z')), today);
    assert.equal(marketDay(market), today);
  }
  assert.equal(marketDay('us'), prior);
  await assert.rejects(snapshot({ ...request, tradeDate: '2024-03-02' }), /Будущие/);
  assert.deepEqual(calls, []);
});

test('native network status 0 falls back once, shares the page across lookup and quote, then retries ISS', async t => {
  const { snapshot, calls, advance } = await client(t, url => url.startsWith(iss) ? 0 : almanacPage());
  const result = await snapshot(request);
  assert.equal(result.stock.price, 101);
  assert.equal(result.stock.priceDate, today);
  assert.equal(result.stock.tradeTime, '00:05:00');
  assert.match(result.stock.priceSource, /TradeAlmanac.*TQBR/);
  assert.deepEqual(result.charts[2].points.map(p => p.close), [99, 101]);
  const searchURL = calls[0];
  assert.ok(searchURL.startsWith(iss + 'securities.json?'));
  assert.equal(new URL(searchURL).searchParams.get('q'), 'SBER');
  assert.deepEqual(calls, [searchURL, history]);
  advance(19999);
  await snapshot(request);
  assert.deepEqual(calls, [searchURL, history]);
  advance(1);
  await snapshot(request);
  assert.deepEqual(calls, [searchURL, history, searchURL]);
  advance(40001);
  await snapshot(request);
  assert.deepEqual(calls, [searchURL, history, searchURL, searchURL, history]);
});

test('ISS 503 and an unavailable history page on the current day lead to a labeled broker quote', async t => {
  const { snapshot, calls } = await client(t, url => url === broker ? brokerPage() : 503);
  const result = await snapshot({...request, selectedSecid: 'SBER', selectedBoard: 'TQBR', selectedISIN: 'RU0009029540'});
  assert.equal(result.stock.price, 111);
  assert.equal(result.stock.tradeTime, null);
  assert.match(result.stock.priceSource, /Т-Инвестиции/);
  assert.match(result.stock.dataDelayNote, /DealerTrading/);
  assert.ok(calls[0].startsWith(iss + 'history/'));
  assert.deepEqual(calls.slice(1), [history, broker]);
});

test('historical lookup selects a closing price only and never substitutes a current broker price', async t => {
  const { snapshot, calls } = await client(t, url => url.startsWith(iss) ? 502 : url === broker ? brokerPage() : almanacPage());
  const result = await snapshot({...request, tradeDate: prior});
  assert.equal(result.stock.priceDate, prior);
  assert.equal(result.stock.price, 99);
  assert.equal(result.stock.tradeTime, null);
  assert.deepEqual(result.charts[2].points.map(p => p.date), [prior]);
  await assert.rejects(snapshot({...request, tradeDate: '2024-01-31'}), /истории/);
  assert.equal(calls.includes(broker), false);
  assert.deepEqual(calls.slice(1), [history]);
});

test('ISS 4xx including 429, malformed successful responses and non-transport errors never trigger reserves', async t => {
  let response;
  const { snapshot, calls } = await client(t, () => {
    if (response instanceof Error) throw response;
    return response;
  });
  for (response of [400, 403, 404, 429, 'bad JSON', {securities: {columns: '', data: []}}, new Error('host rejected')]) {
    const count = calls.length;
    await assert.rejects(snapshot(request));
    assert.equal(calls.length, count + 1);
    assert.ok(calls.at(-1).startsWith(iss));
  }
});

test('cancellation before ISS, during ISS and during a public request stops the chain', async t => {
  let stopAt;
  let controller;
  const { snapshot, calls } = await client(t, url => {
    if (url.startsWith(stopAt)) controller.abort();
    return 0;
  });
  for (stopAt of ['', iss, history]) {
    controller = new AbortController();
    if (!stopAt) controller.abort();
    calls.length = 0;
    await assert.rejects(snapshot(request, controller.signal), /отмен/);
    assert.equal(calls.length, !stopAt ? 0 : stopAt === iss ? 1 : 2);
    assert.equal(calls.includes(broker), false);
  }
});

test('known OFZ numbers resolve locally and name search uses a fixed directory URL for one hour', async t => {
  const { search, calls, advance } = await client(t, url => url.startsWith(iss) ? 0 :
    '<a href="/forum/SBER" title="Форум акций Сбербанк">Сбербанк</a>');
  const [bond] = await search('bonds', 'ОФЗ 26238', 'quotes');
  assert.equal(bond.secid, 'SU26238RMFS4');
  assert.equal(bond.isin, 'RU000A1038V6');
  assert.equal(calls.length, 1);
  for (const elapsed of [0, 3599999, 1]) {
    advance(elapsed);
    const [hit] = await search('moex', 'Сбер', 'quotes');
    assert.equal(hit.secid, 'SBER');
  }
  assert.deepEqual(calls.filter(url => !url.startsWith(iss)), [directory, directory]);
});

test('invalid security codes cannot alter the public URL or send a non-market query', async () => {
  const calls = [];
  const service = publicMarket(async url => calls.push(url));
  for (const code of ['../SBER', 'TEST?x=3', 'TEST#1', 'AA BB', 'SK-TEST', 'OC_SK_TEST', 'XAI-TEST', 'GHP_TEST', 'A'.repeat(25)])
    await assert.rejects(service.quote({code, market:'moex', today, end:today}), /код/);
  await assert.rejects(service.quote({code:'TEST', market:'us', today, end:today}), /код/);
  assert.deepEqual(calls, []);
});

test('manual connectivity check reopens ISS during cooldown and identifies a verified reserve quote', async t => {
  const { search, checkSources, calls } = await client(t, url => {
    if (url.startsWith(iss)) return 500;
    if (url === history) return almanacPage();
    return {chart:{result:[{meta:{symbol:'AAPL'}}]}};
  });
  await search('bonds', '26238', 'quotes');
  assert.match(await checkSources(), /MOEX ISS.*SBER.*TradeAlmanac/);
  assert.equal(calls.filter(url => url.startsWith(iss)).length, 2);
  assert.ok(calls.some(url => url.startsWith(iss + 'index.json?')));
  assert.equal(calls.filter(url => url === history).length, 1);
});

test('temporary HTTP 200 error pages do not poison the current snapshot cache', async t => {
  let recovered = false;
  const { snapshot, calls } = await client(t, url => {
    if (url.startsWith(iss)) return 0;
    if (!recovered || url === history) return '<html>Unavailable</html>';
    return brokerPage();
  });
  const selected = { ...request, selectedSecid: 'SBER', selectedBoard: 'TQBR' };
  await assert.rejects(snapshot(selected), /не подтвердили/);
  recovered = true;
  assert.equal((await snapshot(selected)).stock.price, 111);
  assert.deepEqual(calls.slice(1), [history, broker, history, broker]);
});

test('stopping a reserve request prevents a late response from entering the cache', async t => {
  const controller = new AbortController();
  let stopped = false;
  const { snapshot, calls } = await client(t, url => {
    if (url.startsWith(iss)) return 0;
    if (!stopped) {
      stopped = true;
      controller.abort();
    }
    return almanacPage();
  });
  await assert.rejects(snapshot(request, controller.signal), /отмен/);
  assert.equal((await snapshot(request)).stock.price, 101);
  assert.deepEqual(calls.slice(1), [history, history]);
});

test('automatic lookup and quote reuse one broker card and do not retry the failed first reserve', async t => {
  let available = false;
  const { snapshot, calls, advance } = await client(t, url => {
    if (url.startsWith(iss)) return 503;
    if (url === history) return available ? almanacPage() : 503;
    return brokerPage();
  });
  assert.equal((await snapshot(request)).stock.price, 111);
  assert.ok(calls[0].startsWith(iss + 'securities.json?'));
  assert.deepEqual(calls.slice(1), [history, broker]);
  advance(19999);
  assert.equal((await snapshot(request)).stock.price, 111);
  assert.deepEqual(calls.slice(1), [history, broker]);
  available = true;
  const historical = await snapshot({ ...request, tradeDate: prior });
  assert.equal(historical.stock.priceDate, prior);
  assert.equal(historical.stock.price, 99);
  assert.deepEqual(calls.slice(1), [history, broker, history]);
  advance(40001);
  assert.equal((await snapshot(request)).stock.price, 101);
  assert.equal(calls.filter(url => url === broker).length, 1);
});

test('cached broker cards are checked against the selected board and ISIN on every request', async t => {
  const { snapshot } = await client(t, url => url === broker ? brokerPage() : 503);
  const selected = { ...request, selectedSecid: 'SBER', selectedBoard: 'TQBR', selectedISIN: 'RU0009029540' };
  for (const mismatch of [{ selectedBoard: 'TQOB' }, { selectedISIN: 'RU0009029557' }]) {
    assert.equal((await snapshot(selected)).stock.price, 111);
    await assert.rejects(snapshot({ ...selected, ...mismatch }), /не подтвердили/);
  }
});

test('a broker quote that no longer has a recent observation cannot be replayed from memory', async () => {
  const service = publicMarket(async url => url === broker ? brokerPage() : '<html>Unavailable</html>');
  const options = {code:'SBER', market:'moex', board:'TQBR', today, end:today};
  assert.equal((await service.quote(options)).stock.price, 111);
  await assert.rejects(service.quote({ ...options, end:'2024-03-09', today:'2024-03-09' }), /не подтвердили/);
});

test('history recovers on immediate retry in the same window after an invalid HTTP 200 response', async t => {
  let ready = false;
  const {snapshot, calls} = await client(t, url =>
    url.startsWith(iss) ? 0 : ready ? almanacPage() : '<html>Temporary service page</html>');
  const query = {...request, tradeDate:prior};
  await assert.rejects(snapshot(query), /истории/);
  ready = true;
  const {stock} = await snapshot(query);
  assert.equal(stock.priceDate, prior);
  assert.equal(stock.price, 99);
  assert.deepEqual(calls.slice(1), [history, history]);
});
