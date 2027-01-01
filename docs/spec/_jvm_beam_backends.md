# Backends JVM et BEAM : contrats et trajectoire

**Date :** 2026-12-27  
**Statut :** spécification d'architecture ; audit du dépôt au 2027-01-01 : aucun backend JVM ou BEAM n'est implémenté. Ce document ne constitue pas une preuve d'exécution.

## 1. Décision : une MIR Heaven commune

Heaven conserve une représentation intermédiaire typée commune, indépendante des plateformes et langages de sortie. JVM et BEAM sont des backends distincts, pas des dialectes permanents de la MIR Heaven.

```text
Heaven Core
    |
Typed MIR (unique)
    |
target-independent validation and optimization
    |
target-specific lowering
    +-- JVM lowering --> JVM bytecode + metadata
    +-- BEAM lowering -> BEAM modules + metadata
    +-- JS lowering ---> JavaScript + host profile
    +-- WASM lowering -> WASM module/component + host ABI
```

Les IR JVM et BEAM, si elles deviennent utiles, sont des IR de lowering locales au backend. Elles doivent être versionnées, inspectables, vérifiables et jetables. Elles ne doivent pas devenir des sémantiques concurrentes du langage.

Le backend reçoit une MIR validée et ne réinterprète pas l'AST. Toute instruction, propriété ou effet non supporté doit produire un diagnostic précis. Aucun fallback silencieux vers l'interpréteur ou vers une approximation non déclarée.

## 2. Matrice des cibles et environnements

| Backend | Artefact | Environnement/runtime | Contrat |
|---|---|---|---|
| `jvm` | JVM class files / modules | JVM compatible, version déclarée | bytecode vérifié, linkage et interop Java |
| `beam` | modules BEAM | version OTP/ERTS déclarée | processus, messages, exceptions et distribution selon OTP |
| `javascript` | ESM ou bundle JS | standalone, browser, Node, Deno, Bun | profil d'hôte et imports explicitement déclarés |
| `wasm` | WASM module ou component | freestanding, WASI, host ABI dédié | imports, mémoire et capacités vérifiés |
| `hab_web` | application web + manifeste/assets | browser + runtime Hab | produit web, Web Components et intégration réactive |

Le langage cible, le format d'artefact, l'environnement hôte, l'ABI et le runtime sont des dimensions séparées. Par exemple, JavaScript standalone n'implique ni DOM ni Node ; WASM freestanding n'implique pas WASI ; JVM ne garantit pas la disponibilité de toutes les bibliothèques Java ; BEAM n'accorde pas automatiquement l'accès réseau ou fichiers.

## 3. Backend JVM

### 3.1 Artefact et pipeline

Le backend `jvm` doit émettre des classes JVM vérifiables, avec une politique explicite de version de bytecode et de dépendances. Le pipeline cible est :

1. validation Typed MIR et vérification des types/layouts ;
2. lowering des valeurs, blocs, appels et effets vers une IR JVM locale ;
3. allocation des slots locaux et gestion de la pile d'opérandes ;
4. émission des classes, méthodes, champs et métadonnées ;
5. vérification indépendante des classes et du graphe de contrôle ;
6. linkage et exécution sur les JVM prises en charge.

Il faut choisir et documenter les conventions de représentation : types primitifs JVM, références, tableaux, structures Heaven, chaînes, fonctions, closures et valeurs dépendantes. Une représentation boxing/unboxing peut être un premier palier, mais son coût doit être mesuré et sa fidélité déclarée.

### 3.2 Interopérabilité

Prévoir :
- appels Heaven vers méthodes/constructeurs Java déclarés ;
- exports Heaven sous forme de classes et méthodes Java ;
- mapping explicite des exceptions, erreurs et traps ;
- correspondance des génériques et de l'effacement de types ;
- conventions de nommage, surcharge et résolution des symboles ;
- mapping des callbacks, interfaces fonctionnelles et méthodes virtuelles ;
- provenance reliant classes/méthodes/PC bytecode aux identifiants MIR et sources.

Les conversions non bijectives doivent être classées Exact, Normalized, Partial ou Lossy. Les informations Java non représentables dans Heaven sont conservées dans les métadonnées de provenance lorsque cela est possible, sans prétendre à un round-trip exact.

### 3.3 QTT et modèle mémoire JVM

La JVM est à mémoire gérée et ne fournit pas nativement le contrôle de propriété linéaire de Heaven. Le backend ne doit donc pas prétendre que le GC JVM implémente QTT.

- Les garanties QTT purement statiques peuvent être vérifiées avant émission.
- Les ressources externes doivent utiliser des scopes et protocoles de fermeture explicites.
- Une valeur linéaire ne doit pas être dupliquée dans le lowering.
- Les finalizers et Cleaner ne sont jamais une preuve de libération déterministe.
- Si l'ABI Java expose une valeur linéaire à du code Java non vérifié, le contrat doit dégrader la fidélité et signaler la frontière non sûre.
- Les types non représentables ou les opérations qui violent l'ownership doivent être rejetés ou passer par un wrapper explicite dont le coût est visible.

