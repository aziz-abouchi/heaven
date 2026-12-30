# Learn You Some Heaven v2 — carte éditoriale

> **État éditorial : 2026-12-30.** Ce document décrit la structure réellement présente dans le livre bêta publié. Il ne constitue plus un plan cible de 52 chapitres.
>
> **Source de vérité pour la navigation :** [SUMMARY.md](SUMMARY.md). Toute modification de l'ordre des chapitres doit commencer par ce sommaire et être répercutée ici.
>
> **Publication :** https://aziz-abouchi.github.io/heaven/v2/

## Structure actuelle

| Partie | Contenu | Chapitres du sommaire |
|---|---|---|
| I — Découverte | Motivation, démarrage, REPL, syntaxe, récursion, fonctions, modules | 1–7, avec 2b |
| II — Structures et abstractions | Types, typeclasses, structures récursives, streams, BigInt, free monads, schémas de récursion, catégories, optiques | 8–16 |
| III — Systèmes et runtime | Effets, handlers, erreurs, outils de test, acteurs, OTP, concurrence, MPST, réseau, Hab, tooling, selfhost, évaluation et algèbre symbolique | 17–28b |
| IV — Mémoire, lignées et synthèse | QTT et ressources, SICP, conclusion | 29–31 |

Le sommaire compte **36 entrées de chapitre publiées** : les suffixes `b` et `a/b/c` désignent des chapitres distincts, pas des sous-sections implicites.

## Manuscrits et compléments hors décompte

- **Référence stdlib — collections et chemins** : première tranche documentant les fonctions Heaven pures, leur coût et la frontière de sécurité filesystem. Le catalogue complet est suivi par [#935](https://github.com/aziz-abouchi/heaven/issues/935).

- **Interlude — Mesurer Heaven : Green & Fast sans classement artificiel** : guide pratique des profils AOT, JVM, JavaScript, BEAM, WASM et recherche ; aucun classement universel.
- **Interlude — Mesurer et optimiser Heaven : état du 30 décembre 2026** : photographie de benchmark mainline, limites de provenance, décisions TCO/SCC et boucle d'optimisation vérifiable ; résultats diagnostiques, pas baseline propre.

| Élément | Statut | Règle éditoriale |
|---|---|---|
| Chapitre cible 37 — HoTT et Cubical Agda | Manuscrit de travail | Référence pédagogique Cubical Agda ; ne pas le présenter comme une fonctionnalité Cubical implémentée dans Heaven. |
| Interlude — Compilation certifiée | Proposition d'architecture | Distinguer spécification, prototype, vérificateur indépendant et garanties effectivement démontrées. |
| Annexe G — Pièges runtime | Annexe publiée | Conserver les constats historiques avec leur date et leur statut de résolution. |

## Ordre pédagogique retenu

1. **Découvrir le langage avant ses fondements avancés.** Les chapitres 1–7 installent la syntaxe, l'exécution et les fonctions.
2. **Construire les abstractions avant les systèmes.** Les chapitres 8–16 introduisent les structures et leurs lois.
3. **Présenter les systèmes dans un ordre de dépendance.** Effets et handlers précèdent acteurs, supervision, concurrence, protocoles et réseau ; les outils et les chemins d'exécution viennent ensuite.
4. **Terminer par les coûts, les lignées et la synthèse.** Le chapitre SICP précède la conclusion ; la conclusion doit rester le dernier chapitre de la lecture linéaire.

## Règles de numérotation

- Un chapitre publié possède un fichier source et une entrée dans `SUMMARY.md`.
- Un manuscrit cible n'entre pas dans le décompte des chapitres publiés.
- Un interlude technique ne reçoit pas un numéro de chapitre, sauf décision éditoriale explicite.
- Après tout déplacement ou renommage, rechercher et corriger les références croisées, liens Markdown et légendes d'illustrations.
- Ne pas réutiliser un numéro de chapitre déjà publié sans migration explicite des références.
- Les numéros de chapitre ne doivent pas être confondus avec les numéros de version du langage.

## Historique de cette carte

- **2026-12-30** — réconciliation des chapitres sur preuves, classes/Fantasy Land et self-hosting ; ajout de la référence stdlib ; corrections des statuts CIC/HoTT, OTP, MPST, Hab, HTTP/WebRTC et MIR ; alignement des parcours Fibonacci AST/MIR/QBE sur les résultats observés ; dix SVG historiques rendus accessibles et réduction du budget de dette SVG de 110 à 100.

- **2026-12-24** — synchronisation avec le sommaire : décompte corrigé, chapitre SICP déplacé avant la conclusion, chapitre cible 37 et interlude distingués des chapitres publiés.
- **2026-11-04 → 2026-11-09** — décisions de conception historiques conservées dans Git ; elles ne décrivent plus le plan de publication courant.
