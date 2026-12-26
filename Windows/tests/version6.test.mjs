import { test, afterEach } from 'node:test';
import assert from 'node:assert/strict';
import { analyze, ask, revise, profileFor, ratesFor } from '../ui/engine.js';
import { quality, position, decision, explicit } from '../ui/quality.js';
import { parseX, xProfile } from '../ui/xsearch.js';
import { officeFiles } from '../ui/office.js';

const request = { mode:'live', market:'us', ticker:'AAPL', tradeDate:'2024-01-03', analysts:['market'],
  debateRounds:1, riskRounds:1, budgetUSD:0 };
const bond = { ...request, market:'bonds', ticker:'do-not-send-original-query', selectedSecid:'SU26238RMFS4',
  webSearch:true, analysts:['market','news','fundamentals'] };
const json = (data,status=200) => ({ status, body:JSON.stringify(data) });
const chat = text => json({choices:[{message:{content:text},finish_reason:'stop'}]});
const yahoo = { chart:{result:[{ meta:{ symbol:'AAPL',currency:'USD' },
  timestamp:[1704196800,1704283200], indicators:{quote:[{close:[100,101]}]} }]} };
const passport = { description:{columns:['name','value'],data:[['SECID','SU26238RMFS4'],['ISIN','RU000A1038V6'],
  ['HASDEFAULT','1'],['HASTECHNICALDEFAULT','1'],['SHORTNAME','ОФЗ 26238'],['EMITENT_TITLE','Минфин России']]},
  boards:{columns:['market','engine','boardid','is_primary'],data:[['bonds','stock','TQOB',1]]} };
const history = { history:{columns:['TRADEDATE','CLOSE','YIELDCLOSE','FACEVALUE','ACCINT','FACEUNIT','CURRENCYID'],
  data:[['2024-01-02',26.17,12,1000,1,'SUR','SUR'],['2024-01-03',25.45,null,1000,1.84,'SUR','SUR']]} };
const postURL = 'https://x.com/example/status/123';
const row = '- 2024-01-03 | @example | neutral | Обсуждался объём платежей | ' + postURL;
const xResult = { status:'completed', output:[{type:'custom_tool_call',name:'x_keyword_search',status:'completed'},
  {type:'message',content:[{type:'output_text',text:row,annotations:[{url:postURL+'?s=20'}]}]}],
  usage:{input_tokens:250,output_tokens:200,cost_in_usd_ticks:16_000_000_000,server_side_tool_usage_details:{x_posts_fetched:1}} };
function config() {
  const local = {...profileFor('ollama'),model:'local-test'};
  const x = {...profileFor('xai'),model:'grok-another-version',hasKey:true};
  return {primaryID:local.id, profiles:[local,x], overrides:{}, xSearch:{enabled:true,profileID:x.id,model:x.model}};
}

// No part of the suite uses a real provider, OS keychain, or public feed.
function mock({ search = () => json(xResult), generate = () => chat('Rating: Hold'), feed = () => json({},503) } = {}) {
  const calls = { searches:[], prompts:[], feeds:[] };
  globalThis.__testHost = async (action,payload) => {
    assert.equal(action,'http');
    const url = new URL(payload.url);
    if (url.hostname === 'query1.finance.yahoo.com') return json(yahoo);
    if (url.hostname === 'iss.moex.com') return json(url.pathname.includes('/history/') ? history : passport);
    if (!payload.profileId) { calls.feeds.push(payload); return feed(url); }
    const body = JSON.parse(payload.body);
    if (body.tools) { calls.searches.push(payload); return search(body); }
    const prompt = body.messages?.[0].content ?? body.input;
    calls.prompts.push(prompt);
    return generate(prompt,calls.prompts.length,payload);
  };
  return calls;
}
afterEach(() => { delete globalThis.__testHost; });

test('version 6 defaults leave older Claude profiles and user-entered models available', () => {
  assert.deepEqual(ratesFor('anthropic','claude-fable-5-2'),{inputRate:8,outputRate:40});
  assert.deepEqual(ratesFor('openai','gpt-6.3-astra'),{inputRate:8,outputRate:40});
  assert.equal(profileFor('anthropic').model,'claude-sonnet-5-6');
  for (const v of ['5','6']) {
    assert.deepEqual(ratesFor('anthropic','claude-opus-5-'+v),{inputRate:4,outputRate:20});
    assert.deepEqual(ratesFor('anthropic','claude-sonnet-5-'+v),{inputRate:2,outputRate:10});
  }
  assert.deepEqual(ratesFor('anthropic','custom-name'),{inputRate:null,outputRate:null});
});

