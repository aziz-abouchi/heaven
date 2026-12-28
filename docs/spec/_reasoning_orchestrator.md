# Orchestrateur des moteurs de raisonnement

**Statut :** première infrastructure exécutable d'orchestration synchrone ; les adaptateurs natifs RDFS, Prolog et miniKanren sont branchés ; les connecteurs de services externes ne sont pas encore fournis.

## Objectif

Heaven doit pouvoir solliciter plusieurs moteurs spécialisés sans fusionner leurs sémantiques : moteur ontologique, miniKanren, Prolog, solveurs SMT, index Mathlib/Lean, recherche sémantique et assistants LLM.

`src/knowledge/orchestrator.zig` fournit un registre d'adaptateurs et un orchestrateur qui sélectionne les adaptateurs par capacités et moteurs préférés, leur transmet une requête bornée, collecte leurs résultats et rapporte les erreurs par adaptateur.

## Contrat d'un adaptateur

Chaque adaptateur déclare :
- un identifiant stable (128 octets maximum, copié et possédé par le registre) ;
- une identité de moteur ;
- les capacités qu'il sait fournir (copiées par le registre, 16 maximum) ;
- un contexte opaque emprunté (le déclarant doit le maintenir vivant tant que le registre peut exécuter l'adaptateur) et une fonction d'exécution.

Les adaptateurs ne peuvent publier des résultats qu'au moyen du `Collector`. Celui-ci :
- copie les champs textuels et les références de prémisses ;
- possède les identifiants/capacités enregistrés et les noms d'adaptateurs copiés dans le rapport, indépendamment de la durée de vie des buffers du déclarant ou du registre ;
- impose l'identité du moteur enregistrée, plutôt que celle déclarée dans le résultat ;
- applique un plafond de confiance défini par le code hôte (par défaut `untrusted`) et rabaisse toute revendication supérieure ; seul l'adaptateur RDFS intégré reçoit actuellement le plafond `inferred` ;
- rejette toute tentative de se déclarer `kernel_checked` ou `locally_verified` ;
- applique une limite globale de résultats.

L'échec d'un adaptateur annule ses résultats partiels et n'empêche pas les autres adaptateurs sélectionnés de s'exécuter.

## Budgets V0

- requête : 64 KiB maximum ;
- registre : 32 adaptateurs maximum ;
- filtres de capacités et moteurs préférés : 16 entrées maximum chacun ;
- exécution : limite configurable d'adaptateurs par requête ;
- résultats : limite configurable, plafonnée à 4096.
- adaptateur RDFS : 4096 assertions source maximum et 250 000 inspections d'arêtes maximum par fermeture ; dépassement refusé sans publier de résultat partiel.
- adaptateur Prolog : 100 000 inspections de clauses maximum par requête, en plus des limites internes de profondeur et de solutions.
- adaptateur miniKanren : 100 000 faits inspectés maximum par requête ; les réponses sont plafonnées par le budget global du collecteur.

L'adaptateur RDFS calcule actuellement la fermeture transitive `rdfs:subClassOf` sur tout le snapshot ; `Request.query` n'est pas encore interprétée par cet adaptateur. Cette version est séquentielle. Les délais, annulations, budgets CPU/mémoire, exécution concurrente, sandbox et isolation des processus externes restent à implémenter. Le moteur Prolog existant conserve ses limites internes actuelles (profondeur 30, 20 solutions, arité 8) et son espace de renommage mutable impose un accès sérialisé. L'adaptateur utilise solveChecked, qui propage les erreurs d'allocation ; l'API solve historique reste disponible pour compatibilité. L'adaptateur miniKanren reçoit un motif Core déjà construit : la construction/élaboration de requêtes depuis du texte reste à fournir. Un callback bloquant ne peut donc pas encore être interrompu par l'orchestrateur.

## Projection commune du KnowledgeStore vers les moteurs logiques

Le type `KnowledgeLogicSnapshot` construit une projection immuable et bornée d'un snapshot du `KnowledgeStore` vers les deux moteurs relationnels existants :

- miniKanren reçoit des relations Core `rdf_triple(S, P, O)` dans son propre `expr.Store` ;
- Prolog reçoit les mêmes faits `rdf_triple(S, P, O)` dans un `PrologEngine` indépendant ;
- les deux projections sont produites dans le même ordre à partir des mêmes assertions source et portent le même `SnapshotId`.

Les nœuds RDF sont encodés en atomes hexadécimaux typés (`u` URI, `b` blank node, `l` literal). Chaque champ est hexadécimal et séparé sans ambiguïté ; les virgules, espaces, parenthèses, caractères Unicode et ponctuations des valeurs ne peuvent donc pas modifier la syntaxe des faits Prolog. L'encodage distingue également l'absence d'un datatype/langue d'une valeur textuelle.

La projection refuse plus de 100 000 assertions, plus de 64 MiB de termes encodés ou un champ de nœud supérieur à 1 MiB. Elle ne modifie jamais le KnowledgeStore source et conserve son identifiant de snapshot.

**Limite de confiance importante :** le pont permet aux moteurs de rechercher et unifier les triplets RDF, mais les solutions miniKanren/Prolog restent `untrusted`. Cette première version ne rattache pas encore chaque substitution aux indices exacts des assertions qui l'ont produite ; elle ne peut donc pas publier de provenance de prémisses ni alimenter automatiquement le KnowledgeStore. Aucun résultat logique n'est une preuve formelle. L'étape suivante est un moteur de requêtes qui transporte les références de prémisses à travers chaque branche de résolution.

## Assistance au développement et type-driven development

Le module bootstrap `src/knowledge/dev_assistant.zig` introduit un planificateur typé de requêtes d'assistance. Il ne modifie aucun fichier et ne prétend pas effectuer lui-même la synthèse : il sélectionne les moteurs et fixe les contrôles indépendants exigés avant qu'une proposition puisse être utilisée.

Les tâches distinguées comprennent :
- complétion d'un hole sous type attendu ;
- inférence d'un type et diagnostic de contraintes ;
- recherche d'instances et d'usages d'API ;
- synthèse de motifs ;
- génération de propriétés ;
- recherche d'une preuve ;
- explication de contraintes et planification de refactorisation.

La sélection est déterministe : miniKanren et Prolog explorent les relations et les règles ; le typechecker Heaven doit valider toute complétion ou proposition de type ; les preuves exigent à la fois le typechecking du programme et une vérification par le kernel local de confiance. La génération de propriétés et les refactorisations exigent à la fois le typechecking et les tests.

### Contrat de sûreté

Un résultat de moteur logique est un candidat, jamais une modification autorisée du programme. Le planificateur fixe `may_edit_source = false`. Les étapes futures devront ajouter une boucle explicite : extraire le contexte typé et les holes depuis le compilateur, construire les goals relationnels, obtenir plusieurs candidats bornés, les vérifier par typechecking, tests et éventuellement kernel, puis présenter un diff à l'utilisateur. Aucune application silencieuse n'est permise.

### Contexte Core structuré : premier contrat exécutable

`src/knowledge/dev_assistant.zig` expose désormais `DevelopmentContext`, `contextForHole()`, `prepare()` et `prepareHole()`. `contextForHole()` dérive l'identifiant du hole depuis le nœud Core lui-même, au lieu de faire confiance à un ID fourni séparément. Le contexte emprunte un unique `expr.Store` immuable et transporte :
- l'identifiant du snapshot source ;
- l'identifiant et le nœud Core du hole ;
- le type attendu (référence dans le même Store) ;
- les bindings locaux, chacun avec son type et sa quantité `expr.Quantity` ;
- les effets permis et les capacités disponibles ;
- les obligations représentées par des références Core.

`validateContext()` vérifie les références, la cohérence du couple hole ID/nœud, les noms locaux dupliqués et les limites de taille. Les limites par défaut sont 64 KiB par requête, 1 000 000 nœuds Core, 256 bindings, 64 effets/capacités, 128 octets par label et 256 obligations. Les requêtes vides ou trop longues sont refusées avant dispatch. Les limites fournies par l'appelant peuvent être resserrées, jamais relevées au-delà de ces plafonds absolus. La validation structurelle n'est ni un typechecking ni une preuve. Les tableaux et le Store sont empruntés : ils doivent rester vivants et immuables pendant toute l'exécution.

Le planificateur ne déclare plus le typechecker, Lean ou Rocq comme moteurs de recherche disponibles par défaut : le typechecker est un **gate indépendant**, et les assistants externes ne sont sélectionnés que lorsqu'un adaptateur réellement enregistré les fournit. Cela évite de planifier silencieusement une capacité absente.

Les requêtes du planificateur filtrent actuellement sur `relational_logic`, seule capacité déclarée par les adaptateurs miniKanren et Prolog intégrés. Les contraintes de typage et la preuve sont des étapes de validation indépendantes, pas des capacités exigées des adaptateurs relationnels ; les déclarer obligatoires aurait exclu ces deux moteurs du dispatch.

Les reçus de validation sont liés à la fois à `source_snapshot_id` et à `candidate_digest`. La décision d'acceptation reçoit explicitement la paire cible attendue (`source_snapshot_id`, `candidate_digest`) et compare chaque reçu à cette cible. Un typecheck, une suite de tests ou une preuve effectués sur un autre snapshot ou un autre candidat ne peuvent pas autoriser la proposition courante. Une preuve locale exige un reçu de typecheck et un reçu kernel portant exactement la même paire d'identifiants.

Ce contrat est un point d'intégration pour le compilateur, pas encore un extracteur automatique. La construction de ce contexte depuis les environnements d'élaboration, les signatures de fonctions et `HoleState` reste à connecter. Les annotations de quantité dans l'élaboration actuelle sont encore partiellement refusées ; leur présence dans le modèle de contexte ne signifie donc pas qu'elles sont déjà disponibles dans tous les programmes source.

### Type-driven development visé

Le contexte transmis aux moteurs doit inclure au minimum :
- type attendu du hole et variables de types libres ;
- contexte local des variables et leurs multiplicités QTT (0/1/ω) ;
- contraintes de classes/traits, effets et capacités ;
- contraintes de ressources et de terminaison ;
- hypothèses et obligations déjà prouvées ;
- provenance des symboles et version du snapshot de workspace.

miniKanren est particulièrement adapté à la recherche de substitutions et de structures de programmes satisfaisant plusieurs contraintes. Prolog convient à l'application de règles déclaratives et à la recherche de plans. Aucun des deux ne remplace le typechecker, l'évaluateur ou ProofCore.

## Frontière de confiance

Les résultats restent des propositions ou des assertions externes. L'identité de moteur et les champs de confiance ne constituent pas une authentification cryptographique. Les données provenant du réseau ou d'un solveur doivent être validées et leurs prémisses résolues dans le snapshot local avant toute utilisation sensible.

Seul un vérificateur local indépendant peut attribuer le statut de preuve vérifiée. Le registre ne fournit aucun moyen à un adaptateur de s'auto-certifier. Le plafond de confiance est une politique du code hôte, pas une valeur choisie par l'adaptateur.

## État et prochaines étapes

Implémenté :
- registre borné et sélection par capacités ;
- adaptateur natif RDFS connecté au `KnowledgeStore`, avec prémisses conservées ;
- fermeture RDFS bornée par la taille du snapshot, le travail d'exploration et le budget de résultats ;
- adaptateur Prolog connecté au moteur existant, avec requêtes textuelles strictes et résultats explicitement non certifiés ;
- exécution Prolog bornée par un budget explicite d'inspections de clauses ;
- adaptateur miniKanren connecté aux motifs de relations Core préconstruits, sans parser parallèle ;
- exécution miniKanren bornée par les inspections de faits et le budget de réponses ;
- routage optionnel par moteurs préférés ;
- collecte avec copie des données ;
- provenance moteur imposée par le registre ;
- isolation des échecs et rollback des sorties partielles ;
- tests de routage, d'anti-auto-certification et de limite de requête.

À construire :
1. étendre l'adaptateur ontologique à OWL et aux explications de plusieurs chemins ;
2. étendre miniKanren au-delà des faits relationnels plats, avec contrôle d'occurs-check et prise en charge des formes Core actuellement rejetées ;
3. pont de processus SMT-LIB vers Z3/cvc5 avec timeout, annulation et extraction de modèles ;
4. index Mathlib/Lean (déclarations, types, dépendances et provenance) ;
5. connecteurs de recherche sémantique et LLM, locaux puis distants ;
6. validation locale des résultats et conversion en obligations de preuve ;
7. transport distant via WebRTC avec authentification, quotas et validation des pairs.

Les connecteurs externes ne doivent pas devenir des dépendances obligatoires du compilateur ou du noyau.
