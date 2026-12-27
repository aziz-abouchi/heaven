"use strict";

const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");

const root = path.resolve(__dirname, "..");
const source = fs.readFileSync(path.join(root, "src/platform/wasm32_freestanding.zig"), "utf8");
const manifest = JSON.parse(fs.readFileSync(path.join(root, "src/platform/wasm32_host_abi.json"), "utf8"));

assert.equal(manifest.abiVersion, 1, "host ABI version must be explicit");
assert.equal(manifest.pointerWidthBits, 32, "this inventory describes wasm32");
assert.equal(manifest.source, "src/platform/wasm32_freestanding.zig");

const declared = new Set();
const pattern = /(?:pub\s+)?extern(?:\s+"([^"]+)")?\s+fn\s+([A-Za-z0-9_]+)/g;
for (const match of source.matchAll(pattern)) declared.add(match[2]);

const entries = manifest.imports;
assert.ok(Array.isArray(entries) && entries.length > 0, "manifest imports must be non-empty");
const names = entries.map(entry => entry.name);
assert.equal(new Set(names).size, names.length, "duplicate host ABI entry");
assert.deepEqual([...names].sort(), [...declared].sort(), "host ABI inventory drifted from Zig extern declarations");

for (const entry of entries) {
  assert.ok(["env", "js", "link-time"].includes(entry.module), entry.name + ": invalid module/linkage");
  assert.ok(Array.isArray(entry.params), entry.name + ": params missing");
  assert.ok(typeof entry.result === "string" && entry.result.length > 0, entry.name + ": result missing");
  assert.ok(typeof entry.capability === "string" && entry.capability.length > 0, entry.name + ": capability missing");
  assert.ok(typeof entry.adapter === "string" && entry.adapter.length > 0, entry.name + ": adapter status missing");
  assert.ok(typeof entry.effect === "string" && entry.effect.length > 0, entry.name + ": effect classification missing");
}

const internal = entries.filter(entry => entry.module === "link-time");
assert.deepEqual(internal.map(entry => entry.name), ["wasm_entry_process_input"], "internal link symbols must not be mistaken for JS imports");

console.log("[wasm-host-abi] " + entries.length + " declarations inventoried; no drift");
