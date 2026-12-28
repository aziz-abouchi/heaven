// Hab Web Components adapter. Heaven owns component semantics; this module
// exposes the browser-native Custom Elements boundary.
(function (global) {
  "use strict";

  const definitions = new Map();
  const propertyValues = new WeakMap();
  const BINDABLE_PROPERTIES = new Set(["value", "checked", "disabled", "hidden", "selected", "textContent", "title", "tabIndex"]);
  const FORBIDDEN_PROPERTIES = new Set([
    "__proto__", "prototype", "constructor", "innerHTML", "outerHTML",
    "insertAdjacentHTML", "srcdoc", "style", "onload", "onclick"
  ]);
  const URL_ATTRIBUTES = new Set([
    "href", "src", "action", "formaction", "poster", "cite",
    "data", "codebase", "manifest", "profile", "longdesc", "usemap", "background"
  ]);
  const UNSUPPORTED_MULTI_URL_ATTRIBUTES = new Set(["srcset", "archive", "ping"]);

  function validateBoundAttribute(name, value) {
    if (value == null || value === false || !URL_ATTRIBUTES.has(name)) return;
    const raw = String(value).trim();
    if (/[\\x00-\\x1f\\x7f]/.test(raw))
      throw new TypeError("[hab] URL attribute contains control characters: " + name);
    let parsed;
    try {
      parsed = new global.URL(raw, global.document.baseURI || "https://hab.invalid/");
    } catch {
      throw new TypeError("[hab] invalid URL attribute: " + name);
    }
    const allowed = name === "href" || name === "cite"
      ? new Set(["http:", "https:", "mailto:", "tel:"])
      : new Set(["http:", "https:"]);
    if (!allowed.has(parsed.protocol))
      throw new TypeError("[hab] unsafe URL scheme for attribute: " + name);
  }

  function validatePropertyValue(property, declaration, value) {
    const type = declaration.type || String;
    if (value !== null &&
        ((type === Number && !Number.isFinite(value)) ||
         (type === String && typeof value !== "string") ||
         (type === Boolean && typeof value !== "boolean"))) {
      const typeName = type === Number ? "number" :
        type === Boolean ? "boolean" : "string";
      throw new TypeError("[hab] " + typeName + " property has wrong type: " + property);
    }
  }

  class HabElement extends global.HTMLElement {
    #root;
    #connected = false;
    #pending = false;
    #reactiveScope = null;
    #renderScope = null;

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
        if (global.HabReactive) {
          this.#reactiveScope = global.HabReactive.scope(() => {
            if (typeof this.onConnect === "function") this.onConnect();
          });
        } else if (typeof this.onConnect === "function") this.onConnect();
      }
      this.requestUpdate();
    }

    disconnectedCallback() {
      if (!this.#connected) return;
      this.#connected = false;
      try {
        if (typeof this.onDisconnect === "function") this.onDisconnect();
      } finally {
        if (this.#renderScope) this.#renderScope.dispose();
        if (this.#reactiveScope) this.#reactiveScope.dispose();
        this.#renderScope = null;
        this.#reactiveScope = null;
      }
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
          if (this.#renderScope) this.#renderScope.dispose();
          this.#renderScope = null;
          const output = this.render();
          if (!(output instanceof global.Node)) {
            throw new TypeError("[hab] render() must return a DOM Node");
          }
          this.#root.replaceChildren(output);
          if (typeof this.afterRender === "function") {
            if (this.#reactiveScope && global.HabReactive) {
              this.#renderScope = global.HabReactive.scope(() => {});
              this.#renderScope.run(() => this.afterRender(this.#root));
            } else this.afterRender(this.#root);
          }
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


    bindText(node, read) {
      if (!(node instanceof global.Node) || typeof read !== "function")
        throw new TypeError("[hab] bindText expects a DOM Node and a reader");
      if (!this.#renderScope || !global.HabReactive)
        throw new Error("[hab] bindText requires an active reactive render scope");
      return this.#renderScope.run(() => global.HabReactive.effect(() => {
        const value = read();
        node.textContent = value == null ? "" : String(value);
      }));
    }

    bindProperty(node, property, read) {
      if (!(node instanceof global.Node) || !BINDABLE_PROPERTIES.has(property) ||
          FORBIDDEN_PROPERTIES.has(property) || typeof read !== "function")
        throw new TypeError("[hab] unsafe or invalid property binding");
      if (!this.#renderScope || !global.HabReactive)
        throw new Error("[hab] bindProperty requires an active reactive render scope");
      return this.#renderScope.run(() => global.HabReactive.effect(() => { node[property] = read(); }));
    }

    bindAttribute(node, name, read) {
      if (!(node instanceof global.Node) || typeof name !== "string" ||
          !/^[a-z][a-z0-9-]*$/.test(name) || /^on/.test(name) ||
          ["style", "srcdoc"].includes(name) || UNSUPPORTED_MULTI_URL_ATTRIBUTES.has(name) ||
          typeof read !== "function")
        throw new TypeError("[hab] unsafe or invalid attribute binding");
      if (!this.#renderScope || !global.HabReactive)
        throw new Error("[hab] bindAttribute requires an active reactive render scope");
      return this.#renderScope.run(() => global.HabReactive.effect(() => {
        const value = read();
        validateBoundAttribute(name, value);
        if (value == null || value === false) node.removeAttribute(name);
        else node.setAttribute(name, value === true ? "" : String(value));
      }));
    }

    listen(node, type, listener) {
      if (!(node instanceof global.Node) || typeof type !== "string" ||
          !/^[a-z][a-z0-9-]*$/.test(type) || typeof listener !== "function")
        throw new TypeError("[hab] invalid event listener binding");
      if (!this.#renderScope) throw new Error("[hab] listen requires an active render scope");
      node.addEventListener(type, listener);
      return this.#renderScope.own(() => node.removeEventListener(type, listener));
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
        validatePropertyValue(key, declaration, declaration.default);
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

      let prototype = ElementClass.prototype;
      while (prototype && prototype !== Object.prototype) {
        if (Object.prototype.hasOwnProperty.call(prototype, key)) {
          throw new TypeError("[hab] component property conflicts with a class member: " + key);
        }
        prototype = Object.getPrototypeOf(prototype);
      }
    }
    if (definitions.has(name) || global.customElements.get(name)) {
      throw new Error("[hab] custom element already defined: " + name);
    }

    for (const [key, declaration] of Object.entries(properties)) {
      Object.defineProperty(ElementClass.prototype, key, {
        configurable: false,
        enumerable: true,
        get() {
          const values = propertyValues.get(this);
          return values ? values[key] : undefined;
        },
        set(value) {
          validatePropertyValue(key, declaration, value);
          let values = propertyValues.get(this);
          if (!values) {
            values = Object.create(null);
            propertyValues.set(this, values);
          }
          if (Object.is(values[key], value)) return;
          values[key] = value;
          this.requestUpdate();
        }
      });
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
        validatePropertyValue(key, declarations[key], descriptor.value);
        element[key] = descriptor.value;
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
