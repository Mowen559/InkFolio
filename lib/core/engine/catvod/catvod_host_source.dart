/// 纯白盒桌面端 CatVod / 猫源 Node Worker 宿主脚本（零内置任何商业规则或域名）
///
/// 对齐 `catServerFactory` 与 `catDartServerPort` 标准协议，为每个导入的猫源在独立
/// `worker_threads` 中启动隔离 HTTP 服务，避免全局对象互相污染。
class CatVodHostSource {
  CatVodHostSource._();

  static const String source = r'''// -*- coding: utf-8 -*-
'use strict';
const http = require('http');
const { Worker } = require('worker_threads');

const [controlPort, token, tmpDir, watch, messagePort] = process.argv.slice(2);
if (tmpDir) process.env.TMPDIR = tmpDir;
if (watch === 'stdin') {
  process.stdin.on('end', () => process.exit(0)).on('error', () => process.exit(0)).resume();
}
process.on('uncaughtException', (e) => console.error('[CatVodHost] uncaught:', (e && e.stack) || e));
process.on('unhandledRejection', (e) => console.error('[CatVodHost] rejection:', (e && e.stack) || e));

const workerCode = `
const { parentPort, workerData } = require('worker_threads');
const http = require('http');
const path = require('path');
const fs = require('fs');
fs.mkdirSync(process.env.NODE_PATH, { recursive: true });
if (typeof globalThis.WebAssembly === 'undefined' && workerData.polywasmPath && fs.existsSync(workerData.polywasmPath)) {
  try {
    const pw = require(workerData.polywasmPath);
    if (pw && pw.WebAssembly) globalThis.WebAssembly = pw.WebAssembly;
  } catch (e) {
    console.error('[CatVodHost] polywasm unavailable:', (e && e.message) || e);
  }
}
globalThis.catServerFactory = (handle) => {
  const server = http.createServer((req, res) => handle(req, res));
  server.on('listening', () => parentPort.postMessage({ port: server.address().port }));
  return server;
};
const bridge = http.createServer((req, res) => {
  if (req.method !== 'POST' || req.url !== '/msg' || req.headers.origin) {
    res.writeHead(403);
    res.end();
    return;
  }
  let text = '';
  req.setEncoding('utf8');
  req.on('data', (chunk) => {
    text += chunk;
    if (text.length > 1048576) req.destroy();
  });
  req.on('end', () => {
    res.setHeader('content-type', 'application/json');
    let event;
    try {
      event = JSON.parse(text);
    } catch {
      res.writeHead(400);
      res.end('null');
      return;
    }
    if (!event || !['toast', 'openInternalWebview'].includes(event.action) || !workerData.messagePort) {
      res.end('null');
      return;
    }
    const out = http.request(
      {
        host: '127.0.0.1',
        port: workerData.messagePort,
        path: '/msg',
        method: 'POST',
        headers: { 'content-type': 'application/json', 'x-token': workerData.token },
      },
      (reply) => {
        reply.resume();
        res.end('null');
      }
    );
    out.on('error', () => res.end('null'));
    out.setTimeout(3500, () => out.destroy());
    out.end(JSON.stringify({ ...event, id: workerData.id }));
  });
});
globalThis.catDartServerPort = () => (bridge.address() && bridge.address().port) || 0;
bridge.listen(0, '127.0.0.1', async () => {
  try {
    const configFile = path.join(workerData.dir, 'index.config.js');
    const loaded = fs.existsSync(configFile) ? require(configFile) : {};
    const entryFile = path.join(workerData.dir, 'index.js');
    let source;
    try {
      source = require(entryFile);
    } catch (reqErr) {
      const { pathToFileURL } = require('url');
      source = await import(pathToFileURL(entryFile).href);
    }
    const startFn = source.start || (source.default && source.default.start);
    if (typeof startFn !== 'function') {
      throw new Error('index.js 未导出 start()，不是标准 CatVod 猫源');
    }
    Promise.resolve(startFn(loaded.default || loaded)).catch((e) => {
      parentPort.postMessage({ error: String((e && e.message) || e) });
    });
  } catch (e) {
    parentPort.postMessage({ error: String((e && e.message) || e) });
  }
});
`;

const sources = new Map();

function load(id, dir) {
  const running = sources.get(id);
  if (running) return running.ready;
  const polywasmPath = process.env.DEEPCLOUD_POLYWASM_PATH || require('path').join(__dirname, 'polywasm.js');
  const worker = new Worker(workerCode, {
    eval: true,
    workerData: { dir, id, messagePort: Number(messagePort || 0), token, polywasmPath },
    env: Object.assign({}, process.env, { NODE_PATH: require('path').join(dir, 'data') }),
  });
  const ready = new Promise((resolve, reject) => {
    const timer = setTimeout(() => reject(new Error('猫源启动超时')), 30000);
    worker.on('message', (m) => {
      if (!m || (!m.port && !m.error)) return;
      clearTimeout(timer);
      m.port ? resolve(m.port) : reject(new Error(m.error));
    });
    worker.once('error', (e) => {
      clearTimeout(timer);
      reject(e);
    });
    worker.once('exit', (code) => {
      clearTimeout(timer);
      if (sources.get(id) && sources.get(id).worker === worker) sources.delete(id);
      reject(new Error('猫源进程已退出 (' + code + ')'));
    });
  });
  ready.catch(() => {
    if (sources.get(id) && sources.get(id).worker === worker) sources.delete(id);
    worker.terminate();
  });
  sources.set(id, { worker, ready });
  return ready;
}

http
  .createServer((req, res) => {
    const send = (code, body) => {
      res.writeHead(code, { 'content-type': 'application/json; charset=utf-8' });
      res.end(JSON.stringify(body));
    };
    if (req.headers['x-token'] !== token) return send(403, { error: 'forbidden' });
    if (req.url === '/ping') return send(200, { ok: true, node: process.version });
    let text = '';
    req.setEncoding('utf8');
    req.on('data', (chunk) => {
      text += chunk;
    });
    req.on('end', async () => {
      try {
        const body = text ? JSON.parse(text) : {};
        if (req.url === '/load') {
          return send(200, { port: await load(String(body.id || 'cat'), String(body.dir || '')) });
        }
        if (req.url === '/unload') {
          const running = sources.get(String(body.id || ''));
          sources.delete(String(body.id || ''));
          if (running) await running.worker.terminate();
          return send(200, { ok: true });
        }
        send(404, { error: 'not found' });
      } catch (e) {
        send(500, { error: String((e && e.message) || e) });
      }
    });
  })
  .listen(Number(controlPort), '127.0.0.1', () => {
    console.log('CATVOD_HOST_READY:' + controlPort);
  });
''';
}
