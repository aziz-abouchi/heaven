# Architecture de la suite Web Heaven

**Statut :** architecture cible consolidée ; audit source complémentaire sur `main` au 2026-12-30. Les constats ci-dessous décrivent le code observé, pas une validation d'exécution. Ce document relie les contrats et chantiers ; il ne signifie pas que toutes les routes, transports ou vues sont implémentés.

## 1. Objectif et vocabulaire

La suite Web doit permettre de développer, observer et administrer Heaven depuis un navigateur, sans déplacer l'autorité du runtime natif dans le navigateur.

- **Heaven** : langage, compilateur, runtime et services natifs.
- **Hab** : framework Web généraliste, réutilisable pour des applications Heaven ou non.
- **Heaven Studio** : application construite avec Hab ; elle compose éditeur, build/run, diagnostics, Git, raisonnement, observabilité et assistant.
- **HDE (Heaven Development Environment)** : ensemble des applications, outils, contrats et vues qui aident à développer et exploiter Heaven. HDE n'est ni Hab ni un serveur.
- **WASM navigateur** : moteur local complémentaire, notamment playground/offline et opérations compatibles avec ses capacités. Il n'est pas l'autorité des processus OS ni un second backend partagé.
- **Service natif Heaven** : point d'autorité pour workspaces natifs, compilations, tests, exécutions, processus, ressources, sessions et accès aux outils internes.

La séparation Hab / Studio déjà décrite dans `_heaven_web_ide.md` et `_heaven_development_environment.md` reste normative.

## 2. Modèle d'autorité

```text
Navigateur
  ├── Hab UI / Heaven Studio
  ├── Web APIs (DOM, stockage local, clipboard, workers...)
  └── Heaven WASM (calcul local explicitement disponible)
          │
          │ contrats versionnés : commandes, résultats, événements
          ▼
Service natif Heaven
  ├── Workspace / fichiers / Git
  ├── Build / tests / Run / Debug
  ├── Processus OS / PID / acteurs / tâches
  ├── LSP et MCP internes
  ├── HDE snapshots, événements et métriques
  └── Ontologie / CAS / E-Graph / miniKanren / Prolog
```

Règles :

1. Les processus, PID, sockets natifs, builds et ressources OS sont créés et supervisés par le runtime natif.
2. Le navigateur affiche l'état reçu ; il ne fabrique pas un état « réussi » à partir d'une commande envoyée.
3. WASM peut exécuter localement un travail explicitement compatible, mais ses handles, identifiants Store et métriques ne sont pas confondus avec ceux du natif.
4. Le mode local mono-nœud doit fonctionner sans cluster, fédération ou distribution OTP.
5. Les fonctions indisponibles sur une cible sont annoncées comme indisponibles, jamais simulées.

## 3. Contrats et transports

### 3.1 Contrat applicatif

Les commandes et événements sont des contrats typés, versionnés et indépendants du transport. Chaque commande porte au minimum :

- version de schéma/protocole ;
- `request_id` et, si elle démarre un travail, `job_id` ;
- `workspace_id` et `session_id` quand applicables ;
- action et paramètres validés ;
- limites/budgets et politique d'annulation.

Les événements portent `event_id`, séquence monotone par flux, horodatage, version de schéma, source, corrélation (`request_id`/`job_id`) et workspace/session. Les consommateurs doivent détecter les trous de séquence et demander un snapshot/resynchronisation.

Un snapshot est cohérent à un curseur donné. Les deltas ne s'appliquent qu'à la bonne génération et au bon curseur ; sinon le client abandonne les deltas et recharge un snapshot. La reconnexion ne suppose pas que le navigateur a conservé tous les événements.

### 3.2 Choix de transport

