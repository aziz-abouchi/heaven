# Hab Reactive Engine

**Status:** JavaScript bootstrap runtime prototype with Node contract tests and a first Web Components lifecycle adapter. Not integrated with Heaven-generated bindings or a production browser build.

## Runtime currently present

hab/runtime/reactive.js prototypes equality-guarded versioned cells, dynamic dependency tracking, lazy derived values, effects, disposal, nested write transactions that join the outer write set (caught inner errors do not create implicit savepoints), atomic publication, deterministic registration-order scheduling that drains directional propagators to quiescence before derived observers and effects, initial propagator evaluation, events, subscription cleanup and scopes owning cells/derived/effects/propagators. Derived nodes are scope-owned, failed initial effects release partial dependency edges; recoverable derived/effect failures retain the dependencies needed for a later retry, and disposal cascades through dependent computations and directional propagators. The propagation budget also bounds synchronous effect feedback loops and cyclic directional propagator feedback. The separate Heaven library lib/heaven_knowledge.hvn contains a finite partial-information domain example; it is not integrated into this JavaScript runtime.

Run: node --test hab/tests/reactive.test.js. CI invokes this command; tests cover feedback and cycle budgets, atomic snapshots and a multi-level derived diamond graph to detect stale intermediate observations. A pass on the exact HEAD is required before claiming validation.

## Deliberate limitations

No runtime-integrated KnowledgeCell domains, multidirectional constraint solver, provenance/retraction, async backpressure, distributed cells, QTT enforcement or compiler static extraction. A bounded callback loop does not establish general glitch freedom.

## Component integration

Hab retains pure MVU init/update/view. Fine-grained cells serve local state and derived UI values; MVU remains useful for explicit transitions, replay and application messages. Typed adapters connect the two.

The Web Components adapter now creates a component scope on connection and a render scope for DOM bindings. It exposes bindText, bindProperty, bindAttribute and listen; the render scope is disposed before a replacement render and on disconnection. A fine-grained cell update can update a bound text node without rerendering or replacing the ShadowRoot. This is a contract prototype, not yet a production browser build. Untrusted values use text/property APIs, never HTML concatenation.

Custom Elements, Shadow DOM and Custom Events remain the browser-native boundary. No Virtual DOM is required.

## Verification gates

Add real-browser tests for disconnect/reconnect, cleanup, transaction snapshots, nested updates, event order, attribute/property reflection, focus retention and accessibility. The Node contract harness uses a simulated DOM and does not replace Chromium/Firefox/WebKit integration.
