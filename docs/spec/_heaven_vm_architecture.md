# Heaven VM et format HBC

**Date :** 2026-12-28  
**Statut :** décision d'architecture proposée et contrat de convergence. Aucun moteur HVM complet ni format binaire HBC stable n'est revendiqué ici.

## 1. Décision

Heaven doit posséder une machine virtuelle de référence, mais **pas un second compilateur intermédiaire ni un second modèle sémantique**.

- **MIR typé** : représentation sémantique canonique après élaboration et validation.
- **HBC (Heaven Bytecode Container)** : encodage portable, versionné et vérifiable du sous-ensemble exécutable du MIR typé.
- **HVM (Heaven Virtual Machine)** : moteur qui valide puis exécute HBC.
- **Backends natifs** : moteurs alternatifs qui consomment le même MIR typé et doivent préserver le même contrat observable.

La VM est donc un moteur d'exécution de Heaven, pas une nouvelle cible qui redéfinit le langage. L'interpréteur de référence, le moteur baseline, le JIT et l'AOT doivent partager la même sémantique et le même validateur.

## 2. Distinction avec le MIR interprété existant

Le dépôt possède déjà un interpréteur MIR, exposé par `mir_interp` dans `src/core/mir.zig`. Il reste un composant distinct de HVM.

| Composant | Entrée | Rôle | Limites actuelles |
|---|---|---|---|
| MIR interprété | `MirFunction` en mémoire | Exécuter le MIR directement, tester les fonctions et servir d'oracle différentiel face aux backends | Profil historique à registres `i64`, mémoire native et pointeurs réels ; ce n'est pas un format portable ni une sandbox |
| HVM | Module HBC validé | Exécuter des modules portables avec validation, capacités et budgets explicites | À construire ; aucun moteur complet revendiqué |
| Interpréteur HBC R0 | HBC | Définir l'exécution de référence de la VM et son oracle sémantique | N'existe pas encore |

Le MIR interprété ne doit donc pas être renommé HVM ni être remplacé par elle. Il conserve son utilité de moteur de test et de diagnostic. HVM peut réutiliser ses algorithmes éprouvés lorsque leurs contrats sont compatibles, mais ne doit pas hériter automatiquement de ses choix historiques (notamment les registres `i64` et les adresses natives).

Les tests différentiels doivent distinguer deux comparaisons :
- MIR interprété ↔ backends actuels, sur le sous-ensemble MIR historique commun ;
- MIR typé ↔ HBC/R0 ↔ backends migrés, sur le profil typé explicite.

Une divergence doit être qualifiée par profil sémantique, et non masquée par une conversion implicite.

## 2. Pourquoi une VM est pertinente

Une VM native Heaven apporte une frontière stable entre compilation et exécution :

1. distribuer un module indépendant de l'architecture ;
2. valider types, contrôle de flot, effets, capacités et budgets avant exécution ;
3. exécuter un module sans dépendre de QBE, LLVM, JVM ou BEAM ;
4. disposer d'une sémantique de référence pour tester les backends différentiels ;
5. reprendre les processus et les acteurs à partir d'états d'exécution explicites ;
6. fournir une base commune à la CLI, Hab, les nœuds distribués et les environnements embarqués.

Elle ne doit toutefois pas retarder la résolution du prérequis principal relevé dans l'audit runtime : une suspension/reprise locale réellement cohérente, qui ne rejoue pas les effets déjà exécutés.

## 3. Forme de la machine abstraite

### 3.1 ISA à registres SSA

La première ISA HBC doit être **à registres virtuels et blocs SSA**, et non une pile d'opérandes comme modèle fondamental.

Motifs :

- correspondance directe avec le MIR existant ;
- absence de séquences artificielles push/pop ;
- valeurs et définitions explicites ;
- validation de dominance et des entrées phi ;
- remappage et optimisation plus faciles à auditer ;
- possibilité d'encoder les indices de registres en ULEB128 ou en formes compactes après mesure.

Les blocs possèdent des terminators explicites : jump, branch, return, tail-call et suspend. Les phi peuvent être abaissés en transferts de blocs lors de l'émission HBC si cela simplifie l'interpréteur, à condition de préserver exactement la sémantique SSA.

La décision registre/encodage doit être comparée à une variante stackifiée sur le corpus GREEN & FAST. Aucun gain de performance n'est présumé avant benchmark.

### 3.2 Valeurs et types

Chaque registre défini dans HBC possède des métadonnées validées :

- identité du type logique ;
- quantité QTT ;
- représentation machine sélectionnée ;
- layout uniquement lorsque requis par l'ABI ou une opération mémoire ;
- provenance et source map facultatives.

Aucune valeur inconnue n'est interprétée implicitement comme i64, pointeur ou référence. Les variables de types non résolues sont interdites dans un module exécutable. Les types dépendants restent dans les métadonnées de preuve/élaboration lorsqu'ils ne sont pas nécessaires au runtime ; leur effacement doit être explicite et justifié.

