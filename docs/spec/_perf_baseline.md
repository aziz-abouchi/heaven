# Perf baseline — Heaven

Mesures datées pour détecter les régressions.

## 2026-10-29 (machine devilHope Linux)

### Binaire
- `zig build -Doptimize=ReleaseFast` → 24 071 544 octets (24 MB, debug_info)
- Après `strip` → 9 358 136 octets (9.3 MB, stripped)
- `file` : ELF 64-bit, x86-64, dynamically linked

### Build
- **Non mesuré** (cache `.zig-cache/o` cassé par rm, build à refaire)
- Modules : 170 (`addModule` + `root_source_file`)
- Signal : > 60 s à froid = audit nécessaire

### Tests
- `heaven test tests/otp_gs_basic.hvn` (2 tests) : 1,5 s total, 1,2 ms utile
- `heaven test tests/` : **0,24 s, 0 tests lancés** — la commande n'exécute PAS les tests du dossier (no-op silencieux). **Dette.**
- Boucle `for f in tests/*.hvn` (54 invocations) : **44,9 s**
- Overhead startup : ~1,4 s par invocation (parse + imports `core/std/*`)

### Constat
- Tests batch : **n'existe pas** (no-op). La boucle 44,9 s est le vrai coût. Optimisation réelle = cache parser (session 2) ou batch mode (à implémenter).
- Overhead startup > travail utile pour 1 fichier
- Build lent = 170 modules, à auditer

## Prochaine mesure à faire

Après strip permanent + audit modules :
- Build à froid (< 60 s cible)
- Build à chaud (< 2 s cible)
- Binaire strippé (< 10 MB cible, déjà OK)


## 2026-10-29 — corrections

- `heaven test tests/` échouait avec `error: IsDir` (routing cassé).
  Fix : `test_cmd.zig` détecte dir vs file.
- `runTestDir` existe (test_runner.zig:328) mais spawn 1 subprocess
  par fichier. Vitesse : identique à la boucle shell (~45 s pour 54
  fichiers).
- **Vrai gain 10× à faire** : `runTestDir` avec engine réutilisé
  (pas de spawn par fichier). Session 2 du plan perf.


## 2026-10-29 — fixes appliqués

- `.strip = true` dans `build.zig` (createModule) : ✅
  Binaire : 24 MB → ~9 MB, permanent.
- `test_cmd.zig` : détecte dir vs file → route vers `runTestDir`.
- `runTestDir` (existant) spawn 1 subprocess par fichier → ~45 s
  pour 54 fichiers. **Pas de gain vitesse**, juste IsDir fixé.
- Vrai gain 10× = engine réutilisé (session 2, TODO).

## Pièges shell documentés

- `cmd | tail; echo "exit: $?"` → mesure `tail`, pas `cmd`.
  Toujours : `cmd > file 2>&1; CODE=$?; echo $CODE`.
- `rm -rf .zig-cache/o` casse tree-sitter (C lib non reconstruite).
  `rm -rf .zig-cache` (tout) force un rebuild propre.


## Bilan session 1 (2026-10-29)

### Livré
- `.strip = true` : 24 MB → **9.2 MB permanent** (cold build confirme)
- `test_cmd.zig` : dir vs file fixé (IsDir résolu)
- `_claims_vs_reality.md` : 15 affirmations triées ✅/⚠️/❌
- `_perf_baseline.md` : baseline mesurée, pièges documentés
- Règles perf dans `PROMPT_CONTINUITE.md`

### Mesures froides
- **Cold build (rm -rf .zig-cache) : 2m59s** ← 170 modules, à auditer
- `heaven test tests/` : 42.6 s (54 fichiers, 1 subprocess/fichier)

### Ce que la session n'a PAS livré
- Gain vitesse tests (batch spawn toujours 1/fichier)
- Cache AST incrémental (session 2)
- Audit modules 170→60-80 (session 3)