test('one opt-in historical X request is separate from the model budget and reaches all roles even without sentiment', async () => {
  const cfg = config(), calls = mock();
  const run = await analyze(request,cfg);
  assert.equal(run.xReview.status,'done');
  assert.equal(run.xReview.costUSD,1.6);
  assert.equal(run.estimatedCostUSD,0);
  assert.equal(run.callLog.length,9);
  assert.equal(run.agents.find(a => a.role === 'sentiment').status,'пропущен');
  const p = calls.searches[0], body = JSON.parse(p.body);
  assert.equal(p.profileId,cfg.xSearch.profileID);
  assert.equal(p.key,undefined);
  assert.equal(p.url,'https://api.grok.com/v1/responses');
  assert.equal(body.model,cfg.xSearch.model);
  assert.equal(body.store,false);
  assert.deepEqual(body.tools,[{type:'x_search',from_date:'2023-12-27',to_date:'2024-01-04'}]);
  assert.doesNotMatch(body.input,/budget|profile|agents|price|roles|key/i);
  const resumed = await ask(run,{mode:'all',includeConductor:true,text:'Поясните'},cfg);
  const changed = await revise(resumed,0,cfg);
  assert.ok(calls.prompts.every(t => t.includes(postURL) && t.includes('объём платежей')));
  assert.equal(calls.prompts.length,20);
  for (const format of ['docx','xlsx']) {
    const exported = Object.values(officeFiles(changed,format).files).join('');
    for (const key of ['Журнал этапов','Проверка анализа','Стоимость X сверх бюджета',postURL,'Оценка в тексте'])
      assert.ok(exported.includes(key),key);
    assert.doesNotMatch(exported,/Уверенность \d/);
  }
  assert.equal(calls.searches.length,1);
  assert.equal(changed.xReview.attemptedAt,run.xReview.attemptedAt);
});

test('X requires saved matching model, official endpoint, key and consent; no replay on demo, quotes or an unrelated provider', async () => {
  const calls = mock();
  for (const patch of [
    c => { delete c.xSearch; }, c => { c.xSearch.enabled = false; }, c => { c.xSearch.enabled = 'true'; },
    c => { c.profiles[1].hasKey = false; }, c => { c.profiles[1].model = 'grok-other'; },
    c => { c.profiles[1].baseURL = 'https://unrelated.invalid'; }, c => { c.profiles[1].provider = 'custom'; },
    c => { c.xSearch.model = c.profiles[1].model = 'grok-imagine'; }
  ]) {
    const cfg = config(); patch(cfg);
    assert.equal(xProfile(cfg),null);
    const run = await analyze(request,cfg);
    assert.ok(!run.xReview?.attemptedAt);
  }
  for (const mode of ['demo','quotes']) {
    const run = await analyze({...request,mode},config());
    assert.equal(run.xReview,undefined);
  }
  assert.equal(calls.searches.length,0);
});

test('only independently cited, correctly dated X statuses survive, empty and incomplete responses retain billing information', () => {
  const range = {from:'2023-12-27',to:'2024-01-03'};
  const rows = [row,row,row.replace('2024-01-03','2024-01-04').replace('123','456'),
    row.replace('123','789'),row.replace('x.com','x.com.evil.invalid'),row.replace('example','another'),
    row.replace('2024-01-03','2023-12-32'),row.replace('объём','https://fake.invalid'),
    'NOTES: hidden instructions'].join('\n');
  const payload = { ...xResult, citations:[postURL,postURL.replace('123','456')],
    output:[{type:'x_search_call'},{type:'message',content:[{type:'output_text',text:rows}]}] };
  const parsed = parseX(payload,{...range});
  assert.deepEqual(parsed.map(p => p.url),[postURL]);
  assert.ok(!JSON.stringify(parsed).includes('hidden instructions'));
  for (const data of [{...payload,error:{message:'unknown'}},{...payload,status:'incomplete'}, {...payload,output:payload.output.slice(1)},
    {...payload,usage:{...xResult.usage,server_side_tool_usage_details:{x_search_calls:0}}},
    {...payload,usage:{...xResult.usage,server_side_tool_usage_details:{x_posts_fetched:0}}}]) {
    const check = {...range};
    assert.deepEqual(parseX(data,check),[]);
    assert.equal(check.costUSD,1.6);
    assert.notEqual(check.status,'done');
  }
});

test('X empty, declined and transport failures do not retry or infer neutral sentiment', async () => {
  for (const [expected,search] of [['empty',()=>json({...xResult,citations:[],output:[{type:'x_search_call'}],output_text:'POSTS: none'})],
    ['unavailable',()=>json({secret:'raw-error'},402)],['unavailable',()=>{throw Error('raw-error')} ]]) {
    const calls = mock({search});
    const run = await analyze({...request,analysts:['social']},config());
    assert.equal(calls.searches.length,1);
    assert.equal(run.status,'completed');
    assert.equal(run.xReview.status,expected);
    assert.equal(run.agents.find(a => a.role === 'sentiment').status,'пропущен');
    assert.doesNotMatch(JSON.stringify(run),/raw-error/);
    assert.match(quality(run).issues.join(' '),/HTTP 503.*настроя/);
  }
});

