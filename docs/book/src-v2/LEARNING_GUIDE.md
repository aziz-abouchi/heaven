# Parcours pédagogique et guide de lignées — Heaven

> Objectif : construire des tutoriels originaux qui enseignent Heaven par
> comparaison avec des systèmes existants. Les projets cités sont des sources
> d'idées et de méthodes, pas des spécifications à recopier.

## Principes éditoriaux

Chaque tutoriel suit le même protocole :

1. **Problème** : quel problème de programmation ou de fondation cherche-t-on à résoudre ?
2. **Référence** : comment le langage ou le projet étudié le traite-t-il ?
3. **Heaven aujourd'hui** : que permet réellement la version du dépôt ?
4. **Écart** : qu'est-ce qui manque, diffère ou ne peut pas être transposé ?
5. **Exercice** : construire un exemple original, exécutable ou formalisé.
6. **Validation** : test automatisé, preuve, benchmark ou contre-exemple.
7. **Bilan** : ce que Heaven reprend, adapte ou refuse.

Les exemples doivent être réécrits pour Heaven. Ne pas recopier des chapitres,
exemples substantiels ou formulations protégées des ouvrages de référence.
Citer les sources et versions consultées.

## Les lignées à étudier

### Haskell — composition et calcul fonctionnel

Références : [Learn You a Haskell](https://learnyouahaskell.github.io/chapters.html),
[Haskell 2010 Report](https://www.haskell.org/onlinereport/haskell2010/).

À enseigner :
- fonctions pures, types algébriques et pattern matching ;
- récursion, fonctions d'ordre supérieur et composition ;
- inférence de types et polymorphisme ;
- évaluation paresseuse, partage et productivité ;
- classes de types, foncteurs, applicatifs et monades ;
- séparation entre description d'un calcul et interprétation de ses effets.

À comparer dans Heaven :
- syntaxe et modèle d'évaluation effectifs ;
- typeclasses / HKT réellement implémentés, avec leurs limites ;
- effets algébriques et handlers, sans assimiler automatiquement handlers et IO Haskell ;
- coût mémoire et comportement des streams.

Tutoriels pilotes : « définir map et fold », « une structure récursive de bout en bout »,
« décrire un effet puis l'interpréter ».

### Erlang / OTP — processus et résilience

Références : [Learn You Some Erlang](https://learnyousomeerlang.com/content),
[OTP Design Principles](https://www.erlang.org/doc/system/design_principles.html).

À enseigner :
- processus légers et isolation de l'état ;
- échanges par messages et mailboxes ;
- liens, moniteurs et propagation des sorties ;
- supervision : one_for_one, one_for_all, rest_for_one ;
- comportements réutilisables et serveurs ;
- différence entre concurrence, parallélisme et distribution ;
- compromis entre redémarrage, persistance et reprise.

À comparer dans Heaven :
- prototype acteur actuel et scheduler réellement disponible ;
- supervision OTP portée en Heaven, mais ne pas prétendre à une équivalence BEAM ;
- mailbox FIFO, ordonnancement coopératif et limites de préemption ;
- MPST comme garantie de protocole, pas comme mécanisme de supervision.

Tutoriels pilotes : « construire un GenServer minimal », « faire tomber un worker »,
« comparer trois stratégies de supervision », « un protocole MPST entre deux rôles ».

### Idris 2 — programmation guidée par les types

Références : [Idris 2 tutorial](https://idris2.readthedocs.io/en/latest/tutorial/),
[Type-Driven Development with Idris](https://www.manning.com/books/type-driven-development-with-idris).

À enseigner :
- types dépendants et types calculés ;
- vecteurs indexés et fonctions dont les résultats dépendent des entrées ;
- types somme, preuves comme valeurs et totality ;
- trous, messages du typechecker et développement incrémental ;
- séparation entre propriétés encodées dans les types et propriétés prouvées ailleurs.

À comparer dans Heaven :
- syntaxe dépendante de surface et état réel du checker ;
- distinction entre vérification structurelle, unification et preuve ;
- QTT : erased / linear / many, en signalant que le comptage syntaxique historique
  n'est pas à lui seul un système quantitatif complet ;
- totality / terminaison : ne pas confondre récursion acceptée et preuve de terminaison.

Tutoriels pilotes : « Vec et append », « indexer une matrice sans erreur de bornes »,
« raffiner un programme à partir d'un hole ».

### Lys — compilation vers WebAssembly

Référence de code : [lys-lang/lys](https://github.com/lys-lang/lys).

À étudier dans le dépôt :
- pipeline surface → AST / représentation intermédiaire → WASM ;
- tests d'exécution et tests de sugar syntax ;
- ABI, imports/exports et interaction avec l'environnement WASM ;
- organisation de la bibliothèque standard ;
- relation entre fonctionnalités du langage et instructions WASM émises.

À comparer dans Heaven :
- MIR et contrat de lowering ;
- WASM backend et limites du sous-ensemble supporté ;
- différences entre WASM texte, module binaire et environnement WASI ;
- diagnostics et tests différentiels.

Lys est une référence de conception et de tests. Son implémentation ne devient
pas une dépendance de Heaven et ne justifie pas de changer la préférence
d'implémentation Zig.

Tutoriels pilotes : « suivre une fonction jusqu'au WASM », « vérifier un import/export »,
« comparer une transformation de syntaxe et son code cible ».

### Rattle / AnTT — compilation et preuves de bout en bout

Références : [Anthropic Rattle](https://github.com/anthropics/rattle),
[AnTT dans le dépôt Rattle](https://github.com/anthropics/rattle/tree/main/antt).

À étudier :
- contrats requires / ensures et obligations de preuve ;
- sémantique formelle au niveau MIR ;
- séparation entre frontend de confiance et backend vérifié ;
- génération de certificats et vérification indépendante ;
- modèle processeur / mémoire et explicitation des hypothèses ;
- conception data-oriented et compilation incrémentale.

Précaution essentielle : Rattle est présenté comme une *research preview*,
non maintenue et non auditée pour la sécurité. Il sert à étudier une architecture,
pas à importer une garantie ou à dépendre de son code en production.

À comparer dans Heaven :
- Proof-Carrying Compilation et son TCB ;
- Core → MIR comme frontière initiale de validation ;
- distinction entre preuve locale de transformation, validation de traduction
  et tests différentiels ;
- ce qui reste dans le frontend de confiance.

Tutoriels pilotes : « un contrat pré/post », « une optimisation avec certificat »,
« pourquoi un backend vérifié ne prouve pas à lui seul tout le compilateur ».

## Cubical Agda — une lignée fondamentale, pas une note de bas de page

Références :
- [Agda — Cubical mode](https://agda.readthedocs.io/en/stable/language/cubical.html)
- [agda/cubical](https://github.com/agda/cubical)
- [Cubical Agda: A Dependently Typed Programming Language with Univalence and Higher Inductive Types](https://doi.org/10.1017/S0956796821000034)

Cubical Agda doit avoir un parcours explicite dans le livre et les tutoriels Heaven.
Il ne faut pas réduire cette lignée à « HoTT » ou à une simple généralisation
de l'égalité propositionnelle.

Progression pédagogique :

1. **L'intervalle** : `I`, `i0`, `i1`, involution `~`, opérations `∧` et `∨`.
2. **Chemins** : `Path` et `PathP`, extrémités, chemins dépendants.
3. **Algèbre des chemins** : réflexivité, symétrie, composition et congruence.
4. **Transport** : `transp`, transport dans une famille dépendante et substitution.
5. **Composition cubique** : `hcomp`, faces partielles et conditions de bord.
6. **Glue et équivalences** : contenu computationnel de l'univalence.
7. **Higher inductive types** : cercle, tore, constructeurs de chemins et élimination.
8. **Applications** : équivalences de types, quotient, raisonnement homotopique.

Pour chaque étape, fournir :
- un fichier Agda minimal qui compile avec une version annoncée d'Agda ;
- une explication géométrique et une explication typée ;
- une traduction conceptuelle vers les objets Heaven ;
- un statut de faisabilité : disponible, simulable, spécifié ou absent.

### Garde-fous pour Heaven

À la date de cette feuille de route, le dépôt ne doit pas revendiquer une
implémentation de Cubical Type Theory. La façade `lib/hott/path.hvn` est
décrite comme symbolique de rang 1 et ne constitue pas un type de chemins
cubique natif. Le README et la roadmap qualifient Cubical HoTT d'horizon
de recherche, conditionné par la soundness du noyau CIC et un type `Path`
natif doté d'une sémantique effective.

La séquence de recherche recommandée est donc :

- consolider le noyau et ses règles de conversion ;
- formaliser le modèle de chemins et les opérations de transport ;
- spécifier les opérations cubiques et leurs règles de calcul ;
- choisir une stratégie de vérification / mécanisation externe ;
- seulement ensuite envisager l'intégration au noyau Heaven.

Ne pas prétendre que l'univalence, les HITs ou la composition de Kan sont
obtenus par la seule présence d'un type `Path` ou d'une bibliothèque de
preuves symboliques.

Tutoriels pilotes : « un chemin est-il une fonction ? », « transport dans une famille »,
« définir le cercle comme HIT », « pourquoi Glue est nécessaire à l'univalence ».

## Ordre de publication conseillé

| Vague | Tutoriels | Dépendances |
|---|---|---|
| A — prise en main | fonctions, récursion, ADT, map/fold | syntaxe et stdlib confirmées |
| B — effets et systèmes | handlers, processus, mailboxes, supervision | runtime et tests actuels |
| C — types et preuves | Vec, holes, induction, contrats | checker et noyau documentés |
| D — compilation | AST, Core, MIR, QBE, WASM | pipeline et corpus différentiels |
| E — fondements cubiques | chemins, transport, hcomp, Glue, HIT, univalence | Agda de référence + statut Heaven explicite |
| F — interopérabilité | profils sémantiques, import/export, certificats | PCC et profils définis |

## Règles de qualité et de publication

- Chaque exemple Heaven est exécuté par la CI sur la version annoncée.
- Chaque exemple Agda est vérifié avec `agda --cubical` et une version épinglée.
- Les exemples Erlang/OTP, Haskell et Idris sont compilés/testés dans leur
  environnement de référence lorsqu'ils sont inclus.
- Les exemples Lys/Rattle sont des études de cas versionnées ; ne pas dépendre
  de leurs builds pour la CI Heaven.
- Les comparaisons incluent les différences, pas seulement les ressemblances.
- Toute illustration de pipeline ou de théorie a une légende et un fichier source.
- Les tutoriels ne transforment jamais une fonctionnalité de roadmap en
  fonctionnalité « disponible ».


## Parcours d'apprentissage : du premier programme aux systèmes

Le lecteur doit pouvoir avancer sans commencer par l'architecture interne. Le chemin recommandé est :

1. Installer Heaven, exécuter un exemple et ouvrir le REPL.
2. Lire et écrire les expressions infixes et fonctions effectivement prises en charge ; introduire motifs et équations multi-clauses selon leur statut réel dans le chapitre.
3. Construire des types, parcourir des structures et composer des fonctions.
4. Comprendre pureté, paresse explicite, effets et handlers.
5. Comprendre ownership et QTT avant les API qui transfèrent des ressources.
6. Découvrir les types dépendants, les trous, les contrats et les preuves.
7. Construire des acteurs, protocoles et flux en distinguant prototype, concurrence, préemption et parallélisme réellement disponibles.
8. Suivre un programme de la syntaxe vers AST, Core, MIR et backend.
9. Étudier HoTT et Cubical Agda comme fondements de recherche, sans les confondre avec les capacités actuelles de Heaven.

![Parcours d'apprentissage de Heaven](images/learning-path.svg)

Chaque chapitre doit proposer un exemple court, une trace, un diagnostic, un exercice et un lien vers la spécification correspondante. Les extraits doivent être marqués comme exécutables ou comme pseudocode. Les exemples exécutables sont vérifiés en CI ; les exemples de recherche sont explicitement séparés.

Le contrat éditorial détaillé est dans [docs/https://github.com/aziz-abouchi/heaven/blob/main/docs/spec/_learning_experience.md](https://github.com/aziz-abouchi/heaven/blob/main/docs/spec/_learning_experience.md). Le livre v2 contient aussi un [interlude de mesure Green & Fast](interlude-benchmarks-green-fast.md), pour apprendre à lire les comparaisons sans mélanger les modèles d'exécution.
