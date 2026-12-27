"use strict";

const assert = require("node:assert/strict");
const fs = require("node:fs");
const vm = require("node:vm");

const pending = [];
class FakeNode {
  constructor(name = "node", text = "") { this.name = name; this.textContent = text; this.children = []; }
  appendChild(node) { this.children.push(node); return node; }
  replaceChildren(...nodes) { this.children = nodes; }
}
class FakeCustomEvent {
  constructor(type, options) { this.type = type; Object.assign(this, options); }
}
class FakeHTMLElement extends FakeNode {
  constructor() { super("custom-element"); this.isConnected = false; this.listeners = []; }
  attachShadow() { this.shadow = new FakeNode("shadow"); return this.shadow; }
  dispatchEvent(event) { this.lastEvent = event; return true; }
}
const registry = new Map();
const window = {
  HTMLElement: FakeHTMLElement, Node: FakeNode, CustomEvent: FakeCustomEvent,
  queueMicrotask: fn => pending.push(fn),
  customElements: {
    define(name, ctor) { if (registry.has(name)) throw new Error("duplicate"); registry.set(name, ctor); },
    get(name) { return registry.get(name); }
  },
  document: {
    createElement(name) { const Ctor = registry.get(name); if (!Ctor) throw new Error("unknown"); return new Ctor(); }
  }
};
const context = vm.createContext({ window });
vm.runInContext(fs.readFileSync("hab/runtime/web_components.js", "utf8"), context);
const RealmTypes = vm.runInContext("({ String, Number, Boolean })", context);
const api = window.habComponents;
class CounterElement extends api.HabElement {
  static get properties() {
    return {
      value: { type: RealmTypes.String, default: "0" },
      amount: { type: RealmTypes.Number, attribute: "data-amount", default: 4 },
      active: { type: RealmTypes.Boolean, attribute: "is-active", default: false },
      ignored: { type: RealmTypes.String, attribute: false }
    };
  }
  onConnect() { this.connected = true; }
  onDisconnect() { this.disconnected = true; }
  render() { return new FakeNode("span", this.value || "0"); }
}
api.define("hab-counter", CounterElement);
class ImplicitStringElement extends api.HabElement {
  static get properties() { return { label: {} }; }
  render() { return new FakeNode("span", this.label || ""); }
}
api.define("hab-implicit-string", ImplicitStringElement);
assert.throws(
  () => api.create("hab-implicit-string", { label: 42 }),
  /\[hab\] string property has wrong type: label/
);
assert.equal(api.create("hab-implicit-string", { label: "ok" }).label, "ok");
assert.throws(
  () => api.create("hab-counter", { amount: "12" }),
  /\[hab\] number property has wrong type: amount/
);
assert.throws(
  () => api.create("hab-counter", { active: 1 }),
  /\[hab\] boolean property has wrong type: active/
);
const element = api.create("hab-counter", { value: "7" }, [new FakeNode("slot-child")]);
assert.equal(element.value, "7");
assert.equal(element.amount, 4);
assert.equal(element.active, false);
assert.equal(element.ignored, null);
assert.equal(element.children.length, 1);
assert.equal(
  Array.from(CounterElement.observedAttributes).join(","),
  "value,data-amount,is-active"
);
element.attributeChangedCallback("data-amount", null, "12.5");
assert.equal(element.amount, 12.5);
element.attributeChangedCallback("data-amount", "12.5", null);
assert.equal(element.amount, 4);
element.attributeChangedCallback("is-active", null, "");
assert.equal(element.active, true);
element.attributeChangedCallback("is-active", "", null);
assert.equal(element.active, false);
assert.throws(
  () => element.attributeChangedCallback("data-amount", null, "NaN"),
  /invalid numeric attribute/
);
assert.equal(element.amount, 4);
assert.throws(() => api.define("hab-duplicate-attributes", class extends api.HabElement {
  static get properties() {
    return {
      first: { type: RealmTypes.String, attribute: "shared-name" },
      second: { type: RealmTypes.String, attribute: "shared-name" }
    };
  }
}), /duplicate observed attribute/);
element.isConnected = true;
element.connectedCallback();
element.connectedCallback();
assert.equal(element.connected, true);
assert.equal(pending.length, 1);
pending.shift()();
assert.equal(element.shadow.children[0].textContent, "7");
element.value = "8";
assert.equal(pending.length, 1);
pending.shift()();
assert.equal(element.shadow.children[0].textContent, "8");
assert.throws(() => { element.amount = Infinity; }, /wrong type/);
element.emit("counter-change", { value: 8 });
assert.equal(element.lastEvent.type, "counter-change");
assert.equal(element.lastEvent.bubbles, true);
assert.equal(element.lastEvent.composed, true);
assert.throws(() => api.define("badname", CounterElement), /hyphen/);
assert.throws(() => api.create("unknown-widget"), /unknown component/);
assert.throws(() => api.create("hab-counter", { innerHTML: "<img>" }), /unsafe HTML/);
assert.throws(() => api.create("hab-counter", { onclick() {} }), /unsafe HTML/);
assert.throws(() => api.create("hab-counter", { undeclared: 1 }), /undeclared/);
assert.throws(() => api.create("hab-counter", { value: 3 }), /wrong type/);
assert.throws(() => api.create("hab-counter", Object.defineProperty({}, "value", { get() { throw Error("getter ran"); }, enumerable: true })), /accessor/);
assert.throws(() => api.create("hab-counter", null, ["not a node"]), /DOM Nodes/);
const bad = api.create("hab-counter", { value: "ok" });
bad.render = () => "<b>not a node</b>";
bad.isConnected = true;
bad.connectedCallback();
pending.shift()();
assert.equal(bad.lastEvent.type, "hab-render-error");
element.disconnectedCallback();
element.disconnectedCallback();
assert.equal(element.disconnected, true);
assert.equal(element.isConnected, true);

process.stdout.write("Hab Web Components adapter contract: OK\n");
