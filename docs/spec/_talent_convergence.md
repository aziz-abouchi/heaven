# Architecture de convergence des talents

**Date** : 2026-12-25  
**Statut** : décision d'architecture et plan d'intégration incrémental. Ce document ne transforme pas les capacités décrites en fonctionnalités implémentées.  
**Périmètre** : langage humain, CAS, e-graphs, connaissances/ontologies, logique/preuves, types, compilation et runtime.

## 1. Décision

Heaven ne doit pas ajouter un second CAS, un quatrième magasin ontologique, un second agent linguistique, ni un « méta-moteur » qui dupliquerait les moteurs spécialisés.

La convergence se fait par des **contrats d'interopérabilité explicites**, des identifiants/provenances stables et des adaptateurs minces. Chaque moteur conserve sa sémantique et son modèle de données lorsqu'ils sont nécessaires. Le noyau commun décrit les objets échangés, pas une théorie universelle qui effacerait les différences.

La règle d'intégration est stricte :

1. inventorier le producteur et le consommateur réels ;
2. définir l'information préservée et les pertes de représentation ;
3. établir un contrat versionné et testable ;
4. connecter un cas d'usage réel ;
5. ajouter tests différentiels, tests négatifs et mesure de coût ;
6. seulement ensuite étendre le domaine couvert.

Aucune capacité n'est déclarée « intégrée » parce qu'un fichier, une structure ou une page de documentation existe.

## 2. État de départ constaté dans le dépôt

| Domaine | Composants existants | État observé | Décision |
|---|---|---|---|
| Calcul symbolique | `src/core/math.zig`, `src/core/commands/cas.zig`, `src/core/simplify_engine.zig`, `src/core/matrix_bridge.zig` | Dérivation, intégration, résolution, développement et simplification sur des sous-ensembles ; limites explicites et opérations non supportées | Étendre le CAS existant ; pas de nouveau moteur CAS |
| Réécriture/équivalence | `src/inference/eqsat/egraph.zig`, `src/core/egraph_rewriter.zig`, `src/logic/egraph_rewrite.zig` | E-graph et réécriture présents ; la couverture des règles, preuves et consommateurs doit être vérifiée par cas | Un contrat de réécriture commun, sans fusionner e-graph et preuve |
| Connaissances | `src/knowledge/store.zig`, `triple_store.zig`, `assertion.zig`, `rdfs.zig`, `turtle_parser.zig` | Plusieurs représentations coexistent : KnowledgeStore, TripleStore/RDF et ontologie écrite en Heaven | Cartographier les responsabilités ; ne pas créer un autre magasin |
| Ontologie Heaven | `stdlib/ontology.hvn`, `lib/web/ontology.hvn` | API Heaven de faits/relations distincte des structures Zig | Définir un adaptateur et des tests de round-trip avant de choisir une représentation canonique |
| Agent/langage humain | `src/runtime/agent/agent.zig`, `src/runtime/agent/llm.zig` | Heuristiques par mots-clés, réponses codées et pont Ollama navigateur ; pas de compréhension générale ni de LLM interne | Faire évoluer cet agent ; séparer interprétation, proposition et exécution |
| Preuves | `docs/spec/_proof_carrying_compilation.md`, noyau de preuve existant | Architecture de preuve-compilation documentée ; garanties encore bornées | Réutiliser le vérificateur et ses noyaux, sans confondre preuve, test et confiance |
| Représentations | `docs/spec/_representation_model.md`, Core/HIR/MIR | Perte de type logique et différences de représentation déjà auditées | Faire du modèle de représentation une frontière commune, sans imposer un MIR à la connaissance |
| Effets/concurrence | `docs/spec/_effects.md`, `_continuations.md`, `_runtime_execution_audit.md` | Plusieurs prototypes et plans ; intégration de bout en bout non établie | Les traiter comme capacités runtime, pas comme sous-systèmes du CAS/ontologie |

