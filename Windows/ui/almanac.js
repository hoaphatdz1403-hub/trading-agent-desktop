// Read a single public TradeAlmanac history page as text. Never run its scripts.
const badProfile = 'Не удалось сверить профиль инструмента TradeAlmanac.';
const badHistory = 'Не удалось сверить дневные свечи TradeAlmanac.';
const badDate = 'Некорректная дата или время котировки TradeAlmanac.';
const positive = n => Number.isFinite(n) && n > 0;
const present = s => typeof s === 'string' && !!s.trim();
const percent = n => n == null ? null : n * 100;
const boards = new Map([
  ['TQBR', ['equity_common', 'equity_preferred']],
  ['TQOB', ['bond_government']],
  ['TQCB', ['bond_corporate', 'bond_municipal', 'bond_regional']]
]);

function check(ok, message = badProfile) {
  if (!ok) throw new Error(message);
}

function validDay(value) {
  if (typeof value !== 'string' || !/^\d{4}-\d\d-\d\d$/.test(value) || value.startsWith('0000')) return false;
  const ms = Date.parse(value);
  return Number.isFinite(ms) && new Date(ms).toISOString().startsWith(value);
}

const moscow = new Intl.DateTimeFormat('sv-SE', {
  timeZone: 'Europe/Moscow', year: 'numeric', month: '2-digit', day: '2-digit',
  hour: '2-digit', minute: '2-digit', second: '2-digit', hourCycle: 'h23'
});

function timestamp(value) {
  check(typeof value === 'string' && validDay(value.slice(0, 10)) &&
    /^\d{4}-\d\d-\d\dT(?:[01]\d|2[0-3]):[0-5]\d:[0-5]\d(?:\.\d+)?(?:Z|[+-](?:0\d|1[0-4]):[0-5]\d)$/.test(value), badDate);
  const ms = Date.parse(value);
  check(Number.isFinite(ms) && ms <= Date.now(), badDate);
  return ms;
}

function validISIN(isin) {
  if (typeof isin !== 'string' || !/^[A-Z]{2}[A-Z0-9]{9}[0-9]$/.test(isin)) return false;
  // ISO 6166 check digit, with the letters expanded to 10..35.
  const digits = isin.replace(/[A-Z]/g, s => String(s.charCodeAt(0) - 55));
  let sum = 0;
  for (let i = 0; i < digits.length; i++) {
    const n = Number(digits[digits.length - 1 - i]) * (i % 2 ? 2 : 1);
    sum += n > 9 ? n - 9 : n;
  }
  return sum % 10 === 0;
}

function profileFromPage(html) {
  const prefix = String.raw`\"v\":`;
  const marker = prefix + String.raw`{\"instrument\":{\"id\":`;
  const pos = html.indexOf(marker);
  check(pos >= 0 && html.lastIndexOf(marker) === pos);
  const start = pos + prefix.length;
  const end = html.indexOf('"])</script>', start);
  check(end > start && end - start <= 262144);
  // The embedded JSON is itself a string in a script payload. Only the balanced
  // profile object belongs to this instrument. Quoted braces can occur in names.
  try {
    const decoded = JSON.parse('"' + html.slice(start, end) + '"');
    let depth = 0, quoted = false;
    for (let i = 0; i < decoded.length; i++) {
      const ch = decoded[i];
      if (quoted && ch === '\\') { i++; continue; }
      if (ch === '"') quoted = !quoted;
      if (quoted) continue;
      if (ch === '{') depth++;
      if (ch === '}' && --depth === 0) return JSON.parse(decoded.slice(0, i + 1));
    }
  } catch { /* Drop malformed input rather than including page text in errors. */ }
  throw new Error(badProfile);
}

function candlePrice(text, unit) {
  check(text.endsWith(unit), badHistory);
  const raw = text.slice(0, -1).trim();
  check(/^(?:\d+|\d{1,3}(?:[ \u00a0\u202f]\d{3})+)(?:,\d+)?$/.test(raw), badHistory);
  const value = Number(raw.replace(/\s/g, '').replace(',', '.'));
  check(positive(value), badHistory);
  return value;
}

