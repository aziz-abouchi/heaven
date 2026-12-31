# Learn You Some Heaven v2 — carte éditoriale

> **État éditorial : 2026-12-31.** Ce document décrit la structure réellement présente dans le livre bêta publié. Il ne constitue plus un plan cible de 52 chapitres.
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

Le sommaire compte **36 entrées de chapitre** : les suffixes `b` et `a/b/c` désignent des chapitres distincts, pas des sous-sections implicites.

## Manuscrits et compléments hors décompte

Le sommaire `SUMMARY.md` reste la source de vérité pour la liste exhaustive et l'ordre de navigation. Cette carte résume les compléments éditoriaux ; elle ne doit pas servir de substitut au sommaire.

Le sommaire v2 comporte actuellement neuf interludes, répartis en deux groupes. Ils sont tous hors du décompte des 36 chapitres :

**Architecture et suite**
- Auto-optimisation : boucle commune Heaven/programmes utilisateurs, avec garanties et mesures indépendantes.
- Compilation certifiée : proposition d'architecture, non chaîne complète implémentée.
- Target-Native First : politique d'architecture ; JVM/BEAM prospectifs.
- Suite Web, HDE et confiance distribuée : trajectoire et contrats, non preuve d'une suite complète livrée.

**Mesure et méthode**
- Observabilité native : contrat cible, progression et limites d'implémentation.
- Green & Fast sans classement artificiel : profils et méthodologie comparative.
- Mesurer le travail utile : unités sémantiques et comparabilité.
- État du 30 décembre 2026 : photographie diagnostique mainline, pas baseline propre.
- Suivi du 30 décembre 2026 : provenance, priorités TCO/SCC et protocole d'optimisation vérifiable.

Le détail des titres et liens fait foi dans [SUMMARY.md](SUMMARY.md) ; cette liste résume les thèmes sans remplacer la navigation.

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

- **2026-12-24** — synchronisation avec le sommaire : décompte corrigé, chapitre SICP déplacé avant la conclusion, chapitre cible 37 et interlude distingués des chapitres publiés.
- **2026-11-04 → 2026-11-09** — décisions de conception historiques conservées dans Git ; elles ne décrivent plus le plan de publication courant.
