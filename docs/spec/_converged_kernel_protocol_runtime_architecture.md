# Architecture convergente : HoTT, QTT, MPST, River et OTP

**Date :** 2026-12-28  
**Statut :** décision d'architecture proposée et plan d'intégration. Ce document consolide des travaux existants ; il ne revendique pas l'implémentation complète des composants décrits.

## 1. Décision

Heaven traite les fondements mathématiques, les ressources, les protocoles et l'exécution concurrente comme des couches distinctes mais composables :

1. **CIC / HoTT / Cubical** : langage des types, chemins, équivalences et preuves computationnelles.
2. **QTT** : multiplicité, propriété, transfert et effacement des ressources.
3. **MPST** : protocoles globaux, projections locales et conformité des conversations.
4. **River** : processus, mailboxes, continuations, ordonnanceur et transport.
5. **OTP Heaven** : comportements de processus, supervision, redémarrage, applications et observabilité.
6. **HVM / HBC** : exécution portable et format de module, sans confondre l'interpréteur MIR actuel avec une future VM portable.
7. **Hab** : composition d'applications réactives et distribuées sur ces contrats.

Ces couches ne sont pas un empilement de dépendances obligatoires à l'exécution. Un programme séquentiel sans acteurs, protocoles ni preuves doit pouvoir effacer ces abstractions et ne payer aucun coût correspondant.

## 2. Contrats de frontière

| Frontière | Contrat à préserver | Échec explicite |
|---|---|---|
| HoTT → Core | formation, conversion, réduction et statut des preuves | terme non formé, univers incohérent, preuve rejetée |
| QTT → Core/MIR | quantité 0/1/ω, propriété et transferts | usage multiple/interdit, ressource perdue |
| MPST global → local | projection correcte et choix cohérents | projection non définie, branche non mergeable |
| MPST → River | chaque opération d'endpoint suit son état de session | message hors protocole, session expirée |
| OTP → River | cycle de vie, liens, monitors et stratégie de redémarrage | enfant non redémarrable, budget épuisé |
| River → réseau | identité, capacité, version, livraison et limites | refus d'autorisation, version incompatible, timeout |
| Core/MIR → HVM/HBC | sémantique et garanties runtime pertinentes | module invalide, capability absente, preuve invalide |
| Hab → OTP/MPST | handlers, sessions et composants supervisés | dépendance indisponible, protocole interrompu |

Un contrat ne traverse pas une frontière par simple annotation. Chaque transformation doit produire une validation, une preuve vérifiable ou un statut de fidélité explicite.

## 3. Noyau HoTT/Cubical et QTT

### 3.1 Noyau de confiance

Le noyau doit rester petit, déterministe, indépendant des tactiques et des solveurs. Il vérifie les termes, les types et les certificats. Les tactiques, l'automatisation, les bibliothèques et l'interface interactive restent hors TCB.

Le fragment Peano actuellement décrit dans `_peano_kernel_semantics.md` ne constitue pas un noyau CIC/HoTT complet. Il faut conserver cette distinction dans les diagnostics, la documentation et les annonces de maturité.

### 3.2 Ordre de construction

- **K0** : syntaxe canonique, De Bruijn, substitution/renommage, univers et Π.
- **K1** : Σ, inductifs dépendants, élimination, récursion et conversion contrôlée.
- **K2** : identité, J, transport et propriétés d'égalité.
- **K3** : interval cubique, composition/filling et calcul de chemins.
- **K4** : équivalences, univalence computationnelle et Glue.
- **K5** : HIT, quotients et niveaux de troncature.
- **K6** : QTT intégré aux contextes, aux binders, aux captures et à l'effacement.
- **K7** : vérificateur indépendant, certificats versionnés et corpus de conformité.

La normalisation, la canonicité, la cohérence et la soundness ne sont déclarées prouvées que pour le calcul exact couvert par les preuves. Une implémentation qui passe des tests ne reçoit pas le statut `PROVED`.

### 3.3 QTT

