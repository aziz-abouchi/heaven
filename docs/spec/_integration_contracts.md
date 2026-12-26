# Contrat d'intégration Heaven / River / Hab

**Date :** 2026-12-26  
**Statut :** décision d'architecture et plan de convergence. Ce document n'affirme pas que la boucle complète est implémentée.

## 1. Décision de consolidation

Le dépôt doit converger vers un seul chemin de données et de contrôle, et non multiplier les sous-systèmes :

- **Heaven** porte la syntaxe, les types, les effets, les invariants de propriété, les représentations sémantiques et les preuves.
- **River** porte l'exécution : tâches, continuations, ordonnanceur, acteurs, supervision, ressources et transport.
- **Hab** porte l'atelier : édition, dialogue, projets, compilation, tests, revue, visualisation et observabilité.
- **Artifact** est l'enveloppe d'échange versionnée déjà définie dans `src/core/artifact.zig`. Les moteurs spécialisés restent propriétaires de leurs données et exposent des adaptateurs.
- **KnowledgeStore** reste la base de connaissances existante à consolider. Aucun nouveau magasin conversationnel, CAS, e-graph ou registre ontologique ne doit être créé sans démonstration d'un besoin non couvert.

Le nom du runtime dans les contrats, interfaces et documentation est **River**. Zig reste une technologie de bootstrap et d'adaptation hôte, pas une dépendance sémantique permanente.

## 2. Chemin canonique des artefacts

Le développement conversationnel est une orchestration de références vers des artefacts, pas une deuxième base de données.

```text
Utilisateur
   │
   ▼
Intent ──► Requirement ──► Decision
                              │
                              ▼
                         ChangeSet
                              │
                    permission explicite
                              │
                              ▼
                            Patch
                              │
                   build / tests / preuves
                              │
                              ▼
                    TestResult / Observation
                              │
                              ▼
                         Review / Revision
```

Chaque étape référence les artefacts parents, la version de schéma, le profil sémantique, l'origine, les hypothèses, les pertes et le statut épistémique. Une révision crée une nouvelle version liée à la précédente ; elle n'écrase pas l'historique.

### Réutilisation de l'existant

- `src/core/artifact.zig` fournit déjà `Artifact`, `ContentId`, `Origin`, `Provenance`, `Status` et `EpistemicLevel`.
- `ContentId` est un identifiant déterministe de déduplication locale, basé sur Wyhash. Il n'est ni une signature, ni une preuve d'authenticité, ni une protection cryptographique contre les collisions.
- `src/runtime/agent/intent.zig` reconnaît actuellement un petit sous-ensemble de demandes de simplification en français/anglais et sait produire une intention proposée.
- `src/runtime/agent/agent.zig` combine cette voie déterministe avec des suggestions LLM et des réponses codées. `llm.zig` contient un pont Ollama côté navigateur et des heuristiques ; cela ne constitue pas un interprète général du langage humain.
- `docs/spec/_talent_convergence.md` demeure la référence de convergence entre CAS, e-graphs, connaissances, preuves et représentations. Le présent document ne crée pas de nouveaux moteurs.

Les rôles Requirement, Decision, ChangeSet, TestResult et Review sont d'abord des schémas de domaine référencés par les artefacts existants. L'ajout de nouvelles variantes à `Artifact.Kind` attend un besoin démontré par un consommateur réel.

## 3. Autorité et permissions

Les composants sont séparés par des frontières explicites :

| Action | Autorité |
|---|---|
| Interpréter une demande | Agent, avec provenance et limites déclarées |
| Proposer une spécification ou un patch | Agent / outils de développement |
| Lire le dépôt et lancer une vérification non destructive | Selon les permissions du workspace |
| Modifier des fichiers, créer une branche ou une PR | Permission explicite adaptée au périmètre |
| Fusionner, publier, déployer ou supprimer | Confirmation explicite dédiée |
| Modifier le noyau de confiance ou les règles du vérificateur | Jamais par une décision autonome du modèle |

Une proposition n'est pas une décision acceptée. Un patch généré n'est pas appliqué tant que l'autorisation requise n'a pas été donnée. Une CI verte ne prouve pas la correction sémantique ; un test différentiel n'est pas un théorème.

## 4. Contrat Hab / River

Hab consomme des événements et snapshots versionnés issus des services Heaven/River. Il ne lit pas directement les structures Zig, les API système ou le DOM depuis le modèle métier.

Le flux cible est :

1. la conversation crée ou référence une intention ;
2. le compilateur et les outils produisent des diagnostics et des artefacts ;
3. River publie les événements d'exécution et les mesures avec leur portée ;
4. Hab présente les artefacts, différences, tests, traces et métriques ;
5. les décisions et révisions renvoient vers les mêmes identifiants d'artefacts.

