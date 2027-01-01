"use strict";
const test = require("node:test");
const assert = require("node:assert/strict");
const R = require("../runtime/reactive.js");

test("cell writes are equality-guarded and versioned", () => {
  const value = R.cell(1);
  value.set(1);
  assert.equal(value.version, 0);
  value.set(2);
  assert.equal(value.get(), 2);
  assert.equal(value.version, 1);
});

test("derived computations track dynamic dependencies", () => {
  const chooseLeft = R.cell(true), left = R.cell(10), right = R.cell(20);
  const selected = R.derive(() => chooseLeft.get() ? left.get() : right.get());
  const seen = [];
  const stop = R.effect(() => seen.push(selected.get()));
  left.set(11); chooseLeft.set(false); left.set(12); right.set(21);
  stop(); right.set(22);
  assert.deepEqual(seen, [10, 11, 20, 21]);
});

test("transactions publish one coherent snapshot", () => {
  const first = R.cell(1), second = R.cell(2);
  const total = R.derive(() => first.get() + second.get());
  const seen = [];
  const stop = R.effect(() => seen.push(total.get()));
  R.transaction(() => { first.set(10); second.set(20); });
  stop();
  assert.deepEqual(seen, [3, 30]);
});

test("multi-level derived graph is glitch-free across an atomic transaction", () => {
  const a = R.cell(1), b = R.cell(1);
  const doubled = R.derive(() => a.get() * 2);
  const tripled = R.derive(() => b.get() * 3);
  const total = R.derive(() => doubled.get() + tripled.get());
  const snapshots = [];
  const stop = R.effect(() => snapshots.push({
    doubled: doubled.get(),
    tripled: tripled.get(),
    total: total.get()
  }));

  R.transaction(() => {
    a.set(5);
    b.set(7);
  });
  stop();

  assert.deepEqual(snapshots, [
    { doubled: 2, tripled: 3, total: 5 },
    { doubled: 10, tripled: 21, total: 31 }
  ]);
});

test("failed outer transaction discards staged writes and leaves engine usable", () => {
  const value = R.cell(1);
  assert.throws(() => R.transaction(() => { value.set(2); throw new Error("abort"); }), /abort/);
  assert.equal(value.get(), 1);
  assert.equal(value.version, 0);
  value.set(3);
  assert.equal(value.get(), 3);
});

test("nested transactions join the outer write set", () => {
  const a = R.cell(1), b = R.cell(2);
  R.transaction(() => { a.set(3); R.transaction(() => b.set(4)); });
  assert.equal(a.get(), 3);
  assert.equal(b.get(), 4);
  assert.equal(a.version, 1);
  assert.equal(b.version, 1);
});

test("caught nested transaction errors do not create implicit savepoints", () => {
  const outer = R.cell(0), inner = R.cell(0), after = R.cell(0);
  R.transaction(() => {
    outer.set(1);
    try {
      R.transaction(() => { inner.set(2); throw new Error("inner abort"); });
    } catch (error) {
      assert.match(error.message, /inner abort/);
    }
    after.set(3);
  });
  assert.deepEqual([outer.get(), inner.get(), after.get()], [1, 2, 3]);
});

test("throwing equality cannot partially publish a transaction", () => {
  const a = R.cell(1);
  const b = R.cell(2, { equals: () => { throw new Error("bad equality"); } });
  assert.throws(() => R.transaction(() => { a.set(10); b.set(20); }), /bad equality/);
  assert.equal(a.get(), 1);
  assert.equal(b.get(), 2);
});

test("propagators establish their relation and rerun after input changes", () => {
  const a = R.cell(2), b = R.cell(3), sum = R.cell(0);
  let calls = 0;
  const p = R.propagator([a, b], (x, y) => { calls += 1; sum.set(x + y); });
  assert.equal(sum.get(), 5);
  a.set(4);
  assert.equal(sum.get(), 7);
  assert.equal(calls, 2);
  p.dispose(); b.set(8);
  assert.equal(sum.get(), 7);
  assert.equal(calls, 2);
});

