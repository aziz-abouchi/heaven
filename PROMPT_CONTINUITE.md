# PROMPT_CONTINUITE — Heaven (2026-12-18)

## ✅ Terminé (déc. 2026)

### 3 décembre — chantiers « gardes + signatures »

- [x] Gardes + signature explicite + paramètre nommé → `tests/diff/64-guards-sig-named.hvn` (`adf9473`)
- [x] Doc limitations : source unique dans `docs/book/src/limitations/` (`16e3b92`, `5127728`)
- [x] `multiClauseEligible` + 1-clause avec ctor via `desugarClauses` (`91ea572`, `fdc7c49`)
- [x] Migration `sig prod` / `sig classify` / `sig deep` (`a97d58c`, `1345db1`)

### 14–18 décembre — chantiers « runtime, réseau, WebRTC »

- [x] Heap-tagless unifié `cons`/`pair` + qualifiés (`fdc7c49`)
- [x] Guard `HEAVEN_DEBUG` sur traces `std.debug.print` (`21452f1`)
- [x] `raw_syscall` 3 arguments + égalité typée par champs de constructeur (`4e8adc0`)
- [x] Network ownership : queue + driver + scut (`57d395d`, spec `_network_ownership.md`)
- [x] Signaling TCP peer routing (`65cab68`, spec `_network_transport.md`)
- [x] Contrat WebRTC natif + impl C++ (`5d68a58`, `8912de3`)
- [x] Build option `-Dwebrtc-native` (`1efd36e`, `5606172`, `e3201b4`)
- [x] Build : épingler Zig 0.15.x, retirer `parzig` (`8b66196`, `b277283`)

### Docs / specs récentes

- `docs/spec/_network_ownership.md` — propriété des messages réseau
- `docs/spec/_network_transport.md` — architecture des transports réseau
- `docs/spec/_placement_migration.md` — ordonnanceur multi-nœuds (spec, rien implémenté)
- `docs/spec/_representation_model.md` + `_memory_layout.md` (17 déc)
- `docs/spec/_bench.md`, `_backend_strategy.md`, `_decisions.md`, `_vision_strategic.md` (14 déc)
- `docs/spec/_resources_analysis.md` — analyse Big O / MTBF
- `docs/spec/_mir_rejections.md` — rapport de rejets MIR (172 events)

## 🔄 En cours / À poursuivre

- [ ] **Ordonnanceur multi-nœuds** — spec `_placement_migration.md` (proposition pure)
- [ ] **`-Dwebrtc-native=true`** — non validé end-to-end en local (link OOM ~3 Gi RAM). Flag opt-in (default false), CI valide le stub
- [ ] **`raw_syscall` 3 args** — CI à valider sur `4e8adc0`
- [ ] **`lookup`/`elemIndex`** sur `test_list.hvn` — 6 UNSUP dus à `==` sur type inconnu (migrer vers `int_eq`)
- [ ] **Bug parseur root-infix** — `((A) * 100 + B)` mal parsé (commenté dans test 74, mérite une spec)
- [ ] **Messages d'erreur compilateur** — ArityMismatch résiduel filtré par `run.sh`

## 📌 Notes techniques

### MIR / build

- `mir.zig` n'importe pas `platform` (pas de `--dep platform` dans `build.zig`) → prints `[CTOR-RESOLVE]` supprimés (pas guardés)
- `compile.zig` et `interp.zig` ont `platform` → guards `HEAVEN_DEBUG` posés (8 et 22)
- `-Dwebrtc-native=true` : link complet non validable localement (~3 Gi RAM). Flag `opt-in`
- `link_libcpp = false` nécessaire : archives CMake libdatachannel = GCC ABI (`std::__cxx11`), Zig lie libc++ par défaut (`std::__1`)
- `cxx.addSystemCommand` + `addFileArg` + `addOutputFileArg` : ajouter `cxx.addArg("-o")` entre les deux (sinon c++ traite le `.o` comme 2e entrée)

### Parser / syntaxe

- **Root-infix limité** : `((A) * 100 + B)` dans une parenthèse imbriquée est parsé comme un seul symbole `"(A ...)"`. Test 74 évite ce pattern
- `seq`/`block` sans parens multi-ligne peut couper au mauvais endroit (test 74 reformaté en une ligne)

### Tests

- `tests/diff/` : 81 tests (68–75 ajoutés), compare QBE/MIR/WASM/interp
- `test-regression` : 98/98
- `test-files` : ~1519 (à vérifier après les commits récents)

### Références croisées

- `docs/spec/_claims_vs_reality.md` — écart livre/réalité (69 KB)
- `docs/book/src/G-pieges.md` — pièges runtime/parser (annexe G)

## 📋 Points ouverts (priorité décroissante)

| # | Sujet | Effort | Note |
|---|---|---|---|
| 1 | Ordonnanceur multi-nœuds | 2–4 h | Spec prête, fonction pure testable |
| 2 | `lookup`/`elemIndex` → `int_eq` | 30 min | 6 UNSUP sur `test_list.hvn` |
| 3 | Root-infix bug | 30–60 min | `((A) * 100 + B)` → spec + fix |
| 4 | `-Dwebrtc-native` validation | ? | Nécessite ≥ 6 Gi RAM |
| 5 | Messages d'erreur compilateur | ouvert | Chantier 4 de l'ancien prompt |