function dailyBars(html, code, unit, today) {
  const caption = `<caption class="dt-caption-hidden">${code}: цены по свечам графика (1 день)</caption>`;
  const pos = html.indexOf(caption);
  check(pos >= 0 && html.lastIndexOf(caption) === pos, badHistory);
  const start = pos + caption.length;
  const end = html.indexOf('</table>', start);
  const marker = '<tbody class="dt-tbody">';
  const body = html.indexOf(marker, start);
  const finish = html.indexOf('</tbody>', body);
  check(body >= start && finish > body && end > finish, badHistory);
  const rows = html.slice(body + marker.length, finish).split('</tr>');
  check(rows.length > 1 && rows.pop().trim() === '', badHistory);
  const history = [];
  for (const row of rows) {
    const cells = row.split('class="dt-label">');
    check(cells.length === 8, badHistory);
    function field(index, name) {
      const prefix = name + '</span><span>';
      const cell = cells[index];
      const cut = cell.lastIndexOf('</span>');
      check(cell.startsWith(prefix) && cut >= prefix.length, badHistory);
      return cell.slice(prefix.length, cut);
    }
    const rawDate = field(1, 'Дата');
    check(/^\d\d\.\d\d\.\d{4}$/.test(rawDate), badHistory);
    const date = rawDate.split('.').reverse().join('-');
    check(validDay(date) && date <= today && (!history.length || history.at(-1).date > date), badHistory);
    const open = candlePrice(field(2, 'Открытие'), unit);
    const high = candlePrice(field(3, 'Максимум'), unit);
    const low = candlePrice(field(4, 'Минимум'), unit);
    const close = candlePrice(field(5, 'Закрытие'), unit);
    check(low <= Math.min(open, close) && high >= Math.max(open, close), badHistory);
    history.push({ date, close, yield: null });
  }
  return history.reverse();
}

function checkTerms(terms, instrument, quoteDay) {
  const b = terms;
  check(b.source === 'moex' && b.quality === 'ok' && ['RUB', 'SUR'].includes(b.face_currency) &&
    positive(b.face_value) && b.face_value === instrument.face_value &&
    (b.maturity_date ?? null) === (instrument.maturity_date ?? null) &&
    (b.maturity_date == null || b.maturity_date >= quoteDay) &&
    [b.maturity_date, b.next_coupon_date, b.offer_date].every(d => d == null || validDay(d)) &&
    [b.accrued_coupon_income, b.coupon_rate, b.coupon_value, b.modified_duration, instrument.coupon_rate]
      .every(n => n == null || (Number.isFinite(n) && n >= 0)) &&
    [b.coupon_rate, b.yield_to_maturity].every(n => n == null || (Number.isFinite(n) && Number.isFinite(n * 100))));
  if (b.coupon_rate != null && instrument.coupon_rate != null)
    check(Math.abs(b.coupon_rate * 100 - instrument.coupon_rate) <= 0.0001);
}

