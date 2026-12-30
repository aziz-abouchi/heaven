"use strict";

const assert = require("node:assert/strict");
const fs = require("node:fs");
const vm = require("node:vm");

const read = path => fs.readFileSync(path, "utf8");
const server = read("core/http_server.hvn");
const ide = read("src/vessel/public/ide.html");
const editor = read("src/vessel/public/editor-frame.html");
const repl = read("src/vessel/public/repl-frame.html");
const workspace = read("src/vessel/public/proof-workbench.js");
const spec = read("docs/spec/_studio_formal_proof_workbench.md");

assert.match(server, /id=editor-frame src=\\/editor-frame\\.html/);
assert.match(server, /id=repl-frame src=\\/repl-frame\\.html/);
assert.match(ide, /src="editor-frame\\.html" id="editor-frame"/);
assert.match(ide, /src="repl-frame\\.html" id="repl-frame"/);
assert.match(ide, /data\\.type === 'proof-result'/);
assert.match(editor, /proof-workbench\\.js/);
assert.match(editor, /type:'proof-evaluate'/);
assert.match(editor, /engineTheorem = 'studio_'/);
assert.match(editor, /proofRequestSequence >= 64/);
assert.match(repl, /case 'proof-evaluate'/);
assert.match(repl, /commands\\.length > 2/);
assert.match(repl, /localOnly:true/);
assert.match(repl, /type:'proof-result'/);
new vm.Script(workspace, {filename: "proof-workbench.js"});
assert.match(workspace, /kernel_certified/);
assert.match(workspace, /canonically_equivalent/);
assert.match(workspace, /Goals solved \\(not certified\\)/);
assert.match(workspace, /function markStale/);
assert.match(workspace, /textContent/);
assert.doesNotMatch(workspace, /innerHTML/);
assert.match(spec, /trusted kernel/);
assert.match(spec, /does not expose a replayable proof term/);

console.log("formal proof workspace contract: ok");
