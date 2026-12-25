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
    wasm.init();
  }

  function writeInput(str) {
    const bytes = new TextEncoder().encode(str);
    const ptr = wasm.getInputPtr();
    new Uint8Array(memory.buffer, ptr, bytes.length).set(bytes);
    return bytes.length;
  }

  function readOutput() {
    const ptr = wasm.getOutputPtr();
    const len = wasm.getOutputLen();
    return new TextDecoder().decode(new Uint8Array(memory.buffer, ptr, len));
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
    const bytes = new TextEncoder().encode(line);
    const ptr = wasm.getInputPtr();
    new Uint8Array(memory.buffer, ptr, bytes.length).set(bytes);
    wasm.heavenEvalRaw(bytes.length);
    return readOutput();
  }

  let preludeLoaded = false;
  function ensurePrelude() {
    if (preludeLoaded) return;
    let ok = 0, fail = 0;
    for (const line of PRELUDE) {
      // "name = value" → defineH(name, value)
      const eq = line.indexOf(' = ');
      if (eq < 0) { fail++; continue; }
      const name = line.slice(0, eq).trim();
      const value = line.slice(eq + 3).trim();
      const r = defineH(name, value);
      if (r.startsWith('error')) { fail++; console.error('[hab] def FAILED:', line.slice(0,60), '→', r); }
      else { ok++; }
    }
    console.log('[hab] prelude:', ok, 'defs ok,', fail, 'failed');
    preludeLoaded = true;
  }

  function unquote(s) {
    const value = String(s).trim();
    if (value.length >= 2 && value[0] === '"' && value[value.length - 1] === '"') {
      try { return JSON.parse(value); } catch (_) { return value.slice(1, -1); }
    }
    return value;
  }

  function evalValue(source) {
    const value = evalH(source).trim();
    if (/^error\\b/i.test(value)) throw new Error(value);
    return value;
  }

  function toInt(value) {
    const n = Number.parseInt(String(value).trim(), 10);
    if (!Number.isSafeInteger(n)) throw new Error('Hab demo expected an integer state, got: ' + value);
    return n;
  }

  // This runtime adapter intentionally supports a safe HTML subset. Tree
  // text is always inserted with textContent; tags are never parsed as HTML.
  const SAFE_TAGS = new Set([
    'button', 'div', 'span', 'p', 'ul', 'ol', 'li', 'section', 'main',
    'header', 'footer', 'nav', 'strong', 'em', 'small', 'pre', 'code',
    'h1', 'h2', 'h3', 'label'
  ]);

  function renderTree(treeExpr, onActivate) {
    const isLeaf = evalValue(`(is_leaf ${treeExpr})`) === 'true';
    if (isLeaf) {
      const text = unquote(evalValue(`(tree_payload ${treeExpr})`));
      return document.createTextNode(text);
    }

    const tag = unquote(evalValue(`(tree_tag ${treeExpr})`));
    if (!SAFE_TAGS.has(tag)) throw new Error('Hab renderer rejected unsupported tag: ' + tag);

    const element = document.createElement(tag);
    let remaining = `(tree_payload ${treeExpr})`;
    let childCount = 0;
    while (evalValue(`(tree_is_nil ${remaining})`) !== 'true') {
      if (++childCount > 10000) throw new Error('Hab renderer child limit exceeded');
      const childExpr = `(tree_head ${remaining})`;
      element.appendChild(renderTree(childExpr, onActivate));
      remaining = `(tree_tail ${remaining})`;
    }

    if (tag === 'button') element.addEventListener('click', onActivate);
    return element;
  }

  async function mount(appName, rootSelector) {
    if (!wasm) await loadWasm();
    const root = document.querySelector(rootSelector);
    if (!root) { console.error('[hab] mount: root not found:', rootSelector); return; }
    ensurePrelude();
    let state = toInt(evalValue(`(${appName}_init 0)`));

    function draw() {
      const treeExpr = `(${appName}_view ${state})`;
      const tree = renderTree(treeExpr, () => {
        state = toInt(evalValue(`(apply_one (${appName} unit) ${state} "inc")`));
        draw();
      });
      root.replaceChildren(tree);
    }

    draw();
    console.log('[hab] mounted', appName, 'at', rootSelector, '(recursive safe-subset renderer)');
  }

  return { mount, evalH, defineH };
})();
