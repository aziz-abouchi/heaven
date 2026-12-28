# Heaven — Store P2P et marketplace de packages

**Statut :** RFC d'architecture proposée ; CIDv1 HCF est implémenté dans un sous-ensemble borné, mais ContentStore persistant, résolution et distribution P2P ne sont pas implémentés.
**Date :** 2026-12-28
**Portée :** découverte, publication, résolution, vérification et distribution pair-à-pair des packages Heaven. L'intégration à Hab concerne la marketplace ; toute intégration River attend la confirmation de ses responsabilités et contrats.

## 1. Décision d'architecture

Construire un store décentralisé et fédéré, utilisable comme package manager et comme marketplace de composants. Le store ne dépend d'aucun serveur central pour transférer un contenu déjà identifié ; des registres, miroirs et services de rendezvous peuvent améliorer la découverte et la disponibilité sans devenir des autorités d'exécution.

Le produit comprend deux expériences sur le même socle :

- **Package manager** : déclarer, résoudre, verrouiller, télécharger, vérifier, installer, construire et mettre à jour des dépendances.
- **Marketplace** : explorer des packages, bibliothèques, applications, outils et composants Hab, modèles, extensions et artefacts publiés ; consulter leurs licences, compatibilités, provenance, contrats, tests, preuves et historiques. Toute catégorie ou intégration River reste conditionnée à ses contrats établis.

La marketplace est d'abord un catalogue ouvert de logiciels libres, gratuits ou propriétaires. Paiements, commissions et licences commerciales sont hors du premier protocole et ne doivent pas conditionner la résolution ou la distribution. Aucun token, blockchain ou consensus global n'est requis.

## 2. Réutiliser les fondations existantes

Ce chantier prolonge `src/core/package.zig` et `docs/spec/_packages_deployment_node_lifecycle.md`. Il ne crée ni second package manager, ni second Artifact, ni second ContentStore.

- `package.zig` fournit déjà des structures Manifest/Lockfile, une canonisation contrôlée et des digests BLAKE3. Le format réseau doit rester versionné et agnostique du transport. HCF-CID v1 existe désormais comme primitive distincte ; son intégration au package format n'est pas automatique.
- `Artifact` reste une enveloppe d'échange sémantique. Son `ContentId` actuel basé sur Wyhash est explicitement non cryptographique : il ne doit jamais authentifier un package, un blob ou une provenance.
- Un unique ContentStore partagé devra servir le cache local, les artefacts de build, les transferts P2P et les références d'Artifact. Son API/propriété devront être définies après audit ; ne pas créer un magasin parallèle.
- Le store de packages doit utiliser des digests cryptographiques explicitement identifiés par algorithme et version. V1 peut utiliser BLAKE3, déjà présent dans le module package, avec séparation de domaine et encodage canonique. L'agilité cryptographique doit permettre une migration future sans confondre deux espaces d'identifiants.
- Le chargeur `import` reste un mécanisme de chargement de sources, pas le résolveur de dépendances. Le rôle exact de River ne doit pas être déduit de ce RFC ; une intégration éventuelle sera définie dans une spécification séparée après audit de son implémentation.

### Audit initial des fondations (lecture de `main`, 2026-12-27)

Les fichiers actuels confirment une base utile, mais pas encore un store :

