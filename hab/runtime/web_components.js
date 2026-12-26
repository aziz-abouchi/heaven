// Hab Web Components adapter. The component model remains in Heaven;
// this module only binds it to the browser's native Custom Elements contract.
(function (global) {
  "use strict";

  const definitions = new Map();

  class HabElement extends global.HTMLElement {
    #root;
    #connected = false;
    #pending = false;

    constructor() {
      super();
      this.#root = this.attachShadow({ mode: "open" });
    }

    connectedCallback() {
      this.#connected = true;
      if (typeof this.onConnect === "function") this.onConnect();
      this.requestUpdate();
    }

    disconnectedCallback() {
      this.#connected = false;
      if (typeof this.onDisconnect === "function") this.onDisconnect();
    }

    attributeChangedCallback(name, oldValue, newValue) {
      if (oldValue === newValue) return;
      if (typeof this.attributeChanged === "function") {
        this.attributeChanged(name, oldValue, newValue);
      }
      this.requestUpdate();
    }

    requestUpdate() {
      if (!this.#connected || this.#pending) return;
      this.#pending = true;
      global.queueMicrotask(() => {
        this.#pending = false;
        if (!this.#connected || !this.isConnected) return;
        const output = this.render();
        if (!(output instanceof global.Node)) {
          throw new TypeError("[hab] render() must return a DOM Node");
        }
        this.#root.replaceChildren(output);
        if (typeof this.afterRender === "function") this.afterRender(this.#root);
      });
    }

    // Subclasses return DOM nodes, never HTML strings. Text must be created
    // with document.createTextNode; attributes must pass the renderer policy.
    render() {
      throw new Error("[hab] HabElement.render() is abstract");
    }

    emit(type, detail) {
      if (typeof type !== "string" || !/^[a-z][a-z0-9-]*$/.test(type)) {
        throw new TypeError("[hab] invalid custom event name");
      }
      this.dispatchEvent(new global.CustomEvent(type, {
        detail,
        bubbles: true,
        composed: true,
      }));
    }

    get renderRoot() {
      return this.#root;
    }
  }

  function define(name, ElementClass) {
    if (typeof name !== "string" || !/^[a-z][a-z0-9]*-[a-z0-9-]+$/.test(name)) {
      throw new TypeError("[hab] custom element names must be lowercase and contain a hyphen");
    }
    if (typeof ElementClass !== "function" ||
        !(ElementClass.prototype instanceof HabElement)) {
      throw new TypeError("[hab] custom elements must extend HabElement");
    }
    if (definitions.has(name) || global.customElements.get(name)) {
      throw new Error("[hab] custom element already defined: " + name);
    }
    global.customElements.define(name, ElementClass);
    definitions.set(name, ElementClass);
    return ElementClass;
  }

  function create(name, properties, children) {
    if (!definitions.has(name)) throw new Error("[hab] unknown component: " + name);
    const element = global.document.createElement(name);
    if (properties != null) {
      for (const [key, value] of Object.entries(properties)) {
        if (key === "__proto__" || key === "prototype" || key === "constructor" ||
            key === "innerHTML" || key === "outerHTML" || key === "srcdoc" ||
            key === "style" || /^on/i.test(key)) {
          throw new TypeError("[hab] unsafe HTML properties are forbidden");
        }
        element[key] = value;
      }
    }
    if (children != null) {
      for (const child of children) {
        if (!(child instanceof global.Node)) {
          throw new TypeError("[hab] component children must be DOM Nodes");
        }
        element.appendChild(child);
      }
    }
    return element;
  }

  global.habComponents = Object.freeze({
    HabElement,
    define,
    create,
    get: (name) => definitions.get(name) || null,
    names: () => Array.from(definitions.keys()),
  });
})(window);
