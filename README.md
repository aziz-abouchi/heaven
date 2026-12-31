# Heaven

**Heaven est un langage expérimental et un compilateur en construction.** Le dépôt
réunit un langage à syntaxe fonctionnelle, une représentation intermédiaire
(Core/MIR), plusieurs chemins d'exécution et des travaux de recherche sur les
types, les preuves et les systèmes concurrents.

L'objectif immédiat est concret : écrire un programme `.hvn`, l'exécuter,
puis compiler le sous-ensemble pris en charge en binaire natif. L'ambition
plus large (compilation certifiée, auto-hébergement, interopérabilité et
runtime distribué) reste jalonnée par des critères explicites. Elle ne doit
pas être confondue avec l'état livré.

> **État éditorial du README : 2026-12-31.** Les capacités évoluent avec le
> dépôt. Pour une fonctionnalité précise, consulter le statut, les tests et
> les contrats du sous-système concernés. Les documents de vision et de
> roadmap ne constituent pas des preuves d'implémentation.

## Démarrage rapide

Le compilateur est actuellement construit avec **Zig 0.15.2**. Un clone neuf
ne contient pas les dépendances natives du dossier `vendor/`. Le bootstrap
les prépare, construit Heaven et lance les tests.

```sh
git clone https://github.com/aziz-abouchi/heaven.git
cd heaven
zig version                 # attendu : 0.15.2
bash build.sh
```

Pour omettre la construction de l'artefact WASM pendant le bootstrap :

```sh
HEAVEN_NO_WASM=1 bash build.sh
```

Le binaire est produit dans `zig-out/bin/heaven`. Le script de bootstrap
télécharge les dépendances épinglées : un accès réseau est donc nécessaire
lorsqu'elles ne sont pas déjà présentes.

### Premier programme

Le premier parcours privilégie les équations et les clauses ordonnées :

```heaven
fib 0 = 0
fib 1 = 1
fib n = fib (n - 1) + fib (n - 2)

fib 25
```

