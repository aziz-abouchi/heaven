# GREEN & FAST — campagne #62 avec prototype QBE inline

**Statut : campagne complète réussie, résultat descriptif du prototype, pas d'AB apparié.**

## Provenance

- Run : [52791732075](https://github.com/aziz-abouchi/heaven/actions/runs/52791732075)
- Artefact : 18257748040
- SHA-256 archive : 7fc796447627c8a400f67f6d9326b7faa5dbea329763a23bc4282ef9c4f0c1ad
- Commit d'intégration mesuré : 781a7bf175d7a74ce290b331d92035b5c9eff84d
- Tree SHA : d4c6901a57ca685fa09d57e478b4171c804660a4
- HEAD de branche lors du déclenchement : 4de9193c366614b5432bf45f182906bc848d382f
- Base main : 17849ed090d7b30b1d7058230752c1e84fa89b2e
- dirty_before=false, dirty_after=false ; snapshots porcelain v2 vides
- Manifeste benchmark SHA-256 : c539015b8baa04e10bc651dc91ae93c45e5142eceb793b85a3c77a839043794a
- Hôte : Linux 7.0.0-1018-aws, Intel Xeon 6975P-C, 4 CPU visibles, Python 3.12.3
- Hostname : ip-10-0-131-29
- Toolchain de capture : GCC cc 13.3.0 ; GNU objdump 2.42
- Protocole : 3 warmups exclus, 101 mesures effectives par implémentation, seed 62, ordre randomisé/counterbalanced, 4 000 bootstrap resamples, IC 95 %
- Toutes les sorties attendues correspondent : 101/101 pour chaque implémentation et workload.
- Énergie par processus, allocations, octets alloués et copiés : non mesurés (null).

Le commit mesuré est un commit de fusion synthétique de la PR #950. Son tree SHA est différent de celui de main baseline et contient le prototype QBE. Cette campagne n'est pas appariée à #52. Les deux runs ont le même modèle CPU et la même famille de noyau, mais des hôtes distincts (ip-10-0-138-178 pour #52 et ip-10-0-131-29 pour #62).

## Médianes d'exécution

Temps en millisecondes.

| Charge | Heaven | C | C++ | Rust | Zig | Go | Java | Node.js |
|---|---:|---:|---:|---:|---:|---:|---:|---:|
| sum_squares_3m | 3,5470 | 2,4866 | 2,4492 | 2,4844 | 1,5906 | 3,5488 | 29,0858 | 41,8925 |
| memory_touch_1m | 6,7952 | 5,6040 | 5,6006 | 5,6208 | 5,7343 | 5,6951 | 35,2161 | 50,7783 |
| fib_recursive_30 | 7,7569 | 3,5608 | 3,5477 | 4,6218 | 3,5408 | 5,6897 | — | — |

### IC bootstrap 95 % Heaven

| Charge | Borne basse | Médiane | Borne haute |
|---|---:|---:|---:|
| Somme | 3,5367 | 3,5470 | 3,5539 |
| Mémoire | 6,6827 | 6,7952 | 6,8695 |
| Fibonacci | 7,7480 | 7,7569 | 7,7681 |

### Ratios Heaven / références

| Charge | C | Zig | Go |
|---|---:|---:|---:|
| Somme | 1,426× | 2,230× | 0,999× |
| Mémoire | 1,213× | 1,185× | 1,193× |
| Fibonacci | 2,178× | 2,191× | 1,363× |

### Ressources Heaven

| Mesure | Somme | Mémoire | Fibonacci |
|---|---:|---:|---:|
| CPU médian (ms) | 2,677 | 5,836 | 6,620 |
| RSS médian (KiB) | 13 992 | 14 576 | 15 060 |
| Build (ms) | 40,84 | 42,38 | 42,12 |
| p95 mural (ms) | 3,7545 | 8,0076 | 7,8430 |

## Inspection du code généré

### memory_touch

La capture IL QBE et assembleur a réussi. Le contrôle automatisé ne trouve aucun appel aux symboles helpers __peek_int64 ou __poke_int64 dans les callsites du workload.

- Les fonctions helper restent présentes comme définitions QBE, mais ne sont pas appelées par le workload.
- Les boucles chaudes f476/f477 émettent directement le calcul d'offset et le load/store.
- L'assembleur natif montre les accès indexés directement, par exemple mov %rsi,(%rdi,%rsi,8) et mov (%rdi,%rax,8),%rax.
- Les fonctions f476/f477 sont abaissées en boucles avec backedge, sans appel helper dans les corps.

**Conclusion statique :** le lowering inline fonctionne sur le chemin mesuré et supprime les appels helpers de ce workload. Cela n'établit pas à lui seul un gain de temps.

### Fibonacci

Le QBE conserve deux appels récursifs directs à f475 dans le cas général, ce qui correspond à la récursion naïve non terminale. Le désassemblage montre aussi, pour les tests des cas de base, des séquences répétées de comparaison, sete, movzbl, movslq, cmove, cmp et branchement.

**Nouvelle hypothèse d'optimisation :** le lowering des booléens utilisés uniquement comme conditions pourrait éviter une matérialisation en entier 64 bits, et les deux tests des cas de base pourraient être combinés sans changer le comportement pour les entrées négatives. Cette piste doit être isolée, vérifiée sur l'ensemble des branches et mesurée ; aucune transformation n'est incluse dans ce rapport.

## Comparaison descriptive avec #52

| Charge | Heaven #52 | Heaven #62 | C #52 | C #62 | Zig #52 | Zig #62 |
|---|---:|---:|---:|---:|---:|---:|
| Somme | 3,4854 | 3,5470 | 2,4776 | 2,4866 | 1,4342 | 1,5906 |
| Mémoire | 6,7181 | 6,7952 | 4,6679 | 5,6040 | 4,5904 | 5,7343 |
| Fibonacci | 7,7543 | 7,7569 | 3,5345 | 3,5608 | 3,5002 | 3,5408 |

Les hôtes sont distincts. Heaven est légèrement plus lent en valeur absolue dans #62 sur somme et mémoire, tandis que C et Zig varient davantage, ce qui modifie fortement les ratios. La différence de ratio mémoire (1,439× vers C dans #52, 1,213× dans #62) n'est donc pas une preuve d'amélioration du patch. Il faut une campagne appariée sur le même hôte et des versions baseline/candidate compilées dans le même job.

## Limite de provenance de l'artefact

Dans l'artefact #62, SHA256SUMS couvre les fichiers SSA, assembleur, binaire et désassemblage, mais pas toolchain.txt, créé après la génération de la somme. Le workflow a été corrigé dans PR #950 pour ajouter explicitement toolchain.txt au manifeste de checksums. L'artefact #62 reste valide pour ses données et captures, mais cette réserve doit être conservée.

## Décisions

1. Conserver le lowering inline comme prototype expérimental ; aucun gain de performance n'est revendiqué.
2. Exiger une comparaison appariée AB/BA sur un même hôte et une même suite, avec mêmes données, sorties, toolchain et ordre randomisé.
3. Garder le profilage Fibonacci séparé : les appels récursifs sont réels et la piste booléenne est une hypothèse distincte.
4. Mesurer l'impact du lowering sur plusieurs tailles et workloads mémoire, pas seulement memory_touch_1m.
5. Conserver les métriques énergie/allocation/copies comme null tant qu'elles ne sont pas attribuables.


La capture #62 ne consigne pas le hash du binaire QBE : le script cherchait à tort sous zig-out, alors que build.sh le construit sous vendor/qbe-1.3/qbe. Le workflow de PR #950 a été corrigé pour identifier le binaire sous vendor, enregistrer la version épinglée et son SHA-256, puis inclure toolchain.txt dans SHA256SUMS. Cette correction s'appliquera aux campagnes suivantes ; elle ne modifie pas rétroactivement l'artefact #62.


## Vérification indépendante de l'archive

L'archive téléchargée a été vérifiée localement : SHA-256 `7fc796447627c8a400f67f6d9326b7faa5dbea329763a23bc4282ef9c4f0c1ad` et taille 143 820 octets. Les empreintes des huit fichiers codegen correspondent aux empreintes listées dans `codegen/SHA256SUMS` lorsqu'on remplace les chemins absolus du runner par les chemins relatifs `codegen/<fichier>`. Le manifeste de #62 n'est toutefois pas portable tel quel, car il encode `/home/runner/work/_temp/...`. Le workflow de PR #950 a été corrigé pour écrire des chemins relatifs et exécuter `sha256sum -c SHA256SUMS` avant l'upload. La prochaine campagne doit confirmer cette correction.

La matérialisation booléenne décrite dans la section Fibonacci n'est pas une découverte nouvelle : elle est déjà documentée comme F6 dans `docs/spec/_representation_model.md`. La capture #62 apporte une confirmation supplémentaire dans `memory_touch` (f476/f477). Le chantier proposé est donc le prolongement mesurable de F6, et non une nouvelle garantie ni une optimisation déjà réalisée.