Les quantités QTT sont un contrat statique. Elles ne remplacent pas les contrôles dynamiques nécessaires pour les ressources dont la cardinalité dépend de l'exécution.

## 4. Conteneur HBC

Le format binaire ne doit pas être figé avant stabilisation du MIR typé. La structure logique cible est :

| Section | Rôle |
|---|---|
| Header | magie, version majeure/mineure, endian neutre, flags obligatoires |
| Manifest | identité du module, dépendances, profil sémantique |
| Features | instructions et extensions requises |
| Types | types logiques sérialisables et références de types |
| Signatures | paramètres, résultats, QTT, effets |
| Constants | constantes canoniques |
| Code | fonctions, blocs, instructions et terminators |
| Imports | fonctions externes et contrats ABI |
| Capabilities | capacités exigées, sans secrets ni handles hôte sérialisés |
| Relocations | références symboliques et liens différés |
| Proofs | certificats de transformations et références de vérification |
| Provenance | sources, spans, transformations et mapping debug |
| Integrity | hashes de sections et identifiant de contenu |

Les sections inconnues facultatives peuvent être ignorées. Une feature inconnue déclarée obligatoire entraîne un rejet. Les tailles, comptes, offsets et indices sont bornés avant toute allocation. Les offsets sont vérifiés sans addition débordante. Les doublons de sections uniques, références circulaires interdites, encodages non canoniques et longueurs incohérentes sont rejetés.

La signature d'un module ne remplace jamais sa validation structurelle, sémantique ou de capacités.

## 5. Validation et frontière de confiance

Le chargement suit un pipeline strict :

1. **Parse borné** : vérifier magie, versions, longueurs, offsets, limites et intégrité.
2. **Validation structurelle** : fonctions, blocs, indices, terminators, imports et relocations.
3. **Validation CFG/SSA** : cibles valides, dominance, définition unique, disponibilité des registres, phi complets.
4. **Validation typée** : types logiques, représentations, signatures, conversions et ABI.
5. **Validation QTT** : consommation linéaire, valeurs effacées et usages autorisés.
6. **Validation effets/capacités** : aucune opération hôte implicite, import non autorisé ou effet absent de la signature.
7. **Validation ressources** : bornes de pile, mémoire, taille de frame, fuel et quotas déclarés.
8. **Validation des certificats** : chaque certificat est vérifié indépendamment ; un certificat absent ou invalide ne doit pas être accepté comme preuve.

Un module rejeté ne doit pas produire d'effet externe. Le chargement et la validation sont transactionnels : aucune partie du module ne devient visible avant acceptation complète.

Le parseur ne doit pas allouer directement à partir de longueurs non vérifiées. Les erreurs sont typées, déterministes et sans panic sur une entrée hostile.

## 6. Exécution en paliers

| Palier | Moteur | Objectif |
|---|---|---|
| R0 | Interpréteur de référence | Sémantique lisible, déterministe, test oracle |
| R1 | Interpréteur baseline optimisé | Démarrage rapide, dispatch compact, fusion locale d'opcodes mesurée |
| R2 | JIT baseline | Compilation rapide des fonctions/blocs chauds |
| R3 | Optimiseur/JIT | Inlining, spécialisation, allocation de registres, déoptimisation |
| R4 | AOT/cache natif | Démarrage réduit et déploiement reproductible |

R0 est prioritaire. R1 doit être envisagé seulement après mesure. R2-R4 sont des accélérateurs facultatifs, jamais nécessaires à la correction.

Le JIT respecte W^X : pages de code non inscriptibles pendant l'exécution, transitions contrôlées, aucun mélange de pages de données et de code. Les optimisations spéculatives doivent posséder des gardes et un chemin de déoptimisation correct. Le cache AOT/JIT est indexé au minimum par hash du module, version HBC, ABI runtime, profil d'optimisation et features CPU ; un cache ne constitue jamais une autorité de confiance.

## 7. Sécurité d'exécution

### 7.1 Capacités, pas d'accès ambiant

La VM n'expose aucun accès implicite au système hôte. Fichiers, réseau, horloge, processus, mémoire partagée, GPU et FFI sont des imports explicitement accordés sous forme de capacités.

Une capability est un handle opaque vérifié par le runtime, non un pointeur hôte sérialisé. Les droits peuvent être restreints et délégués selon les règles de possession. Le module déclare ses besoins ; l'hôte décide de les accorder. Refus par défaut.

### 7.2 Mémoire

- aucune adresse brute d'un processus hôte dans un module portable ;
- vérification des plages et alignements avant accès ;
- handles ou offsets relatifs pour les objets portables ;
- séparation code/données ;
- régions et ownership QTT lorsque leur durée de vie est statiquement démontrable ;
- quotas runtime pour les allocations dynamiques ;
- pas de GC global obligatoire.

