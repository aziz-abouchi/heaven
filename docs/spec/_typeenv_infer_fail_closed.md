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


## Compatibilité du chemin `:type` du REPL

La CI du premier HEAD de cette tranche a révélé que fermer les symboles
inconnus exposait des lacunes de l'environnement du REPL. Les corrections
suivantes conservent le refus des identifiants réellement inconnus :

- `nil` et `cons` reçoivent des types polymorphes frais à chaque occurrence :
  `nil : List a` et `cons : a -> List a -> List a`.
- `:type ()` reconnaît la syntaxe de l'unité, que le parseur S-expression
  représente différemment du nœud Core `unitLit`.
- Pour une fonction REPL enregistrée à clause unique, non gardée, dont
  tous les motifs sont des symboles distincts, `:type f` reconstruit une
  lambda Core et la passe au moteur HM. Les clauses multiples, les gardes,
  les motifs destructurants, les motifs répétés et la vérification
  d'exhaustivité ne sont pas couverts par cette projection.

Ces comportements sont des compatibilités ciblées du REPL, pas un prétexte
pour réintroduire un type inconnu permissif. La nouvelle CI doit valider les
doctests des deux chapitres concernés et les suites complètes.


## Format des constructeurs de types appliqués

Le test des constructeurs de liste a révélé que `Store.apply` stocke le
calle dans le premier emplacement de `span_a`, en plus de `node.payload`.
Le formateur HM omettait cet emplacement pour les flèches mais pas pour les
autres constructeurs ; `List Int` était donc affiché `List(...)`. Le
formateur saute maintenant le slot du callee et rend chaque argument de
constructeur dans l'ordre. Cela corrige aussi le rendu des constructeurs
paramétrés à plusieurs arguments. La sémantique d'inférence et le type inféré
ne sont pas modifiés par cette correction.


## Syntaxe de l'unité : parenthèses vides

La vérification CI des commandes de type du REPL a exposé une divergence
entre la syntaxe source et le parseur Core : le chemin parenthésé envoyait
le contenu vide de `()` vers `parseSExpr`. Ce chemin pouvait produire un
symbole vide, ensuite rejeté correctement par HM comme `UnboundVariable`.

Le parseur reconnaît maintenant le contenu parenthésé vide après retrait
des espaces horizontaux et produit directement `Store.unitLit()`. Le test
`ExprParser parses empty parentheses as the unit literal` vérifie le tag
Core `.lit` et la variante de littéral `.unit`.

Cette correction ne rend pas les symboles inconnus permissifs et ne modifie
pas le contrat de `Infer.typeOf`. Elle ne prouve pas à elle seule que tous
les chemins de parsing de l'unité (syntaxe native, S-expression, REPL et
imports) sont équivalents ; ces chemins doivent rester couverts séparément.

## Validation du correctif du parseur

Le commit `8b236a438c317280f4f1473f74184d25e95be855` contient le test
direct du parseur. Le workflow CI associé à ce commit a été annulé pendant
les mises à jour successives de la branche. Le contrôle de liens du livre
a réussi, mais aucune réussite de la suite Zig n'est revendiquée ici.
Une nouvelle exécution CI sur un HEAD stable est requise.

## Projection contrôlée d'une équation REPL vers une lambda HM

Le chemin `:type` consultait auparavant seulement le parseur d'expressions.
Une définition stockée dans `engine.fns` n'était donc pas visible par le
moteur HM créé pour la requête : `:type inc` échouait alors que
`inc x = x + 1` avait été enregistrée.

Le correctif recherche d'abord une définition REPL de même nom. Il ne la
projette en lambda Core que si elle contient exactement une clause, sans
garde, avec au moins un motif, et si chaque motif est un symbole distinct.
Le corps est abaissé avant la construction de la lambda. Le moteur HM infère
ensuite cette lambda avec ses règles habituelles.

Tests ajoutés :
- `evalTypeExpr infers a registered single-clause REPL function` vérifie
  `inc x = x + 1` puis `:type inc = Int -> Int`.
- `evalTypeExpr does not project multi-clause REPL functions` vérifie que
  deux équations ne sont pas silencieusement réduites à la première.

Cette projection est volontairement limitée. Elle ne constitue ni une
représentation persistante de l'environnement REPL, ni une inférence HM
complète sur les clauses. Elle ne vérifie pas l'exhaustivité, les gardes,
les motifs structurants, les annotations de retour ou la récursion mutuelle.
Aucun résultat de CI n'est revendiqué avant validation du HEAD exact.

## Inférence récursive d'une clause REPL simple

La projection précédente échouait encore si le corps appelait la fonction
elle-même : le moteur HM local ne connaissait aucun symbole de fonction
avant d'inférer la lambda. Le correctif ajoute
`Infer.typeOfRecursiveBinding(name, id)` :

1. créer une variable de type provisoire fraîche ;
2. installer temporairement un schéma monomorphe (aucune variable quantifiée)
   sous le nom de la fonction ;
3. inférer la lambda, les appels récursifs réutilisant cette même variable ;
4. unifier le type provisoire avec le type inféré ;
5. résoudre le type et restaurer le schéma antérieur, y compris en cas
   d'erreur.

Le test `evalTypeExpr infers self-recursive registered functions
monomorphically` utilise `sumdown n = n + sumdown (n - 1)` et attend
`Int -> Int`.

Cette opération ne généralise pas une fonction récursive pendant l'inférence
de son propre corps, conformément à la restriction HM usuelle. Elle ne
couvre pas encore les groupes mutuellement récursifs, les fonctions à
plusieurs clauses, les gardes ni les motifs destructurants. La validation
reste conditionnée à la CI du HEAD exact.


## Borne explicite de la projection des clauses REPL

La reconstruction temporaire d'une lambda utilise un tampon local de huit
noms de paramètres. Sans garde sur `num_patterns`, une définition REPL à
neuf paramètres pouvait indexer ce tampon hors limites avant l'inférence.
Les deux points d'entrée qui effectuent cette projection
(`Heaven.evalTypeExpr` et `commands.meta.typeOf`) refusent désormais la
projection lorsque le nombre de motifs dépasse huit. Le chemin retombe alors
sur l'inférence ordinaire, qui produit un diagnostic pour le nom de fonction
non importé au lieu de risquer un accès mémoire invalide.

Un test enregistre une fonction à neuf paramètres puis vérifie que
`:type many` renvoie un diagnostic sans déclencher de dépassement de tampon.
Cette limite est une restriction de compatibilité du chemin REPL, pas une
limite du langage ou de son arité générale. Une future projection dynamique
pourra supprimer cette borne avec une allocation contrôlée et une gestion
d'échec explicite.


## Projection REPL dimensionnée par l'arité

La reconstruction temporaire d'une lambda utilisait un tableau fixe de huit
noms. Cette limite n'appartenait ni à la syntaxe des fonctions ni à la
représentation des clauses. Les deux points d'entrée
(`Heaven.evalTypeExpr` et `commands.meta.typeOf`) allouent maintenant un
tableau de paramètres dimensionné à partir de l'arité réelle, puis le libèrent
déterministement. Avant de parcourir les motifs, ils vérifient que l'arité
annoncée ne dépasse pas la capacité du tableau de motifs. Chaque identifiant
de motif est contrôlé, et les paramètres répétés restent non projetables.

Le test de régression infère une fonction à neuf paramètres et attend une
flèche à neuf domaines. Cette évolution retire une limite artificielle sans
prétendre étendre la capacité structurelle maximale des clauses.


## Alignement de l'arité du moteur REPL

La CI du HEAD précédent a révélé que le pont HM acceptait neuf paramètres,
mais que `Engine.FunctionDef.addClause` rejetait encore toute clause de plus
de huit motifs. Le défaut était donc situé dans le stockage et les tampons
d'exécution du moteur REPL, pas dans la projection HM.

La capacité inline des clauses et les tampons associés à l'application,
aux bindings rapides et aux appels terminaux sont maintenant portés à
16 paramètres. Le test `addClause - 9 patterns are retained without
truncation` vérifie la conservation des neuf identifiants ; un second test
vérifie l'acceptation de 16 et le rejet explicite de 17.

