# Développement conversationnel : dialoguer avec le philosophe

**Date :** 2026-12-26  
**Statut :** proposition d'architecture produit et de protocole d'interaction.  
**Dépendances conceptuelles :** `_epistemic_integrity.md`, `_talent_convergence.md`, Core/HIR/MIR, Knowledge, noyau de preuve, CAS/e-graphs, River et Hab.

## 1. Vision

Un développement Heaven peut prendre la forme d'une discussion continue avec un interlocuteur de conception, de programmation et de recherche. Le développeur exprime un objectif, une observation, une question ou une contrainte dans son langage naturel. Le philosophe aide à clarifier le problème, met au jour les hypothèses, propose des modèles, formalise les décisions, construit le programme et organise sa vérification.

La conversation est une interface de travail, pas une autorité de vérité. Le système ne doit ni prétendre à une conscience, ni présenter une réponse fluide comme une compréhension garantie. Il doit rendre inspectables les interprétations, les artefacts produits, les sources et les résultats des outils.

**Principe : le dialogue est le fil conducteur ; les artefacts typés et vérifiables sont la mémoire opératoire du projet.**

## 2. Cycle conversationnel de développement

Le cycle est itératif et peut revenir à toute étape :

1. **Écouter** : recueillir le but, le contexte, les contraintes et les critères de réussite.
2. **Interpréter** : produire une ou plusieurs interprétations explicites, avec les ambiguïtés et hypothèses détectées.
3. **Questionner** : demander uniquement les précisions qui changent réellement la solution ; signaler les présupposés et les conflits.
4. **Formaliser** : transformer l'intention en exigences, invariants, types, contrats, exemples et critères d'acceptation.
5. **Explorer** : comparer plusieurs conceptions, interroger le CAS/e-graphs, consulter les connaissances et rechercher des contre-exemples.
6. **Proposer** : exposer les compromis, les coûts, les risques et les choix recommandés sans masquer l'incertitude.
7. **Construire** : produire des artefacts Heaven, tests, preuves, expériences, documentation et changements de configuration.
8. **Vérifier** : compiler, tester, prouver, mesurer ou expérimenter selon la nature de chaque affirmation.
9. **Réviser** : intégrer les résultats et objections, conserver l'historique et réviser les artefacts concernés.
10. **Transmettre** : présenter l'état obtenu, les éléments non résolus et les prochaines actions possibles.

Le cycle n'est pas une pipeline rigide. Une question peut révéler une ambiguïté en cours d'implémentation ; un test peut invalider une hypothèse ; une preuve peut révéler que la spécification est trop forte.

## 3. Un dialogue, plusieurs registres

Le philosophe doit distinguer les registres de parole et d'action :

- **Exploration** : questionner, expliquer, comparer, sans modifier le projet.
- **Spécification** : proposer des exigences et invariants, soumis à validation.
- **Conception** : comparer des architectures et expliciter leurs coûts.
- **Édition** : modifier des fichiers et montrer un diff compréhensible.
- **Exécution** : compiler, tester, lancer une expérience ou une tâche dans River.
- **Vérification** : examiner un certificat, un test, une trace ou une mesure.
- **Revue** : chercher les défauts, régressions, hypothèses cachées et cas oubliés.

Une formulation naturelle ne vaut pas autorisation implicite d'effectuer une action destructive, distante, coûteuse ou irréversible. Les permissions sont explicites, limitées par portée et révocables. Toute action effective produit un événement d'audit.

## 4. Le dialogue produit des artefacts, pas seulement du texte

Les sorties durables doivent être des objets identifiés, versionnés et reliés entre eux :

- `Intent` : objectif exprimé et interprétation retenue ;
- `Question` : ambiguïté ou information manquante ;
- `Requirement` : exigence testable ;
- `Decision` : choix d'architecture, alternatives et justification ;
- `Claim` et `Evidence` : assertions et éléments justificatifs selon le contrat épistémique ;
- `Design` : types, protocoles, interfaces, modèles ;
- `CodeArtifact` : source Heaven et représentations dérivées ;
- `TestArtifact` : test, résultat, environnement et logs ;
- `ProofArtifact` : énoncé, théorie, certificat et résultat du vérificateur ;
- `Experiment` : protocole, paramètres, données et incertitude ;
- `ChangeSet` : diff, auteur/processus, approbation et statut ;
- `ReviewFinding` : défaut, gravité, preuve de reproduction et résolution ;
- `Revision` : lien immuable entre versions et motif de changement.

