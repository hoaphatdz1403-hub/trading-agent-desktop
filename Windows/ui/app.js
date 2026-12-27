import {host} from './host.js';
import {exportReport} from './office.js';
import {quality, position, stageLine} from './quality.js';
import {supportsX, xProfile, xSummary} from './xsearch.js';
import {search, checkSources, marketDay} from './market.js';
import {providers, roles, profileFor, ratesFor, isLocal, validateProfile, estimate, estimateRoles,
  analyze, ask, revise, questionPlan, listModels, quota} from './engine.js';

// All provider responses, saved data and generated text enter the DOM as text nodes.
const $ = selector => document.querySelector(selector);
function el(tag, cls, ...children) {
  const node = document.createElement(tag);
  node.className = cls;
  node.append(...children.flat().filter(item => item != null && item !== false));
  return node;
}
const div = (cls, ...items) => el('div', cls, ...items);
const row = (...items) => div('row', ...items);
const stack = (...items) => div('stack', ...items);
const tight = (...items) => div('stack tight', ...items);
const box = (...items) => el('section', 'box stack', ...items);
const heading = title => el('h2', '', title);
const strong = text => el('strong', '', text);
const note = text => el('p', 'small', text);
const prose = text => el('p', 'prose', text);
const text = (cls, value) => el('span', cls, value);
const titleOf = id => roles.find(r => r.id === id)?.title || id;
const providerOf = p => providers.find(x => x.id === p.provider);
const displayName = p => providerOf(p).title + ' · ' + p.model;
const modes = {live:'Анализ с ИИ', quotes:'Котировки', demo:'Учебный'};
const markets = {us:'США', moex:'Мосбиржа', bonds:'Облигации'};
const examples = {us:'AAPL', moex:'SBER', bonds:'26238'};
const currentDay = () => marketDay(market);
const stamp = t => t ? new Date(t).toLocaleString('ru-RU', {dateStyle:'short',timeStyle:'short'}) : '';
const number = (v, digits=2, suffix='') => Number.isFinite(v) ?
  v.toLocaleString('ru-RU',{minimumFractionDigits:digits,maximumFractionDigits:digits}) + suffix : 'нет данных';
const price = v => v > 0 && v < .0001 ? '< $0.0001' : '$' + (v || 0).toFixed(v > 0 && v < 1 ? 4 : 2);
const summary = a => a.filter(Boolean).join(' · ');
function btn(label, action, cls='') {
  const b = el('button', cls, label);
  b.onclick = action;
  return b;
}
function input(value, label, type='text') {
  const field = el('input','');
  field.type = type;
  field.value = value ?? '';
  field.autocomplete = 'off';
  field.spellcheck = false;
  field.setAttribute('aria-label',label);
  return field;
}
function toggle(label, checked, change, disabled=false) {
  const c = input('',label,'checkbox');
  c.checked = checked;
  c.disabled = disabled;
  c.onchange = () => change(c.checked);
  return el('label','row',c,label);
}
function select(label, items, value, change) {
  const s = el('select','');
  s.setAttribute('aria-label',label);
  for (const [key,name] of items) s.add(new Option(name,key));
  s.value = value;
  s.onchange = () => change(s.value);
  return s;
}
function choices(items, value, change, cls='segments') {
  const group = div(cls);
  for (const [key,label] of items) {
    const b = btn(label, () => {
      for (const child of group.children) child.setAttribute('aria-pressed',child === b);
      change(key);
    });
    b.setAttribute('aria-pressed',key === value);
    group.append(b);
  }
  return group;
}
function svg(name, attributes, ...items) {
  const node = document.createElementNS('http://www.w3.org/2000/svg',name);
  for (const [key,value] of Object.entries(attributes)) node.setAttribute(key,value);
  node.append(...items);
  return node;
}
const icon = d => svg('svg',{viewBox:'0 0 20 20','aria-hidden':true},svg('path',{d}));
const field = (label, control) => el('label','field',label,control);
const details = (label, ...items) => el('details','', el('summary','',label), ...items);

let config, runs = [], report = null, hits = [], busy = false, controller = null;
let market = 'us', mode = 'quotes', format = '', page = 'Обзор', months = 12;
let canStopAnalysis = false, reportType = 'docx';
const allAnalysts = ['market','social','news','fundamentals'];
const defaults = () => ({analysts:allAnalysts.filter(id => market !== 'bonds' || id !== 'social'),
  debateRounds:1, riskRounds:1, webSearch:true});
