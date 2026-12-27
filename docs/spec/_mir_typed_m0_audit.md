# Audit M0 : préserver les types et quantités jusqu'à la MIR

**Date :** 2026-12-27  
**Statut :** audit source et premier incrément M0 implémenté partiellement : signatures déclarées reliées aux fonctions MIR et projection des paramètres vers leurs registres. Les valeurs de résultat, phi et transformations typées restent à implémenter. Un validateur SSA V1 opt-in vérifie désormais dominance, disponibilité des registres et complétude des entrées phi ; les types, QTT et garanties de transformation restent à implémenter.

## 1. Objet et dépendances

M0 est le prérequis commun aux backends JavaScript, JVM, BEAM, QBE et WebAssembly. Il ne consiste pas encore à choisir les types machine ni les layouts. Il doit empêcher la perte d'information entre l'élaboration typée/HIR et la construction de la MIR.

La décision de référence reste `_mir_typed_values.md` : distinguer type logique, classe de représentation et layout. Ce document précise le premier lot d'audit et les critères de sortie.

## 2. État observé dans le code

Les constats initiaux ci-dessous proviennent de la lecture de `src/core/mir/types.zig`, `src/core/mir.zig`, `src/core/mir/validate.zig` et de la spécification de migration.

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
- **V1 SSA** : première tranche implémentée dans `src/core/mir/validate.zig` via `validateSsa(function, parameter_regs)` ; paramètres explicites, dominance, use-before-def et complétude phi. Les blocs inatteignables sont rejetés. Voir `_mir_ssa_v1.md`. Cette tranche n'est ni une preuve formelle ni une validation des types/QTT.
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


## 10. Cartographie complémentaire des sources de types et quantités

Une lecture ciblée de `src/core/elab.zig`, `src/core/types.zig`, `src/core/engine_expr.zig` et `src/core/mir/compile.zig` précise plusieurs points du risque M0 :

- `TypeChecker.inferType(ctx, id)` retourne un `Id` de type pour une expression, mais l'API observée ne construit pas à elle seule une table persistante `ExprId -> TypeId` destinée au lowering MIR.
- Le TypeChecker dépend d'un `TypingContext` dont les bindings sont des noms et des `type_id`. Il traite les nœuds primitifs et délègue les applications, mais les trous/evars reçoivent le type `unknown`, et les tags non primitifs non pris en charge retournent `NotImplemented`. Il ne faut donc pas supposer que le HIR courant porte déjà un typage complet de toutes les expressions.
- `FunctionClause.return_type` conserve un `?Id` déclaré, et le registre de fonctions vérifie la cohérence structurelle des types de retour déclarés. Cela ne constitue pas encore une signature complète et résolue pour chaque fonction MIR.
- `FunctionDef.ctor_field_kinds` et `FieldKind {unknown, int, str}` fournissent une classification locale de certains champs de constructeurs. Le commentaire source précise que la MIR transporte des i64 sans type ; cette classification n'est pas un substitut à TypeId.
- `LinearChecker` dans `src/core/types.zig` utilise `Quantity {zero, one, many}`, mais suit les usages par nom de variable dans des maps séparées. La présence de ce checker ne prouve pas que la quantité QTT est attachée à chaque valeur SSA ni transportée dans `param_regs`, phi, captures et appels.
- `MirFunction.FnDef` conserve `param_names` et `param_regs` à côté de la fonction MIR ; la structure `MirFunction` elle-même ne porte pas la signature complète dans le code inspecté.
- Le chemin `compileExpr` émet les registres et instructions à partir de l'expression, sans métadonnée TypeId/Quantity par registre visible dans la structure actuelle.

Ces constats sont des limites du chemin inspecté, pas l'affirmation qu'aucune information de type n'existe ailleurs. M0 doit suivre le parcours concret des types déclarés, des signatures, des expressions élaborées et des quantités jusqu'à chaque création de registre, puis ajouter des tests de conservation.

### Risques à ne pas masquer

1. `unknown` ne doit pas être converti en `Int`, en pointeur ni en représentation machine par défaut.
2. `typeSize` et ses tailles de repli ne sont pas un layout universel : le layout doit être demandé à une policy cible typée et échouer pour les types inconnus.
3. Une quantité calculée par nom avant lowering ne doit pas être projetée sur un registre après shadowing, closure lifting ou fusion SCC sans preuve de correspondance.
4. Les types dépendants et les signatures déclarées doivent conserver leur contexte/substitution ; une comparaison structurelle brute n'est pas automatiquement une égalité définitionnelle complète.

