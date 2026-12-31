# Moteurs logiques — architecture et responsabilités

**Mise à jour :** 2026-12-28  
**Statut :** audit du code actif et du pont KnowledgeStore.

## Moteurs réellement actifs

Le build courant expose deux moteurs logiques utilisés par le langage ou le runtime :

| Module source | Paradigme | Usage actuel |
|---|---|---|
| `src/logic/kanren_expr.zig` | miniKanren Store-based, termes Core `Id`, unification par substitutions | Magics `fact`/`query`, adaptateur KnowledgeStore |
| `src/runtime/prolog.zig` | Prolog SLD, termes représentés par chaînes, clauses de Horn | Magics Prolog, shell, adaptateur KnowledgeStore |

Le module miniKanren actif n'est pas `src/core/kanren_expr.zig` : il se trouve dans `src/logic/kanren_expr.zig`. Les notes historiques qui mentionnent `src/logic/kanren.zig`, `KanrenEngine` ou un module `kanren_legacy` ne décrivent plus le build courant ; ce fichier n'est pas présent sur `main` à la date de cet audit. Il ne faut donc pas compter ce moteur Term-based comme un moteur actif sans restaurer son implémentation et ses tests.

## Capacités et limites à ne pas masquer

### miniKanren Store-based

- Les faits sont des relations Core enregistrées dans un `expr.Store`.
- `queryPatternBounded` unifie un motif de relation avec les faits du KB.
- Les limites de réponses et d'inspections de faits sont explicites.
- Cette implémentation reste un sous-ensemble relationnel : elle ne fournit pas encore la recherche multi-buts récursive, la composition générale de goals, la négation contrôlée, ni les garanties de fairness d'un miniKanren complet.
- L'adaptateur KnowledgeStore reçoit un motif Core déjà construit ; il n'existe pas encore d'élaboration complète d'une requête textuelle vers un AST relationnel.

### Prolog

- Le moteur applique une résolution SLD sur des faits et clauses.
- Les termes et variables sont actuellement encodés par chaînes ; l'arité est bornée à 8.
- Le renommage des variables utilise un espace de travail mutable : les appels sur une même instance doivent être sérialisés.
- Les résultats restent non certifiés ; les limites de profondeur, de solutions et d'inspections doivent être considérées ensemble.

## Pont vers l'ontologie

`src/knowledge/orchestrator.zig` fournit les adaptateurs RDFS, Prolog et miniKanren. Depuis `KnowledgeLogicSnapshot`, les assertions du KnowledgeStore sont projetées dans les deux moteurs sous une relation commune :

```
rdf_triple(Subject, Predicate, Object)
```

L'encodage des nœuds RDF est typé et hexadécimal afin de préserver les valeurs contenant des caractères spéciaux sans injecter de syntaxe Prolog. Le KnowledgeStore reste la source de vérité ; les deux moteurs reçoivent des copies cohérentes d'un snapshot immuable.

Cette projection ne transmet pas encore les références de prémisses à travers les substitutions. Les résultats restent donc `untrusted`, ne doivent pas être réinjectés automatiquement dans l'ontologie et ne constituent jamais une preuve formelle.

## Assistance au développement et type-driven development

Le module bootstrap `src/knowledge/dev_assistant.zig` fournit une première politique de sélection des moteurs pour dix tâches : complétion de holes, inférence et diagnostic de types, découverte d'instances et d'API, synthèse de motifs, génération de propriétés, recherche de preuves, explication de contraintes et planification de refactorisation.

Son contrat Core structuré transporte un identifiant de snapshot, un nœud hole réel, le type attendu, les bindings locaux et leurs quantités `expr.Quantity`, les effets permis, les capacités et les obligations. Les références sont vérifiées et le contexte est borné avant dispatch. L'identité du hole est extraite du nœud Core, pas acceptée comme un ID indépendant.

Le typechecker et ProofCore ne sont pas des moteurs de recherche présumés disponibles : ce sont des portes de validation indépendantes. Les reçus de validation doivent correspondre au snapshot source et au digest exact du candidat. Une suggestion logique ne modifie jamais le source automatiquement.

### Sûreté de l'unification miniKanren

