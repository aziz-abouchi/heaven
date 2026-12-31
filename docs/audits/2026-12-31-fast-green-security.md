# Audit FAST / GREEN / sécurité — 2026-12-31

> Périmètre : revue documentaire et statique du dépôt Heaven, de la branche
> `chore/dismantle-vessel-phase3-2026-12-31` et de la PR #1068. Ce document
> n'est ni un pentest indépendant, ni une validation d'exécution. Les points
> non exécutés ou non mesurés sont explicitement laissés ouverts.
>
> Références de révision : base `main` contrôlée `ea09b72edbc3051b9b36916aab6c371d2f2b9234` ; correctif de code Thin Bridge `eb817da3` ; HEAD documentaire de la branche au dernier contrôle `60cf44fdd9d9144daa990814c176160b0c001438`. Sur ce HEAD, aucun workflow PR n'a été créé et le statut GitHub reste `pending`. Les workflows CI, Developer tooling et Deploy Book/WASM REPL sont terminés avec succès sur le SHA main contrôlé.

## Résumé exécutif

| Axe | État observé | Conclusion |
|---|---|---|
| FAST | Benchmarks reproductibles présents, mais trois workloads contrôlés publiés montrent Heaven plus lent que Zig | Objectif de supériorité non atteint sur ces charges |
| GREEN | CPU/RSS et énergie package disponibles sous conditions ; allocations/copies non intégrées à la campagne standard | Sobriété non démontrée |
| Sécurité | Plusieurs contrôles CI et handles TCP/TLS dédiés ; acquisition de capabilities encore auto-attribuable, UDP et filesystem incomplets | Pas encore une sandbox de code hostile |
| Self-hosting | Émetteur Heaven et pont hôte en chantier ; E2E de #1068 non validé | Zig reste requis ; autonomie non acquise |

## 1. FAST — performance

### Preuves disponibles

L'issue #638 rapporte une campagne sur AMD EPYC 7763, Linux 7.0.0,
4 CPU visibles et 31 échantillons par workload, processus frais :

| Workload | Heaven | Zig | Rapport Heaven / Zig |
|---|---:|---:|---:|
| `sum_squares_3m` | 2,574 ms | 0,316 ms | 8,1× |
| `memory_touch_1m` | 7,622 ms | 4,104 ms | 1,9× |
| `fib_recursive_30` | 5,890 ms | 2,862 ms | 2,1× |

Ces résultats ne sont pas un classement universel. Les deux premiers workloads
comparent des stratégies différentes (récursion Heaven contre boucles natives).
Fibonacci utilise la même récurrence non terminale, mais reste un seul workload
et un profil de processus frais. Le rapport cité ne disposait pas de RSS ni
d'énergie package.

### Qualité de l'infrastructure de mesure

Points positifs :
- manifeste versionné avec SHA des sources, commandes, versions et unités de
  travail déclarées ;
- vérification des sorties avant acceptation des échantillons ;
- warmups, ordre contrebalancé, seed, répétitions et intervalles bootstrap ;
- mesure CPU/RSS du processus enfant direct via `wait4` quand disponible ;
- profilage Linux optionnel via `perf stat`.

Limites :
- les mesures processus frais incluent lancement et initialisation ; le
  steady-state long-vivant n'est pas couvert ;
- CPU/RSS du processus enfant direct n'incluent pas automatiquement ses
  descendants ;
- les workloads sum/memory ne contrôlent pas le même algorithme entre Heaven
  et les implémentations natives ;
- la campagne CI smoke de trois répétitions valide le runner, pas une
  conclusion statistique ;
- la compilation est rapportée avec un échantillon par implémentation dans
  le protocole actuel ; elle n'établit pas une comparaison cold/warm robuste ;
- les mesures d'octobre sur le temps de build et le binaire sont historiques,
  pas une baseline fraîche au HEAD de cette PR.

### Verdict FAST

**Infrastructure en progrès, performance insuffisante sur les trois charges
publiées.** Ne pas optimiser à l'aveugle : profiler QBE/native, mesurer les
appels, branches, instructions, cache misses, allocations et copies, puis
valider la correction par différentiel avant/après.

