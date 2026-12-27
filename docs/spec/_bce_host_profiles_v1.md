# BCE : profils d'hôte explicites V1

**Statut :** première séparation code entre famille de backend et profil d'hôte dans `src/backend/capability_equalization.zig`. Tests ajoutés pour JavaScript et WASM. Les profils JVM/BEAM sont définis mais leurs contraintes de version détaillées restent à construire.

## Décision

Le backend et le profil d'hôte sont deux axes indépendants :

- `Backend` identifie la famille de génération : Heaven native, WASM, BEAM, JVM, JavaScript, LLVM, QBE ou Hab Web.
- `TargetProfile` identifie le contrat d'exécution : APIs, ABI, imports, permissions et conventions disponibles.

Un backend générique n'implique pas un profil hôte particulier. En particulier, `javascript` ne signifie pas navigateur, et `wasm` ne signifie pas WASI.

## Profils V1

| Backend | Profil | Contrat |
|---|---|---|
| JavaScript | `javascript_standalone` | moteur ECMAScript sans DOM ni API hôte implicite |
| JavaScript | `javascript_browser` | APIs navigateur déclarées et soumises aux permissions |
| JavaScript | `javascript_node` | APIs Node explicitement déclarées |
| JavaScript | `javascript_deno` | APIs Deno selon permissions |
| JavaScript | `javascript_bun` | APIs Bun du profil |
| WASM | `wasm_freestanding` | imports explicitement déclarés, sans ABI WASI implicite |
| WASM | `wasm_wasi_preview1` | ABI historique Preview 1 |
| WASM | `wasm_wasi_component` | Component Model, WIT et Canonical ABI |
| JVM | `jvm_classfile` | format classfile et contrat de vérification JVM ; version JDK/classfile à déclarer dans les métadonnées |
| BEAM | `beam_otp` | VM BEAM avec contrat OTP, à préciser par versions |

Le profil `generic` est le défaut conservateur. Un provider profile-specific ne satisfait jamais une demande générique, et un provider générique ne satisfait pas une demande profile-specific. L'égalité exacte du profil est exigée dans le matching V1.

## Pourquoi cette distinction est nécessaire

- Un module JavaScript standalone ne doit pas recevoir un provider DOM par simple appartenance au backend JavaScript.
- Un module WASM freestanding ne doit pas recevoir les imports `wasi_snapshot_preview1`.
- WASI Preview 1 et WASI Component Model ont des ABI et des modèles d'interaction différents.
- Un runtime JVM ou BEAM doit déclarer séparément les versions et bibliothèques réellement disponibles.

Le profil n'est pas un alias du backend et ne crée pas une MIR différente. Les IR de lowering restent distincts : JSIR, WasmIR, JVMIR, BEAMIR.

## Tests

La sélection est testée pour :

- refus d'un provider DOM lors d'une demande JavaScript standalone ;
- sélection distincte entre les trois profils WASM ;
- refus d'un provider navigateur pour une demande JavaScript générique.

Les tests vérifient le matching du descripteur. Ils ne prouvent pas encore que les adaptateurs générés respectent leurs contrats d'ABI ou de permissions.

## Étapes suivantes

1. Ajouter des contraintes versionnées aux profils JVM (classfile/JDK) et BEAM (OTP/BEAM VM).
2. Ajouter la matrice des imports/permissions au manifeste d'artefact.
3. Vérifier les profils au link/load time et rejeter les imports non autorisés.
4. Attacher des certificats de préservation aux transitions Target IR → ABI.
5. Intégrer le profil au plan BCE atomique et au cache de compilation.
