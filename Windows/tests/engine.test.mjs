import { test, afterEach } from 'node:test';
import assert from 'node:assert/strict';
import {
  providers, roles, profileFor, ratesFor, validateProfile, isLocal, listModels, quota,
  estimate, estimateRoles, analyze, ask, revise, questionPlan
} from '../ui/engine.js';

// All network operations terminate at this in-process mock, including Yahoo and feeds.
const request = { ticker: 'AAPL', market: 'us', tradeDate: '2024-01-03', analysts: ['market'],
  debateRounds: 1, riskRounds: 1, webSearch: false, mode: 'live', budgetUSD: 1 };
const yahoo = { chart: { result: [{ meta: { symbol: 'AAPL', currency: 'USD' },
  timestamp: [1704196800, 1704283200], indicators: { quote: [{ close: [190.5, 192.25] }] } }] } };
const json = (data, status = 200) => ({ body: JSON.stringify(data), status });
const configFor = (primary, ...others) => ({ primaryID: primary.id, profiles: [primary, ...others], overrides: {} });
const cloud = id => ({ ...profileFor(id), hasKey: true });
const local = () => ({ ...profileFor('ollama'), model: 'local-model' });
const chat = { choices: [{ finish_reason: 'stop', message: { content: 'Ответ', reasoning_content: 'скрыто' } }],
  usage: { prompt_tokens: 100, completion_tokens: 50, cost: 0.0003 } };
const responses = { status: 'completed', output: [
  { type: 'reasoning', content: [{ text: 'скрыто' }] },
  { type: 'message', role: 'assistant', content: [{ type: 'output_text', text: 'Ответ' }] }
], usage: { input_tokens: 100, output_tokens: 50 } };
const claude = { stop_reason: 'end_turn', content: [{ type: 'thinking', text: 'скрыто' }, { type: 'text', text: 'Ответ' }],
  usage: { input_tokens: 90, cache_read_input_tokens: 5, cache_creation_input_tokens: 5, output_tokens: 50 } };
const gemini = { candidates: [{ finishReason: 'STOP', content: { parts: [{ thought: true, text: 'скрыто' }, { text: 'Ответ' }] } }],
  usageMetadata: { promptTokenCount: 100, candidatesTokenCount: 33, thoughtsTokenCount: 17 } };
const go = { ...chat, usage: { ...chat.usage, cost: 0, opencode: { billing_source: 'go', allowance: 0.00017 } } };
const limits = {
  openCodeGo: { usage: { rolling: { percent: 80, status: 'ok' }, weekly: { percent: 30, status: 'ok' }, monthly: { percent: 5, status: 'ok' } } },
  miniMaxPlan: { base_resp: { status_code: 0 }, model_remains: [{ model_name: 'general',
    current_interval_used_percent: '100%', current_weekly_used_percent: '9%', current_interval_status: 2, current_weekly_status: 1 }] },
  nanoGPT: { active: true, routing: { paidSpendPolicyAllowsBalance: false, recommendedMode: 'subscription',
    subscriptionQuotaAvailable: true }, weeklyInputTokens: { remaining: 205000 } },
  synthetic: { subscription: { limit: 135, requests: 25 } },
  ollamaCloud: { included: { balance_usd: 5.5, allowance_usd: 60 }, purchased: { balance_usd: 40 } }
};
const planPaths = {
  openCodeGo: ['/v1/usage', '/v1/models', '/openai/v1/chat/completions'],
  miniMaxPlan: ['/backend/account/token_plan/remains_percent', null, '/v1/chat/completions'],
  nanoGPT: ['/subscription/v1/usage', '/subscription/v1/models', '/v1/chat/completions'],
  synthetic: ['/v2/quotas', '/openai/v1/models', '/openai/v1/chat/completions'],
  ollamaCloud: ['/api/balance', '/v1/models', '/v1/chat/completions']
};
const catalogue = profile => ({ data: [
  { id: profile.model, type: 'chat', always_on: true, output_modalities: ['text'] },
  { id: 'embed', type: 'embedding', always_on: false },
  { id: 'infinite:test', type: 'embedding', always_on: true, output_modalities: ['text'] }
] });

