# REPL Heaven — développement interactif piloté par les types

**Statut :** spécification produit et technique cible. Le document ne prétend pas qu'un REPL Web intégré, un type checker complet ou le workflow type-driven décrit ici sont déjà implémentés. Les capacités doivent être reliées aux composants Heaven réellement disponibles et étiquetées selon leur maturité.

## 1. Positionnement

Le REPL est une capacité de première classe de la suite Web Heaven et du Heaven Development Environment (HDE). Il est intégré au Web IDE, mais reste utilisable comme outil autonome et via un protocole/CLI stable.

Ce n'est ni un simple terminal système, ni une console JavaScript, ni une zone qui se contente d'évaluer des expressions. C'est un environnement de développement interactif centré sur les types, les contraintes, les effets, les quantités et les preuves.

Hab fournit les primitives du framework web généraliste. L'application REPL/Web IDE est construite avec Hab ; aucune sémantique Heaven ni logique propre au REPL ne doit être enfouie dans le cœur de Hab.

## 2. Boucle type-driven

La boucle de travail cible est :

1. L'utilisateur formule une expression, une déclaration, un type attendu ou une propriété.
2. Heaven analyse l'entrée et expose le contexte : noms en portée, types connus/inconnus, contraintes, effets, capabilities et ressources linéaires/affines disponibles.
3. Le système infère ou vérifie le type, unifie les contraintes et indique les obligations restantes.
4. Si l'expression est incomplète, le REPL conserve un état de construction explicite (holes/obligations) au lieu d'inventer une valeur ou de masquer l'erreur.
5. Il propose des candidats compatibles avec le type et le contexte ; les suggestions restent non fiables jusqu'au type-checking et, si nécessaire, à la vérification indépendante des preuves.
6. L'utilisateur affine le terme, demande une exploration (type, définition, usages, normalisation, équivalences) ou fournit une preuve.
7. Seules les expressions complètement vérifiées et autorisées sont évaluées. Les effets et capabilities sont annoncés avant exécution et soumis à autorisation.
8. Le résultat, son type, les effets observés, le temps et les ressources mesurées sont présentés avec leur provenance.

Le type attendu peut guider la construction : « construire une valeur de T », « compléter ce terme », « quels constructeurs restent possibles ? », « pourquoi cette fonction ne satisfait-elle pas cette signature ? ». Le REPL doit aussi accepter l'exploration libre lorsque l'utilisateur ne connaît pas encore le type cible.

## 3. Expériences indispensables

- **Type-first / expression-first :** déclarer un type cible puis construire une expression, ou saisir une expression puis explorer son type inféré.
- **Inspection :** type normalisé, signature, contraintes, effets, capabilities, quantités et provenance des bindings.
- **Holes et obligations :** création, raffinement transactionnel, dépendances, contexte typé, statut ouvert/résolu et historique.
- **Cases / induction :** explorer les constructeurs d'un type, générer des sous-buts et hypothèses d'induction lorsque le moteur le permet ; signaler les limites des tactiques disponibles.
- **Synthèse guidée :** proposer des candidats locaux compatibles avec le type, les effets et les ressources ; expliquer pourquoi un candidat est retenu ou rejeté.
- **Preuves :** afficher les obligations et certificats ; distinguer preuve kernel-checkée, résultat d'un solveur externe, heuristique et suggestion.
- **Équivalences :** explorer normalisation et e-graphs sans confondre équivalence candidate et égalité certifiée.
- **Évaluation :** exécuter uniquement après validation et autorisation des effets ; afficher valeur, type, sortie, erreur et ressources.
- **Sessions et projets :** modules, imports, dépendances, historique reproductible, snapshots et partage contrôlé d'extraits.

## 4. Contrat d'interaction et diagnostics

Chaque réponse structurée du REPL doit pouvoir être consommée par une interface Web et une CLI. Elle distingue au minimum : résultat syntaxique, état de typage, contraintes, obligations, diagnostics, propositions, preuve, évaluation et métriques.

Un diagnostic doit expliquer :
- où se trouve le problème ;
- quel type ou quelle contrainte était attendu ;
- ce qui a été inféré ou reçu ;
- pourquoi la construction est refusée ;
- quelle correction ou exploration concrète est possible.

