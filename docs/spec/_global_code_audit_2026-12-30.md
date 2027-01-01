# Passe d'audit globale — 2026-12-30

> **Statut :** première passe statique ciblée sur les chemins critiques et la documentation. Ce document ne prétend pas remplacer une analyse exhaustive du graphe de compilation, les builds/tests locaux ou une campagne de profiling.

## Défauts et incohérences vérifiés

| Zone | Constat | Suite |
|---|---|---|
| Réseau / threads WASM | `src/core/network/queue.zig` et `src/platform/wasm32_freestanding.zig` exposent des verrous no-op ; `Thread.spawn` exécute immédiatement et synchroniquement, `join`/`detach` sont des no-op. Le profil single-threaded n'est pas encodé comme contrat, et un profil partagé ne doit pas compiler avec ces stubs. | #795 |
| VFS WASM | `fs.readFileAlloc` ignore `max_size`, longueur zéro est confondue avec fichier absent, et `File.writeAll` retourne un succès sans écrire. L'ownership de `File.content` mérite un contrat explicite. | #802 |
| Signalisation TCP | Le listener est lié à `0.0.0.0`; les boucles accept/read/write réessaient `WouldBlock` avec un sleep fixe de 1 ms. | #714, #715, #724 |
| Files FIFO | `src/runtime/signaling/outbound_queue.zig` et `src/core/network/queue.zig` utilisent `ArrayList.orderedRemove(0)`, donc déplacement linéaire à chaque pop. | #719, #724 |
| Erreurs worker | Le worker TCP et le reader/writer absorbent encore certains chemins d'erreur avec `catch {}`; la cause terminale n'est pas remontée à l'observabilité. | #773 |
| HTTP docs | Le livre v1 et le tutoriel recommandaient `@net_http_respond` comme workaround alors que la primitive est désactivée avec `NotSupported` pour préserver les capabilities TCP. Corrigé dans cette branche. | #711 |
| Formatage docs | Le chapitre v2 montrait une sortie S-expression pour `formatInfix`, alors que la fonction est le formateur infixe. Corrigé dans cette branche. |
| Code mort certain | Deux snapshots de sauvegarde suivis dans `src/` : `src/core/engine_expr.zig.pre-tls-handles-20261218-202948` (199 554 caractères) et `src/main.zig.pre-store-apply-20261221-193936` (32 010 caractères), non référencés par les imports/builds. Les deux sont supprimés dans cette branche. |
| Candidats code mort / API héritée | Les recherches de références ne trouvent que les déclarations pour `platform.readEnergyUJ()`, `profiler_darwin.getMemoryUsage()`, `profiler_linux.measureEnergy()`, `measureMemory()` et `measureCPU()`. Ce sont des candidats non référencés, pas encore des suppressions confirmées : vérifier exports publics, build graph par target et usages externes avant retrait. | #798, #805, #812 |
| Tests désactivés | `src/syntax/lower_test.zig` contient un test vector literal avec `if (true) return error.SkipZigTest;` et une fixture `[1-3]` explicitement reconnue comme invalide/incomplète dans le pipeline HIR. Ce n'est pas du code mort : c'est un test de fonctionnalité inachevée qui doit rester visible dans la couverture et être relié à un chantier. | #807 |
| Erreurs absorbées | `Typer.init/infer/unify` et `Scope.init` absorbent des erreurs d'allocation ; `Typer.unify` retourne `true` même si `subst.bind` échoue. `Diags.add` et les walkers de `scope_check` peuvent aussi perdre des diagnostics sous OOM. | #803 |
| Boucles runtime héritées | `runtime/loop.zig` ignore les erreurs de `addUniqueSymbol`, `unify` et `postMessage`; `bob_loop.zig` ignore certaines erreurs de broadcast/fact processing. Des commandes/messages peuvent disparaître sans résultat observable. | #804 |
| API énergie héritée | Les benchmarks actuels utilisent `platform.profiler.readEnergyUj() ?u64`, qui représente déjà l'absence par `null`. Une API distincte `readEnergyUJ()` retourne encore `0` sur macOS/Windows, mais aucun appelant actif `platform.readEnergyUJ()` n'a été trouvé ; elle semble résiduelle et doit être retirée ou dépréciée après vérification ABI. | #805 |
| Métriques enfants Windows | `getChildrenUsage()` retourne un `ResourceUsage` vide ; QBE/WASM calculent quand même un delta CPU à zéro et QBE affiche RSS=0. `bench_interp` ignore aussi `cpu_time_available` dans son helper. Ce sont des métriques indisponibles présentées comme zéro. | #811 |
| Façades de profiling divergentes | `x86_64_windows.zig` définit un profiler inline distinct de `profiler_windows.zig` (qui contient notamment `GetProcessTimes` et des marqueurs de disponibilité). Les API historiques `readEnergyUJ` et modernes `profiler.readEnergyUj` divergent également. | #812 |
| Stubs WASI/Windows à faux succès | WebRTC `init/send` réussissent sans backend, SDP est vide/no-op, et `installShutdownHandler` WASI/freestanding retourne true sans installer de handler. | #817 |
| Modes de préemption incohérents | `PreemptMode` est réduit à `preempt_armed: bool`; `Engine.eval` applique les checks fuel + horloge quel que soit le mode demandé. Les stubs timer sont masqués par le fallback horloge. | #818 |
| Frontière de preuve/kernel | `mlcpd_equiv` produit un `ProofTerm` non revérifié par `kernel.verify`; le kernel expose Peano, sans pipeline `.hvn → certificat` complet. `canonically_equivalent` doit rester distinct de `proved/verified`. | #819 |
| Convergence MIR/CLI | HEAD expose encore `run` (AST) et `run-mir` (MIR), alors que la décision cible #676 prévoit MIR comme chemin unique puis renommage progressif. Les docs doivent distinguer l'état actuel de la cible. | #676, #711 |
| Shell `:load` | L'ingestion Turtle utilise `readToEndAlloc(..., maxInt(usize))` et l'ingestion Heaven absorbe les erreurs avec `catch return`. Risque d'allocation non bornée et d'échec silencieux. | #820 |
| CLI source commands | `parse/check/fmt/doc/transpile` absorbaient les erreurs `readFileAlloc` et pouvaient accepter des arbres syntaxiquement invalides ; les commandes doivent échouer avec diagnostic et `fmt` ne doit pas réécrire un fichier malformé. Correctif en PR #827. | #826, #827 |
| REPL diagnostics | `exprEval/exprFact/exprRule/exprQuery` et `cmdHandleLine` absorbent les erreurs ; l'utilisateur ne reçoit ni résultat ni diagnostic. | #828 |
| Ingestor / Matrix ownership | `UniversalIngestor.ingest` reset son arena alors que Matrix conserve des slices/payloads alloués dans cette arena ; des slices source peuvent également dépasser la durée de vie du buffer appelant. | #829, #830 |
| Shell file loading | `cmdLoad(.hvn)` transmettait une chaîne vide au lieu du contenu du fichier ; le chargement Turtle avait une limite `maxInt(usize)`. Correctif en PR #830. | #820, #830 |
| ProofCore ownership | `ProofCore.deinit` libère les théorèmes mais pas les buffers name/statement des axiomes ; `axiom/theorem` n'ont pas d'errdefer sur les allocations partielles. Les pointeurs ProofTerm sont shallow-copiés entre alias et nécessitent un contrat distinct. | #823 |

