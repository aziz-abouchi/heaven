# Variables d'environnement

**Mise a jour** : 2026-12-30  
**Portee** : variables effectivement lues par le code ou les scripts du depot sur `main` a cette date.  
**Statut** : inventaire initial audite ; les options experimentales et les limites de portabilite sont signalees explicitement.

Ce document est la reference utilisateur pour configurer Heaven. Une variable n'est pas une option publique simplement parce que son nom apparait dans un ancien commentaire : chaque entree ci-dessous indique le composant qui la lit et la regle exacte appliquee. Les variables de build, du binaire, des tests et du navigateur ont des portees differentes.

## Conventions de lecture

Les tests de valeur ne sont pas uniformes dans le code historique :

- **Active si non vide et differente de `0`** : `1`, `true`, `yes` activent ; valeur vide et `0` desactivent.
- **Active si presente** : meme une valeur vide active l'option.
- **Exactement `1`** : seule la chaine `1` active l'option.
- **Chemin/liste** : la valeur est interpretee comme un chemin ou une liste, pas comme un booleen.

Ne supposez donc pas que toutes les variables `HEAVEN_*` acceptent les memes valeurs. Les variables non reconnues sont ignorees par les composants qui ne les lisent pas. Les valeurs sensibles (secrets, jetons) ne doivent jamais etre placees dans les variables de diagnostic ni imprimees dans les logs.

## Variables du binaire Heaven

| Variable | Valeur par defaut | Valeurs / regle | Effet et portee | Statut |
|---|---|---|---|---|
| `HEAVEN_DEBUG` | Desactivee | Non vide et differente de `0` | Active `platform.dbg` et les traces conditionnelles partagees par le runtime, le parseur et MIR. Une valeur vide ne l'active pas. | Supportee, diagnostic |
| `HEAVEN_DEBUG_ARGS` | Desactivee | Presence, meme vide | Affiche le nombre et le contenu des arguments CLI au demarrage. Peut exposer des chemins, arguments ou donnees sensibles : ne pas activer dans un environnement partage. | Supportee, diagnostic sensible |
| `HEAVEN_DEBUG_HTTP` | Desactivee | Presence, meme vide | Active quelques traces HTTP dans le routage serveur. Ce n'est pas un niveau de logs HTTP complet. | Supportee, diagnostic |
| `HEAVEN_NO_LEAK_CHECK` | Controle GPA actif en Debug | Non vide et differente de `0` | Desactive le controle final de fuites du GeneralPurposeAllocator dans le binaire principal. En Debug, cela reduit le diagnostic memoire ; n'en faites pas un reglage de production permanent. | Supportee, contournement/diagnostic |
| `HEAVEN_NO_REPL` | Auto selon TTY | Absent : REPL si stdin est un TTY foreground. `0` : force le REPL, meme sans TTY. Toute autre valeur non vide : force le mode serveur sans REPL. | Selectionne le mode interactif ou serveur au demarrage. Utile pour scripts, services et tests. | Supportee |
| `HEAVEN_NO_STD_FNS` | Fonctions standard precompilees | Non vide et differente de `0` | Empeche le precompilateur MIR de parcourir les fonctions utilisateur atteignables du prelude/stdlib ; les closures de la racine restent levees. | Avancee, diagnostique |
| `HEAVEN_SCC_FUSION` | Desactivee | Non vide et differente de `0` | Active la fusion MIR des SCC terminales dans les chemins de lowering concernes. Option experimentale : ne pas l'activer globalement sans tests differentiels et mesures. | Experimentale, opt-in |
| `HEAVEN_SCC_DUMP` | Desactivee | Presence, meme vide | Affiche sur stderr les paires de fonctions detectees par l'analyse SCC du backend QBE. Diagnostic interne, sans effet sur la semantique attendue. | Diagnostic |
| `HEAVEN_NO_LIBC` | Desactivee | Presence, meme vide | Selectionne le chemin de generation QBE freestanding sans libc lors de `compile-qbe`. Les contraintes de boucle et d'ABI de ce mode restent celles du backend freestanding. | Avancee, cible limitee |
| `HEAVEN_PATH` | Aucun repertoire additionnel | Liste de repertoires separes par `:` | Etend la resolution des imports apres le chemin absolu et le repertoire courant. Les entrees vides sont ignorees. | Supportee ; limite Windows ci-dessous |

### Exemples

Activer les traces et les desactiver :

```sh
HEAVEN_DEBUG=1 ./zig-out/bin/heaven run examples/fib.hvn
HEAVEN_DEBUG=0 ./zig-out/bin/heaven run examples/fib.hvn
```

Lancer Heaven sans REPL (service ou commande en arriere-plan) :

```sh
HEAVEN_NO_REPL=1 ./zig-out/bin/heaven --http-serve 8080
```

Forcer le REPL depuis un pipe, par exemple pour un script de test :

```sh
printf '1 + 2\n' | HEAVEN_NO_REPL=0 ./zig-out/bin/heaven repl
```

