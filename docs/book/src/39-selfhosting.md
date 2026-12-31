# Bootstrap Heaven-native — une preuve de concept, pas le compilateur

> **Clarification éditoriale au 2026-12-31 (contenu technique historique : 2026-12-03).** `bin/heaven.hvn` → ELF x86_64 produit par
> QBE, exécuté nativement, **zéro Zig au runtime de ce binaire minimal**.
> Cela ne signifie ni que le compilateur Heaven est auto-hébergé, ni que le
> build/test est indépendant de Zig : le parseur du pipeline ci-dessous est
> encore Zig et la CI utilise toujours Zig pour les builds natif/WASM.
> Voir [la feuille de route d'indépendance Zig](../../spec/_zig_independence_roadmap.md)
> et l'annexe G (G.25 → G.34) pour les limites et pièges rencontrés.

![Contrat du dump S-expression canonique](images/39-sexpr-dump.svg)

## Thin Bridge MIR → Heaven → QBE — chantier en cours (PR #1068)

La PR [#1068](https://github.com/aziz-abouchi/heaven/pull/1068) travaille une étape différente de la preuve de concept ci-dessus : le MIR construit par le compilateur hôte est converti en AST Heaven, puis l'émetteur `.hvn` doit produire le QBE IL.

**Statut sur la branche de la PR au 2026-12-31 :** le test `Thin Bridge E2E: MIR to QBE via Heaven emitter` a révélé `error.ArityMismatch`. L'inspection a identifié `mkMirFn` : `MirFn` attend trois champs, mais l'ancien helper n'en passait qu'un ; les champs `String` étaient aussi construits comme symboles. Le commit `eb817da3` corrige ces deux points et utilise l'égalité structurelle du Store. Le test doit encore être exécuté ; le contrôle strict des arités ne doit pas être contourné.

Le dernier run CI observé sur le commit `1661eca` échoue à la compilation `wasm32-freestanding` avant les tests. Le correctif de compilation conditionnelle des diagnostics (`b12d77d`) puis le correctif du pont (`eb817da3`) n'ont pas encore de résultat CI confirmé sur le HEAD actuel.

Cette étape ne signifie donc **ni que le backend QBE est désormais émis par Heaven de bout en bout, ni que Heaven est selfhost**. Les critères de validation, les invariants et les étapes vers le bootstrap reproductible sont détaillés dans la [spécification Thin Bridge](../../spec/_thin_bridge_mir_qbe.md).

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