Le fichier est disponible dans [`examples/fib.hvn`](examples/fib.hvn).
Sur `main` au 2026-12-30, deux chemins distincts coexistent encore :
`run` utilise l'évaluateur AST historique ; `run-mir` abaisse vers MIR
puis utilise l'interpréteur MIR. La convergence vers MIR comme moteur unique
est en cours, mais n'est pas encore intégrée à `main`. Voir
[`_leibniz_mir_plan.md`](docs/spec/_leibniz_mir_plan.md) et la [PR #967](https://github.com/aziz-abouchi/heaven/pull/967)
avant de considérer ces commandes comme équivalentes.

Commandes disponibles sur ce snapshot :

```sh
./zig-out/bin/heaven run examples/fib.hvn
./zig-out/bin/heaven run-mir examples/fib.hvn
```

Sur cette fixture, `run` échoue actuellement avec
`RecursionLimitExceeded`, tandis que `run-mir` renvoie `75025`.
Les clauses de base sont essayées avant la clause générale ; ce résultat
ne démontre pas la parité des moteurs pour les autres constructions.

### Premier binaire natif

Le backend QBE accepte également la fixture pédagogique à clauses
`examples/fib.hvn` :

```sh
./zig-out/bin/heaven compile-qbe examples/fib.hvn -o ./fib
./fib
```

Résultat observé : `75025`. Cette fixture prouve la prise en charge de
ce cas précis, pas celle de toutes les formes de fonctions à clauses,
patterns ou gardes. `examples/fib_qbe.hvn` reste un exemple alternatif
à base de `if`, mais n'est pas nécessaire pour compiler Fibonacci en QBE.
Un rejet explicite d'une construction par QBE indique une limite du
backend, pas une compilation réussie.

L'outillage développeur et ses contrats sont décrits dans
[`docs/TOOLING.md`](docs/TOOLING.md). Le diagnostic initial s'exécute avec
`python3 tools/heaven-doctor.py`.

Le parcours complet, les prérequis, les commandes de mesure et les limites
du backend sont décrits dans le [guide de démarrage](docs/GETTING_STARTED.md).
**Le backend MIR/QBE ne prend pas encore en charge tout le langage Heaven** :
un rejet explicite signifie que la construction est hors du sous-ensemble
compilable, pas qu'elle a été compilée avec succès.

## Ce qui existe et ce qui reste expérimental

| Domaine | État à lire correctement |
|---|---|
| Langage et REPL | Syntaxe et exécution disponibles, couverture inégale selon les constructions. |
| Core IR | Représentation à six formes primitives ; les extensions doivent être abaissées avant les consommateurs qui exigent le Core. |
| MIR | Chemin intermédiaire utilisé par l'interpréteur MIR et les backends ; son contrat définit un sous-ensemble. |
| Backend QBE | Compilation native réelle pour les programmes acceptés par le backend. |
| Backend WASM | Émission WebAssembly présente ; compatibilité et exécution dépendent du profil et des constructions utilisées. |
| Types et preuves | Travaux expérimentaux ; ne pas en déduire que tout programme est typé ou que toute preuve de surface est certifiée par un noyau complet. |
| QTT | Contrôle de multiplicité de surface partiel ; ce n'est pas encore une discipline quantitative complète intégrée à toutes les phases. |
| Acteurs et protocoles | Prototypes et mécanismes de portée limitée ; ne pas les assimiler à un runtime distribué de production. |
| Self-hosting | Jalons partiels ; le compilateur principal dépend encore de Zig. |
| HoTT cubique et univalence | Objectifs de recherche, pas des capacités actuellement livrées. |
| Transpilation universelle | Ambition à long terme ; aucun support général de Python, C, Rust ou JavaScript n'est revendiqué. |

Le registre `docs/STATUS.md` / `docs/status.json` a été rafraîchi le
**2026-12-31** pour dater explicitement le snapshot et ajouter les jalons
fusionnés récents. Ses tableaux détaillés restent une photographie du
2026-12-25, non un inventaire exhaustif vérifié sur le HEAD courant. Il synthétise les jalons récents, mais ne remplace pas
la vérification du code, des tests et de la CI avant une décision ou une annonce. Les limites connues
sont également consignées dans
[`docs/spec/_runtime_gaps.md`](docs/spec/_runtime_gaps.md),
[`docs/BACKENDS.md`](docs/BACKENDS.md) et
[`docs/MIR_CONTRACT.md`](docs/MIR_CONTRACT.md).

## Architecture en bref

Le dépôt sépare plusieurs responsabilités :

- **Frontend** : parsing, syntaxe de surface et élaboration.
- **Core IR** : représentation canonique et opérations de lowering.
- **MIR** : représentation de calcul consommée par l'interpréteur MIR et les backends.
- **Backends** : émission QBE pour le natif et émission WebAssembly.
- **Runtime et outils** : REPL, CLI, effets, prototypes d'acteurs, diagnostics et outillage.

Les six formes primitives du Core sont un contrat de représentation, pas
la preuve que chaque construction de surface est déjà implémentée ou
correctement abaissée. De même, plusieurs chemins d'exécution facilitent
la comparaison différentielle, mais ne démontrent pas à eux seuls leur
équivalence pour tous les programmes.

## Hab, framework web natif

Hab conserve son modèle de composants et ses transitions MVU en Heaven, et adopte les Web Components comme frontière navigateur : Custom Elements, Shadow DOM, slots et Custom Events. Un adaptateur expérimental (`hab/runtime/web_components.js`) et un renderer récursif sûr des arbres Heaven sont ajoutés. Le renderer accepte les tags HTML autorisés et les Custom Elements Hab enregistrés ; les attributs/props déclaratifs et la migration du Workbench existant restent à faire. Voir [`docs/spec/_hab_web_components.md`](docs/spec/_hab_web_components.md) et [`docs/spec/_hab_workbench.md`](docs/spec/_hab_workbench.md).

## Tests et fraîcheur des chiffres

Les valeurs ci-dessous sont maintenues par `scripts/docgen.py`. Ne pas les
modifier manuellement : exécuter `python3 scripts/docgen.py` après un build
et des suites de tests réussis, ou `python3 scripts/docgen.py --check`
pour vérifier leur fraîcheur. Les commandes de test ci-dessus reprennent
les profils sans réseau et ReleaseFast utilisés par la CI.

```sh
zig build -Dnetwork=false test
zig build -Dnetwork=false test-regression
zig build -Doptimize=ReleaseFast -Dnetwork=false test-files
python3 scripts/docgen.py --check
python3 scripts/status_gen.py --check
```

- Tests Zig : <!-- DOCGEN:tests_zig -->1078<!-- /DOCGEN -->.
- Tests Heaven : <!-- DOCGEN:tests_heaven -->1783<!-- /DOCGEN --> au total.
- Suite de régression : <!-- DOCGEN:test_regression -->97/97<!-- /DOCGEN -->.
- Fichiers de tests : <!-- DOCGEN:test_files_count -->161<!-- /DOCGEN --> fichiers, <!-- DOCGEN:test_files -->1686/1686<!-- /DOCGEN -->.
- Mesure générée le : <!-- DOCGEN:date -->2026-12-30<!-- /DOCGEN -->.

Ces nombres sont des résultats d'exécution datés, pas une garantie de
correction, de couverture exhaustive ou de soundness formelle. Une suite
rouge doit empêcher la publication de nouveaux chiffres verts.

La suite différentielle AST/MIR/QBE/WASM se trouve dans
`tests/diff/` sur ce snapshot de `main` ; son périmètre et ses rejets
explicites sont définis par les fixtures et le script `tests/diff/run.sh`.
La migration vers MIR comme oracle unique est liée à la convergence de
l'exécution et doit être reflétée ici après son intégration.

## Documentation

### Livres

- [Livre v1](https://aziz-abouchi.github.io/heaven/) : édition historique.
  [Sommaire source](docs/book/src/SUMMARY.md).
- [Livre v2 bêta](https://aziz-abouchi.github.io/heaven/v2/) :
  édition en cours d'enrichissement.
  [Sommaire source](docs/book/src-v2/SUMMARY.md).
- [Guide de démarrage](docs/GETTING_STARTED.md) : installation, premier
  programme, exécution, compilation et limites.
- [Variables d'environnement](docs/ENVIRONMENT.md) : reference des options du binaire, du build et des tests.
- [Apprendre le langage Heaven](docs/HEAVEN_LANGUAGE.md) : ordre de lecture,
  progression pédagogique, pipeline et statuts des fonctionnalités.
- [Guide pédagogique et lignées](https://aziz-abouchi.github.io/heaven/LEARNING_GUIDE.html) : parcours progressif, Haskell, Erlang/OTP, Idris 2, Lys, Rattle et Cubical Agda.
- [Benchmarks Green & Fast](bench/compare/README.md) : lancer les comparaisons reproductibles et lire les rapports.
- [Matrice des 15 langages](docs/spec/_benchmark_matrix.md) : profils, workloads et limites de comparabilité.
- [Interlude Green & Fast](docs/book/src-v2/interlude-benchmarks-green-fast.md) : comprendre les profils de benchmark, les mesures et leurs limites.
- [Contrat pédagogique](docs/spec/_learning_experience.md) : progression, exemples exécutables, illustrations et liens vers les spécifications.

### Documents de référence

- [État des fonctionnalités](docs/STATUS.md) : stable, partiel, roadmap,
  limites et éléments de preuve.
- [Roadmap produit](docs/PRODUCT_ROADMAP.md) : jalons et critères de sortie,
  sans promesse de date ni déclaration de versions déjà publiées.
- [Roadmap technique](docs/ROADMAP.md) : chantiers d'architecture.
- [Vision](docs/VISION.md) : direction de recherche, pas description garantie
  du logiciel livré.
- [Décisions d'architecture](docs/DECISIONS.md) : décisions et constats
  historiques à relire avec leur date.
- [Spécifications](docs/spec/) : contrats et limites par sous-système.
- [Inventaire de chaîne d'approvisionnement](docs/architecture/SUPPLY_CHAIN_INVENTORY.md) : toolchains, composants natifs, variantes de build et limites de preuve ; inventaire statique préliminaire, pas encore SBOM par artefact.
- [Exemples](examples/) : petits programmes et parcours reproductibles.

## Priorités de conception : infix, Green & Fast

La syntaxe de surface Heaven est **infixe par défaut** : les opérateurs
s'écrivent entre leurs opérandes et la précédence doit rendre les expressions
mathématiques lisibles. Les appels de fonctions restent sous la forme
fonctionnelle concise (`f x` ou `f (x + 1)`). Les formes préfixées et S-expr
restent utiles pour les représentations internes, l'interopérabilité et
certains outils, mais elles ne définissent pas le style recommandé pour le
code Heaven écrit par les utilisateurs.

**Green & Fast** est le second axe transversal : réduire les allocations,
copies, dépendances et travaux inutiles ; viser des compilations courtes,
des binaires sobres et une exécution efficace. Ces objectifs sont des critères
d'arbitrage et de mesure, pas des performances garanties par simple déclaration.

Les abstractions doivent tendre vers le **zero-cost** : aucune allocation,
indirection, copie ou opération supplémentaire par rapport à une implémentation
directe lorsque le compilateur peut les éliminer statiquement. Tout coût
inévitable doit rester explicite et mesurable.
Les optimisations doivent préserver la sémantique et être justifiées par des
mesures reproductibles.

La spécification de ces priorités et leurs garde-fous est dans
[`docs/spec/_style_infix.md`](docs/spec/_style_infix.md) et
[`docs/spec/_green_fast.md`](docs/spec/_green_fast.md).

## Direction du projet

Le travail suit trois axes qui doivent rester cohérents :

1. **Un outil utilisable** : build reproductible, CLI, diagnostics, exemples,
   tests et documentation fiables.
2. **Des garanties proportionnées aux preuves** : types, noyau de preuve,
   validation des transformations et tests différentiels, sans confondre
   leurs niveaux de garantie.
3. **Une interopérabilité progressive** : importer et compiler des sous-
   ensembles avec profils sémantiques explicites, sans promettre une
   traduction universelle prématurée.

Le nom **River** est utilisé comme nom de travail dans la roadmap pour
l'environnement d'exécution. Il n'est pas encore un renommage global ni
une marque dont la disponibilité aurait été vérifiée.

## Sécurité

Heaven reste expérimental et **n'est pas un bac à sable de sécurité**.
Ne pas l'utiliser comme frontière unique pour exécuter du code non fiable,
protéger des secrets ou isoler une charge de production. Les limites et les
garanties réellement disponibles sont suivies dans
[`docs/security/SECURITY_MODEL.md`](docs/security/SECURITY_MODEL.md) et
[`docs/spec/_trust_base.md`](docs/spec/_trust_base.md).

Pour signaler une vulnérabilité sans publier de détails exploitables, suivre
la procédure de [SECURITY.md](SECURITY.md). Les tests et comparaisons
différentielles ne garantissent pas l'absence de vulnérabilités.

## Contribuer

Pour une contribution, choisir une frontière précise (frontend, Core, MIR,
backend, runtime ou documentation) et ajouter des critères vérifiables :

- un contrat ou une spécification ;
- un cas positif ;
- un cas négatif ou un rejet explicite ;
- les tests concernés ;
- une mise à jour documentaire cohérente.

Les changements de documentation doivent préserver les marqueurs générés
et ne pas présenter une proposition, un prototype ou une analogie comme
une fonctionnalité stable.

## Compilation multi-cible et intégrations bidirectionnelles

Le Core/MIR générique actuel est un point de départ commun, pas un IR universel
déjà typé. Les profils JVM/JDK 25 et BEAM/OTP 29 sont des recherches
documentaires : aucun backend Heaven JVM/BEAM opérationnel n'est revendiqué.
Zig reste un bootstrap et adaptateur hôte transitoire, pas une cible de
production durable.

Pour chaque capacité, la stratégie doit choisir **Reuse**, **Adapt**, **Lower**
ou **Implement** après vérification de la compatibilité sémantique. Toute
intégration cible doit définir les chemins Heaven → cible et cible → Heaven,
avec une fidélité déclarée : Exact, Normalized, Partial ou Lossy. Voir
`docs/spec/_target_native_compilation.md`.

## Licence

Apache-2.0.

---