Les statuts doivent être explicites : incomplet, en cours, accepté par le type checker, preuve vérifiée, évaluable, évalué, refusé, timeout ou résultat indisponible. Un timeout, un solveur inconclusif ou une suggestion ne devient jamais un succès implicite.

## 5. Sécurité, effets et ressources

- L'analyse et le type-checking d'un projet ne doivent pas exécuter son code.
- Évaluation dans un contexte isolé avec budgets CPU, mémoire, durée, sortie et profondeur.
- Capabilities minimales, explicites, révocables et attachées à la session ; aucune capability n'est accordée par une suggestion.
- Confirmation séparée pour effets externes, accès réseau/fichiers, processus et opérations mutantes.
- Entrées, modules, dépendances, résultats de solveurs et propositions d'agents considérés comme non fiables.
- État des holes et raffinements transactionnels : échec sans mutation partielle.
- Limites anti-DoS sur taille, profondeur, nombre de contraintes, branches de recherche, tactiques et sorties.
- Historique avec versions du compilateur, cible, options, dépendances, seed et provenance ; secrets exclus des transcripts.
- QuickCheck, Lawcheck, fuzzing et tests adversariaux couvrent parser, checker, protocole, sessions et moteur de suggestions.

## 6. GREEN & FAST

Le REPL expose séparément :
- **FAST :** latence d'analyse, typage, synthèse, preuve et évaluation ;
- **GREEN :** CPU, mémoire, allocations, copies, I/O et énergie lorsque mesurables.

Les mesures indiquent leur source, leur portée, leur précision et leur coût d'instrumentation. Les caches/incrémentalités doivent préserver la correction et être invalidés selon les dépendances typées. Ne pas afficher de chiffres estimés comme des mesures réelles.

## 7. Intégration HDE / Web IDE

Le REPL partage avec l'éditeur le workspace, les versions de documents, les diagnostics et le service de langage. Il peut ouvrir une session depuis une sélection de code et renvoyer une expression, un test ou un module vers le projet, avec aperçu du diff et consentement explicite avant modification.

Il s'intègre sans absorber les responsabilités du Debugger, Process Manager, Resources Manager, Profiler, Quality & Verification ou E-Graph Studio. Les sessions d'évaluation sont corrélées aux builds et processus via les contrats HDE versionnés.

## 8. Jalons proposés

| Jalon | Livrable | Gate |
|---|---|---|
| R0 | REPL de base via protocole stable | parsing, sessions, annulation, limites et diagnostics |
| R1 | Inspection de types et contexte | types/signatures exacts, contraintes et effets affichés |
| R2 | Construction guidée | type cible, holes sûrs, raffinements transactionnels |
| R3 | Cases et synthèse | candidats typés, couverture et refus explicables |
| R4 | Preuves et équivalences | distinction stricte entre suggestion et preuve vérifiée |
| R5 | Évaluation sûre | capabilities, sandbox, budgets et audit des effets |
| R6 | Intégration Web IDE/HDE | aller-retour éditeur/REPL, historique reproductible et métriques |

Chaque jalon doit avoir des tests négatifs et adversariaux, et préciser les capacités effectivement disponibles sur chaque backend. L'interface ne doit jamais simuler une capacité absente.

## 9.1 Baseline technique vérifié dans le dépôt (2026-12-28)

Le chemin actuel de `:type` ne constitue pas encore le checker complet visé par cette spécification :

