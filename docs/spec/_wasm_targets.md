# Cibles WebAssembly : freestanding, WASI et composants

**Date** : 2026-12-30
**Statut** : WASI 0.3.2 est la baseline stable vérifiée ; 0.3.3 reste un profil de préparation tant que sa publication stable et le support runtime/toolchain ne sont pas confirmés. Voir [`_wasi_component_model.md`](./_wasi_component_model.md).

## Plusieurs profils, un contrat Heaven

| Cible | Provider | Modele |
|---|---|---|
| wasm32-freestanding | **JS host** (HTML5 + bindings) | POSIX emule via `extern fn js_*` |
| wasm32-wasi (module historique) | **WASI Preview 1** | imports `wasi_snapshot_preview1` |
| wasm32-wasi (profil composant stable) | **WASI 0.3.2** | Component Model, WIT, Canonical ABI, async natif |
| wasm32-wasi (profil composant suivant) | **WASI 0.3.3** | Préparation du threading coopératif ; activation après validation de release/runtime |

Le code source Heaven reste indépendant du profil. Le backend sélectionne le provider natif approprié ; WASI n'est pas un provider obligatoire pour les cibles natives, BEAM, JVM ou navigateur :

    src/platform/native.zig            -- natif (Linux, macOS, Windows)
    src/platform/wasm32_freestanding.zig -- navigateur/Node via JS
    src/platform/wasm32_wasi.zig       -- WASI (wasmtime, wasmer, node --experimental-wasi)

## wasm32-freestanding

**Principe** : toutes les operations OS sont des `extern fn` que le
JS host fournit. Le host est un fichier `heaven.js` charge par la
page HTML (ou Node).

    extern fn js_fs_read(path_ptr: [*]const u8, path_len: usize, out: [*]u8, max: usize) i32;
    extern fn js_fs_write(path_ptr: [*]const u8, path_len: usize, data: [*]const u8, len: usize) i32;
    extern fn js_net_listen(port: u16) i32;
    extern fn js_now_ns() i64;
    extern fn js_console_log(ptr: [*]const u8, len: usize) void;

Le host JS utilise :
- `fetch` pour HTTP sortant
- `WebSocket` / `WebRTC` pour la comm
- `localStorage` / `IndexedDB` pour la persistence
- `performance.now()` pour le temps
- `console.log` pour la sortie

## wasm32-wasi

Deux profils doivent être distingués :

- **Module Preview 1 existant** : le code actuel compile contre les imports `wasi_snapshot_preview1.*` (`fd_read`, `fd_write`, `path_open`, horloge, aléatoire). C'est le chemin réellement pris en charge par `src/platform/wasm32_wasi.zig`.
- **Composant WASI 0.3.2 stable cible** : binaire Component Model avec interfaces WIT et Canonical ABI. Les opérations asynchrones utilisent `async func`, `future<T>` et `stream<T>`. Ce backend et ses bindings ne sont pas encore implémentés.
- **Profil WASI 0.3.3 en préparation** : ne pas le présenter comme stable tant que la page officielle des releases ne confirme pas sa publication.

WASI 0.3.1 ajoute notamment `map<K,V>`, `implements` et `external-id`. Le registre des fonctionnalités associe le threading coopératif à WASI 0.3.3 ; un seul thread s'exécute à la fois dans une instance et le spawning parallèle n'est pas inclus. Ces threads ne remplacent pas la préemption River.

Ne pas déduire la compatibilité WASI 0.3.3 du seul fait qu'un module `wasm32-wasi` compile.

    const wasi = @import("std").os.wasi;
    const fd = try wasi.fd_write(1, &iov, 1);

Runtime : vérifier la prise en charge du profil exact avant exécution. La documentation WASI actuelle identifie Wasmtime 46+ comme prenant en charge WASI 0.3 ; les autres runtimes/toolchains doivent être vérifiés individuellement. Preview 1 reste distinct.

## État actuel (2026-12-26)

- wasm32-freestanding : stub minimal pour compiler. Les `js_*`
  sont declares en stub no-op. Le JS host reel n'existe pas encore.
- wasm32-wasi : module Preview 1 implémenté, mais sous-ensemble limité (voir `_wasi_gap.md`). Le backend Component Model 0.3.3 reste à construire.
- Le natif fonctionne pleinement.

## Plan

1. Spec (ce document).
2. wasm32-freestanding : remplacer les no-op par de vraies
   declarations extern, creer `adaptateur hôte externe`.
3. wasm32-wasi : completer le stub avec les vraies appels WASI.
4. Tests d'intégration : instanciation WASM avec registre d'imports hôte strict ; aucun REPL web n'est livré par cette ABI.

## Hors scope

- wasm64 (mémoire > 4 GB) : pas nécessaire V0.
- WASI 0.3.2 / Component Model : backend documenté dans `_wasi_component_model.md`, non encore implémenté.
- WASI 0.3.3 : profil suivant en préparation, non activé avant vérification de publication et de conformité.
- Threads coopératifs Component Model : adoptés en 0.3.3 ; ne pas les confondre avec les threads OS parallèles ou la préemption River.

## Ecart stub Zig vs JS host (2026-10-15)

Le stub `wasm32_freestanding.zig` compile (exit=0) mais utilise des
**no-op internes** au lieu de vraies `extern fn`. Le JS host existe
(`heaven_host.js`, `wasm-core.js`).

### Ce que le JS host fournit deja

| Import JS | Stub Zig actuel |
|---|---|
| js_console_log | no-op |
| js_console_error | absent |
| js_performance_now | absent (time.timestampMs retourne 0) |
| js_websocket_connect | absent |
| js_websocket_send | absent |

### Ce qu'il faut aligner

1. Declarer les vraies `extern fn` dans le stub Zig.
2. Wrapper dans `js_env` (meme nom, meme signature).
3. Completer le JS host pour les manquants (fs, net, message queue).
4. Tests : REPL web doit fonctionner (charger wasm, eval simple).

### Dette

- fs : pas d'interface JS (localStorage/IndexedDB a brancher).
- net : WebSocket partiel, manque WebRTC.
- message queue : stub, pas de vrai routage.
- time : js_performance_now non branche.

## Etat 2026-10-15 soir

### Resolu

- wasm32_freestanding = contenu reel de wasm.zig (580 lignes) +
  js_env par alias. Le commit 4f3adf3 avait cree un stub vide
  par erreur de rename.
- Build wasm32-freestanding : exit=0.
- REPL web charge : 19 imports JS fournis, dont 5 nouveaux
  (js_write_stdout, js_write_stderr, js_vfs_read_file,
  js_vfs_copy_buffer, js_emit_metrics).

### Reste

- js_vfs_read_file : stub no-op. VFS a brancher sur fetch()
  ou IndexedDB.
- Autres HTML (index, ide, dashboard, test) : a patcher avec
  les 5 imports si erreur LinkError au chargement.
- wasm.zig orphelin : contenu duplique, a supprimer.
