# Matrice des cibles et frontière libc

**Date** : 2027-01-01  
**Statut** : audit documentaire fondé sur les conditions de build et les spécifications présentes ; ce document ne certifie pas que les backends sont complets.

## Décision

Le contrat de portabilité Heaven doit être défini par capacités, et non par l'hypothèse qu'un même ensemble de services existe sur chaque cible.

Le modèle de processus légers, continuations et scheduler est une responsabilité du runtime Heaven. Les workers qui exécutent ce scheduler sont fournis par l'hôte lorsqu'il existe. Une tâche Heaven ne doit pas correspondre par défaut à un thread natif.

La libc est une dépendance d'interopérabilité ou d'adaptateur, jamais une dépendance sémantique obligatoire du langage. Cette décision n'implique pas que l'implémentation actuelle soit sans libc.

## 1. Matrice de cibles

| Cible | État relevé dans build.zig | Mécanisme hôte / environnement | Conséquence pour Heaven |
|---|---|---|---|
| Linux natif | backend x86_64 déclaré complet dans le commentaire de build ; autres architectures à vérifier individuellement | threads et primitives Linux, API POSIX/glibc ou musl selon le déploiement | cible de référence initiale, sans généraliser ses garanties aux autres OS |
| Windows / Win32 | backend x86_64 déclaré stub ; réseau désactivé par défaut dans build.zig | Win32, threads Windows, IOCP et handles, selon implémentation future | ne pas annoncer un scheduler natif complet, un réseau natif ou une parité POSIX avant tests |
| macOS / Darwin | backend aarch64 déclaré stub ; TLS stub par défaut sans OpenSSL explicite | Mach, pthreads, kqueue, Grand Central Dispatch et frameworks Darwin, selon implémentation future | backend Darwin distinct ; ne pas supposer que les API Linux sont disponibles |
| WASI Preview 1 | backend wasm32_wasi identifié comme subset dans build.zig | imports WASI accordés par le runtime et préopens | disponibilité limitée par les droits et fonctions du runtime hôte |
| WASM freestanding | backend wasm32_freestanding déclaré partiel, avec mocks POSIX/réseau | aucun OS garanti ; imports personnalisés ou environnement embarqué | les mocks ne sont pas des garanties d'I/O production |
| Browser / WASM | cible navigateur mentionnée dans les spécifications ; ne pas confondre avec WASI | Web APIs, Web Workers, WebAssembly host imports | pas de syscall natif ; réseau, horloge et threads soumis aux règles du navigateur |
| Bare metal | cible architecturale décrite, pas un fallback natif automatique | BSP, interruptions, pilotes et mémoire propres à la carte | nécessite un port dédié ; absence d'OS signifie que Heaven doit fournir davantage de mécanismes |

Cette matrice est un état documentaire initial. Le commentaire de build est une déclaration du projet, pas une preuve de compilation ou de couverture fonctionnelle. Chaque cellule doit être confirmée par des builds et tests dédiés.

## 2. Modèle de concurrence portable

### 2.1 Processus légers Heaven

Le runtime doit posséder les unités logiques d'exécution :

- processus/acteurs légers ;
- continuations et états suspendus ;
- mailboxes et files bornées ;
- budgets d'exécution et points de suspension sûrs ;
- supervision, annulation et backpressure ;
- ordonnanceur logique et politique de fairness.

Un processus Heaven n'est pas un thread OS. Son état doit être représentable indépendamment de la pile native, afin de permettre le multiplexage et la reprise sur un worker différent lorsque les invariants de propriété le permettent.

### 2.2 Workers par plateforme

Le backend plateforme fournit un ensemble borné de workers ou une primitive d'exécution équivalente.

- Linux : pthreads ou primitive native validée.
- Windows : threads Win32 ; IOCP pour les opérations I/O qui s'y prêtent.
- macOS : pthreads et mécanismes d'attente Darwin ; kqueue selon les opérations.
- WASI : threads seulement si le runtime et la version WASI les exposent et les activent.
- Browser : Web Workers et fonctionnalités WebAssembly threads uniquement lorsque les conditions d'isolation, de partage mémoire et de déploiement sont réunies.
- Freestanding : workers définis par le BSP ou le runtime bare-metal.

