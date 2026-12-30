# Heaven Studio — spécification fonctionnelle

**Version de spécification :** HDS-0.1  
**Date de référence de l'audit :** 2026-12-30  
**Statut :** cible fonctionnelle et plan d'intégration. Ce document distingue explicitement le code observé, les prototypes, les contrats spécifiés et les fonctionnalités futures. Il ne constitue pas une déclaration de disponibilité.

## 1. Objet et vocabulaire normatif

Heaven Studio est l'application de développement principale de l'écosystème Heaven. Elle est construite avec Hab et compose les outils du Heaven Development Environment (HDE) dans un workspace cohérent.

Les responsabilités ne doivent pas être confondues :

- **Heaven** fournit le langage, le compilateur, les runtimes, les services natifs, les capacités et les protocoles.
- **Hab** est le framework Web généraliste. Il doit rester utilisable pour des applications sans rapport avec Heaven Studio.
- **Heaven Studio** est une application Hab. Elle orchestre l'expérience du développeur sans réimplémenter le compilateur ni devenir un backend privilégié.
- **HDE** désigne l'ensemble des outils, services, contrats, applications et vues d'ingénierie : REPL, debugger, process manager, resources manager, profiler, qualité, preuves, etc.
- **River** conserve sa frontière propre. Studio peut présenter ses services et ses observations au moyen de contrats explicites ; cette spécification ne lui attribue pas de responsabilité non encore validée.
- **Heaven WASM** est un moteur local complémentaire pour les opérations compatibles, le playground et le mode offline. Il n'est pas l'autorité des processus OS, des ressources natives ou des sessions du serveur.
- **Service natif Heaven** est l'autorité pour les workspaces natifs, builds, tests, exécutions, processus OS, ressources hôte, sessions et outils privilégiés.

Les termes **DOIT**, **NE DOIT PAS**, **DEVRAIT** et **PEUT** expriment respectivement une exigence, une interdiction, une recommandation et une option.

## 2. Objectifs produit

Studio doit permettre de suivre un parcours continu :

    ouvrir un projet -> comprendre -> éditer -> vérifier -> construire
    -> exécuter -> observer -> optimiser -> livrer

Objectifs :

1. développer Heaven depuis Heaven, y compris le compilateur et ses outils ;
2. faire du REPL et du développement guidé par les types des outils de premier rang ;
3. rendre visibles les diagnostics, preuves, transformations MIR et résultats de tests ;
4. relier le code aux exécutions, acteurs, processus, traces, ressources et profils ;
5. exposer LSP et MCP comme services réels, observables et contrôlés par capacités ;
6. fournir une expérience native et navigateur cohérente, sans confondre leurs autorités ;
7. permettre l'optimisation FAST/GREEN mesurée, vérifiée, explicable et réversible ;
8. maintenir une sécurité par moindre privilège et une traçabilité des opérations ;
9. garder les outils utilisables indépendamment de l'interface Studio.

### Hors objectifs

- Transformer Hab en IDE ou en framework spécifique à Heaven.
- Faire du navigateur un hôte privilégié de processus ou de services natifs.
- Simuler un debugger, un serveur LSP/MCP, une preuve ou une métrique absente.
- Imposer WebRTC ou WebTransport comme transport universel.
- Déclarer la distribution OTP, le cluster ou le self-hosting terminés avant leurs critères propres.
- Remplacer les vérificateurs déterministes par un assistant LLM.

## 3. Principes UX et modèle d'interaction

### 3.1 Shell permanent

L'interface comporte cinq zones :

1. **Barre supérieure** : projet/workspace, révision, cible, profil, Build, Run, Debug, statut de connexion.
2. **Navigation principale** : Home, Code, REPL, Proofs, Build, Debug, Runtime, Network, Profiler, Security, Tests, Hab, LSP/MCP, Git/CI, Docs, Settings.
3. **Explorateur latéral** : fichiers, modules, symboles, dépendances, tâches et vues propres au module actif.
4. **Zone centrale** : éditeur ou application-outil active ; onglets et groupes de vues.
5. **Panneau inférieur** : REPL, terminal, tests, preuves, logs, événements, diagnostics et tâches longues.

Un inspecteur contextuel latéral affiche les propriétés de l'élément sélectionné. Les panneaux sont redimensionnables, déplaçables, masquables et restaurables. Les dispositions sont sauvegardées par workspace et par profil d'utilisateur.

### 3.2 Command Palette et recherche

La Command Palette donne accès à toutes les commandes réellement disponibles, avec recherche, raccourcis, contexte, permissions requises et état de disponibilité. Les commandes indisponibles restent découvrables mais sont désactivées avec une explication.

La recherche globale couvre fichiers, symboles, documentation, diagnostics, preuves, résultats de tests, traces et historique. Les résultats conservent leur workspace, révision et emplacement source.

### 3.3 Cohérence du contexte