Les quantités 0, 1 et ω doivent être centralisées dans une définition normative unique. La proposition initiale de la PR #295 n'a pas été fusionnée ; les tranches ultérieures #319 (transport/validation de métadonnées MIR) et #322 (analyse d'usage QTT) ont livré des éléments ciblés, sans établir à elles seules une intégration complète de la propriété linéaire à chaque chemin d'exécution. Le checker doit contrôler les contextes et les règles de consommation. Le MIR conserve les métadonnées nécessaires jusqu'au point d'effacement prouvé. Les preuves de quantité zéro sont effaçables ; les valeurs linéaires ne le sont pas avant consommation ou transfert justifié.

## 4. MPST : du protocole global à l'endpoint

### 4.1 Modèle

Un global type décrit les rôles et les interactions. La projection produit un local type pour chaque rôle. Les endpoints ne peuvent effectuer que les actions permises par leur état local.

Le modèle doit distinguer :
- communication et choix internes/externes ;
- rôles, labels, payloads typés et canaux ;
- récursion et variables de protocole ;
- projection et merge des branches ;
- sessions imbriquées, délégation et création dynamique ;
- profils synchrones et asynchrones ;
- terminaison, abandon, timeout et annulation.

La projection d'un choix est rejetée lorsque les rôles qui ne décident pas ne peuvent pas fusionner les continuations des branches. Un choix binaire historique non polarisé ne suffit pas pour exprimer toute cette sémantique.

### 4.2 État existant et écart

Le dépôt contient `stdlib/mpst.hvn`, des tests de dualité et de conformité, des traces runtime `mpst_trace`, `check_dual` et `check_protocol`. Les documents historiques décrivent une algèbre surtout binaire et un contrôle de trace. Cela ne démontre pas une projection multipartite complète, une conformité statique des endpoints, ni une prévention générale des deadlocks.

La tranche suivante doit :
1. conserver la compatibilité des constructeurs historiques ;
2. introduire des global types nommés et des rôles explicites ;
3. définir le calcul de projection et le merge ;
4. prendre en charge récursion contractive ;
5. générer des endpoints typés ;
6. raccorder send/receive à une transition d'état de session ;
7. rejeter à la compilation les actions hors protocole ;
8. conserver un moniteur runtime pour les frontières dynamiques et les messages externes.

### 4.3 Garanties et hypothèses

La sûreté des sessions signifie qu'aucune action acceptée statiquement ne viole le protocole local sous les hypothèses du système de types et de la projection. La progression exige des hypothèses supplémentaires sur la communication, l'équité, les participants et les pannes. MPST ne prouve pas automatiquement la terminaison d'un système distribué arbitraire.

Les profils asynchrones doivent spécifier l'ordre des messages, la capacité des files, la politique de dépassement, la livraison et la backpressure. Les files non bornées ne sont pas un choix implicite acceptable pour GREEN.

## 5. OTP Heaven : comportements et supervision

### 5.1 API de comportements

Les comportements cibles comprennent :
- GenServer : init, call, cast, info, terminate, code_change ;
- GenStateMachine : états typés, transitions et événements ;
- Supervisor et DynamicSupervisor ;
- Application et dépendances de démarrage/arrêt ;
- Task et tâches supervisées ;
- Registry, monitors, links et process flags ;
- Logger, Telemetry et diagnostics de crash.

Les comportements doivent être des contrats de bibliothèque et de runtime clairement séparés. Une implémentation en Heaven pur reste possible, mais les opérations de cycle de vie doivent être garanties par River.

### 5.2 Supervision

Les stratégies one_for_one, one_for_all et rest_for_one doivent avoir des sémantiques déterministes. Chaque enfant a une spécification de redémarrage, une identité, un ordre, une politique d'arrêt et des limites. Les budgets de redémarrage utilisent une fenêtre temporelle définie et un comportement explicite en cas de dépassement.

Les liens et monitors ne sont pas interchangeables. Les signaux EXIT, trap_exit, l'ordre de notification et les courses de terminaison doivent être spécifiés et testés.

La structured concurrency et OTP sont composables mais distinctes :
- structured concurrency gouverne la durée de vie et la propagation des erreurs dans une portée ;
- OTP gouverne la supervision durable et la stratégie de reprise d'un arbre de processus.
Le runtime doit définir la frontière entre les deux, sans double annulation ni redémarrage contradictoire.

### 5.3 Redémarrage et état