function mock(reply, research = () => json({})) {
  const requests = [];
  globalThis.__testHost = async (action, p) => {
    assert.equal(action, 'http');
    if (p.url.startsWith('https://query1.finance.yahoo.com/')) return json(yahoo);
    if (!p.profileId) return research(p);
    requests.push(p);
    return reply(p, requests);
  };
  return requests;
}
afterEach(() => { delete globalThis.__testHost; });

test('demo covers the complete chain without model profiles, network or paid follow-ups', async () => {
  const run = await analyze({ ...request, ticker: '26238', market: 'bonds', mode: 'demo',
    analysts: ['fundamentals', 'market', 'news'], selectedSecid: 'SU26238RMFS4', debateRounds: 2, riskRounds: 3 });
  assert.equal(run.status, 'completed');
  assert.equal(run.bond.shortName, 'ОФЗ 26238');
  assert.equal(run.charts.length, 3);
  assert.deepEqual(run.agents.map(a => a.role), roles.slice(0, -1).map(r => r.id));
  assert.equal(run.agents.find(a => a.role === 'sentiment').status, 'пропущен');
  const next = await ask(run, { text: 'Рост доходности на 1 п.п.?', mode: 'roles', roles: ['fundamentals', 'market', 'market', 'sentiment'] });
  assert.deepEqual(next.questions[0].roles, ['fundamentals', 'market']);
  assert.ok(next.questions[0].answers.every(a => a.text.includes('-5.00%')));
  const guided = await ask(next, { text: 'Какие риски?', mode: 'conductor' });
  assert.deepEqual(guided.questions.at(-1).roles, ['market', 'conservative']);
  assert.match(guided.questions.at(-1).conductorSummary, /Дирижёр/);
  const changed = await revise(guided);
  assert.equal(changed.id, run.id);
  assert.equal(run.questions.length, 0);
  assert.equal(run.versions.length, 1);
  assert.deepEqual(changed.versions.map(v => v.kind), ['original', 'revised']);
  assert.match(changed.versions[1].text, /Учтена переписка/);
  assert.equal(changed.callLog.length, 0);
  await assert.rejects(ask(run, { text: ' ', mode: 'all' }), /вопрос/);
  await assert.rejects(ask(run, { text: '?', mode: 'roles', roles: ['sentiment'] }), /агента/);
  await assert.rejects(analyze({ ...request, ticker: 'ZZZZ', mode: 'demo' }), /учебн/);
});

test('quotes never invoke models, and invalid requests or inconsistent saved runs cannot be billed', async () => {
  const calls = mock(() => assert.fail('unexpected model request'));
  const run = await analyze({ ...request, mode: 'quotes' });
  assert.equal(run.stock.price, 192.25);
  assert.equal(run.versions.length + run.agents.length, 0);
  await assert.rejects(ask(run, { text: '?', mode: 'all' }), /завершите/);
  await assert.rejects(revise(run), /завершите/);
  const demo = await analyze({ ...request, mode: 'demo' });
  await assert.rejects(revise({ ...demo, educational: false }), /завершите/);
  await assert.rejects(analyze({ ...request, riskRounds: 4 }), /раунд/);
  for (const tradeDate of ['2024-02-30', '2999-01-01', '2024-2-1']) {
    await assert.rejects(analyze({ ...request, tradeDate }), /дату/);
  }
  assert.equal(calls.length, 0);
});

