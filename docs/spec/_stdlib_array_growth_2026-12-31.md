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


## Sémantique mémoire selon le backend

L'inspection des implémentations de `raw_free` révèle une différence
de ressources qui n'est pas visible dans les résultats fonctionnels :

- Dans `src/core/engine_expr.zig`, l'interpréteur retire l'adresse de
  `engine.raw_buffers` et libère le buffer avec son allocateur.
- Dans `src/backend/mir_qbe.zig` et `src/backend/mir_wat.zig`,
  `raw_free` retourne l'unité sans restituer la mémoire. Ces backends
  utilisent une région bump, dont les allocations restent réservées jusqu'à
  la fin de vie de l'instance ou du processus.

Conséquence : `array_resize` et `array_free` peuvent rendre
la mémoire à l'allocateur de l'interpréteur, mais ne garantissent pas sa
récupération sur QBE/WASM. Ce comportement est une différence de politique
d'allocation, pas une preuve d'équivalence des profils mémoire.

### Décision

Ne pas modifier `array_resize` pour supprimer son appel à
`raw_free` : cela ferait perdre la libération effective dans
l'interpréteur sans améliorer les backends bump. Ne pas non plus annoncer
`array_free` comme une garantie portable de restitution mémoire.

### Risques et travail restant

- Les tableaux redimensionnés plusieurs fois peuvent consommer davantage de
  mémoire dans les backends bump, même si les anciennes régions ne sont plus
  accessibles.
- Le contrat public de `raw_free` doit distinguer libération effective,
  libération différée et no-op selon le backend.
- Une future abstraction de régions/ownership doit rendre la durée de vie
  explicite et mesurable, sans supposer qu'un appel à `raw_free`
  implique une baisse immédiate de la mémoire réservée.
- Aucun chiffre de consommation mémoire n'est avancé ici. Il faut une mesure
  par backend, avec le même scénario de croissance, la même taille de données
  et le même nombre de redimensionnements.

### Validation de cette observation

Inspection statique de :
- `src/core/engine_expr.zig` : le chemin `raw_free` retire
  l'adresse de `engine.raw_buffers` et appelle l'allocateur ;
- `src/backend/mir_qbe.zig` : le helper `$__raw_free`
  retourne `0` ;
- `src/backend/mir_wat.zig` : le helper `$__raw_free`
  retourne `i64.const 0`.

Il s'agit d'une observation de code, pas d'une mesure de mémoire en
exécution ni d'une preuve formelle de l'ensemble des comportements mémoire.


## Redimensionnement vers une capacité plus petite

### Problème observé

L'ancienne implémentation copiait toujours `len` éléments, quelle que soit
la nouvelle capacité. Un appel direct à `array_resize arr new_cap` avec
`new_cap < len` pouvait donc écrire au-delà du nouveau buffer. Elle
conservait également une longueur supérieure à la capacité annoncée.
Une capacité négative pouvait atteindre `raw_alloc`.

### Correction

- Une capacité négative laisse le tableau d'origine inchangé.
- Une réduction de capacité tronque explicitement la longueur à
  `min(len, new_cap)`.
- Seul le préfixe conservé est copié dans le nouveau buffer.
- Le tableau retourné respecte donc toujours `0 <= len <= cap`, sous
  réserve que l'allocation réussisse.

### Alternatives

- Interdire toute réduction : simple, mais empêche un usage normal de
  redimensionnement.
- Conserver la longueur et allouer au moins `len` : contredit la capacité
  demandée et rend le contrat de resize trompeur.
- Tronquer la longueur à la nouvelle capacité : retenu, car explicite et
  cohérent avec un tableau à capacité bornée.

### Risques et limites

Le contrat de retour de `raw_alloc` n'est pas encore typé. Cette
correction ne résout donc pas l'échec d'allocation, le débordement de
`new_cap * 8`, ni celui du doublement dans `array_next_capacity`.
Ces cas doivent être traités avec une primitive d'allocation vérifiable
et un résultat d'erreur explicite, plutôt qu'avec un pointeur sentinelle
supposé valide.

### Tests ajoutés

- réduction de trois éléments à deux : longueur et préfixe conservés ;
- réduction à zéro : tableau vide de capacité zéro ;
- capacité négative : tableau d'origine inchangé.

