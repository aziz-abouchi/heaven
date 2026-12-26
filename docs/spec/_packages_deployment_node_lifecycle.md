# Packages, déploiements versionnés et cycle de vie des nœuds

**Statut :** architecture en cours de réalisation. Le premier socle Zig `src/core/package.zig` est commencé : validation de manifestes en mémoire, identité BLAKE3 canonique, validation structurelle de lockfiles et vérification de contenu. Le parseur de manifeste, le résolveur, le cache disque, les commandes CLI, le registre, les signatures et les déploiements ne sont pas encore implémentés. Les commandes et garanties décrites ci-dessous restent des objectifs tant qu'elles ne sont pas démontrées par des tests dédiés.

## Objectif

Définir un socle cohérent pour construire, publier, installer, vérifier, déployer, mettre à jour et retirer des composants Heaven, sur une machine comme sur un cluster. Le package manager, le gestionnaire de déploiement et le cycle de vie des nœuds doivent partager les mêmes identités d'artefacts, politiques de confiance, capacités et mécanismes de reprise.

Ce socle doit servir Heaven, Hab et River sans confondre leurs responsabilités : Heaven fournit les contrats de langage, de compilation, d'exécution et de sécurité ; Hab fournit l'expérience web et les outils de création/opération ; River reste une composante de premier rang dont les contrats propres doivent être raccordés après audit, sans lui inventer un rôle.

## Principes non négociables

1. **Identité immuable.** Un artefact est identifié par le hash de son contenu canonique et de ses métadonnées sémantiques pertinentes. Un nom/version est un alias humain, jamais son identité de sécurité.
2. **Reproductibilité vérifiable.** Manifestes, dépendances résolues, toolchain, cible, options, sources et provenance sont enregistrés. Une reconstruction doit pouvoir être comparée à l'artefact attendu.
3. **Confiance explicite.** Télécharger ou installer n'implique pas faire confiance. Les signatures attestent une provenance selon une politique ; elles ne prouvent pas la correction du code.
4. **Capacités minimales.** Aucun package, plugin, hook de build ou processus ne reçoit de droits implicites. Les droits sont déclarés, accordés par politique et contrôlés à l'exécution par le nœud destinataire.
5. **Vérification indépendante.** Les preuves reçues du réseau, certificats de compilation et métadonnées de cache sont des entrées non fiables jusqu'à validation par la base de confiance locale.
6. **Pas de perte silencieuse.** Installation, migration, mise à jour et arrêt sont transactionnels autant que possible, avec états persistés, journaux et erreurs explicites.
7. **Interopérabilité et auto-hébergement.** Le format doit être documentable et lisible sans dépendre éternellement d'un outil Zig. Zig reste un bootstrap transitoire conformément à la décision d'architecture existante.
8. **Offline-first.** Les caches locaux doivent permettre de reconstruire, vérifier et exécuter les artefacts déjà acquis sans accès au registre.

## État d'implémentation vérifié

La première tranche est isolée de `src/core/import.zig` : le chargeur actuel importe des fichiers source et conserve un cache de chemins/noms ; il ne constitue pas un gestionnaire de dépendances versionnées.

Le nouveau module `src/core/package.zig` fournit actuellement :

- validation des noms de packages, versions strictes `MAJOR.MINOR.PATCH`, contraintes simples, et identifiants de capabilities ;
- validation d'un ordre canonique des dépendances et capabilities dans un manifeste ;
- digest BLAKE3 calculé sur une séquence de champs explicitement préfixés par leur longueur ;
- validation des lockfiles : ordre canonique, références de dépendances présentes, interdiction des auto-dépendances et révisions Git complètes (40 ou 64 caractères hexadécimaux) ;
- vérification cryptographique du contenu reçu contre un digest BLAKE3.

Ce module est enregistré dans `build.zig` et ses tests sont raccordés à `zig build test`. Le code n'est pas encore confirmé par une exécution CI : les checks GitHub du commit d'intégration sont en attente. Le format sérialisé du manifeste/lockfile n'est pas figé à ce stade ; aucun contrat JSON/TOML ne doit être considéré comme stable.

Limites connues de cette tranche : elle ne résout pas encore les contraintes semver, ne détecte pas encore les cycles transitifs du graphe, ne lit ni n'écrit de fichiers, ne télécharge aucun package et ne vérifie pas de signatures. BLAKE3 apporte une identité/intégrité de contenu, pas une authentification de l'éditeur.

## 1. Modèle de package

Un package contient au minimum :
- un identifiant de namespace et de nom ;
- une version publiée selon une politique de compatibilité explicite ;
- un digest de contenu immuable ;
- un manifeste canonique ;
- les unités/modules exportés et leurs interfaces publiques ;
- les dépendances directes avec contraintes et digests résolus ;
- les cibles et profils supportés ;
- les capacités demandées, séparées des capacités effectivement accordées ;
- les licences, auteurs, provenance et attestations disponibles ;
- les tests, contrats et preuves attachés, chacun avec son statut et son périmètre ;
- les informations de compilation nécessaires à la reproductibilité.

