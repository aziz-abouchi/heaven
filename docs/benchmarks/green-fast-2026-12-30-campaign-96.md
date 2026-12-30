# GREEN & FAST — campagne #96 (2026-12-30)

## Provenance

- Workflow run : [52800261984](https://github.com/aziz-abouchi/heaven/actions/runs/52800261984)
- Artifact : `18260838708` (`heaven-green-fast-96-1`)
- Archive SHA-256 : `37765d4c6b3fee73e326d0177c83bc0171b01800f9b51ccfd0f4d4810c3ed504`
- Commit mesuré : `80da898509a809244da9b93338e04a2d2c2d461d` (merge commit synthétique du PR #950)
- Tree SHA : `10a91b52a6d7ea1bcd6229de2ad68d5b82018bbd`
- Dirty avant/après : `false/false`; snapshots Git avant/après vides.
- Hôte : Linux 7.0.0-1020-azure, x86_64, 4 CPU visibles, Python 3.12.3.
- Toolchain : QBE 1.3, binaire `vendor/qbe-1.3/qbe`, SHA-256 `157625e36262bbc5f185e8bab131a034f2779460e298e170b8a99c1fdc58f971`; GCC 13.3.0 ; GNU objdump 2.42.
- Méthode : 3 warmups exclus, 101 processus effectifs par implémentation, ordre randomisé, seed 96, 4 000 bootstrap resamples, IC 95 %.
- Toutes les sorties attendues correspondent : 101/101 pour chaque implémentation et workload.
- SHA256SUMS vérifié : huit fichiers codegen et `toolchain.txt` valides.
- `build-generated-files.txt` signale des modifications temporaires de README.md et docs/STATUS.md ; `post-build-git-status.txt` est vide (0 octet).

L'artefact mesure le tree de l'intégration synthétique PR #950, pas un commit main isolé. Son tree SHA permet de l'identifier exactement. Les valeurs sont une campagne descriptive, pas un A/B apparié.

## Médianes (ms)

| Charge | Heaven | C | C++ | Rust | Zig | Go | Java | Node.js |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| sum_squares_3m | 4.7170 | 2.6298 | 2.6518 | 2.7786 | 2.6826 | 4.8848 | 35.9144 | 44.1437 |
| memory_touch_1m | 8.1281 | 7.0481 | 7.0537 | 7.0221 | 5.9538 | 8.1488 | 45.4273 | 61.3462 |
| fib_recursive_30 | 7.9957 | 4.7907 | 4.8023 | 4.8221 | 4.8071 | 6.9291 | n/a | n/a |

Java et Node ne fournissent pas d'implémentation Fibonacci dans le manifeste. `n/a` n'est pas zéro.

## IC bootstrap 95 % de Heaven (ms)

| Charge | Borne basse | Médiane | Borne haute |
|---|---:|---:|---:|
| sum_squares_3m | 3.8362 | 4.7170 | 4.7399 |
| memory_touch_1m | 8.1156 | 8.1281 | 8.1526 |
| fib_recursive_30 | 7.9711 | 7.9957 | 8.0267 |

## Rapports Heaven / C

| Charge | Ratio | Interprétation |
|---|---:|---|
| Somme des carrés | 1.794× | Heaven plus lent |
| Accès mémoire | 1.153× | Heaven plus lent |
| Fibonacci | 1.669× | Heaven plus lent |

Un ratio supérieur à 1 signifie que Heaven prend plus de temps. Pour `memory_touch`, Heaven est proche de Go (8.1281 contre 8.1488 ms), mais reste derrière C/C++/Rust et Zig.

## CPU, RSS et compilation Heaven

| Charge | CPU médian | RSS médian | Build |
|---|---:|---:|---:|
| Somme des carrés | 3.430 ms | 14 068 KiB | 64.52 ms |
| Accès mémoire | 6.851 ms | 14 652 KiB | 67.06 ms |
| Fibonacci | 6.983 ms | 15 140 KiB | 64.66 ms |

Énergie, nombre d'allocations, octets alloués et octets copiés : `null` / non mesurés. RSS est le maximum du processus direct mesuré par `wait4`, pas une mesure du processus complet ou de son arbre.

## Lecture et optimisations à poursuivre

### 1. Accès mémoire QBE inline

L'inspection de `memory_touch.ssa` confirme les séquences d'indexation directe (`mul`, `add`, `loadl`, `storel`) et aucune instruction `call $__peek_int64` / `call $__poke_int64` aux callsites de ce workload. Les helpers génériques restent définis dans le module. Le manifeste SHA-256 valide les captures SSA, assembleur, binaire et désassemblage.

**Fait observé :** les appels helpers sont absents des callsites capturés.  
**Non démontré :** l'effet causal sur le temps d'exécution. Il faut l'A/B apparié #946.

### 2. Fibonacci

Les implémentations sont toutes non terminales et ont des stratégies récursives comparables. L'écart Heaven/C est 1.669×. C'est la meilleure cible de profilage immédiat : nombre d'appels, branches, spills, prologue/épilogue, ABI et instructions. Le désassemblage est disponible dans l'artefact. Aucun correctif TCO n'est justifié par cette charge, car elle n'est pas terminale.

### 3. Somme des carrés

Heaven est tail-recursive tandis que C/C++/Rust/Zig/Go utilisent des boucles. L'écart 1.794× est descriptif, pas une comparaison de stratégie identique. Prochaine expérience : deux variantes Heaven strictement équivalentes (boucle/MIR si disponible, récursion terminale) au même SHA, avec vérification des sorties et ordre apparié.

### 4. Accès mémoire

Heaven utilise une stratégie récursive en deux passes ; les références C/C++/Rust/Zig utilisent des boucles en deux passes. Les ratios ne permettent pas d'attribuer l'écart à l'allocateur, aux bounds checks ou à la localité. La prochaine expérience doit aligner algorithme, représentation, accès et checksum.

## Comparabilité inter-campagnes

La campagne #86 a été exécutée sur AWS Xeon 6975P-C, tandis que #96 tourne sur Azure Linux 7.0.0-1020-azure. Les résultats #86/#96 ne sont donc pas appariés et ne démontrent ni amélioration ni régression. Ne pas attribuer les variations au prototype QBE.

## Décision

- Le lowering QBE inline reste expérimental jusqu'à l'A/B apparié #946.
- Profilage Fibonacci prioritaire, sans prétendre que TCO manquante est la cause.
- Expérience boucle/récursion et mémoire alignée à préparer dans #926.
- Aucun gain d'énergie, d'allocation ou de copie revendiqué.
