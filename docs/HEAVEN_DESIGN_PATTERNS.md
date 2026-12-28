# Heaven Design Patterns — Self-Hosting Edition

Découvertes issues de la session 2026-12-28 (Voie C du self-hosting).

## 1. Pattern Matching et Nombre de Constructeurs

### Règle
Un type ADT avec **6+ constructeurs** peut causer des conflits subtils de pattern matching.

### Solution
Séparer en types distincts à **1-2 constructeurs** chacun.

### Exemple

À ÉVITER — type unique avec 6 constructeurs :

    data MirInstr = 
        ConstMir Reg Int
      | BinopMir BinOp Reg Reg Reg
      | CallMir String Reg Reg Reg
      | JmpMir Label
      | JnzMir Reg Label Label
      | RetMir Reg

À PRÉFÉRER — types séparés :

    data ConstInstr = ConstInstr Reg Int
    data BinopInstr = BinopInstr BinOp Reg Reg Reg
    data JumpInstr = JmpInstr Label
    data RetInstr = RetInstr Reg

## 2. Concaténation de Chaînes

### Règle
Utiliser `string_concat` (pas `++`). Pour éviter les ambiguïtés de parsing, utiliser des helpers d'arité fixe.

    c2 a b = string_concat a b
    c3 a b c = string_concat (string_concat a b) c
    c4 a b c d = string_concat (string_concat (string_concat a b) c) d

## 3. Caractères Spéciaux dans les Strings

### Règle
Certains caractères littéraux (`{`, `}`) font planter le parser. Utiliser `@char_string` avec le code ASCII.

    get_open = @char_string 123   -- {
    get_close = @char_string 125  -- }
    get_nl = @char_string 10      -- \n
    get_sp = @char_string 32      -- space
    get_comma = @char_string 44   -- ,

## 4. Let-in Imbriqués

### Règle
Les `let ... in` imbriqués fonctionnent avec des constructions **simples** (entiers, strings), mais échouent avec des ADT complexes.

### Solution
Utiliser des constructions inline directes dans les tests, ou décomposer en plusieurs étapes.

À ÉVITER — let imbriqué avec ADT complexe :

    test "bad": let x = ComplexADT a b in (f x) == expected

À PRÉFÉRER — construction inline :

    test "good": (f (ComplexADT a b)) == expected

## 5. Composition Fonctionnelle

### Règle
Préférer la composition de fonctions avec extracteurs à un seul niveau de destructuration.

Extracteur à un niveau :

    get_label (JmpInstr lbl) = lbl
    get_label_name (Label name) = name

Composition directe :

    emit_jmp instr = c2 "jmp @" (get_label_name (get_label instr))