Cette table est un inventaire de départ, pas une certification de maturité. Les consommateurs, tests et limites doivent être attachés à chaque capacité dans les lots suivants.

## 3. Modèle commun d'échange : Artifact

Les moteurs échangent des artefacts typés et versionnés. Un artefact transporte au minimum :

- `kind` : expression, proposition, preuve, assertion, observation, modèle, transformation, résultat de calcul ou intention ;
- `schema_version` : version du contrat de représentation ;
- `payload` : contenu typé propre au domaine ;
- `origin` : source, auteur ou moteur producteur ;
- `provenance` : artefacts parents et transformations appliquées ;
- `status` : `observed`, `imported`, `proposed`, `asserted`, `derived`, `inferred`, `tested`, `certified` ou `rejected` ;
- `epistemic` : niveau de justification, hypothèses, incertitude et méthode ;
- `semantics` : profil sémantique, domaine, unités/conventions et hypothèses ;
- `losses` : informations perdues, approximées ou non représentées lors d'une conversion ;
- `content_id` : identité déterministe du contenu canonique, indépendante des adresses mémoire.

Les statuts ne sont pas une échelle automatique de vérité. Par exemple, `tested` ne signifie pas `certified`, `inferred` ne signifie pas `proved`, et une signature de provenance ne prouve pas la correction du contenu.

### 3.1 Provenance et identité