let options = defaults(), budget = 0, question = {};
const primary = () => config.profiles.find(p => p.id === config.primaryID);
const profile = id => config.profiles.find(p => p.id === config.overrides[id]) || primary();
const dialog = $('#preferences');
const view = $('#view');
const ticker = $('#ticker');
const date = $('#date');
const picker = $('#hits');
const runButton = $('#run');
function notice(message, cls='', ...buttons) {
  const area = $('#notice');
  area.className = 'message ' + cls;
  area.hidden = !message;
  const close = btn('×', () => notice(), 'icon');
  close.setAttribute('aria-label','Скрыть сообщение');
  area.replaceChildren(div('',message),...buttons,close);
}
function warning(message) {
  $('#storage').hidden = false;
  $('#storage').textContent = message;
}
function setBusy(state, cancelable=false) {
  busy = state;
  for (const node of [$('#inputs'), $('aside'), view, picker]) node.inert = state;
  runButton.disabled = state && !cancelable;
  runButton.textContent = cancelable ? (canStopAnalysis ? 'Остановить анализ' : 'Отменить') : mode === 'quotes' ? 'Показать котировки' : 'Запустить анализ';
}
function dispatchError(error) {
  notice(error.message || String(error),'warning');
}
async function external(action,payload) {
  try { await host(action,payload); } catch (error) { dispatchError(error); }
}
function renderHistory() {
  const q = $('#filter').value.trim().toLowerCase();
  const rows = runs.filter(r => [r.request.ticker,r.request.selectedSecid,r.stock?.name,r.stock?.symbol,
    r.bond?.shortName,r.bond?.isin,r.stock?.isin,markets[r.request.market]].join(' ').toLowerCase().includes(q));
  $('#history').replaceChildren(...rows.map(r => {
    const name = r.bond?.shortName || r.stock?.symbol || r.request.ticker;
    const b = btn([el('strong','ellipsis',name),el('small','ellipsis',summary([stamp(r.createdAt).split(',')[0], ['failed','stopped'].includes(r.status) ? r.progress : modes[r.request.mode]]))],
      () => chooseReport(r),'list-option');
    b.title = summary([name,stamp(r.createdAt),r.request.tradeDate]);
    b.setAttribute('aria-pressed',r === report);
    return b;
  }));
  if (!rows.length) $('#history').append(note(q ? 'Совпадений нет' : 'Здесь появятся отчёты'));
}
async function download(ext,saveAs=false) {
  if (busy || !report) return;
  setBusy(true);
  notice('Сохраняю отчёт…');
  try {
    const path = await exportReport(report,ext,saveAs);
    if (path) notice(tight(strong('Отчёт сохранён'),text('small',path)),'success',
      btn('Открыть',() => external('openFile',{path})),btn('Показать в проводнике',() => external('reveal',{path})));
    else notice('Сохранение отменено. Файл не создан.');
  } catch (e) { notice(e.message + ' Попробуйте другую папку через «Сохранить как…».','warning'); }
  finally { setBusy(false); }
}
function renderExport() {
  const area = $('#export');
  if (report) {
    const saveAs = select('Сохранить как…',[['','Сохранить как…'],['docx','Word (.docx)…'],['xlsx','Excel (.xlsx)…']],'',
      ext => { saveAs.value=''; if(ext) download(ext,true); });
    area.replaceChildren(strong('Скачать отчёт'),row(...['docx','xlsx'].map(ext => {
      const b = btn([icon('M10 2v11m-5-5 5 5 5-5M3 15v2h14v-2'),ext.toUpperCase()],() => download(ext));
      b.id='export-'+ext;
      return b;
    })),note('Загрузки › Trading Agent'),saveAs);
  } else area.replaceChildren(strong('После анализа'),choices([['','На экране'],['docx','DOCX'],['xlsx','XLSX']],format,
    v => { format = v; renderExport(); }),note(format ? 'Файл сохранится в «Загрузки › Trading Agent».' : 'Готовый отчёт можно скачать из истории.'));
}
function request() {
  const item = hits[picker.value];
  return {...options, market, mode, ticker:ticker.value.trim(), tradeDate:date.value || null,
    analysts:mode === 'quotes' ? [] : options.analysts, webSearch:mode === 'live' && options.webSearch,
    selectedSecid:item?.secid, selectedBoard:item?.board, selectedIssuer:item?.issuer, selectedISIN:item?.isin,
    budgetUSD:mode === 'live' ? budget : 0};
}
function planned() {
  return roles.filter(r => r.id !== 'conductor' && (r.group !== 'Аналитики' ||
    (options.analysts.includes(r.id === 'sentiment' ? 'social' : r.id) &&
      !(r.id === 'news' && market === 'bonds' && !options.webSearch)))).map(r => r.id);
}
function issue(ids) {
  if (mode !== 'live') return;
  for (const p of new Set(ids.map(profile))) {
    if (isLocal(p)) continue;
    const provider = providerOf(p);
    if (!p.hasKey) return {label:'Добавьте ключ для ' + provider.title, p};
    if (provider.isSubscription) continue;
    if (p.inputRate == null || p.outputRate == null) return {label:'Укажите тариф для ' + p.model,p};
    if (!budget && (p.inputRate || p.outputRate)) return {label:'Задайте бюджет API',p};
  }
}
function displayEstimate() {
  const area = $('#estimate');
  if (mode !== 'live') {
    area.replaceChildren(note(mode === 'demo' ? 'Синтетические данные' : 'Биржевые данные без ИИ'));
    return;
  }
  const info = estimate(request(),config), n = Object.keys(config.overrides).length;
  const label = text('ellipsis',displayName(primary()));
  label.title = displayName(primary());
  area.replaceChildren(label);
  if (n) area.append(btn('Назначения по ролям · ' + n,() => settings('Модели по ролям'),'link'));
  const unit = div('row between','Цена запроса',strong(info.unit));
  unit.title = 'Пример для основной модели. 3 000 входных и 1 000 выходных токенов.';
  area.append(unit,note('До ' + info.calls + ' вызовов · ' + info.total));
  const x = xProfile(config);
  if (x) area.append(btn('X · ' + x.model + ' · сверх бюджета',() => settings('Источники'),'link warning'));
  const problem = issue(planned());
  if (problem) area.append(btn(problem.label,() => settings('Подключения',problem.p),'link'));
  else if (budget) area.append(note('Бюджет API · ' + price(budget)));
}
function render() {
  setBusy(false);
  $('#mode').value = mode;
  for (const b of $('#markets').children) b.setAttribute('aria-pressed',b.dataset.market === market);
  ticker.placeholder = market === 'bonds' ? 'Номер, код или ISIN' : 'Тикер, например ' + examples[market];
  date.classList.toggle('dated',!!date.value);
  picker.hidden = !!report || !hits.length;
  renderHistory();
  renderExport();
  displayEstimate();
  chartObserver.disconnect();
  view.replaceChildren(report ? reportView() : welcome());
}
function reset(keepHits=false) {
  if (!keepHits) { hits=[]; picker.replaceChildren(); }
  report = null;
  notice();
  render();
}
function setMarket(id) {
  if (market !== id) {
    market=id;
    options.analysts=defaults().analysts;
    ticker.value=examples[id];
    reset();
  }
}
function newRun() {
  date.value = ticker.value = format = '';
  options = defaults();
  reset();
  ticker.focus();
}
function chooseReport(r, paint=true) {
  const q = r.request;
  market = q.market;
  mode = q.mode;
  ticker.value = q.selectedSecid || q.ticker;
  date.value = q.tradeDate || '';
  options = mode === 'quotes' ? defaults() : {analysts:[...q.analysts], debateRounds:q.debateRounds, riskRounds:q.riskRounds,
    webSearch:mode === 'demo' || q.webSearch};
  hits = [];
  picker.replaceChildren();
  format = '';
  report = r;
  page = 'Обзор';
  const active = r.agents.filter(a => a.status === 'готово').map(a => a.role);
  const selected = active.filter(id => ['market','fundamentals'].includes(id));
  question = {text:'',mode:'roles',roles:selected.length ? selected : active.slice(0,1),includeConductor:false};
  notice();
  if (paint) render();
}
function editRun() {
  if (!report || busy) return;
  const q = report.request;
  chooseReport(report,false);
  const item = report.bond || report.stock;
  // Keep the exact listing/board, but never restore historical spending consent.
  hits = [{ secid:item.secid || item.symbol, board:item.board, shortName:item.shortName || item.name,
    isin:item.isin, issuer:item.issuer }];
  ticker.value = hits[0].secid || q.ticker;
  picker.replaceChildren(new Option(summary([hits[0].shortName,hits[0].secid,hits[0].board]),'0'));
  reset(true);
  notice('Параметры скопированы. Проверьте дату, текущие модели и бюджет. Исходный отчёт сохранён.');
  settings('Анализ');
}
function welcome() {
  const demo = mode === 'demo';
  const intro = div('start',
    text('caption blue', modes[mode]),
    el('h1','',mode === 'quotes' ? 'Котировки и графики' : 'Анализ акций и облигаций'),
    el('p','muted',demo ? 'Выберите пример для разбора без подключения к интернету. Все цены и ответы агентов учебные.' :
      'Введите тикер, номер ОФЗ или ISIN. Для поиска по названию нажмите лупу. Без даты вы получите последние доступные котировки.'),
    div('examples',...['bonds','moex','us'].map(id => btn([
      div('row between',text('small',markets[id]),icon('M4 16 15 5M5 5h10v10')),
      strong(id === 'bonds' ? 'ОФЗ 26238' : id === 'moex' ? 'Сбербанк · SBER' : 'Apple · AAPL')
    ],() => {
      setMarket(id);
      ticker.value = examples[id];
      date.value = '';
      reset();
      if (demo) execute('run'); else ticker.focus();
    }))));
  if (mode === 'live') {
    const problem = issue(planned());
    intro.append(div('row box between',tight(strong(problem?.label || displayName(primary())),
      el('p','muted', problem ? 'Для работы без ключа выберите слева «Котировки» или «Учебный».' :
        'По умолчанию все агенты используют основную модель. Для отдельных ролей можно выбрать другие подключения.')),
      btn('Модели и API',() => settings('Подключения',problem?.p),'primary')));
  }
  if (!demo) intro.append(note('Россия · MOEX ISS с задержкой     /     США · Yahoo Finance'),
    note('Поиск и запрос цен передают код или название бумаги источникам данных. При сбое биржи возможны запросы к TradeAlmanac и Т-Инвестициям.'));
  if (mode === 'live') intro.append(note('Ответы создаёт ИИ. Облачные API и подписки оплачиваются отдельно. Не отправляйте личные данные и ключи в вопросах.'));
  return intro;
}

