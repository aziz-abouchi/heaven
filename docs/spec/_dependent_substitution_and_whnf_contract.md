# Dependent substitution and weak-head reduction contract

Status: implementation contract for the AST/Core type checker. This document does **not** claim a complete or independently trusted dependent-type kernel.

## Core term fragment

The current checker operates on the primitive expression nodes:

- literals and symbols;
- n-ary application;
- unary lambdas (multi-parameter source lambdas are curried by the Store);
- named binders;
- \`Pi\` and \`Sigma\` applications whose first argument is a named binder;
- \`let\` and \`letrec\`;
- binary-sided Core relations.

An extension node that is not explicitly handled by the substitution/free-variable traversal must fail with \`ExtensionNotLowered\`. Returning the original node would silently leave free occurrences unsubstituted and is not an acceptable fallback for dependent typing.

## Scope rules

For a dependent function or pair type:

\`\`\`text
Pi   (bind x A) B
Sigma(bind x A) B
\`\`\`

the binder \`x\` scopes over \`B\`, but **not** over its own domain \`A\`.

The same distinction applies to named let:

\`\`\`text
let x = value in body
\`\`\`

The name scopes over \`body\`, not over \`value\`.

For recursive let, the name scopes over both the recursive value and the body.

A lambda binder scopes over its body. A relation has no binders; substitution traverses both argument spans.

## Capture-avoiding substitution

The operation \`substVar(e, x, s)\` replaces free occurrences of \`x\` in \`e\` with \`s\`.

For a binder \`b\` that binds \`y\`:

1. Substitute in the binder's out-of-scope domain/value where the syntax requires it.
2. If \`y = x\`, do not substitute in the body.
3. Otherwise, if \`y\` occurs free in \`s\`, alpha-rename the bound occurrences of \`y\` to a fresh symbol.
4. Substitute \`x\` in the renamed body.

For \`Pi\` and \`Sigma\`, step 1 applies to the domain and steps 2-4 apply only to the codomain. Fresh names are generated from a reserved internal prefix and checked against the interner.

## Weak-head beta reduction

The Store represents a multi-parameter lambda by nested unary lambdas. Therefore an application with arguments \`[a1, ..., an]\` is reduced left-to-right:

\`\`\`text
((lambda x. lambda y. body) a) b
  -> (lambda y. body[x := a]) b
  -> body[x := a, y := b]
\`\`\`

The reducer uses the same capture-avoiding substitution operation as dependent application. If the current head is not a lambda, it preserves the entire remaining argument suffix; it must not discard arguments.

WHNF does not normalize under lambdas or recursively normalize all arguments. It is not a strong normalizer and does not by itself establish decidable conversion.

## Equality and formation

- \`Pi\` and \`Sigma\` compare their domains and compare codomains modulo alpha-equivalence of their binders.
- Formation of \`Sigma\` uses the same dependent universe calculation as \`Pi\`: infer the domain sort, extend the context with the bound variable at the domain type, infer the codomain sort, and take their maximum under the current universe convention.

This is a scoped implementation step, not a proof of universe consistency or cumulativity.

## Required regression coverage

The test suite should retain cases for:

- curried application and each argument's corresponding domain;
- beta reduction with multiple arguments;
- preservation of arguments when the head is not reducible;
- capture avoidance under lambda, \`Pi\`, \`Sigma\`, and \`let\`;
- the fact that a \`Pi\`/\`Sigma\` binder does not scope over its domain;
- alpha-equivalence of dependent \`Pi\` and \`Sigma\` types;
- traversal of both sides of relations;
- explicit rejection of unsupported extension nodes.

## Trust boundary and remaining work

The current AST TypeChecker is not the trusted kernel. The following remain separate obligations:

- a canonical Core term grammar independent of frontend extensions;
- complete substitution and renaming lemmas;
- a specified reduction relation and confluence/normalization story;
- definitional equality beyond the current WHNF-plus-structural comparison;
- universe hierarchy and consistency;
- dependent eliminators for inductive families;
- an independent kernel that checks elaborator-produced terms and certificates.

Until those obligations are implemented and checked, these changes are implementation-tested candidates, not formal proofs.