- `src/core/package.zig` définit `Manifest`, `Lockfile`, dépendances et capacités demandées. Le manifeste et le lockfile ont des digests BLAKE3 canoniques ; `verifyContent` vérifie des octets contre un digest BLAKE3. Le module valide les noms, versions simples, l'ordre canonique et la fermeture des dépendances verrouillées.
- Ce module ne fournit pas encore de sérialiseur réseau figé, de lecture/écriture de fichiers, de résolveur SemVer complet, de graphe de transfert, de ContentStore, de signature, de registre ou de transport. Ces absences sont des limites du code actuel, pas des tâches implicitement accomplies par ce RFC.
- `src/core/artifact.zig` utilise un `ContentId` 128 bits fondé sur Wyhash. Son commentaire et son contrat le limitent explicitement à la déduplication locale : il ne doit pas être promu en CID, digest cryptographique ou preuve d'authenticité.
- `docs/spec/_target_ir_host_profiles.md` distingue déjà le profil `js-browser` (DOM, Fetch et Web Crypto selon capacités/permissions) de `js-standalone`. HCF doit s'appuyer sur cette séparation d'hôte et ne pas supposer que le navigateur dispose de sockets natifs.
- Les documents package/deployment existants posent déjà l'offline-first, le verrouillage par digest, les capacités et la confiance explicite. HCF doit compléter ces contrats, pas les remplacer.

**Conséquence de conception :** conserver `Manifest.digest` et `Lockfile.digest` comme identités internes versionnées, conserver `Artifact.ContentId` pour son usage local actuel, et introduire séparément un type de référence de contenu adressé cryptographiquement (par exemple `HcfContentRef`) portant algorithme, codec, version et digest. Un pont vers CID/IPLD doit être une conversion explicite, testée par vecteurs croisés ; aucune API ne doit accepter indifféremment ces trois identifiants.

**Livré :** le premier incrément est présent dans `src/core/hcf_cid.zig` et décrit par `_hcf_cid.md` : parsing/formatage CIDv1 strict (base32 minuscule), codecs `raw`/`dag-cbor`, multihash SHA2-256/BLAKE3-256, varints canoniques et `verifyBounded` avec contrôle de taille avant hachage. Ce module n'implémente ni réseau, ni signature, ni persistance, ni décodage IPLD/CAR. `fromBytes` et `verify` restent des primitives bas niveau non bornées ; les frontières externes doivent utiliser l'API bornée.

**Prochaines étapes :** vecteurs croisés Helia/Kubo, intégration du CID au manifeste/lockfile après décision de format, ContentStore atomique unique, lecteur CAR borné, puis résolveurs et transports. Chaque incrément doit conserver une validation indépendante et des budgets explicites.

## 3. Modèle logique

Séparer strictement quatre objets :

1. **Nom** : identifiant lisible `namespace/package`, alias mutable géré par une clé de publication.
2. **Release** : version SemVer et manifeste signé, immuable après publication.
3. **Contenu** : blobs et arbres adressés par digest cryptographique ; leur intégrité ne dépend pas du pair qui les transmet.
4. **Canal** : pointeur signé et mutable tel que `stable`, `beta` ou `nightly`, soumis à une politique explicite.

Une release référence le digest du manifeste canonique, les digests de tous ses fichiers/artefacts, ses dépendances directes, le lockfile de build, les cibles, les profils ABI/runtime, les capacités demandées, la licence et les attestations disponibles. Le graphe transitif est verrouillé par digest ; les contraintes de version ne sont pas réinterprétées lors d'une installation `--locked`.

Le manifeste distingue impérativement :
- capacités demandées par l'auteur ;
- capacités accordées par l'utilisateur, l'organisation ou le nœud ;
- capacités réellement utilisées et observées, lorsque cette mesure existe.

Une demande de capacité n'est jamais un consentement implicite.

## 4. Architecture distribuée

### 4.1 Registres fédérés

Un registre publie des métadonnées : noms, releases, canaux, clés de publication, attestations, licences, catégories et index de recherche. Plusieurs registres indépendants peuvent coexister : public, communautaire, entreprise, privé ou local.

Les noms sont qualifiés par une origine de registre ou un namespace dont le contrôle est prouvé par une clé. Les conflits de noms ne sont jamais résolus par le premier pair rencontré. La délégation, la rotation et la révocation des clés sont explicites.

Les registres peuvent proposer des miroirs HTTP/TLS et des points de rendezvous. Ils ne sont pas nécessaires pour vérifier un contenu déjà acquis, ni pour échanger des blobs entre pairs qui se connaissent.

