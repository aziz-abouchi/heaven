# LLVM et IR de cible : architecture et trajectoire d'implémentation

Statut : proposition d'architecture et plan de travail. Ce document ne revendique ni backend LLVM opérationnel, ni génération native par architecture, ni gain de performance mesuré.

## Décision

Conserver une seule MIR sémantique Heaven. Ajouter une couche explicite d'IR de cible et de configuration de cible, puis plusieurs consommateurs de cette MIR :

```text
Heaven source
  -> Core / elaboration / type & effect checking
  -> canonical MIR (semantics, types, ownership, effects, provenance)
  -> target-independent optimization passes
  -> target specialization / legalisation (Target MIR, when required)
  -> target lowering (LLVMIR | QBEIL | WasmIR | future NativeIR)
  -> target machine / assembler / linker / runtime profile
```

LLVM est un backend optionnel, pas le nouveau cœur du compilateur. QBE et WASM restent des backends de référence. Aucun backend ne doit redéfinir la sémantique Heaven.

## Pourquoi LLVM mérite un chantier

LLVM peut fournir, selon la cible et les passes activées, un optimiseur mature, une sélection d'instructions, l'allocation de registres, des conventions d'appel et des sorties pour de nombreuses architectures. Il peut donc accélérer l'accès à des cibles et à des optimisations complexes.

Ce bénéfice n'est pas gratuit : coût de compilation, taille des dépendances/outils, mémoire de compilation, complexité de débogage et éventuels coûts d'exécution doivent être mesurés. LLVM ne garantit pas à lui seul un code plus rapide que QBE, Zig, C ou un backend spécialisé. La décision de le retenir dans un profil de production sera fondée sur des campagnes reproductibles.

## Point d'audit : métadonnées de layout

Le fichier `src/core/mir/typed.zig` sépare l'identité logique, la classe de représentation et le layout, mais `ValueMetadata` porte actuellement un champ `layout: ?Layout`. La structure `Layout` décrit taille, alignement, offsets de champs et taille du tag.

Les contrats M0/M1 existants précisent déjà que le layout physique relève d'une policy cible et reste facultatif avant la passe de cible. L'audit ciblé de `MirFunction` n'a pas trouvé de producteur assignant actuellement un layout explicite dans les chemins de propagation inspectés. Aucun bug de réutilisation inter-cible n'est donc établi. Le point restant est que `Layout` ne porte pas lui-même d'identité de triple, ABI, data layout ou version de policy : lorsque la matérialisation commencera, la compatibilité de cible ne sera pas vérifiable à partir de cette valeur seule.

Décision cible :

- Les propriétés intrinsèques du type logique restent dans la MIR canonique.
- Les contraintes de représentation restent explicites, sans supposer un layout physique.
- Un layout physique est une décision de spécialisation, identifié par triple, ABI, data layout et version des règles de layout.
- Préférer une table latérale de layouts dans la Target MIR, ou un `TargetLayoutId` explicite contenant triple, ABI, data layout et version de policy ; les métadonnées canoniques logiques/QTT ne doivent pas absorber une décision ABI.
- Les caches de layout et de Target MIR doivent inclure toutes les entrées qui peuvent changer taille, alignement, offsets ou conventions de passage.
- Tant que le layout requis n'est pas résolu, un lowering qui en dépend doit échouer explicitement.

