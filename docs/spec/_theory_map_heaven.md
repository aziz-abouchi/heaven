# Cartographie théorique pour Heaven

**Date :** 2026-12-28  
**Statut :** synthèse de recherche et propositions d'intégration. Aucune implémentation nouvelle ni preuve de Heaven n'est revendiquée.

## 1. Principe de sélection

Une théorie n'entre pas dans Heaven pour son seul intérêt mathématique. Elle doit résoudre un problème concret, apporter une propriété vérifiable, améliorer la modularité, réduire un coût mesuré ou fournir une représentation commune à plusieurs sous-systèmes.

Séparer systématiquement :
- **noyau de confiance** : règles petites, explicites et contrôlées ;
- **solveurs et moteurs** : calcul, recherche, optimisation et heuristiques non fiables par défaut ;
- **bibliothèques de preuves** : résultats revérifiés par le noyau ;
- **runtime** : exécution des effets, ressources, protocoles et fautes ;
- **outils** : diagnostics, visualisation, génération, benchmarks et observabilité.

Il ne faut pas transformer chaque théorie en primitive du langage. Certaines doivent rester des bibliothèques, analyses ou outils externes dont les résultats sont contrôlés.

## 2. Théories et intégrations possibles

### T1. Théorie des types cubique et fondements univalents

**Apport :** donner un contenu computationnel aux chemins, à l'univalence et aux types inductifs supérieurs. Les dimensions, faces, chemins dépendants et opérations de composition participent à la computation.

**Intégration :**
- noyau : Path, PathP, intervalle, variables de dimension, contraintes de faces et systèmes partiels ;
- conversion : règles cubiques explicites, distinctes de l'égalité propositionnelle et de l'équivalence ;
- calcul : transport, composition de Kan, puis Glue et univalence computationnelle ;
- bibliothèque : HIT, quotients, sphères, suspensions et troncations, avec éliminateurs et règles de calcul déclarés ;
- QTT : définir précisément l'effacement des preuves et le statut des dimensions.

**Garde-fou :** ne pas ajouter l'univalence comme axiome au noyau Peano actuel. Comparer les variantes cubiques, notamment CCHM et cartésienne, sur substitution, canonicité, conversion, coût et complexité du checker.

Références :
- Cohen et al., Cubical Type Theory: https://arxiv.org/abs/1611.02108
- Coquand et al., On Higher Inductive Types in Cubical Type Theory: https://arxiv.org/abs/1802.01170
- Cubical Agda: https://doi.org/10.1017/S0956796821000034

### T2. Théorie des types quantitatives et analyse de ressources

**Apport :** relier types dépendants, usage linéaire/affine et ressources. Les quantités 0/1/ω décrivent effacement, consommation unique et usage non borné.

**Intégration :**
- contrat QTT commun au Core, MIR, closures, continuations et API de ressources ;
- contraintes explicites pour transferts de propriété, buffers, sessions, capabilities et handles de continuation ;
- étude des types additifs dépendants pour les branches consommant des ressources différentes ;
- analyse amortie et coûts d'évaluation : allocations, mémoire, temps, énergie et communication ;
- distinction entre borne statique prouvée, borne conditionnelle à un modèle et mesure empirique.

**Garde-fou :** une quantité QTT ne prouve pas automatiquement une borne temporelle ou énergétique. Il faut une sémantique de coût, des hypothèses sur les primitives et un modèle de machine explicites.

Références :
- Brady, Idris 2: QTT in Practice: https://doi.org/10.4230/LIPIcs.ECOOP.2021.9
- Additive Types in QTT: https://nomos.is.cuni.cz/publication/615593?lang=en
- CMU, Resource Aware Programming Languages: https://www.csd.cmu.edu/course/15714/f25

### T3. Logique de séparation et logique concurrente Iris

**Apport :** prouver des propriétés locales de mémoire et de concurrence au moyen de ressources séparables, d'invariants et de protocoles sur état partagé. Les spécifications logiquement atomiques facilitent le raisonnement modulaire sur les opérations concurrentes.

**Intégration :**
- bibliothèque de logique de séparation pour régions, ownership, emprunts et transferts QTT ;
- invariants pour mailbox, scheduler, registres d'acteurs, files d'attente et transactions Hab ;
- règles de preuve des transitions River : admission, attente, réveil, annulation, terminaison et restauration ;
- raisonnement rely-guarantee pour les interactions entre acteurs indépendants.

**Garde-fou :** Iris est une logique de raisonnement, pas un remplacement automatique du typechecker ni une garantie runtime. Commencer par une bibliothèque et des spécifications mécanisées.