Un redémarrage n'est pas une reprise transparente. Par défaut, le processus redémarre avec son état initial. La restauration d'état, la reprise d'une continuation ou la reprise d'une session MPST exigent un contrat distinct, une version de schéma, des garanties d'ownership QTT et un reçu de restauration émis par le propriétaire runtime. Un token d'identité seul ne prouve pas qu'une continuation a été restaurée.

## 6. River : modèle d'exécution unifié

River doit converger vers une seule identité de processus et un seul cycle de vie, avec :
- identifiant de processus et génération ;
- mailbox, politique de sélection et ordre documentés ;
- état ready/running/waiting/suspended/terminated ;
- continuation réellement reprenable pour la préemption ;
- attente événementielle annulable et sans réveil obsolète ;
- liens, monitors et supervision ;
- quotas CPU, mémoire, messages, réseau et énergie lorsque mesurable ;
- ownership et transfert de payload ;
- capacités explicites pour chaque effet externe.

Le chemin actuel `handle_rec`/yield et le scheduler prototype ne doivent pas être décrits comme une préemption générale reprenable. Les PR River existantes doivent converger vers les invariants de l'audit d'exécution plutôt que créer un deuxième runtime.

## 7. Pannes distribuées et sessions

Une session MPST traverse une frontière réseau uniquement si son protocole, ses messages, ses rôles, ses capacités et ses versions sont sérialisables et autorisés. Un endpoint distant n'est jamais un pointeur ni un PID local.

Une panne peut laisser l'émetteur dans l'incertitude sur le traitement distant. Le protocole doit distinguer :
- message émis ;
- message transporté ;
- message admis dans la mailbox ;
- message traité ;
- effet métier durable ;
- accusé de réception.

Aucune sémantique exactly-once n'est annoncée sans protocole transactionnel et persistance couvrant les défaillances. Les stratégies de reprise de session doivent définir si l'on reprend, annule, compense ou réconcilie. Une supervision ne doit jamais transformer une incertitude en succès.

## 8. Hab

Hab consomme ces primitives au lieu de réimplémenter une supervision concurrente :
- serveur et workers comme processus River ;
- composants et services supervisés selon leurs besoins ;
- WebSocket/WebRTC et flux réseau associés à des protocoles de session ;
- sessions utilisateur, tâches et dépendances avec durée de vie explicite ;
- mise à jour et arrêt ordonnés ;
- télémétrie issue de compteurs réels.

Un composant Hab purement local et synchrone ne doit pas être forcé dans un processus isolé. Le choix process/inline est déterminé par le contrat, le coût et le profil d'exécution.

## 9. Plan d'implémentation parallèle

| Rail | Tranche immédiate | Dépendance critique | Validation de sortie |
|---|---|---|---|
| A. Kernel | inventaire du checker, univers/Π/Σ et tests de substitution | TCB et syntaxe Core | checker indépendant sur corpus de formation |
| B. QTT/MIR | quantité canonique et métadonnées sur les fonctions/valeurs | MIR lifecycle | tests négatifs de multiplicité et effacement |
| C. MPST | global type, rôles, projection et merge | types Core et endpoint | projection vérifiée et contre-exemples rejetés |
| D. River | unification processus/mailbox/continuation | cycle de vie runtime | tests de course, reprise et ownership |
| E. OTP | GenServer + Supervisor raccordés au cycle de vie River | D et politique de panne | tests fault-injection reproductibles |
| F. Distribution | enveloppe, codecs, identité et capacités | C, D, E | tests multi-nœuds et partitions |
| G. Hab | intégration de services et sessions | E et F | tests de redémarrage et de compatibilité |

Les rails peuvent avancer en parallèle sur les spécifications, les tests de conformité et les prototypes isolés. Les fusions d'exécution respectent les dépendances : aucun endpoint MPST ne prétend être sûr avant le checker ; aucun OTP de production ne prétend être fiable avant le cycle de vie River ; aucune reprise distribuée ne prétend être transparente avant les contrats de restauration.

## 10. Séquence de convergence

