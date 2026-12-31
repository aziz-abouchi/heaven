# ABI hôte WASM navigateur — inventaire et trajectoire de durcissement

**Date :** 2026-12-27  
**Statut :** inventaire multi-source, test de dérive, introspection automatisée de l'artefact freestanding et contrat de durcissement. Le dernier run a révélé des imports absents du premier inventaire ; le manifeste a été étendu à 25 déclarations sur trois unités Zig. La CI corrective du HEAD courant doit encore confirmer l'introspection complète. Ce document n'est pas une certification de sécurité.

## 1. Pourquoi isoler ce chantier

La cible wasm32-freestanding utilise des fonctions externes Zig pour joindre le navigateur : console, VFS, WebSocket, WebRTC, files de messages, horloge et métriques. Ces fonctions constituent une ABI hôte. Elles ne doivent pas rester un ensemble de conventions implicites dispersées entre Zig et plusieurs pages HTML.

Le chantier est distinct du backend JavaScript MIR :
- le backend JavaScript produit un module JS à partir de MIR ;
- l'ABI hôte WASM relie un module WASM existant à un environnement JavaScript ;
- le futur hab_web pourra empaqueter plusieurs artefacts, mais ne doit pas fusionner ces deux contrats.

## 2. Inventaire de code

Sources de référence : src/platform/wasm32_freestanding.zig, src/runtime/agent/llm.zig et src/core/network/handlers.zig. Le manifeste src/platform/wasm32_host_abi.json catalogue les imports provenant de plusieurs unités Zig, leur module, signature ABI simplifiée, capacité, effet, autorisation et état de l'adaptateur par hôte.

| Groupe | Imports | Capacité |
|---|---|---|
| Console | js_console_log, js_console_error, js_log, js_write_stdout, js_write_stderr | console.write / console.error |
| Réseau | js_websocket_connect, js_websocket_send, js_rtc_connect, js_rtc_send, js_send | network.websocket / network.webrtc |
| Queue | js_drain_message_queue, js_get_peer_id, js_get_msg_type, js_get_timestamp, js_get_payload_ptr, js_get_payload_len, js_free_message | network.queue |
| VFS | js_vfs_read_file, js_vfs_copy_buffer | filesystem.read |
| Horloge | js_performance_now | clock.monotonic |
| Métriques | js_emit_metrics | metrics.write |
| LLM local | js_ollama_query | network.local_llm.query, opt-in hôte |
| Réponses réseau | send_proof_response, send_work_steal_response | network.proof.response / network.work_steal.response |

wasm_entry_process_input est également déclaré extern dans le fichier, mais sa définition est fournie par src/vessel/wasm_entry.zig. Le catalogue le marque link-time : ce symbole ne doit pas être présenté comme une capability navigateur.

Les signatures utilisent des pointeurs wasm32 et des tailles explicites. `js_ollama_query` est déclaré dans `src/runtime/agent/llm.zig`, pas dans le module de plateforme. Ses adaptateurs REPL utilisent un XHR synchrone vers `localhost:11434`, mais retournent immédiatement 0 sauf si l'hôte embarquant définit explicitement `globalThis.heavenHostCapabilities.localLlmQuery = true` avant l'initialisation du runtime. Le manifeste classe cette opération en `network.local_llm.query` et impose l'opt-in hôte ; l'API synchrone reste legacy et devra être remplacée par une API asynchrone/annulable. `send_proof_response` est implémenté dans `repl.html` mais reste un stub dans `repl-frame.html`. `send_work_steal_response` est déclaré dans `handlers.zig`, sans adaptateur identifié dans ces deux hôtes. Le statut est donc attaché à chaque hôte, et non réduit à un booléen global. Le catalogue est un inventaire de déclarations Zig ; le module et les imports réellement présents doivent toujours être confirmés sur l'artefact final avec WebAssembly.Module.imports().

