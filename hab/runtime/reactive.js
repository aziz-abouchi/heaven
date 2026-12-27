// Hab fine-grained reactive runtime.
// Browser-independent core. DOM and Web Components are adapters, not dependencies.
(function (root, factory) {
  const api = factory();
  if (typeof module === "object" && module.exports) module.exports = api;
  if (root) root.HabReactive = api;
})(typeof globalThis !== "undefined" ? globalThis : this, function () {
  "use strict";
  let active = null, transactionDepth = 0, pendingWrites = null, flushing = false;
  const effectQueue = new Set(), propagatorQueue = new Set();
  const MAX_PROPAGATION_ROUNDS = 1000;

  function track(source) {
    if (!active || active.disposed || active.dependencies.has(source)) return;
    active.dependencies.add(source);
    source.subscribers.add(active);
  }
  function cleanup(node) {
    for (const dependency of node.dependencies) dependency.subscribers.delete(node);
    node.dependencies.clear();
  }
  function invalidate(node) {
    if (node.disposed || node.stale) return;
    node.stale = true;
    for (const subscriber of node.subscribers) invalidate(subscriber);
    if (node.kind === "effect") effectQueue.add(node);
  }
  function flush() {
    if (flushing || transactionDepth !== 0) return;
    flushing = true;
    try {
      let rounds = 0;
      while (effectQueue.size || propagatorQueue.size) {
        if (++rounds > MAX_PROPAGATION_ROUNDS) throw new Error("[hab] reactive propagation did not converge");
        const propagators = Array.from(propagatorQueue);
        propagatorQueue.clear();
        for (const p of propagators) if (!p.disposed) p.run();
        const effects = Array.from(effectQueue);
        effectQueue.clear();
        for (const e of effects) if (!e.disposed && e.stale) e.run();
      }
    } finally { flushing = false; }
  }
  function commit(writes) {
    const changed = [];
    for (const [source, next] of writes) {
      if (!source.equals(source.value, next)) {
        source.value = next;
        source.version += 1;
        changed.push(source);
      }
    }
    // Publish the complete write set before invalidating any observer.
    for (const source of changed) {
      for (const subscriber of source.subscribers) invalidate(subscriber);
      for (const p of source.propagators) propagatorQueue.add(p);
    }
    flush();
  }
  function transaction(fn) {
    const outer = transactionDepth === 0;
    if (outer) pendingWrites = new Map();
    transactionDepth += 1;
    try {
      const result = fn();
      transactionDepth -= 1;
      if (outer) { const writes = pendingWrites; pendingWrites = null; commit(writes); }
      return result;
    } catch (error) {
      transactionDepth -= 1;
      if (outer) pendingWrites = null;
      throw error;
    }
  }
  function readCell(source) {
    track(source);
    if (transactionDepth && pendingWrites && pendingWrites.has(source)) return pendingWrites.get(source);
    return source.value;
  }
  function writeCell(source, next) {
    if (source.disposed) throw new Error("[hab] write to disposed cell");
    if (transactionDepth) pendingWrites.set(source, next);
    else commit(new Map([[source, next]]));
    return next;
  }
  function cell(initial, options) {
    const opts = options || {};
    return {
      kind: "cell", value: initial, version: 0, subscribers: new Set(),
      propagators: new Set(), equals: typeof opts.equals === "function" ? opts.equals : Object.is,
      disposed: false,
      get() { return readCell(this); },
      set(next) { return writeCell(this, next); },
      update(fn) { return writeCell(this, fn(readCell(this))); },
      dispose() { this.disposed = true; this.subscribers.clear(); this.propagators.clear(); }
    };
  }
  function computation(kind, fn, equals) {
    return {
      kind, fn, equals: equals || Object.is, value: undefined, initialized: false,
      stale: true, disposed: false, dependencies: new Set(), subscribers: new Set(),
      run() {
        if (this.disposed) return this.value;
        cleanup(this);
        const previous = active; active = this;
        let next;
        try { next = this.fn(); } finally { active = previous; }
        const changed = !this.initialized || !this.equals(this.value, next);
        this.value = next; this.initialized = true; this.stale = false;
        if (changed) for (const subscriber of this.subscribers) invalidate(subscriber);
        return this.value;
      },
      get() { track(this); return this.stale ? this.run() : this.value; },
      dispose() {
        this.disposed = true; cleanup(this);
        for (const subscriber of this.subscribers) invalidate(subscriber);
        this.subscribers.clear(); effectQueue.delete(this);
      }
    };
  }
  function derive(fn, options) {
    const opts = options || {};
    return computation("derived", fn, opts.equals);
  }
  function effect(fn) {
    const node = computation("effect", fn);
    node.run();
    return () => node.dispose();
  }
  // Directional first-slice propagator. Multidirectional domain narrowing,
  // provenance and retraction require a separate typed contract.
  function propagator(inputs, run) {
    if (!Array.isArray(inputs) || inputs.length === 0 || typeof run !== "function")
      throw new TypeError("[hab] propagator requires input cells and a function");
    for (const input of inputs)
      if (!input || input.kind !== "cell") throw new TypeError("[hab] propagator inputs must be cells");
    const p = {
      disposed: false,
      run() { if (!this.disposed) transaction(() => run(...inputs.map(source => source.get()))); },
      dispose() {
        this.disposed = true;
        for (const input of inputs) input.propagators.delete(this);
        propagatorQueue.delete(this);
      }
    };
    for (const input of inputs) input.propagators.add(p);
    return p;
  }
  function event() {
    const listeners = new Set();
    return {
      emit(value) { transaction(() => { for (const listener of Array.from(listeners)) listener(value); }); },
      subscribe(listener) {
        if (typeof listener !== "function") throw new TypeError("[hab] event listener must be a function");
        listeners.add(listener); return () => listeners.delete(listener);
      },
      get subscriberCount() { return listeners.size; }
    };
  }
  return Object.freeze({ cell, derive, effect, event, propagator, transaction });
});
