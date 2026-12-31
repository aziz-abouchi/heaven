# Etat B3.1c - Emetteur QBE en Heaven (2026-12-31)

## Statut : 88/93 tests passent (94.6%)

### Ce qui fonctionne

Instructions QBE (100%) :
- Constantes : %x = copy 42
- Operations binaires : %r = add w %a, %b
- Sauts : jmp @end
- Retours : ret w %x
- Appels : %r = call $add(w %a, w %b)

Formatage (100%) :
- Listes de parametres : w %a, w %b
- Listes de registres : %a, %b
- Listes d instructions avec indentation

Composants de fonction (partiel) :
- Signature : export function w $add(w %a, w %b)
- Corps : @start + instructions

### Ce qui ne fonctionne pas (5 tests)

Assemblage final de emit_fn avec accolades et newlines.
Cause : bug parser avec strings speciales.

### Prochaines etapes

1. Fix bug parser (P2)
2. Completer emit_fn
3. Phase 2 : controle de flux
4. Phase 3 : constructeurs
5. Phase 4 : closures

### Validation

    cd /tmp/b31b
    ./zig-out/bin/heaven --run-test src/selfhost/compiler/mir_extended_v2.hvn
    # Resultat : 88 passed, 5 failed
