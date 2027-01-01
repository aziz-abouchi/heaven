# MIR → C : contrat de backend et plan de validation

**Date :** 2027-01-02  
**Statut :** audit vérifié et contrat de conception. Aucun émetteur MIR → C n'est encore implémenté par ce document.

## 1. Décision

Le backend C est un consommateur de `MirFunction`, au même niveau architectural que QBE et WAT. Il ne doit pas repartir de l'AST/Core et ne doit pas maintenir un second lowering. Le point d'entrée de production doit réutiliser le lowering racine partagé (`src/commands/mir_lower.zig` / `compileRoot`) et la validation MIR.

## 2. État observé

| Composant | Entrée | État réel |
|---|---|---|
| `src/codegen/expr_c.zig` | `Expr.Store` | Émetteur C d'expressions et fonctions simples, couverture partielle |
| `src/backend/codegen.zig` | `Expr.Store` | Émetteur d'expressions minimal |
| `src/backend/mir_qbe.zig` | `MirFunction` | Backend MIR existant |
| `src/backend/mir_wat.zig` | `MirFunction` | Backend MIR existant |
| `src/commands/compile_c_cmd.zig` | `MirFunction` | Construit le MIR, mais appelle `mir_qbe.emitQbe` et écrit du QBE ; ne génère pas du C |

Cette distinction est importante : un générateur C depuis Expr ne prouve pas l'existence d'une cible C dans le pipeline MIR. La commande `compile-c` actuelle doit être renommée ou corrigée lorsque le backend MIR-C sera disponible. Ne pas modifier son comportement silencieusement.

## 3. Modèle de sortie v0

Le v0 cible du C11 portable et strict, avec une fonction de wrapper qui retourne un `int64_t`. Les fonctions MIR sont émises sous des noms internes numériques. Le mapping source → identifiant C est conservé dans une table de provenance distincte.

Chaque registre MIR devient une variable locale `int64_t r_N`. Chaque BasicBlock devient un label C. Les terminators sont traduits en `goto`, `if (...) goto` et `return`. Le bloc d'entrée est le bloc 0. Le `fallthrough` retourne zéro conformément au contrat MIR.

Les opérations arithmétiques doivent préserver les règles de débordement du contrat MIR (i64 modulo 2^64) sans invoquer le débordement signé indéfini du C. Le backend devra utiliser des opérations non signées de largeur 64 pour add/sub/mul, avec conversions documentées, et traiter div séparément : division signée tronquée vers zéro, rejet explicite du diviseur nul et du cas INT64_MIN / -1 si l'oracle MIR les traite comme erreur. Ce cas doit être vérifié dans l'interpréteur avant de figer le contrat.

## 4. Phi et contrôle de flux

Les phi ne doivent pas être traduits par un choix arbitraire. Chaque arête entrante affecte le registre destination avant le saut vers le bloc cible. Une arête conditionnelle peut donc nécessiter un petit bloc de transfert :

```c
if (cond) goto edge_from_0_to_2;
goto edge_from_0_to_3;
edge_from_0_to_2:
    r_phi = r_left;
    goto block_2;
```

Le générateur peut éviter ces blocs seulement si une transformation démontrée préserve l'ordre et les valeurs. Les tests doivent couvrir deux prédécesseurs, un prédécesseur, aucun incoming et les boucles.

## 5. Rejets fail-closed

Avant toute émission, effectuer une passe de validation exhaustive de tous les blocs, instructions, terminators, fonctions référencées et métadonnées nécessaires. Le v0 accepte uniquement les instructions énumérées en §3 et les terminators en §4. Il rejette notamment globals, chaînes, allocation, closures, `call_user`, `call_indirect`, `fn_ref`, syscalls et instructions futures tant que leur contrat n'est pas implémenté.

Aucun repli vers l'interpréteur, symbole C libre, stub `return 0` ou code partiellement émis n'est autorisé. L'échec doit inclure l'instruction, le bloc et la fonction concernés.

## 6. Sécurité

- Ne jamais interpoler directement un nom Heaven dans un identifiant C.
- Échapper les chaînes au niveau octet, rejeter les octets incompatibles avec la politique d'encodage et tester les NUL intégrés.
- Ne pas générer de `#include`, attribut, pragma ou directive depuis des données source.
- Utiliser des noms internes déterministes et une provenance séparée.
- Compiler le C généré dans un répertoire temporaire isolé, sans shell interpolation ; passer les arguments comme tableau d'arguments.
- Fixer les options de compilation et enregistrer compilateur, version, cible et flags dans les métadonnées d'artefact.
- Limiter taille du MIR, nombre de blocs, registres, longueur de sortie et temps de compilation.

## 7. Validation

1. Tests unitaires de chaque instruction acceptée et de chaque rejet.
2. Tests golden du C généré, normalisés seulement sur les détails non sémantiques.
3. Compilation avec au moins deux compilateurs C disponibles (par exemple GCC et Clang), en C11 strict et warnings-as-errors.
4. Exécution différentielle : interpréteur AST = interpréteur MIR = QBE = WASM = C sur le même corpus.
5. Tests adversariaux de noms, littéraux, chaînes, débordements, divisions, CFG, phi et appels non résolus.
6. Fuzzing différentiel avec réduction des contre-exemples.
7. Vérification des propriétés de sûreté par sanitizers quand disponibles, sans confondre sanitizer et preuve formelle.

La couverture C doit être publiée par instruction MIR. Les cas non couverts sont des rejets, jamais des succès implicites.

## 8. Mesures Green & Fast

Mesurer séparément :
- lowering (partagé, hors coût propre au backend) ;
- émission MIR → C : temps, allocations, octets alloués, taille source ;
- compilation C : temps, RSS/peak memory, options et version du compilateur ;
- exécution : temps, RSS, taille binaire ;
- énergie et copies uniquement lorsqu'elles sont mesurables.

Comparer à QBE et WASM avec sémantique, corpus, matériel et protocole identiques. Rapporter médiane, dispersion et nombre de répétitions. Instrumentation hors région chronométrée. Aucun gain de performance ou de frugalité ne doit être annoncé avant mesures reproductibles.

## 9. Portage Zig → Heaven

Le bootstrap Zig doit rester mince : interface MIR en lecture seule, validation, writer borné, orchestration de compilation native. Le formatage et la logique d'émission doivent être spécifiés de manière indépendante du langage hôte. Le port Heaven doit être exécuté par une option de production et validé par différentiel contre l'émetteur Zig. Retrait du Zig uniquement après parité du corpus, des rejets, des limites de ressources et des mesures.

## 10. Jalons proposés

- C0 : contrat, matrice de couverture et audit de la commande existante.
- C1 : C11 MIR v0, constantes, arithmétique, comparaisons, CFG, phi et ret.
- C2 : validation différentielle et intégration CLI explicite.
- C3 : globals et appels utilisateur résolus.
- C4 : closures, strings et mémoire avec contrat ABI dédié.
- C5 : port de l'émetteur vers Heaven et retrait progressif du bootstrap Zig.

Aucun jalon n'est réputé livré par la seule présence de cette spécification.
