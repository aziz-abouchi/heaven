# Bug Parser : Strings avec espace + accolade (2026-12-31)

## Symptôme

Le parser de Heaven interprète incorrectement les définitions de constantes 
contenant des strings avec espace + accolade ouvrante.

### Cas problématiques

    -- ❌ Interprété comme pattern de fonction, pas comme constante
    lbrace = " {"

    -- ❌ Même problème avec fonctions
    lbrace () = c2 " " "{"

    -- ✅ Fonctionne avec d'autres caractères
    lparen = "("
    rparen = ")"
    rbrace = "}"
    newline = "\n"

## Impact

- **B3.1c (émetteur QBE en Heaven)** : Impossible d'émettre la signature 
  complète d'une fonction car `" {"` ne peut pas être concaténé correctement
- **88/93 tests passent** dans `mir_extended_v2.hvn`
- Les 5 tests qui échouent sont tous liés à l'émission de fonctions complètes

## Discriminants

| Cas | Résultat |
|---|---|
| `lbrace = " {"` | ❌ Interprété comme clause de fonction |
| `lbrace () = c2 " " "{"` | ❌ Même problème |
| `lparen = "("` | ✅ Fonctionne |
| `rbrace = "}"` | ✅ Fonctionne |
| `newline = "\n"` | ✅ Fonctionne |

## Workaround actuel

Dans `mir_extended_v2.hvn`, l'émission de fonctions est partiellement implémentée :
- ✅ Instructions individuelles (const, binop, jump, ret, call)
- ✅ Listes de paramètres et registres
- ❌ Signature complète de fonction (manque `" {"`)

## Fix nécessaire

Le parser doit être corrigé dans `src/core/parse.zig` ou `src/core/expr_parser.zig` 
pour traiter correctement les strings littérales contenant des espaces suivis 
d'accolades ouvrantes.

### Hypothèse

Le parser confond probablement :

    lbrace = " {"

avec une clause de fonction pattern-matching sur la string `" {"`.

## Priorité

**P2** - Bloque B3.1c complet mais ne bloque pas les autres phases du self-hosting.

## Tests de reproduction

    cd /tmp/b31b
    ./zig-out/bin/heaven --run-test /tmp/debug_lbrace.hvn

Résultat attendu : `lbrace == " {"` devrait être `true`
Résultat actuel : échec avec message d'erreur
