# Backend Capability Equalization (BCE)

**Date** : 2026-12-27  
**Statut au 2026-12-27** : contrat d'architecture et première tranche de planner pur à provider unique ajoutée dans `src/backend/capability_equalization.zig`, avec tests unitaires enregistrés dans `build.zig`. Le registre versionné, le matching sémantique complet, la composition multi-provider et l'exécution des providers ne sont pas implémentés.

## 1. Objectif

Heaven ne doit pas seulement constater les différences entre backends : il doit pouvoir **acquérir une capacité utile dans un écosystème et la rendre disponible aux autres backends**. Cette égalisation ne signifie ni uniformisation forcée, ni promesse que toutes les plateformes peuvent fournir toutes les garanties.

Exemples de sources :

- Erlang/OTP : supervision, liens, monitors, processus légers, distribution et comportements ;
- Pony : isolation des acteurs et discipline de capacités ;
- WASI Component Model : interfaces WIT, ressources, composition, futures et streams ;
- JavaScript : Web APIs, event loop, streams et intégration navigateur ;
- JVM : bibliothèques, JIT, profiling et services de runtime ;
- Rust : modèles d'ownership/borrowing et écosystème natif ;
- LLVM/QBE/Cranelift : stratégies d'optimisation et génération de code ;
- systèmes GPU : calcul parallèle et mémoire spécialisée ;
- Cubical Agda/Lean/Idris : techniques de représentation et de vérification des constructions formelles.

Ces systèmes sont des **fournisseurs potentiels**, pas des autorités sémantiques. Une capacité étrangère n'est adoptée qu'après spécification de son contrat, de ses préconditions, de ses coûts et de ses limites.

## 2. Principe fondamental : contrat Heaven, provider interchangeable

La sémantique Heaven constitue le contrat de référence. Un provider expose une implémentation d'une capacité donnée ; il ne définit pas la signification de cette capacité.

Le pipeline conceptuel est :

`Heaven source → Typed Core / QTT → Capability Requirements → BCE Planner
→ Provider selection / synthesis → Target lowering → Artifact + provenance`

Le chemin inverse est également requis :

`Foreign artifact / interface → importer → typed foreign representation
→ capability analysis → Heaven representation`

L'import doit préserver autant que possible types, identité, provenance et éléments inconnus. Une fonctionnalité étrangère non représentable reste un nœud opaque typé ; elle n'est pas supprimée ni réinterprétée silencieusement.

## 3. Quatre responsabilités BCE

1. **Discovery** : inventorier les capacités natives disponibles sur une cible, ses versions, ABI, runtime, bibliothèques et limites.
2. **Contract matching** : comparer le contrat demandé au contrat fourni. Une correspondance nominale ou une signature identique ne suffit jamais.
3. **Acquisition / synthesis** : sélectionner un provider, composer plusieurs providers, ou synthétiser une capacité portable à partir de primitives disponibles.
4. **Projection / verification** : produire l'adaptateur ou l'abaissement, puis vérifier les invariants et enregistrer la provenance, la fidélité et les coûts.

BCE est une couche du compilateur et de son modèle de capacités, pas une collection ad hoc de wrappers par backend.

## 4. Backend et profil d'hôte

Le backend et le profil sont des dimensions distinctes. Le backend identifie la famille de code ; le profil décrit l'ABI, les imports, les APIs et les permissions disponibles. La sélection BCE exige une égalité exacte du profil demandé. Un provider navigateur ne satisfait pas une cible JavaScript standalone ; un provider WASI ne satisfait pas une cible WASM freestanding.

Voir [`_bce_host_profiles_v1.md`](./_bce_host_profiles_v1.md) et [`_target_ir_host_profiles.md`](./_target_ir_host_profiles.md). La première implémentation introduit `Backend.wasm` et `TargetProfile`. Le profil générique ne reçoit pas implicitement de capacités spécifiques à un hôte.

## 5. Niveaux de fourniture

Chaque capacité et chaque cible reçoit exactement un statut effectif pour une configuration de build :

| Statut | Signification |
|---|---|
| `Native` | La cible fournit directement le contrat demandé ; Heaven lie le mécanisme natif. |
| `Adapted` | Un provider natif est enveloppé par une traduction qui préserve le contrat déclaré. |
| `Synthesized` | La capacité est construite en composant plusieurs primitives/providers disponibles. |
| `Emulated` | Une simulation existe, avec des garanties ou performances potentiellement réduites et explicitement bornées. |
| `Unsupported` | Le contrat ne peut pas être satisfait ; la compilation échoue si la capacité est requise. |

