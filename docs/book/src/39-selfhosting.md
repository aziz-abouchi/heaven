# Self-hosting — de Zig à Heaven

> **État documentaire révisé au 2026-12-03.** `bin/heaven.hvn` → ELF x86_64 produit par
> QBE, exécuté nativement, **zéro Zig au runtime**. Voir annexe G
> (G.25 → G.34) pour les 11 pièges rencontrés.

![Contrat du dump S-expression canonique](images/39-sexpr-dump.svg)

## Pipeline selfhost

![Pipeline selfhost](images/39-selfhost-pipeline.svg)

    bin/heaven.hvn
      -> parse.Parser.parseSExpr    (Zig, amorçage)
      -> store.lowerRec             (Core -> MIR)
      -> mir_qbe.emitQbe            (MIR -> QBE SSA)
      -> qbe-1.2 (vendor)           (SSA -> asm x86_64)
      -> cc -lc                     (asm -> ELF)

`heaven compile-qbe bin/heaven.hvn -o bin/heaven-natif` produit un
ELF 18 Ko, dynamiquement linké à glibc.

## Matrice : ce qui marche

![Matrice selfhost](images/39-matrices.svg)

| Composant | État | Tag |
|---|---|---|
| ELF natif produit par QBE | OK | `selfhost-v0` |
| Exit code = valeur | OK | `selfhost-v0.1` |
| Strings littérales (`const_str`) | OK | `selfhost-str-v0` |
| `@puts`, `@printf`, `@getenv` | OK | `selfhost-puts-v0.1` |
| Strings avec espaces (G.30) | OK | `selfhost-strings-space-v0` |
| `@argv N` (ABI SysV) | OK | `selfhost-argv-v0` |
| Dispatch CLI via `@strcmp` | OK | `selfhost-dispatch-v0` |
| WASI build débloqué | OK | `wasm-wasi-v1` |
| Multi-clauses MIR (sous-ensemble de motifs) | Partiel | G.25 |
| `@argv` dans une fn user (QBE) | Correctif présent | G.33 |
| `@strcmp` avec chaîne littérale dans une fn user (QBE) | Correctif présent | G.34 |
| Self-hosting WASM complet | Non validé ; build WASI distinct | — |
| `heaven_eval.hvn` complet | Non démontré | — |

## ABI SysV : wrapper `$main`

![ABI SysV](images/39-abi-sysv.svg)

Le wrapper `$main` émise par `emitQbeLoop` :

```qbe
export function l $main(l %argc, l %argv) {
@start
    storel %argv, $heaven_argv
    %r =l call $heaven_main()
    %r2 =l call $printf(l $fmt, l %r)
    ret %r
}
data $fmt = { b "%ld\n", b 0 }
data $heaven_argv = { l 0 }
```

- `argc` en `%edi`, `argv` en `%rsi` (SysV AMD64).
- Retour dans `%eax` (glibc lit `eax & 0xFFFFFFFF`).
- Si `@argv` inutilisé, wrapper `l $main()` sans args.

## Dispatch CLI via `@strcmp`

![Dispatch strcmp](images/39-dispatch-strcmp.svg)

```hvn
-- bin/heaven.hvn V0.6
main = (if ((@strcmp (@argv 1) "version") == 0) 1
        (if ((@strcmp (@argv 1) "help") == 0) 2 0))
```

```bash
./bin/heaven-natif version   # exit 1
./bin/heaven-natif help      # exit 2
./bin/heaven-natif foo       # exit 0
```

`@strcmp` = `extern_call strcmp(a, b)` → glibc link direct.
Multi-clauses (G.25) contournées par cascade `if`.

## Pièges historiques et état actuel

| Piège | État actuel |
|---|---|
| **G.25** | Multi-clauses MIR partiel : sous-ensemble de motifs seulement |
| **G.31** | Ancien contournement du pool de chaînes ; migration vers la racine présente |
| **G.32** | ABI SysV : wrapper `$main` avec arguments selon l'usage de `@argv` |
| **G.32-bis** | `@strcmp` disponible |
| **G.33** | Correctif QBE présent ; validation runtime à compléter |
| **G.34** | Correctif QBE présent ; validation runtime à compléter |