test("failed propagations remain pending and recover on a later flush", () => {
  const input = R.cell(1), output = R.cell(0), unrelated = R.cell(0);
  let shouldFail = false, calls = 0;
  const p = R.propagator([input], value => {
    calls += 1;
    if (shouldFail) throw new Error("temporary propagation failure");
    output.set(value * 2);
  });
  assert.equal(output.get(), 2);

  shouldFail = true;
  assert.throws(() => input.set(2), /temporary propagation failure/);
  assert.equal(output.get(), 2);

  shouldFail = false;
  unrelated.set(1);
  assert.equal(output.get(), 4);
  assert.equal(calls, 3);
  p.dispose();
});

test("scope disposal releases cells and effects", () => {
  let source, observed = 0;
  const owner = R.scope(() => {
    source = R.cell(1);
    R.effect(() => { source.get(); observed += 1; });
  });
  assert.equal(observed, 1);
  source.set(2);
  assert.equal(observed, 2);
  owner.dispose();
  assert.equal(owner.disposed, true);
  assert.throws(() => source.get(), /disposed cell/);
  assert.throws(() => source.set(3), /disposed cell/);
});

test("scope initialization preserves the primary error when cleanup also fails", () => {
  const initializationError = new Error("initializer failed");
  let thrown;
  try {
    R.scope(() => {
      const child = R.scope(() => "child");
      child.own(() => { throw new Error("child cleanup failed"); });
      throw initializationError;
    });
  } catch (error) {
    thrown = error;
  }
  assert.ok(thrown);
  assert.match(thrown.message, /scope initialization failed/);
  assert.equal(thrown.cause, initializationError);
  assert.match(thrown.cleanupError.message, /scope disposal failed/);
  assert.match(thrown.cleanupError.message, /child cleanup failed/);
});

test("events preserve order and unsubscribe", () => {
  const clicks = R.event(), seen = [];
  const stop = clicks.subscribe(value => seen.push(value));
  clicks.emit("a"); stop(); clicks.emit("b");
  assert.deepEqual(seen, ["a"]);
});

test("derived equality suppresses downstream effects", () => {
  const source = R.cell(1), parity = R.derive(() => source.get() % 2), seen = [];
  const stop = R.effect(() => seen.push(parity.get()));
  source.set(3); source.set(4); stop();
  assert.deepEqual(seen, [1, 0]);
});

test("derived computations are owned by their creation scope", () => {
  let source, derived;
  const owner = R.scope(() => {
    source = R.cell(2);
    derived = R.derive(() => source.get() * 3);
    assert.equal(derived.get(), 6);
  });
  owner.dispose();
  assert.throws(() => derived.get(), /disposed computation/);
  assert.throws(() => source.get(), /disposed cell/);
});

test("failed computations release partially tracked dependencies", () => {
  const source = R.cell(0);
  let calls = 0;
  assert.throws(() => R.effect(() => {
    calls += 1;
    source.get();
    throw new Error("effect failed");
  }), /effect failed/);
  source.set(1);
  assert.equal(calls, 1);
});

test("disposing a propagator input disposes the propagator", () => {
  const input = R.cell(1), output = R.cell(0);
  let calls = 0;
  R.propagator([input], value => {
    calls += 1;
    output.set(value + 1);
  });
  assert.equal(output.get(), 2);
  input.dispose();
  assert.equal(calls, 1);
  assert.equal(output.get(), 2);
  assert.throws(() => input.get(), /disposed cell/);
});

test("a propagator that fails during initialization is detached", () => {
  const input = R.cell(1);
  let calls = 0;
  assert.throws(() => R.propagator([input], () => {
    calls += 1;
    throw new Error("propagator failed");
  }), /propagator failed/);
  input.set(2);
  assert.equal(calls, 1);
});

test("disposing a source cascades through derived values and effects", () => {
  const source = R.cell(1);
  const derived = R.derive(() => source.get() + 1);
  const seen = [];
  const stop = R.effect(() => seen.push(derived.get()));
  assert.deepEqual(seen, [2]);
  source.dispose();
  assert.deepEqual(seen, [2]);
  assert.throws(() => derived.get(), /disposed computation/);
  stop();
});

