# Pilotage des chantiers Heaven — quatre rails

**Date de synchronisation :** 2026-12-26  
**Règle :** avancer en parallèle, mais avec une baseline stable, des lots indépendants et des niveaux de garantie explicites.

## Rails

| Rail | Périmètre | Critère de passage |
|---|---|---|
| **A — Fondation** | Core, MIR, représentations typées, backends, différentiel, compilation vérifiée | CI de référence verte ; chaque forme MIR est testée ou explicitement rejetée |
| **B — Langage** | syntaxe infixe, clauses équationnelles, élaboration, types, QTT, stdlib, preuves | exemples exécutables ou rejets précis ; exhaustivité et multiplicités testées |
| **C — River / Hab** | continuations, effets, scheduler, acteurs, supervision, préemption, distribution, observabilité et atelier | un parcours local de bout en bout, avec ownership, annulation, budgets et traces vérifiables |
| **D — Recherche** | HoTT, CAT, ontologies, notations disciplinaires, Leibniz-MIR, essaim | spécification ou prototype isolé ; aucune modification implicite du chemin stable |

## Contrats de convergence

- **Artifact** (`src/core/artifact.zig`) est l'enveloppe d'échange versionnée. Pas de second registre d'artefacts.
- **KnowledgeStore** et les moteurs existants restent les propriétaires de leurs données. Pas de second CAS, e-graph, ontologie ou magasin conversationnel.
- **Heaven** porte la sémantique ; **River** l'exécution ; **Hab** l'atelier et l'observabilité.
- **Zig** est un bootstrap/adaptateur transitoire. Chaque composant Zig doit avoir une trajectoire de remplacement Heaven-native ou une justification de primitive hôte.
- Les événements et mesures Hab sont versionnés, horodatés, sourcés et marquent leur disponibilité/précision. Une donnée absente n'est jamais un zéro.
- Le philosophe/agent propose ; il ne modifie pas seul le dépôt, ne fusionne pas, ne déploie pas et ne change jamais la base de confiance.

Voir [`_integration_contracts.md`](./_integration_contracts.md) pour le chemin d'artefacts et le premier parcours vertical.

## Règles anti-interférence

1. La baseline Core/MIR/différentielle est bloquante pour toute fusion qui la touche.
2. Chaque lot modifie ensemble le code, les tests et la documentation de son niveau.
3. Une capacité est marquée `stable`, `partial`, `prototype`, `research` ou `planned`. Une spécification ne vaut pas implémentation.
4. Le rail D ne modifie pas le comportement par défaut du compilateur/runtime sans preuve, tests et décision explicite.
5. Les prototypes C progressent indépendamment, mais leur intégration passe par les contrats de tâches, effets, propriété et ressources.
6. Les benchmarks distinguent les mesures, calculs et estimations. Une amélioration algorithmique n'est pas un gain mesuré.
7. Après une fusion, les branches dépendantes sont resynchronisées et leurs contrôles CI relancés.
8. Ne pas annoncer de travail en arrière-plan : une opération n'est faite qu'après confirmation de son résultat.

## État synchronisé — 26 décembre 2026

| Lot | État vérifié | Suite |
|---|---|---|
| PR #102 — charte Green & Fast et streams resource-aware | fusionnée ; CI verte sur le HEAD fusionné | appliquer les budgets et protocoles aux implémentations réelles |
| PR #104 — dequeue FIFO amorti | fusionnée ; CI verte ; optimisation algorithmique locale | mesurer le coût et réduire les copies/allocation à l'envoi |
| PR #103 — harness de benchmark | fusionnée ; CI verte sur le HEAD testé | étendre le corpus et établir les baselines externes épinglées |
| PR #105 — intégrité épistémique / développement conversationnel | fusionnée (`d846107`) ; `vfs-manifest` et `build-and-test` verts sur le HEAD exact | intégrer progressivement les contrats sans créer de systèmes parallèles |
| Bootstrap Zig → Heaven | frontière documentée et migration CPU budget cadrée | inventaire par phase, Core/MIR/QBE Heaven-native, CI sans Zig |
| Pattern dispatch | cascade ordonnée actuelle ; décision de mutualisation sûre documentée | Decision Plan minimal et tests de préservation de l'ordre |
| QTT / mémoire | signatures quantifiées et prototypes existants ; enforcement complet non établi | multiplicités MIR, ownership et régions de bout en bout |
| River | continuations et mailbox locales partielles ; préemption complète non établie | scheduler relié au chemin d'exécution et tests de suspension/reprise |
| Hab | IDE/REPL/dashboard existants mais fragmentés ; renderer et debugger incomplets | vertical slice conversation → intention → vérification → observation |
| PR #110 — mailbox owned transfer | fusionnée (`4351842`) ; CI verte sur le HEAD exact `92f36b4` | mesurer les coûts de bout en bout ; ne pas généraliser le résultat à toute la chaîne de messages |
| PR #111 — formalisation et interop Pony | ouverte ; correctif de syntaxe des tests commité ; conflits avec la base actuelle, CI à relancer | reconstruire la branche sur `main`, préserver le contenu et faire repasser les 16 cas de régression |
| PR #112 — fondements HoTT cubiques | fusionnée (`dd99aa0`) ; CI verte sur le HEAD exact | prototyper les règles cubiques et comparer CCHM / Cartesian |
| PR #113 — Heaven OTP, HKT et HIT | ouverte ; `vfs-manifest` vert, `build-and-test` encore en cours | attendre la CI complète puis revue sémantique et fusion |
| PR #114 — audit du noyau cubique | fusionnée (`6d3c83e`) ; CI verte sur le HEAD exact | traiter les défauts de conversion/application avant d'ajouter de nouvelles règles |
| PR #115 — Target-Native First, JVM/BEAM | ouverte ; spécification et contrats README/BACKENDS/MIR mis à jour ; CI en cours sur HEAD `543e464` | valider CI, puis prototyper profils et vertical slices JVM/BEAM |
| PR #107 — contrats d'intégration | fusionnée (`6eb7d55`) ; CI verte sur le HEAD fusionné | appliquer les contrats aux parcours verticaux Heaven/River/Hab |

Les états de PR sont des instantanés au moment de cette synchronisation. Les SHA et les runs GitHub sont l'autorité en cas de divergence.

## Politique de travail

- Garder au plus deux lots réellement actifs par rail.
- Préférer des PR indépendantes, de taille cohérente, avec HEAD et CI identifiables.
- Ne pas merger une PR draft avant revue, CI verte sur le HEAD exact et vérification de la mergeabilité.
- Ne pas confondre code présent, comportement relié, test réussi et garantie démontrée.

## Politique de travail

- Garder au plus deux lots réellement en cours par rail ; le backlog reste libre.
- Préférer des PR indépendantes, de taille cohérente, avec HEAD et CI identifiables.
- Ne pas merger une PR draft avant revue, CI verte sur le HEAD exact et vérification de la mergeabilité.
- Après une fusion, resynchroniser les branches dépendantes et vérifier les changements de base.
- Ne pas prétendre à du travail en arrière-plan : une opération n'est annoncée comme faite qu'après confirmation de son résultat.
