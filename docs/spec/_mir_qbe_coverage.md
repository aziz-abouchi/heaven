# MIR → QBE : matrice de couverture exhaustive

> État de référence : branche `chore/dismantle-vessel-phase3-2026-12-31`, Code inspecté au commit `095eb98bd7b1dba62c8fdb10881331a78c4661d5`.
> Cette matrice décrit les variantes de `src/core/mir/types.zig` et les responsabilités de `src/backend/mir_qbe.zig`. Une capacité n'est « couverte » que si le pont la transporte sans perte, Heaven l'émet, QBE la valide et un test différentiel vérifie son comportement.

## Inventaire MIR

| Famille | Variantes MIR | Obligations de l'émetteur Heaven |
|---|---|---|
| Constantes | `const_int`, `const_str` | Valeurs i64 exactes ; index de pool de chaînes et octets NUL-terminés |
| Arithmétique | `add`, `sub`, `mul`, `div`, `rem` | Opérations i64, sémantique de division/reste et cas limites |
| Bits | `band`, `bor`, `shl`, `shr` | AND/OR, shift gauche, shift arithmétique droit ; domaine du compte de shift |
| Comparaisons | `cmp_lt`, `cmp_eq` | Comparaisons signées i64 et normalisation booléenne |
| Mémoire globale | `load`, `store` | Collecte des symboles, définition des globals, accès i64 |
| Heap | `alloc`, `load_at`, `store_at` | Allocation alignée, offsets exacts, arithmétique d'adresse sans débordement |
| Appels | `call_user`, `extern_call` | Arity/ABI, symboles résolus, appels externes et valeurs de retour |
| Fonctions indirectes | `fn_ref`, `call_indirect` | Table globale déterministe, validation des références, appel indirect et arguments |
| SSA | `phi` | Entrées par prédécesseur, ordre/validité CFG, cas de blocs orphelins |
| Terminators | `jump`, `branch`, `ret`, `fallthrough` | Labels, branchement, retour ; rejet explicite d'un fallthrough non résolu |

## Capacités transverses du backend à préserver

- Fonctions MIR multiples (`fn_defs`), noms de symboles et paramètres.
- Table de fonctions indirectes triée et stable (`collectFtab`).
- Détection et émission TCO/SCC uniquement lorsque les conditions sémantiques sont satisfaites.
- Globals et chaînes littérales, y compris les références présentes dans les fonctions.
- Entrée `$heaven_main`, wrapper `$main`, résultats et arguments de programme.
- Profils libc et freestanding, sans référence interdite à libc/syscall dans le profil freestanding.
- Runtime QBE : allocation, accès mémoire, chaînes, conversions, syscall et helpers réellement requis par le MIR.
- Rejets explicites : appel non résolu, référence de fonction absente, fallthrough, store/runtime manquant, symbole externe invalide.
- Déterminisme de sortie, erreurs propagées, absence de fallback silencieux.

## État comparatif constaté

- **Zig** : le backend de production traite les variantes ci-dessus dans `emitInstr` / `emitTerm`, avec prétraitements CFG, phi, TCO, collecte globals/fonctions et runtime.
- **Heaven** : `mir_extended_v4.hvn` ne représente actuellement qu'un sous-ensemble expérimental (constante, binop Add/Sub/Mul/Div, jump, ret, call à deux arguments, if, alloc/store/load et closures expérimentales). Il ne représente pas encore le MIR complet, ses blocs structurés, ses listes d'arguments de longueur arbitraire, ses entrées phi, ses fonctions multiples, ses pools de chaînes, ses profils ni le runtime complet.
- Le Thin Bridge E2E construit maintenant le même petit programme de référence (constantes i64 40 et 2, addition, retour 42) et vérifie les formes QBE émises par Heaven. Il valide désormais le parseur QBE réel, mais pas encore l'édition de liens, l'exécution ni une comparaison native croisée Zig/Heaven. Les tests Zig `test_mir_qbe.zig` valident séparément l'exécution native contre `MirFunction.execute` ; le corpus n'est pas encore consommé par les deux émetteurs.
- Les expansions de closure actuelles ne sont pas équivalentes au contrat de `fn_ref`/`call_indirect` du MIR : elles ne doivent pas être considérées comme une implémentation valide.


## Premier corpus commun (C01)

Fixture partagée : `tests/backend/mir_qbe_common.tsv`.

| Cas | Programme | Zig | Heaven |
|---|---|---|---|
| C01 | `x = 40; y = 2; result = x + y; ret result` | Construit le MIR depuis la fixture, vérifie `MirFunction.execute`, puis compile et exécute le QBE natif. | Construit les ADT Heaven depuis la même fixture, vérifie les formes i64 et fait valider l'IL par le parseur QBE réel. |

**Limite actuelle :** le côté Heaven n'est pas encore lié ni exécuté. Les deux tests consomment bien la même fixture, mais l'égalité du résultat natif entre émetteurs reste à démontrer. Pas de mesure FAST/GREEN avant cette validation fonctionnelle.

## Conditions de couverture totale

Chaque ligne de l'inventaire doit avoir :
1. un constructeur Heaven et un encodage de pont testés structurellement ;
2. une émission QBE et un test unitaire positif ;
3. des tests négatifs pour les entrées invalides pertinentes ;
4. une validation indépendante par QBE, puis exécution native ;
5. un test différentiel contre Zig sur le même MIR, comparant résultats, sorties observables et erreurs (pas seulement le texte formaté) ;
6. une mesure FAST/GREEN sur corpus identique, séparant coût de construction du MIR, coût du pont, coût d'émission et coût QBE.

La couverture n'est complète que lorsque toutes les variantes et capacités transverses sont vertes sur le même HEAD. Une instruction « supportée » dans un ADT ou un test de chaîne ne suffit pas.

## Ordre de réalisation

1. Définir un schéma Heaven fidèle au MIR : fonctions, blocs, terminators, instructions, listes n-aires, phi, pools et métadonnées nécessaires.
2. Remplacer le pont ad hoc par une conversion exhaustive de `MirFunction` ; toute nouvelle variante Zig doit faire échouer explicitement le contrôle de couverture jusqu'à son ajout.
3. Construire l'émetteur Heaven par étapes, d'abord instructions pures, puis CFG/SSA, appels et mémoire, ensuite globals/runtime/ABI/profils.
4. Ajouter validation QBE + exécution + corpus différentiel, puis fuzzing des MIR valides et invalides.
5. Mesurer FAST/GREEN ; conserver Zig comme oracle et fallback jusqu'à parité totale démontrée.