### 4.2 Découverte P2P

La découverte de fournisseurs est une fonction distincte de l'autorité de publication. Une DHT, un annuaire fédéré, le LAN/mDNS ou un rendezvous peuvent annoncer : « ce pair prétend posséder le digest X ». Cette annonce est non fiable et expirante.

La découverte ne prouve ni l'identité de l'éditeur, ni la qualité, ni la sécurité du package. Elle fournit seulement des candidats de transfert. Les résultats peuvent être absents, obsolètes, malveillants ou censurés sans altérer la vérification cryptographique.

### 4.3 Transfert

Le transfert est adressé par digest, découpé en blocs bornés et reprenable. Un client peut récupérer des blocs en parallèle auprès de plusieurs pairs, d'un miroir ou d'un registre. Chaque bloc est vérifié avant d'être admis dans le ContentStore ; l'arbre final est vérifié avant installation.

Les transports sont interchangeables :
- HTTP/TLS pour les miroirs et les environnements simples ;
- TCP persistant pour les environnements où il est disponible ;
- WebRTC DataChannel pour le P2P direct après validation de bout en bout dans le runtime ;
- relais/rendezvous lorsque le NAT ou le pare-feu empêche une liaison directe ;
- transports navigateur/WASM selon les capacités de l'hôte.

Le protocole de packages ne dépend pas de WebRTC. L'état actuel du dépôt documente encore des limites d'intégration runtime WebRTC : ce RFC ne transforme pas ce transport en fonctionnalité livrée.

### 4.4 Disponibilité et résilience

Un pair peut servir uniquement les blocs qu'il possède et choisit de partager. La réplication est opportuniste, avec quotas de disque, limites de bande passante, expiration des annonces, priorités et politiques de conservation. Un utilisateur peut désactiver l'upload, limiter le partage au LAN, n'autoriser que certains namespaces ou interdire tout trafic P2P.

Le client privilégie le cache local, puis les pairs de confiance opérationnelle/latence acceptable, puis les miroirs et enfin les sources configurées. La provenance cryptographique ne dépend jamais de ce classement.

Aucune disponibilité permanente n'est promise sans réplication effective. Les packages rares doivent pouvoir être épinglés par des miroirs ou des pairs de conservation volontaire.

## 5. Sécurité et chaîne de confiance

Le réseau est hostile par défaut. Un pair peut mentir, envoyer des octets arbitraires, ralentir, interrompre, rejouer ou tenter d'épuiser les ressources.

Garanties requises :

- vérification du digest cryptographique de chaque bloc et du contenu complet avant admission ;
- signatures des manifestes/releases et des changements de canaux ;
- racines de confiance configurables, délégation, rotation, révocation et seuils de signatures pour les namespaces sensibles ;
- métadonnées protégées contre le rollback et l'expiration silencieuse ;
- journal de transparence append-only facultatif ou fédéré pour détecter les publications équivoques ; ce journal apporte de l'audit, pas une preuve de correction ;
- validation locale des attestations de build, tests et certificats ; une signature prouve une origine selon une clé, pas l'innocuité du code ;
- aucun hook de build ou script d'installation arbitraire exécuté automatiquement ;
- build hermétique par défaut, réseau désactivé sauf capacité explicitement accordée, limites CPU/mémoire/temps/espace ;
- extraction d'archives sûre : chemins confinés, tailles/ratios bornés, nombre de fichiers borné, refus des liens dangereux et des collisions ;
- protections contre spam, Sybil, empoisonnement DHT, déni de service, fuite de métadonnées et confusion de namespace.

Les preuves Heaven, certificats MIR, rapports Quickcheck/Lawcheck, résultats de fuzzing et tests peuvent être attachés à une release. Leur statut reste distinct : reçu, exécuté localement, vérifié, certifié selon un noyau identifié, rejeté ou incompatible. Une preuve distante n'est jamais certifiée sur la seule foi de son auteur.

