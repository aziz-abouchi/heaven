# Chapitre 31 — Conclusion : un langage qui tend

> Ce chapitre clôt le parcours. Il ne prétend pas figer l'état du dépôt dans une table de tests rapidement périmée : les statuts évoluent plus vite qu'un livre. Pour les faits vérifiables à la date de votre lecture, la source de référence est `docs/STATUS.md`, complétée par les spécifications et les tests.

## 1. Ce que le parcours a construit

Le livre a suivi quatre mouvements.

1. **Entrer dans le langage.** Les chapitres 1 à 7 présentent la syntaxe, l'exécution, les fonctions, la récursion et les modules.
2. **Comprendre les abstractions.** Les chapitres 8 à 16 passent des types et structures aux streams, schémas de récursion, catégories et optiques.
3. **Construire des systèmes.** Les chapitres 17 à 28b abordent effets, handlers, erreurs, outils, acteurs, supervision, concurrence, protocoles, réseau, interface Web, self-hosting, interprétation et calcul symbolique.
4. **Relier ressources, histoire et direction.** Le chapitre 29 examine les multiplicités et les limites de QTT ; le chapitre 30 met Heaven en perspective avec SICP ; ce chapitre conclut le parcours.

Cette progression est pédagogique. Elle ne signifie pas que chaque abstraction présentée possède déjà une implémentation complète, une garantie formelle ou un niveau de maturité identique.

## 2. Trois ambitions, trois niveaux de preuve

### 2.1 Un langage dont les affirmations sont contrôlables

Heaven cherche à rapprocher programmation, types et preuves. Cela impose une distinction stricte entre :

- une syntaxe acceptée par le parseur ;
- une propriété vérifiée par le typechecker ;
- un terme accepté par le noyau de preuve ;
- une transformation validée indépendamment ;
- un résultat seulement couvert par des tests.

Ces niveaux ne sont pas interchangeables. La présence d'une syntaxe de type dépendant ne suffit pas à établir un calcul dépendant complet. Une bibliothèque de preuves symboliques ne suffit pas à établir une théorie cubique. Un test de régression ne constitue pas une preuve de soundness.

Le chantier de fondations doit donc consolider le noyau, ses règles de conversion et son vérificateur avant d'étendre les prétentions théoriques. La cible Cubical HoTT est exposée séparément au chapitre 37 et dans la feuille de route du noyau ; elle n'est pas une fonctionnalité livrée par la seule présence d'une façade `Path`.

### 2.2 Un langage qui interagit avec le monde

Les chapitres 17 à 25 montrent comment Heaven aborde les effets, les processus, les protocoles, le réseau et les interfaces. Ils forment une trajectoire d'ingénierie, pas une équivalence avec Erlang/OTP, le BEAM ou un environnement Web de production.

Il faut distinguer concurrence coopérative, préemption, parallélisme matériel et distribution. De même, un protocole décrit ou partiellement vérifié ne garantit pas à lui seul la résilience d'un service. Les garanties doivent être associées à des contrats, des tests de panne et des limites explicites.

### 2.3 Un compilateur qui apprend à se construire lui-même

Les chapitres 26 à 28 étudient les outils, les premières étapes de self-hosting et l'évaluateur métacirculaire. Ces éléments constituent des preuves de faisabilité ciblées. Ils ne signifient pas que le compilateur complet est auto-hébergé, qu'il a atteint un point fixe reproductible ou qu'il peut être construit sans Zig.

Le chemin vers le self-hosting doit être jalonné : représentation Core canonique, reconstruction du MIR, émission backend, comparaison différentielle, puis seulement bootstrap reproductible. L'indépendance vis-à-vis de Zig est un objectif distinct, avec ses propres critères d'acceptation.

## 3. Comment lire l'état réel du projet

Les chapitres sont des explications, pas le registre d'état faisant autorité. Pour vérifier une affirmation :

