# Invariant d'exécution : Heaven compilé exécute Heaven

## Décision

L'objectif final est strict : **le programme qui exécute, compile, outille,
orchestre et distribue Heaven est du code Heaven compilé**.

Zig, C, Rust, Python, JavaScript ou tout autre langage peuvent être employés
pour le bootstrap, la génération d'outils de transition, les tests externes ou
les interfaces temporaires. Aucun de ces langages ne doit rester une
dépendance d'exécution de l'implémentation finale de Heaven.

Cette règle porte sur le code qui implémente Heaven, pas sur le système
d'exploitation, le processeur, les pilotes ou les ABI de plateforme auxquels
un exécutable natif doit nécessairement s'interfacer.

## Conséquences architecturales

- Le compilateur, le parser, le formatter, le gestionnaire de projets, le LSP,
  les diagnostics, les outils de preuve, le runtime, l'ordonnanceur, les
  acteurs, la distribution et les outils Hab/Studio doivent avoir une
  implémentation Heaven compilée.
- Les composants Zig actuels sont du code de bootstrap. Chaque composant doit
  être associé à un contrat, une frontière d'interface et une trajectoire de
  remplacement par Heaven ou par du code généré depuis Heaven.
- Les dépendances natives externes sont admises uniquement derrière des
  interfaces de plateforme explicites. Leur présence, leur rôle et leur
  nécessité doivent être documentés ; elles ne doivent pas devenir un
  second runtime applicatif qui exécute la logique de Heaven.
- Un outil qui lance un binaire Zig pour exécuter une tâche Heaven n'est pas
  considéré comme auto-hébergé, même si son interface de commande est écrite
  en Heaven.
- Le succès du self-hosting ne se mesure pas au seul fait que le compilateur
  compile son propre code : le binaire final doit exécuter les services et
  outils Heaven sans déléguer leur logique à une implémentation Zig durable.

## Trajectoire de bootstrap

1. **Stage 0, bootstrap transitoire** : le compilateur Zig minimal construit
   un compilateur Heaven utilisable. Le périmètre et les dépendances de Stage 0
   sont gelés et inventoriés.
2. **Stage 1, compilation depuis Heaven** : les sources du compilateur et les
   composants migrés sont compilés par le compilateur Heaven Stage 0.
3. **Stage 2, auto-compilation** : le compilateur Heaven Stage 1 compile les
   mêmes sources Heaven et produit Stage 2.
4. **Contrôle de reproductibilité** : comparer les artefacts Stage 1 et Stage 2
   selon une procédure documentée. Toute différence doit être expliquée ;
   l'égalité binaire n'est revendiquée que si les entrées, l'environnement et
   les paramètres sont hermétiques et normalisés.
5. **Retrait du bootstrap** : le build normal et le runtime final ne requièrent
   plus le compilateur Zig, ses bibliothèques ni les outils Zig pour construire
   ou exécuter Heaven. Le bootstrap reste éventuellement disponible comme
   outil de récupération, hors du chemin normal.
6. **Vérification continue** : CI construit et teste le binaire Heaven compilé
   depuis Heaven, exécute les tests du compilateur/runtime/outillage via ce
   binaire et vérifie que le chemin normal n'invoque pas Zig.

## Registre obligatoire des composants transitoires

Pour chaque composant non-Heaven encore utilisé dans le chemin de bootstrap,
consigner :

| Champ | Exigence |
|---|---|
| Composant | Nom et chemin source exact |
| Rôle actuel | Fonction exercée et consommateurs |
| Interface | Contrat observable, format et ABI |
| Remplacement | Module Heaven cible ou code généré |
| Dépendances | Bibliothèques, outils et services requis |
| Critère de sortie | Test démontrant que le composant n'est plus requis |
| État | bootstrap, migration, remplacé, retiré |

Un composant ne passe à « remplacé » qu'après validation du remplaçant et
démonstration que le chemin normal n'utilise plus l'ancien composant.

## Premier inventaire de migration (non exhaustif)

Les chemins ci-dessous sont des points d'entrée identifiés dans le dépôt, pas
un inventaire complet de toutes les dépendances Zig :

| Domaine | Points d'entrée actuels | Cible de migration |
|---|---|---|
| AST / Core / Store | `src/core/expr.zig`, `src/core/types.zig` | Structures et opérations Core écrites en Heaven ; représentation sérialisable et ABI explicite |
| Parser / lowering | `src/core/expr_parser.zig`, `src/syntax/lower.zig`, `src/syntax/core_lower.zig` | Parser et lowering Heaven compilés, avec tests de conformité de grammaire |
| Diagnostics / vérification | `src/compiler/typer.zig`, `src/commands/check.zig` | Checker Heaven unique, partagé par CLI et LSP |
| Runtime / continuations | `src/runtime/scheduler/scheduler.zig`, `src/core/continuation.zig` | Scheduler, continuations et gestion des tâches en Heaven compilé |
| LSP | `src/lsp/handler.zig` | Serveur et protocole LSP implémentés en Heaven |
| Réseau | `src/core/network/driver.zig`, `src/core/network/queue.zig` | Acteurs et protocoles en Heaven, avec adaptateurs système minimaux |

Pour chaque ligne, le travail d'architecture doit préciser les structures
partagées, les frontières d'ownership, les appels système nécessaires, les
tests de parité et le critère de retrait de l'implémentation Zig. Cette table
ne signifie pas que les remplacements existent déjà.

## Garde-fous

- Ne pas réécrire en Heaven un composant uniquement pour cocher une case :
  comparer comportement, sûreté, portabilité, coûts de compilation et
  maintenance.
- Ne pas confondre auto-compilation, reproductibilité binaire et correction
  sémantique : ce sont trois propriétés distinctes.
- Ne pas déclarer la sortie de Zig tant que le chemin normal de build et
  d'exécution n'a pas été testé sans Zig.
- Préserver une frontière minimale de primitives système, explicite et
  auditable ; ne pas enfouir de logique applicative dans cette frontière.
- Toute exception temporaire doit être tracée avec propriétaire, justification,
  tests et critère de retrait.

## État observé au 2026-12-31

Le dépôt contient encore une base importante de code Zig et des workflows qui
installent Zig 0.15.2 pour construire et tester Heaven. Le projet n'est donc
pas encore auto-hébergé au sens strict de cette décision. Cette observation
n'est pas un défaut du bootstrap actuel : elle fixe le travail restant et
interdit de présenter l'état courant comme l'architecture finale.

La priorité est de construire une chaîne Stage 0 → Stage 1 → Stage 2 mesurable,
puis de migrer le runtime et l'outillage derrière des interfaces Heaven
stables. Aucun calendrier ni taux de migration n'est affirmé ici.