async function resolve(signal) {
  const results = await search(market,ticker.value.trim(),mode,signal,date.value || null);
  signal.throwIfAborted();
  if (!results.length) throw new Error(mode === 'demo' ? 'Выберите один из учебных примеров.' : 'Инструмент не найден. Проверьте код и рынок.');
  hits = results;
  picker.replaceChildren(new Option('Выберите инструмент',''),...hits.map((h,i) =>
    new Option(summary([h.shortName,h.secid,h.isin,h.board]),i)));
  const symbol = ticker.value.trim().toUpperCase();
  const code = market === 'moex' ? symbol.replace(/\.ME$/,'') : symbol;
  const exact = hits.filter(h => [h.secid,h.isin].some(v => v?.toUpperCase() === code));
  if (hits.length === 1 || exact.length === 1) picker.value = hits.indexOf(exact[0] || hits[0]);
}
async function cancel() {
  const active = controller;
  if (!active || active.signal.aborted || $('#confirm').open) return;
  if (canStopAnalysis && !await confirmAction('Остановить анализ?',
      ticker.value.trim() + ' · Уже полученные материалы останутся в истории. Провайдер может списать оплату за отправленные запросы.', 'Остановить')) return;
  if (controller !== active) return;
  active.abort();
  runButton.disabled = true;
  host('cancel').catch(() => {});
}
async function execute(action) {
  if (busy || dialog.open || $('#confirm').open) return;
  const fresh = action === 'search' || action === 'run';
  if (fresh && !ticker.value.trim()) { notice('Введите тикер или код инструмента.','warning'); ticker.focus(); return; }
  date.max = currentDay();
  if (fresh && !date.reportValidity()) return;
  if (action !== 'search') {
    const ids = fresh ? planned() : action === 'ask' ? questionPlan(report,question).recipients : ['portfolio_manager'];
    const problem = issue(ids);
    if (problem) { settings('Подключения',problem.p); feedback(problem.label,'warning'); return; }
    if (mode === 'live') {
      const targets = ids.map(profile);
      if (fresh && xProfile(config)) targets.push(xProfile(config));
      const remote = [...new Set(targets.filter(p => !isLocal(p)).map(p => new URL(p.baseURL).host))];
      if (remote.length && !await confirmAction('Передать данные облачным моделям?',
          'Получатели — ' + remote.join(', ') + '. Для этого действия им могут понадобиться данные бумаги, выдержки из источников, ваш вопрос и ответы других ролей. Возможны списания по тарифу API. Чтобы работать без облачных моделей, отмените действие и выберите локальные модели для всех ролей, отключив поиск в X.',
          'Продолжить')) return;
    }
  }
  if (fresh) reset(action !== 'search');
  controller = new AbortController();
  const {signal} = controller;
  canStopAnalysis = action === 'run' && mode === 'live';
  setBusy(true,true);
  let count = 0, cost = 0;
  const running = action === 'run';
  const meter = el('progress','');
  const phase = heading('');
  const spending = text('blue','');
  if (running) {
    const live = mode === 'live';
    const info = estimate(request(),config);
    const labels = live ? [...new Set(planned().map(id => displayName(profile(id))))] : [];
    meter.setAttribute('aria-label','Ход анализа');
    meter.max = Math.max(1,info.calls);
    const progressView = div('start stack',text('caption blue',modes[mode]),
      el('h1','',summary([ticker.value.trim(),markets[market]])),
      box(div('row between wrap',phase,spending),meter,
        live && note(summary(['До ' + info.calls + ' вызовов',info.total])),
        live && xProfile(config) && text('small warning','Дополнительно один поиск X · ' + xProfile(config).model + ' · сверх бюджета')),
      live && text('caption','Модели прогона'),live && text('muted',labels.join(', ')));
    progressView.setAttribute('role','status');
    view.inert = false;
    view.replaceChildren(progressView);
  }
  function progress(message,amount, calls) {
    if (signal.aborted) return;
    cost = amount ?? cost;
    count = calls ?? count;
    if (running) {
      phase.textContent = message;
      spending.textContent = summary([count && 'Вызовов API · ' + count,cost && price(cost)]);
      if (count) meter.value = count;
    } else notice(summary([message,count && 'Вызовов · ' + count,cost && price(cost)]));
  }
  progress({search:'Поиск инструмента…',run:'Загрузка данных…',ask:'Готовим ответ…',revise:'Пересчёт вердикта…'}[action]);
  let auto = '';
  try {
    if (fresh) {
      if (!hits.length && (action === 'search' || market !== 'us' || mode === 'demo')) await resolve(signal);
      signal.throwIfAborted();
      if (hits.length && !hits[picker.value]) { notice('Выберите инструмент из списка.'); return; }
      if (action === 'search') { notice(); return; }
    }
    let updated;
    try {
      updated = fresh ? await analyze(request(),config,progress,signal) :
        action === 'ask' ? await ask(report,{...question,text:question.text.trim(),budgetUSD:budget},config,progress,signal) :
          await revise(report,budget,config,progress,signal);
      signal.throwIfAborted();
    } catch (error) {
      if (!fresh || !error.partialRun) throw error;
      updated = error.partialRun;
    }
    controller = null;
    setBusy(true);
    try { await host('save',{run:updated}); }
    catch (error) { warning('Не удалось записать отчёт на диск. До закрытия приложения он доступен в памяти. ' + error.message); }
    const index = runs.findIndex(r => r.id === updated.id);
    if (index < 0) runs.unshift(updated); else runs[index] = updated;
    if (fresh) {
      auto = updated.status === 'completed' ? format : '';
      $('#filter').value = '';
      chooseReport(updated,false);
      if (updated.status !== 'completed') notice(summary([updated.progress,updated.error,updated.aiStatus]),'warning');
    } else {
      report = updated;
      if (action === 'ask') question.text = '';
      notice();
    }
  } catch (e) {
    notice(summary([signal.aborted ? 'Запрос отменён.' : e.message, count && 'Вызовов до остановки · ' + count, cost && price(cost)]),'warning');
  } finally {
    if (canStopAnalysis && $('#confirm').open) $('#confirm').close();
    canStopAnalysis = false;
    controller = null;
    render();
  }
  if (auto) await download(auto);
}