Un test moteur supplémentaire appelle réellement une fonction à neuf paramètres et vérifie que le neuvième argument est lié au bon motif et retourné. Il complète le test structurel d'absence de troncature de `FunctionClause` : l'acceptation par `addClause` seule ne suffisait pas à prouver le chemin d'exécution. Un second test exerce le chemin d'exécution à la limite de 16 paramètres et vérifie la liaison du seizième argument. Le rejet de 17 reste vérifié au niveau de `addClause`. Le pré-réservement des bindings de l'environnement d'appel utilise désormais l'arité réelle de l'appel, plutôt qu'une réserve fixe de 16 entrées. Cela évite de sur-réserver systématiquement les appels de faible arité ; les motifs destructurants peuvent toujours déclencher une croissance supplémentaire pendant le matching. Cet ajustement est une réduction de capacité réservée attendue, pas un gain mesuré.\n\nLe choix de 16 maintient un stockage borné et sans allocation supplémentaire
dans le chemin d'appel, au prix d'une augmentation de la taille des structures
de clauses et des tampons de pile. Ce n'est pas une arité illimitée : les
fonctions au-delà de 16 paramètres restent rejetées par `ArityTooHigh`.
Une représentation compacte à stockage dynamique devra être comparée avant
d'être retenue. La CI du nouveau HEAD reste nécessaire pour valider la
compilation et l'ensemble des chemins d'exécution.

### Alignement des buffers de clauses dans les chemins de définition

Le passage de la capacité de motifs des clauses de 8 à 16 doit être cohérent
dans tous les constructeurs de `FunctionDef`, pas seulement dans
`Engine.addClause`. Deux chemins de définition dans
`src/core/commands/defs.zig` initialisaient encore `patterns` avec un
tableau de 8 éléments. Le build WASM échouait donc à la compilation avec une
incompatibilité de type `[16]u32` / `[8]u32`.

Les deux initialisateurs utilisent maintenant 16 éléments, en cohérence avec
la limite explicite de l'Engine. Cette correction ne rend pas l'arité illimitée :
les appels de plus de 16 motifs doivent continuer à être rejetés explicitement.
La CI a révélé cette incohérence lors du build `wasm32-freestanding` ; le
correctif doit être revalidé sur le HEAD exact avant toute fusion.

### Source unique de la limite d'arité des motifs

La limite de 16 motifs est maintenant exposée par
`engine_expr.MAX_FUNCTION_PATTERN_ARITY`. Le type de
`FunctionClause.patterns`, la validation de `FunctionDef.addClause` et les
deux initialisateurs de `defs.zig` partagent cette constante. Cela évite
qu'une future modification de capacité mette à jour le stockage sans mettre
à jour les constructeurs de définitions, défaut précisément détecté par le
build WASM précédent.

Les buffers locaux de l'évaluateur, du chemin TCO, des bindings de motifs
et des tests de frontière utilisent également cette constante. Les autres
buffers sans lien avec l'arité des motifs ne sont pas concernés.
Aucun gain de performance n'est revendiqué.

### Rejet explicite des appels au-delà de la borne

Un test de frontière couvre maintenant les deux entrées d'évaluation :
`Engine.evalFunction` et `evalMagic`. Avec 17 arguments, chacune doit
renvoyer `ArityMismatch` lorsque la borne commune vaut 16. Le test construit
ses tableaux à partir de `MAX_FUNCTION_PATTERN_ARITY`, afin que la condition
testée reste liée au contrat partagé plutôt qu'à deux nombres indépendants.

Cette vérification couvre le rejet en entrée ; elle ne démontre pas à elle
seule l'absence de tout chemin de troncature dans les autres backends ou
interfaces.

### Alignement du parseur de définitions

L'audit a trouvé une seconde borne indépendante dans
`src/core/commands/defs.zig` : le chemin de déclaration des fonctions
refusait plus de huit motifs et utilisait un tableau local de huit identifiants,
alors que le moteur accepte seize motifs. Le garde et le tableau utilisent
maintenant `engine_expr.MAX_FUNCTION_PATTERN_ARITY`.

Le contrôle de source confirme que la collecte, la copie dans
`FunctionClause.patterns` et le rendu de confirmation opèrent après ce garde.
La validation de bout en bout par une commande REPL à neuf puis seize
paramètres reste à ajouter/exécuter ; ce changement n'est pas déclaré testé.

### Régression de bout en bout sur les déclarations REPL

Le test unitaire du moteur ne suffisait pas à couvrir la limite historique
présente dans `evalFnDef`. Un script d'intégration
`tests/repl_arity.sh` exerce maintenant le chemin CLI complet :
déclaration et appel d'une fonction à 9 paramètres, déclaration et appel à
16 paramètres, puis rejet explicite d'une déclaration à 17 paramètres.

Le script est exécuté dans le job `build-and-test`, après les tests de
garde de fuite. Il vérifie les valeurs retournées pour les deux arités
acceptées et le diagnostic `too many patterns` pour la troisième. Ce test
doit encore être exécuté par la CI du HEAD exact ; sa publication ne vaut pas
preuve de réussite.

### Alignement de l'analyse scalaire MIR

Le chemin `MirFunction.callScalarSrc` utilisait encore un plafond littéral de
huit arguments pour décider si une fonction utilisateur pouvait être analysée
comme appel scalaire. Cette garde ne changeait pas la sémantique : au-delà de
huit, l'analyse retournait `ScalarSrc.unknown` et abandonnait cette
spécialisation. Elle empêchait toutefois l'analyse des fonctions désormais
admises à 9–16 motifs.

La garde utilise maintenant `engine_mod.MAX_FUNCTION_PATTERN_ARITY`.
Le buffer local d'environnements scalaires est déjà de capacité 16 et les
motifs simples y sont ajoutés sous garde de capacité. Il s'agit d'un
élargissement de l'analyse statique, pas d'une preuve de gain de performance.
Aucun benchmark MIR/QBE apparié n'a encore mesuré son effet.

### Frontière WASM : rejet au lieu de troncature

Le parseur de définitions exposé par `heavenEval` dans
`src/vessel/wasm_entry.zig` utilisait un tableau de huit motifs et
interrompait silencieusement la collecte après huit tokens. Une déclaration
plus longue pouvait donc être annoncée comme enregistrée avec une liste de
motifs tronquée. Le chemin WASM utilise maintenant
`engine_expr.MAX_FUNCTION_PATTERN_ARITY` et renvoie explicitement
`too many patterns` dès le dix-septième motif.

Les erreurs d'allocation de création des identifiants de motifs ne sont plus
converties en identifiant nul : elles renvoient `allocation error`. Cette
correction évite de poursuivre la construction avec un identifiant synthétique
en cas d'échec mémoire.

À ce stade, le chemin WASM enregistre effectivement les clauses via
`Heaven.registerClause`. Cette intégration doit encore être validée par la
compilation de la cible freestanding et un test d'exécution des exports dans
le runtime navigateur.

Un test statique dédié, `tests/wasm_definition_arity_contract.js`, verrouille
l'utilisation de la constante commune, le rejet avant dépassement du buffer
et l'absence des deux anciens comportements dangereux (arrêt silencieux à
huit et conversion d'une erreur d'allocation en identifiant nul). Il est
exécuté dans le job `static-contracts`. Ce test vérifie le contrat source ;
la compilation WASM et les tests d'intégration restent les validations
d'exécution nécessaires.

### Enregistrement réel des clauses dans le chemin WASM

L'audit a révélé que `heavenFnDef` construisait les motifs et le corps,
mais que l'appel au registre était commenté. Le message final annonçait
néanmoins une clause « registered ». Le chemin utilise maintenant
`Heaven.registerClause`, qui applique la propriété mémoire de la clé et
les contrôles de capacité du registre. Les erreurs d'enregistrement sont
rendues explicites. Le chemin des définitions sans paramètres conserve
l'insertion dans l'environnement, mais ne masque plus une erreur de
`Env.put`.

Le test statique WASM exige désormais l'appel réel à `registerClause` et
interdit le stub commenté ainsi que l'absorption silencieuse de l'erreur
d'insertion. Ce test ne remplace pas un test WASM d'exécution : il reste à
compiler la cible freestanding et à exercer les exports dans le runtime
navigateur pour établir la validation de bout en bout.


## Frontière d'entrée WASM : validation des longueurs et offsets

### Problème observé

Plusieurs exports WASM construisaient directement des tranches dans le buffer global de 4096 octets à partir de longueurs et offsets fournis par l'appelant JavaScript. Les chemins concernés incluaient l'évaluation, le typage, l'import d'expressions, les définitions, les réécritures et le dispatch. Les additions d'offset et de longueur pouvaient aussi déborder avant la construction de la tranche.

### Correction

- Ajout de `checkedInputRange(offset, length)`, qui valide par soustraction (`length <= buffer.len - offset`) avant de construire la tranche.
- Ajout de `checkedInput(length)` pour les entrées commençant à zéro.
- Application du contrôle aux seize exports à longueur unique, à `heavenDefine`, `heavenRewrite` et à `dispatch`.
- Les entrées invalides retournent un code d'erreur et un diagnostic court au lieu de tenter une lecture hors limites.

