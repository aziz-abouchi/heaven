# Specification Phase 3 : Constructeurs ADT (2026-12-31)

## Objectif
Ajouter le support des Types de Donnees Algebriques (ADT) avec constructeurs et leur emission QBE.

## 1. Representation Memoire (Tag + Payload Contigu)
Un constructeur est represente comme un bloc memoire alloue :
- Mot 0 : Tag de variante (entier, ex: 0 pour None, 1 pour Some)
- Mot 1+ : Payload (les valeurs associees)

Exemple QBE pour Some(42) :
  %ptr = alloc4 8
  storew 1, %ptr, 0
  storew 42, %ptr, 4

## 2. Nouveaux Types MIR
Ajout a l'union Instr :
- AllocInstr  : AllocInstr Reg Int
- StoreInstr  : StoreInstr Reg Reg Int
- LoadInstr   : LoadInstr Reg Reg Int

Note : Pour le pattern matching, nous reutilisons LoadInstr + IfInstr (Phase 2).

## 3. Monomorphisation
Les types polymorphes sont monomorphises au niveau du nom (ex: Option_Int).

## 4. Criteres de Validation
1. emit alloc
2. emit store
3. emit load
4. emit_fn with ADT

## 5. Prochaines etapes
Implementer les types, extracteurs et emissions dans mir_extended_v3.hvn.
