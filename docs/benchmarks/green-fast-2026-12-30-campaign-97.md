# GREEN & FAST — campagne #97 (2026-12-30)

## Statut et provenance

Campagne native terminée avec succès. Run [52807013516](https://github.com/aziz-abouchi/heaven/actions/runs/52807013516), artefact `18264752915`.

- SHA-256 de l'archive ZIP : `a7a603051516cd35b70783b77492b957e9904c42e34e43f6c0f6117a21ff1829`.
- Commit mesuré : `ed086453cb3e437eb6099070f6832c54ed184e27`.
- Tree SHA : `c09e7cade48bbf5dd15ff0d6979140122574d6c9`.
- `dirty_before=false`, `dirty_after=false`; snapshots Git avant/après vides.
- Manifeste : `c539015b8baa04e10bc651dc91ae93c45e5142eceb793b85a3c77a839043794a`.
- Hôte : Linux 7.0.0-1020-azure, x86_64, 4 CPU visibles, Python 3.12.3.
- Toolchain C/C++/Rust/Zig/Go/Java/Node consignée dans le JSON brut.

L'artefact correspond à un commit de la branche PR #961 antérieur au HEAD le plus récent. La campagne #98 est déclenchée sur le HEAD actualisé et reste la validation de référence pour ce dernier.

## Protocole

3 warmups exclus, 101 processus frais par implémentation et par charge, ordre d'exécution randomisé, seed 97, 4 000 bootstrap resamples, IC annoncé à 95 %. Toutes les exécutions ont réussi et chaque sortie correspond à la sortie attendue. Le JSON brut conserve les échantillons, commandes, versions, temps de build, CPU et RSS.

## Résultats

Médianes murales en ms :

| Charge | Heaven | C | C++ | Rust | Zig | Go | Java | Node.js |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| sum_squares_3m | 3,6930 | 2,7000 | 2,6364 | 2,6684 | 2,6930 | 3,7212 | 30,9797 | 34,7138 |
| memory_touch_1m | 6,9151 | 5,8572 | 6,8919 | 7,0009 | 5,9062 | 6,9429 | 38,7878 | 46,7294 |
| fib_recursive_30 | 6,8471 | 3,6789 | 3,6746 | 4,7387 | 3,6807 | 5,7924 | n/a | n/a |

Ratios Heaven/C : **1,368×**, **1,181×**, **1,861×** respectivement.

Autres médianes Heaven :
- CPU direct enfant : 3,138 ms / 5,932 ms / 5,602 ms.
- RSS max : 14 132 KiB / 14 712 KiB / 15 200 KiB.
- Build : 60,07 ms / 58,44 ms / 58,14 ms.
- p95 wall : 4,7978 ms / 6,9928 ms / 6,8999 ms.

Énergie package, allocations, octets alloués et octets copiés : **null, non mesurés**. Le CPU/RSS via wait4 porte sur l'enfant direct, pas sur un arbre de processus non suivi.

## Lecture technique

1. **Somme des carrés.** Heaven est à 3,693 ms contre 2,636–2,700 ms pour C/C++/Rust/Zig, et 3,721 ms pour Go. Heaven utilise une récursion terminale alors que les références C/C++/Rust/Zig utilisent des boucles. La comparaison porte sur le même résultat et le même nombre de termes, pas sur une stratégie de contrôle identique.
2. **Accès mémoire.** Heaven est à 6,915 ms, proche de C++ (6,892 ms), Rust (7,001 ms) et Go (6,943 ms), mais derrière C (5,857 ms) et Zig (5,906 ms). Heaven emploie des fonctions récursives fill/read ; C/Rust/Zig utilisent des boucles. Cela ne permet pas d'isoler le coût des accès, des contrôles, du code généré ou de la stratégie.
3. **Fibonacci.** Heaven est à 6,847 ms contre 3,675–3,679 ms pour C/C++ et 3,681 ms pour Zig. C'est le meilleur signal de profilage parmi ces charges, car la récurrence non terminale et les appels récursifs sont plus proches. Rust et Go ont leurs propres écarts de stratégie/compilation.

## Actions d'optimisation

- **QBE indexed-i64 (#946 / PR #961).** Le lowering direct de `__peek_int64`/`__poke_int64` reste un prototype. Il retire des callsites helpers dans l'IL observé, mais cette campagne ne démontre pas que cette transformation cause un gain. L'A/B apparié sur le même hôte, même SHA, mêmes entrées et mêmes sémantiques reste obligatoire.
- **Fibonacci (#899).** Prioriser le profilage du code QBE et de l'assembleur : appels, branches, spills, prologue/épilogue, ABI et compteurs matériels si disponibles. Ne pas attribuer le gap à la TCO : Fibonacci est non terminal.
- **Contrôle de stratégie (#926).** Ajouter des variantes Heaven boucle/récursion strictement équivalentes pour somme et mémoire, même allocation, checksum, parcours et représentation. Mesurer les deltas appariés AB/BA.
- **SCC MIR (#928).** Séparer ce coût de compilation du temps d'exécution des workloads. Mesurer V/E et coût réel avant de remplacer Floyd-Warshall par Tarjan/Kosaraju.
- **Typer (#889/#907).** Priorité correction/soundness, pas performance : résoudre le désaccord de représentation HM avant toute optimisation du cache.

## Décision

Cette campagne constitue une mesure propre et reproductible du commit indiqué, pas une preuve de gain de la PR #961 et pas une comparaison temporelle directe avec #96 (les commits/conditions de campagne ne sont pas identiques). Pas de revendication d'amélioration énergétique, d'allocation ou de copie. Promouvoir une optimisation uniquement après tests différentiels et A/B apparié avec résultats bruts et incertitudes publiés.

Artefact brut : [heaven-green-fast-97-1](https://github.com/aziz-abouchi/heaven/actions/runs/52807013516).
