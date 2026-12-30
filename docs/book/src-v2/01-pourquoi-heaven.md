# Chapitre 1 — Pourquoi Heaven ?

> **⚠ BÊTA** — Ce livre est en cours d'écriture. Il remplace progressivement
> le livre v1. Les sections « cible » sont marquées comme telles.
>
> **Version 2 (2026-11-04)** — refonte stylistique LYAH/LYSE.
> Ce chapitre philosophique ne contient pas de code. Les statuts techniques
> et limites décrits ici doivent être lus avec l'état éditorial global du
> livre et les preuves du dépôt au 2026-12-30.
> Chapitre philosophique (pas de code) — les encadrés sont adaptés
> en conséquence.


> *« Ce qui se conçoit bien s'énonce clairement, et les mots pour
> le dire arrivent aisément. »*
> — Nicolas Boileau, *Art poétique* (1674)
>
> *Nuance : la clarté rend les preuves possibles, mais elle n'est
> pas une preuve en soi. Ce livre s'en sert comme boussole, pas
> comme garantie.*

Ce chapitre ne contient pas de code. Il s'adresse à ceux qui
ouvrent ce livre sans être programmeurs — philosophes, littéraires,
linguistes, curieux — et qui veulent comprendre *pourquoi* Heaven
existe avant de voir *comment* il fonctionne.

Si tu es déjà développeur, tu peux sauter directement au chapitre 2.
Reviens ici si tu te demandes un jour « mais pourquoi tout ça ? ».

![Règle vs calcul](images/00-regle-vs-calcul.svg)

## Une question ancienne

Quand tu poses 3 + 4 sur une feuille de papier, que fais-tu ?

Tu ne **penses** pas à quelque chose. Tu **suis une règle**. Une
règle que tu as apprise enfant, qui dit : « pour additionner deux
nombres, écris-les côte à côte et applique la table d'addition. »
Tu regardes. Tu ne philosophes pas. Tu appliques.

C'est ce que Ludwig Wittgenstein appelait un **jeu de langage** :
une activité humaine régie par des règles, où le sens des mots se
montre dans l'usage qu'on en fait — pas dans une définition
préalable. Sa phrase la plus célèbre, dans les *Investigations
philosophiques* (§43) : *« La signification d'un mot, c'est son
usage dans le langage. »*

Dans un langage formel comme Heaven, cette idée se précise : le
sens se voit dans ce qu'on peut faire d'une expression — mais
les règles de ce « faire » sont mathématiquement définies, pas
laissées à l'usage social.

Heaven est un jeu de langage. C'est un ensemble de règles pour
décrire des calculs, des raisonnements, des communications. Ces
règles ne sont pas arbitraires — elles ont été choisies pour
viser quelque chose d'exigeant : rendre les programmes et leurs
propriétés **explicites, testables et, pour certains fragments,
vérifiables formellement**. La vérification générale de tout programme
reste un objectif, pas une capacité acquise.

## Le problème : opinion vraie et savoir

Platon, dans le *Ménon*, pose une question restée célèbre : quelle
est la différence entre une **opinion vraie** et un **savoir** ?

Son exemple : un esclave, sans éducation, peut répondre
correctement à une question de géométrie. Il a une opinion vraie.
Mais peut-il la **justifier** ? Non. Il ne sait pas *pourquoi* sa
réponse est correcte. Il a une croyance vraie, pas une connaissance.

Un programme qui passe tous ses tests ressemble à l'esclave du
*Ménon*. Il **marche**. Il fait ce qu'il fait. Mais peut-on
*prouver* qu'il fait toujours ce qu'il prétend ? C'est une autre
question.

Heaven essaie de répondre à cette question. Son ambition est de réunir
programmation exécutable et raisonnement vérifiable. Aujourd'hui, le dépôt
contient des mécanismes de preuve et un noyau expérimental de portée
limitée ; ils ne vérifient pas encore arbitrairement la correction de tout
programme. Les tests, les vérifications locales et une preuve acceptée
par un noyau formel sont des niveaux d'évidence différents.

![Tests, propriétés, comparaison différentielle et preuve vérifiée](images/01-evidence-levels.svg)