Référence : Jung et al., Iris: https://people.mpi-sws.org/~dreyer/papers/iris/paper.pdf

### T4. Effets algébriques, handlers et continuations

**Apport :** décrire les effets comme opérations et leur interprétation par des handlers composables. Cela peut relier exceptions, état, async, yield, backtracking et opérations distribuées.

**Intégration :**
- effets dans les signatures typées et lignes d'effets ;
- séparation entre opération, handler actif et modèle de reprise ;
- correspondance des handlers aux continuations explicites du runtime ;
- modes de continuation explicites : one-shot, multi-shot si autorisé, abandonnable, transférable ou non transférable ;
- contrôle QTT de la consommation des continuations et ressources capturées ;
- handlers River pour attente, annulation, supervision et budgets.

**Garde-fou :** un handler algébrique n'est pas une continuation restaurable par magie. Capture, ressources capturées, frontières de prompt et conditions de reprise doivent être explicites.

Références :
- Bauer et Pretnar, Programming with algebraic effects and handlers: https://doi.org/10.1016/j.jlamp.2014.02.001
- Leijen, Algebraic Effects for Functional Programming: https://www.microsoft.com/en-us/research/publication/algebraic-effects-for-functional-programming/

### T5. MPST, chorégraphies et automates protocolaires

**Apport :** décrire un protocole global, projeter des types locaux, puis vérifier dualité, conformité et propriétés de progression sous hypothèses explicites.

**Intégration :**
- types globaux avec choix polarisés, récursion, payloads typés, délégation et sessions imbriquées ;
- projection locale avec merge défini mathématiquement et rejet des projections invalides ;
- endpoints typés intégrés à River et aux mailboxes ;
- modélisation de timeout, cancellation, crash, restart, reconnexion et version de protocole ;
- distinction entre progression prouvée, conformité locale et vérification post-hoc de trace ;
- quantités QTT pour suivre l'usage des endpoints et leur fermeture.

**Garde-fou :** la dualité locale ne prouve pas la progression multipartite. Les résultats dépendent de la classe de protocoles, de la projection, du merge, de l'asynchronisme et des hypothèses de fiabilité.

Références :
- Honda, Yoshida, Carbone, Multiparty Asynchronous Session Types: https://doi.org/10.1145/1328438.1328472
- PLS Lab MPST: https://www.pls-lab.org/mpst

### T6. CALM, monotonie logique et CRDT

**Apport :** déterminer quelles computations distribuées peuvent converger sans coordination globale. Les CRDT utilisent notamment des treillis semi-joints ou des opérations commutatives pour obtenir une convergence déterministe sous leurs hypothèses.

**Intégration :**
- types de données répliquées avec lois de jointure, monotonie, causalité et convergence explicites ;
- CRDT état, opération et delta, avec transport anti-entropie ;
- analyse de monotonie pour signaler les opérations nécessitant coordination ;
- distinction entre convergence des répliques, cohérence séquentielle, invariants applicatifs et autorisation ;
- CRDT pour l'état collaboratif Hab, les registres distribués non autoritaires et certaines structures de connaissance ;
- barrières de coordination, transactions ou consensus explicites pour les opérations non monotones.

**Garde-fou :** CALM ne dit pas que tout système distribué peut se passer de coordination. Les invariants métier, suppressions et contraintes globales peuvent l'exiger. La convergence n'implique pas que chaque état intermédiaire satisfasse les règles applicatives.

Références :
- Hellerstein et Alvaro, Keeping CALM: https://arxiv.org/abs/1901.01930
- Shapiro et al., Conflict-free Replicated Data Types: https://doi.org/10.1007/978-3-642-24550-3_29
- Delta-state CRDTs: https://www.sciencedirect.com/science/article/pii/S0743731517302332

### T7. E-graphs, saturation d'égalité et extraction sous coût

**Apport :** conserver simultanément plusieurs expressions équivalentes, appliquer des réécritures puis extraire une représentation selon une fonction de coût.

**Intégration :**
- e-graphs typés et sensibles aux effets, quantités QTT et capacités ;
- analyses d'e-classes : type, taille, coût, provenance, effets, ownership et contraintes de cible ;
- extraction multiobjectif : temps, mémoire, taille binaire, énergie, latence et communication ;
- réécritures accompagnées de justificatifs, contrôlés indépendamment ;
- recherche limitée par budgets et résultats reproductibles.

