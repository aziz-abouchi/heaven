# Audit M0 : préserver les types et quantités jusqu'à la MIR

**Date :** 2026-12-27  
**Statut :** audit source ciblé et proposition de contrat M0. Aucun changement de représentation MIR ni vérificateur typé n'est implémenté par ce document.

## 1. Objet et dépendances

M0 est le prérequis commun aux backends JavaScript, JVM, BEAM, QBE et WebAssembly. Il ne consiste pas encore à choisir les types machine ni les layouts. Il doit empêcher la perte d'information entre l'élaboration typée/HIR et la construction de la MIR.

La décision de référence reste `_mir_typed_values.md` : distinguer type logique, classe de représentation et layout. Ce document précise le premier lot d'audit et les critères de sortie.

## 2. État observé dans le code

Les constats ci-dessous proviennent de la lecture de `src/core/mir/types.zig`, `src/core/mir.zig`, `src/core/mir/validate.zig` et de la spécification de migration.

| Élément | État observé | Conséquence |
|---|---|---|
| `Reg` | alias `u32` | identifiant compact, sans type intrinsèque |
| Constante entière | `const_int { dest, value: i64 }` | toute constante entière est transportée comme i64 |
| Chaînes | `const_str { dest, sym }` + `str_pool` | le registre ne porte pas le type String |
| Arithmétique/comparaison | dest/lhs/rhs sont des Reg | aucune signature logique portée par l'opcode |
| CFG/phi | `PhiEntry { value, block }` | aucun type explicite ni contrôle de compatibilité des valeurs entrantes |
| Appels | `call_user`, `extern_call`, `call_indirect` avec Reg | signature et type de retour absents de l'instruction |
| Mémoire | `alloc(size)`, `load_at`, `store_at` | layout et type pointé non attachés au registre |
| Fonction | `param_regs`, noms de paramètres, blocs | signature logique/quantités non stockées dans la structure MIR observée |
| Valeurs | `MirFunction.values: ArrayListUnmanaged(i64)` | table historique de valeurs non typées |
| Indications partielles | `reg_kinds: Reg -> FieldKind` | information locale et partielle, pas une table de types SSA |
| Validation | contrôles structurels, définitions uniques, bornes, phi predecessor | le validateur annonce explicitement ne pas prouver dominance, types ou sûreté mémoire |

La validation actuelle est utile et doit être conservée comme première couche. Elle ne doit pas être présentée comme une validation SSA complète ou comme une preuve de correction typée.

## 3. Contrat M0

M0 préserve les informations déjà déterminées en amont, sans inventer de types et sans fixer de layout backend.

Pour chaque fonction :
- signature logique complète : paramètres, résultat, effets et convention d'appel source ;
- quantité QTT de chaque paramètre et résultat lorsque le système de types la connaît ;
- identifiants de types stables dans le contexte de compilation ;
- association explicite entre paramètres et registres d'entrée ;
- provenance de la déclaration et de chaque valeur quand elle existe.

Pour chaque valeur produite ou paramètre de bloc :
- type logique (TypeId ou référence stable vers le contexte de types) ;
- quantité QTT/usage (0, 1, ω, ou forme dépendante explicitement représentée) ;
- origine/provenance disponible ;
- aucune classe machine ni layout imposé à ce stade.

M0 ne convertit pas les types logiques en i64, pointeurs, classes JVM ou termes BEAM. Il transporte l'information, sans la réinterpréter.

### 3.1 Séparation des couches

| Couche | Information | Décidée par |
|---|---|---|
| Sémantique | type logique, effets, quantités | élaboration/type checker Heaven |
| Représentation | entier largeur N, float, ref, agrégat, fonction, opaque | passe de représentation guidée par cible |
| Layout | taille, alignement, offsets, tags, ABI | policy/layout du backend ou profil cible |

Une représentation ou un layout manquant n'autorise jamais le backend à deviner le type logique.

## 4. Proposition de transport HIR → MIR

Le passage HIR → MIR doit recevoir un contexte de types immuable et produire les métadonnées en même temps que les instructions. Éviter une passe de reconstruction a posteriori basée sur les opcodes : elle ne peut pas retrouver les types perdus dans les appels, les valeurs polymorphes, les constructeurs ou les imports externes.

Contrat conceptuel minimal, à adapter aux types réels du dépôt :

```text
MirFunction
  signature: FunctionTypeId
  params: [ParamInfo]
  value_info: indexed by Reg
  blocks: [BasicBlock]
  ...

ParamInfo
  reg: Reg
  logical_type: TypeId
  quantity: Qtt

ValueInfo
  logical_type: TypeId
  quantity: Qtt
  provenance: optional SourceOrigin
```

La table indexée par Reg doit couvrir les paramètres et toutes les définitions. Les trous éventuels sont représentés explicitement comme invalides/non définis, jamais par un type par défaut. Les paramètres et valeurs capturées de closures doivent conserver leur identité de type et leur quantité pendant le lifting, la fusion SCC et les transformations de blocs.

