# GREEN & FAST — campagne #100 (2026-12-30)

## Statut et provenance

Campagne native terminée avec succès. Run [52808408346](https://github.com/aziz-abouchi/heaven/actions/runs/52808408346), artefact `18265263152`.

- SHA-256 de l'archive ZIP : `054d655376043596c76a2fd26b1a2b45b54fdcc0588238136b41e94de537af63`.
- Commit mesuré : `5c89accce11951fffbb8a9d210d74c4758cbc943`, commit de fusion synthétique de la PR #961.
- Tree SHA : `634fe0ed5c701235e5dc2ef8bdb261c9961ad292`.
- `dirty_before=false`, `dirty_after=false`; snapshots Git avant/après vides.
- Manifeste : `c539015b8baa04e10bc651dc91ae93c45e5142eceb793b85a3c77a839043794a`.
- Hôte : Linux 7.0.0-1020-azure, AMD EPYC 7763, x86_64, 4 CPU visibles, Python 3.12.3.
- Protocole : 3 warmups exclus, 101 processus frais par implémentation et par charge, ordre contrebalancé, seed 100, 4 000 bootstrap resamples, IC 95 %.
- Toutes les implémentations attendues ont réussi et toutes les sorties correspondent.

La CI associée, run [52808408360](https://github.com/aziz-abouchi/heaven/actions/runs/52808408360), est entièrement verte : static-contracts, vfs-manifest et build-and-test. Le job build-and-test a notamment exécuté les tests unitaires, le différentiel interpréteur/QBE/Wasmtime, le fuzz smoke (50 seeds), les tests fonctionnels, Hab, les doctests, les discriminateurs de soundness/proofs/MCP et les tests Studio headless.

## Résultats

Médianes murales en ms :

| Charge | Heaven | C | C++ | Rust | Zig | Go | Java | Node.js |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| sum_squares_3m | 4,8446 | 3,8376 | 2,8115 | 2,7100 | 2,8163 | 6,0808 | 41,2088 | 52,8072 |
| memory_touch_1m | 8,2336 | 7,0154 | 8,1203 | 8,0882 | 6,9897 | 9,1645 | 49,9368 | 72,0907 |
| fib_recursive_30 | 9,0715 | 4,8138 | 4,8233 | 5,8875 | 4,8147 | 8,0253 | n/a | n/a |

Ratios Heaven/C : **1,263×**, **1,174×**, **1,884×**.

IC bootstrap 95 % des médianes Heaven :
- somme : 4,8372–4,8559 ms ;
- mémoire : 8,1826–8,2638 ms ;
- Fibonacci : 9,0672–9,0745 ms.

Autres médianes Heaven :
- CPU direct enfant : 3,802 / 7,651 / 8,422 ms ;
- RSS max : 13 976 / 14 552 / 15 040 KiB ;
- build : 71,89 / 70,92 / 69,55 ms ;
- p95 wall : 5,0357 / 9,3831 / 9,1130 ms.

Énergie, allocations, octets alloués et octets copiés : **non mesurés**. CPU/RSS via wait4 portent sur l'enfant direct, pas sur un arbre de processus non suivi.

## Interprétation et comparabilité

1. **Somme.** Heaven utilise une récursion terminale alors que C/C++/Rust/Zig utilisent des boucles. Le résultat et le nombre de termes sont identiques, mais pas la stratégie de contrôle. Les écarts ne peuvent pas être attribués à une seule optimisation du backend.
2. **Mémoire.** Heaven est à 8,234 ms, contre 6,990 ms pour Zig, 7,015 ms pour C et environ 8,1 ms pour C++/Rust. Heaven utilise un parcours récursif différent des références itératives. Ce résultat ne permet pas d'isoler le coût de l'adressage, des appels ou du modèle mémoire.
3. **Fibonacci.** Heaven est à 9,072 ms, contre environ 4,814 ms pour C/C++/Zig. La charge non terminale rend les coûts d'appel plus comparables ; c'est la priorité de profilage.

L'hôte AMD EPYC 7763 diffère des hôtes des campagnes #96/#97. Les médianes de campagnes ne sont donc pas une série temporelle appariée et ne prouvent ni régression ni progression.

## Actions d'optimisation

- **QBE indexed-i64 (#946 / PR #961).** Le lowering direct reste un prototype. La campagne #100 ne constitue pas un A/B apparié et n'isole pas le coût des helpers. Maintenir le gate A/B sur même hôte, mêmes entrées et mêmes binaires, ordre AB/BA randomisé, au moins 101 paires et bootstrap des deltas.
- **Fibonacci (#899).** Profilage prioritaire de l'IL QBE, de l'assembleur et du désassemblage : appels, branches, spills, prologue/épilogue, ABI. Ne pas invoquer la TCO pour expliquer Fibonacci, qui est non terminal.
- **Contrôle de stratégie (#926).** Ajouter des variantes Heaven boucle/récursion strictement équivalentes, avec allocation, checksum, parcours et représentation identiques ; comparer par paires.
- **SCC MIR (#928).** Mesurer V/E, temps de compilation et mémoire avant de remplacer Floyd-Warshall. Ce chantier concerne le coût de compilation, pas les temps d'exécution de ces trois charges.
- **Typer (#889/#907).** Priorité correction/soundness. Le moteur HM `Infer` dans `src/core/types.zig` doit être distingué du `Typer` legacy réellement utilisé par `heaven check` et les diagnostics LSP. Aucun refactor de cache avant d'avoir établi cette frontière et les tests de correction.
- **Instrumentation.** Les captures SSA/assembleur/désassemblage ne figurent pas dans l'artefact #100 audité. Ne pas prétendre qu'elles ont été validées pour ce run ; rétablir un artefact codegen vérifiable avant de tirer des conclusions instructionnelles.

## Décision

Campagne propre et reproductible du commit indiqué, avec CI complète verte. Aucun gain causal du prototype QBE n'est démontré. Pas de revendication d'amélioration énergétique, d'allocation ou de copie. Promouvoir une optimisation uniquement après validation différentielle et A/B apparié, avec données brutes et incertitudes publiées.

Artefact brut : [heaven-green-fast-100-1](https://github.com/aziz-abouchi/heaven/actions/runs/52808408346).


## Correctif post-campagne — restauration des captures codegen

Après l'audit #100, la branche PR #961 réintroduit une étape dédiée qui compile les fixtures Heaven `fib_recursive` et `memory_touch`, conserve les fichiers SSA QBE, assembleur, binaire natif et désassemblage `objdump -dr`, consigne le commit du sous-module QBE et les empreintes des outils, puis vérifie un manifeste SHA-256 à chemins relatifs. Elle échoue si les callsites `__peek_int64`/`__poke_int64` restent dans le SSA mémoire. Un test de contrat est ajouté à la CI statique pour empêcher la suppression silencieuse de cette étape. Ces changements sont postérieurs au run #100 et ne sont donc pas validés par cet artefact ; ils doivent être validés par la campagne suivante sur le HEAD exact.