**Garde-fou :** une équation syntaxique n'est pas toujours une équivalence sémantique. Effets, exceptions, overflow, ordre d'évaluation, ressources et comportements observables doivent être préservés. Un e-graph n'est pas un prouveur.

Références :
- Willsey et al., egg: https://doi.org/10.1145/3434304
- Travaux egg et equality saturation: https://www.mwillsey.com/papers/egg

### T8. Interprétation abstraite et analyses statiques

**Apport :** calculer des sur-approximations sûres de comportements : intervalles, signes, ensembles de valeurs, nullabilité, tailles, alias, états et effets.

**Intégration :**
- domaines abstraits composables dans le MIR : intervalles exacts, congruences, dimensions physiques, tailles et états protocolaires ;
- analyses de flot de contrôle, dominance, initialisation, bounds, overflow et ownership ;
- réutilisation pour diagnostics, élimination de checks, planification de ressources et choix de backend ;
- étiquetage des analyses par domaine, hypothèses, précision et éventuel widening ;
- certificats ou validation indépendante lorsque possible.

**Garde-fou :** une analyse abstraite sûre sur-approxime et peut produire des faux positifs. Une absence d'alarme ne vaut que dans les limites du théorème de soundness de son domaine.

### T9. Types raffinés et solveurs SMT

**Apport :** ajouter des prédicats logiques à des types ordinaires : bornes d'indices, tailles, relations arithmétiques et invariants simples.

**Intégration :**
- raffinements locaux sur paramètres, résultats et invariants ;
- génération d'obligations depuis le typechecker et le validateur MIR ;
- solveurs SMT comme oracles non fiables ;
- repli explicite : prouvé, réfuté ou inconnu/timeout ;
- partage des contraintes avec l'analyse abstraite et les diagnostics.

**Garde-fou :** la décision du noyau ne doit pas dépendre d'un serveur SMT. Un timeout n'est pas une preuve d'invalidité ; une réponse externe n'est pas automatiquement une preuve vérifiée par Heaven.

Référence : Rondon, Kawaguci, Jhala, Liquid Types: https://doi.org/10.1145/1379022.1375602

### T10. Calcul incrémental et dataflow différentiel

**Apport :** mettre à jour un résultat à partir des changements plutôt que recalculer l'ensemble. Le differential dataflow généralise l'incrémentalité à des itérations imbriquées.

**Intégration :**
- graphe de dépendances versionné pour Hab, LSP, diagnostics, compilation et ontologie ;
- propagation de deltas avec invalidation précise ;
- déduplication, cache de résultats purs et reprise après interruption ;
- liens avec les e-graphs pour maintenir les classes d'équivalence incrémentalement ;
- budgets par nœud, backpressure et métriques du travail évité.

**Garde-fou :** l'incrémentalité dépend des hypothèses de monotonie, de stabilité des identifiants et de gestion des suppressions. Les effets externes doivent rester isolés des calculs incrémentaux purs.

Référence : McSherry et al., Differential Dataflow: https://www.microsoft.com/en-us/research/publication/differential-dataflow/

## 3. Convergences à exploiter

| Convergence | Résultat visé |
|---|---|
| HoTT cubique + QTT | preuves et chemins computationnels avec discipline d'effacement et de ressources |
| QTT + Iris | propriété statique et raisonnement modulaire sur ressources partagées |
| Effets + continuations + River | suspension/reprise sémantiquement explicite |
| MPST + QTT + OTP | protocoles de processus dont endpoints, redémarrage et clôture ont des ressources contrôlées |
| CALM + CRDT + MPST | distinguer échanges convergents sans coordination et protocoles exigeant une décision |
| E-graphs + analyse abstraite + SMT | optimiser avec contraintes typées et obligations de correction |
| Dataflow différentiel + Hab + ontologie | propagation incrémentale des changements avec provenance |
| Interprétation abstraite + budgets QTT | estimations sûres, bornes conditionnelles et budgets runtime |

## 4. Ordre d'intégration proposé

### Priorité A — consolider les fondations existantes
1. QTT/MIR : préserver les métadonnées typées et quantitatives dans toutes les transformations MIR.
2. River/OTP : unifier cycle de vie, links/monitors, supervision, annulation et restauration réelle des continuations.
3. MPST : stabiliser projections et traces, puis établir dualité, fidélité et progression par sous-classe.
4. HoTT : spécifier un unique noyau dépendant extensible vers Cubical.

### Priorité B — augmenter vérifiabilité et optimisation
5. Interprétation abstraite et types raffinés comme analyses du MIR.
6. E-graphs avec réécritures typées et certificats indépendants.
7. Logique de séparation pour les invariants de River et des bibliothèques concurrentes.
8. Analyse amortie des coûts, connectée à QTT et aux budgets d'exécution.