### 3.4 Concurrence et effets

Ne pas assimiler automatiquement tâches Heaven, continuations et acteurs River à des threads JVM. Définir les correspondances selon le modèle d'exécution choisi : threads, virtual threads, executors, futures ou runtime River embarqué. Les choix affectent ordonnancement, annulation, exceptions, latence et isolation.

## 4. Backend BEAM

### 4.1 Artefact et pipeline

Le backend `beam` doit émettre des modules compatibles avec une version OTP/ERTS explicitement déclarée. Le pipeline cible est :

1. validation Typed MIR ;
2. lowering vers une IR BEAM locale qui rend explicites appels, clauses, blocs, exceptions et tail calls ;
3. conversion des fonctions Heaven en fonctions BEAM et des motifs compatibles en clauses ;
4. émission des modules et métadonnées ;
5. validation/chargement par la toolchain OTP ciblée ;
6. tests sur ERTS, puis tests de distribution si le profil l'active.

Le backend doit distinguer le code BEAM natif de l'utilisation d'un port, NIF ou wrapper externe. Une simple passerelle vers un processus Erlang n'est pas une émission BEAM.

### 4.2 Interopérabilité OTP

Prévoir des contrats explicites pour :
- fonctions Erlang/Elixir et conventions module/fonction/arity ;
- tuples, listes, maps, atoms, binaries et records ;
- exceptions et erreurs `throw/exit/error` ;
- processus, messages, liens, monitors et références ;
- behaviours OTP, supervision et application lifecycle ;
- GenServer et protocoles de messages ;
- distribution, nœuds, cookies et frontières de confiance.

L'intégration OTP doit réutiliser les mécanismes natifs lorsqu'ils sont fidèles, plutôt que réimplémenter une supervision parallèle dans le backend.

### 4.3 Modèle acteur et QTT

Le modèle de processus BEAM est proche de certaines abstractions River, mais il n'est pas identique :
- la boîte aux lettres et le passage de messages BEAM ne prouvent pas à eux seuls l'ownership QTT ;
- le partage immuable peut être représentable, mais le transfert de propriété doit avoir un contrat distinct ;
- les messages Heaven doivent être sérialisables selon un schéma/version explicite lorsqu'ils traversent une frontière de processus ou de nœud ;
- les ressources linéaires doivent être consommées, transférées ou encapsulées dans un protocole, jamais copiées implicitement ;
- la supervision OTP peut être utilisée directement via BCE si la fidélité est établie.

Les continuations Heaven multi-shot ne doivent pas être mappées naïvement vers des closures/processus BEAM. Les états capturés, effets et ressources doivent satisfaire le contrat de duplicabilité correspondant.

### 4.4 Distribution

Le profil BEAM distribué doit spécifier identité des nœuds, authentification, sérialisation, version des messages, backpressure, partitions réseau, reconnexion, supervision distante et compatibilité rolling upgrade. La distribution BEAM n'est pas une permission implicite : elle exige une configuration et des autorisations de l'hôte.

## 5. Contrat BCE

BCE sélectionne des providers par capability, environnement, fidélité demandée, primitives disponibles et coût déclaré. Pour JVM et BEAM, distinguer strictement :

- **delivery** : Native, Adapted, Synthesized, Emulated, Unsupported ;
- **fidelity** : Exact, Normalized, Partial, Lossy ;
- **host authorization** : accordée, refusée ou inconnue ;
- **runtime availability** : version et fonctionnalité effectivement présentes.

Un provider natif BEAM pour supervision OTP ne rend pas la supervision disponible sur JVM sans provider adapté. BCE ne doit pas masquer les coûts, les frontières non sûres ou les différences de sémantique.

## 6. Round-trip et provenance

Pour chaque direction Heaven ↔ JVM/Java et Heaven ↔ BEAM/Erlang :
- classifier chaque mapping Exact, Normalized, Partial ou Lossy ;
- conserver les types, effets, quantités, symboles, layouts et provenance disponibles ;
- préciser les conditions de round-trip ;
- conserver les constructions source non représentables dans des annotations/provenance, plutôt que les supprimer ;
- émettre des diagnostics pour les informations perdues ;
- tester import-export-import et export-import-export sur un corpus versionné.

Un round-trip syntaxique n'est pas une preuve d'équivalence sémantique.

## 7. Vérification et performance

Chaque backend doit disposer de :
- tests unitaires du lowering et de l'émetteur ;
- vérification des artefacts par les outils natifs JVM/OTP ;
- corpus de parité avec l'interpréteur Heaven ;
- tests différentiels JVM/BEAM lorsque le sous-ensemble commun existe ;
- tests d'erreurs, d'exceptions, d'effets et de frontières hôtes ;
- fuzzing avec shrinking reproductible ;
- tests de round-trip et de provenance ;
- benchmarks démarrage, débit, latence, mémoire, allocations et coûts de conversion.

Ne pas comparer seulement le débit maximal : le temps de démarrage, le coût des messages, le GC JVM, la mémoire BEAM et les coûts d'interopérabilité doivent être visibles.

