"use strict";

const test = require("node:test");
const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");

const schemaPath = path.join(__dirname, "../docs/spec/schemas/hab-web-manifest-v1.schema.json");
const fixturePath = path.join(__dirname, "../docs/spec/examples/hab-web-manifest-v1.json");
const schema = JSON.parse(fs.readFileSync(schemaPath, "utf8"));
const fixture = JSON.parse(fs.readFileSync(fixturePath, "utf8"));

function safeArtifactPath(value) {
  return typeof value === "string" && value.length > 0 &&
    !value.startsWith("/") && !value.includes("\\") &&
    value.split("/").every(part => part && part !== "." && part !== "..");
}

function validateManifest(manifest) {
  const errors = [];
  if (manifest.schemaVersion !== "1" || manifest.target !== "hab_web") errors.push("version/target");
  if (!["module", "application", "component", "library", "worker"].includes(manifest.profile)) errors.push("profile");
  if (!manifest.compiler || manifest.compiler.name !== "heaven") errors.push("compiler");
  if (!manifest.runtime || manifest.runtime.name !== "hab") errors.push("runtime");
  if (!Array.isArray(manifest.modules) || !Array.isArray(manifest.assets)) errors.push("artifacts");
  if (!Array.isArray(manifest.externalImports) || !Array.isArray(manifest.capabilities) ||
      !Array.isArray(manifest.effects)) errors.push("capabilities/effects");
  if (!manifest.fidelity || !["types", "effects", "ownership", "roundTrip"].every(k =>
    ["Exact", "Normalized", "Partial", "Lossy"].includes(manifest.fidelity[k]))) errors.push("fidelity");
  if (typeof manifest.deterministic !== "boolean") errors.push("deterministic");

  const modules = new Map();
  const artifactPaths = new Set();
  for (const mod of manifest.modules || []) {
    if (!safeArtifactPath(mod.path)) errors.push("unsafe module path");
    if (artifactPaths.has(mod.path)) errors.push("duplicate artifact path");
    artifactPaths.add(mod.path);
    modules.set(mod.path, mod);
    if (!/^[a-f0-9]{64}$/.test(mod.sha256 || "")) errors.push("module digest");
  }
  if (!safeArtifactPath(manifest.entry) || !modules.has(manifest.entry)) errors.push("entry resolution");

  const external = new Map();
  for (const item of manifest.externalImports || []) {
    if (!item.specifier || !["bare", "url"].includes(item.kind) ||
        !/^sha256-[A-Za-z0-9+/]+={0,2}$/.test(item.integrity || "")) errors.push("external import integrity");
    external.set(item.specifier, item);
  }
  for (const mod of manifest.modules || []) {
    for (const specifier of mod.imports || []) {
      if (specifier.startsWith("./") || specifier.startsWith("../")) {
        const resolved = path.posix.normalize(path.posix.join(path.posix.dirname(mod.path), specifier));
        if (!safeArtifactPath(resolved) || !modules.has(resolved)) errors.push("unresolved local import");
      } else if (!external.has(specifier)) errors.push("undeclared external import");
    }
    if (mod.sourceMap && !safeArtifactPath(mod.sourceMap)) errors.push("unsafe source map path");
  }
  const assetPaths = new Set();
  for (const asset of manifest.assets || []) {
    if (!safeArtifactPath(asset.path) || artifactPaths.has(asset.path)) errors.push("asset path");
    artifactPaths.add(asset.path);
    assetPaths.add(asset.path);
    if (!/^[a-f0-9]{64}$/.test(asset.sha256 || "") || !Number.isSafeInteger(asset.bytes) || asset.bytes < 0) errors.push("asset integrity");
  }
  const sourceMaps = new Set(manifest.sourceMaps || []);
  for (const sourceMap of sourceMaps) {
    if (!safeArtifactPath(sourceMap) || !assetPaths.has(sourceMap)) errors.push("source map asset");
  }
  for (const mod of manifest.modules || []) {
    if (mod.sourceMap && (!sourceMaps.has(mod.sourceMap) || !assetPaths.has(mod.sourceMap))) errors.push("module source map reference");
  }
  const componentTags = new Set();
  for (const component of manifest.components || []) {
    if (componentTags.has(component.tag)) errors.push("duplicate component tag");
    componentTags.add(component.tag);
    const mod = modules.get(component.module);
    if (!/^[a-z][a-z0-9]*-[a-z0-9-]+$/.test(component.tag || "") ||
        !mod || !Array.isArray(mod.exports) || !mod.exports.includes(component.export)) errors.push("component export");
  }
  return errors;
}

test("Hab Web manifest schema and example are valid JSON with the expected version", () => {
  assert.equal(schema.$schema, "https://json-schema.org/draft/2020-12/schema");
  assert.equal(schema.$id, "urn:heaven:hab-web-manifest:1");
  assert.equal(schema.properties.target.const, "hab_web");
  assert.deepEqual(validateManifest(fixture), []);
});

test("manifest validator rejects path traversal and missing entry modules", () => {
  const invalid = JSON.parse(JSON.stringify(fixture));
  invalid.entry = "../outside.js";
  assert.ok(validateManifest(invalid).includes("entry resolution"));
});

test("manifest validator rejects duplicate module paths", () => {
  const invalid = JSON.parse(JSON.stringify(fixture));
  invalid.modules.push(JSON.parse(JSON.stringify(invalid.modules[0])));
  assert.ok(validateManifest(invalid).includes("duplicate artifact path"));
});

test("manifest validator rejects undeclared or unpinned external imports", () => {
  const invalid = JSON.parse(JSON.stringify(fixture));
  invalid.modules[0].imports.push("https://cdn.example.invalid/library.js");
  assert.ok(validateManifest(invalid).includes("undeclared external import"));
  invalid.externalImports.push({
    specifier: "https://cdn.example.invalid/library.js",
    kind: "url",
    integrity: ""
  });
  assert.ok(validateManifest(invalid).includes("external import integrity"));
});
