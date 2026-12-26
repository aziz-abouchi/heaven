# Intégrité philosophique et scientifique de Heaven

**Date :** 2026-12-26  
**Statut :** contrat architectural proposé, à intégrer progressivement.  
**Portée :** Knowledge, RDF/RDFS, ontologie, preuves, CAS/e-graphs, World Model, agent et Hab.

Ce document formalise une exigence de conception : Heaven et son écosystème doivent pouvoir examiner les connaissances qu'ils manipulent, expliciter leurs justifications, confronter les propositions et réviser les modèles sans confondre apprentissage et vérité.

Ce contrat ne déclare pas ces capacités implémentées. Il définit les invariants à respecter lors de leur intégration.

## 1. Principes non négociables

1. Une proposition n'est pas vraie parce qu'elle est stockée, répétée, produite par un modèle ou acceptée par un moteur de recherche.
2. Une preuve formelle établit une proposition relativement à une théorie, ses axiomes, ses règles et son vérificateur. Elle ne démontre pas à elle seule que cette théorie décrit correctement le monde.
3. Une observation empirique soutient un modèle dans les conditions d'un protocole donné. Elle ne devient pas un théorème par accumulation de confiance.
4. Une inférence doit exposer sa règle, ses prémisses et leurs versions.
5. Une contradiction est une information à conserver et à examiner, pas une raison de détruire une assertion ni de rendre toute la base incohérente.
6. L'apprentissage et la révision de connaissances ne modifient jamais implicitement la sémantique du langage, la base de confiance du compilateur ou les règles du noyau de preuve.
7. Toute transformation doit préserver ou déclarer explicitement la perte de provenance, de contexte, d'incertitude et de statut épistémique.

## 2. Réutiliser les infrastructures existantes

Il ne faut créer ni second KnowledgeStore, ni seconde ontologie, ni nouveau CAS, ni moteur de preuve parallèle.

Les composants de référence déjà présents sont :

- `src/knowledge/resource.zig`, `triple.zig` et `store.zig` pour les identités RDF, triples et stockage ;
- `src/knowledge/assertion.zig` pour les assertions, leur provenance, leurs sources, leurs statuts de traitement, les références de prémisses et l'identité des dérivations ;
- `src/knowledge/rdfs.zig` et `turtle_parser.zig` pour les traitements RDF/RDFS ;
- `stdlib/ontology.hvn` et `lib/web/ontology.hvn` pour les interfaces Heaven à auditer et relier explicitement ;
- `src/kernel/peano.zig`, `src/core/proof_core.zig` et `src/core/kernel_bridge.zig` pour les capacités de preuve existantes ;
- `src/core/commands/cas.zig`, `src/inference/eqsat/egraph.zig` et les réécrivains existants pour le calcul symbolique et l'équivalence ;
- `src/runtime/agent/` pour l'agent, qui doit rester un producteur de propositions non fiables tant que celles-ci ne sont pas vérifiées.

La couche Knowledge reste distincte de l'IR compilable `Expr`. Une proposition de connaissance ne devient pas implicitement un programme.

### 2.1 État existant et écart

`assertion.zig` possède déjà :

- `Status` : asserted, imported, derived, inferred, certified ;
- `Confidence` : low, medium, high ;
- `SourceKind` : user, wikidata, RDF/RDFS/OWL, LLM, SMT, Lean, Rocq, internal ;
- `Provenance` : source, identifiant, timestamp, révision, règle et prémisses ;
- `PremiseRef` et `DerivationId`, qui lient une dérivation à un snapshot et à ses prémisses ordonnées.

Ces éléments constituent un socle utile, mais ils ne suffisent pas à représenter explicitement le statut épistémique d'une proposition, le protocole d'une observation, les arguments contradictoires ou l'historique de révision.

Ne pas réinterpréter `Status` comme un statut de vérité : il décrit le traitement ou l'origine de l'assertion. Ne pas traiter `Confidence` comme une probabilité universelle : ses trois niveaux sont une métadonnée grossière, non une mesure calibrée.

## 3. Modèle conceptuel commun

Le modèle est une extension logique des assertions et de leurs références, pas une nouvelle base de données. Les identifiants doivent être stables et les versions explicites.

### 3.1 Claim

Un `Claim` est le contenu propositionnel évalué.

Champs conceptuels minimaux :

