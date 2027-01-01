// Hab fine-grained reactive runtime. Browser-independent bootstrap adapter.
(function (root, factory) {
  const api = factory();
  if (typeof module === "object" && module.exports) module.exports = api;
  if (root) root.HabReactive = api;
})(typeof globalThis !== "undefined" ? globalThis : this, function () {
  "use strict";
  let active = null, activeScope = null, transactionDepth = 0, pendingWrites = null, flushing = false, nextSequence = 1;
  const derivedQueue = new Set(), effectQueue = new Set(), propagatorQueue = new Set();
  const MAX_PROPAGATION_ROUNDS = 1000;

  function own(dispose) {
    if (activeScope && !activeScope.disposed) activeScope.disposers.push(dispose);
    return dispose;
  }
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
    if (node.disposed) return;
    // Sets already deduplicate scheduling. Re-enqueue stale nodes after a
    // failed propagation attempt so a later source change can recover them.
    node.stale = true;
    if (node.running) node.rerun = true;
    if (node.kind === "derived") {
      if (node.subscribers.size) derivedQueue.add(node);
    } else if (node.kind === "effect") effectQueue.add(node);
  }
  function flush() {
    if (flushing || transactionDepth !== 0) return;
    flushing = true;
    try {
      let rounds = 0;
      while (effectQueue.size || derivedQueue.size || propagatorQueue.size) {
        // Drain directional propagation to quiescence before evaluating
        // derived observers or externally visible effects.
        while (propagatorQueue.size) {
          if (++rounds > MAX_PROPAGATION_ROUNDS) throw new Error("[hab] reactive propagation exceeded its round budget");
          const ps = Array.from(propagatorQueue).sort((a, b) => a.sequence - b.sequence);
          for (const p of ps) {
            propagatorQueue.delete(p);
            if (!p.disposed) {
              try {
                p.run();
              } catch (error) {
                // A failed propagation is not a successful delivery. Keep
                // the edge pending so a later flush can retry it; disposal
                // remains the only operation that permanently removes it.
                if (!p.disposed) propagatorQueue.add(p);
                throw error;
              }
            }
          }
        }
        // Derived dependencies also settle before effects observe the epoch.
        while (derivedQueue.size) {
          if (++rounds > MAX_PROPAGATION_ROUNDS) throw new Error("[hab] reactive propagation exceeded its round budget");
          const derived = Array.from(derivedQueue);
          for (const d of derived) {
            derivedQueue.delete(d);
            if (!d.disposed && d.stale) d.run();
          }
        }
        // Effect feedback is also budgeted: an effect that writes one of
        // its own dependencies must not create an unbounded synchronous loop.
        if (effectQueue.size && ++rounds > MAX_PROPAGATION_ROUNDS)
          throw new Error("[hab] reactive propagation exceeded its round budget");
        // Delete nodes individually: if an effect fails, unprocessed effects
        // remain queued for the next source change instead of being lost.
        const effects = Array.from(effectQueue);
        for (const e of effects) {
          effectQueue.delete(e);
          if (!e.disposed && e.stale) e.run();
        }
      }
    } finally { flushing = false; }
  }
  function commit(writes) {
    const changed = [];
    // Validate all equality checks before publishing any value.
    for (const [source, next] of writes) {
      if (source.disposed) throw new Error("[hab] transaction writes to a disposed cell");
      if (!source.equals(source.value, next)) changed.push([source, next]);
    }
    for (const [source, next] of changed) {
      source.value = next;
      source.version += 1;
    }
    for (const [source] of changed) {
      for (const subscriber of source.subscribers) invalidate(subscriber);
      for (const p of source.propagators) propagatorQueue.add(p);
    }
    flush();
  }
  function transaction(fn) {
    if (typeof fn !== "function") throw new TypeError("[hab] transaction expects a function");
    const outer = transactionDepth === 0;
    if (outer) pendingWrites = new Map();
    transactionDepth += 1;
    let result;
    try { result = fn(); }
    catch (error) {
      transactionDepth -= 1;
      if (outer) pendingWrites = null;
      throw error;
    }
    transactionDepth -= 1;
    // Commit is deliberately outside the callback catch. An observer error
    // must not decrement transactionDepth a second time.
    if (outer) {
      const writes = pendingWrites;
      pendingWrites = null;
      commit(writes);
    }
    return result;
  }
  function readCell(source) {
    if (source.disposed) throw new Error("[hab] read from disposed cell");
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
    const source = {
      kind: "cell", value: initial, version: 0, subscribers: new Set(), propagators: new Set(),
      equals: typeof opts.equals === "function" ? opts.equals : Object.is, disposed: false,
      get() { return readCell(this); },
      set(next) { return writeCell(this, next); },
      update(fn) {
        if (typeof fn !== "function") throw new TypeError("[hab] cell.update expects a function");
        return writeCell(this, fn(readCell(this)));
      },
      dispose() {
        if (this.disposed) return;
        this.disposed = true;
        // Dependents cannot remain valid when their source identity is gone.
        for (const subscriber of Array.from(this.subscribers)) subscriber.dispose();
        this.subscribers.clear();
        // A propagator cannot remain runnable after one of its input cells dies.
        for (const p of Array.from(this.propagators)) p.dispose();
        this.propagators.clear();
        flush();
      }
    };
    own(() => source.dispose());
    return source;
  }
  function computation(kind, fn, equals) {
    if (typeof fn !== "function") throw new TypeError("[hab] computation expects a function");
    return {
      kind, fn, equals: equals || Object.is, value: undefined, initialized: false,
      stale: true, failed: false, running: false, rerun: false, disposed: false,
      dependencies: new Set(), subscribers: new Set(),
      run() {
        if (this.disposed) return this.value;
        // Never re-enter a computation. A write to one of its dependencies
        // marks a deferred rerun, which is scheduled after the current value
        // has been committed.
        if (this.running) {
          this.rerun = true;
          this.stale = true;
          return this.value;
        }
        this.running = true;
        this.rerun = false;
        cleanup(this);
        const previous = active; active = this;
        let next;
        try { next = this.fn(); }
        catch (error) {
          this.failed = true; this.stale = true; this.running = false; this.rerun = false;
          throw error;
        } finally { active = previous; }
        let changed;
        try { changed = this.failed || !this.initialized || !this.equals(this.value, next); }
        catch (error) {
          this.failed = true; this.stale = true; this.running = false; this.rerun = false;
          throw error;
        }
        this.value = next; this.initialized = true; this.failed = false;
        const rerun = this.rerun;
        this.rerun = false;
        this.stale = rerun;
        this.running = false;
        if (changed) for (const subscriber of this.subscribers) {
          // A running observer that caused this lazy derived value to be
          // materialized already consumes the new value in its current run.
          if (subscriber === active && subscriber.running) continue;
          invalidate(subscriber);
        }
        if (rerun) {
          if (this.kind === "derived") {
            if (this.subscribers.size) derivedQueue.add(this);
          } else if (this.kind === "effect") effectQueue.add(this);
          flush();
        }
        return this.value;
      },
      get() {
        if (this.disposed) throw new Error("[hab] read from disposed computation");
        track(this);
        return this.stale ? this.run() : this.value;
      },
      dispose() {
        if (this.disposed) return;
        this.disposed = true; cleanup(this);
        // Disposing a derived value invalidates its entire dependent subgraph.
        for (const subscriber of Array.from(this.subscribers)) subscriber.dispose();
        this.subscribers.clear(); effectQueue.delete(this); derivedQueue.delete(this);
      }
    };
  }
  function derive(fn, options) {
    const opts = options || {};
    const node = computation("derived", fn, opts.equals);
    own(() => node.dispose());
    return node;
  }
  function effect(fn) {
    const node = computation("effect", fn);
    const dispose = own(() => node.dispose());
    try { node.run(); }
    catch (error) { node.dispose(); throw error; }
    return dispose;
  }
  function propagator(inputs, run) {
    if (!Array.isArray(inputs) || inputs.length === 0 || typeof run !== "function")
      throw new TypeError("[hab] propagator requires input cells and a function");
    for (const input of inputs)
      if (!input || input.kind !== "cell" || input.disposed) throw new TypeError("[hab] propagator inputs must be live cells");
    const p = {
      sequence: nextSequence++, disposed: false,
      run() { if (!this.disposed) transaction(() => run(...inputs.map(source => source.get()))); },
      dispose() {
        if (this.disposed) return;
        this.disposed = true;
        for (const input of inputs) input.propagators.delete(this);
        propagatorQueue.delete(this);
      }
    };
    for (const input of inputs) input.propagators.add(p);
    own(() => p.dispose());
    try { p.run(); }
    catch (error) { p.dispose(); throw error; }
    return p;
  }
  function event() {
    const listeners = new Set();
    return {
      emit(value) { transaction(() => { for (const listener of Array.from(listeners)) listener(value); }); },
      subscribe(listener) {
        if (typeof listener !== "function") throw new TypeError("[hab] event listener must be a function");
        listeners.add(listener);
        return own(() => listeners.delete(listener));
      },
      get subscriberCount() { return listeners.size; }
    };
  }

  // A Behavior is a time-varying value backed by the same Cell/Derived graph.
  // Its changes stream observes committed values, not intermediate writes.
  function makeBehavior(source, writable, disposeExtra) {
    const changes = event();
    let initialized = false, disposed = false;
    const stopChanges = effect(() => {
      const value = source.get();
      if (initialized) changes.emit(value);
      else initialized = true;
    });
    function ensureLive() {
      if (disposed) throw new Error("[hab] read from disposed behavior");
    }
    return Object.freeze({
      get disposed() { return disposed; },
      sample() { ensureLive(); return source.get(); },
      get() { ensureLive(); return source.get(); },
      set(value) {
        ensureLive();
        if (!writable) throw new Error("[hab] cannot write to a derived behavior");
        return source.set(value);
      },
      update(fn) {
        ensureLive();
        if (!writable) throw new Error("[hab] cannot update a derived behavior");
        if (typeof fn !== "function") throw new TypeError("[hab] behavior.update expects a function");
        return source.update(fn);
      },
      map(fn, options) {
        ensureLive();
        if (typeof fn !== "function") throw new TypeError("[hab] behavior.map expects a function");
        return makeBehavior(derive(() => fn(source.get()), options), false);
      },
      changes,
      dispose() {
        if (disposed) return;
        disposed = true;
        stopChanges();
        if (disposeExtra) disposeExtra();
        if (typeof source.dispose === "function") source.dispose();
      }
    });
  }
  function behavior(initial, options) {
    return makeBehavior(cell(initial, options), true);
  }
  function hold(stream, initial, options) {
    if (!stream || typeof stream.subscribe !== "function")
      throw new TypeError("[hab] hold expects an event stream");
    const source = cell(initial, options);
    const unsubscribe = stream.subscribe(value => source.set(value));
    return makeBehavior(source, true, unsubscribe);
  }
  function combine(left, right, fn, options) {
    if (!left || typeof left.sample !== "function" ||
        !right || typeof right.sample !== "function" || typeof fn !== "function")
      throw new TypeError("[hab] combine expects two behaviors and a function");
    return makeBehavior(derive(() => fn(left.sample(), right.sample()), options), false);
  }

  function disposeScope(current) {
    if (current.disposed) return;
    current.disposed = true;
    const errors = [];
    for (let i = current.disposers.length - 1; i >= 0; i--) {
      try { current.disposers[i](); } catch (error) { errors.push(error); }
    }
    current.disposers.length = 0;
    if (errors.length) throw new Error("[hab] scope disposal failed: " +
      errors.map(error => String(error && error.message || error)).join("; "));
  }
  function scope(fn) {
    if (typeof fn !== "function") throw new TypeError("[hab] scope expects a function");
    const parent = activeScope, current = { disposers: [], disposed: false, value: undefined };
    activeScope = current;
    try { current.value = fn(); }
    catch (error) {
      activeScope = parent;
      try { disposeScope(current); }
      catch (cleanupError) {
        // Preserve the initializer failure as the primary cause instead of
        // replacing it with a secondary resource-disposal failure.
        const combined = new Error("[hab] scope initialization failed and cleanup also failed");
        combined.cause = error;
        combined.cleanupError = cleanupError;
        throw combined;
      }
      throw error;
    }
    activeScope = parent;
    const handle = Object.freeze({
      value: current.value,
      get disposed() { return current.disposed; },
      run(callback) {
        if (current.disposed) throw new Error("[hab] run in disposed scope");
        if (typeof callback !== "function") throw new TypeError("[hab] scope.run expects a function");
        const previous = activeScope;
        activeScope = current;
        try { return callback(); } finally { activeScope = previous; }
      },
      own(dispose) {
        if (current.disposed) throw new Error("[hab] resource registered in disposed scope");
        if (typeof dispose !== "function") throw new TypeError("[hab] scope.own expects a disposer");
        current.disposers.push(dispose);
        return dispose;
      },
      dispose() { disposeScope(current); }
    });
    own(() => disposeScope(current));
    return handle;
  }
  return Object.freeze({ cell, derive, effect, event, behavior, hold, combine, propagator, transaction, scope });
});
