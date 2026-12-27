# Chapitre 11 — Knowledge : raisonner sur le monde

> *« Nous ne connaissons pas le monde, nous connaissons seulement
> des propositions sur le monde. »*
> — Karl Popper, *La Connaissance objective* (1972)

Jusqu'ici, Heaven manipule principalement des programmes, des
valeurs et des preuves. Mais un système distribué, un outil de
raisonnement, ou une base de données doit aussi pouvoir représenter
des **connaissances** provenant de sources différentes.

Heaven possède pour cela une couche **Knowledge**. Elle est
volontairement séparée de `Expr` (le noyau compilable).

## 1. Une connaissance n'est pas un programme

Le noyau de Heaven utilise `Expr` comme IR compilable unique :

    source
      |
      v
    Expr
      |
      v
    MIR
      |
      v
    backend

Knowledge suit une autre voie :

    RDF / connaissances
          |
          v
    KnowledgeStore
          |
          v
       reasoner

Une connaissance **ne devient pas** automatiquement du code. Si une
connaissance doit finalement participer à un calcul, un **lowering
explicite** pourra la transformer en `Expr`. Mais ce n'est pas
automatique.

Cette séparation évite de transformer chaque domaine de
raisonnement en nouvel IR. C'est une décision de design qui a un
nom : *garder le noyau petit, et les extensions explicites*.

Le philosophe autrichien Karl Popper (1902-1994) proposait de
distinguer **trois mondes** :