### Choix et limites

La validation est centralisée afin d'éviter des variantes locales du calcul de bornes. Elle ne valide pas les pointeurs arbitraires passés par d'autres exports, notamment les fonctions qui reçoivent directement un pointeur WASM externe. Ces interfaces nécessitent un contrat distinct sur la mémoire linéaire et la durée de vie du pointeur.

Aucun gain de performance n'est revendiqué. Le contrôle ajoute une comparaison de bornes à chaque entrée et évite les paniques causés par des longueurs hors capacité.

### Validation

Le test statique `tests/wasm_input_bounds_contract.js` vérifie la présence du helper, son invariant sans débordement, et son usage sur les exports identifiés. Il est exécuté par le job `static-contracts`. La compilation Zig/WASM et les tests d'exécution restent nécessaires ; le test statique ne prouve pas l'absence de toute vulnérabilité mémoire.


## Buffer de payload réseau WASM : allocation bornée

### Problème observé

`get_payload_buffer(size)` avançait un offset dans un buffer statique de 1 Mio en calculant `payload_offset + size`. Une addition non vérifiée pouvait déborder, et une demande supérieure à la capacité pouvait conduire à retourner un pointeur ne couvrant pas la plage demandée. Une demande de taille nulle pouvait également retourner un pointeur à la position courante, potentiellement un pointeur one-past-end.

### Correction

- Les demandes de taille nulle ou supérieures à la capacité retournent `0`.
- Le test de capacité utilise `size > payload_buffer.len - payload_offset`, après validation de l'offset.
- Le retour à l'offset zéro se fait avant la construction du pointeur.
- L'offset n'est avancé qu'après validation de la demande.

### Contrat et limites

Le buffer reste un allocateur circulaire rudimentaire : lorsqu'il manque de place, l'offset repart au début. Cette correction ne fournit ni réservation concurrente, ni détection de chevauchement avec un payload encore utilisé, ni libération individuelle. Les appelants doivent donc respecter la durée de vie actuelle du protocole.

### Validation

Le test statique `tests/wasm_input_bounds_contract.js` vérifie le rejet des tailles nulles et supérieures à la capacité, l'utilisation du contrôle par soustraction et l'absence de l'addition non vérifiée. Aucune mesure de performance n'est revendiquée.


## Pointeurs externes WASM : plafonds de longueur et remplacement de réponse

### Problèmes observés

- `send_work_steal_response` ignorait `peer_id_len`, lisait systématiquement 16 octets et pouvait allouer une réponse de taille arbitraire.
- Une nouvelle réponse remplaçait `pending_response` sans libérer l'ancienne allocation.
- `restore_egraph_state` acceptait une longueur sans plafond alors que la sérialisation locale est produite dans un buffer fixe de 64 Kio.
- Les chemins de messages réseau et de complétion acceptaient des longueurs sans plafond local.

### Corrections

- La réponse work-steal exige un identifiant d'au moins 16 octets et un payload non vide ne dépassant pas 1 Mio.
- Le nouveau payload est copié avant le remplacement ; l'ancienne réponse en attente est libérée après la copie réussie.
- La restauration refuse les snapshots inférieurs à 8 octets ou supérieurs à 64 Kio avant de construire la tranche.
- Les messages réseau sont plafonnés à 1 Mio ; les préfixes de complétion et les entrées de `wasm_entry_process_input` sont plafonnés à 4096 octets.

### Limites de sécurité

Ces contrôles bornent les longueurs, mais ne démontrent pas que les pointeurs fournis par JavaScript appartiennent à la mémoire linéaire WASM ni que leur plage est encore valide. Cette propriété doit être garantie par les wrappers JS ou par une API recevant des offsets dans une mémoire connue. Le format de restauration n'est pas encore validé transactionnellement : des données malformées peuvent encore provoquer une restauration partielle. Ces deux points restent ouverts.

### Validation

Le test statique `tests/wasm_input_bounds_contract.js` vérifie les plafonds, la vérification de longueur de l'identifiant et la libération de l'ancienne réponse. Il ne remplace ni les tests adversariaux WASM ni une validation complète du format sérialisé.


### Compléments de gestion des buffers

Les deux boucles de traitement réseau (`process_network_messages` et `tick_swarm`) appliquent désormais le même plafond de 1 Mio avant de former une tranche à partir du pointeur retourné par le bridge JavaScript. Le remplacement de `serialized_state` libère également le snapshot précédent après allocation et copie réussies du nouveau snapshot.

Ces changements évitent une divergence entre les deux boucles et une fuite lors de snapshots successifs. Ils ne valident toujours pas l'appartenance des pointeurs à la mémoire linéaire WASM. Le test statique vérifie que les deux boucles appliquent le plafond et que l'ancien snapshot est libéré.


## Restauration EGraph transactionnelle

### Problème

L'ancienne restauration ajoutait directement les nœuds et classes aux structures globales au fil de la lecture. Une troncature ou un échec d'allocation pouvait donc laisser un état partiel. Les erreurs de lecture internes étaient parfois ignorées, et les identifiants de nœuds n'étaient pas validés.

### Contrat ajouté

1. Refuser les snapshots hors de l'intervalle 8 à 65536 octets.
2. Lire les nœuds dans un tableau temporaire, en rejetant les tags qui ne correspondent pas à l'énumération Tag.
3. Borner les nombres de nœuds et de classes par les octets restant avant toute réservation de capacité.
4. Lire chaque membre de classe et rejeter tout identifiant supérieur ou égal au nombre de nœuds du snapshot.
5. Refuser les octets résiduels après la dernière classe.
6. Réserver les capacités des deux structures globales avant de modifier leur longueur, puis transférer les tableaux temporaires sans nouvelle allocation.

La restauration ne modifie donc pas les longueurs globales si le parsing, la validation ou les réservations échouent. Les allocations temporaires sont libérées sur les sorties anticipées ; après transfert, les classes temporaires cèdent explicitement la propriété de leurs buffers.

### Limites

Ce format restaure les nœuds et les classes, mais ne reconstruit pas les index dérivés de l'EGraph (union-find, node-to-class, hash-consing). La cohérence fonctionnelle complète après restauration reste donc à établir. La validation des tags et des références de classe ne constitue pas une validation sémantique complète de chaque nœud. Les pointeurs entrants restent soumis au contrat du wrapper JS.

### Validation

Le test statique vérifie la conversion contrôlée des tags, les bornes des références, les réservations préalables, le transfert sans allocation et le rejet des octets résiduels. La compilation Zig/WASM et les tests d'exécution sur snapshots valides/malformés restent nécessaires avant de déclarer ce changement validé.


### Export du snapshot : conversions de compteurs

Le producteur du snapshot vérifie désormais que le nombre de nœuds, le nombre de classes et le nombre de membres de chaque classe sont représentables sur 32 bits avant les conversions de type. Cela évite qu'une conversion entière déclenche un trap avant que le writer puisse retourner son échec.

Le buffer de sortie reste plafonné à 64 Kio : un snapshot qui ne tient pas dans ce format retourne toujours le pointeur nul. Aucun changement de format ni gain de performance n'est revendiqué. Le test statique vérifie les trois préconditions.


### Prévalidation de la taille à l'export EGraph

Avant d'écrire le snapshot, l'exporteur calcule sa taille encodée avec des additions et multiplications vérifiées : en-têtes, nœuds (9 octets chacun), en-têtes de classes et membres (4 octets chacun). Si le calcul déborde ou si la taille dépasse le buffer fixe de 64 Kio, l'export retourne le pointeur nul avant toute sérialisation.

Cela évite de parcourir et d'écrire un préfixe voué à être rejeté par le writer. Le contrôle ne change pas le format et ne constitue pas une mesure de gain de performance. Le test statique vérifie les calculs et la limite.


### Test unitaire du calcul de taille

Le calcul exact de la taille v1 est extrait dans checkedEgraphSnapshotSize, avec checkedAddEgraphClassSize pour chaque classe. Le parcours des classes reste direct, sans tableau temporaire de compteurs ni limite artificielle sur leur nombre. Deux tests Zig couvrent la taille exacte et les débordements arithmétiques. Le contrat statique vérifie que l'exporteur utilise ce calcul et que les tests unitaires sont présents.

Ces tests sont ajoutés au code mais leur exécution doit être confirmée par la CI du HEAD exact.


### Correction du contrat statique des exports snapshot

