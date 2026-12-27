import assert from "node:assert/strict";
import { existsSync, readFileSync } from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const here = path.dirname(fileURLToPath(import.meta.url));
const root = path.resolve(here, "..");
const manifest = JSON.parse(readFileSync(path.join(root, "src/platform/wasm32_host_abi.json"), "utf8"));
assert.equal(manifest.abiVersion, 1);
assert.ok(typeof manifest.artifactPath === "string" && manifest.artifactPath.length > 0);

const artifactPath = path.join(root, manifest.artifactPath);
assert.ok(existsSync(artifactPath), "freestanding WASM artifact is missing: " + manifest.artifactPath);
const bytes = readFileSync(artifactPath);
const module = new WebAssembly.Module(bytes);
const actual = WebAssembly.Module.imports(module);

const expectedFunctions = new Map(
  manifest.imports
    .filter(entry => entry.module !== "link-time")
    .map(entry => [entry.module + "::" + entry.name, entry])
);
const declaredNonFunctions = new Set(
  (manifest.nonFunctionImports || []).map(entry => entry.module + "::" + entry.name + "::" + entry.kind)
);

const seen = new Set();
for (const item of actual) {
  const key = item.module + "::" + item.name;
  if (item.kind === "function") {
    assert.ok(expectedFunctions.has(key), "WASM artifact imports an unregistered host function: " + key);
    assert.ok(!seen.has(key), "duplicate WASM function import: " + key);
    seen.add(key);
  } else {
    const nonFunctionKey = key + "::" + item.kind;
    assert.ok(declaredNonFunctions.has(nonFunctionKey), "WASM artifact has an unregistered non-function import: " + nonFunctionKey);
  }
}

console.log("[wasm-host-abi-artifact] " + actual.length + " imports inspected; " +
  seen.size + " function imports matched the versioned inventory");