Le prochain lot M0 doit donc cartographier le TypeChecker réellement appelé par les parcours de compilation (et pas seulement son API isolée), identifier les chemins qui n'appellent pas ce checker, et vérifier si les informations de `FunctionClause.return_type` / `fn_domains` sont consommées dans le lowering MIR.


### 10.1 Le TypeChecker n'est pas encore un gate fiable du pipeline

Le parcours `elaborateSourceImpl` dans `src/core/elab.zig` appelle `TypeChecker.inferType`, mais :
- sur le chemin `CoreLowerer`, l'erreur est ignorée avec `catch {}` ;
- sur le chemin Tree-sitter historique, les erreurs autres que OutOfMemory retournent l'expression sans échec ;
- le commentaire source qualifie explicitement ce contrôle d'optionnel et tolère les cas NotImplemented/InvalidId ;
- `inferType` retourne un type pour l'expression demandée, sans exposer de table persistante des types de tous les nœuds/résultats intermédiaires ;
- le TypeChecker refuse les tags non primitifs par `NotImplemented` et utilise `unknown` pour trous/evars.

Conséquence : on ne peut pas supposer que chaque expression qui atteint `MirFunction.compileExpr` a été entièrement vérifiée ni que son TypeId est disponible. M0 doit d'abord tracer l'ensemble des chemins d'élaboration, y compris les chemins permissifs, et décider où un typage complet devient une précondition stricte pour les modes de compilation typés. Ne pas durcir globalement le comportement existant sans corpus de compatibilité et diagnostics dédiés.

### 10.2 Séparation actuelle entre signatures et corps

Le parser/lowerer conserve un `return_type` optionnel sur les équations/fonctions, et `FunctionClause` le conserve. Le checker utilise `TypingContext` (nom → type) et `FunctionSignature` quand disponible. Le lowering MIR crée les registres de paramètres dans `FnDef.param_regs`, puis compile le corps, mais aucune preuve observée ne relie systématiquement chaque paramètre/retour de cette signature à un `ValueInfo` de registre.

M0 doit vérifier séparément :
- signatures de fonction syntaxiques et leur lowering ;
- signatures inférées par le TypeChecker ;
- signatures effectivement utilisées par l'évaluateur et les appels MIR ;
- signatures ABI des fonctions externes.

Ces quatre ensembles peuvent se recouper, mais ne doivent pas être considérés identiques sans test.


## 11. HIR/CoreLowerer : informations déjà préservées, mais non consommées par MIR

L'inspection de `src/syntax/core_lower.zig` précise le chemin moderne :

- `lowerQuantity(ast.Quantity)` conserve les cinq états `zero`, `one`, `omega`, `linear`, `erased` dans `expr.Quantity`. Il ne faut donc pas réduire prématurément le domaine QTT à trois valeurs.
- Pour un `fn_decl`, `CoreLowerer.lowerItem` construit un tableau de `FunctionParamSignature` avec nom, quantité et type abaissé, abaisse le type de retour, puis appelle `Store.setFunctionSignature`.
- Les équations simples (`equation`) sont abaissées en `bind/lambda` sans créer de `FunctionSignature` correspondante.
- Le `source_file` agrège les IDs des items, mais ne transporte pas un contexte typé propre au module.

Le TypeChecker ne consomme pas correctement ce travail au niveau module : `inferType` commence par refuser tout tag qui n'est pas l'une des six primitives Core ; `source_file` renvoie donc `NotImplemented`. Le chemin moderne dans `elaborateSourceImpl` ignore cette erreur. Il n'y a pas de validation des corps de toutes les déclarations par ce passage.

Enfin, `FnDef` dans `src/core/mir/types.zig` ne contient que `fn_mir`, `param_names` et `param_regs`. `precompileUserFns` et `precompileReachableUserFns` allouent les registres de paramètres depuis les motifs de `engine.FunctionDef`, sans relier les registres à `Store.functionSignature`. Les fonctions synthétiques de fusion SCC créent encore un autre `FnDef` sans métadonnées de signature.

### Décision de migration M0 précisée

1. Ne pas ajouter un pointeur brut vers `FunctionSignature` dans `FnDef` : la liste des signatures du Store peut se réallouer et invalider ce pointeur.
2. Préférer un identifiant stable de signature (index dans le Store ou identifiant dédié) et une table de correspondance explicite entre `param_regs[i]` et `signature.params[i]`.
3. Déclarer explicitement les états `signature_absent`, `arity_mismatch`, `signature_attached`. Ne jamais associer silencieusement une signature de mauvaise arité.
4. Conserver les quantités `linear` et `erased` jusqu'à une passe sémantique qui décide leur relation avec QTT 0/1/ω ; ne pas les rabattre à l'enregistrement.
5. Les fonctions synthétiques (closures, wrappers SCC, trampolines) doivent déclarer leur origine et leur règle de transfert des métadonnées, ou être marquées comme synthétiques sans signature source.
6. Ajouter les tests de conservation au niveau CoreLowerer, de correspondance registre/paramètre au niveau MIR, et de stabilité pendant fusion SCC/lifting.

