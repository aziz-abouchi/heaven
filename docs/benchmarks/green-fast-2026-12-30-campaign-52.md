# GREEN & FAST — campagne statistique #52

**Statut : campagne propre d'intégration, non baseline main seule.**

## Provenance

- Dépôt : aziz-abouchi/heaven
- Workflow : [run #52783549321](https://github.com/aziz-abouchi/heaven/actions/runs/52783549321), campagne #52
- Artefact : 18253804938
- SHA-256 archive : ce810a37a9be37dce090e9c2fdb0ab3a584707f62661fd7edd94c1ef8511673f
- HEAD PR #944 : 88bef2e0609eabdff1213200155abf411bd5abf0
- Base main au lancement : ab5431759d504acd408d2c6ce7aa430b89fa5236
- Commit d'intégration mesuré : 2f1957d36ca3bed96d414c90e7a3bb2857843bec
- Tree SHA : a10de8cebc99a3bfaaa9a645190f1c9acd2f11ca
- État Git : dirty_before=false, dirty_after=false ; snapshots porcelain v2 vides
- SHA-256 manifeste : c539015b8baa04e10bc651dc91ae93c45e5142eceb793b85a3c77a839043794a
- Hôte : Linux 7.0.0-1018-aws, Intel Xeon 6975P-C, 4 CPU visibles, Python 3.12.3
- Protocole : 3 warmups exclus, 101 échantillons effectifs par implémentation, ordre équilibré/cyclique, seed 52, 4 000 rééchantillonnages bootstrap, IC 95 %
- Toutes les sorties attendues correspondent.
- Java et Node.js n'ont pas d'implémentation Fibonacci dans le manifeste.

Le workflow a mesuré le commit d'intégration synthétique PR #944. Après fusion squash de #944, le HEAD main 17849ed090d7b30b1d7058230752c1e84fa89b2e possède exactement le même tree SHA a10de8cebc99a3bfaaa9a645190f1c9acd2f11ca. **Le contenu source mesuré est donc identique à l'arbre de main actuel**, même si l'identifiant de commit inscrit dans l'artefact est le commit de fusion synthétique 2f1957d36ca3bed96d414c90e7a3bb2857843bec. Elle ne constitue pas un avant/après apparié avec #43.

## Temps d'exécution

Médianes en millisecondes.

| Charge | Heaven | C | C++ | Rust | Zig | Go |
|---|---:|---:|---:|---:|---:|---:|
| sum_squares_3m | 3,4854 | 2,4776 | 2,4639 | 2,4795 | 1,4342 | 3,4958 |
| memory_touch_1m | 6,7181 | 4,6679 | 5,5425 | 5,5894 | 4,5904 | 5,5972 |
| fib_recursive_30 | 7,7543 | 3,5345 | 3,5272 | 4,6121 | 3,5002 | 5,6737 |

Java : 27,5741 ms (somme), 32,4554 ms (mémoire). Node.js : 40,9906 ms (somme), 48,3497 ms (mémoire). Pas de mesure Fibonacci pour ces deux runtimes.

### Intervalles bootstrap 95 % Heaven

| Charge | Borne basse | Médiane | Borne haute |
|---|---:|---:|---:|
| Somme | 3,4791 | 3,4854 | 3,4971 |
| Mémoire | 6,6714 | 6,7181 | 6,7538 |
| Fibonacci | 7,7340 | 7,7543 | 7,7916 |

### Ratios Heaven / références

| Charge | C | Zig | Go |
|---|---:|---:|---:|
| Somme | 1,407× | 2,430× | 0,997× |
| Mémoire | 1,439× | 1,464× | 1,200× |
| Fibonacci | 2,194× | 2,215× | 1,367× |

Les ratios sont descriptifs de ces fixtures et de cet hôte. Ils ne constituent pas un classement général des langages.

## Ressources observées

| Mesure Heaven | Somme | Mémoire | Fibonacci |
|---|---:|---:|---:|
| CPU médian (ms) | 2,670 | 5,715 | 6,560 |
| RSS maximal médian (KiB) | 14 044 | 14 632 | 15 112 |
| Build (ms) | 40,02 | 40,36 | 39,00 |
| p95 mural (ms) | 3,5764 | 7,8427 | 7,8255 |

Énergie par processus, nombre d'allocations, octets alloués et octets copiés : **non mesurés** (null, pas zéro).

## Diagnostic

### Somme des carrés

Heaven est proche de Go sur cette charge (IC bootstrap qui se recouvrent), mais derrière C/C++/Rust et surtout Zig. Les stratégies de contrôle ne sont pas identiques : la comparaison reste descriptive. Vérifier la TCO QBE déjà présente et ajouter une variante boucle Heaven strictement équivalente avant d'attribuer l'écart au backend.

### Accès mémoire

Heaven est 1,439× plus lent que C et 1,464× que Zig. Les modèles mémoire et stratégies d'accès diffèrent. Ces chiffres ne désignent pas l'allocateur, les contrôles de bornes ou la localité comme cause. Comparer les variantes récursive et itérative dans Heaven, avec mêmes données, allocation, ordre d'accès et checksum.

### Fibonacci

C'est l'écart le plus net et la charge récursive non terminale la plus proche en stratégie. La TCO self-tail-call ne peut pas expliquer directement ce cas. Priorité au profilage du QBE et du code natif : appels, branches, spills, prologue/épilogue, ABI et compteurs disponibles.

## Actions d'optimisation

1. **Fibonacci : diagnostic avant transformation.** Capturer IL QBE, assembleur, binaire et désassemblage ; profiler séparément de la campagne chronométrée. Ne modifier le backend qu'après attribution d'un coût.
2. **Mémoire : comparaison de stratégies contrôlée.** Ajouter une variante itérative Heaven strictement équivalente à la récursive et comparer au même SHA.
3. **Intrinsics mémoire QBE (#946/#950).** Le code source montrait un chemin .extern_call vers les helpers __peek_int64 et __poke_int64. Le prototype inline à arité exacte vise à supprimer le passage ABI. C'est une hypothèse statique, pas un gain mesuré. Tests différentiels, inspection du code final et comparaison appariée AB/BA sont obligatoires.
4. **SCC (#928).** Mesurer le nombre de fonctions V, d'arêtes E, le coût de construction et le coût de l'algorithme dense avant de décider d'un remplacement par Kosaraju/Tarjan itératif.
5. **Typer (#840/#889/#907).** La soundness et la propagation des erreurs priment sur toute optimisation du cache d'inférence.

## Comparabilité avec la campagne #43

La campagne #43 et la #52 utilisent des commits et des hôtes différents. Leur variation ne doit pas être appelée gain ou régression. Pour établir un effet causal du prototype QBE, exécuter les deux versions sur le même hôte, mêmes entrées/sorties, même toolchain et ordre AB/BA, avec au moins 101 observations effectives et intervalles sur les deltas appariés.

## Conclusion

La campagne #52 fournit un point de mesure propre pour l'arbre d'intégration PR #944. Elle ne démontre aucun gain du prototype QBE et ne constitue pas une baseline main seule. Les mesures manquantes restent explicitement indisponibles.
