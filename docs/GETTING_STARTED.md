# Démarrer avec Heaven

Ce guide permet de suivre le premier cycle de développement : écrire un fichier
`.hvn`, l'exécuter, l'abaisser en MIR, puis produire un exécutable natif avec QBE.

**État au 30 décembre 2026 :** le compilateur de ce dépôt est encore construit
avec Zig 0.15.2. La commande `compile-qbe` produit un binaire natif en s'appuyant
sur QBE et le compilateur système `cc`. L'indépendance vis-à-vis de Zig est un
objectif distinct, non atteint.

## 1. Prérequis

Environnement de développement Linux ou macOS :

- Zig 0.15.2 ;
- Bash, Git, Python 3, `curl`, `tar`, `make` ;
- compilateur C système accessible sous le nom `cc` ;
- accès réseau pour récupérer les dépendances épinglées du bootstrap.

Le dossier `vendor/` est ignoré par Git et vide dans un clone neuf.
Le script `build.sh` prépare les dépendances requises (dont Tree-sitter,
TCC et QBE), construit le compilateur, construit aussi l'artefact WASM par
défaut et lance les tests. C'est le bootstrap complet du dépôt, pas encore
un installateur minimal.

## 2. Construire le compilateur

Depuis un terminal :

```sh
git clone https://github.com/aziz-abouchi/heaven.git
cd heaven
zig version
# Vérifier que la version est 0.15.2
bash build.sh
```

Le binaire est produit dans `zig-out/bin/heaven`.

Pour éviter la construction de l'artefact WASM pendant cette première prise
en main :

```sh
HEAVEN_NO_WASM=1 bash build.sh
```

Le script construit également le binaire natif et lance `zig build test`.
Ne pas lancer plusieurs constructions simultanément dans le même clone :
elles partagent `zig-out/`, `.zig-cache/` et les répertoires temporaires.

## 3. Écrire un programme

Le parcours de départ utilise les équations et le pattern matching. Le fichier
`examples/fib.hvn` contient :

```heaven
fib 0 = 0
fib 1 = 1
fib n = fib (n - 1) + fib (n - 2)

fib 25
```

Les clauses sont ordonnées : les cas de base sont placés avant le cas général.
Le dernier terme du fichier est l'expression évaluée.

## 4. Exécuter avec les moteurs disponibles

Depuis la racine du dépôt :

```sh
./zig-out/bin/heaven run examples/fib.hvn
./zig-out/bin/heaven run-mir examples/fib.hvn
```

- `run` utilise encore l'évaluateur AST historique sur `main` ; sur cette
  fixture `fib 25`, il échoue actuellement avec `RecursionLimitExceeded`.
- `run-mir` abaisse le programme en MIR et l'exécute avec l'interpréteur MIR ;
  il renvoie `75025`.
- Ces chemins ne sont pas équivalents. La migration de la commande `run`
  vers MIR est suivie dans la [PR #967](https://github.com/aziz-abouchi/heaven/pull/967),
  qui n'est pas encore intégrée à ce snapshot.

Pour exécuter Fibonacci avec le moteur actuellement fonctionnel, utiliser
`run-mir`. Ne pas interpréter un échec AST comme un échec du programme MIR.

## 5. Compiler et exécuter en natif

Le backend MIR/QBE ne compile pas encore toutes les formes du langage,
mais il accepte directement la fixture à équations `examples/fib.hvn` :

```sh
./zig-out/bin/heaven compile-qbe examples/fib.hvn -o ./fib
./fib
```

Résultat observé : `75025`. Cela valide ce cas précis, pas toutes les
fonctions à clauses, gardes ou patterns. `examples/fib_qbe.hvn` reste un
exemple alternatif à base de `if`, mais n'est pas nécessaire pour Fibonacci.

La commande compile la dernière expression non vide du fichier : parse,
construction Core, lowering MIR, émission QBE IL, puis invocation de QBE et
du compilateur C système `cc`. Ce parcours natif est distinct du premier
exemple pédagogique ; il ne définit pas la syntaxe recommandée du langage.

## 6. Mesurer

```sh
./zig-out/bin/heaven bench-qbe examples/fib.hvn 10
./zig-out/bin/heaven cost-run examples/fib.hvn
```

- `bench-qbe` compile puis mesure plusieurs exécutions du binaire natif.
- `cost-run` exécute le MIR et rapporte les instructions MIR, allocations
  abstraites et profondeur de pile pour cette exécution.

Le coût abstrait MIR n'est ni un décompte exact des instructions CPU ni une
mesure énergétique physique. Les mesures de benchmark doivent préciser
la machine, le nombre d'itérations et le backend.

## 7. Afficher du texte et utiliser les effets

Pour les programmes natifs Linux x86-64, `import stdio` fournit notamment
`puts`, `putsln`, `put_int`, `putln_int`, `eputs` et `eputsln`
(appels système `write`). Les effets peuvent être enchaînés avec `seq`.

```heaven
import stdio
loop i n = if (i > n) 0 (seq (putln_int (i * i)) (loop (i + 1) n))
seq (putsln "Carres :") (loop 1 5)
```

L'effet interprété `print` de `core/io.hvn` n'est pas automatiquement
compilé en natif. Pour le natif, utiliser les fonctions de `stdio` dont
le support est documenté.

## 8. Limites actuelles du backend MIR/QBE

Le langage Heaven et le sous-ensemble compilable par MIR/QBE ne sont pas
encore équivalents. Le contrat MIR reste principalement fondé sur des
valeurs `i64` et certaines constructions sont refusées explicitement.

Exemples de limites documentées :

- les constructeurs `data` et le pattern matching ne sont pas encore pris
  en charge par le backend MIR ;
- les fonctions à gardes ou motifs ne sont compilables que pour les formes
  reconnues par `multiClauseEligible` et `desugarClauses` ;
- les fonctions mélangeant plusieurs arités restent hors du sous-ensemble ;
- comparer deux valeurs de type inconnu est refusé : le MIR ne connaît pas
  encore leur type et ne doit pas comparer par adresse des chaînes ou structures ;
- certaines closures échappantes et certains appels indirects restent limités ;
- la lecture de fichiers n'a pas encore d'équivalent natif général.

Pour les égalités, utiliser `int_eq` lorsque les deux valeurs sont garanties
entières et `str_eq` pour comparer le contenu de chaînes. Ne pas activer
`HEAVEN_EQ_AS_INT=1` sans garantir le type entier des deux opérandes.

Un rejet `UnsupportedExpr` ou `UnsupportedCall` signifie que la forme est
hors du contrat de ce backend. Ce n'est pas une compilation réussie et le
compilateur ne doit pas produire un résultat fictif.

## 9. Cycle de travail conseillé

1. Modifier un fichier `.hvn`.
2. L'exécuter avec `run-mir` (moteur canonique visé ; `run` reste AST sur ce snapshot).
3. Comparer avec `run` uniquement pour diagnostiquer les écarts AST/MIR.
4. Le compiler avec `compile-qbe` si la forme appartient au sous-ensemble QBE.
5. Comparer les résultats et ajouter une fixture de régression si un écart apparaît.

Pour vérifier le corpus différentiel :

```sh
bash tests/diff/run.sh
```

Références : `docs/BACKENDS.md`, `docs/MIR_CONTRACT.md`,
`docs/STATUS.md`, `docs/spec/_selfhosting_roadmap.md` et
`docs/spec/_zig_independence_roadmap.md`.
