# Pilotage des chantiers Heaven — quatre rails

**Date de synchronisation :** 2026-12-26  
**Règle :** avancer en parallèle, mais avec une baseline stable, des lots indépendants et des niveaux de garantie explicites.

## Rails

| Rail | Périmètre | Critère de passage |
|---|---|---|
| **A — Fondation** | Core, MIR, représentations typées, backends, différentiel, compilation vérifiée | CI de référence verte ; chaque forme MIR est testée ou explicitement rejetée |
| **B — Langage** | syntaxe infixe, clauses équationnelles, élaboration, types, QTT, stdlib, preuves et formalisation auto-hébergée | exemples exécutables ou rejets précis ; règles mécanisées contre le noyau réel ; exhaustivité et multiplicités testées |
| **C — River / Hab** | continuations, effets, scheduler, acteurs, supervision, préemption, distribution, observabilité et atelier | un parcours local de bout en bout, avec ownership, annulation, budgets et traces vérifiables |
| **D — Recherche** | HoTT cubique, CAT, ontologies, notations disciplinaires, Leibniz-MIR, essaim | spécification ou prototype isolé ; aucune modification implicite du chemin stable |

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
| PR #107 — contrats d'intégration | fusionnée dans `main` (`6eb7d55`) ; les deux jobs CI étaient verts sur le HEAD exact | appliquer les contrats aux parcours verticaux réels |
| PR #110 — transfert mailbox possédé | ouverte sur branche resynchronisée ; CI complète en cours | vérifier identité de buffer, propriété à l'échec et coûts mesurés |
| PR #111 — formalisation et interop Erlang/Pony | ouverte ; spécification Peano et modèle Heaven De Bruijn ajoutés, CI en cours | vérifier les tests `.hvn`, puis préparer le premier checker de référence indépendant |
| Formalisation Heaven-native | architecture spécifiée ; aucun checker Heaven auto-hébergé et aucune liaison générale `.hvn → certificat` | mécaniser d'abord le fragment Peano réellement vérifié, puis le typer et le relier au source |
| Interop Erlang / Pony | contrats d'adaptateurs spécifiés ; aucun codec ou gateway livré par cette tranche | commencer par fixtures de messages et passerelles explicites, préserver les sémantiques natives |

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