Le contrat portable doit exposer les capacités réellement disponibles, pas prétendre que les mécanismes sont identiques.

### 2.3 Préemption

La préemption logique Heaven s'effectue à des points sûrs générés ou reconnus par le compilateur : budget de réductions/opérations, yield explicite, suspension d'effet ou attente I/O.

Elle ne peut pas interrompre arbitrairement :
- une instruction native étrangère ;
- une section critique non interruptible ;
- une fonction C bloquante sans protocole d'annulation ;
- une opération dont l'état ne peut pas être capturé de manière sûre.

Les appels étrangers bloquants doivent être déportés vers un pool dédié, exécutés par une API asynchrone ou refusés dans les contextes qui exigent une latence bornée. Aucun worker scheduler ne doit être immobilisé sans limite par une opération hôte.

## 3. Contrat libc

### 3.1 Règle

Le langage, le Core, le MIR et la sémantique du runtime ne doivent pas exiger libc.

La couche plateforme peut utiliser :
1. des primitives natives de l'OS ;
2. une libc disponible sur la cible ;
3. une implémentation minimale autonome ;
4. les imports d'un host ABI, par exemple WASI ou Web APIs.

Le choix doit rester interne à l'adaptateur et ne pas changer les types, effets, erreurs ou garanties observables de Heaven.

### 3.2 État actuel constaté dans build.zig

Le build actuel lie explicitement libc dans plusieurs cas :
- module TLS natif basé sur OpenSSL lorsque le stub TLS n'est pas sélectionné ;
- bibliothèque TCC compilée depuis C ;
- bibliothèque Tree-sitter compilée depuis C.

Par conséquent, « libc facultative pour l'architecture cible » ne signifie pas « Heaven actuel compilable sans libc ». La dépendance transitive des composants C doit être inventoriée et réduite progressivement.

Le build choisit actuellement un TLS stub pour les cibles WASM et Windows, ainsi que pour macOS lorsque `-Dopenssl-dir` n'est pas fourni. Cela signale une différence de couverture, pas une garantie TLS équivalente.

### 3.3 Stratégie

- **Core Heaven** : aucune dépendance libc.
- **Runtime minimal** : dépendances explicites et limitées à l'adaptateur.
- **Interop C** : libc autorisée pour les bibliothèques tierces et les applications qui la demandent.
- **Build autonome** : objectif distinct, atteint seulement lorsque les dépendances C ont été supprimées, remplacées ou rendues facultatives avec des alternatives testées.

Ne pas remplacer globalement libc par des syscalls directs. Les syscalls sont spécifiques à l'OS et souvent à l'architecture ; ils ne constituent pas une ABI portable. Un backend peut les utiliser si leur coût, leur ABI et leur sécurité sont maîtrisés.

## 4. ABI de plateforme et capacités

Chaque opération plateforme doit être décrite par :
- sa famille fonctionnelle ;
- son autorité/capability requise ;
- son mode d'exécution : immédiat, bloquant, asynchrone ;
- ses erreurs normalisées ;
- ses garanties de propriété et de durée de vie ;
- ses capacités de cancellation ;
- sa disponibilité par cible ;
- sa précision et son niveau de mesure ;
- son coût mesuré : appels hôte, copies, allocations, latence.

États de disponibilité proposés :

- `native` : fourni directement par la plateforme et testé ;
- `emulated` : implémenté par Heaven au-dessus d'autres primitives, avec coût et limites documentés ;
- `restricted` : disponible sous certaines conditions ou permissions ;
- `unsupported` : non disponible ;
- `unknown` : pas encore audité, état qui ne doit pas être converti en succès.

Les erreurs `Denied` ne doivent pas déclencher de fallback qui élargit l'autorité. `Unavailable` autorise un fallback seulement si celui-ci conserve la politique et les garanties demandées.

## 5. Sécurité