test('presets, pricing changes, custom origins and local-only servers', () => {
  assert.equal(providers.length, 18);
  assert.deepEqual(providers.filter(p => p.isSubscription).map(p => p.id), Object.keys(limits));
  const profile = profileFor('openai');
  const config = configFor(profile);
  assert.equal(estimate(request, config).calls, 9);
  assert.equal(estimate({ ...request, mode: 'quotes' }, config).calls, 0);
  assert.equal(estimate({ ...request, market: 'bonds', analysts: ['market', 'news', 'social'], debateRounds: 2, riskRounds: 3 }, config).calls, 18);
  assert.deepEqual(ratesFor('openai', 'gpt-5.4-nano'), { inputRate: 0.2, outputRate: 1.25 });
  assert.deepEqual(ratesFor('openai', 'manual'), { inputRate: null, outputRate: null });
  const plan = profileFor('synthetic');
  const mixed = configFor(plan, profile);
  mixed.overrides.trader = profile.id;
  assert.equal(estimateRoles(['market'], mixed).total, 'По подписке');
  assert.match(estimateRoles(['market', 'trader'], mixed).total, /^Подписка \+ ≈ \$/);
  for (const p of providers.filter(p => !p.supportsCustomURL)) {
    assert.throws(() => validateProfile({ ...profileFor(p.id), baseURL: 'https://example.invalid' }), /адрес/);
  }
  const custom = { ...profileFor('custom'), model: 'm' };
  for (const baseURL of ['http://localhost.example.com', 'http://192.168.1.1', 'https://u:p@test.invalid', 'https://test.invalid/?token=0',
    'http://127.0.0.1@else.invalid', 'file:///tmp', 'https://example.invalid/v1/../v2', 'https://example.invalid/%2F', 'http://127.1']) {
    assert.throws(() => validateProfile({ ...custom, baseURL }));
  }
  assert.ok(isLocal({ ...custom, baseURL: 'http://[::1]:9555/v1' }));
  assert.throws(() => validateProfile({ ...local(), model: 'test-cloud' }), /Ollama Cloud/);
  assert.throws(() => validateProfile({ ...local(), baseURL: 'https://host.invalid/v1' }), /локального/);
  assert.throws(() => validateProfile({ ...profileFor('gemini'), model: 'a/b' }), /идентификатор/);
  assert.throws(() => validateProfile({ ...profileFor('miniMaxPlan'), model: 'MiniMax-M4-Highspeed' }), /M Plan/);
});

test('all non-plan API formats, token counts, model filters and routes', async () => {
  for (const info of providers.filter(p => !p.isSubscription)) {
    const profile = info.isLocal ? profileFor(info.id) : cloud(info.id);
    if (!profile.model) profile.model = 'mock';
    if (info.id === 'custom') Object.assign(profile, { baseURL: 'https://example.invalid/v1/', inputRate: 1, outputRate: 1 });
    const provider = info.id;
    const calls = mock(p => {
      assert.equal(p.profileId, profile.id);
      assert.equal(p.auth, info.isLocal ? undefined : ['anthropic', 'gemini'].includes(provider) ? provider : 'bearer');
      assert.equal(p.key, undefined);
      if (p.method === 'GET') {
        assert.ok(p.url.endsWith('/models'));
        assert.equal(p.body, undefined);
        return json(provider === 'gemini' ? { models: [{ name: 'models/mock' }, { name: 'models/other', supportedGenerationMethods: ['embed'] }] }
          : { data: [{ id: 'mock' }, { id: 'mock' }, { id: 'invalid\n' }, ...(provider === 'ollama' ? [{ id: 'a-cloud' }] : [])] });
      }
      const body = JSON.parse(p.body);
      assert.equal(p.method, 'POST');
      if (provider === 'anthropic') {
        assert.equal(p.headers['anthropic-version'], '2023-06-01');
        assert.ok(p.url.endsWith('/messages'));
        return json(claude);
      }
      if (provider === 'gemini') {
        assert.ok(p.url.endsWith('/models/' + profile.model + ':generateContent'));
        assert.equal(body.generationConfig.maxOutputTokens, 2048);
        return json(gemini);
      }
      if (provider === 'xai' || provider === 'openai') {
        assert.ok(p.url.endsWith('/responses'));
        assert.equal(body.store, false);
        assert.equal(body.max_output_tokens, 2048);
        if (provider === 'xai') assert.equal(body.reasoning.effort, 'low');
        return json(responses);
      }
      assert.ok(p.url.endsWith('/chat/completions'));
      assert.equal(body.stream, false);
      assert.equal(body[provider === 'groq' ? 'max_completion_tokens' : 'max_tokens'], 2048);
      if (provider === 'ollama') assert.equal(body.temperature, 0.25);
      return json(chat);
    });
    assert.deepEqual(await listModels(profile), ['mock']);
    const run = await analyze(request, configFor(profile));
    assert.equal(calls.length, 10);
    assert.equal(run.callLog.length, 9);
    assert.equal(run.callLog[0].inputTokens, 100);
    assert.equal(run.callLog[0].outputTokens, 50);
    assert.equal(run.agents.find(a => a.role === 'market').body, 'Ответ');
    assert.ok(!JSON.stringify(run).includes('скрыто'));
    if (provider === 'openrouter') assert.ok(Math.abs(run.estimatedCostUSD - 9 * 0.0003) < 1e-9);
    if (info.isLocal) assert.equal(run.estimatedCostUSD, 0);
  }
});

