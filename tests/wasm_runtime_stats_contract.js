'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');

const engine = fs.readFileSync('src/core/engine_expr.zig', 'utf8');
const wasm = fs.readFileSync('src/wasm/browser_entry.zig', 'utf8');

assert.match(engine, /pub fn formatRuntimeStats\(self: \*Engine, out: \[\]u8\)/);
assert.match(engine, /process_mem/);
assert.match(engine, /store_reserved_buffer_bytes/);
assert.match(engine, /var stats_buf: \[1024\]u8/);
assert.match(wasm, /var runtime_stats_buffer: \[1024\]u8/);
assert.match(wasm, /export fn refreshRuntimeStats\(\)/);
assert.match(wasm, /export fn getRuntimeStatsPtr\(\)/);
assert.match(wasm, /export fn getRuntimeStatsLen\(\)/);
assert.doesNotMatch(wasm, /vessel/i);
console.log('OK: bounded allocation-free runtime telemetry remains available through the generic WASM ABI');
