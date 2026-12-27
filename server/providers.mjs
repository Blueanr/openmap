// Only these six provider endpoints are reachable. The client never supplies
// a URL, provider key or arbitrary query parameters.
const providers = {
  amap: {
    crs: 'GCJ-02',
    host: 'https://restapi.amap.com',
    search: '/v3/place/text', route: '/v5/direction/driving', map: '/v3/staticmap',
  },
  baidu: {
    crs: 'BD-09',
    host: 'https://api.map.baidu.com',
    search: '/place/v2/search', route: '/directionlite/v1/driving', map: '/staticimage/v2',
  },
};

export class ServiceError extends Error {}

function requireValid(ok) {
  if (!ok) throw new ServiceError('invalid');
}

function validPair(pair) {
  return Array.isArray(pair) && pair.length === 2 && pair.every(Number.isFinite)
    && Math.abs(pair[0]) <= 180 && Math.abs(pair[1]) <= 90;
}

function format(pair) {
  return pair.map(n => n.toFixed(6)).join(',');
}

function point(service, value) {
  const pair = [value?.lng, value?.lat];
  requireValid(value?.service === service && value.crs === providers[service].crs && validPair(pair));
  return pair;
}

function text(value, limit) {
  requireValid(typeof value === 'string' && value.trim() && value.length <= limit
    && !/[\u0000-\u001f|]/u.test(value));
  return value.trim();
}

// Baidu's bbox accepts lon,lat pairs in the same BD-09 system. Add a margin
// to keep both markers visible, even on a horizontal or vertical route.
function bounds(points) {
  const ranges = [180, 90].map((limit, axis) => {
    const values = points.map(p => p[axis]);
    const min = Math.min(...values);
    const max = Math.max(...values);
    const pad = Math.max((max - min) * 0.13, 0.001);
    return [Math.max(min - pad, -limit), Math.min(max + pad, limit)];
  });
  return [0, 1].map(i => format([ranges[0][i], ranges[1][i]])).join(';');
}

function mapParams(service, body) {
  const center = format(point(service, body.point));
  const { points, zoom } = body;
  requireValid(Number.isInteger(zoom) && zoom >= 4 && zoom <= 17);
  const amap = service === 'amap';
  const size = amap ? { size: '660*380' } : { width: 660, height: 380, coordtype: 'bd09ll' };
  if (points === undefined) {
    return amap
      ? { ...size, location: center, zoom, markers: 'mid,0x1366E9,A:' + center }
      : { ...size, center, zoom, markers: center };
  }
  requireValid(Array.isArray(points) && points.length >= 2 && points.length <= 60 && points.every(validPair));
  const path = points.map(format).join(';');
  const start = format(points[0]);
  const end = format(points.at(-1));
  // With overlays AMap fits the viewport when location and zoom are omitted.
  return amap
    ? { ...size, paths: '6,0x1366E9,1,,:' + path, markers: 'mid,0x168653,A:' + start + '|mid,0xE45238,B:' + end }
    : { ...size, paths: path, pathStyles: '0x1366E9,6,1', markers: start + '|' + end, bbox: bounds(points) };
}

function parameters(service, action, body) {
  const amap = service === 'amap';
  if (action === 'search') {
    const city = text(body.city, 50);
    const query = text(body.query, 80);
    return amap
      ? { keywords: query, city, citylimit: true, offset: 15, output: 'json' }
      : { query, region: city, city_limit: true, page_size: 15, output: 'json' };
  }
  if (action === 'route') {
    const from = point(service, body.from);
    const to = point(service, body.to);
    requireValid(format(from) !== format(to));
    // Only DirectionLite's request uses lat,lng. Both APIs return paths in
    // lng,lat order. No coordinate conversion is performed.
    return amap
      ? { origin: format(from), destination: format(to), show_fields: 'cost,polyline', strategy: 32 }
      : { origin: format(from.reverse()), destination: format(to.reverse()), coord_type: 'bd09ll', ret_coordtype: 'bd09ll' };
  }
  return mapParams(service, body);
}

function statusError(service, data, action) {
  if (service === 'amap') {
    if (String(data?.status) === '1') return null;
    const code = Number(data?.infocode);
    if ([10001,10005,10006,10007,10008,10009,10013].includes(code)) return 'auth';
    if ([10002,10011,10012,10026,10041,20011,40002].includes(code)) return 'permission';
    if ([10003,10004,10010,10014,10015,10019,10020,10021,10029,10044,10045,40000,40003].includes(code)) return 'quota';
    if ([20000,20001,20002,20012].includes(code)) return 'invalid';
    if (action === 'route' && [20800,20801,20802,20803].includes(code)) return 'empty';
  } else {
    if (String(data?.status) === '0') return null;
    const code = Number(data?.status);
    if ([101,102,200,201,202,203,210,211,220,230,250,251,252,311].includes(code)) return 'auth';
    if ([240,260,261,502,503].includes(code)) return 'permission';
    if ([4,301,302,401,402].includes(code)) return 'quota';
    if (code === 2) return 'invalid';
    if (code === 7 && action !== 'map') return 'empty';
  }
  return 'unavailable';
}

function number(value) {
  return typeof value === 'number' || (typeof value === 'string' && value.trim()) ? Number(value) : NaN;
}

function string(value) {
  return typeof value === 'string' ? value.trim() : '';
}

