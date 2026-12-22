# Échappement WASM — @wasm

**Statut** : proposition (inspiration lys-lang/lys)

## Syntaxe

    @wasm "(i32.popcnt (i32.const 15))"

## MIR

    wasm_inline: struct { dest: Reg, sym: u32 }

## Backends

- mir_wat : émet le WAT dans emitInstr (~400)
- mir_qbe : UnsupportedExpr
- engine_expr : UnsupportedExpr

## Limites

- Soundness : WAT trusted (modèle Lys)
- WASM only
- Pas de validation WAT

## À trancher

- Noms de registres ($r0 -> $arg0 ?)
- Expression vs statement
