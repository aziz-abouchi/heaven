# Knowledge et ontologie Heaven - perimetre, frontiere, decisions

> Statut : **decide**.
>
> Depuis le 2026-10-01, la connaissance RDF/RDFS est une couche
> distincte du Core `Expr`. Elle n'est pas un second IR.
>
> `src/core/algo_catalog.zig` et `src/core/ontology.zig` sont
> conserves comme composants historiques/specifiques tant qu'une
> migration explicite n'est pas decidee.

## 1. Frontiere architecturale

Heaven possede un IR compilable unique :

    Source / Domain
          |
          | lowering explicite
          v
         Expr
          |
          v
         MIR
          |
          v
       backend

La couche Knowledge ne remplace pas `Expr` :

    RDF / RDFS / connaissances
              |
              v
        KnowledgeStore
              |
              v
          Reasoner
              |
              | lowering explicite, si necessaire
              v
             Expr

Une structure est consideree comme un IR concurrent seulement si elle
possede sa propre semantique generale d'execution, son propre pipeline
de compilation/backend et pretend representer arbitrairement les
programmes Heaven.

Le KnowledgeStore ne satisfait pas ce critere.

## 2. Identite

Les identifiants sont volontairement distincts :

    KnowledgeId != Expr.Id

`KnowledgeId` identifie une ressource ou un noeud de la couche
Knowledge. `Expr.Id` identifie un noeud du Core Store.

Le fait que les deux soient actuellement representes par des `u32`
ne cree aucune compatibilite implicite.

## 3. Ressources RDF

`src/knowledge/resource.zig` definit :

- `Resource.uri` pour les URI ;
- `Resource.blank` pour les blank nodes ;
- `Literal` pour les valeurs lexicales, datatype et langue ;
- `Node` comme union ressource/litteral.

L'egalite est structurelle dans chaque categorie.

## 4. Triples

`src/knowledge/triple.zig` definit :

    Triple {
        subject,
        predicate,
        object,
    }

Les triples ne sont pas des noeuds `Expr`.

## 5. Assertions et provenance

`src/knowledge/assertion.zig` separe trois notions :

### Provenance

Elle indique d'ou vient une assertion :

- source ;
- source_id optionnel ;
- timestamp ;
- revision optionnelle.

### Status

Le statut est ferme :

    asserted
    imported
    derived
    inferred
    certified

`trusted` n'est pas un statut.

### Confidence

La confiance est optionnelle :

    low
    medium
    high

Ces trois dimensions ne doivent pas etre fusionnees.

Une sortie d'un oracle statistique ou externe peut etre conservee comme
candidate avec sa provenance et son niveau de confiance, sans devenir
automatiquement `derived` ou `certified`.

## 6. KnowledgeStore

`src/knowledge/store.zig` conserve les assertions dans un espace
independant du Core Store.

Le Store :

- accepte plusieurs assertions portant le meme triple ;
- conserve leurs provenances distinctes ;
- ne deduplique pas automatiquement ;
- ne fusionne pas les ressources ;
- permet `add`, `get`, `count` et `find`.

Le choix de conserver plusieurs assertions est intentionnel :
l'origine d'une connaissance fait partie de son contexte.

## 7. Reasoners

Un reasoner est un moteur specialise de domaine.

Il peut posseder :

- ses propres structures temporaires ;
- ses propres algorithmes ;
- ses propres resultats de fermeture ou de resolution.

Il ne devient pas pour autant un nouvel IR de Heaven.

Le reasoner de `src/knowledge/rdfs.zig` implémente deux règles bornées :
la fermeture transitive de `rdfs:subClassOf` et la propagation de
`rdf:type` le long de `rdfs:subClassOf` (règle RDFS9). Les résultats
restent séparés du Store source et référencent leurs prémisses exactes.

Exemple :

    A subClassOf B
    B subClassOf C

donne :

    A subClassOf C

La fermeture :

- ne modifie pas le Store source ;
- retourne les assertions inferees separement ;
- marque les nouvelles assertions `inferred` ;
- ne cree pas de reflexivite implicite ;
- ne remplace pas une assertion deja presente.

## 8. Perimetre RDFS du POC

Le POC couvre actuellement :

- la transitivité de `rdfs:subClassOf` (`Reasoner.closeBounded`) ;
- la règle RDFS9 : `x rdf:type A` et `A rdfs:subClassOf B` impliquent `x rdf:type B` (`Reasoner.inferTypesBounded`).

