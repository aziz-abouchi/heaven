# Heaven / River — feuille de route produit

> Document de pilotage produit. Cette feuille de route décrit des résultats
> utilisables et vérifiables, pas une promesse de calendrier. Les statuts
> doivent être réconciliés avec `docs/STATUS.md`, les spécifications et la CI
> avant toute annonce de version.

## Thèse produit

## Politique de versionnement

La convention publique est SemVer 2.0.0 : les jalons ci-dessous sont les releases candidates `0.1.0` à `1.0.0`, taguées uniquement lorsque leurs critères sont démontrés. Chaque artefact (Heaven, River, Hab, stdlib, ABI, formats et protocoles) conserve sa version indépendante. La politique normative et les gates GREEN & FAST sont définies dans [`docs/spec/_versioning_policy.md`](spec/_versioning_policy.md).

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

Les versions `0.1.0` à `1.0.0` ci-dessous sont des **cibles SemVer de release**,
pas des versions déjà publiées ni des tags Git. Le dépôt possède des mentions
historiques de `0.1.0` ; elles doivent être réconciliées avec l'inventaire des
tags et artefacts avant toute nouvelle publication. Une release est reportée
tant que ses critères GREEN & FAST ne sont pas démontrés.

### 0.1.0 — Heaven Foundation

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

### 0.2.0 — Heaven Language Alpha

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

### 0.3.0 — River Runtime

**Promesse :** exécuter des unités de travail isolées, observables et supervisées.

Cette release établit le socle local des comportements OTP (processus, GenServer, supervision et cycle de vie) sur River. Les garanties de reprise, de préemption et de supervision sont limitées à celles effectivement démontrées ; MPST et la distribution multipartite restent des capacités progressives, non présumées complètes.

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

### 0.4.0 — Heaven Interop

**Promesse :** comprendre et transformer des programmes étrangers sans
effacer leurs différences sémantiques.

Livrables :
- AST / IR d'import avec provenance ;
- décision par unité entre Reuse/FFI, Adapt et Translate, fondée sur fidélité sémantique, sûreté et seuil d'amortissement mesuré ;
- traduction du code externe vers Core/MIR Heaven lorsqu'un gain FAST et/ou GREEN significatif est démontré ; fallback FFI explicite et réversible ;
- profils sémantiques pour chaque source et cible ;
- premier sous-ensemble bidirectionnel choisi sur des cas réels ;
- tests différentiels entre exécution source, interpréteur Heaven et backend ;
- rapports explicites des constructions non représentables.

Critères de sortie :
- chaque profil déclare son périmètre, ses hypothèses et ses pertes ;
- pas de traduction silencieuse d'une sémantique inconnue ;
- corpus de conformité et de non-équivalence publié.

### 0.5.0 — Heaven Verified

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

### 0.6.0 — River Federation

**Promesse :** fédérer des processus et des machines autonomes avec des contrats
de communication explicites.

Les protocoles MPST versionnés et leurs projections locales constituent le contrat de communication cible. La supervision OTP coordonne les participants sans masquer l'incertitude liée aux partitions, aux timeouts ou aux redémarrages. HoTT/Cubical reste un chantier du noyau, avec des critères de maturité propres ; son absence d'une release précoce ne le retire pas de la trajectoire de Heaven.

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

### 1.0.0 — Écosystème Heaven / River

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

## Objectifs GREEN & FAST

GREEN & FAST sont deux objectifs d'efficacité mesurés indépendamment ; ils ne désignent pas l'état de la CI.