L'unification Core de `src/logic/kanren_expr.zig` effectue désormais un occurs-check sur le graphe d'expressions complet avant de lier un hole. Le parcours est itératif, visite chaque nœud au plus une fois et suit notamment la tête d'une application, ses arguments et les enfants des spans. L'occurs-check et l'unification sont chacun plafonnés à 100 000 inspections ; l'unification structurelle récursive est limitée à 256 niveaux. Tout dépassement retourne `StepLimitExceeded`. Une substitution cyclique construite hors de l'API d'unification ne peut pas provoquer une récursion infinie dans `walk()`.

Chaque appel public à `unify()` est transactionnel : il travaille sur une copie de la substitution et ne publie celle-ci qu'en cas de succès. Un échec sur un argument ultérieur ne laisse donc pas les liaisons partielles des arguments précédents. L'unification de `bind` compare maintenant ses enfants, au lieu de comparer seulement le nom du binder (son ancien champ `aux` ne représentait pas son contenu).

Les requêtes relationnelles comparent désormais les deux spans d'arguments du nœud `relation` (`span_a` et `span_b`). L'ancien chemin ne comparait que le premier : une relation à deux groupes d'arguments pouvait donc produire une réponse faussement positive.

Les lambdas et evars restent refusés par l'unification structurelle : les accepter exige une sémantique de liaison, d'alpha-équivalence et de variables propres. L'API `Subst.bind()` reste une primitive bas niveau ; elle ne réalise pas elle-même l'occurs-check. Les appels applicatifs doivent passer par `unify()`.

### Limites actuelles du typage

Le contexte sait représenter les quantités QTT, mais son extraction depuis les environnements du compilateur n'est pas encore câblée. L'élaboration actuelle refuse encore certaines annotations de quantités. De plus, `src/core/types.zig` contient des parties HM et un checker dépendant indisponible : `DependentChecker` ne met pas en œuvre les règles de typage dépendant et ses opérations concernées retournent désormais explicitement `DependentTypingUnavailable` ; `TypeEnv.infer` refuse également de fabriquer un type et retourne cette erreur. Ce comportement fail-closed évite les faux positifs, mais ne constitue pas un checker opérationnel. Il serait incorrect de présenter aujourd'hui le type-driven development dépendant complet comme opérationnel.

La prochaine intégration doit connecter le compilateur au contexte sans reconstruire ni sérialiser prématurément les types : utiliser les IDs Core du même Store, préserver les multiplicité QTT et la provenance, puis construire des goals miniKanren/Prolog depuis un AST de contraintes typé. Le typechecker doit ensuite vérifier les candidats avec son implémentation réellement disponible.

## Architecture cible

Les moteurs ne doivent pas être fusionnés. Ils doivent partager :

1. un modèle relationnel de données, avec identifiants typés et provenance ;
2. un protocole de requête élaboré depuis la syntaxe Heaven ;
3. des budgets communs de pas, profondeur, résultats, mémoire et temps ;
4. un format de résultat portant les références exactes des assertions source ;
5. un chemin de vérification indépendant avant toute promotion de confiance.

Le miniKanren doit servir les requêtes relationnelles, la synthèse et les contraintes relationnelles du compilateur. Prolog doit servir les règles de Horn, les bases de règles et les recherches dirigées. L'ontologie fournit le vocabulaire typé, les axiomes RDF/RDFS/OWL et les sources de connaissances. L'orchestrateur choisit les moteurs sans leur imposer une sémantique commune artificielle.

## Intégration dans Heaven

Les interfaces natives doivent devenir utilisables dans les programmes Heaven, et pas seulement depuis le shell ou le code Zig :

- déclarations de faits et de règles ;
- requêtes relationnelles avec variables et motifs ;
- requêtes sur le KnowledgeStore et les ontologies ;
- composition contrôlée de goals miniKanren ;
- clauses Prolog avec stratégies et limites explicites ;
- explications des résultats et liens vers les assertions sources ;
- diagnostics de non-termination, dépassement de budget et absence de solution.

Les implémentations Zig restent des composants de bootstrap. Les API, les représentations sémantiques et les tests de conformité doivent avoir une trajectoire explicite de réimplémentation en Heaven.