// Reports use their saved snapshot. Only explicit questions, revisions or a new run invoke the engine.
function go(name) {
  page = name;
  chartObserver.disconnect();
  view.replaceChildren(reportView());
}
function reportView() {
  const {request:q,bond,stock,agents,questions,callLog,estimatedCostUSD:cost} = report;
  const quote = mode === 'quotes';
  const subs = callLog.some(c => c.subscription);
  const day = q.tradeDate || (bond || stock)?.priceDate || report.createdAt.slice(0,10);
  const name = summary([bond?.shortName || stock?.name || q.ticker,markets[market]]);
  const header = div('report-header',tight(el('h1','',name),
    note(summary(['Дата анализа ' + day, !quote && ('дебаты ' + q.debateRounds + ', риск ' + q.riskRounds), stamp(report.createdAt)])),
    report.educational ? text('small warning','Учебный отчёт · синтетические данные, без вызовов ИИ') : note(report.aiStatus)));
  if (!quote) header.append(btn([strong(subs ? 'По подписке' : price(cost)),
    subs ? (cost ? note('Вне подписки · ' + price(cost)) : null) : note(q.budgetUSD ? 'Ориентир ' + price(q.budgetUSD) : 'Оценка расхода'),
    text('small blue','Вызовов · ' + callLog.length),
    report.xReview?.attemptedAt && text('small warning','+ X · ' + (report.xReview.costUSD == null ? 'цена неизвестна' : price(report.xReview.costUSD)))],() => go('Расходы'),'flat'));
  const tabs = {'Обзор':overview,'Агенты':agentView,'Вопросы':questionView,'Источники':sourceView,'Расходы':costView};
  const keys = quote ? ['Обзор','Источники'] : Object.keys(tabs).filter(key => key !== 'Вопросы' || report.status === 'completed');
  const count = {'Агенты':agents.length,'Вопросы':questions.length};
  return div('report',header,choices(keys.map(key => [key,[key,count[key] ? text('',count[key]) : null]]),page,go,'tabs'),
    div('page stack',tabs[page]()));
}
const metric = (label,value,cls='') => tight(note(label),el('strong',cls,value));
function quotes() {
  const {stock:s,bond:b} = report, f = b || s;
  const unit = f.currency ? ' ' + f.currency : '';
  const settlement = b?.settlementCurrency ? ' ' + b.settlementCurrency : '';
  const change = s?.previousClose > 0 && Number.isFinite(s.price) ? (s.price/s.previousClose-1)*100 : null;
  const values = b ? [
    metric('Цена от номинала',number(b.pricePercent,3,'%')),
    metric('Доходность',number(b.yieldPercent,3,'%')),metric('Ставка купона',number(b.couponPercent,2,'%'))
  ] : [metric(s.symbol,number(s.price,2,unit)),metric('Пред. закрытие',number(s.previousClose,2,unit)),
    metric('Изменение',(change > 0 ? '+' : '') + number(change,2,'%'),change > 0 ? 'success' : change < 0 ? 'danger' : '')];
  const area = box(div('metrics',values),tight(text('',summary([b?.secid,f.board,f.priceDate,
    f.tradeTime && f.tradeTime + ' МСК',f.priceSource])),s?.isin && note('ISIN · ' + s.isin),f.dataDelayNote && note(f.dataDelayNote)));
  if (b) {
    const fields = [['Эмитент',b.issuer],['ISIN',b.isin],['Номинал',number(b.faceValue,2,unit)],['Валюта номинала',b.currency],
      ['Чистая цена',number(b.cleanPrice,2,unit)],['Цена с НКД',number(b.dirtyPrice,2,settlement)],
      ['Дата доходности',b.yieldDate],['Формула купона',b.couponDetails],
      ['Признак дефолта',b.hasDefault == null ? null : b.hasDefault ? 'Есть' : 'Нет'],
      ['Технический дефолт',b.hasTechnicalDefault == null ? null : b.hasTechnicalDefault ? 'Есть' : 'Нет'],
      ['НКД',number(b.accruedInterest,2,settlement)],['Сумма купона',number(b.couponValue,2,unit)],['Следующая выплата',b.nextCoupon],
      ['Погашение',b.maturity],['Оферта',b.offerDate],['Событие доходности',b.yieldEvent],['Дюрация, дни',number(b.durationDays,0)],
      ['Мод. дюрация, годы',number(b.modifiedDuration)],['G-спред, б.п.',number(b.gSpread)],['Z-спред, б.п.',number(b.zSpread)]];
    area.append(details('Паспорт облигации',el('dl','facts',fields.flatMap(([k,v]) =>
      [el('dt','',k),el('dd','',v || 'нет данных')]))));
  }
  return area;
}
function version(v, full=false) {
  const area = box(strong(v.stance),note(stamp(v.createdAt)),full && prose(v.text));
  for (const [name,items] of [['Основания',v.reasons],['Риски',v.risks],['Пробелы',v.gaps],['Пересмотр',v.reviewConditions]]) {
    if (items?.length) area.append(div('',note(name),el('ul','',items.map(t => el('li','',t)))));
  }
  return area;
}
function checks() {
  const review = quality(report);
  const head = row(strong('Проверка анализа'),text('small',review.stats),
    review.issues.length ? text('small warning','К проверке · ' + review.issues.length) : null);
  head.classList.add('wrap');
  const panel = details(head,
    review.issues.length ? el('ul','quality-issues',review.issues.map(issue => el('li','',issue))) : null,
    review.notes.length ? el('ul','small',review.notes.map(line => el('li','',line))) : null,
    review.events.length ? details('Журнал этапов по московскому времени · ' + review.events.length,
      el('ol','small sequence',review.events.map(e => el('li','',stageLine(e))))) : null);
  panel.className = 'box quality';
  if (report.status !== 'completed' || report.versions.at(-1)?.rating === 'REVIEW') panel.open = true;
  return panel;
}
function overview() {
  const choice = select('Формат заключения',[['docx','Word · DOCX'],['xlsx','Excel · XLSX']],reportType,v => { reportType=v; });
  const buttons = div('row between wrap report-actions',btn('Изменить параметры',editRun),
    row(choice,btn('Скачать заключение',() => download(choice.value),'primary')));
  const values = [buttons];
  if (report.status !== 'completed') values.push(text('warning',summary([report.progress,report.error])));
  values.push(checks());
  if (report.xReview) values.push(note(xSummary(report.xReview)));
  values.push(quotes());
  const latest = report.versions.at(-1);
  if (latest) {
    const button = btn('Пересчитать вердикт',() => execute('revise'));
    button.disabled = report.status !== 'completed' || !report.agents.length;
    const panel = box(div('row between wrap',heading('Итоговый вердикт'),row(note('Версия ' + report.versions.length),button)),
      mode === 'live' && note('Вывод модели может содержать ошибки. Сверяйте числа с графиками и котировками, а утверждения с источниками.'),
      latest.rating && text(latest.rating === 'REVIEW' ? 'warning' : 'blue',latest.stance),
      prose(latest.text),details('Основания, риски и условия пересмотра',version(latest)));
    if (report.versions.length > 1) panel.append(details('Предыдущие версии · ' + (report.versions.length-1),
      stack(...report.versions.slice(0,-1).map(v => version(v,true)))));
    if (mode === 'live') panel.append(note(summary(['Пересчёт',displayName(profile('portfolio_manager')),
      estimateRoles(['portfolio_manager'],config).total])));
    values.push(panel);
  }
  const plots = stack();
  function draw(n) {
    months = n;
    chartObserver.disconnect();
    const w = report.charts.find(c => c.months === months);
    plots.replaceChildren();
    if (!w?.points.length) { plots.append(note('За этот период нет истории для графика.')); return; }
    const unit = report.bond ? '% номинала' : report.stock.currency;
    plots.append(plot(w.points,'close',unit ? 'Цена, ' + unit : 'Цена',w.priceTrend));
    if (w.points.some(p => Number.isFinite(p.yield))) plots.append(plot(w.points,'yield','Доходность, %',w.yieldTrend));
  }
  values.push(box(div('row between wrap',heading('Динамика торгов'),choices([[3,'3 месяца'],[6,'6 месяцев'],[12,'12 месяцев']],months,draw)),plots));
  draw(months);
  return values;
}
// Scale on actual calendar days, including gaps between trading sessions. Reflow labels at native resolution.
const chartObserver = new ResizeObserver(entries => {
  for (const {target,contentRect} of entries) if (contentRect.width && target.isConnected) target.draw(contentRect.width);
});
function plot(points,key,title,fit) {
  const day = stamp => Date.parse(stamp) / 86400000;
  const readings = points.map(p => ({x:day(p.date),date:p.date,y:p[key]})).filter(p => Number.isFinite(p.y) && Number.isFinite(p.x));
  if (!readings.length) return note(title + ' · нет данных');
  const first = readings[0], last = readings.at(-1);
  const caption = first.date + ' — ' + last.date + ' · Точек ' + readings.length;
  const info = note(caption);
  const chart = svg('svg',{class:'plot',role:'img',tabindex:'0','aria-label':title + '. Стрелки для выбора даты.'});
  const band = fit ? 2 * fit.sigma : 0;
  const trend = fit ? [day(fit.startDate),day(fit.endDate)].map(x => ({x,y:fit.intercept + fit.slopePerDay*x})) : [];
  const bounds = [...readings.map(p => p.y),...trend.flatMap(p => [p.y-band,p.y+band])];
  const lo = Math.min(...bounds), hi = Math.max(...bounds);
  const pad = (hi-lo)*.1 || Math.max(Math.abs(lo)*.01,.001);
  const bottom = lo-pad, top = hi+pad;
  chart.draw = width => {
    chart.replaceChildren();
    const start = 8, end = width-79, height = 158;
    const X = x => last.x === first.x ? (start+end)/2 : start + (end-start)*(x-first.x)/(last.x-first.x);
    const Y = y => 9 + (top-y)*height/(top-bottom);
    const coord = (p, offset=0) => X(p.x)+','+Y(p.y+offset);
    for (let i=0;i<=4;i++) {
      const y = 9 + i*height/4;
      chart.append(svg('line',{x1:start,x2:end,y1:y,y2:y}),
        svg('text',{x:end+6,y:y+4},number(top-(top-bottom)*i/4,top-bottom < 1 ? 3 : 2)));
    }
    const ticks = Math.min(new Set(readings.map(p => p.date)).size, width < 440 ? 3 : 5);
    for (let i=0;i<ticks;i++) {
      const k = ticks > 1 ? i/(ticks-1) : .5;
      const label = new Date((first.x+(last.x-first.x)*k)*86400000)
        .toLocaleDateString('ru-RU',{day:'2-digit',month:'short',timeZone:'UTC'});
      chart.append(svg('text',{x:start+k*(end-start),y:187,'text-anchor':k===0 ? 'start' : k===1 ? 'end' : 'middle'},label));
    }
    if (fit) {
      const [a,b] = trend;
      chart.append(svg('polygon',{class:'band',points:[coord(a,band),coord(b,band),coord(b,-band),coord(a,-band)].join(' ')}),
        svg('line',{class:'trend',x1:X(a.x),y1:Y(a.y),x2:X(b.x),y2:Y(b.y)}));
    }
    const dot = p => svg('circle',{cx:X(p.x),cy:Y(p.y),r:4.5});
    chart.append(readings.length > 1 ? svg('polyline',{class:'series',points:readings.map(p => coord(p)).join(' ')}) : dot(first));
    const guide = svg('g',{});
    chart.append(guide);
    let index = -1;
    function show(i) {
      index = i;
      const p = readings[i];
      info.textContent = p ? summary([p.date,number(p.y,3)]) : caption;
      guide.replaceChildren();
      if (p) guide.append(svg('line',{class:'guide',x1:X(p.x),x2:X(p.x),y1:9,y2:167}),dot(p));
    }
    chart.onpointermove = e => {
      const x = e.clientX-chart.getBoundingClientRect().left;
      const nearest = readings.reduce((a,b) => Math.abs(X(a.x)-x) < Math.abs(X(b.x)-x) ? a : b);
      show(readings.indexOf(nearest));
    };
    chart.onkeydown = e => {
      if (!['ArrowLeft','ArrowRight'].includes(e.key)) return;
      e.preventDefault();
      show(Math.min(readings.length-1,Math.max(0,index+(e.key==='ArrowLeft' ? -1 : 1))));
    };
    chart.onpointerleave = chart.onblur = () => show(-1);
  };
  chartObserver.observe(chart);
  return el('figure','stack tight',div('row between wrap',strong(title),info),chart,fit ?
    text('small warning',summary(['Тренд ' + (fit.slopePerDay > 0 ? '+' : '') + number(fit.slopePerDay,5) + ' в день',
      'R² ' + number(fit.rSquared,3),'±2σ = ' + number(band,3)])) : note('Для тренда нужно не менее 8 наблюдений.'));
}