Ces statuts décrivent le mode de fourniture, pas la fidélité. Chaque résultat porte aussi un niveau de fidélité indépendant :

- `Exact` : mêmes observations et garanties sur le domaine spécifié ;
- `Normalized` : représentation normalisée, contrat préservé ;
- `Partial` : sous-ensemble déclaré ;
- `Lossy` : information ou garantie perdue.

Ainsi, `Native + Partial` est possible : une API native peut ne fournir qu'une partie du contrat Heaven. `Emulated + Exact` peut aussi exister sur un domaine borné, si l'équivalence est démontrée pour ce domaine.

## 6. Contrat d'une capacité

Un descripteur neutre doit inclure au minimum :

- identifiant stable, version sémantique et dépendances ;
- types d'entrée/sortie, contraintes, invariants et éventuelles égalités dépendantes ;
- effets, suspension/reprise, annulation, ordre d'observation et garanties de progression ;
- ownership QTT, aliasing, transfert, durée de vie et libération ;
- erreurs, exceptions, protocoles et comportements en cas de panne ;
- sécurité, autorités/capabilities requises et frontière de confiance ;
- déterminisme, fairness, ressources, latence, allocations et backpressure ;
- préconditions, postconditions, domaine couvert et cas non pris en charge ;
- tests de conformité, preuves disponibles et empreintes des artefacts.

Le contrat sépare les garanties obligatoires des propriétés souhaitables. Un provider ne peut pas remplacer une garantie obligatoire par une optimisation ou une convention de plateforme.

## 7. Acquisition et égalisation entre backends

La capacité est décrite une seule fois dans le Core, puis projetée sur chaque cible. BCE peut importer une capacité d'un backend A et l'exposer à un backend B via trois voies :

1. **Réutilisation directe** : B possède déjà un mécanisme équivalent, éventuellement sous une autre API.
2. **Adaptation** : B possède les primitives nécessaires ; un adaptateur traduit les conventions et préserve le contrat.
3. **Synthèse** : B ne possède pas la capacité composée, mais dispose de primitives suffisantes pour la construire.

L'émulation n'est admise qu'en dernier recours et ne doit jamais être présentée comme une équivalence native.

Exemple : un comportement de supervision OTP peut être exposé sur une cible JavaScript ou WASI par un superviseur Heaven/River portable, si les primitives disponibles permettent de satisfaire les garanties spécifiées. Les semantics de liens, monitors, stratégie de redémarrage, isolation, ordonnancement et arrêt doivent être comparées séparément. Un simple tableau de callbacks ne devient pas « OTP compatible ».

Autre exemple : un stream WASI peut être adapté à AsyncIterator côté JavaScript seulement si fin, erreur, annulation, propriété des buffers et backpressure sont préservées ou si les écarts sont explicitement déclarés.

## 8. Non-régression des capacités natives

L'égalisation est additive :

- ne jamais retirer une capacité native d'un backend ;
- ne jamais forcer un détour par River, WASI ou un runtime intermédiaire si un mécanisme natif satisfait déjà le contrat ;
- ne pas introduire de copie, allocation, thread, event loop ou hop réseau sans justification sémantique ;
- conserver la possibilité d'appeler l'API native directement via une liaison déclarée ;
- mesurer séparément le coût natif, ABI, adaptation, synthèse et émulation.

Le planner privilégie le chemin le moins coûteux **parmi les chemins qui satisfont le contrat**. Cette priorité au coût n'est appliquée qu'après les contraintes de sémantique, fidélité et sécurité. La performance ne peut pas justifier un affaiblissement silencieux de la sémantique ou de la sécurité.

## 9. Composition et résolution

Une capacité peut être fournie par plusieurs providers. Le planner construit un graphe de dépendances, vérifie les contraintes de version et de compatibilité, puis recherche une composition valide.

La résolution doit être :

- déterministe pour un même manifeste de cible et un même lockfile ;
- explicable : chaque décision inclut provider, version, raisons et alternatives rejetées ;
- reproductible : les versions et empreintes des providers sont verrouillées ;
- bornée : limites de profondeur, taille de graphe, temps et mémoire ;
- sûre : aucun provider ne peut accroître les autorités accordées au programme.

En cas d'ambiguïté sémantique, de conflit de versions ou d'absence de preuve exigée, le planner échoue fermé. L'utilisateur peut choisir explicitement un provider, sans pouvoir masquer une incompatibilité obligatoire.

## 10. Sécurité, confiance et provenance

