# Heaven Development Environment — applications et outils de l'écosystème

**Statut :** architecture cible. Les applications et intégrations décrites ont des niveaux de maturité distincts ; ce document n'affirme pas qu'elles sont déjà disponibles de bout en bout.

**Spécification produit associée :** [Heaven Studio — spécification fonctionnelle](./_heaven_studio_functional_spec.md), qui décrit les écrans, interactions, services backend, capacités, tests et critères d'acceptation de l'application qui compose les outils HDE.


## 1. Principe fondamental

Hab est le **framework web généraliste** de l'écosystème Heaven. Il permet de construire des applications web, qu'elles soient liées au développement Heaven ou non.

Le **Heaven Development Environment (HDE)** désigne la suite d'applications et d'outils qui aide à développer, comprendre, tester et exploiter Heaven. Le HDE n'est pas Hab. Certaines interfaces du HDE seront construites avec Hab, mais Hab conserve sa propre feuille de route de framework et doit rester utilisable pour des applications sans rapport avec le développement.

Les outils spécialisés sont des produits distincts, pas des panneaux qui imposent leur domaine au cœur du framework.

## 2. Applications et responsabilités

| Application / outil | Responsabilité principale | Ne doit pas devenir |
|---|---|---|
| Heaven Web IDE | Édition, navigation, projets, build/test, intégration des outils | Le framework Hab |
| Debugger | Breakpoints, exécution pas-à-pas, frames, variables, inspection mémoire, événements acteurs/processus | Un simple visualiseur de logs |
| Process Manager | Démarrage/arrêt, supervision, signaux, cycle de vie, groupes de processus et acteurs | Un compteur de processus navigateur |
| Resources Manager | Budgets, quotas, consommation, attribution et évolution des ressources | Un dashboard de chiffres sans provenance |
| Profiler | Échantillonnage et instrumentation CPU, mémoire, allocations, copies, I/O, latence et énergie | Un benchmark synthétique ou une vue de monitoring générique |
| Quality & Verification | Tests, QuickCheck, Lawcheck, fuzzing, tests de charge, preuves et régressions | Un badge vert sans preuve |
| E-Graph Studio | Inspection des e-graphs, classes, unions, règles, saturation et extraction | Une dépendance obligatoire du framework Hab |
| REPL & Project Explorer | Évaluation interactive, modules, workspaces, sessions et historique | Le périmètre entier du HDE |

Les applications peuvent être composées dans une expérience intégrée. Elles conservent toutefois leurs contrats, permissions, cycles de vie et tests indépendants.

## 3. Contrats partagés

Les applications consomment des services Heaven versionnés plutôt que de lire les structures internes Zig, les fichiers de processus de l'OS ou le DOM.

Identifiants corrélables recommandés :
- workspace/project et révision source ;
- build et étape de compilation ;
- session d'exécution ;
- process, actor, task et node ;
- trace/span/event ;
- snapshot de ressources et profil.

Chaque observation expose sa portée, sa source, son horodatage monotone, son unité, son statut de disponibilité (measured, estimated, unavailable) et sa version de schéma. Les absences ne sont jamais transformées en zéro. Les métriques hôte, processus, acteur, tâche et nœud restent distinctes.

Les commandes et observations sont séparées : un flux de télémétrie ne donne pas implicitement le droit d'arrêter un processus ou de modifier un budget.

## 4. Définition des outils

### Debugger

Le debugger doit reposer sur un protocole d'exécution réel : pause/reprise, step-in/over/out, breakpoints, frames, variables, valeurs, source maps et événements. Les opérations sont corrélées à une session et à une révision du code. Les états impossibles ou indisponibles sont explicitement signalés ; aucune pile ou variable n'est simulée.

### Process Manager

Le Process Manager gère le cycle de vie des processus et, lorsque le runtime le permet, les acteurs, tâches et groupes supervisés. Il distingue demande d'arrêt, signal envoyé, arrêt observé, timeout et échec. Il expose les dépendances et relations de supervision sans confondre processus OS, Engine.Process, acteur et tâche.

### Resources Manager

Le Resources Manager définit et observe des budgets par portée : workspace/job, processus, acteur, tâche et nœud selon les capacités de la cible. Il traite CPU, mémoire, allocations, copies, I/O, réseau et énergie lorsque mesurables. Il permet d'identifier les dépassements, l'attribution et les tendances, et applique les limites côté exécuteur — jamais uniquement dans l'interface.

### Profiler

Le Profiler sépare instrumentation et échantillonnage, coûts de mesure, données brutes et agrégats. Il distingue durée/latence (FAST) de consommation de ressources (GREEN). Les comparaisons déclarent workload, version, commit, cible, options, environnement, échauffement, répétitions, variance et axes réellement disponibles. Aucun score composite ne masque les dimensions.

### Quality & Verification

QuickCheck, Lawcheck, fuzzing, tests différentiels et tests de charge doivent produire des rapports structurés, seeds reproductibles, limites, reproductions minimisées et provenance. Une campagne partielle ou échantillonnée n'est pas présentée comme une preuve universelle.

## 5. Architecture de confiance et sécurité

- Toute source, dépendance, sortie de processus, trace, log ou patch généré est non fiable jusqu'à validation.
- Le serveur/exécuteur détient les capacités ; l'interface ne reçoit que des permissions minimales.
- Les jobs ont des limites dures CPU/mémoire/temps/sortie et une isolation adaptée à la cible.
- L'ouverture d'un projet ne déclenche pas son exécution.
- Les opérations mutantes sont auditées et autorisées séparément des lectures.
- Les identifiants de session et de processus ne sont pas des secrets ni des capacités d'autorisation.
- Les données de profilage indiquent leur coût de collecte et leur précision.
- Les actions distantes exigent authentification, autorisation, anti-rejeu et audit.

## 6. Développement parallèle et intégration progressive

Les chantiers Heaven (langage, compilateur, MIR, runtime, self-hosting), Hab (framework), River, Web IDE et outils HDE avancent en parallèle. Ils ne partagent que des contrats explicitement versionnés.

La règle de dépendance est :
- Hab fournit les primitives web générales ;
- Heaven fournit les services de langage, compilation et exécution ;
- chaque outil HDE consomme les contrats nécessaires ;
- le Web IDE compose les outils sans absorber leur responsabilité ;
- River conserve sa frontière architecturale propre, à préciser selon ses contrats effectifs.

Une application peut être utile avant l'intégration complète dans l'IDE. Chaque outil doit donc avoir une API/CLI ou un protocole testable indépendamment de son interface Hab.

## 7. Jalons de la suite

1. **Contrats d'observation et d'exécution** : identifiants corrélés, snapshots/événements versionnés, budgets et commandes autorisées.
2. **Outils autonomes minimaux** : chaque outil fonctionne via API/CLI/tests sans dépendre de l'IDE.
3. **Interfaces Hab** : interfaces web construites avec Hab, sans code spécifique HDE dans le cœur Hab.
4. **Composition IDE** : ouverture contextuelle des outils depuis le projet, build et session d'exécution.
5. **Toolchain Heaven-native** : retirer progressivement le bootstrap Zig des services et outils lorsque leurs remplacements Heaven sont validés.

Chaque jalon doit être vérifié par des tests ciblés et de bout en bout. La disponibilité d'une interface ne prouve pas la disponibilité du moteur sous-jacent.