- **Monde 1** — les objets physiques (le caillou, l'arbre).
- **Monde 2** — les états mentaux (ma perception de l'arbre).
- **Monde 3** — les contenus objectifs de la pensée (la théorie
  scientifique sur l'arbre, la proposition « l'arbre est un
  chêne »).

Knowledge appartient au **monde 3** : des contenus objectifs, avec
leurs relations, indépendamment de qui les pense. `Expr` est du
monde 1 : du code qu'on peut exécuter, compiler, manipuler.

La séparation est philosophique : *ce qu'on sait* n'est pas *ce
qu'on exécute*. Confondre les deux, c'est croire que toute
connaissance est un programme. C'est faux.

## 2. Fait, règle, assertion

![Trois formes de connaissance](images/11-knowledge.svg)

Le module `Knowledge` distingue trois sortes de contenus.

**Les faits** — des énoncés simples, sans condition. Par exemple :
« Socrate est un homme ».

**Les règles** — des implications conditionnelles. Par exemple :
« Si X est un homme, alors X est mortel ».

**Les assertions** — des faits ou règles **attribués** à une source,
avec un degré de confiance. Par exemple : « Aristote affirme que
Socrate est un homme », avec une confiance élevée.

La distinction est essentielle. Un fait peut être vrai ou faux. Une
assertion est la **prétention** qu'un fait est vrai, attribuée à
quelqu'un. C'est la même distinction qu'en épistémologie : une
croyance vraie n'est pas encore un savoir — il faut pouvoir la
**justifier** (Platon, *Ménon*, chapitre 8).

Une ressource est identifiée par une **URI** (Uniform Resource
Identifier) :

    http://example.org/Socrate
    http://example.org/homme
    http://example.org/mortel

Les URI viennent du Web sémantique (Berners-Lee, 2001). L'idée : au
lieu de donner des noms locaux, on donne des **noms globaux** qui
peuvent être partagés entre systèmes. C'est une extension de la
logique de Peano : *au lieu de nommer les objets par convention,
on les nomme par identité mondiale*.

## 3. Le premier raisonneur

![Transitivité : A sous-classe de B, B sous-classe de C](images/11-reasoning.svg)

Un **raisonneur** (reasoner) combine les faits et les règles pour
produire de **nouvelles connaissances**. Heaven en a un, minimal
mais réel : le raisonneur de **subsomption** (*subClassOf*
transitif).

La règle :

    Si A ⊑ B et B ⊑ C, alors A ⊑ C.

Lisez `⊑` comme « est une sous-classe de ». Un exemple :

    Chien ⊑ Mammifere
    Mammifere ⊑ Animal
    ------------------
    Chien ⊑ Animal      (deduit)

Le raisonneur applique cette règle par **chaînage** : il suit les
liens de subsomption jusqu'à ce qu'il n'y ait plus rien à déduire.
C'est l'ancêtre des moteurs d'inférence modernes (Datalog, Prolog)
et du RDFS (Resource Description Framework Schema, W3C 2004).

Aristote avait déjà formalisé cette idée dans les *Premiers
Analytiques* : le **syllogisme** Barbara (« Tous les hommes sont
mortels ; Socrate est un homme ; donc Socrate est mortel »). Le
raisonneur de Heaven en est une version calculable.

## 4. Confiance et provenance

Un raisonneur qui produit de nouvelles connaissances doit pouvoir
dire **d'où** elles viennent, et **à quel point** on y croit.

Heaven attache à chaque assertion :

- Une **provenance** — la source qui l'a produite (utilisateur,
  fichier, raisonneur, URL).
- Un **statut** — asserté, déduit, ou inféré.
- Une **confiance** — un score entre 0 et 1.

Ces trois attributs permettent de distinguer :

- Une connaissance **directement observée** (confiance 1.0).
- Une connaissance **déduite** par une règle fiable (confiance 0.9).
- Une connaissance **spéculative** (confiance 0.3).

Le sociologue des sciences Bruno Latour (né en 1947) a montré, dans
*La Science en action* (1987), que la science est un **réseau de
traductions** : chaque fait est relié à d'autres par des chaînes de
justifications. La provenance dans Heaven est un tel réseau, réduit
à sa forme minimale.

## 5. Le lowering vers Expr

![Comment une connaissance devient du code](images/11-lowering.svg)

Une connaissance peut devenir du code — mais **seulement si on le
demande explicitement**. Le passage de `Knowledge` à `Expr` s'appelle
un **lowering**.

    knowledge : Socrate est un homme
                  |
                  v
    expr : apply(sym("est_un_homme"), [sym("Socrate")])

Le lowering n'est pas automatique. C'est un **choix**, fait par
l'utilisateur ou par une passe explicite. Cela évite qu'une
connaissance devienne du code par accident, ou que deux
connaissances contradictoires produisent du code incohérent.

Cette décision suit le principe de **séparation des préoccupations**
(Dijkstra, 1974). Un système qui fait plusieurs choses doit les
séparer en couches, chacune avec ses propres règles. Knowledge et
Expr sont deux couches. Le lowering est le pont — explicite, mince,
contrôlé.

## 6. Ce qui reste fragile en V0

Le module `Knowledge` est un **POC** (proof of concept). Ce qui
marche :

- Stockage de faits et d'assertions avec provenance.
- Le raisonneur de subsomption transitive.
- Le lowering explicite vers `Expr`.

Ce qui est **hors périmètre** en V0 :

- **OWL** (Web Ontology Language) complet.
- **SPARQL** (langage de requête RDF).
- La **fusion implicite** via `sameAs` (équivalence).
- Un **second IR spécialisé** — Knowledge reste séparé d'Expr.
- Les raisonneurs avancés (description logics, contraintes).

Ces limites sont documentées dans `docs/ROADMAP.md`. Le module
Knowledge est volontairement minimal : il **fait** ce qu'il fait,
sans prétendre à plus.

Le philosophe Willard Van Orman Quine (1908-2000), dans *Le Mot et
la chose* (1960), parlait de la **toile de croyances** : nos
connaissances forment un réseau dont les bords touchent l'expérience,
mais dont le centre est fait de conventions. Le module Knowledge est
une telle toile — un réseau de faits, de règles, et de sources, où
les bords sont les assertions directes, et le centre les déductions.

## Ce qu'on a appris

- Une **connaissance** n'est pas un programme. Elle vit dans un
  module séparé (`Knowledge`), pas dans `Expr`.
- Popper (*La Connaissance objective*, 1972) distingue trois
  mondes. Knowledge est du **monde 3**.
- Trois formes : **fait**, **règle**, **assertion**. Une assertion
  est un fait attribué à une source, avec confiance.
- Les **URI** donnent des noms globaux (Berners-Lee, Web sémantique).
- Le **raisonneur** de subsomption transitive déduit `A ⊑ C` depuis
  `A ⊑ B` et `B ⊑ C` (Aristote, syllogisme Barbara).
- La **provenance** et la **confiance** distinguent les
  connaissances directes des déduites.
- Le **lowering** vers `Expr` est **explicite**, pas automatique
  (Dijkstra, séparation des préoccupations).
- En V0, Knowledge est un **POC** minimal : pas d'OWL, pas de
  SPARQL, pas de fusion automatique.

Wittgenstein aurait vu dans Knowledge une application de son
« voir comme » : un fait vu comme *énoncé* (à propos du monde) et
vu comme *assertion* (attribué à une source). Deux aspects d'un
même contenu objectif.

Quine aurait ajouté : la toile de croyances ne s'arrête jamais. Il
y a toujours une assertion de plus à rattacher, une règle à
affiner, une source à questionner.

Au chapitre suivant, on continue dans le monde pratique : les
**BigInt**. Comment représenter des nombres arbitrairement grands
dans un langage qui n'a que des entiers 64 bits ? La réponse :
construire une structure de données récursive qui les simule.

*Vérifiable : les faits, règles et assertions de ce chapitre
fonctionnent tels quels dans le REPL (voir `core/knowledge.hvn` et
les tests associés).*

## 7. En `.hvn` pur (2026-10-20)

La theorie du chapitre est maintenant **du code qui tourne**. `stdlib/ontology.hvn`
fournit une KB (liste de triples) en `.hvn` pur, sans TripleStore Zig.

### Modelisation

    data Triple = MkTriple String String String
    data Kb = Knil | Kcons Triple Kb

Un `Kb` est une liste de triples `(sujet, predicat, objet)`. Pas de
RDF formel (pas d'IRI, pas de namespaces), juste des strings.

### Usage

    import "stdlib/ontology.hvn" as O

    socrates _ = (O.Kcons
      (O.MkTriple "socrate" "type" "homme")
      (O.Kcons
        (O.MkTriple "socrate" "age" "70")
        O.Knil))

    test "query": (O.kb_query (socrates unit) "socrate" "type") == "homme"
    test "has":   (O.kb_has (socrates unit) "socrate" "age" "70") == true
    test "count": (O.kb_count (socrates unit) "socrate" "type") == 1
    test "size":  (O.kb_size (socrates unit)) == 2

API : `subject`, `predicate`, `object`, `kb_size`, `filter_subj`,
`filter_pred`, `kb_query`, `kb_count`, `kb_has`.

### Contraintes parser

- **`if ... then (if ...) else`** (parens inner) echoue. Ecrire
  `if ... then if ... then ... else ... else ...` sans parens.
- **Pattern `(Kcons (MkTriple s p o) rest) s p`** ne fait PAS
  l'unification `s == s`. Comparer explicitement par `if`.
- **`query`, `count`, `data`, `fact`, `sig`, ...** sont reserves.
  Prefixer par `kb_` pour eviter les collisions.

### Exemple complet

`examples/ontology/socrates.hvn` : 10 triples Socrate -> Platon ->
Aristote -> Alexandre, queries sur l'age, l'existence, le nombre.

Sortie :

    age_socrate: "70"
    platon_homme: true
    nb_socrate_triples: 3

### Ce qui reste

- **TripleStore Zig** (`src/knowledge/`) : existe, mais non branche dans
  `Engine`. Le RDF formel (IRI, turtle parser, RDFS) reste Zig.
- **Pont `.hvn` <-> TripleStore** : non implemente (magics `@kb_*` absents).
- **Pour un usage reel** : garder `stdlib/ontology.hvn` (simple, testable)
  et n'appeler TripleStore que si on a besoin du RDFS/turtle.

Le module Zig `src/knowledge/` reste disponible pour un usage avance
(parseur Turtle, requetes RDFS), mais n'est pas expose en `.hvn`.

## 8. Bases ouvertes sur internet

Heaven peut interroger des KB ouvertes (OpenLibrary, Wikidata,
DBpedia) via HTTP, parser le JSON, et alimenter une `Kb` locale.
`stdlib/net/urlencode.hvn` (RFC 3986) + `stdlib/json/parse.hvn`
(suffisent).

### Pattern

    import "stdlib/net/http_client.hvn" as H
    import "stdlib/json/parse.hvn" as J
    import "stdlib/net/urlencode.hvn" as U

    -- OpenLibrary : JSON plat, docs[0].title
    first_title body =
      (J.jv_as_str
        (J.json_obj_get
          (J.jv_get
            (J.json_obj_get (J.json_as_obj_s body) "docs") 0)
          "title"))

    query q = (H.http_get "openlibrary.org" 80
                (string_concat "/search.json?q=" (U.url_encode q)))

### APIs disponibles

- **OpenLibrary** : `search.json?q=...` (JSON plat).
- **Wikidata** : `query.wikidata.org/sparql?format=json&query=...`
  (JSON nested, `results.bindings`).
- **DBpedia** : `dbpedia.org/sparql?query=...&format=json`, supporte
  HTTP (port 80).

### Ce qui marche

- **Parseur JSON** : 12/12 tests (objects, arrays, lookup).
- **urlencode** : 9/9 (RFC 3986, SPARQL-safe).
- **Pattern complet** : `examples/open_data/*.hvn`.

### Ce qui bloque (TLS)

- `http_get` V0 **ne fait pas TLS**. Les 3 APIs sont en HTTPS.
- **User-Agent** absent de `http_build_get`. Wikidata renvoie 403.
- **Workaround** : DBpedia en HTTP (port 80), ou tunnel/proxy TLS.
- **Fix** : `D-SH1` (OpenSSL FFI, 2 sessions). Voir
  `_open_data_tls.md`.

### Fixture offline

Les litteraux `"{"a":1}"` ne contiennent pas ce qu'on croit
(`\"` reste litteral, cf. `_syntax_gaps.md`). Pour tester offline :
`poke_byte` + `string_of_bytes` (cf. `tests/test_json_v1.hvn`).

## 9. Ontologie live (Wikidata)

Heaven peut interroger Wikidata en HTTPS (TLS + DNS + JSON), comme
le montre `examples/open_data/wikidata_live.hvn`.

### Ce qui marche

    import "stdlib/net/http_client.hvn" as H
    import "stdlib/json/parse.hvn" as J

    -- fetch : TLS + HTTP, requete inline (pas de helper dynamique)
    fetch ip _ = let cap = (cap_acquire "net:connect") in
                 let fd = (@net_connect cap ip 443) in
                 let h = (@tls_connect fd "www.wikidata.org") in
                 let _ = (@tls_write h (req unit)) in
                 let resp = (@tls_read h) in
                 let _ = (@tls_close h) in
                 let _ = (@net_close close_cap fd) in resp

    -- Test : "HTTP/1.1 200 OK" dans la reponse brute.
    test "wikidata_200":
      (string_substring (fetch "185.15.58.224" unit) 9 3) == "200"

Testé live (2026-10-20) : `HTTP/1.1 200 OK ... server: mw-web`.

### Ce qui ne marche pas encore

- **DNS `.hvn`** : `@net_connect` prend une IP, pas un hostname.
  `dns_resolve_a_com(host, server)` retourne l'IP (testé sur
  `www.wikidata.org` -> IP), mais passer le hostname directement
  n'est pas supporte.
- **JSON 1.5MB** : `@tls_read` lit (buffer dynamique, cap 16MB),
  mais `json_as_obj_s` sur 1.5MB peut etre lent (pas testé).
- **`wbgetentities`** : endpoint plus petit (~300 bytes), mais
  retourne `labels:{}` vide (parametres a ajuster).

### Pattern prouve

`examples/open_data/wikidata_live.hvn` marche end-to-end : TLS
+ HTTP/1.1 200 OK depuis `.hvn`. C'est le jalon.



## 10. Plusieurs moteurs, une provenance commune (2026-12-26)

Le raisonnement ne repose pas sur un unique algorithme. Heaven conserve des moteurs spécialisés et les relie par un orchestrateur :

- **RDFS** : fermeture ontologique et conséquences de sous-classe ;
- **Prolog** : clauses de Horn et recherche de substitutions ;
- **miniKanren** : unification relationnelle sur les termes Core ;
- **SMT** (à connecter) : contraintes et modèles via SMT-LIB, Z3 ou cvc5 ;
- **Lean/Mathlib** (à indexer) : déclarations, dépendances et preuves formalisées ;
- **recherche sémantique et LLM** (à connecter) : retrouver des éléments pertinents et proposer des pistes.

Le registre d'adaptateurs sélectionne les moteurs selon leurs capacités. Chaque résultat porte l'identité du moteur, son type, ses prémisses et son niveau de confiance. Les moteurs ne fusionnent donc pas leurs sémantiques : seule la représentation de leurs résultats est commune. Les métadonnées sont possédées par le registre et les rapports restent valides après sa destruction.

### Frontière de confiance

Un résultat de Prolog, miniKanren, d'un solveur SMT ou d'un LLM n'est pas automatiquement une preuve. Les adaptateurs externes ont un plafond de confiance `untrusted` imposé par l'hôte ; seul l'adaptateur RDFS intégré reçoit `inferred`. Les moteurs ne choisissent pas eux-mêmes ce plafond et ne peuvent pas se déclarer vérifiés. Seul un vérificateur local indépendant pourra élever un résultat au statut de preuve acceptée.

### État d'implémentation

L'infrastructure native `src/knowledge/orchestrator.zig` possède des adaptateurs RDFS, Prolog et miniKanren. RDFS est borné par la taille du snapshot, les inspections d'arêtes et le budget de résultats ; Prolog par les inspections de clauses, la profondeur, l'arité et le nombre de solutions ; miniKanren par les inspections de faits et le nombre de réponses. Les erreurs d'allocation et les dépassements de budgets ne sont pas transformés en absence de résultat. L'adaptateur miniKanren reçoit encore un motif Core préconstruit. L'exécution est séquentielle.

Les connecteurs SMT-LIB/Z3/cvc5, l'index Mathlib/Lean, les fournisseurs LLM, la recherche vectorielle, les délais d'exécution et l'annulation restent à construire. Cette infrastructure Zig est un composant interne de développement : elle ne signifie pas que le langage Heaven expose déjà une API publique d'orchestration.

## 10. Solveurs SMT externes : des oracles, pas des noyaux

Heaven doit pouvoir déléguer certaines contraintes à Z3 ou cvc5 via
SMT-LIB. Cette interopérabilité ne signifie pas que le solveur devient
une partie du noyau de preuve.

La première étape prévue est un émetteur déterministe depuis une
représentation de contraintes **déjà typée**. Il refusera les opérations
hors du fragment pris en charge plutôt que de leur inventer une
approximation SMT. Les scripts seront bornés et garderont les liens vers
les obligations et leur provenance.

Les réponses ont trois sens différents :

- `sat` : un modèle candidat, à réévaluer dans Heaven ;
- `unsat` : une affirmation du solveur sur le problème encodé, pas une
  preuve locale ;
- `unknown` : aucune conclusion.

Même si Z3 ou cvc5 répond `unsat`, seule une obligation reformulée et
acceptée par ProofCore pourra devenir une preuve Heaven. Le solveur ne
peut jamais s'attribuer le statut `kernel_checked`.

Le contrat détaillé est dans
[`docs/spec/_smtlib_interoperability.md`](../../spec/_smtlib_interoperability.md).
L'émetteur et les adaptateurs de processus restent à implémenter.

## 11. Index Mathlib sans transfert de confiance

L'indexation Lean/Mathlib est un chantier distinct de l'import de preuves.
La première tranche doit exporter les déclarations, leurs types structurés,
leurs dépendances, les axiomes transitifs, les modules et le commit exact de
la source. Le texte affiché d'un théorème sert à la recherche et à la lecture,
jamais à reconstruire sa sémantique.

Un résultat de l'index reste un candidat externe non fiable. Même si Lean a
vérifié le théorème, Heaven ne peut lui attribuer le statut kernel_checked.
Un éventuel pont de proof terms devra traduire le terme et son type, préserver
les univers et hypothèses, inventorier les axiomes, refuser les constructions
non supportées et faire vérifier le résultat par ProofCore/Kernel Heaven.

Le contrat détaillé est dans
[docs/spec/_mathlib_index_interop.md](../../spec/_mathlib_index_interop.md).
Aucun connecteur Mathlib ni importeur de preuve n'est encore implémenté.

## Premier émetteur SMT-LIB expérimental

Heaven possède maintenant un sérialiseur pur et borné pour un sous-ensemble QF_LIA : constantes et variables Bool/Int, connecteurs booléens, égalité, addition, soustraction, multiplication par constante et comparaisons entières. Il génère des noms internes depuis des identifiants numériques, vérifie les sorts et borne le nombre de nœuds, symboles, assertions, la profondeur et la taille du script.

Cette tranche ne lit pas le source Heaven, ne construit pas encore l'IR depuis le typechecker, n'exécute pas Z3/cvc5 et ne transforme pas `unsat` en preuve. Elle constitue uniquement le sérialiseur expérimental S1.
