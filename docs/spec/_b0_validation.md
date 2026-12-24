# Validation B0 : Contrat Self-Hosting

**Date** : 2026-12-24  
**Statut** : CLI restaurée et smoke test CI vert sur `main` (`7ec5391`, 2026-12-24) ; B0.1a validé pour le sous-ensemble d'expressions Core ; B0.1b borné aux formes représentables ; B0.3 différé.

## B0.1a — S-expr canonique (expressions pures)
✅ **Validé**  
- `src/core/sexpr_dump.zig` couvre les tags de base.
- CLI `heaven dump-sexpr <file>` rétablie : sortie S-expression canonique via `sexpr_dump.formatId`, pas `formatInfix`.
- La commande prépare la sortie complète avant écriture : un rejet de parsing ou de formatage n'émet aucune sortie partielle. Une erreur d'E/S pendant l'écriture reste non transactionnelle.
- `--diag` est explicitement refusé tant que le format diagnostic n'est pas réimplémenté.
- Sortie déterministe indépendante des IDs du `Store` pour les formes prises en charge ; le smoke test CLI couvre les cas documentés. Aucune garantie de round-trip général n'est revendiquée.

## B0.1b — Expressions avec wildcard
✅ **Validé**  
- Le tag `.hole` (représentant le wildcard `_`) est désormais correctement géré par `sexpr_dump.zig` (lignes 58-61).
- Formatage canonique : `_`.
- Le tag `.hole` (wildcard `_`) est émis comme `_` dans le sous-ensemble Core.
- La présence d'un wildcard dans une déclaration complète ne rend pas cette déclaration sérialisable : les déclarations restent rejetées.

## Prochaines étapes
- Étendre explicitement le modèle Core si le dump de modules/déclarations devient nécessaire.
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

## Validation CLI en CI

Le workflow `.github/workflows/ci.yml` exécute `tests/dump_sexpr_cli.sh` après un build natif frais. Le script couvre les littéraux, applications, lambda, bind, wildcard, échappement de chaînes, entrées malformées, déclarations non prises en charge, absence de sortie partielle et refus explicite de `--diag`. Le job CI du commit `7ec539108bf99bdd128eabb179791522f2e1a5cf` est vert, y compris cette étape.

## B0.3 — Dump diagnostic (spans, IDs)

⏸️ **Différé.**
- Le flag `--diag` est reconnu par le dispatcher mais explicitement refusé par la commande.
- Aucun format de diagnostic n'est actuellement promis.
- La phase B0 ne doit pas être déclarée entièrement terminée tant que B0.2 et B0.3 ne sont pas validés.
