# Summary

> **Édition v1 publiée** — édition historique maintenue à titre de référence. Mise à jour éditoriale : 2026-12-24.
> Les nombres de tests et les statuts évoluent avec le dépôt : consulter `docs/STATUS.md` et `docs/spec/_claims_vs_reality.md` plutôt que les anciennes photographies de cette édition. L'annexe G conserve les pièges runtime documentés.

## Partie I — Découverte (lecteur littéraire bienvenu)

- [Pourquoi Heaven ?](00-pourquoi-heaven.md)
- [Essayez le REPL](00b-repl.md)
- [Applications](00c-apps.md)
- [Starting Out](01-starting-out.md)
- [Believe the Type](02-believe-the-type.md)
- [Syntax in Functions](03-syntax-in-functions.md)
- [Hello, Recursion!](04-recursion.md)
- [Higher-Order Functions](05-higher-order.md)
- [Effects](06-effects.md)
  - [Effets réseau](06b-effects-network.md)
- [Streams](07-streams.md)
- [Proofs and Theorems](08-proofs.md)
- [Real World](09-real-world.md)
- [Modules et imports](10-modules.md)
- [Knowledge et raisonnement](11-knowledge.md)
- [BigInt](12-bigint.md)
- [Concurrence coopérative](13-concurrency.md)

## Partie II — Théorie, abstraction et architecture interne

- [Schémas de récursion](14-recursion-schemes.md)
- [Optiques](15-optiques.md)
- [Free monads](16-free-monads.md)
- [Catégories](17-categories.md)
- [Under the Hood](18-under-the-hood.md)
- [Algèbres](19-algebres.md)
- [HKT](20-hkt.md)
- [CAS et E-Graph](21-cas.md)
- [HoTT, HITs, Univalence](22-hott.md)

## Partie III — Pratique et écosystème

- [Validation](23-validation.md)
- [Réseau](24-reseau.md)
- [Stdlib — HTTP, réseau, FS](25-stdlib-net-http.md)
- [QTT — multiplicités et gestion mémoire](26-qtt.md)
- [Hab — Heaven Web natif](27-hab.md)
- [OTP — Superviseurs](28-otp.md)
- [MPST — Session types runtime](29-mpst.md)
- [TDD — Type Driven Development](30-tdd.md)
- [Hab — MVU avec optiques](31-hab-mvu.md)
- [Hab — App complète](32-hab-app.md)
- [heaven build — Bundler](33-heaven-build.md)
- [Backend QBE — Compilation native](34-backend-qbe.md)
- [Backend WASM — État partiel](35-backend-wasm.md)
- [Hab Render — HTML par catamorphisme](36-hab-render.md)
- [Hab Router — Optique + foncteur + HKT](37-hab-router.md)
- [Tooling — Introspection runtime](38-tooling.md)
- [Self-hosting — de Zig à Heaven](39-selfhosting.md)
- [heaven_eval — Évaluateur métacirculaire](40-heaven-eval.md)
- [Sémantique formelle](41-semantique-formelle.md)
- [Compilation certifiée](42-compilation-certifiee.md) — architecture proposée, certificats et limites des garanties

---

- [Changelog du langage](./CHANGELOG.md)

## Guides complémentaires

- [Parcours pédagogique et lignées de référence](../../LEARNING_GUIDE.md)

## Annexes

- [A — Syntaxe complète](A-syntaxe.md)
- [B — Erreurs courantes](B-erreurs.md)
- [C — Glossaire](C-glossaire.md)
- [D — Contribuer](D-contribuer.md)
- [F — Références](F-references.md)
- [G — Pièges runtime et parser](G-pieges.md)
- [H — Limitations connues](limitations/guards-and-recursion.md)
- [I — Spécifications MIR](spec/mir-nested-patterns.md)

---

## Versions

| Version | Contenu | Statut |
|---|---|---|
| **0.1.0** | **Binaire actuel. OTP + TDD + Hab MVU + optics v1 + heaven build bundler. 56+ tests verts.** | **ACTUEL** |
| 0.0.1 | Parser, eval, types de base (avant le binaire actuel) | historique |
| 0.2 | Types dépendants, kernel, proofs | roadmap |
| 0.3 | HKT V1a, optics, fantasy_land, MPST V0.5 | roadmap |
| 0.4 | stdlib net (IP/TCP/UDP/DNS/HTTP), TLS FFI, effects, QTT parse | roadmap |
| 0.5 | lib/syscall/, lib/time, lib/random, lib/json_rpc, lib/lsp/ | roadmap |
| 0.6 | OS Phase 1B, HoTT Path facade, QTT facade, grammar HIT | roadmap |
| 0.6.1 | HTTP natif --http-serve, @arm_preempt multi-mode | roadmap |
| 0.7 | E1 parseur infixe complet, backend C en `.hvn` (E2), `--meta` (E3) | prochain |
| 0.8 | WASM/WASI/JS backends `.hvn`, bootstrap 500 lignes | à planifier |
| 1.0 | HoTT/Cubical, QTT runtime enforced, auto-hébergement complet | vision |

> **Partie I** = découverte narrative (littéraires bienvenus).
> **Partie II** = ce qui marche aujourd'hui dans l'écosystème `.hvn`.
> **Partie III** = théorie et abstraction (math dense, à lire après la pratique).
> **Partie IV** = référence technique du compilateur.
