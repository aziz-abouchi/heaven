# Correction de croissance des tableaux Heaven (2026-12-31)

## Problème observé

Le module `core/std/array.hvn` faisait croître un tableau plein avec
`cap * 2`. Pour un tableau initialisé avec une capacité nulle,
la capacité suivante restait donc nulle. `array_push` appelait
`array_resize`, mais la nouvelle allocation ne réservait aucun slot ;
`array_push_do` écrivait ensuite à l'indice zéro hors capacité.

Ce défaut est dans la bibliothèque standard écrite en Heaven. Il illustre
pourquoi la migration du code Zig ne peut pas être traitée comme une simple
traduction : les abstractions de base de Heaven doivent d'abord avoir des
contrats corrects et testés.

## Correction

Une fonction `array_next_capacity` définit la règle :

- capacité inférieure à 1 : prochaine capacité = 1 ;
- capacité positive : prochaine capacité = 2 × capacité.

`array_push_fit` utilise désormais cette fonction. Deux tests ajoutés
couvrent le premier push après `array_new 0` : lecture de la valeur,
puis vérification de la longueur et de la capacité.

## Alternatives considérées

1. **Interdire la capacité zéro** dans `array_new` : cela modifie le
   contrat du constructeur et force une allocation même pour un tableau vide.
2. **Allouer systématiquement une capacité minimale de 1** dans
   `array_new` : simple, mais change la capacité observable et le coût
   d'un tableau vide.
3. **Corriger la croissance au moment du push** : conserve la représentation
   et le comportement des tableaux vides jusqu'au premier ajout.

La troisième option est retenue. Elle est locale et conserve le contrat
observable de `array_new 0`.

## Effets attendus et risques

- Effet attendu : le premier push dans un tableau de capacité nulle obtient
  une capacité de 1 ; les croissances suivantes conservent le doublement.
- Risque restant : le calcul `cap * 2` n'est pas encore protégé contre
  le débordement d'entier. La bibliothèque n'expose pas encore un résultat
  d'allocation typé permettant de propager proprement l'échec de `raw_alloc`.
- Aucun gain de performance n'est revendiqué. Aucun benchmark n'a été exécuté
  pour cette correction fonctionnelle.

## Validation

Tests ajoutés dans `tests/test_array.hvn` :

- `zero capacity : first push allocates one slot` ;
- `zero capacity : first push sets length and capacity`.

Les tests sont ajoutés au dépôt, mais leur exécution sur le HEAD contenant
cette correction reste en attente. Le succès de la CI antérieure ne valide
pas ces nouveaux tests.

## Lien avec le self-hosting

Cette correction est une tranche de bibliothèque standard Heaven, pas une
migration du runtime Zig. Elle renforce un composant écrit en Heaven, mais
ne démontre ni l'auto-compilation du compilateur, ni l'absence de Zig dans
le chemin d'exécution. Ces propriétés restent soumises aux critères du
document `_self_hosting_execution_invariant.md`.