## 2. GREEN — mémoire, CPU, énergie

### Ce qui est mesuré

- Temps CPU et pic RSS du processus enfant direct via `wait4` sur POSIX.
- Énergie RAPL du package si le compteur est accessible et cohérent avant/après.
  Cette mesure inclut le bruit des autres processus et ne peut pas être
  attribuée à Heaven seul.
- Un compteur allocateur natif opt-in expose appels d'allocation, octets
  demandés cumulés, live/peak et échecs.

### Ce qui manque

- Le runner comparatif n'intègre pas automatiquement les compteurs
  `HEAVEN_ALLOC_STATS` dans les rapports JSON/CSV.
- `copied_bytes` reste indisponible.
- Allocations et mémoire cumulée ne sont pas déduites du RSS.
- Pas de mesure d'énergie par processus ; pas de résultats énergie/RSS attachés
  à la campagne #638.
- Les workloads services (idle, burst, saturation, long-run), p95/p99 et coût
  énergétique normalisé par requête restent à compléter.

### Verdict GREEN

**Aucune preuve suffisante de supériorité énergétique ou de sobriété mémoire.**
Conserver les valeurs indisponibles comme null ; ne pas présenter des octets
alloués comme RSS ni l'énergie package comme énergie du processus.

## 3. Sécurité

### Contrôles déjà présents

- CI avec permissions globales `contents: read`, actions épinglées sur SHA
  complet, Zig et Wasmtime vérifiés par SHA-256.
- Contrôles CI dédiés aux permissions CI, au runner navigateur fail-closed,
  à `postMessage`, WebRTC, manifestes de capacités et télémétrie bornée.
- Handles TCP/TLS détenus par Engine, kinds distincts et vérification de
  ressource pour les opérations documentées.
- Rejets explicites pour plusieurs handles inconnus, mauvais rôles et scopes
  incompatibles.

### Risques importants encore ouverts

1. **Acquisition self-service des capabilities (bloquant pour sandbox)** :
   `cap_acquire` permet encore au programme de demander les kinds connus.
   Il manque une politique de grants imposée par l'hôte. Le mécanisme actuel
   est un contrôle dynamique de handles, pas une frontière d'autorisation.
2. **UDP** : des sockets exposent encore des descripteurs OS bruts ; absence de
   table de handles Engine/provenance par socket ; timeout et réception ont
   encore une portée globale.
3. **Filesystem** : rejet des NUL et segments `..`, mais canonicalisation
   réelle, symlinks et TOCTOU restent non résolus.
4. **Couverture des effets** : chaque magic, syscall brut, FFI et chemin
   indirect doit être inventorié et relié à une capability. L'inventaire
   courant indique des trous.
5. **Leak checking CI** : `HEAVEN_NO_LEAK_CHECK=1` est activé pour la campagne
   rapide ; une campagne GPA plus large et stable reste nécessaire.
6. **Supply chain** : provenance/signature des artefacts, SBOM par release et
   analyse continue des dépendances restent à renforcer.
7. **Isolation** : la documentation de sécurité indique explicitement que le
   runtime actuel n'est pas un sandbox système pour exécuter du code natif
   hostile. WASM n'est sûr que dans la limite des capacités de l'hôte.
8. **Store** : certains accès invalides déclenchent encore un panic dans
   `Store.get`. Il faut garantir qu'aucune entrée non fiable ne peut faire
   atteindre ce chemin sans validation préalable.

### Verdict sécurité

**Durcissement réel de certaines frontières, mais sécurité d'exécution hostile
non démontrée.** Priorité aux grants hôte, handles UDP opaques, résolution
filesystem résistante aux symlinks/TOCTOU, couverture exhaustive des effets,
et campagnes mémoire/fuzzing.

## 4. Thin Bridge / self-hosting — constat associé

La revue du code de #1068 a identifié un défaut concret dans
`mkMirFn` : l'ADT `MirFn` déclare trois champs (`String`, `StrList`,
`InstrList`), mais l'ancien helper passait un seul argument. En outre,
plusieurs champs déclarés `String` étaient construits comme symboles et le
comparateur initial utilisait `getInt` pour comparer les littéraux.

