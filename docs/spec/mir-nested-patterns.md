# Motifs constructeurs imbriqués dans le MIR

**Date de révision :** 2026-12-25  
**Statut :** Implémenté dans le sous-ensemble décrit ci-dessous  
**Version :** contrat MIR, révision 2026-12-25

## Portée réelle

Le MIR sait abaisser les motifs variables, les littéraux scalaires et les constructeurs n-aires imbriqués. Cette prise en charge est conditionnée par l'éligibilité de la fonction : elle ne signifie pas que toute définition acceptée par l'interpréteur est nécessairement compilable vers chaque backend.

La vérification est effectuée par `MirFunction.patternEligible`, appelée depuis `multiClauseEligible`. La limite actuelle porte sur la profondeur des constructeurs imbriqués : huit niveaux au maximum. Les variables et littéraux feuilles ne consomment pas un niveau supplémentaire.

Au-delà de cette limite, la fonction sort du sous-ensemble précompilable MIR. Ce n'est pas une erreur de typage du langage nommée `PatternTooDeep` : il ne faut donc pas présenter ce nom comme une garantie de diagnostic utilisateur.

## Ordre et sûreté des tests

Pour une clause, `desugarClauses` construit une condition booléenne puis un unique branchement vers le corps ou la clause suivante.

L'ordre actuel est :

1. Tests des motifs scalaires de premier niveau.
2. Pour chaque motif constructeur : validation du pointeur, puis du tag si le constructeur est tagué.
3. Tests des champs scalaires et validation récursive des constructeurs imbriqués. Un champ n'est lu qu'après validation de son constructeur propriétaire.
4. Évaluation de la garde, si elle existe.
5. Exécution du corps si tous les tests et la garde réussissent ; sinon poursuite avec la clause suivante.

Les liaisons de champs sont introduites dans la garde et dans le corps après que les tests structurels correspondants ont établi leur sûreté. Les clauses restent ordonnées : la première clause dont le motif et la garde réussissent gagne.

## Gardes et précompilation

Les gardes ne sont pas globalement exclues du MIR :

- une clause unique gardée avec paramètres peut emprunter le chemin direct avec désucrage ;
- les fonctions multi-clauses de même arité passent par `multiClauseEligible`, et leurs gardes sont abaissées par `desugarClauses` ;
- les définitions de plusieurs arités restent hors du sous-ensemble multi-clauses ;
- le chemin atteignable exclut encore une clause unique gardée sans paramètre, afin de ne pas perdre sa garde dans le traitement zéro-argument.

Une garde fausse fait poursuivre la sélection avec la clause suivante. Il est interdit de la déplacer avant les tests de son motif, de l'évaluer plusieurs fois ou de l'évaluer pour une clause dont le motif ne correspond pas.

## Implémentation

Les points d'entrée et fonctions de référence sont :

- `src/core/mir.zig` : `multiClauseEligible`, `patternEligible`, `naryCtorPatternAt`, `appendCtorPatternTests`, `wrapCtorFieldBinds`, `desugarClauses`.
- `src/core/mir/compile.zig` : `needsDesugar`, précompilation et sélection des fonctions atteignables.

## Tests de référence

- `tests/diff/65-deep-nested-pattern.hvn` : constructeurs imbriqués.
- `tests/diff/66-cons-pattern.hvn` : motif de liste / constructeur tagless.
- `tests/diff/67-pair-pattern.hvn` : motif de paire.
- `tests/diff/22-guards.hvn` : gardes successives et poursuite après échec.
- `tests/diff/33-guard-ctor.hvn` : garde après motif constructeur, puis clause de repli sur le même motif.
- `tests/diff/82-single-guard.hvn` et `83-single-guard-multi-param.hvn` : régressions des clauses uniques gardées.
- `tests/diff/24-many-clauses.hvn` : grand nombre de clauses avec gardes.
- `tests/diff/25-many-adt-clauses.hvn` : dispatch sur plusieurs constructeurs ADT.

Ces fixtures documentent des cas précis ; elles ne constituent pas une preuve d'exhaustivité du langage ni une preuve formelle de préservation sémantique.

## Évolution : dispatch partagé

L'implémentation actuelle est une cascade ordonnée de clauses. Elle évite déjà la duplication exponentielle de la continuation : chaque clause produit une condition et un branchement, et le reste de la chaîne n'est référencé qu'une fois.

La prochaine optimisation envisagée est une représentation intermédiaire de décision (decision plan / DAG) qui mutualise les tests structurels identiques entre clauses **contiguës**. Cette optimisation n'est pas encore implémentée.

Contraintes non négociables pour cette évolution :

- préserver strictement l'ordre source et la règle first-match ;
- ne jamais déplacer une garde à travers une clause ;
- ne jamais dupliquer ni supprimer l'évaluation d'une garde ;
- ne charger un champ qu'après validation du pointeur et du tag de son propriétaire ;
- ne partager que des tests structurels dont la pureté et l'absence d'effet observable sont établies ;
- conserver un chemin de repli vers la cascade actuelle tant que le plan partagé n'est pas prouvé équivalent et testé différentiellement.

Les motifs dépendants d'Idris 2 demanderont ensuite des tests d'indices et des contraintes de types, avec transport ou preuve d'égalité explicite. Les messages Erlang demanderont un protocole de sélection de messages qui respecte les effets de boîte aux lettres et la sémantique de réception. Ces deux extensions réutiliseront des principes de décision, mais ne doivent pas être simulées par le matcher actuel.