## 6. Marketplace : découverte sans score magique

Hab doit proposer une expérience de marketplace complète, pas seulement une page de téléchargement :

- recherche par nom, domaine, API, types, protocoles, cibles et capacités ;
- filtres par licence, compatibilité, taille, coût Green & Fast mesuré, statut de maintenance et provenance ;
- comparaison des versions et des dépendances ;
- visualisation du graphe transitif et des capacités demandées/accordées ;
- affichage séparé des tests, fuzzing, preuves formelles, audits et mesures de performance, avec leur périmètre et leur date ;
- installation, épinglage, mise à jour, rollback, publication, miroir et gestion des clés ;
- commentaires et évaluations communautaires clairement séparés des signaux cryptographiques et des vérifications techniques.

Aucun score global opaque ne doit fusionner popularité, sécurité, performance, preuve et qualité. Les axes restent distincts et les données absentes restent « inconnues », jamais zéro. Les métriques Green & Fast doivent préciser cible, machine, toolchain, protocole, charge et reproductibilité ; elles ne constituent pas une garantie universelle.

Le store peut accueillir des packages Heaven, des applications Hab, des composants River, des plugins, des modèles et des artefacts de données, à condition que chaque catégorie ait un contrat de type et de capacité explicite. Il ne doit pas devenir un dépôt d'exécutables arbitraires privilégiés.

## 7. Intégration Heaven / River / Hab

- **Heaven** : manifeste typé, résolution déterministe, interfaces, capacités, diagnostics de dépendances, vérification des contrats et preuves.
- **River** : intégration avec les contrats réels de tâches, acteurs, transport et cycle de vie après audit ; ce RFC ne lui attribue pas de responsabilité nouvelle non confirmée.
- **Hab** : expérience de publication, exploration, revue, installation, audit, gestion des versions, collaboration et opérations du store.
- **Runtime** : admission locale d'un package uniquement après vérification de digest, provenance, compatibilité, capacités et politique.

Le modèle doit rester bidirectionnel : publier/consommer, annoncer/découvrir, exporter/importer, signer/vérifier, produire/contrôler. Les contrats et métadonnées doivent pouvoir être inspectés dans les deux sens ; les transformations avec perte doivent être déclarées.

## 8. Green & Fast du store

Le store lui-même doit être mesuré et optimisé :

- déduplication par contenu et références partagées ;
- cache local prioritaire et réutilisation des blocs ;
- transferts parallèles bornés, reprise par blocs et backpressure ;
- compression négociée seulement si le gain réseau dépasse le coût CPU/énergie ;
- choix du pair fondé sur latence, débit, disponibilité et coût local, sans sacrifier la vérification ;
- garbage collection du ContentStore par graphe de références, avec protection des packages épinglés et des générations déployées ;
- quotas, limites de concurrence et arrêt coopératif ;
- mesures séparées : CPU, wall, mémoire/RSS, octets réseau, octets disque, énergie quand disponible, taux de cache, temps de vérification et coût de déduplication.

Ne pas prétendre qu'un transport P2P est toujours plus rapide ou plus vert : sur un LAN ou avec un cache chaud, oui potentiellement ; sur un réseau lent, un pair distant ou un contenu rare, un miroir CDN peut être meilleur. Le choix doit être mesuré.

## 9. Protocole minimal envisagé

Le protocole v1 doit rester simple et versionné :

- `ResolveName` : nom + contrainte + registre/politique → release candidates et métadonnées signées ;
- `FetchManifest` : digest du manifeste → manifeste canonique ;
- `FindProviders` : digest → annonces expirantes de pairs candidats ;
- `GetBlock` : digest + plage/bloc → octets bornés ;
- `PublishRelease` : manifeste signé + références de contenu + attestations ;
- `Advertise` / `Withdraw` : annonce et retrait de disponibilité d'un digest ;
- `Revoke` : révocation d'une clé, release ou canal selon une politique signée.