- **T0 — baseline** : synchroniser les PR existantes, l'inventaire code/tests et les statuts de CI.
- **T1 — contrats** : figer identités, états, erreurs, ownership, messages et versions.
- **T2 — vertical slices locales** : un protocole MPST binaire/multipartite minimal, un GenServer, un superviseur et un scénario de panne exécutés sur le même River.
- **T3 — vérification statique** : projection et endpoints typés, règles QTT et preuves locales.
- **T4 — distribution** : sessions versionnées, capabilities, backpressure et reprise explicitement non transparente.
- **T5 — preuve et optimisation** : certificats de préservation, tests différentiels, benchmarks GREEN & FAST et réduction du TCB.

Chaque tranche est livrée avec tests positifs, négatifs, tests de panne, documentation et mesures. Les chantiers n'attendent pas que tous les autres soient terminés pour progresser.

## 11. Versionnement et critères de stabilité

HoTT/Cubical, QTT, MPST et OTP sont des sous-systèmes de Heaven/River, pas nécessairement quatre paquets SemVer indépendants. Ils reçoivent des versions indépendantes seulement lorsqu'ils exposent un artefact, une API ou un protocole distribuable avec une compatibilité propre. Sinon, leurs profils de maturité sont épinglés dans le manifeste de release Heaven/River.

Une stabilité 1.0 exige notamment :
- noyau et calcul cubique précisément spécifiés, TCB documenté et propriétés prouvées dans le périmètre revendiqué ;
- projection MPST et génération d'endpoints conformes à un corpus ;
- cycle de vie River unifié, continuation et attente événementielle correctes ;
- sémantique OTP complète pour le sous-ensemble déclaré, tests de panne et budgets de redémarrage ;
- protocoles distribués versionnés, sécurisés et testés sous partitions ;
- intégration Hab sans divergence de cycle de vie ;
- compatibilité, migration et benchmarks reproductibles.

## 12. Statuts de preuve

Utiliser des statuts séparés et attachés à un périmètre exact :
- **SPECIFIED** : contrat écrit ;
- **IMPLEMENTED** : code présent ;
- **TESTED** : tests nommés exécutés ;
- **DIFFERENTIALLY_VALIDATED** : comparaison de chemins indépendants ;
- **KERNEL_CHECKED** : certificat accepté par le checker indiqué ;
- **PROVED** : théorème démontré dans le système formel identifié ;
- **EXPERIMENTAL** : prototype dont les garanties sont limitées.

Un statut s'applique à une propriété, un commit et un périmètre, pas à un nom de composant entier.


## 13. Heaven Host et compilateur WASI auto-hébergé

### Objectif

Distribuer le compilateur Heaven sous forme d'un artefact WebAssembly/WASI portable, puis permettre à cet artefact de produire des programmes et compilateurs natifs pour des cibles explicitement supportées. Le format WASI est celui du compilateur distribué, pas une contrainte imposée aux artefacts produits.

### Séparation des responsabilités

- **Heaven WASI Compiler** : compilateur Heaven auto-hébergé, compilé pour une cible WASI.
- **Heaven Host** : hôte de capacités qui exécute les modules WASI, contrôle les accès fichiers, les ressources et les services de compilation. Wasmtime constitue un premier hôte de référence possible ; il n'est pas une dépendance architecturale obligatoire.
- **Backends natifs** : génération d'objets, assemblage et édition de liens selon les capacités disponibles. Le backend peut intégrer un linker, utiliser un service explicitement fourni par l'hôte ou produire un format intermédiaire confié à une toolchain déclarée.
- **River** : runtime applicatif pour processus, continuations, supervision et distribution. Heaven Host ne crée pas un second runtime d'acteurs.
- **HVM/HBC** : machine virtuelle et format bytecode distincts du MIR interpréteur ; leur éventuelle intégration à l'hôte ne fusionne pas leurs contrats.

### Compilation croisée

L'exécution du compilateur en WASI ne confère pas automatiquement les moyens de produire un exécutable natif. Chaque cible doit déclarer et vérifier : architecture, système, ABI, sysroot, runtime, bibliothèques, format objet, linker, options et capacités hôte requises.

Les sorties initiales visées sont :
- WASI/WebAssembly ;
- Linux ELF pour les architectures et ABI effectivement disponibles ;
- Windows PE et macOS Mach-O lorsque les toolchains, sysroots et linkers correspondants sont présents ou embarqués.

