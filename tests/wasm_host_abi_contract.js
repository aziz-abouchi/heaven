"use strict";

const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");

const root = path.resolve(__dirname, "..");
const manifest = JSON.parse(fs.readFileSync(path.join(root, "src/platform/wasm32_host_abi.json"), "utf8"));
const sourcePaths = [manifest.source, ...(manifest.additionalSources || [])];
const sources = sourcePaths.map(sourcePath => ({
  path: sourcePath,
  text: fs.readFileSync(path.join(root, sourcePath), "utf8"),
}));

const repl = fs.readFileSync(path.join(root, "src/vessel/public/repl.html"), "utf8");
const replFrame = fs.readFileSync(path.join(root, "src/vessel/public/repl-frame.html"), "utf8");
const wasmEntry = fs.readFileSync(path.join(root, "src/vessel/wasm_entry.zig"), "utf8");

assert.equal(manifest.abiVersion, 1, "host ABI version must be explicit");
assert.equal(manifest.pointerWidthBits, 32, "this inventory describes wasm32");
assert.equal(manifest.source, "src/platform/wasm32_freestanding.zig");

const declared = new Map();
const declarationSources = new Map();
const pattern = /(?:pub\s+)?extern(?:\s+"([^"]+)")?\s+fn\s+([A-Za-z0-9_]+)/g;
for (const source of sources) {
  for (const match of source.text.matchAll(pattern)) {
    const module = match[1] || "env";
    if (declared.has(match[2])) {
      assert.equal(declared.get(match[2]), module, "conflicting extern module for " + match[2]);
    }
    declared.set(match[2], module);
    declarationSources.set(match[2], source.path);
  }
}

const entries = manifest.imports;
assert.ok(Array.isArray(entries) && entries.length > 0, "manifest imports must be non-empty");
const names = entries.map(entry => entry.name);
assert.equal(new Set(names).size, names.length, "duplicate host ABI entry");
assert.deepEqual([...names].sort(), [...declared.keys()].sort(), "host ABI inventory drifted from all declared Zig extern sources");
assert.deepEqual([...new Set(sourcePaths)].sort(), [...sourcePaths].sort(), "duplicate ABI source path");

for (const entry of entries) {
  if (entry.hostAdapters) {
    const hosts = { "repl.html": repl, "repl-frame.html": replFrame };
    for (const [hostName, status] of Object.entries(entry.hostAdapters)) {
      assert.ok(hostName in hosts, entry.name + ": unknown audited host " + hostName);
      const property = new RegExp("\\b" + entry.name + "\\s*:");
      if (status === "explicit" || status === "stub") {
        assert.match(hosts[hostName], property, entry.name + ": declared adapter missing from " + hostName);
        if (status === "stub") {
          const noOp = new RegExp(entry.name + "\\s*:\\s*\\(\\)\\s*=>\\s*\\{\\s*\\}");
          assert.match(hosts[hostName], noOp, entry.name + ": stub status does not match no-op implementation");
        }
      } else if (status === "missing") {
        assert.doesNotMatch(hosts[hostName], property, entry.name + ": adapter unexpectedly appeared in " + hostName);
      } else {
        assert.fail(entry.name + ": invalid host adapter status " + status);
      }
    }
  }
  assert.ok(["env", "js", "link-time"].includes(entry.module), entry.name + ": invalid module/linkage");
  const expectedModule = entry.name === "wasm_entry_process_input" ? "link-time" : declared.get(entry.name);
  assert.equal(entry.module, expectedModule, entry.name + ": module mismatch");
  assert.ok(declarationSources.has(entry.name), entry.name + ": missing Zig source provenance");
  assert.ok(Array.isArray(entry.params), entry.name + ": params missing");
  assert.ok(typeof entry.result === "string" && entry.result.length > 0, entry.name + ": result missing");
  assert.ok(typeof entry.capability === "string" && entry.capability.length > 0, entry.name + ": capability missing");
  assert.ok(typeof entry.adapter === "string" && entry.adapter.length > 0, entry.name + ": adapter status missing");
  assert.ok(typeof entry.effect === "string" && entry.effect.length > 0, entry.name + ": effect classification missing");
  if (entry.authorization === "explicit-host-opt-in") {
    assert.ok(entry.capability.startsWith("network."), entry.name + ": opt-in capability must be network-scoped");
    assert.ok(typeof entry.notes === "string" && entry.notes.length > 0, entry.name + ": opt-in rationale missing");
    const optInGuard = /globalThis\.heavenHostCapabilities\?\.localLlmQuery\s*!==\s*true/;
    assert.match(repl, optInGuard, entry.name + ": REPL adapter must enforce host opt-in");
    assert.match(replFrame, optInGuard, entry.name + ": REPL-frame adapter must enforce host opt-in");
  }
  if (!entry.hostAdapters && (entry.adapter === "explicit-in-repl" || entry.adapter === "no-op-in-repl")) {
    const property = new RegExp("\\b" + entry.name + "\\s*:");
    assert.match(repl, property, entry.name + ": missing explicit REPL adapter");
    assert.match(replFrame, property, entry.name + ": missing explicit REPL-frame adapter");
  }
}

const internal = entries.filter(entry => entry.module === "link-time");
assert.deepEqual(internal.map(entry => entry.name), ["wasm_entry_process_input"], "internal link symbols must not be mistaken for JS imports");
assert.match(wasmEntry, /export\s+fn\s+wasm_entry_process_input\s*\(/, "link-time symbol must resolve to the WASM entry implementation");

console.log("[wasm-host-abi] " + entries.length + " declarations inventoried; no drift");