function agentView() {
  const askButton = btn('',() => { question.mode='roles'; go('Вопросы'); });
  const update = () => { askButton.textContent = 'Вопрос агентам · ' + question.roles.length; };
  update();
  const partial = report.status !== 'completed';
  const items = [partial ? text('warning','Неполный отчёт. Вопросы и пересмотр недоступны.') :
    div('row between',text('muted','Отметьте участников для вопроса.'),askButton)];
  for (const group of new Set(roles.map(r => r.group))) {
    const agents = report.agents.filter(a => roles.some(r => r.id === a.role && r.group === group));
    if (!agents.length) continue;
    items.push(text('caption',group));
    for (const a of agents) {
      const ready = a.status === 'готово';
      const check = toggle(titleOf(a.role),ready && question.roles.includes(a.role),on => {
        question.roles = on ? [...question.roles,a.role] : question.roles.filter(id => id !== a.role);
        update();
      },partial || !ready);
      items.push(box(div('row between wrap',check,row(text('small',a.model),text(ready ? 'small success' : 'small',a.status))),
        position(a) && text('blue',position(a)),ready ? text('muted',a.summary) : prose(a.body),ready && details('Полная аргументация',prose(a.body))));
    }
  }
  return items;
}
function questionView() {
  const area = el('textarea','');
  area.rows = 3;
  area.id = 'question';
  area.placeholder = 'Что вы хотите уточнить по этому отчёту?';
  area.setAttribute('aria-label','Вопрос агентам');
  area.value = question.text;
  const send = btn('Спросить',() => execute('ask'),'primary');
  send.id = 'ask';
  const recipients = note(''), cost = note('');
  area.oninput = () => {
    question.text = area.value;
    const {text,recipients:ids} = questionPlan(report,question);
    send.disabled = !text || !ids.length || report.status !== 'completed';
    if (mode === 'live') {
      recipients.textContent = ids.length ? 'Получатели · ' + [...new Set(ids.map(id => displayName(profile(id))))].join(', ') :
        question.mode === 'conductor' ? 'Введите вопрос для выбора агентов.' : 'Выберите хотя бы одного агента.';
      cost.hidden = !ids.length;
      cost.textContent = ids.length ? 'До ' + ids.length + ' вызовов · ' + estimateRoles(ids,config).total : '';
    }
  };
  area.oninput();
  const audience = choices([['roles','Выбранным (' + question.roles.length + ')'],['all','Всем'],['conductor','Дирижёр выберет']],
    question.mode,v => { question.mode=v; go('Вопросы'); });
  const controls = box(heading('Вопрос агентам'),area,div('row wrap between',audience,question.mode !== 'conductor' &&
    toggle('и Дирижёру',question.includeConductor,v => { question.includeConductor=v; go('Вопросы'); }),send));
  if (question.mode === 'roles') controls.append(row(btn('Выбрать агентов',() => go('Агенты'),'link'),note(question.roles.map(titleOf).join(', '))));
  if (mode === 'live') controls.append(recipients,cost);
  controls.append(note('Ответы сохранятся в этом отчёте. Чтобы учесть их в выводе, выберите «Пересчитать вердикт» на вкладке «Обзор».'));
  return [controls,...report.questions.slice().reverse().map(turn => box(strong(turn.text),note(stamp(turn.createdAt)),
    turn.answers.map(a => tight(text('blue',summary([titleOf(a.role),a.model])),prose(a.text))),
    turn.conductorSummary && div('split stack tight',strong('Дирижёр'),prose(turn.conductorSummary))))];
}
function sourceView() {
  const f = report.bond || report.stock;
  const items = [box(heading('Рыночные данные'),text('',f.priceSource || report.dataStatus),note(f.dataDelayNote || report.dataStatus))];
  if (mode !== 'live') return items;
  if (report.xReview) items.push(box(heading('Поиск в X'),prose(xSummary(report.xReview))));
  for (const id of ['news','social']) {
    const sources = (report.research || []).filter(r => r.analyst === id);
    const group = box(heading(id === 'news' ? 'Новости' : 'Обсуждения и сентимент'));
    for (const feed of report.feeds ?? []) if (feed.analyst === id)
      group.append(text(feed.status === 'ok' ? 'small' : 'small warning',feed.source + ' · ' + feed.message));
    if (!sources.length) group.append(note(!report.request.analysts.includes(id) ? 'Аналитик отключён для этого прогона.' :
      id === 'news' && market === 'bonds' && !report.request.webSearch ? 'Поиск для облигаций отключён.' : 'Публикаций нет или источник недоступен.'));
    sources.forEach((s,i) => {
      let label = text('',s.title);
      if (/^https:\/\//i.test(s.url)) {
        label = btn(s.title,() => external('open',{url:s.url}),'link');
        label.title = s.url;
      }
      group.append(div('stack tight split',note(summary(['['+(i+1)+'] ' + s.publisher,s.date])),label,
        s.excerpt && s.excerpt !== s.title && text('muted',s.excerpt)));
    });
    items.push(group);
  }
  items.push(note('Публикации и мнения авторов не проверены. Google News предоставляет заголовок и ссылку на публикацию.'));
  return items;
}
function costView() {
  const calls = report.callLog;
  const items = [];
  const x = report.xReview;
  if (x) items.push(box(heading('Поиск в X · отдельный расход'),prose(xSummary(x)),
    x.attemptedAt && note(summary([stamp(x.attemptedAt),'Поисков по данным API · ' + (x.toolCalls ?? '—'),
      'Вход · ' + (x.inputTokens ?? '—'),'Выход · ' + (x.outputTokens ?? '—')]))));
  const names = new Set(calls.map(c => c.subscription).filter(Boolean));
  for (const name of names) {
    const group = calls.filter(c => c.subscription === name);
    let partial = false;
    function total(key) {
      const values = group.map(c => c[key]).filter(Number.isFinite);
      if (!values.length) return null;
      if (values.length !== group.length) partial = true;
      return values.reduce((sum,value) => sum + value,0);
    }
    const tokensIn = total('inputTokens'), tokensOut = total('outputTokens'), allowance = total('allowanceUSD');
    items.push(box(heading('Подписка · ' + name),div('metrics',metric('Вызовов',group.length),
      metric('Входные токены',number(tokensIn,0)),metric('Выходные токены',number(tokensOut,0)),
      allowance !== null && metric('Расход лимита, USD',allowance.toLocaleString('ru-RU',{maximumFractionDigits:8}))),
      partial && text('small warning','Провайдер передал данные только для части вызовов.'),
      note('Расход лимита не включает стоимость подписки. Остаток и доплаты проверяйте у провайдера.')));
  }
  const showCost = !names.size || report.estimatedCostUSD > 0 || calls.some(c => !c.subscription);
  items.push(box(div('row between',heading('Журнал вызовов'),showCost && strong((names.size ? 'Вне подписки · ' : '') + price(report.estimatedCostUSD))),
    !calls.length && note('Модель по API не вызывалась.'),calls.map(c =>
      div('split log',tight(strong(titleOf(c.role)),note(c.model)),tight(text('',c.detail),note(stamp(c.at)))))));
  if (showCost) items.push(note('Сумма API берётся из ответа провайдера. Оценка рассчитана по токенам и тарифу. При отсутствии данных учитывается резерв. Расход по счёту может отличаться.'));
  return items;
}