- identifiant stable et version ;
- contenu (URI de proposition, triple RDF ou représentation typée référencée) ;
- domaine et contexte de validité ;
- définitions, termes et présupposés nécessaires ;
- statut épistémique ;
- liens vers preuves, observations, arguments et contre-arguments ;
- liens de révision : remplace, raffine, restreint, réfute ou rétracte.

Un Claim ne doit pas être identifié à l'acte de l'affirmer. Plusieurs assertions peuvent porter sur le même Claim avec des sources et des contextes différents.

### 3.2 Assertion

Une `Assertion` est l'acte attribué par lequel une source soutient, rapporte, suppose ou conteste un Claim.

Réutiliser `Assertion` et `Provenance` existants. Ajouter des références typées vers le Claim et vers les objets justificatifs au lieu de dupliquer le contenu RDF ou la provenance.

### 3.3 Evidence

Une `Evidence` est un artefact justificatif référencé et versionné.

Elle précise au minimum :

- nature : preuve formelle, observation, mesure, document source, calcul ou simulation ;
- origine et provenance ;
- méthode de production et version des outils ;
- contexte et hypothèses ;
- intégrité de l'artefact (empreinte cryptographique si disponible) ;
- portée exacte : ce qu'elle soutient et ce qu'elle ne soutient pas.

Une empreinte garantit au mieux l'identité de l'artefact, pas sa véracité.

### 3.4 Argument et contre-argument

Un `Argument` relie une conclusion à des prémisses, une règle d'inférence et un contexte. Un contre-argument est un argument à part entière, relié à la proposition contestée.

Les relations utiles incluent : supports, attacks, rebuts, undercuts, depends_on et defeats. Le système doit pouvoir conserver des arguments incompatibles sans en sélectionner silencieusement un.

### 3.5 Révision

Une révision crée une nouvelle version ; elle n'écrase pas l'ancienne.

Conserver l'auteur ou le processus, le motif, la date, les éléments nouveaux, les assertions affectées et les relations entre versions. Les états retiré, réfuté ou remplacé restent consultables dans l'historique.

## 4. Statuts épistémiques

Séparer le statut épistémique du statut de traitement de l'assertion.

| Statut | Signification | Ce qu'il ne signifie pas |
|---|---|---|
| `formal_proven` | Démontré dans une théorie identifiée par un vérificateur identifié | Que les axiomes décrivent le monde |
| `empirically_supported` | Soutenu par des observations et un protocole décrits | Une vérité universelle ou définitive |
| `hypothesis` | Proposition candidate, avec domaine et conséquences testables si possible | Une connaissance établie |
| `interpretation` | Lecture ou modèle interprétatif d'éléments disponibles | Un fait directement observé |
| `opinion` | Position ou préférence attribuée à une source | Une preuve |
| `disputed` | Proposition faisant l'objet d'arguments incompatibles ou de données contradictoires | Une proposition automatiquement fausse |
| `unknown` | État épistémique non déterminé | Faux |

Ces statuts ne forment pas une échelle linéaire de confiance. Une hypothèse peut être très bien motivée ; une interprétation peut être robuste dans un contexte ; une preuve formelle peut être irréprochable dans une théorie dont les axiomes sont contestables.

L'état épistémique doit être dérivé ou révisé à partir d'éléments traçables. Un LLM ne peut pas le promouvoir seul.

## 5. Deux voies de justification non interchangeables

### 5.1 Preuve formelle

Une preuve formelle référence :

- l'énoncé exact et son empreinte/version ;
- la théorie, les définitions et les axiomes ;
- la version du langage de termes et du vérificateur ;
- les extensions admises et la base de confiance ;
- le terme de preuve ou certificat vérifiable ;
- le résultat exact de la vérification.

Le statut `formal_proven` signifie « accepté par ce vérificateur sous ces hypothèses ». Il ne doit pas être accordé à un résultat de simplification, à une tactique qui retourne un succès opérationnel, à un test ou à une sortie d'oracle.

Les labels existants tels que `kernel_certified` doivent conserver leur portée bornée et leur lien vers le noyau réellement appelé.

### 5.2 Évidence empirique

Une observation ou mesure référence :

- le phénomène et la variable observée ;
- le protocole, les conditions, le lieu ou la population pertinents ;
- l'instrument, sa calibration et ses limites ;
- les données brutes ou leur emplacement/intégrité ;
- les transformations et exclusions appliquées ;
- l'incertitude, les répétitions et les réplications indépendantes ;
- les versions du logiciel et les paramètres.

