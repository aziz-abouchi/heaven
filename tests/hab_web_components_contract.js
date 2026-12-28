"use strict";

const assert = require("node:assert/strict");
const fs = require("node:fs");
const vm = require("node:vm");

const pending = [];
class FakeNode {
  constructor(name = "node", text = "") { this.name = name; this.textContent = text; this.children = []; }
  appendChild(node) { this.children.push(node); return node; }
  replaceChildren(...nodes) { this.children = nodes; }
  setAttribute(name, value) { (this.attributes ||= new Map()).set(name, value); }
  removeAttribute(name) { this.attributes?.delete(name); }
  addEventListener(type, listener) { (this.listeners ||= []).push([type, listener]); }
  removeEventListener(type, listener) { this.listeners = (this.listeners || []).filter(x => x[0] !== type || x[1] !== listener); }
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
  URL,
  customElements: {
    define(name, ctor) { if (registry.has(name)) throw new Error("duplicate"); registry.set(name, ctor); },
    get(name) { return registry.get(name); }
  },
  document: {
    createElement(name) { const Ctor = registry.get(name); if (!Ctor) throw new Error("unknown"); return new Ctor(); }
  }
};
const context = vm.createContext({ window });
vm.runInContext(fs.readFileSync("hab/runtime/reactive.js", "utf8"), context);
window.HabReactive = context.HabReactive;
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

class ReactiveElement extends api.HabElement {
  onConnect() { this.model = window.HabReactive.cell("first"); }
  render() { this.renderCount = (this.renderCount || 0) + 1; return new FakeNode("span"); }
  afterRender() { this.bindText(this.renderRoot.children[0], () => this.model.get()); }
}
api.define("hab-reactive", ReactiveElement);
const reactiveElement = api.create("hab-reactive");
reactiveElement.isConnected = true;
reactiveElement.connectedCallback();
pending.shift()();
assert.equal(reactiveElement.renderRoot.children[0].textContent, "first");
assert.equal(reactiveElement.renderCount, 1);
reactiveElement.model.set("second");
assert.equal(reactiveElement.renderRoot.children[0].textContent, "second");
assert.equal(reactiveElement.renderCount, 1, "cell updates must not replace the ShadowRoot");
reactiveElement.disconnectedCallback();
assert.equal(reactiveElement.model.disposed, true);
assert.throws(() => reactiveElement.model.get(), /disposed cell/);

class BindingElement extends api.HabElement {
  onConnect() { this.model = window.HabReactive.cell("alpha"); }
  render() {
    this.bindingNode = new FakeNode("input");
    return this.bindingNode;
  }
  afterRender() {
    this.bindProperty(this.bindingNode, "value", () => this.model.get());
    this.bindAttribute(this.bindingNode, "aria-label", () => this.model.get());
    this.listen(this.bindingNode, "click", () => this.model.set("clicked"));
  }
}
api.define("hab-binding-contract", BindingElement);
const bindingElement = api.create("hab-binding-contract");
bindingElement.isConnected = true;
bindingElement.connectedCallback();
pending.shift()();
const firstBindingNode = bindingElement.bindingNode;
assert.equal(firstBindingNode.value, "alpha");
assert.equal(firstBindingNode.attributes.get("aria-label"), "alpha");
bindingElement.model.set("beta");
assert.equal(firstBindingNode.value, "beta");
assert.equal(firstBindingNode.attributes.get("aria-label"), "beta");
assert.equal(firstBindingNode.listeners.length, 1);
firstBindingNode.listeners[0][1]();
assert.equal(bindingElement.model.get(), "clicked");
assert.equal(firstBindingNode.value, "clicked");
bindingElement.requestUpdate();
pending.shift()();
assert.equal(firstBindingNode.listeners.length, 0, "render replacement must dispose old listeners");
assert.equal(bindingElement.bindingNode.listeners.length, 1);
bindingElement.disconnectedCallback();
assert.equal(bindingElement.bindingNode.listeners.length, 0, "disconnect must dispose render listeners");
assert.equal(bindingElement.model.disposed, true);

class UrlElement extends api.HabElement {
  onConnect() { this.href = window.HabReactive.cell("https://example.test/path"); }
  render() { return new FakeNode("div"); }
  afterRender() {
    const link = new FakeNode("a");
    this.bindAttribute(link, "href", () => this.href.get());
    this.link = link;
  }
}
api.define("hab-url-test", UrlElement);
const urlElement = api.create("hab-url-test");
urlElement.isConnected = true;
urlElement.connectedCallback();
pending.shift()();
assert.equal(urlElement.link.attributes.get("href"), "https://example.test/path");
assert.throws(() => urlElement.href.set("javascript:alert(1)"), /unsafe URL scheme/);
assert.throws(() => urlElement.href.set("javascript:" + String.fromCharCode(10) + "alert(1)"),
  /control characters/);
assert.equal(urlElement.link.attributes.get("href"), "https://example.test/path");
assert.throws(() => urlElement.href.set("data:text/html,<script>alert(1)</script>"), /unsafe URL scheme/);
assert.throws(() => urlElement.bindAttribute(urlElement.link, "srcset", () => "javascript:alert(1)"),
  /unsafe or invalid attribute binding/);
assert.throws(() => urlElement.bindAttribute(urlElement.link, "archive", () => "https://example.test/a"),
  /unsafe or invalid attribute binding/);
urlElement.href.set("/relative/path");
assert.equal(urlElement.link.attributes.get("href"), "/relative/path");
urlElement.disconnectedCallback();

process.stdout.write("Hab Web Components adapter contract: OK\n");
