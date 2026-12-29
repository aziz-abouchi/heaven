import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const root = new URL('../../', import.meta.url);
const [main, heavenExpr, server] = await Promise.all([
    readFile(new URL('src/main.zig', root), 'utf8'),
    readFile(new URL('src/core/heaven_expr.zig', root), 'utf8'),
    readFile(new URL('core/http_server.hvn', root), 'utf8')
]);

test('the explicit HTTP entrypoint starts a dedicated Heaven runtime', () => {
    const start = main.indexOf('if (std.mem.eql(u8, args[1], "--http-serve") and args.len >= 3)');
    assert.notEqual(start, -1, 'missing --http-serve entrypoint');
    const end = main.indexOf('if (std.mem.eql(u8, args[1], "test")', start);
    assert.notEqual(end, -1, 'could not delimit --http-serve entrypoint');
    const entrypoint = main.slice(start, end);

    assert.match(entrypoint, /heaven_expr\.Heaven\.init\(allocator\)/);
    assert.match(entrypoint, /http_heaven\.runHttpServer\(port\)/);
    assert.doesNotMatch(entrypoint, /startVesselServer|vessel_lib/);
});

test('runHttpServer evaluates the Heaven HTTP server source', () => {
    const start = heavenExpr.indexOf('pub fn runHttpServer(');
    assert.notEqual(start, -1, 'missing Heaven.runHttpServer');
    const end = heavenExpr.indexOf('\n    pub fn ', start + 1);
    const method = heavenExpr.slice(start, end === -1 ? undefined : end);

    assert.match(method, /core\/http_server\.hvn/);
    assert.match(method, /hvn_http_serve_v2/);
    assert.doesNotMatch(method, /vessel_lib|startVesselServer/);
});

test('the native server uses Heaven TCP and HTTP modules', () => {
    assert.match(server, /import "stdlib\/net\/http\.hvn"/);
    assert.match(server, /import "stdlib\/net\/tcp\.hvn"/);
    assert.match(server, /net_listen/);
    assert.match(server, /net_accept/);
    assert.match(server, /net_read/);
    assert.match(server, /net_write/);
    assert.match(server, /net_close/);
});
