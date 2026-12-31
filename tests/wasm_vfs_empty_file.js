"use strict";

const assert = require("node:assert/strict");
const fs = require("node:fs");
const path = require("node:path");
const test = require("node:test");
const vm = require("node:vm");

test("WASM VFS distinguishes empty files from missing paths", async () => {
  const source = fs.readFileSync(
    path.join(__dirname, "../src/vessel/public/vfs.js"),
    "utf8",
  );
  const files = new Map([
    ["/assets/empty.hvn", new Uint8Array(0)],
    ["/assets/one.hvn", new Uint8Array([0x41])],
  ]);
  const fakeFetch = async url => {
    if (url === "/assets/vfs_manifest.json") {
      return { ok: true, json: async () => ["empty.hvn", "one.hvn"] };
    }
    const data = files.get(url);
    if (!data) return { ok: false };
    return {
      ok: true,
      arrayBuffer: async () => data.slice().buffer,
    };
  };
  const window = { HEAVEN_VFS_DEBUG: false };
  vm.runInNewContext(source, {
    window,
    fetch: fakeFetch,
    console: { log() {}, warn() {} },
    TextDecoder,
    Uint8Array,
    Map,
  });

  await window.HeavenVFS.vfsInit("/assets");
  const memory = { buffer: new ArrayBuffer(256) };
  const imports = window.HeavenVFS.makeVfsImports(() => memory);
  const bytes = new Uint8Array(memory.buffer);
  const pathBytes = new TextEncoder();

  const emptyPath = pathBytes.encode("empty.hvn");
  bytes.set(emptyPath, 0);
  assert.equal(imports.js_vfs_read_file(0, emptyPath.length), 1);
  imports.js_vfs_copy_buffer(128, 0);

  const onePath = pathBytes.encode("one.hvn");
  bytes.set(onePath, 0);
  assert.equal(imports.js_vfs_read_file(0, onePath.length), 2);
  // Copying into WASM memory should use a view, not allocate an intermediate
  // Uint8Array via slice(). The destination write is the required copy.
  const originalSlice = Uint8Array.prototype.slice;
  Uint8Array.prototype.slice = function() {
    throw new Error("VFS copy must not allocate a slice");
  };
  try {
    imports.js_vfs_copy_buffer(128, 1);
  } finally {
    Uint8Array.prototype.slice = originalSlice;
  }
  assert.equal(bytes[128], 0x41);

  // If a successful read is interrupted before copy_buffer, a subsequent
  // missing-path read must invalidate its pending source rather than copying
  // stale bytes into the next caller's buffer.
  bytes.set(onePath, 0);
  assert.equal(imports.js_vfs_read_file(0, onePath.length), 2);
  const missingPath = pathBytes.encode("missing.hvn");
  bytes.set(missingPath, 0);
  assert.equal(imports.js_vfs_read_file(0, missingPath.length), 0);
  bytes[128] = 0x7f;
  imports.js_vfs_copy_buffer(128, 1);
  assert.equal(bytes[128], 0x7f);
});