Un backend ne déclare une cible supportée qu'après validation de la chaîne complète et exécution de tests sur la cible ou dans un environnement d'émulation approprié. Une simple génération d'objet n'est pas une compilation native complète.

### Bootstrap et confiance

1. Le bootstrap Zig existant produit un premier compilateur Heaven WASI.
2. Le compilateur WASI compile les sources Heaven du compilateur pour produire un nouveau compilateur WASI.
3. Le compilateur WASI produit ensuite des compilateurs natifs pour les cibles dont la toolchain est disponible.
4. Les sorties sont comparées par tests différentiels, tests sémantiques et, lorsque pertinent, comparaison des MIR canoniques.
5. Les builds reproductibles sont évalués séparément de l'équivalence sémantique : les métadonnées variables et l'environnement de linkage peuvent empêcher une égalité binaire sans impliquer une divergence de comportement.

La chaîne de confiance publie les sources, révisions, options, dépendances, sysroots, toolchains, digests et signatures. Les certificats de compilation sont vérifiés par un vérificateur indépendant ; le compilateur ne peut pas s'auto-attribuer une preuve de correction.

### Distribution et compilation distante

Un artefact de compilateur distribué contient un manifeste de capacités et de compatibilité : version du compilateur, ABI WASI, cibles disponibles, versions des backends, dépendances, droits requis et digests. Un service de compilation distante doit authentifier le demandeur, autoriser chaque capacité, borner CPU/mémoire/temps/espace disque, isoler les entrées et sorties, et retourner provenance et logs structurés.

Le résultat distant est un artefact non fiable jusqu'à vérification de son digest, de sa signature, de sa provenance et des certificats annoncés. Les caches sont adressés par contenu et leur clé inclut tous les paramètres sémantiquement pertinents, y compris cible, ABI, options, versions d'outils et dépendances.

### Statut et critères de sortie

Cette section est une décision d'architecture et une trajectoire, pas une déclaration d'implémentation. La première tranche publique doit fournir un compilateur WASI exécutable, un hôte documenté, au moins une cible de sortie réellement validée, des tests de bootstrap et un manifeste de distribution. La compilation native multi-plateforme, le linker embarqué et la compilation distante restent des capacités distinctes jusqu'à validation de leurs chaînes complètes.


## 14. Studio : plan de contrôle, pas runtime concurrent

Studio est l'environnement de développement et d'exploitation de la suite. Il orchestre les outils et présente leurs résultats ; il ne redéfinit ni le modèle de processus River, ni les contrats du compilateur, ni les politiques de sécurité.

### 14.1 Responsabilités

- édition, navigation syntaxique, diagnostics et refactorisations via les interfaces Heaven/LSP ;
- inspection des couches Core, MIR, preuves, QTT, effets, capacités et provenance ;
- lancement de builds, tests, fuzzing, benchmarks et analyses de dépendances ;
- visualisation des processus River, arbres de supervision, sessions MPST et budgets ;
- gestion des projets Hab, environnements, modules et profils de déploiement ;
- présentation des résultats de vérification avec leur statut exact, leur commit et leur périmètre.

Studio consomme des API et des événements versionnés. Il ne doit pas importer les structures internes mutables du compilateur ou du runtime.

### 14.2 Frontière de confiance

Studio est un client, pas une autorité de sécurité. Toute action privilégiée est autorisée par le composant qui possède la ressource : le compilateur pour les artefacts de compilation, River pour les processus et capacités runtime, Hab pour les politiques applicatives, et l'hôte pour les accès OS.

Un indicateur vert dans l'interface ne remplace jamais le reçu vérifiable correspondant. Les diagnostics affichent au minimum :
- identifiant stable et version du contrat ;
- composant et version qui ont produit le résultat ;
- commit/source digest et configuration ;
- statut (SPECIFIED, IMPLEMENTED, TESTED, DIFFERENTIALLY_VALIDATED, KERNEL_CHECKED, PROVED ou EXPERIMENTAL) ;
- limites, avertissements et dépendances non vérifiées.

### 14.3 Exécution des tâches

Les builds, tests et benchmarks sont des tâches avec identité, entrée immuable, budget, état et sortie traçable. Une annulation doit être propagée au processus propriétaire ; une tâche interrompue n'est pas marquée réussie. Les tâches longues sont exécutées hors du thread d'interface et peuvent être reprises uniquement si leur contrat d'idempotence le permet.