- Les handles OS sont opaques et ne sont pas des entiers forgeables dans l'API Heaven.
- Les capabilities sont vérifiées au point d'utilisation, y compris après transfert entre acteurs.
- Un adaptateur ne peut pas étendre une autorité reçue.
- Les imports WASI et Browser sont soumis aux permissions de l'hôte ; Heaven doit également appliquer ses propres restrictions.
- Les opérations C/FFI sont considérées comme frontières non sûres : validation des pointeurs, tailles, durées de vie, callbacks, réentrance et threads.
- Les opérations bloquantes ou non annulables sont identifiées explicitement.
- L'absence de fonctionnalité de sécurité sur une cible doit conduire à un refus ou à une garantie réduite explicitement typée, jamais à une simulation silencieuse.

Le sandbox de l'OS ou du navigateur complète les capabilities Heaven ; il ne remplace pas le contrôle au niveau du langage. Inversement, une capability Heaven ne remplace pas l'isolation du noyau.

## 6. Performances et frugalité : protocole

Pour chaque backend, mesurer séparément :

1. coût d'appel de l'ABI Heaven ;
2. coût de l'adaptateur ;
3. coût du syscall ou de l'import hôte ;
4. allocations et octets demandés ;
5. copies et octets copiés ;
6. latence médiane, p95 et dispersion ;
7. contention et changements de contexte, si mesurables ;
8. énergie uniquement avec un compteur matériel fiable.

Les campagnes scheduler doivent comparer, sur les mêmes workloads :
- une tâche par thread OS (baseline seulement) ;
- multiplexage de processus légers Heaven ;
- différentes tailles de pool de workers ;
- stratégies de files locales/globales et work stealing ;
- charge CPU-bound, I/O-bound et mixte ;
- appels étrangers bloquants et non bloquants.

Mesurer débit, latence de réveil, coût de création, mémoire par processus, mémoire totale, allocations, copies et équité. Ne pas retenir work stealing ou une taille de pool par intuition : comparer les variantes.

## 7. Plan de réalisation

| Étape | Livrable | Critère de validation |
|---|---|---|
| 1 | Inventaire des fonctions réelles de `src/platform/*` | chaque fonction reliée à un mécanisme et une cible |
| 2 | Matrice de capacités Linux/Windows/macOS/WASI/Browser/freestanding | builds et tests de contrat par cible |
| 3 | ABI workers + attente I/O + handles | mêmes tests sémantiques sur chaque backend disponible |
| 4 | Scheduler de processus légers Heaven | tests de fairness, starvation, annulation, budgets et reprises |
| 5 | FFI et libc facultative | builds sans libc pour le sous-ensemble déclaré ; inventaire des dépendances restantes |
| 6 | Mesures A/B | données brutes reproductibles, médiane/p95, allocations, copies, mémoire |
| 7 | Portage des composants bootstrap | équivalence et retrait progressif des dépendances C/Zig |

## 8. Critères d'acceptation

- [ ] Windows/Win32, macOS, WASI et Browser/WASM ont des états de disponibilité distincts.
- [ ] Le backend Windows n'est pas assimilé à POSIX.
- [ ] Le backend macOS n'est pas assimilé à Linux.
- [ ] WASI et Browser ne sont pas confondus.
- [ ] Les processus légers Heaven sont indépendants des threads OS.
- [ ] Les workers sont bornés et les appels bloquants ne peuvent pas immobiliser le scheduler sans limite.
- [ ] La préemption est limitée aux points sûrs.
- [ ] libc n'est pas une dépendance sémantique du langage.
- [ ] Les dépendances libc actuelles sont inventoriées, sans revendiquer prématurément un build sans libc.
- [ ] Chaque optimisation de scheduler ou de backend est mesurée et validée par équivalence.
- [ ] Les capacités et erreurs restent cohérentes entre les cibles.

## Relations

- [`_os_boundary.md`](./_os_boundary.md) : décision générale OS/Heaven.
- [`_platform.md`](./_platform.md) : contrat plateforme historique à réconcilier.
- [`_runtime.md`](./_runtime.md) et [`_continuations.md`](./_continuations.md) : modèle d'exécution.
- [`_runtime_observability_contract.md`](./_runtime_observability_contract.md) : métriques.
- `build.zig` : état actuel des sélections de backends et dépendances de build.

Ce document distingue les objectifs d'architecture de l'état implémenté. Les commentaires de build et les spécifications ne remplacent pas les tests sur les plateformes concernées.
