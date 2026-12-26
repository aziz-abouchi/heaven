// hab/runtime/hab_runtime.js — runtime navigateur Hab (W1b v2, 2026-10-28)
// v2 : utilise heavenDefine pour les définitions (cmds.eval refuse
// les définitions : ArityMismatch). heavenEval pour les expressions.
window.hab = (function () {
  let wasm = null, memory = null;

  const COMPONENT_HVN = [
    // Data constructors (core/std/pair.hvn + list.hvn). Pas de FS
    // dans le wasm freestanding → on les redéfinit localement.
    // Sans ces data, `(pair ...)` / `(cons ...)` / `nil` échouent
    // avec UnknownSymbol (data constructors non déclarés).
    'data Pair a b = pair a b',
    'data List a = nil | cons a (List a)',
    '_pair_init (pair i _) = i',
    '_pair_update (pair _ (pair u _)) = u',
    '_pair_view (pair _ (pair _ v)) = v',
    'mk_component init update view = (pair init (pair update view))',
    'component_init comp = (_pair_init (force comp))',
    'component_update comp = (_pair_update (force comp))',
    'component_view comp = (_pair_view (force comp))',
    'apply_msgs comp state nil = state',
    'apply_msgs comp state (cons msg rest) = (apply_msgs comp ((component_update comp) state msg) rest)',
    'apply_one comp state msg = ((component_update comp) state msg)',
    'leaf text = (pair "leaf" text)',
    'node tag children = (pair tag children)',
    'tree_tag (pair t _) = t',
    'tree_payload (pair _ p) = p',
    'is_leaf (pair t _) = (= t "leaf")',
    'tree_is_nil nil = true',
    'tree_is_nil (cons _ _) = false',
    'tree_head (cons x _) = x',
    'tree_tail (cons _ rest) = rest',
  ];
  const COUNTER_HVN = [
    'counter_init _ = 0',
    'counter_update state msg = (if (= msg "inc") (+ state 1) (if (= msg "dec") (- state 1) state))',
    'counter_view state = (node "button" (cons (leaf (int_to_string state)) nil))',
    'counter _ = (mk_component counter_init counter_update counter_view)',
  ];
  const PRELUDE = COMPONENT_HVN.concat(COUNTER_HVN);

  async function loadWasm() {
    const r = await fetch('/heaven.wasm?t=' + Date.now());
    if (!r.ok) throw new Error(`[hab] WASM fetch failed: HTTP ${r.status}`);
    const bytes = await r.arrayBuffer();
    const result = await WebAssembly.instantiate(bytes, {
      env: new Proxy({}, {
        get: (_, prop) => (...args) => {
          const p = String(prop);
          if (p.includes('now') || p.includes('time')) return performance.now();
          if (p.includes('len') || p.includes('read_file')) return 0;
          return undefined;
        }
      })
    });
    wasm = result.instance.exports;
    memory = wasm.memory;
    if (!(memory instanceof WebAssembly.Memory)) {
      throw new Error('[hab] WASM module does not export linear memory');
    }
    for (const name of ['init', 'getInputPtr', 'getOutputPtr', 'getOutputLen', 'heavenEvalRaw']) {
      if (typeof wasm[name] !== 'function') {
        throw new Error(`[hab] WASM export missing: ${name}`);
      }
    }
    wasm.init();
  }

  // Validate every WASM memory range before constructing a typed view.
  // This turns malformed pointers/lengths into a controlled error instead
  // of relying on a RangeError whose origin is difficult to diagnose.
  function checkedBytes(ptr, len, label) {
    if (!Number.isSafeInteger(ptr) || !Number.isSafeInteger(len) || ptr < 0 || len < 0) {
      throw new RangeError(`[hab] invalid ${label} range: ptr=${ptr}, len=${len}`);
    }
    const end = ptr + len;
    if (!Number.isSafeInteger(end) || end > memory.buffer.byteLength) {
      throw new RangeError(`[hab] ${label} range exceeds WASM memory: ptr=${ptr}, len=${len}, memory=${memory.buffer.byteLength}`);
    }
    return new Uint8Array(memory.buffer, ptr, len);
  }

  function writeInput(str) {
    if (typeof str !== 'string') throw new TypeError('[hab] WASM input must be a string');
    const bytes = new TextEncoder().encode(str);
    const ptr = wasm.getInputPtr();
    checkedBytes(ptr, bytes.length, 'input').set(bytes);
    return bytes.length;
  }

  function readOutput() {
    const ptr = wasm.getOutputPtr();
    const len = wasm.getOutputLen();
    return new TextDecoder().decode(checkedBytes(ptr, len, 'output'));
  }

  // Expression : heavenEvalRaw (h.eval direct). cmds.eval route
  // mal les expressions qui appellent des fonctions user-defined
  // (counter_view, tree_tag, etc.) — bug du dispatch cmds.
  // heavenEvalRaw fait h.eval, comme --eval-file, qui marche.
  function evalH(src) {
    const len = writeInput(src);
    wasm.heavenEvalRaw(len);
    return readOutput();
  }

  // Définition : heavenEvalRaw("name = value"). cmds.define (via
  // heavenDefine) ne gère pas les patterns (counter_view state = ...),
  // seulement les symboles simples. heavenEvalRaw fait h.eval(line),
  // qui parse correctement "name args = body".
  function defineH(name, value) {
    const line = name + " = " + value;
    const len = writeInput(line);
    wasm.heavenEvalRaw(len);
    return readOutput();
  }

  let preludeLoaded = false;
  const preludeInstalled = new Set();
  function ensurePrelude() {
    if (preludeLoaded) return;
    let ok = 0, fail = 0;
    for (const line of PRELUDE) {
      if (preludeInstalled.has(line)) { ok++; continue; }
      // "name = value" → defineH(name, value)
      const eq = line.indexOf(' = ');
      if (eq < 0) { fail++; continue; }
      const name = line.slice(0, eq).trim();
      const value = line.slice(eq + 3).trim();
      const r = defineH(name, value);
      if (/^error\b/i.test(r.trim())) { fail++; console.error('[hab] def FAILED:', line.slice(0,60), '→', r); }
      else { ok++; preludeInstalled.add(line); }
    }
    console.log('[hab] prelude:', ok, 'defs ok,', fail, 'failed');
    if (fail !== 0) {
      throw new Error(`[hab] prelude initialization failed: ${fail}/${PRELUDE.length} definitions`);
    }
    preludeLoaded = true;
  }

  function unquote(s) {
    s = s.trim();
    return (s.length >= 2 && s[0] === '"' && s[s.length - 1] === '"') ? s.slice(1, -1) : s;
  }
  function toInt(s) {
    const value = String(s).trim();
    if (!/^-?(0|[1-9][0-9]*)$/.test(value)) {
      throw new TypeError(`[hab] expected an integer result, received: ${value}`);
    }
    const n = Number(value);
    if (!Number.isSafeInteger(n)) throw new RangeError(`[hab] integer result is outside JS safe range: ${value}`);
    return n;
  }

  function assertAppName(appName) {
    if (typeof appName !== 'string' || !/^[A-Za-z_][A-Za-z0-9_]*$/.test(appName)) {
      throw new TypeError('[hab] appName must be a Heaven identifier');
    }
  }

  const SAFE_TAGS = new Set([
    'button', 'div', 'span', 'p', 'ul', 'ol', 'li', 'section', 'main',
    'header', 'footer', 'nav', 'strong', 'em', 'small', 'pre', 'code',
    'h1', 'h2', 'h3', 'label', 'article'
  ]);
  const MAX_TREE_DEPTH = 128;
  const MAX_TREE_NODES = 10000;

  function evalValue(source) {
    const value = evalH(source).trim();
    if (/^error\\b/i.test(value)) throw new Error(`[hab] Heaven evaluation failed: ${value}`);
    return value;
  }

  function isHabCustomElement(tag) {
    return /^hab-[a-z0-9-]+$/.test(tag) &&
      !!(window.habComponents && window.habComponents.get(tag));
  }

  function renderTree(treeExpr, onActivate, depth, budget) {
    if (depth > MAX_TREE_DEPTH) throw new RangeError('[hab] tree depth limit exceeded');
    budget.nodes += 1;
    if (budget.nodes > MAX_TREE_NODES) throw new RangeError('[hab] tree node limit exceeded');

    if (evalValue(`(is_leaf ${treeExpr})`) === 'true') {
      return document.createTextNode(unquote(evalValue(`(tree_payload ${treeExpr})`)));
    }

    const tag = unquote(evalValue(`(tree_tag ${treeExpr})`));
    if (!SAFE_TAGS.has(tag) && !isHabCustomElement(tag)) {
      throw new TypeError(`[hab] unsupported or unsafe element tag: ${tag}`);
    }

    const element = document.createElement(tag);
    let remaining = `(tree_payload ${treeExpr})`;
    while (evalValue(`(tree_is_nil ${remaining})`) !== 'true') {
      const childExpr = `(tree_head ${remaining})`;
      element.appendChild(renderTree(childExpr, onActivate, depth + 1, budget));
      remaining = `(tree_tail ${remaining})`;
    }

    if (tag === 'button' && typeof onActivate === 'function') {
      element.addEventListener('click', onActivate);
    }
    return element;
  }

  function render(appName, state, onActivate) {
    ensurePrelude();
    return renderTree(`(${appName}_view ${state})`, onActivate, 0, { nodes: 0 });
  }

  async function mount(appName, rootSelector) {
    assertAppName(appName);
    if (typeof rootSelector !== 'string' || rootSelector.length === 0) {
      throw new TypeError('[hab] rootSelector must be a non-empty string');
    }
    if (!wasm) await loadWasm();
    const root = document.querySelector(rootSelector);
    if (!root) { console.error('[hab] mount: root not found:', rootSelector); return; }
    ensurePrelude();
    const state_raw = evalH(`(${appName}_init 0)`);
    let state = toInt(state_raw);

    function draw() {
      const tree = render(appName, state, () => {
        state = toInt(evalH(`(apply_one (${appName} unit) ${state} "inc")`));
        draw();
      });
      root.replaceChildren(tree);
    }
    draw();
    console.log('[hab] mounted', appName, 'at', rootSelector, '(recursive DOM renderer)');
  }

  return { mount, evalH, defineH };
})();
