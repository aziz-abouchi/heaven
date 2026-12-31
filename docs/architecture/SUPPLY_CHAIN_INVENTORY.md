# Inventaire de chaîne d'approvisionnement — Heaven

> **État : inventaire statique préliminaire, 2026-12-30.** Basé sur
> `main` à `f30ecf68d4f137e2208d3c45cf73dcfa9ce7795e`, en lisant
> `build.zig`, `build.zig.zon`, `build.sh`, `vendor/manifest.lock`,
> `.gitmodules`, les workflows CI et les sources d'adaptateurs.
> Ce document n'est PAS un SBOM d'un binaire : aucun artefact n'a été
> extrait ici, aucune table de symboles/dépendances dynamiques n'a été
> analysée, et les licences/transitives n'ont pas toutes été vérifiées.
> Ne pas utiliser cette liste comme avis juridique ou preuve de complétude.

## 1. Résumé et niveau de preuve

| Périmètre | Éléments identifiés | État de preuve |
|---|---|---|
| Toolchain de build | Zig 0.15.2, C compiler, C++17 compiler, make, shell, curl, tar, file, Git, sha256sum/shasum | Sources de build/CI ; versions hôtes incomplètes |
| Sources vendoriées/bootstrap | Tree-sitter runtime, grammaires C/Heaven/Pie/Zig, TinyCC, QBE 1.3, libdatachannel submodule | Pins/empreintes partiels dans `vendor/manifest.lock`, `build.sh` et `.gitmodules` |
| Dépendances natives | libc, OpenSSL ssl/crypto, libstdc++, libgcc_s, composants libdatachannel/libjuice/usrsctp/plog | Conditions de linkage dans `build.zig`; composition exacte par artefact non inspectée |
| Runtime WASM/WASI | WASM freestanding et WASI Preview 1 ; Wasmtime utilisé pour E2E CI si installé | Wasmtime est un outil de test/CI, pas une dépendance embarquée du module WASM |
| Dépendances de test/dev | Node.js, Python 3, outils de workflow, Chromium/Playwright selon jobs | Workflows et scripts ; inventaire exhaustif à compléter |
| Artefacts distribués | Binaire natif, WASM freestanding, WASM WASI, ressources Web | Pas de SBOM par artefact actuellement confirmé |

## 2. Dépendances et matériaux observés

### 2.1 Compilateur et outils

- **Zig 0.15.2** : version minimale et toolchain ciblée dans `build.zig.zon`,
  garde de compilation dans `build.zig`, version et SHA-256 épinglés dans
  `build.sh` et `.github/workflows/ci.yml`.
- **C compiler / libc** : requis pour les sources C et bibliothèques système ;
  la CI installe notamment `libtree-sitter-dev` et `tcc`. Les versions
  effectives dépendent de l'image/distribution du runner.
- **C++17 compiler** : requis pour compiler `src/platform/webrtc_impl.cpp`
  quand `-Dwebrtc-native=true` est activé.
- **make, curl, tar, file, Git, sha256sum ou shasum** : utilisés par
  `build.sh` pour bootstrapper et vérifier les matériaux.
- **Wasmtime v52.0.1** : téléchargé et vérifié par SHA-256 dans la CI pour
  exécuter des tests WASI ; il n'est pas lié dans le module WASM.
- **wit-bindgen** : version CI épinglée à 0.64.1 ; usage exact et présence
  dans les artefacts doivent être distingués des outils de build.

### 2.2 Sources et bibliothèques tierces

| Composant | Origine / pin visible | Utilisation identifiée | Limite de l'inventaire |
|---|---|---|---|
| Tree-sitter runtime | dépôt amont, commit `6070dbf...` | parser natif, statiquement compilé | licence/version amont à confirmer sur le checkout exact |
| tree-sitter-c | parser C vendorié, SHA-256 dans manifest | grammaire/parser C | pin du parser généré, provenance source à compléter |
| tree-sitter-zig | parser Zig vendorié, SHA-256 dans manifest | grammaire/parser Zig | pin du parser généré, provenance source à compléter |
| tree-sitter-heaven | code/parser du dépôt | grammaire Heaven | composant interne, version indépendante à définir |
| tree-sitter-pie | source bootstrap depuis `syrkis/tree-sitter-pie`, SHA-256 parser dans `build.sh` | grammaire Pie | commit source exact non exposé par le pin parser |
| TinyCC | commit `0fb54300...` | bibliothèque statique sur x86_64 non-Windows ; stub ailleurs | version upstream/licence et patches locaux à vérifier |
| QBE | release `1.3`, SHA-256 tarball et rev consignés | backend MIR natif et outil de test | l'archive extraite et le binaire généré doivent être hashés séparément |
| libdatachannel | submodule `vendor/libdatachannel`, commit `f40c923...` | backend WebRTC natif optionnel Linux | sous-dépendances CMake et options effectives à inventorier récursivement |
| OpenSSL | bibliothèques système `ssl` et `crypto` | TLS natif selon la cible/configuration | version et linkage final dépendent de l'hôte ; WASM/Windows utilisent le stub |
| libstdc++ / libgcc_s | runtime système GNU | requis par le chemin WebRTC C++ natif | versions/SONAME et redistribution doivent être observés sur l'artefact |
| libc | runtime système | FFI C, Tree-sitter, TCC et autres composants natifs | distinguer linkage dynamique/statique par cible |

### 2.3 Sous-dépendances libdatachannel

Le build référence explicitement les headers et répertoires de :

- libjuice ;
- usrsctp ;
- plog.

Leur présence sous le checkout libdatachannel ne suffit pas à prouver qu'ils
sont tous compilés ou liés dans toutes les configurations. Le graphe CMake,
les options de configuration et les archives finales doivent déterminer les
composants réellement utilisés. Ne pas ajouter GnuTLS ou d'autres options
désactivées comme dépendances embarquées sans preuve.

