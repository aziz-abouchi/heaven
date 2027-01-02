# Collecte Heaven-native des besoins runtime QBE

**Statut :** scanner V1 sur un modèle Heaven des faits MIR. Il n'est pas encore connecté au `MirFunction` de production par un adaptateur compilé. Aucun helper de l'émetteur Zig n'est supprimé ou sélectionné par ce module.

## Ce que le scanner couvre

- Le bloc racine et toutes les fonctions fournies dans la liste des fonctions émises.
- Les allocations, les appels externes connus, les références de fonctions et les appels indirects.
- Les noms et arités sont classifiés ensemble. Un nom connu avec une arité inattendue est conservé comme usage inconnu.
- Les appels externes non classifiés et les appels indirects activent le mode conservateur.
- Les références et appels indirects demandent une table de fonctions.
- Les accès `__peek_int64/2` et `__poke_int64/3` sont traités comme inline, conformément au code actuel de `emitInstr`. Une arité différente garde le helper générique.
- Les helpers d'allocation ferment leurs dépendances sur l'arène via `qbe_runtime_needs_v1.hvn`.

## Limites de fidélité

Le modèle `QbeInstr` est une frontière de collecte, pas la représentation native Zig. Le scanner ne prouve donc pas que tous les cas de `Instr` sont convertis sans perte. La prochaine étape est un adaptateur explicite qui parcourt `root.blocks`, chaque `fn_defs[*].fn_mir.blocks`, les `extern_call` et les appels indirects, puis produit cette entrée Heaven. Cet adaptateur doit être exhaustif : toute variante MIR non classée devient `QbeExtern` inconnue ou un rejet, jamais un oubli.

Le scan de toutes les définitions est conservateur par rapport à l'émission actuelle, qui ignore certaines fonctions ayant un `str_pool` local. Une réduction à l'ensemble atteignable ne sera autorisée qu'après définition et validation de la fermeture d'appels directs et indirects.

## Validation requise avant activation

1. Différentiel scanner Heaven contre une collecte Zig indépendante sur le même MIR.
2. Corpus couvrant chaque variante de `Instr`, les appels externes par nom et arité, `fn_ref`, `call_indirect`, root et `fn_defs`.
3. Tests de rejet pour nom/arité inconnus et profil freestanding.
4. Comparaison exacte des symboles QBE émis avant/après.
5. Mesures du texte QBE, des sections BSS/data, du binaire, du temps de compilation et du RSS.

La présence des tests Heaven valide le modèle et ses règles, pas encore l'adaptateur ni la réduction effective du runtime.