- **Fonctionnalités et limites actuelles** : `docs/STATUS.md` et `docs/spec/_runtime_gaps.md`.
- **Contrats d'architecture** : les spécifications dans `docs/spec/` et les décisions dans `docs/DECISIONS.md`.
- **Comportement reproductible** : les tests du dépôt et les workflows CI associés.
- **Parcours d'installation et première compilation** : `docs/GETTING_STARTED.md` et `examples/fib.hvn`.
- **Objectifs produit** : `docs/PRODUCT_ROADMAP.md`. Les versions qui y figurent sont des jalons proposés, pas des versions SemVer déjà publiées.

Un statut « stable » doit être soutenu par une implémentation et des tests. « Partiel » doit nommer la frontière connue. « Roadmap » ne doit jamais être reformulé au présent. Une illustration décrit un concept ; elle ne prouve pas qu'il existe dans le compilateur.

## 4. Où poursuivre le travail

### Pour développer avec Heaven

Commencez par le guide de démarrage, construisez le dépôt depuis un clone propre, puis exécutez les exemples. Modifiez un programme simple et comparez les chemins AST, MIR et backend lorsque le sous-ensemble le permet. Les différences entre interpréteurs et backends sont des informations utiles, pas des détails à masquer.

### Pour contribuer au compilateur

Choisissez une frontière mesurable : parsing, Core, lowering, MIR, backend ou outillage. Pour chaque changement, définissez avant l'implémentation :

1. le contrat qui doit rester vrai ;
2. un test positif ;
3. un test négatif ou un cas de rejet ;
4. les consommateurs affectés ;
5. la preuve de validation réellement obtenue.

Les optimisations et transformations devront progressivement être accompagnées de validation indépendante. L'architecture de compilation certifiée est décrite comme une proposition dans l'interlude technique : elle ne doit pas être présentée comme déjà opérationnelle.

### Pour la recherche en fondements

La priorité est la cohérence du noyau dépendant. Ensuite seulement viennent les chemins natifs, le transport, les opérations cubiques, Glue, l'univalence computationnelle et les types inductifs supérieurs. Le chapitre 37 utilise Cubical Agda comme référence pédagogique ; il ne prétend pas que Heaven possède déjà ces constructions.

## 5. Ce que signifie « tendre »

Heaven ne se définit pas par une liste toujours plus longue de fonctionnalités. Son ambition est de faire converger plusieurs exigences qui se contraignent mutuellement :

- une représentation intermédiaire assez petite pour être inspectée ;
- des sémantiques explicites plutôt que des conversions silencieuses ;
- des abstractions qui n'effacent pas les coûts et les ressources ;
- des transformations contrôlables, avec des garanties proportionnées aux preuves disponibles ;
- un runtime utile sans confondre prototype local et système distribué ;
- un chemin de bootstrap vérifiable plutôt qu'une déclaration prématurée d'auto-hébergement.

C'est cette cohérence qui donnera sa valeur au langage. Une fonctionnalité absente mais clairement délimitée est préférable à une promesse ambiguë ; une garantie modeste et vérifiée vaut mieux qu'un adjectif ambitieux.

## Exercices de clôture

1. **Choisir une affirmation.** Prenez une phrase du livre et classez-la : syntaxe, implémentation, test, preuve ou objectif.
2. **Remonter la chaîne.** Retrouvez le fichier source, le test et, si elle existe, la spécification qui justifient cette affirmation.
3. **Trouver une frontière.** Identifiez ce que le compilateur refuse ou ne sait pas encore compiler, puis proposez un test qui rendrait cette limite explicite.
4. **Réviser une promesse.** Réécrivez une affirmation trop large pour qu'elle décrive exactement le sous-ensemble validé.

---

## Au revoir

Vous avez parcouru les fonctions, les types, les abstractions, les effets, les systèmes, les compilateurs et les fondements. Vous avez aussi rencontré une règle essentielle de l'ingénierie des langages : le vocabulaire d'une théorie, la syntaxe d'un langage et les garanties d'une implémentation sont trois choses différentes.

Heaven est un projet expérimental en construction. Son ambition n'est pas encore son résultat. La progression se mesurera à la précision des contrats, à la qualité des contre-exemples, à la reproductibilité des builds et à la réduction de ce qui doit être cru sans être vérifié.

*— Fin du livre v2, édition éditoriale du 2026-12-24*
