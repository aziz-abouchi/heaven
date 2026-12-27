# Hab Reactive Engine

**Status:** JavaScript bootstrap runtime prototype with Node contract tests. Not yet integrated with Heaven-generated bindings or the Web Components lifecycle.

## Runtime currently present

hab/runtime/reactive.js prototypes equality-guarded versioned cells, dynamic dependency tracking, lazy derived values, effects, disposal, nested write transactions, atomic publication, deterministic registration-order scheduling for directional propagators, initial propagator evaluation, events, subscription cleanup and scopes owning cells/effects/propagators.

Run: node --test hab/tests/reactive.test.js. CI invokes this command; a pass on the exact HEAD is required before claiming validation.

## Deliberate limitations

No multidirectional constraint solver, KnowledgeCell domains, provenance/retraction, async backpressure, distributed cells, QTT enforcement, compiler static extraction or direct DOM bindings. A bounded callback loop does not establish general glitch freedom.

## Component integration

Hab retains pure MVU init/update/view. Fine-grained cells serve local state and derived UI values; MVU remains useful for explicit transitions, replay and application messages. Typed adapters connect the two.

The next DOM adapter creates one reactive scope per connected component, binds each derived value to the smallest relevant DOM sink (text, property, attribute, class or event), disposes the scope on disconnection and creates a fresh one on reconnection. It never replaces the whole ShadowRoot for a scalar update. Untrusted values use text/property APIs, never HTML concatenation.

Custom Elements, Shadow DOM and Custom Events remain the browser-native boundary. No Virtual DOM is required.

## Verification gates

Add real-browser tests for disconnect/reconnect, cleanup, transaction snapshots, nested updates, event order, attribute/property reflection, focus retention and accessibility. DOM simulation does not replace Chromium/Firefox/WebKit integration.