// Only the password field holds a new key. Never put credentials in config, report snapshots or history.
const editor = $('#editor'), saveButton = $('#save'), settingsBody = $('#settings-body');
const tabs = ['Анализ','Подключения','Модели по ролям','Источники'];
let editing = false, sourceStatus = '';
function feedback(label, cls='') {
  $('#feedback').className = 'grow small ' + cls;
  $('#feedback').textContent = label;
}
function confirmAction(title,message,accept='Удалить') {
  const panel = $('#confirm');
  $('#confirm-title').textContent = title;
  $('#confirm-message').textContent = message;
  $('#accept').textContent = accept;
  return new Promise(resolve => {
    panel.returnValue = '';
    panel.onclose = () => resolve(panel.returnValue === 'yes');
    $('#accept').onclick = () => panel.close('yes');
    $('#decline').onclick = () => panel.close();
    panel.showModal();
  });
}
async function task(action) {
  if (editing) return;
  settingsBody.inert = editing = true;
  try { await action(); }
  catch (e) { feedback(e.message || String(e),'warning'); }
  finally { settingsBody.inert = editing = false; }
}
async function persist(next,credentials={}) {
  if (next.xSearch && (!xProfile(next) ||
      (credentials.profileId === next.xSearch.profileID && (credentials.deleteKey || credentials.key)))) {
    next = {...next, xSearch:null};
  }
  config = await host('settings',{config:next,...credentials});
}
function settings(tab='Анализ',p=primary()) {
  if (busy) return;
  $('#settings-tabs').replaceChildren(...tabs.map(title => {
    const b = btn(title,() => settings(title));
    b.setAttribute('aria-pressed',title === tab);
    return b;
  }));
  editor.replaceChildren();
  editor.scrollTop = 0;
  saveButton.textContent = 'Готово';
  saveButton.onclick = () => dialog.close();
  feedback('Изменения применяются сразу.');
  if (tab === 'Анализ') analysisSettings();
  else if (tab === 'Подключения') connections(p);
  else if (tab === 'Модели по ролям') routing();
  else sources();
  if (!dialog.open) dialog.showModal();
}
function budgetPanel() {
  const limits = Array.from({length:17},(_,i) => [i/2,i ? '$'+(i/2).toLocaleString('ru-RU') : 'Выкл.']);
  const limit = select('Бюджет API в долларах',limits,budget,v => { budget=Number(v); });
  limit.id = 'budget';
  return box(div('row between',strong('Бюджет на прогон'),limit),
    note('Ориентир расходов на API сбрасывается при выходе. Для токен-планов бюджет не нужен. Строгий лимит задаётся у провайдера.'));
}
function analysisSettings() {
  function rounds(label,key) {
    return div('row between',label,choices([[1,'1'],[2,'2'],[3,'3']],options[key],v => { options[key]=v; }));
  }
  editor.append(stack(box(heading('Аналитики'),div('fields',allAnalysts.map(id =>
    toggle(titleOf(id === 'social' ? 'sentiment' : id),options.analysts.includes(id),checked => {
      options.analysts = checked ? [...options.analysts,id] : options.analysts.filter(x => x !== id);
    }))),
    toggle('Поиск в интернете у «Новостей» для облигаций',options.webSearch,v => { options.webSearch=v; }),
    note('Роли без доступных источников пропускаются. В режиме «Котировки» агенты не вызываются.')),
    box(rounds('Раунды дебатов Быка и Медведя','debateRounds'),rounds('Раунды обсуждения риска','riskRounds')),
    budgetPanel(),btn(xProfile(config) ? 'Поиск X · ' + xProfile(config).model + ' · оплачивается отдельно' :
      'Поиск в X выключен · настроить источники',() => settings('Источники'),'link'),
    btn('Модели, ключи API и источники…',() => settings('Подключения'),'link')));
}
function routing() {
  const profiles = config.profiles.map(p => [p.id,displayName(p)]);
  function update(next) {
    task(async () => {
      try {
        await persist(next);
        routing();
        feedback('Назначения сохранены.','success');
      } catch (error) { routing(); throw error; }
    });
  }
  const main = select('Основная модель',profiles,config.primaryID,id => update({...config,primaryID:id}));
  const list = box(...roles.map(r => {
    const control = select(r.title,[['','Основная · ' + primary().model],...profiles],config.overrides[r.id] || '',id => {
      const overrides = {...config.overrides};
      if (id) overrides[r.id]=id; else delete overrides[r.id];
      update({...config,overrides});
    });
    return el('label','role-row',text('small',r.group),r.title,control);
  }));
  editor.replaceChildren(stack(field('Основная модель',main),
    div('row between',note('Назначения действуют и для вопросов по сохранённым отчётам.'),
      btn('Сбросить назначения',() => update({...config,overrides:{}}))),
    list,note('Модели получают котировки, фрагменты публикаций, ответы других агентов и вопросы. Не вводите секреты в тексты вопросов.')));
}
function sources() {
  const availableX = config.profiles.filter(supportsX);
  const chooseX = select('Модель поиска в X',[['','Выключено'],...availableX.map(p => [p.id,displayName(p)])],
    xProfile(config)?.id || '',() => {});
  chooseX.id = 'x-profile';
  const xBox = box(heading('Автоматический поиск в X'),field('Модель поиска',chooseX),
    note('При каждом новом анализе с ИИ в xAI отправляется один запрос. Он содержит рынок, тикер, название и период, для облигаций также ISIN и эмитента. Все агенты получают одну выборку, даже если «Сентимент» выключен. Вопросы, пересмотр, котировки и учебный режим поиск не запускают.'),
    text('small warning','Платный поиск оплачивается отдельно, сверх бюджета моделей. Нужна модель с поддержкой x_search.'),
    !availableX.length && btn('Подключить xAI и сохранить ключ…',() => settings('Подключения',
      config.profiles.find(p => p.provider === 'xai') || profileFor('xai')),'link'));
  const ssh = input(config.moexSSHHost,'SSH для MOEX');
  ssh.placeholder = 'Имя хоста из конфигурации OpenSSH';
  const status = el('p','prose muted',sourceStatus || 'MOEX ISS и Yahoo Finance ещё не проверялись.');
  ssh.oninput = () => { status.textContent = 'При проверке новый адрес будет сохранён.'; };
  async function saveSSH() {
    if (ssh.value.trim() !== (config.moexSSHHost || '')) {
      await persist({...config,moexSSHHost:ssh.value.trim()});
      sourceStatus = '';
    }
  }
  const probe = btn('Проверить источники',() => task(async () => {
    await saveSSH();
    status.textContent = 'Проверяю соединение…';
    try { sourceStatus = await checkSources(); }
    catch (error) { sourceStatus = error.message; }
    status.textContent = sourceStatus;
  }));
  editor.append(stack(xBox,box(div('row between',heading('Источники котировок'),probe),
    prose('Сначала проверяем MOEX ISS. При сетевом сбое запрашиваем данные выбранной бумаги в TradeAlmanac, затем в Т-Инвестициях. Для поиска по названию используется справочник Smart-Lab. Проверяйте дату и источник. Цена брокера может отличаться от биржевой.'),
    field('SSH для MOEX (необязательно)',ssh),
    note('Для автоматического подключения оставьте поле пустым. Профиль SSH применяется только к MOEX ISS.'),status),
    box(heading('Новости и сентимент'),
      prose('Агенты используют публикации Google News, Smart-Lab, Reddit для облигаций и Stocktwits. Если материалов нет, роль пропускается. Заголовки и ссылки сохраняются в отчёте.'),
      note('Для работы не нужны сайт Trading agents и брокерский счёт.'))));
  feedback('Поиск в X изменится после сохранения. Проверка котировок сохраняет только адрес SSH.');
  saveButton.textContent = 'Сохранить';
  saveButton.onclick = () => task(async () => {
    const selected = availableX.find(p => p.id === chooseX.value);
    if (selected && selected.id !== xProfile(config)?.id && !await confirmAction('Разрешить платный поиск в X?',
        'Один запрос ' + selected.model + ' перед каждым новым анализом с ИИ. В xAI передаются рынок, тикер, название, период и для облигаций ISIN и эмитент. Оплата отдельная, даже при нулевом бюджете остальных моделей.', 'Разрешить')) return;
    await persist({...config,moexSSHHost:ssh.value.trim(),
      xSearch:selected ? {enabled:true,profileID:selected.id,model:selected.model} : null});
    dialog.close();
  });
}
function connections(profile) {
  const draft = {...profile}, existing = config.profiles.some(p => p.id === draft.id);
  const provider = providerOf(draft);
  const key = input('',provider.isSubscription ? 'Ключ плана' : 'Ключ API','password');
  key.id = 'api-key';
  key.autocomplete = 'new-password';
  const message = 'Ключи защищены Windows и привязаны к вашей учётной записи.';
  feedback(message);
  const profiles = div('profiles stack tight',text('caption','Мои модели'));
  for (const p of config.profiles) {
    const b = btn([el('strong','',providerOf(p).title + (p.id === config.primaryID ? ' ★' : '')),el('small','ellipsis',p.model)],
      () => connections(p),'list-option');
    b.title = displayName(p);
    b.setAttribute('aria-pressed',p.id === draft.id);
    profiles.append(b);
  }
  profiles.append(btn('Добавить модель',() => connections(profileFor('openai'))));
  if (existing && config.profiles.length > 1) profiles.append(btn('Удалить подключение…',() => task(async () => {
    if (!await confirmAction('Удалить подключение и его ключ?','Назначенные роли вернутся к основной модели. Сохранённые отчёты останутся на компьютере.')) return;
    const profiles = config.profiles.filter(p => p.id !== draft.id);
    const overrides = Object.fromEntries(Object.entries(config.overrides).filter(([,id]) => id !== draft.id));
    await persist({...config,profiles,overrides,primaryID:config.primaryID === draft.id ? profiles[0].id : config.primaryID},
      {profileId:draft.id,deleteKey:true});
    connections(primary());
    feedback('Подключение удалено.','success');
  }),'danger'));
  const providerPicker = el('select','');
  providerPicker.id = 'provider';
  for (const [label,test] of [['Токен-планы',p => p.isSubscription],['Оплата по расходу',p => !p.isSubscription && !p.supportsCustomURL],
    ['Локальные и другие API',p => p.supportsCustomURL]]) {
    const group = el('optgroup','');
    group.label = label;
    for (const p of providers.filter(test)) group.append(new Option(p.title,p.id));
    providerPicker.append(group);
  }
  providerPicker.value = draft.provider;
  providerPicker.onchange = () => connections(profileFor(providerPicker.value));
  const form = div('connection stack',heading(existing ? 'Подключение' : 'Новое подключение'),field('Провайдер',providerPicker));
  const model = input(draft.model,'Модель');
  model.id = 'model-id';
  model.placeholder = 'Идентификатор модели';
  const available = div('');
  const pricing = stack();
  const localHint = note('Запустите локальный сервер и укажите имя загруженной модели. Рыночные данные и публикации по-прежнему загружаются через интернет.');
  if (provider.supportsCustomURL) {
    const base = input(draft.baseURL,'Адрес API');
    base.placeholder = 'https://…/v1';
    base.id = 'api-base';
    base.disabled = !!draft.hasKey;
    base.oninput = () => {
      key.value = '';
      draft.baseURL = base.value.trim();
      available.replaceChildren();
      refreshPricing();
      feedback(message);
    };
    form.append(field('Адрес API',base),note(draft.hasKey ?
      'Ключ привязан к адресу. Для другого адреса добавьте новое подключение.' : 'Перед вводом ключа проверьте владельца сервера.'));
  }
  const keyRow = row(key);
  if (draft.hasKey) keyRow.append(btn('Удалить…',() => task(async () => {
    if (!await confirmAction('Удалить ключ этого подключения?',displayName(draft))) return;
    await persist(config,{profileId:draft.id,deleteKey:true});
    connections(config.profiles.find(p => p.id === draft.id));
    feedback('Ключ удалён.','success');
  }),'danger'));
  const quotaMessage = text('small success','');
  key.oninput = () => { quotaMessage.textContent = ''; available.replaceChildren(); feedback(message); };
  const requestCost = strong('');
  const rates = ['inputRate','outputRate'].map((name,i) => {
    const control = input(draft[name],i ? 'Ставка на выходе' : 'Ставка на входе');
    control.inputMode = 'decimal';
    control.oninput = () => {
      const v = control.value.trim().replace(',','.');
      draft[name] = v ? Number(v) : null;
      updateCost();
    };
    return control;
  });
  function updateCost() {
    requestCost.textContent = estimateRoles([],{profiles:[draft],primaryID:draft.id,overrides:{}}).unit;
  }
  function resetRates() {
    Object.assign(draft,ratesFor(draft.provider,draft.model));
    rates[0].value = draft.inputRate ?? '';
    rates[1].value = draft.outputRate ?? '';
    updateCost();
  }
  function refreshPricing() {
    key.placeholder = draft.hasKey ? 'Сохранён · введите новый для замены' : isLocal(draft) ? 'Необязательно' : 'Вставьте ключ провайдера';
    if (provider.isSubscription) {
      const check = btn('Проверить лимиты',() => task(async () => {
        feedback('Проверяю подписку…');
        quotaMessage.textContent = '';
        quotaMessage.textContent = await quota(draft,key.value.trim());
        feedback('Проверка выполнена без вызова модели.','success');
      }));
      pricing.replaceChildren(box(div('row between',strong('Токен-план'),check),quotaMessage,prose(provider.planNote),
        note('В отчёте виден расход токенов. Абонентская плата в стоимость прогона не входит.')));
    } else if (isLocal(draft)) pricing.replaceChildren(localHint);
    else {
      updateCost();
      pricing.replaceChildren(tight(note('Тариф в USD за 1 млн токенов'),
        row('Вход',rates[0],'Выход',rates[1],btn('По умолчанию',resetRates))),
        div('row between box',tight(strong('Цена запроса'),note('3 000 входных и 1 000 выходных токенов')),requestCost),
        budgetPanel());
    }
  }
  model.oninput = () => {
    draft.model = model.value.trim();
    resetRates();
    quotaMessage.textContent = '';
    feedback(message);
  };
  const list = btn('Список моделей',() => task(async () => {
    feedback('Получаю список моделей…');
    available.replaceChildren();
    const names = [...new Set(await listModels(draft,key.value.trim()))].sort();
    if (!names.length) { feedback('Список пуст. Укажите модель вручную.'); return; }
    if (!draft.model) { model.value=names[0]; model.oninput(); }
    const choice = select('Доступные модели',[['','Выберите модель'],...names.map(n => [n,n])],names.includes(draft.model) ? draft.model : '',v => {
      if (v) { model.value=v; model.oninput(); }
    });
    available.replaceChildren(field('Доступные модели',choice));
    feedback(provider.isSubscription && !names.includes(draft.model) ? 'Указанной модели нет в плане. Выберите доступную модель.' :
      'Моделей в списке · ' + names.length + '. Доступ к генерации проверяется при запуске.');
  }));
  let main = !existing || draft.id === config.primaryID;
  form.append(div('field',provider.isSubscription ? 'Ключ плана' : 'Ключ API',keyRow),
    div('field','Модель',row(model,list)),available,
    toggle('Использовать как основную модель',main,v => { main=v; },draft.id === config.primaryID),pricing);
  refreshPricing();
  editor.replaceChildren(div('connections',profiles,form));
  saveButton.textContent = 'Сохранить';
  saveButton.onclick = () => task(async () => {
    validateProfile(draft);
    if (!isLocal(draft)) {
      if (!draft.hasKey && !key.value.trim()) throw new Error('Введите ключ для облачного подключения.');
      if (!provider.isSubscription) {
        if (draft.inputRate == null || draft.outputRate == null) throw new Error('Укажите обе ставки тарифа провайдера в долларах.');
        if (!(draft.inputRate || draft.outputRate) && !await confirmAction('Подтвердите бесплатный тариф',
          'При нулевых ставках приложение не сможет оценить списания. Проверьте, что провайдер обслуживает модель бесплатно.','Подтвердить')) return;
      }
    }
    const profiles = existing ? config.profiles.map(p => p.id === draft.id ? draft : p) : [...config.profiles,draft];
    await persist({...config,profiles,primaryID:main ? draft.id : config.primaryID},{profileId:draft.id,key:key.value.trim()});
    key.value = '';
    if (!report && mode !== 'live') { mode='live'; hits=[]; picker.replaceChildren(); }
    notice();
    dialog.close();
  });
}


