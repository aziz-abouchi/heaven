# Annexe B — Erreurs courantes

## Diagnostics de compilation structurés

Les diagnostics de compilation récents possèdent un code stable, une
plage source et, lorsqu'une action sûre est connue, une aide explicite.
Le code ne dépend pas de la langue du message : les outils peuvent donc
le reconnaître sans analyser le texte.

### `E0001` — Syntaxe non reconnue

Le parseur n'a pas reconnu une partie du fichier. Le diagnostic pointe
la plage du nœud rejeté et conseille de vérifier le premier jeton,
puis les séparateurs et délimiteurs voisins.

**Correctif** : corriger d'abord la première erreur signalée ; les erreurs
suivantes peuvent être des conséquences de la récupération du parseur.

### `E1001` — Référence à un nom non défini

Le contrôle strict a rencontré un symbole qui ne correspond à aucune
définition visible, aucun builtin reconnu ni alias d'import déclaré.
La plage source souligne le nom concerné.

**Correctif** : vérifiez son orthographe, sa déclaration et l'alias
d'import. Si le symbole provient d'une API externe, ajoutez l'import
ou la déclaration appropriée. Le contrôle strict reste opt-in et son
analyse de portée est encore simplifiée ; examinez les faux positifs
possibles avant de modifier le programme.

### `E1002` — Nombre d'arguments incorrect

La fonction appelée a une arité connue et le nombre d'arguments fourni
ne correspond pas à sa définition.

Exemple de message :

```text
src/main.hvn:18:12: error [E1002]: L'appel de 'add' fournit 1 argument(s), alors que sa définition en exige 2.
  help: Ajoutez les arguments manquants dans cet appel.
```

**Correctif** : ajoutez les arguments manquants, ou retirez les arguments
en trop. L'aide n'invente pas les valeurs à fournir : elle indique
seulement la correction structurelle certaine.

### `E0002` — Diagnostics incomplets

Heaven n'a pas pu enregistrer tous les diagnostics, faute de mémoire.
Les messages déjà collectés peuvent être incomplets.

**Correctif** : réduire la pression mémoire ou relancer dans un environnement
disposant de davantage de mémoire. Ne considérez pas un résultat partiel
comme une compilation valide.

Le transport LSP expose le code dans `Diagnostic.code` et l'aide dans
`Diagnostic.data.help`. Les chaînes sont échappées comme du JSON ;
un guillemet ou un retour à la ligne dans un message ne doit jamais
corrompre la réponse du serveur.

Le catalogue complet et les règles de conception sont dans
`docs/spec/_diagnostics_contract.md`. Les diagnostics QTT, MIR,
capacités, concurrence et runtime doivent encore être raccordés au
même modèle : ne supposez pas que tous les messages actuels ont déjà
un code spécialisé ou une correction automatique.

Cette annexe recense les erreurs que renvoie Heaven, ce qu'elles
signifient, et comment les corriger.

## Erreurs d'evaluation


**Fiabilité des positions** : l'enregistrement des bornes source fait partie de la construction du Core. Si cette allocation échoue, le contrôle s'arrête sur l'erreur de ressource au lieu d'émettre un diagnostic situé artificiellement en `0:0`.

### `error.ArityMismatch`

Le nombre d'arguments ne correspond pas a la definition.

    (f 1 2 3)   -- f attend 2 args

**Causes** : appel avec le mauvais nombre d'args, constructeur
applique avec un arite differente, magic appele sans ses arguments.

**Correctif** : verifier `:info <nom>` ou la definition.

### `error.UnknownSymbol`

Un symbole (nom) n'est pas defini : ni dans le prelude, ni dans le
code, ni dans l'environnement.

    (foo 5)   -- foo non defini

**Causes** : typo, nom oublie, mauvais module.

**Correctif** : `:defs` pour lister les noms disponibles, ou
importer le module concerne.

### `error.TypeError`

Le type de l'argument est incompatible avec l'operation.

    1 + "hello"   -- addition entre int et string

**Causes** : arguments de types differents, comparaison
incompatible.

**Correctif** : verifier les types avec `:t <expr>`.

### `error.UnboundVariable`

Une variable liee dans une expression n'est pas dans l'environnement.

    (let x 5 (y 1))   -- y n'existe pas

**Causes** : `let` mal utilise, variable non liee, scope mal ferme.

**Correctif** : verifier les niveaux de `let`.

### `error.InvalidInput`

L'entree est mal formee (chemin, handle, bytecode).

    (io_read 9999999 0 10)   -- handle invalide

**Correctif** : verifier la source (fd, fichier, ...).

### `error.RecursionLimitExceeded`

Limite de profondeur (1000 frames par defaut) atteinte.

**Cause** : recursion non tail sans cas de base, donnees cycliques.

**Correctif** : cas de base manquant, TCO (self-tail-call).

### `error.SuspendRequested`

Safepoint : budget de reductions epuise. Interne (utilise par
`evalWithBudget`).

## Panics (bugs de l'interpreteur)

Si vous voyez un panic, c'est un bug de Heaven, pas de votre code.

### `integer overflow` sur `depth -= 1`

Sur `)` orpheline. Corrige en 2026-10-07 par guard `if (depth > 0)`.

### `poison Id at evaluate entry`

`0xAAAAAAAA` a ete passe comme Id. Bug interne.

## Erreurs du runner de test

### `'==' manquant`

Le runner de test exige un operateur `==` explicite dans le body.

    test "x": 3 > 0              -- ✗ '==' manquant
    test "x": 3 > 0 == true      -- ✓

### `':' manquant apres le nom`

Format attendu : `test "nom": expr`. Deux-points **colle** au nom.

    test "foo" : expr   -- ✗ (espace avant ':')
    test "foo": expr    -- ✓

