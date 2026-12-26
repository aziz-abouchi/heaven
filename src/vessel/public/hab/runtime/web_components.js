// Hab Web Components adapter. Heaven owns component semantics; this module
// exposes the browser-native Custom Elements boundary.
(function (global) {
  "use strict";

  const definitions = new Map();
  const FORBIDDEN_PROPERTIES = new Set([
    "__proto__", "prototype", "constructor", "innerHTML", "outerHTML",
    "insertAdjacentHTML", "srcdoc", "style", "onload", "onclick"
  ]);

  class HabElement extends global.HTMLElement {
    #root;
    #connected = false;
    #pending = false;

    constructor() {
      super();
      this.#root = this.attachShadow({ mode: "open" });
      const declarations = this.constructor.properties || {};
      for (const [property, declaration] of Object.entries(declarations)) {
        const type = declaration.type || String;
        this[property] = Object.prototype.hasOwnProperty.call(declaration, "default")
          ? declaration.default
          : type === Boolean ? false : null;
      }
    }

    connectedCallback() {
      if (!this.#connected) {
        this.#connected = true;
        if (typeof this.onConnect === "function") this.onConnect();
      }
      this.requestUpdate();
    }

    disconnectedCallback() {
      if (!this.#connected) return;
      this.#connected = false;
      if (typeof this.onDisconnect === "function") this.onDisconnect();
    }

    attributeChangedCallback(name, oldValue, newValue) {
      if (oldValue === newValue) return;
      const declarations = this.constructor.properties || {};
      const entry = Object.entries(declarations).find(([property, declaration]) =>
        declaration.attribute !== false &&
        (declaration.attribute || property.replace(/[A-Z]/g, c => "-" + c.toLowerCase())) === name
      );
      if (entry) {
        const [property, declaration] = entry;
        const type = declaration.type || String;
        let value;
        if (newValue === null) {
          value = Object.prototype.hasOwnProperty.call(declaration, "default")
            ? declaration.default
            : type === Boolean ? false : null;
        } else if (type === Boolean) {
          value = true;
        } else if (type === Number) {
          value = Number(newValue);
          if (!Number.isFinite(value)) {
            throw new TypeError("[hab] invalid numeric attribute: " + name);
          }
        } else {
          value = newValue;
        }
        this[property] = value;
      }
      if (typeof this.attributeChanged === "function") {
        this.attributeChanged(name, oldValue, newValue);
      }
      this.requestUpdate();
    }

    static get observedAttributes() {
      return Object.entries(this.properties || {})
        .filter(([, declaration]) => declaration.attribute !== false)
        .map(([name, declaration]) => declaration.attribute || name.replace(/[A-Z]/g, c => "-" + c.toLowerCase()));
    }

    requestUpdate() {
      if (!this.#connected || this.#pending) return;
      this.#pending = true;
      global.queueMicrotask(() => {
        this.#pending = false;
        if (!this.#connected || !this.isConnected) return;
        try {
          const output = this.render();
          if (!(output instanceof global.Node)) {
            throw new TypeError("[hab] render() must return a DOM Node");
          }
          this.#root.replaceChildren(output);
          if (typeof this.afterRender === "function") this.afterRender(this.#root);
        } catch (error) {
          this.dispatchEvent(new global.CustomEvent("hab-render-error", {
            detail: { message: String(error && error.message || error) },
            bubbles: true,
            composed: true
          }));
        }
      });
    }

    render() {
      throw new Error("[hab] HabElement.render() is abstract");
    }

    emit(type, detail) {
      if (typeof type !== "string" || !/^[a-z][a-z0-9-]*$/.test(type)) {
        throw new TypeError("[hab] invalid custom event name");
      }
      this.dispatchEvent(new global.CustomEvent(type, {
        detail, bubbles: true, composed: true
      }));
    }

    get renderRoot() { return this.#root; }
  }

  function define(name, ElementClass) {
    if (typeof name !== "string" || !/^[a-z][a-z0-9]*-[a-z0-9-]+$/.test(name)) {
      throw new TypeError("[hab] custom element names must be lowercase and contain a hyphen");
    }
    if (typeof ElementClass !== "function" ||
        !(ElementClass.prototype instanceof HabElement)) {
      throw new TypeError("[hab] custom elements must extend HabElement");
    }
    const properties = ElementClass.properties || {};
    const observed = new Set();
    for (const [key, declaration] of Object.entries(properties)) {
      if (!/^[a-z][a-zA-Z0-9]*$/.test(key) || FORBIDDEN_PROPERTIES.has(key) ||
          /^on/i.test(key) || !declaration || typeof declaration !== "object" ||
          Array.isArray(declaration)) {
        throw new TypeError("[hab] invalid component property declaration: " + key);
      }
      if (declaration.type !== undefined &&
          ![String, Number, Boolean].includes(declaration.type)) {
        throw new TypeError("[hab] unsupported property type: " + key);
      }
      const propertyType = declaration.type || String;
      if (Object.prototype.hasOwnProperty.call(declaration, "default")) {
        const value = declaration.default;
        if (value !== null &&
            ((propertyType === String && typeof value !== "string") ||
             (propertyType === Number && !Number.isFinite(value)) ||
             (propertyType === Boolean && typeof value !== "boolean"))) {
          throw new TypeError("[hab] invalid default value type: " + key);
        }
      }
      if (declaration.attribute !== undefined &&
          declaration.attribute !== false &&
          (typeof declaration.attribute !== "string" ||
           !/^[a-z][a-z0-9-]*$/.test(declaration.attribute))) {
        throw new TypeError("[hab] invalid observed attribute name: " + key);
      }
      const attribute = declaration.attribute === false
        ? null
        : declaration.attribute || key.replace(/[A-Z]/g, c => "-" + c.toLowerCase());
      if (attribute !== null) {
        if (observed.has(attribute)) {
          throw new TypeError("[hab] duplicate observed attribute: " + attribute);
        }
        observed.add(attribute);
      }
    }
    if (definitions.has(name) || global.customElements.get(name)) {
      throw new Error("[hab] custom element already defined: " + name);
    }
    global.customElements.define(name, ElementClass);
    definitions.set(name, ElementClass);
    return ElementClass;
  }

  function create(name, properties, children) {
    const ElementClass = definitions.get(name);
    if (!ElementClass) throw new Error("[hab] unknown component: " + name);
    const element = global.document.createElement(name);
    if (properties != null) {
      if (typeof properties !== "object" || Array.isArray(properties)) {
        throw new TypeError("[hab] component properties must be an object");
      }
      const declarations = ElementClass.properties || {};
      for (const key of Reflect.ownKeys(properties)) {
        if (typeof key !== "string" || FORBIDDEN_PROPERTIES.has(key) || /^on/i.test(key)) {
          throw new TypeError("[hab] unsafe HTML properties are forbidden");
        }
        const descriptor = Object.getOwnPropertyDescriptor(properties, key);
        if (!descriptor || !Object.prototype.hasOwnProperty.call(descriptor, "value")) {
          throw new TypeError("[hab] accessor properties are forbidden: " + key);
        }
        if (!Object.prototype.hasOwnProperty.call(declarations, key)) {
          throw new TypeError("[hab] undeclared component property: " + key);
        }
        const declaration = declarations[key];
        const value = descriptor.value;
        const type = declaration.type || String;
        if (value !== null && type === Number && !Number.isFinite(value)) {
          throw new TypeError("[hab] numeric property must be finite: " + key);
        }
        if (value !== null && type === String && typeof value !== "string") {
          throw new TypeError("[hab] string property has wrong type: " + key);
        }
        if (value !== null && type === Boolean && typeof value !== "boolean") {
          throw new TypeError("[hab] boolean property has wrong type: " + key);
        }
        element[key] = value;
      }
    }
    if (children != null) {
      if (!Array.isArray(children)) throw new TypeError("[hab] component children must be an array");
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
    HabElement, define, create,
    get: name => definitions.get(name) || null,
    names: () => Array.from(definitions.keys())
  });
})(window);