Heaven vise à réunir dans le **même environnement** deux gestes
habituellement séparés : *programmer pour exécuter* et *construire des
arguments formels*. Les deux sont liés, mais une expression, un test ou
un résultat de solveur ne devient pas automatiquement une preuve certifiée.

> **Piège** — Confondre « ça marche » et « c'est vrai ».
>
> Un programme qui affiche `42` a peut-être raison par accident. Si
> tu testes `(fib 10)` et que ça renvoie `55`, tu ne sais pas encore
> *pourquoi* c'est juste — tu as une **opinion vraie**, pas un
> **savoir**. Platon le disait déjà dans le *Ménon* : l'opinion vraie
> n'est pas moins utile que le savoir, mais elle est instable — elle
> s'envole dès qu'on la questionne.
>
> Heaven est construit sur cette distinction : une preuve de
> `fib 10 = 55` acceptée par le noyau formel serait un niveau de garantie
> différent d'un test de `fib 10`. Le dépôt ne fournit pas encore ce type
> de certification générale pour tout programme. La suite du livre est une longue réponse à
> la question : *comment faire tenir le savoir ?*

## Trois idées fondatrices

### 1. La vérité mathématique comme source unique

Un langage moderne contient beaucoup de mécanismes : types,
effets, concurrence, entrées-sorties. Chacun peut être implémenté
de plusieurs façons. Heaven prend un parti : le **noyau
mathématique** s'inspire de systèmes comme le *Calcul des Constructions
Inductives* (CIC). Le noyau de preuve actuellement présent dans le dépôt
est expérimental et plus limité qu'une implémentation complète de CIC :
il ne vérifie pas encore toutes les constructions du langage ni toutes
les preuves annoncées par la syntaxe. Les types, fonctions, collections
et protocoles ont leurs propres implémentations et ne sont pas tous du
sucre qui disparaît à l'exécution.

C'est une idée ancienne : dans *Les Mots et les Choses*, Michel
Foucault montre comment les classifications savantes reposent sur
un petit nombre de distinctions fondatrices. Heaven fait pareil :
six primitives, pas une de plus. Le reste se dérive.

Le modèle de noyau présenté ici distingue six formes : `lit` (un
littéral), `sym` (un nom), `apply` (une application), `bind` (une
liaison), `lambda` (une abstraction) et `relation` (une égalité).
C'est un modèle de représentation et de conception, pas l'affirmation
que chaque syntaxe, effet ou instruction du runtime est déjà réduite
à ces six formes dans tous les backends.

### 2. L'esthétique comme critère

Il y a un théorème célèbre en mathématiques (le « lemme de
Yoneda ») qui dit, en substance : *un objet est entièrement
déterminé par la manière dont les autres le voient*. Heaven prend
cette idée au sérieux. Un programme court, lisible, élégant est
*probablement* plus correct qu'un programme long et tortueux —
parce que la simplicité rend la vérification plus facile.

D'où une devise du projet : *« un théorème en trois lignes vaut
mieux qu'un théorème en trente »*. Ce n'est pas une coquetterie.
C'est une heuristique : un énoncé court et clair est plus facile
à vérifier, donc plus sûr, qu'une formulation compliquée. La
brièveté n'est pas un critère de vérité — un énoncé court peut
être faux, un énoncé long peut être correct.

### 3. La construction à partir du minimum

La logique repose sur quelques règles d'inférence (modus ponens,
etc.). La linguistique générative postule une structure profonde
sous la diversité des langues. Heaven suit la même intuition :
**six primitives** suffisent à tout construire. Tout le reste —
boucles, conditions, fonctions d'ordre supérieur, preuves, effets
concurrents — est une manière plus lisible de dire ces six
primitives. Nous verrons dans les chapitres suivants comment ces
constructions familières se définissent à partir du noyau minimal.

Cela a une conséquence pratique importante. Quand quelque chose ne
fonctionne pas dans Heaven, on ne cherche pas dans une pile de
mécanismes exotiques. On redescend à six primitives, on voit où ça
coince, et on remonte. C'est une méthode de diagnostic, mais aussi
une méthode philosophique : *comprendre, c'est savoir décomposer*.