Le contenu canonique est hashé à partir du type, du schéma, du profil sémantique et du payload canonique. Les métadonnées volatiles (timestamp, chemin local, ordre d'allocation) ne doivent pas changer l'identité du contenu.

Une transformation produit un nouvel artefact et référence ses parents. Elle ne modifie pas silencieusement l'artefact source. Les conversions partielles doivent remplir `losses` et ne peuvent pas prétendre être des round-trips exacts.

### 3.2 Interopérabilité sans effacement sémantique

Un adaptateur déclare :
- types d'entrée et de sortie ;
- préconditions et postconditions ;
- hypothèses de domaine ;
- conservation exacte, conservation conditionnelle ou approximation ;
- coût estimé/mesuré ;
- erreurs et refus explicites.

Les objets RDF, expressions CAS, termes Core, preuves et messages d'acteurs ne sont pas interchangeables. Ils peuvent partager identifiants, provenance et enveloppe sans partager leur sémantique interne.

## 4. Architecture cible

```text
Langage humain / notations / fichiers / API
                 |
       Parseurs et interpréteurs de domaine
                 |
       Intentions et artefacts typés
                 |
       Provenance + profils sémantiques
                 |
      Routeur de capacités (pas un moteur)
       /       |       |       |       \
     CAS    Logique   Ontologie  Types   Runtime
      |        |         |        |       |
   E-graphs  Preuves    RDF/Kb   QTT/MPST  Acteurs
       \       |         |        |       /
        Validation, comparaison et dérivation
                 |
      Résultats traçables vers Hab / CLI / API
```

Le routeur choisit un moteur en fonction du type d'artefact, de ses capacités déclarées, des hypothèses et du budget. Il ne réimplémente ni calcul symbolique, ni raisonnement logique, ni stockage.

Le flux d'une demande linguistique est :
1. détection de langue et segmentation ;
2. extraction d'intentions candidates, de termes, d'unités, de contraintes et de références ;
3. production d'une ou plusieurs interprétations typées avec incertitude ;
4. demande de clarification si des interprétations incompatibles changent le résultat ;
5. dispatch vers le moteur spécialisé ;
6. validation indépendante adaptée au résultat ;
7. réponse avec provenance, hypothèses, limites et distinction entre preuve et heuristique.

Le LLM est un fournisseur de propositions, pas une autorité sémantique. Il ne compile pas, ne prouve pas et ne modifie pas le KnowledgeStore sans validation explicite par les politiques du système.

## 5. Contrats par moteur

### 5.1 CAS et e-graphs

- Le CAS reste propriétaire de l'évaluation symbolique, de la dérivation, de l'intégration, de la résolution et des transformations algébriques qu'il supporte.
- Chaque opération annonce son domaine (par exemple entiers, rationnels, réels formels), ses hypothèses et ses cas non supportés.
- Les règles d'e-graph sont identifiées et versionnées. Une règle conditionnelle ne s'applique que si ses conditions sont démontrées ou explicitement assumées.
- L'extraction conserve le lien vers la classe d'équivalence et les règles qui justifient le chemin.
- Une équivalence dans un e-graph n'est pas automatiquement une preuve dans le noyau logique. Une preuve peut être reconstruite ou vérifiée séparément.

Premier cas d'intégration : une demande humaine « simplifie cette expression » est interprétée en intention `Simplify`, résolue par le CAS existant, puis renvoie l'expression, les règles appliquées, les hypothèses et le statut de validation.

### 5.2 KnowledgeStore, TripleStore et ontologie Heaven

Aucune migration globale immédiate. Avant de choisir une source de vérité, chaque stockage doit être comparé sur :
- identité des ressources et des littéraux ;
- assertions, négations, contexte et provenance ;
- requêtes réellement utilisées ;
- règles RDFS et fermeture calculée ;
- sérialisation/import-export ;
- mutation, transactions et coût ;
- consommateurs Zig et Heaven.

Le contrat d'adaptation doit préserver le sujet, prédicat, objet, contexte, source et statut épistémique. Une assertion RDF importée ne devient pas un fait prouvé. Les règles RDFS produisent des inférences identifiables, pas des preuves logiques générales.

Premier cas d'intégration : charger un Turtle, produire des assertions traçables, interroger les mêmes faits par API Zig et Heaven, puis comparer les résultats sur un corpus déterministe.

### 5.3 Langage humain et agent

Le module Agent reste le point d'entrée de l'assistance. Il doit évoluer vers une sortie structurée plutôt qu'une simple chaîne de commande.

Une intention candidate comprend :
- domaine et action ;
- arguments/références ;
- contraintes et unités ;
- hypothèses ;
- alternatives ;
- confiance calibrée ou inconnue ;
- question de clarification éventuelle ;
- moteurs compatibles.

Les réponses LLM et heuristiques sont des propositions. Elles ne sont jamais exécutées directement. L'exécution passe par le parseur, le typechecker, les capacités et les permissions du moteur visé.

### 5.4 Types, logique, CAT, HoTT, QTT et MPST

Ces théories restent distinctes. Leur intégration est progressive et liée à des consommateurs :
- QTT contraint l'usage des ressources, captures, continuations et capacités ;
- MPST décrit les protocoles de communication et se relie aux acteurs/mailboxes ;
- HoTT traite identités, chemins, équivalences et constructions cubiques dans le noyau de types ;
- CAT décrit composition, foncteurs et transformations lorsque ces structures sont effectivement représentées ;
- logique et noyau de preuve vérifient les propositions et certificats ;
- CAS et e-graphs peuvent proposer des transformations, mais ne s'auto-certifient pas.

Chaque extension doit déclarer son fragment formel, ses règles de calcul, son vérificateur, ses hypothèses et son coût. Pas de « type théorie universelle » qui rendrait ces systèmes équivalents.

## 6. Niveaux de maturité obligatoires

Chaque talent reçoit un niveau, jamais déduit de sa seule présence dans le dépôt :

- **T0 — mentionné** : idée ou documentation.
- **T1 — représenté** : AST, types, structures ou format.
- **T2 — exécutable isolément** : moteur et tests propres.
- **T3 — intégré** : consommateur réel via contrat explicite.
- **T4 — vérifié** : validation indépendante, tests négatifs et invariants.
- **T5 — exploité** : utilisé par Heaven pour construire, vérifier ou optimiser Heaven lui-même.

Un talent peut être T2 dans un domaine et T0 dans un autre. Toute revendication de maturité doit citer les fichiers, tests, consommateurs et limites.

## 7. Lots d'implémentation

### K0 — Contrats et inventaire vérifiable
- Cartographier tous les producteurs, consommateurs, types d'artefacts et duplications.
- Ajouter un registre des talents avec niveau T0-T5, tests et propriétaires.
- Critère : aucun composant ne reste sans responsabilité ou consommateur identifié.

### K1 — Artefact et provenance minimaux
- Définir les types d'artefacts et identifiants canoniques dans une couche indépendante des moteurs.
- Ajouter tests de stabilité du hash, version inconnue, provenance parentale et conversion avec pertes.
- Ne pas introduire de stockage global tant qu'un consommateur ne l'exige pas.

### K2 — Façade de capacités
- Décrire les capacités du CAS, e-graph, KnowledgeStore, TripleStore, parseur Turtle, agent et noyau de preuve.
- Router les requêtes vers les composants existants.
- Refuser explicitement les opérations non supportées au lieu de renvoyer un résultat approximatif silencieux.

### K3 — Première boucle langage humain → CAS
- Faire produire à Agent une intention structurée.
- Parser/typechecker l'expression et sélectionner le CAS.
- Retourner provenance, hypothèses, règles, résultat et limites.
- LLM facultatif ; chemin déterministe obligatoire et testable sans serveur LLM.

### K4 — Convergence ontologique
- Adaptateurs KnowledgeStore ↔ TripleStore ↔ ontology.hvn.
- Corpus Turtle avec tests aller-retour, requêtes croisées et préservation de provenance.
- Pas de fusion de stockage sans mesures et preuve de non-régression.

### K5 — Validation et preuve
- Certificats pour les transformations CAS/e-graph dont les règles sont formalisées.
- Vérification indépendante des certificats ; tests de mutation.
- Garder le fuzzing et les tests différentiels : ils complètent, ne remplacent pas les preuves.

### K6 — Extensions disciplinaires
- Commencer par mathématiques et grandeurs physiques avec unités explicites.
- Étendre ensuite aux formalismes spécialisés (chimie, biologie, musique, etc.) par parseurs/adaptateurs et ontologies de domaine.
- Chaque domaine apporte jeux d'exemples, validation, provenance et limites de couverture.

### K7 — Auto-application
- Utiliser ces contrats pour expliquer, vérifier et optimiser les artefacts internes de Heaven.
- Aucun auto-changement de sémantique ou de code sans diff, tests, validation et approbation du mécanisme de gouvernance.

## 8. Critères d'acceptation transversaux

Un lot n'est terminé que si :
- les contrats sont versionnés et documentés ;
- les conversions préservent les champs garantis et signalent les pertes ;
- les erreurs et opérations non supportées sont explicites ;
- les tests positifs et négatifs existent ;
- les tests différentiels comparent les moteurs lorsqu'ils prétendent la même sémantique ;
- les résultats sont reproductibles sans LLM distant ;
- les coûts mémoire/CPU et les allocations sont mesurés pour les chemins chauds ;
- le livre, les spécifications, le README et les statuts ne promettent pas plus que le code.

## 9. Hors objectifs immédiats

- Réécrire le CAS.
- Remplacer RDF par un modèle maison.
- Construire un LLM from scratch avant d'avoir des contrats et des corpus.
- Unifier les théories formelles en une seule théorie.
- Faire confiance à une réponse LLM ou à une règle d'e-graph sans validation.
- Déclarer une fonctionnalité distribuée, préemptive ou auto-hébergée sur la seule base d'un prototype local.

## 10. Première tranche et état du code

K0 est matérialisé par ce document et `talent-registry.json`.

Une première tranche K1/K2 minimale existe désormais dans le code :

- `src/core/artifact.zig` définit l'enveloppe typée, les statuts épistémiques, l'origine, la provenance parentale, les hypothèses et les pertes.
- `Artifact.contentId()` calcule un identifiant déterministe de 128 bits sur kind + schema_version + semantic_profile + payload. Les métadonnées de provenance et de statut ne changent pas l'identité.
- Cet identifiant utilise deux empreintes Wyhash à graines distinctes. Il sert à l'identification/déduplication locale, **pas** à l'authentification ni à la résistance cryptographique aux collisions.
- La canonicalisation du payload reste sous la responsabilité du producteur. Tant qu'un encodeur de domaine n'est pas défini, deux expressions sémantiquement équivalentes mais textuellement différentes restent deux contenus différents.
- `src/core/capabilities.zig` expose des descripteurs statiques des capacités existantes. Il ne contient pas encore de dispatch ni d'adaptateur exécutable.
- Les tests de contrat sont inclus depuis `src/tests.zig`.

Le premier consommateur Agent → CAS est maintenant câblé dans `evalAsk` :

1. `Agent.interpret` tente un parseur déterministe limité aux demandes explicites de simplification en français/anglais ;
2. le parseur produit une intention typée et un artefact `proposed/heuristic` ;
3. le routeur consulte le descripteur `cas.simplify.v1` ;
4. la commande appelle `Commands.simplify`, donc le CAS existant, sans LLM ;
5. les demandes non reconnues conservent le chemin de suggestion existant.

Un test d'intégration `ask Peux-tu simplifier x + 0 ?` a été ajouté à `commands_full_test.zig`. La grammaire est volontairement étroite : elle ne prétend pas comprendre le langage naturel général. Le niveau de maturité ne sera relevé qu'après validation CI. Le pont Turtle/Knowledge reste la prochaine intégration, avec préservation des sources et statuts d'assertions.


### K3.3 — propriété mémoire et insertion transactionnelle KnowledgeStore

- `KnowledgeStore.add` et `addOwned` effectuent désormais une copie profonde des nœuds RDF et des champs de provenance. Le Store possède les chaînes copiées ; l'appelant conserve la propriété des buffers sources et peut les libérer après insertion.
- `addOwnedBatch` réserve la capacité avant toute insertion, puis copie les assertions. Si une copie échoue, les assertions déjà ajoutées par ce lot sont libérées et la longueur du Store est restaurée.
- Les statuts épistémiques et les champs de provenance sont copiés sans normalisation ni fusion. Deux assertions du même triple avec des sources différentes restent distinctes.
- Le parseur Turtle copie maintenant aussi l'IRI explicite du datatype lors du clonage d'un terme. Sans cette copie, les collections et expansions qui dupliquent des termes pouvaient perdre l'information du datatype personnalisé.
- Tests ajoutés pour la durée de vie indépendante des buffers, les champs de provenance et les indices d'insertion par lot.

Le pont expose `importTurtle` : il parse un document, convertit tous les triplets en assertions `imported` avec source RDF, identifiant de document et révision, puis appelle `addOwnedBatch`. Les blank nodes sont identifiés par le triplet (source, révision, label local). Les conversions s'effectuent avant insertion ; toute erreur laisse le Store inchangé. Les tests couvrent les datatypes explicites, la portée des blank nodes et l'absence de fusion entre documents/révisions.

L'inférence RDFS reste une étape distincte de l'import. Elle n'est pas déclenchée implicitement par `importTurtle`.

### K3 — Premier adaptateur RDF → Knowledge (partiel)

Le premier pont exécutable est ajouté dans `src/knowledge/rdf_bridge.zig` et câblé au graphe de modules et à la cible de tests `test_knowledge`.

- Convertit les IRIs Turtle en ressources URI du modèle `Knowledge`.
- Convertit les littéraux simples, entiers, décimaux et booléens en littéraux typés ; conserve le lexème, la langue et l'IRI exacte des datatypes explicites.
- Les littéraux avec langue utilisent `rdf:langString`, et non `xsd:string`.
- La conversion est sans allocation : les slices résultantes empruntent la mémoire du document Turtle source. La source doit rester vivante pendant toute utilisation du résultat.
- Les blank nodes sont pris en charge par `convertInDocument` et `importTurtle`, avec une identité composée de la source, de la révision optionnelle et du label local. La conversion sans contexte documentaire continue de les refuser explicitement.
- Le pont refuse un identifiant de source vide et rejette explicitement tout blank node utilisé comme prédicat RDF ; un prédicat RDF doit être une IRI.
- Le parseur conserve désormais l'IRI exacte des datatypes explicites, qu'ils soient préfixés ou entre chevrons ; le pont la transmet sans normaliser le lexème.
- Refuse un littéral en position sujet/prédicat.

Les tests positifs et négatifs sont inclus dans le module et importés par `test_knowledge`. Le `TripleStore.addTurtle` réserve désormais toute la capacité nécessaire avant de transférer les triplets : en cas d'échec de réservation, le store reste inchangé et les triplets temporaires sont libérés ; après réservation, le transfert ne peut plus échouer. Un test couvre l'import de lots successifs et la propriété des données. Les tests de ce module sont maintenant inclus dans `test_knowledge`.

L'import transactionnel dans `KnowledgeStore` est désormais réalisé par `importTurtle`, avec copie profonde des nœuds et de la provenance RDF. L'identité des blank nodes est scoped par document/révision ; elle n'est jamais convertie en URI.


### K3.5 — identité RDF scoped et provenance des inférences RDFS

- `Resource.blank` utilise désormais `BlankNodeId` : `source_id`, `revision` optionnelle et `label` local. L'égalité compare les trois champs textuellement, sans dépendre d'un hash susceptible de collision.
- `KnowledgeStore` copie et libère explicitement ces champs. Les identifiants restent indépendants des buffers du parseur.
- `convertInDocument` et `importTurtle` attribuent cette portée aux blank nodes ; `convert` sans contexte continue de les refuser.
- `Assertion.Provenance` transporte désormais `rule_id` et `premise_ids`. Pour RDFS, ces indices désignent les assertions du snapshot source utilisé par le raisonneur.
- `Reasoner.close` calcule une fermeture transitive non réflexive et attache à chaque résultat le chemin justificatif choisi par un parcours BFS déterministe, en ordre d'insertion des assertions.
- Le fragment `rdfs:subClassOf` ignore les triplets mal formés dont le sujet ou l'objet est un littéral ; les classes sont représentées par des ressources RDF.
- `KnowledgeStore.addOwned` copie profondément le nom de règle et les indices de prémisses. Les résultats temporaires du raisonneur doivent être libérés par `Reasoner.deinitResults`.

**Limites de garantie :** les indices de prémisses ne sont valides que relativement au snapshot source conservé ; ils ne constituent pas une preuve formelle et ne sont pas des identifiants persistants globaux. Le parcours conserve un chemin déterministe par inférence produite, pas toutes les dérivations alternatives. L'import Turtle ne lance toujours pas automatiquement le raisonneur. Le fragment RDFS reste limité à la transitivité de `rdfs:subClassOf`.


### K3.6 — portée des blank nodes dans le TripleStore historique

Le TripleStore conserve encore des termes du parseur Turtle, distincts des nœuds possédés par KnowledgeStore. Son API addTurtle accepte plusieurs documents, mais le parseur redémarre la génération de labels locaux à chaque document. Sans portée supplémentaire, deux documents pouvaient donc introduire des blank nodes de même label et être confondus dans le même store.

TripleStore.addTurtle préfixe maintenant chaque label blank node par un identifiant de document monotone propre à l'instance du store. Les labels restent identiques à l'intérieur d'un import, mais deux imports indépendants sont standardisés apart. Le préfixe est appliqué avant la réservation et le transfert ; si une allocation ou la réservation échoue, le store reste inchangé et les termes temporaires sont libérés.

Cette portée est locale à la durée de vie de l'instance TripleStore. Elle ne constitue pas un identifiant persistant de dataset et ne remplace pas l'identité explicite (source_id, revision, label) du KnowledgeStore. Le test importe deux fois le même document et vérifie à la fois la cohérence interne de chaque portée et leur distinction.


### K3.7 — références de prémisses adressées par snapshot

Les indices seuls de prémisses (premise_ids) restent présents pour compatibilité, mais ils ne suffisent pas à identifier durablement leur contexte. Le KnowledgeStore expose désormais un snapshotId() déterministe calculé sur l'ordre complet des assertions et leurs données sémantiques et de provenance. Le digest 128 bits utilise deux Wyhash indépendants : il sert à identifier un snapshot et à détecter qu'un store a changé, mais ne constitue ni une preuve cryptographique ni un mécanisme d'authenticité.

PremiseRef associe ce snapshot ID à l'index d'une assertion. Les inférences RDFS émettent maintenant les deux formes : indices historiques et références adressées. Store.resolvePremise ne résout une référence que si le store courant possède exactement le snapshot indiqué et si l'index existe. Après mutation, l'ancien store ne satisfait plus la référence ; le consommateur doit conserver ou recharger le snapshot correspondant. Les références ne remplacent pas la conservation des snapshots et ne sont pas des preuves formelles.

La copie profonde du KnowledgeStore inclut les références de prémisses. Les tests couvrent la stabilité du digest entre stores identiques, sa variation lorsqu'une provenance change, l'invalidation après mutation, la résolution exacte et la propriété mémoire des références.


### K3.8 — conclusions regroupées et justifications alternatives

Le premier contrat RDFS exposait une assertion inférée par chemin retenu, ce qui pouvait produire plusieurs assertions identiques lorsqu'un même sujet atteignait une classe cible par plusieurs premières arêtes. Le nouveau point d'entrée `Reasoner.closeDetailed` sépare explicitement :

- la **conclusion**, conservée une seule fois par triple ;
- les **justifications**, conservées comme objets distincts, chacune avec l'identifiant de règle, les indices historiques et les références adressées au snapshot source.

Le point d'entrée historique `close` reste disponible pour compatibilité. `closeDetailed` regroupe les résultats qu'il découvre et transfère leur provenance dans une liste de justifications. La libération passe par `Reasoner.deinitDetailed`.

Le test utilise deux chemins indépendants A→B→D et A→C→D. Il vérifie une seule conclusion A→D et deux justifications ordonnées, chacune résoluble contre le snapshot exact.

**Limites actuelles :** cette tranche ne constitue pas un énumérateur exhaustif de tous les chemins simples. Le parcours BFS existant choisit encore un chemin par première arête de départ et évite les cycles en visitant chaque nœud une seule fois dans ce parcours. Des chemins alternatifs partageant la même première arête peuvent donc ne pas être tous conservés. Le résultat n'est toujours pas une preuve formelle. Une future extension devra définir une politique bornée (nombre maximal de chemins, profondeur, coût) pour éviter l'explosion combinatoire, et préciser si elle conserve tous les chemins minimaux ou un sous-ensemble déterministe.


### K3.9 — identité distincte des dérivations

Une conclusion et chacune de ses justifications ont désormais des identités distinctes. `assertion.DerivationId.fromPremises` calcule un fingerprint déterministe à partir de la version du schéma de digest, de l'identifiant de règle versionné et de la séquence ordonnée des `PremiseRef` (snapshot complet et index de chaque prémisse). `Reasoner.closeDetailed` attache cet identifiant à chaque `Justification`.

Ce contrat distingue notamment deux chemins qui produisent le même triple, une application de règle différente, un ordre de prémisses différent ou un autre snapshot source. Le même ensemble ordonné de prémisses et la même règle dans le même snapshot reproduisent le même identifiant.

**Limites de garantie :** le digest repose sur Wyhash et n'est pas cryptographique. Il ne prouve ni l'existence ni la validité de la dérivation et ne protège pas contre un adversaire capable de provoquer une collision. Il ne constitue pas un identifiant persistant d'assertion : les références restent indexées dans un snapshot conservé. Une future identité d'enregistrement devra distinguer l'occurrence, la source externe et le contenu sans confondre doublons stricts et égalité de triples.
