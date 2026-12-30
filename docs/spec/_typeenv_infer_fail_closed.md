# TypeEnv.infer : délégation au moteur HM

## Problème observé

`TypeEnv.infer` ignorait son environnement, son Store et l'identifiant
d'expression, puis retournait systématiquement `"Int"`. Le résultat n'était
relié à aucune analyse.

## Implémentation

L'API délègue maintenant à `Infer`, le moteur HM déjà présent dans
`core/types.zig` :

1. Crée un moteur HM pour le Store et l'allocateur du TypeEnv.
2. Importe les bindings existants comme types monomorphes.
3. Infère l'expression avec `Infer.typeOf`.
4. Résout et formate le type avec `Infer.typeStr`.

Les constructions `let` rencontrées dans l'expression continuent d'utiliser
la généralisation et l'instanciation HM de `Infer`.

## Contrat et limites

- Le résultat est une chaîne allouée par l'allocateur du TypeEnv. L'appelant
  en possède la mémoire et doit la libérer.
- Les bindings importés sont monomorphes : cette API ne transporte pas de
  schémas polymorphes depuis un TypeEnv externe.
- Les variables de type fraîches évitent désormais les noms déjà internés dans
  le Store. Sans cette vérification, un moteur recréé avec un compteur local
  réinitialisé à zéro pouvait confondre sa première variable `_t0` avec une
  variable libre importée depuis le TypeEnv, imposant une égalité de types
  qui n'était pas justifiée.
- Le compteur des variables fraîches est borné : avant un débordement de
  `u32`, l'inférence renvoie `TypeVariableExhausted` plutôt que de recycler
  un identifiant de variable. Un test force cette frontière.
- Les expressions Core non prises en charge par `Infer` continuent de
  retourner une erreur explicite.
- Un identifiant Core invalide, y compris `expr.NULL`, renvoie
  `InvalidExprId`. Il n'est plus assimilé à un trou de type inconnu :
  l'absence de nœud est une erreur structurelle, pas une incertitude
  d'inférence. Un test couvre `expr.NULL` et un ID hors bornes.
- Un identifiant non résolu renvoie `UnboundVariable`. Il ne doit pas être
  confondu avec un trou ou une evar explicitement inconnue, qui conservent
  leur type exploratoire `?`. Le comportement permissif précédent masquait
  les fautes de nommage et pouvait faire passer une expression invalide.
- Cette délégation implémente l'inférence HM prise en charge par le moteur,
  pas le typage dépendant, Pi/Sigma ni les vecteurs indexés.
- Aucun gain de performance n'est revendiqué : le moteur est créé par appel.
  Une réutilisation persistante nécessiterait un contrat d'invalidation et
  de propriété du Store.

## Représentation canonique des variables HM

Les noms internes `_tN` reflètent l'historique de création des variables dans
un moteur `Infer`. Ils ne constituent pas une identité sémantique et ne doivent
pas rendre le résultat observable dépendant des inférences antérieures.
`Infer.typeStr` renumérote donc les variables libres par première occurrence
dans le type rendu. Deux types alpha-équivalents ont ainsi une représentation
textuelle stable, par exemple `_t2 -> _t2` devient `_t0 -> _t0`.

Un test infère deux fois la même lambda identité dans un même moteur et vérifie
que les deux rendus sont identiques. Le test des variables libres importées
vérifie séparément que la variable du paramètre et celle de l'environnement
restent distinctes après canonicalisation.

## Validation

Tests ajoutés pour un littéral entier, un binding monomorphe et la propagation
d'un désaccord de types arithmétiques. La CI sur le HEAD exact reste requise.

## Portée des déclarations

Les nœuds Core `.bind` sont traités par `Infer.typeOf` avec la
généralisation HM locale et la restauration du schéma après le corps.
Cela couvre les bindings représentés dans l'expression inférée.

En revanche, `TypeEnv.infer` crée un moteur HM neuf à chaque appel.
Il importe les entrées de `TypeEnv` comme types monomorphes et ne conserve
pas un environnement de module entre plusieurs appels. Il n'existe pas encore
d'API dédiée d'enregistrement incrémental des déclarations top-level ni de
prise en charge des groupes récursifs top-level. Le branchement de
`heaven check` et du LSP reste à réaliser.

## Frontière d'erreurs du rendu

L'ajout de variantes à l'ensemble d'erreurs HM a révélé une frontière trop étroite
dans `Heaven.evalTypeExpr` : `Infer.typeStr` pouvait propager
des erreurs que `HeavenError` ne déclarait pas. Le rendu est maintenant
encapsulé comme diagnostic textuel `type error: ...`, selon le même
contrat que les erreurs renvoyées par `Infer.typeOf`. L'erreur
d'allocation reste propagée par le formatage.

Cette correction concerne la compilation WASM freestanding, qui échouait
explicitement à `src/core/heaven_expr.zig:4600` sur l'incompatibilité
des ensembles d'erreurs. La nouvelle exécution CI du HEAD exact doit confirmer
la correction.


## Enregistrement persistant des déclarations top-level

La nouvelle API `Infer.registerTopLevelBinding(binding_id)` traite explicitement
un nœud de déclaration `.bind` produit par `Store.bind`. Ce nœud contient
la valeur dans son premier enfant et un corps `Unit` par défaut dans le second.
Il ne faut donc pas l'inférer comme un `let` lexical ordinaire : cela ne
retournerait que le type du corps.

L'API :
1. installe provisoirement une variable de type monomorphe sous le nom déclaré ;
2. infère la valeur et unifie son type avec cette variable ;
3. restaure l'ancien schéma, puis généralise le type résolu ;
4. enregistre le schéma généralisé dans le moteur HM persistant.

