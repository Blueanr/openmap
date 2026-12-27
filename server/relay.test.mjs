import assert from 'node:assert/strict';
import { randomBytes } from 'node:crypto';
import { once } from 'node:events';
import test from 'node:test';
import { createRelay } from './index.mjs';

const env = {
  OPENMAP_TOKEN: randomBytes(32).toString('base64url'),
  AMAP_KEY: 'mock-A', BAIDU_AK: 'mock-B',
};
const query = { city: '北城', query: '湖畔书店' };
const start = { lng: 116.32, lat: 39.92 };
const end = { lng: 116.42, lat: 39.93 };
const png = Buffer.from('iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/qV0AAAAASUVORK5CYII=', 'base64');

// Only the client-to-relay connection is real. There is no external request
// or map key in these tests, including failure and timeout cases.
async function fixture(t, responder, config = env, timeout = 6500) {
  const calls = [];
  const server = createRelay(config, {
    timeout,
    upstream: async (url, options) => {
      calls.push({ url, ...options });
      return responder(url, options);
    },
  });
  server.listen(0, '127.0.0.1');
  await once(server, 'listening');
  t.after(() => server.close());
  const base = 'http://127.0.0.1:' + server.address().port + '/v1/';
  async function post(path, body, token = env.OPENMAP_TOKEN) {
    const response = await fetch(base + path, {
      method: 'POST',
      headers: { 'Content-Type': 'application/json; charset=utf-8', Authorization: 'Bearer ' + token },
      body: typeof body === 'string' ? body : JSON.stringify(body),
    });
    assert.match(response.headers.get('Cache-Control'), /no-store/);
    return { status: response.status, ...await response.json() };
  }
  return { post, calls };
}

for (const service of ['amap', 'baidu']) {
  const amap = service === 'amap';
  const tag = { service, crs: amap ? 'GCJ-02' : 'BD-09' };
  const from = { ...tag, ...start }, to = { ...tag, ...end };
  test(service + ' search restricts the city, tags coordinates and discards unrelated fields', async t => {
    const row = {
      ...query, name: 'A', address: 'B', other: 'private',
      location: amap ? '116.32,39.92' : start,
    };
    const { post, calls } = await fixture(t, () => Response.json(amap
      ? { status: '1', pois: [row, { name: 'empty' }] }
      : { status: 0, results: [row, { name: 'empty' }] }));
    assert.deepEqual(await post(service + '/search', query), {
      status: 200, ...tag, places: [{ name: 'A', address: 'B', ...start }],
    });
    const { url, redirect, cache } = calls[0];
    assert.equal(redirect, 'error');
    assert.equal(cache, 'no-store');
    assert.equal(url.origin + url.pathname, amap
      ? 'https://restapi.amap.com/v3/place/text' : 'https://api.map.baidu.com/place/v2/search');
    assert.equal(url.searchParams.get(amap ? 'keywords' : 'query'), query.query);
    assert.equal(url.searchParams.get(amap ? 'city' : 'region'), query.city);
    assert.equal(url.searchParams.get(amap ? 'citylimit' : 'city_limit'), 'true');
    assert.equal(url.searchParams.get(amap ? 'key' : 'ak'), amap ? env.AMAP_KEY : env.BAIDU_AK);
    assert.ok(!url.href.includes(env.OPENMAP_TOKEN));
  });

  test(service + ' driving and static maps preserve coordinate order and original geometry', async t => {
    const samples = Array.from({ length: 110 }, (_, i) => [116.32 + i / 1000, 39.92 + i % 2 * 0.01]);
    const line = samples.map(p => p.join(',')).join(';');
    const step = { instruction: '在<b>2 号出口</b>右转', [amap ? 'polyline' : 'path']: line };
    const one = { distance: '400', steps: [step], ...(amap ? { cost: { duration: '60', tolls: '0' } } : { duration: 60, toll: 0 }) };
    const { post, calls } = await fixture(t, url => {
      if (url.pathname.includes('static')) return new Response(png);
      return Response.json(amap ? { status: '1', route: { paths: [one, one, one, one] } }
        : { status: 0, result: { routes: [one] } });
    });
    const result = await post(service + '/route', { from, to });
    assert.equal(result.status, 200);
    assert.equal(result.crs, tag.crs);
    assert.equal(result.routes.length, amap ? 3 : 1);
    const { points, ...summary } = result.routes[0];
    assert.deepEqual(summary, { meters: 400, seconds: 60, steps: ['在2 号出口右转'], tolls: 0 });
    assert.equal(points.length, 60);
    assert.deepEqual(points.at(0), samples.at(0));
    assert.deepEqual(points.at(-1), samples.at(-1));
    assert.ok(points.every(p => samples.some(q => p[0] === q[0] && p[1] === q[1])));
    const { pathname, searchParams } = calls[0].url;
    assert.equal(pathname, amap ? '/v5/direction/driving' : '/directionlite/v1/driving');
    assert.equal(searchParams.get('origin'), amap ? '116.320000,39.920000' : '39.920000,116.320000');
    assert.equal(searchParams.get('destination'), amap ? '116.420000,39.930000' : '39.930000,116.420000');
    if (amap) assert.equal(searchParams.get('show_fields'), 'cost,polyline');
    for (const body of [{ point: to, zoom: 14 }, { point: to, zoom: 14, points }]) {
      const image = await post(service + '/map', body);
      assert.deepEqual(image, { status: 200, ...tag, image: png.toString('base64') });
    }
    assert.equal(calls[1].url.pathname, amap ? '/v3/staticmap' : '/staticimage/v2');
    assert.equal(calls[1].url.searchParams.get(amap ? 'location' : 'center'), '116.420000,39.930000');
    assert.equal(calls[1].url.searchParams.get('zoom'), '14');
    const path = calls[2].url.searchParams;
    assert.match(path.get('paths'), /116\.320000,39\.920000;/);
    assert.equal(path.has('zoom'), false);
    if (!amap) assert.equal(path.has('bbox'), true);
  });

  test(service + ' rejects wrong sources, malformed coordinates and unsupported parameters', async t => {
    const { post, calls } = await fixture(t);
    for (const [action, body] of [
      ['route', { from, to: { ...to, service: 'other' } }],
      ['route', { from, to: { ...to, crs: 'WGS-84' } }],
      ['route', { from, to: { ...to, lat: 200 } }],
      ['map', { point: from, zoom: 17, points: Array(61).fill([1, 2]) }],
      ['map', { point: from, zoom: 18 }],
      ['search', { ...query, query: '' }],
      ['search', '{malformed'],
      ['search', 'x'.repeat(16385)],
    ]) {
      assert.deepEqual(await post(service + '/' + action, body), { status: 400, error: 'invalid' });
    }
    assert.equal(calls.length, 0);
  });
}

