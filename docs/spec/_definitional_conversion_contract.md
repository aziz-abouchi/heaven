# Definitional conversion contract for dependent Core

Status: design contract. The current AST TypeChecker does **not** implement this complete relation and must not claim kernel-grade conversion.

## Judgment and trust boundary

The intended judgment is:

```text
Gamma ; qctx |- A ≡ B : Type(i)
```

where `Gamma` contains term variables and their types, and `qctx` carries QTT usage information. Conversion is a relation checked by the small trusted kernel. Elaboration, normalization heuristics, tactics, and search may propose conversions or certificates, but cannot authorize them.

The implementation must distinguish:
- definitional equality, decided by the kernel's specified conversion procedure;
- propositional equality, represented by identity/path types and requiring a term;
- observational or backend equivalence, which is not Core conversion.

## Required rule families

The initial canonical fragment is deliberately small.

1. **Structural congruence** for canonical constructors, with binder comparison modulo alpha-equivalence.
2. **Beta** for application of lambda abstractions, using capture-avoiding substitution.
3. **Delta** only for definitions explicitly marked transparent and available in the current environment. Opaque declarations do not unfold.
4. **Iota** only for eliminators whose computation rules are part of the checked inductive declaration.
5. **Eta** only for type formers whose eta principle is explicitly adopted by the Core specification. It must not be inferred from backend behavior.
6. **Universe conversion** must compare normalized universe levels under a separately specified level algebra. No implicit collapsing of distinct universes.
7. **Cubical computation** must be introduced by explicit interval, composition, filling, and path computation rules. It is not a generic rewrite hook.

The kernel must state whether conversion is cumulative or equality-only at each universe boundary. Cumulativity must not be approximated by taking a maximum of inferred levels.

## QTT interaction

Conversion must preserve resource usage. In particular:

- quantity-zero variables cannot become computationally relevant through unfolding;
- quantity-one variables cannot be duplicated by beta substitution, delta unfolding, eta expansion, or cubical computation;
- unrestricted variables may be duplicated only where the typing derivation permits it;
- erased proofs and runtime-erased types remain logically present in the checked derivation;
- dimension variables and resource quantities are distinct contexts and distinct judgments.

Every substitution rule must carry a usage side condition. A syntactic rewrite that duplicates a linear occurrence is rejected even if the unannotated terms look beta-equivalent.

## Termination and normalization strategy

Do not implement conversion as unrestricted repeated rewriting.

The implementation should proceed in stages:

1. Canonicalize binder names or use de Bruijn/locally nameless representation in the kernel.
2. Implement a small-step reduction relation with explicit fuel only as a diagnostic safeguard, never as a semantic acceptance rule.
3. Establish the exact strongly-normalizing fragment supported by the kernel.
4. Add neutral-term comparison and typed conversion without normalizing beneath irrelevant binders unnecessarily.
5. Add delta/iota and then cubical computation only with corresponding metatheory and regression suites.
6. Return `Unknown/OutOfFuel` or a structured rejection when the decision procedure cannot establish equality. Never treat resource exhaustion as equality.

A fuel limit is not a proof of termination. Nor is a timeout-based success criterion acceptable.

## Minimal kernel API boundary

The planned API should expose a single checked operation conceptually equivalent to:

```text
convert(context, quantity_context, left, right, expected_type) -> Result
```

The result is either:
- accepted with a kernel-owned derivation/certificate;
- rejected with a counterdiagnostic;
- inconclusive because the supported fragment or resource budget is insufficient.

The elaborator must not be able to construct an accepted result by setting a status flag. Certificates must be checked from canonical terms by the kernel.

## Mandatory tests before claiming implementation

- alpha-equivalence for nested Pi/Sigma binders, including shadowing;
- beta reduction with multi-argument applications and capture avoidance;
- no capture across Pi/Sigma domains;
- opaque definitions do not delta-reduce;
- transparent definitions reduce only under the declared policy;
- iota rules match constructor/eliminator declarations;
- linear variables are not duplicated or discarded;
- erased variables do not become runtime relevant;
- universe levels do not collapse;
- conversion is symmetric and transitive on the supported fragment;
- out-of-fuel and unsupported constructs are never accepted;
- independent kernel rechecks every emitted certificate.

## Explicit non-claims

This document does not claim that Heaven currently has:
- a complete normalization algorithm;
- a decidable conversion relation for full CIC or Cubical Type Theory;
- a consistent universe hierarchy;
- univalence or general HIT computation;
- a proof of subject reduction, confluence, or strong normalization;
- an independent trusted kernel implementing the above.

These are separate implementation and metatheoretic milestones.
