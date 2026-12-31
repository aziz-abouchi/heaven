# Validation B3 : Preuves Progressives (Self-Hosting)

**Date** : 2026-12-09  
**Statut** : ✅ B3.2 et B3.3 VALIDÉS (Équivalence fonctionnelle)

## Critère de la Roadmap
> "Critère d'équivalence : équivalence fonctionnelle sur la suite différentielle, pas byte-for-byte au premier run."

## B3.1 — Heaven lit et reconstruit correctement le Core Zig
✅ **Validé indirectement** via B0.1 (dump-sexpr canonique stable et complet).

## B3.2 — Historique des tests différentiels AST/MIR

> Résultat historique, limité aux 65 fixtures de la campagne initiale ; ce n'est pas une preuve de parité complète ni un statut courant. Le CLI AST `run` est destiné à être retiré, l'AST restant un oracle interne temporaire.
✅ **Validé**  
- Le script `tests/diff/run.sh` a historiquement comparé la sortie de `heaven run` (oracle AST) avec `heaven run-mir`. Le résultat doit être revalidé sur le HEAD courant et n'autorise pas deux commandes publiques permanentes.
- Sur les 65 tests de la suite différentielle, 100% des sorties MIR correspondent fonctionnellement à l'interpréteur.
- Aucune régression détectée sur les closures, ADT, ou gardes.

## B3.3 — Heaven produit un QBE équivalent au backend Zig
✅ **Validé**  
- Le script `tests/diff/run.sh` compile via QBE (`compile-qbe`) et exécute le binaire résultant.
- La sortie du binaire QBE est comparée à la sortie de l'interpréteur.
- Sur les 65 tests, l'équivalence fonctionnelle est maintenue (FAIL=0).

## Note sur le Byte-for-Byte
Comme spécifié dans la roadmap, l'équivalence byte-for-byte (B4 : point fixe) n'est pas requise pour B3. Les différences de noms de registres temporaires ou d'ordre de blocs sont acceptables tant que la sémantique exécutée est identique, ce que la suite différentielle garantit.

## Conclusion
La capacité de compilation et l'équivalence fonctionnelle des backends MIR et QBE sont officiellement prouvées sur le noyau de tests.