Tous les panneaux partagent les mêmes références de workspace, révision, document, sélection, build et session d'exécution. Ouvrir un diagnostic mène à la source exacte ; sélectionner une instruction MIR mène à son origine source ; sélectionner un acteur mène à ses événements et ressources.

Aucun panneau ne doit posséder un état divergent non corrélé. Les changements de contexte sont explicites et réversibles.

### 3.4 États visuels obligatoires

Toute fonctionnalité affiche un état parmi :

- **available** : service connecté et opérationnel ;
- **starting / stopping** : transition confirmée ;
- **degraded** : service partiellement disponible, limites listées ;
- **disconnected** : aucune session active ;
- **unsupported** : non pris en charge sur cette cible ;
- **unavailable** : service absent ou non implémenté ;
- **error** : erreur de service ou de protocole.

Un bouton désactivé indique pourquoi. Une requête envoyée n'est jamais présentée comme une opération réussie avant confirmation du service.

## 4. Spécification des écrans et modules

Chaque module suit le même contrat : objectif, interface, interactions, service autoritaire, capacités, tests et critères d'acceptation.

### 4.1 Home — Project Dashboard

**Écran**
- projets récents et workspaces ouverts ;
- branche, commit, changements locaux et provenance ;
- santé du projet : diagnostics, tests, preuves et dette connue ;
- dernier build et durée, derniers tests et résultats ;
- sessions et processus actifs ;
- état des services natifs, WASM, LSP et MCP ;
- alertes de sécurité et capacités ;
- liens directs vers les problèmes à traiter.

**Interactions**
- ouvrir/créer/importer un workspace ;
- reprendre une session ;
- ouvrir un diagnostic, un échec ou une preuve ;
- lancer une commande si les capacités le permettent ;
- filtrer par révision, cible et état.

**Backend** : Workspace Service, VCS Provider, Build/Test Service, HDE snapshots et event stream.

**Capacités** : workspace:read, workspace:create, vcs:read, et capacités séparées pour chaque action mutante.

**Acceptation** : le tableau de bord est reconstruit à partir d'un snapshot autoritaire ; les données périmées sont signalées ; aucune valeur absente n'est transformée en zéro.

### 4.2 Code — Workspace Explorer et Editor

**Écran**
- arborescence et recherche de fichiers ;
- onglets, groupes et vues fractionnées ;
- éditeur multi-fichiers .hvn, Zig, JS, JSON, Markdown et formats pris en charge ;
- coloration syntaxique avec contraste garanti pour les tokens inconnus ;
- diagnostics inline, minimap facultative, gouttière et navigation ;
- symboles, dépendances, références et documentation contextuelle ;
- diff, historique et aperçu des modifications.

**Interactions**
- ouvrir, créer, renommer et enregistrer ;
- go to definition, references, rename et find implementation lorsque supportés ;
- format, quick fix et refactoring uniquement si l'opération est sémantiquement sûre ;
- navigation source <-> AST/Core/MIR ;
- ouvrir un fichier depuis un diagnostic, une preuve, un test ou une trace.

**Backend** : Workspace/File Service ; Language Service (LSP) ; VCS Provider ; Compiler/Indexer.

**Capacités** : workspace:read, workspace:write, language:query, vcs:write pour les actions correspondantes.

**Tests** : encodage, fins de ligne, gros fichiers, changements incrémentaux, chemins invalides, conflits, annulation, sécurité du workspace, navigation multi-modules, contraste et accessibilité clavier.

**Acceptation** : un projet multi-module peut être exploré et modifié sans exécuter le code à l'ouverture ; les positions source restent correctes, y compris avec caractères Unicode et offsets LSP UTF-16.

### 4.3 REPL — Interactive and Type-Driven Development

**Écran**
- prompt et transcript persistants ;
- historique, sessions nommées et contexte de projet ;
- résultat, type inféré, temps et ressources lorsque mesurés ;
- inspecteur de valeurs, environnements, captures et structures ;
- panneau de trous/objectifs et propositions de remplissage ;
- liens vers source, symboles et preuves.

**Interactions**
- évaluer une expression ou un module ;
- charger/recharger un module ;
- inspecter, comparer et exporter une valeur ;
- créer un trou, demander des cas et explorer les objectifs ;
- exécuter une preuve et ouvrir son résultat dans Proof Explorer ;
- comparer les modes natif et WASM sans fusionner leurs identifiants.

**Backend** : Native Evaluation Service ou WASM local explicitement choisi ; Type/Elaboration Service ; Proof Service.

**Capacités** : repl:eval, workspace:read, proof:run selon la cible et l'opération.

**Acceptation** : chaque évaluation possède une session, une révision et un résultat corrélé ; les erreurs d'ingestion et d'évaluation sont structurées ; les sessions WASM et natives sont visuellement distinctes.

### 4.4 Proofs — Proof Explorer