> **Sous le capot** — D'où viennent les six primitives.
>
> Heaven repose sur **six primitives** : `sym`, `lit`, `bind`, `apply`,
> `lambda`, `relation`. Ce ne sont pas des choix arbitraires — ce sont
> les six opérations minimales pour représenter *n'importe quel*
> programme. Pas de boucle, pas de condition, pas d'arithmétique
> primitive : tout cela se **définit** à partir des six.
>
> Compare avec Haskell (`let`, `case`, `\`, `:`, `[]`…), Scheme
> (`quote`, `lambda`, `if`, `set!`…), ou la machine de Turing
> (lecture/écriture/déplacement). À chaque fois, un noyau minuscule
> engendre un langage entier par composition. C'est le **principe de
> parcimonie** de la troisième idée fondatrice : la richesse émerge
> du minimum.
>
> Dans le livre, tu verras ces six primitives réapparaître sans cesse.
> Rien d'autre n'est nécessaire — le reste est convention.

## Ce que Heaven n'est pas

- **Ce n'est pas un langage pour remplacer Python ou JavaScript.**
  Il est expérimental, jeune, rugueux par endroits.
- **Ce n'est pas un assistant de preuve pur** comme Coq ou Agda.
  Heaven explore un rapprochement entre calcul et preuve, mais ne possède
  pas encore un noyau CIC complet équivalent à celui de Coq ou Agda.
  C'est un *langage de programmation*, pas un outil réservé aux
  mathématiciens.
- **Ce n'est pas fini.** Beaucoup de choses manquent. Le livre le
  dit honnêtement à chaque fois.

## Comment lire ce livre

Trois manières :

**Si tu es développeur** — tu peux sauter ce chapitre et le
glossaire ci-dessous. Commence au chapitre 2.

**Si tu n'es pas développeur** — lis ce chapitre, puis le
glossaire. Ensuite, aborde le chapitre 2 sans crainte : les
exemples sont expliqués comme des phrases, pas comme du code.

**Si tu veux juste voir Heaven en action** — essaie le REPL web
à `https://aziz-abouchi.github.io/heaven/repl`. Tape
`1 + 2`, regarde ce qui se passe, puis reviens lire le
chapitre 1. Les formes préfixées restent utiles dans les représentations
internes et certains outils, mais l'infixe est la syntaxe de surface
recommandée.

## Glossaire pour non-initiés

Avant d'entrer dans le vif, voici les mots que tu rencontreras. Tu
n'as pas besoin de les retenir — reviens ici quand l'un d'eux te
bloque.

**REPL** — *Read-Eval-Print Loop*. Un environnement interactif où
l'on tape du code ligne par ligne et où l'on voit immédiatement le
résultat. Comme une calculatrice, mais pour un langage entier.
Ce livre en utilise un constamment : les lignes qui commencent par
`heaven>` sont tapées dans un REPL.

**Fonction** — Un bloc de code qui prend des entrées (appelées
*arguments* ou *paramètres*) et produit une sortie. `inc x = x + 1`
est une fonction qui ajoute 1 à son argument.

**Type** — Une étiquette qui dit *ce qu'est* une valeur. `42` est de
type `Int` (entier), `"bonjour"` est de type `String` (chaîne de
caractères). Les types servent à vérifier que le code a du sens.

**Récursion** — Quand une fonction s'appelle elle-même. C'est la
manière fonctionnelle de faire des boucles. Exemple : « factorielle
de n = n × factorielle de (n−1), sauf si n = 0 ».

**Pattern matching** — Une manière de décrire le comportement d'une
fonction en distinguant plusieurs *formes* de ses arguments. Un peu
comme dire « si c'est un chat, fais ceci ; si c'est un chien, fais
cela ».

**AST** — *Abstract Syntax Tree*. La structure d'une expression,
représentée comme un arbre. L'expression `1 + 2` devient un nœud
`+` avec deux enfants, `1` et `2`. C'est la manière dont
l'ordinateur « comprend » ce que tu as écrit.

**Théorème** — Une affirmation qu'on essaie de *prouver* à partir
d'axiomes et de règles. Heaven possède des commandes et mécanismes de
preuve de portée limitée ; seule une preuve effectivement acceptée par
le vérificateur concerné bénéficie de cette garantie.

**Effet (algébrique)** — Une manière de décrire ce qu'un programme
*veut faire* (écrire dans un fichier, envoyer un message) sans le
faire tout de suite. C'est une séparation entre l'intention et
l'action.

**Monade** — Un mot qui fait peur mais qui désigne une idée simple :
une manière de chaîner des opérations qui ont un « contexte »
(comme l'absence possible de valeur, ou la possibilité d'échouer).

**Concurrence** — Quand plusieurs tâches avancent en même temps.
Pas forcément en parallèle (sur plusieurs processeurs) — parfois
juste en alternance, comme un serveur qui répond à plusieurs
clients.

**CIC** — *Calcul des Constructions Inductives*. Un système formel de
référence pour les assistants de preuve. Il inspire une partie de la
recherche Heaven ; le dépôt ne fournit pas encore un noyau CIC complet.

**QTT** — *Quantitative Type Theory*. Un système de types qui suit
*combien de fois* une variable est utilisée. Utile pour la gestion
mémoire et la programmation linéaire. C'est une **inspiration**
pour Heaven : le suivi des ressources est en étude pour une
intégration future dans le noyau (voir `docs/spec/_memory.md`).

**HKT** — *Higher-Kinded Types*. Des types qui paramètrent d'autres
types. « Liste de X » où X est lui-même un type.

**IR** — *Intermediate Representation*. Une forme intermédiaire
entre le code source et le code machine.

**E-graph** — *Equivalence graph*. Une structure de données qui
stocke plusieurs formes équivalentes d'une même expression.

**MPST** — *Multiparty Session Types*. Un cadre théorique qui
décrit les protocoles de communication entre plusieurs acteurs.
Il **guide la conception** des fonctionnalités de communication
et de concurrence de Heaven ; l'implémentation reste partielle.

**WASM** — *WebAssembly*. Un format de code compilé, exécutable
dans un navigateur web.

**Vessel** — Ancien serveur web de Heaven (REPL web, IDE,
monitoring), écrit en Zig. Vestige en cours de remplacement par
l'environnement HTTP écrit 100 % en Heaven (`core/http.hvn`).

## Exercices

1. **Opinion vraie vs savoir.** Pour trois affirmations de ton domaine
   (maths, philo, cuisine — peu importe), distingue : est-ce une
   opinion vraie (tu la crois parce qu'on te l'a dite) ou un savoir
   (tu peux la prouver) ? *Indice* : demander « pourquoi ? » plus de
   deux fois révèle souvent l'opinion.

2. **Le minimum nécessaire.** Si tu devais reconstruire Heaven avec
   seulement **quatre** primitives au lieu de six, lesquelles
   choisirais-tu ? Qu'est-ce qui devient impossible à exprimer ?
   Argumente en trois paragraphes.

3. **Le problème du Ménon.** Platon soutient qu'on ne peut pas
   chercher ce qu'on ne connaît pas (si on le connaît, on l'a déjà ;
   si on ne le connaît pas, on ne saura pas le reconnaître). Comment
   un programme qui cherche une preuve échappe-t-il à cet argument ?
   *Indice* : pense à la différence entre **vérifier** et **trouver**.

4. **L'esthétique comme critère.** La deuxième idée fondatrice dit
   qu'un programme « beau » est souvent plus juste qu'un programme
   « qui marche ». Trouve un contre-exemple (un programme beau mais
   faux), puis un exemple (un programme laid mais juste). Que
   conclure sur la valeur de ce critère ?

Les solutions ne sont **pas** dans le livre — c'est en cherchant
qu'on apprend.

## À toi de jouer

Si ces idées t'intéressent, le chapitre 1 commence par les bases.
Tu peux lire la suite sans coder — les exemples sont faits pour
être lus autant que tapés. Et si un mot te bloque, reviens au
glossaire ci-dessus.
