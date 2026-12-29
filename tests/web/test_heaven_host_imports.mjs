import test from 'node:test';
import assert from 'node:assert/strict';
import { readFile } from 'node:fs/promises';

const root = new URL('../../', import.meta.url);
const [manifestText, html] = await Promise.all([
    readFile(new URL('src/platform/wasm32_host_abi.json', root), 'utf8'),
    readFile(new URL('src/vessel/public/test.html', root), 'utf8')
]);
const manifest = JSON.parse(manifestText); // canonical ABI inventory, not inferred imports

function declaredNames(blockName) {
    const match = html.match(new RegExp('const ' + blockName + ' = \\{([\\s\\S]*?)\\n\\s*\\};'));
    assert.ok(match, 'missing explicit ' + blockName + ' import table');
    return new Set([...match[1].matchAll(/^\s*([A-Za-z0-9_]+)\s*:/gm)].map(item => item[1]));
}

test('browser test host tables explicitly cover the audited WASM ABI', () => {
    const env = declaredNames('env');
    const js = declaredNames('js');
    for (const entry of manifest.imports) {
        if (entry.module === 'env') assert.ok(env.has(entry.name), 'missing env adapter: ' + entry.name);
        if (entry.module === 'js') assert.ok(js.has(entry.name), 'missing js adapter: ' + entry.name);
    }
});

test('browser test loader rejects unlisted imports and has no permissive Proxy', () => {
    assert.match(html, /WebAssembly\.Module\.imports\(module\)/);
    assert.match(html, /Missing explicit WASM host adapters/);
    assert.match(html, /Unsupported WASM host capability invoked/);
    assert.doesNotMatch(html, /new Proxy\s*\(/);
});