### 2.4 Grammaires et code généré

Les parsers C, Heaven, Pie et Zig sont des sources C générées/compilées.
Le hash du parser garantit l'identité du fichier généré, mais ne prouve pas à
lui seul la provenance complète de la grammaire, du générateur tree-sitter,
ni la licence du code généré. Conserver séparément : source de grammaire,
commit amont, version du générateur, hash du résultat, licence et patchset.

## 3. Variantes de build à inventorier séparément

| Profil | Matériaux attendus à examiner |
|---|---|
| Linux x86_64 standard | Zig, libc, Tree-sitter, parsers, TCC statique, QBE en outil externe, OpenSSL ssl/crypto |
| Linux x86_64 + WebRTC natif | profil précédent + libdatachannel et sous-dépendances effectivement liées + C++ runtime |
| macOS | Zig, libc système, Tree-sitter/parsers, TCC si pris en charge ; OpenSSL seulement si `openssl-dir` configuré, sinon stub TLS |
| Windows | Zig, runtime/parser selon support, stubs TLS/WebRTC et TCC selon les conditions du build |
| wasm32-freestanding | Zig compiler en build ; module WASM et imports/ABI hôte à l'exécution ; pas de Tree-sitter natif, OpenSSL ou Wasmtime embarqué |
| wasm32-wasi | Zig compiler en build ; module WASI Preview 1 ; Wasmtime est un runner externe facultatif pour les tests |
| Tests/CI | outils de tests et navigateurs listés dans les workflows ; ne pas les mélanger au SBOM runtime |

Cette matrice est une grille de collecte, pas une affirmation que chaque
combinaison est actuellement supportée ou publiée.

## 4. Incohérences et lacunes détectées

1. `build.zig` contient encore un commentaire parlant de « QBE v1.2 » alors
   que le chemin injecté et `build.sh` ciblent QBE 1.3.
2. `vendor/manifest.lock` est daté du 2026-12-24 et ne constitue pas encore
   un manifeste structuré complet : plusieurs composants sont épinglés par
   hash de fichier généré plutôt que par commit source, et les licences,
   PURL/CPE, relations transitives et versions de générateurs manquent.
3. `build.zig.zon` indique `.version = "0.15.2"`, identique à la version
   Zig ciblée. Vérifier si cela représente volontairement la version du
   paquet Heaven ou si la version de produit a été confondue avec celle de
   la toolchain. Ne pas corriger arbitrairement avant décision de versioning.
4. Le dépôt possède un submodule libdatachannel et un bootstrap `build.sh`
   qui clone/compile plusieurs matériaux ignorés par Git. Le SBOM doit
   enregistrer la provenance réelle du checkout/bootstrap, pas seulement le
   contenu versionné du dépôt.
5. Les dépendances système OpenSSL/libc/C++ runtime ne peuvent pas recevoir
   une version fiable à partir des sources seules : les extraire de chaque
   build/artefact et garder UNKNOWN si la preuve manque.
6. La présence d'un outil dans la CI (Wasmtime, wit-bindgen, Node, Python,
   Chromium) ne signifie pas qu'il est livré avec Heaven.
7. Les licences de tous les composants vendoriés et transitifs ne sont pas
   encore auditées. Aucun statut « licence validée » ne doit être généré sans
   source et version exactes.

## 5. Modèle de données requis pour le SBOM

Chaque composant doit porter au minimum :

- identifiant stable (PURL quand possible), nom, version ou `UNKNOWN` ;
- type et fournisseur/origine, URL de source, commit/tag et digest ;
- licence déclarée, fichier de licence et statut de vérification ;
- portée : `build`, `test`, `runtime`, `optional`, `static`,
  `dynamic`, `plugin`, `system` ;
- relation de dépendance et composant parent ;
- cible, options de build et artefact(s) où il est réellement présent ;
- preuve : fichier de build, lock, checkout, commande d'observation,
  digest ou inspection binaire ;
- niveau de confiance et date de collecte.

Les composants sans preuve restent `UNKNOWN`/`NOASSERTION`. Les
informations système doivent être liées à un profil d'environnement, jamais
présentées comme universelles.

## 6. Étapes de clôture

1. Structurer `vendor/manifest.lock` (ou générer un manifeste machine-readable)
   à partir d'une source unique, sans divergence avec `build.sh` et
   `build.zig`.
2. Collecter récursivement les manifests/submodules/CMake de libdatachannel,
   les versions et licences des composants réellement compilés.
3. Ajouter un inventaire de build graph par cible et options.
4. Construire chaque artefact et inspecter ses imports WASM, symboles,
   dépendances dynamiques et composants statiques lorsque détectables.
5. Générer SPDX et CycloneDX à partir du même modèle interne, avec relations,
   scopes et hashes.
6. Valider les schémas, le déterminisme, les digests, les omissions et les
   faux positifs avec fixtures adversariales.
7. Attacher SBOM et provenance aux releases ; séparer signature du SBOM et
   signature de l'artefact.

## 7. Références de source

- `build.zig`
- `build.zig.zon`
- `build.sh`
- `vendor/manifest.lock`
- `.gitmodules`
- `.github/dependabot.yml`
- `.github/workflows/ci.yml`
- `src/platform/tls.zig`, `src/platform/tls_stub.zig`
- `src/platform/webrtc_impl.cpp`, `src/platform/webrtc_stub.c`
- Issues [#740](https://github.com/aziz-abouchi/heaven/issues/740),
  [#790](https://github.com/aziz-abouchi/heaven/issues/790),
  [#794](https://github.com/aziz-abouchi/heaven/issues/794).
