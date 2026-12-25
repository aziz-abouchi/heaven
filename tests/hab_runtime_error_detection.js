"use strict";

const assert = require("node:assert/strict");
const fs = require("node:fs");

const sourcePath = "hab/runtime/hab_runtime.js";
const servedPath = "src/vessel/public/hab/runtime/hab_runtime.js";
const source = fs.readFileSync(sourcePath, "utf8");
const served = fs.readFileSync(servedPath, "utf8");

// The browser-served copy must not drift from the maintained source.
assert.equal(served, source, "Hab runtime copies must remain byte-for-byte identical");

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

process.stdout.write("Hab runtime mirror and prelude error detection: OK\\n");
