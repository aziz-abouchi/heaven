# Groupes de bindings HM mutuellement récursifs

## Problème

L'enregistrement top-level unitaire installe un placeholder monomorphe pour
autoriser l'auto-récursion directe. Il ne suffit pas pour un groupe où plusieurs
déclarations se référencent mutuellement : inférer la première avant d'avoir
installé les noms suivants produit un faux diagnostic de symbole non lié.

## Contrat

`Infer.registerTopLevelBindingGroup` reçoit un groupe explicite de nœuds Core
`.bind`. Il :

1. valide tous les identifiants, tags et initialisateurs avant mutation ;
2. regroupe les racines par nom, les noms répétés représentant les équations
   successives d'une même fonction ;
3. installe un placeholder monomorphe par nom distinct ;
4. infère chaque RHS dans l'environnement contenant tous les placeholders ;
5. unifie chaque type de clause avec le placeholder partagé de son nom ;
6. retire les placeholders temporaires, puis généralise une fois par fonction
   par rapport à l'environnement extérieur ;
7. installe les schémas généralisés.

Les bindings restent monomorphes pendant toute l'inférence du groupe. La
généralisation n'intervient qu'après la résolution de toutes les références
réciproques.

## Échec et transaction

Les erreurs de validation ou d'inférence restaurent les schémas HM précédents.
Les substitutions et les nœuds Core éventuellement créés pendant l'inférence
ne sont pas annulés : après une erreur d'inférence, l'appelant doit abandonner
le moteur `Infer` concerné. L'installation finale prépare toutes les clés et
réserve la capacité de la table avant la mutation ; la phase de commit ne fait
ensuite aucune allocation. Une erreur d'allocation pendant cette préparation
laisse donc les schémas antérieurs intacts.

Le Store Core n'est jamais restauré par cette API. Les identifiants de nœuds
créés pendant l'inférence restent donc valides dans le Store.

## Limites

Cette API ne détecte pas elle-même les frontières de groupes dans le programme
source. `Typer.checkRoots` regroupe les racines `.bind` à valeur `.lambda`
contiguës ; une déclaration non fonctionnelle termine le groupe. Les fonctions
séparées par une valeur ne sont donc pas encore reconnues comme un même groupe
récursif. Aucun graphe de dépendances de module ni délimiteur source explicite
n'est encore disponible.

La passe HM infère les lambdas que le pont a effectivement produites ; elle
ne vérifie pas encore la sémantique des motifs, l'exhaustivité ni la
préservation de l'arité source pour les motifs littéraux ou destructurants.
Le collecteur actuel de noms de motifs ne constitue pas une représentation
Core complète du pattern matching. Un groupe accepté par HM n'est donc pas
une preuve que ses clauses sont sémantiquement exhaustives ou équivalentes.

Les quantités QTT ne sont pas vérifiées par cette passe HM. Aucun gain de
performance n'est revendiqué.

## Validation

Les tests couvrent deux fonctions `even` et `odd` qui se référencent
mutuellement, l'unification de plusieurs équations de même nom, le rejet de
clauses incompatibles, les instanciations indépendantes en `Int` et `Bool`, la
restauration des schémas antérieurs après erreur et l'atomicité de
l'environnement face aux échecs d'allocation injectés (`FailingAllocator`). La validation CI exacte
du HEAD de la PR reste requise avant fusion.


## Intégration dans le contrôle de module

`Typer.checkRoots` reconnaît désormais les racines Core `.bind` dont
l'initialiseur est une `.lambda`. Une séquence contiguë de ces racines est
transmise en un seul appel à `registerTopLevelBindingGroup`, ce qui rend
effectives les références mutuelles entre fonctions dans `heaven check` et
dans le chemin de diagnostic LSP qui réutilise `checkRoots`.

Les racines non fonctionnelles constituent des frontières : elles continuent
à être inférées dans l'ordre source avec `registerTopLevelBinding`. Les
déclarations de types/effets/acteurs restent ignorées par l'inférence de
valeurs. Ce choix ne prétend pas résoudre les dépendances mutuelles séparées
par une déclaration non fonctionnelle ; le langage ne possède pas encore de
délimiteur explicite de groupe récursif ni de graphe de dépendances de module.
Le diagnostic d'une erreur de groupe est actuellement ancré sur la première
racine du groupe, faute de provenance d'erreur HM plus fine.

