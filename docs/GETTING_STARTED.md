# Démarrer avec Heaven

Ce guide permet de suivre le premier cycle de développement : écrire un fichier
`.hvn`, l'exécuter, l'abaisser en MIR, puis produire un exécutable natif avec QBE.

**État au 24 décembre 2026 :** le compilateur de ce dépôt est encore construit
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

Créer `fib.hvn` :

```heaven
fn fib(n) = (if (< n 2) n (+ (fib (- n 1)) (fib (- n 2))))

(fib 25)
```

Le même exemple est versionné dans `examples/fib.hvn`.

Un fichier compilable contient les définitions nécessaires, puis une
expression finale. Cette dernière devient le corps du programme natif.

## 4. Exécuter avec les moteurs disponibles

Depuis la racine du dépôt :

```sh
./zig-out/bin/heaven run examples/fib.hvn
./zig-out/bin/heaven run-mir examples/fib.hvn
```

- `run` utilise l'interpréteur AST de référence.
- `run-mir` abaisse le programme en MIR et l'exécute avec l'interpréteur MIR.
- Ces deux commandes utilisent des moteurs distincts. Leur comparaison est
  couverte par `tests/diff/run.sh` sur le corpus de régression.

Résultat attendu pour cet exemple : `75025`.

## 5. Compiler et exécuter en natif

```sh
./zig-out/bin/heaven compile-qbe examples/fib.hvn -o ./fib
./fib
```

Résultat attendu : `75025`.

La commande compile la dernière expression non vide du fichier :

1. parse les déclarations et l'expression ;
2. construit l'expression Core ;
3. abaisse en MIR ;
4. émet du QBE IL ;
5. invoque QBE, puis `cc` pour produire le binaire natif.

Le chemin natif dépend donc encore de QBE et du compilateur C système.
Sur Linux x86-64, le binaire produit est natif pour la machine courante.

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
2. L'exécuter avec `run`.
3. Le passer avec `run-mir`.
4. Le compiler avec `compile-qbe`.
5. Comparer les résultats et ajouter une fixture de régression si un écart apparaît.

Pour vérifier le corpus différentiel :

```sh
bash tests/diff/run.sh
```

Références : `docs/BACKENDS.md`, `docs/MIR_CONTRACT.md`,
`docs/STATUS.md`, `docs/spec/_selfhosting_roadmap.md` et
`docs/spec/_zig_independence_roadmap.md`.