Ce lot ne doit pas inférer les types des instructions MIR par heuristique. Il relie d'abord les signatures déclarées qui existent déjà, puis étend progressivement la couverture aux équations et aux expressions.


## 12. Premier raccordement M0 : identifiant stable de signature sur FnDef

Le prototype M0 ajoute maintenant une liaison déclarative limitée, sans prétendre typer tous les registres :

- `Store.functionSignatureIndex(name)` retourne un index numérique stable dans la table append-only des signatures ; `functionSignatureAt(index)` résout cet index sans conserver de pointeur invalide après réallocation.
- `FnDef` porte une `SignatureBinding` avec `signature_index` et un état `absent`, `arity_mismatch` ou `attached`.
- Les deux chemins de précompilation de fonctions utilisateur associent la signature du Store à la définition MIR par symbole et vérifient l'arité et l'ordre des noms de paramètres avant de marquer la liaison `attached`.
- Les fonctions synthétiques qui ne proviennent pas d'une déclaration source gardent l'état `absent` par défaut. Les wrappers SCC conservent la liaison de la fonction d'origine ; les fonctions SCC synthétiques n'inventent pas de signature.

Ce raccordement ne crée pas encore une table `Reg -> TypeId/Quantity`, ne valide pas les corps et ne prouve pas l'égalité entre signatures Core et signatures du registre d'exécution. Il établit seulement une référence stable et vérifiable entre une définition utilisateur MIR et une déclaration de signature existante.


### 12.1 Tests for the first M0 slice

The regression tests added alongside the implementation cover two separate boundaries:

- CoreLowerer → Store: declared parameter order, type IDs, return type and the five quantity states survive lowering.
- Store → MIR declaration binding: numeric signature indices survive Store table growth; a matching arity is marked `attached`, a mismatch is marked `arity_mismatch`, and an absent signature remains `absent`.

These tests do not yet prove that every MIR parameter register in every precompilation path is bound correctly. That integration coverage is the next M0 test target.


Le statut `attached` exige donc deux égalités vérifiées : même arité et même identité des symboles de paramètres dans le même ordre. Un simple accord d'arité ne suffit pas à rattacher une signature à des registres MIR.


## 13. M0 : projection explicite signature -> registre de paramètre

Le second incrément ne duplique pas les registres dans une nouvelle allocation parallèle. `FnDef.signatureParameter(store, index)` résout à la demande une entrée de signature vers le registre canonique `param_regs[index]` et expose :

- l'indice de paramètre ;
- le registre MIR correspondant ;
- la quantité QTT déclarée ;
- l'identifiant de l'expression de type Core déclarée.

La projection n'est disponible que si la signature est `attached`, que les trois tables ont la même arité et que l'indice est valide. Elle retourne `null` pour une signature absente, une arité incohérente ou un paramètre hors limites. Les registres ne sont pas copiés : les transformations qui déplacent les registres continuent à utiliser `param_regs` comme source canonique.

Le test d'intégration vérifie désormais que le registre retourné est exactement celui de `param_regs[0]`, que `Quantity.one` et le type `Int` sont conservés, et que les liaisons incohérentes ne produisent aucune projection.


## 14. Limites et prochaine étape

La projection actuelle couvre les paramètres d'une fonction utilisateur dont la signature est connue. Elle ne constitue pas encore une table globale `Reg -> ValueInfo` : les registres produits par les instructions, les appels, les chargements, les constructeurs et les nœuds `phi` restent sans type logique/quantité explicites.

La prochaine tranche doit introduire un `ValueInfo` indexé par registre, sans déduire silencieusement les types d'une représentation machine. Elle devra distinguer au minimum :

1. type logique Core ;
2. classe de représentation candidate ;
3. layout éventuel ;
4. quantité QTT et état d'usage ;
5. provenance de l'information (signature, inférence, primitive, phi, conversion ou ABI).

Les types inconnus doivent rester explicitement inconnus. Les conversions et les fusions de blocs devront préserver ou invalider ces informations de manière déclarée. Le validateur SSA typé viendra ensuite, avant toute revendication de MIR typée complète.