Les providers sont des dépendances exécutables ou génératrices de code, donc des éléments de la supply chain.

- Un provider déclare son origine, sa version, ses empreintes, ses dépendances et son niveau de confiance.
- L'import d'une capacité ne confère aucune autorité. Les grants proviennent de l'hôte ; le provider ne peut que consommer les droits explicitement accordés.
- Les adaptateurs doivent préserver la portée des handles, l'ownership et la révocation.
- Le code généré et les métadonnées conservent la provenance jusqu'au diagnostic et à l'observabilité.
- Les connaissances apprises par le World Model peuvent proposer des providers ou des mappings, mais ne peuvent pas les activer dans la chaîne de confiance sans validation explicite.
- Les preuves, tests différentiels, tests de conformité et simples déclarations du fournisseur restent des niveaux de preuve distincts.

La BCE ne doit pas étendre le Trusted Computing Base par défaut. Les providers génératifs non vérifiés restent hors TCB ; leur sortie est validée par les contrôles indépendants de Heaven.

## 11. Manifeste et observabilité

Chaque artefact doit pouvoir exposer un rapport machine-readable comprenant :

- cible, ABI, runtime, toolchain et versions verrouillées ;
- capacités demandées, fournies, absentes et non utilisées ;
- provider choisi et graphe de dépendances ;
- statut `Native/Adapted/Synthesized/Emulated/Unsupported` ;
- fidélité `Exact/Normalized/Partial/Lossy` et détails des écarts ;
- grants/capabilities nécessaires, sans secrets ;
- coûts estimés et mesurés : compilation, code généré, allocations, copies, latence, CPU, mémoire, énergie lorsque mesurable ;
- tests, certificats, hypothèses et provenance.

Hab visualise ce rapport : matrice capacité × backend, graphe des providers, raisons de sélection, écarts, coûts et dépendances. Les données mesurées sont distinguées des estimations.

## 12. Tests et critères d'acceptation

Pour chaque capacité :

1. tests du contrat neutre indépendants du provider ;
2. tests de conformité de chaque provider ;
3. tests différentiels provider contre référence Heaven ;
4. tests négatifs sur les garanties absentes et les autorités non accordées ;
5. tests de round-trip pour les interfaces importées/exportées ;
6. tests de déterminisme du planner et du lockfile ;
7. benchmarks reproductibles séparant chaque couche de coût.

Critères globaux :

- une capacité source peut être exposée sur au moins deux backends cibles via des providers distincts ;
- une cible native conforme est préférée à une émulation Heaven ;
- une cible non conforme ne reçoit pas un faux statut d'équivalence ;
- l'ajout d'un provider ne dégrade aucun chemin natif existant ;
- chaque perte ou hypothèse est détectable dans les diagnostics et le manifeste ;
- un build verrouillé reproduit le même graphe de providers ;
- les échecs de sécurité et de sémantique ferment la compilation.

## 13. Séquencement d'implémentation

### BCE-0 — Contrats et inventaire
- stabiliser le schéma Capability Contract ;
- relier les contrats déjà présents (interop backend, WIT, handles River, OTP/Pony) ;
- établir la matrice réelle des capacités et des preuves disponibles.

### BCE-1 — Registre déclaratif
- format versionné des providers ;
- validation de schéma, identifiants, versions, dépendances et empreintes ;
- aucune exécution dynamique de provider à ce stade.

### BCE-2 — Planner déterministe
- matching de contrats et statuts de fourniture/fidélité ;
- sélection Target-Native First ;
- diagnostics expliquant les incompatibilités et les alternatives.

### BCE-3 — Adaptation et synthèse
- générer des adaptateurs limités depuis les contrats ;
- composer des primitives River/Heaven ;
- vérifier ownership, effets, erreurs, annulation et budgets.

### BCE-4 — Conformance et certification
- harness différentiel multi-backend ;
- certificats locaux de transformations lorsque démontrables ;
- intégration CI et verrouillage des providers.

### BCE-5 — Hab et écosystème
- visualisation de la matrice et des graphes ;
- catalogue de providers vérifiés ;
- contribution communautaire avec revue, provenance et politique de confiance.

L'ordre est volontaire : ne pas commencer par un catalogue massif de plugins ou un générateur de wrappers avant d'avoir des contrats et un planner corrects.

## 14. Points d'ancrage dans le dépôt

Les mécanismes existants sont réutilisables comme précédents d'architecture, mais ne doivent pas être confondus avec le futur registre BCE :

