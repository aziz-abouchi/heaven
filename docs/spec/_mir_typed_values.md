# MIR typé — donner un type aux valeurs pour que l'égalité, `cstr` et les génériques soient corrects

**Date** : 2026-12-22
**Statut** : **décision d'architecture retenue ; implémentation à réaliser.** Le MIR ne doit plus utiliser i64 comme représentation universelle. La conception s'inspire notamment de Lys (lys-lang/lys) pour la séparation entre type logique et représentation native, sans reprendre son couplage direct au backend WebAssembly.
**But** : supprimer la cause commune des problèmes de correction du MIR (valeurs `i64` sans
nature) sans refonte, par étapes dont chacune est mesurable.
**Liens** : `_representation_model.md` (audit A0, F7, D1/D2), `_mir_rejections.md`,
`_memory_layout.md`, `_differential_fuzzing.md`, `_resources_analysis.md`.

Chaque affirmation porte un statut : **lu** (dans le code), **mesuré**, **calculé**, **non mesuré**.

## Décision d'architecture : MIR typé, non centré sur i64

La décision est de faire du MIR une représentation SSA typée, indépendante des largeurs et conventions d'un backend.

Trois informations doivent rester distinctes et disponibles jusqu'au lowering backend :

1. **Type logique** : Int, Bool, String, Float, Vector a n, Tree, type fonction, etc. C'est le sens de la valeur, issu de l'élaboration et du système de types.
2. **Classe de représentation** : entier signé/non signé de largeur déterminée, booléen, flottant, pointeur/référence, agrégat, fonction, valeur opaque ou représentation composite. Elle est choisie par une passe de représentation à partir du type logique et du profil de cible.
3. **Layout** : taille, alignement, offsets, tag/discriminant, stratégie d'indirection et convention d'appel. Il relève d'une politique de layout et de la cible, pas de la sémantique du type.

Reg reste un identifiant SSA compact (u32) ; il ne signifie ni i64 ni aucun type machine. Chaque définition et chaque paramètre de bloc portent un type logique et une information de représentation vérifiable. Les instructions doivent avoir des signatures typées : par exemple i32.add n'est pas l'addition universelle, mais une opération dont les opérandes et le résultat sont cohérents avec la classe entière choisie.

i64 reste disponible pour un vrai entier 64 bits, un mot de représentation explicitement requis ou une ABI qui le demande. Il cesse d'être le conteneur par défaut des booléens, chaînes, pointeurs, constructeurs et résultats de fonctions.

### Ce que Heaven reprend de Lys

Lys montre l'intérêt de faire porter aux types une représentation de bas niveau explicite (son %stack associe un type à une classe native et à une taille), et de définir une grande partie des types et opérations dans le langage plutôt que de multiplier les cas codés en dur dans le compilateur. Son compilateur garde une surface de codegen volontairement réduite et laisse les opérateurs et abstractions se construire au niveau du langage.

Heaven reprend ces principes, mais ne doit pas recopier le mécanisme %wasm comme représentation centrale : Heaven vise plusieurs backends. Le contrat MIR reste target-independent ; les profils QBE, WebAssembly et interpréteur traduisent ensuite les classes de représentation vers leurs propres types et ABI. Les opérations natives spécifiques à une cible restent confinées à des frontières explicites.

### Conséquence sur l'ordre des chantiers

Le travail sur un Decision Plan partagé et ses optimisations reste subordonné à la migration du modèle de valeurs. Il pourra consommer des valeurs et projections typées, mais ne doit pas figer une représentation i64.

Ordre retenu :
- **M0** : préserver les types logiques, paramètres, retours et quantités QTT du HIR jusqu'à l'entrée MIR ;
- **M1** : introduire une table de types MIR et des classes de représentation indépendantes des backends ;
- **M2** : typer registres, constantes, opérations, blocs/phi, appels et accès mémoire ; ajouter un vérificateur MIR ;
- **M3** : adapter l'interpréteur, QBE et WASM avec des conversions explicites aux frontières d'ABI ;
- **M4** : activer les représentations étroites (i1, i8, i16, i32, f32, f64, ptr/ref, agrégats) au cas par cas, avec tests différentiels et benchmarks ;
- **M5** : reprendre le pattern dispatch et le Decision Plan sur cette base typée.