| ProofEnv legacy façade | `src/core/proof.zig` ignore l'allocateur dans `init`, laisse `deinit` vide, alloue les axiomes avec `page_allocator`, et expose des méthodes de preuve/lookup qui sont des stubs à résultat constant ; `formatAll` retourne `ProofEnv: stub`. Plusieurs callsites restent présents dans Heaven, le shell, les sessions, les commandes et les handlers réseau. | #832 |
| LSP transport | `src/lsp/server.zig::readMessage` accepte une longueur `Content-Length` sans plafond avant allocation, tronque les en-têtes longs sans rejet explicite, et `writeMessage` ignore les erreurs d'écriture. Le serveur ne conserve qu'un seul buffer de document pour toutes les URI. | chantier LSP existant : framing borné et cycle multi-document |

| QTT shell diagnostics | `cmdQTT` ignore les erreurs de `declare/use/check`, tandis que `LinearChecker.formatErrors` retourne une chaîne vide ; une allocation échouée peut donc omettre des contraintes et les violations ne sont pas détaillées. | #835 |
| Elaboration/typecheck | `elaborateSourceImpl` absorbe l'erreur de `inferType` et masque toute erreur CoreLowerer par un fallback legacy ; le parser de fallback n'est pas contrôlé contre syntax errors. | #831 |

| Build bundling | `collectFiles` absorbe certaines erreurs de parcours récursif, et `runBuild` ignore des erreurs de `bundleRecursive` avant d'écrire l'artefact ; une sortie partielle peut être présentée comme une réussite. | #837 |
| LSP JSON-RPC framing | `Content-Length` est utilisé pour allouer sans plafond explicite ; les en-têtes trop longs sont tronqués, les erreurs de handlers/écritures sont absorbées et les champs JSON sont extraits par recherche de sous-chaînes. Le serveur conserve aussi un seul document actif sans index URI. | #838 |

## Code à ne pas classer à tort comme mort

- `src/core/continuation.zig` contient encore des prototypes et des helpers de test, mais le module est importé par le moteur ; il faut analyser ses symboles individuellement avant toute suppression.
- `energy_aware` est une politique explicitement placeholder qui retombe sur FIFO ; les specs consultées le déclarent déjà. Ne pas la présenter comme une optimisation énergétique livrée.
- Les occurrences `catch unreachable` dans le code de build et certains buffers bornés ne prouvent pas à elles seules du code mort ; chaque cas doit être jugé selon son invariant et son chemin d'erreur.

## Travaux déjà suivis dans GitHub