// Send only static URLs to the browser, never a report, a query or a credential.
const support = 'https://github.com/hoaphatdz1403-hub/trading-agent-desktop';
$('#privacy').onclick = () => external('open',{url:support + '/blob/main/PRIVACY.md'});
$('#report-ai').onclick = async () => {
  if ($('#confirm').open) return;
  if (await confirmAction('Сообщить о неприемлемом ответе ИИ',
    'Откроется публичная форма GitHub для разработчика. Опишите проблему без личных данных, ключей, снимков экрана и содержимого отчёта. Приложение не отправляет ваш вопрос или ответ модели. Публикацию вы подтверждаете на GitHub.',
    'Открыть форму')) {
    await external('open',{url:support + '/issues/new?template=ai-output.yml'});
  }
};
$('#new').onclick = newRun;
$('#filter').oninput = renderHistory;
$('#settings').onclick = () => settings();
$('#models').onclick = () => settings('Подключения');
$('#mode').onchange = e => { mode=e.target.value; reset(); };
for (const b of $('#markets').children) b.onclick = () => setMarket(b.dataset.market);
ticker.oninput = () => reset();
ticker.onkeydown = e => { if (e.key === 'Enter' && !e.ctrlKey) execute('search'); };
date.max = currentDay();
date.onfocus = () => { date.max = currentDay(); };
date.onclick = event => {
  if (event.isTrusted && !date.value && navigator.userActivation?.isActive) date.showPicker?.();
};
date.onchange = () => reset(true);
picker.onchange = () => reset(true);
$('#search').onclick = () => execute('search');
runButton.onclick = () => busy ? cancel() : execute('run');
$('#close').onclick = () => dialog.close();
dialog.oncancel = e => { if (editing) e.preventDefault(); };
dialog.onclose = () => {
  editor.replaceChildren();
  saveButton.onclick = null;
  $('#settings-tabs').replaceChildren();
  render();
};
document.addEventListener('keydown',e => {
  if (dialog.open || $('#confirm').open || e.repeat) return;
  if (e.key === 'Escape' && controller) cancel();
  if (busy || !e.ctrlKey || $('#inputs').inert) return;
  if (e.code === 'KeyN') { e.preventDefault(); newRun(); }
  else if (e.key === 'Enter') {
    e.preventDefault();
    if (e.target.id === 'question') $('#ask').click();
    else execute('run');
  }
});