Une simulation ou un résultat de CAS n'est pas une observation directe du monde. Il faut nommer le modèle et les hypothèses qui produisent le résultat.

## 6. Incertitude et confiance

Aucun scalaire de confiance ne doit être interprété universellement comme une probabilité.

Les informations d'incertitude sont spécifiques au domaine et à la méthode : intervalle, distribution, marge d'erreur, vraisemblance, qualité de source, calibration, taille d'échantillon ou jugement qualitatif. Leur sémantique, unité, méthode d'estimation et domaine de validité doivent être explicités.

Si ces informations manquent, elles sont inconnues, pas égales à zéro. Une valeur absente ne doit pas être remplacée par une confiance moyenne ou élevée par défaut.

## 7. Contradictions et pluralité des théories

La base de connaissances doit pouvoir conserver simultanément :

- des assertions opposées ;
- des sources en désaccord ;
- des observations incompatibles ;
- des théories ayant des axiomes différents ;
- des interprétations concurrentes.

Chaque proposition est contextualisée par domaine, temps, population, modèle ou théorie. Le raisonnement doit éviter le principe d'explosion : une contradiction locale ne doit pas permettre de déduire arbitrairement n'importe quelle proposition.

Le raisonneur doit exposer les conflits et les règles de résolution utilisées. Une résolution peut être spécifique au contexte ; elle ne doit pas supprimer les assertions sources.

## 8. Rôle des moteurs de Heaven

### Knowledge et ontologie

Stockent propositions, assertions, relations, provenance et versions. Les raisonnements RDF/RDFS restent dans leur périmètre défini. Pas de second magasin.

### CAS et e-graphs

Explorent des transformations et équivalences sous des hypothèses et règles identifiées. Une égalité découverte par réécriture n'est pas automatiquement une preuve du noyau. Les explications et conditions de réécriture doivent rester accessibles.

### Noyau de preuve

Vérifie des certificats dans son fragment formel. Il ne valide pas les sources empiriques et ne choisit pas les axiomes pertinents pour le monde réel.

### World Model et agent

Proposent des interprétations, hypothèses, sources, expériences et contre-exemples. Toute sortie non vérifiée reste une proposition avec provenance et statut non établi. Le modèle ne peut ni modifier le langage, ni ajouter un axiome de confiance, ni promouvoir une preuve par simple génération.

### Hab

Fournit le journal d'audit et les instruments d'expérimentation : protocole, configuration, mesures, résultats, provenance, incertitude et répétabilité. Les mesures doivent distinguer faits observés, agrégations et inférences.

### Heaven et River

Heaven définit les types, les règles et les contrats formels. River exécute les calculs et les expériences selon ces contrats. L'exécution d'un calcul ne confère pas à son résultat un statut épistémique supérieur.

## 9. Lien avec le pattern matching équationnel

Le pattern matching équationnel est une discipline de clarté : les cas d'un raisonnement doivent être visibles et les cas omis détectables.

Pour les fonctions pures, les clauses ordonnées et les motifs typés doivent permettre l'analyse de couverture, la détection des clauses inaccessibles et l'explicitation des gardes. Cette propriété améliore la vérifiabilité du code, mais ne prouve pas la vérité des propositions manipulées.

Les motifs dépendants pourront établir des contraintes ou des impossibilités par preuve. Le compilateur devra distinguer un cas impossible démontré d'un cas simplement absent des données.

Le dispatch des clauses conserve la sémantique de première clause applicable décrite dans `docs/spec/pattern-dispatch.md`. Les opérations avec effets, notamment `receive`, gardent leurs contrats spécifiques.

### 9.1 État du langage constaté le 2026-12-26

L'audit de `vendor/tree-sitter-heaven/grammar.js` confirme que la grammaire possède déjà :

- `eq_decl` : clauses équationnelles avec motifs, gardes optionnelles et plusieurs opérateurs d'équation ;
- `match_expr` : expression de matching avec motifs et gardes ;
- `if_expr` : expression conditionnelle encore présente comme forme de premier ordre dans la grammaire.

