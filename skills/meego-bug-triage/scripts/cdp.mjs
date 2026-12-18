#!/usr/bin/env node
// Minimal CDP driver for a Chrome / Electron page with remote debugging on (QA web Chrome: 9333, local HiWork client: 9222).
// usage: CDP_PORT=9333 [CDP_TARGET=<url substring>] <abs path>/cdp.mjs <cmd> ...   (executable; or: node cdp.mjs ...)
//   pages                      list page targets
//   nav <url> | eval <js>      navigate / evaluate (awaits promises, prints JSON)
//   shot <png>                 screenshot (image pixels = CSS pixels x devicePixelRatio)
//   click <x> <y>              real mouse click at CSS pixels (not screenshot pixels)
//   find <text>                visible elements whose text / placeholder / aria-label / title contains <text>, with CSS centre
//   clicktext <text> [n]       click the only match (or the n-th of `find`); 0 or several matches without n is an error
//   type <text> | type --env V insert text; --env reads it from env var V so passwords stay off the command line
//   wait <js> <seconds>        poll until <js> is truthy, print it; exit 1 on timeout
//   visible                    make a background window report visibilityState=visible (else polling UIs look stuck)
//   api <Action> [GET|POST] [json]  call /api/doubaowork in the page with its login; adds Version and, when
//                              window.__VeUser exists (HiWork client), X-Top headers and workspaceId
//   net <seconds> <logfile>    log requests, statuses, SSE and page errors
// CDP_TARGET picks the page whose URL contains it; without it the first page is used (warns if there are several).
// Any CDP error, page exception or HTTP >= 400 from `api` exits non-zero. Needs Node >= 22; no npm packages.
import fs from 'node:fs';
import { execFileSync } from 'node:child_process';

const die = msg => { console.error(`cdp.mjs: ${msg}`); process.exit(1); };
if (typeof WebSocket === 'undefined') die(`Node >= 22 required (built-in WebSocket); found ${process.version}`);
const [cmd, ...args] = process.argv.slice(2);
const port = process.env.CDP_PORT || '9333';

let targets;
try {
  targets = await (await fetch(`http://127.0.0.1:${port}/json`)).json();
} catch {
  die(`no browser on CDP port ${port}; start Chrome with --remote-debugging-port=${port} (or set CDP_PORT)`);
}
const pages = targets.filter(t => t.type === 'page');
if (cmd === 'pages') {
  pages.forEach(p => console.log(`${p.id}  ${p.url}  ${p.title}`));
  process.exit(0);
}
const want = process.env.CDP_TARGET;
const matches = want ? pages.filter(p => p.url.includes(want)) : pages;
if (!matches.length) die(want ? `no page URL contains "${want}"; see: node cdp.mjs pages` : 'no page target open');
if (want && matches.length > 1) die(`CDP_TARGET "${want}" matches ${matches.length} pages, make it more specific:\n${matches.map(p => `  ${p.url}`).join('\n')}`);
const page = matches[0];
if (!want && pages.length > 1) console.error(`cdp.mjs: ${pages.length} pages open, using ${page.url} (set CDP_TARGET to choose)`);