**Écran**
- catalogue des théorèmes, lemmes et obligations ;
- statut : validé, rejeté, incomplet, non supporté, erreur ;
- arbre de preuve et état des buts ;
- hypothèses, contexte, tactiques et historique ;
- trous et obligations restantes ;
- dépendances et provenance du checker.

**Interactions**
- sélectionner une preuve ;
- lancer ou relancer une vérification ;
- examiner un but, une hypothèse et une étape ;
- naviguer vers la source et le résultat REPL ;
- comparer deux preuves ;
- exporter un rapport reproductible.

**Backend** : Proof Service et kernel/checker indépendant ; SMT adapter lorsque disponible.

**Capacités** : proof:read, proof:run, solver:invoke par solveur.

**Acceptation** : un résultat positif provient du checker désigné ; les trous et nœuds inconnus ne sont jamais acceptés comme preuve close ; le résultat est corrélé à la source et à la version du checker.

### 4.5 Build — Compiler and Dependency Explorer

**Écran**
- profils, cibles et options de compilation ;
- graphe modules/dépendances ;
- étapes lexer/parser/elaboration/Core/MIR/optimisation/backend ;
- logs structurés, diagnostics et artefacts ;
- cache, invalidation et provenance ;
- comparaison entre builds.

**Interactions**
- build complet ou incrémental ;
- annuler un job ;
- inspecter une étape et ses entrées/sorties ;
- ouvrir un diagnostic à la source ;
- comparer MIR avant/après transformation ;
- télécharger ou inspecter un artefact.

**Backend** : Build Driver natif ; Compiler Service ; Artifact Store ; Package Service lorsque livré.

**Capacités** : build:run, build:cancel, artifact:read, dependency:manage.

**Acceptation** : un build est un job borné et corrélé ; son statut terminal est confirmé par le superviseur ; les artefacts enregistrent commit, compilateur, cible, options et empreinte des entrées.

### 4.6 Tests — Quality and Verification

**Écran**
- suites, filtres et historique ;
- résultats unitaires, intégration, propriétés, différentiels, fuzz, charge et soundness ;
- couverture lorsque mesurée ;
- seed, budgets, corpus et reproducteur ;
- rapports et régressions par commit.

**Interactions**
- lancer un test ou une campagne ;
- relancer un échec avec le même seed ;
- minimiser un contre-exemple ;
- comparer deux campagnes ;
- ouvrir source, logs, trace et environnement d'exécution.

**Backend** : Test Runner natif/CI ; Fuzzing Service ; Proof/Soundness harness.

**Capacités** : test:run, test:cancel, artifact:read.

**Acceptation** : chaque résultat indique la couverture réellement exécutée, les limites et la provenance ; une campagne partielle n'est jamais présentée comme exhaustive.

### 4.7 Debug — Debugger

**Écran**
- session, cible et état d'exécution ;
- breakpoints et conditions ;
- call stack, frames et variables ;
- watch expressions ;
- événements, exceptions et traces ;
- correspondance source/Core/MIR ;
- inspection mémoire selon les garanties disponibles.

**Interactions**
- pause, resume, step-in, step-over, step-out ;
- poser/retirer un breakpoint ;
- inspecter une frame ou une valeur ;
- suivre une exception et sa propagation ;
- rattacher une trace à un acteur ou une tâche.

**Backend** : Debug Adapter/Runtime Control natif ; source map et MIR metadata.

**Capacités** : debug:attach, debug:control, runtime:inspect.

**Acceptation** : les contrôles ne sont actifs que si une vraie session le permet ; aucune trace de logs n'est présentée comme une pile d'appels ; pause et reprise sont confirmées par le runtime.

### 4.8 Runtime — Process, Actor and Resource Managers

**Écran**
- processus OS et PID, processus Engine, acteurs, tâches et nœuds séparés ;
- supervision, parenté et relations de liens ;
- files/mailboxes, débit et pression ;
- budgets et quotas par portée ;
- consommation CPU, mémoire, allocations, I/O, réseau et énergie avec provenance ;
- état de cycle de vie et historique des transitions.

**Interactions**
- inspecter un processus/acteur/tâche ;
- demander pause, reprise, arrêt ou redémarrage si supporté ;
- drainer un nœud ;
- examiner une mailbox et ses événements selon les permissions ;
- ajuster un budget avec validation serveur ;
- naviguer vers le code à l'origine d'un événement.

**Backend** : Process Manager, Scheduler, Supervisor, Resource Manager et HDE telemetry.

**Capacités** : runtime:inspect, process:control, actor:inspect, resource:read, resource:configure, node:drain.

**Acceptation** : PID, ProcessId Heaven, ActorId, TaskId et NodeId ne sont jamais confondus ; les actions distinguent demande, acceptation et état observé ; chaque métrique indique son périmètre et sa qualité.

