# Heaven / River — feuille de route produit

> Document de pilotage produit. Cette feuille de route décrit des résultats
> utilisables et vérifiables, pas une promesse de calendrier. Les statuts
> doivent être réconciliés avec `docs/STATUS.md`, les spécifications et la CI
> avant toute annonce de version.

## Thèse produit

**Heaven est un langage de programmation explicite et vérifiable. River est
l'environnement d'exécution qui fait vivre ses programmes, depuis un processus
local jusqu'à une fédération de machines autonomes.**

Le produit ne doit pas tenter de livrer immédiatement un « transpileur universel ».
Il doit gagner cette ambition par des produits intermédiaires qui ont chacun
une utilité autonome.

Le nom **River** est retenu ici comme nom de travail pour le runtime, à la suite
de la discussion de décembre 2026. Il ne devient pas un renommage global du
dépôt tant que la disponibilité juridique, les collisions logicielles et la
décision de nommage ne sont pas vérifiées. **Mote** peut rester un nom de concept
pour une unité d'exécution autonome, sans être une API ou un nom de composant
figé.

## Les produits

| Produit | Utilisateur | Valeur livrée |
|---|---|---|
| Heaven CLI | Développeur | Créer, vérifier, tester, compiler et diagnostiquer un programme |
| Heaven Language | Auteur de programmes | Un langage cohérent, documenté, avec types, effets et preuves |
| River Runtime | Déployeur / développeur système | Exécuter, superviser et mesurer des processus localement puis en réseau |
| Heaven Studio | Développeur | LSP, navigation, diagnostics, trous interactifs et retour du typechecker |
| Heaven Interop | Équipe de migration | Importer et exporter des sous-ensembles avec profils sémantiques explicites |
| Heaven Verified | Équipe critique | Vérifier indépendamment des transformations et certificats de compilation |

## Jalons produit

Les jalons 0.1 à 1.0 ci-dessous sont des **jalons produit proposés**, pas des
versions SemVer déjà publiées ni des tags Git. Le dépôt possède déjà des mentions
historiques de `0.1.0` ; avant toute publication, il faudra réconcilier ces
nombres avec une politique de versionnement explicite. Les jalons ne sont
franchis que lorsque les critères d'acceptation sont démontrés par des tests
reproductibles.

### 0.1 — Heaven Foundation

**Promesse :** un dépôt clonable et un outil en ligne de commande prévisibles.

Livrables :
- build reproductible depuis un clone propre, dépendances et versions documentées ;
- CLI cohérente, codes de sortie et diagnostics testés ;
- suite de régression, tests différentiels et fuzzing déterministes en CI ;
- documentation qui distingue stable, partiel, expérimental et recherche ;
- exemples exécutables vérifiés par la CI.

Critères de sortie :
- parcours clone → build → test → exécution documenté et automatisé ;
- aucune commande annoncée comme disponible sans test CLI ;
- échecs parse/compile/run observables sans sortie trompeuse ;
- versions de Zig, QBE et outils externes épinglées ou contrôlées.

### 0.2 — Heaven Language Alpha

**Promesse :** écrire des programmes non triviaux dans un langage dont les
règles sont compréhensibles et testées.

Livrables :
- syntaxe de base et grammaire maintenues ensemble ;
- Core et lowering avec invariants explicites ;
- types, ADT, pattern matching, inférence et erreurs de type cohérents ;
- QTT de surface raccordée au Core et au vérificateur, ou statut expérimental
  clairement affiché si le raccordement reste incomplet ;
- effets et modules avec exemples de bout en bout ;
- bibliothèque standard minimale, versionnée et testée.

Critères de sortie :
- corpus de programmes de référence accepté/rejeté de manière déterministe ;
- chaque garantie de type annoncée a un test négatif ;
- les limites du checker et du noyau sont publiées ;
- un petit projet peut être construit sans dépendre de magics non documentés.

### 0.3 — River Runtime

**Promesse :** exécuter des unités de travail isolées, observables et supervisées.