### `operateur '==' manquant`

Identique a `'==' manquant`, message different.

## Quirks du parser

### `-100` tokenise en `-` + `100`

Les litteraux negatifs doivent s'ecrire `(- 0 100)`, pas `-100`.

    (raw_syscall 257 -100 0 0 0 0 0)   -- ✗
    (raw_syscall 257 (- 0 100) 0 0 0 0 0)   -- ✓

### `/` dans les chemins

`"/tmp/foo.txt"` en clair est lu comme `(/ (/ " tmp) foo.txt")`.

**Correctif** : utiliser un chemin relatif (`"foo.txt"`) ou quoter
le chemin (`(quote "/tmp/foo.txt")`).

### `(let x "string" x)` -- **corrige 2026-10-23**

`(let x "a" x)` retourne `"a"`. Fix `let-in-if` (commit `1672ce8`)
corrigeait le parseur natif. Plus de contournement necessaire.

### Préfixes réservés (BUG corrigé 2026-10-19)

Toute ligne commençant par `help`, `stats`, `theorems`, `rules`
(minuscule, sans espace) était traitée comme **commande REPL** et
non évaluée. Donc `helper _ = 42` silencieusement skippé.

**Corrigé** : match exact (`help`) ou préfixe avec espace
(`help ...`). Les fonctions `helper`, `statistics`, `rules_engine`
marchent maintenant.

**Noms encore réservés** (à éviter en début de ligne) : `type `,
`green ` (avec espace), `let ` (début de def), `import `,
`class `, `instance `, `sig `, `module `, `strict `, `theorem `,
`prove `, `skill `, `export `, `meta `.

### `let` chainé (B3, partiellement fixé 2026-10-19)

`let a = 1 in let b = 2 in body` **ne marchait pas** avant le
2026-10-19 (body brut non reconverti, AST non évalué).

**Fixé** : `heaven run script.hvn` avec let-chain 2-3 niveaux
(`66f0b32`, `normalizeLetChain`).

**Corriges 2026-10-23** (commit `1672ce8`, `parseLetExpr` fixe) :
- `.hvn` helper `f _ = let a = 1 in let b = 2 in a + b` -> `3` OK.
- **Pattern `_` dans une def** : `helper _ = 42` puis `(helper 0)`
  -> `42` OK.
- `let ... in` multi-lignes : OK.

**Toujours casse** :
- `let` en argument de S-expr : `(+ (let a 1 in a) (let b 2 in b))`
  -> expression brute, non evaluee.

Voir `docs/spec/_let_chain_bug.md` pour l'historique complet.

    read_all u =
      let fd = io_open "f" in     -- ✗ multi-lignes
      ...

    read_all u = (let fd (io_open "f") (io_read fd buf 16))   -- ✓

## Voir aussi

- `docs/spec/_syntax_gaps.md` : liste detaillee des gaps parser.
- `docs/DECISIONS.md` : decisions structurantes.

### `string_eq` en condition d'`if` dans helper local — SIGSEGV

Tout `if (string_eq a b) then ... else ...` dans un helper local
crashe par SIGSEGV (2026-10-19). Idem `S.string_eq` importé
qualifié, et `string_ends_with` en condition.

    f p = if (string_eq p "/") then "a" else "b"    -- ✗ SIGSEGV

**Workaround** : `==` infixe.

    f p = if p == "/" then "a" else "b"            -- ✓

**Autres contraintes parser** (mêmes symptômes) :
- `let` chain ≥ 3 niveaux dans helper → valeur fausse silencieuse.
- `let` chain 2 max.
- Helpers ordonnés (définition avant usage, pas de forward ref).

Voir `docs/spec/_http_fullstack_plan.md` section "E4-D2bis" pour
le diagnostic chirurgical complet.

### Mots reserves (collisions silencieuses)

Les identifiants suivants sont interceptes par le parser avant l'eval
de vos definitions. Une fonction du meme nom ne sera **jamais appelee**
(silencieusement) :

- `data`, `sig`, `theorem`, `prove`, `skill`, `module`, `import`,
  `strict`, `export`, `class`, `instance` : declarations.
- `type`, `green`, `help`, `stats`, `theorems`, `rules` : commandes REPL
  (mais match exact, donc `helper` marche depuis le fix 2026-10-19).
- `query` : pipeline kanren (heaven_expr.zig:1261). `query foo bar`
  ajoute une requete au KB, n'appelle pas votre fonction.
- `fact` : pipeline kanren. `fact 0 = 1` ajoute un fait, n'appelle pas
  votre fonction.
- `perform`, `handle`, `handle_rec`, `resume`, `yield` : effets.
- `let`, `if`, `then`, `else`, `in` : mots-cles.

**Workaround** : prefixer. `kb_query`, `my_fact`, `do_help`, etc.
Voir `stdlib/ontology.hvn` (prefixe `kb_`) et `04-recursion.md`
(`fac` au lieu de `fact`).

### Magics non re-exportes par `import ... as X`

`import "stdlib/effects.hvn" as E` rend accessibles les **defs**
`.hvn` (ex. `E.resume`), mais PAS les **magics** globaux
(`handle_rec`, `perform`, `yield`, `@prompt`, `@throw`, `@tls_*`,
`@net_*`, `@char_string`, `@store_*`...). Ces magics s'appellent
sans prefixe.

    import "stdlib/effects.hvn" as E
    test "ok":
      (handle_rec (lambda s -> ...) (lambda v k -> (E.resume k v)) 0) == 0

- `handle_rec` : magic global, pas de prefixe.
- `perform` : magic global, pas de prefixe.
- `E.resume` : def `.hvn`, prefixe obligatoire.

Symptome : `E.handle_rec` retourne l'AST brut (non evalue).
