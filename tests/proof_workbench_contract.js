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

assert.ok(server.includes("id=editor-frame src=/editor-frame.html"));
assert.ok(server.includes("id=repl-frame src=/repl-frame.html"));
assert.ok(ide.includes('src="editor-frame.html" id="editor-frame"'));
assert.ok(ide.includes('src="repl-frame.html" id="repl-frame"'));
assert.ok(ide.includes("data.type === 'proof-result'"));
assert.ok(editor.includes("proof-workbench.js"));
assert.ok(editor.includes("proof-intuition"));
assert.ok(editor.includes("type:'proof-evaluate'"));
assert.ok(editor.includes("engineTheorem = 'studio_'"));
assert.ok(editor.includes("proofRequestSequence >= 64"));
assert.ok(editor.includes("statement.length > 2048"));
assert.ok(editor.includes("(simplify|eval|induction|rewrite)"));
assert.ok(editor.includes("theoremLineIndex"));
assert.ok(editor.includes("cursorLine"));
assert.ok(repl.includes("case 'proof-evaluate'"));
assert.ok(repl.includes("commands.length > 2"));
assert.ok(repl.includes("proofEvaluationCount >= 64"));
assert.ok(repl.includes("await wasmReadyPromise"));
assert.ok(repl.includes("localOnly:true"));
assert.ok(repl.includes("type:'proof-result'"));
new vm.Script(workspace, {filename: "proof-workbench.js"});
assert.ok(workspace.includes("kernel_certified"));
assert.ok(workspace.includes("canonically_equivalent"));
assert.ok(workspace.includes("Goals solved (not certified)"));
assert.ok(workspace.includes("function markStale"));
assert.ok(workspace.includes("function explainClaim"));
assert.ok(workspace.includes("Quel que soit"));
assert.ok(workspace.includes("textContent"));
assert.doesNotMatch(workspace, /innerHTML/);
assert.ok(spec.includes("trusted kernel"));
assert.ok(spec.includes("does not expose a replayable proof term"));

console.log("formal proof workspace contract: ok");