- #780 / #781 : CORS, routes Studio, rendu DOM et ABI WASM.
- #719 / #723 / #724 : files, scheduler, acteurs et multiplexage I/O.
- #773 : erreurs terminales des workers.
- #790 / #794 : SBOM, signatures, provenance et VEX.
- #795 / #817 : contrats WASM, WebRTC et shutdown fail-closed.
- #810 / #811 / #812 : validation multi-target et disponibilité réelle des métriques plateforme.
- #815 : allowlist CI des actions GitHub vérifiée par occurrence.
- #818 / #819 : modes de préemption et frontière de certification kernel.

## Prochaine passe requise pour déclarer l'audit exhaustif

1. Construire le graphe réel des modules Zig/Heaven par target (native, WASI, wasm32-freestanding) et distinguer code compilé, code lié, code exporté et code réellement appelé.
2. Détecter les fichiers backup/snapshot, modules jamais importés, exports jamais consommés, branches de compatibilité et fonctionnalités documentées mais désactivées.
3. Vérifier les invariants de propriété/ownership, erreurs ignorées, casts, integer overflow, allocations, limites agrégées et cycles de vie.
4. Comparer les contrats CLI, runtime, ABI, LSP/MCP, protocoles réseau et manifestes entre code, tests, specs et livre v2.
5. Exécuter les matrices de tests/builds par target, E2E navigateur et fuzz/adversarial tests ; aucun résultat n'est revendiqué ici sans exécution.
6. Établir des profils FAST/GREEN représentatifs avant de remplacer les structures ou d'ajouter des abstractions.

## Compléments après fusion de #830

Inspection du code fusionné dans `src/inference/forge/universal.zig` :

| Zone | Constat observé | Risque | Suivi |
|---|---|---|---|
| Tree-sitter → Matrix | Les erreurs de parsing entier/flottant sont converties en `0`/`0.0`; un opérateur inconnu devient `Add`. | Corruption sémantique silencieuse d'une entrée. | #845 |
| FACT/RULE | Un dépassement de buffer fixe substitue un nœud entier nul. | Perte de contenu présentée comme une construction valide. | #845 |
| Queries | Des erreurs de chargement, compilation et dispatch sont absorbées. | Résultat partiel impossible à distinguer d'une analyse complète. | #845 |
| Ownership ingestion | Chaque fichier est borné individuellement à 10 MiB, mais l'arena conserve les sources et tableaux jusqu'au `deinit`; pas de budget agrégé visible. | Croissance mémoire liée au nombre d'ingestions. | #846 |
| Atomicité Matrix | La traversée ajoute directement des nœuds/arêtes ; aucun rollback global n'est visible sur échec tardif. | Mutation partielle après échec d'ingestion. | #846 |

Ces constats sont des observations statiques du code fusionné, pas des incidents d'exécution reproduits. Les risques sont donc qualifiés de potentiels jusqu'à l'ajout de tests ciblés. Le cycle de vie des références Matrix après `deinit` doit être vérifié avant de conclure à une use-after-free.

Validation à réaliser : tests négatifs sur les conversions, échecs injectés après mutation partielle, budgets multi-fichiers, bilan des allocations et tests différentiels.

## Compléments : QTT shell et fermeture des preuves

Inspection statique de `src/runtime/shell/commands.zig::cmdQTT`, `src/core/types.zig::LinearChecker` et `src/core/proof_core.zig::exprIsClosed` :

| Zone | Constat observé | Risque | Suivi |
|---|---|---|---|
| QTT shell | Après une déclaration, le shell parcourt `checker.usage` pour compter les occurrences dans l'expression ; ce chemin n'a pas encore inséré les variables déclarées dans cette map. | Les usages peuvent ne jamais être comptabilisés et des violations linéaires être manquées. | #835 |
| QTT diagnostics | `formatErrors` renvoie une chaîne vide ; les erreurs de déclaration, d'usage et de check sont absorbées dans `cmdQTT`. | Un résultat incomplet peut être affiché comme satisfait. | #835 |
| Fermeture des preuves | `exprIsClosed` traite `.hole` comme fermé et retourne `true` pour tous les tags non explicitement traités ; les binders ne sont pas analysés avec un contexte lexical. | Des termes incomplets ou non analysés peuvent passer la garde d'évaluation. | #848 |
| Synthèse de preuve | `verifyBySynthesis` compare `res.eclass_id` à `thm.rhs` ; le contrat d'identité entre e-class et expression ID n'est pas établi par cette fonction. | Confusion potentielle entre identifiants de domaines différents. | #819, revue API requise |

Ces observations sont issues de l'inspection statique. Elles ne constituent pas encore une reproduction de faux succès. Les tests doivent couvrir les chemins shell complets et vérifier les valeurs réellement retournées par le moteur de réécriture.

Validation requise : QTT avec 0/1/2 usages, identifiants préfixes, erreurs OOM ; preuves avec holes/evars/tags non abaissés/binders ; test de cohérence des identifiants E-Graph et expressions.
