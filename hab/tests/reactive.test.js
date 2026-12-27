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

test("transactions publish a coherent snapshot", () => {
  const first = R.cell(1), second = R.cell(2);
  const total = R.derive(() => first.get() + second.get());
  const seen = [];
  const stop = R.effect(() => seen.push(total.get()));
  R.transaction(() => { first.set(10); second.set(20); });
  stop();
  assert.deepEqual(seen, [3, 30]);
});

test("propagators run after input changes and update outputs", () => {
  const a = R.cell(2), b = R.cell(3), sum = R.cell(0);
  let calls = 0;
  const p = R.propagator([a, b], (x, y) => { calls += 1; sum.set(x + y); });
  a.set(4);
  assert.equal(sum.get(), 7);
  assert.equal(calls, 1);
  p.dispose(); b.set(8);
  assert.equal(sum.get(), 7);
  assert.equal(calls, 1);
});

test("events preserve order and unsubscribe", () => {
  const clicks = R.event(), seen = [];
  const stop = clicks.subscribe(value => seen.push(value));
  clicks.emit("a"); stop(); clicks.emit("b");
  assert.deepEqual(seen, ["a"]);
});