- `src/core/commands/meta.zig::typeOf` reconnaît certains littéraux directement, puis construit une expression et appelle `types.Infer.typeOf`.
- `Infer.typeOf` couvre un sous-ensemble des primitives abaissées : littéraux, symboles présents dans son environnement local, lambdas, applications, bind et relations. Les extensions non abaissées sont refusées avec `ExtensionNotLowered`.
- La tranche d’unification de la PR #310, désormais fusionnée dans `main`, ajoute une unification récursive des symboles et applications, un occurs-check qui refuse prudemment les nœuds Core non pris en charge, la résolution des substitutions, les applications curryfiées multi-arguments de gauche à droite, les contraintes de fonctions d'ordre supérieur et la validation des deux opérandes des opérateurs arithmétiques (`Int`, arité 2). Cette tranche ne fournit pas encore les signatures complètes des primitives ni la couverture de toutes les formes Core ; `?` reste un résultat exploratoire, jamais une preuve de compatibilité.
- Le moteur `Infer` possède désormais des schémas HM distincts des bindings monomorphes : généralisation après résolution, instanciation fraîche par occurrence, paramètres lambda monomorphes, shadowing et restauration lexicale. La PR #969 étend cette tranche ; les bindings locaux `.bind` restent généralisés dans `Infer.typeOf`. Aucune API persistante d'enregistrement des déclarations de module n'est encore fournie.
- `TypeEnv.infer` n'est plus un stub sur la branche de la PR #969 : il délègue à `Infer.typeOf`, importe les bindings externes comme monomorphes et retourne le type formaté. Cette API ne transporte pas de schémas polymorphes externes et ne branche pas encore `Typer`, `heaven check` ou le LSP.
- Les identifiants non résolus sont rejetés par `UnboundVariable`; seuls les holes/evars explicites conservent un résultat exploratoire `?`. Les extensions Core non abaissées sont refusées.
- La PR #969 doit encore réussir la CI sur son HEAD exact avant que ces changements soient considérés comme livrés dans `main`.
- `DependentChecker` reste un stub pour les opérations Pi/Sigma/Vec sur cette branche. Les capacités du TypeChecker dépendant dans `elab.zig` sont un autre chemin et ne rendent pas automatiquement ce stub opérationnel.

Conséquence produit : l'interface doit qualifier les résultats actuels comme **inférence partielle / exploration**, et refuser de les utiliser seuls comme autorisation d'exécution ou certificat. Le statut « vérifié » doit provenir d'un checker dont les règles et obligations sont effectivement exécutées sur l'expression concernée.

### Sous-jalons techniques avant R1

| Sous-jalon | Travail | Tests de sortie |
|---|---|---|
| T0 | Inventorier et séparer les chemins `TypeEnv.infer`, `Infer.typeOf`, `TypeChecker.inferType` | tests d'API et documentation indiquant quel moteur est appelé |
| T1 | Unification avec occurs-check, substitutions et contraintes locales (PR #310 fusionnée dans `main`) | identité appliquée à un argument, arithmétique incompatible, occurs-check ; CI complète passée sur le SHA fusionné |
| T2 | Schémas HM : généralisation des variables libres après résolution, puis instanciation fraîche par occurrence ; paramètres lambda monomorphes | `let id = \\x.x` utilisé avec `Int` et `Bool`, composition, shadowing, capture évitée, auto-application refusée |
| T3 | Portée lexicale transactionnelle pour lambda/bind et restauration de l'environnement après chaque branche | shadowing, variables non liées, deux lambdas successives, branches isolées |
| T4 | Valider les opérandes et résultats des primitives selon leurs signatures | opérateurs numériques, booléens, chaînes, arité et erreurs négatives |
| T5 | Connecter l'élaboration dépendante sans contourner ses obligations | Pi/Sigma, application dépendante multi-argument, substitution et contre-exemples |
| T6 | Exposer les diagnostics structurés au REPL/IDE | type attendu/reçu, emplacement, cause, correction, statut exact |

Aucun jalon R1 ne doit être déclaré terminé sur la seule base de l'affichage d'une chaîne de type. Les tests de propriétés et fuzzing doivent vérifier la stabilité des substitutions, l'absence de capture, les limites de profondeur et les invariants de portée.

## 9. État et dépendances

Cette spécification s'appuie sur le chantier « Programmation pilotée par les types, les preuves et la sémantique » (`_proof_driven_development.md`), la feuille de route Web IDE (`_heaven_web_ide.md`) et l'architecture HDE (`_heaven_development_environment.md`). Elle ne remplace aucun de ces documents.

Le prototype actuel des holes, le TypeRegistry, les tactiques Nat, le noyau CIC et le pont Core/Term ont des limites documentées. Le REPL doit exposer ces limites honnêtement et avancer en parallèle de leur renforcement. Type-driven development complet, synthèse générale et certification de toutes les transformations restent des objectifs, pas des garanties acquises.