### 4.9 Network — Network and Distributed Systems Explorer

**Écran**
- topologie des nœuds et pairs ;
- sessions, transports et états de connexion ;
- WebRTC signaling/DataChannels et statistiques disponibles ;
- latence, débit, pertes et erreurs ;
- jobs distants, placement et historique ;
- identité, domaine, rôles, capacités et révocation.

**Interactions**
- inspecter un pair et sa session ;
- consulter les échanges et erreurs ;
- demander une connexion ou un drainage si autorisé ;
- suivre un job et vérifier son résultat ;
- mettre un pair en quarantaine ou révoquer une capacité selon le rôle.

**Backend** : Network Service, Peer Manager, Node Manager, Scheduler et Zero-Trust authority.

**Capacités** : network:inspect, peer:connect, job:submit-remote, node:drain, credential:revoke.

**Acceptation** : transport, fédération, jobs distants et distribution d'acteurs sont des états distincts ; une connexion n'implique ni confiance ni autorisation.

### 4.10 Profiler — FAST/GREEN and Optimization Studio

**Écran**
- timeline, flame graph et profils CPU ;
- allocations, durée de vie et profils mémoire ;
- latences, I/O, copies et communications ;
- énergie si le provider la mesure ;
- coût de l'instrumentation ;
- comparaison de campagnes avec provenance complète ;
- recommandations et transformations candidates.

**Interactions**
- profiler un build, un test ou une exécution ;
- sélectionner un scope ;
- comparer deux commits ou cibles ;
- ouvrir le code/MIR responsable ;
- générer une proposition d'optimisation ;
- examiner la preuve, les tests et les mesures avant/après ;
- accepter ou annuler une transformation.

**Backend** : Native Observability, Profiler, Benchmark Runner, MIR Optimizer et Evidence Store.

**Capacités** : profile:run, profile:read, optimization:propose, optimization:apply, optimization:revert.

**Acceptation** : FAST (durée/latence) et GREEN (ressources consommées) restent des dimensions séparées ; les valeurs indisponibles ne valent pas zéro ; aucune optimisation n'est appliquée sans validation sémantique et mesure reproductible.

### 4.11 Security — Capability and Audit Center

**Écran**
- capacités accordées, portée et expiration ;
- graphe de délégation ;
- demandes d'autorisation ;
- opérations sensibles et journal d'audit ;
- secrets et références, jamais les valeurs secrètes ;
- dépendances, SBOM et alertes de sécurité ;
- état d'isolation et budgets des jobs.

**Interactions**
- accorder/refuser/révoquer une capacité ;
- inspecter le demandeur, la cible, la portée et la durée ;
- examiner une opération et sa provenance ;
- lancer un audit ou un test adversarial ;
- exporter un rapport sans secret.

**Backend** : Capability Authority, Policy Engine, Audit Store, Dependency/Security Scanner.

**Capacités** : les opérations d'administration exigent une capacité administrative distincte ; la lecture d'audit ne confère aucun droit de mutation.

**Acceptation** : masquer un bouton ne constitue jamais une autorisation ; le serveur revalide chaque commande sensible ; les secrets et credentials ne sont pas inclus dans les logs.

### 4.12 LSP and MCP — Language and Tool Services

**LSP**
- état de connexion et serveur sélectionné ;
- documents ouverts et versions synchronisées ;
- diagnostics et emplacements ;
- hover, completion, symbols, references, rename et actions seulement si supportés ;
- logs, redémarrage et reconnexion.

**MCP**
- clients, handshake et capacités négociées ;
- catalogue d'outils, schémas et permissions ;
- invocation avec paramètres structurés ;
- résultat, erreur, durée, annulation et audit.

**Backend** : serveurs LSP/MCP natifs, session broker et capability bridge.

**Capacités** : language:query, mcp:discover, mcp:invoke:<tool> et capacités propres à chaque outil.

**Acceptation** : le navigateur n'accède jamais directement au stdio ; un outil non autorisé est refusé côté serveur ; les fonctions non implémentées sont signalées comme telles ; aucune réponse simulée n'est affichée comme réelle.

### 4.13 Git and CI/CD

**Écran**
- branches, commits, graph, status et diff ;
- staging, conflits, historique et blame ;
- pull requests, commentaires et revues ;
- workflows, jobs, logs, artefacts et déploiements.

**Interactions**
- stage/unstage, commit, fetch/pull/push selon permissions ;
- résoudre un conflit avec aperçu ;
- créer/consulter une PR ;
- suivre un workflow et télécharger un artefact ;
- comparer les preuves CI et locales.

**Backend** : VCS Provider et CI Provider ; aucun accès direct arbitraire au token depuis le navigateur.

**Capacités** : vcs:read, vcs:write, vcs:push, ci:read, ci:run, avec confirmation selon le risque.

**Acceptation** : toutes les mutations sont auditables et liées à une révision ; les résultats CI sont attribués au SHA réellement testé.

