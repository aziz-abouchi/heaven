# ABI hôte WASM — contrat générique

**Mise à jour :** 2026-12-31  
**Statut :** inventaire des imports WASM et contrat d'intégration hôte. Aucun adaptateur navigateur complet n'est livré avec Heaven. Un import présent dans le manifeste ne signifie pas que l'hôte le fournit ni que la capability est autorisée.

## 1. Périmètre

La cible `wasm32-freestanding` expose des imports hôtes pour la console, le réseau, les files de messages, l'horloge, l'accès fichiers et les métriques. Cette ABI est indépendante du serveur HTTP Hab et de l'interface Studio.

Le serveur Web natif Heaven n'utilise pas cette ABI pour servir Studio. Il charge `core/http_server.hvn` et sert les assets depuis `hab/public/` via une capability de lecture dédiée. Aucun iframe privilégié, VFS navigateur ou bridge JavaScript n'est impliqué dans ce chemin.

## 2. Source de vérité

- Déclarations Zig : `src/platform/wasm32_freestanding.zig`, `src/runtime/agent/llm.zig`, `src/core/network/handlers.zig`.
- Manifeste : `src/platform/wasm32_host_abi.json`.
- Entrée WASM navigateur : `src/wasm/browser_entry.zig`.
- Test d'inventaire : `tests/wasm_host_abi_contract.js`.
- Test de l'artefact compilé : `tests/wasm_host_abi_artifact.js`.

Le manifeste décrit le nom, le module, la signature ABI simplifiée, la capability, l'effet et l'état de fourniture attendu. Les entrées marquées `external-host-required` doivent être fournies par l'environnement embarquant. Heaven ne fournit pas implicitement ces fonctions.

## 3. Règles d'intégration

Un hôte qui instancie le module doit fournir explicitement chaque import requis, refuser les imports inconnus, valider les couples pointeur/longueur sans overflow, borner les messages et buffers, appliquer une autorisation explicite à chaque capability, documenter les effets et reconstruire les vues mémoire après croissance de `WebAssembly.Memory`.

Les fonctions `js_vfs_*` sont des imports historiques d'accès fichiers pour un hôte WASM générique. Elles ne constituent ni un filesystem du serveur Hab, ni une autorité utilisable par Studio.

## 4. Sécurité

- Aucun import réseau ne doit être autorisé par défaut.
- Les destinations WebSocket/WebRTC doivent être validées par une policy de l'hôte.
- Les opérations locales LLM exigent un opt-in explicite contrôlé par l'hôte.
- Les buffers et identifiants de messages doivent être validés avant lecture, écriture ou libération.
- Une capability absente ou révoquée doit produire un échec explicite.
- Aucun proxy JavaScript générique ne doit convertir une fonction manquante en succès vide ou en valeur arbitraire.

## 5. État et limites

Le test d'inventaire compare les déclarations extern Zig au manifeste. Le test d'artefact compare ensuite les imports réellement présents dans le binaire WASM à ce manifeste. Ces contrôles démontrent la cohérence de l'inventaire, pas la sécurité de l'hôte.

Les adaptateurs navigateur historiques ont été retirés avec l'ancien shell. Le runtime Hab sous `hab/runtime/` reste un prototype distinct ; il n'est pas présenté comme un hôte WASM complet ni comme le REPL web actuel. Le REPL et le Dashboard servis par le serveur natif restent des pages d'attente jusqu'à l'implémentation de leurs services natifs.

## 6. Jalons restants

1. ABI strict et versionné, avec validation exacte des signatures.
2. Registre explicite des imports hôtes et refus fail-closed des fonctions manquantes.
3. Vérification des plages mémoire et des transferts de propriété.
4. Autorisations, budgets, timeouts, annulation et révocation.
5. Tests d'intégration sur les hôtes réellement supportés.

Un import présent dans le manifeste n'est pas une fonctionnalité utilisable tant qu'un hôte sûr ne l'implémente pas et que les tests correspondants ne passent pas.
