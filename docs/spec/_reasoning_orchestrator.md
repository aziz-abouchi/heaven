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

## Projection d'un snapshot vers les moteurs relationnels

`KnowledgeLogicSnapshot` projette un snapshot du `KnowledgeStore` dans les deux moteurs natifs via une relation canonique `rdf_triple/3`. Les nœuds RDF sont encodés avec des préfixes de type (`u`, `b`, `l`) et des champs hexadécimaux afin d'éviter les collisions de représentation et les caractères spéciaux dans les atomes Prolog.

La projection conserve l'identifiant du snapshot source et son nombre d'assertions. Elle ne modifie pas le `KnowledgeStore`. Les moteurs possèdent leurs propres copies des données ; le budget d'import compte les charges utiles textuelles dans les deux représentations, mais ne constitue pas une mesure exacte du RSS ou de la consommation totale de l'allocateur. Le nombre d'assertions et la taille de chaque champ sont également bornés.

Le pointeur retourné est alloué sur le tas parce que le moteur miniKanren conserve un pointeur vers son `Core Store` interne. Le snapshot doit rester vivant tant que les moteurs, motifs ou contextes qui lui empruntent des références sont utilisés. La projection est figée par convention après initialisation, mais les champs des moteurs restent mutables pour leurs API de requête. Toute décision appliquée au KnowledgeStore doit vérifier que son `snapshotId` correspond encore à celui de la projection ; cet identifiant est non cryptographique.

Les résultats des deux moteurs restent `untrusted`. Aucune provenance de prémisses n'est encore propagée dans les réponses logiques et aucune réponse n'est réinjectée automatiquement dans le KnowledgeStore.

L'adaptateur RDFS calcule actuellement la fermeture transitive `rdfs:subClassOf` sur tout le snapshot ; `Request.query` n'est pas encore interprétée par cet adaptateur. Cette version est séquentielle. Les délais, annulations, budgets CPU/mémoire, exécution concurrente, sandbox et isolation des processus externes restent à implémenter. Le moteur Prolog existant conserve ses limites internes actuelles (profondeur 30, 20 solutions, arité 8) et son espace de renommage mutable impose un accès sérialisé. L'adaptateur utilise solveChecked, qui propage les erreurs d'allocation ; l'API solve historique reste disponible pour compatibilité. L'adaptateur miniKanren reçoit un motif Core déjà construit : la construction/élaboration de requêtes depuis du texte reste à fournir. Un callback bloquant ne peut donc pas encore être interrompu par l'orchestrateur.

## MiniKanren : garanties et limites du noyau d'unification

Le noyau `src/logic/kanren_expr.zig` fournit une unification structurelle volontairement restreinte :

- `walk` déréférence les substitutions de manière itérative et borne le nombre d'étapes par la taille de la substitution ;
- l'occurs-check parcourt itérativement le graphe Core, y compris les têtes d'applications et les deux spans des relations/bindings ;
- l'unification publique est transactionnelle : les liaisons intermédiaires sont préparées dans une substitution privée et ne sont publiées qu'en cas de succès ;
- les bindings et relations comparent leurs contenus dans les deux spans, pas seulement leur étiquette ;
- les expressions `lambda` et `evar` sont rejetées tant que l'équivalence alpha et la sémantique des variables existentielles ne sont pas définies ;
- la profondeur structurelle est bornée à 256 niveaux et les inspections de l'unification comme de l'occurs-check à 100 000 par opération ; un dépassement produit `StepLimitExceeded`.

Ce durcissement ne transforme pas le moteur en miniKanren complet : la recherche relationnelle demeure un balayage borné de faits préconstruits. Les combinateurs `fresh`, `conde`, la recherche récursive relationnelle et l'entrelacement équitable restent à implémenter.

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