### 4.14 Hab Workbench

**Écran**
- applications et composants Hab ;
- routes, handlers, événements et états réactifs ;
- rendu et aperçu navigateur ;
- requêtes HTTP, WebSocket et WebTransport ;
- ressources, sessions et journaux.

**Interactions**
- lancer un aperçu ;
- inspecter une route ou un composant ;
- envoyer une requête de test ;
- suivre un événement jusqu'au handler ;
- examiner les diagnostics et les limites de sécurité du renderer.

**Backend** : Hab development services et Heaven runtime ; le cœur Hab reste indépendant du domaine IDE.

**Capacités** : workspace/build/test habituelles et capacités réseau dédiées selon l'environnement.

**Acceptation** : les outils Hab restent réutilisables par une application non-IDE ; le contenu non fiable est échappé et les frontières markup/texte sont explicites.

### 4.15 River Workbench

**Écran cible** : état des services River effectivement exposés, flux/continuations/scheduler lorsqu'ils ont un contrat public, ressources et diagnostics associés.

**Interactions** : inspecter, tester et suivre les opérations exposées par les API River versionnées.

**Backend** : services River, sans accès direct de Studio aux structures internes.

**Acceptation** : aucune fonction n'est affichée comme opérationnelle avant que son contrat, son implémentation et ses tests soient présents. Les responsabilités de River restent distinctes de Hab et du cœur Studio.

### 4.16 Reasoning and Assistant Workbench

**Écran**
- moteurs distincts : Knowledge/RDF, CAS, E-Graph, miniKanren, Prolog, SMT ;
- requêtes, prémisses, règles, snapshots, budgets et résultats ;
- provenance et niveau de vérification ;
- assistant conversationnel et propositions de modifications.

**Interactions**
- interroger un moteur ;
- inspecter les prémisses et règles ;
- comparer les résultats ;
- demander une explication ou une proposition de patch ;
- prévisualiser un patch, tests et preuves avant application.

**Backend** : Reasoning Orchestrator, moteurs correspondants, Evidence Store ; LLM backend optionnel et provider-neutral lorsqu'il sera livré.

**Capacités** : capacités de lecture/requête par moteur ; toute mutation de connaissances, modification de fichiers ou invocation d'outil exige une permission séparée.

**Acceptation** : une équivalence E-Graph n'est pas présentée comme une preuve kernel-checkée ; un résultat LLM n'est jamais une preuve ; les budgets et limites de chaque moteur sont visibles.

### 4.17 Docs and Learning

**Écran** : documentation versionnée, références d'API, guides, exemples, livre v2, architecture et décisions.

**Interactions** : recherche, navigation depuis les symboles, exécution contrôlée d'exemples, comparaison avec le commit courant et signalement d'une documentation obsolète.

**Backend** : documentation indexée et générée ; exécution d'exemples via jobs isolés.

**Acceptation** : un exemple affiche le commit/runtime/cible qui l'a validé ; le contenu du livre distingue implémenté, partiel, prototype, spécifié et recherche.

### 4.18 Settings and Workspace Profiles

**Écran** : disposition, raccourcis, thème, polices, préférences éditeur, profils build, cibles, providers et paramètres de session.

**Interactions** : sauvegarder/restaurer un layout, choisir un profil, inspecter les capacités et connexions actives.

**Backend** : préférences côté client non sensibles ; paramètres privilégiés et secrets côté service natif.

**Acceptation** : aucune préférence ne peut élargir une capacité ; les secrets ne sont pas stockés en clair dans le workspace.

## 5. Contrats de services et de données

### 5.1 Identifiants canoniques

Les entités suivantes possèdent des identifiants distincts et corrélables :

- workspace_id, revision_id, document_id ;
- build_id, test_run_id, artifact_id ;
- run_id, debug_session_id ;
- process_id, os_pid, actor_id, task_id, node_id ;
- trace_id, span_id, event_id, stream_id ;
- proof_check_id, profile_id, lsp_session_id, mcp_session_id.

Un identifiant d'une famille ne peut pas être utilisé comme identifiant d'une autre famille.

### 5.2 Envelope de commande

Les noms ci-dessous illustrent le contrat logique ; le schéma sérialisé doit être versionné et validé :

    {
      "protocol": "heaven.studio.v1",
      "request_id": "opaque-request-id",
      "workspace_id": "opaque-workspace-id",
      "session_id": "opaque-session-id",
      "command": "build.start",
      "arguments": {},
      "budget": {
        "timeout_ms": 60000,
        "max_output_bytes": 1048576
      }
    }

La réponse distingue au minimum accepted, rejected, completed, failed, cancelled et expired. Les travaux longs reçoivent un job_id. L'acceptation d'une commande n'est pas sa réussite.

### 5.3 Événements et snapshots

