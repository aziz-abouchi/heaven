# Etat B3.1c - Emetteur QBE en Heaven (2026-12-31)

## Statut : Phase 1 + Phase 2 valides (94 + 88 = 182 tests)

## Resume

Implementation complete d'un emetteur MIR -> QBE en Heaven pur,
en deux phases :
- Phase 1 : instructions de base (const, binop, jump, ret, call)
- Phase 2 : controle de flux (if/else, labels)

## Performance

Phase 1 : 4.52 ms, 94/94 tests
Phase 2 : 2.71 ms, 88/88 tests

## Fonctionnalites

### Phase 1 : Instructions de base
- Constantes : %x = copy 42
- Operations binaires : %r = add w %a, %b
- Sauts : jmp @end
- Retours : ret w %x
- Appels : %r = call $add(w %a, w %b)

### Phase 2 : Controle de flux
- Sauts conditionnels : jnz %cond, @then, @else
- Labels : @label: (colonne 0)
- Indentation correcte des instructions

### Emission de fonctions
- Signature complete : export function w $name(w %p1, w %p2) {
- Corps avec label @start
- Branches multiples (if/else)
- Accolades et sauts de ligne corrects

## Exemple de sortie QBE

    export function w $abs(w %cond, w %x, w %y) {
    @start
      jnz %cond, @neg, @pos
    @neg:
      ret w %x
    @pos:
      ret w %y
    }

## Architecture

- Types separes pour chaque instruction (ConstInstr, BinopInstr, etc.)
- Union Instr pour le dispatch (MkConst, MkBinop, etc.)
- Extracteurs explicites (get_fn_name, get_if_cond, etc.)
- Indentation geree dans emit_instr (pas dans emit_instrs)

## Bug parser corrige

Le bug de test_runner.zig (comptage naif des accolades) a ete corrige
et integre dans main. Les strings comme " {" ne fusionnent plus les lignes.

## Prochaines etapes

1. Phase 3 : Constructeurs et pattern matching
2. Phase 4 : Closures et environnements lexicaux
3. B3.2 : Lowering MIR (Zig) -> mir_extended.hvn
4. B3.3 : Integration complete du pipeline

## Validation

    cd /tmp/b31b
    ./zig-out/bin/heaven --run-test src/selfhost/compiler/mir_extended_v2.hvn
    # Resultat : 88 passed, 0 failed