Les commandes sont passées sous forme structurée, jamais assemblées depuis une chaîne arbitraire. Les plugins et extensions s'exécutent avec des capacités minimales et des quotas explicites.

## 15. Contrats transversaux de la suite

Les composants Heaven, River, Hab et Studio partagent des contrats versionnés, mais ne partagent pas nécessairement leurs implémentations internes.

| Contrat | Producteur de référence | Consommateurs | Invariant |
|---|---|---|---|
| Identité et version | registre de modules / manifeste | tous | identité stable, version explicite, digest vérifiable |
| Types et schémas | Heaven Core | River, Hab, Studio | encodage canonique et compatibilité contrôlée |
| Effets et capacités | checker Heaven + politique hôte | compilateur, River, Hab | aucun effet sans autorisation explicite |
| Ownership/QTT | checker Heaven | MIR, River, Hab | transfert ou consommation traçable |
| Diagnostic | protocole commun | tous, Studio | code stable, provenance, gravité et contexte |
| Budget | politique d'exécution | compiler, River, Hab, Studio | limites mesurables, dépassement explicite |
| Provenance | chaîne de build | tous | source, options, dépendances et digest liés |
| Observabilité | compteurs producteurs | River, Hab, Studio | distinguer mesures, estimations et absences |

### 15.1 Versionnement et compatibilité

Chaque contrat expose un identifiant, une version majeure/mineure et une politique de compatibilité. Les changements incompatibles sont refusés à la frontière, pas devinés. Les codecs réseau sont canoniques, bornés et résistants aux entrées malformées. Une donnée inconnue peut être ignorée uniquement si le contrat le déclare explicitement comme champ extensible sans effet sémantique ; un opcode, une capability ou une transition inconnue est rejeté.

### 15.2 Budgets et sécurité par défaut

Les budgets couvrent au minimum temps CPU, mémoire, taille d'entrée/sortie, profondeur, nombre d'objets, allocations, copies, tâches concurrentes et trafic réseau. Ils sont propagés avec une politique explicite : un composant enfant ne peut pas augmenter le budget de son parent sans délégation autorisée.

Les erreurs de budget sont distinguées des erreurs sémantiques et des pannes d'hôte. Les opérations sensibles sont fail-closed. Les journaux n'exposent pas de secrets et les identifiants de corrélation ne servent pas de preuve d'autorisation.

### 15.3 Architecture sans dépendance circulaire

Les dépendances de référence sont orientées ainsi :

1. Heaven Core définit les types, effets, capacités, quantités et contrats de compilation.
2. River consomme ces contrats pour l'exécution, les processus, continuations et transports.
3. Hab consomme Heaven et River pour les applications et services.
4. Studio consomme les interfaces publiques de Heaven, River et Hab.
5. Les schémas de diagnostic, budget, provenance et version sont des contrats partagés de bas niveau, sans dépendance vers les interfaces utilisateur.

Aucun composant ne dépend de Studio pour fonctionner. River ne dépend pas de Hab. Heaven Core ne dépend pas du runtime applicatif. Les intégrations optionnelles sont des adaptateurs au bord du graphe, pas des dépendances circulaires.

### 15.4 Critères de conformité

Un composant rejoint la suite lorsqu'il fournit :
- un manifeste de contrat versionné et des dépendances explicites ;
- des tests positifs, négatifs et de compatibilité ;
- des limites d'entrée, de mémoire, de temps et de concurrence ;
- des diagnostics structurés et une provenance vérifiable ;
- des tests de panne pour les frontières runtime/réseau ;
- des mesures reproductibles de coût lorsque la performance est revendiquée.

La suite n'est pas déclarée homogène parce que ses composants partagent un nom ou une interface graphique. Elle l'est lorsque les mêmes invariants de types, ownership, capacités, budgets, versionnement et provenance sont effectivement vérifiés de part et d'autre des frontières.

**Statut de cette section :** spécification proposée. Elle ne revendique pas l'existence d'API Studio, de manifests de conformité ni d'un mécanisme de budget transversal déjà implémentés.
