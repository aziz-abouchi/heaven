# Summary

> **Édition v1 publiée** — édition historique maintenue à titre de référence. Mise à jour éditoriale : 2026-12-26.
> Les nombres de tests et les statuts évoluent avec le dépôt : consulter `docs/STATUS.md` et `docs/spec/_claims_vs_reality.md` plutôt que les anciennes photographies de cette édition. L'annexe G conserve les pièges runtime documentés.

## Parcours de lecture recommandé

- [Guide de lecture et prérequis](README.md) — ordre conseillé pour débuter.
- [Carte d'apprentissage](00d-carte-apprentissage.md) — parcours visuel, prérequis et progression.
- [Guide pédagogique et lignées](LEARNING_GUIDE.md) — approfondissement comparatif et parcours avancé.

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
- [Acteurs distribués : Erlang/OTP, Pony et River](43-acteurs-distribues.md) — architecture d'interopérabilité proposée, non implémentée
- [Compilation Target-Native First et intégrations bidirectionnelles](44-compilation-cibles.md) — politique d'architecture ; backends JVM/BEAM prospectifs
- [Developer Experience : de l'intention au changement vérifié](46-developer-experience.md) — boucle de travail, provenance, recipes et mesures
- [Premières preuves formelles du noyau Heaven](45-premieres-preuves-formelles.md) — substitution, préservation et progression sur un fragment STLC, avec limites explicites
- [Guide pédagogique et lignées](LEARNING_GUIDE.md) — parcours Haskell, Erlang/OTP, Idris 2, Lys, Rattle et Cubical Agda

---

- [Changelog du langage](./CHANGELOG.md)

## Interludes techniques

- [Mesurer, corriger et optimiser](../src-v2/interlude-mesure-optimisation.md) — discipline d'ingénierie et limites des preuves empiriques.

- [Cycle de vie du registre MCP](mcp-registry-interlude.md) — distinction entre déclaration d'outil, exposition et cycle de vie.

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
  - [Pattern dispatch ordonné](../../spec/pattern-dispatch.md)

---

## Statut éditorial des versions

Les mentions de versions 0.x et 1.0 dans les notes historiques décrivent des jalons envisagés ou des instantanés anciens. Elles ne constituent pas une déclaration de version SemVer actuellement publiée. Pour les fonctionnalités disponibles, utiliser `docs/STATUS.md` ; pour les jalons produits proposés, utiliser `docs/PRODUCT_ROADMAP.md`.

> **Partie I** : découverte et prise en main.
> **Partie II** : théorie, abstraction et architecture interne.
> **Partie III** : pratique, runtime et écosystème.
> **Annexes** : référence, glossaire, pièges et spécifications.