test('authorization, missing keys and path validation happen before any upstream request', async t => {
  assert.throws(() => createRelay({ OPENMAP_TOKEN: 'short' }), /OPENMAP_TOKEN/);
  const { post, calls } = await fixture(t, null, { ...env, AMAP_KEY: '' });
  assert.deepEqual(await post('amap/search', query, 'wrong'), { status: 401, error: 'token' });
  assert.deepEqual(await post('amap/search', query), { status: 503, error: 'missing' });
  assert.deepEqual(await post('other/map', query), { status: 404, error: 'invalid' });
  assert.deepEqual(await post('baidu/search?url=https://example.org', query), { status: 404, error: 'invalid' });
  assert.equal(calls.length, 0);
});

test('provider errors, including map JSON, are classified without returning raw details', async t => {
  let answer;
  const { post } = await fixture(t, () => answer);
  for (const [service, data, code] of [
    ['amap', { status: '0', infocode: '10005' }, 'auth'],
    ['amap', { status: '0', infocode: '10002' }, 'permission'],
    ['amap', { status: '0', infocode: '10003' }, 'quota'],
    ['baidu', { status: 210 }, 'auth'],
    ['baidu', { status: 240 }, 'permission'],
    ['baidu', { status: 302 }, 'quota'],
  ]) {
    answer = Response.json({ ...data, message: 'sensitive detail' });
    const point = { ...start, service, crs: service === 'amap' ? 'GCJ-02' : 'BD-09' };
    const result = await post(service + '/map', { point, zoom: 14 });
    assert.equal(result.error, code);
    assert.deepEqual(Object.keys(result), ['status', 'error']);
  }
  answer = new Response(Buffer.alloc(4 * 1024 * 1024 + 1));
  assert.equal((await post('amap/search', query)).error, 'unavailable');
});

test('client receives a bounded timeout, and there is no fallback or retry', async t => {
  const { post, calls } = await fixture(t, (_, { signal }) => new Promise((_, reject) => {
    signal.addEventListener('abort', () => reject(signal.reason), { once: true });
  }), env, 15);
  assert.deepEqual(await post('baidu/search', query), { status: 504, error: 'timeout' });
  assert.equal(calls.length, 1);
});

test('single shared quota applies to both providers', async t => {
  const { post, calls } = await fixture(t, () => Response.json({ status: '1', pois: [] }));
  for (let i = 0; i < 60; i++) assert.equal((await post('amap/search', query)).status, 200);
  assert.deepEqual(await post('baidu/search', query), { status: 429, error: 'quota' });
  assert.equal(calls.length, 60);
});
