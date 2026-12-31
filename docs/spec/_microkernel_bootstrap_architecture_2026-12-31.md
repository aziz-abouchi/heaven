# Micro-noyau Heaven et interface système de bootstrap

Date : 2026-12-31  
Statut : proposition d'architecture à valider, non implémentée

## Décision proposée

Construire un **micro-noyau Heaven** autour d'une interface système versionnée, typée et contrôlée par capacités. Le premier livrable doit être un noyau de services exécuté en espace utilisateur sur un hôte existant. Cette forme hébergée permet de développer et tester les contrats sans prétendre déjà contrôler le matériel, les interruptions ou la mémoire virtuelle.

La cible ultérieure est un noyau freestanding compilé en Heaven, chargé par un bootloader standard. Le code spécifique à l'architecture (entrée, tables de pages, interruptions, changement de contexte et accès aux registres) doit être réduit à une frontière plateforme explicite et progressivement généré ou implémenté en Heaven. Le bootloader et le matériel restent des dépendances de démarrage, pas des moteurs d'exécution Heaven.

**Invariant final :** le code Heaven compilé exécute le noyau, le runtime, les services, le compilateur et les outils Heaven. Zig reste uniquement un mécanisme de bootstrap transitoire et doit sortir du chemin normal de compilation et d'exécution.

## Pourquoi un micro-noyau

Un noyau monolithique immédiat élargirait simultanément les risques liés au démarrage, à la mémoire physique, aux interruptions, à l'ordonnancement, aux pilotes et aux appels système. Un micro-noyau permet de séparer les mécanismes minimaux des services, de tester les frontières et de conserver une politique de moindre privilège.

Le noyau ne doit pas devenir une nouvelle voie d'accès privilégiée qui contourne QTT, les capacités, les budgets ou les contrôles de confiance. Il fournit des mécanismes ; les politiques restent explicites et vérifiables.

## Architecture cible

```text
Bootloader / hôte
       |
       v
Frontière plateforme minimale (ABI, mémoire, interruptions, horloge)
       |
       v
Micro-noyau Heaven
  - espace d'adressage et mémoire
  - capacités et handles
  - IPC / messages
  - continuations et ordonnancement
  - temps et budgets
  - supervision et isolation
       |
       +---- services Heaven isolés
       |       - VFS / stockage
       |       - réseau
       |       - processus et lancement
       |       - horloge et timers
       |
       +---- runtime Heaven
       |
       +---- compilateur / outils Heaven
```

Le dessin exprime les frontières logiques, pas un découpage de processus déjà implémenté.

### Mécanismes minimaux du noyau

1. **Mémoire** : régions, mappages, permissions, alignement, validation des plages et transfert de propriété. Les multiplicities QTT ne remplacent ni les droits mémoire ni le suivi de durée de vie.
2. **Capacités** : handles non forgeables, droits explicites, révocation, délégation limitée et provenance. Une adresse ou un entier brut ne constitue jamais une capability.
3. **IPC** : messages bornés, admission atomique dans une mailbox, transfert de propriété défini au point de linéarisation et refus explicite en cas de dépassement.
4. **Ordonnancement** : processus/acteurs, continuations, préemption et budgets CPU/temps. Une continuation possède les régions capturées selon un contrat de durée de vie explicite.
5. **Temps** : horloge monotone, timers et échéances, avec distinction entre temps monotone et temps civil.
6. **Supervision** : cycle de vie, arrêt, redémarrage contrôlé, isolation des défaillances et journaux de provenance.

Le noyau initial doit rester petit. VFS, pile réseau, pilotes et services complexes sont des serveurs Heaven séparés, non des privilèges ajoutés au noyau sans nécessité démontrée.

## Interface système

L'interface doit être définie en termes d'opérations typées et de handles de capacité. Les noms ci-dessous sont des exemples de conception, pas des API existantes :

- `Memory.map : MemoryCap -> MapRequest -> Result MemoryError Region`
- `Memory.unmap : MemoryCap -> Region -> Result MemoryError Unit`
- `IPC.send : SendCap -> Message -> Result IpcError Unit`
- `IPC.receive : ReceiveCap -> ReceivePolicy -> Result IpcError Message`
- `Clock.monotonic : ClockCap -> Result ClockError Duration`
- `Timer.arm : TimerCap -> Deadline -> Result TimerError Timer`
- `Process.spawn : SpawnCap -> ProgramImage -> Arguments -> Result ProcessError Process`

Chaque opération doit définir précisément : capability requise, droits, validation des entrées, multiplicité/ownership, budgets consommés, erreurs, effets, comportement en cas d'annulation et traces de provenance.

### Politique de capacités

- Refus par défaut si la capability manque, est révoquée ou ne porte pas le droit demandé.
- Délégation limitée en droits, portée et durée ; pas d'élévation implicite.
- Budgets CPU, mémoire, temps, énergie et réseau transmis ou réduits, jamais augmentés par un service enfant.
- Les primitives `raw_syscall`, `raw_alloc` et équivalents restent dans la couche d'adaptation/bootstrap. Elles ne sont pas l'interface ordinaire des applications.
- Les programmes non fiables ne reçoivent aucun accès brut au noyau ni aux pointeurs hôtes.
- Les erreurs sont typées ; aucun échec d'allocation ne doit être transformé silencieusement en pointeur utilisable.

## Plan de bootstrap

### Étape 0 — Base existante

