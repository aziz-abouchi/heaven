# Démarrer avec Heaven

Écrire un programme, l'exécuter, le compiler en natif.

## 1. Construire

    zig build -Dnetwork=false        # Zig 0.15.2 ; produit zig-out/bin/heaven

## 2. Exécuter

Un programme est un fichier `.hvn` : des définitions, puis une expression finale dont
la valeur est le résultat.

    sum nil = 0
    sum (cons h t) = h + sum t
    (sum (cons 1 (cons 2 (cons 3 nil))))

| Commande | Rôle |
|---|---|
| `heaven run f.hvn` | interpréteur de référence (AST) |
| `heaven run-mir f.hvn` | interpréteur MIR (chemin utilisé par les backends) |
| `heaven compile-qbe f.hvn -o prog` | exécutable natif (Linux x86-64, autres cibles via `--target`) |
| `heaven compile-wasm f.hvn -o f.wat` | WebAssembly |
| `heaven cost-run f.hvn` | coût abstrait : instructions (T), allocation (A), profondeur (D) |

Le même programme doit donner le même résultat partout ; c'est ce que vérifie
`bash tests/diff/run.sh`. Des exemples exécutables sont dans `examples/native/`.

## 3. Afficher du texte

`import stdio` fournit `puts`, `putsln`, `put_int`, `putln_int`, `eputs`, `eputsln`
(appels système `write`, Linux x86-64). Enchaîner les effets avec `seq`.

    import stdio
    loop i n = if (i > n) 0 (seq (putln_int (i * i)) (loop (i + 1) n))
    seq (putsln "Carres :") (loop 1 5)

L'effet `print` (`core/io.hvn`) n'existe que dans l'interpréteur ; il n'est pas compilé en natif.

## 4. Égalité : ce qui est accepté en natif

Le MIR ne connaît pas les types des valeurs. Comparer deux chaînes ou deux valeurs
structurées par adresse donnerait un résultat faux sans erreur. Il refuse donc `==`, `=`,
`!=` et `eq` entre deux valeurs de type inconnu.

| Écriture | Natif |
|---|---|
| `n == 0`, `(i + 1) == n`, `x == Red` (un opérande est un littéral, un calcul ou un constructeur sans argument) | accepté |
| `(int_eq a b)` : entiers, garantis par le programmeur | accepté |
| `(str_eq a b)` : contenu de deux chaînes | accepté |
| `a == b` avec deux variables de type inconnu | refusé, avec un message d'aide |

`HEAVEN_EQ_AS_INT=1` force la comparaison d'entiers pour ces cas, à vos risques :
elle est fausse si les valeurs sont des chaînes ou des types algébriques.
`core/std/hashmap.hvn` (clés entières) utilise `int_eq`.

## 5. Limites connues

- `elem`, `nub`, `lookup` de `core/std/list.hvn` comparent des éléments de type quelconque :
  ils ne compilent pas en natif avant l'inférence de types des valeurs.
- La lecture de fichiers n'a pas encore d'équivalent natif ; `@argv` fonctionne.
- Le MIR n'élimine pas l'appel terminal placé sous un `if` : une récursion très profonde
  consomme la pile de l'interpréteur MIR (les exécutables natifs la transforment en boucle).
- `tests/test_lsp.hvn` fait planter l'interpréteur MIR (un entier supérieur à 4096 est pris
  pour un pointeur de chaîne).
