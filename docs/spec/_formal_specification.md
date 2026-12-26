# Spécification formelle de Heaven, écrite en Heaven

**Statut : décision d'architecture et plan de mécanisation. Non implémenté comme chaîne complète.**

## 1. Décision

La spécification normative de Heaven doit devenir un ensemble de modules Heaven typés et vérifiables, versionnés avec le langage. Les documents Markdown restent les explications humaines et les index, pas la source normative des règles sémantiques.

Le même langage doit pouvoir exprimer la syntaxe abstraite, les jugements de formation, les règles de typage et de réduction, les contrats d'effets et d'ownership/QTT, les invariants et propriétés des programmes, les obligations de correction des passes de compilation et les théorèmes associés.

« Écrite en Heaven » ne signifie pas « auto-certifiée par sa propre affirmation ». La chaîne de confiance doit être amorcée par un vérificateur indépendant et rester auditable.

## 2. Trois objets formels distincts

| Objet | Question | Artefact attendu |
|---|---|---|
| Spécification du langage | Quelles expressions sont valides et que signifient-elles ? | syntaxe, jugements et règles |
| Spécification d'un programme | Que garantit ce programme sous quelles préconditions ? | contrats, invariants, protocoles, budgets |
| Correction de l'implémentation | Le compilateur/runtime respecte-t-il la spécification ? | préservation, simulation et certificats |

Une preuve d'un programme ne prouve pas le compilateur. Une preuve d'une passe ne prouve pas le runtime. Les périmètres et hypothèses doivent être explicites.

## 3. Architecture normative en couches

- **L0 Syntaxe et représentation** : AST/Core canonique, identifiants liés, substitutions, motifs, clauses ordonnées, déclarations, annotations et spans non sémantiques.
- **L1 Typage et conversion** : jugements de formation et de typage, univers, Π, Σ, inductifs, éliminateurs, conversion définitionnelle et réduction.
- **L2 Quantités et ressources** : contextes QTT 0/1/ω, effacement des preuves, consommation/transfert d'ownership et admissibilité des captures.
- **L3 Effets, concurrence et protocoles** : effets/handlers, suspension/reprise, acteurs, supervision, distribution et MPST.
- **L4 Fondements cubiques** : chemins computationnels, transport/composition, Glue, univalence et HITs. Aucun élément n'est déclaré disponible avant implémentation et vérification.
- **L5 Compilation et exécution** : relations de simulation et contrats de préservation pour chaque passe, avec profils sémantiques explicites des backends.

La grammaire de surface reste distincte de la syntaxe du noyau. La sémantique des clauses équationnelles doit spécifier ordre, gardes, priorité, exhaustivité et clauses inaccessibles.

## 4. Spécifier des programmes en Heaven

Les spécifications de programme doivent être des valeurs et types Heaven, composables avec le code et vérifiables par le noyau. La syntaxe suivante est illustrative et ne prétend pas être acceptée par le parser actuel.

~~~heaven
-- notation cible, non syntaxe actuellement implémentée
spec Queue.push
  requires Queue.valid q
  ensures  result = q ++ [x]
  preserves Queue.invariant
  effects { State q }

theorem Queue.push_preserves_invariant :
  (q : Queue A) -> Queue.valid q ->
  Queue.valid (Queue.push q x)
by ...
~~~

Le modèle doit couvrir les préconditions/postconditions, invariants, propriétés temporelles, effets et capacités, ownership QTT, protocoles MPST, budgets de ressources et relations de raffinement. Une borne abstraite ne garantit pas une latence matérielle sans hypothèses sur OS, runtime et matériel.

Les contrats ne doivent pas introduire d'effets cachés ni de coût runtime par défaut. Les preuves effaçables à quantité zéro doivent être éliminées sans changer le comportement observable.

## 5. Spécification formelle du langage lui-même

La spécification normative inclut :
1. une grammaire abstraite versionnée ;
2. les règles de formation des déclarations et motifs ;
3. la sémantique des clauses, gardes, ordre et priorité ;
4. les jugements de typage, conversion et réduction ;
5. les règles QTT, effets, ownership et captures ;
6. les modèles d'exécution des acteurs, scheduler et messages ;
7. les règles de traduction Core → MIR → QBE/WASM ;
8. les erreurs statiques et conditions de rejet ;
9. les théorèmes visés et leur statut ;
10. les profils de compatibilité et de version.

Chaque règle porte un identifiant stable, une version, des exemples positifs/négatifs et un statut distinct : specified, mechanized, kernel_checked, empirically_tested ou proved. Ces statuts ne sont pas interchangeables.

## 6. Bootstrap sans circularité