test('all plan catalogues and quota endpoints, session continuity, token accounting and follow-ups', async () => {
  for (const [provider, [quotaPath, listPath, postPath]] of Object.entries(planPaths)) {
    const profile = cloud(provider), config = configFor(profile);
    const calls = mock(p => {
      assert.equal(p.auth, 'bearer');
      assert.equal(p.profileId, profile.id);
      assert.ok(p.headers['User-Agent'].startsWith('TradingAgentWindows/'));
      if (p.method === 'GET') {
        if (p.url === profile.baseURL + quotaPath) return json(limits[provider]);
        assert.ok(listPath);
        assert.equal(p.url, profile.baseURL + listPath);
        return json(catalogue(profile));
      }
      assert.equal(p.url, profile.baseURL + postPath);
      assert.equal(JSON.parse(p.body).max_tokens, 4096);
      if (provider !== 'openCodeGo') assert.equal(p.headers['x-opencode-session'], undefined);
      return json(provider === 'openCodeGo' ? go : chat);
    });
    const models = await listModels(profile);
    assert.ok(models.includes(profile.model));
    if (['openCodeGo', 'synthetic'].includes(provider)) assert.deepEqual(models, [profile.model]);
    calls.length = 0;
    const first = await analyze({ ...request, budgetUSD: 0 }, config);
    const next = await ask(first, { mode: 'roles', roles: ['market'], text: 'Тест' }, config);
    assert.equal(next.callLog.length, 10);
    assert.equal(next.estimatedCostUSD, 0);
    assert.ok(next.callLog.every(entry => entry.subscription === providers.find(p => p.id === provider).title));
    assert.equal(next.callLog.reduce((sum, entry) => sum + entry.inputTokens, 0), 1000);
    const quotaCalls = calls.filter(p => p.url === profile.baseURL + quotaPath);
    assert.equal(quotaCalls.length, provider === 'openCodeGo' ? 10 : 2);
    if (provider === 'openCodeGo') {
      assert.ok(calls.filter(p => p.method === 'POST').every(p => p.headers['x-opencode-session'] === first.id));
      assert.ok(next.callLog.every(entry => entry.allowanceUSD === 0.00017));
    }
    mock(() => json({}));
    await assert.rejects(quota(profile), /лимиты/);
  }
});

test('plan safeguards reject missing models, exhausted or degraded quotas, fallback and unexpected charges', async () => {
  const blocked = [
    ['miniMaxPlan', limits.miniMaxPlan, 'MiniMax-M3.1-Flash'],
    ['nanoGPT', { routing: { paidSpendPolicyAllowsBalance: true } }],
    ['nanoGPT', { ...limits.nanoGPT, dailyInputTokens: { remaining: 10, degraded: true } }],
    ['nanoGPT', { ...limits.nanoGPT, weeklyInputTokens: { remaining: 0 } }],
    ['openCodeGo', { usage: { ...limits.openCodeGo.usage, rolling: { percent: 100, status: 'ok' } } }],
    ['openCodeGo', { usage: { ...limits.openCodeGo.usage, weekly: { percent: 90, status: 'rate-limited' } } }],
    ['synthetic', { subscription: { requests: 10, limit: 10 } }],
    ['ollamaCloud', { included: { balance_usd: 0, allowance_usd: 60 }, purchased: { balance_usd: 40 } }],
    ['ollamaCloud', { included: { session: { remaining_percent: 30 }, weekly: { remaining_percent: 0 } } }]
  ];
  for (const [provider, data, model] of blocked) {
    const profile = cloud(provider);
    if (model) profile.model = model;
    const calls = mock(p => json(p.url.endsWith('/models') ? catalogue(profile) : data));
    await assert.rejects(analyze(request, configFor(profile)), /квота|Subscription only|лимиты/);
    assert.ok(calls.every(p => p.method === 'GET'));
  }
  const profile = cloud('openCodeGo'), config = configFor(profile);
  const absent = mock(() => json({ data: [] }));
  await assert.rejects(analyze(request, config), /каталоге/);
  assert.equal(absent.length, 1);
  for (const opencode of [null, { billing_source: 'byok' }, { billing_source: 'balance' }]) {
    const calls = mock(p => {
      if (p.method === 'GET') return json(p.url.endsWith('/models') ? catalogue(profile) : limits.openCodeGo);
      return json({ ...go, usage: { ...go.usage, opencode } });
    });
    await assert.rejects(analyze(request, config), /источник оплаты|вне плана/);
    assert.equal(calls.filter(p => p.method === 'POST').length, 1);
  }
  const charged = mock(() => json(chat));
  await assert.rejects(analyze(request, configFor({ ...cloud('openrouter'), inputRate: 0, outputRate: 0 })), /списании/);
  assert.equal(charged.length, 1);
});