Le test statique délimitait le corps des exports au premier `}` rencontré, qui pouvait être celui d'une boucle interne. Il inspecte maintenant le corps complet jusqu'au prochain export pour `get_egraph_state_ptr` et `restore_egraph_state`. Cette correction évite les faux négatifs dus à une extraction tronquée du code source. Elle ne modifie pas le format binaire ni le comportement runtime.


### Compatibilité ESM du contrat WASM

La CI exécute les scripts JavaScript en contexte ESM (Node.js 22). Le contrat `wasm_input_bounds_contract.js` utilisait encore `require`, ce qui provoquait un échec avant toute assertion. Les imports sont remplacés par les imports ESM natifs (`node:assert/strict` et `node:fs`). Le défaut était dans le harnais de test, pas dans l'export WASM. La validation doit être rejouée sur le HEAD contenant cette correction.


### Restauration EGraph v1 limitée à un état vierge

Le format v1 encode des identifiants de nœuds relatifs au Store sérialisé, mais la restauration ne reconstruit pas encore le pool, l'interner ni les index dérivés de l'EGraph. L'ancien comportement ajoutait les nœuds et classes à l'état courant : après une première construction, les IDs de membres pouvaient alors désigner d'autres nœuds et les index existants devenaient incohérents. La restauration v1 refuse désormais tout état cible dont le Store ou les classes ne sont pas vides. Cette politique fail-closed évite une corruption silencieuse, au prix d'une restauration uniquement sur une instance fraîche. Elle ne constitue pas une garantie de round-trip complet. Une future version devra restaurer/remplacer atomiquement le Store complet et reconstruire `UnionFind`, `node_to_class` et `hashcons` avant d'autoriser la restauration sur un graphe existant. Le contrat statique vérifie cette précondition ; la validation d'exécution reste à confirmer par la CI du HEAD exact.


### Précondition complète d'état vierge pour la restauration EGraph v1

La précondition de restauration ne se limite pas aux tableaux `Store.nodes` et `EGraph.classes`. Le Store peut déjà contenir des spans (`pool`), des littéraux, des signatures ou des symboles internés ; l'EGraph peut déjà contenir des parents/rangs UnionFind, des entrées `node_to_class`, des buckets `hashcons` ou des preuves. Restaurer un snapshot v1 dans un tel état serait dangereux même si les deux tableaux principaux étaient vides. La garde vérifie désormais toutes ces structures avant de lire le snapshot. Le contrat statique vérifie chacune des composantes. Cette restriction reste une protection conservatrice, pas une restauration complète : le format v1 omet toujours les données nécessaires à un round-trip général.


### Export EGraph v1 sans perte silencieuse

Le format v1 encode les champs scalaires des nœuds et les listes de membres des classes, mais n'encode pas les tables latérales du Store, les spans source, ni les index de l'EGraph (union-find, correspondance nœud-classe, hash-consing et preuves). Une exportation suivie d'une restauration pouvait donc produire un état incomplet sans signaler la perte.

Le nouvel helper `isEgraphSnapshotV1Representable` refuse l'export dès que le Store contient un nœud, ou si l'une des structures latérales du Store ou de l'EGraph est non vide. Le rejet de tout Store non vide rend inutile un contrôle distinct des spans dans v1. `get_egraph_state_ptr` renvoie alors `0` au lieu de publier un snapshot partiel. Les tests couvrent les nœuds, les tables pool/littéraux/interner, une classe EGraph et l'état UnionFind ; un contrat statique vérifie l'ensemble des structures omises.

Cette restriction est volontairement conservatrice : elle réduit les états exportables du format v1, mais ne prétend pas rendre v1 complet. La restauration v1 ne reconstruit toujours pas les index EGraph. Un futur format devra sérialiser les données nécessaires et reconstruire/valider les index avant de revendiquer un round-trip sémantique. Aucun gain de performance n'est revendiqué. La compilation et les tests runtime du HEAD exact restent requis.


### Restriction supplémentaire : nœuds exclus du snapshot v1

L'audit du schéma `Node` montre que le couple `tag/payload/aux` ne suffit pas à reconstruire les nœuds de manière générale : les tags `lit` et `sym` dépendent notamment des tables de littéraux et de symboles, absentes du format v1. Les spans seuls ne constituent donc pas le seul problème.

La garde `isEgraphSnapshotV1Representable` refuse désormais tout Store contenant au moins un nœud. Le format v1 ne peut ainsi exporter que l'état vide compatible avec ses champs réellement sérialisés. Un test Zig vérifie explicitement le rejet d'un nœud `unit_lit`, et le contrat statique vérifie cette nouvelle condition.

Cette décision réduit fortement l'utilité de v1, mais évite de qualifier de restaurable un Store dont les références ne peuvent pas être résolues. Le travail utile est désormais un format v2 versionné qui encode les tables et spans, valide les références et reconstruit les index EGraph. Aucun round-trip non vide n'est revendiqué pour v1.


## En-tête versionné du snapshot EGraph v1

Le framing binaire commence désormais par un en-tête fixe de huit octets : magic `HEGS`, version `1` et flags réservés à zéro. Les deux compteurs suivent cet en-tête. Le lecteur rejette un magic inconnu, une version non prise en charge ou des flags non nuls avant d'allouer les structures temporaires. La taille minimale passe de 8 à 16 octets et le pré-calcul de taille inclut l'en-tête.

Cette évolution ne rend pas le contenu v1 plus expressif : l'export reste limité à l'état vide compatible. Elle établit toutefois une frontière de version explicite afin qu'un futur format complet ne soit pas interprété comme une séquence de compteurs v1. Le contrat statique vérifie l'émission et la validation de chaque champ d'en-tête.

Validation : source et contrat statique ajoutés ; compilation Zig et exécution CI du HEAD exact restent requises. Aucun gain de performance n'est revendiqué.


## Restauration v1 strictement limitée

L'audit du chemin de restauration a révélé une asymétrie : l'export v1 refuse tout Store ou EGraph non vide, mais l'ancien lecteur acceptait des compteurs et ajoutait des nœuds/classes sans reconstruire `uf`, `node_to_class` ni `hashcons`. Un snapshot non vide pouvait donc créer un état incohérent que le writer lui-même ne pouvait pas produire.

Le lecteur v1 est maintenant strictement symétrique avec l'export : taille exactement égale à 16 octets, en-tête valide, compteurs `store_count == 0` et `class_count == 0`, aucune donnée résiduelle. Les snapshots non vides sont rejetés avant toute allocation ou mutation globale. Un test Zig couvre les quatre combinaisons de compteurs vides/non vides ; le contrat statique vérifie l'absence de chemin d'ajout ou d'allocation dans le lecteur.

Cette restriction est intentionnelle jusqu'à l'implémentation d'un format v2 qui sérialise les tables du Store et reconstruit tous les index EGraph. La restauration v1 ne prétend donc plus accepter des données qu'elle ne sait pas rendre cohérentes.


## Décodeur v1 testable indépendamment

La validation du framing a été extraite dans `isValidEmptyEgraphSnapshotV1`, une fonction pure qui reçoit une tranche d'octets. La restauration WASM délègue à ce décodeur après contrôle de l'état global. Les tests Zig vérifient explicitement : snapshot vide valide, magic incorrect, version inconnue, flags non nuls, compteurs Store/EGraph non nuls, troncature et octet final surnuméraire.

Cette extraction rend le contrat binaire testable sans dépendre de l'état global du runtime. Elle ne constitue pas encore un test de round-trip du runtime WASM ni un fuzzing du protocole. Les tests et la compilation restent à confirmer par la CI sur le HEAD exact.


## Corrections issues de la CI du HEAD 9651e50a

La CI du HEAD précédent a révélé deux défauts précis, désormais corrigés :

- `ensureTotalCapacity` attend la taille de capacité du HashMap en `u32`. L'arité est déjà bornée par `MAX_FUNCTION_PATTERN_ARITY` (16) ; la conversion explicite de `current_args_len` en `u32` intervient donc après ce contrôle et aligne le calcul sur l'API Zig 0.15.2.
- Le contrat JavaScript sur l'allocateur WASM cherchait toute occurrence textuelle de `payload_offset + size`. Il rejetait donc aussi le commentaire explicatif et l'incrément final, qui ne sont pas le contrôle de borne. L'assertion cible désormais la forme dangereuse dans une condition `if`, tout en conservant la vérification du contrôle par soustraction.

La première CI du HEAD `9651e50a` a échoué sur ces deux points. Les corrections sont commitées séparément ; une nouvelle CI sur le HEAD combiné est nécessaire avant toute conclusion de validation. Aucun résultat de compilation ou de test post-correction n'est encore revendiqué.


