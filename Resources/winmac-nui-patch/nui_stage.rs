//! Centralised, strictly lazy shared `WKWebView` NUI stage (in-process NUI).
//!
//! Hosts multiple isolated HTML/JS resource pages as sandboxed iframes inside
//! ONE transparent click-through `WKWebView` pinned to the game `NSWindow`,
//! served purely from in-memory `fdsnui://` origins (no disk URLs, no child
//! browser processes, 0 RAM / 0 ms GPU when unused).
//!
//! Designed to serve FasterMP RP servers, future HTML mods, and `VI:MP`.

use std::collections::BTreeMap;
use std::sync::{Mutex, OnceLock};

/// Maximum simultaneous iframes mounted on the shared stage.
pub const MAX_FRAMES: usize = 64;
/// Maximum asset files in one mounted page bundle.
pub const MAX_FILES_PER_PAGE: usize = 512;
/// Maximum total decoded bytes in one mounted page bundle (8 MiB).
pub const MAX_BUNDLE_BYTES: usize = 8 * 1024 * 1024;
/// Built-in jQuery-compatible shim path rewritten from FiveM's `nui://game/ui/jquery.js`.
pub const JQUERY_PATH: &str = ".sixm/jquery.js";
/// Default top-quarter rect used for the reserved F8 console pane when no rect is given.
pub const CONSOLE_DEFAULT_RECT: [f64; 4] = [0.0, 0.0, 1.0, 0.25];
/// Reserved system console pane name.
pub const CONSOLE_PANE: &str = "sixm-system-console";

const STAGE_HTML: &str = concat!(
    "<!doctype html>\n",
    "<html><head><meta charset=\"utf-8\"><title>FDS NUI Stage</title>\n",
    "<style>\n",
    "html,body{margin:0;padding:0;width:100%;height:100%;overflow:hidden;background:transparent}\n",
    "iframe{position:absolute;left:0;top:0;width:100%;height:100%;border:0;margin:0;padding:0;\n",
    "  background:transparent;color-scheme:normal;pointer-events:none}\n",
    "</style></head>\n",
    "<body><script src=\"stage.js\"></script></body></html>\n",
);

const STAGE_JS_TEMPLATE: &str = r#"// Shared FDS NUI stage: hosts each resource page in a sandboxed iframe
// on its own fdsnui:// origin. Only the native host drives window.__fdsStage.
(() => {
'use strict';
const STAGE_GEN = __STAGE_GEN__;
const frames = new Map();
const ROUTE = /^[A-Za-z0-9_.:-]{1,96}$/;
const MAX_PORTS = 8;
const MAX_CALLS = 256;
let order = 0, focusName = '', keyboard = false, active = false, focusedKey = '', zoom = 1;

const host = (m) => {
  try {
    window.webkit.messageHandlers.fdsMod.postMessage(JSON.stringify(m));
  } catch { /* host gone */ }
};

function frameOf(source) {
  for (const f of frames.values()) {
    if (source && f.el.contentWindow === source) return f;
  }
  return null;
}

window.addEventListener('message', (e) => {
  const f = frameOf(e.source);
  if (!f || e.origin !== f.origin || e.data?.sixm !== 'hello') return;
  const channel = new MessageChannel();
  const port = channel.port1;
  f.port = port;
  port.onmessage = ({ data }) => fromPage(f, port, data);
  f.ports.push(port);
  while (f.ports.length > MAX_PORTS) {
    const old = f.ports.shift();
    old.onmessage = null;
    old.close();
  }
  f.el.contentWindow.postMessage({ sixm: 'port' }, f.origin, [channel.port2]);
  for (const m of f.outbox.splice(0)) port.postMessage(m);
  if (f.held) port.postMessage({ t: 'held', on: true });
});

function fromPage(f, port, m) {
  if (frames.get(f.name) !== f || !m || typeof m !== 'object') return;
  if (m.t === 'loaded') {
    if (!f.ready) {
      f.ready = true;
      host({ op: 'ready', name: f.name, gen: f.gen });
    }
    if (f.name === focusName && focusedKey) {
      focusedKey = '';
      layout();
    }
  } else if (m.t === 'drawn') {
    if (f.name === focusName) {
      host({ op: 'drawn', name: f.name, gen: f.gen, drawn: m.v !== false });
    }
  } else if (m.t === 'call') {
    if (Number.isSafeInteger(m.id) && m.id > 0 && typeof m.route === 'string'
      && ROUTE.test(m.route) && m.route !== '.' && m.route !== '..') {
      const id = ++f.calls;
      f.pending.set(id, { port, id: m.id });
      if (f.pending.size > MAX_CALLS) {
        f.pending.delete(f.pending.keys().next().value);
      }
      host({ op: 'call', name: f.name, gen: f.gen, id, route: m.route, data: m.data ?? null });
    }
  }
}

function toPage(f, m) {
  if (f.port) f.port.postMessage(m);
  else f.outbox.push(m);
}

const pct = (x) => (x * 100).toFixed(4) + '%';

function style(f) {
  const s = f.el.style;
  const focused = f.name === focusName;
  s.visibility = f.visible ? 'visible' : 'hidden';
  if (f.rect) {
    s.left = pct(f.rect[0]);
    s.top = pct(f.rect[1]);
    s.width = pct(f.rect[2]);
    s.height = pct(f.rect[3]);
  } else {
    s.left = '0';
    s.top = '0';
    s.width = '100%';
    s.height = '100%';
  }
  s.zoom = f.menu && zoom !== 1 ? String(zoom) : '';
  s.pointerEvents = focused ? 'auto' : 'none';
  f.el.inert = !focused;
  f.el.tabIndex = focused ? 0 : -1;
  s.zIndex = String((f.pinned ? 2000000 : 0) + (focused ? 1000000 : 0) + f.order);
  if (!!f.held !== focused) {
    f.held = focused;
    toPage(f, { t: 'held', on: focused });
  }
}

function layout() {
  for (const f of frames.values()) style(f);
  const f = frames.get(focusName);
  const wants = f && keyboard && f.visible ? f.name + '#' + f.gen : '';
  const key = active ? wants : '';
  if (key && key !== focusedKey) {
    if (document.activeElement !== f.el) f.el.focus({ preventScroll: true });
    try { f.el.contentWindow.focus(); } catch { /* best effort */ }
    toPage(f, { t: 'focus' });
  } else if (!wants && document.activeElement && document.activeElement !== document.body) {
    document.activeElement.blur();
  }
  focusedKey = key;
}

const stage = {
  mount(name, gen, url, origin, visible, rect, pinned, menu) {
    stage.remove(name);
    const el = document.createElement('iframe');
    const f = {
      name, gen, origin, el, port: null, ports: [], outbox: [],
      ready: false, calls: 0, pending: new Map(),
      visible: !!visible, rect: rect || null, pinned: !!pinned, menu: !!menu,
      order: ++order, held: false,
    };
    el.name = name;
    el.title = name;
    el.setAttribute('sandbox', 'allow-scripts allow-same-origin allow-forms');
    el.setAttribute('allow', 'autoplay');
    el.referrerPolicy = 'no-referrer';
    frames.set(name, f);
    style(f);
    el.src = url;
    document.body.append(el);
    layout();
  },
  remove(name) {
    const f = frames.get(name);
    if (!f) return;
    frames.delete(name);
    for (const p of f.ports) { p.onmessage = null; p.close(); }
    f.el.remove();
    if (focusName === name) focusedKey = '';
    layout();
  },
  msg(name, data) {
    const f = frames.get(name);
    if (f) toPage(f, { t: 'msg', data });
  },
  reply(name, gen, id, data) {
    const f = frames.get(name);
    const call = f && f.gen === gen ? f.pending.get(id) : undefined;
    if (!call) return;
    f.pending.delete(id);
    if (f.ports.includes(call.port)) {
      call.port.postMessage({ t: 'reply', id: call.id, data });
    }
  },
  show(name, visible) {
    const f = frames.get(name);
    if (f) { f.visible = !!visible; layout(); }
  },
  place(name, rect, pinned) {
    const f = frames.get(name);
    if (f) { f.rect = rect || null; f.pinned = !!pinned; layout(); }
  },
  zoom(z) {
    if (Number.isFinite(z) && z > 0) { zoom = z; layout(); }
  },
  focus(name, keys, isActive) {
    focusName = name || '';
    keyboard = !!keys;
    active = !!isActive;
    layout();
  },
  state(points) {
    const hit = ([x, y]) => {
      const el = document.elementFromPoint(x * innerWidth, y * innerHeight);
      return el instanceof HTMLIFrameElement ? el.name : '';
    };
    return {
      frames: [...frames.values()].map((f) => ({
        name: f.name, gen: f.gen, ready: f.ready,
        visible: f.visible, rect: f.rect, pinned: f.pinned,
        focused: f.name === focusName,
        zoom: Number(f.el.style.zoom || 1),
        z: Number(f.el.style.zIndex),
        pointer: f.el.style.pointerEvents,
        inert: f.el.inert,
        keys: document.activeElement === f.el,
      })),
      hits: Array.isArray(points) ? points.map(hit) : [],
    };
  },
  reportState(points) {
    host({ op: 'stage_state', state: stage.state(points) });
  },
};

const frozen = Object.freeze(stage);
Object.defineProperty(window, '__fdsStage', { value: frozen });
Object.defineProperty(window, '__sixmStage', { value: frozen });
host({ op: 'stage_ready', gen: STAGE_GEN });
})();
"#;