test('live sequence, skipped feeds, repeated rounds, prior dialogue and xAI billing ticks', async () => {
  const profile = cloud('xai'), config = configFor(profile);
  const calls = mock((_p, requests) => json({ status: 'completed', output_text: 'Реплика ' + requests.length,
    usage: { input_tokens: 30, output_tokens: 9, cost_in_usd_ticks: 10_000_000 } }));
  const initial = await analyze({ ...request, analysts: ['market', 'news', 'social'], debateRounds: 2, riskRounds: 3 }, config);
  assert.equal(initial.agents.length, 12);
  assert.equal(initial.callLog.length, 17);
  assert.equal(initial.agents.find(a => a.role === 'sentiment').status, 'пропущен');
  assert.match(initial.agents.find(a => a.role === 'bear').body, /Раунд 2/);
  assert.match(initial.versions[0].text, /Реплика 17/);
  const next = await ask(initial, { mode: 'roles', roles: ['market'], text: 'Поясни расчёт', budgetUSD: 1 }, config);
  const changed = await revise(next, 1, config);
  assert.equal(changed.callLog.length, 19);
  assert.ok(Math.abs(changed.estimatedCostUSD - 0.019) < 1e-9);
  assert.match(changed.versions[1].text, /Реплика 19/);
  const prompts = calls.map(p => JSON.parse(p.body).input);
  assert.match(prompts[0], /192.25/);
  assert.match(prompts[16], /Реплика 16/);
  assert.match(prompts[17], /Поясни расчёт/);
  assert.match(prompts[18], /Реплика 18/);
  await assert.rejects(revise(initial, 0.019, config), /Бюджета/);
  assert.equal(calls.length, 19);
});

test('local model gets a bounded prompt with dated research, including its original source', async () => {
  const post = { body: '$AAPL Synthetic earnings discussion', id: 12, created_at: '2024-01-02T13:30:00Z',
    symbols: [{ symbol: 'AAPL' }], user: { username: 'author' } };
  const calls = mock(() => json(chat), () => json({ symbol: { symbol: 'AAPL' }, messages: [post] }));
  const run = await analyze({ ...request, analysts: ['social'] }, configFor(local()));
  const sentiment = run.agents.find(a => a.role === 'sentiment');
  assert.equal(sentiment.status, 'готово');
  assert.ok(sentiment.sources.includes('https://stocktwits.com/author/message/12'));
  const prompt = JSON.parse(calls[0].body).messages[0].content;
  assert.match(prompt, /Synthetic earnings/);
  assert.match(prompt, /2024-01-02/);
  assert.match(prompt, /недоверенные/);
  assert.match(prompt, /80 слов/);
});

test('role overrides are validated as a group, route independently and update cost after each call', async () => {
  const base = local(), other = cloud('openai'), conductor = profileFor('anthropic');
  const config = configFor(base, other, conductor);
  const calls = mock(p => json(p.provider === 'anthropic' ? claude : p.provider === 'openai' ? responses : chat));
  const first = await analyze(request, config);
  config.overrides = { market: other.id, conductor: conductor.id };
  const options = { text: 'Поясните', mode: 'roles', roles: ['market'], includeConductor: true, budgetUSD: 1 };
  await assert.rejects(ask(first, options, config), /ключ/);
  conductor.hasKey = true;
  await assert.rejects(ask(first, { ...options, budgetUSD: 0 }, config), /бюджет/);
  await assert.rejects(ask(first, { ...options, budgetUSD: 0.0001 }, config), /резервировать/);
  assert.equal(calls.length, 9);
  const steps = [];
  const next = await ask(first, options, config, (_, amount, count) => steps.push([amount, count]));
  assert.equal(calls[9].profileId, other.id);
  assert.equal(calls[10].profileId, conductor.id);
  assert.equal(calls[10].auth, 'anthropic');
  assert.match(next.questions[0].conductorSummary, /Anthropic/);
  assert.match(next.questions[0].answers[0].model, /OpenAI/);
  assert.ok(Math.abs(next.estimatedCostUSD - 0.001) < 1e-9);
  assert.deepEqual(steps.at(-1), [next.estimatedCostUSD, 11]);
});