L'unsafe/FFI est isolé derrière une frontière explicite, annotée et non exportée par défaut.

### 7.3 Ressources et déterminisme

Chaque invocation peut recevoir un budget de fuel, mémoire, pile, appels externes, messages, temps et réseau. Les compteurs distinguent consommation mesurée, attribution et limite. Les budgets ne sont pas confondus avec les quantités QTT.

Un profil déterministe définit les opérations dont le résultat dépend de l'hôte (horloge, hasard, réseau, I/O) comme des effets/imports explicites. Le replay exige la journalisation de leurs résultats et identifiants de causalité.

## 8. Processus, continuations et acteurs

La VM doit exécuter les processus Heaven comme des unités d'exécution légères, mais la préemption n'est autorisée qu'aux safepoints définis par le contrat sémantique.

Un état suspendu doit contenir au minimum :

- identifiant de fonction et bloc ;
- offset d'instruction ou point de reprise stable ;
- valeurs vivantes, typées et ownership ;
- frames et environnements nécessaires ;
- état des handlers d'effets et prompts ;
- capacités détenues et leur génération ;
- budgets restants et compteurs de causalité.

Une continuation n'est réinsérable dans le scheduler qu'après restauration attestée par le propriétaire de continuation. Un token d'identité seul ne prouve pas qu'un état a été restauré.

La sérialisation des continuations est un format distinct, versionné et vérifié. Elle ne contient ni pointeurs natifs, ni secrets de capacités, ni état de verrou hôte. Les capacités non sérialisables doivent être réinjectées par politique de reprise, ou rendre la migration du processus impossible avec un diagnostic précis.

La VM partage un seul modèle d'acteurs et de supervision OTP. Les mailboxes restent bornées et appliquent une politique explicite de backpressure.

## 9. Preuves et sémantique

- L'interpréteur R0 définit l'oracle opérationnel de HBC.
- Chaque instruction possède une sémantique spécifiée et testée.
- Le validateur HBC est petit, indépendant des optimisations et sans effets.
- Chaque transformation optimisante doit préserver l'observation du programme, ou produire un certificat vérifié par un checker indépendant.
- Les certificats locaux ne prouvent pas à eux seuls l'équivalence de tout le programme.
- La validation différentielle (R0, R1, JIT, QBE, WASM) complète les preuves, sans les remplacer.
- Les statuts sont distincts : PROVED, TESTED, DIFFERENTIALLY_VALIDATED, OBSERVED, CONJECTURED.

L'objectif est une preuve de raffinement par palier : sémantique Core → MIR typé → HBC → R0 → R1/JIT/AOT. Les obligations non prouvées restent explicitement marquées.

## 10. Relation avec les autres backends

La VM Heaven devient une cible d'exécution de référence, pas une obligation pour tous les environnements.

- QBE et natif : chemin de performance local.
- WASM/WASI : sandbox et portabilité navigateur/edge.
- JVM/BEAM : interopérabilité et intégration dans leurs écosystèmes.
- JavaScript : navigateur et runtime JS, avec profil d'effets adapté.
- HVM : exécution native Heaven, contrôle fin des acteurs, continuations et budgets.

Les conversions sont bidirectionnelles lorsque la sémantique le permet. Les correspondances partielles et avec perte doivent être annotées, avec provenance et conditions de round-trip.

## 11. Séquencement et critères d'acceptation

### V0 — convergence, sans bytecode figé

- [ ] MIR typé et signatures complètes ;
- [ ] validation SSA systématique ;
- [ ] profils numériques et effets explicites ;
- [ ] contrat d'ownership/QTT pour chaque opcode ;
- [ ] frontière de capabilities documentée ;
- [ ] continuation locale réellement reprenable ;
- [ ] oracle différentiel reproductible.

### V1 — HBC interprété

- [ ] format binaire versionné et parseur borné ;
- [ ] validateur indépendant ;
- [ ] interpréteur de référence ;
- [ ] tests malformés/fuzzing et quotas ;
- [ ] équivalence MIR/HBC sur corpus déterministe.

### V2 — performances

- [ ] baseline interpreter mesuré ;
- [ ] JIT/AOT optionnel ;
- [ ] W^X et cache vérifié ;
- [ ] benchmark startup, débit, mémoire, énergie et latence ;
- [ ] aucune régression de sécurité ou de sémantique.

### V3 — distribution

- [ ] modules adressés par contenu ;
- [ ] provenance et attestations ;
- [ ] migration de processus compatible avec les capabilities ;
- [ ] replay déterministe des effets journalisés ;
- [ ] compatibilité de versions explicite.

**Gate de décision :** aucun format HBC stable ni JIT ne doit être annoncé avant que V0 soit satisfait. La VM progresse par incréments mesurables, sans concurrencer le MIR typé ni la résolution du runtime de suspension/reprise.
