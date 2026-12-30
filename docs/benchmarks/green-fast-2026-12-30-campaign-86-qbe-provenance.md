# GREEN & FAST — campagne #86, validation de provenance QBE

**Statut : campagne terminée avec succès ; résultat descriptif, non apparié, aucun gain causal attribué au prototype QBE.**

## Provenance

- Workflow run : [52794381662](https://github.com/aziz-abouchi/heaven/actions/runs/52794381662)
- Artefact : `18259781704`
- Archive SHA-256 : `e5b049e97e2e2625196aaf654ad7c68f379f254d3349a449c092eb65a66d6cfc`
- HEAD PR #950 au déclenchement : `2db253cefc609de893e6891870f34f6530878d8c`
- Commit d'intégration mesuré dans le JSON : `ec9382245ca1af27653fc4904d48c1760ca84e35`
- Tree SHA : `58807139b2e6e0946fdacc943708a9540d6a9444`
- `dirty_before=false`, `dirty_after=false`, snapshots porcelain v2 vides
- Manifeste benchmark SHA-256 : `c539015b8baa04e10bc651dc91ae93c45e5142eceb793b85a3c77a839043794a`
- Hôte : Linux 7.0.0-1018-aws, Intel Xeon 6975P-C, 4 CPU visibles, Python 3.12.3
- Hôte : `ip-10-0-130-224`
- Protocole : 3 warmups exclus, 101 mesures effectives par implémentation, seed 86, ordre randomisé, 4 000 bootstrap resamples, IC 95 %
- Toutes les sorties attendues correspondent pour les exécutions réussies.
- Énergie, allocations, octets alloués et octets copiés : non mesurés (`null`).

Le commit du JSON est un commit d'intégration de PR ; il ne doit pas être présenté comme le SHA du HEAD de branche. La campagne est propre avant/après, mais n'est pas appariée à #62 : hôtes distincts, même modèle CPU et famille de noyau. Aucun delta #62/#86 ne prouve une amélioration ou régression du patch.

## Médianes d'exécution

Temps en millisecondes, 101 mesures effectives par implémentation.

| Charge | Heaven | C | C++ | Rust | Zig | Go | Java | Node.js |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| sum_squares_3m | 3,5408 | 2,4698 | 2,4626 | 2,4744 | 1,4033 | 3,5567 | 28,1462 | 41,2913 |
| memory_touch_1m | 5,8158 | 5,5943 | 5,7063 | 5,6696 | 4,5759 | 5,6629 | 34,5127 | 49,6124 |
| fib_recursive_30 | 7,8023 | 3,5210 | 3,5332 | 4,6127 | 3,5349 | 5,6877 | — | — |

### IC bootstrap 95 % Heaven

| Charge | Borne basse | Médiane | Borne haute |
|---|---:|---:|---:|
| Somme | 3,5352 | 3,5408 | 3,5466 |
| Mémoire | 5,6221 | 5,8158 | 6,6708 |
| Fibonacci | 7,7984 | 7,8023 | 7,8078 |

L'intervalle de memory_touch est sensiblement plus large que ceux des deux autres charges. Les médianes de ce workload doivent être lues avec cette dispersion.

### Ratios Heaven / références

| Charge | C | C++ | Rust | Zig | Go |
|---|---:|---:|---:|---:|---:|
| Somme | 1,434× | 1,438× | 1,431× | 2,523× | 0,996× |
| Mémoire | 1,040× | 1,019× | 1,026× | 1,271× | 1,027× |
| Fibonacci | 2,216× | 2,208× | 1,691× | 2,207× | 1,372× |

### Ressources Heaven

| Mesure | Somme | Mémoire | Fibonacci |
|---|---:|---:|---:|
| CPU médian (ms) | 2,629 | 5,395 | 6,587 |
| RSS médian (KiB) | 14 048 | 14 632 | 15 112 |
| Build (ms) | 40,92 | 40,51 | 41,61 |
| p95 mural (ms) | 3,8066 | 7,1557 | 7,8477 |

## Inspection indépendante des artefacts codegen

L'archive a été téléchargée et son SHA-256 vérifié. Dans `codegen/`, `sha256sum -c SHA256SUMS` réussit pour les huit captures et `toolchain.txt`.

- QBE version : 1.3.
- Binaire QBE : `vendor/qbe-1.3/qbe`.
- SHA-256 binaire QBE : `157625e36262bbc5f185e8bab131a034f2779460e298e170b8a99c1fdc58f971`.
- GCC : 13.3.0.
- GNU objdump : 2.42.
- `memory_touch.ssa` : zéro appel aux helpers `__peek_int64` et `__poke_int64`.
- Les opérations directes `mul`, `add`, `loadl` et `storel` sont présentes dans les fonctions concernées.
- Les helpers runtime restent appelés pour d'autres services, par exemple allocation/libération ; leur présence générale n'invalide pas le contrôle ciblé.

**Fait établi :** les callsites ciblés ont disparu de l'IL QBE du workload capturé, et les checksums couvrent les captures et l'identité QBE.

**Non établi :** un gain de temps, d'énergie ou d'allocation attribuable à ce lowering. #86 ne contient pas de baseline/candidate A/B appariée.

## Diagnostic et optimisations à poursuivre

1. **QBE memory intrinsics.** Conserver le prototype tant que les tests sémantiques et CI restent verts. La prochaine expérience doit comparer baseline et candidate dans le même job/hôte, AB/BA randomisé, mêmes fixtures, toolchain et sorties, au moins 101 paires. Publier deltas appariés et IC bootstrap ; abandonner ou réviser si le bénéfice n'est pas reproductible.
2. **Fibonacci.** L'écart reste important : Heaven/C 2,216×. Le workload est non terminal récursif ; le TCO self-tail-call ne l'explique pas. Profiler appels, branches, spills, prologue/épilogue et ABI avant toute modification.
3. **Branchement direct F6.** Étudier la fusion comparaison/terminator seulement si l'analyse SSA établit que le booléen n'a aucun autre consommateur. Préserver la matérialisation lorsqu'il est stocké, retourné, transmis ou réutilisé. Ajouter tests d'usages mixtes et différentiel QBE/WASM/interpréteur.
4. **memory_touch.** Heaven est à 1,040× C, 1,019× C++ et 1,027× Go sur cette campagne. La dispersion est large. Il faut une variante Heaven boucle contre récursion, puis profiler allocation, indexation, checks et localité ; ne pas attribuer l'écart à l'allocateur sans mesure.
5. **sum_squares.** Heaven est proche de Go (0,996×), mais à 1,43× de C/Rust/C++ et 2,52× de Zig. Les stratégies sont différentes (récursion terminale contre boucle). Construire des fixtures appariées boucle/boucle et récursion/récursion avant de conclure.

## Décisions

- #86 valide le nouveau protocole de checksums relatifs et l'identité du binaire QBE.
- #86 confirme le lowering direct au niveau IL, pas sa rentabilité.
- Ne pas fusionner #950 sur la seule absence des appels helpers.
- Garder énergie/allocation/copies à `null` tant qu'elles ne sont pas attribuables.
- Ne pas comparer #62 et #86 comme A/B : hôtes et arbres mesurés distincts.
- L'expérience causale reste suivie dans [#946](https://github.com/aziz-abouchi/heaven/issues/946), avec le profilage Fibonacci séparé dans [#899](https://github.com/aziz-abouchi/heaven/issues/899).


## Audit du nettoyage après bootstrap

L'artefact contient `build-generated-files.txt` avec `M README.md` et `M docs/STATUS.md`, tandis que `post-build-git-status.txt` est vide. Ce n'est pas une contradiction : le workflow capture d'abord les modifications produites par `build.sh`, puis restaure explicitement les fichiers suivis (`git restore README.md docs/STATUS.md`) avant de capturer le statut post-build. Le JSON confirme `dirty_before=false`, `dirty_after=false` et des snapshots vides. Le rapport conserve ainsi la trace du phénomène générateur tout en mesurant sur un arbre propre. Cette vérification a été confirmée par lecture du workflow de PR #950.


**Action de robustesse déclenchée par cet audit :** le workflow PR #950 vérifie maintenant que `post-build-git-status.txt` est vide après restauration des pages générées. Si le bootstrap laisse un changement suivi ou non suivi, le job échoue et affiche les chemins concernés. Ce garde-fou n'est pas rétroactivement testé par #86 ; il sera validé par la prochaine exécution du workflow.
