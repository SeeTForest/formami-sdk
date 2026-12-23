import assert from 'node:assert/strict';
import test from 'node:test';
import { PolicyEngine } from '../core/index.js';
import { createWebAnalytics, type FormamiTracker } from '../web/index.js';
import { baseConfig } from './helpers.js';
const id = '123e4567-e89b-42d3-a456-426614174000';
const page = { page_id: id, snapshot_seq: 1, visible_ms: 1000, active_ms: 500, depth_pct: 30, page_key: 'zh:home', synthetic: false, game_available: true, scrolled: false };
const round = { page_id: id, round_id: id, snapshot_seq: 1, mode: 'black-hole', scope: 'full', total: 100, cleared: 10, full_total: 100, duration_ms: 500, completed: false, reason: 'progress', sound_scheme: 'felt-piano', muted: false, initial_scheme: 'handpan', initial_muted: true, scheme_changes: 1, mute_changes: 1, chord_size: 0, guide_opened: false, synthetic: false, start_kind: 'default' };
test('telemetry accepts complete maximum-context round and cumulative page snapshots', () => {
  const policy = new PolicyEngine(baseConfig({ platform: 'web', architecture: 'x64', locale: 'zh-CN', channel: 'web', accessType: 'manual' }));
  assert.ok(Object.keys(policy.createEventRequest('game_round_summary', { ...round, synthetic: true, run_id: id }).request.payload.data!).length <= 40);
  policy.validateEvent('page_summary', page);
  policy.validateEvent('game_round_summary', { ...round, cleared: 100, completed: true });
});
test('telemetry rejects invalid count types, states, scope, raw query and test identity', () => {
  const p = new PolicyEngine(baseConfig());
  for (const patch of [{active_ms:1001},{depth_pct:101},{snapshot_seq:0},{entry_domain:'https://example.com?q=private'},{page_key:'/home?q=private'},{synthetic:true},{run_id:id},{visible_ms:true},{entry_channel:'raw-campaign'}]) assert.throws(() => p.validateEvent('page_summary', {...page,...patch}));
  for (const patch of [{cleared:0},{cleared:101},{total:101},{completed:true},{mode:'unknown'},{muted:1},{start_kind:'other'},{round_id:'durable-user'}]) assert.throws(() => p.validateEvent('game_round_summary', {...round,...patch}));
});
test('page metadata is strict and remains separate from custom events', () => {
 const p = new PolicyEngine(baseConfig());
 assert.deepEqual(p.createPageRequest({path:'/',page_id:id,synthetic:false}).payload.data,{page_id:id,synthetic:false});
 assert.throws(()=>p.createPageRequest({path:'/',page_id:id,synthetic:true}));
 assert.throws(()=>p.createPageRequest({path:'/',page_id:id,synthetic:false,run_id:id}));
});
test('Web captures event page at enqueue before a soft navigation', async () => {
 let path = '/old'; const payloads: Record<string, unknown>[] = [];
 const tracker = {track: async (fn: (p: Record<string,unknown>)=>Record<string,unknown>) => {payloads.push(fn({url:'/new'}));},identify:async()=>{}} as unknown as FormamiTracker;
 const client = createWebAnalytics({...baseConfig(),initialConsent:'granted',tracker,eventPage:()=>({path,referrer:'https://outside.test/private?q=secret#private'})});
 assert.equal(client.track('blog_interaction',{page_id:id,action_id:id,action:'atlas_read',synthetic:false}).accepted,true);
 path='/new'; await client.flush(); assert.equal(payloads[0]?.url,'/old'); assert.equal(payloads[0]?.referrer,'https://outside.test');
});

test('referrer strips external paths and internal queries and never invents a source', () => {
 const p = new PolicyEngine(baseConfig());
 assert.equal(p.normalizeReferrer('https://outside.test/private?q=sensitive#hash'),'https://outside.test');
 assert.equal(p.normalizeReferrer('https://product.example.test/old?q=secret#hash'),'https://product.example.test/old');
 assert.equal(p.normalizeReferrer(), '');
 assert.equal(p.normalizeReferrer('https://user:pass@outside.test/'), '');
 assert.equal(p.createPageRequest({path:'/new'}).payload.referrer, '');
});

test('legacy events accept optional synthetic metadata but reject partial or invalid markers', () => {
 const p = new PolicyEngine(baseConfig());
 p.validateEvent('contact_requested',{contact_type:'email',synthetic:true,run_id:id});
 p.validateEvent('contact_requested',{contact_type:'email'});
 const data=p.createEventRequest('contact_requested',{contact_type:'email',synthetic:true,run_id:id}).request.payload.data!;
 p.validateTrackerEvent('contact_requested',data);
 for (const marker of [{synthetic:true},{run_id:id},{synthetic:false,run_id:id},{synthetic:true,run_id:'user-id'}]) assert.throws(()=>p.validateEvent('contact_requested',{contact_type:'email',...marker}));
});