## 3. Encodage VFS des fichiers vides

The browser VFS host import `js_vfs_read_file` returns `0` only when a path is absent. A present file is encoded as `byte_length + 1`, so an empty file returns `1` and is not confused with a missing path. The Zig side decodes this representation before allocation and applies the caller's maximum-size bound in both `fs.readFileAlloc` and `Dir.readFileAlloc`. `js_vfs_copy_buffer` still receives the actual byte length, not the encoded value.

## 4. Écart entre hôtes existants

Les hôtes ne présentent pas le même contrat :

- src/vessel/public/repl.html fournit un ensemble explicite d'adaptateurs pour console, VFS, WebSocket, WebRTC, queue, horloge et métriques. L'export métriques est un no-op.
- src/vessel/public/repl-frame.html expose un ensemble proche, mais son implémentation et ses fonctions globales ne sont pas garanties identiques.
- src/vessel/public/heaven_host.js ne couvre qu'un sous-ensemble console, WebSocket et horloge.
- src/vessel/public/wasm-core.js utilise un Proxy qui fabrique un fallback pour les imports absents, avec heuristiques sur les noms.
- hab/runtime/hab_runtime.js utilise également un Proxy générique : les noms contenant now/time reçoivent performance.now(), ceux contenant len/read_file reçoivent 0, les autres reçoivent undefined.

Le fallback évite parfois un LinkError mais masque les imports manquants et peut transformer une capability indisponible en opération silencieusement vide ou en valeur de repli. Il ne constitue pas un contrat d'ABI sûr. Le runtime Hab doit passer à un registre explicite, versionné et strict, après inventaire des imports de chaque artefact réellement chargé.

Le fichier hab_runtime.js est actuellement un pont vers l'évaluateur Heaven embarqué en WASM : il écrit des expressions et les fait évaluer par le moteur. Il ne doit pas être présenté comme un runtime d'application compilée depuis une MIR JavaScript.
Deux fonctions locales du namespace js_env méritent une distinction : js_env.js_performance_now retourne 0.0, et js_env.js_broadcast_proof_request est un no-op. Elles ne sont pas des déclarations extern supplémentaires du catalogue, mais elles peuvent diverger des adaptateurs JS explicites et ne doivent pas être décrites comme des capabilities navigateur effectives.

## 5. Contrat cible

Chaque import hôte doit déclarer :
- nom exact et module WASM ;
- version d'ABI et signature, incluant largeur des pointeurs et types de retour ;
- capability requise et politique d'autorisation ;
- effets observables et budgets ;
- validation des plages mémoire avant toute lecture/écriture ;
- comportement d'erreur, cancellation et fermeture ;
- adaptateurs qui l'implémentent, avec statut explicite ;
- statut de fidélité et limites connues.

Statuts d'adaptateur : explicit, stub, denied, unavailable. Un stub ne doit jamais être confondu avec une implémentation réelle. Une fonction absente doit faire échouer l'instanciation ou produire un diagnostic explicite, jamais être inventée par un Proxy permissif.

## 6. Sécurité et propriété

- Vérifier ptr + len sans overflow et contre memory.buffer.byteLength avant toute vue typée.
- Borner les tailles de messages, fichiers, files et chaînes.
- Ne pas supposer que le pointeur reste valide après croissance de WebAssembly.Memory ; reconstruire les vues après croissance.
- Vérifier que les identifiants de messages existent et appartiennent à la file courante.
- Garantir exactement une libération des messages et buffers transférés.
- Interdire les URL de WebSocket non autorisées par la policy hôte ; exiger wss en production sauf exception explicitement documentée.
- Définir les permissions WebRTC, les serveurs ICE et les destinations réseau comme configuration d'hôte, pas comme valeur implicite du programme.
- Distinguer une fonction no-op d'une capability effectivement disponible.
- Révoquer les callbacks et fermer les canaux lorsque le scope ou le composant est détruit.