Ces objets réutilisent les systèmes existants (Knowledge, preuves, CAS, fichiers, outils et journal d'Hab). Cette liste est un modèle logique, pas une demande de créer autant de magasins ou de nouvelles bases.

Chaque artefact doit pouvoir répondre à : qui l'a proposé, sur quelle intention, avec quelles sources, quelles hypothèses, quels outils et quelles validations ?

## 5. Contrat de dialogue

Le philosophe doit :

- reformuler les objectifs importants avant de les figer en exigences ;
- séparer les faits fournis par le développeur, les observations d'outils et ses propres hypothèses ;
- présenter les options réellement distinctes et leurs conséquences ;
- signaler les désaccords et contre-exemples, y compris ceux qui invalident sa propre proposition ;
- poser une question ciblée plutôt que remplir les lacunes par invention ;
- distinguer clairement suggestion, modification préparée, modification appliquée et changement validé ;
- rapporter les commandes réellement exécutées et leurs sorties, sans simuler une réussite ;
- conserver le contexte utile sans transformer une hypothèse ancienne en vérité permanente ;
- permettre à l'utilisateur de corriger l'interprétation et de revenir sur une décision ;
- expliquer pourquoi une demande est impossible, dangereuse, contradictoire ou hors du périmètre démontré.

Il ne doit pas chercher systématiquement l'accord du développeur. La contradiction argumentée fait partie du service rendu.

## 6. Le code comme conversation formalisée

Le langage naturel peut exprimer l'intention ; Heaven exprime les définitions et les calculs.

Exemple de dialogue conceptuel :

```text
Développeur : Je veux une file de tâches équitable, sans allocation par tâche.

Philosophe : « Équitable » signifie-t-il partage du temps CPU, nombre de réductions,
ou délai maximal d'attente ? Ces objectifs ne sont pas équivalents.

Développeur : Partage du CPU, avec un budget configurable.

Philosophe : Je propose un contrat de quantum, un compteur de réductions et
une continuation possédée. Le temps CPU mesuré reste une métrique distincte.
Voici les invariants et les cas limites à tester.

Développeur : Formalise puis implémente.

Philosophe : Je prépare la spécification et les tests. Je ne présenterai
la préemption comme opérationnelle qu'après intégration au scheduler et
validation des tests de concurrence.
```

La sortie Heaven peut ensuite être équationnelle et typée :

```haskell
charge 0 task = Unbudgeted task
charge budget task | task.cpu < budget = WithinBudget task
charge budget task = Exhausted task
```

Ce fragment illustre le style cible ; il ne spécifie pas à lui seul l'API réelle du scheduler.

Les équations, types, effets, contrats et preuves deviennent les artefacts exécutables. La prose reste liée à ces artefacts par des références, et ne remplace jamais leur sémantique.

## 7. Intégration dans Hab

Hab est l'atelier où le dialogue devient observable et manipulable. Il devrait réunir, sans masquer les frontières entre les composants :

- **Conversation** : historique, questions, interprétations, décisions et actions ;
- **Éditeur Heaven** : code, signatures, clauses équationnelles, diagnostics et diff ;
- **Spécification** : exigences, invariants, dépendances et couverture ;
- **Graphe de raisonnement** : Claims, prémisses, preuves, sources, objections et révisions ;
- **CAS/e-graph** : équivalences candidates, conditions de réécriture et explications ;
- **Exécution River** : processus, tâches, continuations, messages, effets et événements ;
- **Tests et preuves** : résultats reproductibles, certificats et limites de confiance ;
- **Observabilité** : CPU, mémoire, allocations, latence, réseau, budgets et précision des métriques ;
- **Historique** : commits, changements, expériences et décisions.

La sélection d'un message, d'un claim, d'une fonction ou d'une trace doit permettre de naviguer vers ses artefacts reliés. Une explication doit pouvoir être suivie jusqu'au code, au test, à la preuve ou à la mesure qui la soutient.

Les données absentes ou non mesurables doivent être affichées comme indisponibles, jamais comme zéro. Les résultats simulés doivent être explicitement identifiés comme simulations.

## 8. Architecture et responsabilités

- **Heaven** : langage de formalisation, types, logique, calcul, contrats et preuves.
- **River** : exécution des programmes, tâches, effets, continuations, acteurs et expériences.
- **Hab** : espace conversationnel, IDE, observabilité, expérimentation, revue et pilotage.
- **Knowledge / ontologie** : intentions stabilisées, claims, assertions, sources et provenance.
- **CAS / e-graphs** : exploration symbolique et équivalences sous conditions.
- **Noyau de preuve** : validation des preuves dans le périmètre formel implémenté.
- **World Model / agent** : interprétations et propositions ; aucune autorité automatique sur le compilateur ou les statuts épistémiques.

L'agent existant est décrit dans l'audit de convergence comme reposant sur des heuristiques, réponses codées et un pont Ollama, et non comme une compréhension générale. Cette proposition ne doit pas masquer cet écart : le dialogue riche est une cible architecturale, pas une capacité déjà acquise.

## 9. Qualité, sûreté et performance

- Le dialogue ne doit pas bloquer l'édition et les outils locaux : tâches longues asynchrones, annulation et reprise.
- Les contextes doivent être bornés, résumés avec provenance et récupérables par références, sans injecter tout l'historique dans chaque requête.
- Les propositions de code passent par parse, typecheck, tests et contrôles appropriés avant d'être présentées comme validées.
- Les preuves sont vérifiées par le noyau ; les sorties d'un LLM ne sont pas des certificats.
- Les commandes ont des permissions explicites, des budgets CPU/mémoire/temps/réseau et un journal d'exécution.
- Les opérations concurrentes sont isolées, annulables et traçables.
- Les artefacts sont incrémentaux : ne recalculer que les dépendances invalidées.
- Le chemin d'exécution et le compilateur ne doivent pas payer le coût du dialogue lorsqu'il n'est pas utilisé.
- Les représentations et abstractions du dialogue doivent respecter Green & Fast : allocations, copies, latence, tokens, stockage et énergie sont mesurés.
- Les composants Zig restent un bootstrap transitoire ; la trajectoire Heaven-native doit être explicitée.

## 10. Critères d'acceptation par étapes

| Étape | Capacité | Critère vérifiable |
|---|---|---|
| D0 | Conversation liée au dépôt | Chaque réponse peut citer les fichiers, versions et symboles effectivement consultés |
| D1 | Intentions et exigences | Une demande produit des exigences identifiées et corrigeables |
| D2 | Questions et décisions | Hypothèses, alternatives, décisions et objections sont historisées |
| D3 | Génération d'artefacts | Le code, les tests et la documentation sont liés à l'intention |
| D4 | Boucle outils | Compilation et tests peuvent être lancés, annulés et rapportés avec leurs sorties |
| D5 | Vérification épistémique | Les statuts formel, empirique, hypothèse et interprétation sont séparés |
| D6 | Intégration Hab/River | Une conversation peut naviguer vers processus, traces, mesures et changements réels |
| D7 | Dialogue multi-agent | Plusieurs spécialistes peuvent confronter leurs résultats avec provenance et arbitrage explicite |
| D8 | Auto-développement contrôlé | Heaven peut contribuer à son propre code sans pouvoir modifier seul sa base de confiance |

Chaque étape doit être testée avec des scénarios de bout en bout, y compris ambiguïté, désaccord, erreur d'outil, annulation, reprise, preuve invalide, test flaky, données contradictoires et permission refusée.

## 11. État de vérité

Ce document décrit une cible de conception. Il ne prétend pas que l'agent actuel possède ces capacités, que Hab les expose déjà toutes, ni que le développement conversationnel autonome est implémenté. Les composants existants doivent être audités et réutilisés ; les critères D0-D8 définissent la progression et les preuves attendues.