test('partial, malformed or failed replies are rejected without copying server details into errors', async () => {
  for (const [profile, payload] of [
    [cloud('openai'), { ...responses, status: 'incomplete' }],
    [cloud('gemini'), { candidates: [{ ...gemini.candidates[0], finishReason: 'SAFETY' }] }],
    [cloud('anthropic'), { ...claude, stop_reason: 'max_tokens' }],
    [local(), { choices: [{ ...chat.choices[0], finish_reason: 'length' }] }],
    [local(), { error: { message: 'private' } }]
  ]) {
    const calls = mock(() => json(payload));
    await assert.rejects(analyze(request, configFor(profile)), /незавершённый|ошибку/);
    assert.equal(calls.length, 1);
  }
  for (const status of [302, 401, 429, 500]) {
    mock(() => json({ error: 'private' }, status));
    await assert.rejects(analyze(request, configFor(local())), e => e.status === status && !e.message.includes('private'));
  }
});

test('cancelled follow-up never creates a revision and spent money counts on the next attempt', async () => {
  const config = configFor(cloud('xai'));
  const controller = new AbortController();
  const calls = mock((_p, requests) => {
    if (requests.length === 10) controller.abort();
    return json({ ...responses, usage: { cost_in_usd_ticks: requests.length === 10 ? 1_000_000_000 : 0 } });
  });
  const run = await analyze(request, config);
  await assert.rejects(revise(run, 1, config, null, controller.signal), { name: 'AbortError' });
  await assert.rejects(revise(run, 0.1, config), /Бюджета/);
  assert.equal(run.versions.length, 1);
  assert.equal(run.callLog.length, 9);
  assert.equal(calls.length, 10);
});

test('HTTP 4xx releases the reservation, missing usage preserves it and an unknown rate stops before generation', async () => {
  const profile = cloud('xai'), config = configFor(profile);
  const calls = mock((_p, requests) => {
    if (requests.length === 10) return json({}, 429);
    if (requests.length === 11) return json({ output_text: 'Ответ без данных об использовании' });
    return json({ ...responses, usage: { cost_in_usd_ticks: 0 } });
  });
  const first = await analyze(request, config);
  assert.equal(first.estimatedCostUSD, 0);
  await assert.rejects(revise(first, 1, config), /429/);
  const amount = (new TextEncoder().encode(JSON.parse(calls.at(-1).body).input).length + 512) * 2 + 4096 * 6;
  const next = await revise(first, amount / 1e6, config);
  assert.equal(next.estimatedCostUSD, amount / 1e6);
  assert.match(next.callLog.at(-1).detail, /резерв/);
  Object.assign(profile, { model: 'unknown', ...ratesFor('xai', 'unknown') });
  await assert.rejects(revise(next, 1, config), /тариф/);
  assert.equal(calls.length, 11);
});

test('all and conductor modes never target skipped roles, and a conductor has its own route', async () => {
  const primary = local(), conductor = cloud('anthropic');
  const config = configFor(primary, conductor);
  config.overrides.conductor = conductor.id;
  const calls = mock(p => json(p.provider === 'anthropic' ? claude : chat));
  const run = await analyze({ ...request, analysts: [] }, config);
  const answer = await ask(run, { mode: 'all', text: 'Разбор' }, config);
  assert.deepEqual(answer.questions[0].roles, run.agents.filter(a => a.status === 'готово').map(a => a.role));
  assert.equal(answer.questions[0].answers.length, 8);
  const summary = await ask(answer, { mode: 'conductor', text: 'Новости', budgetUSD: 1 }, config);
  assert.deepEqual(summary.questions.at(-1).roles, ['portfolio_manager']);
  assert.equal(calls.at(-1).profileId, conductor.id);
  assert.equal(summary.callLog.at(-1).role, 'conductor');
  assert.match(summary.questions.at(-1).conductorSummary, /Anthropic/);
});

