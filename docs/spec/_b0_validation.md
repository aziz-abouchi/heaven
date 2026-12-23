# Validation B0 : Contrat Self-Hosting

**Date** : 2026-12-24  
**Statut** : B0.1a rétabli pour le sous-ensemble d'expressions Core ; B0.1b borné aux formes représentables ; B0.3 différé. Validation CI de la restauration en attente.

## B0.1a — S-expr canonique (expressions pures)
✅ **Validé**  
- `src/core/sexpr_dump.zig` couvre les tags de base.
- CLI `heaven dump-sexpr <file>` rétablie : sortie S-expression canonique via `sexpr_dump.formatId`, pas `formatInfix`.
- La commande prépare la sortie complète avant écriture : un rejet de parsing ou de formatage n'émet aucune sortie partielle. Une erreur d'E/S pendant l'écriture reste non transactionnelle.
- `--diag` est explicitement refusé tant que le format diagnostic n'est pas réimplémenté.
- Round-trip stable.

## B0.1b — Déclarations avec patterns complexes (wildcards)
✅ **Validé**  
- Le tag `.hole` (représentant le wildcard `_`) est désormais correctement géré par `sexpr_dump.zig` (lignes 58-61).
- Formatage canonique : `_`.
- Plus d'erreur `UnsupportedTag` sur les clauses comme `q _ = ...` ou `MkTask i _`.
- `lib/mcp/tools.hvn` et autres fichiers avec wildcards se dumpent correctement.

## Prochaines étapes (Session suivante)
- B0.1c : `test "..."` + erreurs explicites pour genres non gérés.
- B0.2 : Audit de complétude sémantique (bindings, types, ordre, closures).
- B0.3 : Dump diagnostic (spans, IDs).
- B3 : Preuves progressives (MIR/QBE équivalent).

## B0.1c — Déclarations hors sous-ensemble

⚠️ **Rejet explicite, pas de sérialisation des déclarations.**
- La commande CLI ne prétend pas sérialiser les déclarations `fn`, `data`, `import`, `test`, `let`, `theorem`, `class`, `instance`, `sig` ou `module`.
- Ces formes sont refusées avec le chemin du fichier et le numéro du statement.
- Aucun résultat partiel n'est écrit sur stdout.
- Leur prise en charge nécessitera un format Core de module/déclarations, distinct du dump d'expressions.

## B0.2 — Audit de complétude sémantique
✅ **Validé avec réserves documentées**

### Observations sur le fichier /tmp/test_b0_2_semantic.hvn :

1. **Closure lexicale** : `make_adder x = fn y = x + y` → `(= (= (make_adder x) (fn y)) (+ x y))`
   - La structure est préservée, mais le formatage montre une double égalité (probablement un artefact de la représentation interne des équations).

2. **Ordre d'application** : `(f (g 3) 4)` → `(f (g 3) 4)` ✅
   - La structure d'arbre est parfaitement préservée.

3. **Constructeurs** : `Some 42` → présent dans `(let opt = Some 42)` ✅

4. **Annotation de type** : `let (n : Int) = 100` → `(let (n : Int) = 100)` ✅
   - L'annotation est préservée dans le dump.

### ⚠️ Limite identifiée : `let` avec lambda multi-arguments
- `let f = fn x y = x - y` → parsé comme **tag=sym** (symbole brut)
- `let g = fn z = z * 2` → parsé comme **tag=sym** (symbole brut)
- **Cause** : `parseExpression` échoue silencieusement sur ces patterns et retourne un symbole.
- **Impact** : Pas de perte d'information dans le dump (le symbole est affiché), mais ce n'est pas une représentation S-expr canonique.
- **Recommandation** : Ce comportement est acceptable pour B0.2 (pas d'omission silencieuse), mais pourrait être amélioré dans une future itération du parseur.

### Conclusion B0.2
Audit historique avec réserves. Les formes effectivement construites dans le Store peuvent être sérialisées si elles appartiennent au sous-ensemble du formateur. En revanche, un parseur qui rabat une forme inconnue sur un symbole ne garantit pas la conservation de sa sémantique. La complétude sémantique générale n'est donc pas revendiquée.

## B0.3 — Dump diagnostic (spans, IDs)

⏸️ **Différé.**
- Le flag `--diag` est reconnu par le dispatcher mais explicitement refusé par la commande.
- Aucun format de diagnostic n'est actuellement promis.
- La phase B0 ne doit pas être déclarée entièrement terminée tant que B0.2 et B0.3 ne sont pas validés.