## 8. Jalons

| Jalon | Sortie | Critère de sortie |
|---|---|---|
| T0 | inventaire MIR commun | types, layouts, effets, CFG, phi, appels et ownership recensés |
| JVM-0 | audit bytecode/interop | matrice opcode/type/effet et rejets explicites |
| JVM-1 | IR locale + classes minimales | subset pur/scalar vérifié par JVM, tests différentiels |
| JVM-2 | ABI Java | appels/imports/exports typés et erreurs testées |
| JVM-3 | mémoire/ressources/concurrence | scopes et ownership documentés, benchmarks |
| BEAM-0 | audit OTP/BEAM | versions cibles, formes BEAM et modèle acteur recensés |
| BEAM-1 | IR locale + modules minimaux | subset pur/scalar chargé sur ERTS et testé différentiellement |
| BEAM-2 | interop OTP | fonctions, types de données, exceptions et messages |
| BEAM-3 | acteurs/supervision/distribution | protocoles, ownership et tests multi-nœuds |
| BCE-1 | providers vérifiés | capacités JVM/BEAM publiées avec delivery/fidelity et preuves |

T0 est partagé avec la migration Typed MIR. JVM-1 et BEAM-1 sont bloqués tant que les types logiques et leurs représentations ne sont pas conservés de bout en bout. L'ordre d'implémentation peut ensuite être parallèle, sans dupliquer la sémantique du langage.

## 9. État de réalisation

À la date de ce document, il s'agit d'une spécification et d'une trajectoire. Aucun backend JVM ou BEAM depuis Typed MIR, aucune émission de bytecode, aucune validation ERTS et aucune parité différentielle ne sont revendiquées. Les capacités déjà disponibles dans les runtimes externes ne constituent pas une intégration Heaven.

## 10. Documents liés

- `_mir_typed_values.md` : migration vers MIR SSA typée.
- `_javascript_backend_plan.md` : backend JavaScript et profils d'exécution.
- `_backend_interoperability.md` : sélection de backend, fidélité et round-trip.
- `_actor_interop_otp_pony.md` : interopérabilité acteurs/OTP/Pony.
- `_wasi_component_model.md` : contrats WASI et Component Model.
- `_workstreams.md` : suivi des rails de développement.


### 4.5 Frontière de stabilité du format BEAM

Le backend `beam` ne doit pas traiter le format binaire interne des fichiers BEAM comme une ABI publique stable entre versions OTP. La première voie de livraison recommandée est une génération de formes Erlang/abstract forms ou de source Erlang contrôlée, suivie du compilateur OTP explicitement versionné. Cette voie permet de déléguer à OTP la production d'un module BEAM cohérent avec l'ERTS cible.

Une émission directe de bytecode/assembly BEAM ne pourra être introduite qu'avec :
- une matrice précise des versions OTP/ERTS prises en charge ;
- une validation par les outils de la version cible ;
- des tests de chargement et d'exécution ;
- un contrôle des opcodes et du format d'artefact ;
- un contrat de compatibilité inter-version ;
- une justification mesurée montrant l'avantage par rapport à la compilation via OTP.

Le statut BCE doit distinguer une émission native directe d'une émission adaptée via le compilateur OTP. Les deux peuvent produire un artefact BEAM, mais leur chaîne de confiance, leurs dépendances et leur fidélité ne sont pas identiques.


## 10. État de réalisation vérifié (2027-01-01)

Audit du dépôt : aucun émetteur JVM (class files) ni BEAM (modules exécutables)
n'est présent dans `src/backend`. Les travaux de ce document sont donc des
spécifications et recherches, pas des backends en cours d'exécution.

Les premières étapes doivent être des jalons vérifiables indépendamment :

- JVM-0 : définir sous-ensemble MIR supporté, types/layouts, exceptions, effets,
  ABI et version de classfile ; émettre un programme minimal et le passer au
  vérificateur de la JVM.
- JVM-1 : fonctions, branches, appels directs, valeurs numériques et strings ;
  comparer les résultats à l'interpréteur et QBE.
- JVM-2 : closures, allocations, capacités et FFI explicite ; documenter les
  écarts de GC/QTT.
- BEAM-0 : définir valeurs, termes, closures, erreurs et ABI de processus ;
  produire un module minimal chargeable par une version OTP épinglée.
- BEAM-1 : appels, branches, fonctions et messages ; vérifier les résultats
  et le comportement sous charge.
- BEAM-2 : processus, mailbox, liens/monitors et supervision, avec mapping
  explicite vers River ; ne pas assimiler réception FIFO à réception sélective.
- Chaque jalon exige des tests différentiels, tests de ressources/limites,
  provenance MIR→artefact et mesures de compilation/démarrage/exécution.

Les profils JVM et BEAM ne doivent être activés dans la campagne comparative
qu'après validation fonctionnelle, sécurité, toolchain épinglée et harness
reproductible. La présence d'un runtime externe sur le runner ne suffit pas.