export function parseAlmanac(html, { code, market, board, isin, today = moscow.format().slice(0, 10), end = today }) {
  check(typeof html === 'string' && html.length <= 8388608 && ['moex', 'bonds'].includes(market) &&
    typeof code === 'string' && /^[A-Z0-9][A-Z0-9_.-]{0,31}$/.test(code));
  const { instrument: i, quote: q, asset_specific: asset, quality, issuer } = profileFromPage(html);
  const bonds = market === 'bonds';
  const path = `/${bonds ? 'bonds' : 'stocks'}/${code.toLowerCase()}`;
  check(i && q && asset && present(quality?.status) && present(q.freshness) &&
    Number.isSafeInteger(i.id) && i.id > 0 && q.instrument_id === i.id &&
    Number.isSafeInteger(q.quote_id) && q.quote_id > 0 &&
    i.ticker === code && i.secid === code && q.ticker === code && q.secid === code &&
    validISIN(i.isin) && (isin == null || isin === i.isin) && (!bonds || !code.startsWith('RU') || i.isin === code) &&
    i.canonical_path === path && i.is_active === true && present(i.short_name) && present(i.display_name) &&
    (i.source == null || i.source.source === 'moex') &&
    (issuer == null || present(issuer.display_name)) &&
    i.asset_class === (bonds ? 'bond' : 'stock') && i.asset_class === asset.asset_class &&
    i.instrument_type === asset.instrument_type && boards.get(i.board)?.includes(i.instrument_type) &&
    i.market === (bonds ? 'bonds' : 'shares') && i.primary_market === i.market && q.market === i.market &&
    i.primary_board === i.board && q.board === i.board && (board == null || i.board === board) &&
    bonds === (i.board !== 'TQBR') && bonds === (asset.bond != null) &&
    i.currency === 'RUB' && q.currency === i.currency && q.source === 'moex' && q.quality === 'ok' &&
    positive(q.last_price) && (q.previous_close == null || positive(q.previous_close)) &&
    Number.isSafeInteger(q.delay_minutes) && q.delay_minutes >= 0);
  const ms = timestamp(q.quote_time);
  const stamp = moscow.format(ms);
  const quoteDay = stamp.slice(0, 10);
  check(validDay(end) && validDay(today) && end <= today && quoteDay <= today &&
    (q.trade_date == null || q.trade_date === quoteDay), badDate);
  const hit = { secid: code, shortName: i.short_name, name: i.display_name, isin: i.isin,
    issuer: issuer?.display_name ?? null, board: i.board, traded: true };
  const historical = end < today;
  const earliest = Date.parse(end) - 7 * 86400000;
  // The current candle can still be forming. Include the quote once and never
  // use a current quote or current bond terms as a historical observation.
  const history = dailyBars(html, code, bonds ? '%' : '₽', today)
    .filter(p => p.date <= end && p.date < quoteDay);
  const terms = historical ? null : asset.bond;
  let note = 'Закрытие дневной свечи на выбранную дату или за ближайшую предыдущую сессию.';
  if (!historical) {
    check(Date.parse(quoteDay) >= earliest, 'Котировка TradeAlmanac старше семи дней.');
    note = `Указано время обновления котировки по Москве. Время сделки может отличаться. Задержка источника — ${q.delay_minutes} мин.`;
    if (q.freshness !== 'live' || quoteDay !== today || Date.now() - ms > 3600000)
      note = 'Снимок может быть устаревшим. ' + note;
    if (quality.status !== 'ok') note += ' Справочные данные профиля требуют проверки.';
    if (bonds) checkTerms(terms, i, quoteDay);
    history.push({ date: quoteDay, close: q.last_price, yield: percent(terms?.yield_to_maturity) });
  }
  const last = history.at(-1);
  check(last && Date.parse(last.date) >= earliest, 'В TradeAlmanac нет дневной цены в пределах семи дней до выбранной даты.');
  const common = {
    board: i.board, isin: i.isin, currency: i.currency, educational: false,
    priceDate: last.date, tradeTime: historical ? null : stamp.slice(-8),
    priceSource: `MOEX через TradeAlmanac · ${i.board} · ${historical ? 'закрытие дневной свечи' : 'last_price'}`,
    dataDelayNote: `${note}\nhttps://tradealmanac.com/ru/markets/ru${path}/history`
  };
  if (!bonds) {
    const stock = { ...common, symbol: code, name: hit.name, price: last.close,
      previousClose: (historical ? history.at(-2)?.close : q.previous_close) ?? null };
    return { hit, stock, bond: null, history };
  }
  const next = terms?.next_coupon_date;
  const bond = {
    ...common, secid: code, issuer: hit.issuer, shortName: hit.shortName, pricePercent: last.close,
    couponPercent: percent(terms?.coupon_rate), couponValue: terms?.coupon_value ?? null,
    nextCoupon: next && next >= last.date && (!terms.maturity_date || next <= terms.maturity_date) ? next : null,
    maturity: terms?.maturity_date ?? null, offerDate: terms?.offer_date ?? null,
    modifiedDuration: terms?.modified_duration ?? null, faceValue: terms?.face_value ?? null,
    yieldPercent: last.yield, yieldEvent: last.yield == null ? null : 'Доходность к погашению по данным TradeAlmanac',
    accruedInterest: terms?.accrued_coupon_income ?? null, settlementCurrency: terms ? 'RUB' : null
  };
  if (terms) {
    bond.cleanPrice = terms.face_value * (last.close / 100);
    check(positive(bond.cleanPrice));
    // The bond card may have been refreshed independently of the quote. Only
    // combine values when their Moscow calendar dates are explicitly aligned.
    if (terms.fetched_at != null) {
      const day = moscow.format(timestamp(terms.fetched_at)).slice(0, 10);
      if (last.yield != null) {
        bond.yieldDate = day;
        if (day !== last.date) last.yield = null;
      }
      if (bond.accruedInterest != null) {
        bond.accruedDate = day;
        if (day === last.date && day === end) {
          bond.dirtyPrice = bond.cleanPrice + bond.accruedInterest;
          check(positive(bond.dirtyPrice));
        }
      }
    }
  }
  return { hit, stock: null, bond, history };
}
