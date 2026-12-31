'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');

const main = fs.readFileSync('src/main.zig', 'utf8');
const server = fs.readFileSync('core/http_server.hvn', 'utf8');
const filesystem = fs.readFileSync('stdlib/fs.hvn', 'utf8');
const build = fs.readFileSync('build.zig', 'utf8');

assert.doesNotMatch(main, /vessel|startVesselServer/i);
assert.doesNotMatch(server, /vessel|<iframe|repl-frame\.html|process-frame\.html/i);
assert.doesNotMatch(filesystem, /src\/vessel/i);
assert.match(filesystem, /hab\/public\//);
assert.ok(server.includes('clean_path == "/common.css"'));
assert.ok(server.includes('fs_read_public "common.css"'));
assert.ok(!server.includes('fs_read_public path'), 'arbitrary request paths must never reach filesystem reads');
assert.match(server, /h_repl_page/);
assert.match(server, /h_dashboard_page/);
assert.doesNotMatch(build, /src\/vessel\//);
assert.equal(fs.existsSync('src/vessel'), false, 'retired src/vessel tree must not exist');
assert.equal(fs.existsSync('src/wasm/browser_entry.zig'), true, 'generic WASM browser entry must remain');
console.log('OK: native Hab routes are independent of Vessel, iframe bridges and the retired asset tree');