test('blog signals use enums only and preserve verification boundaries', () => {
  const p = new PolicyEngine(baseConfig());
  for (const entry_channel of ['ai', 'video', 'community']) {
    p.validateEvent('page_summary', { ...page, entry_channel, is_article: true });
  }
  const fields = { page_id: id, action_id: id, synthetic: false };
  p.validateEvent('blog_interaction', { ...fields, action: 'featured' });
  const signal = { ...fields, kind: 'feature_error', feature: 'copy' };
  p.validateEvent('blog_diagnostic', signal);
  p.validateEvent('blog_diagnostic', { ...signal, kind: 'dead_click', synthetic: true, run_id: id });
  for (const patch of [{ synthetic: true }, { feature: 'selector' }, { kind: 'exception' },
    { message: 'raw' }, { target_key: 'zh:profile' }, { action_id: 'stable' }]) {
    assert.throws(() => p.validateEvent('blog_diagnostic', { ...signal, ...patch }));
  }
});

test('manual page and action preserve capture milliseconds before queued delivery', async () => {
  const payloads: Record<string, unknown>[] = [];
  const tracker = {track: async (fn: (p: Record<string,unknown>)=>Record<string,unknown>) => {payloads.push(fn({}));},identify:async()=>{}} as unknown as FormamiTracker;
  const client = createWebAnalytics({...baseConfig(), initialConsent:'granted', tracker, autoTrack:false, performance:true});
  const start = Date.now();
  assert.ok(client.page({path:'/note',page_id:id,synthetic:false}).accepted);
  assert.ok(client.track('blog_interaction',{page_id:id,action_id:id,action:'featured',synthetic:false}).accepted);
  const end = Date.now();
  await client.flush();
  assert.equal(payloads.length, 2);
  for (const p of payloads) {
    const at = Number(p.timestamp)*1000 + Number(p.timestampOffsetMs);
    assert.ok(at >= start && at <= end);
  }
});

test('action_seq is optional, bounded and scoped to blog interactions', () => {
  const policy = new PolicyEngine(baseConfig());
  const action = { page_id: id, action_id: id, action: 'search', result_count: 1, synthetic: false };
  const legacy = policy.createEventRequest('blog_interaction', action).request.payload.data!;
  assert.ok(!('action_seq' in legacy));
  for (const action_seq of [1, 1_000_000]) {
    const data = policy.createEventRequest('blog_interaction', { ...action, action_seq }).request.payload.data!;
    assert.equal(data.action_seq, action_seq);
    policy.validateTrackerEvent('blog_interaction', data);
  }
  for (const action_seq of [0, -1, 1_000_001, 1.5, '1', true, null]) {
    assert.throws(() => policy.validateEvent('blog_interaction', { ...action, action_seq }));
  }
  assert.throws(() => policy.validateEvent('page_summary', { ...page, action_seq: 1 }));
});

test('same-millisecond search and click preserve host order evidence and original capture time', async () => {
  const payloads: Record<string, unknown>[] = [];
  const tracker = {
    track: async (transform: (p: Record<string, unknown>) => Record<string, unknown>) => {
      payloads.push(transform({}));
    },
    identify: async () => undefined,
  } as unknown as FormamiTracker;
  const client = createWebAnalytics({ ...baseConfig(), initialConsent: 'granted', tracker, autoTrack: false });
  const originalNow = Date.now;
  const common = { page_id: id, synthetic: false };
  const click = {
    ...common, action_id: '123e4567-e89b-42d3-a456-426614174001', action: 'search_click',
    action_seq: 2, target_key: 'zh:notes:introduction', position: 1,
  };
  try {
    Date.now = () => 1_800_000_000_000;
    assert.ok(client.track('blog_interaction', {
      ...common, action_id: id, action: 'search', action_seq: 1, result_count: 1,
    }).accepted);
    assert.ok(client.track('blog_interaction', click).accepted);
    assert.ok(client.track('blog_interaction', click).accepted);
    assert.equal(payloads.length, 0);
  } finally {
    Date.now = originalNow;
  }
  await client.flush();
  assert.deepEqual(payloads.map(p => [p.timestamp, p.timestampOffsetMs]), [
    [1_800_000_000, 0], [1_800_000_000, 0], [1_800_000_000, 0],
  ]);
  const data = payloads.map(p => p.data as Record<string, unknown>);
  assert.deepEqual(data.map(d => [d.action_id, d.action_seq]), [
    [id, 1], [click.action_id, 2], [click.action_id, 2],
  ]);
});