Un test de `Typer.checkRoots` vérifie maintenant qu'une première fonction peut
référencer une seconde définie plus bas, et que les deux schémas généralisés
restent instanciables avec des types différents après le groupe.


## Isolation des échecs d'inférence

Une erreur d'unification peut survenir après qu'une première contrainte a
déjà enrichi la substitution HM. Continuer l'analyse avec cette substitution
partielle pouvait contaminer les racines suivantes et produire des diagnostics
dépendant de l'ordre.

Les API `registerTopLevelBinding`, `registerTopLevelBindingGroup` et
`typeOfIsolated` utilisent désormais le même journal des insertions de
substitution : chaque liaison nouvelle est enregistrée dans le journal actif.
Un point de contrôle mémorise sa longueur. En cas d'erreur, seules les clés
ajoutées après ce point sont retirées et libérées ; en cas de succès, les
substitutions restent dans la table. Les snapshots complets de substitution
ont été supprimés de ces chemins transactionnels.

Les appels imbriqués partagent le journal extérieur. Un succès imbriqué conserve
ses entrées dans le journal parent, afin qu'un échec ultérieur du parent puisse
encore les annuler. Un échec imbriqué ne retire que ses propres insertions.
Le journal ne duplique pas les clés de la table : celles-ci restent possédées
par la substitution jusqu'à leur retrait ou à la destruction du moteur.

Les nœuds Core temporaires créés pendant l'inférence échouée restent dans le
Store append-only. Les tests vérifient le rollback après contraintes partielles,
la préservation des contraintes antérieures, le commit après succès et le
comportement d'un échec imbriqué : les insertions du sous-appel sont annulées
sans retirer celles déjà validées dans le journal parent. Le test vérifie
également que le moteur peut poursuivre une inférence après cet échec.
Aucun gain de performance n'est revendiqué avant mesure comparative.


## Alignement des opérateurs Core et des contrats HM

Le lowering des nœuds Core `.not`, `.and_tag` et `.or_tag` produit les
symboles `!`, `&` et `|`. L'environnement HM exposait auparavant les seuls
noms source `not`, `and` et `or`, ce qui laissait les opérateurs abaissés
sans contrat booléen explicite. Les deux graphies sont désormais enregistrées
avec les mêmes signatures, sans écraser une signature Core native explicite.
L'opérateur `%` est également reconnu comme opérateur entier dans l'inférence
des applications, conformément au lowering de `.mod`.

Les tests couvrent les appels valides et les rejets de types incorrects pour
les trois opérateurs booléens symboliques, ainsi que le modulo entier. Cette
correction aligne les contrats de typage avec le lowering observé ; elle ne
constitue pas une preuve de soundness globale du Typer HM.


## Coût d'indexation des noms dans les groupes récursifs

La déduplication des noms de bindings dans
`registerTopLevelBindingGroup` utilisait auparavant une recherche linéaire
dans les noms déjà rencontrés pour chaque déclaration. Pour un groupe de
`n` équations et `u` noms distincts, cette phase effectuait jusqu'à
`O(n × u)` comparaisons, donc `O(n²)` lorsque les noms sont tous distincts.
Elle utilise maintenant une table de hachage qui associe chaque nom interné à
son index dans le tableau compact des membres uniques. Les clés empruntent les
chaînes de l'interner, dont la durée de vie est celle du Store ; aucune copie
de chaîne n'est nécessaire. La complexité attendue de cette phase devient
`O(n)`, au prix de la mémoire de la table. Le tableau compact reste utilisé
pour préserver l'ordre de déclaration et le traitement déterministe des
équations. Il s'agit d'une amélioration structurelle ; aucun gain de temps
mesuré n'est revendiqué.


## Transaction d'un binding top-level isolé

Le chemin singleton `registerTopLevelBinding` utilise le même journal de
substitutions que l'inférence isolée et les groupes. Un test dédié injecte les
échecs d'allocation successifs avec `FailingAllocator` pendant l'installation
du placeholder, l'inférence, la généralisation et l'installation du schéma.
Pour chaque échec observé, il vérifie que le schéma précédent reste absent
(lorsqu'il n'y en avait pas), que les substitutions ajoutées sont annulées et
que le pointeur de journal actif est réinitialisé. Les cas sans échec doivent
installer exactement un schéma.