Chaque événement expose protocol_version, event_id, stream_id, sequence, horodatage monotone, source, type, workspace/session et corrélation request/job. Les doublons sont dédupliqués. Un trou de séquence déclenche une resynchronisation depuis un snapshot cohérent et son curseur.

Les métriques exposent valeur, unité, portée, source, méthode, précision, coût de collecte, horodatage et qualité (measured, estimated, partial, unavailable, not_collected, error). Une valeur indisponible n'est jamais codée comme zéro.

### 5.4 Transports

- **HTTP(S)** : commandes courtes, snapshots, documents, métadonnées et artefacts.
- **WSS** : événements, diagnostics, logs et streaming bidirectionnel initial.
- **WebTransport** : évolution possible après mesures, compatibilité navigateur et stratégie de repli.
- **WebRTC DataChannel** : P2P spécialisé ; ne remplace ni l'autorité native ni le contrôle d'accès.
- **APIs Web** : présentation, workers, stockage local, presse-papiers ; aucun privilège OS implicite.

Le transport est indépendant de l'identité et des permissions. Le choix initial recommandé est HTTP(S) + WSS pour Studio natif, avec WASM local séparé. WebTransport et WebRTC ne sont adoptés que pour des besoins mesurés.

## 6. Sécurité et modèle de capacités

1. Loopback est le défaut du service de développement ; exposition réseau explicite, authentifiée et auditée.
2. Le service natif authentifie la session, vérifie le workspace et autorise chaque commande.
3. Les capacités sont minimales, limitées par ressource, portée, durée et action.
4. Lecture, mutation, exécution, contrôle runtime et administration sont des permissions distinctes.
5. Le navigateur ne reçoit jamais les secrets du service ni un accès direct à stdio.
6. L'ouverture/indexation d'un workspace n'exécute pas son code.
7. Les jobs sont isolés et bornés en temps, mémoire, CPU, taille des sorties et accès réseau.
8. Les messages inter-fenêtres valident origine, source, version, session, séquence et schéma.
9. Les logs sont bornés et expurgés des secrets ; les entrées projet, diagnostics, logs et patches générés sont non fiables.
10. Les actions destructrices, réseau distant, push, installation et administration demandent une autorisation explicite.
11. Les opérations sensibles sont auditées ; une révocation est appliquée côté serveur.
12. Le LLM propose ; les vérificateurs, tests et politiques déterminent ce qui peut être accepté.

## 7. Audit de l'existant — référence main du 2026-12-30

Cet audit est une lecture du code et des spécifications à la révision ac31278231fe44ba932225b26efd37c9db67d33a. Il ne remplace pas l'exécution des tests navigateur ni un test manuel sur toutes les cibles.

### 7.1 Surfaces visibles

| Surface | Constat observé | Statut |
|---|---|---|
| /hab/ide | Entrée Hab présentée comme voie Studio ; le parcours reste adossé aux frames de l'IDE historique | prototype/intégration partielle |
| /ide.html | Shell statique historique avec Editor, REPL, Debugger et Process en iframes | prototype |
| Editor | textarea et surcouche de coloration ; actions Run/Prove/Save/Load ; correction de contraste en PR #869 non fusionnée à la date d'audit | partiel |
| Run | chemin WASM local via wasm-core.js et editor-run.js ; pas un workflow natif complet | partiel |
| PROVE | demande générique via BroadcastChannel, sans résultat corrélé fiable dans l'éditeur | non fiable, suivi #870 |
| REPL | exécution WASM et transcript, historique et certains statuts ; intégration native/Studio non unifiée | partiel |
| Debugger | panneau explicitement « logs only » ; commandes Step/Continue désactivées | placeholder honnête |
| Process | métriques Store/WASM et compteurs/tâches partiels ; ne représente pas encore le Process Manager natif complet | partiel |
| LSP | serveur natif présent avec initialize, diagnostics, hover, completion et document symbols ; capacités et handlers incomplets | partiel, non intégré visuellement |
| MCP | dispatcher et outils internes présents ; parser/transport/intégration browser et permissions à compléter | partiel, non intégré visuellement |
| Build/Test | commandes et suites existent côté dépôt ; workflow unifié depuis Studio non établi par cet audit | non intégré de bout en bout |
| Git/CI | aucune surface Git/CI intégrée constatée dans le shell IDE inspecté | absent du shell |
| Profiler | outils et contrats de mesure existent dans le dépôt ; panneau Studio intégré non constaté | absent du shell |
| Security Center | aucune vue de capacités/audit dans le shell inspecté | absent du shell |
| Network Explorer | aucune vue réseau distribuée intégrée dans le shell inspecté | absent du shell |
| Docs | page docs et livre existent ; navigation contextuelle depuis l'éditeur non établie | partiel |
| River Workbench | aucun panneau Studio fonctionnel démontré par cet audit | à spécifier par contrat |