Livrables :
- modèle de processus et de mailbox stabilisé ;
- ordonnanceur dont les garanties (coopératif, préemptif, équité) sont
  mesurées et documentées séparément ;
- supervision, arrêt, redémarrage et propagation d'erreurs ;
- ressources, capacités, IO et budgets explicites ;
- métriques CPU, mémoire, allocations, latence et MTBF ;
- API locale stable avant toute promesse de distribution.

Critères de sortie :
- tests de charge reproductibles et tests de panne ;
- pas de confusion entre concurrence logique, parallélisme matériel et
  distribution ;
- garanties de reprise et de supervision précisément bornées.

### 0.4 — Heaven Interop

**Promesse :** comprendre et transformer des programmes étrangers sans
effacer leurs différences sémantiques.

Livrables :
- AST / IR d'import avec provenance ;
- profils sémantiques pour chaque source et cible ;
- premier sous-ensemble bidirectionnel choisi sur des cas réels ;
- tests différentiels entre exécution source, interpréteur Heaven et backend ;
- rapports explicites des constructions non représentables.

Critères de sortie :
- chaque profil déclare son périmètre, ses hypothèses et ses pertes ;
- pas de traduction silencieuse d'une sémantique inconnue ;
- corpus de conformité et de non-équivalence publié.

### 0.5 — Heaven Verified

**Promesse :** contrôler indépendamment certaines transformations du compilateur.

Livrables :
- certificats versionnés pour un ensemble restreint de transformations ;
- vérificateur indépendant et plus petit que le producteur ;
- validation de traduction Core → MIR, puis MIR → backend par étapes ;
- tests différentiels conservés comme preuve empirique complémentaire ;
- registre TCB, hypothèses, profils sémantiques et limites.

Critères de sortie :
- certificats malformés ou falsifiés rejetés ;
- transformations certifiées vérifiées par un composant indépendant ;
- aucune revendication de compilation entièrement prouvée tant que
  frontend, runtime, FFI et environnement ne sont pas couverts.

### 0.6 — River Federation

**Promesse :** fédérer des processus et des machines autonomes avec des contrats
de communication explicites.

Livrables :
- transport réseau et identité des nœuds ;
- découverte, authentification et capacités ;
- protocoles de session et supervision distribuée ;
- réplication / reprise avec modèle de cohérence documenté ;
- observabilité de cluster et déploiement reproductible.

Critères de sortie :
- tests multi-nœuds avec partitions, latence et pertes ;
- modèle de panne et de cohérence publiés ;
- aucune promesse « exactement une fois » sans preuve du protocole ;
- sécurité des capacités et des frontières de confiance auditée.

### 1.0 — Écosystème Heaven / River

**Promesse :** un environnement cohérent pour développer, vérifier, déployer et
faire évoluer des programmes Heaven.

Conditions :
- versions 0.1 à 0.6 livrées ou explicitement re-scopées ;
- compatibilité et politique de versionnement définies ;
- outils, bibliothèque, documentation et exemples alignés ;
- installation et mise à jour reproductibles ;
- projets externes pilotes et retours documentés.

## Trois axes qui avancent ensemble

1. **Produit utilisable** : CLI → langage → runtime → outils → bibliothèques.
2. **Garanties** : types → QTT → sémantique → tests différentiels → certificats
   → vérificateur indépendant.
3. **Interopérabilité** : AST → profils sémantiques → import/export → validation
   → fédération.

L'axe 1 doit fournir régulièrement des usages concrets. L'axe 2 doit éviter
que les promesses dépassent les preuves. L'axe 3 doit rester incrémental :
un sous-ensemble utile vaut mieux qu'une prise en charge universelle fictive.

## Indicateurs de maturité

- taux de réussite du corpus de programmes de référence ;
- divergence entre AST interpreter, MIR interpreter, QBE et WASM ;
- régressions, crashes, seeds fuzzing et reproductibilité ;
- temps de build, temps de compilation incrémentale et taille des binaires ;
- CPU, RSS, allocations, latence, équité et MTBF ;
- part du compilateur réellement auto-hébergée et reproductibilité du point fixe ;
- couverture des constructions par profil sémantique ;
- certificats émis, vérifiés et rejetés ;
- projets externes construits et maintenus sans patch local.