Une preuve écrite en Heaven ne peut pas, à elle seule, établir la fiabilité du vérificateur qui l'accepte. Le bootstrap suit une chaîne explicite :

1. Définir un petit noyau et son format de jugement ; faire vérifier sa spécification par un assistant indépendant. Cubical Agda est la référence de recherche actuelle.
2. Implémenter un checker petit, déterministe, sans tactiques ni solveur dans le TCB.
3. Écrire en Heaven les règles, définitions et théorèmes du noyau.
4. Comparer les jugements et rejets sur un corpus partagé avec le checker indépendant.
5. Faire vérifier par le checker Heaven les preuves de sa spécification, tout en subordonnant le résultat au TCB externe.
6. Réduire le checker externe seulement lorsqu'une preuve de correction et une chaîne de bootstrap couvrent le périmètre remplacé.

La preuve de soundness doit couvrir le code du checker effectivement exécuté, pas seulement un modèle mathématique qui lui ressemble. Le TCB, les axiomes, règles admises, compilateur du checker et format des certificats doivent être documentés.

## 7. Métathéorie et obligations

Ordre recommandé : déterminisme et substitution ; régularité des règles de formation ; préservation du typage pour chaque réduction ; progress ; canonicité et normalisation lorsque le calcul retenu les permet ; soundness du noyau ; préservation des jugements par effacement QTT ; simulation des passes Core/MIR/backend ; sûreté des protocoles et transferts d'ownership.

Les propriétés de vivacité et de performance demandent des hypothèses supplémentaires. Une simulation n'est pas une preuve de performance.

## 8. Organisation des sources

Trajectoire proposée, à créer par tranches vérifiées :

- formal/Language/Syntax.hvn
- formal/Language/Typing.hvn
- formal/Language/Reduction.hvn
- formal/Language/Patterns.hvn
- formal/Language/QTT.hvn
- formal/Language/Effects.hvn
- formal/Language/Actors.hvn
- formal/Language/Protocols.hvn
- formal/Compiler/Simulation.hvn
- formal/Kernel/Soundness.hvn

Ces chemins sont proposés, pas des fichiers existants. Les modules ne doivent être ajoutés que lorsque leur syntaxe, vérification et dépendances sont supportées.

## 9. Critères d'acceptation et phases

- Toute règle normative est reliée à une définition mécanisée ou marquée non mécanisée.
- Les exemples rejetés sont versionnés comme les exemples acceptés.
- Les théorèmes portent leurs hypothèses et leur périmètre.
- Le checker rejette les constructeurs et axiomes inconnus.
- Code, tests, certificats, spécifications et livre évoluent ensemble.
- Aucun statut proved n'est attribué par un test, benchmark, simulation ou réponse de LLM.
- La spécification reste vérifiable sans Hab, réseau ou service externe.

| Phase | Livrable | État initial |
|---|---|---|
| F0 | Inventaire du langage réel, AST/Core et TCB | à consolider |
| F1 | Syntaxe et jugements du fragment existant | planned |
| F2 | Typage, conversion et réduction mécanisés | planned |
| F3 | Spécifications de programmes et contrats | planned |
| F4 | QTT, effets, acteurs et MPST | planned |
| F5 | Simulation des passes de compilation | planned |
| F6 | Noyau cubique, chemins et HITs | research / planned |
| F7 | Bootstrap vérifiable et spécification auto-hébergée | planned |

La première tranche porte sur le fragment effectivement accepté par le noyau actuel, pas sur l'ensemble de la vision Heaven.


La transcription des règles effectivement présentes est détaillée dans [`_peano_kernel_semantics.md`](./_peano_kernel_semantics.md).

## 10. Baseline réellement présente dans le dépôt

L'état actuel impose un point de départ plus étroit que l'ambition décrite plus haut :

- src/kernel/kernel.zig expose comme façade de vérification active le noyau Peano (TermPool, initNatAxioms, verify). Il indique explicitement qu'aucun chemin complet .hvn → terme → certificat n'est actif.
- src/kernel/peano.zig porte le vérificateur actuellement exposé. Son langage de termes comprend variables De Bruijn, application, lambda, produit dépendant, univers, références, naturels Peano, égalité et réflexivité. Les axiomes Nat, zero, succ, add, mul, nat_ind et eq_rect_nat, ainsi que les règles de réduction admises, font partie du TCB.
- src/kernel/ast.zig et src/kernel/typechecker.zig constituent un prototype CIC distinct. Le typechecker contient notamment une conversion structurelle minimale ; il ne doit pas être présenté comme le vérificateur de certificats de la façade.
- core/kernel.hvn est un fichier de déclarations de surface contenant des axiomes et des signatures. core/logic.hvn déclare des théorèmes sans corps de preuve. Leur présence ne signifie pas que les théorèmes sont vérifiés par src/kernel/peano.zig.
- src/core/kernel_bridge.zig ne traduit qu'un sous-ensemble des expressions Store vers les termes Peano. Les formes non supportées sont rejetées ; le pont ne fournit pas encore une chaîne générale liant un théorème .hvn au type vérifié par le noyau.

