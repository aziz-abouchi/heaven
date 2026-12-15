# Moteurs logiques — architecture et responsabilités

**Date** : 2026-09-28
**Statut** : audit descriptif. D2 du `docs/DECISIONS.md`.

## Constat

Il y a **3 moteurs logiques distincts** dans Heaven, avec des
paradigmes et des consommateurs différents :

| Module | Paradigme | Taille | Consommateur principal |
|---|---|---|---|
| `core/kanren_expr.zig` | miniKanren **Store-based** (Core `Id`) | 188 l. | `heaven_expr` (langage : `fact`/`query`) |
| `logic/kanren.zig` | miniKanren **Term-based** (union `Term`) | 969 l. | shell (`run*`), pipeline `typeo`/`evalo` |
| `runtime/prolog.zig` | **Prolog** (SLD, unif. de chaînes) | 308 l. | shell (`ask`) |

Ce ne sont **pas** des duplications :
- `kanren_expr` opère directement sur le `Store` (6 primitives Core)
- `logic/kanren` opère sur des `Term` de plus haut niveau (utilisé
  par le pipeline sémantique et le shell)
- `prolog` opère sur des chaînes (résolution SLD classique)

## Le problème : nommage ambigu

Dans `build.zig`, **deux modules distincts** sont exposés sous le
même nom `"kanren"` :

- `kanren_expr_mod` (source : `core/kanren_expr.zig`) → exposé
  comme `"kanren"` pour `egraph_mod`, `heaven_expr_mod`,
  `commands_mod`, `test_he_imports`.
- `kanren_legacy_mod` (source : `logic/kanren.zig`) → exposé
  comme `"kanren"` pour les modules du shell et du pipeline
  (`runtime/shell/*`, `logic/typeo*`, `logic/evalo`, etc.).