### Priorité C — renforcer l'écosystème distribué et réactif
9. CALM/CRDT pour les données répliquées et usages collaboratifs.
10. Dataflow différentiel pour Hab, LSP, compilation et connaissances.
11. Chorégraphies et sessions distribuées pour l'interopérabilité entre nœuds.

## 5. Règles d'architecture

- Pas de second scheduler pour acteurs, streams, tâches ou relations.
- Pas de second noyau de types concurrent au noyau canonique.
- Pas de confiance implicite dans un solveur, une heuristique, un compilateur ou un certificat auto-déclaré.
- Pas de preuve de progression MPST sans hypothèses de réseau et de terminaison explicites.
- Pas de garantie de complexité sans modèle de coût.
- Pas de convergence CRDT présentée comme cohérence métier universelle.
- Pas d'optimisation e-graph sans préservation des effets et comportements observables.
- Pas de calcul incrémental qui masque les effets externes ou les suppressions.
- Les composants bootstrap Zig conservent une trajectoire explicite vers une implémentation ou génération Heaven-native.

## 6. Critères d'admission d'une théorie

Avant toute intégration :
1. définition mathématique minimale ;
2. problème concret de Heaven résolu ;
3. frontières avec les systèmes présents ;
4. propriétés démontrables et hypothèses ;
5. prototype isolé et tests négatifs ;
6. mesure du coût compilation/runtime ;
7. décision de placement : noyau, bibliothèque, analyse, outil ou recherche différée.

**Conclusion.** Heaven n'a pas besoin d'accumuler des théories comme des dépendances. Il doit les faire coopérer autour de contrats stables : termes et preuves, ressources, effets et continuations, protocoles, sémantique distribuée et transformations certifiables. C'est cette articulation qui peut produire un écosystème puissant sans sacrifier Green & Fast.


## 7. Deuxième vague : théories complémentaires

### T11. Sémantique des jeux et modèles interactionnels

**Apport.** La sémantique des jeux interprète les programmes comme des stratégies d'interaction avec un environnement. Elle rend explicites les questions d'ordre des appels, de réponses, de visibilité, de contrôle et de composition.

**Intégration Heaven.**
- Sémantique opérationnelle des fonctions à effets, handlers, continuations et appels FFI.
- Modèles d'interaction pour acteurs, RPC, composants Hab et sessions MPST.
- Définition des observations contextuelles : quelles différences un programme client peut-il réellement distinguer ?
- Preuves de correction des compilations bidirectionnelles et des adaptateurs interopérables par préservation des interactions observables.
- Analyse des comportements non déterministes et des traces concurrentes, en distinguant équivalence de traces et équivalence contextuelle.

**Garde-fou.** Une sémantique de jeux n'est pas automatiquement le meilleur modèle d'exécution concret. Le modèle doit rester proportionné au fragment étudié ; les modèles séquentiels ne prouvent pas à eux seuls les propriétés du runtime concurrent distribué.

Références :
- Abramsky, Jagadeesan, Malacaria, *Full Abstraction for PCF*: https://doi.org/10.1007/3-540-57880-3_25
- Hyland et Ong, *On Full Abstraction for PCF*: https://doi.org/10.1007/3-540-57880-3_26
- *Game Semantics*: https://plato.stanford.edu/entries/game-semantics/

### T12. Théorie des catégories, foncteurs, monades, applicatifs et opérades

**Apport.** Fournir un langage mathématique pour la composition des transformations, des effets et des structures. Les catégories décrivent objets et morphismes ; les foncteurs préservent les structures ; les monades modélisent certaines compositions de calculs avec effets ; les opérades décrivent des opérations à plusieurs entrées et leur composition.

**Intégration Heaven.**
- Formaliser les transformations de compilation comme morphismes avec préconditions, postconditions et provenance.
- Exprimer les interprétations de backends comme foncteurs partiels ou relations sémantiques lorsque la traduction n'est pas exacte.
- Utiliser les opérades pour spécifier la composition des handlers, protocoles, composants Hab et transformations multi-entrées.
- Décrire les abstractions HKT/HIT par leurs lois et morphismes, plutôt que par une simple syntaxe de type constructeur.
- Formaliser les lois de composition de pipeline : identité, associativité lorsque valide, conservation des annotations et compatibilité des frontières.
- Étudier les catégories enrichies par les coûts pour représenter le coût des transformations et l'extraction d'optimisations.