Les quatre surfaces Hab restent : IDE, E-Graph Studio, Runtime Observatory, REPL & Projects. Elles partagent les mêmes services et modèles ; elles ne possèdent pas chacune leur propre moteur de compilation, stockage ou télémétrie.

L'audit existant indique que l'éditeur et le dashboard utilisent encore des iframes, que le renderer WASM est limité, que le debugger est un visualiseur de logs et que l'export E-Graph n'est pas encore relié de bout en bout. Le jalon prioritaire est donc un parcours vertical mince, pas une refonte UI générale.

## 5. Vertical slice minimal et vérifiable

### État déjà implémenté : chemin CLI Agent → CAS

Le dépôt possède déjà un premier raccordement partiel dans `src/core/commands/runtime.zig::evalAsk` : parseur déterministe limité, création/validation d'un `Artifact` proposé, résolution du descripteur de capacité `cas.simplify.v1`, puis appel du CAS existant. Un test d'intégration `ask Peux-tu simplifier x + 0 ?` est documenté dans `_talent_convergence.md`.

Ce chemin est une exécution CLI bornée, pas encore un Workbench conversationnel : l'artefact n'est pas présenté comme un historique de session Hab, les décisions et révisions ne sont pas reliées à une UI, et les demandes non reconnues passent encore par le mécanisme de suggestion existant.

### Prochain jalon : rendre ce chemin observable dans Hab

Le parcours Hab doit réutiliser ce raccordement, pas le réimplémenter :

1. reconnaître une demande explicite de simplification ;
2. la convertir en `Artifact(kind=intention, status=proposed)` ;
3. afficher dans Hab le texte exact, l'origine, le profil et le statut ;
4. demander confirmation avant de transformer la proposition en action ;
5. exécuter une commande de vérification déterministe sur l'expression ;
6. enregistrer le résultat comme nouvel artefact lié à l'intention ;
7. afficher le résultat et les diagnostics avec les références sources.

Critères d'acceptation :

- aucune expression utilisateur n'est évaluée implicitement pendant l'interprétation ;
- aucune commande arbitraire issue du LLM n'est exécutée ;
- les entrées inconnues sont refusées ou renvoyées pour clarification ;
- les statuts proposed/tested/certified ne sont jamais confondus ;
- l'annulation ne laisse pas de tâche ni de ressource retenue ;
- la voie sans dialogue ne paie aucun coût d'agent ;
- chaque étape est traçable et reproductible.

Ce slice ne prétend pas résoudre les demandes générales de développement. Il valide d'abord la chaîne d'artefacts et les permissions.

## 6. Convergence des quatre rails

| Rail | Contrat commun | Prochain résultat démontrable |
|---|---|---|
| A — Fondation | AST/HIR/Core/MIR, fixtures, différentiel, certificats | mêmes programmes et diagnostics sur les chemins de référence ; transformations bornées |
| B — Langage | clauses équationnelles, types, QTT, effets, preuves | corpus accepté/rejeté, exhaustivité et multiplicité testées |
| C — River / Hab | Task, Continuation, Effect, Actor, Resource, Event | suspension/reprise et budget observables sur un workload local |
| D — Recherche | Artifact, provenance, profils et adaptateurs | un cas de raisonnement traversant CAS/e-graph/KnowledgeStore sans perte silencieuse |

Les rails peuvent avancer en parallèle, mais toute intégration traverse les contrats communs et la CI de référence. Deux lots actifs maximum par rail.

## 7. Garde-fous Green & Fast

- L'agent, le stockage conversationnel et les métadonnées de provenance ne sont pas injectés dans le chemin d'exécution normal des programmes.
- Les adaptateurs restent hors du noyau chaud ; les références d'artefacts sont compactes et les payloads chargés à la demande.
- Pas de copie ou sérialisation implicite : chaque frontière indique ownership, emprunt ou transfert.
- Les budgets CPU, mémoire, latence, E/S et réseau sont mesurés séparément de leur enforcement.
- Toute optimisation publie son coût de compilation, sa taille de code et ses mesures pertinentes.
- Les comparaisons externes utilisent des versions et workloads épinglés.

## 8. Ordre de réalisation

1. Stabiliser le contrat Artifact et son usage dans l'agent, sans ajouter de store.
2. Exposer une API Hab minimale pour afficher intention, provenance, statut et résultat.
3. Relier une commande de vérification déterministe, avec confirmation explicite.
4. Ajouter annulation, reprise et budgets via les contrats River existants.
5. Étendre le parcours au patch de code, puis aux tests, diagnostics et revue.
6. Seulement après validation, étendre au CAS/e-graph, à la supervision et à la distribution.

**État :** architecture consolidée ; le vertical slice reste à implémenter.  