Les dépendances transitives sont résolues en un graphe sans ambiguïté puis figées dans un lockfile. Le lockfile est versionné avec le projet. Une installation reproductible ne réinterprète pas les contraintes de version : elle suit les digests enregistrés.

Les conflits de versions ne sont jamais résolus par une mise à niveau silencieuse. Le résolveur doit expliquer le conflit et proposer un changement explicite. L'isolation de versions est permise lorsque le modèle de modules et les ABI le permettent ; sinon, le conflit est bloquant.

## 2. Registres et distribution

Le protocole distingue :
- **registre** : découverte des noms, versions, métadonnées et politiques ;
- **stockage de blobs** : transfert de contenu adressé par digest ;
- **cache local** : stockage immuable, vérifié et réutilisable ;
- **miroir privé** : politique d'entreprise ou de déploiement ;
- **échange pair-à-pair** : transport possible via WebRTC, sans lui confier l'autorité.

Le registre n'est pas une autorité d'exécution. Un nœud valide le digest, la signature selon ses ancres de confiance, la politique de provenance et les capacités avant d'admettre un package. Les transports peuvent être HTTP/TLS, WASI ou P2P ; la sécurité ne dépend pas de la confidentialité du transport.

Les téléchargements sont reprenables, bornés en taille et en débit, contrôlés contre les traversées de chemin, collisions, archives piégées et épuisements de ressources. Les métadonnées sont canonisées avant hachage/signature. La rotation et la révocation des clés font partie du modèle.

## 3. Build et hooks

Le build doit être déclaratif et hermétique par défaut :
- entrées, sorties, variables autorisées, cible et toolchain explicites ;
- accès réseau désactivé par défaut ;
- système de fichiers limité aux entrées/sorties déclarées ;
- budgets CPU, mémoire, temps et taille ;
- cache adressé par contenu ;
- traces de provenance et résultats de tests.

Un hook arbitraire n'est jamais exécuté à l'installation. Si un package requiert une étape de génération, elle est décrite comme une action de build isolée, auditable et soumise à des capacités spécifiques. Les dépendances de build et d'exécution sont distinguées.

## 4. Preuves, E-Graphs et artefacts dérivés

Un package peut transporter des preuves, certificats MIR/backend, résultats de tests et fragments d'E-Graph. Ces objets sont indexés par digest et décrivent précisément :
- le contenu et la version des règles ;
- le noyau ou vérificateur requis ;
- les hypothèses et axiomes ;
- le périmètre exact de la proposition certifiée ;
- les versions de sémantique et de représentation ;
- le statut : reçu, analysé, vérifié localement, rejeté ou incompatible.

La réplication d'un E-Graph n'autorise pas automatiquement l'application de ses égalités. Les règles et égalités distantes sont des propositions ; le moteur local vérifie les conditions de congruence, types, effets et preuves avant admission. Une preuve n'est jamais promue au statut certifié sur la seule foi de sa signature ou du nœud émetteur.

## 5. Déploiement et hot reload

Chaque release de déploiement référence des digests de packages et une configuration canonique. Elle possède un identifiant de génération immuable et un historique append-only.

Cycle cible :
1. résoudre et verrouiller les dépendances ;
2. construire et vérifier les artefacts ;
3. produire un plan de déploiement signé/attesté ;
4. installer la génération candidate en parallèle de la génération active ;
5. exécuter les checks de santé, contrats, invariants et tests de compatibilité ;
6. diriger progressivement une part explicitement définie du trafic ou des tâches vers la candidate ;
7. promouvoir ou abandonner la candidate ;
8. conserver l'ancienne génération jusqu'à expiration des références et fin des opérations qui l'utilisent.

Le rollback réactive une génération antérieure déjà vérifiée ; il ne prétend pas annuler les effets externes irréversibles. Les migrations d'état sont versionnées, déterministes autant que possible, prévalidées et accompagnées d'une stratégie de retour. Une migration non réversible exige une fenêtre de compatibilité ou une sauvegarde/restauration explicitement validée.

Les acteurs ne changent pas de code au milieu d'une transition non sûre. Stratégies possibles : compatibilité en place, migration d'état vérifiée, coexistence des générations jusqu'à terminaison, ou redémarrage contrôlé. Le choix est déclaré par comportement d'acteur et non deviné par le runtime.

## 6. Cycle de vie des nœuds et drainage

États cibles : `joining`, `active`, `cordoned`, `draining`, `stopping`, `stopped`, `failed`.

- `cordon` retire le nœud des nouvelles admissions.
- `drain` traite les tâches actives selon leur politique : terminer, migrer, checkpoint/reprendre ou échouer explicitement.
- `shutdown` ferme les ressources et connexions après drainage.
- `force_stop` est une opération de rupture, auditée, qui invalide les leases et déclenche la récupération.

Une tâche n'est migrable que si son état, ses continuations, ses ressources et ses effets sont transférables selon un contrat explicite. Un handle de socket, une capacité locale ou une transaction externe ne sont pas sérialisés comme de simples octets. Les tâches non migrables doivent terminer ou être interrompues avec un statut visible.