test("a failed derived recomputation can recover after a later source change", () => {
  const fail = R.cell(false), source = R.cell(1);
  const doubled = R.derive(() => {
    const value = source.get();
    if (fail.get()) throw new Error("temporary derived failure");
    return value * 2;
  });
  const seen = [];
  const stop = R.effect(() => seen.push(doubled.get()));
  assert.deepEqual(seen, [2]);
  assert.throws(() => fail.set(true), /temporary derived failure/);
  fail.set(false);
  stop();
  assert.deepEqual(seen, [2, 2]);
});

test("a failed effect keeps its dependency edges and can recover", () => {
  const enabled = R.cell(false), seen = [];
  const stop = R.effect(() => {
    const value = enabled.get();
    if (value) throw new Error("temporary effect failure");
    seen.push(value);
  });
  assert.throws(() => enabled.set(true), /temporary effect failure/);
  enabled.set(false);
  stop();
  assert.deepEqual(seen, [false, false]);
});

test("effects observe only after multi-hop propagators reach quiescence", () => {
  const source = R.cell(1), middle = R.cell(0), final = R.cell(0);
  const seen = [];
  const first = R.propagator([source], value => middle.set(value + 1));
  const second = R.propagator([middle], value => final.set(value + 1));
  const stop = R.effect(() => seen.push([middle.get(), final.get()]));
  source.set(10);
  stop(); first.dispose(); second.dispose();
  assert.deepEqual(seen, [[2, 3], [11, 12]]);
});

test("effect feedback is bounded by the propagation budget", () => {
  const counter = R.cell(0);
  assert.throws(() => R.effect(() => {
    counter.set(counter.get() + 1);
  }), /reactive propagation exceeded its round budget/);
  const before = counter.get();
  counter.set(before + 1);
  assert.equal(counter.get(), before + 1);
});

test("cyclic directional propagators stop at the deterministic budget", () => {
  const left = R.cell(0), right = R.cell(0);
  const forward = R.propagator([left], value => right.set(value + 1));
  assert.throws(() => R.propagator([right], value => left.set(value + 1)),
    /reactive propagation exceeded its round budget/);
  forward.dispose();
  const stable = R.cell(4);
  stable.set(5);
  assert.equal(stable.get(), 5);
});

test("behaviors sample current values and map without a second graph", () => {
  const count = R.behavior(2);
  const doubled = count.map(value => value * 2);
  assert.equal(count.sample(), 2);
  assert.equal(doubled.sample(), 4);
  count.set(3);
  assert.equal(doubled.sample(), 6);
  assert.throws(() => doubled.set(9), /derived behavior/);
  doubled.dispose();
  count.dispose();
});

test("behavior changes publish committed values once per transaction", () => {
  const value = R.behavior(0), seen = [];
  const stop = value.changes.subscribe(next => seen.push(next));
  R.transaction(() => {
    value.set(1);
    value.set(2);
    value.set(3);
  });
  value.set(4);
  stop();
  value.set(5);
  assert.deepEqual(seen, [3, 4]);
  value.dispose();
});

test("hold converts an event stream into a behavior", () => {
  const source = R.event();
  const current = R.hold(source, "idle");
  source.emit("loading");
  source.emit("ready");
  assert.equal(current.sample(), "ready");
  current.dispose();
  source.emit("disposed");
  assert.equal(current.disposed, true);
  assert.throws(() => current.sample(), /disposed behavior/);
});

test("combine derives a read-only behavior from two sources", () => {
  const left = R.behavior(2), right = R.behavior(5);
  const total = R.combine(left, right, (a, b) => a + b);
  assert.equal(total.sample(), 7);
  R.transaction(() => { left.set(10); right.set(20); });
  assert.equal(total.sample(), 30);
  total.dispose();
  left.dispose();
  right.dispose();
});