**Conséquence** : un même `@import("kanren")` renvoie à deux
fichiers différents selon le module appelant. C'est fonctionnel
(chaque module a sa propre portée d'imports), mais c'est une
bombe à retardement : un futur contributeur qui ajoute
`@import("kanren")` dans le mauvais module obtient silencieusement
le mauvais moteur.

**Fix recommandé** : renommer l'exposition de `kanren_expr_mod`
en `"kanren_expr"` (4 endroits dans `build.zig`, 1 ligne dans
`heaven_expr.zig`). Voir ticket associé.

## Pipeline d'un fait logique

Depuis le langage (`heaven_expr.eval`) :

    fact human socrate
       │
       ▼
    evalFact() (heaven_expr.zig)
       │
       ▼
    self.kanren.assertFact(id)  ← kanren_expr.Kanren (Store-based)
       │
       ▼
    KB: ArrayListUnmanaged(Id)

Depuis le shell (`run*`, `ask`) :

    run* (parent ?x ?y)
       │
       ▼
    Shell.cmdRunStar()
       │
       ▼
    self.kanren.solve(pred, args)  ← logic/kanren.KanrenEngine (Term-based)

Deux pipelines **indépendants**. Pas de partage d'état.

## Décision D2

**Aucun refactor de fusion.** Les 3 moteurs ont des rôles légitimes
et des paradigmes incompatibles (Store vs Term vs chaîne).

**Action unique** : renommer l'exposition du module `kanren_expr_mod`
pour éliminer l'ambiguïté de nom.

D2 fermée (avec cette nuance).

## Mise à jour 2026-11-02 — tests `.hvn` + limitations

**Kanren (`core/kanren_expr.zig`, exposé comme magic `query`)** :
- ✅ `fact name arg1 ...` + `query name pat1 ...` (N args) → **18 tests verts**
  (`tests/test_kanren.hvn`, `93bcfc0`).
- ✅ Wildcard `_` et N-args : `_` = hole frais par arg
  (`core/hole.zig:50`), `unify(hole_frais, arg)` réussit — pas de
  traitement spécial dans `unify`.

**Prolog (`runtime/prolog.zig`, 368 l., SLD + unification de chaînes)** :
- ✅ Exposé au shell (`ask`).
- ✅ **Magic `@prolog_fact` / `@prolog_query` (2026-11-02 nuit, `8ea2f05`, 8/8 tests)** :
  vtable `prolog_fact`/`prolog_query` (`engine_expr.zig`, post-`query`),
  `prologFactHeavenExpr`/`prologQueryHeavenExpr` (`heaven_expr.zig`).
  - Arity 0..8 (`PrologAtom.args = [8]`).
  - Args : `.sym` → string, `.lit` (et `.int`) → `store.lits.items[aux].int`.
  - `.hole` rejeté (`InvalidInput`) — V0 strict.
  - Variables Prolog = `A-Z` strict (`isVariable`, `prolog.zig:364`).
  - ✅ **Wildcard `_` en query (V1, 2026-11-03, `77da824`, 15/15 tests)** :
    `_` = hole frais → variable Prolog `Q0`, `Q1`, ... via `hole_counter`
    local dans `prologQueryHeavenExpr` (`rename_counter` de `PrologEngine`
    est reset à 0 par `solve()`, donc compteur local obligatoire).
  - **Piège** : int args taggés `.lit` (payload=0), valeur dans
    `store.lits.items[aux].int`.

**Kanren Term (`logic/kanren.zig`, 969 l.)** :
- Utilisé par `typeo`/`evalo`, pas exposé en `.hvn`.

**Trois systèmes logiques** (kanren Store, kanren Term, prolog) avec
**API `.hvn` en place** pour Store + Prolog (2026-11-02 nuit).
Priorité : **Propagators V1** (unification egraph + kanren + ontologies).
Kanren et Prolog magic : **résolus** (18/18 et 8/8). Prolog V1
(wildcard `_`) : optionnel. Pas de dépendance bloquante.


## État actuel — Kanren Store-based (2026-12-15)

Le moteur Store-based actuellement utilisé par `Heaven` est
`src/logic/kanren_expr.zig`. Les descriptions historiques de cette
architecture dans les sections précédentes ne constituent pas une
description complète de son implémentation actuelle.

### Représentation et unification

- Les termes sont des `expr.Id` du `Store` partagé.
- Les variables logiques sont représentées par des nœuds `.hole`
  identifiés par leur indice (`payload`).
- `Subst` associe les indices de trous à des `Id`.
- `walk` suit les substitutions de manière itérative et se protège
  contre les cycles accidentels.
- L'unification prend en charge les tags `.sym`, `.lit`, `.apply`,
  `.bind` et `.relation`.
- Les relations comparent leur tête ainsi que leurs deux côtés
  (`span_a` et `span_b`).
- Les applications comparent la fonction et les arguments.
- Les binders comparent leur nom et leurs enfants structurels.
- Les lambdas et les autres tags ne disposent pas encore d'une
  sémantique d'unification dédiée.

### Garanties

`unify` travaille sur une copie de la substitution. La substitution
originale n'est remplacée qu'en cas de succès : un échec structurel
ne laisse donc pas de bindings partiels.

L'occurs-check empêche de lier directement ou indirectement un trou
à un terme qui le contient. La détection parcourt les structures
prises en charge et utilise un ensemble de nœuds visités.

### Requêtes et résultats

Le shell accepte :

    fact human socrate
    fact human platon
    query human _

Chaque `_` crée un trou frais dans le `HoleState` partagé par
l'instance de `Heaven`. Les identifiants sont donc uniques au cours
de la vie de cette instance et ne sont pas remis à zéro à chaque
requête. Le résultat shell expose les substitutions de chaque
solution, par exemple :

    ✓ query human: 2 solution(s)
      solution 1: _0 = socrate
      solution 2: _0 = platon

Les requêtes sans trou affichent une solution sans association.

L'expression Heaven `(query ...)` conserve son contrat historique :
elle retourne un entier représentant le nombre de solutions.
Le bridge expression ne retourne pas encore les substitutions.

### Limites actuelles

Ce moteur est un moteur de faits et de correspondance structurelle,
pas encore un miniKanren complet :

- pas de règles ni de résolution récursive de buts ;
- pas de flux paresseux ni de recherche équitable ;
- pas de propagation de contraintes ;
- pas de sémantique dédiée aux lambdas et aux evars ;
- pas de variables nommées partageant explicitement une identité
  dans la syntaxe shell : chaque `_` est indépendant ;
- le parcours des termes et l'occurs-check sont récursifs.

Le Prolog historique (`runtime/prolog.zig`) et le Kanren Term-based
restent des moteurs distincts. Aucune fusion ni équivalence de
capacités n'est présumée.


## Contrat de dispatch du shell (2026-12-15)

Le registre des commandes est défini dans
`src/runtime/shell/commands_list.zig`. Le prédicat de correspondance est isolé dans
`src/runtime/shell/command_dispatch.zig` et utilisé par la boucle
de dispatch de `processLine` (`src/runtime/shell/run.zig`).

### Règles de résolution

- Le nom complet d'une commande est reconnu avec ou sans préfixe `:`.
- Un raccourci n'est reconnu qu'avec le préfixe `:`.
- Une équation de premier niveau (`f x = ...`, par exemple) n'est
  jamais interceptée par le registre des commandes.
- Un appel à une fonction Heaven connue conserve la priorité sur
  le dispatch natif lorsqu'il n'est pas préfixé par `:`.
- La résolution retourne la définition du registre ; l'exécution
  du handler reste dans `processLine`.

### Cas couverts

Les tests unitaires de `command_dispatch.zig`, intégrés à
`zig build test`, vérifient directement le prédicat de correspondance :

| Nom | Préfixe `:` | Résultat |
| --- | --- | --- |
| `fact` | non | `exprFact` |
| `query` | non | `exprQuery` |
| `fact` | oui | `exprFact` |
| `f` | oui | `exprFact` |
| `f` | non | aucune correspondance |

La priorité des équations et des appels aux fonctions Heaven connues
est assurée séparément par les gardes de `processLine`. Elle n'est
pas testée par le module isolé `command_dispatch.zig`.

La séparation entre correspondance et exécution permet de tester
le registre sans initialiser le runtime complet du shell.


### Déduplication des faits

La base de faits de Kanren applique une insertion idempotente pour les faits
ground structurellement identiques.

- `Kanren.assertFact` compare le nouveau fait aux faits déjà enregistrés par
  unification structurelle.
- Un fait est considéré comme doublon si l'unification réussit sans produire
  de substitution.
- Une collision de hash ne peut donc pas provoquer une suppression erronée :
  la décision repose sur l'unification, pas sur le hash ni sur l'identité des
  identifiants de nœuds.
- Les faits distincts restent conservés et interrogeables.
- Les faits contenant des trous qui nécessitent une substitution ne sont pas
  assimilés à des doublons.

Cette règle garantit qu'insérer plusieurs fois un même fait ground ne
multiplie pas les réponses d'une requête.

Test de non-régression : insertion de `human(socrate)`, de
`human(platon)`, puis une seconde fois de `human(socrate)` ; la requête
`human(_)` retourne exactement deux solutions.