Aucun changement de layout global ni compactage des objets n'est implicite dans M0-M3. Le typage des valeurs et le choix de leur layout sont deux migrations séparées.
## 0. Ce qui existe déjà

| Élément | Où | Rôle | Statut |
|---|---|---|---|
| Registres `i64` sans nature | `mir/types.zig` | tout est un entier : booléen, chaîne (adresse), constructeur, pointeur | lu |
| `FieldKind {unknown, int, str}` | `engine_expr.zig:147` | nature d'un champ de `data`, d'après le type déclaré | lu |
| `ctor_field_kinds` | `FunctionDef` | `FieldKind` par champ d'un constructeur | lu |
| `reg_kinds` | `MirFunction` (`mir.zig:86`) | nature d'un registre chargé depuis un champ typé | lu |
| `localKind` | `compile.zig:2026` | nature d'une variable locale ; `unknown` hors champ typé | lu |
| `eqKnownScalarImpl` | `compile.zig:1998` | « cette expression est un scalaire » : littéral, constructeur nullaire, opération arithmétique ou de comparaison, quelques primitives | lu |
| `isStaticString` | `compile.zig:2036` | « cette expression est une chaîne » : littéral, `string_concat`, `int_to_string`, `string_of_bytes`, `string_substring` | lu |
| Politique stricte de `=` | `compile.zig:1326` | refus si aucun opérande n'est un scalaire connu ni une chaîne ; échappatoire `HEAVEN_EQ_AS_INT=1` ; magiques `int_eq`, `str_eq` | lu |
| Type de retour déclaré | `FunctionClause.return_type` | conservé par le moteur, **non lu** par le MIR | lu (`engine_expr.zig:168-176`) |
| Types/quantités des paramètres | HIR `FunctionParam.ty/quantity` → `Store.FunctionSignature` | conservés dans le Core ; le TypeChecker exploite les signatures complètement typées ; quantité stockée mais non vérifiée | implémenté dans cette tranche M0a |

### M0a — signatures de fonctions conservées dans le Core

Le HIR ne jette plus les annotations de fonction au passage vers le Core :
`Store.FunctionSignature` conserve le symbole de fonction, les symboles
des paramètres, leur quantité éventuelle, leurs types et le type de retour.
Le `TypeChecker` reconstruit un Π pour les signatures entièrement typées ;
un appel avec un argument incompatible est rejeté.

Ce jalon ne prétend pas avoir achevé M0 : la signature n'est pas encore
transmise au MIR, les quantités ne sont pas encore vérifiées par analyse
d'usage et l'érasure n'est pas générée. Les signatures partiellement typées
restent de type inconnu pour éviter une inférence trompeuse. Les annotations
que le chemin de fallback ne peut pas conserver sont rejetées explicitement.

Le MIR sait donc déjà *localement* ce qu'est une valeur dans quatre cas (littéral, opération,
champ typé, primitive de chaîne). Il l'ignore dès qu'une valeur traverse un appel de fonction
utilisateur, un `if` ou un `let`.

## 1. Le problème, avec les mesures

### 1.1 Correction

La cause racine est F7 (`_representation_model.md` §5) : l'entier `≥ 4096` est indiscernable d'un
pointeur. Quatre symptômes connus : égalité de valeurs de type inconnu, `is_str` rejeté, plantage
de `tests/test_lsp.hvn` (`cstr` prend un entier `> 4096` pour une chaîne), filtrage de
`cons`/`pair` sans tag.

### 1.2 Couverture perdue à cause de la politique d'égalité (nouveau, mesuré)

