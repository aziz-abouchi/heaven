# Hab Reactive Engine

**Status: first JavaScript runtime prototype; not yet integrated with the Heaven compiler or the existing Web Components adapter.**

## 1. Objective

Hab specializes Heaven's reactive substrate for browser interfaces. It combines compile-time dependency extraction where possible with a fine-grained runtime fallback for dynamic dependencies. It does not require a Virtual DOM.

## 2. Runtime slice

hab/runtime/reactive.js currently prototypes:
- equality-guarded, versioned cells;
- derived computations with dynamic dependency tracking;
- effects with explicit disposal;
- nested write transactions that publish all staged cell values before invalidation;
- explicit event subscriptions;
- directional propagator callbacks scheduled from declared input cells;
- a bounded propagation loop that reports non-convergence.

This is a JavaScript bootstrap adapter, not the definitive semantics or a production-ready scheduler. Multidirectional domain narrowing, contribution provenance, retraction, async backpressure, QTT ownership, static compiler extraction and direct DOM bindings are not implemented by this slice.

## 3. Intended component model

Hab components keep their pure MVU init/update/view model. Cells are suitable for local fine-grained state and derived UI values. MVU remains useful for explicit state transitions and replayable application messages. The two models should interoperate through typed adapters rather than one replacing the other.

## 4. Web boundary

Custom Elements, Shadow DOM and Custom Events remain the browser-native boundary. DOM effects are explicit and scope-bound. Disconnection disposes component-owned subscriptions; reconnection may establish a fresh scope. Untrusted values must be written as text or validated properties, never concatenated into HTML.

## 5. Next gates

1. Integrate HabReactive into the Web Components lifecycle with per-instance scopes.
2. Replace whole-root rendering for scalar changes with targeted DOM bindings.
3. Add transaction/glitch tests using a real browser harness.
4. Add async cancellation and bounded queues.
5. Connect typed Heaven-generated bindings.
6. Implement multidirectional propagators only for domains with explicit merge, contradiction, provenance and retraction semantics.
