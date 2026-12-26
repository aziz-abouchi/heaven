# Programmation pilotée par les types, les preuves et la sémantique

**Statut :** chantier actif. Le premier durcissement du cycle de vie des holes est implémenté dans `src/core/hole.zig` et doit encore être validé par CI. Les autres capacités décrites ici sont des objectifs, pas des fonctionnalités acquises.

## Intention

Heaven ne vise pas à reproduire uniquement le développement interactif d'Idris ou d'Agda. Le but est de réunir dans un même workflow :

- la construction guidée par les types ;
- les obligations de preuve et leurs certificats ;
- la préservation sémantique à travers le MIR et les backends ;
- l'exploration d'équivalences par e-graphs ;
- les contraintes d'effets, de ressources et de capabilities ;
- les invariants des acteurs et des protocoles distribués.

Le système doit aider à découvrir et construire des solutions, mais le noyau de confiance reste indépendant des moteurs qui proposent ces solutions.

## Invariants

1. **Unfinished means unfinished.** Un hole ouvert ou une obligation non résolue ne peut pas être exécuté ni certifié.
2. **Suggestions are untrusted.** Les tactiques, solveurs, e-graphs, agents et modèles de langage proposent des candidats ; le checker indépendant décide de leur acceptation.
3. **Proofs are scoped.** Chaque certificat identifie exactement l'énoncé, les hypothèses, les axiomes, la sémantique et le vérificateur auxquels il se rapporte.
4. **Effects are part of the goal.** Le type attendu ne suffit pas lorsqu'une expression peut consommer une ressource, exercer une capability ou produire un effet.
5. **Distributed evidence is rechecked.** Une preuve ou une égalité reçue d'un pair WebRTC est non fiable jusqu'à vérification locale.
6. **No silent weakening.** Une approximation, un solveur incomplet ou un timeout ne peut pas être transformé en succès logique.

## État de code vérifié avant cette tranche

- `HoleState` gère les identifiants, les substitutions et l'inspection des trous.
- `HoleRuntime` fournit création, raffinement et affichage.
- L'inférence du type d'un hole reste heuristique et limitée à quelques opérateurs arithmétiques/logiques.
- `Tactic.cases` dans `src/core/tactics.zig` ne traite que les deux cas de Nat (zéro et successeur).
- `TypeRegistry` enregistre les déclarations et constructeurs mais son propre commentaire précise qu'il ne fait pas encore de type-checking.
- Le kernel CIC et le pont Core/Term ont des périmètres limités. Une session tactique résolue n'est pas, à elle seule, une preuve kernel-certified.
- L'E-Graph peut explorer et fusionner des classes ; toute extraction destinée à être certifiée doit disposer d'une justification vérifiable par le noyau.

## Première tranche implémentée : intégrité des holes

Le module `src/core/hole.zig` est durci pour :

- ne faire avancer le compteur d'identifiants qu'après réservation de la métadonnée et création réussie du nœud ;
- refuser le débordement de l'espace `u32` ;
- rejeter les identifiants d'expression invalides ;
- effectuer un occurs-check transitif en suivant les substitutions déjà établies ;
- interdire le remplacement silencieux d'un hole déjà raffiné ;
- distinguer les erreurs `UnknownHole`, `InvalidExpression`, `OccursCheck` et `AlreadyRefined` ;
- suivre les substitutions transitives lors de l'inspection des holes non résolus, avec un budget de profondeur qui échoue en mode fermé sur un graphe malformé ;
- respecter les champs enfants réels des nœuds Core (`apply`, `bind`, `lambda`, `relation`).

Des tests couvrent les cycles directs et indirects, la monotonie des raffinements, les références invalides, l'épuisement d'identifiants et les substitutions transitives. Leur passage doit être confirmé par CI ; aucune validation locale Zig n'est revendiquée.

## Architecture cible

### A. Obligations de construction

Remplacer le simple placeholder par un objet d'obligation structuré, contenant au minimum :

- identifiant stable et génération ;
- expression/position source ;
- type attendu et variables de types non résolues ;
- contexte local (liaisons et hypothèses) ;
- contraintes d'unification ;
- effets et capabilities disponibles/requises ;
- ressources linéaires ou affines encore disponibles ;
- obligations secondaires et dépendances entre holes ;
- provenance et historique des raffinements.

Le contexte ne doit pas être copié comme une chaîne de diagnostic : il doit référencer des identités de bindings et des contraintes typées.

