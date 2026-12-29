# Traduction de code externe vers Heaven sous décision FAST/GREEN

**Statut :** spécification et plan de travail. Aucun traducteur externe général ni sélecteur automatique n'est déclaré implémenté par ce document.

## 1. Principe normatif

Heaven ne doit pas laisser systématiquement un appel externe derrière une FFI. Lorsqu'un fragment source étranger peut être traduit fidèlement vers Core Heaven et que les mesures montrent un gain significatif de performance et/ou de mémoire, le compilateur doit pouvoir proposer puis sélectionner cette traduction.

La FFI reste un chemin de premier ordre : elle est conservée lorsque le code n'est pas traduisible, que la preuve sémantique est insuffisante, que les coûts de traduction ne sont pas amortis, ou que le gain mesuré ne satisfait pas le profil demandé.

La décision est **locale au module, à la fonction ou au site d'appel**. Une même dépendance peut combiner fonctions traduites, fonctions adaptées et fonctions FFI.

## 2. Stratégies de compilation

| Stratégie | Action | Condition minimale |
|---|---|---|
| `Reuse` / `FFI` | Appeler le code externe via son ABI | ABI, ownership, effets et erreurs déclarés |
| `Adapt` | Générer un adaptateur Heaven mince | Contrat d'adaptation et coûts mesurés |
| `Translate` | Importer, typer et traduire vers Core/MIR Heaven | Sémantique source connue, validation et ROI mesuré |
| `Reject` | Refuser le chemin demandé | Contrat impossible à préserver ou risque non maîtrisé |

Le sélecteur ne doit jamais transformer une incertitude en équivalence. Si la preuve sémantique ou les mesures manquent, il choisit FFI ou Reject selon le contrat, et explique ce choix.

## 3. Analyse de source et pipeline

La chaîne cible est :

```text
source externe
  -> frontend/version de langage
  -> AST source + symboles + provenance
  -> représentation typée et effets
  -> normalisation vers Core Heaven
  -> validation sémantique / différentielle
  -> MIR Heaven
  -> QBE / WASM / autres backends
```

Le frontend doit préserver les informations nécessaires aux diagnostics et à la traduction inverse : positions, noms, commentaires utiles, types, aliasing, effets et frontières ABI. Les constructions non représentables sont explicitement rejetées ou isolées derrière une FFI typée. Aucune conversion implicite vers une sémantique Heaven « proche » n'est autorisée.

### Premier périmètre candidat

C pur et déterministe peut servir de premier vertical slice, mais le langage et le sous-ensemble doivent être confirmés après inventaire du frontend et des workloads. Le candidat doit exclure initialement UB, asm, longjmp, callbacks non modélisés, aliasing non prouvé, concurrence/atomics non modélisés, exceptions étrangères et I/O opaque. Le parseur doit être conforme à une version et à des options de compilation explicitement épinglées.

## 4. Contrat sémantique et mémoire

Chaque unité importée décrit au minimum :
- types, layout, ABI, convention d'appel et versions ;
- préconditions, postconditions, erreurs, panic/errno et effets observables ;
- mutation, aliasing, ownership, durée de vie, pinning et partage ;
- allocation/libération, callbacks, threads, atomics et ordre mémoire ;
- overflow, division, conversions, NaN, arrondis et autres règles FP ;
- dépendances, macros/options de compilation et provenance du binaire source.

La traduction doit préserver les observations définies par le contrat. Les cas de comportement indéfini en source ne deviennent pas arbitrairement des garanties Heaven. Ils doivent être rejetés, confinés à la FFI, ou traités sous une politique explicitement documentée qui ne prétend pas préserver des comportements non définis.

Les frontières FFI restantes utilisent des handles ou des contrats de durée de vie explicites quand un pointeur brut ne suffit pas. Les copies et conversions sont comptabilisées.

## 5. Modèle FAST/GREEN et seuil d'amortissement

Pour une unité candidate, comparer au moins trois chemins lorsque disponibles : appel FFI direct, adaptateur et traduction Heaven. La comparaison doit utiliser le même contrat observable, le même workload et les versions épinglées.

Mesures minimales :
- compilation/import/traduction, coût de lien et taille binaire ;
- latence, throughput, médiane, p95 et dispersion ;
- CPU, allocations, copies, boxing/unboxing, synchronisations et transitions FFI ;
- pic RSS, mémoire retenue, durée de vie et fragmentation lorsque mesurable ;
- énergie uniquement si la source de mesure est fiable et disponible.

Le coût initial de traduction est amorti sur le nombre réel ou estimé d'appels. Le rapport calcule un seuil d'amortissement et indique les hypothèses. Les objectifs FAST et GREEN sont indépendants : une réduction mémoire peut justifier une traduction malgré une latence égale, et une accélération peut justifier une consommation mémoire plus élevée uniquement si le profil l'autorise. Toutes les régressions sont visibles.