## Compteur des variables HM fraîches

Le compteur des metavariables de `Infer` est un `u32`. Son incrément est maintenant vérifié par `std.math.add` avant toute mutation. En cas de dépassement, `freshTypeVar` renvoie `StoreCapacityExceeded` au lieu de réutiliser un nom `_tN` déjà attribué. Le compteur n'est avancé qu'après la création réussie du symbole dans le `Store`, ce qui évite également de consommer un identifiant lorsque cette allocation échoue.

Le test de régression force le compteur à `maxInt(u32)` et vérifie le rejet, l'absence de mutation du compteur et l'absence d'ajout au `Store`. Cette protection est locale au compteur HM ; elle ne constitue pas une preuve globale contre tous les dépassements de capacité du `Store`.


### Évitement des collisions de noms de metavariables

Le contrôle du débordement ne suffit pas si le `Store` contient déjà un symbole utilisateur nommé `_tN`. Comme l'interner retourne l'identifiant existant pour un nom déjà interné, `freshTypeVar` doit aussi éviter toute collision textuelle. Il avance donc le candidat jusqu'au premier nom `_tN` absent de l'interner, avec incrément vérifié à chaque étape. Le compteur n'est mis à jour qu'après l'insertion réussie.

Un test pré-internant `_t0` vérifie que la première variable fraîche est `_t1`, avec un identifiant distinct. Cette stratégie évite les collisions avec tous les symboles déjà internés dans le `Store` au moment de l'allocation ; elle ne protège pas contre une mutation externe ultérieure qui injecterait directement des noms réservés dans les structures internes.


### Les holes ne satisfont pas silencieusement les contraintes HM

Un hole/evar explicite conserve un type exploratoire `?` lorsqu'il est inféré isolément. En revanche, `Infer.unify` ne peut pas traiter `?` comme un joker : accepter `? = Int` ou `? = Bool` sans diagnostic permettrait à une expression incomplète de satisfaire une contrainte concrète et de produire un résultat présenté à tort comme vérifié.

La nouvelle erreur `IncompleteType` est levée dans les deux ordres d'unification lorsqu'un côté est `?`. Le contrôle précède le raccourci d'identité : même `? = ?` reste incomplet et ne valide pas une contrainte. Le hole reste donc inspectable isolément, mais ne constitue pas une preuve de compatibilité dans une contrainte HM. Test de régression : unification de `?` avec `Int`, dans les deux sens. L'application d'un callee `?` à un argument concret renvoie également `IncompleteType` au lieu de produire un type de résultat inconnu présenté comme une inférence réussie.

Limite : cette politique fail-closed peut interrompre des inférences interactives qui souhaitent propager des contraintes autour d'un hole. Une future API d'édition devra représenter explicitement un résultat partiel (contraintes résiduelles et statut incomplet), au lieu de réutiliser le succès HM ordinaire.


### `resolveDeep` sans croissance inutile du Store

`Store.apply` ajoute un nouveau nœud et une nouvelle plage à chaque appel. Or `Infer.resolveDeep` reconstruisait auparavant toute application même lorsque la substitution ne modifiait ni le callee ni aucun argument. Les inférences répétées pouvaient donc accumuler des nœuds Core identiques sans nécessité.

Le parcours conserve désormais l'identifiant de l'application source lorsque le callee et tous les arguments résolus sont inchangés. Une reconstruction n'a lieu que si au moins un enfant a réellement changé. Un test vérifie l'identité du nœud retourné et l'absence de croissance de `Store.len()` pour une application déjà résolue. Un second test couvre le chemin complémentaire : après liaison d'une variable de type, l'application est reconstruite et rendue `Int -> Bool`.

C'est une optimisation structurelle locale, pas une mesure de gain temporel ou mémoire globale. Le cas avec substitutions effectives reste à tester séparément, notamment pour vérifier que les nouveaux enfants sont bien reconstruits.


### Instanciation des schémas sans reconstruction des sous-arbres inchangés

L'instanciation HM passait systématiquement par `substituteSchemeType`, qui reconstruisait chaque nœud `apply` même lorsque le schéma était monomorphe ou que la substitution ne touchait pas le sous-arbre. Comme `Store.apply` ajoute un nœud et une plage, cette opération pouvait faire croître le Store sans modifier le type obtenu.

La substitution compare désormais le callee et les arguments transformés. Si aucun identifiant enfant ne change, elle conserve le nœud source ; sinon elle reconstruit l'application. Un test dédié instancie un schéma monomorphe `Int -> Bool` et vérifie que l'identifiant et `Store.len()` restent inchangés. Les tests existants de généralisation/instanciation polymorphe restent les gardes-fous du chemin où une substitution est nécessaire.

Il s'agit d'une garantie structurelle pour le chemin sans substitution, pas d'un gain temporel mesuré. Les coûts d'allocation des tables temporaires de substitution ne sont pas supprimés par ce changement.


### Court-circuit des schémas monomorphes

Après l'évitement de reconstruction des applications inchangées, `Infer.instantiate` évite désormais aussi de créer une table de substitutions vide lorsque `scheme.quantified.len == 0`. Il passe directement par `resolveDeep`, qui applique les substitutions déjà présentes sans inventer de nouvelles variables.

Le test de non-croissance de l'instanciation monomorphe `Int -> Bool` couvre ce chemin et vérifie que le Store reste inchangé. Le changement supprime la construction de la table vide sur ce chemin ; il ne quantifie pas le coût global des instanciations polymorphes.


### Résolution itérative et détection de cycles dans les substitutions HM

`Infer.resolveType` suivait récursivement chaque entrée de la table de substitutions. Une chaîne de variables de type longue pouvait donc consommer la pile native proportionnellement à sa longueur ; une table cyclique corrompue pouvait provoquer une récursion sans fin.

La résolution est maintenant itérative. Elle suit au plus le nombre d'entrées de la table ; si une substitution supplémentaire est rencontrée, elle retourne `TypeMismatch` au lieu de boucler ou de déborder la pile. Sous le contrat normal, l'acyclicité reste garantie par l'occurs-check de `bindTypeVariable`. La borne sert de défense en profondeur, pas de remplacement à cet invariant.

Deux tests couvrent une chaîne de 256 variables terminant sur `Int` et une table cyclique artificielle à deux variables, qui doit échouer explicitement. Aucun benchmark de profondeur ou de temps n'est encore fourni.


### Collecte des variables libres sans table temporaire par schéma

`collectEnvironmentVariables` construisait auparavant une `StringHashMap` locale pour chaque schéma, y collectait ses variables, supprimait les variables quantifiées, puis fusionnait le résultat dans l'ensemble global. Le parcours utilise maintenant `collectTypeVariablesExcept` : les variables quantifiées sont exclues pendant la traversée de chaque schéma, directement dans l'ensemble global. Cela supprime une table temporaire par schéma et ses opérations de fusion.

Deux tests vérifient la portée exacte de l'exclusion : une variable quantifiée dans un schéma mais libre dans un autre doit rester libre dans l'environnement ; une variable quantifiée dans tous les schémas ne doit pas y apparaître. La comparaison des noms quantifiés est linéaire dans le nombre de variables quantifiées du schéma. Aucun gain temporel ou mémoire n'est revendiqué sans mesure.


### Ordre canonique des variables quantifiées HM

La généralisation collectait les variables à quantifier depuis une `StringHashMap`. L'ordre d'itération de cette table n'est pas un contrat stable ; il pouvait donc influencer l'ordre dans lequel `instantiate` crée les metavariables fraîches d'un schéma, même si les schémas étaient sémantiquement équivalents.

Les noms quantifiés sont maintenant triés lexicographiquement avant d'être stockés. Cela rend l'ordre d'instanciation reproductible indépendamment de l'ordre d'itération de la table. Le tri est réalisé en place par insertion : coût quadratique dans le nombre de variables quantifiées, acceptable comme choix simple à mesurer avant toute optimisation plus complexe. Un test vérifie l'ordre `_t2, _t9` à partir d'une construction volontairement non triée.

Cette modification stabilise l'ordre des variables, pas les identifiants Core globaux ni l'ensemble de l'inférence. Aucun gain de performance n'est revendiqué ; le tri ajoute un coût borné par la taille du schéma.


### Généralisation HM : rejet des termes Core hors domaine

Le collecteur de variables libres utilisé par `generalize` ignorait auparavant les nœuds Core qui n'étaient ni symboles ni applications. Cette tolérance pouvait masquer un terme mal formé en position de type et conduire à une généralisation incomplète.