## Hors périmètre des premières versions

- transpilation complète de Python, C, Rust ou JavaScript ;
- Cubical HoTT / univalence intégrées au noyau de production ;
- continuations multi-shot sans modèle de ressources stabilisé ;
- fédération mondiale sans modèle de sécurité et de cohérence ;
- gestionnaire de paquets sophistiqué avant la stabilité des modules et ABI.

Ces sujets restent des axes de recherche ou des objectifs conditionnels, pas des
promesses de version.

## Règles de gouvernance

- Un statut « livré » exige code, test, CI et documentation cohérents.
- Une preuve mathématique, un test différentiel et un test unitaire ne sont
  jamais présentés comme des niveaux de garantie interchangeables.
- Chaque version a une page de critères de sortie et une liste de limites.
- Les documents historiques restent identifiés comme historiques ; ils ne
  sont pas silencieusement traités comme état courant.
- Le nom River reste provisoire jusqu'à vérification des collisions et décision
  explicite de nomenclature.


## Formalisation et interopérabilité hétérogène (2026-12-26)

La spécification formelle écrite en Heaven, le modèle De Bruijn exécutable et l'interopérabilité River avec Erlang/OTP et Pony sont décrits dans `docs/spec/_formal_specification.md`, `docs/spec/_peano_kernel_semantics.md` et `docs/spec/_actor_interop_otp_pony.md`. Ces artefacts définissent une trajectoire et des contrats ; ils ne signifient ni qu'un kernel checker auto-hébergé est livré, ni qu'une passerelle ETF/Pony ou la migration de processus est implémentée. Les critères de passage sont une vérification indépendante, des tests de compatibilité et un TCB explicite.

## Interopérabilité : premier générateur exécutable (2026-12-26)

Le dépôt contient maintenant un générateur expérimental qui projette un manifeste ABI neutre commun vers WIT et un en-tête C. Le périmètre initial est limité aux scalaires booléens, entiers et flottants ; les types complexes et les durées de vie non spécifiées sont rejetés. Cela fournit une première tranche de contrats partagés, mais ne constitue pas encore un sélecteur automatique de backend, un binding d'exécution ou un producteur de composants WASI. Voir `docs/spec/_interop_codegen.md`.


## Backends natifs et interopérabilité Target-Native First (2026-12-26)

Heaven ne doit pas uniformiser les plateformes autour de WASI ni réimplémenter leurs services sans nécessité. Pour chaque capacité, le compilateur compare le contrat Heaven aux capacités natives de la cible et choisit `Reuse`, `Adapt`, `Lower` ou `Implement`. WASI 0.3.3 / Component Model est un backend WebAssembly optionnel et une source d'inspiration pour les interfaces typées, ressources, async, futures, streams et composition de composants. Les autres cibles doivent exploiter leurs mécanismes propres (POSIX/Windows, BEAM/OTP, JVM, JavaScript, ABI natives, etc.) lorsqu'ils satisfont le contrat.

La décision et les critères de fidélité sont définis dans `docs/spec/_backend_interoperability.md` et `docs/spec/_wasi_component_model.md`. Cette orientation n'implique pas que le sélecteur automatique, le backend Component Model ou les adaptateurs multi-cibles soient déjà implémentés. Les jalons d'interopérabilité doivent démontrer la réutilisation native, la conservation sémantique, la provenance, les pertes explicites et le coût mesuré des frontières.


## Validation WIT par le générateur amont (2026-12-26)

La projection ABI neutre vers WIT est accompagnée d'un contrôle CI par `wit-bindgen-cli` épinglé : le WIT généré est parsé par l'outil de référence, les bindings C et les métadonnées du world sont produits, puis le C est vérifié syntaxiquement. Le composant WASM exécutable, le runtime binding et les interfaces async/future/stream restent à construire. Cette validation amont ne doit pas être présentée comme une génération de composant.