Le compilateur Zig actuel produit les outils de bootstrap. Le micro-noyau n'est pas encore autonome. Les tests de contrat doivent pouvoir tourner sur l'hôte sans privilèges.

### Étape 1 — Micro-noyau hébergé

Implémenter en Heaven les types de l'ABI, les handles/capacités, la validation des requêtes, les budgets, l'IPC simulé et un ordonnanceur déterministe de test. Compiler les modules Heaven par la chaîne existante. Les adaptateurs hôtes sont explicitement identifiés et confinés.

Critère de sortie : mêmes traces et mêmes résultats sur l'interpréteur, MIR et backend natif pour le sous-ensemble supporté ; refus cohérents des requêtes non autorisées.

### Étape 2 — Exécution native contrôlée

Compiler le noyau hébergé en exécutable natif. Remplacer progressivement les adaptateurs Zig par des adaptateurs compilés depuis Heaven. Toute fonction encore fournie par Zig est inventoriée avec un propriétaire, un contrat et une condition de retrait.

Critère de sortie : exécution des services noyau en code Heaven compilé, avec frontière OS minimale documentée et tests différentiels.

### Étape 3 — Cible freestanding

Ajouter une cible de démarrage freestanding. Un bootloader standard charge l'image ; une très petite entrée spécifique à l'architecture établit l'état CPU nécessaire et transfère le contrôle au code Heaven compilé. Commencer sur une cible virtuelle documentée, avant du matériel réel.

Critère de sortie : démarrage reproductible en machine virtuelle, console série, allocation de pages contrôlée, horloge/timer, IPC local et arrêt propre. Ne pas annoncer un noyau généraliste à ce stade.

### Étape 4 — Auto-hébergement

Le compilateur Heaven compilé en Heaven compile les sources du noyau, du runtime, des services et finalement sa propre source. Vérifier la reproductibilité des artefacts et comparer les sorties des générations successives. Retirer Zig du chemin normal de build et d'exécution.

Critère de sortie : une chaîne Stage 1/Stage 2 reproductible et documentée, sans dépendance d'exécution durable à Zig.

## Sécurité et non-contournement

- La validation de capability intervient à chaque frontière de service, pas seulement dans le client.
- Les handles sont validés contre leur table et leur génération afin de prévenir les usages après révocation et les confusions d'identifiants.
- Les plages mémoire sont validées contre l'espace adressable du demandeur ; aucun pointeur utilisateur n'est déréférencé sans contrôle.
- Les tailles, additions, alignements et conversions sont vérifiés avant allocation ou copie.
- Les budgets sont débités à un point défini et testés contre les courses.
- Les messages et structures ABI sont versionnés, bornés et validés.
- Les chemins de secours ne doivent jamais convertir un refus en succès partiel non signalé.
- Le code généré, le noyau et les services ne s'auto-certifient pas : les preuves et validations sont vérifiées par une base de confiance indépendante.
- Les tests adversariaux couvrent capacités forgées/révoquées, handles périmés, débordements, messages malformés, exhaustion, annulation et course sur admission/libération.

## Validation et mesures

Avant d'implémenter un ordonnanceur ou un allocateur noyau, établir des baselines reproductibles. Mesurer séparément le coût des appels, IPC, changements de contexte, allocations, copies, latences p50/p95/p99, mémoire résidente et comportement sous contention. Distinguer les résultats observés des estimations ; l'énergie reste inconnue tant qu'elle n'est pas mesurée avec une méthode adaptée.

Tests requis par tranche :

- tests unitaires des validateurs et transitions de capacité ;
- tests de propriétés sur les tailles, spans, droits et budgets ;
- tests différentiels interpréteur/MIR/QBE/WASM ou natif lorsque les contrats sont équivalents ;
- tests de concurrence et de linéarisation pour IPC, révocation et ownership ;
- fuzzing des messages et structures ABI ;
- tests de démarrage/reproductibilité pour la cible freestanding ;
- vérification indépendante des preuves annoncées.

## Alternatives considérées

1. **Appels système bruts partout** : rejeté. Couplage OS/architecture, absence de types et risque de contourner les capacités.
2. **Noyau monolithique immédiatement** : reporté. Trop de frontières critiques à valider simultanément.
3. **Micro-noyau hébergé puis freestanding** : retenu. Permet de tester les contrats et la politique avant de prendre en charge le démarrage matériel.
4. **Dépendre durablement d'un runtime Zig** : rejeté, contraire à l'invariant d'auto-hébergement.

## Risques et limites actuels

- Aucun micro-noyau Heaven n'est livré par ce document.
- Les API proposées ne sont pas encore des signatures compilables ni des contrats stabilisés.
- L'état actuel des capacités, de l'ownership et des opérations système doit être audité avant de brancher l'ABI.
- La cible freestanding, le boot path, les interruptions et la gestion des pages ne sont pas démontrés.
- La compatibilité des backends et le coût de chaque abstraction restent à mesurer.
- Un micro-noyau n'apporte pas automatiquement une isolation de sécurité : celle-ci dépend des mécanismes matériels et de leur implémentation correcte.

## Prochaine tranche d'implémentation

Auditer et cartographier les primitives et mécanismes existants (`cap_acquire`, `@net_*`, mémoire, handles, acteurs, continuations, budgets, imports WASM), puis choisir un premier service vertical de bout en bout. Le candidat privilégié est l'horloge monotone, si une capability et une primitive portable existent déjà ; sinon, commencer par l'IPC local et ses règles d'ownership. Ne pas créer une seconde infrastructure de capacités.
