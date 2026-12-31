# État B3.1c - Émetteur QBE en Heaven (2026-12-31)

## Résumé

Implémentation partielle d'un émetteur MIR → QBE en Heaven.

## Ce qui fonctionne (88/93 tests)

### Types de données
- ✅ `Reg`, `Label`, `BinOp` (Add, Sub, Mul, Div)
- ✅ Instructions : `ConstInstr`, `BinopInstr`, `JumpInstr`, `RetInstr`, `CallInstr`
- ✅ Listes : `StrList`, `RegList`, `InstrList`
- ✅ Union : `Instr` (MkConst, MkBinop, MkJump, MkRet, MkCall)
- ✅ Fonction : `MirFn` (nom, paramètres, corps)

### Émission d'instructions
- ✅ Constantes : `%x = copy 42`
- ✅ Opérations binaires : `%r = add w %a, %b`
- ✅ Sauts : `jmp @end`
- ✅ Retours : `ret w %x`
- ✅ Appels : `%r = call $add(w %a, w %b)`

### Formatage
- ✅ Listes de paramètres : `w %a, w %b`
- ✅ Listes de registres : `%a, %b`
- ✅ Listes d'instructions avec indentation

## Ce qui ne fonctionne pas (5/93 tests)

### Émission de fonctions complètes
- ❌ Signature : `export function w $add(w %a, w %b) {`
- ❌ Corps complet avec accolades et newlines

**Cause** : Bug parser avec les strings `" {"` (voir `_parser_bug_space_brace.md`)

## Architecture

    MIR (Zig) → mir_extended.hvn → QBE (texte)
                  ↓
             Types séparés pour éviter conflits pattern matching
                  ↓
             Extracteurs explicites (get_fn_name, get_fn_params, etc.)
                  ↓
             Fonctions d'émission (emit_const, emit_binop, etc.)
                  ↓
             Dispatch via union Instr (emit_instr)

## Prochaines étapes

1. **Fix bug parser** (P2) : Corriger l'interprétation des strings `" {"`
2. **Compléter emit_fn** : Une fois le bug corrigé, finaliser l'émission de fonctions
3. **Phase 2** : Contrôle de flux (if/else, labels, boucles)
4. **Phase 3** : Constructeurs et pattern matching
5. **Phase 4** : Closures et environnements lexicaux

## Fichiers

- `src/selfhost/compiler/mir_extended_v2.hvn` : Version stable (88/93 tests)
- `docs/spec/_parser_bug_space_brace.md` : Documentation du bug parser
- `docs/spec/_b31c_status.md` : Ce fichier

## Validation

    cd /tmp/b31b
    ./zig-out/bin/heaven --run-test src/selfhost/compiler/mir_extended_v2.hvn
    # Résultat : 88 passed, 5 failed
