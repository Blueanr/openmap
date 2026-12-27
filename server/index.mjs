import { timingSafeEqual } from 'node:crypto';
import { createServer } from 'node:http';
import { pathToFileURL } from 'node:url';
import { requestProvider, ServiceError } from './providers.mjs';

const httpStatus = {
  token: 401, invalid: 400, missing: 503, auth: 502, permission: 403,
  timeout: 504, quota: 429, network: 502, unavailable: 502,
};
const bodyLimit = 16 * 1024;

function send(res, status, data) {
  if (res.destroyed) return;
  res.writeHead(status, {
    'Content-Type': 'application/json; charset=utf-8',
    'Cache-Control': 'private, no-store',
    'X-Content-Type-Options': 'nosniff',
    ...(status === 200 ? {} : { Connection: 'close' }),
  });
  res.end(JSON.stringify(data));
}

async function parseBody(req) {
  if (Number(req.headers['content-length']) > bodyLimit ||
      !/^application\/json(?:\s*;|$)/i.test(req.headers['content-type'] ?? '')) {
    throw new ServiceError('invalid');
  }
  const chunks = [];
  let bytes = 0;
  for await (const chunk of req.iterator({ destroyOnReturn: false })) {
    bytes += chunk.length;
    if (bytes > bodyLimit) throw new ServiceError('invalid');
    chunks.push(chunk);
  }
  try {
    return JSON.parse(new TextDecoder('utf-8', { fatal: true }).decode(Buffer.concat(chunks)));
  } catch {
    throw new ServiceError('invalid');
  }
}

// This service is for a single operator. A process-wide budget bounds usage
// regardless of origin IP, proxy headers or which provider was requested.
export function createRelay(env, { upstream = fetch, timeout = 6500 } = {}) {
  const token = env.OPENMAP_TOKEN;
  if (!/^[A-Za-z0-9_-]{32,128}$/.test(token ?? '')) {
    throw new Error('OPENMAP_TOKEN 需为 32–128 位随机字母、数字、下划线或短横线');
  }
  const auth = Buffer.from('Bearer ' + token);
  const keys = { amap: env.AMAP_KEY?.trim(), baidu: env.BAIDU_AK?.trim() };
  let remaining = 60;
  let reset = performance.now() + 60_000;
  let running = 0;
  const server = createServer({
    headersTimeout: 8000, requestTimeout: 8000, connectionsCheckingInterval: 1000,
    keepAliveTimeout: 5000, maxHeaderSize: 8192,
  }, async (req, res) => {
    const match = /^\/v1\/(amap|baidu)\/(search|route|map)$/.exec(req.url);
    if (req.method !== 'POST' || !match) return send(res, 404, { error: 'invalid' });
    const supplied = Buffer.from(req.headers.authorization ?? '');
    if (auth.length !== supplied.length || !timingSafeEqual(auth, supplied)) {
      return send(res, 401, { error: 'token' });
    }
    if (performance.now() >= reset) {
      reset = performance.now() + 60_000;
      remaining = 60;
    }
    if (remaining <= 0 || running >= 4) return send(res, 429, { error: 'quota' });
    remaining--;
    running++;
    const controller = new AbortController();
    res.once('close', () => controller.abort());
    try {
      const body = await parseBody(req);
      const [, service, action] = match;
      const signal = AbortSignal.any([controller.signal, AbortSignal.timeout(timeout)]);
      const data = await requestProvider(service, action, body, keys[service], signal, upstream);
      send(res, 200, data);
    } catch (error) {
      const code = error instanceof ServiceError && Object.hasOwn(httpStatus, error.message)
        ? error.message : 'unavailable';
      send(res, httpStatus[code], { error: code });
    } finally {
      running--;
    }
  });
  server.maxConnections = 32;
  return server;
}

if (process.argv[1] && import.meta.url === pathToFileURL(process.argv[1]).href) {
  const host = process.env.OPENMAP_HOST || '127.0.0.1';
  const port = Number(process.env.PORT || 8787);
  if (!['127.0.0.1', '0.0.0.0', '::1'].includes(host) || !Number.isInteger(port) || port < 1 || port > 65535) {
    throw new Error('请检查 OPENMAP_HOST 和 PORT');
  }
  createRelay(process.env).listen(port, host, () => {
    console.log('择途个人服务已启动，监听端口 %d。手机端请通过 HTTPS 接入。', port);
  });
}