Le commit `eb817da3` corrige :
- la construction des champs String en littéraux String du Store ;
- l'appel de `MirFn` avec ses trois champs ;
- la comparaison AST par `expr.structuralEql`, qui compare les littéraux
  structurellement.

**Statut : correctif poussé, non exécuté dans un build/test local ou CI à cette
date.** La PR #1068 reste ouverte. Le run CI antérieur échouait sur
`wasm32-freestanding` avant les tests ; le correctif WASM ultérieur doit
encore être exécuté sur le HEAD exact.

## 5. Priorités de correction

### P0 — avant toute fusion / affirmation de sécurité
- Obtenir un run CI complet sur le HEAD exact, incluant natif, WASM, E2E,
  MIR soundness, QBE et corpus différentiel.
- Confirmer le Thin Bridge E2E et faire compiler la sortie par QBE ; tester
  plusieurs constructeurs, listes récursives et fonctions représentatives.
- Ajouter une politique de grants hôte : imports et code non fiables à zéro
  capability par défaut ; aucune acquisition arbitraire depuis le programme.
- Ne pas qualifier Heaven de sandbox avant isolation effective.

### P1 — FAST/GREEN
- Produire une campagne 101+ répétitions sur hôte contrôlé, avec résultats
  bruts, CPU/RSS, énergie package si disponible et intervalles d'incertitude.
- Séparer workloads idiomatiques et algorithmiquement contrôlés.
- Intégrer les compteurs allocateur aux rapports sans les confondre avec RSS ;
  instrumenter les octets copiés.
- Ajouter profils long-vivants et benchmarks compilation cold/warm/incrémentale.
- Profiler les trois hotspots existants avant de changer le code.

### P1 — sécurité mémoire et ressources
- Remplacer les descripteurs UDP bruts par des handles opaques Engine.
- Résoudre les chemins filesystem sous une racine autorisée avec une stratégie
  résistante aux symlinks et TOCTOU.
- Étendre les campagnes GPA/leak-check, fuzzing et tests adversariaux.
- Compléter SBOM, provenance et signature des artefacts.

## Références du dépôt

- `docs/security/SECURITY_MODEL.md`
- `docs/spec/_capabilities_gap.md`
- `docs/spec/_performance_charter.md`
- `docs/spec/_benchmark_accounting.md`
- `docs/spec/_benchmark_matrix.md`
- `bench/compare/README.md`, `bench/compare/manifest.json`
- Issue #638 (mesures de performance) et #1012 (GREEN / ressources)
- PR #1068 (Thin Bridge)


## 6. MIR CFG — nouvelle revue des producteurs (2027-01-01)

Deux défauts de construction CFG ont été corrigés dans cette branche :

- `compileWhile` attache désormais le branchement de condition et la valeur de sortie normale au bloc final produit par `compileExpr`, plutôt qu'au bloc de condition initial ;
- `compilePow` utilise le bloc final après compilation de la base et de l'exposant pour l'initialisation, le saut d'entrée et les incoming initiaux des deux phi.

Les tests de régression correspondants sont présents dans `src/core/test_mir_soundness.zig`. Le test `compilePow` a été renforcé pour cibler exactement le phi du registre retourné et son prédécesseur initial. **Aucun de ces tests n'a été exécuté sur le HEAD actuel.**

Un troisième défaut reste ouvert : si les deux branches d'un `compileIf` terminent le contrôle (par exemple deux `break`), le compilateur conserve un merge sans incoming et le traite comme une continuation fallthrough. Le corps d'un `while` peut alors ajouter une arête de retour depuis ce bloc inaccessible. Le validateur SSA doit rejeter ce graphe (`UnreachableBlock`). La correction exige un état explicite « pas de continuation » propagé par le compilateur, ou un terminator `unreachable` pris en charge de bout en bout ; il ne faut ni inventer un `ret` ni affaiblir la validation.

Conséquence : la correction des deux premiers défauts n'établit pas l'exhaustivité CFG/SSA. Le contrat de contrôle terminé doit être résolu avant de déclarer les producteurs `compileIf`/`compileWhile` certifiés.