Les messages sont indépendants du transport, authentifiés lorsque nécessaire, limités en taille et conçus pour être idempotents. La sérialisation canonique, les codes d'erreur, les limites et la machine à états devront être spécifiés et testés avant implémentation.

## 10. Phasage et critères d'acceptation

### S0 — Audit et modèle de données
- auditer package.zig, Artifact, stores/cache, build, capacités et transport ;
- définir les domaines de hash, les formats canoniques, namespaces et menaces ;
- documenter les responsabilités et réutilisations, sans nouveau magasin parallèle.

**Acceptation :** diagramme de données et de confiance, formats versionnés, tests de canonisation, aucune ambiguïté entre nom/version/digest.

### S1 — Store local vérifiable
- ContentStore unique, import/export par digest, cache immuable ;
- manifeste et lockfile sérialisés canoniquement ;
- tests corruption, collision de namespace, traversal, archives hostiles et GC.

**Acceptation :** contenu altéré rejeté avant installation ; déduplication vérifiée ; offline fonctionnel.

### S2 — Publication signée et registre fédéré
- namespace et clés, publication atomique, canaux, miroirs ;
- métadonnées anti-rollback, rotation/révocation et attestations.

**Acceptation :** un registre compromis ne peut pas substituer silencieusement une release signée différente ; les politiques locales restent souveraines.

### S3 — Transfert P2P
- découverte de fournisseurs et transfert reprenable par digest ;
- intégration au transport après validation WebRTC ou transport alternatif ;
- relais, quotas, backpressure et partage opt-in.

**Acceptation :** deux nœuds indépendants échangent un package complet ; corruption, pair menteur, interruption, reprise, fermeture et reconnexion sont testés.

### S4 — Marketplace Hab
- recherche, filtres, fiches, comparaisons, publication, commentaires, audits et permissions ;
- affichage distinct des preuves, tests, provenance et métriques.

**Acceptation :** parcours complet créateur → publication → découverte → revue → installation → mise à jour/rollback.

### S5 — Distribution avancée et écosystème
- réplication communautaire, politiques d'entreprise, conservation, mirrors et cache multi-cibles ;
- packages de composants, applications, modèles, plugins et artefacts typés ;
- migration des outils bootstrap vers Heaven-native.

**Acceptation :** fonctionnement documenté sur natif, navigateur et WASM selon les capacités réellement disponibles ; aucune dépendance Zig dans la cible finale.

## 11. Hors périmètre du premier jalon

- blockchain, token spéculatif ou consensus global ;
- paiement obligatoire, notation financière ou commission ;
- exécution automatique de scripts à l'installation ;
- confiance accordée à un pair parce qu'il est populaire ;
- preuve de sécurité déduite d'un hash, d'une signature ou d'une CI verte ;
- promesse d'une disponibilité P2P permanente sans pairs qui conservent le contenu ;
- remplacement immédiat des transports ou stores existants avant audit et mesures.

## 8 bis — Heaven Content Fabric et compatibilité IPFS

### Décision proposée

Adopter **IPFS comme format et réseau d'interopérabilité**, et construire au-dessus une couche de contenu propre à Heaven, nom de travail **Heaven Content Fabric (HCF)**. HCF ne doit pas devenir un second package manager ni un second CAS : il définit les contrats de résolution, de vérification, de cache, de transfert et de rétention en s'appuyant sur le ContentStore unique de la section 2.

Cette décision sépare trois choses souvent confondues :

- **Identité du contenu** : CID/IPLD et multihash, ou identifiant HCF explicitement versionné ; un identifiant adresse des octets, il n'atteste pas l'identité de l'éditeur.
- **Confiance** : manifeste de release signé, clés et politiques de namespace, provenance et attestations ; vérifier un CID ne remplace jamais cette vérification.
- **Disponibilité** : pairs, nœuds de conservation, miroirs et caches ; posséder un CID ne garantit pas que le contenu soit encore disponible.