Le fuzzer différentiel (`_differential_fuzzing.md`), 300 programmes entiers fermés, profondeur 5 :
**46 rejetés** par le MIR et QBE, **tous** par le refus d'égalité du commit `77524b4`, sur des
comparaisons du genre `(= (if c a b) (tv TC))` où un opérande est le résultat d'une fonction
utilisateur ou d'un `if`. Le MIR rejette alors la fonction entière, et ses appelants en cascade.
Série profondeur 6 : 57 rejets sur 300 ; la cause n'y a pas été relue.

Ces 46 programmes ne contiennent **que des entiers** : la comparaison est correcte, le compilateur
ne sait pas le démontrer. Ce n'est pas un compromis de sûreté, c'est une perte d'information.

### 1.3 Ce qui reste de `UndefinedFunction` (mesuré, 27 événements)

Fonctions génériques polymorphes (`isEq`, `isNotEq`, `lookup`, `elemIndex_from`, `match1`,
`match2`, `different`) et superviseurs/effets (`run_strat_once`, `handle_rec`, `bracket`).
Pour les génériques, un même corps est appelé avec des entiers, des chaînes et des
constructeurs : aucun typage **local** ne peut trancher `eq a b`.

## 2. Trois notions à ne pas confondre (reprise de `_representation_model.md` §0)

| Couche | Question | Valeurs |
|---|---|---|
| Type logique | Que signifie la valeur ? | `Int`, `Bool`, `String`, `T` (algébrique), `List a`, … |
| Classe de représentation | Comment le MIR la manipule-t-il ? | `i1`, `i64`, `ptr`, plus tard `i8`…`i32`, `f64` |
| Layout | Combien d'octets, quels offsets ? | politique de layout, backend |

Cette spec traite des **deux premières** : on ne touche pas au layout.

Pour la correction de l'égalité, une **nature** suffit, plus fine que la classe et plus grossière
que le type logique :

| Nature | Égalité correcte |
|---|---|
| `scalar` (entier, booléen, constructeur nullaire) | comparer les mots |
| `str` | comparer le contenu |
| `adt T` | structurelle, récursive selon les natures des champs |
| `unknown` | refus (comportement actuel) ou test dynamique (§3.3, option B) |

## 3. Options

### 3.1 Option A — inférence statique de nature (locale puis interprocédurale)

Étendre l'analyse existante (`eqKnownScalarImpl`, `localKind`) à :