Par conséquent, **la première spécification mécanisée doit porter sur le langage de termes du noyau Peano réellement exposé**, ses axiomes, ses règles de réduction et son algorithme de vérification. Il faudra spécifier séparément le prototype CIC, sans mélanger leurs représentations ni leurs statuts.

## 11. Première tranche de mécanisation

La première tranche doit être petite, déterministe et comparable :

1. Inventorier exhaustivement TermTag, les constructeurs publics, les axiomes installés et les schémas de réduction du noyau Peano.
2. Définir une représentation de référence des termes et contextes, avec indices de De Bruijn.
3. Écrire les jugements de formation et de typage correspondant exactement au checker existant.
4. Spécifier les règles de substitution, réduction et conversion effectivement utilisées.
5. Construire un corpus positif/négatif commun au checker Zig et au modèle formel indépendant.
6. Ajouter les propriétés de préservation seulement après définition précise de la relation de réduction et du périmètre des axiomes.
7. Relier ensuite le pont Core à cette représentation, avec rejet explicite de toute forme non couverte.

Les fixtures doivent identifier la version du noyau, les axiomes actifs et le profil de réduction. Un test différentiel entre checkers est une validation croisée empirique ; il ne prouve pas leur équivalence générale.

Un premier modèle exécutable, limité aux termes et opérations De Bruijn, a été ajouté dans tests/formal_peano_debruijn.hvn en utilisant les formes ADT, clauses équationnelles et tests déjà présentes dans le dépôt. Il sert de modèle de référence partiel ; il n'est ni normatif, ni kernel-checked, ni une preuve du noyau Zig. La CI doit confirmer que ce fragment est réellement accepté sur le HEAD exact. Les modules Heaven normatifs de spécification ne seront ajoutés qu'après stabilisation de ce socle et définition du checker indépendant ; aucun fichier .hvn décoratif ne sera étiqueté « spécification vérifiée ».


## 12. Contrats de programmes : modèle logique cible

Une spécification de programme doit être indexée par le programme et ses types d'entrée/sortie, plutôt qu'être un commentaire attaché au code. Le modèle logique visé est :

\[
\mathrm{Hoare}(p) \;=\; \prod_{x:\mathrm{Input}(p)}
  \mathrm{Pre}(p,x)\to
  \sum_{y:\mathrm{Output}(p,x)}\mathrm{Post}(p,x,y)
\]

Cette notation décrit une cible dépendante. Elle ne prétend pas que Sigma, les preuves de contrats ou cette syntaxe sont actuellement disponibles dans le compilateur.

| Garantie | Objet formel | Limite à expliciter |
|---|---|---|
| Correction partielle | précondition, exécution, postcondition | ne garantit pas la terminaison |
| Correction totale | correction partielle + preuve de terminaison | dépend du modèle de calcul et des hypothèses d'entrée |
| Sûreté des effets | effets déclarés et capacités autorisées | n'établit pas à elle seule les propriétés du système hôte |
| Ownership/QTT | ressources consommées, empruntées, transférées ou effacées | doit correspondre aux transitions runtime réelles |
| Invariant | prédicat préservé par chaque transition | nécessite une relation de transition définie |
| Protocole | traces conformes à un type de session | ne garantit pas la disponibilité du réseau |
| Budget | borne symbolique sur une métrique et son périmètre | une borne CPU abstraite n'est pas une latence murale garantie |

Les preuves de contrats sont destinées à la quantité zéro lorsqu'elles n'ont pas d'effet observable : elles sont alors effaçables au compile-time. Un contrôle dynamique éventuel doit être explicitement demandé et comptabilisé. Il n'y a pas de vérification runtime implicite ajoutée à tous les appels.

Pour les systèmes concurrents, une postcondition sur une exécution isolée ne suffit pas. Le modèle devra distinguer propriétés de sûreté sur les préfixes de trace, propriétés de vivacité, hypothèses d'équité du scheduler, défaillances réseau et comportements de supervision. Les propriétés de vivacité sont toujours conditionnelles aux hypothèses annoncées.

Les contrats de ressource doivent nommer la métrique, la portée, l'unité, le point de mesure et les hypothèses matérielles/OS. Une mesure observée, une limite configurée et une borne prouvée sont trois objets différents.