Les deux chemins possèdent des limites de source, de travail et de résultats. Le budget de travail des parcours RDFS inclut les inspections d'arêtes, les comparaisons de recherche des nœuds déjà visités et les scans d'arêtes/assertions utilisés pour détecter les doublons explicites. La construction initiale de l'ensemble des arêtes reste bornée par `max_source_assertions`. RDFS9 conserve l'ordre des prémisses, leur snapshot et l'identifiant versionné de règle. Ces références de provenance ne sont pas des certificats acceptés par le noyau de preuve.

Le parseur Turtle MVP et le pont `rdf_bridge.importTurtle` sont présents : ils couvrent un sous-ensemble documenté (préfixes `@prefix`, IRI, blank nodes à portée de document, littéraux simples/typés/linguistiques, listes RDF, raccourcis `a`, séparateurs `;` et `,`). Ce n'est pas une implémentation complète de la grammaire Turtle : `@base` et la résolution des IRI relatives sont explicitement refusées ; les échappements de littéraux sont explicitement refusés (`UnsupportedEscape`) tant que leur décodage Turtle n'est pas implémenté ; les IRI de datatype relatives, les tags de langue vides ou mal formés et les labels de blank nodes vides sont également rejetés. Les tags de langue suivent le profil lexical ASCII letters puis des sous-tags alphanumériques séparés par un tiret. L'ensemble des règles lexicales Turtle reste à qualifier.

Ne sont pas encore implementes dans le raisonneur :

- `rdfs:domain` ;
- `rdfs:range` ;
- `rdfs:subPropertyOf` ;
- OWL ;
- SPARQL ;
- l'exploitation de `sameAs` par le reasoner (la relation peut être stockée, mais aucune équivalence n'est inférée ni fusionnée).

Ces extensions devront avoir leur propre contrat avant implementation.


## 8.1 Sécurité du parseur Turtle MVP

Le parseur ne doit jamais ignorer une directive qu'il ne sait pas interpréter. En particulier, `@base` est rejetée avec `UnsupportedDirective` tant que la résolution des IRI relatives n'est pas implémentée. Sauter silencieusement la ligne pouvait supprimer une partie du graphe importé et produire une base de connaissances incomplète sans diagnostic.

Les noms de directives sont reconnus comme des tokens complets. Les labels de préfixes sont validés selon un sous-ensemble ASCII explicite de PN_PREFIX (préfixe vide autorisé pour le namespace par défaut, premier caractère alphabétique, suffixe sans point final). Les tags de langue sont contrôlés lexicalement (fr, fr-CA) ; les formes vides, numériques, les sous-tags vides et les séparateurs non conformes sont rejetés. Un label de blank node vide (_:) est invalide. Les entrées tronquées (`@prefix ex:`, sujet sans prédicat en fin de fichier) retournent une erreur structurée au lieu de lire hors limites.

Ce durcissement ne transforme pas le parseur en implémentation complète de Turtle : `@base` et les IRI relatives sont explicitement rejetées tant qu'aucune base de document n'est fournie et résolue. Les IRI absolues sont reconnues par leur schéma ; un token nu sans préfixe déclaré n'est jamais promu silencieusement en identifiant global. Les littéraux non cités et la conformité lexicale complète restent hors périmètre.

## 9. sameAs et fusion

`sameAs` est une relation de connaissance, pas une commande de fusion.

Une assertion :

    sameAs(A, B)

reste conservee avec sa provenance.

Un eventuel `mergeAs(A, B)` sera une decision explicite produisant une
entite alignee. Le reasoner peut exploiter `sameAs` pour repondre a une
requete sans detruire les assertions originales.

## 10. Ancien systeme ontology

`src/core/algo_catalog.zig` est un catalogue d'algorithmes. Il ne doit
pas etre confondu avec RDF/RDFS.

`src/core/ontology.zig` est un ancien squelette semantique conserve
pour l'instant pour compatibilite et experimentation.

Il ne faut pas introduire une conversion implicite :

    ontology -> Knowledge
    Knowledge -> Expr

Une conversion future devra etre explicitement definie.

## 11. Prochaines etapes

Ordre restant :

1. formaliser et stabiliser l'API `Closure`, notamment les budgets, les cycles et les justifications alternatives ;
2. compléter les requêtes indexées sur le KnowledgeStore sans introduire un second store ;
3. qualifier la conformité du parseur Turtle, l'implémentation des échappements, ses limites et ses diagnostics ;
4. ajouter `rdfs:domain`, `rdfs:range` et `rdfs:subPropertyOf` par règles versionnées et tests de non-régression ;
5. décider du périmètre OWL seulement après avoir spécifié sa sémantique et ses coûts ;
6. définir explicitement les lowerings `Knowledge -> Expr` lorsqu'un cas d'usage computationnel le justifiera.