Le domaine HM actuellement pris en charge est explicite : symboles et applications de types. Tout autre tag Core renvoie maintenant `ExtensionNotLowered`. Les littéraux, lambdas, trous et autres formes dépendantes ne sont pas interprétés comme des types HM par défaut. Un test vérifie qu'un littéral entier fourni directement à `generalize` est rejeté.

Cette fermeture ne constitue pas encore une implémentation du typage dépendant : elle empêche seulement le collecteur HM de transformer silencieusement une forme non prise en charge en schéma apparemment valide.


### Transaction d'inférence HM et rollback des substitutions

Une inférence racine peut unifier plusieurs sous-expressions avant qu'une contrainte ultérieure échoue. Sans transaction, les substitutions produites par les premières contraintes restaient dans l'instance `Infer` après l'erreur ; sa réutilisation pouvait alors dépendre d'une tentative précédente invalide.

`Infer.typeOf` ouvre maintenant une transaction uniquement à la racine. Elle conserve une copie des substitutions et le compteur de metavariables fraîches, tandis que les appels récursifs partagent cette transaction sans recopier la table à chaque nœud. En cas de succès, la copie est libérée. En cas d'échec, les substitutions partielles sont détruites et l'état antérieur est restauré. Les portées de schémas continuent d'être restaurées par leurs gardes lexicales existantes.

Le test de régression construit un appel à deux arguments : le premier unifie une variable de type, le second provoque un conflit. Il vérifie que la substitution partielle `_t0` disparaît, qu'une contrainte antérieure `_t9` reste intacte et que la même instance peut ensuite inférer un littéral. Le rollback concerne l'état d'inférence (`subst`, `next_var`) ; les nœuds Core alloués pendant une tentative échouée restent dans le Store partagé et ne sont pas annoncés comme récupérés.

Coût : une copie de la table de substitutions par inférence racine, proportionnelle au nombre de contraintes déjà présentes. Les appels récursifs n'ajoutent pas de copie. Ce coût n'est pas encore mesuré ; une optimisation ultérieure devra préserver l'atomicité et comparer une journalisation undo à cette copie, sur des charges représentatives.


### Correction de syntaxe du fichier de tests HM

La CI du commit parent a échoué pendant la compilation WASM avec `src/core/types.zig:1883:2: expected type expression, found 'invalid token'`. L'inspection de la ligne a montré que les deux caractères `\\n` avaient été écrits littéralement avant une déclaration `test`, au lieu d'un saut de ligne. Le fichier est corrigé ; cette erreur de syntaxe était indépendante de la transaction d'inférence. La validation du correctif reste conditionnée à la CI du nouveau HEAD.


### Journal d'annulation des substitutions HM

La copie complète de `subst` à chaque inférence racine a été remplacée par un journal d'annulation. Le seul point d'insertion de substitution de l'inférence HM est `bindTypeVariable`. Pendant une transaction racine, cette fonction réserve d'abord une entrée dans `subst_undo`, alloue la clé possédée, insère la substitution, puis enregistre la clé exacte. La réservation précède la mutation de la table : une erreur de capacité ou d'allocation ne laisse donc pas une entrée non journalisée.

À la validation, les entrées du journal depuis le marqueur de transaction sont simplement oubliées ; les clés restent possédées par `subst`. À l'échec, les entrées sont retirées en ordre inverse avec `fetchRemove`, puis leurs clés sont libérées. Le compteur `next_var` est restauré. Les appels récursifs partagent le journal racine et n'ouvrent pas de transaction imbriquée.

Le coût mémoire temporaire du journal est proportionnel au nombre de nouvelles substitutions de la transaction, et non au nombre total de substitutions déjà présentes. Il n'y a plus de duplication de toutes les clés ni de parcours complet de `subst` pour ouvrir/valider une transaction. Le journal peut toutefois conserver une capacité réutilisable dans l'instance. Les nœuds Core ajoutés au Store pendant une tentative échouée ne sont toujours pas annulés.

Le test de rollback vérifie la suppression d'une liaison partielle, la conservation d'une contrainte préexistante et la fermeture du journal après échec comme après succès. La correction est structurellement vérifiée par le code ; aucun gain de temps ou d'allocation mesuré n'est revendiqué à ce stade. Une campagne paired sera nécessaire avant toute conclusion de performance.


### Portée transactionnelle des liaisons récursives

La transaction couvre désormais l'opération complète `typeOfRecursiveBinding`, et pas seulement l'appel à `typeOf` sur le corps. Le schéma provisoire, les contraintes produites pendant l'inférence du corps et l'unification finale du type provisoire sont ainsi dans la même portée d'annulation. Cela évite de conserver des substitutions si l'unification finale échoue après une inférence de corps réussie. Les appels imbriqués partagent la transaction active ; le rollback est centralisé dans `rollbackSubstitutions`.


### Occurs-check itératif pour les types profondément imbriqués

Le parcours récursif de `Infer.occurs` consommait la pile native proportionnellement à la profondeur du terme de type. Il est remplacé par une worklist explicite d'identifiants Core. Le parcours résout chaque variable, visite les fonctions et arguments des applications, et conserve le rejet fermé des nœuds Core hors du domaine HM. La mémoire auxiliaire est proportionnelle au nombre de nœuds en attente et les erreurs d'allocation sont propagées via `TypeError.OutOfMemory`.

Un test construit 4 096 flèches imbriquées contenant la variable recherchée en profondeur et vérifie que l'unification échoue par occurs-check sans ajouter de substitution. Cela établit le comportement sur cette profondeur testée, pas une borne universelle de profondeur ni une mesure de performance.


### Généralisation HM itérative

Le collecteur de variables libres utilisé par la généralisation partage désormais le modèle de parcours itératif de l'occurs-check. Il utilise une worklist d'identifiants Core, applique les substitutions à chaque nœud, respecte les variables quantifiées exclues par les schémas de l'environnement et rejette toujours les tags Core hors du domaine HM. Le parcours n'utilise plus la pile native proportionnellement à la profondeur du type.

Un test construit 4 096 flèches imbriquées contenant une variable libre et vérifie que la généralisation produit exactement cette variable quantifiée. Cela couvre cette profondeur précise ; la consommation mémoire de la worklist reste proportionnelle au nombre de nœuds en attente.


### Unification structurelle itérative

