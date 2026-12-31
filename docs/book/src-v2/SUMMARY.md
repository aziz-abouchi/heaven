# Summary

> **⚠ BÊTA publiée** — édition accessible sous https://aziz-abouchi.github.io/heaven/v2/, encore en cours d'enrichissement. Elle remplace progressivement le livre v1, qui reste consultable.
>
> **État éditorial : 2026-12-31.** Le sommaire contient **36 chapitres publiés**. Le manuscrit cible 37 et l'interlude technique sont listés séparément et ne sont pas inclus dans ce décompte.
> Les titres sont pédagogiques et ne garantissent pas qu'une fonctionnalité soit livrée : chaque chapitre doit préciser son statut (implémenté, partiel, prototype, spécifié ou recherche). La référence stdlib n'est pas une API stable tant que sa PR d'implémentation n'est pas intégrée et que les tests ne sont pas verts. Pour l'état du runtime, consulter `docs/STATUS.md` et `docs/spec/_runtime_gaps.md` ; attention, `docs/STATUS.md` est encore un snapshot du 2026-12-25, suivi par [#858](https://github.com/aziz-abouchi/heaven/issues/858), et ne doit pas être pris pour un audit du HEAD du 2026-12-31. L'annexe G recense les pièges historiques.

## Partie I — Découverte (lecteur littéraire bienvenu)

- [Chapitre 1 — Pourquoi Heaven ?](01-pourquoi-heaven.md)
- [Chapitre 2 — Démarrer : la première conversation](02-demarrer.md)
- [Chapitre 2b — Le REPL : converser avec Heaven](02b-repl.md)
- [Chapitre 3 — Types et catégories](03-types.md)
- [Chapitre 4 — Voir comme : le pattern matching](04-syntaxe.md)
- [Chapitre 5 — Récursion : l'infini à partir du fini](05-recursion.md)
- [Chapitre 6 — Fonctions d'ordre supérieur](06-higher-order.md)
- [Chapitre 7 — Modules : organiser le sens](07-modules.md)

## Partie II — Structures et abstractions

- [Chapitre 8 — Définir ses types : le monde qu'on crée](08-definir-types.md)
- [Chapitre 9 — Classes et algèbres : contrats, dispatch et lois](09-typeclasses.md)
- [Chapitre 10 — Structures récursives : se contenir soi-même](10-structures-recursives.md)
- [Chapitre 11 — Streams : calculer à la demande](11-streams.md)
- [Chapitre 12 — BigInt : calculer au-delà du fini](12-bigint.md)
- [Chapitre 13 — Free monads : séparer programme et interprétation](13-free-monads.md)
- [Chapitre 14 — Schémas de récursion](14-recursion-schemes.md)
- [Chapitre 15 — Catégories : la structure derrière tout](15-categories.md)
- [Chapitre 16 — Optiques : lire et écrire en profondeur](16-optiques.md)

## Partie III — Systèmes et runtime

- [Chapitre 17 — Effets algébriques](17-effects.md)
- [Chapitre 18 — Plusieurs handlers, un abandon](18-handlers.md)
- [Chapitre 19 — Validation : accumuler les erreurs](19-errors.md)
- [Chapitre 19b — Cinq outils de test, tous en Heaven pur](19b-tools.md)
- [Chapitre 20 — Les acteurs : des processus qui parlent](20-actors.md)
- [Chapitre 21 — OTP : des superviseurs qui réparent](21-otp.md)
- [Chapitre 22a — Concurrence coopérative](22a-cooperatif.md)
- [Chapitre 22b — Préemption et fair scheduling](22b-preemptif.md)
- [Chapitre 22c — Parallélisme : la route vers le multi-cœur](22c-parallelisme.md)
- [Chapitre 23 — MPST : des protocoles qui parlent d'eux-mêmes](23-mpst.md)
- [Chapitre 24 — HTTP et réseau : trois couches](24-reseau.md)
- [Chapitre 25 — Hab : le Web natif en Heaven](25-hab.md)
- [Chapitre 26 — Outils : du code Heaven aux adaptateurs hôtes](26-outils.md)
- [Chapitre 27 — Self-hosting : distinguer les briques du compilateur](27-selfhost.md)
- [Chapitre 28 — `heaven_eval` : un interpréteur métacirculaire](28-eval.md)
- [Chapitre 28b — Algèbre symbolique : expand, integrate, solve](28b-magics.md)
## Partie IV — Mémoire, lignées et synthèse

- [Chapitre 29 — Mémoire : multiplicités et état réel de QTT](29-memoire.md)
- [Chapitre 30 — SICP, quarante ans plus tard](30-sicp.md)
- [Chapitre 31 — Conclusion : un langage qui tend](31-conclusion.md)

## Référence de la bibliothèque standard

- [Première référence — collections et chemins](interlude-stdlib-collections-path.md) — préversion de l'API proposée par la PR #927, pas encore disponible sur `main`.
- [Inventaire des modules stdlib](https://github.com/aziz-abouchi/heaven/blob/main/docs/stdlib/INVENTORY.md) — recensement des 56 fichiers `stdlib/`, `core/std/` et `lib/std/`, pas encore une référence API complète.

## Interlude technique

- [Auto-optimisation : Heaven s'améliore lui-même](interlude-auto-optimisation.md) — même pipeline pour Heaven et les programmes utilisateurs, avec garanties et mesures indépendantes.
- [Compilation certifiée et validation indépendante](interlude-compilation-certifiee.md) — proposition d'architecture, pas encore implémentée.
- [Target-Native First et compilation bidirectionnelle](interlude-target-native-first.md) — politique d'architecture ; JVM/BEAM prospectifs.
- [Suite Web, HDE et confiance distribuée](interlude-suite-web-p2p.md) — autorité native/WASM, contrats Web, raisonnement et sécurité P2P.

## Interludes de mesure et de méthode

- [Observabilité native : Heaven mesure et optimise Heaven](interlude-observabilite-native.md) — API cible, métriques, boucle d'optimisation vérifiable et progression pédagogique.
- [Mesurer Heaven : Green & Fast sans classement artificiel](interlude-benchmarks-green-fast.md) — profils de comparaison, méthodologie, couverture réelle et limites des mesures.
- [Mesurer le travail utile](interlude-benchmark-work-units.md) — unités sémantiques, débit, répétitions effectives et comparabilité.
- [Mesurer et optimiser Heaven : état du 30 décembre 2026](interlude-green-fast-2026-12-30.md) — photographie mainline, décisions TCO/SCC et diagnostic du backend.
- [Mesurer avant d'optimiser : suivi GREEN & FAST du 30 décembre 2026](interlude-green-fast-optimization-followup-2026-12-30.md) — provenance, priorités TCO/SCC et protocole d'optimisation vérifiable.

## Guides et parcours de recherche

- [Guide comparatif des lignées](LEARNING_GUIDE.md) — Haskell, Erlang/OTP, Idris 2, Lys, Rattle/AnTT et Cubical Agda.
- [Chapitre cible 37 — HoTT et Cubical Agda](37-hott-cubical-agda.md) — manuscrit de travail, non compté dans les chapitres publiés de cette bêta.

## Annexes

- [Outline du livre v2](OUTLINE.md)
- [Annexe G — Pièges runtime](G-pieges.md)