### 7.2 Écarts UI immédiats

Le shell historique src/vessel/public/ide.html expose quatre frames seulement : Editor, REPL, Debugger et Process. Sa grille 2x2 n'est pas un système complet de docking. Les frames ne partagent pas encore un modèle de workspace, de révision et de session unifié.

Le panneau Debugger affiche « logs only » et des commandes désactivées : il ne faut pas le présenter comme un debugger opérationnel. Le panneau Process montre principalement des métriques WASM/Store et des tâches de preuve : il ne remplace pas un gestionnaire de processus natifs.

Le code de l'éditeur présente des actions Run/Prove et un output local. Les échanges inter-frames historiques reposent sur des messages ad hoc ; ils doivent migrer vers le bridge versionné et corrélé. Les problèmes PROVE et LSP/MCP sont déjà suivis respectivement par #870 et #871.

### 7.3 Décision d'entrée

- /hab/ide devient l'entrée canonique de Heaven Studio.
- /ide.html est une surface historique à conserver pendant migration, puis à rediriger ou retirer après parité fonctionnelle et tests.
- /editor-frame.html, /repl-frame.html, /debugger-frame.html et /process-frame.html ne doivent pas devenir l'architecture permanente. Les outils doivent devenir des vues composables partageant les contrats HDE.
- Les écrans peuvent être livrés progressivement ; les états indisponibles doivent rester explicites.

## 8. Plan de livraison en chantiers parallèles

Les chantiers sont indépendants autant que possible, partagent des contrats versionnés et convergent par intégration continue. Les issues déjà ouvertes sont réutilisées ; ne pas créer de doublons.

| Rail | Périmètre | Issues existantes / repères | Dépendances et sortie |
|---|---|---|---|
| S0 — Contrats et bridge | envelopes, sessions, jobs, snapshots, événements, corrélation, transport | #657, #691, #789, #705 | contrat commun ; requis avant commandes Studio réelles |
| S1 — Shell et éditeur | layout Hab, workspace explorer, navigation, accessibilité, /hab/ide canonique | #660, #704, #869 | peut avancer sur contrats simulés de test, jamais afficher de faux état live |
| S2 — REPL et preuves | REPL de projet, requêtes typées, PROVE corrélé, Proof panel | #870, #828, _repl_type_driven_development.md | dépend de S0 pour les résultats natifs ; WASM local reste autonome |
| S3 — Langage LSP/MCP | sessions LSP/MCP réelles, panels, capabilities, logs et tests | #677, #683, #684, #696, #700, #871 | dépend de S0 et du security bridge ; conserve protocoles dédiés |
| S4 — Build, tests et VCS | jobs build/test, graph, artefacts, Git/CI provider | #690, #701, #685 | build/test via même service que CLI/CI ; VCS fournisseur isolé |
| S5 — Runtime HDE | process/actor/task manager, debugger réel, resources manager, snapshots | #659, #695, #699, #657, #691 | dépend des APIs runtime et de l'identité/corrélation S0 |
| S6 — Profiler et optimisation | profils, provenance, comparaison FAST/GREEN, optimisation réversible | #503, #508, #509, #517, #658, #812 | dépend des contrats métriques et de l'évidence ; mesure native prioritaire |
| S7 — Sécurité | sessions/workspaces, capabilities, audit, bind, CORS, renderer, jobs isolés | #692, #710, #780, #781, #708 | transversal ; doit précéder toute exposition distante ou mutation sensible |
| S8 — Hab et River | workbench Hab réutilisable, intégration River selon contrats réels | #688, #704 et spécifications Hab/River | ne pas déplacer la logique IDE dans Hab ; ne pas présumer les APIs River |
| S9 — Raisonnement et assistant | moteurs symboliques, provenance, assistant à permissions | #702, #703, #709 | moteurs séparés ; LLM après contrats et politique D10/P5 |

### 8.1 Ordonnancement

**Peuvent avancer immédiatement en parallèle**
- S1 : design system, layout, navigation et workspace explorer ;
- S2 : contrat PROVE et panneau Proof ;
- S3 : audit/correctifs LSP et MCP en sessions hermétiques ;
- S4 : contrat build/test/VCS et vues de résultats ;
- S5 : inventaire runtime et API d'observation ;
- S6 : provenance de profils et expérience de comparaison ;
- S7 : threat model, tests et durcissement des frontières ;
- S8 : composants Hab génériques et contrat d'intégration River ;
- S9 : UX de provenance des moteurs, sans prétendre à une intégration complète.

**Intégration requise avant activation**
- S0 fournit les envelopes, sessions, jobs, événements et snapshots.
- S7 valide les permissions et la politique d'exposition.
- Les modules branchent ensuite leurs services réels et leurs tests E2E.
- Le passage d'une vue prototype à available exige une preuve d'intégration sur la cible annoncée.

### 8.2 Gates de convergence

