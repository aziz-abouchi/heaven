# Summary

> **⚠ BÊTA** — Ce livre est en cours d'écriture. Il remplace progressivement
> le livre v1. Les sections « cible » sont marquées comme telles.
>
> **Heaven v0.1.0** — État documentaire au 2026-12-18. **33 chapitres v2**, ~10 750 lignes.
> Voir `docs/spec/_runtime_gaps.md` pour l'état réel du runtime, et
> l'annexe G (en bas de ce sommaire) pour les pièges.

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
- [Chapitre 9 — Typeclasses : des contrats avec des lois](09-typeclasses.md)
- [Chapitre 10 — Structures récursives : se contenir soi-même](10-structures-recursives.md)
- [Chapitre 11 — Streams : calculer à la demande](11-streams.md)
- [Chapitre 12 — BigInt : calculer au-delà du fini](12-bigint.md)
- [Chapitre 13 — Free monads : séparer programme et interprétation](13-free-monads.md)
- [Chapitre 14 — Schémas de récursion](14-recursion-schemes.md)
- [Chapitre 15 — Catégories : la structure derrière tout](15-categories.md)
- [Chapitre 16 — Optiques : lire et écrire en profondeur](16-optiques.md)

## Partie III — Systèmes, preuves et runtime

- [Chapitre 17 — Effets algébriques](17-effects.md) <!-- conflit numérotation, cf. note haut -->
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
- [Chapitre 26 — Outils : Heaven parle à lui-même](26-outils.md)
- [Chapitre 27 — Selfhost : la preuve de concept, pas le compilateur](27-selfhost.md)
- [Chapitre 28 — `heaven_eval` : un interpréteur en 96 lignes](28-eval.md)
- [Chapitre 28b — Algèbre symbolique : expand, integrate, solve](28b-magics.md)
- [Chapitre 29 — Mémoire : multiplicités et état réel de QTT](29-memoire.md)
- [Chapitre 30 — Conclusion : un langage qui tend](30-conclusion.md)
- [Chapitre 31 — SICP, quarante ans plus tard](31-sicp.md)

## Guides et parcours de recherche

- [Guide comparatif des lignées](../../LEARNING_GUIDE.md) — Haskell, Erlang/OTP, Idris 2, Lys, Rattle/AnTT et Cubical Agda.
- [Chapitre cible 37 — HoTT et Cubical Agda](37-hott-cubical-agda.md) — manuscrit de travail, non compté dans les chapitres publiés de cette bêta.

## Annexes

- [Outline du livre v2](OUTLINE.md)
- [Annexe G — Pièges runtime](G-pieges.md)
