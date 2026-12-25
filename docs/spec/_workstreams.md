# Pilotage des chantiers Heaven — quatre rails

**Date** : 2026-12-25  
**Règle** : avancer en parallèle sans mélanger les niveaux de garantie ni rendre la baseline instable.

## Rails

| Rail | Périmètre | Critère de passage |
|---|---|---|
| **A — Fondation** | Core, MIR, représentations typées, backends, différentiel, compilation certifiée | CI de référence verte ; chaque forme MIR est testée ou explicitement rejetée |
| **B — Langage** | syntaxe, élaboration, types, QTT, stdlib, preuves, patterns | exemple `.hvn` exécutable ou rejet précis ; statut documenté |
| **C — Runtime** | continuations, effets, acteurs, supervision, préemption, distribution, métriques, Hab/River | prototype clairement isolé tant qu'il n'est pas relié au scheduler et au chemin d'exécution |
| **D — Recherche** | HoTT, CAT, ontologies, notations disciplinaires, Leibniz-MIR, essaim | spécification, modèle ou simulation ; aucun changement sémantique implicite du chemin stable |

## Règles anti-interférence

1. La baseline Core/MIR/différentielle est bloquante pour toute fusion qui la touche.
2. Chaque lot modifie ensemble le code, les tests et la documentation de son niveau.
3. Une capacité est marquée `stable`, `partial`, `prototype`, `research` ou `planned`. Une spécification ne vaut pas implémentation.
4. Le rail D ne modifie pas le comportement par défaut du compilateur/runtime sans preuve, tests et décision explicite.
5. Les prototypes C peuvent progresser indépendamment, mais leur intégration doit passer par les contrats de tâches, effets, propriété et ressources.
6. Les benchmarks distinguent les mesures, les calculs et les estimations. Une amélioration de layout n'est pas un gain de performance mesuré.
7. Le statut produit est dérivé du code et des tests autant que possible ; README, livre et status ne doivent pas promettre davantage que la CI.

## Tableau de suivi — snapshot du 25 décembre 2026

| Rail | Travail actif | État vérifiable |
|---|---|---|
| A | Contrat de régions mémoire, DataStack MIR, QBE, durcissement WASM | PR #44, #45 et #46 fusionnées ; analyse d'échappement, régions par scope et mesures homogènes restent à faire |
| A | Validateur MIR structurel et compilation porteuse de preuves | PR #43 fusionnée : validateur structurel opt-in ; dominance SSA, vérification de certificats et préservation sémantique restent distinctes et non garanties |
| B | Convergence des talents, intention → artefact → capacité, ontologie/CAS | PR #41 fusionnée ; les capacités linguistiques restent partielles |
| B | QTT surface et ownership mémoire | PR #48 fusionnée : signatures typées/quantifiées conservées dans le Core et arguments vérifiés ; enforcement des multiplicités et propagation MIR restent à faire |
| C | Continuations, effets scopés, scheduler, acteurs et supervision | PR #47 fusionnée : limites de mailbox actives ; stockage sans copie, régions par acteur et unification Engine.Process restent à faire |
| C | Observabilité et Hab Workbench | PR #49 ouverte : renderer navigateur récursif sûr sur sous-ensemble, snapshots E-Graph réels, dashboard Store et console de logs ; HostSnapshot, métriques processus unifiées et debugger interactif restent à faire |
| D | HoTT/CAT, notations disciplinaires, essaim et Leibniz-MIR | recherche/specifications ; aucune promesse d'exécution générale |

Ce tableau est un instantané, pas une source de vérité durable. Les PR, tests, registres de capacités et audits correspondants font foi.

## Politique de travail

- Garder au plus deux lots réellement en cours par rail ; le backlog reste libre.
- Préférer des PR indépendantes, de taille cohérente, avec HEAD et CI identifiables.
- Ne pas merger une PR draft avant revue, CI verte sur le HEAD exact et vérification de la mergeabilité.
- Après une fusion, resynchroniser les branches dépendantes et vérifier les changements de base.
- Ne pas prétendre à du travail en arrière-plan : une opération n'est annoncée comme faite qu'après confirmation de son résultat.
