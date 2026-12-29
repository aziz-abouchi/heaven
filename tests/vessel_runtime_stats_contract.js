'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');

const engine = fs.readFileSync('src/core/engine_expr.zig', 'utf8');
const wasm = fs.readFileSync('src/vessel/wasm_entry.zig', 'utf8');
const repl = fs.readFileSync('src/vessel/public/repl-frame.html', 'utf8');
const panel = fs.readFileSync('src/vessel/public/process-frame.html', 'utf8');

assert.match(engine, /pub fn formatRuntimeStats\(self: \*Engine, out: \[\]u8\)/);
assert.match(engine, /process_mem/);
assert.match(engine, /store_reserved_buffer_bytes/);
assert.match(engine, /var stats_buf: \[1024\]u8/);
assert.match(wasm, /var runtime_stats_buffer: \[1024\]u8/);
assert.match(wasm, /export fn refreshRuntimeStats\(\)/);
assert.match(wasm, /export fn getRuntimeStatsPtr\(\)/);
assert.match(wasm, /export fn getRuntimeStatsLen\(\)/);
assert.match(repl, /new BroadcastChannel\('heaven-metrics'\)/);
assert.match(repl, /len > 1024/);
assert.match(repl, /fields\.every\(key => Number\.isSafeInteger\(stats\[key\]\)/);
assert.match(repl, /metricsChannel\.postMessage/);
assert.match(repl, /request-runtime-stats/);
assert.match(repl, /publishRuntimeStats\(\);/);
assert.match(panel, /request-runtime-stats/);
assert.match(panel, /function isCounter\(value\)/);
assert.match(panel, /processMemEl\.textContent/);
assert.match(panel, /buffersEl\.textContent/);
assert.match(panel, /textContent/);
console.log('OK: bounded allocation-free runtime telemetry is published and rendered safely');

assert.match(engine, /pub const RuntimeTelemetrySnapshot = struct/);
assert.match(engine, /pub fn runtimeTelemetrySnapshot\(self: \*Engine\) RuntimeTelemetrySnapshot/);
assert.match(engine, /host_rss_available: bool = false/);
assert.match(engine, /task_cpu_available: bool = false/);
assert.match(engine, /hardware_energy_available: bool = false/);
assert.match(engine, /runtime_telemetry_sequence \+\|= 1/);