### Dette
- `runTestDir` spawn 1 subprocess/fichier — ~800 ms startup × 54
- Tests négatifs pas scannés (non-récursif, correct pour l'instant)
- Cold build 3 min = signal audit modules

### Prochaine session (2)
- **Cache AST incrémental** (`~/.heaven/cache/`, hash SHA256)
- Skip parse si fichier inchangé
- Objectif : `heaven test` < 2 s pour 54 fichiers


## Session 2 (2026-10-29) — parallélisme test

### BATCH=8 (retenu)
- `heaven test tests/` : 12.2 s (vs 39.6 s série) = **3.2×**
- Isolation préservée (1 subprocess/fichier, crash = 1 échec)
- xargs -P 8 était 8.2 s — 1.5× meilleur (fork parent plus léger)

### BATCH=16 (rejeté)
- 17.6 s — pire que BATCH=8. Saturation de spawn.

### Découverte : swarm_runtime existe
- `src/runtime/swarm/runtime.zig` avec `swarmWorkerLoop`
- Worker threads créés par `Heaven.init` (ligne ~56 dans main.zig)
- `[SWARM] Worker thread started (Bob:{port})` — déjà branché ?
- Base pour Niveau 1 parallélisme (voir _parallelism_roadmap.md)

### Dette session 2
- 12.2 s vs 8.2 s xargs : fork parent gras (16 MB)
- Lazy init Heaven dans `main` (branche test) → -30 % attendu
- Ou invoquer `xargs`-style depuis `runTestDir` (fork léger)


## Session 3 (2026-10-29) — cache Zig réparé

### Découverte : `std.time.timestamp()` cassait le cache

Dans `build.zig` ligne 22 :
    options.addOption(i64, "build_timestamp", std.time.timestamp());

À chaque `zig build`, `options.zig` régénéré avec un nouveau timestamp →
Zig considère tous les modules l'important comme modifiés →
**recompilation complète**, même sans changement de source.

### Mesures avant/après

| Scénario | Avant | Après |
|---|---|---|
| Rebuild sans rien toucher | 1m55s | **0,235s** |
| Touch 1 fichier .zig | 2m12s | **~12s** |
| Touch 1 fichier .hvn | 2m11s | **~0,2s** |
| Cold build | 2m59s | ~2m59s (inchangé) |

### Fix

    - options.addOption(i64, "build_timestamp", std.time.timestamp());
    + options.addOption(i64, "build_timestamp", @as(i64, 1793275169));

Conservé comme constante hardcodée (valeur fixe 2026-10-29). Remplacer
`std.time.timestamp()` par une version figée au release, mise à jour
manuellement une fois par version si besoin.

### Leçon

Les 151 modules n'étaient **pas** la cause. Un seul appel non-déterministe
dans `build.zig` invalidait tout le cache. Même pattern que
`check_parens.py` et `check-v1` : un détail pourrit tout le système.

### Règles futures

- Jamais de `std.time.timestamp()`, `std.time.milliTimestamp()`,
  `std.crypto.random` ou `b.pathFromRoot` non-fixe dans `build.zig`.
- Si un timestamp est nécessaire (release), le figer manuellement
  dans une constante.
- Test de non-régression : `time zig build; time zig build` (2ᵉ doit
  être < 1s si aucune source changée).

## 2026-12-22 — formatter infix : capacité initiale du buffer

### Protocole

- Build : `zig build -Doptimize=ReleaseFast`
- Commande : `heaven bench-format <fixture> 20 --loop 1000`
- 20 séries × 1 000 formatages par fixture.
- Formatage direct de l'AST source via `Store.formatInfix`.
- Fixtures : expressions de 1, 8, 32 et 128 termes.
- Mesure : médiane du temps wall total par série.
- Fuel = 0, reductions = 0, Store inchangé, mémoire propre.

### Résultats — médianes

| Taille | Buffer `.empty` | Capacité 1024 | Gain |
|---|---:|---:|---:|
| 1 terme | 7,016 ms | 6,749 ms | 3,8 % |
| 8 termes | 15,530 ms | 14,798 ms | 4,7 % |
| 32 termes | 22,931 ms | 15,922 ms | 30,6 % |
| 128 termes | 47,587 ms | 23,843 ms | 49,9 % |

### Décision

Retenir provisoirement `ensureTotalCapacity(allocator, 1024)`
dans `Store.formatInfix`.

Le gain observé augmente avec la taille des expressions. Les essais
intermédiaires à 64, 256 et 512 octets étaient moins performants sur
les grandes fixtures. La réservation de 1024 octets reste toutefois
un compromis : elle s'applique également aux petites sorties.

Ces mesures sont indicatives : elles ne comptent pas directement les
allocations et les séries sont sensibles au bruit de la machine.
Elles ne démontrent donc pas à elles seules que la réduction des
réallocations est l'unique cause du gain.
