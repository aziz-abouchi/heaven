# Frontière Heaven ↔ système d'exploitation

**Date** : 2027-01-01  
**Statut** : décision d'architecture proposée ; contrat cible, pas preuve d'implémentation complète.

## Décision

Heaven ne doit être ni un simple habillage de l'OS, ni un noyau concurrent qui réimplémente les services privilégiés de la machine.

Le modèle retenu est une **autonomie sémantique avec délégation mécanique contrôlée** :

- l'OS fournit les mécanismes privilégiés : mémoire virtuelle, protection de pages, horloges, interruptions, pilotes, sockets, fichiers, processus et primitives atomiques ;
- Heaven définit la sémantique observable par les programmes, les politiques d'accès, les budgets, l'ordonnancement logique, la gestion de propriété, les protocoles et les garanties de compilation ;
- une couche plateforme étroite traduit les opérations Heaven vers les mécanismes disponibles sur chaque hôte ;
- aucune propriété non garantie par l'OS ou par l'adaptateur ne doit être présentée comme une garantie Heaven.

L'objectif est de réduire les dépendances accidentelles à l'OS sans dupliquer les mécanismes qui sont plus efficacement et plus sûrement fournis par le noyau.

## 1. Invariants non délégués

Même lorsque le mécanisme est fourni par l'OS, Heaven reste responsable de :

1. **Sémantique** : résultat, erreurs, ordre observable, durée de vie et comportement en cas d'échec.
2. **Autorité** : quelles ressources un programme peut demander et dans quelles limites.
3. **Propriété mémoire** : ownership, emprunts, régions, transferts et multiplicité QTT.
4. **Budgets** : limites de temps, mémoire, CPU, énergie, réseau et nombre de ressources.
5. **Concurrence logique** : acteurs, continuations, supervision, backpressure et annulation.
6. **Validation** : entrées non fiables, protocoles, provenance, tailles, débordements et transitions d'état.
7. **Portabilité** : contrat commun, avec disponibilité et précision explicitement typées.
8. **Observabilité** : distinguer mesures observées, valeurs dérivées, estimations et données indisponibles.

L'OS ne décide donc pas de la politique de sécurité Heaven, ne choisit pas les règles QTT et ne définit pas la sémantique des acteurs.

## 2. Mécanismes délégués

| Mécanisme | Fournisseur privilégié | Contrôle conservé par Heaven |
|---|---|---|
| Pages virtuelles et protection | OS / MMU | régions, ownership, permissions logiques, limites et validation |
| Allocation physique et mapping | OS | allocateur Heaven, stratégie, durée de vie, budgets et instrumentation |
| Préemption matérielle et threads hôtes | OS | tâches, continuations, priorités, supervision et politique de scheduling |
| TCP/IP, UDP, routage | OS | API réseau, capacités, validation des pairs, protocoles et limites |
| Pilotes et périphériques | OS | capacités typées, accès autorisé, formats et gestion des erreurs |
| Horloges et timers | OS / matériel | choix monotone/civil, précision déclarée, deadlines et budgets |
| Processus et isolation | OS | politique de création, limites, héritage de capacités et supervision |
| Système de fichiers | OS | chemins logiques, confinement, transactions et intégrité des données |
| Atomiques | CPU / OS | modèle mémoire Heaven et preuve des usages permis |
| Cryptographie matérielle | CPU / OS si disponible | API cryptographique, validation, gestion des clés et fallback explicite |

Heaven peut implémenter en espace utilisateur des services de haut niveau (scheduler coopératif, allocateur de régions, cache, protocole, store), mais ne doit pas prétendre remplacer une protection MMU, un pilote ou une isolation noyau.

## 3. Frontière en quatre couches

    Programme Heaven
      types, effets, QTT, capabilities, budgets
        ↓
    Runtime et bibliothèques Heaven
      acteurs, continuations, régions, protocoles, politiques
        ↓
    ABI plateforme stable
      contrats, erreurs normalisées, précision, handles opaques
        ↓
    Adaptateur hôte
      POSIX / Windows / WASI / Browser Host ABI / bare metal ciblé
        ↓
    OS, hyperviseur ou hôte d'exécution

L'ABI plateforme ne doit pas exposer directement les structures propres à un OS. Les handles sont opaques ; les erreurs sont normalisées en Unavailable, Denied ou Failed(reason) ; la précision d'une mesure est déclarée.

Un adaptateur ne peut pas augmenter une autorité reçue. Les capacités dérivées doivent être des sous-ensembles vérifiables des capacités parentes.

## 4. Sécurité : autorité explicite, mécanisme hôte

- Les imports et composants démarrent sans autorité ambiante, sous réserve du mécanisme de grants réellement appliqué par le runtime.
- Les capacités racines sont créées par un point d'entrée de confiance (launcher, superviseur ou hôte), puis restreintes.
- Une capacité n'est pas une simple étiquette : elle doit lier opération, ressource, permissions et contraintes.
- Les appels système sont accessibles seulement derrière les primitives plateforme autorisées. Un appel brut ne doit pas contourner les contrôles.
- Le contrôle doit être effectué au point d'utilisation, et non uniquement à l'acquisition d'un handle.
- Les chemins, noms DNS, adresses, tailles et identifiants issus de l'extérieur sont des données non fiables.
- Une permission réseau sur un nom DNS ne suffit pas à autoriser une adresse IP arbitraire après résolution. La résolution, le pair UDP et la connexion effective doivent être liés ou la limite doit être déclarée.
- Les erreurs Denied ne déclenchent pas de retry élargissant l'autorité. Unavailable permet un fallback uniquement si ce fallback respecte la politique.
- Le sandboxing du compilateur et de l'élaboration doit être distinct du sandboxing de l'exécution.

