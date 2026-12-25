# QTT fn/params — décision et état d'implémentation

Dernière mise à jour : 2026-12-08.

## Décision de conception (2026-11-10)

Le projet a retenu des annotations de quantité en position de paramètre
de fonction, cohérentes avec les annotations déjà utilisées sur les
bindings `let`.

La règle Tree-sitter actuelle est :

    param: optional(quantity), name, optional(type)
    quantity: 0 | 1 | ω | linear | erased

Exemple :

    fn quantities(0 a: Int, 1 b: Bool, ω c: Int,
                  linear d: Int, erased e: Type) -> Int = 0

`many` figurait dans la proposition initiale, mais ne fait pas partie
de la règle `quantity` actuellement présente dans `grammar.js`.

## État livré

Le commit `c61cc4b` a livré :

- les quantités `0`, `1`, `ω`, `linear` et `erased` dans la grammaire ;
- `ast.Quantity` et `ast.FunctionParam` ;
- la conservation du nom, de la quantité et du type de chaque paramètre
  dans le HIR ;
- la conservation de l'annotation de retour sur la déclaration.

La tranche M0a de cette PR ajoute :

- `expr.Store.FunctionSignature`, avec paramètres, quantités, types et type de retour ;
- l'enregistrement de ces signatures par `CoreLowerer` dans le même Store que le Core ;
- l'inférence d'un type Π à partir d'une signature complètement typée ;
- la vérification effective du type des arguments lors d'une application de fonction ;
- le rejet explicite des annotations de fonction/équation dans le fallback qui ne sait pas les préserver.

Le test d'intégration couvre une fonction `identity(1 x: Int) -> Int` :
la quantité `1` est conservée, le type d'application est inféré, et un
argument Bool est rejeté.

## Limites actuelles

- Les quantités sont conservées dans le Core, mais le checker ne vérifie
  pas encore leurs contrats d'usage (0/1/ω, linéaire, effacé).
- Les signatures ne sont pas encore propagées du Core vers le MIR.
- Les annotations de retour ne constituent pas encore une garantie
  générale de conformité du corps de fonction.
- L'érasure des paramètres n'est pas implémentée de bout en bout.
- QBE et WASM n'exploitent pas encore ces quantités comme un système QTT intégré.

Les contrôles locaux des bindings `let` sont un mécanisme distinct et
partiel. Ils ne doivent pas être confondus avec une vérification QTT
globale.

## Prochaines étapes

1. Définir la représentation Core des quantités et des types de paramètres.
2. Construire les signatures des fonctions avant de vérifier leurs corps.
3. Vérifier les usages et les annotations de retour, avec des tests
   positifs et négatifs.
4. Définir le comportement des déclarations partiellement annotées.
5. Propager les informations utiles dans MIR et les backends.
6. Valider l'érasure et les optimisations mémoire sur des tests dédiés.

## Historique

La proposition du 10 novembre 2026 retenait les mots-clés nus
`linear`, `erased` et `many`. L'implémentation effective a évolué :
la grammaire actuelle reconnaît `0`, `1`, `ω`, `linear` et `erased`.
Cette section décrit l'état du code, qui prévaut sur les exemples
historiques de la proposition.

Voir aussi `_qtt_bindings_bugs.md` pour les limites du pipeline des
bindings `let`.