Le document `docs/spec/mir-nested-patterns.md` décrit un abaissement MIR déjà implémenté pour un sous-ensemble de motifs imbriqués, avec une profondeur bornée et un repli hors de ce sous-ensemble. `docs/spec/pattern-dispatch.md` décrit encore la mutualisation en arbre de décision comme une cible, la cascade ordonnée restant la référence sémantique.

La direction à instruire est donc une **convergence**, pas l'invention d'un second système :

1. faire des clauses équationnelles la forme canonique privilégiée des définitions ;
2. traiter `match` comme une expression de décomposition locale, avec la même sémantique de motifs ;
3. à terme, réduire `if c then a else b` au matching booléen, si les effets, l'ordre d'évaluation et les diagnostics restent strictement préservés ;
4. ne retirer aucune forme existante avant d'avoir aligné parser Zig, Tree-sitter, interpréteur, MIR, QBE, WASM, LSP et corpus différentiel.

L'existence de `eq_decl` ou de motifs imbriqués ne démontre ni l'exhaustivité générale, ni la prise en charge complète des motifs dépendants, ni l'absence de coût runtime. Ces propriétés nécessitent des contrats et des tests propres.


## 10. Frontière de confiance et interdictions

- Le contenu de Knowledge, les documents importés et les sorties LLM sont des données non fiables.
- Une assertion `certified` n'est pas une preuve sans certificat accepté et périmètre vérifiable.
- Une preuve acceptée reste conditionnelle aux axiomes, au vérificateur et à sa base de confiance.
- Une observation n'est pas un théorème ; une simulation n'est pas une mesure.
- Un résultat CAS/e-graph n'est pas certifié par défaut.
- Une contradiction ne doit pas être effacée par déduplication ou fusion automatique.
- Une révision ne doit pas réécrire l'historique.
- Aucun apprentissage ne doit modifier silencieusement grammaire, typage, sémantique, compilateur ou noyau.

## 11. Plan d'intégration incrémental

| Étape | Travail | Critère de sortie |
|---|---|---|
| E0 | Cartographier Claims, assertions, sources, preuves et stores existants | Aucun doublon ; propriétaire de chaque donnée identifié |
| E1 | Définir les identifiants/versionnements et le lien Assertion → Claim | Références stables, snapshots et compatibilité documentés |
| E2 | Ajouter les références Evidence/Argument/Revision | Sérialisation déterministe et round-trip |
| E3 | Séparer statut épistémique et statut de traitement | Tests négatifs contre les promotions automatiques |
| E4 | Relier preuve formelle et observation empirique à leurs vérificateurs/protocoles | Aucun croisement implicite des statuts |
| E5 | Ajouter le traitement des contradictions contextualisées | Cas contradictoires conservés, pas d'explosion logique |
| E6 | Instrumenter Hab et le journal d'audit | Provenance, paramètres et incertitude consultables |
| E7 | Brancher World Model/agent comme producteurs non fiables | Toute proposition est traçable et soumise à validation explicite |

## 12. Tests et critères d'acceptation

- Deux sources peuvent soutenir le même Claim sans perdre leurs provenances.
- Deux sources peuvent soutenir des Claims incompatibles sans écrasement.
- Une dérivation référence exactement ses prémisses et la version de sa règle.
- Un certificat invalide, une théorie différente ou un hash d'énoncé différent ne peut pas réutiliser un résultat de preuve.
- Un test vert, une simulation, une sortie LLM ou une simplification CAS ne peut pas promouvoir un Claim vers `formal_proven`.
- Une observation sans protocole ou provenance ne peut pas être présentée comme reproductible.
- Une révision préserve l'historique et explique le changement.
- Les données contradictoires n'entraînent pas d'inférences arbitraires.
- Les opérations de lecture et de raisonnement n'altèrent pas la base de confiance du compilateur.
- Les sérialisations et adaptations conservent le contexte, ou signalent explicitement toute perte.
- Le coût mémoire et CPU des métadonnées est mesuré ; les chemins de compilation ordinaires ne paient aucun coût de connaissance qu'ils n'utilisent pas.

## 13. Statut de vérité de ce document

Ce document est une **spécification proposée**. Les structures et fonctions existantes citées ont été repérées dans le dépôt, mais les capacités nouvelles décrites ici ne sont ni implémentées ni validées par des tests du seul fait de cette rédaction.

Les statuts de suivi restent distincts : spécifié, prototypé, implémenté, testé, démontré et prouvé.
