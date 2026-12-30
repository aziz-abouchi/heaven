# wasm32-wasi : etat et ecarts restants

**Mis a jour** : 2026-12-30
**Statut** : profil historique WASI Preview 1 ; la cible Component Model moderne est spécifiée dans [`_wasi_component_model.md`](./_wasi_component_model.md).  `src/platform/wasm32_wasi.zig` implemente les appels WASI preview1 (`fd_write`, `fd_read`, `path_open`, `clock_time_get`, `random_get`), `mir_wat.zig` emet la memoire lineaire `(memory (export "memory") 1)` avec `$heap_ptr` aligne 8 octets et `memory.grow`, et `heaven-wasi` s'execute sous `wasmtime` (expression directe, `--fuel`, `--eval-file` avec `--dir .`) sans fuite GPA.

## Profils et état actuel

- **WASI Preview 1** : profil réellement implémenté par `src/platform/wasm32_wasi.zig` et `src/vessel/wasi_main.zig` ; imports `wasi_snapshot_preview1`.
- **WASI 0.3.2** : baseline stable du Component Model retenue pour l'intégration, mais **non implémentée**. Aucun composant WIT/Canonical ABI n'est actuellement produit par le backend Heaven.
- **WASI 0.3.3** : profil suivant en préparation ; le threading coopératif est enregistré comme fonctionnalité adoptée pour cette version, mais sa publication stable et son support effectif doivent être vérifiés avant activation.
- Le build `wasm32-wasi` de Zig 0.15.2 ne doit pas être présenté comme un build WASI 0.3.3.


- `src/platform/wasm32_wasi.zig` : appels WASI preview1 actifs ; `zig build -Dtarget=wasm32-wasi` compile proprement.
- `src/vessel/wasi_main.zig` : supporte l'expression directe, `--fuel <n>` et `--eval-file <path>` avec liberation propre de `Heaven` via `Heaven.deinit()`.
- `src/backend/mir_wat.zig` : tas lineaire + croissance `memory.grow` en place ; `call_user` hors `fn_defs` rejette explicitement (`error.UnsupportedCall`) et `.extern_call` emet `unreachable`.

## Frontière BCE

WASI Preview 1 et WASI Component Model sont des providers/cibles distincts. La BCE ne doit pas traiter la présence d'un runtime WASI comme une capability Heaven automatiquement accordée, ni faire de WASI le backend pivot des autres plateformes. Les imports WIT sont dérivés des capabilities explicitement accordées à l'hôte ; les autres cibles gardent leurs mécanismes natifs.

La première tranche BCE sait uniquement sélectionner un descripteur déjà déclaré. Aucun provider WASI 0.3.3 n'est encore enregistré ou exécutable dans le dépôt.

## Ecarts restants

- Ajouter un backend distinct WASM Component Model avec WIT et Canonical ABI, sans casser le module Preview 1.
- Vérifier et épingler une toolchain et un runtime compatibles WASI 0.3.2 ; maintenir un test de compatibilité distinct pour le profil 0.3.3 et ses built-ins de threads coopératifs.
- Mapper `async func`, `future<T>` et `stream<T>` vers les continuations et streams River, avec ownership, annulation et backpressure explicites.
- Dériver les imports WASI des capabilities Heaven et vérifier les scopes côté runtime.

- Integrer une verification E2E `heaven-wasi` automatisee dans le workflow de build (`zig build test-wasi-e2e`).
- Connecter les appels externes / `fd_write` directement dans l'emission `mir_wat` plutot que d'emettre `unreachable` sur `.extern_call`.
- Maintenir la separation nette entre `wasm32-freestanding` (hote JS) et `wasm32-wasi` (runtime WASI).

## Voir

- `docs/spec/_wasm_targets.md` : distinction freestanding/WASI et profils de composants.
- `docs/spec/_wasi_component_model.md` : décision et plan d'intégration WASI 0.3.3.
- `docs/spec/_runtime_gaps.md` : journal des ecarts runtime et MIR.
