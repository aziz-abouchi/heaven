# Couverture des exemples pédagogiques par moteur

## Objectif

Le premier parcours doit enseigner la syntaxe de Heaven, et non les limitations
temporaires d'un backend. Les exemples de démarrage doivent donc distinguer
la forme recommandée du langage de la forme acceptée par un sous-ensemble
particulier d'exécution ou de compilation.

## Exemples canoniques

| Fichier | Syntaxe | Parcours documenté | Statut |
|---|---|---|---|
| `examples/fib.hvn` | équations ordonnées, clauses de base puis cas général | `run-mir` → 75025 ; `compile-qbe` → binaire natif 75025 ; `run` AST → `RecursionLimitExceeded` sur ce snapshot | exemple pédagogique et fixture QBE principale |
| `examples/fib_qbe.hvn` | fonction conditionnelle `if` | `compile-qbe`, exécutable natif | exemple alternatif, non requis pour Fibonacci |

Le backend MIR/QBE accepte donc cette fixture à équations ; l'ancienne
documentation qui imposait `fib_qbe.hvn` était trop restrictive. Cela ne
prouve pas que toutes les fonctions à clauses, gardes ou patterns sont
compilables. La couverture exacte doit être vérifiée dans
[`docs/MIR_CONTRACT.md`](../MIR_CONTRACT.md) et dans les tests backend.

La commande publique `run` reste distincte de `run-mir` sur `main` à ce
snapshot. La convergence vers MIR est suivie dans la PR #967 ; ne pas
présenter la migration comme intégrée avant son merge et sa CI verte.

## Règles éditoriales

1. Ne pas dégrader le premier exemple du langage pour le faire correspondre
   aux limites d'un backend.
2. Ne pas afficher une commande de compilation comme si elle réussissait sur
   un exemple non pris en charge.
3. Séparer explicitement les parcours AST, MIR et QBE lorsqu'ils n'ont pas la
   même couverture.
4. Donner un résultat attendu uniquement lorsqu'il est vérifié par un test
   ou une exécution reproductible.
5. Lorsqu'une limite backend est levée, fusionner ou retirer le contournement
   pédagogique et mettre à jour les tests de documentation.
6. Préférer les équations infixes et le pattern matching comme branchement
   fondamental dans les exemples du langage.

## Vérification

Les fichiers concernés sont liés depuis README, GETTING_STARTED et
HEAVEN_LANGUAGE. Le contrôle de liens vérifie les destinations, mais ne prouve
pas que les commandes des blocs de code s'exécutent. Une future extension
des doctests doit exécuter les commandes balisées par moteur et comparer les
sorties attendues.

## Statut et limites

- Le parcours éditorial est séparé du sous-ensemble natif.
- Les exemples n'étendent pas la couverture du compilateur.
- La compatibilité QBE doit être réévaluée après chaque évolution du lowering.
- Aucun statut « prouvé » n'est attribué par le seul succès d'un exemple.