| Composant existant | Apport réutilisable | Ce qu'il ne fournit pas |
|---|---|---|
| `src/core/capabilities.zig` | Descripteurs statiques versionnés d'opérations Heaven, lookup par ID et tests d'unicité | Découverte de providers de backends, matching sémantique ou planification |
| `src/knowledge/orchestrator.zig` | Registre borné d'adaptateurs, filtrage par capacités, limites d'exécution et plafond de confiance | Projection de capacités de compilation ni preuve d'équivalence entre runtimes |
| `src/platform/abi/capability.zig` | Modèle de droits typés et dérivation restrictive | Description des fonctionnalités offertes par une cible |
| `docs/spec/talent-registry.json` | Échelle de maturité et discipline de déclaration des écarts | Catalogue d'implémentations backend utilisables à la compilation |

La première tranche BCE ne doit donc pas détourner `knowledge.orchestrator.Registry` ni assimiler une capability d'autorisation à une capacité fonctionnelle. Elle peut reprendre leurs invariants utiles : identifiants stables, bornes explicites, métadonnées possédées, confiance plafonnée, absence d'auto-certification et tests négatifs.

### Première tranche technique proposée

1. Définir un type `BackendId`, un `CapabilityId` stable et un `ProviderDescriptor` déclaratif, sans exécution de code externe.
2. Séparer `provides` (contrats satisfaits) de `requires` (primitives nécessaires au provider).
3. Représenter les contraintes de cible : architecture, OS, ABI, runtime, versions, features et grants hôte.
4. Ajouter un planner pur et déterministe qui produit un plan explicable ; il ne charge ni n'exécute encore de provider.
5. Tester en priorité les décisions `Native` vs `Adapted`, le refus des faux équivalents, les conflits de versions, les cycles de dépendances et la reproductibilité.
6. N'activer l'exécution/génération qu'après verrouillage du manifeste et validation des contrats.

Ce découpage évite de mélanger trois notions différentes : capability Heaven demandée par un programme, droit d'autorisation accordé par l'hôte, et capacité technique qu'un backend/provider sait réaliser.

## 15. Première tranche de planner

Le module `src/backend/capability_equalization.zig` fournit désormais un planner pur à provider unique :

- descripteurs déclaratifs avec backend source et backend cible ;
- contraintes de capacité, fidélité maximale et primitives requises ;
- priorité de sélection `Native → Adapted → Synthesized → Emulated` ;
- fidélité la plus forte au sein d'une même classe de fourniture, puis coût déclaré et identifiant stable comme critères de départage ;
- validation d'identifiants de provider non vides et uniques ;
- tests unitaires enregistrés dans `build.zig`.

Cette tranche ne réalise ni découverte automatique, ni validation sémantique d'un provider, ni composition multi-provider, ni chargement de code. Elle ne modifie pas encore la sélection des backends du compilateur : c'est un moteur isolé à raccorder après revue et CI.

## 16. État réel

Au 2026-12-27, le dépôt définit déjà Target-Native First, les stratégies `Reuse/Adapt/Lower/Implement`, les niveaux de fidélité d'interopérabilité, des capabilities River et des contrats spécialisés WASI et OTP/Pony. Il ne possède pas encore de moteur BCE général, de registre versionné de providers ni de planner multi-provider.

Cette spécification ajoute le principe d'acquisition inter-backends et le sépare explicitement de l'interopérabilité bidirectionnelle. La tranche de code actuelle ne choisit qu'un provider déjà déclaré : elle vérifie backend cible, capacité, fidélité maximale et primitives requises, puis classe par mode de fourniture, fidélité (à mode égal), coût déclaré et identifiant stable. Elle ne charge aucun code provider et n'établit aucune équivalence sémantique. Les tests ajoutés au build doivent être exécutés en CI avant de considérer cette tranche validée.


## 17. Planification atomique de plusieurs exigences

La tranche BCE V1 ajoute `planAll(allocator, providers, requests)`. Elle valide d'abord l'ensemble des demandes, rejette les doublons, puis sélectionne un provider par demande avec le classement déterministe existant. Aucun plan partiel n'est rendu si une capacité manque.

Le plan emprunte les descripteurs du registre et possède uniquement son tableau d'entrées. Le registre doit rester vivant pendant l'utilisation du plan. La sélection est ordonnée et déterministe ; elle n'est pas une composition multi-provider.

Voir [`_bce_batch_planning_v1.md`](./_bce_batch_planning_v1.md). La planification est hors du chemin d'exécution. Les contrats d'hôte et le matching exact des profils sont définis dans [`_bce_host_profiles_v1.md`](./_bce_host_profiles_v1.md).