- **G0 — Protocol** : schémas versionnés, tests de compatibilité, limites, corrélation et reprise.
- **G1 — Security** : authentification, autorisation côté serveur, confinement workspace, quotas, audit et tests négatifs.
- **G2 — Vertical slice** : ouvrir workspace, modifier fichier, diagnostic LSP, build, test, run et résultat visible.
- **G3 — Runtime slice** : session native, processus/acteur identifiés, traces corrélées et commandes confirmées.
- **G4 — Quality slice** : preuve, test, benchmark et profil liés au même commit et à la même cible.
- **G5 — Studio dogfooding** : ouvrir Heaven, construire/tester Heaven et inspecter ses propres services.
- **G6 — Heaven-native** : uniquement lorsque les gates du self-hosting sont validées ; Zig reste bootstrap tant que nécessaire.

## 9. Stratégie de test

### 9.1 Tests de contrat
- validation JSON Schema et version de protocole ;
- IDs, corrélation, déduplication et séquences ;
- snapshot/delta, reprise et resynchronisation ;
- budgets, annulation, expiration et sorties bornées ;
- capacités manquantes, expirées et révoquées ;
- transport fermé, interrompu, lent ou malformé.

### 9.2 Tests navigateur
- ouverture d'un workspace propre et multi-module ;
- édition, sauvegarde, diagnostic, navigation et restauration layout ;
- REPL local WASM et session native distincts ;
- PROVE réussi, rejeté, incomplet, non supporté, timeout et réponse dupliquée ;
- LSP/MCP déconnecté, connecté, permission refusée, message invalide et redémarrage ;
- build/test/run avec sortie corrélée ;
- debugger indisponible sans session, puis commandes réelles avec session ;
- process/actor/resource views avec scopes et qualités de métriques ;
- accessibilité clavier, responsive et contraste.

### 9.3 Tests de sécurité
- origine/source inter-frame incorrecte ;
- CSRF, Host/Origin et CORS selon le mode d'authentification ;
- traversal, liens symboliques, course TOCTOU et chemins hors workspace ;
- entrée surdimensionnée, JSON malformé, flood, lenteur et backpressure ;
- capability absente, expirée, révoquée ou trop large ;
- fuite de secrets dans les logs ;
- code de workspace non exécuté à l'ouverture ;
- refus serveur des opérations non autorisées même si le client les émet directement.

### 9.4 Tests de performance et GREEN
- coût du shell et du rendu de grands workspaces ;
- mémoire et CPU de l'interface ;
- latence des événements et diagnostics ;
- coût d'instrumentation du profiler ;
- nombre de processus/événements affichables avec virtualisation ;
- mesures natives et navigateur séparées ;
- protocole reproductible avec commit, machine, cible, charge, répétitions et qualité des compteurs.

## 10. Critères de qualité transversaux

- Réactivité : les opérations longues sont asynchrones et annulables.
- Accessibilité : clavier, focus, contrastes et annonces d'état.
- Sobriété : virtualisation des listes, limites d'événements et consommation mesurée.
- Robustesse : reconnexion, snapshot cohérent et erreurs structurées.
- Extensibilité : nouveaux outils branchés par contrats et permissions, sans modifier le cœur Hab.
- Traçabilité : chaque résultat pointe vers workspace, commit, cible, service et job.
- Exactitude épistémique : disponibilité, mesure, estimation, absence et preuve restent distinctes.
- Documentation : spécifications, décisions, livre, exemples et captures sont synchronisés avec les implémentations réellement validées.

## 11. Documents et issues associés

- [Architecture de la suite Web](./_web_suite_architecture.md)
- [Heaven Web IDE](./_heaven_web_ide.md)
- [Heaven Development Environment](./_heaven_development_environment.md)
- [Contrat de bridge Hab](https://github.com/aziz-abouchi/heaven/issues/789)
- [Snapshots et deltas HDE](https://github.com/aziz-abouchi/heaven/issues/691)
- [Sécurité des sessions/workspaces](https://github.com/aziz-abouchi/heaven/issues/692)
- [PROVE corrélé](https://github.com/aziz-abouchi/heaven/issues/870)
- [Panneaux LSP/MCP](https://github.com/aziz-abouchi/heaven/issues/871)
- [Workflow navigateur E2E](https://github.com/aziz-abouchi/heaven/issues/690)
- [Raisonnement Studio](https://github.com/aziz-abouchi/heaven/issues/703)
- [Roadmap produit](../PRODUCT_ROADMAP.md)

## 12. Règle de statut

Chaque ligne de roadmap doit annoncer séparément :
- statut du code ;
- statut des tests ;
- cible prise en charge ;
- commit exact ;
- limites restantes.

Une maquette, un écran, une API non branchée, un test unitaire isolé ou une CI exécutée sur un autre SHA ne permet pas de déclarer une fonctionnalité livrée.