**État de preuve** : _security_methodology.md note que l'acquisition self-service persistante de certaines capabilities ne constitue pas une frontière de sécurité. Ce contrat ne transforme pas cette situation en garantie : un mécanisme de grants hôte doit être identifié et validé avant toute affirmation de confinement par capacités.

## 5. Performances et frugalité

La délégation au noyau n'est pas automatiquement la solution la plus rapide. Chaque frontière peut entraîner syscall, copie, changement de contexte, allocation ou synchronisation.

Règles de conception :

1. Garder les chemins chauds dans le runtime Heaven lorsque cela ne compromet pas la sûreté.
2. Regrouper les opérations hôte lorsque l'API et les garanties le permettent, sans augmenter les privilèges.
3. Préférer les buffers empruntés ou transferts de propriété explicites aux copies cachées.
4. Éviter les syscalls par élément : batch, vecteurs d'E/S et amortissement seulement après mesure.
5. Éviter les threads OS par tâche logique ; mutualiser les workers et utiliser continuations/acteurs côté Heaven.
6. Garder les chemins sans instrumentation minimaux ; compteurs et profils sont opt-in.
7. Mesurer séparément le coût de l'adaptateur, des syscalls, des copies, de l'ordonnanceur et du travail utile.
8. Ne pas remplacer un mécanisme OS par une implémentation Heaven sans benchmark apparié et tests de sûreté.

Aucune hypothèse de zéro-copy, de temps réel, de mémoire verrouillée ou de coût constant ne doit être formulée sans contrat hôte et preuve correspondante.

## 6. Portabilité : disponibilité explicite

La même sémantique Heaven doit être conservée lorsque le service existe, mais la disponibilité varie :

- **Linux/macOS/Windows** : adaptateurs natifs utilisant les primitives de l'OS, avec différences documentées.
- **WASI** : capacités et préopens explicitement accordés par l'hôte ; pas d'accès implicite au système de fichiers ou au réseau.
- **Browser/WASM** : seulement les API accordées par le navigateur et le host ABI ; pas de syscall natif supposé.
- **Bare metal** : cible distincte nécessitant un BSP, pilotes, gestion mémoire et interruptions propres. Ce n'est pas un fallback automatique de la cible native.

Une primitive absente retourne Unavailable, jamais un zéro sentinelle ou une réussite simulée. Une mesure Estimated ne satisfait pas une exigence Measured.

## 7. Politique mémoire et ordonnanceur

Le noyau conserve la protection et la gestion des pages. Heaven prend en charge les abstractions de niveau langage :

- régions explicites et destruction déterministe ;
- ownership et transferts vérifiables par QTT ;
- allocations bornées et échec explicite ;
- budgets par acteur/tâche ;
- pools ou arenas seulement lorsqu'ils sont justifiés par les profils ;
- scheduler Heaven sur un nombre borné de workers hôtes ;
- préemption logique par continuation, avec points de suspension définis et contrôlés.

La préemption matérielle reste une responsabilité de l'OS. Heaven ne promet pas qu'une continuation peut interrompre arbitrairement une instruction native ou une section critique.

## 8. Plan d'adoption progressif

| Étape | Travail | Critère de sortie |
|---|---|---|
| A | Inventorier chaque primitive plateforme et son appel hôte | matrice API → adaptateur → garanties → disponibilité |
| B | Normaliser erreurs, précision, handles et capabilities | tests de contrat communs sur chaque cible |
| C | Fermer les chemins d'autorité ambiante et raw syscall | tests adversariaux et preuve du grant au point d'entrée |
| D | Instrumenter les coûts de frontières | appels, octets copiés, allocations, latence, contention |
| E | Optimiser batch/zero-copy/pools/workers | benchmark apparié, équivalence et coût mémoire |
| F | Porter progressivement runtime et outils vers Heaven | remplacement vérifié du bootstrap, sans dépendance d'exécution durable |

Chaque étape doit conserver la distinction entre **implémenté**, **testé**, **validé par différentiel**, **mesuré** et **prouvé**.

## 9. Critères d'acceptation

- [ ] Chaque primitive externe a un contrat Heaven et un adaptateur identifié.
- [ ] Les opérations faillibles exposent des erreurs normalisées et non ambiguës.
- [ ] Les capacités sont émises par une autorité identifiée et restreintes sans extension.
- [ ] Aucun appel brut ne contourne le contrôle au point d'utilisation.
- [ ] Les garanties hôte sont séparées des garanties langage/runtime.
- [ ] Les cibles indisponibles échouent explicitement, sans simulation silencieuse.
- [ ] Les mesures de performance séparent coût Heaven, coût hôte et instrumentation.
- [ ] Les optimisations conservent la sémantique et sont validées par différentiel.
- [ ] Les composants Zig/Python/shell/C de bootstrap ont une trajectoire de remplacement en Heaven.
- [ ] Les revendications de sécurité, performance et frugalité sont reliées à des preuves ou mesures reproductibles.

## 10. Relations

- _platform.md_ : invariants de la plateforme et familles ABI.
- _security_methodology.md_ : modèle de menace et niveaux de sécurité.
- _runtime_observability_contract.md_ : provenance et protocole de mesure.
- _runtime.md_ et _continuations.md_ : runtime et scheduling logique.
- Issue #1096 : sécurité DNS, entropie et liaison résolution/connexion.
- Issue #1097 : campagnes A/B et diagnostics mémoire.

Ce document est une décision de conception proposée. Il ne prouve ni l'état actuel des capacités ni les propriétés de sécurité des adaptateurs existants.