| Transport | Rôle proposé | Limites / décision |
|---|---|---|
| HTTP(S) | API requête/réponse, commandes, snapshots, téléchargement d'artefacts | Premier contrat à stabiliser ; auth et autorisation par workspace |
| WebSocket sécurisé (WSS) | événements HDE, logs, diagnostics et streaming bidirectionnel | Choix initial pour flux interactifs ; framing, backpressure, reprise et quotas requis |
| WebTransport | transport futur pour multiplexage/streams/datagrammes | Pas un prérequis ; adopter seulement après mesure, support navigateur et plan de repli |
| WebRTC DataChannel | P2P spécialisé, pair-à-pair et transfert direct | Ne remplace ni l'API native ni le contrôle d'accès ; identité liée au canal authentifié |
| APIs Web navigateur | DOM, stockage local, clipboard, workers, notifications | Capacités du navigateur, sans privilège implicite sur la machine hôte |

Le transport ne définit jamais l'identité ni les droits. Le signaling WebRTC ne prouve pas l'identité d'un pair.

### 3.3 Cycle de vie des jobs

Une commande de build/run crée un job identifié. Le client observe les transitions confirmées : accepté, en file, en cours, terminé, échoué, annulé ou expiré. Les événements peuvent être dupliqués ; les consommateurs utilisent les IDs et séquences pour dédupliquer. L'annulation est une requête, pas une promesse : son succès est confirmé seulement lorsque le superviseur rapporte l'état effectif.

Les jobs doivent être bornés (temps, mémoire, CPU, taille des sorties), annulables, supervisés et reaped. Les erreurs et résultats partiels restent visibles.

## 4. HDE : modèle d'observation unifié

Les entités de premier rang comprennent :

- Workspace, Session, Build, TestRun, Run, Process, OS PID ;
- Actor, Task, Mailbox, Node, DebugSession, Trace ;
- Artifact, Diagnostic, LspSession, McpSession ;
- ReasoningQuery, EngineRun, Evidence, ProofCheck.

Les relations expriment parenté, causalité, propriété et provenance. Ne pas fusionner les identifiants locaux : un PID, un ActorId, un TaskId, un Expr.Id et un KnowledgeId sont des espaces distincts.

### Métriques

Toute métrique doit conserver valeur, unité, périmètre, source, méthode, précision, horodatage et statut. Distinguer strictement :

- valeur mesurée à zéro ;
- indisponible sur cette plateforme ;
- non collectée ;
- mesure partielle ;
- erreur de collecte.

Ne jamais convertir une absence en zéro. CPU, mémoire, allocations, I/O, réseau et énergie ne sont comparables que si périmètres et méthodes le sont. Pour les processus courts, privilégier les compteurs fournis à la fin du processus (par ex. wait/rusage quand supporté) plutôt qu'un échantillonnage qui rate les processus éphémères.

## 5. Sécurité du service Web