Les détails et les limites sont documentés dans [l'annexe G](G-pieges.md).

## Roadmap selfhost

| Étape | Statut | Effort |
|---|---|---|
| 1. ELF natif + strings + puts | OK | fait |
| 2. `@argv` + dispatch `@strcmp` | OK | fait |
| 3. G.33 `@argv` fn user (QBE) | Correctif présent | validation runtime |
| 4. G.34 `@strcmp` fn user (QBE) | Correctif présent | validation runtime |
| 5. Multi-clauses MIR : élargir motifs et couverture | Partiel | à préciser |
| 6. WASM selfhost (`mir_wat`) | Non validé | effort non estimé |
| 7. `heaven_eval.hvn` : définir et valider sa couverture fonctionnelle | Non démontré | non estimé |
| 8. `bin/heaven.hvn` V1.0 (vrai dispatch) | TODO | après 5 |

**Après #8** : parallélisme, OTP, HKT, HoTT sécrivent
## Voir aussi

- [Backend QBE](34-backend-qbe.md) — `const_str`, `@argv`, wrapper
- [Backend WASM](35-backend-wasm.md) — WASI build débloqué
- [Annexe G](G-pieges.md) — G.25 → G.34
- [Spec selfhosting](../../spec/_selfhosting_roadmap.md) — roadmap détaillée

## Fermetures 2026-11-02

| Piège | Statut | Fix |
|---|---|---|
| G.37 | **RESOLU** | `parse_top ... TNil` → `parse_one` (bare symbols) |
| G.39 | **RESOLU** | Était `[16]`, pas le host parser |
| G.38 | PARTIEL | `λ`/`fn` OK, `let` (host eval) ~1 session |


---

## État B0 — 2026-12-24 (snapshot courant)

La commande `heaven dump-sexpr <file>` est rétablie dans `src/commands/dump_sexpr.zig` sur la branche de restauration.

Périmètre du patch :
- lecture de statements avec le splitter existant ;
- parsing des expressions de surface et des S-expressions explicites ;
- formatage exclusivement par `sexpr_dump.formatId` ;
- préparation intégrale de la sortie avant écriture sur stdout ;
- rejet explicite des déclarations et des nœuds Core non pris en charge, avec fichier et numéro de statement ;
- `--diag` refusé explicitement jusqu'à ce qu'un format diagnostic séparé soit implémenté.

Le script `tests/dump_sexpr_cli.sh` couvre littéral, application, lambda, bind, wildcard, échappement de chaîne, syntaxe invalide, déclaration non supportée, absence de sortie partielle et refus de `--diag`. La CI doit encore confirmer ce lot.

**Ce snapshot ne ferme pas B0 à lui seul.** B0.2 (complétude sémantique) et B0.3 (diagnostic) restent distincts. Le dump actuel est un contrat d'interchange pour le sous-ensemble d'expressions Core représentables, pas un sérialiseur complet de modules Heaven.


## Sortie du test runner et portabilité des terminaux

Le test runner applique désormais une conversion de présentation dédiée : les marqueurs de statut sont `[PASS]`, `[FAIL]` et `[INFO]`, les séparateurs sont ASCII, et les octets non ASCII des chemins, noms de tests et résultats sont affichés sous forme réversible `\\xHH`. Les séquences UTF-8 invalides sont donc affichables sans modifier les données sources.

Cette première tranche est implémentée dans `src/runtime/test_runner.zig` (commit `11046600cdd839e6ab61123164d07024cb657359`) et couverte par un test unitaire. Elle ne prouve pas que toutes les commandes et tous les serveurs respectent déjà le contrat ASCII ; l'audit global reste ouvert dans [#873](https://github.com/aziz-abouchi/heaven/issues/873). La règle est de préserver UTF-8 dans le langage et les protocoles, et de n'échapper que la couche terminal.
