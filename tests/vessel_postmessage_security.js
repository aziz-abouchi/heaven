'use strict';
const assert = require('node:assert/strict');
const fs = require('node:fs');

const read = (path) => fs.readFileSync(path, 'utf8');
const repl = read('src/vessel/public/repl-frame.html');
const ide = read('src/vessel/public/ide.html');
const editor = read('src/vessel/public/editor-frame.html');

assert.match(repl, /e\.origin !== window\.location\.origin/);
assert.match(repl, /e\.source !== window\.parent/);
assert.match(repl, /line\.length > 4096/);
assert.match(repl, /bytes\.length > 4096/);
assert.match(ide, /e\.origin !== window\.location\.origin/);
assert.match(ide, /e\.source !== replFrame\.contentWindow/);
assert.match(editor, /e\.origin !== window\.location\.origin/);
assert.match(editor, /e\.source !== window\.parent/);

// Executable editor input must travel through the parent-owned iframe bridge,
// never through a same-origin BroadcastChannel visible to unrelated documents.
assert.match(editor, /type: 'editor-eval'/);
assert.doesNotMatch(editor, /new BroadcastChannel\\('heaven-swarm'\\)/);
assert.match(ide, /e\\.source === editorFrame\\.contentWindow/);
assert.match(ide, /data\\.type !== 'editor-eval'/);
assert.match(ide, /new TextEncoder\\(\\)\\.encode\\(data\\.code\\)\\.length > 4096/);
assert.match(ide, /postTo\\('repl-frame', \\{ type: 'eval', code: data\\.code \\}\\)/);
assert.doesNotMatch(repl, /case 'eval':/);

for (const [name, source] of [['repl', repl], ['ide', ide], ['editor', editor]]) {
  assert.doesNotMatch(source, /postMessage\([\s\S]{0,240}?,\s*['"]\*['"]\s*\)/,
    name + ' must not use wildcard postMessage target origins');
}
console.log('OK: Heaven iframe messages are source/origin-bound and REPL input is bounded');