const ws = new WebSocket(page.webSocketDebuggerUrl);
let id = 0;
const pending = new Map();
const listeners = [];
ws.onmessage = m => {
  const msg = JSON.parse(m.data);
  if (msg.id && pending.has(msg.id)) { pending.get(msg.id)(msg); pending.delete(msg.id); }
  else listeners.forEach(l => l(msg));
};
await new Promise((resolve, reject) => { ws.onopen = resolve; ws.onerror = () => reject(new Error('websocket error')); }).catch(e => die(e.message));
let closing = false;
ws.onclose = () => { if (!closing) die('browser connection closed (page or browser exited)'); };
const send = (method, params = {}) => new Promise((resolve, reject) => {
  const i = ++id;
  pending.set(i, msg => (msg.error ? reject(new Error(`${method}: ${msg.error.message}`)) : resolve(msg.result)));
  ws.send(JSON.stringify({ id: i, method, params }));
});
const sleep = ms => new Promise(r => setTimeout(r, ms));
const mouseClick = async (x, y) => {
  // A real mouse event; some editors (Lexical) only enable 发送 after this, not after DOM focus().
  await send('Input.dispatchMouseEvent', { type: 'mouseMoved', x, y });
  for (const type of ['mousePressed', 'mouseReleased']) await send('Input.dispatchMouseEvent', { type, x, y, button: 'left', clickCount: 1 });
};
// Innermost visible elements containing the text (inputs match on placeholder / aria-label / title / value).
const findText = want => evaluate(`(() => {
  const want = ${JSON.stringify(want)}, out = [];
  const label = el => [el.placeholder, el.getAttribute('aria-label'), el.title, el.tagName === 'INPUT' ? el.value : ''].filter(Boolean).join(' ');
  const shown = el => { const r = el.getBoundingClientRect(); return r.width > 0 && r.height > 0 && getComputedStyle(el).visibility !== 'hidden'; };
  for (const el of document.querySelectorAll('body *')) {
    const own = label(el), t = (el.innerText || '').trim();
    if (!own.includes(want) && !t.includes(want)) continue;
    if (!shown(el)) continue;
    if (!own.includes(want) && [...el.children].some(c => (c.innerText || '').includes(want) && shown(c))) continue;
    const r = el.getBoundingClientRect();
    out.push({ x: Math.round(r.x + r.width / 2), y: Math.round(r.y + r.height / 2), tag: el.tagName.toLowerCase(), text: (own || t).replace(/\\s+/g, ' ').slice(0, 80) });
  }
  return out; })()`);
const evaluate = async expression => {
  const r = await send('Runtime.evaluate', { expression, awaitPromise: true, returnByValue: true });
  if (r.exceptionDetails) throw new Error(`page exception: ${r.exceptionDetails.exception?.description ?? r.exceptionDetails.text}`);
  return r.result.value;
};