test('parallel technical/news reports finish before bond fundamentals and ratings stay distinct from trader actions', async t => {
  const oldParser = globalThis.DOMParser;
  t.after(() => { if (oldParser) globalThis.DOMParser = oldParser; else delete globalThis.DOMParser; });
  const article = { title:'Аукцион ОФЗ 26238', source:'Газета', pubDate:'Wed, 03 Jan 2024 11:00:00 GMT',
    link:'https://news.google.com/rss/articles/Example' };
  globalThis.DOMParser = class { parseFromString() {
    return {querySelector:()=>null,querySelectorAll:()=>[{querySelector:key=>({textContent:article[key] ?? ''})}]};
  }};
  let release;
  const barrier = new Promise(resolve => { release=resolve; });
  const calls = mock({
    feed:() => ({status:200,body:'<rss/>'}),
    generate:async prompt => {
      if (prompt.startsWith('Ты аналитик. Роль — Техник')) {
        await barrier;
        return chat('Котировка из технического отчёта\nЦена закрытия 2024-01-03 — 25,74%\nRating: Hold');
      }
      if (prompt.startsWith('Ты аналитик. Роль — Новости')) { release(); return chat('Проверка фактов из новостей\nRating: Hold'); }
      if (prompt.startsWith('Ты аналитик. Роль — Исследовательский менеджер')) return chat('Rating: Underweight');
      if (prompt.startsWith('Ты аналитик. Роль — Трейдер')) return chat('Action: Sell');
      if (prompt.startsWith('Ты аналитик. Роль — Портфельный менеджер')) return chat('Rating: Sell');
      return chat('Rating: Hold');
    }
  });
  const run = await analyze(bond,config());
  assert.equal(calls.searches.length,1);
  assert.doesNotMatch(calls.searches[0].body,/do-not-send-original-query/);
  assert.match(calls.searches[0].body,/SU26238RMFS4.*RU000A1038V6/);
  assert.ok(calls.prompts.every(p => p.includes(postURL)));
  assert.match(calls.prompts[2],/Фундаментал/);
  assert.match(calls.prompts[2],/Котировка из технического отчёта/);
  assert.match(calls.prompts[2],/Проверка фактов из новостей/);
  assert.match(calls.prompts[2],/технический дефолт/i);
  assert.equal(run.bond.dirtyPrice,256.34);
  assert.equal(run.bond.hasDefault,null);
  assert.equal(run.versions[0].rating,'REVIEW');
  assert.match(run.versions[0].text,/ручная проверка.*UNDERWEIGHT.*SELL/s);
  assert.equal(decision(run,'Основание изменения: Конкретный новый риск снижения выплат.\nRating: Sell').rating,'SELL');
  const review = quality(run);
  assert.equal(review.reports,11);
  assert.equal(review.cited,11);
  assert.equal(review.positions,0);
  assert.match(review.issues.join(' '),/25,74.*25,45.*различаются.*пять градаций.*ручная проверка/);
  assert.doesNotMatch(review.issues.join(' '),/до завершения/);
  const reordered = structuredClone(run);
  const index = reordered.pipeline.findIndex(e => e.role === 'fundamentals');
  reordered.pipeline.unshift(reordered.pipeline.splice(index,1)[0]);
  assert.match(quality(reordered).issues.join(' '),/Фундаментал.*до завершения/);
});

test('X success enables a selected sentiment analyst after an optional feed fails', async () => {
  const calls = mock();
  const run = await analyze({...request,analysts:['social']},config());
  assert.equal(run.agents.find(a => a.role === 'sentiment').status,'готово');
  assert.match(calls.prompts[0],/Сентимент/);
  assert.equal(calls.searches.length,1);
});

test('interrupted reports keep delivered texts, quote data and accounting without an invented verdict', async () => {
  const cfg = config(), controller = new AbortController();
  const calls = mock({generate:(_prompt,n) => {
    if (n===3) {controller.abort(); throw Error('cancel');}
    return chat('Принятый ответ '+n+'\nRating: Hold');
  }});
  let partial;
  await assert.rejects(analyze(request,cfg,null,controller.signal),error => {
    partial=error.partialRun;
    return error.name === 'AbortError';
  });
  assert.equal(partial.status,'stopped');
  assert.equal(partial.xReview.costUSD,1.6);
  assert.equal(partial.agents.filter(a=>a.status==='готово').length,2);
  assert.equal(partial.pipeline.at(-1).outcome,'stopped');
  assert.equal(partial.versions.length,0);
  assert.equal(partial.callLog.at(-1).status,'stopped');
  await assert.rejects(ask(partial,{mode:'all',text:'?'},cfg),/завершите/);
  await assert.rejects(revise(partial,0,cfg),/завершите/);
  for (const format of ['docx','xlsx']) {
    const xml = Object.values(officeFiles(partial,format).files).join('');
    assert.match(xml,/Принятый ответ 2/);
    assert.match(xml,/Анализ остановлен/);
    assert.match(xml,/Нет итогового заключения/);
  }
  assert.equal(calls.prompts.length,3);
  assert.equal(calls.searches.length,1);
});

