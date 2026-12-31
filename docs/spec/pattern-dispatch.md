# Contrat et évolution du pattern dispatch

**Date :** 2026-12-31  
**Statut :** Décision d'architecture — cible, non implémentée. Pour la règle de style du langage, voir [pattern matching privilégié pour le dispatch structurel](./_pattern_matching_style.md) et [issue #991](https://github.com/aziz-abouchi/heaven/issues/991).


## 0. Règle de style : structure avant prédicat

Lorsque les branches représentent des constructeurs, variantes ADT, états de protocole ou formes de données, préférer des clauses/patterns explicites à une cascade de tests booléens qui reconstitue la structure. Conserver `if` pour les prédicats booléens simples, les gardes, les early returns et les conditions de boucle. Cette préférence n'autorise aucune conversion mécanique.

La préférence syntaxique ne change pas la sémantique actuelle : les clauses restent ordonnées et les gardes sont évaluées uniquement après réussite du pattern correspondant. Le decision plan mutualisé décrit ci-dessous demeure une cible non implémentée ; ne pas le présenter comme le backend actuel.

## 1. Problème

Le MIR transforme aujourd'hui les clauses d'une fonction en cascade ordonnée de tests et de branchements. Cette représentation est correcte pour les cas pris en charge et évite la duplication exponentielle de la continuation, mais des clauses proches peuvent répéter les mêmes tests de constructeur ou de littéral.

L'objectif est de mutualiser les tests sans transformer l'ordre d'évaluation observable.

## 2. Sémantique à préserver

Pour une définition :

```heaven
f pattern_1 | guard_1 = body_1
f pattern_2 | guard_2 = body_2
f _                  = fallback
```

la sélection est séquentielle :

1. Examiner les clauses dans l'ordre source.
2. Tester le motif de la clause courante.
3. Si le motif échoue, passer à la clause suivante sans évaluer sa garde.
4. Si le motif réussit, lier ses variables puis évaluer sa garde une seule fois.
5. Si la garde est fausse, passer à la clause suivante.
6. Si elle est vraie, exécuter le corps et terminer la sélection.

La première clause dont le motif et la garde réussissent est choisie. Une clause sans garde est équivalente à une garde toujours vraie, mais elle ne peut pas être déplacée devant une clause précédente.

## 3. Architecture retenue

Séparer trois niveaux :

- **Pattern syntax / typed pattern** : motif de surface, puis motif résolu et typé. À terme, ce niveau portera les informations d'indices, les contraintes d'égalité et les preuves nécessaires aux motifs dépendants.
- **Decision plan** : représentation de sélection indépendante du backend. Nœuds candidats : test de littéral, validation de pointeur, test de tag, projection de champ, liaison, garde, succès et échec.
- **MIR lowering** : abaisse le plan vers les blocs, branches, chargements et phi du MIR existant.

Le plan doit référencer les clauses sources et conserver leurs frontières. Il ne doit pas réduire prématurément une garde à un simple test structurel.

## 4. Mutualisation sûre, première étape

La première version du plan partagé ne mutualisera que des préfixes structurels identiques entre clauses contiguës.

Un préfixe peut être partagé si :

- il dépend des mêmes paramètres et projections ;
- il est pur, déterministe et sans effet observable ;
- son exécution n'effectue aucun chargement avant la validation du propriétaire ;
- le partage ne saute aucune frontière de garde ;
- les chemins de succès et d'échec rejoignent exactement les clauses qu'aurait visitées la cascade source.

Aucune mutualisation entre des clauses séparées par une garde ou un corps n'est admise dans cette première étape. Les optimisations plus globales attendront une preuve de préservation de l'ordre.

## 5. Modèle de décision minimal

Le plan devra pouvoir exprimer au minimum :

- `TestLiteral(subject, literal, yes, no)`
- `TestHeapPointer(subject, yes, no)`
- `TestConstructorTag(subject, tag, yes, no)`
- `ProjectField(owner, offset, kind)`
- `Bind(name, value)`
- `Guard(clause_id, expression, yes, no)`
- `Success(clause_id, body)`
- `Fail`

Les projections ne sont valides que sur les chemins où leur propriétaire a déjà été validé. Les gardes restent attachées à leur clause.

Ce modèle est une spécification de travail, pas une API Zig figée. Il ne justifie aucune nouvelle primitive du langage Heaven.

## 6. Extensions Erlang et Idris

### Erlang : réception et processus

Le dispatch des clauses de fonction peut inspirer le matching des messages, mais `receive` ne doit pas être ramené à un simple arbre de tests pur. La sélection dans une boîte aux lettres a une sémantique d'effets, d'ordre et de consommation des messages. Elle nécessitera un nœud d'opération distinct et un protocole explicite.

### Idris 2 : motifs dépendants

Les motifs dépendants devront porter les contraintes d'indices qu'ils établissent. Un échec de motif peut être une contradiction prouvée, pas seulement une comparaison runtime. Le plan devra pouvoir référencer les preuves et les substitutions de types sans les effacer dans un booléen.

### Frontière Heaven

Le modèle commun sera un langage de décisions typé et explicite. Les règles propres aux messages, aux preuves dépendantes et aux représentations runtime resteront des opérations distinctes. C'est cette séparation qui permet de partager l'infrastructure sans confondre les sémantiques.

## 7. Critères d'acceptation avant activation

- Tests différentiels interpréteur / QBE / WebAssembly inchangés.
- Tests first-match avec motifs qui se recouvrent.
- Tests de garde vraie, fausse et garde non évaluée quand le motif échoue.
- Tests de garde à effet observable pour détecter toute duplication ou réorganisation.
- Tests de constructeurs imbriqués invalides pour garantir l'ordre pointeur → tag → champs.
- Mesure de taille MIR/WAT et temps de compilation avant/après sur les fixtures à nombreuses clauses.
- Comparaison du résultat du plan avec la cascade de référence sur corpus généré.
- Repli automatique vers la cascade si le plan contient une forme non prise en charge.

Tant que ces critères ne sont pas satisfaits, la cascade de `desugarClauses` reste la référence sémantique.