1. `(if c a b)` : nature commune si les deux branches l'ont, sinon `unknown` ;
2. `(let x e body)` : nature de `body`, avec `x` lié à la nature de `e` (aujourd'hui `x` perd sa nature) ;
3. appel de fonction utilisateur `f` : **nature de retour** de `f`, calculée sur ses clauses
   (toutes les clauses doivent donner la même nature ; un appel récursif de `f` dans son propre
   corps compte comme neutre — point fixe optimiste, démontré par récurrence sur la profondeur) ;
4. type de retour déclaré (`return_type`), quand il existe : il prime sur l'inférence ;
5. paramètres : nature des **arguments au site d'appel** n'est pas propagée (ce serait de la
   monomorphisation, §3.4).

- **Coût** : une table `nature de retour par fonction` calculée au plus une fois par fonction,
  sous une borne de profondeur (comme `HEAVEN_DEPTH`), aucun coût à l'exécution.
- **Gain attendu** : les 46 rejets du §1.2 (à confirmer : **non mesuré**, c'est le critère
  d'entrée de M1). Ne règle pas les génériques.
- **Risque** : une nature fausse rend l'égalité **fausse en silence**, ce qui est pire qu'un refus.
  D'où la règle : en cas de doute, `unknown`. Le fuzzer différentiel est le garde-fou.

### 3.2 Option B — en-tête d'objet (nature dynamique)

Chaque objet du tas porte un mot d'en-tête (genre, longueur/taille). `eq` examine l'en-tête.

- **Coût mémoire** (calculé, `_representation_model.md` D2) : **gratuit avec `malloc`** pour
  `cons` (24 o → 32 o) et pour un nœud 4 mots (40 o → 48 o) ; **+8 o par objet** en arène
  ou en WASM. Un entier reste immédiat : il faut encore distinguer entier et pointeur, donc
  un **bit d'étiquette** sur les valeurs (§3.3).
- **Gain** : règle les génériques et `is_str`, supprime la dépendance au typage statique.
- **Risque** : touche les trois backends, le layout, la régression `c880598` (`head` lit le tag).
  Changement de modèle, pas un correctif.

### 3.3 Option B' — valeurs étiquetées (bit de poids faible)

Entier = `2n+1`, pointeur = adresse alignée (bit 0 à 0). `cstr` et `is_str` deviennent justes
(fin de F7), l'arithmétique coûte un décalage ou un ajustement par opération.

- **Coût** : non mesuré sur Heaven. Il est connu ailleurs (OCaml), mais pas transposable sans
  mesure : à benchmarker avec `bench/representation/` avant toute décision (critère d'entrée de M4).
- **Perte** : entiers sur 63 bits. À mettre en regard de `core/bigint.hvn` et des `i64` exposés
  par `poke_int64`/`peek_int64`.

### 3.4 Option C — dictionnaires ou monomorphisation pour les génériques

- **Dictionnaire** : `isEq` reçoit en plus un argument caché `eq_T`. Pas de modèle mémoire
  à changer ; il faut les types aux sites d'appel (donc l'inférence de types, qui n'existe
  pas dans le MIR).
- **Monomorphisation** : une copie de `isEq` par nature d'argument. Taille de code × nombre
  d'instances, aucun coût d'exécution ; même besoin de types aux sites d'appel.
- **Égalité structurelle générée** par type `data` : une fonction `eq_T` par type, produite
  depuis la déclaration (les natures des champs sont déjà dans `ctor_field_kinds`).
  À la fois utile pour A et C.

### 3.5 Comparaison

| Critère | A statique | B en-tête | B' étiqueté | C dict/mono |
|---|---|---|---|---|
| Les 46 rejets du fuzzer | **oui** (à mesurer) | oui | oui | oui |
| Génériques (`isEq`…) | non | oui | oui | oui |
| `cstr` / `is_str` (F7) | non | partiel | **oui** | non |
| Changement de modèle | non | oui | oui | non |
| Backends touchés | 0 (analyse) | 3 | 3 | 0–1 |
| Réversible | oui | non | non | oui |
| Coût mémoire | 0 | 0 à +8 o/objet | 0 | code × instances |
| Coût d'exécution | 0 | un chargement par `eq` | un décalage par opération | 0 |

## 4. Recommandation

**A d'abord, puis C ciblé, B/B' seulement sur preuve.** A ne coûte ni mémoire ni vitesse, ne change
pas le modèle, est réversible et vérifiable par le fuzzer ; il réduit ce qu'il reste à justifier
de B/B' à F7 pur. Cette recommandation est une hypothèse : elle devient fausse si M1 ne récupère pas
l'essentiel des 46 rejets.

## 5. Plan

| Étape | Contenu | À démontrer avant d'y entrer | Mesure de sortie |
|---|---|---|---|
| **M0** | Instrumenter : compter, pour chaque rejet d'égalité, la forme de l'opérande inconnu (`if`, appel utilisateur, `let`, paramètre). | — | histogramme sur `tests/*.hvn` + fuzzer |
| **M1** | Nature de retour des fonctions utilisateur, `if`, `let`, `return_type` (§3.1). Un seul fichier : `compile.zig` (`eqKnownScalarImpl`). | M0 : au moins la moitié des rejets sont de forme `if`/appel/`let` | REJECT du fuzzer à 0 hors paramètres ; AGREE de `diff-mir` en hausse ; **0 DIVERGE** |
| **M2** | Égalité structurelle générée par type `data` (`eq_T`), appelée quand les deux opérandes sont de nature `adt T`. | M1 livré ; cas réel d'égalité d'ADT rejeté | tests `tests/diff/` d'égalité ADT, fuzzer étendu aux ADT |
| **M3** | Nature des paramètres depuis `sig` / `FunctionParam.ty` (décision D1 de `_representation_model.md`), propagée au corps ; génériques par monomorphisation sur demande. | D1 tranchée ; liste des 7 génériques | `UndefinedFunction` de 27 vers les superviseurs seuls |
| **M4** | Valeurs étiquetées (B') ou en-tête (B), **si** F7 persiste (`test_lsp`). | benchmark A0 refait avec étiquetage sur `fib`, `cons`, `qc_*` | écart de temps mesuré, ≤ seuil fixé avant |

M1 est un patch d'environ une centaine de lignes, un seul fichier, sans changement de modèle.
Aucune étape ne se livre sans les tests CI complets (`diff/run.sh`, `reject.sh`, `selfhost_*`,
`leak_guard`, `diff-mir`) : l'étape `77524b4` a une fois cassé `selfhost_parser` faute de
l'avoir été.

## 6. Invariants à conserver

1. **En cas de doute, refuser.** Une nature fausse est un bug silencieux ; un refus est un
   `UndefinedFunction` visible.
2. **Zéro divergence** AST/MIR/QBE sur le fuzzer et sur `diff-mir` avant et après chaque étape.
3. **Un seul MIR** : les natures sont des annotations d'analyse (`reg_kinds` étendu), pas un
   second IR par backend.
4. Les escapes existants (`int_eq`, `str_eq`, `HEAVEN_EQ_AS_INT=1`) restent.

## 7. Décisions à prendre par l'auteur

| # | Décision | Options |
|---|---|---|
| **T1** | Commencer par M1 (inférence de nature de retour) ? | oui, recommandé / non |
| **T2** | Les signatures (`sig`) deviennent-elles obligatoires pour le natif (D1 de `_representation_model.md`) ? | oui / non / mixte |
| **T3** | Faut-il viser les valeurs étiquetées (B') à terme, ou rester sur analyse statique + dictionnaires ? | B' après benchmark / statique seulement |
| **T4** | `cons`/`pair` : garder la disposition sans tag, ou unifier avec tag (piste 2 de `_mir_rejections.md`) ? | garder / unifier |

## 8. Limites de cette spec

- Aucun code n'a été écrit : le gain de M1 est une prédiction fondée sur 46 rejets d'un
  générateur d'entiers, pas sur du code réel de Heaven (`M0` mesure la forme des rejets réels).
- Le coût d'un étiquetage 63 bits sur Heaven n'est pas mesuré (§3.3).
- La nature d'un paramètre de fonction générique n'est pas définie ici (M3 dépend de D1).


## M0 — audit du transport HIR → Core → MIR (2026-12-25)

L'audit du chemin de déclaration confirme que M0 ne peut pas être réalisé en ajoutant
seulement des champs à `MirFunction` : les métadonnées ont déjà disparu avant la compilation
MIR.

### Chemin HIR

- `syntax/ast.zig` définit `FunctionParam.ty`, `FunctionParam.quantity`,
  `FunctionDecl.return_type` et `Equation.return_type`.
- `syntax/lower.zig` remplit effectivement les annotations de types et les quantités.
- `syntax/core_lower.zig`, dans `CoreLowerer.lowerItem(.fn_decl)`, ne transmet à
  `Store.lambda` que les noms des paramètres et le corps. Les types des paramètres, les
  quantités QTT et le type de retour sont abandonnés. `lowerEquation` abandonne également
  `Equation.return_type`.
- `Store.lambda` curryfie les paramètres en une chaîne de nœuds lambda ; aucun contrat de
  signature ne les accompagne actuellement.

### Chemin moteur historique

- `engine_expr.FunctionClause` possède `return_type: ?Id`, mais
  `mir/compile.zig::precompileUserFns` ne le copie pas dans le MIR.
- Aucun tableau de types ou de quantités de paramètres n'est présent dans
  `FunctionClause`.
- `FieldKind` et `ctor_field_kinds` ne constituent pas une solution : ils sont une
  classification locale et partielle des champs de constructeurs, pas des types logiques.

### Contrat d'implémentation M0

1. Définir un transport de signature qui conserve, pour chaque déclaration, l'identité de la
   déclaration, l'ordre des paramètres, chaque type logique, chaque quantité QTT et le type de
   retour. Une simple table indexée par nom n'est pas acceptable : les noms peuvent être
   réutilisés dans des portées ou modules différents.
2. Conserver les types comme des termes logiques du Core (ou comme métadonnées de déclaration
   explicitement attachées à une identité stable), jamais comme des valeurs d'exécution ni comme
   des classes machine.
3. Faire converger les chemins HIR et moteur historique vers ce contrat avant de typer les
   registres MIR. Les déclarations sans annotation restent explicitement non annotées ; M0 ne
   doit pas inventer un type par défaut.
4. Ajouter des tests de round-trip qui vérifient l'ordre des paramètres, les types génériques,
   les types dépendants, les quantités `0`, `1`, `ω`, `linear`, `erased`, et les retours, puis
   un test de propagation jusqu'à la fonction MIR correspondante.
5. Ne pas convertir ces métadonnées en `i64`, en pointeurs, ni en `FieldKind`. Le passage
   type logique → classe de représentation reste une étape ultérieure.

**État au 2026-12-25 :** audit du code effectué ; contrat M0 précisé ; aucun transport de
signature HIR→MIR n'est encore implémenté. Le prochain changement de code doit commencer par
l'identité stable de déclaration et le transport Core, pas par une annotation artificielle des
registres MIR.


## M1 — premiers contrats de valeurs et jonctions SSA (2026-12-28)

Le lot M1 est désormais partiellement implémenté dans la branche de travail :

- `MirFunction.typed_values` possède une table sparse indexée par registre ; les trous restent absents et aucune valeur implicite `i64` n'est créée.
- Les signatures Core exposent un type de retour et une quantité QTT facultative. Le setter historique conserve une quantité absente ; le nouveau setter permet de déclarer explicitement les deux.
- Les appels directs et les appels vers closures statiquement levées attachent le contrat de retour au registre destination uniquement si type et quantité sont tous deux disponibles.
- Les trampolines de closures conservent le contrat de résultat dans leur MIR interne.
- Les jonctions `if` et les sorties de boucle tentent une propagation conservatrice vers le registre `phi`. Elle ne réussit que si chaque entrée possède le même type logique résolu et la même quantité QTT.
- `validateTypedMetadata` contrôle les registres alloués et les types logiques résolus.
- `validateTypedSsaMetadata` ajoute le contrôle des contrats attachés aux destinations de `phi` : chaque entrée doit porter le même type logique et la même quantité.
- La validation store-aware contrôle aussi les résultats des `call_user` contre la signature Core résolue : type de retour et quantité déclarés sont comparés aux métadonnées du registre destination ; une signature complète sans métadonnées est rejetée. Les signatures partielles ne créent pas artificiellement un contrat complet.
- Pour les arguments des `call_user` et `extern_call`, toute métadonnée déjà disponible est comparée au type et à la quantité du paramètre correspondant. L'absence de métadonnées d'argument reste tolérée pendant la migration ; le validateur ne fabrique pas de type.

- Les frontières `mir_lower`, `commands/mir_lower` et `compile_c_cmd` exécutent maintenant cette validation avant d'exposer le MIR aux consommateurs/backends.

### Limites encore ouvertes

Ce lot ne constitue pas un typage complet du MIR. Les types des résultats d'opérations, des accès mémoire et des appels indirects ne sont pas encore inférés ni vérifiés. La compatibilité des branches est exacte et conservatrice ; sous-typage, coercions et élimination dépendante doivent venir du Core vérifié.

L'identité des signatures reste également à renforcer : l'API actuelle les retrouve par symbole de nom, même si les index internes sont stables après enregistrement. Cela ne suffit pas à distinguer toutes les déclarations homonymes dans des portées/modules différents. Le transport HIR/Core doit évoluer vers un identifiant stable de déclaration avant de revendiquer la couverture générique complète.

**Statut :** code ajouté, tests ciblés ajoutés, CI du HEAD courant à confirmer. Ce lot n'est ni une preuve formelle ni une MIR dépendante complète.
