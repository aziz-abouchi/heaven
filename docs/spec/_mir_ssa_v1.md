# MIR V1 : dominance SSA et disponibilité des registres

**Statut :** première implémentation opt-in dans `src/core/mir/validate.zig`, tests unitaires ajoutés à `src/core/test_mir_soundness.zig`. CI de cette branche à venir. Ce validateur n'est pas encore un vérificateur de types ni de QTT.

## Objectif

V0 vérifie les bornes, blocs, définitions uniques, terminators et références phi vers des prédécesseurs. Il ne suffit pas pour garantir qu'un registre est défini sur tous les chemins menant à son utilisation.

V1 ajoute trois obligations SSA :

1. chaque registre utilisé possède une définition ou figure explicitement dans la liste des paramètres d'entrée ;
2. une définition locale précède son utilisation ;
3. une définition située dans un autre bloc domine le bloc d'utilisation.

Les opérandes phi sont traités sur l'arête provenant de leur bloc prédécesseur, et non au point d'entrée du bloc qui contient le phi.

## API et paramètres

`mir.mir_validate.validateSsa(function, parameter_regs)`

Le lowering racine expose maintenant ce contrôle en mode opt-in avec `HEAVEN_VALIDATE_MIR_SSA=1`. Le root reçoit explicitement une liste vide de paramètres formels ; chaque `FnDef` transmet son champ canonique `param_regs`. La variable absente, vide ou égale à `0` laisse le comportement historique inchangé. Ce mode sert à auditer le corpus avant de faire de V1 une précondition du premier optimiseur ; il n'active aucune transformation MIR.

Le second argument est obligatoire. Cette décision est volontaire : la structure `MirFunction` n'expose pas encore une table canonique des paramètres d'entrée. V1 refuse donc de déduire qu'un registre non défini est nécessairement un paramètre.

Le validateur rejette les blocs inatteignables dans cette première version. Cela évite de donner une garantie implicite sur un sous-graphe ignoré. Une politique explicite de blocs inatteignables sera traitée ultérieurement, avec la sémantique des blocs supprimés et des régions exceptionnelles.

## Algorithme et coûts

- Calcul de l'accessibilité depuis le bloc d'entrée.
- Calcul itératif des ensembles de dominance par intersection des prédécesseurs.
- Indexation des blocs et positions de définition par registre.
- Vérification des utilisations ordinaires, des terminators et des entrées phi.

L'implémentation actuelle utilise une matrice booléenne de dominance : mémoire en (O(B^2)), avec (B) le nombre de blocs, et un coût de convergence dépendant de la profondeur du graphe. Ce choix privilégie la simplicité d'audit pour V1. Il ne doit pas être confondu avec l'algorithme de Lengauer-Tarjan ; une représentation bitset compacte et un algorithme plus efficace pourront remplacer cette base après mesure.

Ce passage est explicite et hors du chemin chaud de compilation. Il doit être profilé sur des CFG représentatifs avant d'être activé par défaut.

## Tests

Le jeu de tests couvre :

- paramètres d'entrée explicitement déclarés ;
- usage avant définition dans un même bloc ;
- définition qui ne domine pas un usage sur une autre branche ;
- phi complet avec deux prédécesseurs ;
- phi incomplet auquel manque une entrée.

Les tests négatifs sont aussi importants que les tests positifs : un validateur qui accepte les bons graphes mais aussi les graphes invalides n'apporte aucune garantie.

## Ce que V1 ne démontre pas

V1 ne valide pas :

- la compatibilité des types logiques des opérandes ;
- les quantités QTT et l'usage linéaire ;
- les effets, capacités, ABI et conventions d'appel ;
- la sûreté des accès mémoire ;
- la correction sémantique d'une transformation ;
- la correction de l'implémentation du validateur lui-même.

Les prochaines couches restent distinctes : V2 types SSA, V3 QTT, V4 layout/ABI, V5 effets/capacités. Une preuve formelle de ces propriétés exigera une spécification mécanisée et un certificat vérifié par un noyau indépendant. La CI et les tests établissent uniquement le statut testé.
