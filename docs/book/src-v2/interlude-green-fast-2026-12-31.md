# GREEN & FAST : smoke CI du 31 décembre 2026

> **Statut : diagnostic exploratoire, pas baseline de performance.**
> Snapshot historique : HEAD `da666712e31bb89c3db7a2c7c51379f087c9d281` (workflow CI `52968334155`), et non du main actuel. Les résultats ci-dessous proviennent de trois
> exécutions après trois échauffements par fixture.

## Mesures observées

Temps médian en millisecondes ; inférieur est meilleur.

| Fixture | Heaven | Zig | Rapport Heaven / Zig |
|---|---:|---:|---:|
| `sum_squares_3m` | 3,003 | 1,450 | 2,07× |
| `memory_touch_1m` | 6,520 | 4,562 | 1,43× |
| `fib_recursive_30` | 5,408 | 3,009 | 1,80× |

Les sorties des programmes ont été vérifiées. Sur ces trois fixtures seulement,
Heaven est plus lent que Zig. Ce constat ne constitue pas un classement général
et n'explique pas à lui seul la cause des écarts.

## Limites de mesure

- Trois exécutions effectives ne suffisent pas à établir une baseline robuste
  ni une supériorité statistique générale.
- Les stratégies ne sont pas toutes identiques : les charges somme de carrés
  et accès mémoire comparent des formes Heaven récursives à des références
  itératives. Fibonacci est la comparaison la plus proche.
- Le RSS observé est voisin de 13,9 MiB, mais l'outil mesure le processus enfant
  direct et non nécessairement tout l'arbre de processus ; les écarts de
  quelques Kio ne permettent aucune conclusion de supériorité mémoire.
- Les compteurs d'allocations/copies et l'énergie package sont indisponibles.
  Une donnée absente reste absente, jamais zéro.
- Le smoke CI ne remplace pas une campagne propre, appariée, randomisée et
  suffisamment répétée.

## Cibles de profilage

1. **Fibonacci récursif** : inspecter les appels, l'ABI, les prologues/épilogues,
   les spills, les branches et le code QBE/native généré.
2. **Somme de carrés** : comparer le coût de boucle, le lowering de la récursion
   terminale, les conversions et les contrôles.
3. **Accès mémoire** : mesurer allocation, copies, adressage, localité et
   contrôles bounds/ownership sans retirer de garde-fou sans preuve.

Chaque transformation doit être petite, attribuable et réversible, puis passer
les tests différentiels et une comparaison avant/après sur le même workload.
Le profilage et les optimisations sont suivis dans
[#638](https://github.com/aziz-abouchi/heaven/issues/638) ; la métrologie GREEN
est suivie dans [#1012](https://github.com/aziz-abouchi/heaven/issues/1012).

## Règle d'acceptation

Ne revendiquer un gain que si la sortie reste identique, les contrôles
sémantiques et de sécurité passent, et si les mesures appariées montrent un
bénéfice reproductible. Publier séparément durée, CPU, RSS du processus complet,
allocations, copies, taille binaire et énergie lorsque chaque compteur est
réellement disponible.

## Campagne de référence #96 — 101 processus (2026-12-30)

Le smoke ci-dessus reste un instantané historique à trois répétitions. Une campagne plus complète est disponible dans [le rapport détaillé #96](../../benchmarks/green-fast-2026-12-30-campaign-96.md) : 101 processus effectifs par implémentation et workload, trois warmups, ordre randomisé, seed 96, sorties vérifiées 101/101 et IC bootstrap 95 %.

| Charge | Heaven | Zig | Ratio Heaven/Zig |
|---|---:|---:|---:|
| `sum_squares_3m` | 4,7170 ms | 2,6826 ms | 1,758× |
| `memory_touch_1m` | 8,1281 ms | 5,9538 ms | 1,365× |
| `fib_recursive_30` | 7,9957 ms | 4,8071 ms | 1,663× |

**Limite essentielle :** la campagne mesure le tree synthétique du merge PR #950 (`80da8985`, tree `10a91b52`), pas `main`, et l'ordre randomisé n'est pas un A/B apparié. Ces valeurs sont descriptives, pas une preuve causale. Énergie, allocations et octets copiés restent non mesurés ; le RSS est celui du processus direct. Ne pas attribuer les ratios à un changement précis ni comparer directement cette campagne à #86 (machine différente).