function places(rows, amap) {
  if (!Array.isArray(rows)) throw new ServiceError('unavailable');
  return rows.slice(0, 15).flatMap(row => {
    const name = string(row?.name);
    const pair = amap ? string(row?.location).split(',').map(number)
      : [number(row?.location?.lng), number(row?.location?.lat)];
    if (!name || !validPair(pair)) return [];
    const address = string(row.address) || string(amap ? row.adname : row.area);
    return [{ name, address, lng: pair[0], lat: pair[1] }];
  });
}

// Keep existing vertices, including both endpoints. Split at the largest
// perpendicular deviation first so bends survive the static map URL budget.
function reducePath(points) {
  if (points.length <= 60) return points;
  const keep = [0, points.length - 1];
  while (keep.length < 60) {
    let best = 0, index, insert;
    for (let i = 1; i < keep.length; i++) {
      const [x, y] = points[keep[i - 1]];
      const dx = points[keep[i]][0] - x;
      const dy = points[keep[i]][1] - y;
      const length2 = dx * dx + dy * dy;
      for (let j = keep[i - 1] + 1; j < keep[i]; j++) {
        const u = points[j][0] - x, v = points[j][1] - y;
        const t = length2 ? Math.max(0, Math.min(1, (u * dx + v * dy) / length2)) : 0;
        const delta = (u - t * dx) ** 2 + (v - t * dy) ** 2;
        if (delta > best) {
          best = delta;
          index = j;
          insert = i;
        }
      }
    }
    if (!best) break;
    keep.splice(insert, 0, index);
  }
  return keep.map(i => points[i]);
}

function geometry(steps, amap) {
  const points = [];
  for (const step of steps) {
    const encoded = string(amap ? step?.polyline : step?.path);
    if (!encoded) return [];
    for (const raw of encoded.split(';')) {
      if (!raw.trim()) continue;
      const pair = raw.split(',').map(number);
      if (!validPair(pair)) return []; // Never bridge a malformed segment.
      const previous = points.at(-1);
      if (previous?.[0] !== pair[0] || previous?.[1] !== pair[1]) points.push(pair);
      if (points.length > 100_000) throw new ServiceError('unavailable');
    }
  }
  return reducePath(points);
}

function routes(rows, amap) {
  if (!Array.isArray(rows)) throw new ServiceError('unavailable');
  return rows.slice(0, 3).map(row => {
    const meters = Math.round(number(row?.distance));
    const seconds = Math.round(number(amap ? row?.cost?.duration : row?.duration));
    const tolls = number(amap ? row?.cost?.tolls : row?.toll);
    if (![meters, seconds].every(n => Number.isSafeInteger(n) && n >= 0)
        || !Array.isArray(row?.steps)) throw new ServiceError('unavailable');
    const steps = row.steps.map(step => string(step?.instruction)
      .replace(/<\/?(?:b|strong|font|span)\b[^>]{0,200}>/gi, '').trim()).filter(Boolean);
    const points = geometry(row.steps, amap);
    return { meters, seconds, steps, points, ...(Number.isFinite(tolls) && tolls >= 0 ? { tolls } : {}) };
  });
}

async function read(response, max) {
  if (!response.body) throw new ServiceError('unavailable');
  const chunks = [];
  let size = 0;
  for await (const chunk of response.body) {
    size += chunk.byteLength;
    if (size > max) throw new ServiceError('unavailable');
    chunks.push(chunk);
  }
  return Buffer.concat(chunks);
}

export async function requestProvider(service, action, body, key, signal, upstream) {
  requireValid(Object.hasOwn(providers, service) && ['search','route','map'].includes(action));
  requireValid(body && typeof body === 'object' && !Array.isArray(body));
  if (!key) throw new ServiceError('missing');
  const provider = providers[service];
  const amap = service === 'amap';
  const url = new URL(provider[action], provider.host);
  url.search = new URLSearchParams({ ...parameters(service, action, body), [amap ? 'key' : 'ak']: key });
  const tag = { service, crs: provider.crs };
  let response, bytes;
  try {
    response = await upstream(url, { signal, redirect: 'error', cache: 'no-store' });
    bytes = await read(response, action === 'map' ? 2 * 1024 * 1024 : 4 * 1024 * 1024);
  } catch (error) {
    if (error instanceof ServiceError) throw error;
    throw new ServiceError(signal.aborted ? 'timeout' : 'network');
  }
  if (response.status === 429) throw new ServiceError('quota');
  if (response.status === 401) throw new ServiceError('auth');
  if (response.status === 403) throw new ServiceError('permission');
  if ([408,504].includes(response.status)) throw new ServiceError('timeout');
  if (!response.ok) throw new ServiceError('unavailable');
  if (action === 'map' && (bytes.subarray(0, 8).toString('hex') === '89504e470d0a1a0a'
      || bytes.subarray(0, 3).toString('hex') === 'ffd8ff')) {
    return { ...tag, image: bytes.toString('base64') };
  }
  // Static map failures may be a JSON error despite HTTP 200.
  let data;
  try { data = JSON.parse(bytes.toString('utf8')); }
  catch { throw new ServiceError('unavailable'); }
  const error = statusError(service, data, action);
  if (error === 'empty') return { ...tag, [action === 'search' ? 'places' : 'routes']: [] };
  if (error) throw new ServiceError(error);
  if (action === 'search') return { ...tag, places: places(amap ? data.pois : data.results, amap) };
  if (action === 'route') return { ...tag, routes: routes(amap ? data.route?.paths : data.result?.routes, amap) };
  throw new ServiceError('unavailable');
}
