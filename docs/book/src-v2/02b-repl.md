# Chapitre 2b — Le REPL : converser avec Heaven

Un langage devient concret lorsqu'on peut lui parler directement.
Heaven propose deux environnements interactifs complémentaires :

- le **REPL natif**, lancé depuis le terminal ;
- le **REPL web**, exécuté dans le navigateur grâce à WebAssembly.

Ils permettent tous deux d'explorer le langage sans construire un
programme complet à chaque essai. Leur environnement et leurs
possibilités ne sont cependant pas identiques.

## 1. Le REPL web : essayer Heaven sans installation

Ouvre le [REPL Heaven dans ton navigateur](https://aziz-abouchi.github.io/heaven/repl/).

Le moteur est compilé en WebAssembly. Le navigateur charge le module,
initialise son environnement, puis affiche une invite :

    heaven>

Tu peux saisir directement une expression :

    1 + 2
    2 * 3 + 4

Valide avec Entrée pour envoyer l'expression au moteur et afficher le
résultat.

Le REPL affiche au démarrage la liste des commandes disponibles.
Cette liste est obtenue dynamiquement depuis le module WebAssembly :
elle peut donc évoluer avec le moteur. Les commandes se saisissent
avec le préfixe `:`.

## 2. Ce que fait l'interface web

Le REPL web n'est pas simplement une page qui transmet du texte à un
serveur distant. Le moteur Heaven est chargé dans le navigateur et
appelé directement par l'interface JavaScript.

Quelques caractéristiques de l'interface :

- **Historique** : les dernières entrées sont conservées dans le
  stockage local du navigateur (jusqu'à 200 entrées).
- **État du graphe** : l'interface utilise IndexedDB pour sauvegarder
  et restaurer l'état de l'e-graph.
- **Résultats typés** : l'interface distingue notamment les erreurs,
  les résultats, les preuves, le LaTeX et les graphiques.
- **État du moteur** : elle affiche des informations comme la taille
  mémoire WebAssembly et le nombre de commandes exposées.
- **Version du moteur** : la date affichée correspond au timestamp
  embarqué lors de la compilation du module WASM.

L'historique du navigateur et l'état de l'e-graph sont des mécanismes
de persistance de l'interface. Ils ne signifient pas que toutes les
variables ou toutes les définitions du moteur sont garanties
persistantes après un rechargement.

## 3. Le REPL natif : travailler depuis le terminal

Après avoir compilé Heaven, lance le REPL natif :

    ./zig-out/bin/heaven repl

Tu peux définir une fonction puis l'utiliser :

    double x = x * 2
    double 5
    double 100

Les définitions restent disponibles pendant la session.

**Attention :** le REPL natif nécessite un terminal interactif (TTY).
Lorsqu'il est lancé depuis un pipe ou un script, le mode interactif
est désactivé. Pour exécuter un fichier du sous-ensemble MIR pris en charge,
utilise plutôt :

    ./zig-out/bin/heaven run-mir programme.hvn

La commande MIR actuelle retourne un entier et ne couvre pas encore tous
les effets et valeurs du langage ; voir le chapitre 28 pour les limites et
la migration depuis l'ancien évaluateur AST.

Le REPL natif est adapté à l'exploration depuis un terminal ; le REPL
web permet d'essayer le moteur sans installer le binaire localement.

## 4. Deux interfaces, un même langage

| Aspect | REPL natif | REPL web |
|---|---|---|
| Environnement | Terminal | Navigateur |
| Moteur | Binaire natif | WebAssembly |
| Démarrage | `heaven repl` | Page web Heaven |
| Entrées | Expressions interactives | Expressions et commandes `:` |
| Historique | Session terminal | Stockage local du navigateur |
| Persistance e-graph | Non documentée ici | IndexedDB utilisé par l'interface |

Ces interfaces ne doivent pas être confondues avec deux compilateurs
ou deux langages. Elles constituent deux façons d'interagir avec
Heaven, dans des environnements d'exécution différents.

## 5. Pour continuer

- [Retour au démarrage](02-demarrer.md) pour écrire et exécuter ton
  premier fichier `.hvn`.
- [Essayer le REPL web](https://aziz-abouchi.github.io/heaven/repl/)
  pour explorer Heaven immédiatement.
- [Les types](03-types.md) pour comprendre les contraintes appliquées
  aux expressions.
