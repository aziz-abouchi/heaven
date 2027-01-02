# MIR Structure V0 : validateur structurel Heaven-native

**Statut :** prototype ajouté dans `src/selfhost/compiler/mir_structure_validate_v0.hvn`, avec tests dans `tests/test_mir_structure_validate_v0.hvn`. Il n'est pas branché sur le type `MirFunction` de production et ne remplace aucune validation Zig.

## Périmètre vérifié

La représentation de test couvre les instructions `Const`, `Binary`, `Store` et `Phi`, ainsi que les terminators `Return`, `Jump` et `Branch`.

Le validateur vérifie :
- nombre de registres non négatif et indices de registres dans les bornes ;
- identifiants de blocs non négatifs et uniques ;
- existence du bloc d'entrée et des cibles de contrôle ;
- définitions de registres uniques à l'échelle de la fonction ;
- opérandes des instructions et des terminators dans les bornes ;
- phi placés avant les instructions ordinaires ;
- chaque entrée phi pointe vers un bloc existant qui possède une arête vers le bloc courant ;
- absence de prédécesseur dupliqué dans un phi ;
- admission bornée du nombre de blocs avant les parcours récursifs.

Les définitions sont propagées d'un bloc au suivant dans le parcours structurel. La portée de cette vérification est la fonction entière, pas un bloc isolé.

## Limites sémantiques

Ce prototype ne vérifie pas :
- que chaque registre utilisé a effectivement été défini ;
- l'ordre de définition et d'utilisation dans un même bloc ;
- la dominance inter-blocs ;
- la couverture complète des prédécesseurs par chaque phi ;
- l'accessibilité de tous les blocs ;
- les types, les quantités QTT, les effets, les capacités, les ABI ou la sûreté mémoire ;
- la préservation sémantique d'une transformation.

En particulier, l'acceptation d'un graphe par ce prototype ne constitue pas une validation SSA. La validation SSA V1 de production reste dans `src/core/mir/validate.zig` et demeure distincte.

## Complexité et ressources

La recherche d'un identifiant de bloc et la détection des définitions utilisent des listes. Le coût peut donc être quadratique dans le nombre de blocs ou de registres. La limite de blocs borne les parcours récursifs de ce prototype, mais ne borne pas le nombre de registres, le nombre d'instructions, la mémoire totale ni le temps CPU global.

Cette version est volontairement une tranche de portage lisible et testable, pas une optimisation. Une future version devra comparer une représentation compacte (bitsets ou index direct borné) à la version en listes, avec mesures séparées du temps, des allocations, des octets et des copies. Aucun gain n'est revendiqué.

## Trajectoire de remplacement Zig

1. Stabiliser la représentation MIR typée partagée et versionnée.
2. Ajouter un adaptateur direct depuis `MirFunction`, sans sérialisation texte.
3. Étendre les opcodes et diagnostics pour couvrir exactement `validate`.
4. Ajouter l'ordre des définitions, la disponibilité SSA, la dominance et la complétude phi.
5. Porter séparément les contrats de types, QTT et appels.
6. Comparer les résultats accept/reject à l'oracle Zig sur fixtures et fuzzing.
7. Activer Heaven en mode audit, puis en précondition fail-closed après équivalence.
8. Retirer le validateur Zig seulement après validation différentielle et revue de sécurité.

**Qualification :** implémentation et tests ajoutés sur une branche de travail. Leur exécution et leur comportement effectif restent à établir par CI. Ni « testé », ni « prouvé » avant cette validation.
