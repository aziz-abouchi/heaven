# GREEN & FAST — campagne #108 (2026-12-30)

## Provenance et intégrité

- Workflow : [run 52813737294](https://github.com/aziz-abouchi/heaven/actions/runs/52813737294), artefact `18265859651`.
- SHA-256 de l'archive : `b02342d01b820c3ffe5ff53467df01e4952070090730e3838fb7985fd9fecb3e`.
- Commit mesuré : `318e84ff777c04c263a10f8655cdba836ae35dc3`, commit de fusion synthétique de PR #961 (head `e2eb6f00b7c6d4cf16f10f9673c62f7a4014d26c`) dans main `2fa6e884a7b0eb00467d9cd03a00219ed97289ca`.
- Tree SHA : `81bd2d22d5c9350432ee38113b7a5c9733e5a551`.
- `dirty_before=false`, `dirty_after=false`; snapshots Git avant/après vides.
- Manifeste de benchmarks SHA-256 : `c539015b8baa04e10bc651dc91ae93c45e5142eceb793b85a3c77a839043794a`.
- Hôte : Linux 7.0.0-1018-aws, Intel Xeon 6975P-C, 4 CPU visibles, Python 3.12.3.
- Protocole : 3 warmups exclus, 101 processus frais par implémentation et charge, seed 108, 4 000 bootstrap resamples, IC 95 %. Toutes les sorties attendues correspondent.

Les neuf fichiers listés dans `SHA256SUMS` ont été vérifiés indépendamment : aucun hash divergent. L'artefact contient les captures SSA QBE, assembleur QBE, binaire natif et désassemblage `objdump -dr` pour `fib_recursive` et `memory_touch`.

## Résultats

Médianes murales en ms :

| Charge | Heaven | C | C++ | Rust | Zig | Go | Heaven/C |
|---|---:|---:|---:|---:|---:|---:|---:|
| sum_squares_3m | 3,523951 | 2,471909 | 2,466350 | 2,424636 | 1,430206 | 3,525802 | 1,426× |
| memory_touch_1m | 5,667327 | 4,599629 | 5,695191 | 5,643974 | 4,548359 | 5,733600 | 1,232× |
| fib_recursive_30 | 7,750996 | 3,533581 | 3,546003 | 4,625439 | 3,536573 | 5,669082 | 2,194× |

IC bootstrap 95 % des médianes Heaven :

- somme : 3,488018–3,542346 ms ;
- mémoire : 5,601712–5,690096 ms ;
- Fibonacci : 7,742182–7,776935 ms.

Autres médianes Heaven :

- CPU direct enfant : 2,660 / 5,015 / 6,567 ms ;
- RSS maximal : 14 040 / 14 628 / 15 108 KiB ;
- temps de build : 40,148 / 45,651 / 41,102 ms ;
- p95 mural : 3,584927 / 6,827233 / 7,824566 ms.

Énergie, allocations, octets alloués et octets copiés : non mesurés. CPU/RSS via `wait4` portent sur l'enfant direct, pas sur un arbre de processus non suivi.

## Inspection du code généré

Pour `memory_touch`, le SSA capturé ne contient aucun appel à `__peek_int64` ou `__poke_int64`. Les fonctions ciblées montrent les calculs `mul index, 8`, `add base, offset`, puis des opérations `loadl` / `storel`. Les helpers restent présents dans le runtime générique, mais les callsites de ces accès sont abaissés inline dans les fonctions inspectées.

C'est une observation structurelle vérifiée par le fichier SSA et ses empreintes. Elle ne démontre ni réduction du nombre total d'instructions machine sur tous les chemins, ni amélioration du temps d'exécution attribuable au lowering.

## Comparabilité et décision

1. **Somme.** Heaven utilise une récursion terminale alors que C/C++/Rust/Zig utilisent des boucles. Résultat et nombre de termes identiques, stratégie de contrôle différente.
2. **Mémoire.** Heaven utilise un parcours récursif différent des références itératives. L'écart mesuré ne permet pas d'isoler le coût de l'adressage, des appels ou du modèle mémoire.
3. **Fibonacci.** Charge non terminale plus proche dans sa structure de récursion, mais le code généré et les conventions ABI restent à profiler.

Les campagnes précédentes ne sont pas des comparaisons appariées avec #108. Aucun progrès ou recul temporel ne peut être déduit de leur juxtaposition.

**Décision :** l'artefact confirme que la capture de codegen fonctionne et que les callsites indexés sont abaissés directement dans le SSA observé. Il ne valide pas un gain de performance. Conserver le gate A/B apparié #946 : même hôte, mêmes fixtures, même toolchain, variantes contrôlées, ordre AB/BA randomisé, au moins 101 paires, sorties vérifiées et IC bootstrap des deltas.

## Correction de traçabilité

Le fichier `codegen/toolchain.txt` de cet artefact contient la clé historique `qbe_submodule`. Elle était mal nommée : le chemin `vendor/qbe-1.3` ne correspond pas à un sous-module Git dans ce checkout, et la commande `git -C` retourne le commit du dépôt Heaven. Le workflow est corrigé pour séparer explicitement `repository_commit`, `repository_tree_sha` et `qbe_binary_sha256`. Cette correction de métadonnées sera validée sur le prochain artefact, pas rétroactivement sur #108.
