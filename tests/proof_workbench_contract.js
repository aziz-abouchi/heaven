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
assert.ok(workspace.includes("Objectifs resolus (non certifies)"));
assert.ok(workspace.includes("function explainClaim"));
assert.ok(workspace.includes("function markStale"));
assert.ok(workspace.includes("textContent"));
assert.doesNotMatch(workspace, /innerHTML/);
assert.ok(spec.includes("trusted kernel"));
assert.ok(spec.includes("does not expose a replayable proof term"));

function fakeNode() {
  return {
    textContent: "",
    hidden: false,
    dataset: {},
    listeners: [],
    addEventListener(type, callback) { this.listeners.push({type, callback}); },
    setAttribute() {},
    querySelectorAll() { return []; },
    querySelector() { return {setAttribute() {}}; }
  };
}
const ids = [
  "proof-workbench", "proof-status", "proof-claim", "proof-explanation",
  "proof-intuition", "proof-scope", "proof-formal-result",
  "proof-formal-limits", "proof-source", "proof-provenance",
  "proof-view-understand", "proof-view-formal", "proof-view-source",
  "proof-close", "editor"
];
const nodes = new Map(ids.map(id => [id, fakeNode()]));
const document = {getElementById(id) { return nodes.get(id) || null; }};
const window = {};
const context = {document, window, setTimeout: () => 1, clearTimeout() {}};
new vm.Script(workspace).runInNewContext(context);
const api = window.HeavenProofWorkbench;
api.begin({
  requestId: "proof-test-1",
  theorem: "add_zero",
  statement: "forall (n : Nat). add n zero = n",
  source: "theorem add_zero : forall (n : Nat). add n zero = n",
  commands: ["theorem studio_test : forall (n : Nat). add n zero = n"]
});
assert.ok(nodes.get("proof-intuition").textContent.includes("Quel que soit n"));
assert.ok(nodes.get("proof-intuition").textContent.includes("add n zero"));
api.complete({requestId: "proof-test-1", results: ["[PROOF_STATUS:solved]"]});
assert.equal(nodes.get("proof-status").textContent, "Objectifs resolus (non certifies)");
assert.ok(nodes.get("proof-explanation").textContent.includes("session tactique"));
const editorInput = nodes.get("editor").listeners.find(listener => listener.type === "input");
assert.ok(editorInput);
editorInput.callback();
assert.equal(nodes.get("proof-status").textContent, "Resultat obsolete");

api.begin({
  requestId: "proof-test-2",
  theorem: "reflexive",
  statement: "x = x",
  source: "theorem reflexive : x = x",
  commands: ["theorem studio_test_2 : x = x"]
});
api.complete({requestId: "proof-test-2", results: ["[PROOF_STATUS:kernel_certified]"]});
assert.equal(nodes.get("proof-status").textContent, "Certifie par le noyau");

console.log("formal proof workspace contract: ok");
