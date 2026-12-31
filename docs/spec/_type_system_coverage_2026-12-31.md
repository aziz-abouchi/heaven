# Matrice de couverture du système de types (audit du 2026-12-31)

## Objet et méthode

Cette matrice décrit les garanties observables dans le code audité à la révision
`2bfdb7151df7f5075c0e33def47aed479396badd` (branche de la PR #969).
Elle distingue la présence syntaxique, la représentation Core, l'inférence,
la vérification sémantique et les garanties formelles. Une syntaxe ou un
constructeur présent ne constitue pas une preuve de prise en charge.

Les statuts sont volontairement conservateurs :

- **PARTIEL** : une partie du chemin existe, mais la couverture complète n'est
  pas établie.
- **HM** : pris en charge dans le sous-ensemble Hindley–Milner décrit par
  `Infer`, sans prétendre couvrir les extensions dépendantes.
- **REFUS EXPLICITE** : le chemin renvoie une erreur plutôt que d'accepter
  silencieusement une construction non prise en charge.
- **NON ÉTABLI** : l'audit n'a pas trouvé de preuve suffisante. Ce statut ne
  signifie pas nécessairement que toute implémentation est absente.
- **NON IMPLÉMENTÉ** : le code audité expose explicitement une opération qui
  retourne `ExtensionNotLowered`.

## Matrice

| Famille | Syntaxe / Core | Inférence ou vérification observée | Statut |
|---|---|---|---|
| Entiers, flottants, booléens, chaînes, unité | Littéraux Core et types de base | `Infer` associe des types aux littéraux pris en charge | HM, couverture des chemins à compléter |
| Variables de type | Symboles `_tN` | Substitution, occurs-check, unification, généralisation, instanciation | HM |
| Fonctions simples | Applications et flèches `->` | Contraintes de domaine/codomaine et application curriée | HM, sous-ensemble |
| Fonctions d'ordre supérieur | Types fléchés composés | Variables de fonction contraintes en flèches | HM |
| Let polymorphe | Nœuds `bind` et schémas internes | Généralisation et instanciation locales | HM ; top-level persistant non couvert par TypeEnv |
| Récursion | Liaison récursive spécialisée | Liaison provisoire monomorphe puis unification | Partiel ; groupes mutuellement récursifs non établis |
| Listes | Constructeur `List`, symboles REPL `nil` / `cons` | Cas ciblés et schémas frais | Partiel |
| Tuples | Tag et constructeur Core | Certaines opérations de taille et représentation | Inférence HM générale non établie |
| Types algébriques / constructeurs | Tags et élaboration `data` / constructeurs | Vérification exhaustive et intégration HM non établies | Partiel / non établi |
| Sommes, `Option`, `Result` | Pas de couverture complète démontrée | Pas de règles générales démontrées | NON ÉTABLI |
| Types dépendants `Π`, `Σ`, vecteurs indexés | Tags et formes syntaxiques présents | `DependentChecker` retourne explicitement `ExtensionNotLowered` pour ses opérations auditées | NON IMPLÉMENTÉ |
| Univers | `TypeChecker` contient des helpers de niveau d'univers | Cohérence globale, cumulativité et absence de paradoxe non établies | PARTIEL |
| QTT / quantités | Quantités `0`, `1`, `ω`, `linear`, `erased` représentées | `LinearChecker` contrôle certains usages déclarés | PARTIEL |
| Effets | Pas de système complet identifié dans les chemins audités | Typage, handlers et lignes d'effets non établis | NON ÉTABLI |
| MPST / protocoles | Pas de représentation et vérificateur complets établis | Progression, dualité et conformité de session non établies | NON ÉTABLI |
| HoTT / types cubiques | Pas de noyau cubique complet établi | Composition, transport, conversion et égalité cubique non établis | NON ÉTABLI |

## Chemins de typage à ne pas confondre

### `core/types.zig::Infer`

C'est le chemin HM substantiel. Il prend en charge les opérations HM mentionnées
ci-dessus et refuse certaines formes Core hors de son domaine avec
`ExtensionNotLowered`. Il ne constitue pas un vérificateur dépendant.

### `TypeEnv.infer`

L'adaptateur construit un moteur HM par appel et importe les bindings externes
comme monomorphes. Il ne maintient pas un environnement de schémas HM
persistant entre plusieurs déclarations top-level.

### `compiler/typer.zig::Typer`

Ce chemin reste distinct de `Infer`. Son implémentation contient des types
arbitraires de substitution pour plusieurs littéraux, retourne des variables
fraîches pour plusieurs constructions sans contrainte HM, et traite un symbole
inconnu comme une variable fraîche. Son `unify` ne propage pas correctement
les erreurs de substitution. Il ne doit donc pas être présenté comme un
vérificateur de types sound ni comme équivalent à `Infer`. Son intégration
dans `heaven check` et le LSP doit être auditée et remplacée ou unifiée.

### `core/elab.zig::TypeChecker`

Ce chemin contient des règles et helpers pour certains types de base et
constructions dépendantes. La présence de ces helpers n'établit pas à elle
seule la complétude du calcul des types, la conversion définitionnelle ou la
soundness du système.

## Priorités de mise en œuvre

1. **Unifier les points d'entrée** : définir une API de vérification commune
   pour CLI, REPL, LSP et compilation, sans conserver des inférences
   permissives concurrentes.
2. **Formaliser le sous-ensemble HM** : préciser les formes Core admises,
   leurs règles, leurs erreurs et les propriétés testées.
3. **Définir le noyau dépendant** : syntaxe et Core canoniques de `Π`, `Σ`,
   univers, familles indexées, conversion définitionnelle et éliminateurs.
4. **Intégrer QTT correctement** : annoter les binders et vérifier les
   multiplicités à travers substitution, closures, continuations et transferts.
5. **Ajouter les types algébriques** : constructeurs, élimination, exhaustivité
   des motifs, clauses inaccessibles et récursion.
6. **Traiter effets et MPST** : définir d'abord les jugements et invariants,
   puis les implémentations et tests.
7. **Préparer HoTT cubique** : ne pas assimiler un type d'égalité nominal à
   une théorie cubique ; définir composition, transport, conversion et
   règles computationnelles.

## Critères d'acceptation

Une famille de types ne pourra être déclarée « couverte » que si le dossier
associe au minimum :

- grammaire et élaboration validées ;
- représentation Core spécifiée et validée ;
- règles de formation, introduction, élimination et conversion ;
- tests positifs et négatifs, y compris termes mal formés ;
- tests de substitution, shadowing, récursion et interactions QTT lorsque
  pertinentes ;
- vérification différentielle indépendante lorsque deux implémentations
  existent ;
- preuve formelle pour toute revendication de soundness ou de normalisation.

Les tests établissent des comportements observés, pas à eux seuls la
soundness mathématique. Les statuts « prouvé », « validé par différentiel »,
« testé » et « cru » doivent rester distincts.

## Limites de cet audit

Cet inventaire est une photographie ciblée des chemins `expr.zig`,
`types.zig`, `elab.zig` et `compiler/typer.zig`. Il ne prétend pas démontrer
l'absence d'une implémentation dans chaque module du dépôt. Les lignes
« NON ÉTABLI » exigent une recherche transversale avant toute conclusion
définitive.
