# Apprendre le langage Heaven

> **Page d'orientation.** Cette page remplace l'ancien aperçu syntaxique, devenu
> trop incomplet pour servir de référence. Elle oriente vers les documents
> canoniques et distingue le langage disponible des objectifs de recherche.

## Commencer

1. Lire le [README](../README.md) pour comprendre l'état réel du dépôt et
   exécuter le premier programme.
2. Suivre le [guide de démarrage](GETTING_STARTED.md) pour installer le
   compilateur, lancer les moteurs et compiler le sous-ensemble natif.
3. Utiliser la [carte des commandes et mots-clés](COMMANDS.md) pour distinguer
   syntaxe du langage, commandes REPL et commandes shell.
4. Explorer les [exemples versionnés](../examples/) et modifier un exemple
   avant d'écrire un programme plus grand.
5. Consulter les [spécifications](spec/) seulement lorsque le concept étudié
   demande une définition précise ou une limite d'implémentation.

## Première expérience

Le premier programme du parcours utilise les équations :

```heaven
fib 0 = 0
fib 1 = 1
fib n = fib (n - 1) + fib (n - 2)

fib 25
```

Depuis la racine du dépôt (commande MIR canonique ; sous-ensemble pris en charge) :

```sh
./zig-out/bin/heaven run-mir examples/fib.hvn
```

Résultat attendu : `75025`. Les clauses de base sont essayées avant la
clause générale. AST et MIR sont deux moteurs distincts, avec des couvertures
qui ne sont pas encore identiques.

### Compiler un exemple en natif

Le backend MIR/QBE ne prend pas encore en charge toutes les fonctions à
clauses paramétrées. Pour essayer le sous-ensemble natif, utiliser
`examples/fib_qbe.hvn`, qui conserve volontairement une forme `if` :

```sh
./zig-out/bin/heaven compile-qbe examples/fib_qbe.hvn -o ./fib
./fib
```

Ce choix est une limite de couverture du backend, pas une préférence
syntaxique du langage. Les équations restent la forme privilégiée pour
exprimer les cas et le pattern matching.

## Carte conceptuelle du pipeline

```mermaid
flowchart TD
    A["Source .hvn"] --> B["Frontend : parse et élaboration"]
    B --> C["Core IR"]
    C --> D["MIR"]
    D --> E["Interpréteur MIR"]
    D --> F["Émission QBE"]
    F --> G["Binaire natif"]
    C -. "autres transformations selon leur contrat" .-> H["Autres backends"]
```

Le diagramme décrit les grandes frontières du dépôt, pas une garantie que
toute construction du langage traverse chaque étape. Les contrats et limites
sont décrits dans [BACKENDS.md](BACKENDS.md) et [MIR_CONTRACT.md](MIR_CONTRACT.md).

Le parcours pédagogique suit un contrat explicite : [progression, exemples exécutables et traçabilité](spec/_learning_path_contract.md). Il distingue les commandes réellement validées des exemples illustratifs.

## Progression recommandée

| Étape | Notions | Référence |
|---|---|---|
| 1. Écrire | expressions, appels, définitions, opérateurs infixes | [GETTING_STARTED](GETTING_STARTED.md) |
| 2. Structurer | équations, motifs, types de données, modules | [COMMANDS](COMMANDS.md), [exemples](../examples/) |
| 3. Comprendre l'exécution | AST, Core, MIR, backends | [MIR_CONTRACT](MIR_CONTRACT.md) |
| 4. Programmer avec effets | effets, I/O, limites du natif | [spécifications](spec/) |
| 5. Étudier les garanties | types, QTT, preuves et trust base | [spécifications](spec/) |
| 6. Contribuer | tests, fuzzing, benchmarks, documentation | [guide de contribution](../CONTRIBUTING.md) |

## Conventions de lecture

- **Disponible** : implémenté dans le dépôt et couvert par un contrat ou des tests identifiables.
- **Partiel** : seules certaines formes ou certains backends sont pris en charge.
- **Expérimental** : prototype ou mécanisme dont les garanties et la stabilité sont limitées.
- **Prévu** : objectif de roadmap, pas une capacité livrée.
- **Prouvé** : réservé à un résultat accompagné d'un certificat accepté par le noyau de confiance. Un test réussi n'est pas une preuve formelle.

Pour les statuts courants, consulter [STATUS.md](STATUS.md). Pour les garanties
et hypothèses, consulter les spécifications du sous-système concerné. Les
anciens exemples de cette page ne doivent pas être considérés comme une
spécification indépendante.