HCF doit pouvoir lire et servir les formats IPFS pertinents (CID, codecs IPLD retenus, blocs et CAR) sans imposer que chaque nœud Heaven soit un nœud IPFS complet. Le choix du multihash est inscrit dans le CID et dans les formats canoniques ; aucune conversion silencieuse entre BLAKE3, SHA-256 ou un autre digest n'est permise. Les digests BLAKE3 déjà présents dans Heaven restent utilisables dans leur propre espace d'identifiants, avec un encodage explicite compatible avec les règles CID lorsqu'un pont IPFS est activé.

### Navigateur : un vrai client, un fournisseur opportuniste

**Oui, le mode navigateur est viable**, à condition de ne pas promettre qu'un onglet constitue un nœud de conservation permanent. Le navigateur doit être un participant de première classe pour consommer, vérifier, construire des CIDs, mettre en cache et éventuellement partager les blocs qu'il possède et que l'utilisateur autorise.

Profils de nœuds :

| Profil | Rôle et garanties |
|---|---|
| **Browser Node** | Consommation, vérification locale, cache IndexedDB, publication initiée par l'utilisateur et partage opportuniste tant que l'application est active. Persistance soumise aux quotas, à l'éviction et aux politiques du navigateur. |
| **Native Node** | Nœud durable : stockage configurable, pinning, annonce de disponibilité, transfert en arrière-plan, réplication et contrôle fin des ressources. |
| **Hosted Node** | Nœud serveur/organisation, joignable et administré, pouvant conserver et servir des contenus selon des quotas et une politique explicite. |

Le navigateur peut télécharger, vérifier et republier une release signée ; il peut aussi contribuer au réseau en session active. Il ne doit jamais être compté comme réplica durable sans confirmation d'un stockage persistant effectivement accordé et contrôlé. Même avec ce stockage, l'utilisateur peut effacer les données, le navigateur peut évincer le cache et l'onglet peut être suspendu ou fermé. L'interface Hab doit afficher clairement « cache local », « partage actif », « épinglé sur un nœud durable » et « disponibilité inconnue » comme états distincts.

### Transports selon le contexte d'exécution

Le protocole HCF reste indépendant du transport. Les transports sont sélectionnés par capacités détectées, pas par hypothèse sur le navigateur :

- **WebRTC DataChannel** : liaison navigateur-à-navigateur lorsque la signalisation, ICE et les relais nécessaires sont disponibles ; conserver les validations E2E et lifecycle comme prérequis.
- **WebRTC Direct / relais libp2p** : connecter un navigateur à un nœud public ou relayé lorsque le modèle de connectivité le permet.
- **WebTransport** : transfert navigateur-serveur lorsque le navigateur et le serveur le prennent en charge ; ne pas en faire l'unique voie.
- **WebSocket sécurisé (WSS)** : voie de compatibilité pour signalisation et échanges lorsque WebTransport n'est pas disponible.
- **HTTPS trustless gateway / miroir** : voie de repli universelle ; le client vérifie toujours localement les blocs et la racine attendue avant admission.

Les sockets TCP/UDP bruts ne sont pas disponibles aux applications Web ordinaires. Le choix de transport ne doit donc pas être codé comme une exigence de l'API package. Un transfert interrompu doit pouvoir reprendre par blocs et changer de transport ou de fournisseur sans changer l'identité du contenu.

### Helia : accélérateur de prototype, pas dépendance architecturale

Helia est une implémentation IPFS JavaScript adaptée aux environnements navigateur et Node. Elle constitue un bon moyen de prototyper l'interopérabilité CID/IPLD/CAR et de tester les échanges avec l'écosystème IPFS. Elle ne doit cependant pas devenir une dépendance obligatoire du runtime Heaven, ni déplacer le cœur du système vers JavaScript.