Aucun seuil universel arbitraire ne doit être codé en dur. Les seuils sont configurables par profil et calibrés sur une baseline cible. En l'absence de données suffisantes, le sélecteur reste conservateur et conserve FFI.

## 6. Preuves, tests et sécurité

- Tests différentiels entre exécution source et Heaven sur des entrées identiques, avec modèle d'observation explicite.
- Tests de propriétés, fuzzing déterministe, corpus adversarial et minimisation automatique des contre-exemples.
- Vérification des pré/postconditions et des invariants mémoire ; tests négatifs pour chaque construction rejetée.
- Reproductibilité du frontend : versions, options, macros, includes, dépendances et hash source enregistrés.
- Analyse sans exécuter de code source non fiable ; toute exécution oracle se fait dans un environnement isolé avec budgets CPU, mémoire, fichiers et temps.
- Génération d'une provenance vérifiable et de diagnostics pointant vers le code source et le code Heaven.
- Mode `explain` / `dry-run`, décision traçable, rollback et fallback FFI.
- La traduction n'élargit jamais les capacités ou permissions de la fonction importée.

La couverture différentielle est une preuve empirique, non une preuve formelle. Le rapport doit séparer les obligations démontrées, testées, supposées et inconnues.

## 7. Manifeste de décision

Chaque décision est versionnée et auditable. Schéma conceptuel :

```yaml
translation:
  source:
    language: c
    standard: pinned-standard
    compiler_options_hash: sha256:...
    source_hash: sha256:...
  unit: package.module.function
  strategy: FFI # FFI | Adapt | Translate | Reject
  semantic_contract: contract-id@version
  evidence:
    differential_suite: pending
    memory_safety: pending
    benchmark: pending
  costs:
    compile_cost_ns: unknown
    ffi_transition_cost_ns: unknown
    translated_cost_ns: unknown
    break_even_calls: unknown
  decision:
    profile: fast-green-default
    reason: insufficient-evidence
    confidence: low
```

Ceci est un exemple de schéma, pas un format CLI ou une implémentation existante. Les valeurs inconnues doivent rester explicites ; ne jamais les remplacer par zéro.

## 8. Plan de livraison

1. **Inventaire** : frontends disponibles, AST/Core/MIR, ABI, exemples de code externe, benchmarks et limites.
2. **Contrat** : manifeste de provenance, stratégie, obligations sémantiques et modèle de coûts.
3. **Oracle** : benchmark FFI/adapt/translate avec compilation amortie, copies, allocations, RSS et tests différentiels.
4. **Vertical slice** : choisir un langage après inventaire ; parser et traduire un sous-ensemble pur vers Core/MIR et au moins un backend.
5. **Garde-fous** : diagnostics de rejet, fuzzing, budgets, sandbox, rollback et fallback FFI.
6. **Sélecteur** : automatique seulement après résultats reproductibles ; `explain` et override restent disponibles.
7. **Extension** : choisir chaque nouveau langage selon le gain démontré et le coût de maintenance.

## 9. Critères d'acceptation

- Un module peut être conservé en FFI, adapté ou traduit sans modifier son contrat observable.
- Le sélecteur explique le choix et l'incertitude, y compris le seuil d'amortissement.
- La traduction est automatiquement retenue seulement si correction/sûreté sont validées et si au moins un objectif FAST ou GREEN franchit le seuil configuré sans violer les autres contraintes du profil.
- Les régressions sur les axes non gagnants sont exposées et acceptées explicitement par le profil.
- Les cas inconnus ou non représentables restent FFI ou sont rejetés.
- Le fallback FFI, la provenance, le rollback et les diagnostics sont testés.
- Les résultats sont reproductibles et les statuts documentaires reflètent exactement la couverture réelle.

## 10. Relations

- Optimisation récursive et contrat des passes : issue [#407](https://github.com/aziz-abouchi/heaven/issues/407), notamment #408 et #411.
- Interop ABI/WIT scalaire existante : [`_interop_codegen.md`](./_interop_codegen.md).
- Stratégie target-native-first : [`_target_native_compilation.md`](./_target_native_compilation.md).
- Interop produit : jalon 0.4.0 de [`PRODUCT_ROADMAP.md`](../PRODUCT_ROADMAP.md).
- Implémentation de cette spécification : issue [#453](https://github.com/aziz-abouchi/heaven/issues/453).
- Audit du prototype MLCPD existant (fail-closed, invariants d'arbre et provenance) : issue [#455](https://github.com/aziz-abouchi/heaven/issues/455).