**Garde-fou.** Le vocabulaire catégorique ne constitue pas une preuve par lui-même. Une abstraction ne doit être retenue que si ses objets, morphismes, lois et conditions de validité sont définis et testables. Les monades ne doivent pas être imposées comme modèle universel de tous les effets : handlers, comonades, flèches et structures paramétriques peuvent être plus adaptées selon le cas.

Références :
- Moggi, *Notions of Computation and Monads*: https://doi.org/10.1007/3-540-19020-1_1
- Leinster, *Higher Operads, Higher Categories*: https://arxiv.org/abs/math/0305049
- nLab, *Operad*: https://ncatlab.org/nlab/show/operad

### T13. Domaines de Scott, théorie des domaines et sémantique dénotationnelle

**Apport.** Modéliser récursion, calcul partiel, divergence et approximation par des ordres partiels dirigés et des fonctions continues. C'est un fondement utile pour donner un sens mathématique à la paresse et aux définitions récursives.

**Intégration Heaven.**
- Sémantique des valeurs partielles, de l'évaluation paresseuse explicite et des calculs qui divergent.
- Définition des points fixes des définitions récursives et des opérateurs de programme.
- Modèles de domaines pour les types récursifs, les flux et certaines structures de connaissance partielles.
- Justification de transformations entre évaluation stricte, paresseuse et spécialisée.
- Analyse de la relation entre approximation, productivité des flux et consommation QTT.

**Garde-fou.** Les domaines ne remplacent pas la sémantique opérationnelle du runtime. Il faut relier les deux par des résultats de correction. La productivité d'un flux et sa consommation bornée sont des propriétés distinctes.

Références :
- Scott, *Domains for Denotational Semantics*: https://doi.org/10.1007/3-540-08579-1_4
- Abramsky et Jung, *Domain Theory*: https://www.cs.bham.ac.uk/~axj/pub/papers/handy1.pdf

### T14. Théorie de la réécriture, confluence et terminaison

**Apport.** Comprendre quand les règles de réduction et de réécriture donnent un résultat indépendant de l'ordre d'application. La confluence et la terminaison sont cruciales pour la conversion des types, le calcul du noyau et les optimisations.

**Intégration Heaven.**
- Séparer la réduction computationnelle du noyau, les règles de conversion typée et les réécritures d'optimisation.
- Définir les stratégies de réduction et leurs propriétés.
- Étudier local confluence, confluence, forte normalisation et propriétés de canonicité par fragment.
- Exiger des conditions de terminaison ou des budgets pour les moteurs de réécriture non fiables.
- Produire des certificats de réécriture vérifiables et conserver la provenance de chaque étape.

**Garde-fou.** Confluence seule n'implique pas terminaison ; terminaison seule n'implique pas confluence. Les deux propriétés doivent être établies séparément et pour le système de règles réellement exécuté.

Références :
- Terese, *Term Rewriting Systems*: https://doi.org/10.1017/CBO9780511542847
- Baader et Nipkow, *Term Rewriting and All That*: https://doi.org/10.1017/CBO9781139172752

## 8. Nouvelles convergences

| Convergence | Résultat visé |
|---|---|
| Sémantique des jeux + MPST | spécifications d'interaction et observations de protocoles |
| Sémantique des jeux + compilation bidirectionnelle | préservation du comportement observable, pas seulement des valeurs finales |
| Catégories + HKT/HIT | lois de composition vérifiables pour les abstractions |
| Opérades + handlers | composition structurée de handlers et opérations multi-entrées |
| Domaines + paresse explicite | sémantique de divergence, approximation et productivité |
| Réécriture + HoTT | contrôle de la conversion et des règles computationnelles du noyau |
| Réécriture + e-graphs | distinguer réduction orientée et saturation d'équivalence |
| Catégories enrichies par les coûts + QTT | transformations et programmes avec coût explicite |

## 9. Décisions de placement supplémentaires

- **Noyau :** seulement les règles de réduction, conversion et formation nécessaires à la théorie des types choisie ; la confluence/normalisation sont des propriétés à démontrer, pas des options configurables.
- **Bibliothèques :** abstractions catégoriques, opérades, structures algébriques et preuves de leurs lois.
- **Runtime :** sémantique opérationnelle des continuations, effets, communications et interactions.
- **Analyses :** domaines abstraits, analyse de monotonie, coût et productivité.
- **Optimiseur :** réécriture orientée, saturation d'égalité, extraction et validation des certificats.
- **Interopérabilité :** sémantique des jeux et équivalences observationnelles pour les contrats de traduction.
