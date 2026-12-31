# Etat B3.1c - Emetteur QBE en Heaven (2026-12-31)

## Statut : 94/94 tests passent (100%)

## Resume

Implementation complete d'un emetteur MIR -> QBE en Heaven pur.
Le compilateur peut desormais emettre du code QBE pour des fonctions
avec constantes, operations binaires, sauts, retours et appels.

## Performance

- Temps total : 4.52 ms
- Temps moyen : 0.05 ms / test
- Memoire pic : 48 396 KB
- Fuites memoire : 0

## Ce qui fonctionne

### Types de donnees
- Reg, Label, BinOp (Add, Sub, Mul, Div)
- Instructions : ConstInstr, BinopInstr, JumpInstr, RetInstr, CallInstr
- Listes : StrList, RegList, InstrList
- Union : Instr (MkConst, MkBinop, MkJump, MkRet, MkCall)
- Fonction : MirFn (nom, parametres, corps)

### Emission d'instructions (100%)
- Constantes : %x = copy 42
- Operations binaires : %r = add w %a, %b
- Sauts : jmp @end
- Retours : ret w %x
- Appels : %r = call $add(w %a, w %b)

### Emission de fonctions (100%)
- Signature complete : export function w $add(w %a, w %b)
- Corps avec label @start
- Accolades ouvrantes/fermantes
- Sauts de ligne corrects

## Bug parser corrige

Le bug qui bloquait B3.1c etait dans src/runtime/test_runner.zig :
le comptage des accolades etait naif et ne filtrait pas les strings.
Une string comme " {" incrementait brace_depth, fusionnant les lignes
suivantes dans le meme statement.

Fix : ajout d'un drapeau in_str dans la boucle de comptage.

## Prochaines etapes

1. Phase 2 : Controle de flux (if/else, labels, boucles)
2. Phase 3 : Constructeurs et pattern matching
3. Phase 4 : Closures et environnements lexicaux
4. B3.2 : Lowering MIR (Zig) -> mir_extended.hvn

## Validation

    cd /tmp/b31b
    ./zig-out/bin/heaven --run-test src/selfhost/compiler/mir_extended_v2.hvn
    # Resultat : 94 passed, 0 failed

## Fichiers

- src/selfhost/compiler/mir_extended_v2.hvn : Version finale (94/94 tests)
- docs/spec/_parser_bug_space_brace.md : Documentation du bug parser (resolu)
- docs/spec/_b31c_status.md : Ce fichier