test('conductor previews follow the typed question and ignore unrelated keys and budgets', async () => {
  const base = local(), missingKey = profileFor('openai'), paid = cloud('anthropic');
  const calls = mock(() => json(chat));
  const run = await analyze({ ...request, analysts: ['market', 'fundamentals'] }, configFor(base));
  const config = configFor(missingKey, paid, base);
  config.overrides = { market: base.id, conservative: base.id, conductor: base.id, fundamentals: paid.id };
  const options = { mode: 'conductor', text: ' ', includeConductor: true, budgetUSD: 0 };
  assert.deepEqual(questionPlan(run, options).recipients, []);
  options.text = 'Какие новости?';
  assert.deepEqual(questionPlan(run, options).recipients, ['fundamentals', 'conductor']);
  await assert.rejects(ask(run, options, config), /бюджет/);
  assert.equal(calls.length, run.callLog.length);

  options.text = '  Какие риски?  ';
  const { recipients } = questionPlan(run, options);
  assert.deepEqual(recipients, ['market', 'conservative', 'conductor']);
  assert.equal(estimateRoles(recipients, config).total, '≈ $0.00');
  const next = await ask(run, options, config);
  assert.deepEqual(next.callLog.slice(run.callLog.length).map(c => c.role), recipients);
  assert.equal(next.questions[0].text, 'Какие риски?');
  assert.equal(next.estimatedCostUSD, 0);
  assert.ok(calls.every(p => p.profileId === base.id));
});

test('selected, all and fallback previews match generation, including optional summaries', async () => {
  const config = configFor(local());
  mock(() => json(chat));
  const run = await analyze(request, config);
  const active = run.agents.filter(a => a.status === 'готово').map(a => a.role);
  for (const [options, expected] of [
    [{ mode: 'roles', roles: ['news', 'market', 'market'] }, ['market']],
    [{ mode: 'roles', roles: ['market'], includeConductor: true }, ['market', 'conductor']],
    [{ mode: 'all' }, active],
    [{ mode: 'all', includeConductor: true }, [...active, 'conductor']],
    [{ mode: 'conductor' }, ['portfolio_manager', 'conductor']]
  ]) {
    const question = { ...options, text: 'Новости' };
    assert.deepEqual(questionPlan(run, question).recipients, expected);
    const next = await ask(run, question, config);
    assert.deepEqual(next.callLog.slice(run.callLog.length).map(c => c.role), expected);
  }
  const empty = { mode: 'roles', roles: ['news'], text: 'Новости', includeConductor: true };
  assert.deepEqual(questionPlan(run, empty).recipients, []);
  await assert.rejects(ask(run, empty, config), /агента/);
});

test('revision checks only the current portfolio manager, even with unconfigured profiles elsewhere', async () => {
  const base = local(), missingKey = profileFor('openai'), paid = cloud('anthropic');
  const calls = mock(() => json(chat));
  const run = await analyze(request, configFor(base));
  const config = configFor(missingKey, paid, base);
  config.overrides = { conductor: paid.id };
  await assert.rejects(revise(run, 1, config), /ключ/);
  config.overrides.portfolio_manager = paid.id;
  await assert.rejects(revise(run, 0, config), /бюджет/);
  assert.equal(calls.length, run.callLog.length);
  config.overrides.portfolio_manager = base.id;
  const revised = await revise(run, 0, config);
  assert.deepEqual(revised.callLog.slice(run.callLog.length).map(c => c.role), ['portfolio_manager']);
  assert.equal(calls.at(-1).profileId, base.id);
  assert.equal(revised.versions.length, 2);
});

test('a delayed catalogue response cannot trigger generation after cancellation', async () => {
  const profile = cloud('openCodeGo');
  const controller = new AbortController();
  const calls = mock(() => {
    controller.abort();
    return json(catalogue(profile));
  });
  await assert.rejects(analyze(request, configFor(profile), null, controller.signal), { name: 'AbortError' });
  assert.equal(calls.length, 1);
  assert.equal(calls[0].method, 'GET');
});