### B. Raffinement transactionnel

Un raffinement candidat doit être préparé, vérifié puis commité atomiquement. Une erreur de type, un occurs-check, une violation de quantité ou une capability manquante laisse le ProofState inchangé. Les holes dépendants sont invalidés/recalculés explicitement lorsque leur contexte évolue.

### C. Cases et induction génériques

Relier le tactic engine au registre des types après avoir renforcé ce registre :

- metadata de constructeur complète et typée ;
- paramètres de type et paramètres dépendants ;
- substitution capture-avoiding des variables et paramètres ;
- génération d'un sous-but par constructeur ;
- hypothèses d'induction pour les champs récursifs ;
- exhaustivité, constructeurs impossibles et types indexés ;
- refus explicite des déclarations incomplètes ou ambiguës.

L'ancienne tactique Nat doit rester une voie de compatibilité jusqu'à ce que le chemin générique produise les mêmes obligations et passe les tests.

### D. Synthèse guidée par les contraintes

Construire un moteur déterministe à budgets :

1. candidats locaux (hypothèses, variables, constructeurs, fonctions en portée) ;
2. application de fonctions dont le type peut unifier avec la cible ;
3. recherche bornée sur les arguments manquants ;
4. résolution des contraintes d'effets/capabilities/quantités ;
5. élimination des candidats incompatibles ;
6. classement explicable, sans transformer le classement en preuve.

Chaque candidat produit un terme Core et un ensemble d'obligations. Il est accepté uniquement après type-checking puis vérification des preuves nécessaires.

### E. Preuves du MIR et des optimisations

Un certificat de transformation doit lier :

- le digest du MIR source et du MIR cible ;
- la version de la sémantique et des règles ;
- les hypothèses/axiomes ;
- la justification de chaque réécriture ;
- le périmètre des effets et des opérations mémoire.

Le kernel doit vérifier le certificat ou une preuve reconstruite, pas faire confiance au moteur d'optimisation. Les tests différentiels et fuzzing restent complémentaires, jamais présentés comme une preuve formelle.

### F. Mémoire, capacités et concurrence

Ajouter des obligations vérifiables pour :

- validité des handles et provenance des ressources ;
- absence d'usage après libération ;
- respect des quantités linéaires/affines ;
- préservation des invariants d'acteurs ;
- transitions d'état et protocoles de communication ;
- budgets et isolation des effets ;
- compatibilité des versions de code lors du hot reload.

### G. Distribution WebRTC

La réplication de preuves, d'E-Graphs et d'obligations se fait par objets adressés par contenu. Un pair peut proposer un lemme, une réécriture ou un candidat ; le nœud receveur :

1. valide les digests et versions ;
2. vérifie les hypothèses et le contexte ;
3. reconstruit ou vérifie localement la preuve ;
4. contrôle types, effets, capabilities et sémantique ;
5. n'admet que les objets compatibles et vérifiés.

Un pair ne peut ni accorder une capability ni certifier une preuve pour un autre nœud.

## Ordre de réalisation

| Étape | Livrable | Critère d'acceptation |
|---|---|---|
| 1 | Holes sûrs et tests | Aucun cycle direct/indirect ; état inchangé en cas d'échec |
| 2 | Contexte typé des holes | Type, bindings, contraintes et capabilities exacts dans les diagnostics |
| 3 | TypeRegistry fiable | Constructeurs et arguments typés, paramètres correctement instanciés |
| 4 | Cases générique | Sous-buts corrects pour plusieurs ADT, y compris récursifs |
| 5 | ProofState transactionnel | Une tactique échouée restaure exactement l'état logique |
| 6 | Synthèse bornée | Candidats explicables, typés et kernel-checkés |
| 7 | Certificats MIR/e-graph | Rejet d'un certificat altéré ou hors périmètre |
| 8 | Obligations mémoire/effets/acteurs | Tests négatifs et vérification des invariants |
| 9 | Échange WebRTC | Les objets distants ne deviennent fiables qu'après vérification locale |

## Hors garanties actuelles

Ce document ne revendique pas encore : type-driven development complet, synthèse de programmes générale, élimination générique des cas, preuve de préservation complète du MIR, vérification générale de la mémoire, ni preuve distribuée. Chaque capacité doit avoir son implémentation, ses tests négatifs et ses critères de confiance propres.
