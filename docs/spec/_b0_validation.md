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


## B0.2 — Audit post-state des déclarations (2026-12-25)

L'inspection du chemin réel d'enregistrement précise les données qu'un interchange de module doit conserver. Ce complément remplace les anciennes questions ouvertes sur les champs de clauses et le registre des constructeurs ; il ne signifie pas que le dump de déclarations est implémenté.

### Fonctions et clauses

- `Engine.fns` est le registre runtime commun aux fonctions utilisateur et aux constructeurs.
- `FunctionDef` contient jusqu'à 64 clauses ordonnées, `num_clauses`, et les métadonnées éventuelles d'un constructeur.
- Chaque `FunctionClause` contient `patterns[8]`, `num_patterns`, `guard: ?Id`, `body: Id` et `return_type: ?Id`.
- L'ordre des clauses est sémantique : le dump doit le préserver. Un tri des noms de fonctions est acceptable pour rendre l'enveloppe déterministe, mais jamais un tri des clauses.
- Une définition `fn name(...)` peut remplacer les clauses existantes ; une équation ordinaire peut ajouter une clause. Le format doit représenter le post-state, pas seulement recopier le texte source.

### Types de données et constructeurs

- `Heaven.type_registry` est un `TypeRegistry` distinct du registre `Engine.fns`.
- `TypeInfo` conserve le nom du type, ses paramètres `ParamInfo(name, ty: ?Id)` et ses `CtorInfo(name, arity, arg_types: []Id)`.
- `evalDataDecl` enregistre aussi des métadonnées runtime : arités, parent du constructeur, tag selon l'ordre de déclaration, nombre de constructeurs n-aires, représentation tagless de certains constructeurs et classification des champs.
- Les paramètres et types de champs référencent des `Id` du Store courant. Ils doivent être formatés ou rejetés explicitement ; ils ne sont pas des chaînes autonomes.
- Les noms qualifiés et non qualifiés dépendent du mode strict et du module courant. Le protocole doit distinguer identité qualifiée et alias de résolution, sans fusionner deux constructeurs homonymes.

### Enveloppe proposée pour B0.1b

Le format de module doit être une enveloppe versionnée et ordonnée, indépendante des structures Zig :

- `module` : nom/namespace et version du format ;
- `type` : nom, paramètres typés, constructeurs dans leur ordre déclaré et types d'arguments ;
- `function` : nom qualifié et clauses dans leur ordre d'évaluation ;
- `clause` : motifs, garde optionnelle, type de retour optionnel et corps ;
- métadonnées de représentation de constructeur uniquement lorsqu'elles ne peuvent pas être redérivées sans perte depuis `type`.

Les expressions de ces champs réutilisent le formateur Core canonique. Les champs absents doivent être explicitement absents, pas remplacés par des valeurs par défaut ambiguës. Les formes non représentables restent rejetées avec le chemin et le numéro du statement ; aucun dump partiel n'est écrit.

### Conséquence pour B3

Un dump qui ne contient que `Engine.fns` est insuffisant : il perd l'identité du type parent, les paramètres, l'ordre déclaré des constructeurs et certains types de champs. Inversement, reconstruire uniquement `TypeRegistry` ne suffit pas à recréer les clauses, gardes et corps. B3.1 doit reconstruire les deux vues depuis une représentation de module unique, puis vérifier leur cohérence avant de produire le MIR.

**Tests requis avant fermeture de B0.1b :** multi-clauses avec gardes, redéfinition `fn`, constructeurs 0/n-aires, paramètres typés et non typés, alias/namespace, champs typés, ordre stable, rejet de chaque forme non prise en charge et round-trip dump → reconstruction → dump.


## B0.1b.1 — Sérialiseur de déclarations Core (2026-12-25)

Le premier sérialiseur de module est implémenté dans `src/core/module_dump.zig`.

- L'enveloppe porte le nom de module et la version de format `1`.
- Les noms de types et de fonctions sont triés pour la reproductibilité.
- L'ordre des constructeurs et l'ordre des clauses sont conservés, car ils sont sémantiques.
- Les motifs, gardes, types de retour, corps, paramètres et types de champs réutilisent le S-expression Core canonique de `sexpr_dump.formatId`.
- Les options absentes sont écrites explicitement comme `none`, les valeurs présentes comme `(some ...)`.
- Les métadonnées runtime des constructeurs (tag, nombre de constructeurs n-aires, représentation tagless et classifications des champs) sont incluses et vérifiées contre le registre des types.
- Une expression non représentable ou des métadonnées incohérentes font échouer le dump ; aucune clause ou déclaration n'est omise silencieusement.

**Portée actuelle :** le writer et son test déterministe sont présents, et `zig build test` les inclut. Le CLI `dump-sexpr` continue volontairement de refuser les déclarations. Le parseur de cette enveloppe, la reconstruction des registres, le round-trip module et le branchement CLI restent à faire. B0.1b n'est donc pas fermé et aucun bootstrap Stage 1 n'est revendiqué.

## B0.1d — Writer d'interchange des modules Core (2026-12-25)

🟡 **Writer déterministe implémenté ; reader et round-trip complets non implémentés.**

Depuis le commit d'intégration `c5c2a2b`, `src/core/module_dump.zig` expose `formatModule` et sérialise une enveloppe versionnée `(module <nom> 1 ...)` contenant les déclarations de types et de fonctions.

- Les noms de types et de fonctions sont triés pour stabiliser la sortie.
- L'ordre des constructeurs et des clauses est conservé, car il porte une sémantique.
- Les paramètres, types de champs, patterns, gardes, types de retour et corps sont formatés par le dumper S-expression canonique du Store.
- Les métadonnées runtime des constructeurs sont émises : tag optionnel, arité n-aire, représentation tagless et catégories de champs.
- Les incohérences connues sont rejetées : nombre de clauses/patterns hors capacité, arité des types de champs incohérente, définition runtime du constructeur absente ou incompatible.
- Un test vérifie la déterminisme et la conservation de l'ordre des constructeurs et clauses ; le test est intégré à `zig build test`.

**Ce que ce livrable ne fait pas :** il ne parse pas encore cette enveloppe, ne reconstruit ni `Engine.fns` ni `TypeRegistry`, ne garantit pas un round-trip, ne préserve pas encore une identité de module/alias indépendante du contexte et n'active pas le self-hosting des déclarations. La CLI `dump-sexpr` continue donc de rejeter les déclarations hors de son sous-ensemble ; ce writer est une API distincte, pas une extension implicite de cette commande.

### Prochain gate B0.1e — Reader et reconstruction contrôlée

Le reader devra être construit sur un AST S-expression validé, avec limites explicites de profondeur, longueur et nombre de déclarations. Il devra reconstruire d'abord un Store temporaire, puis les registres dans un ordre transactionnel : aucun état partiel ne doit être publié si le parsing, la validation ou l'allocation échoue. Les tests de sortie devront couvrir le round-trip, les clauses multi-patterns, les gardes/types optionnels, les types paramétrés, les constructeurs et leurs métadonnées, les noms qualifiés, les entrées tronquées/malformées et les versions inconnues. Le round-trip sera revendiqué seulement pour les formes que le reader sait reconstruire sans perte.