Le suivi détaillé est dans [#782](https://github.com/aziz-abouchi/heaven/issues/782). Ce point complète l'audit de représentations de [#777](https://github.com/aziz-abouchi/heaven/issues/777), sans présumer qu'un bug d'exécution a déjà été observé.

## Terminologie et séparation des axes

- **MIR** : représentation intermédiaire canonique de Heaven, indépendante du processeur, de l'OS et de l'ABI.
- **Target IR** : représentation de lowering propre à une famille de backend, par exemple LLVM IR, QBE IL ou WasmIR.
- **Target** : triplet et propriétés matérielles, par exemple architecture, OS, environnement, ABI, endianness, taille des pointeurs, features CPU.
- **Platform profile** : contrat d'exécution et d'hôte (freestanding, WASI, Linux, macOS, Windows, navigateur, etc.), APIs/imports/capacités autorisés.
- **Architecture profile** : microarchitecture et fonctionnalités CPU activées. Il ne doit pas être confondu avec l'OS ou l'ABI.

Ne pas maintenir des MIR sémantiques concurrentes ou des forks manuels par plateforme. En revanche, Heaven peut et doit produire des MIR spécialisées lorsque le lowering ou l'optimisation l'exige : par exemple `MIR-x86_64-linux-gnu`, `MIR-x86_64-windows-msvc`, `MIR-aarch64-linux-gnu` ou `MIR-riscv64-linux-gnu`. Ces formes sont des résultats déterministes de passes de spécialisation, reliées à la MIR canonique par provenance et contrats de préservation. Elles peuvent être sérialisées/cachées si les clés incluent la version des passes, le triple, l'ABI, le data layout, les features CPU et le profil runtime. Une cible qui ne nécessite pas de spécialisation peut consommer directement la MIR canonique.

## Contrat de cible minimal

La configuration doit être structurée et validée avant le lowering. Elle doit au minimum distinguer :

- `backend`: qbe, llvm, wasm, ou futur backend natif ;
- `arch`, `os`, `abi`, `environment` et `triple` ;
- `cpu` et `features`, avec politique explicite pour les extensions activées ;
- `optimization_level` et `code_model` si le backend les expose ;
- `relocation_model`, `link_mode`, `sysroot` et toolchain lorsque pertinents ;
- `platform_profile`: freestanding, WASI, OS natif ou hôte spécifique ;
- `runtime_profile`, capacités, imports et symboles externes autorisés ;
- `data_layout`, obtenu/validé à partir du backend et de la cible, jamais deviné.

Les options incompatibles doivent être rejetées avant émission. Les valeurs par défaut doivent être déterministes et enregistrées dans les artefacts de build.

## Préservation sémantique et confiance

Le lowering doit conserver ou traiter explicitement :

- types, largeurs entières, signes, overflow et conversions ;
- contrôle de flot, appels, exceptions/effets et conventions d'appel ;
- ownership, quantités QTT, durée de vie, aliasing et alignement ;
- mémoire, atomiques, concurrence, ordre mémoire et capacités ;
- provenance source, debug locations et métadonnées de diagnostic ;
- preuves/certificats attachés aux transformations et à leurs préconditions.

Une information non représentable ne peut pas être supprimée silencieusement. Elle doit être prouvée érasable, matérialisée dans un contrat runtime, ou rejetée avec diagnostic. Les optimisations LLVM ne sont pas réputées correctes par leur seule présence : elles entrent dans la chaîne de validation, avec tests différentiels et, à terme, certificats ou vérification indépendante des transformations critiques.

Ne pas prétendre que le typage de MIR ou la présence de métadonnées constitue une preuve de correction du backend. Le Proof Kernel reste indépendant du compilateur et de LLVM.

## État existant des cibles QBE (constat du dépôt)

Le dépôt dispose déjà d'une cross-compilation QBE limitée à l'émission assembleur pour cinq identifiants :

- `amd64_sysv`
- `amd64_apple`
- `arm64`
- `arm64_apple`
- `rv64`

Le CLI transmet actuellement la chaîne de cible à QBE. Avec `--target`, le pipeline s'arrête à l'assembleur ; il ne réalise pas le link final avec un cross-compiler. Sans cible explicite, le chemin natif reste QBE puis `cc`. Cette capacité ne prouve donc ni la disponibilité de sysroots/linkers croisés, ni l'exécution validée sur les cinq plateformes.

La future `TargetConfig` devra représenter séparément le nom de cible accepté par QBE, le triple complet, l'ABI, le sysroot, le linker et le profil runtime. L'étape L1 ne doit pas casser cette compatibilité existante.

## Trajectoire par incréments

### L0 — Inventaire et contrat de cible

- Auditer les MIR historiques et typées, les instructions, les types, les effets et les métadonnées réellement disponibles.
- Auditer le chemin QBE existant, ses options de cross-compilation, le chemin WAT et les profils ABI.
- Définir les structures de Target, TargetProfile et BackendOptions sans changer la sémantique actuelle.
- Produire une matrice de couverture explicite : supporté, abaissé avec restriction, rejeté.

Gate : aucun champ de cible ambigu ; aucun changement de comportement des backends actuels.

### L1 — Frontière backend commune

- Extraire une interface de backend consommant une MIR validée et une TargetConfig immuable.
- Définir les contrats de spécialisation MIR canonique → Target MIR : passes, invariants, provenance, cache keys, invalidation et diagnostics.
- Factoriser les validations et diagnostics partagés, sans forcer QBE/WASM dans une abstraction qui dégrade leur spécificité.
- Éviter la double compilation de la source et les duplications de `compileRoot`.
- Stabiliser sérialisation/dump et provenance des options.

Gate : QBE et WASM produisent les mêmes résultats qu'avant sur le corpus différentiel.

### L2 — Prototype LLVM IR

- Introduire un module `src/backend/mir_llvm.zig` uniquement après validation de la surface MIR à couvrir.
- Commencer par un sous-ensemble déclaré : entiers, blocs, branches, phi, arithmétique et appels explicitement supportés.
- Générer LLVM IR textuel ou via une interface LLVM versionnée, avec validation par `llvm-as`/outils LLVM disponibles.
- Rejeter chaque instruction, effet, type ou ABI non pris en charge ; aucun fallback implicite vers l'interpréteur.
- Épingler et enregistrer les versions LLVM dans CI et dans les rapports.

Gate : golden tests, vérification IR, exécution différentielle MIR interpreter ↔ QBE ↔ LLVM sur le sous-ensemble commun.

### L3 — Cibles et ABI

- Introduire les premières Target MIR concrètes, sans duplication de sémantique : `x86_64-linux-gnu` puis `x86_64-windows-msvc`, avec AArch64 Linux ensuite selon la disponibilité des runners/toolchains.
- Définir les étapes distinctes de legalisation, layout, sélection d'instructions et allocation de registres ; ne pas appeler « MIR spécialisée » une simple configuration de cible.
- Commencer par les triples réellement testables en CI (x86_64 Linux et AArch64 si runner/toolchain disponible).
- Séparer compilation croisée, assemblage, link et exécution native.
- Décrire explicitement sysroot, linker, runtime et disponibilité de l'hôte.
- Ajouter WASM/LLVM seulement comme profil distinct si utile, sans confondre LLVM backend et WASI.

Gate : artefacts vérifiés pour leur triple, leur ABI et leur runtime ; cross-compile ne signifie pas exécution validée.

### L4 — Optimisation et mesure

Comparer QBE et LLVM avec mêmes programmes, mêmes résultats attendus, mêmes contraintes de cible et profils de stratégie documentés. Mesurer séparément :

- temps de compilation, mémoire et CPU du compilateur ;
- taille objet/binaire et dépendances embarquées ;
- startup, temps d'exécution, throughput et latences ;
- RSS, allocations/copies, threads et énergie quand mesurables ;
- cold/warm, premier résultat et steady state.

Les workloads doivent couvrir calcul, mémoire, récursion, closures/appels indirects, structures de données, services et acteurs. Ne pas agréger les résultats de profils non comparables. LLVM ne devient le défaut que si les gains nets justifient son coût.

### L5 — Backend natif ciblé

Un backend natif `MIR-<arch>` n'est pas un préalable au backend LLVM. Il peut être étudié pour une architecture précise si les mesures montrent qu'un chemin direct est significativement plus frugal ou rapide, ou si LLVM est indisponible/inadapté.

Il devra définir son ISA subset, registre allocator, ABI, relocation/linking, debug info et validation. Toute cible commence par une petite surface et un oracle différentiel. Ne pas multiplier les backends par architecture avant d'avoir des données qui justifient leur coût de maintenance.

## Critères d'acceptation transversaux

- La MIR canonique reste l'unique source sémantique ; les Target MIR sont des spécialisations dérivées, traçables et validées, pas des forks concurrents.
- Les Target MIR sont optionnelles par cible et introduites par besoin technique démontré, pas par convention de nommage.
- Toute cible et option sont déterministes, validées et consignées.
- Les fonctionnalités non supportées échouent explicitement.
- QBE/WASM restent fonctionnels et couverts par tests différentiels.
- Les résultats et limites sont publiés avec les versions et les commandes exactes.
- Aucune affirmation de performance, de portabilité ou de preuve sans validation correspondante.
- Le code de bootstrap Zig reste transitoire et la trajectoire de self-hosting Heaven est documentée.

## Décisions à ne pas prendre prématurément

- Ne pas remplacer QBE par LLVM avant benchmark.
- Ne pas créer de forks sémantiques maintenus séparément par OS/architecture ; créer des Target MIR dérivées lorsque layout, ABI ou ISA le requièrent.
- Ne pas exposer toutes les options LLVM dans la syntaxe du langage.
- Ne pas confondre optimisation target-independent, lowering target-specific et optimisation machine.
- Ne pas activer automatiquement `-march=native` dans les artefacts distribuables.
- Ne pas sacrifier la provenance, les preuves ou les garanties QTT pour obtenir un gain non mesuré.