Le scheduler utilise des leases avec expiration, identifiants de tentative et déduplication. Une lease expirée ne prouve pas que l'ancien nœud a cessé d'agir : les effets externes doivent être protégés par fencing tokens ou idempotence lorsque nécessaire. Pas de promesse d'exécution exactly-once sans mécanisme externe qui la garantit.

## 7. Placement, capacités et admission

Le placement (automatic, preferred, pinned) est une préférence/contrainte d'ordonnancement, jamais une autorisation. Le scheduler sélectionne seulement parmi les nœuds admissibles ; chaque nœud vérifie localement les capacités, identité de tâche, digest de code, politique de confiance, ressources et version sémantique.

Une tâche épingle ses exigences de runtime/ABI et les versions de packages compatibles. Un nœud en maintenance, non conforme, révoqué ou exécutant une génération interdite ne reçoit pas de nouvelle tâche. Un placement pinned indisponible attend ou échoue selon la politique déclarée ; il ne bascule pas silencieusement ailleurs.

## 8. API de commande envisagée

Les noms ci-dessous sont illustratifs et ne sont pas des commandes existantes :

```text
heaven pkg init
heaven pkg add <namespace>/<name> --version <constraint>
heaven pkg resolve
heaven pkg install --locked
heaven pkg verify
heaven pkg build
heaven pkg publish
heaven pkg audit

heaven deploy plan <release>
heaven deploy apply <release> --strategy canary
heaven deploy promote <generation>
heaven deploy rollback <generation>
heaven deploy history

heaven node cordon <node>
heaven node drain <node> --timeout <duration>
heaven node shutdown <node>
heaven node status
```

Le format du manifeste, du lockfile, des attestations et des protocoles réseau doit être spécifié avant de figer ces interfaces CLI.

## 9. Rôle de HAB et de River

HAB doit offrir une expérience complète de création, publication, exploration, installation, audit, déploiement et exploitation des applications Heaven sur le web. Ce n'est pas seulement un IDE ou un tableau de monitoring. Les vues opérationnelles doivent exposer les décisions et leurs raisons : versions, dépendances, provenance, droits demandés/accordés, nœuds admissibles, progression, erreurs et possibilité de rollback.

Les contrats de River doivent être intégrés à ce cycle après audit de son rôle et de ses interfaces réelles. Aucun rôle supposé ne doit être introduit par ce document.

## 10. Découpage de réalisation et critères d'acceptation

### P0 — Audit et formats
- inventorier le système de modules/imports, le build, les artefacts, les capacités et les stores existants ;
- définir manifeste canonique, lockfile, digest et règles de compatibilité ;
- documenter le modèle de menace et les états de maturité.

**Acceptation :** formats versionnés, exemples parseables, tests de canonisation et aucun changement implicite de dépendance.

### P1 — Package manager local
- init, résolution déterministe, lock, cache adressé par contenu, install, verify ;
- builds hermétiques initiaux et limites explicites ;
- tests de corruption, conflit, traversal, archive hostile et offline.

**Acceptation :** même lock + mêmes entrées produisent le même graphe résolu ; artefacts altérés rejetés.

### P2 — Registre et publication
- API de registre et stockage de blobs ;
- signatures, attestations, révocation, miroirs et publication atomique ;
- audit de supply chain.

**Acceptation :** un package non approuvé ne peut pas être exécuté par défaut ; digest/signature vérifiés avant admission.

### P3 — Déploiement local et hot reload
- générations immuables, staging, health checks, promotion, rollback ;
- coexistence et migrations d'acteurs versionnées.

**Acceptation :** échec d'une candidate conserve la génération active ; rollback restaure exactement l'artefact précédent ; effets irréversibles clairement signalés.

### P4 — Cycle de vie des nœuds
- cordon, drain, arrêt propre, leases, reprise et fencing ;
- classification des tâches migrables/rejouables/non migrables.

**Acceptation :** aucune tâche perdue silencieusement ; tests de panne pendant chaque transition.

### P5 — Distribution P2P
- échange de packages par digest, manifests et attestations via transports interchangeables dont WebRTC ;
- réplication d'E-Graphs et certificats avec validation locale ;
- distribution des tâches soumise au placement et aux capacités.

**Acceptation :** nœud malveillant ou partitionné ne peut imposer code, preuve, droits ou résultat non vérifiés.

### P6 — Hab/River et auto-hébergement
- parcours web complet dans Hab ;
- intégration des contrats River après audit ;
- migration progressive des outils bootstrap vers Heaven.

**Acceptation :** parcours démontré de création à publication, déploiement, rollback et maintenance ; aucun outil Zig requis dans la cible finale, conformément à la frontière de bootstrap.

## Hors objectifs et garanties à ne pas revendiquer

- Pas d'exécution exactement une fois garantie par le seul scheduler.
- Pas de rollback magique des effets externes.
- Pas de confiance accordée à un registre, une signature, un pair ou une preuve distante sans politique/vérification locale.
- Pas de migration automatique de tout acteur ou de toute continuation.
- Pas de consensus global nécessaire pour chaque tâche ou chaque insertion d'E-Graph.
- Pas d'affirmation que ces fonctionnalités sont déjà présentes : chaque tranche doit être implémentée, testée et documentée séparément.