function readable(r) {
  const populated = a => Array.isArray(a) && a.every(v => v && typeof v === 'object');
  return r?.request && Object.hasOwn(modes,r.request.mode) && Object.hasOwn(markets,r.request.market)
    && typeof r.id === 'string' && typeof r.createdAt === 'string' && !!(r.stock || r.bond)
    && Array.isArray(r.request.analysts) && [r.agents,r.charts,r.questions,r.versions,r.callLog,r.research ?? []].every(populated)
    && r.charts.every(c => populated(c.points)) && r.questions.every(q => populated(q.answers))
    && r.versions.every(v => [v.reasons,v.risks,v.gaps,v.reviewConditions].every(list => list == null || Array.isArray(list)));
}
async function start() {
  try {
    const loaded = await host('load');
    config = loaded.config;
    config.overrides ??= {};
    if (!config.profiles.length) {
      const p = profileFor('xai');
      config = {...config,profiles:[p],primaryID:p.id};
      try { await persist(config); } catch (e) { warning(e.message); }
    }
    runs = loaded.runs.filter(readable);
    const skipped = (loaded.skipped || 0) + loaded.runs.length - runs.length;
    if (skipped) warning('Не удалось прочитать часть отчётов. Пропущено · ' + skipped);
    if (runs.length) chooseReport(runs[0]); else { render(); ticker.focus(); }
  } catch (error) {
    view.replaceChildren(div('loading stack',heading('Не удалось загрузить данные'),prose(error.message),btn('Повторить',start)));
  }
}
start();