Les types dépendants qui ne peuvent pas être conservés comme TypeId fermé doivent utiliser une référence vers un contexte/type expression sérialisable ou une forme normalisée documentée. Ne pas les aplatir en types machine.

## 5. Questions à résoudre avant M1

1. Où le type checker/HIR conserve-t-il actuellement le type inféré de chaque expression, paramètre, résultat et constructeur ?
2. Les fonctions locales, closures lifted, captures et fonctions externes partagent-elles la même source de signature ?
3. Où les quantités QTT sont-elles calculées, et à quel moment peuvent-elles encore être associées à chaque valeur ?
4. Les substitutions de types et instanciations polymorphes sont-elles résolues avant MIR ou doivent-elles rester dans le contexte de types ?
5. Comment les types d'imports externes et les conventions d'appel sont-ils représentés ?
6. Comment les types des champs de constructeurs et les layouts sont-ils reliés sans confondre type logique et représentation ?
7. Quel identifiant/provenance survit à la fusion SCC, au lifting de closures, à la spécialisation et aux optimisations ?

Chaque réponse doit pointer vers un type, fonction, fichier et test du dépôt, ou être marquée comme inconnue.

## 6. Validateur : couches requises

Conserver le validateur structurel actuel, puis ajouter des passes indépendantes :

- **V0 Structure** : bornes, blocs, définitions, terminators, predecessor phi.
- **V1 SSA** : dominance, use-before-def, paramètres d'entrée, boucles et phi correctement placés.
- **V2 Types** : signatures des opcodes, compatibilité phi, arguments/résultats d'appels, types de retours, pointeurs et opérations mémoire.
- **V3 QTT** : usage 0/1/ω, transferts, duplications, captures et frontières externes.
- **V4 Layout/ABI** : cohérence de la représentation et du layout après la passe dédiée, sans polluer le type logique.
- **V5 Effets/capacités** : imports, effets déclarés et autorisations de l'hôte.

Chaque couche doit rapporter sa portée et ses limites. Un succès V0 n'implique pas V1-V5.

## 7. Critères d'acceptation M0

- [ ] cartographie documentée des sources de types logiques et quantités QTT dans HIR/type checker ;
- [ ] signatures de fonctions, y compris fonctions externes et closures, identifiées ;
- [ ] tous les chemins HIR → MIR recensés ;
- [ ] toutes les transformations MIR qui créent, copient ou remappent des registres recensées ;
- [ ] test de non-perte de type logique sur un corpus représentatif : constantes, chaînes, booléens, ADT, fonctions, closures, appels externes, mémoire ;
- [ ] test de non-perte de quantité QTT sur paramètres, retours, captures et appels ;
- [ ] aucune inférence de type par heuristique dans le backend ;
- [ ] les données inconnues sont signalées, pas remplacées par i64 ou `unknown` silencieux.

M0 est terminé lorsque la chaîne de provenance de ces informations est comprise et testée. Cela ne signifie pas que la MIR possède déjà sa table typée complète : cette structure relève de M1.

## 8. Dépendances backend

| Chantier | Blocage levé par M0 | Travail restant |
|---|---|---|
| JavaScript | type logique et quantité préservés jusqu'à MIR | M1/M2, sémantique opcode, lowering JS et profils hôtes |
| JVM | signatures et quantités accessibles | représentation JVM, IR locale, vérification bytecode, ABI Java |
| BEAM | signatures/messages et quantités accessibles | IR locale, mapping OTP/acteurs, sérialisation/distribution |
| QBE/WASM | contrats source disponibles | adaptation typée et layout explicite |
| Hab Web | types/effets des bindings disponibles | lowering Hab, ABI browser et runtime |

Les backends peuvent mener leurs audits en parallèle, mais aucun ne doit annoncer une compilation générale depuis Typed MIR avant M1/M2 et les validations correspondantes.

## 9. Sources

- `src/core/mir/types.zig` : Reg, Instr, PhiEntry et BasicBlock.
- `src/core/mir.zig` : MirFunction, param_regs, values, reg_kinds, closures et transformations SCC.
- `src/core/mir/validate.zig` : validateur structurel existant et ses limites explicites.
- `src/core/mir/compile.zig` : chemin de compilation HIR/expressions vers MIR à cartographier en M0.
- `docs/spec/_mir_typed_values.md` : décision de migration M0-M5.
- `docs/spec/_javascript_backend_plan.md` : prérequis JavaScript.
- `docs/spec/_jvm_beam_backends.md` : prérequis JVM et BEAM.

## Conclusion

M0 est un travail de préservation de l'information, non un changement de représentation machine. Il doit rendre les types logiques et les quantités QTT traçables jusqu'à chaque valeur MIR. M1 pourra alors introduire une table de types explicite ; M2 pourra typer et vérifier les opérations, blocs, appels et accès mémoire. Cette séquence fournit un socle commun aux backends et évite trois migrations divergentes.