try {
  if (cmd === 'nav') {
    await send('Page.enable');
    await send('Page.navigate', { url: args[0] });
    await sleep(4000);
    console.log(await evaluate('location.href'));
  } else if (cmd === 'eval') {
    console.log(JSON.stringify(await evaluate(args[0]), null, 1));
  } else if (cmd === 'shot') {
    const r = await send('Page.captureScreenshot', { format: 'png' });
    fs.writeFileSync(args[0], Buffer.from(r.data, 'base64'));
    console.log('saved', args[0], 'from', page.url);
  } else if (cmd === 'click') {
    const [x, y] = args.map(Number);
    if (!Number.isFinite(x) || !Number.isFinite(y)) throw new Error('usage: click <x> <y>');
    await mouseClick(x, y);
  } else if (cmd === 'find') {
    if (!args[0]) throw new Error('usage: find <text>');
    console.log(JSON.stringify(await findText(args[0]), null, 1));
  } else if (cmd === 'clicktext') {
    if (!args[0]) throw new Error('usage: clicktext <text> [n]');
    const hits = await findText(args[0]);
    const list = () => hits.map((h, i) => `  [${i}] ${h.tag} (${h.x},${h.y}) ${h.text}`).join('\n');
    if (!hits.length) throw new Error(`no visible element contains "${args[0]}"`);
    if (args[1] === undefined && hits.length > 1) throw new Error(`"${args[0]}" matches ${hits.length} elements, pass n:\n${list()}`);
    const hit = hits[Number(args[1] ?? 0)];
    if (!hit) throw new Error(`no match #${args[1]}:\n${list()}`);
    await mouseClick(hit.x, hit.y);
    console.log('clicked', JSON.stringify(hit));
  } else if (cmd === 'type') {
    const text = args[0] === '--env' ? process.env[args[1]] : args[0];
    if (text === undefined) throw new Error(args[0] === '--env' ? `env var ${args[1]} is not set` : 'usage: type <text> | type --env VAR');
    await send('Input.insertText', { text });
  } else if (cmd === 'wait') {
    const secs = Number(args[1]);
    if (!args[0] || !(secs > 0)) throw new Error('usage: wait <js> <seconds>');
    const end = Date.now() + secs * 1000;
    let v;
    // Exceptions count as "not yet" (the element may not exist yet).
    while (!(v = await evaluate(`(async () => { try { return await (${args[0]}); } catch { return false; } })()`))) {
      if (Date.now() > end) throw new Error(`timed out after ${secs}s waiting for: ${args[0]}`);
      await sleep(500);
    }
    console.log(JSON.stringify(v));
  } else if (cmd === 'visible') {
    console.log(await evaluate(`(() => {
      Object.defineProperty(Document.prototype, 'visibilityState', { configurable: true, get: () => 'visible' });
      Object.defineProperty(Document.prototype, 'hidden', { configurable: true, get: () => false });
      document.dispatchEvent(new Event('visibilitychange'));
      return document.visibilityState; })()`));
  } else if (cmd === 'api') {
    const [action, method = 'GET', json = '{}'] = args;
    if (!action) throw new Error("usage: api <Action> [GET|POST] ['<json>']");
    JSON.parse(json);
    let version = process.env.BFF_VERSION;
    if (!version) {
      try { version = execFileSync(new URL('./triage-env', import.meta.url).pathname, ['get', 'common.api_version.bff'], { encoding: 'utf8' }).trim(); }
      catch { throw new Error('set BFF_VERSION (triage-env get common.api_version.bff failed)'); }
    }
    const r = await evaluate(`(async () => {
      const u = window.__VeUser, m = ${JSON.stringify(method.toUpperCase())};
      const params = Object.assign(u ? { workspaceId: 'personal-doubaowork-' + u.ID } : {}, ${json});
      const headers = { 'Content-Type': 'application/json', ...(u ? { 'X-Top-Tenant-Id': u.TenantID, 'X-Top-User-Id': u.ID } : {}) };
      const q = new URLSearchParams({ Action: ${JSON.stringify(action)}, Version: ${JSON.stringify(version)} });
      if (m === 'GET') for (const [k, v] of Object.entries(params)) q.set(k, typeof v === 'string' ? v : JSON.stringify(v));
      const res = await fetch('/api/doubaowork?' + q, { method: m, headers, ...(m === 'GET' ? {} : { body: JSON.stringify(params) }) });
      const text = await res.text();
      let body; try { body = JSON.parse(text); } catch { body = text.slice(0, 4000); }
      return { status: res.status, body };
    })()`);
    console.log(JSON.stringify(r.body, null, 1));
    if (r.status >= 400) throw new Error(`HTTP ${r.status}`);
  } else if (cmd === 'net') {
    // Requests, responses, SSE events, and page errors for N seconds; proves which APIs the page did / did not call.
    // Written line by line so nothing is lost if the process is killed.
    const secs = Number(args[0]);
    if (!(secs > 0) || !args[1]) throw new Error('usage: net <seconds> <logfile>');
    const log = line => fs.appendFileSync(args[1], `${new Date().toISOString().slice(11, 23)} ${line}\n`);
    log(`START ${page.url}`);  // also fails fast on an unwritable log path
    await send('Network.enable');
    await send('Runtime.enable');
    listeners.push(({ method: m, params: p }) => {
      if (m === 'Network.requestWillBeSent') log(`REQ ${p.requestId} ${p.request.method} ${p.request.url}`);
      else if (m === 'Network.responseReceived') log(`RES ${p.requestId} ${p.response.status} ${p.response.url}`);
      else if (m === 'Network.loadingFailed') log(`FAIL ${p.requestId} ${p.errorText}`);
      else if (m === 'Network.eventSourceMessageReceived') log(`SSE ${p.requestId} ${p.eventName} ${String(p.data).slice(0, 160)}`);
      else if (m === 'Runtime.exceptionThrown') log(`ERR ${p.exceptionDetails.exception?.description ?? p.exceptionDetails.text}`);
      else if (m === 'Runtime.consoleAPICalled' && p.type === 'error') log(`ERR console ${p.args.map(a => a.value ?? a.description).join(' ').slice(0, 300)}`);
    });
    await sleep(secs * 1000);
  } else {
    throw new Error('usage: cdp.mjs pages|nav|eval|shot|click|find|clicktext|type|wait|visible|api|net ... (see the header of cdp.mjs)');
  }
} catch (e) {
  die(e.message);
}
closing = true;
ws.close();
