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

> **État éditorial du README : 2026-12-25.** Les capacités évoluent avec le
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

Le dépôt fournit [`examples/fib.hvn`](examples/fib.hvn) :

```heaven
fn fib(n) = if n < 2 then n else fib (n - 1) + fib (n - 2)

fib 25
```

Exécuter le programme avec les deux moteurs disponibles :

```sh
./zig-out/bin/heaven run examples/fib.hvn
./zig-out/bin/heaven run-mir examples/fib.hvn
```

Compiler le sous-ensemble MIR/QBE en natif :

```sh
./zig-out/bin/heaven compile-qbe examples/fib.hvn -o ./fib
./fib
```

Résultat attendu : `75025`.

> Cet exemple conserve volontairement `if` : le sous-ensemble MIR/QBE
> documenté actuellement ne compile pas encore les fonctions à clauses
> paramétrées. Dans le langage et les exemples interprétés, préférer les
> équations multi-clauses et les gardes lorsque les cas s'y prêtent.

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

Le dernier instantané éditorial de statut dans
[`docs/STATUS.md`](docs/STATUS.md) et `docs/status.json` est daté du
**2026-12-25**. Il synthétise les jalons récents, mais ne remplace pas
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

## Workbench Web Hab (préversion)

Après compilation, démarrez le serveur HTTP Heaven natif :

```sh
./zig-out/bin/heaven --http-serve 8080
```

Pages disponibles :

| URL | Fonction |
|---|---|
| `/hab` | accueil Hab |
| `/hab/ide` | Workbench intégré : éditeur, REPL WASM, console Debug et Runtime Observatory |
| `/hab/repl` | REPL WASM |
| `/hab/dashboard` | Runtime Observatory |
| `/hab/docs` | documentation et liens d'outillage |
| `/api/egraph` | fallback natif : dernier snapshot JSON de la dernière saturation CAS terminée |

Le Workbench `/hab/ide` compose l'éditeur, le REPL WASM, le panneau Debug et le Runtime Observatory dans une même page. Cette composition reste transitoire : elle s'appuie sur des iframes et des assets Vessel historiques, et n'est pas encore une application Hab native unifiée. Le REPL WASM arme la capture one-shot à l'abonnement puis via `@egraph_arm` avant chaque commande ; `@egraph_snapshot` reste une lecture seule pour le fallback natif ; le REPL diffuse le dernier graphe capturé au panneau Observatory via `BroadcastChannel('heaven-egraph')`. Les exports `getEGraphSnapshotPtr/Len` exposent directement les octets dans la mémoire WASM, hors du buffer de sortie texte de 8 KiB. Il indique explicitement
l'attente d'un premier calcul. L'Observatory rend un graphe biparti classes↔nœuds,
avec filtre, sélection de classe et inspection des preuves de fusion (rendu borné).
Il affiche également le nombre d'objets `Engine.Process`, une estimation de la
capacité de leurs mailboxes/traces/liens, les compteurs/capacités des buffers
Core Store et les octets de chaînes internées via un buffer WASM statique,
sans allocation dans le Store. Les tailles des buffers sont exactes, mais
excluent les allocations internes des HashMap et de l'allocateur. L'estimation
processus n'est pas le RSS. Il ne fournit pas encore CPU/RSS hôte, allocations
attribuées, métriques par acteur/tâche ni flux de traces temps réel.

La démo séparée du runtime navigateur Hab construit récursivement un sous-ensemble sûr
d'arbres avec une allowlist de tags et des nœuds texte ; elle n'est pas encore
le renderer de l'IDE intégré. Les attributs et
événements déclaratifs ne sont pas encore pris en charge. Le panneau Debug
est une console de logs, pas encore un debugger pas-à-pas.

**Attention aux pages legacy :** `/dashboard.html` et le endpoint
`/telemetry` appartiennent au bridge Vessel historique. Ils ne sont pas
équivalents aux routes du serveur HTTP Heaven natif ci-dessus.

Voir [`docs/spec/_hab_workbench.md`](docs/spec/_hab_workbench.md) pour
la matrice des capacités et les prochaines étapes H0-H6.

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

- Tests Zig : <!-- DOCGEN:tests_zig -->540<!-- /DOCGEN -->.
- Tests Heaven : <!-- DOCGEN:tests_heaven -->1617<!-- /DOCGEN --> au total.
- Suite de régression : <!-- DOCGEN:test_regression -->98/98<!-- /DOCGEN -->.
- Fichiers de tests : <!-- DOCGEN:test_files_count -->153<!-- /DOCGEN --> fichiers, <!-- DOCGEN:test_files -->1519/1519<!-- /DOCGEN -->.
- Mesure générée le : <!-- DOCGEN:date -->2026-12-17<!-- /DOCGEN -->.

Ces nombres sont des résultats d'exécution datés, pas une garantie de
correction, de couverture exhaustive ou de soundness formelle. Une suite
rouge doit empêcher la publication de nouveaux chiffres verts.

La suite différentielle AST/MIR/QBE/WASM se trouve dans
`tests/diff/` ; son périmètre et ses rejets explicites sont définis par
les fixtures et le script `tests/diff/run.sh`.

## Documentation

### Livres

- [Livre v1](https://aziz-abouchi.github.io/heaven/) : édition historique.
  [Sommaire source](docs/book/src/SUMMARY.md).
- [Livre v2 bêta](https://aziz-abouchi.github.io/heaven/v2/) :
  édition en cours d'enrichissement.
  [Sommaire source](docs/book/src-v2/SUMMARY.md).
- [Guide de démarrage](docs/GETTING_STARTED.md) : installation, premier
  programme, exécution, compilation et limites.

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

## Licence

Apache-2.0.
