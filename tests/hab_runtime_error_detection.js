"use strict";

const assert = require("node:assert/strict");
const fs = require("node:fs");

const sourcePath = "hab/runtime/hab_runtime.js";
const servedPath = "src/vessel/public/hab/runtime/hab_runtime.js";
const source = fs.readFileSync(sourcePath, "utf8");
const served = fs.readFileSync(servedPath, "utf8");
const componentSourcePath = "hab/runtime/web_components.js";
const componentServedPath = "src/vessel/public/hab/runtime/web_components.js";
const componentSource = fs.readFileSync(componentSourcePath, "utf8");
const componentServed = fs.readFileSync(componentServedPath, "utf8");
const debugSource = fs.readFileSync("hab/runtime/debug.html", "utf8");
const debugServed = fs.readFileSync("src/vessel/public/hab/runtime/debug.html", "utf8");
const reactiveSource = fs.readFileSync("hab/runtime/reactive.js", "utf8");
const reactiveServed = fs.readFileSync("src/vessel/public/hab/runtime/reactive.js", "utf8");
const indexSource = fs.readFileSync("hab/runtime/index.html", "utf8");
const indexServed = fs.readFileSync("src/vessel/public/hab/runtime/index.html", "utf8");

// Browser-served runtime assets must not drift from maintained sources.
assert.equal(served, source, "Hab runtime copies must remain byte-for-byte identical");
assert.equal(componentServed, componentSource, "Hab Web Components copies must remain byte-for-byte identical");
assert.equal(debugServed, debugSource, "Hab debug entrypoint copies must remain byte-for-byte identical");
assert.equal(reactiveServed, reactiveSource, "Hab reactive runtime copies must remain byte-for-byte identical");
assert.equal(indexServed, indexSource, "Hab browser entrypoint copies must remain byte-for-byte identical");
assert.ok(indexSource.indexOf("reactive.js") < indexSource.indexOf("web_components.js"),
  "Hab reactive runtime must load before Web Components");
assert.equal((indexSource.split('<script src="/hab/runtime/reactive.js"></script>').length - 1), 1,
  "Hab reactive runtime must be loaded exactly once");
assert.equal((indexSource.split('<script src="/hab/runtime/web_components.js"></script>').length - 1), 1,
  "Hab Web Components runtime must be loaded exactly once");

// A double-escaped \\b matches a literal backslash and 'b', not a word boundary.
const expectedCheck = String.raw`if (/^error\b/i.test(r.trim()))`;
assert.ok(
  source.includes(expectedCheck),
  "Prelude error detection must use a single regex word-boundary escape",
);

const isErrorResult = /^error\b/i;
assert.equal(isErrorResult.test("error: definition failed"), true);
assert.equal(isErrorResult.test("ERROR: definition failed"), true);
assert.equal(isErrorResult.test("errorish: not an error prefix"), false);
assert.equal(isErrorResult.test("ok"), false);

process.stdout.write("Hab runtime mirror and prelude error detection: OK\n");

assert.ok(source.includes("function renderTree("), "Hab runtime must render trees recursively");
assert.ok(source.includes("root.replaceChildren(tree)"), "Hab renderer must replace nodes without HTML parsing");
assert.ok(!source.includes("root.innerHTML"), "Hab renderer must not parse HTML strings");
assert.ok(source.includes("window.habComponents.get(tag)"), "Hab renderer must allow registered Hab custom elements");

// Recursive rendering is an untrusted-input boundary: keep both depth and
// total-node budgets explicit so deeply nested or very wide trees fail closed.
assert.match(source, /const MAX_TREE_DEPTH = (?:[1-9][0-9]*)/);
assert.match(source, /const MAX_TREE_NODES = (?:[1-9][0-9]*)/);
assert.ok(
  source.includes("if (depth > MAX_TREE_DEPTH) throw new RangeError('[hab] tree depth limit exceeded');"),
  "Hab renderer must reject excessive nesting before descending",
);
assert.ok(
  source.includes("if (budget.nodes > MAX_TREE_NODES) throw new RangeError('[hab] tree node limit exceeded');"),
  "Hab renderer must reject excessive total node counts",
);
assert.ok(
  source.includes("renderTree(childExpr, onActivate, depth + 1, budget)"),
  "Hab renderer must share one node budget across recursive children",
);

assert.ok(source.includes("/^error\\b/i"), "Heaven evaluation errors must use a real word boundary");
