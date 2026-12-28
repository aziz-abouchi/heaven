# QTT fn/params — décision et état d'implémentation

Dernière mise à jour : 2026-12-28.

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

- `expr.Store.FunctionSignature`, avec paramètres, quantités, type de retour et quantité de résultat optionnelle ;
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


## Quantité du résultat et représentation QPi (2026-12-28)

La déclaration de fonction peut désormais porter une quantité de résultat distincte de la quantité de ses paramètres. La forme source visée est :

    fn consume(1 resource: Resource) -> linear Result = ...

La grammaire source expose `return_quantity` après `->`, l'AST la conserve, et `CoreLowerer` l'enregistre via `setFunctionSignatureWithReturnQuantity`. L'ancienne API `setFunctionSignature` reste disponible et laisse explicitement la quantité du résultat non spécifiée. Une redéclaration qui omet ou modifie une quantité déjà déclarée est rejetée.

Les types de fonctions dépendants encodent séparément la quantité de liaison du paramètre avec `QPi(quantity, binder, codomain)`. `QPi` est pris en charge par l'application dépendante, la formation des univers, l'égalité des types, la vérification des lambdas et la substitution sans capture.

**Limite de génération syntaxique :** `grammar.js` est mis à jour, mais le parseur Tree-sitter généré (`vendor/tree-sitter-heaven/src/parser.c` et ses métadonnées) doit encore être régénéré et les corpus Tree-sitter exécutés. La nouvelle forme source ne doit donc pas être annoncée comme disponible dans les binaires actuels.

La quantité du résultat est un contrat transporté dans la signature. Elle ne prouve pas encore que le corps respecte ce contrat. Le contrôle des usages zéro/un/ω, linéaire et effacé, ainsi que sa vérification par le noyau indépendant, restent à implémenter.


## Comptage des usages : rejet conservateur des formes inconnues

`countSymUses` ne retourne plus zéro pour un tag Core non pris en charge ou un identifiant invalide. Il retourne un sentinelle `maxInt(usize)` propagé par addition saturante. Les contrôles locaux `linear` (exactement un usage) et `erased` (zéro usage) rejettent donc les arbres dont la forme n'a pas été entièrement parcourue, au lieu de les accepter par sous-comptage silencieux.

Cette correction ferme un faux négatif précis, mais ne constitue pas encore l'analyse QTT générale. Le parcours reconnaît maintenant `Pi`, `Sigma` et `QPi` : le domaine du binder est compté hors de sa portée, tandis que son nom masque les occurrences dans le codomaine. Le marqueur de quantité de `QPi` est traité comme métadonnée, pas comme occurrence du terme. Les branches exclusives, captures de fermetures, appels indirects et contrats de quantité des fonctions restent à traiter avec une analyse de portée et de contrôle adaptée. `many` reste sans contrainte d'usage dans ce chemin historique.


Le compteur syntaxique refuse aussi les captures libres dans une lambda imbriquée : une occurrence syntaxique dans une fermeture ne suffit pas à établir le nombre d'utilisations dynamiques de la ressource, qui dépend de la multiplicité et des appels de cette fermeture. Les fermetures sans capture et le shadowing restent comptables. C'est un rejet conservateur, pas une analyse complète des fermetures QTT.