const BRIDGE_JS_TEMPLATE: &str = r#"// Trusted NUI iframe bootstrap injected at DocumentStart by FDS WKWebView stage.
(() => {
'use strict';
const stageOrigin = __STAGE_ORIGIN__;
if (window.top === window || window.parent !== window.top || location.origin === stageOrigin
  || !/^fdsnui:\/\/r[0-9]+-[0-9]+\.local$/.test(location.origin)) return;
const name = String(window.name);
const origin = location.origin;
if (!/^[A-Za-z0-9_-]{1,64}$/.test(name)) return;

// Keep iframe root transparent and color-scheme normal so dark-mode CSS
// never paints an opaque backdrop over the game.
let watched = [null, null];
const scheme = new MutationObserver(() => clearScheme());
function clearScheme() {
  const root = document.documentElement;
  if (root) {
    if (root.style.getPropertyValue('color-scheme') !== 'normal'
      || root.style.getPropertyPriority('color-scheme') !== 'important') {
      root.style.setProperty('color-scheme', 'normal', 'important');
    }
    if (root.style.getPropertyValue('background') !== 'transparent'
      || root.style.getPropertyPriority('background') !== 'important') {
      root.style.setProperty('background', 'transparent', 'important');
    }
  }
  for (const m of document.querySelectorAll('meta[name="color-scheme" i]')) {
    if (m.getAttribute('content') !== 'normal') m.setAttribute('content', 'normal');
  }
  const head = document.head;
  if (head && !head.querySelector('style[data-fds-scheme]')) {
    const st = document.createElement('style');
    st.setAttribute('data-fds-scheme', '');
    st.textContent = ':root,html{color-scheme:normal!important;background:transparent!important}';
    head.prepend(st);
  }
  if (watched[0] !== root || watched[1] !== head) {
    watched = [root, head];
    scheme.disconnect();
    scheme.observe(document, { childList: true });
    if (root) scheme.observe(root, { childList: true, attributes: true, attributeFilter: ['style'] });
    if (head) scheme.observe(head, { childList: true, subtree: true, attributes: true, attributeFilter: ['content', 'name'] });
  }
}
clearScheme();
document.addEventListener('DOMContentLoaded', clearScheme, { once: true });

// Refocus helper for pages that call el.focus() before the stage removes inert.
const rawFocus = HTMLElement.prototype.focus;
let wanted = null, tries = 0, queued = false;
function refocus() {
  const el = wanted, act = document.activeElement;
  if (!el || !el.isConnected || (act && act !== document.body && act !== el)) {
    wanted = null; tries = 0; return;
  }
  if (act !== el) rawFocus.call(el, { preventScroll: true });
  if (document.activeElement === el && document.hasFocus()) {
    wanted = null; tries = 0; return;
  }
  if (tries > 0 && !queued) {
    tries--; queued = true;
    requestAnimationFrame(() => { queued = false; refocus(); });
  }
}
function refocusSoon() { if (wanted) { tries = 30; refocus(); } }
let leaving = null, restore = null;
function back() {
  const r = restore, act = document.activeElement; restore = null;
  const el = r && performance.now() - r.at < 100 ? r.el : null;
  if (el && el.isConnected && !wanted && (!act || act === document.body)) {
    rawFocus.call(el, { preventScroll: true });
  }
}
HTMLElement.prototype.focus = function (...a) {
  const r = rawFocus.apply(this, a);
  wanted = document.hasFocus() && document.activeElement === this ? null : this;
  return r;
};
document.addEventListener('focusout', (e) => {
  leaving = e.relatedTarget ? null : { el: e.target, at: performance.now() };
}, true);
window.addEventListener('blur', () => {
  const now = performance.now();
  restore = leaving && now - leaving.at < 50 ? { el: leaving.el, at: now } : null;
  leaving = null;
});
window.addEventListener('focus', () => { back(); refocusSoon(); });

const rawFetch = window.fetch.bind(window);
const pending = new Map();
let next = 1;
Object.defineProperty(window, 'GetParentResourceName', { value: () => name });

function settle(id, data) {
  const p = pending.get(id);
  if (!p) return;
  pending.delete(id);
  clearTimeout(p.timer);
  p.resolve(new Response(JSON.stringify(data), {
    status: 200,
    headers: { 'Content-Type': 'application/json' },
  }));
}

let port = null, loaded = false;
const outbox = [], early = [];
const deliver = (data) => window.dispatchEvent(new MessageEvent('message', { data }));
const toStage = (m) => { if (port) port.postMessage(m); else outbox.push(m); };
const toHost = (m) => toStage({ t: 'call', id: m.id, route: m.route, data: m.data });

let drawTimer = 0, drewLast = null;
const SOLID = /^(IMG|CANVAS|VIDEO|svg|SVG|IFRAME|INPUT|TEXTAREA|SELECT|BUTTON|OBJECT|EMBED)$/;
function painted(c) {
  if (!c || c === 'transparent') return false;
  const m = /\(([^)]*)\)/.exec(c);
  if (!m) return true;
  const p = m[1].split(/[\s,/]+/).filter(Boolean);
  return p.length < 4 || parseFloat(p[3]) > 0;
}
function drawsAnything() {
  const body = document.body;
  if (!body) return false;
  const all = body.getElementsByTagName('*');
  if (all.length > 5000) return true;
  const w = innerWidth, h = innerHeight;
  for (const el of [body, ...all]) {
    const r = el.getBoundingClientRect();
    if (r.width < 1 || r.height < 1 || r.right <= 0 || r.bottom <= 0 || r.left >= w || r.top >= h) continue;
    if (el.checkVisibility && !el.checkVisibility({ opacityProperty: true, visibilityProperty: true })) continue;
    const cs = getComputedStyle(el);
    if (cs.visibility !== 'visible' || cs.opacity === '0') continue;
    if (SOLID.test(el.tagName)) return true;
    if (painted(cs.backgroundColor) || cs.backgroundImage !== 'none' || cs.boxShadow !== 'none') return true;
    for (const side of ['Top', 'Right', 'Bottom', 'Left']) {
      if (parseFloat(cs['border' + side + 'Width']) > 0
        && cs['border' + side + 'Style'] !== 'none'
        && painted(cs['border' + side + 'Color'])) return true;
    }
    if (painted(cs.color)) {
      for (const n of el.childNodes) if (n.nodeType === 3 && n.textContent.trim()) return true;
    }
  }
  return false;
}
const reportDrawn = () => {
  let v = true;
  try { v = drawsAnything(); } catch { /* treat unreadable DOM as drawn */ }
  if (v !== drewLast) { drewLast = v; toStage({ t: 'drawn', v }); }
};
const held = (on) => {
  clearInterval(drawTimer); drawTimer = 0; drewLast = null;
  if (on) { reportDrawn(); drawTimer = setInterval(reportDrawn, 1000); }
};

window.addEventListener('message', (e) => {
  if (!e.isTrusted || e.source === window) return;
  e.stopImmediatePropagation();
  if (e.source !== window.parent || e.origin !== stageOrigin
    || e.data?.sixm !== 'port' || e.ports.length !== 1) return;
  port = e.ports[0];
  port.onmessage = ({ data: m }) => {
    if (m?.t === 'msg') { if (loaded) deliver(m.data); else early.push(m.data); }
    else if (m?.t === 'reply') settle(m.id, m.data);
    else if (m?.t === 'focus') refocusSoon();
    else if (m?.t === 'held') held(!!m.on);
  };
  for (const m of outbox.splice(0)) port.postMessage(m);
}, true);

window.addEventListener('load', () => setTimeout(() => {
  loaded = true;
  for (const data of early.splice(0)) deliver(data);
  toStage({ t: 'loaded' });
}, 0));

window.parent.postMessage({ sixm: 'hello' }, stageOrigin);

const lname = name.toLowerCase();
function isCallback(method, u) {
  return method === 'POST' && (
    u.origin === origin
    || u.origin === 'https://' + lname
    || u.origin === 'http://' + lname
    || u.origin === 'https://cfx-nui-' + lname
  );
}

window.fetch = async function (input, init) {
  const r = new Request(input, init);
  const u = new URL(r.url);
  if (!isCallback(r.method, u)) return rawFetch(r);
  const route = u.pathname.slice(1);
  if (!/^[a-z0-9_.:-]{1,96}$/i.test(route) || route === '.' || route === '..' || u.search || u.hash) {
    throw new TypeError('Invalid NUI callback route');
  }
  if (pending.size >= 64) throw new Error('Too many pending callbacks');
  const body = await r.text();
  if (new TextEncoder().encode(body).byteLength > 32768) throw new Error('NUI callback too large');
  const data = body ? JSON.parse(body) : {};
  const id = next++;
  return new Promise((resolve, reject) => {
    const timer = setTimeout(() => {
      pending.delete(id);
      reject(new Error('NUI callback timed out'));
    }, 15000);
    pending.set(id, { resolve, reject, timer });
    try { toHost({ id, route, data }); }
    catch (error) { clearTimeout(timer); pending.delete(id); reject(error); }
  });
};

const RawXHR = window.XMLHttpRequest;
window.XMLHttpRequest = class XMLHttpRequest extends RawXHR {
  #call = null;
  open(method, url, ...rest) {
    let u = null;
    try { u = new URL(url, location.href); } catch { /* browser validates */ }
    this.#call = u && isCallback(String(method).toUpperCase(), u)
      ? { url: u.href, state: 1, status: 0, text: '' }
      : null;
    if (!this.#call) return super.open(method, url, ...rest);
    this.dispatchEvent(new Event('readystatechange'));
  }
  setRequestHeader(k, v) { if (!this.#call) super.setRequestHeader(k, v); }
  overrideMimeType(t) { if (!this.#call) super.overrideMimeType(t); }
  send(body) {
    const call = this.#call;
    if (!call) return super.send(body);
    const end = (status, text, event) => {
      if (this.#call !== call || call.state === 4) return;
      Object.assign(call, { state: 4, status, text });
      for (const e of ['readystatechange', event, 'loadend']) {
        this.dispatchEvent(new ProgressEvent(e));
      }
    };
    window.fetch(call.url, { method: 'POST', body: body == null ? '' : String(body) })
      .then(async (r) => end(r.status, await r.text(), 'load'))
      .catch(() => end(0, '', 'error'));
  }
  abort() {
    if (!this.#call) return super.abort();
    this.#call = null;
    this.dispatchEvent(new ProgressEvent('abort'));
  }
  getAllResponseHeaders() {
    return this.#call ? 'content-type: application/json\r\n' : super.getAllResponseHeaders();
  }
  getResponseHeader(key) {
    return this.#call
      ? (String(key).toLowerCase() === 'content-type' ? 'application/json' : null)
      : super.getResponseHeader(key);
  }
  get readyState() { return this.#call ? this.#call.state : super.readyState; }
  get status() { return this.#call ? this.#call.status : super.status; }
  get statusText() { return this.#call ? (this.#call.status === 200 ? 'OK' : '') : super.statusText; }
  get responseText() { return this.#call ? this.#call.text : super.responseText; }
  get responseURL() { return this.#call ? this.#call.url : super.responseURL; }
  get response() {
    if (!this.#call) return super.response;
    if (this.responseType !== 'json') return this.#call.text;
    try { return JSON.parse(this.#call.text); } catch { return null; }
  }
};

// Lightweight SixMPad helper so stock menus and controller-friendly RP pages work.
const directions = { up: [0, -1], down: [0, 1], left: [-1, 0], right: [1, 0] };
const controls = 'button,input:not([type=hidden]),select,textarea,[data-pad-focus]';
const visible = (el) => !!el && !el.disabled && !el.closest('[hidden],[inert]') && el.getClientRects().length > 0;
const focusEl = (el) => { el?.focus({ preventScroll: true }); el?.scrollIntoView({ block: 'nearest', inline: 'nearest' }); };
const center = (el) => { const r = el.getBoundingClientRect(); return [r.x + r.width / 2, r.y + r.height / 2]; };
const bindings = new Set();
let keymap = [];

window.addEventListener('message', ({ data }) => {
  if (data?.type === 'sixm-keymap' && Array.isArray(data.rows)) keymap = data.rows;
});
window.addEventListener('keydown', (e) => {
  if (e.defaultPrevented || e.isComposing || e.ctrlKey || e.altKey || e.metaKey || !keymap.length) return;
  const k = e.key.toUpperCase(), target = e.target;
  if (target?.matches?.('textarea,input,[contenteditable]')
    && (e.key.length === 1 || ['ENTER', 'ESCAPE', 'BACKSPACE', 'TAB'].includes(k))) return;
  if (k === 'ESCAPE') return;
  const alias = keymap.find((r) => r.key === k && r.key !== r.default);
  const disabled = keymap.some((r) => r.default === k && r.key !== r.default);
  if (!alias && !disabled) return;
  e.preventDefault();
  e.stopImmediatePropagation();
  if (alias && (!e.repeat || directions[alias.action])) {
    window.dispatchEvent(new MessageEvent('message', {
      data: { type: 'sixm-controller', action: alias.action, input: 'keyboard' },
    }));
  }
}, true);

function move(root, action, act, fallback) {
  const nodes = [...root.querySelectorAll(controls)].filter(visible);
  if (!nodes.includes(act)) {
    act = nodes.includes(fallback) ? fallback : nodes[0];
    if (!act) return;
    focusEl(act);
  }
  const [dx, dy] = directions[action];
  const [x, y] = center(act);
  let best = null, score = Infinity;
  for (const el of nodes) {
    if (el === act) continue;
    const [nx, ny] = center(el);
    const a = nx - x, b = ny - y;
    const fwd = a * dx + b * dy, side = Math.abs(a * dy - b * dx);
    if (fwd < 3 || side > fwd * 3 + 50) continue;
    const val = fwd + side * 2.7;
    if (val < score) { best = el; score = val; }
  }
  focusEl(best);
}

window.addEventListener('message', ({ data }) => {
  if (data?.type !== 'sixm-controller') return;
  const action = data.action;
  if (!(directions[action] || ['accept', 'back', 'secondary', 'tertiary', 'page_up', 'page_down'].includes(action))) return;
  const act = document.activeElement;
  let target = null;
  for (const entry of bindings) {
    if (!visible(entry.root)) continue;
    if (!target || target.root.contains(entry.root)
      || (!entry.root.contains(target.root) && entry.root.contains(act))) {
      target = entry;
    }
  }
  if (!target) return;
  const { root, options } = target;
  if (data.input !== 'keyboard') document.documentElement.dataset.sixmInput = 'pad';
  if (options.handle?.(action, act, data.input)) return;
  if (action === 'back') { options.back?.(); return; }
  const first = options.preferred?.();
  if (action === 'accept') {
    const el = root.contains(act) && visible(act) && act.matches(controls)
      ? act
      : visible(first) ? first : [...root.querySelectorAll(controls)].find(visible);
    if (el) { focusEl(el); el.click(); }
  } else if (directions[action]) {
    move(root, action, act, first);
  }
});

Object.defineProperty(window, 'SixMPad', {
  value: Object.freeze({
    bind(root, options = {}) {
      const entry = { root, options };
      bindings.add(entry);
      return () => bindings.delete(entry);
    },
    openKeyboard() { return false; },
    pick() {},
    dismiss() {},
  }),
});
})();
"#;

/// Validates a resource/page name (`1..=64` ASCII `[A-Za-z0-9_-]`).
pub fn name_ok(s: &str) -> bool {
    !s.is_empty()
        && s.len() <= 64
        && s.bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'_' | b'-'))
}

/// Validates a relative asset path (`1..=240`, no leading `/`, no `.` or `..`, safe ASCII).
pub fn path_ok(s: &str) -> bool {
    !s.is_empty()
        && s.len() <= 240
        && s.split('/').all(|p| {
            !p.is_empty()
                && p != "."
                && p != ".."
                && p.bytes()
                    .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'.' | b'_' | b'-'))
        })
}

/// Validates a NUI callback route (`1..=96`, safe ASCII, not `.` or `..`).
pub fn route_ok(s: &str) -> bool {
    !s.is_empty()
        && s != "."
        && s != ".."
        && s.len() <= 96
        && s.bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'_' | b'-' | b'.' | b':'))
}

/// Validates and normalizes `[network.pages]` host allowlist entries for HTTPS CSP.
pub fn sanitize_net_hosts(hosts: &[String]) -> Vec<String> {
    let mut out = Vec::new();
    for raw in hosts {
        let h = raw.trim().to_ascii_lowercase();
        let body = h.strip_prefix("*.").unwrap_or(h.as_str());
        if body.is_empty() || body.len() > 128 || !body.contains('.') {
            continue;
        }
        let valid = body.split('.').all(|lbl| {
            !lbl.is_empty()
                && lbl.len() <= 63
                && !lbl.starts_with('-')
                && !lbl.ends_with('-')
                && lbl
                    .bytes()
                    .all(|b| b.is_ascii_lowercase() || b.is_ascii_digit() || b == b'-')
        });
        if valid && !out.contains(&h) {
            out.push(h);
        }
    }
    out
}

/// Rewrites FiveM `nui://` and `https://cfx-nui-` URLs inside text assets so
/// `game/ui/jquery.js` resolves to `/.sixm/jquery.js` and the resource's own
/// assets resolve to relative `/`.
pub fn local_addresses(resource: &str, path: &str, bytes: Vec<u8>) -> Vec<u8> {
    let kind = path.rsplit('.').next().unwrap_or("").to_ascii_lowercase();
    if !matches!(kind.as_str(), "html" | "htm" | "css" | "js" | "mjs") {
        return bytes;
    }
    let Ok(text) = std::str::from_utf8(&bytes) else {
        return bytes;
    };
    if !text.contains("nui://") && !text.contains("https://cfx-nui-") {
        return bytes;
    }
    let mut rewritten = text.to_owned();
    for prefix in ["nui://", "https://cfx-nui-"] {
        rewritten = rewritten.replace(
            &format!("{prefix}game/ui/jquery.js"),
            &format!("/{JQUERY_PATH}"),
        );
        rewritten = rewritten.replace(&format!("{prefix}{resource}/"), "/");
    }
    rewritten.into_bytes()
}

/// Builds the CSP header for the trusted top-level stage document on WebKit.
/// WebKit does not match custom schemes against `'self'`, so `fdsnui://<host>`
/// is listed explicitly.
pub fn stage_csp(stage_host: &str) -> String {
    format!(
        "default-src 'none'; script-src 'self' fdsnui://{stage_host}; \
         style-src 'unsafe-inline' fdsnui://{stage_host}; \
         frame-src fdsnui:; child-src fdsnui:; object-src 'none'; \
         base-uri 'none'; form-action 'none'; frame-ancestors 'none'"
    )
}

/// Builds the CSP header for a sandboxed resource iframe on WebKit.
pub fn page_csp(host: &str, stage_origin: &str, net_hosts: &[String]) -> String {
    let extra: String = net_hosts.iter().map(|h| format!(" https://{h}")).collect();
    let frames = if net_hosts.is_empty() {
        "'none'".to_owned()
    } else {
        extra.trim_start().to_owned()
    };
    format!(
        "default-src 'none'; \
         script-src 'self' 'unsafe-inline' fdsnui://{host}; \
         style-src 'self' 'unsafe-inline' fdsnui://{host}; \
         img-src 'self' fdsnui://{host} data: blob:{extra}; \
         font-src 'self' fdsnui://{host} data:{extra}; \
         media-src 'self' fdsnui://{host} data: blob:{extra}; \
         connect-src 'self' fdsnui://{host}{extra}; \
         object-src 'none'; frame-src {frames}; worker-src 'none'; \
         base-uri 'none'; form-action 'none'; frame-ancestors {stage_origin}"
    )
}

/// Escapes a Rust string as a JS string literal (including U+2028/U+2029).
pub fn js_string(s: &str) -> String {
    let mut out = String::with_capacity(s.len() + 2);
    out.push('"');
    for ch in s.chars() {
        match ch {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            '\u{08}' => out.push_str("\\b"),
            '\u{0C}' => out.push_str("\\f"),
            '\u{2028}' => out.push_str("\\u2028"),
            '\u{2029}' => out.push_str("\\u2029"),
            c if (c as u32) < 0x20 => {
                use std::fmt::Write as _;
                let _ = write!(out, "\\u{:04x}", c as u32);
            }
            c => out.push(c),
        }
    }
    out.push('"');
    out
}

/// Ensures raw JSON text can be embedded directly as a JS expression without
/// breaking on U+2028 / U+2029 line terminators.
pub fn json_for_js(raw_json: &str) -> String {
    let trimmed = raw_json.trim();
    if trimmed.is_empty() {
        return "null".to_owned();
    }
    if !trimmed.contains('\u{2028}') && !trimmed.contains('\u{2029}') {
        return trimmed.to_owned();
    }
    trimmed
        .replace('\u{2028}', "\\u2028")
        .replace('\u{2029}', "\\u2029")
}

fn is_menu_page(name: &str) -> bool {
    matches!(
        name,
        "peds" | "chat" | "roster" | "sixm-system-browser" | "sixm-system-console"
    )
}

/// Descriptor for mounting one HTML resource page on the shared stage.
#[derive(Debug, Clone)]
pub struct MountSpec {
    pub name: String,
    pub generation: u64,
    pub entry: String,
    pub files: BTreeMap<String, Vec<u8>>,
    pub visible: bool,
    pub rect: Option<[f64; 4]>,
    pub pinned: bool,
    pub net_hosts: Vec<String>,
}

/// Low-level native `WKWebView` stage bridge operations (implemented by
/// `MetalStageBackend` on Windows/Wine and mockable in unit tests).
pub trait StageBackend: Send {
    fn site_begin(&mut self, host: &str, csp: &str, jquery: bool) -> bool;
    fn site_put_file(&mut self, host: &str, path: &str, data: &[u8]) -> bool;
    fn site_remove(&mut self, host: Option<&str>) -> bool;
    fn stage_start(&mut self, url: &str, bridge_js: &str, start_hidden: bool) -> bool;
    fn set_visible(&mut self, visible: bool) -> bool;
    fn set_focus(&mut self, cursor: bool, keyboard: bool) -> bool;
    fn eval_js(&mut self, js: &str) -> bool;
    fn poll_message(&mut self, buf: &mut [u8]) -> Option<usize>;
    fn destroy(&mut self) -> bool;
}

/// Default backend calling into `fds_metal.so` (`Call::ModNui`).
pub struct MetalStageBackend;

impl StageBackend for MetalStageBackend {
    fn site_begin(&mut self, host: &str, csp: &str, jquery: bool) -> bool {
        #[cfg(windows)]
        {
            let Some(m) = crate::metal::metal() else {
                return false;
            };
            let res = m.mod_nui(crate::metal::bridge::ModNuiArgs {
                action: crate::metal::bridge::MOD_NUI_ACT_SITE_BEGIN,
                ptr: host.as_ptr() as u64,
                len: host.len() as u64,
                ptr2: if csp.is_empty() {
                    0
                } else {
                    csp.as_ptr() as u64
                },
                len2: csp.len() as u64,
                flags: u64::from(jquery),
                ..Default::default()
            });
            res.ok != 0
        }
        #[cfg(not(windows))]
        {
            let _ = (host, csp, jquery);
            false
        }
    }

    fn site_put_file(&mut self, host: &str, path: &str, data: &[u8]) -> bool {
        #[cfg(windows)]
        {
            let Some(m) = crate::metal::metal() else {
                return false;
            };
            let mut spec = Vec::with_capacity(host.len() + 1 + path.len());
            spec.extend_from_slice(host.as_bytes());
            spec.push(0);
            spec.extend_from_slice(path.as_bytes());
            let res = m.mod_nui(crate::metal::bridge::ModNuiArgs {
                action: crate::metal::bridge::MOD_NUI_ACT_SITE_PUT_FILE,
                ptr: spec.as_ptr() as u64,
                len: spec.len() as u64,
                ptr2: if data.is_empty() {
                    0
                } else {
                    data.as_ptr() as u64
                },
                len2: data.len() as u64,
                ..Default::default()
            });
            res.ok != 0
        }
        #[cfg(not(windows))]
        {
            let _ = (host, path, data);
            false
        }
    }

    fn site_remove(&mut self, host: Option<&str>) -> bool {
        #[cfg(windows)]
        {
            let Some(m) = crate::metal::metal() else {
                return false;
            };
            let (ptr, len) = match host {
                Some(h) if !h.is_empty() => (h.as_ptr() as u64, h.len() as u64),
                _ => (0, 0),
            };
            let res = m.mod_nui(crate::metal::bridge::ModNuiArgs {
                action: crate::metal::bridge::MOD_NUI_ACT_SITE_REMOVE,
                ptr,
                len,
                ..Default::default()
            });
            res.ok != 0
        }
        #[cfg(not(windows))]
        {
            let _ = host;
            false
        }
    }

    fn stage_start(&mut self, url: &str, bridge_js: &str, start_hidden: bool) -> bool {
        #[cfg(windows)]
        {
            let Some(m) = crate::metal::metal() else {
                return false;
            };
            let res = m.mod_nui(crate::metal::bridge::ModNuiArgs {
                action: crate::metal::bridge::MOD_NUI_ACT_STAGE_START,
                ptr: url.as_ptr() as u64,
                len: url.len() as u64,
                ptr2: if bridge_js.is_empty() {
                    0
                } else {
                    bridge_js.as_ptr() as u64
                },
                len2: bridge_js.len() as u64,
                flags: u64::from(start_hidden),
                ..Default::default()
            });
            res.ok != 0
        }
        #[cfg(not(windows))]
        {
            let _ = (url, bridge_js, start_hidden);
            false
        }
    }

    fn set_visible(&mut self, visible: bool) -> bool {
        #[cfg(windows)]
        {
            let Some(m) = crate::metal::metal() else {
                return false;
            };
            let res = m.mod_nui(crate::metal::bridge::ModNuiArgs {
                action: crate::metal::bridge::MOD_NUI_ACT_SET_VISIBLE,
                flags: u64::from(visible),
                ..Default::default()
            });
            res.ok != 0
        }
        #[cfg(not(windows))]
        {
            let _ = visible;
            false
        }
    }

    fn set_focus(&mut self, cursor: bool, keyboard: bool) -> bool {
        crate::mod_bridge::set_nui_split_focus(cursor, keyboard);
        #[cfg(windows)]
        {
            let Some(m) = crate::metal::metal() else {
                return false;
            };
            let flags = (u64::from(cursor) * crate::metal::bridge::MOD_NUI_FOCUS_CURSOR)
                | (u64::from(keyboard) * crate::metal::bridge::MOD_NUI_FOCUS_KEYBOARD);
            let res = m.mod_nui(crate::metal::bridge::ModNuiArgs {
                action: crate::metal::bridge::MOD_NUI_ACT_SET_FOCUS,
                flags,
                ..Default::default()
            });
            res.ok != 0
        }
        #[cfg(not(windows))]
        {
            let _ = (cursor, keyboard);
            false
        }
    }

    fn eval_js(&mut self, js: &str) -> bool {
        #[cfg(windows)]
        {
            let Some(m) = crate::metal::metal() else {
                return false;
            };
            let res = m.mod_nui(crate::metal::bridge::ModNuiArgs {
                action: crate::metal::bridge::MOD_NUI_ACT_EVAL_JS,
                ptr: js.as_ptr() as u64,
                len: js.len() as u64,
                ..Default::default()
            });
            res.ok != 0
        }
        #[cfg(not(windows))]
        {
            let _ = js;
            false
        }
    }

    fn poll_message(&mut self, buf: &mut [u8]) -> Option<usize> {
        #[cfg(windows)]
        {
            let m = crate::metal::metal()?;
            let res = m.mod_nui(crate::metal::bridge::ModNuiArgs {
                action: crate::metal::bridge::MOD_NUI_ACT_POLL_MESSAGE,
                ptr: buf.as_mut_ptr() as u64,
                len: buf.len() as u64,
                ..Default::default()
            });
            if res.ok == 0 || res.out_len == 0 {
                return None;
            }
            Some((res.out_len as usize).min(buf.len()))
        }
        #[cfg(not(windows))]
        {
            let _ = buf;
            None
        }
    }

    fn destroy(&mut self) -> bool {
        crate::mod_bridge::set_nui_split_focus(false, false);
        #[cfg(windows)]
        {
            let Some(m) = crate::metal::metal() else {
                return false;
            };
            let res = m.mod_nui(crate::metal::bridge::ModNuiArgs {
                action: crate::metal::bridge::MOD_NUI_ACT_DESTROY,
                ..Default::default()
            });
            res.ok != 0
        }
        #[cfg(not(windows))]
        {
            false
        }
    }
}

struct MountedFrame {
    generation: u64,
    host: String,
    visible: bool,
    keyboard: bool,
    cursor: bool,
}

/// Process-wide centralised NUI stage coordinator.
pub struct NuiStage<B: StageBackend = MetalStageBackend> {
    backend: B,
    pid: u32,
    stage_gen: u64,
    epoch: u64,
    stage_started: bool,
    stage_js_ready: bool,
    stage_origin: String,
    stage_visible: bool,
    focus_name: String,
    focus_cursor_sent: bool,
    focus_keyboard_sent: bool,
    focus_js_sent: Option<(String, bool, bool)>,
    suspended: bool,
    mod_typing: bool,
    frames: BTreeMap<String, MountedFrame>,
    pending_js: Vec<String>,
    poll_buf: Vec<u8>,
}

static GLOBAL_STAGE: OnceLock<Mutex<NuiStage<MetalStageBackend>>> = OnceLock::new();

/// Returns the process-wide shared [`NuiStage`] (0 WebKit allocations until first mount).
pub fn global() -> &'static Mutex<NuiStage<MetalStageBackend>> {
    GLOBAL_STAGE.get_or_init(|| Mutex::new(NuiStage::new(MetalStageBackend)))
}

impl<B: StageBackend> NuiStage<B> {
    /// Creates a new idle stage with zero WebKit resources allocated.
    pub fn new(backend: B) -> Self {
        Self {
            backend,
            pid: std::process::id(),
            stage_gen: 0,
            epoch: 0,
            stage_started: false,
            stage_js_ready: false,
            stage_origin: String::new(),
            stage_visible: false,
            focus_name: String::new(),
            focus_cursor_sent: false,
            focus_keyboard_sent: false,
            focus_js_sent: None,
            suspended: false,
            mod_typing: false,
            frames: BTreeMap::new(),
            pending_js: Vec::new(),
            poll_buf: vec![0u8; 128 * 1024],
        }
    }

    /// True once a `WKWebView` has been lazily instantiated and not yet destroyed.
    pub fn is_webview_live(&self) -> bool {
        self.stage_started
    }

    /// Number of currently mounted resource frames.
    pub fn frame_count(&self) -> usize {
        self.frames.len()
    }

    /// Current stage generation (0 before first lazy instantiation).
    pub fn stage_gen(&self) -> u64 {
        self.stage_gen
    }

    /// Accesses the underlying backend (for unit tests).
    #[cfg(test)]
    pub fn backend(&self) -> &B {
        &self.backend
    }

    /// Mutable access to the underlying backend for cross-crate unit tests.
    pub fn backend_mut_for_test(&mut self) -> &mut B {
        &mut self.backend
    }

    fn ensure_started(&mut self) -> Result<(), String> {
        if self.stage_started {
            return Ok(());
        }
        self.stage_gen = self.stage_gen.saturating_add(1);
        let stage_host = format!("stage-{}.local", self.stage_gen);
        let stage_origin = format!("fdsnui://{stage_host}");
        let stage_url = format!("{stage_origin}/index.html");
        let stage_js = STAGE_JS_TEMPLATE.replace("__STAGE_GEN__", &self.stage_gen.to_string());
        let bridge_js = BRIDGE_JS_TEMPLATE.replace("__STAGE_ORIGIN__", &js_string(&stage_origin));
        let csp = stage_csp(&stage_host);

        if !self.backend.site_begin(&stage_host, &csp, false)
            || !self
                .backend
                .site_put_file(&stage_host, "index.html", STAGE_HTML.as_bytes())
            || !self
                .backend
                .site_put_file(&stage_host, "stage.js", stage_js.as_bytes())
            || !self.backend.stage_start(&stage_url, &bridge_js, true)
        {
            let _ = self.backend.site_remove(Some(&stage_host));
            return Err("failed to start native WKWebView NUI stage".into());
        }

        self.stage_origin = stage_origin;
        self.stage_started = true;
        self.stage_js_ready = false;
        self.stage_visible = false;
        self.focus_cursor_sent = false;
        self.focus_keyboard_sent = false;
        self.focus_js_sent = None;
        self.pending_js.clear();
        tracing::info!(stage_gen = self.stage_gen, "nui_stage_started");
        Ok(())
    }

    fn run_js(&mut self, js: String) {
        if self.stage_js_ready {
            let _ = self.backend.eval_js(&js);
        } else {
            self.pending_js.push(js);
        }
    }

    /// Validates and mounts a resource HTML bundle on the shared stage, lazily
    /// creating the `WKWebView` on the first mount.
    pub fn mount_page(&mut self, spec: MountSpec) -> Result<(), String> {
        if !name_ok(&spec.name)
            || !path_ok(&spec.entry)
            || !spec.files.contains_key(&spec.entry)
            || spec.files.len() > MAX_FILES_PER_PAGE
        {
            return Err("invalid or missing NUI page".into());
        }
        let mut total = 0usize;
        let mut rewritten = BTreeMap::new();
        for (path, bytes) in spec.files {
            if !path_ok(&path) {
                return Err("invalid asset path".into());
            }
            total = total.saturating_add(bytes.len());
            if total > MAX_BUNDLE_BYTES {
                return Err("assets too large".into());
            }
            let cooked = local_addresses(&spec.name, &path, bytes);
            rewritten.insert(path, cooked);
        }

        // Remove any prior mount of the same resource name first.
        if self.frames.contains_key(&spec.name) {
            self.remove_page(&spec.name);
        }
        if self.frames.len() >= MAX_FRAMES {
            return Err(format!("maximum {MAX_FRAMES} NUI pages"));
        }

        self.ensure_started()?;
        self.epoch = self.epoch.saturating_add(1);
        let host = format!("r{}-{}.local", self.pid, self.epoch);
        let origin = format!("fdsnui://{host}");
        let url = format!("{origin}/{}", spec.entry);
        let net = sanitize_net_hosts(&spec.net_hosts);
        let csp = page_csp(&host, &self.stage_origin, &net);

        if !self.backend.site_begin(&host, &csp, true) {
            return Err("failed to register NUI site".into());
        }
        for (path, bytes) in &rewritten {
            if !self.backend.site_put_file(&host, path, bytes) {
                let _ = self.backend.site_remove(Some(&host));
                return Err("failed to stage NUI asset".into());
            }
        }

        let rect = spec
            .rect
            .or_else(|| (spec.name == CONSOLE_PANE).then_some(CONSOLE_DEFAULT_RECT));
        let rect_js = format_rect_js(rect);
        let js = format!(
            "__fdsStage.mount({},{},{},{},{},{rect_js},{},{});",
            js_string(&spec.name),
            spec.generation,
            js_string(&url),
            js_string(&origin),
            spec.visible,
            spec.pinned,
            is_menu_page(&spec.name),
        );
        self.run_js(js);
        self.frames.insert(
            spec.name,
            MountedFrame {
                generation: spec.generation,
                host,
                visible: spec.visible,
                keyboard: false,
                cursor: false,
            },
        );
        self.sync_visibility_and_focus();
        Ok(())
    }

    /// Unmounts a resource page and frees its in-memory site assets.
    pub fn remove_page(&mut self, name: &str) -> bool {
        let Some(frame) = self.frames.remove(name) else {
            return false;
        };
        if self.focus_name == name {
            self.focus_name.clear();
        }
        let _ = self.backend.site_remove(Some(&frame.host));
        if self.stage_started {
            self.run_js(format!("__fdsStage.remove({});", js_string(name)));
        }
        self.sync_visibility_and_focus();
        true
    }

    /// Delivers a `SendNUIMessage` JSON payload to a mounted resource page.
    pub fn send_message(&mut self, name: &str, data_json: &str) -> bool {
        if !self.stage_started || !self.frames.contains_key(name) {
            return false;
        }
        let js = format!(
            "__fdsStage.msg({},{});",
            js_string(name),
            json_for_js(data_json)
        );
        self.run_js(js);
        true
    }

    /// Resolves a pending `RegisterNUICallback` `fetch`/`XHR` call on a page.
    pub fn reply_callback(
        &mut self,
        name: &str,
        generation: u64,
        id: u64,
        data_json: &str,
    ) -> bool {
        if !self.stage_started {
            return false;
        }
        let Some(f) = self.frames.get(name) else {
            return false;
        };
        if f.generation != generation {
            return false;
        }
        let js = format!(
            "__fdsStage.reply({},{generation},{id},{});",
            js_string(name),
            json_for_js(data_json)
        );
        self.run_js(js);
        true
    }

    /// Updates keyboard and cursor focus for a mounted resource page.
    pub fn set_focus(&mut self, name: &str, keyboard: bool, cursor: bool) -> bool {
        let Some(f) = self.frames.get_mut(name) else {
            return false;
        };
        f.keyboard = keyboard;
        f.cursor = cursor;
        if keyboard || cursor {
            self.focus_name.clear();
            self.focus_name.push_str(name);
            // Force native focus re-assert so returning from Cmd-Tab restores WKWebView firstResponder.
            self.focus_cursor_sent = !cursor;
            self.focus_keyboard_sent = !keyboard;
        } else if self.focus_name == name {
            self.focus_name.clear();
        }
        self.sync_visibility_and_focus();
        true
    }

    /// Shows or hides one mounted resource page.
    pub fn set_visible(&mut self, name: &str, visible: bool) -> bool {
        let Some(f) = self.frames.get_mut(name) else {
            return false;
        };
        f.visible = visible;
        if self.stage_started {
            self.run_js(format!("__fdsStage.show({},{visible});", js_string(name)));
        }
        self.sync_visibility_and_focus();
        true
    }

    /// Updates a mounted page's normalized rect (`[l, t, w, h]`) and pinned flag.
    pub fn set_rect(&mut self, name: &str, rect: Option<[f64; 4]>, pinned: bool) -> bool {
        if !self.stage_started || !self.frames.contains_key(name) {
            return false;
        }
        let rect_js = format_rect_js(rect);
        self.run_js(format!(
            "__fdsStage.place({},{rect_js},{pinned});",
            js_string(name)
        ));
        true
    }

    /// Suspends or resumes NUI rendering and input (e.g. while an in-game modal
    /// or native FDS panel covers the screen).
    pub fn set_suspended(&mut self, suspended: bool) {
        if self.suspended == suspended {
            return;
        }
        self.suspended = suspended;
        self.sync_visibility_and_focus();
    }

    /// Signals whether a separate native mod overlay is currently taking typed text.
    /// Does not strip focus from an active NUI page (used only for diagnostics).
    pub fn set_mod_typing(&mut self, typing: bool) {
        if self.mod_typing == typing {
            return;
        }
        self.mod_typing = typing;
        tracing::info!(typing, "nui_stage_mod_typing_changed");
    }

    /// Requests a diagnostic `stage_state` snapshot; returns `false` if the
    /// stage has not been instantiated yet (caller should emit `state: null`).
    pub fn request_stage_state(&mut self, points_json: &str) -> bool {
        if !self.stage_started {
            return false;
        }
        self.run_js(format!(
            "__fdsStage.reportState({});",
            json_for_js(points_json)
        ));
        true
    }

    /// Polls incoming JSON event strings from the native `WKWebView` bridge,
    /// handling internal lifecycle events (`stage_ready`, `stage_crashed`,
    /// `release_focus`) and returning user-facing JSON events (`ready`, `call`,
    /// `drawn`, `release_focus`, `error`, `stage_state`).
    pub fn poll_events(&mut self) -> Vec<String> {
        if !self.stage_started {
            return Vec::new();
        }
        let mut out = Vec::new();
        for _ in 0..64 {
            let mut buf = std::mem::take(&mut self.poll_buf);
            let got = self.backend.poll_message(&mut buf);
            let msg = got.and_then(|n| std::str::from_utf8(&buf[..n]).ok().map(str::to_owned));
            self.poll_buf = buf;
            let Some(raw) = msg else {
                break;
            };
            if raw.contains("\"op\":\"stage_ready\"") {
                self.stage_js_ready = true;
                let flushed = self.pending_js.len();
                for js in std::mem::take(&mut self.pending_js) {
                    let _ = self.backend.eval_js(&js);
                }
                tracing::info!(stage_gen = self.stage_gen, flushed, "nui_stage_ready");
                self.focus_js_sent = None;
                self.sync_visibility_and_focus();
                continue;
            }
            if raw.contains("\"op\":\"stage_crashed\"") {
                let lost: Vec<(String, u64)> = self
                    .frames
                    .iter()
                    .map(|(n, f)| (n.clone(), f.generation))
                    .collect();
                tracing::warn!(
                    stage_gen = self.stage_gen,
                    lost_frames = lost.len(),
                    "nui_stage_crashed"
                );
                self.reset_after_crash();
                for (name, generation) in lost {
                    out.push(format!(
                        "{{\"op\":\"error\",\"name\":{},\"gen\":{generation},\"message\":\"WebKit renderer terminated; input released\"}}",
                        js_string(&name)
                    ));
                }
                continue;
            }
            if raw.contains("\"op\":\"release_focus\"") {
                tracing::info!(prev_focus = %self.focus_name, "nui_focus_released");
                self.clear_all_focus_state();
                out.push(raw);
                continue;
            }
            out.push(raw);
        }
        out
    }

    /// Tears down all frames and destroys the `WKWebView` completely, returning
    /// WebKit memory and GPU usage to zero.
    pub fn destroy(&mut self) {
        self.frames.clear();
        self.focus_name.clear();
        self.pending_js.clear();
        self.suspended = false;
        self.mod_typing = false;
        self.stage_js_ready = false;
        self.stage_visible = false;
        self.focus_cursor_sent = false;
        self.focus_keyboard_sent = false;
        self.focus_js_sent = None;
        if self.stage_started {
            let _ = self.backend.destroy();
            self.stage_started = false;
            tracing::info!(stage_gen = self.stage_gen, "nui_stage_destroyed");
        } else {
            crate::mod_bridge::set_nui_split_focus(false, false);
        }
    }

    fn reset_after_crash(&mut self) {
        self.frames.clear();
        self.focus_name.clear();
        self.pending_js.clear();
        self.stage_js_ready = false;
        self.stage_started = false;
        self.stage_visible = false;
        self.focus_cursor_sent = false;
        self.focus_keyboard_sent = false;
        self.focus_js_sent = None;
        let _ = self.backend.destroy();
    }

    fn clear_all_focus_state(&mut self) {
        self.focus_name.clear();
        for f in self.frames.values_mut() {
            f.keyboard = false;
            f.cursor = false;
        }
        self.sync_visibility_and_focus();
    }

    fn sync_visibility_and_focus(&mut self) {
        if !self.stage_started {
            return;
        }
        let want_visible = !self.suspended && self.frames.values().any(|f| f.visible);
        let active = !self.suspended;
        let focused = self
            .frames
            .get(&self.focus_name)
            .filter(|f| f.visible && (f.cursor || f.keyboard));
        let (want_cursor, want_keyboard, js_focus_name) = match focused {
            Some(f) if active => (f.cursor, f.keyboard, self.focus_name.clone()),
            _ => (false, false, String::new()),
        };

        // Release focus BEFORE hiding; show BEFORE taking focus.
        if !want_visible && self.stage_visible {
            self.apply_focus_js(String::new(), false, false);
            self.apply_native_focus(false, false);
            let _ = self.backend.set_visible(false);
            self.stage_visible = false;
            return;
        }
        if want_visible && !self.stage_visible {
            let _ = self.backend.set_visible(true);
            self.stage_visible = true;
        }
        self.apply_focus_js(js_focus_name, want_keyboard, active);
        self.apply_native_focus(want_cursor, want_keyboard);
    }

    fn apply_native_focus(&mut self, cursor: bool, keyboard: bool) {
        if cursor != self.focus_cursor_sent || keyboard != self.focus_keyboard_sent {
            let _ = self.backend.set_focus(cursor, keyboard);
            self.focus_cursor_sent = cursor;
            self.focus_keyboard_sent = keyboard;
        }
    }

    fn apply_focus_js(&mut self, name: String, keyboard: bool, active: bool) {
        let next = (name, keyboard, active);
        if self.focus_js_sent.as_ref() == Some(&next) {
            return;
        }
        let js = format!(
            "__fdsStage.focus({},{},{});",
            js_string(&next.0),
            next.1,
            next.2
        );
        self.focus_js_sent = Some(next);
        self.run_js(js);
    }
}

fn format_rect_js(rect: Option<[f64; 4]>) -> String {
    match rect {
        Some([l, t, w, h]) => format!("[{l},{t},{w},{h}]"),
        None => "null".to_owned(),
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::collections::VecDeque;

    struct MockSite {
        jquery: bool,
        files: BTreeMap<String, Vec<u8>>,
    }

    #[derive(Default)]
    struct MockBackend {
        sites: BTreeMap<String, MockSite>,
        started_urls: Vec<String>,
        visible_log: Vec<bool>,
        focus_log: Vec<(bool, bool)>,
        eval_log: Vec<String>,
        rx: VecDeque<String>,
        destroyed: usize,
    }

    impl StageBackend for MockBackend {
        fn site_begin(&mut self, host: &str, _csp: &str, jquery: bool) -> bool {
            self.sites.insert(
                host.to_owned(),
                MockSite {
                    jquery,
                    files: BTreeMap::new(),
                },
            );
            true
        }
        fn site_put_file(&mut self, host: &str, path: &str, data: &[u8]) -> bool {
            let Some(site) = self.sites.get_mut(host) else {
                return false;
            };
            site.files.insert(path.to_owned(), data.to_vec());
            true
        }
        fn site_remove(&mut self, host: Option<&str>) -> bool {
            match host {
                Some(h) => {
                    self.sites.remove(h);
                }
                None => self.sites.clear(),
            }
            true
        }
        fn stage_start(&mut self, url: &str, _bridge_js: &str, _start_hidden: bool) -> bool {
            self.started_urls.push(url.to_owned());
            true
        }
        fn set_visible(&mut self, visible: bool) -> bool {
            self.visible_log.push(visible);
            true
        }
        fn set_focus(&mut self, cursor: bool, keyboard: bool) -> bool {
            self.focus_log.push((cursor, keyboard));
            true
        }
        fn eval_js(&mut self, js: &str) -> bool {
            self.eval_log.push(js.to_owned());
            true
        }
        fn poll_message(&mut self, buf: &mut [u8]) -> Option<usize> {
            let msg = self.rx.pop_front()?;
            let n = msg.len().min(buf.len());
            buf[..n].copy_from_slice(&msg.as_bytes()[..n]);
            Some(n)
        }
        fn destroy(&mut self) -> bool {
            self.destroyed += 1;
            self.sites.clear();
            true
        }
    }

    fn sample_mount(name: &str, visible: bool) -> MountSpec {
        let mut files = BTreeMap::new();
        files.insert(
            "ui/index.html".to_owned(),
            b"<script src=\"nui://game/ui/jquery.js\"></script><link href=\"https://cfx-nui-welcome/app.css\">"
                .to_vec(),
        );
        MountSpec {
            name: name.to_owned(),
            generation: 1,
            entry: "ui/index.html".to_owned(),
            files,
            visible,
            rect: None,
            pinned: false,
            net_hosts: vec![],
        }
    }

    #[test]
    fn validates_names_paths_routes_and_net_hosts() {
        assert!(name_ok("kiwi_welcome-1"));
        assert!(!name_ok(""));
        assert!(!name_ok("#stage"));
        assert!(!name_ok("../evil"));

        assert!(path_ok("ui/assets/app.12-ab.js"));
        assert!(path_ok(JQUERY_PATH));
        assert!(!path_ok("../secret"));
        assert!(!path_ok("/abs.html"));
        assert!(!path_ok("a//b.js"));

        assert!(route_ok("close.menu:1"));
        assert!(!route_ok(".."));
        assert!(!route_ok("a/b"));

        let hosts = sanitize_net_hosts(&[
            "CDN.Example.COM".into(),
            "*.media.example.org".into(),
            "bad host; script-src *".into(),
            "https://evil.com".into(),
            "localhost".into(),
        ]);
        assert_eq!(hosts, vec!["cdn.example.com", "*.media.example.org"]);
    }

    #[test]
    fn rewrites_fivem_urls_and_builds_webkit_csp() {
        let html = br#"<script src="nui://game/ui/jquery.js"></script><link href="https://cfx-nui-hud/app.css"><script src="nui://other/b.js"></script>"#;
        let out =
            String::from_utf8(local_addresses("hud", "ui/index.html", html.to_vec())).unwrap();
        assert_eq!(
            out,
            r#"<script src="/.sixm/jquery.js"></script><link href="/app.css"><script src="nui://other/b.js"></script>"#
        );
        // Non-text assets are left untouched.
        assert_eq!(local_addresses("hud", "logo.png", html.to_vec()), html);

        let scsp = stage_csp("stage-1.local");
        assert!(scsp.contains("script-src 'self' fdsnui://stage-1.local"));
        assert!(scsp.contains("frame-src fdsnui:"));

        let pcsp = page_csp(
            "r1-1.local",
            "fdsnui://stage-1.local",
            &["cdn.example.com".into()],
        );
        assert!(pcsp.contains("script-src 'self' 'unsafe-inline' fdsnui://r1-1.local"));
        assert!(
            pcsp.contains("img-src 'self' fdsnui://r1-1.local data: blob: https://cdn.example.com")
        );
        assert!(pcsp.contains("frame-ancestors fdsnui://stage-1.local"));
    }

    #[test]
    fn stage_is_strictly_lazy_queues_until_ready_and_splits_focus() {
        let mut stage = NuiStage::new(MockBackend::default());
        assert!(!stage.is_webview_live());
        assert!(stage.backend().started_urls.is_empty());
        assert!(stage.poll_events().is_empty());

        // First mount lazily starts stage-1.local and buffers JS until stage_ready.
        stage.mount_page(sample_mount("welcome", true)).unwrap();
        assert!(stage.is_webview_live());
        assert_eq!(
            stage.backend().started_urls,
            vec!["fdsnui://stage-1.local/index.html"]
        );
        assert!(stage.backend().eval_log.is_empty());
        assert_eq!(stage.backend().visible_log, vec![true]);

        // Verify FiveM URL rewriting reached the staged file.
        let site = stage
            .backend()
            .sites
            .iter()
            .find(|(h, _)| h.starts_with("r"))
            .unwrap()
            .1;
        assert!(site.jquery);
        let cooked = std::str::from_utf8(site.files.get("ui/index.html").unwrap()).unwrap();
        assert!(cooked.contains("/.sixm/jquery.js"));
        assert!(cooked.contains("href=\"/app.css\""));

        // Split focus: cursor-only (keep_input clickable HUD) must not request keyboard.
        assert!(stage.set_focus("welcome", false, true));
        assert_eq!(stage.backend().focus_log, vec![(true, false)]);

        // Receive stage_ready -> flushes queued mount & focus JS in order.
        stage
            .backend
            .rx
            .push_back(r#"{"op":"stage_ready","gen":1}"#.into());
        stage
            .backend
            .rx
            .push_back(r#"{"op":"ready","name":"welcome","gen":1}"#.into());
        let events = stage.poll_events();
        assert_eq!(events, vec![r#"{"op":"ready","name":"welcome","gen":1}"#]);
        assert!(
            stage
                .backend()
                .eval_log
                .iter()
                .any(|j| j.starts_with("__fdsStage.mount("))
        );
        assert!(
            stage
                .backend()
                .eval_log
                .iter()
                .any(|j| j.contains("__fdsStage.focus(\"welcome\",false,true)"))
        );

        // Panic release_focus clears focus and forwards the event to caller.
        stage
            .backend
            .rx
            .push_back(r#"{"op":"release_focus"}"#.into());
        let events = stage.poll_events();
        assert_eq!(events, vec![r#"{"op":"release_focus"}"#]);
        assert_eq!(*stage.backend().focus_log.last().unwrap(), (false, false));

        // Removing the last frame hides the WebView; destroy frees it completely.
        assert!(stage.remove_page("welcome"));
        assert!(!stage.backend().visible_log.last().unwrap());
        stage.destroy();
        assert!(!stage.is_webview_live());
        assert_eq!(stage.backend().destroyed, 1);
    }

    #[test]
    fn renderer_crash_emits_errors_and_allows_clean_remount() {
        let mut stage = NuiStage::new(MockBackend::default());
        stage.mount_page(sample_mount("phone", true)).unwrap();
        stage
            .backend
            .rx
            .push_back(r#"{"op":"stage_crashed"}"#.into());
        let events = stage.poll_events();
        assert_eq!(events.len(), 1);
        assert!(events[0].contains("\"op\":\"error\""));
        assert!(events[0].contains("\"name\":\"phone\""));
        assert!(!stage.is_webview_live());
        assert_eq!(stage.frame_count(), 0);

        // Next mount cleanly starts stage-2.local.
        stage.mount_page(sample_mount("phone", true)).unwrap();
        assert_eq!(stage.stage_gen(), 2);
        assert_eq!(
            stage.backend().started_urls.last().unwrap(),
            "fdsnui://stage-2.local/index.html"
        );
    }
}