- **Correctness (gate indépendant)** : CI, builds, tests, tests différentiels, fuzzing et garanties applicables doivent réussir sur le HEAD exact. Le vert de la CI ne dit rien, à lui seul, de la consommation ou de la vitesse.
- **GREEN (sobriété)** : minimiser l'énergie (joules), le CPU, la mémoire (RSS au pic et stable), les allocations/octets alloués, les copies, les I/O et le trafic réseau, au total et par unité de travail utile.
- **FAST (durée d'exécution)** : minimiser le temps écoulé et le démarrage, réduire les latences p50/p95/p99 et augmenter le débit à travail équivalent. Le temps de compilation est suivi séparément comme métrique du compilateur, pas comme définition de FAST.
- **Comparaison** : mêmes résultats et garanties, même workload, entrées, machine, outils, options et cible ; répétitions et variance publiées. C, Rust et Zig sont des références explicites. Natif, WASM, navigateur, serveur et embarqué ont des profils séparés.
- **Arbitrage** : publier mesures brutes, valeurs normalisées par opération, budgets par cible et front de Pareto. Ne pas fusionner GREEN et FAST dans un score qui masque un compromis. Tout gain de vitesse qui augmente les ressources, ou toute économie qui ralentit l'exécution, doit être explicite.
- **Ambition** : dépasser C, Rust et Zig en mémoire, CPU, énergie et durée d'exécution sur des workloads représentatifs. C'est une cible stratégique à démontrer benchmark par benchmark, pas une revendication actuelle.
- **Régressions** : calibrer les seuils sur le bruit et la variance propres à chaque benchmark. Une régression significative au-delà du budget est corrigée ou fait l'objet d'une exception documentée. Aucun seuil universel arbitraire.
- Les optimisations ne peuvent sacrifier la correction, la sûreté, le déterminisme ou les diagnostics.

## Chantiers de fondation transversaux : HoTT, OTP et MPST

Ces trois domaines ne sont pas des modules facultatifs. Ils ont des critères de maturité propres, mais restent intégrés aux versions de l'écosystème : aucune version SemVer indépendante du noyau HoTT n'est créée simplement pour refléter son avancement.

### Noyau HoTT / Cubical

Le noyau mathématique est une composante du Core Heaven. Sa maturité ne se réduit ni à la présence de tactiques, ni à l'acceptation de termes par le typechecker.

| Niveau | Capacité attendue | Gate de sortie |
|---|---|---|
| H0 | Calcul dépendant, univers, inductifs, représentation De Bruijn et noyau minimal | règles définies, normalisation de référence et corpus positif/négatif |
| H1 | Types identité, chemins, transport, composition des égalités, équivalences | réduction computationnelle spécifiée et tests de cohérence |
| H2 | Fondations cubicales : intervalle, composition, remplissage et opérations de chemins | checker indépendant accepte/rejette les termes cubiques du périmètre |
| H3 | Univalence, HIT, quotients et truncations | règles de calcul documentées, exemples non triviaux et cohérence vérifiée dans le périmètre |
| H4 | Vérificateur de preuves indépendant, formats de certificats et portabilité | TCB minimal publié, certificats malformés rejetés, preuves reproductibles |

Les tactiques, la recherche automatique et le World Model restent hors du TCB : ils produisent des termes ou certificats que le noyau vérifie. Une tactique qui réussit ne constitue jamais, à elle seule, une preuve. Les niveaux H0-H4 sont des gates techniques, pas des versions de paquet ni des promesses de release datées.

### OTP et modèle de processus River

OTP est le modèle de référence pour le cycle de vie des processus, pas une couche d'API superficielle. Les primitives natives River doivent rendre explicites processus, mailbox, GenServer, liens, moniteurs, supervision et applications.

- **Gate R0 / 0.3.0 :** processus isolés, envoi/réception, arrêt, liens/moniteurs locaux, GenServer et stratégies de supervision (one_for_one, one_for_all, rest_for_one) avec tests de panne et sémantique de redémarrage documentée.
- **Gate R1 / 0.6.0 :** registre et supervision distribués, identité de nœud, liens/moniteurs distants, reconnexion et partition réseau. Les garanties de livraison, reprise et ordre doivent être qualifiées selon les pannes.
- **Gate R2 / 1.0.0 :** API de cycle de vie versionnée, compatibilité des comportements, métriques et budgets de ressources, tests de charge et de défaillance reproductibles.

Les continuations préemptives et la reprise de processus ne sont garanties que si l'état restauré, les ressources linéaires, les effets externes et les frontières de panne sont traités explicitement. La supervision OTP ne remplace ni la sûreté des ressources QTT ni la preuve de restauration d'une continuation.

### MPST et sessions distribuées

MPST est le contrat de communication typé entre processus River. Le type global, les projections locales et les endpoints exécutables doivent partager une sémantique et une version de protocole explicites.

- **Gate P0 / 0.2.0 :** syntaxe globale, projection locale, dualité, choix, récursion et validation des rôles ; rejet des projections ambiguës ou non projectables.
- **Gate P1 / 0.3.0 :** endpoints locaux intégrés aux mailboxes River, payloads typés, consommation linéaire des sessions, traces instrumentées et tests négatifs de fidélité.
- **Gate P2 / 0.6.0 :** choix multipartites, compatibilité des versions de protocole, timeouts, annulation, erreurs et partitions réseau ; progrès, absence de deadlock et fidélité uniquement pour les fragments dont les hypothèses sont formalisées et vérifiées.
- **Gate P3 / 1.0.0 :** contrats de sessions stables, évolution compatible/incompatible déclarée, observabilité et interopérabilité inter-nœuds documentées.

Un checker de traces post-hoc ne constitue pas un endpoint typé à l'exécution. L'instrumentation runtime doit établir l'identité des rôles, l'ordre des événements et l'appartenance de chaque message à la session. Les timeouts, annulations, crashs et redémarrages doivent être des transitions protocolaires explicites, pas des exceptions hors modèle.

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
- noyau HoTT/Cubical complet et univalence computationnelle : hors des premières releases, mais chantier de fondation maintenu dans la trajectoire vers la maturité de Heaven ;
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


## Compilateur WASI auto-hébergé et distribution native (2026-12-28)

La distribution du compilateur vise un artefact Heaven compilé en WASI, exécutable par un hôte compatible. Cet artefact doit pouvoir compiler Heaven vers WASI et vers des cibles natives, sous réserve de disposer des sysroots, ABI, runtimes et linkers nécessaires. L'exécution du compilateur sous WASI ne garantit pas à elle seule la disponibilité d'une chaîne native complète.

Le bootstrap est progressif : Zig produit le premier compilateur WASI ; Heaven WASI recompile ensuite les sources du compilateur ; Heaven WASI peut enfin produire des compilateurs natifs pour les cibles validées. Wasmtime est un hôte de référence possible, tandis que Heaven Host désigne notre futur hôte de capacités. River demeure le runtime applicatif et HVM/HBC reste une couche distincte.

Critères de sortie : compilation WASI reproductible, test de bootstrap, au moins une chaîne native validée de bout en bout, manifeste versionné avec digests/provenance/signatures, et exécution sous capacités minimales. La compilation distante et le support natif multi-plateforme complet sont des jalons séparés. Voir la section 13 de `docs/spec/_converged_kernel_protocol_runtime_architecture.md`.