`Infer.unify` ne descend plus récursivement dans les constructeurs `apply`. Il maintient une worklist de contraintes (paire d'identifiants Core), résout chaque côté avec la substitution courante, puis ajoute les contraintes du callee et des arguments. Les contrôles de variables, occurs-check, symboles incomplets (`?`), arités et tags hors domaine conservent leurs erreurs explicites. Les mutations de substitution restent sous la transaction d'inférence englobante.

Un test confronte deux types fléchés de 4 096 niveaux dont les feuilles diffèrent et vérifie un `TypeMismatch` sans substitution résiduelle. Ce test vérifie la profondeur indiquée, pas une borne maximale universelle. La worklist utilise une mémoire auxiliaire proportionnelle aux contraintes structurelles en attente ; aucun gain de temps ou de mémoire globale n'est revendiqué sans benchmark.


### Résolution profonde itérative

`Infer.resolveDeep` utilise désormais une pile explicite de frames pour parcourir les callee et arguments des applications Core en post-ordre. Les identifiants des arguments sont copiés avant toute descente susceptible d'ajouter des nœuds au Store ; les frames possèdent et libèrent leurs instantanés et résultats intermédiaires, y compris sur les chemins d'erreur. Une application n'est reconstruite que si au moins un enfant change après résolution, afin de préserver les identifiants et d'éviter la croissance inutile du Store.

Le test de profondeur 4 096 vérifie qu'un type déjà résolu retourne son identifiant original et que `Store.len()` reste inchangé. Cela valide la non-reconstruction sur ce cas ; ce n'est ni un benchmark ni une borne de profondeur universelle.


### Instanciation de schémas sans récursion native

`Infer.substituteSchemeType` parcourt maintenant les types de schéma avec des frames explicites. Les variables quantifiées sont remplacées au niveau des feuilles ; les applications sont reconstruites en post-ordre uniquement si leur callee ou au moins un argument a changé. Les arguments source sont instantanés avant la descente, et les buffers possédés sont libérés sur les chemins normaux et les erreurs d'application. L'instanciation n'ajoute donc pas de nœuds Core pour les sous-arbres inchangés et ne consomme plus la pile native selon la profondeur du schéma.

Un test substitue une variable quantifiée dans une chaîne de 4 096 flèches et vérifie que l'ancienne variable n'apparaît plus dans le résultat. Cette profondeur testée ne constitue pas une garantie de profondeur illimitée ; aucun résultat de performance n'est revendiqué.


### Rendu des types profondément imbriqués

`Infer.typeStr` utilise une pile explicite de tâches (nœud ou fragment littéral) et écrit dans un unique buffer de sortie. Les flèches, applications ordinaires et produits dépendants conservent leurs formats textuels existants ; les nœuds Core hors du domaine rendu restent représentés par `?`, et les identifiants invalides gardent le même fallback. La résolution des substitutions est effectuée à l'entrée de chaque tâche-nœud sans récursion native. Cette stratégie évite de reconstruire et recopier la chaîne de chaque sous-arbre : le travail de rendu est proportionnel au nombre de nœuds visités et à la taille de la sortie, hors coût de résolution des substitutions. Le buffer est libéré en cas d'erreur et transféré à l'appelant en cas de succès.

Un test rend une chaîne de 4 096 flèches et vérifie longueur, préfixe et suffixe. Il couvre la profondeur testée, pas une borne maximale universelle. Aucune mesure comparative de temps ou d'allocation n'a encore été effectuée.


### Substitution structurelle itérative

`Infer.substInType` parcourt maintenant les termes avec une pile explicite, pour les applications et les liaisons `bind`. Les enfants source sont copiés avant toute descente susceptible de faire croître le Store. La reconstruction est post-ordre et n'est effectuée que si au moins un enfant change ; une substitution absente conserve donc l'identifiant du nœud d'origine et n'ajoute pas de nœud au Store. Les snapshots et résultats intermédiaires sont libérés sur les chemins normaux et lors des erreurs de reconstruction.

Les tests existants couvrent la croissance du Store pendant les substitutions d'applications et de liaisons. Un nouveau test parcourt 4 096 flèches imbriquées, vérifie le remplacement de la variable terminale et vérifie qu'une substitution sans correspondance ne modifie ni l'identifiant ni la taille du Store. Cette profondeur est un cas de test, pas une garantie de borne maximale.

Le test `HM type rendering preserves dependent binder syntax` vérifie également le rendu `Π(x:Int).Bool`, afin de couvrir le format dépendant en plus du parcours profond des flèches.


### Contrat de substitution du renderer

Le renderer itératif doit respecter le paramètre `subst` explicite de `typeStr`, et non lire implicitement `Infer.subst`. `resolveTypeInSubst` partage désormais la résolution itérative et la détection des cycles entre les deux contextes. Deux régressions vérifient qu'une table externe est honorée sans modifier la substitution interne, et qu'une table cyclique est rejetée par `TypeMismatch`. Cette correction rétablit le contrat de l'API et rend le parcours indépendant de l'état mutable interne de l'inférence.

La CI du HEAD précédent avait également révélé une incompatibilité Zig entre les tranches mutables retournées par les snapshots et les tranches constantes vides. Les frames de `resolveDeep` et `substituteSchemeType` utilisent maintenant `[]const Id`, qui exprime leur usage en lecture seule et accepte les deux sources.


## Validation des références Core pendant l'inférence

### Défaut observé

`Infer.typeOfInner` validait l'identifiant de l'expression racine, mais certains chemins d'enfants appelaient ensuite `Store.get` directement. En particulier, une application dont le callee était hors bornes pouvait atteindre le chemin de panic de `Store.get` au lieu de produire un diagnostic de typage.

### Correction

- Vérification du callee d'une application avant tout accès au nœud.
- Vérification des identifiants du corps lambda et des deux enfants d'un binding.
- Retour de `InvalidExprId` pour ces références structurellement invalides.
- Test de régression construisant une application Core avec un callee hors bornes et vérifiant le rejet par l'inférence.

### Portée

Cette correction durcit les références enfants traitées par `Infer.typeOfInner`. Elle ne constitue pas encore un validateur global du Store : les spans, les références internes aux autres formes Core et les graphes importés doivent faire l'objet d'un audit distinct.

Aucun gain de performance n'est revendiqué.


## Validation des spans Core avant accès

### Défaut observé

Les gardes précédentes validaient plusieurs IDs enfants, mais Span.slice indexe directement le pool. Un span dont le début ou la longueur dépasse Store.pool pouvait donc provoquer un panic avant que l'inférence puisse retourner une erreur. Le renderer typeStr partageait ce risque sur les applications.

### Correction

- Ajout de Infer.validateSpan, qui vérifie sans débordement que start <= pool.len et len <= pool.len - start avant de produire une tranche.
- Ajout de validateChildIds pour contrôler les références contenues dans le span.
- Validation des spans lambda, binding et application avant toute lecture.
- Validation équivalente des applications rendues par typeStr.
- Test de régression qui corrompt volontairement le span d'un lambda et attend InvalidExprId.

### Portée et limites

Le contrôle protège les chemins HM et typeStr concernés. Il ne remplace pas un validateur structurel complet du Store : les spans secondaires, les tags qui possèdent d'autres références et les autres consommateurs de Span.slice doivent être audités séparément. Aucune amélioration de performance n'est revendiquée.


## Validation des identifiants de symboles

### Défaut observé

StringInterner.resolve indexe directement son tableau. Les contrôles de bornes sur les IDs Core et les spans ne suffisent donc pas si le payload d'un nœud symbolique référence un identifiant d'interner inexistant.

### Correction

- Ajout de Infer.validateSymbol, qui vérifie le payload contre la longueur de la table d'interner avant resolve.
- Application du contrôle aux symboles HM, paramètres lambda, opérateurs d'application et bindings.
- Application du contrôle au rendu typeStr, y compris au symbole opérateur et au binder des produits dépendants.
- Validation des spans et des références enfants lors du rendu des bindings dépendants.
- Test de régression qui corrompt le payload d'un symbole et attend InvalidExprId.

### Portée

Les chemins d'inférence et de rendu cités sont protégés. Les autres lecteurs directs de StringInterner.resolve dans les composants du compilateur restent à auditer. Aucun gain de performance n'est revendiqué.


## Validation homogène des traversées HM

### Défauts observés

L'audit des traversées itératives a trouvé des accès indirects qui contournaient les gardes introduites précédemment : Store.applyArgs relisait les spans sans validation dans l'unification, l'occurs-check, la généralisation et la substitution de schémas. La substitution des bindings utilisait encore directement Span.slice. Plusieurs comparaisons de symboles appelaient également l'interner sans vérifier le payload.

### Correction

- Centralisation de la résolution dans symbolName, qui valide chaque identifiant de symbole avant l'accès à l'interner.
- Ajout de validatedApplyArgs, qui valide le callee, le span et chaque ID enfant avant d'exposer les arguments.
- Utilisation de ces deux fonctions dans la généralisation, l'instanciation, l'application HM, l'occurs-check, la résolution, l'unification et le rendu.
- La substitution des bindings valide maintenant le nœud, son symbole, son span et ses enfants avant copie.
- Les identifiants invalides rencontrés pendant la résolution d'une substitution sont classés InvalidExprId, et non comme extension absente.
- Test de régression d'un binding dont le span est corrompu pendant la substitution.

### Portée et limites

Ces protections couvrent les traversées du moteur Infer et les chemins de rendu concernés. Elles ne constituent pas encore un validateur universel de tous les consommateurs de Store. En particulier, l'API historique typeSize et les autres composants qui accèdent directement à Store doivent être audités séparément. Aucun gain de performance n'est revendiqué : ces contrôles ajoutent des validations de bornes, sans campagne comparative.


Le diagnostic distingue désormais InvalidSymbolId d'InvalidExprId : le premier concerne un payload d'interner hors bornes, le second une référence de nœud Core ou un ID enfant invalide. Cette distinction permet aux appelants et aux diagnostics de localiser la corruption sans assimiler les deux espaces d'identifiants.


## Protection de typeSize

### Problème

L'ancienne fonction typeSize parcourait récursivement les types et utilisait Store.get, StringInterner.resolve et Store.applyArgs sans validation. Un Core malformé pouvait donc déclencher un panic ; une structure très profonde pouvait épuiser la pile ; un cycle pouvait ne jamais terminer.

### Correction

- Remplacement de la récursion par une pile de travail explicite.
- Vérification des IDs Core, des IDs de symboles et des bornes de span avant lecture.
- Détection des cycles sur le chemin de parcours actif.
- Addition saturante pour éviter le débordement de u32.
- Conservation de la signature historique non faillible : les structures invalides ou les échecs d'allocation retournent le fallback conservateur 1. Cette politique est un compromis de compatibilité, pas un diagnostic de validation formelle.

### Tests ajoutés

- ID Core et payload d'interner invalides : fallback sans panic.
- Type fonctionnel imbriqué sur 4096 niveaux : parcours itératif.
- Graphe de types cyclique : terminaison avec fallback.

### Limites

Le résultat de typeSize reste une estimation de taille, pas une disposition mémoire ABI garantie. Le fallback 1 masque volontairement les détails de corruption à cause de l'API historique ; une future API checked doit exposer un résultat typé sans casser les appelants existants. Aucun gain de performance n'est revendiqué.


## API checked de typeSize

L'API historique typeSize conserve sa signature u32 et son fallback 1 pour les appelants qui ne propagent pas les erreurs. Une API explicite, typeSizeChecked, expose maintenant les échecs : InvalidExprId, InvalidSymbolId, InvalidTypeShape, CyclicType, SizeOverflow, ExtensionNotLowered et OutOfMemory. Elle effectue le même parcours itératif, sans convertir une entrée malformée en taille plausible. Les appelants qui ont besoin de distinguer une taille valide d'une erreur doivent utiliser typeSizeChecked.

La flèche fonctionnelle exige exactement deux arguments. Une application malformée n'est plus interprétée en prenant arbitrairement ses deux derniers arguments. Les tests vérifient les erreurs typées, la compatibilité du wrapper historique, les cycles et un type fonctionnel de 4096 niveaux. La taille calculée reste structurelle et ne constitue pas une disposition ABI.

Le test de span hors bornes complète les cas de corruption couverts par typeSizeChecked : un span dont le début dépasse la pool doit produire InvalidExprId avant toute lecture. Le wrapper typeSize conserve son fallback 1 pour compatibilité.


## Fermeture du contrôle linéaire sur les usages non déclarés

### Problème observé

LinearChecker.check parcourait les ressources déclarées, mais ne parcourait pas les usages. Un nom passé à use sans déclaration pouvait donc rester hors du contrôle et ne pas provoquer LinearViolation. Le diagnostic formatErrors omettait également ce cas.

### Correction

- Le contrôle vérifie désormais d'abord que chaque nom utilisé appartient au contexte déclaré.
- Un usage non déclaré produit LinearViolation ; il n'est plus ignoré.
- formatErrors émet une ligne explicite « is used but not declared » pour chaque usage hors contexte.
- Un test couvre check, hasErrors et le diagnostic formaté.

### Portée et limites

Cette correction ferme l'oubli des noms non déclarés dans ce checker. Elle ne définit pas encore les portées lexicales, les branches conditionnelles, les captures de continuation, ni la sémantique complète de QTT. Aucune propriété globale de linéarité n'est revendiquée.

Le diagnostic des usages non déclarés se termine par un véritable saut de ligne, et le test vérifie l'absence de séquence d'échappement littérale. Cette vérification évite qu'un message destiné à être multiligne affiche les deux caractères « \\ » et « n ».


### Contrat de formatErrors en cas de succès

`LinearChecker.formatErrors` retourne désormais une chaîne vide lorsque le contexte satisfait toutes les quantités déclarées et ne contient aucun usage hors contexte. Le message générique de violation qui était auparavant fabriqué sur un buffer vide confondait succès et échec. Un test vérifie qu'un contexte valide produit zéro octet de diagnostic. Les diagnostics d'échec restent inchangés.


### Déterminisme des diagnostics linéaires

Les diagnostics de `LinearChecker.formatErrors` sont maintenant émis dans l'ordre lexicographique des noms, indépendamment de l'ordre d'insertion dans les tables de hachage. Le formatter rassemble les noms déclarés et les usages hors contexte, trie cette liste, puis produit les diagnostics. Un test construit deux contextes équivalents avec des ordres d'insertion différents et compare les sorties octet par octet.

Le tri ajoute un coût O(n log n) et un tampon temporaire O(n) au formatage des erreurs. Ce chemin n'est exécuté que pour produire des diagnostics ; aucun gain de performance n'est revendiqué. Chaque ligne formatée est libérée à la sortie de son bloc, immédiatement après sa copie dans le buffer final, y compris si l'ajout au buffer échoue. Le test de redéclaration de ressource vérifie également que `declare` remplace la quantité existante sans créer de seconde clé possédée ; le contrôle de fuite de l'allocateur de test couvre le cycle de vie des clés.


### Atomicité de l'ajout des variables quantifiées

Lors de la duplication d'un nom quantifié, l'allocation est maintenant protégée dans le bloc qui l'ajoute au tableau : si `append` échoue, le nom nouvellement dupliqué est libéré immédiatement ; si l'ajout réussit, la responsabilité passe au nettoyage global du tableau lors d'une erreur ultérieure. Cela ferme le chemin OOM entre duplication et insertion sans modifier le schéma produit.


## Injection de pannes d'allocation dans la généralisation HM

Un test supplémentaire balaie les premiers points d'allocation de
`Infer.generalize` avec `std.testing.FailingAllocator`. Il vérifie que
chaque échec rencontré est propagé comme `OutOfMemory`, que les schémas
partiellement construits sont nettoyés, et que le chemin nominal reste
atteignable après les points de panne testés. Le balayage couvre notamment
la frontière entre duplication du nom quantifié et ajout au tableau.

Ce test est un contrôle de propriété mémoire sous échec injecté. Il ne
constitue pas une preuve exhaustive pour toutes les séquences d'allocation,
ni pour les autres opérations du moteur HM. La CI du HEAD exact doit
confirmer la compilation et l'exécution du test.


## Correction de compilation WASM dans le test de typeSize

La CI du commit `e14ae33f` a révélé une erreur Zig dans le test de
compatibilité `typeSize` : une variable locale déclarée `var` n'était
jamais mutée. Le test modifie directement le pool du Store, pas la copie
locale du nœud ; la liaison locale est donc désormais déclarée `const`.
La correction est strictement limitée au test et ne change ni l'algorithme
ni le comportement de production. La validation doit être refaite sur le
nouveau HEAD, y compris la compilation `wasm32-freestanding`.


## Cycles dans les graphes de types Core

L'audit a identifié un risque de non-terminaison dans les parcours HM itératifs
`occurs` et `collectTypeVariablesExcept` : une application Core malformée
pouvait se référencer elle-même via son span. Le passage à une worklist évitait
la récursion native, mais ne suffisait pas à garantir la terminaison sur un
graphe cyclique.

Les quatre parcours `occurs`, `collectTypeVariablesExcept`,
`resolveDeep` et `substituteSchemeType` maintiennent maintenant un
ensemble des nœuds actifs sur le chemin DFS. Une réapparition avant la sortie
du nœud est rejetée avec `error.CyclicType`. Les nœuds partagés dans un DAG
restent autorisés, car ils sont retirés de l'ensemble actif à la fin de chaque
branche.

Le test de régression construit volontairement une application Core cyclique
et vérifie le refus par l'occurs-check, la généralisation, la résolution
profonde et la substitution de schéma. Un second test vérifie qu'un sous-graphe
acyclique partagé reste accepté par ces parcours, afin de ne pas confondre
partage DAG et cycle. Ce contrôle reste limité à ces quatre parcours ; il ne
constitue pas une preuve globale d'absence de cycles dans toutes les opérations
du compilateur.

Validation : tests ajoutés ; CI sur le HEAD exact requise. Aucune affirmation
de performance n'est faite.


## Corrections après la CI du HEAD `e3e702c3`

La CI a mis en évidence deux défauts dans les nouveaux tests, pas dans le parcours
anti-cycle lui-même :

1. Le test de span malformé appelait `Store.intLit`, méthode inexistante dans
   l'API du Store. Il utilise maintenant `Store.int`, qui est l'API disponible.
2. Le test de limite à neuf paramètres n'utilisait que le premier paramètre
   dans le corps (`a + 1`). Les huit autres paramètres étaient donc
   correctement laissés polymorphes par HM. Le test utilise maintenant tous
   les paramètres dans la somme, de sorte que l'attente `Int` pour chaque
   domaine est justifiée.

La même exécution a aussi signalé trois échecs de réduction bêta dans
`heaven_expr.zig` (applications lambda parenthésées) avec des diagnostics
d'arité contradictoires. Ils ne sont pas corrigés ici : il faut isoler le
comportement du parseur/évaluateur et établir s'ils sont introduits par cette
branche ou présents sur la base. La CI du nouveau HEAD reste requise.

La CI a compilé le module de types après les autres étapes, mais le build global
a échoué ; le total rapporté était 1058 tests réussis, 4 échoués et 2 ignorés.
Aucune validation complète n'est revendiquée.