Ces tests sont dans `tests/test_array.hvn`, qui est couvert par le
job CI « Run multi-file test suites (tests/*.hvn) ». Leur succès reste
à établir sur le HEAD exact de la branche.


## Bornes arithmétiques de capacité

### Problème

La multiplication `cap * 8` et le doublement `cap * 2` pouvaient
dépasser la plage d'un `Int` signé 64 bits. Une capacité négative
pouvait également être transmise à l'allocateur.

### Correction

La bibliothèque borne maintenant la capacité à
`floor(INT64_MAX / 8) = 1152921504606846975`. Les capacités négatives
ou supérieures à cette limite sont rejetées par `array_new` (tableau
vide) et `array_resize` (tableau d'origine conservé). La croissance
double tant que le résultat reste dans la borne, puis se sature à la
capacité maximale. Si aucune capacité strictement supérieure n'est
représentable, `array_push_fit` conserve le tableau sans écrire hors
capacité.

### Limites

Ce refus est représenté par un tableau inchangé/vide, pas par un type
`Result` : l'appelant ne peut pas distinguer proprement un refus
arithmétique d'un tableau vide ou d'un push non effectué. C'est une
limite de l'API actuelle, à remplacer par un résultat d'erreur explicite.

La borne suppose un `Int` signé sur 64 bits, cohérent avec les backends
ciblés actuels mais à formaliser dans la spécification de représentation
des entiers. Elle ne garantit pas que `raw_alloc` réussit : le contrat
d'allocation et le traitement d'un pointeur nul restent à établir.
Aucun test ne tente d'allouer une taille proche de la borne.

### Tests ajoutés

- rejet d'une capacité négative ;
- rejet d'une capacité supérieure à `INT64_MAX / 8` ;
- saturation du doublement avant débordement ;
- conservation de la capacité maximale ;
- refus d'un redimensionnement hors borne sans perdre le tableau initial.

Les tests vérifient la logique arithmétique et le contrat de retour,
pas la disponibilité réelle d'une allocation géante.


## Redimensionnement à capacité inchangée

Un redimensionnement vers la capacité déjà présente retourne maintenant
le même triplet (pointeur, longueur, capacité), sans allocation, copie
ou libération. Cela évite un travail inutile et, sur les backends à
allocation bump, évite de consommer une nouvelle région pour une opération
qui ne change pas la représentation.

Un test vérifie que le pointeur reste identique. Il s'agit d'une propriété
structurelle du code, pas d'une mesure de performance. Aucun gain chiffré
n'est revendiqué.


## Durcissement de `raw_alloc` / `raw_free` (2026-12-31)

### Défauts observés dans l'implémentation interprétée

Avant cette correction, `raw_free` convertissait directement la taille signée en `usize`, retirait éventuellement l'adresse de `raw_buffers`, puis appelait `Allocator.free` avec l'adresse et la taille fournies par le programme. Une adresse inconnue, une double libération ou une taille différente de celle de l'allocation pouvait donc atteindre l'allocateur. Une taille négative pouvait échouer pendant la conversion entière plutôt que produire un diagnostic contrôlé. `raw_alloc` avait le même problème de conversion pour les tailles négatives.

### Correction

- `raw_alloc` refuse une taille négative avec `InvalidInput` avant la conversion.
- `raw_free` refuse une taille négative avec `InvalidInput`.
- `raw_free` exige que l'adresse existe dans le registre de l'Engine et que la taille corresponde exactement à la taille enregistrée.
- Le registre n'est modifié qu'après validation ; une libération invalide ne retire donc pas l'allocation valide.
- Les adresses inconnues, tailles discordantes et doubles libérations retournent `InvalidFree`.

### Tests et limites

Deux tests couvrent les tailles négatives, les adresses inconnues, la discordance de taille, la double libération et la conservation du registre après refus. Le contrat concerne le chemin interprété Zig : les backends QBE/WASM conservent leurs primitives bump/no-op distinctes. Cette correction ne résout donc pas encore l'équivalence de durée de vie entre backends, ni l'absence de `Result` dans l'API Heaven `Array`. Elle ne prouve pas non plus la sûreté d'un pointeur arbitraire avant sa conversion : l'autorité est le registre local de l'Engine.

Aucun gain de performance n'est revendiqué. La CI doit exécuter les nouveaux tests sur le HEAD exact avant toute fusion.