- Loopback reste le défaut de développement.
- L'exposition LAN/remote est opt-in, documentée et soumise à authentification, autorisation workspace/session, limites et audit.
- Host et Origin doivent être validés ; WebSocket doit appliquer la même politique.
- La terminaison TLS et les proxys de confiance sont explicites ; ne pas faire confiance aux en-têtes forwarded venant d'un client arbitraire.
- Les chemins workspace/assets sont confinés à une racine canonique, avec défense contre traversal, liens symboliques et course TOCTOU.
- Les actions mutantes (écriture, suppression, lancement, arrêt, Git push, installation d'extensions) exigent des capacités minimales et, selon le risque, une confirmation.
- Les journaux n'exposent ni secrets, ni jetons, ni clés privées.

L'écoute actuelle auditée dans `src/platform/net_sockets.zig::listenTcp` est IPv4 loopback `127.0.0.1`. Ce constat est un état du code au commit audité, pas une garantie permanente ; #710 suit la politique de bind.

## 6. Intégration LSP et MCP internes

Le premier dogfooding doit consommer les serveurs LSP et MCP de Heaven eux-mêmes, via des sessions réelles et un harness hermétique :

- LSP : JSON-RPC, framing borné, lifecycle multi-documents, diagnostics, navigation et complétion seulement si implémentées.
- MCP : framing incrémental borné, écritures complètes, registre visible, validation JSON Schema et permissions par outil.
- Les protocoles restent sur leurs canaux dédiés ; stdout ne contient que le protocole.
- Le navigateur ne reçoit que les capacités explicitement exposées par la session native.

Références : #677, #683, #684, #696, #700.

## 7. Raisonnement et assistant

Le Workbench expose les moteurs Heaven sans les fusionner :

- KnowledgeStore/RDF et RDFS ;
- CAS et E-Graph ;
- miniKanren Store-based ;
- Prolog SLD ;
- orchestrateur et contrat d'évidence.

Leur maturité est différente : RDFS reste partiel ; miniKanren n'est pas encore un moteur général complet de goals ; Prolog utilise actuellement des termes chaîne et une résolution bornée ; une équivalence E-Graph n'est pas une preuve kernel-checkée. Les réponses affichent moteur, snapshot, règles, prémisses, budgets et niveau de confiance.

L'assistant LLM suit D10 : orchestration, tool calls, politiques, vérification et provenance en Heaven ; inférence via backend FFI initial (llama.cpp/candle) après P5. Le LLM propose ; les moteurs déterministes raisonnent ; un vérificateur indépendant décide ce qui est démontré. Il ne peut ni s'attribuer une preuve, ni écrire des faits/règles sans autorisation explicite.

## 8. Périmètre P2P : ne pas confondre les couches

Quatre problèmes séparés :

1. transport pair-à-pair ;
2. fédération et adhésion à un domaine ;
3. soumission explicite de jobs distants et validation de leurs résultats ;
4. distribution transparente des acteurs/OTP.

La distribution OTP reste différée selon D15. Le transport P2P ne signifie pas que les acteurs sont distribués, que les mailboxes sont globales ou que les messages sont exactly-once. Le détail de sécurité est dans `_p2p_zero_trust.md`.

## 9. État de maturité et suivi

Cette architecture décrit les invariants et les contrats à atteindre. Les issues ne sont pas des preuves d'implémentation.

**Borne temporelle :** le tableau ci-dessous est un instantané historique audité au 2026-12-29, conservé pour la traçabilité. Il ne constitue pas un état courant au 2026-12-31. Pour décider si une capacité est disponible aujourd'hui, vérifier `docs/STATUS.md`, les sources et les tests sur le HEAD visé. Les lignes mentionnant VESSEL décrivent le démarrage historique et ne valident pas son maintien : son retrait reste suivi par #1019.

| Domaine | État de référence au 2026-12-29 (historique) | Suivi |
|---|---|---|
| Hab / Web IDE | Framework et prototype navigateur partiels ; renderer et imports WASM limités | #660, #704 |
| Service natif | Chemin `--http-serve` existe ; VESSEL encore utilisé dans le démarrage historique | #654, #663, #664 |
| API/événements HDE | Contrats en cours, snapshots/deltas pas encore complets de bout en bout | #657, #691 |
| Sessions/workspaces | Durcissement requis | #692 |
| Jobs/processus/métriques | Supervision et mesures à compléter | #695, #699 |
| LSP/MCP | Serveurs internes existent ; intégration Studio et tests réels en cours | #677, #683, #684, #696, #700 |
| Git | Contrat fournisseur et workflows à réaliser | #701 |
| Raisonnement Studio | Moteurs actifs mais Workbench non livré | #703 |
| LLM | Spécification et issue, pas de runtime livré | #702 ; D10 |
| Transports natifs/WASM | Autorité et choix de transports spécifiés ; intégration à réaliser | #705 |
| Bind réseau | Loopback uniquement constaté dans l'audit ; exposition explicite à spécifier | #710 |

### 9.1 Audit complémentaire des implémentations Web (2026-12-30)

Les vérifications source suivantes affinent l'état de maturité ci-dessus. Elles ne signifient pas que les correctifs sont déjà livrés.

| Surface | Constat observé | Conséquence / suivi |
|---|---|---|
| Bridge VESSEL / CORS | `respond()` ajoute un wildcard global ; la réponse `/telemetry` construit séparément un second wildcard. | La suppression doit couvrir toutes les réponses manuelles et les routes, pas uniquement `respond()`. Politique par route, same-origin par défaut et tests sur les octets HTTP. #780 |
| Bridge VESSEL / dispatch | Des branches recherchent `GET /...` par sous-chaîne dans la requête brute au lieu d'utiliser une requête HTTP déjà parsée. | Parser strictement request-line, méthode, target, version et headers avant routage ; tester les préfixes ambigus, méthodes inattendues et chaînes dans les headers. #663 |
| Renderer HTML Hab | `hab/render/html.hvn::html_render` renvoie les feuilles `leaf` sans échappement et concatène directement les tags. `mk_page` concatène le titre dans un fragment HTML brut. | Séparer explicitement texte échappé et markup statique de confiance ; ne jamais présenter le renderer historique comme sûr pour du contenu non fiable. #781 |
| Studio Hab | Save/Run/Prove envoient actuellement un `postMessage` minimal `{type}`, sans version, corrélation, session/workspace/job, ack ni résultat structuré. | Remplacer les messages ad hoc par les envelopes versionnés de §3 ; vérifier origine, source, session, séquence et état du job. #704, #690 |
| Observabilité Studio | Le panneau « Processes & memory » actuel annonce une télémétrie WASM ; le panneau Debugger est explicitement une vue de traces, pas une session de debug native. | Afficher séparément WASM, acteurs/tâches et processus OS/PID ; état unavailable tant que le backend natif n'est pas branché. Ne jamais présenter ces panneaux comme l'inspection native déjà livrée. #704, #699 |

**Garde de sécurité :** CORS n'est ni une authentification ni une autorisation. L'absence de wildcard ne remplace pas Host/Origin checks, sessions, capabilities, CSRF selon le mode d'authentification, ni la validation côté serveur. Les tests de politique doivent couvrir toutes les routes et réponses d'erreur, ainsi que les préflights lorsqu'ils sont pris en charge.

## 10. Séquence de livraison

1. Stabiliser le service HTTP natif, les assets, le parsing et les tests TCP.
2. Sécuriser sessions, confinement workspace et capacités.
3. Stabiliser commandes/jobs et HDE snapshot/delta/reprise.
4. Brancher LSP/MCP internes dans de vraies sessions Studio.
5. Livrer le parcours navigateur E2E build/run/inspection.
6. Ajouter Workbench de raisonnement et vues HDE.
7. Ajouter Git et workflows Hab réutilisables.
8. Définir les contrats AI et leur menace ; respecter le jalon D10/P5 pour l'inférence.
9. Séparer transport P2P, fédération et jobs distants ; préserver le report OTP D15.

Chaque jalon doit avoir des tests, une preuve de provenance, une documentation mise à jour et un état de maturité exact.

## 11. Documents associés
- [Spécification fonctionnelle de Heaven Studio](./_heaven_studio_functional_spec.md) — écrans, interactions, audit de l'existant, capacités et plan de livraison parallèle.


- [Heaven Web IDE](./_heaven_web_ide.md)
- [HDE](./_heaven_development_environment.md)
- [Décisions architecturales](./_decisions.md)
- [Architecture HDE](./_heaven_development_environment.md) et suivi des snapshots/deltas (#691)
- [Orchestrateur de raisonnement](./_reasoning_orchestrator.md)
- [Évidence de raisonnement](./_reasoning_evidence.md)
- [Ontologie](./_ontology.md)
- [Logique](./_logic.md)
- [Zero Trust P2P](./_p2p_zero_trust.md)
- [Roadmap produit](../PRODUCT_ROADMAP.md)