Ajouter un repertoire d'imports :

```sh
HEAVEN_PATH="./modules:$HOME/heaven-modules" ./zig-out/bin/heaven run app.hvn
```

Activer la fusion SCC uniquement pour une experience mesuree :

```sh
HEAVEN_SCC_FUSION=1 ./zig-out/bin/heaven run-mir examples/fib.hvn
```

## Variables des scripts et du build

Ces variables ne configurent pas le binaire en general ; elles modifient le comportement du script qui les lit.

| Variable | Valeur par defaut | Valeurs / regle | Effet et portee | Statut |
|---|---|---|---|---|
| `HEAVEN_NO_WASM` | WASM construit | Exactement `1` | Dans `build.sh`, saute la construction de `wasm32-freestanding` et la copie des artefacts WASM publics. Le flag sert a accelerer certains builds ; il n'est plus requis comme contournement CI. | Supportee, build |
| `HEAVEN_NO_LEAK_CHECK` | `1` dans `build.sh` et `scripts/smoke.sh` si non definie | Ces scripts exportent `1` par defaut ; `0` restaure le controle GPA du binaire principal | Le comportement depend du script : lancer directement le binaire sans ces scripts conserve le defaut du code principal (controle GPA en Debug). | Supportee, build/tests |

Exemples :

```sh
HEAVEN_NO_WASM=1 bash build.sh
HEAVEN_NO_LEAK_CHECK=0 bash build.sh
```

## Limites de portabilite et securite

- **Windows et `HEAVEN_PATH`** : le code actuel separe les entrees avec le caractere `:` sur toutes les plateformes. Cela entre en conflit avec les chemins Windows de type `C:\...\modules`. Sur Windows, preferer pour l'instant les imports relatifs/absolus ; la resolution multi-repertoires doit etre corrigee pour utiliser le separateur natif avant d'etre consideree portable.
- **WASM freestanding et WASI Preview 1** : l'implementation plateforme actuelle peut retourner `null` pour `getenv`. Ne supposez pas que les variables du processus hote sont accessibles depuis un module WASM.
- **Debug** : `HEAVEN_DEBUG_ARGS` imprime les arguments CLI. Ne pas y passer de secret lorsque cette option est activee.
- **Options experimentales** : `HEAVEN_SCC_FUSION` et `HEAVEN_NO_STD_FNS` sont des commandes d'implementation, pas des garanties de compatibilite. Reproduisez les tests et relevez les flags dans les benchmarks.
- **Environnements reproductibles** : une variable non declaree peut modifier le build ou les tests. Les futurs profils de build hermetiques doivent enumerer les variables autorisees et enregistrer leurs valeurs effectives sans divulguer les secrets.

## Variables en cours de developpement (non disponibles sur `main`)

La PR [#913](https://github.com/aziz-abouchi/heaven/pull/913) propose `HEAVEN_VALIDATE_MIR_SSA=1` pour activer opt-in le validateur SSA/dominance pendant le lowering MIR. Tant que cette PR n'est pas fusionnee et que ses tests ne sont pas verts, cette variable n'est **pas** une option disponible de la branche `main`. Elle ne declenche aucune optimisation MIR.

La PR [#912](https://github.com/aziz-abouchi/heaven/pull/912) propose egalement `HEAVEN_MIR_CONST_FOLD=1` pour activer une passe experimentale de constant folding certifie, limitee au bloc MIR courant. Elle reste opt-in et ne doit pas etre consideree comme disponible sur `main` avant fusion et validation de ses tests differentiels. Aucun gain de performance n'est presume.

## Variables de navigateur (hors environnement du processus)

`window.HEAVEN_VFS_DEBUG` est un commutateur global JavaScript lu par le VFS du navigateur. Il s'active lorsque sa valeur est truthy et affiche des traces de lecture VFS dans la console du navigateur. Ce n'est **pas** une variable d'environnement du processus Heaven ; elle doit etre configuree dans le contexte de la page Web et n'est pas transmise au binaire natif.

Les options de compilation Zig (`-Dtarget`, `-Doptimize`, etc.) sont egalement des parametres de build, pas des variables d'environnement.

## Maintenance de cet inventaire

Lorsqu'une variable est ajoutee, modifiee ou retiree :

1. mettre a jour cette reference dans le meme changement que le code ;
2. preciser la regle de parsing (presence, non-vide, booleen strict, valeur enumeree, chemin) et le defaut ;
3. ajouter un test du comportement absent/vide/`0`/valeur valide lorsque c'est pertinent ;
4. indiquer la portee (binaire, build, tests, navigateur, cible) et les consequences de securite ;
5. ne jamais documenter un nom sur la seule base d'un commentaire ou d'une ancienne issue.

Une verification automatique de coherence code/documentation est a ajouter : extraire les lectures de variables depuis les sources Zig et scripts, comparer au registre, et signaler les variables non documentees ainsi que les entrees obsoletes. Le scan devra eviter les faux positifs sur les noms de macros C, les variables du navigateur et les exemples historiques.