Le placeholder monomorphe permet l'auto-référence d'une déclaration pendant
l'inférence de sa propre valeur. Les déclarations doivent toutefois être
enregistrées dans l'ordre source. Les groupes top-level mutuellement récursifs,
les pré-déclarations de signatures et les environnements de module incrémentaux
avec invalidation de dépendances ne sont pas encore pris en charge.

Quatre tests couvrent la généralisation/instanciation d'une identité à `Int`
et `Bool`, le rejet d'une application avec un argument incompatible,
l'auto-référence directe et le rejet des identifiants invalides / nœuds non-`bind`.

Cette tranche fournit l'API nécessaire à un environnement HM persistant ;
elle ne branche pas encore le moteur sur `Typer`, `heaven check` ou le LSP.
Aucune amélioration de performance n'est revendiquée.


## Branchement du moteur HM dans le contrôle de fichiers et le LSP

Le passage suivant branche désormais le moteur HM persistant sur les racines
produites par `Bridge.buildFile` :

- `Typer.checkRoots(roots)` crée un moteur HM par passe de vérification ;
- les racines top-level `.bind` sont enregistrées dans l'ordre source par
  `registerTopLevelBinding` ;
- les racines `.apply` (expressions/appels) sont inférées dans le même
  environnement ;
- les symboles marqueurs émis pour les déclarations de types, effets, acteurs,
  signatures et preuves sont ignorés par l'inférence de valeurs ;
- les erreurs HM sont converties en diagnostics localisés avec codes stables
  `E2001` (symbole non lié), `E2002` (incompatibilité), `E2003`
  (arité), `E2004` (ID Core invalide) et `E2099` (autre erreur HM) ;
- `heaven check` et les diagnostics LSP appellent désormais `checkRoots`
  au lieu de parcourir tous les nœuds du Store avec le Typer legacy.

Les noms de builtins sont centralisés dans `Scope.builtin_names`. En attendant
des signatures natives explicites, ils sont injectés dans HM avec le type
permissif `?`. Par conséquent, cette tranche détecte les erreurs sur les
fonctions définies dans le fichier, mais **ne vérifie pas encore les types des
appels aux builtins**. Les imports/modules et les signatures d'API externes ne
sont pas encore résolus par ce moteur.

Deux tests ciblent le parcours intégré : rejet d'un appel de fonction top-level
avec un argument incompatible, et diagnostic d'un symbole non déclaré.
L'ancien `Typer.checkAll` demeure présent pour compatibilité avec ses tests,
mais n'est plus utilisé par `heaven check` ni par le LSP.

La CI exacte de cette branche reste requise avant de qualifier le branchement
de validé.


## Diagnostic des déclarations sans initialiseur

Le pont syntaxique actuel construit un nœud `.bind` dont la valeur vaut
`expr.NULL` lorsqu'une déclaration `var` ne possède pas d'initialiseur.
Ce cas est distinct d'un identifiant Core hors bornes : le moteur HM le
signale désormais comme `UninitializedBinding`, traduit en diagnostic
`E2005`. Le pont ne conserve pas encore de type explicite exploitable pour
ces déclarations ; aucune inférence implicite n'est inventée. La prise en
charge de déclarations mutables non initialisées nécessite une règle de
typage et une représentation de leur annotation explicites.


## Signatures natives vérifiées

Le passage HM de `Typer.checkRoots` ne traite plus les trois primitives
booléennes suivantes comme des types inconnus :

- `not : Bool -> Bool`
- `and : Bool -> Bool -> Bool`
- `or : Bool -> Bool -> Bool`

Les flèches sont curryfiées dans Core. Les tests vérifient les applications
valides et le rejet d'arguments `Int` à la place de `Bool` (diagnostic E2002).
Cette liste est volontairement minimale : les autres noms de `Scope.builtin_names`
restent associés à `?` tant que leur contrat d'arité, de types d'entrée et de
type de sortie n'est pas relié à une signature native faisant autorité. Une
signature absente n'est pas remplacée par une supposition.

## Import des signatures Core dans HM

`Typer.checkRoots` importe désormais les entrées complètes de
`Store.function_signatures` dans l'environnement HM. Une signature n'est
importée que si son type de résultat et le type de chacun de ses paramètres
sont présents. Une signature partielle est ignorée plutôt que complétée par
un type inventé. La construction de la flèche HM est curryfiée de droite à
gauche.

Les quantités QTT restent conservées dans `FunctionSignature`, mais cette
étape ne les vérifie pas et ne les réduit pas à une multiplicité implicite :
elle ne projette que les types paramètre/résultat nécessaires à l'inférence
HM. Les signatures Core explicites priment sur les contrats booléens de
secours de `Typer`. Un test déclare une fonction native `Bool -> Bool`,
vérifie l'appel avec `Bool` et attend E2002 pour un argument `Int`.

Le test négatif couvre également une signature partielle (paramètre sans type) : elle n'est pas importée, et l'appel correspondant reste non lié (E2001). L'absence d'information de type ne devient donc pas un contrat permissif implicite.

Une signature Core déclarée mais partielle masque également le placeholder permissif éventuellement injecté pour un builtin de même nom. Ainsi, `print` avec un paramètre sans type n'est pas accepté comme `?` : son contrat incomplet retire le binding HM et l'appel produit E2001. Une API explicitement déclarée mais insuffisamment spécifiée ne bénéficie donc pas du fallback réservé aux natives sans déclaration.
