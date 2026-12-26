// Anonymous market pages. Never forward ISS query strings, model headers or free-form searches.
import { parseAlmanac } from './almanac.js';
import { parseBroker, ofzHits, directoryHits } from './broker.js';

const validCode = code => typeof code === 'string' && /^[A-Z0-9][A-Z0-9_.-]{0,23}$/.test(code)
  && !/^(?:SK-|XAI-|OC_SK_|GHP_|GITHUB_PAT_)/.test(code);
function guard(signal) {
  if (signal?.aborted) throw new Error('Запрос отменён.');
}
function cancelled(error, signal) {
  guard(signal);
  if (error?.name === 'AbortError') throw error;
}

// The cache is specific to the market client. Keep only a few pages in memory.
export function publicMarket(read) {
  const cache = new Map();
  async function page(url, signal, ttl = 60_000) {
    guard(signal);
    const now = performance.now();
    for (const [key, value] of cache) if (value.until <= now) cache.delete(key);
    if (cache.has(url)) return cache.get(url).body;
    const body = await read(url, signal, 'text/html');
    guard(signal);
    if (!body || typeof body !== 'string' || body.length > 8388608)
      throw new Error('Нет данных по инструменту.');
    if (cache.size >= 8) cache.delete(cache.keys().next().value);
    cache.set(url, {body, until: now + ttl});
    return body;
  }

  async function quote(options, signal) {
    guard(signal);
    const {code, market, end, today} = options;
    if (!validCode(code) || !['moex','bonds'].includes(market)) throw new Error('Проверьте код российской бумаги.');
    const type = market === 'moex' ? 'stocks' : 'bonds';
    const card = 'https://www.tbank.ru/invest/' + type + '/' + code + '/';
    // A lookup followed by a quote is one user action. Revalidate the selected
    // board and ISIN, without retrying a provider that just failed.
    const recent = cache.get(card);
    if (end === today && recent?.until > performance.now()) {
      try { return parseBroker(recent.body, options); }
      catch { cache.delete(card); }
    }
    const history = 'https://tradealmanac.com/ru/markets/ru/' + type + '/' + code.toLowerCase() + '/history';
    try {
      return parseAlmanac(await page(history, signal), options);
    } catch (error) {
      cancelled(error, signal);
      cache.delete(history);
      if (end !== today)
        throw new Error('Нет подтверждённой истории ' + code + ' на выбранную дату. Текущая цена не подставлена.');
    }
    try {
      return parseBroker(await page(card, signal), options);
    } catch (error) {
      cancelled(error, signal);
      cache.delete(card);
      throw new Error('Нет проверенной котировки ' + code + '. MOEX ISS недоступен, резервные источники не подтвердили бумагу или цену.');
    }
  }

  async function lookup(market, query, issue, end, today, signal) {
    guard(signal);
    if (query.length < 2 || query.length > 120 || !['moex','bonds'].includes(market)) return [];
    if (market === 'bonds') {
      const matches = ofzHits(query, issue);
      if (matches.length) return matches;
    }
    if (!issue && validCode(query) && !(market === 'moex' && query.length === 12))
      return [(await quote({code:query, market, end, today}, signal)).hit];
    const category = market === 'moex' ? 'shares' : (issue || query.startsWith('ОФЗ') ? 'ofz' : 'bonds');
    const data = await page('https://smart-lab.ru/q/' + category + '/', signal, 3600000);
    const hits = directoryHits(data, market, query, issue);
    if (!hits.length) throw new Error('ISS недоступен. Введите точный торговый код бумаги.');
    return hits.slice(0, 50);
  }
  return {quote, lookup};
}