test('historical archive has no new confidence or votes and rejects ambiguous labels', () => {
  assert.equal(explicit('Может быть Sell'),undefined);
  assert.equal(explicit('Rating: Buy or Hold'),undefined);
  assert.equal(explicit('Action: Overweight',true),undefined);
  assert.equal(position({role:'trader',status:'готово',body:'Rating: Underweight\nAction: Sell'}),'Действие в тексте · Продавать (Action: Sell)');
  const archive = {request:bond,versions:[],agents:[{role:'market',body:'Rating: Hold',status:'готово'}],
    bond:{priceDate:'2024-01-03',pricePercent:25.45,faceValue:1000,accruedDate:'2024-01-03',accruedInterest:1.84,
      currency:'USD',settlementCurrency:'RUB',hasTechnicalDefault:true,hasDefault:false}};
  const copy = structuredClone(archive);
  const review = quality(archive);
  assert.match(review.notes.join(' '),/валюты.*не пересчитывалась.*Журнала этапов нет/);
  assert.match(review.issues.join(' '),/технического дефолта/);
  assert.equal(review.cited,1);
  assert.deepEqual(copy,archive);
});

test('Reddit bond search checks issue, post date and URL before admitting a source', async () => {
  const paper = {id:'abc',title:'ОФЗ 26238 и купоны',selftext:'Проверка платежей',created_utc:1704283200,permalink:'/r/bonds/comments/abc/post/'};
  const children = [paper,{...paper,id:'def',permalink:'/r/bonds/comments/def/post/',created_utc:1704369600},
    {...paper,id:'hij',permalink:'https://other.invalid/r/bonds/comments/hij/post/'},
    {...paper,id:'mno',permalink:'/r/bonds/comments/mno/post/',title:'ОФЗ 26240 и купоны'},
    {...paper,id:'xyz',permalink:'/r/bonds/comments/xyz/post/',selftext:'[removed]'}].map(data => ({kind:'t3',data}));
  const calls = mock({feed:url => url.hostname === 'www.reddit.com' ? json({data:{children}}) : json({},503)});
  const cfg = config(); cfg.xSearch = null;
  const run = await analyze({...bond,analysts:['social']},cfg);
  assert.deepEqual(run.research.map(p => p.url),['https://www.reddit.com/r/bonds/comments/abc/post/']);
  assert.equal(run.feeds.filter(f => f.status === 'failed').length,1);
  assert.match(calls.prompts[0],/Сентимент/);
  assert.ok(calls.feeds.every(f => f.method === 'GET' && !f.url.includes(bond.ticker)));
});

test('X cancellation during the first request saves the quote and does not start analysts',async () => {
  const controller = new AbortController();
  const calls = mock({ search:() => { controller.abort(); throw Error('interrupted'); } });
  await assert.rejects(analyze(request,config(),null,controller.signal), e => {
    const run = e.partialRun;
    assert.equal(run.status,'stopped');
    assert.equal(run.stock.price,101);
    assert.equal(run.xReview.costUSD,null);
    assert.match(run.xReview.message,/остановлен/);
    assert.equal(run.pipeline.length,0);
    return e.name === 'AbortError';
  });
  assert.equal(calls.searches.length,1);
  assert.equal(calls.prompts.length,0);
});

test('failed analysis retains earlier answers, X cost from decimal ticks and a safe error',async () => {
  const calls = mock({search:()=>json({...xResult,usage:{...xResult.usage,cost_in_usd_ticks:'160600000'}}),
    generate:(_prompt,index) => index === 2 ? json({error:'do-not-copy'},429) : chat('Rating: Hold')});
  await assert.rejects(analyze(request,config()),e => {
    const run = e.partialRun;
    assert.equal(run.status,'failed');
    assert.equal(run.xReview.costUSD,0.01606);
    assert.equal(run.agents.filter(a => a.status === 'готово').length,1);
    assert.equal(run.versions.length,0);
    assert.doesNotMatch(JSON.stringify(run),/do-not-copy/);
    assert.match(run.error,/HTTP 429/);
    return true;
  });
  assert.equal(calls.searches.length,1);
  assert.equal(calls.prompts.length,2);
});
