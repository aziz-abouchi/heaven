# Comportement du CLI Heaven (run-mir, compile-qbe)

## Point d'entree unique : parseLastExpr

Les commandes run-mir et compile-qbe utilisent parseLastExpr pour determiner le point d'entree du programme.

## Regle fondamentale

Seule la derniere expression du fichier est compilee comme point d'entree.

Toutes les lignes precedentes sont parsees pour construire l'environnement (fonctions, constantes), mais seule la toute derniere ligne est evaluee/executée.

## Exemples

### Correct : Appel de fonction en derniere ligne

    fn add(a, b) = a + b
    fn main() = add 10 20
    (main)

Resultat : 30

### Incorrect : let top-level en derniere ligne

    fn add(a, b) = a + b
    let result = add 10 20

Resultat : error: UnsupportedExpr (car le let seul ne produit pas de valeur de retour exploitable comme point d'entree).

### Variables locales dans les fonctions

Pour utiliser des variables locales, definissez-les a l'interieur des fonctions :

    fn compute() = {
        let x = 10
        let y = 20
        x + y
    }
    (compute)

Resultat : 30

## Implications pour le self-hosting

Lors de l'ecriture du compilateur Heaven en Heaven (Phase C) :
- Le compilateur doit etre structure comme une collection de fonctions.
- Le point d'entree doit etre un appel de fonction explicite.
- Les variables globales (si necessaires) doivent etre definies via des mecanismes autres que let top-level.
