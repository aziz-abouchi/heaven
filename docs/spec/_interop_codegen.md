# Première tranche exécutable d'interopérabilité WIT / ABI native

**Statut** : générateur implémenté pour un sous-ensemble ABI scalaire ; la génération d'un binaire Component Model et l'appel dynamique aux fonctions ne sont pas encore implémentés.

## Contrat source unique

Un manifeste JSON neutre décrit package, world, interface, direction et fonctions. Exemple : [`examples/interop/calculator.contract.json`](../../examples/interop/calculator.contract.json).

Chaque fonction a des paramètres nommés et typés. Le sous-ensemble initial accepte exactement :

| Heaven ABI type | WIT | C ABI |
|---|---|---|
| `bool` | `bool` | `uint32_t`, valeurs 0 ou 1 |
| `u8/u16/u32/u64` | mêmes types | `uint8_t/uint16_t/uint32_t/uint64_t` |
| `s8/s16/s32/s64` | mêmes types | `int8_t/int16_t/int32_t/int64_t` |
| `f32/f64` | mêmes types | `float/double` |
| résultat absent ou `null` | pas de résultat | `void` |

Les chaînes, listes, ressources, résultats sum-types, async/futures/streams, callbacks et ownership ne sont volontairement pas acceptés dans cette première tranche. Le générateur échoue avec `UnsupportedType` au lieu d'inventer une convention de durée de vie ou d'allocation.

## CLI

```sh
heaven interop validate examples/interop/calculator.contract.json
heaven interop emit-wit examples/interop/calculator.contract.json -o /tmp/calculator.wit
heaven interop import-wit /tmp/calculator.wit -o /tmp/calculator.imported.json
heaven interop emit-c examples/interop/calculator.contract.json -o /tmp/calculator.h
```

Le WIT attendu est archivé dans [`calculator.wit`](../../examples/interop/calculator.wit) et l'en-tête C dans [`calculator.h`](../../examples/interop/calculator.h). Les deux artefacts sont générés depuis le même manifeste ; les tests vérifient les signatures correspondantes et le rejet des types non pris en charge.

## Utilisation avec les outils Component Model

Le WIT produit est un contrat d'interface. Pour construire un composant réel, il faut encore :
1. générer les bindings guest correspondant au world ;
2. compiler le code guest et les bindings en module Core WASM ;
3. adapter/encoder ce module en composant avec une toolchain Component Model compatible ;
4. valider le world et exécuter le composant sur un runtime compatible avec la version de fonctionnalités WIT épinglée.

Le backend actuel `compile-wasm` émet du WAT/Core WASM historique ; il n'exporte pas encore les fonctions décrites par un manifeste arbitraire. Il serait incorrect de présenter `emit-wit` comme une commande de componentization.

## Fidélité et provenance

Les identifiants de package, world, interface, fonction et paramètres sont conservés dans le WIT. Les symboles C incluent le nom de package et d'interface (`hvn_heaven_calculator_api_add`) pour limiter les collisions. Le mangling des identifiants WIT est injectif : le marqueur `z` est doublé (`zz`) et le tiret est encodé `z2d`. Les composants ainsi encodés ne contiennent aucun underscore, qui reste le séparateur non ambigu entre package, interface et fonction. Les identifiants sans tiret ni `z` conservent leur forme lisible. Les noms de paramètres C sont préfixés par `hvn_arg_` afin d'éviter les mots-clés du langage ; ces noms ne changent pas la signature ABI. Le header porte un commentaire de provenance. La correspondance scalaire est exacte pour les types pris en charge, sous réserve de la convention C de la cible et de la règle booléenne 0/1.

Les constructions non représentables sont rejetées. Les mappings complexes nécessiteront des descriptions de ressources/ownership explicites, des tests de round-trip et une classification `Exact/Normalized/Partial/Lossy`.

## État WASI

WASI 0.3.3 est un backend Component Model optionnel, pas une couche d'exécution obligatoire de Heaven. Les versions de WIT, Canonical ABI, toolchain et runtime doivent être épinglées ensemble. Le support de threads coopératifs adopté en 0.3.3 doit être distingué de la préemption River et du parallélisme matériel.


## Validation par l'outillage Component Model amont

Le test CI `tests/wit_bindgen_c.sh` utilise la version épinglée de `wit-bindgen-cli` pour parser le WIT généré et produire les bindings C ainsi que l'objet de métadonnées Component Model du world. Le C généré est ensuite vérifié syntaxiquement par le compilateur C hôte.

Cette étape valide le WIT avec l'implémentation amont du générateur et produit les métadonnées Canonical ABI. Elle ne compile pas encore le corps Heaven en module Core WASM et ne fabrique donc pas un composant exécutable. Cette dernière étape reste un jalon distinct, avec toolchain WASI SDK et `wasm-tools` épinglées.


## Import WIT et round-trip

```sh
heaven interop import-wit examples/interop/calculator.wit -o /tmp/calculator.imported.json
```

L'importeur accepte volontairement un sous-ensemble borné : un package non versionné,
une interface, un world qui importe ou exporte cette interface, des fonctions et des
paramètres scalaires pris en charge par le générateur. Les commentaires `//` sont ignorés.
Les ressources, les versions de package, les types composés, les interfaces multiples,
les alias et les constructions async/future/stream sont rejetés explicitement.

Le round-trip WIT → contrat neutre → WIT préserve exactement ce sous-ensemble.
Il ne prétend pas reconstruire les commentaires, la mise en forme ni les constructions
hors sous-ensemble. Les éléments non représentables ne sont pas supprimés silencieusement.
Le test `tests/interop_codegen.sh` compare les contrats JSON avant et après import.
