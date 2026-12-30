'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');

const engine = fs.readFileSync('src/core/engine_expr.zig', 'utf8');
const wasm = fs.readFileSync('src/vessel/wasm_entry.zig', 'utf8');

assert.match(engine, /pub const MAX_FUNCTION_PATTERN_ARITY: usize = 16;/);
assert.match(wasm, /const engine_expr = @import\("engine_expr"\);/);
assert.match(wasm, /var pat_ids: \[engine_expr\.MAX_FUNCTION_PATTERN_ARITY\]u32 = undefined;/);
assert.match(wasm, /if \(num_pats >= engine_expr\.MAX_FUNCTION_PATTERN_ARITY\)\s*\{\s*setOutput\("too many patterns"\);\s*return output_len;/);
assert.doesNotMatch(wasm, /if \(num_pats >= 8\) break;/);
assert.doesNotMatch(wasm, /pat_ids\[num_pats\] = h\.store\.(?:int|sym)\([^;]+\) catch 0;/);

assert.match(wasm, /h\\.registerClause\\(name, pat_ids\\[0\\.\\.num_pats\\], body_id\\) catch/);
assert.doesNotMatch(wasm, /\\/\\/h\\.engine\\.fns\\.register/);
assert.doesNotMatch(wasm, /h\\.env\\.put\\(sym, body_id\\) catch \\{\\};/);

console.log('OK: WASM definitions register clauses and reject overflow without truncation');
