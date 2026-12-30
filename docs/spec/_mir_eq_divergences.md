# Divergences AST/MIR — 5 cas mesurés (2026-12-09)

**Statut** : ouvert, mesuré par `tests/diff-mir.sh` (n'échoue pas, informe).
**Impact** : `run.sh` reste vert (65/65), car les tests `tests/diff/*` évitent ces cas.
**Cause** : trois bugs MIR distincts, tous `ast_pass=true`.

## Cas mesurés

    DIFF test_data_eq.hvn            | eq_cons        : (= (ACons 1 ANil) (ACons 1 ANil)) == true   [ast:1 / mir:0]
    DIFF test_data_eq.hvn            | eq_cons_nested : (= (ACons 1 (ACons 2 ANil)) ...) == true    [ast:1 / mir:0]
    DIFF test_eq.hvn                 | isEq "a" "a"   : (isEq "a" "a") == true                     [ast:1 / mir:0]
    DIFF test_h1_qualified.hvn       | eq_direct      : (= (ACons 1 ANil) (ACons 1 ANil)) == true   [ast:1 / mir:0]
    DIFF test_web_ontology_offline.hvn | find_str_from : 2                                         [ast:2 / mir:-1]

## Trois bugs distincts

1. **ADT equality** (3 cas) : comparaison de constructeurs (`ACons x xs`) échoue en MIR
   alors qu'elle réussit en AST. Probablement : `eq` sur ADT non câblé dans MIR
   (les 3 patterns `ACons 1 ANil` sont identiques structurellement).
2. **String equality** (1 cas) : `isEq "a" "a"` retourne `false` en MIR, `true` en AST.
   Probablement : `isEq` (primitive `@strcmp` ?) mal abaissée en MIR.
3. **`find_str_from`** (1 cas) : retourne `-1` (échec) en MIR, `2` en AST.
   Bug sur une fonction de recherche de sous-chaîne.

## Pour investiguer

    cd ~/Desktop/Dev/langage/boot
    bash tests/diff-mir.sh 2>&1 | grep DIFF

## Contexte historique

Les commandes `heaven run` ci-dessous décrivent l'ancien évaluateur AST utilisé lors de la découverte de ces divergences. Elles sont conservées comme trace de reproduction historique ; la commande d'exécution à utiliser pour les nouveaux essais est `heaven run-mir`.

## Comment reproduire un cas

    printf 'data A = ANil | ACons Int A\n(isEq (= (ACons 1 ANil) (ACons 1 ANil)) true)\n' > /tmp/eq-acons.hvn
    ./zig-out/bin/heaven run     /tmp/eq-acons.hvn     # attend true (AST)
    ./zig-out/bin/heaven run-mir /tmp/eq-acons.hvn     # retourne false (bug)

## Voir aussi

- `DESIGN_CLOSURES_THUNKS.md` : C3 est obsolète (spawn/tell ne sont pas des primitives
  MIR ; ce sont `Thread.spawn` Zig natifs et OTP `gen_server.hvn` Heaven).

## Diagnostic précis (2026-12-09, session de fix)

- **`eq` primitive fonctionne** : `(eq "a" "a")` en MIR donne `1` (true), via `@strcmp` (compile.zig:965-971).
- **`isEq` est un wrapper user** (`core/std/eq.hvn:13` : `isEq a b = eq a b`). Compilée en `call_user`, son corps voit `a`/`b` comme paramètres non-statiques → `cmp_eq` brut sur des adresses → `0`.
- **`find_str_from`** utilise `string_substring` (pas `substring`) — le fix `isStaticString` doit inclure `"string_substring"`.
- **`isStaticString`** couvre `string_concat`, `int_to_string`, `string_of_bytes` (compile.zig:~f) — à étendre à `string_substring`.
- **ADT eq** : `cmp_eq` sur blocs heap distincts. Fix = type tags runtime = refactor profond (2-4h).

## Pistes de fix (pour la session suivante)

1. **`isEq`** : soit annoter `isEq` avec `@inline` dans `core/std/eq.hvn`, soit étendre `isStaticString` pour analyser le corps d'un alias trivial (`isEq a b = eq a b` → traiter comme `eq a b`).
2. **`find_str_from`** : ajouter `"string_substring"` à `isStaticString` (1 ligne), **mais** seulement si l'autre opérande est aussi un string (sinon `(string_substring ...) == 0` casserait).
3. **ADT eq** : future work documenté.

## Tentatives échouées cette session

- Ajouter `"substring"` à `isStaticString` → code mort (`string_substring` utilisé partout) et casse un test (comparaison nombre/string).
- Inliner `isEq` au point d'appel via `unwindCurriedApply` dans `compile.zig` → build cassé (`MirFunction.unwindCurriedApply` non-public ou signature différente).

## Résolution (2026-12-09)

| Cas | Statut | Commit |
|---|---|---|
| `find_str_from` | ✅ RÉSOLU — `string_substring` ajouté à `isStaticString` | `736c19c` |
| `isEq "a" "a"` | ✅ RÉSOLU — interception `isEq`/`isNotEq` avant `call_user`, `@strcmp` direct | `fix/mir-iseq-strcmp` (à merger) |
| ADT eq (3 DIFF : `test_data_eq` ×2, `test_h1_qualified`) | ⏳ **future work** — nécessite type tags runtime sur le heap MIR (refactor profond) | — |

**Mesure finale** : `diff-mir.sh` → `DIFF 5 → 3` (262 AGREE, contre 260 au départ).

**Fix #2 (isEq)** : l'insertion doit être **avant `engine.fns.get(op_name) != null`** (~ligne 1145),
car ce check émet un `call_user` qui court-circuite le dispatch primitif.
Le patch placé après (~ligne 1221) était dead code.

## ADT eq — pourquoi future work

3 tests restants comparent `(= (ACons 1 ANil) (ACons 1 ANil))` — deux blocs heap distincts
avec même structure. `cmp_eq` MIR est brut (i64) et compare les adresses.

**Options** :
1. **`@deep_eq`** : nouvelle primitive MIR qui compare récursivement tags + champs
   (~100 lignes MIR + interp + WAT + QBE, 3-4h)
2. **Type tags runtime** sur toutes les valeurs heap : refactor fondamental (1-2j)
3. **Interning ADT** (comme les strings dans certains compilateurs) : ADT partagés par hash
   → `cmp_eq` brut suffirait (2-3j, risque de perf)

Recommandation : **Option 1**, à planifier en session dédiée.

