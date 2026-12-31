# Chapitre 27 — Self-hosting : distinguer les briques du compilateur

> **État au 2026-12-30.** Heaven n'est pas self-hosté : le point d'entrée
> du compilateur et ses commandes sont encore principalement en Zig.
> Des composants écrits en Heaven existent, mais leur présence ne signifie
> pas que le compilateur principal se compile lui-même.

## 1. Ce que signifie réellement self-hosting

Un compilateur est self-hosté lorsque le compilateur qui construit une
version du langage est lui-même écrit dans ce langage, et que la chaîne
de bootstrap permet de reconstruire le compilateur de manière reproductible.

Un interpréteur écrit dans le langage, une CLI compilée par le compilateur
existant, un parseur expérimental ou un backend QBE partiel sont des briques
utiles. Aucun de ces éléments, pris isolément, ne constitue un compilateur
self-hosté.

## 2. État observé dans le dépôt

| Élément | État observé | Ce que cela démontre |
|---|---|---|
| Point d'entrée CLI | `src/main.zig` | Le binaire principal démarre dans le code hôte Zig. |
| Commandes du compilateur | `src/commands/*.zig` | Parsing, vérification, lowering, exécution et compilation restent orchestrés en Zig. |
| Parser Heaven | `lib/heaven_parse.hvn` | Un composant de parsing écrit en Heaven existe ; il ne remplace pas le frontend principal. |
| Évaluateur Heaven | `lib/heaven_eval.hvn` | Un évaluateur écrit en Heaven existe ; il ne remplace pas le compilateur principal. |
| CLI illustrative | `bin/heaven.hvn` | Un programme Heaven peut exprimer une petite interface de commande ; cela ne prouve pas le bootstrap du compilateur. |
| MIR et backends | `src/core/mir/`, `src/commands/mir_lower.zig` | Le pipeline MIR et ses consommateurs existent côté implémentation hôte. |

Les fichiers Heaven cités doivent être lus comme des composants et des
expériences à intégrer progressivement, pas comme une chaîne de compilation
déjà complète. Le nombre de lignes, un pourcentage d'avancement ou une
estimation en sessions ne mesure pas la maturité du self-hosting.

## 3. La chaîne de bootstrap visée

1. **Bootstrap hôte minimal** : construire le compilateur initial avec Zig.
2. **Implémentations Heaven** : porter les étapes du compilateur dans des
   modules Heaven importables et testables.
3. **Parité différentielle** : comparer chaque étape Heaven à l'implémentation
   hôte sur le même corpus, y compris les erreurs et les cas limites.
4. **Compilation native** : compiler le compilateur Heaven avec les backends
   pris en charge, sans perdre les garanties ni les performances.
5. **Bootstrap répété** : reconstruire le compilateur avec sa propre version,
   comparer les artefacts et répéter pour vérifier la stabilité.

Le programme de migration est suivi dans
[l'epic self-hosting #923](https://github.com/aziz-abouchi/heaven/issues/923).
L'inventaire des outils Zig, Python, shell, C et JavaScript est suivi dans
[la PR #925](https://github.com/aziz-abouchi/heaven/pull/925). Cet inventaire
décrit une cible et des composants existants ; il ne signifie pas que les
transferts ont déjà été réalisés.

## 4. Ce que les outils Heaven ne prouvent pas

Un serveur LSP ou MCP écrit en partie en Heaven ne rend pas le compilateur
self-hosté si ses opérations appellent encore le binaire Zig ou si le serveur
MCP utilisé par défaut est une implémentation Zig. Les interfaces CLI, REPL,
Studio, LSP et MCP doivent progressivement appeler les mêmes API typées
Heaven ; cette convergence est une étape du chantier #923.

De même, exécuter un programme avec l'interpréteur MIR ou produire un binaire
QBE ne signifie pas que le générateur MIR ou le backend est écrit en Heaven.
Il faut distinguer le langage du programme exécuté du langage qui implémente
le compilateur.

## 5. Critères de sortie

Le self-hosting ne sera annoncé que lorsque les critères suivants seront
démontrés par des artefacts reproductibles :

- le compilateur principal et ses étapes critiques sont implémentés en Heaven ;
- le compilateur hôte peut compiler cette implémentation ;
- le compilateur ainsi produit peut reconstruire la même version ;
- plusieurs étapes de bootstrap donnent des résultats cohérents ;
- le corpus différentiel couvre les succès, diagnostics et rejets explicites ;
- les performances, l'empreinte mémoire, les allocations et la sécurité
  respectent les seuils établis avant migration ;
- le bootstrap Zig restant est documenté comme frontière hôte minimale.

## Exercices

1. Repérez les responsabilités de `src/main.zig` et de `src/commands/`.
2. Identifiez un module de `lib/` écrit en Heaven et listez ses dépendances
   hôtes éventuelles.
3. Proposez un test différentiel qui compare le résultat et le diagnostic
   d'une étape Zig et de son futur port Heaven.
4. Expliquez pourquoi un interpréteur écrit en Heaven n'est pas un compilateur
   self-hosté.

## À retenir

- **Self-hosting** signifie que le compilateur se compile lui-même, pas
  simplement que des outils ou un interpréteur sont écrits en Heaven.
- Le compilateur principal reste aujourd'hui piloté par Zig.
- Les composants Heaven existants sont des points de départ, pas une preuve
  de bootstrap complet.
- La migration est guidée par #923 et doit conserver les gates correctness,
  sécurité, FAST et GREEN.