Trajectoire recommandée :

1. **Interopération** : fixtures CID/IPLD/CAR communes et tests croisés avec Helia/Kubo.
2. **Prototype Hab navigateur** : utiliser Helia derrière une interface HCF étroite ; stockage navigateur explicitement best-effort.
3. **Nœud natif Heaven** : implémenter progressivement les primitives HCF nécessaires en Heaven, avec les bindings natifs temporaires uniquement là où ils sont indispensables.
4. **Convergence** : mêmes contrats, formats, règles de confiance et tests de conformité pour navigateur, natif et WASM ; implémentations de transport adaptées à chaque hôte.

Un Service Worker peut aider au cache et au service de réponses vérifiées, mais ne doit pas être traité comme un daemon pair durable : son cycle de vie est contrôlé par le navigateur et il ne fournit pas le même environnement de connectivité qu'un onglet. Le rôle réseau P2P actif reste dans le contexte où les API nécessaires sont effectivement disponibles.

### Parcours de téléchargement et de publication

1. Résoudre le nom auprès d'un registre configuré et vérifier la signature du manifeste.
2. Vérifier la compatibilité, les capacités et la politique locale avant installation.
3. Résoudre les blocs par CID/digest ; interroger cache local, pairs, nœuds de conservation puis miroirs.
4. Vérifier chaque bloc et la racine attendue avant de l'admettre dans le ContentStore.
5. Vérifier à nouveau le manifeste/release et les références transitives avant installation.
6. Si le partage est activé, annoncer uniquement les blocs effectivement présents et partageables ; l'annonce expire et peut être retirée.
7. À la publication navigateur, transférer explicitement vers au moins un nœud durable si une disponibilité après fermeture est souhaitée.

### Critères d'acceptation propres au navigateur

- mêmes vecteurs de test CID, canonisation et CAR dans les implémentations Heaven et les outils IPFS de référence ;
- rejet d'un bloc altéré, d'un manifeste non signé ou d'une release incompatible, quel que soit le fournisseur ;
- tests de quota, éviction, stockage refusé, mode privé, fermeture d'onglet, reprise et perte de connectivité ;
- aucun affichage « disponible » fondé uniquement sur une annonce non vérifiée ou un cache navigateur non durable ;
- fallback HTTPS vérifié quand le transport P2P est indisponible ;
- conformité fonctionnelle du client navigateur sans prétendre qu'il fournit un service always-on.

Références techniques à maintenir à jour pendant l'implémentation :
- [IPFS — IPFS in web apps](https://docs.ipfs.tech/how-to/ipfs-in-web-apps/) ;
- [Helia](https://helia.io/) ;
- [libp2p — WebRTC](https://docs.libp2p.io/concepts/transports/webrtc/) ;
- [libp2p — WebTransport](https://docs.libp2p.io/concepts/transports/webtransport/) ;
- [IPFS — CAR files](https://docs.ipfs.tech/concepts/).

## Références de conception

- [Nix × IPFS — Milestone 1](https://blog.ipfs.tech/2020-09-08-nix-ipfs-milestone-1/).
- [IPFS — Architecture et Merkle DAG](https://github.com/ipfs/specs/blob/main/ARCHITECTURE.md).
- [Peerix — cache binaire Nix pair-à-pair](https://github.com/cid-chan/peerix).

- IPFS : adressage par contenu, Merkle DAG, découverte et transfert indépendants.
- Nix × IPFS : distribution pair-à-pair d'artefacts reproductibles et séparation entre plan de build et contenu.
- Peerix : cache binaire Nix alimenté par les stores des pairs.
- Spécification Heaven existante : `docs/spec/_packages_deployment_node_lifecycle.md`, `docs/spec/_network_transport.md`, `src/core/package.zig`, `src/core/artifact.zig`.

Ces références inspirent des mécanismes ; Heaven conserve son propre format, sa politique de confiance et ses contrats.
