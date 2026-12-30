# Stratégie backend (2026-10-26)

Synthèse des décisions D13, D14, D16, D17, D18. Chaque backend a un
rôle distinct. Ce ne sont pas des concurrents, ils sont
complémentaires.

## Tableau comparatif : statut des estimations

Le tableau historique ci-dessous contenait des ratios de performance, des coûts en sessions et des jugements de maturité sans protocole, versions, corpus ni sources associés. Ces valeurs ne sont pas des résultats benchmark vérifiés et ne doivent pas servir de critères d'acceptation. Elles sont retirées comme chiffres de référence.

| Backend | Atout architectural potentiel | Coût / risque à mesurer | Rôle actuel |
|---|---|---|---|
| QBE | Émetteur compact, compilation simple, cibles natives | Couverture MIR, qualité du code, link et ABI croisés | Backend natif existant |
| Cranelift | Compilation rapide, code machine multi-cible | Couverture des optimisations, runtime et coût d'intégration | Candidat à évaluer |
| LLVM | Optimisations matures, nombreuses architectures et ABI | Temps/mémoire de compilation, dépendance, taille et qualité du code | Candidat à prototyper |
| BEAM | Processus, supervision et distribution OTP | Modèle mémoire/GC et sémantique d'exécution | Backend/runtime spécialisé à étudier |
| JVM | Écosystème, JIT et outillage | Démarrage, warmup, GC et interopérabilité | Backend/runtime spécialisé à étudier |
| Heaven natif | Contrôle de bout en bout et indépendance | Coût de développement et de validation très élevé | Objectif long terme |

Aucun pourcentage de performance ni multiplicateur de vitesse de compilation n'est présumé. Les comparaisons doivent utiliser les profils de benchmarks documentés, des versions épinglées, les mêmes workloads et résultats, et publier les échantillons bruts ainsi que les limites de mesure.

## Ordre d'adoption

1. **QBE** (0 coût) : P5-D12bis. Valide QTT enforced, FBIP,
   benchmarks A/B.
2. **Cranelift** (1-2 sessions) : si QBE insuffisant (TCO, GC
   roots, perf). 80% LLVM, compilation rapide, production-ready.
3. **LLVM** (2-3 sessions) : release 1.0. Quand benchmarks
   justifient. 100% perf, comparaison équitable avec Zig.
4. **BEAM** (3-6 sessions) : OTP/concurrence/distribution.
   Backend secondaire, PAS principal (casse zéro-GC).
5. **JVM** (4-8 sessions) : écosystème Java, perf numérique.
   Backend tertiaire (casse zéro-GC et TCO).
6. **Heaven natif** (6-12 mois) : après bootstrap. Inspiré
   Caustic (39k LOC self-hosted) et Lamina (within 1.8x C).

## Compromis viable

Le compromis n'est pas un seul backend qui fait tout. C'est une
chaîne où chaque étape a un coût marginal décroissant :

- **QBE maintenant** : validation, itération
- **Cranelift demain** : perf/coût le plus viable
- **LLVM release** : performance maximale
- **BEAM/JVM** : options séparées, charges spécifiques
- **Heaven natif** : indépendance long terme

## Précédents à étudier

- **Cure** : types dépendants + FSM + OTP sur BEAM
- **Gleam** : statiquement typé sur BEAM
- **Scala 3 (Dotty)** : pipeline effacement pour JVM
- **Ballerina** : JVM surpasse son runtime natif (100x)
- **Caustic** : compilateur + assembleur + linker self-hosted
- **Lamina** : backend SSA-based multi-arch, zéro LLVM

## Ce que Heaven ne fera pas

- Reconstruire le calcul symbolique de Mathematica (SymPy/Sage
  via FFI).
- Reconstruire la base de connaissances (Wikidata/DBpedia).
- Affirmer une supériorité sur Zig sans benchmarks reproductibles.

**Performance :** Heaven ne renonce pas par principe aux boucles
numériques ni à la parité avec Zig. La cible de long terme est le
code Heaven compilé compétitif avec le code Zig compilé, avec des
gains possibles sur les charges bénéficiant de QTT, FBIP et des
optimisations interprocédurales. Cette cible reste à démontrer.

QBE, Cranelift et LLVM sont des étapes de backend ; ils ne changent
pas le principe Heaven-first. Le code métier reste en Heaven.

## Critères de décision par étape

**P5-D12bis** : QBE. Critère : benchmarks allocation montrent
Heaven ≥ Zig (avec QTT enforced).

**Après P5** : si écart > 2x sur charges non-numériques, Cranelift.
Critère : compilation < 1s, perf ≥ QBE.

**Release 1.0** : si benchmarks release justifient LLVM. Critère :
100% perf vs C, mais compilation lente acceptée.

**Long terme** : Heaven natif après bootstrap. Critère : benchmarks
D12 ≥ QBE/LLVM sur charges non-numériques.

## Voir aussi

- `_decisions.md` : D13 (QBE first), D14 (Heaven natif),
  D16 (BEAM), D17 (JVM), D18 (stratégie)
- `_emancipation_roadmap.md` : E1-E10
- `docs/STATUS.md` : état actuel des backends

## Mises à jour 2026-10-30 (soir) — selfhost natif

Le selfhost natif **fonctionne** : `bin/heaven.hvn` → ELF x86_64
(QBE), avec support :

- `main = EXPR` compilé (avant : seulement expression nue)
- `const_str` (strings littérales, `data $str_N`)
- `@puts`, `@printf`, `@getenv`, `@strcmp` (extern_call glibc)
- `@argv N` (ABI SysV, wrapper `l $main(l argc, l argv)`)
- Wrapper `ret %r` (exit code = valeur de dispatch)

Dettes connues (voir annexe G) : G.25 (multi-clauses), G.33 (`@argv`
fn user), G.34 (`@strcmp "str"` fn user), G.31 (workaround skip
fn_defs avec str_pool).

Voir `docs/book/src/39-selfhosting.md`.

<!-- QBE-FALLBACK-2026-11-16 -->
**Note infra (2026-11-16)** : `build.sh` a un fallback Wayback pour QBE 1.2
(c9x.me etait injoignable HTTP 000 pendant >1h). Le tarball archive
(SHA256 a6d50eb...5368225d) est identique a l upstream. Dette long terme :
Wayback peut disparaitre aussi. Option durable : commiter
`vendor/cache/qbe-1.2.tar.xz` (246 Ko) une fois, supprimer la dependance reseau.


## IR de cible et profils d'hôte

La MIR typée Heaven est commune et indépendante des backends. Chaque cible peut avoir un IR de lowering dédié (`JSIR`, `WasmIR`, `JVMIR`, `BEAMIR`, `QBEIR`), sans créer plusieurs MIR sémantiques. Le backend JavaScript n'implique pas le navigateur : `js-standalone`, `js-browser`, `js-node`, `js-deno` et `js-bun` sont des profils d'hôte séparés. De même, WASM freestanding et WASI sont des profils ABI/hôte distincts. JVM et BEAM nécessitent chacun leur propre IR de lowering, car leurs modèles de bytecode et d'exécution diffèrent. Voir [`_target_ir_host_profiles.md`](./_target_ir_host_profiles.md).