## 7. Jalons

| Jalon | Sortie | Critère de sortie |
|---|---|---|
| ABI-0 | inventaire JSON versionné + test de dérive | toutes les déclarations extern Zig sont cataloguées, aucune entrée dupliquée |
| ABI-1 | introspection des imports de l'artefact | liste réelle comparée au manifeste après build ; imports non catalogués refusés |
| ABI-2 | registre explicite d'adaptateurs | aucun Proxy de fallback ; imports inconnus refusés |
| ABI-3 | mémoire et propriété | plages validées, limites, transfert/libération testés |
| ABI-4 | capabilities et cancellation | permissions minimales, fermeture et erreurs testées |
| ABI-5 | convergence Hab/River | scopes, métriques, traces, tests navigateur et budgets |

## 8. Vérification actuellement ajoutée

tests/wasm_host_abi_contract.js compare l'ensemble des déclarations extern de wasm32_freestanding.zig avec le manifeste JSON, vérifie les modules, les adaptateurs REPL explicites et le symbole de linkage interne. tests/wasm_host_abi_artifact.js inspecte ensuite WebAssembly.Module.imports() sur zig-out/bin/heaven-freestanding.wasm après build.sh et refuse tout import de fonction ou import non-fonction non catalogué.

Ce test détecte la dérive de l'inventaire. Il ne vérifie pas :
- les signatures de l'artefact WASM effectivement produit ;
- le comportement des adaptateurs JS ;
- la sûreté mémoire à l'exécution ;
- l'autorisation effective des capabilities ;
- la conformité multi-navigateurs.

L'introspection du module compilé est maintenant couverte par un premier contrôle CI ABI-1 ; elle ne vérifie pas encore le comportement des callbacks, la sûreté mémoire à l'exécution ni les autorisations effectives. La validation de ces points est réservée aux jalons ABI-2 à ABI-5.

## 8. Sources

- src/platform/wasm32_freestanding.zig
- src/platform/wasm32_wasi.zig
- src/vessel/wasm_entry.zig
- src/vessel/public/repl.html
- src/vessel/public/repl-frame.html
- src/vessel/public/wasm-core.js
- src/vessel/public/heaven_host.js
- hab/runtime/hab_runtime.js
- docs/spec/_hab_production_readiness.md
- docs/spec/_hab_web_backend.md
- docs/spec/_wasi_component_model.md

## Conclusion

L'ABI hôte WASM est une frontière de confiance et de propriété, pas une simple collection de callbacks JS. Le premier livrable rend ses déclarations visibles et détecte leur dérive. La migration vers des imports explicites et autorisés reste à réaliser ; les fallbacks Proxy actuels ne doivent pas être considérés comme une solution de production.


## 7. Preuve d'artefact et état courant

Le workflow CI construit `zig-out/bin/heaven-freestanding.wasm`, puis utilise `WebAssembly.Module.imports()` pour refuser tout import fonctionnel ou non fonctionnel absent du manifeste.

Observations des runs correctifs :
- le premier inventaire à 22 déclarations a manqué `env::js_ollama_query`, déclaré dans `src/runtime/agent/llm.zig` ;
- après extension, l'artefact a révélé `env::send_proof_response`, déclaré dans `src/core/network/handlers.zig` ;
- le manifeste couvre maintenant 25 déclarations externes provenant de trois unités Zig, dont `send_work_steal_response` même si le linker ne retient pas nécessairement cette fonction dans chaque artefact ;
- le nouveau run doit confirmer que l'ensemble des imports réellement liés est inclus. Tant qu'il n'est pas vert sur le HEAD exact, l'ABI-1 reste en validation.

Le test d'artefact contrôle la présence et le kind des imports. Il ne valide pas à lui seul les signatures binaires complètes, les bornes mémoire, le comportement des handlers ni les autorisations navigateur. Ces dimensions restent des tests distincts.
