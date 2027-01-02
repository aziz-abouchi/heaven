# Collecte Heaven-native des besoins runtime QBE

**Statut :** scanner V1 sur un modèle Heaven typé des instructions MIR. Le modèle couvre les familles d'instructions déclarées dans `src/core/mir/types.zig`, mais il n'est pas encore connecté au `MirFunction` de production par un adaptateur compilé. Aucun helper de l'émetteur Zig n'est supprimé ou sélectionné par ce module.

## Modèle MIR

`src/selfhost/compiler/mir_model_v0.hvn` représente :
- les opérations arithmétiques et binaires ;
- les constantes, accès globaux et accès mémoire ;
- les blocs et leurs instructions ;
- les phi et leurs entrées ;
- les appels directs, externes et indirects ;
- les références de fonctions ;
- la fonction racine et les définitions de fonctions.

Le modèle est volontairement explicite et utilise des listes immuables. Il ne prétend pas encoder encore les métadonnées QTT, les types logiques, les pools de chaînes, les symboles globaux, les signatures ni les détails de provenance du MIR de production. L'adaptateur devra préserver ces informations lorsqu'elles sont nécessaires aux passes suivantes.

## Ce que le scanner couvre

- Le bloc racine et toutes les fonctions fournies dans la liste des fonctions émises.
- Les allocations, les appels externes connus, les références de fonctions et les appels indirects.
- Les noms et arités sont classifiés ensemble. Un nom connu avec une arité inattendue est conservé comme usage inconnu.
- Les appels externes non classifiés activent le mode conservateur et conservent tous les helpers ainsi que les symboles hôte.
- Les références et appels indirects demandent une table de fonctions, sans sélectionner à eux seuls les helpers runtime.
- Les accès `__peek_int64/2` et `__poke_int64/3` sont traités comme inline, conformément au code actuel de `emitInstr`. Une arité différente garde le helper générique.
- Les helpers d'allocation ferment leurs dépendances sur l'arène via `qbe_runtime_needs_v1.hvn`.

Le scan de toutes les définitions est conservateur par rapport à l'émission actuelle, qui ignore certaines fonctions ayant un `str_pool` local. Une réduction à l'ensemble atteignable ne sera autorisée qu'après définition et validation de la fermeture d'appels directs et indirects.

## Limites de fidélité

Le modèle Heaven est une représentation miroir, pas encore une vue directe de la structure Zig. La prochaine étape est un adaptateur explicite qui parcourt `root.blocks`, chaque `fn_defs[*].fn_mir.blocks`, les `extern_call`, `alloc`, `fn_ref` et `call_indirect`. Cet adaptateur doit être exhaustif : toute variante MIR non classée doit être rejetée ou conservée comme usage inconnu, jamais omise silencieusement.

## Validation requise avant activation

1. Différentiel adaptateur Heaven contre une collecte Zig indépendante sur le même MIR.
2. Corpus couvrant chaque variante de `Instr`, les appels externes par nom et arité, `fn_ref`, `call_indirect`, root et `fn_defs`.
3. Tests de rejet pour nom/arité inconnus et profil freestanding.
4. Comparaison exacte des symboles QBE émis avant/après.
5. Mesures du texte QBE, des sections BSS/data, du binaire, du temps de compilation et du RSS.

La présence des tests Heaven valide le modèle et ses règles, pas encore l'adaptateur ni la réduction effective du runtime.