Ce test couvre le chemin singleton séparément du test d'atomicité des groupes :
les deux API ont des séquences d'allocation et de restauration distinctes.
Il ne constitue pas une preuve générale d'absence de fuite mémoire ; la
validation Zig/CI sur le HEAD exact reste requise.


Le test couvre aussi le remplacement d'un schéma déjà installé. Pour chaque
point d'injection OOM, il distingue l'ancien schéma polymorphe
`a -> a` du candidat de remplacement `b -> Int` : après un échec, un appel
avec `Bool` doit encore produire `Bool`; après succès, il doit produire
`Int`. Cela vérifie le comportement observable de la restauration, et pas
seulement le nombre d'entrées de la table.


## Restauration d'un groupe remplaçant des schémas existants

Le test `HM top-level binding group restores replaced schemes after OOM`
complète le test d'atomicité d'un groupe initial. Il installe d'abord un
schéma polymorphe `Int -> Int` (identité), puis tente de le remplacer dans
un groupe contenant une seconde déclaration. `FailingAllocator` injecte
l'échec à 96 positions successives de la séquence d'allocation.

Après chaque tentative, le test applique le nom remplacé à un argument `Int`
et vérifie le type de retour : `Int` si l'ancien schéma identité a été restauré,
`Bool` si le remplacement par une fonction constante `Bool` a été commis.

Le test contrôle aussi la désactivation du journal transactionnel et libère
le moteur HM après chaque itération. Il vérifie une restauration observable
sur ce scénario précis ; il ne démontre ni l'absence générale de fuite, ni
l'atomicité de toutes les opérations du moteur.


## Déterminisme de la généralisation HM

Les variables quantifiées étaient collectées depuis une table de hachage.
L'ordre d'itération de cette table n'est pas un contrat stable ; il pouvait
donc modifier l'ordre des variables dans un schéma généralisé, puis l'ordre
d'allocation des variables fraîches lors de son instanciation. La généralisation
trie maintenant les noms de variables libres par ordre lexicographique avant
de copier le tableau quantifié. Un test vérifie l'ordre strict des deux
variables d'un type polymorphe imbriqué.

Cette modification stabilise la représentation du schéma et l'ordre
d'instanciation. Elle ne modifie pas les contraintes HM, ne garantit pas à elle
seule le déterminisme de toute l'inférence et ne revendique aucun gain de
performance.

## LinearChecker: fermeture des usages non déclarés

Le contrôle final parcourt désormais les deux ensembles : les ressources déclarées
pour vérifier leur multiplicité, puis les ressources utilisées pour vérifier
qu'elles possèdent toutes une déclaration. L'ordre de collecte reste libre :
un usage peut précéder sa déclaration, mais il ne peut rester non résolu à la
fin du contrôle.

Avant cette correction, le parcours uniquement dirigé de `declared` vers
`usage` détectait les violations de multiplicité, mais ignorait les entrées
présentes uniquement dans `usage`. Une faute de nom ou un usage hors portée
pouvait donc passer le contrôle.

Un test de régression couvre l'usage non déclaré, le diagnostic correspondant,
puis la résolution par déclaration. Ce contrôle reste un comptage global par
nom : il ne constitue pas encore une analyse de portée lexicale, de shadowing
ou une preuve de conformité QTT.

### Diagnostics de linéarité déterministes

`LinearChecker.formatErrors` trie lexicalement les noms déclarés et utilisés
avant de produire les diagnostics. Les tables de hachage ne garantissent pas
un ordre d'itération stable ; sans ce tri, deux exécutions du même contrôle
pouvaient présenter les violations dans un ordre différent. Un test construit
deux états équivalents avec des ordres d'insertion différents et compare les
sorties octet par octet.

Le tri ajoute un coût (O(D \\log D + U \\log U)) et une mémoire temporaire
(O(D+U)), où (D) est le nombre de déclarations et (U) le nombre de noms
utilisés. Ces coûts ne sont pas mesurés. L'objectif est la reproductibilité
des diagnostics, pas une accélération.
