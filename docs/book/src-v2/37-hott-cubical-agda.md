# Chapitre 37 — HoTT et Cubical Agda : chemins, transport et univalence

> Ce chapitre étudie Cubical Agda comme système formel de référence.
> Il ne décrit pas une fonctionnalité Cubical déjà intégrée à Heaven.
>
> **État du noyau Heaven au 2026-12-30 :** Peano possède un vérificateur spécialisé ; le CIC dépendant est un prototype incomplet ; la conversion ne réalise pas encore la réduction bêta générale. La façade Path de lib/hott/path.hvn utilise des témoins entiers symboliques. Heaven ne possède pas encore d'intervalle cubique, de contraintes de faces, PathP, transp, hcomp, Glue, HIT ou univalence computationnelle. Les gates C0-C4 sont suivis dans docs/spec/_proof.md et docs/spec/_claims_vs_reality.md. Ce chapitre est pédagogique et comparatif, pas une preuve d'implémentation.

## Pourquoi une théorie cubique ?

Dans une théorie des types avec égalité inductive, l'égalité est introduite
par des règles de formation et d'élimination. La théorie cubique donne aux
chemins une interprétation computationnelle : un chemin est une famille
indexée par un intervalle, et les opérations de transport et de composition
permettent de raisonner sur des familles de types variables.

Cubical Agda est particulièrement utile pour Heaven parce qu'il relie trois
sujets que notre architecture doit traiter séparément : types dépendants,
preuves computationnelles et sémantique du noyau.

## 1. L'intervalle

Cubical Agda fournit un intervalle abstrait `I`, avec deux extrémités
`i0` et `i1`. Il possède une structure de treillis de De Morgan,
avec négation `~`, minimum `∧` et maximum `∨`.

L'intervalle n'est pas une liste de deux points sur laquelle on fait du
pattern matching. Il sert à indexer des chemins et des cubes, et les
contraintes de bord font partie du système de types.

## 2. Chemins et chemins dépendants

Un chemin homogène relie deux éléments d'un même type :

    Path x y

Un chemin dépendant permet au type de varier avec l'intervalle :

    PathP (λ i → A i) x y

Les extrémités sont contrôlées par le type. La notation ressemble à une
fonction de l'intervalle, mais un chemin n'est pas simplement une fonction
ordinaire : ses contraintes de bord et ses règles de calcul sont essentielles.

## 3. Transport

Pour une famille `A : I → Set ℓ`, `transp` transporte un élément de
`A i0` vers `A i1`. La forme généralisée inclut une condition de face
qui indique où la famille est constante.

    transp : (A : I → Set ℓ) → I → A i0 → A i1

Le transport ordinaire le long d'un chemin entre types se construit à partir
de cette opération. Sa règle de calcul sur une famille constante est un
point subtil : selon la formulation, elle peut être propositionnelle plutôt
que définitionnelle.

## 4. Composition cubique

`hcomp` compose des faces partielles en respectant les conditions de bord.
Il généralise la composition de chemins à des cubes de dimension supérieure.
Le noyau doit vérifier la cohérence des faces, pas seulement les extrémités.

## 5. Glue et univalence

Les types `Glue` donnent un contenu computationnel à l'univalence.
L'idée centrale est qu'une équivalence entre types peut être transformée
en chemin entre ces types, avec des règles de calcul cohérentes.

Une équivalence n'est pas simplement une paire de fonctions inverses
approximatives : les preuves d'inversibilité font partie des données.

## 6. Higher inductive types

Les HITs autorisent des constructeurs de chemins. Le cercle `S¹` peut
être décrit par un point de base et un chemin qui revient à ce point.
Le tore ajoute deux chemins et une cohérence de dimension supérieure.

Ces types sont particulièrement instructifs pour comprendre pourquoi
les chemins et les cubes doivent être primitifs ou disposer d'une
sémantique de calcul suffisamment forte.

## 7. Exercices dans Cubical Agda

Les exercices de ce chapitre doivent être vérifiés avec une version épinglée
d'Agda et l'option `--cubical`.

1. Définir la réflexivité et la symétrie des chemins.
2. Définir la composition de chemins et vérifier ses extrémités.
3. Définir `transport` à partir de `transp`.
4. Montrer le comportement du transport dans une famille constante.
5. Définir le cercle comme HIT et donner un exemple de fonction sortant du cercle.
6. Étudier une équivalence et le chemin de types correspondant via univalence.

Voir [la documentation Cubical d'Agda](https://agda.readthedocs.io/en/stable/language/cubical.html)
et la [bibliothèque Cubical](https://github.com/agda/cubical).

## 8. Traduction vers Heaven : état et limites

| Concept | Référence Cubical Agda | État Heaven |
|---|---|---|
| Intervalle `I` | Primitif | Absent |
| `Path` / `PathP` | Types de chemins | Façade symbolique rank-1 seulement |
| `transp` | Transport généralisé | Absent |
| `hcomp` | Composition homogène | Absent |
| `Glue` | Support de l'univalence | Absent |
| HITs | Constructeurs de chemins supérieurs | Parsing historique partiel, pas d'éliminateur cubique |
| Univalence computationnelle | Chemin induit par une équivalence | Absente |

La façade `lib/hott/path.hvn` ne doit pas être présentée comme une
implémentation de Cubical Type Theory. Un entier témoin symbolique ne
remplace ni le type intervalle, ni les conditions de face, ni les règles
de transport et de composition.

## 9. Conditions avant intégration

1. Stabiliser la soundness du noyau CIC et la conversion dépendante.
2. Spécifier les chemins homogènes et dépendants dans le Core.
3. Définir les règles de calcul de transport et composition.
4. Formaliser les contraintes de face et les types Glue.
5. Définir le traitement des HITs et leurs principes d'élimination.
6. Établir une preuve de cohérence / soundness et une stratégie de vérification.

Ces étapes sont un programme de recherche, pas une promesse de la version 1.0.

![Chemins et transport cubiques](images/cubical-agda-paths.svg)
