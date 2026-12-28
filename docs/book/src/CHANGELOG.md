## 2026-12-28 — Télémétrie bornée du Runtime et du Store

- Ajout d'un formateur sans allocation pour les compteurs Engine.Process et Store.
- Exposition WASM via un buffer fixe de 1024 octets, sans mutation du Store à chaque rafraîchissement.
- Publication same-origin vers HDE ; le panneau valide les compteurs avant affichage.
- Le panneau peut demander un instantané immédiat à l'ouverture, sans attendre la prochaine commande REPL.
- Clarification : la mémoire des processus est une estimation de capacités, pas un RSS ou une mesure OS.

## 2026-12-28 — Emprunts Store dans l'inférence HM

- Snapshotte les arguments avant les récursions de `resolveDeep`, `substituteSchemeType`, `substInType` et `inferApply`, y compris le callee imbriqué.
- Copie les IDs des opérandes arithmétiques, les enfants et le symbole du `bind` avant les opérations d'inférence susceptibles de faire croître `Store.pool` ou `Store.nodes`.
- Ajoute des régressions qui réduisent la capacité et forcent la croissance dans les chemins HM imbriqués.
- Maintient l'audit S0 #38 ouvert jusqu'à classification complète des emprunts.

## 2026-12-28 — Sécurisation des entrées Vessel et WebRTC

- Lie les messages iframe à l'origine et à la fenêtre source attendues, sans cible `postMessage('*')`.
- Borne les trames RTC, les messages en attente, les buffers DataChannel et les octets conservés par la file.
- Sépare explicitement le PeerId historique (chaîne hexadécimale NUL-terminée) du PeerId natif (16 octets binaires), avec deux callbacks et validations distincts.
- Ajoute des contrats CI et des tests de régression sur les frontières d'entrée.

## 2026-12-28 — Libération sûre des continuations River

- Ajoute `releaseContinuation` avec callback destructeur pour les handles runtime capturés.
- Un échec de destruction conserve le lease et l'état préempté ; une destruction réussie libère le handle avant annulation/terminaison.
- Ajoute une régression couvrant échec de destruction, conservation du lease et annulation après libération.
- Regroupe les erreurs de validation du lease sous `ContinuationLeaseError`, distinctes des erreurs du destructeur runtime. L'ancien nom public reste un alias de compatibilité.

## 2026-12-28 — Dualité et transformations bidirectionnelles

- Distingue les transformations aller-retour des dualités de rôles définies par une règle sémantique.
- Précise les obligations de fidélité, provenance, ownership, effets, erreurs et pertes.
- Documente les limites des tests round-trip et les obligations de projection des protocoles.

## 2026-12-28 — Contrat du Hab Web Target

- Ajout du manifeste versionné Hab Web Target, de son schéma JSON Schema et d'un exemple.
- Ajout d'un test de contrat CI pour les champs requis, les références d'assets et les politiques de déploiement.
- Clarification : Hab Web Target est une cible/application web construite avec le framework Hab, pas une redéfinition du framework ni l'IDE Web Heaven.

## 2026-12-28 — Gates de maturité HoTT, OTP et MPST

- Ajout de critères H0–H4 pour le noyau HoTT/Cubical, R0–R2 pour River/OTP et P0–P3 pour MPST.
- Distinction explicite entre jalons techniques, versions de l'écosystème et garanties réellement démontrées.
- Précision des exigences de preuve, de supervision, de projection des sessions et de comportement sous panne.

## 2026-12-28 — Contrats Hab FRP et backends cibles

- Ajout des spécifications Hab FRP et audit de préparation à la production, avec distinction entre MVU/Behavior/Event existants et FRP complète.
- Ajout des contrats prospectifs des backends JavaScript, JVM et BEAM, sans revendiquer leur implémentation depuis la MIR.
- Index documentaire synchronisé.

## 2026-12-28 — Vérifications de bornes du codec réseau

- Les sérialiseurs et désérialiseurs vérifient les longueurs par soustraction après validation de l'offset, sans addition susceptible de déborder.
- Les offsets corrompus et les longueurs hostiles sont rejetés avant tout accès mémoire ; tests de régression avec `maxInt(usize)`.

## 2026-12-28 — Architecture convergente HoTT, QTT, MPST, River et OTP

- Port propre du document de convergence : contrats de frontière, ordre de construction du noyau, limites MPST/OTP/River, statuts de preuve et trajectoire de compilation WASI auto-hébergée. Le document distingue explicitement propositions, code existant et garanties démontrées.

## 2026-12-28 — Correction du statut réel des capacités


- Correction de la matrice des contrats : `cap_acquire` n'est pas un no-op et le kind universel `any` a été retiré.
- La limite de sécurité restante est l'acquisition self-service sans politique de grants fournie par l'hôte ; ce mécanisme ne constitue donc pas un sandbox.
- Les contrats sur les effets et capacités restent hors périmètre tant que l'autorité d'acquisition n'est pas imposée par l'hôte.

## 2026-12-28 — Audit des continuations et conformité WASI

- Clarification des garanties réellement offertes par le prototype symbolique de capture/restauration : ni one-shot sûr ni multi-shot sûr, et aucune preuve de transfert d'ownership QTT.
- Ajout de gates explicites avant intégration au scheduler : consommation/invalidation ou clonage `ω` typé, tests de double reprise, abandon/libération et transfert d'ownership.
- Distinction des niveaux de conformité WASI : WIT parsé, bindings générés, composant émis, composant exécuté et sémantique de frontière testée.

## 2026-12-28 — REPL type-driven et état réel de l'inférence

- Ajout d'une spécification de première classe pour le REPL type-driven : exploration, contexte, holes, preuves, évaluation sûre et intégration HDE.
- Mise à jour du chapitre 3 pour distinguer la reconnaissance de littéraux, l'inférence partielle `Infer.typeOf`, le stub distinct `TypeEnv.infer` et les stubs de `DependentChecker`.
- Retrait des exemples qui présentaient l'occurs-check et la généralisation polymorphe comme des garanties déjà acquises.
- Les jalons du REPL exigent désormais un checker effectif, des diagnostics structurés et des tests négatifs avant d'afficher « vérifié ».

## 2026-12-27 — Lawcheck : lois algébriques et round-trips bidirectionnels

- Ajout de combinateurs Heaven-native pour propriétés unaires/binaires, commutativité, associativité et involutions.
- Ajout de `check_roundtrip`, qui distingue explicitement les deux directions d'une transformation inverse.
- Tests ajoutés ; ces campagnes restent des vérifications par échantillonnage, pas des preuves universelles.

## 2026-12-27 — Première tranche MIR M0 : liaison des signatures

- Index stable des signatures déclarées dans le Store ; aucune conservation de pointeur invalide après réallocation.
- Métadonnées de liaison explicites sur les définitions MIR : absent, arité incompatible, paramètres incompatibles ou attachée.
- Préservation testée des types déclarés et des cinq quantités `erased/zero/one/omega/linear` au CoreLowerer.
- Limite : pas encore de table complète par registre, ni de vérificateur MIR typé/SSA/QTT.

## 2026-12-27 — Traversée des choix MPST polarisés

- Les choix polarisés sont isolés dans `stdlib/mpst.hvn` (`STSelect` / `STOffer`) pour préserver sans changement l'algèbre historique `stdlib/mpst.hvn`.
- `labels` et `project_side` traversent désormais les deux branches de `STSelect` et `STOffer`.
- Tests ajoutés pour les labels et les projections directionnelles.
- `MTChoice` multipartite reste explicitement non polarisé : pas de fausse revendication de projection globale correcte.

## 2026-12-27 — HCF : première tranche CIDv1

- Ajout du parsing strict CIDv1 (base32 minuscule, sans padding), des codecs raw/DAG-CBOR et des multihash SHA2-256/BLAKE3-256.
- Vérification du contenu par digest, décodage canonique des varints et refus explicite des formats/algorithmes non supportés.
- Encodage sans allocation implicite avec buffers fournis par l'appelant ; limites documentées de 36 octets binaires et 59 caractères base32.
- Ajout de `Cid.verifyBounded` : contrôle de taille avant hachage, sans allocation, avec erreurs distinctes pour quota, version et digest.
- Tests de vecteurs connus, aller-retour, corruption, troncature, débordement, canonicalité et capacité des buffers.
- Cette tranche ne fournit pas encore DAG-CBOR, CAR, ContentStore, transport réseau ni confiance éditeur.
- Ajout du contrat de conception `_hcf_store.md` : quotas obligatoires, vérification avant admission, staging non visible, publication atomique et rollback ; aucune implémentation persistante n'est revendiquée.



## 2026-12-27 — QuickCheck v2 : rapports et shrinking borné

- Conservation de l'API `check` v1 et ajout de `check_seed` pour contrôler la reproductibilité.
- Ajout de `check_report` : index du premier échec, seed et contre-exemple.
- Shrinking générique piloté par un shrinker Heaven pur, avec budget total de candidats pour garantir la terminaison.
- Le résultat est minimal relativement au shrinker et au budget, pas globalement.
- Tests ajoutés ; validation CI sur le HEAD rebasé en attente.

## 2026-12-27 — Premier émetteur SMT-LIB QF_LIA

- Ajout d'un sérialiseur pur, déterministe et borné pour un sous-ensemble Bool/Int QF_LIA.
- Validation des sorts, identifiants de symboles et racines d'assertions ; rejet des symboles dupliqués et nœuds invalides.
- Tests golden/déterminisme et cas de refus.
- Aucun adaptateur Z3/cvc5, connexion typechecker ou certification ProofCore n'est revendiqué.
## 2026-12-27 — Audit de l'intégration runtime WebRTC

- Précision documentaire : le backend C++ libdatachannel et l'ABI moderne sont présents et liables, mais le runtime appelle encore le shim historique dont l'envoi est inerte.
- `NativeWebRTC` n'est pas encore raccordé au bridge, à la signalisation TCP ni à la file applicative ; aucun P2P entre deux processus Heaven n'est revendiqué.
- La suite requise est le raccordement du cycle SDP/ICE/DataChannel, puis un test bidirectionnel multi-processus incluant fermeture et reconnexion.

## 2026-12-27 — Première tranche du comparateur GREEN & FAST

- Ajout d'un harness natif configurable Heaven/C/Rust/Zig et de deux workloads communs (sum-of-squares CPU et buffer mémoire 8 MiB) avec vérification exacte du résultat avant mesure.
- Compilation mesurée séparément ; warmup exclu ; répétitions, médianes, données brutes, versions, options, commit et empreintes des sources conservés en JSON.
- Mesures optionnelles de durée murale, CPU, RSS et énergie package RAPL ; compteurs absents conservés comme indisponibles.
- Front de Pareto séparé sur durée, RSS et énergie ; tests unitaires du parseur RAPL, du Pareto et des statuts d'exécution.
- Limites explicites : RSS échantillonné, énergie package sensible au bruit système, allocations et octets copiés pas encore instrumentés ; un workload ne constitue pas un classement universel.

## 2026-12-27 — Allocation des positions source sans perte silencieuse

- `Bridge.recordPos` propage désormais les erreurs d'allocation des tables de positions au lieu de les ignorer.
- Le contrôle strict s'interrompt si une plage source ne peut pas être conservée, évitant les diagnostics trompeurs en `0:0`.
- Les contrats et livres v1/v2 précisent cette exigence de correction.

## 2026-12-27 — Références non définies structurées

- Le contrôle strict des noms émet désormais le code `E1001` avec plage source et aide de correction.
- Les positions des identifiants sont conservées depuis Tree-sitter jusqu'au collecteur commun de diagnostics et au LSP.
- La vérification stricte reste opt-in et ses limites de portée sont explicitées ; aucune correction automatique n'est appliquée.

## 2026-12-27 — Compilation Target-Native First

- Ajout du contrat de sélection Reuse/Adapt/Lower/Implement selon la compatibilité sémantique des capacités natives.
- Documentation des profils JVM/JDK 25 et BEAM/OTP 29 comme recherches prospectives, sans revendiquer de backend implémenté.
- Formalisation de la compilation bidirectionnelle, des classes de fidélité Exact/Normalized/Partial/Lossy et des tests de round-trip.
- Chapitre 44, interlude v2, schémas SVG et index des spécifications synchronisés.

## 2026-12-27 — Diagnostics structurés et actionnables (première tranche)

- Ajout des codes stables, des plages source, des aides optionnelles et du signalement explicite d'une collecte incomplète.
- Les erreurs de syntaxe `E0001` et d'arité `E1002` donnent désormais une localisation et une piste de correction.
- Le LSP transporte le code et l'aide, avec échappement JSON correct des chaînes.
- Le contrat complet est défini dans `docs/spec/_diagnostics_contract.md` ; les diagnostics QTT, MIR, capacités, concurrence et runtime restent à raccorder.

## 2026-12-27 — Admission MCP par schéma du registre

- Les appels `tools/call` sont validés avant dispatch contre le `inputSchema` provenant du registre Heaven.
- Les arguments obligatoires absents, les objets d'arguments mal formés et les types incompatibles sont rejetés.
- Le validateur implémente explicitement le sous-ensemble object/properties/required/types primitifs, pas tout JSON Schema.

## 2026-12-27 — Contrat d'interopérabilité SMT-LIB

- Spécification du futur émetteur SMT-LIB depuis des contraintes Heaven déjà typées, avec fragment initial volontairement limité et refus explicite des opérations non prises en charge.
- Z3/cvc5 sont définis comme oracles : `sat` produit un témoin candidat, `unsat` reste une affirmation externe, `unknown` ne conclut rien.
- Provenance, budgets, supervision des processus et vérification indépendante par ProofCore sont des exigences ; aucun émetteur ni adaptateur n'est revendiqué comme implémenté.

## 2026-12-27 — Politique de versionnement de l'écosystème

- Distinction entre jalons produit (`0.1`–`1.0`), incréments techniques (MIR M*, River R*, Hab H*, preuve P*, interop I*) et versions SemVer réellement publiées.
- Versions indépendantes pour Heaven, River, Hab, bibliothèques, ABI, formats et protocoles ; matrice de compatibilité requise pour les bundles.
- Les numéros de roadmap ne sont ni des tags Git ni des déclarations de stabilité. Voir `docs/spec/_versioning_policy.md`.

## 2026-12-26 — Orchestration bornée des moteurs de raisonnement

- Ajout d'un registre d'adaptateurs possédant ses métadonnées et d'un collecteur copiant les preuves et les identifiants de rapport.
- Branchement des moteurs natifs RDFS, Prolog et miniKanren avec budgets d'exécution explicites et rollback des résultats partiels.
- Plafond de confiance contrôlé par l'hôte : `untrusted` par défaut, `inferred` pour le seul adaptateur RDFS intégré ; aucun moteur ne peut s'auto-certifier.
- Extension des identités de provenance aux solveurs SMT, Lean et Rocq ; les connecteurs externes restent à construire.

## 2026-12-26 — Capabilities TLS par opération

- `@tls_connect/read/write/close` exigent désormais des capabilities distinctes ; la connexion vérifie le scope hostname.
- Les exemples HTTPS et Wikidata acquièrent explicitement les quatre droits TLS et conservent `net:close` pour fermer le handle TCP opaque après `@tls_close`.
- Les scopes TLS read/write/close restent globaux dans ce V0 ; l'acquisition des capabilities reste self-service.

## 2026-12-26 — Enforcement des opérations TCP

- Chaque primitive TCP `accept/read/write/close` vérifie maintenant son kind dédié avant l'appel système ; le serveur HTTP Hab acquiert les droits séparément.
- `@net_http_respond`, primitive agrégée qui contournait les contrôles, échoue fermé avec `NotSupported`.
- Tests unitaires ajoutés pour le rejet des kinds croisés et des scopes incompatibles.
- La provenance capability/fd, l'acquisition self-service et l'héritage des droits TLS restent des limites explicites ; aucun sandbox complet n'est revendiqué.

# Changelog du langage

## 2026-12-26 — Durées de vie Store dans Math et TypeChecker

- `Math.integrateExpr` et `Math.simplifyMath` snapshotent leurs IDs frères avant la récursion, qui peut réallouer `Store.pool`.
- `TypeChecker.inferApply` copie domaine/codomaine et argument avant `checkType`, qui peut allouer dans le Store.
- Ajout de trois régressions avec croissance forcée du pool pour l'intégration, la simplification et l'inférence de types.
- L'audit S0 #38 reste ouvert : ces corrections ne couvrent pas tous les consommateurs de slices.


## 2026-12-26 — Bêta-réduction des lambdas de premier ordre

- Le corps d'une lambda de premier ordre est snapshoté avant l'évaluation de son argument, qui peut reconstruire une application et réallouer le pool du Store.
- Ajout d'une régression qui déclenche une seconde application, force la croissance du pool et vérifie le résultat substitué.
- Cette couverture complète le test des lambdas liées à l'environnement ; l'audit S0 #38 reste ouvert.


## 2026-12-26 — Pont mailbox / scheduler par acteur

- Scheduler.wakeActor(actor_id) réveille une tâche bloquée unique après admission d'un message ; les associations absentes, non bloquées ou ambiguës sont rejetées sans mutation.
- Actor.makeTask() reflète le cycle de vie et la disponibilité de la mailbox ; Actor.send() refuse les acteurs terminés.
- Le coordinateur doit encore appeler explicitement le scheduler. Ce jalon n'intègre pas encore Engine.Process et ne constitue pas un runtime préemptif complet.


## 2026-12-26 — Etat d'exécution MIR persistant

- `Commands` alloue paresseusement un `RuntimeState` de 16 Mio au premier `run-mir` ; deux mutex protègent l'initialisation paresseuse concurrente et sérialisent les Machines natives qui le partagent (sans opération sur WASM mono-thread) (verrou sans opération sur WASM mono-thread).
- Les globals i64 et la région guest bornée survivent à la destruction d'une `Machine` ; le fallback `Env` reste mis en cache par Machine pour refléter les mutations ultérieures.
- Une régression écrit un global avec une première Machine et le relit avec une seconde, en vérifiant aussi la continuité de la mémoire guest.
- La persistance est limitée à la durée de vie de `Commands` et au `Store` associé ; aucune persistance disque ni valeur Heaven structurée n'est revendiquée.

## 2026-12-26 — Validation MIR du chemin compile-c

- Le builder direct `compile-c` marque sa fonction racine, vide les lambdas liftées avant exposition et valide le MIR racine ainsi que chaque fonction liftée.
- Le test de régression couvre une closure locale, le lambda-lifting et la validation structurelle de toutes les fonctions produites.

## 2026-12-26 — Formalisation auto-hébergée et interopérabilité Erlang/Pony

- Ajout du contrat de spécification formelle écrite en Heaven et d'un inventaire descriptif du noyau Peano.
- Ajout d'un modèle exécutable de shift/substitution De Bruijn avec 16 cas de régression ; il n'est pas présenté comme une preuve du noyau Zig.
- Définition des frontières d'interopérabilité River avec Erlang/OTP et Pony : messages, acteurs et mobilité sont des niveaux distincts.
- Les passerelles, codecs ETF, adapters Pony et migrations de processus restent à implémenter.



### 2026-12-26 — Intégrité des benchmarks

- Le harness `bench/representation/measure.py` utilise désormais la médiane des répétitions et publie min/max.
- Les codes de sortie, la stabilité des sorties, les résultats attendus et l'accord natif/MIR sont des conditions bloquantes.
- La documentation précise que ces mesures ne constituent pas encore une comparaison compilée Heaven/Zig.
- Aucun résultat de performance n'est revendiqué par ce changement ; la CI valide le script, pas une campagne de mesures sur matériel dédié.


> Les entrées publiées sont classées par date d'événement, de la plus récente à la plus ancienne. Les notes explicitement non publiées sont séparées à la fin et ne doivent pas être lues comme des livraisons intégrées.

## 2026-12-26 — Transfert explicite de payload mailbox

- Ajout de `Mailbox.sendOwned()` : transfert d'un buffer déjà possédé sans copie, avec contrat d'ownership explicite.
- `send()` reste l'API de commodité avec copie ; il délègue désormais à `sendOwned()` et libère son buffer si l'admission échoue.
- Tests : identité du pointeur conservée à travers enqueue/receive et propriété caller conservée en cas de rejet.
- Optimisation locale : aucune revendication d'absence d'allocation globale ni de transfert sans copie entre toutes les couches.

## 2026-12-26 — Convergence Heaven / River / Hab

- Ajout du contrat d'intégration reliant les artefacts conversationnels, le compilateur, River et Hab sans créer de second magasin ni de moteur parallèle.
- PR #105 fusionnée : contrats d'intégrité épistémique et de développement conversationnel, avec distinction explicite entre preuves formelles, observations, hypothèses et propositions.
- Le premier parcours conversationnel reste limité au raccordement CLI Agent → CAS ; l'intégration complète dans Hab n'est pas revendiquée.

## 2026-12-26 — File FIFO de mailbox à dequeue amorti

- `Mailbox.receive()` avance désormais un index de tête au lieu de décaler tous les messages à chaque lecture.
- Compactage linéaire occasionnel du préfixe consommé ; remise à zéro sans copie lorsque la file est entièrement drainée.
- Les limites en nombre de messages et en octets, le FIFO, le transfert d'ownership des payloads et la comptabilité `queuedBytes()` sont conservés.
- Ajout d'un test FIFO avec 192 messages traversant plusieurs seuils de compactage, ainsi que d'un test de `clear()` après lecture partielle.
- Optimisation algorithmique ciblée : aucun gain chiffré n'est revendiqué avant mesure comparative.

## 2026-12-11 — Motifs imbriqués récursifs en MIR

- ✅ `desugarClauses` accepte les motifs de constructeurs imbriqués récursivement, jusqu'à 8 niveaux.
- ✅ Vérification ordonnée des motifs : pointeur propriétaire, tag du constructeur, puis champs imbriqués.
- ✅ Liaison récursive des variables extraites des champs de constructeurs, pour les gardes et les corps.
- ✅ Précompilation des fonctions à une seule clause comportant un motif non-variable.
- ✅ Test différentiel `65-deep-nested-pattern.hvn` ; régression `38-nested-ctor3`.
- ✅ Validation différentielle : 70/70 sur QBE, MIR et WASM/Wasmtime ; aucun échec de l'interpréteur AST.
- ✅ Plusieurs branches de dispatch évaluent désormais via `Engine.eval()` plutôt que d'appeler directement l'évaluateur récursif.

## 2026-12-07

- ✅ Syntaxe `nom pattern -> Type = corps` : annotation de type de retour par clause
- ✅ Syntaxe `nom pattern | garde -> Type = corps` : type retour + garde
- ✅ Parsing et stockage du type de retour dans chaque clause MIR
- ✅ Test : 33-return-type-syntax.hvn — validation des deux formes de syntaxe

## 2026-12-04

- ✅ Liaison des paramètres nommés accessible dans les gardes et corps de fonctions multi-clauses
- ✅ Refacto : liaison des paramètres déplacée dans chaque clause individuellement
- ✅ Amélioration : sortie de test plus propre — masquer `UnsupportedCall` en mode test
- ✅ Vérification précoce : détecter une arité différente entre les clauses d'une fonction
- ✅ Nouveau test : paramètres nommés dans gardes (`even`/`odd` avec garde `n < 0`)


### Modules std
- lib/std/result.hvn : Result a = Ok a | Err Str (4 tests)
- lib/std/io.hvn : count_lines, first_line (7 tests)
- lib/std/stream.hvn : Stream a + map/filter/take (16 tests)
- lib/std/channel.hvn : Channel borné, type L local (14 tests)

### Bug [Int] diagnostiqué
- data C = C [Int] : UnboundVariable
- [1,2,3] top-level : UnboundVariable
- (cons 1 []) top-level : UnboundVariable
- Contournement : type L = LNil | LCons Int L

### Tests
- 176 tests .hvn verts (vs 171 avant)

---

## 2026-11-06 (vendredi, suite) — 5 modules std (41 tests)

## 2026-11-06 (vendredi) — Selfhost : read_file fixé + TCO

### Selfhost runtime
- read_file : raw_alloc+io_read cassé (string vide) → perform "ReadFile" (6/6 tests)
- TCO parse_file (parse_file_go + es_rev) : head -17 passe
- TCO parse_arglist + parse_one_go : head -18 passe
- data multi-ctor : 3 tests régression
- AST head-19 : cyclique (bug data_ctors sur Int/Str)

### 4 faux diagnostics levés
- QTT « 7 sessions » → déjà fait (expr_parser.zig:774, 7/7)
- Curry → fonctionne (5/6)
- Thunks → workarounds ne marchent pas, fix 9a301c7
- read_file « bug parser » → raw_alloc+io_read, pas parser

### Docs
- _existant.md (520 l., anti-faux diagnostics)
- _runtime_gaps.md (1257 l.)
- PROMPT_CONTINUITE.md (351 l.)

---

## 2026-11-05 (jeudi) — LIVRE V2 BOUCLÉ + PUBLIÉ · P1c bouclé

### Livre v2 — 31 chapitres, ~11 100 l., **publié**
- **Partie III bouclée** : `17-handlers`, `23-reseau`, `24-hab` (3 ch., ~840 l.)
- **Partie IV ouverte + bouclée** : `25-outils` (178 l.), `26-selfhost` (187 l.),
  `27-eval` (222 l.), `28-memoire` (248 l.), `29-conclusion` (182 l.)
- **`SUMMARY.md`** navigable, **`G-pieges.md`** v2 (639 l.), 49 SVG (0 manquant)
- **`book.toml`** v2 + `mdbook build` → **publié** sous `/heaven/v2/`
  (`https://aziz-abouchi.github.io/heaven/v2/`)
- **Bandeau `⚠ BÊTA`** dans `01-pourquoi-heaven.md`

### P1c runtime — **bouclé** (4 chantiers)
- **`heaven check` syntax** : exit 1 sur diag, ERROR tree-sitter via `is_error`
  strict (pas `has_error` qui flagge les MISSING cosmétiques). CI-verrouillé §7b.
- **`heaven check` arity** : `app_expr` routé vers `buildCall`, `simple_expr`
  déballé, `msg_pool` dans Typer. `arity mismatch: 'add' attend 2, reçu 1` sort
  correctement. CI-verrouillé.
- **Curryfication** : **confirmée fonctionnelle** (5ᵉ faux diagnostic levé).
  Edge case `(((f a) b) c)` documenté.
- **Thunks top-level** : **fix** `engine_expr.zig` case `.sym` l. 981-990
  (eval clause 0-pattern). `xyz = 3; xyz == 3` passe. 7/7 tests régression.

### 6 faux diagnostics levés par test empirique
1. `fn f(x,y) = ...` **n'est pas** Heaven (tree-sitter refuse `fn`)
2. `add 1` = `app_expr`, pas `call` (tree-sitter)
3. `simple_expr` enveloppe l'identifiant (`buildCall` prenait le wrapper)
4. `payload==0` confond lambdas nommées et 0-arity
5. Curry **fonctionne** (le prompt affirmait le contraire)
6. Workarounds thunks (`f _ = ...`, `(f 0)`) **ne marchent pas**

### CI + tests
- `build.sh` : `mkdir -p site/repl` (fix CI — dossier non versionné)
- `check_all.sh` §7b : 3 tests `check` (clean/arity/syntax-error)
- `tests/hvn-check/` + `tests/hvn-check/thunks.hvn` (7/7)
- `scripts/test_all_hvn.py` : **168 tests .hvn verts** (vs 167)

### Docs
- `docs/spec/_cli.md` (68 l., 15 commandes documentées)
- `docs/spec/_runtime_gaps.md` : §check + §arity + §curry + §3bis thunks + selfhost
  + plan renommage (941 l.)
- `README` + `STATUS` + `status.json` regen (5 nov)
- `PROMPT_CONTINUITE.md` : resync 7×, P1c bouclé, URL live notée
- `deploy.yml` : build + publication v2 sous `/v2/`

### Décisions reportées (documentées)
- Renommage `16-effects` → `17-effects` + cascade : 45 min, 40+ réf. ambiguës,
  plan dans `_runtime_gaps.md`.
- QTT enforced (brancher `LinearChecker` sur `elab`) : ~7 sessions.
- Selfhost complet : ~10 sessions.

---

## 2026-11-04 (mercredi) — P0.5 bouclée + MPST V2a

### CI audit — P0.5 (matin)
- `check_all` couvre **165 tests .hvn** (vs 3 avant).
- **Perf** : 5m42 → 55s (×6.2) — `test_all_hvn.py` parallèle (28s), skip `zig build test` si `.zig` inchangé, retire section 6 redondante.
- D20 whitelisté (bug contextuel, `_bigint_d20_stack.md`).
- Fixtures `tests/imports/cyc_a/b` + `exp_util` documentés (fixtures Zig, `heaven_expr.zig:5316, :5815`).

### MPST V2a
- `stdlib/mpst.hvn` : `STMulti` (MTStep/MTSeq/MTChoice/MTEnd) + `project_mult` (multipartite → binaire).
- 3-party (A→B→C→A) + compat 2-party. 10 tests (`tests/test_mpst_multipartite.hvn`).

---

## 2026-11-03 (mardi) — Propagators V1.2 + Prolog V1 + formalisation + audit CI

### Propagators
- **V1.2** (`e71851b`) : `union_list` + `watch`. 27/27 tests.
- **V1.1** (`bea2b3f`) : `cell_merge_with` + `min_int`/`or_bool`. 21/21.
- Migration infixe complète (`5a2b81f`) : propagator + tests.

### Prolog
- **V1 wildcard** (`77da824`) : `_` → `Q0`/`Q1` via `hole_counter`. 15/15.

### Formalisation
- **Ch. 41 squelette** (`f3d837b`) : `41-semantique-formelle.md` (8 sections).
- **`_core_syntax.md` v0.1** (`747d4f3`) : 3 couches (kernel CIC / runtime / HoTT cible).

### Audit CI — P0
- **`scripts/test_all_hvn.sh`** (`55f96c7`) : 165 tests .hvn (contre 3 avant),
  whitelist 4 documentés.
- Reclassement `cyc_a/b`/`exp_util` : rollback `c3f54b3` (fixtures Zig
  `heaven_expr.zig:5316, :5815`), whitelistés.
- Régression rollbackée : `heaven_eval` (541044f) + `heaven_parse` (f218117)
  — bug `needs_parens`, voir G.43.

### Livre
- `G-pieges.md` : **G.42** (`git add` silencieux) + **G.43** (`needs_parens`).

### P0.5 — suivants
- Fix bigint D20 (itératif ou whitelist permanente).
- Reclassement négatif propre (fixtures Zig à adapter).
- Intégration `test_all_hvn.sh` dans `check_all.sh`.

---

## 2026-11-02 (lundi) — Resync + [32] + G.37/G.39 fermés

### Resync (dette de crédibilité)
- `docs/status.json` : `updated` 2026-10-20 → 2026-11-02, section
  « Progrès récents » complétée (selfhost, OTP, heaven_eval)
- `docs/STATUS.md` : régénéré (`scripts/status_gen.py`)
- `README.md` : `docgen.py` fixé (somme des `Total:` au lieu du
  dernier → `1228/1228` au lieu de `3/3`), chiffres honnêtes

### Fix runtime : `[32]`
- `engine_expr.zig` : `FunctionClause` `[16]`→`[32]`,
  `num_clauses >= 16` → `>= 32`. Les clauses 17-19 de
  `eval_apply2` (`VClosure`, `VRecClosure`, catch-all) étaient
  silencieusement droppées.
- **+14 tests** : `test_eval` 13/13, `test_meta_if` 7/7
- Tag `fix-clauses-32`

### Pièges parser
- **G.37 RESOLU** : `parse_top (TCons (TSymTok name) TNil)`
  → `parse_one` au lieu de `top_named`. `nil`/`true`/`false`
  bare fonctionnent. Tag `g37-resolved`.
- **G.39 RESOLU** : `λ`/`fn` marchent maintenant (était `[16]`,
  pas le host parser).
- **G.38 isolé** : trigger = `"let "` (let+espace) dans string,
  bug host eval pipeline (`heaven_expr.zig`), fix ~1 session.

### Tests disabled (documentés)
- `test_bigint_d20.hvn` : segfault au parse (stack overflow),
  spec `_bigint_d20_stack.md`
- `test_web_ontology.hvn` : panic `net:close`, `_runtime_gaps.md`

### Dette pré-existante
- `zig build test` FAIL + 7 leaks (test_mir_qbe, contrat §6),
  non lié à `[32]`. Session Zig dédiée.

## 2026-10-30 (nuit) — heaven_eval v0.4 + WASM selfhost

### heaven_eval.hvn (71 → 96 lignes)
- v0.2 : `cons/head/tail/nil`, `pair/fst/snd`, `true/false`
  (11 → 16 primitives + VListNil/VListCons/VPrim1V)
- v0.3 : `string_concat` (17 primitives)
- v0.4 : `λ`/`fn` via VLam1 (AST hardcodé, G.39)
- `tests/eval/run.hvn` : harness (8 cas)

### WASM selfhost (tag `selfhost-wasm-v0`)
- mir_wat.zig (G.35) : `call_user` unresolved → stub `i64.const 0`
- wasm_cmd.zig (G.36) : `main = EXPR` port de qbe_cmd
- `main = 42` → `42` exécutable (wat2wasm + node)
- `main = (+ 1 2)` → `3` exécutable

### Pièges (G.35 → G.39)
G.35 call_user WASM, G.36 main= WASM, G.37 1 token → ENil,
G.38 HP let/lambda, G.39 λ/fn string host

### Tags
`selfhost-wasm-v0`, `heaven-eval-v0.2`, `heaven-eval-v0.3`,
`heaven-eval-v0.4`

## 2026-10-30 (soir) — Session selfhost : de Zig à Heaven

### Jalon : selfhost natif (9 tags)
`bin/heaven.hvn` -> ELF x86_64 produit par QBE, exécuté nativement,
affiche du texte via glibc puts, lit argv[1] via ABI SysV, dispatch
CLI via `@strcmp`. **Zéro Zig au runtime.**

### Backend QBE
- `main = EXPR` compilé
- `const_str` + `data $str_N` (strings littérales)
- `@puts`, `@printf`, `@getenv`, `@strcmp` via `extern_call` glibc
- `@argv N` natif (wrapper `l $main(l argc, l argv)`)
- Wrapper `ret %r` (exit code = valeur)

### Parser + WASI
- G.30 fix : strings avec espaces
- G.28 fix : string bindings inlinés
- `armPreemptTimer` stub -> build `-Dtarget=wasm32-wasi` débloqué

### Pièges (G.25 -> G.34)
G.25 multi-clauses, G.26 wrapper void, G.27 eval pollue,
G.28 string binding, G.29 @ parse, G.30 strings+espaces,
G.31 str_pool fn_defs, G.32 @argv ABI, G.32-bis @strcmp,
G.33 @argv fn user, G.34 @strcmp fn user

### Tags
`qbe-main-fix`, `selfhost-v0`, `selfhost-v0.1`, `selfhost-str-v0`,
`selfhost-puts-v0.1`, `selfhost-strings-space-v0`, `selfhost-argv-v0`,
`selfhost-dispatch-v0`, `wasm-wasi-v1`

## 2026-10-30 — Session QBE/WASM/Hab

### Tooling
- `@runtime_stats` : remplace le stub par un compteur réel
  `processes` + `process_mem`. Toutes les mesures précédentes étaient
  fausses.
- Découverte : `range` n'existe pas → benchmarks acteurs invalides.

### Backend QBE (4/5 natif)
- 6 builtins heap : pair, fst, snd, cons, head, tail.
- 3 opcodes Instr : alloc, load_at, store_at.
- Compile `(fst (pair 1 2))`, `(choose 1)`, `(check (pair 1 99))`,
  `(sign -5)` natif.
- phi3 (sign imbriqué) reste UnsupportedOp.

### Backend WASM (v0.1-partial)
- mir_wat.zig émet WAT pour arith/if/fns user.
- Heap → unreachable trap.
- Entry _start WASI absente (3-4 sessions).

### Hab Render (W1, 9/9)
- html_render = cata sur Tree.
- Tests : basic (4/4) + quickcheck (3/3) + smocker (2/2).

### Hab Router (W2, 8/8)
- Lens(RouteState, Child).
- Foncteur Path → A : route_lookup.
- HKT ∀h : router_mk strat.
- Tests : basic (5/5) + quickcheck (2/2) + smocker (1/1).

### Fix
- setrlimit(.STACK, 64 MB) → bigint SIGSEGV fixé, 142/142 verts.

### Pièges
- 22 pièges dans l'annexe G.
- Référence : docs/spec/_runtime_gaps.md (25 sections).

## 2026-10-29 — Session OTP/Hab/Optics/Build (14 tags)

### Perf (3 sessions)
- **Binaire** : 24 MB → 9.2 MB (`.strip = true` dans `build.zig`).
- **Cache Zig réparé** : `std.time.timestamp()` invalidait `options.zig`
  chaque seconde → 1m55s → 0.235s par rebuild (600×). Fix constant.
- **Batch tests** : `runTestDir` spawn 8 workers parallèles (39.6s → 12-19s).
- **Mesure baseline** : `_perf_baseline.md`.

### Bugs runtime majeurs fixés
- **`apply-chain-in-returned-lambda`** (tag `fix-apply-chain`) : `((fst (pair fst snd)) s)` ne réduisait pas. Fix 4 (`apply(X, [])` → X) + Fix 5 (réduire fnode `.apply` avant application). Débloque compose_lens, iso, traversal, lens_mvu_over.
- **`runTestDir` sémantique inversée** (tag `fix-test-dir-semantics`) : `!any_failed` causait exit 0 sur échec. Signal 11 (bigint) invisible. Fix + `.Signal => CRASHED` visible.
- **Parser `lambda x y. body`** (tag `fix-lambda-dot`) : `.` manquait aux séparateurs. Toutes formes marchent (`lambda`, `\`, `λ` × `.`, `->`).

### OTP (30 tests, tags otp-o1 → otp-o2.4, otp-o3)
- GenServer drain-coopératif (cast/call/run).
- link/trap_exit/is_alive/exit (DFS, trap court-circuite).
- 3 stratégies superviseurs (one_for_one, one_for_all, rest_for_one) en dispatch HKT.
- Event-driven trap_exit passif (sup reçoit EXIT dans mailbox).
- **MPST runtime** (tag `otp-o3`) : check_dual, check_protocol, check_no_trace.

### TDD (12 tests, tags tdd-v1, tdd-v1.1)
- `@hole` sentinelle -1, `@is_hole`, `@assert_no_hole`, `refine_tdd`.
- `match1/2/3/list` (contourne `case` grammar-only).

### Hab MVU (13 tests, tags hab-o4.1, hab-o4.2, hab-o4.3)
- **O4.1** : lens MVU (`lens_mvu_get/set/over`), `dispatch_from`, `dispatch_list`.
- **O4.2** : superviseur n enfants (`sup_tick_all`, `sup_tick_at`).
- **O4.3** : app complète (`app_mk`, `app_tick_all`, `app_count`, `app_child_model`). Imports unprefixed (bug `import as X`).

### Optics v1 (tags optics-v1, optics-v1c, fix-apply-chain)
- `view`/`set_via`/`over`, `lens_fst`/`lens_snd`/`lens_pp_fst`.
- **`compose_lens`** (via Fix 5), `compose_getter`, `iso`, `traversal`.

### `heaven build` (tag heaven-build-v1)
- Bundler multi-fichiers : scan récursif + résolution `import` topologique + concat.
- `heaven build <dir|file> -o <out.hvn>`.
- Test : bundle de `hab/` → `heaven test` 60/60.

### Check v1 (tag check-v1)
- Arity mismatch + literal-as-function + partial-lambda dans `evalAssertionNative`.
- Faux positifs lambdas corrigés (`num_patterns > 0` requis).

### Book
- Chapitres 28 (OTP), 29 (MPST), 30 (TDD), 31 (Hab MVU), 32 (Hab app), 33 (heaven build).
- 2 SVG : `otp-supervisor.svg`, `tdd-refine.svg`.

### Dettes documentées (`docs/spec/_runtime_gaps.md`, 10 pièges)
1. `module X` casse les imports qualifiés.
2. `import as X` casse les fonctions 2-args (thunk).
3. `lambda x y. body` dot (fixé, garder `->` par défaut).
4. `fst-in-lambda` : `(fst param)` dans closure (fixé via Fix 5).
5. `apply-chain` : `(fst o) s` non réduit (fixé).
6. `zig build` inutile pour `.hvn` (readFileAlloc runtime).
7. `compile-qbe` : 0 builtin dans codegen MIR (chantier 2-3 sessions).
8. `run` multi-message perd des messages (mailbox, chantier 2 sessions).
9. `test_bigint_d20` SIGSEGV (1 session).
10. `check_parens.py` : N lets + body = N+1 closes.

### Découverte `.hvn` runtime
- `std_loader.zig:57` utilise `readFileAlloc` (PAS `@embedFile`).
- Modifier un `.hvn` → 0 rebuild Zig. Gain 30 min/session × 20 sessions.

## 2026-10-27 — proto2 corrigé

- `core/test_suite.hvn` : `proto2_run_drains` et
  `proto2_two_procs_run` **passent** (98/98). Cause racine : `run()`
  construisait `new_env` (state/msg) mais évaluait le body du handler
  avec `engine.env` (global) → `UnboundVariable` masqué par
  `catch id` dans `interpForAssert`. Fix : swap `engine.env` autour
  de `evalWithBudget`. Commit `8c64a31`.

## 2026-10-26 (session préemption + selfparse)

### Préemption WASI (Option A)
- `wasi_main.zig` : `--eval-file <path>`, `--fuel <n>`.
  Point d'entrée WASI réel (`wasm_entry.zig` = freestanding).
- `(@arm_preempt 0)` + `count 100000` → `SuspendRequested` sous wasmtime.
  Mécanisme : fallback horloge (`hasClock()` = true pour `wasm32-wasi`).

### test_selfparse.hvn (Option C.1)
- 3/3 actifs. Ajout `equation simple` (`foo x = x` → `EBind`).
  `pattern imbrique` `-- SKIPPED` (`B-v1` : patterns imbriqués non
  supportés par `heaven_parse.hvn`).

### Scheduler abort-relaunch (Option B)
- A-3a validé : `current_state` préservé sur préemption
  (`.suspended` sans `pending_capture` → `.preempted` sans reset).
- `tests/test_abort_relaunch.hvn` (5 cas dont T4 discriminant).
- Limitation : stall si calcul > budget par itération (reprise
  exacte = A-3b, cf. `_capture_eval.md`).

### @disarm_preempt (bonus)
- Magic symétrique de `@arm_preempt`. Reset `preempt_armed` et
  `last_preempt_ms`.

## 0.6 — 2026-10-24

**Emancipation : parseur infixe en `.hvn` (E1.1).**

- `lib/parse/infix.hvn` : parseur infixe minimal (`+ - *`, parens,
  precedence). 12 tests. Pipeline `.hvn infixe -> HP.lex -> AST S-Expr
  -> heaven_eval`.
- `lib/qtt/linear.hvn` : facade QTT (0/1/omega), 8 tests.
- `lib/hott/path.hvn` : facade Path rank-1 (refl/sym/trans/ap), 14 tests.
- Grammar tree-sitter : `path_constructor` (HIT HoTT).
- `lib/syscall/linux_x86_64.hvn` : constantes litterales, `write_str`.
- `docs/spec/_emancipation_roadmap.md` : 10 phases E1->E10.
- Decision : surface = infixe uniquement, S-Expr = interne.
- E1.2 (`if/then/else`) bloque (cycle `parse_atom`/`parse_if`).
- `lib/heaven_eval.hvn` : +primitives `== != > <= >=` via table plate
  (`prim_ops` + `in_list`). 16 tests (`test_heaven_eval_prims`).
- `docs/spec/_cascade_if_bug.md` : cascade `if` > 5-6 niveaux crash
  le parser (3 cas : `eval_sym`, `is_cmp`, cycle E1.2).
- Nettoyage : 8 `.bak` supprimes, `/tmp` vide.

## 2026-10-24 (emancipation + E1.1)

### Livre
- `lib/parse/infix.hvn` (E1.1) : parseur infixe minimal, 12 tests.
- `lib/qtt/linear.hvn` : facade QTT (0/1/w), 8 tests.
- `lib/hott/path.hvn` : facade Path rank-1, 14 tests.
- Grammar tree-sitter : `path_constructor` (HIT HoTT).
- `lib/syscall/linux_x86_64.hvn` : constantes litterales, `write_str`.

### Decision
- Surface = infixe uniquement, S-Expr = interne.
- Pipeline : .hvn infixe -> HP.lex -> AST S-Expr -> heaven_eval.
- `docs/spec/_emancipation_roadmap.md` : 10 phases (E1->E10).

### Bloque
- E1.2 (if/then/else) : cycle parse_atom/parse_if. Audit 8 blocs.

## 0.5 — 2026-10-21

**Écosystème `.hvn` fonctionnel** :
- `lib/syscall/linux_x86_64.hvn` : getrandom, read, write, openat via `raw_syscall`
- `lib/time.hvn` (7/7), `lib/random.hvn` (8/8)
- `lib/json_rpc.hvn` (13/13), `lib/lsp/` (4 modules, initialize E2E)
- `lib/mcp/` (5 tools E2E : echo, time_now, time_ms, fs_read, count_chars)
- `lib/web/ontology.hvn` : DBpedia Lookup live (13/13)

**Fixes `.zig`** :
- P0 parser multi-S-expr même ligne (`(print "A")(print "B")`)
- `+` sur strings (`"a" + "b"` = `"ab"`)
- `evalCmp` bytes-strings (pas Sym IDs)
- `base.hvn` reformaté (std_loader charge propre)

**Bugs documentés (pas fixés)** :
- `let + recursion` = ExecutionFailed (5 discriminants, `_qtt_runtime_bug.md`)
- `let-chain > 5-6` casse dispatch (web_lookup 6e tool, loop MCP)
- `target_os` sans parens = symbole bare

**Livre** :
- Restructuré en 4 parties (Découverte, Pratique, Théorie, Sous le capot)
- 66 illustrations (0 orpheline)
- `SUMMARY.md` avec table des versions

---

# Changements récents

## 2026-10-21 (session OS Phase 1B + diagnostics Zig)

### Modules `lib/` livrés
- `lib/os/scheduler.hvn` : +`drop_id`, +`run_n` (5/5 tests).
- `lib/os/kernel.hvn` : +`KernelQ`, `kernel_q_tick`/`_current`/`_disk_size`
  (6/6 tests). Régression Kernel 1A intacte (12/12).

### Diagnostics Zig (sessions dédiées à venir)
- **`let-in-if`** : SEGV parser dès qu'un `let` est en `then` ou `else`
  (non-récursif confirmé). Helper hoisté = OK. Règle documentée.
- **Runner** : SEGV ~23 statements, `heaven.eval` sans reset arena.
  `test_parser.hvn.skip` documente, `splitTopLevelEq` innocenté.
- **MCP loop** : `read_stdin 0` → `@intCast` sur errno négatif ;
  `F.parse_body ""` → assert sur EOF. `serve_once` = 1 frame.
- **MCP `web_lookup`** : incompatible `precalc+pick` (I/O réseau x7).

### Baseline
- 10/10 fichiers `tests/*.hvn` verts (éval, meta, parser lit,
  selfparse, mcp, mcp_tools, scheduler, kernel 1A, kernel Q).
- 5 commits : `c1294e1`, `7df7a01`, `0552fde`, `fb2098d`, `8a97df9`.

## 2026-10-20 (soir) -- TLS, DNS, open data, effects

### TLS (OpenSSL FFI)

- `src/platform/tls.zig` : SSL_CTX_new, SSL_new, SSL_set_fd,
  SSL_connect, SSL_read, SSL_write, SSL_shutdown. SNI via SSL_ctrl.
- 4 magics : `@tls_connect fd host`, `@tls_write h data`,
  `@tls_read h`, `@tls_close h`.
- `@tls_read` buffer dynamique (cap 16MB, chunks 16KB).
- `src/platform/tls_stub.zig` pour wasm (error.Unsupported).
- Test : `wikidata_live.hvn` retourne `HTTP/1.1 200 OK` (Wikidata).

### DNS parametre

- `dns_qname(host)` : encode generique (string_split + @char_string).
- `dns_resolve_a_com(host, server)` : serveur explicite.
- 6/6 tests offline (`test_dns_qname.hvn`).

### Stdlib

- `stdlib/effects.hvn` : `resume k v = (k v)` (alias .hvn).
- `stdlib/ontology.hvn` : RDF/KB en .hvn pur. 14/14 tests + Socrate.
- `stdlib/net/urlencode.hvn` : RFC 3986. 9/9 tests.
- `@char_string`, `@store_*` (5 magics).

### Book

- ch. 6 §11 `resume` explicite.
- ch. 11 §7 ontology .hvn, §8 open data, §9 ontologie live.
- B-erreurs : magics non reexportes par import.

### Baseline

Debug=0, TEST=0, RF=0, wasm_freestanding=0, wasm_wasi=0.
`test_bigint_d20` isolé KO (pre-existant, memoire 175 Mo).

## 2026-10-20 (matin) -- REPL, VFS, serveur HTTP pur, Fantasy Land, closure fix

### Book / REPL web

- **site-url="/heaven/"** : 404.html avec chemins absolus corrects
- **iframe REPL** pointe vers `/repl/index.html` explicite
- **VFS** : `/repl/core|stdlib|lib|tests/*.hvn` servis depuis leur vrai
  chemin (pas depuis `public/`). 0 fichier manquant au chargement.
- **cache-buster** : `extractHttpPath` strip `?` et `#` (`/repl/heaven.wasm?t=123` marche)

### Serveur HTTP en Heaven pur

- **`http_server.hvn` v1** : routing infixe (`if (string_ends_with p ".css") then ...`),
  4 routes statiques (`/`, `/common.css`, `/repl.html`, `/heaven.wasm`) — 200 OK.
- **`go.sh`** : `HEAVEN_NO_LEAK_CHECK=1` par défaut (threads démons).
- **`HEAVEN_NO_REPL=1`** : mode serveur-only sans SIGTTOU.

### Parser

- **`parsePostfix .str`** : `if (fn arg "str") then` marche (P0 résolu).
- **`string_ends_with`** retourne Bool (pas Int 0/1).

### Stdlib (`.hvn` pur, HKT V1b)

- **`fantasy_land.hvn`** : 10 classes Fantasy Land (McKenna) — Setoid, Ord,
  Semigroup, Monoid, Functor, Apply, Applicative, Chain, Monad, Foldable.
  13/13 tests.
- **`optics.hvn`** : Lens/Prism/Iso (Kmett simplifié) — 12/12.
- **`free.hvn`** : Free monad tag-encoded (Lonsdorf) — 6/6.
- **`transformers.hvn`** : MaybeT (Wilson) — 6/6.
- **`profunctor.hvn`** : partiel (dimap/lmap/rmap/pcompose).

### Runtime (Zig)

- **Capture de closure** : `mk_adder n _ = (lambda x -> (+ x n))` capture `n=3`.
  Fix `bound_syms` dans `evalFunction`. 8/8, 4/4, 2/2, 3/3, 8/8 sur 5 tests.
  Cas résiduel (ctor pattern 2-arg + ctor body) SIGSEGV, tracé.

### Baseline

ReleaseFast `--run-tests` = 0 fail. Debug = 0. wasm×2 = 0.

## 2026-10-19 (cloture) -- is_command, js_ollama_query, http_server.hvn v0

### Fix parser / evaluateur

- **`is_command`** (commit `51bf59a`) : les prefixes `help`, `stats`,
  `theorems`, `rules` (minuscule, sans espace) etaient traites comme
  commandes REPL. `helper _ = 42` silencieusement skippe. Toute une
  classe de noms de fonction mangee. Fix : match exact ou prefixe
  avec espace.
- **`js_ollama_query`** (commit `d8a33e8`) : le wasm freestanding
  importait `env.f` (nom de l'identifiant Zig) au lieu de
  `env.js_ollama_query` (nom du host JS). LinkError dans le REPL
  web. Fix : renommer l'extern dans les deux branches.

### Serveur HTTP en Heaven pur

- **`http_server.hvn` v0** (commit `2c35724`) : serveur multi-client
  en `.hvn`, 30 l. `@net_listen` + loop recursive + `@net_accept` +
  `@net_read` + `@net_write` + `@net_close`. Repond `hi`.
  Test : `curl http://127.0.0.1:8080/` -> `hi`.
- **`string_ends_with`** ajoute a `stdlib/string.hvn` (5/5 tests),
  avec warning documente (SIGSEGV en condition d'`if`).

### HKT V1b (pas 3)

- `@resolve_instance` et `@dispatch_instance` acceptent `.sym` en
  plus de `.lit.str` : `fmap List f xs` (commit `4841c6b`, 3 tests).
  V1b total 11 tests verts.

### Contraintes parser identifiees

- `string_eq` en condition d'`if` dans helper local -> SIGSEGV.
  `==` infixe OK. Voir `_syntax_gaps.md` section 2026-10-19.
- let-chain >= 3 niveaux dans helper -> valeur fausse.
- Forward ref de helpers -> mauvaise branche.

### Refutations

- **B3** entierement refute : le "3 bugs let-chain" venait de
  `is_command` qui mangeait `helper*`. Vrai fix : `normalizeLetChain`
  (`66f0b32`) pour le top-level run.
- **B2** entierement refute : les heredocs bash un-escapent `\n`
  avant ecriture. `printf` preserve. `\n`/`\r\n` marchent.

### Baseline

- ReleaseFast `--run-tests` = 0 fail (Debug = 3 crashes connus :
  test_parser, test_hashmap, test_bigint_d20).
- wasm32-freestanding = 0, wasm32-wasi = 0.

## 2026-10-19 (fin de session) -- HKT V1b 1+2, E5, B3 cutoff

### HKT V1b (matching structurel)

- **`@resolve_instance C T op`** -> `op_T` ou "". Table `instance_pairs`
  de V1a. Pas d'inference. 4 tests.
- **`@dispatch_instance C T op args...`** -> `op_T(args...)`. Type T
  passe en argument string (`fmap "List" f xs`). 4 tests (empty/
  one/multi + resolve intact).
- Décision : option A (matching structurel) retenue, cf. D-HKT1.

### E5 (partiel)

- **`bridge.zig`** : retire `matrix`/`fab` fields, imports
  `matrix_lib`/`autofab`. `startVesselServer(heaven, port, exiting)`.
  `main.zig` wrapper allégé.
- **E5-bis** : `main.zig` porte encore `Matrix.init`/`bob_loop`/
  `syncMatrixWithFile`. Extraction `bob_loop` = session suivante.

### B3 (let-chain) -- cutoff

- **FIXÉ** : `normalizeLetChain` top-level `heaven.eval` (`66f0b32`).
  `heaven run script.hvn` avec let-chain 2/3 niveaux OK.
- **KO** : let-chain helper `f _ = (let ... in let ... in body)`,
  `parseBodySmart`/`convertLetIn` non couvert.
- **NOUVEAU BUG** : `helper _ = 42` + `(helper 0)` en `heaven run`
  -> `ArityMismatch`. Probablement `splitStatements`/`runEvalFile`.
  Bloque E4b.
- **Tuto** : `docs/tutorials/no_let_chain.md` (workaround `fn`/`seq`).

### Baseline

- Debug=0, `zig build test`=0, ReleaseFast `--run-tests`=0 fail,
  wasm32-freestanding=0, wasm32-wasi=0.

## 2026-10-19 -- HTTP fullstack E3, JSON objects, baseline ReleaseFast

### Vessel / HTTP

- **E3a** : `serveTelemetry` délègue à `telemetry_store.render`.
  `WebBridge.store: *expr.Store`.
- **E3b** : `didSave` lit le fichier, split en statements,
  évalue via `Heaven.eval`. `WebBridge.heaven: *Heaven`.
  `syncMatrixWithFile` (stub) n'est plus appelé.
- **E3c** : dédup `heaven_expr`/`heaven_expr_mod`, retire
  `main_mod` orphelin de `bridge.zig`.

### JSON

- **H1/H2 clos** : le "bug" objects était un artefact de
  construction de string dans les tests (`\"` reste littéral en
  Heaven, 2 octets). Discriminants `test_disc2/3a/3b/5` : pattern
  OK, import qualifié OK, parser OK, lookup OK.
- Tests objects réels (`test_json_v1.hvn::mk_obj` via `poke_byte`),
  12/12.

### CI / baseline

- **3 crashes runner Debug-only** identifiés (`test_parser`,
  `test_hashmap`, `test_bigint_d20`, SIGSEGV). ReleaseFast = 0
  fail. Tracés dans `_runner_crashes_2026-10.md`. Priorité basse.
- Baseline 2026-10-19 : Debug build = 0, `zig build test` = 0,
  ReleaseFast `--run-tests` = 0 fail, wasm32-freestanding = 0,
  wasm32-wasi = 0.

## 2026-10-16 — Session marathon

Voir `docs/CHANGELOG_SESSION_2026-10-16.md` pour le détail complet
(10 chantiers, dettes tracées).

## 2026-10-15 (soir) -- Self-hosting : TCP, UDP, bitstrings P3

### Decisions
- **D-SH4** : pas de Zig std dans le code portable.
  `raw_syscall` ou `std.os.linux.syscall` uniquement.
- **D-SH1/2/3** : TLS via OpenSSL FFI, persistance Bitcask-like,
  IA via ONNX FFI.

### Livre
- **N1** : TCP client (@net_socket, @net_connect). Tests 5/5.
- **N1bis** : listen/accept/read/write raw syscalls. HTTP 13/13.
- **P3 bitstrings** : non aligne + /little + rest:bits. 74/74.
- **N2** : UDP socket (@net_socket_udp, @net_sendto, @net_recvfrom).
  DNS pur Heaven en cours (bloque par escape \x).

### Specs
- _selfhosting_roadmap.md : plan 9 etapes.
- _magic_0arg_gap.md : magics 0-arg strippes en RHS de let.
- _string_escape_gap.md : escapes \x non supportes.

### Book
- Chapitre 24 : Reseau.

## 2026-10-15 -- VFS, WASM 8 apps, book, fix type

### WASM / Web

- **wasm32-freestanding** : build exit=0 (contenu reel de wasm.zig
  restaure, `js_env` par alias).
- **8 apps Vessel** exposees : REPL, IDE, Dashboard, Docs, Tests,
  E-Graph, Process, Debugger.
- **GitHub Pages** : workflow `deploy.yml` (book + apps).
- **VFS** : 85 fichiers `.hvn` charges via fetch + manifest.
  `js_vfs_read_file` / `js_vfs_copy_buffer`.
- **`:load`** dans le REPL web : lit un fichier via le VFS et
  evalue chaque ligne.

### Book

- **Chapitres 19-23** : Algebres (Fantasy Land), HKT, CAS & E-Graph,
  HoTT, Validation.
- **5 SVG** : 19-algebras-chain, 20-hkt-functor,
  21-egraph-saturation, 22-hott-vs-cic, 23-validation-vs-result.

### Fix

- **`type true/"hello"/3.14`** retournaient `?`. Pre-reconnaissance
  directe des litteraux dans `typeOf`.
- **Separateur cmd/args** dans `repl.html::dispatch` (le wasm
  concatenait `"loadcore/std/list.hvn"`).
- **`File.content` + `Dir.openFile`** branches sur le VFS.

## 2026-10-14 -- C3 preemptif (D31), A-3a

### C3 -- Scheduler preemptif

- **Safepoint + budget de reductions** : `engine.reductions`
  decremente a chaque pas d'evaluation. A 0 -> `SuspendRequested`.
- **Fix livelock** : `schedule` avec budget insuffisant provoquait
  un freeze systeme. Fix A (garde budget==0) + Fix B
  (`.preempted` au lieu de `.blocked`).
- **`@budget_left`** : magic de cooperation budget-aware.
- **A-2** : hook capture conditionnel (`engine.capturing`) dans
  `evaluate`. Inerte en usage normal.
- **A-3a** : `TaskState.preempted` -- tache retriable au prochain
  `schedule`.

### Docs

- D31 + 3 addendums (`DECISIONS.md`).
- Specs : `_preemptive.md`, `_capture_eval.md`,
  `_cooperative_budget.md`, `_let_syntax.md`.
- Book : chapitre 13 (Concurrence) nuance.
- CI : `HEAVEN_NO_LEAK_CHECK=1` (aligne sur build.sh).

### Tests

- scheduler 3/3, preemptive 12/12, coop 4/4, split 3/3.

## 2026-10-09 (soir) -- Série Kmett + first-class + hex

### Série Kmett -- 4 chapitres, 3 modules

- **Ch14 -- Schémas de récursion** : `core/std/recursion.hvn`.
  `cata` (consommer), `ana` (générer), `hylo` (les deux), `para`
  (accès à la sous-structure). 22/22 tests.
- **Ch15 -- Optiques** : `core/std/lens.hvn`. Une lens est un couple
  `(getter, setter)`. `view`, `set_via`, `over`. 12/12 tests.
- **Ch16 -- Free monads** : `core/std/free.hvn`. AST d'opérations
  interprétable. Deux interpréteurs : `run_stack` (évaluation sur
  pile) et `run_trace` (collecte des logs). 14/14 tests.
- **Ch17 -- Catégories** : conceptuel. Foncteurs, monades,
  adjonctions, Yoneda. Documente pourquoi Heaven v0 ne peut pas
  (HKT, classes, quantification).

### Fix runtime -- fonctions first-class (`2810cc7`)

`((fst (pair g h)) 5)` échouait alors que `(let f (fst (pair g h))
(f 5))` marchait. Cause : dans `evaluate(.apply)`, la reconstruction
d'un `apply` gardait `span_a` avec l'opérateur original. 9 lignes.
Débloque les optiques, free monads, DSLs.

### Fix parser -- littéraux hex + parens triviales

- `0xFF` était tokenisé en `0` + `xFF` (deux tokens), produisant
  `(0 xFF)`.
- `parseFloat` acceptait `0x1` comme hex float C99 → `.float=1`.
- `(1) == 1` échouait (parens autour d'un atome produisaient un
  `apply` fantôme).

Corrigé dans `6fe55ec` + `0881c93`. `tests/test_parser_literals.hvn`
(23/23). Deux bugs préexistants débusqués au passage.

### RFC-0002 -- Bitstrings

- 4 magics bitwise (`band`, `bor`, `shl`, `shr`).
- P1 destructuration `<<x:4, y:8>>` -- 15/15.
- P2 construction `<<4:4, 5:4>>` -- 28/28 cumulés.
- P0 partiel : EBNF dans `GRAMMAR.md`. Tree-sitter différé (conflit
  GLR irréductible).

### Serveur HTTP statique (v2)

`core/http.hvn` remplace le hello-world par un vrai serveur de
fichiers statiques (~80 lignes) :

- Lit la requête (`io_read` + `string_of_bytes`).
- Extrait le path (`string_index_of` sur l'espace).
- Normalise : path terminant par `/` → `index.html`.
- Sert `src/vessel/public<path>` (`io_open` + `io_read`).
- 404 si absent, boucle infinie via `http_serve_loop` (TCO).
- Entrée : `http_serve unit`.

Usage : `./zig-out/bin/heaven run serve.hvn` puis
`curl http://localhost:8080/egraph-viz/`.

Permet de voir la viz egraph-viz (Qwen) en local, 100% Heaven.

### Book -- réorganisation

- Changelog avant les annexes (pas en préambule).
- Under the Hood en dernier chapitre (18).
- 8 transitions narratives ajoutées entre chapitres.

## 2026-10-09 — Chantier D21 : Unification du Lowering (100% complété)

### Pont Tree-sitter → Expr.Store
- **Statut** : ✅ COMPLÉTÉ
- **Nœuds supportés** : identifier, int, binary, call, pattern, simple_expr, var_decl, lambda
- **Commits** : `440a002` (let ... in), commit lambda
- **Impact** : Le pipeline principal peut désormais utiliser exclusivement le pont Tree-sitter pour toutes les primitives de base

### Lambdas
- Support du style classique : `\x. body`
- Curryfication automatique pour multi-paramètres
- Intégré dans : `03-syntax-in-functions.md` (à enrichir)

## 2026-10-08 (suite)

### Jalon 2 -- Structures de donnees en Heaven

- `core/std/array.hvn` : array mutable via raw_alloc. Push auto-resize.
- `core/std/string.hvn` : substring, index_of, starts_with. 15 tests.
- Magic `string_of_bytes(ptr, len)` pour construire une string depuis
  un buffer.

### Garde anti-shadowing

Les magics (`if`, `let`, `perform`, ...) ne peuvent plus etre
enregistres comme fonctions utilisateur. Message clair au lieu de
shadowing silencieux.

### Limites parser infix

- `if` prefixe sans parens casse.
- `if` multi-ligne avec `let-in` necessite des helpers nommes.
- Documente dans `docs/spec/_syntax_gaps.md`.

## 2026-10-08 — D8 3a-3-c-b : Scheduler coopératif

- 4 magics : `add_task`, `schedule`, `yield`, `task_state`.
- Scheduler round-robin avec budget par tâche.
- Modèle redémarrable (pas de reprise exacte, cf Voie B).
- 3 tests dans `test_scheduler.hvn`.
- Nouveau chapitre `14-concurrency.md`.

## 2026-10-07

Session fondatrice : **8 decisions structurantes**, ~42 tests nouveaux.

### Syscalls, IO, serveur (D10, D14, D16)

- **D10** : trois chemins d'acces systeme opt-in (A : `raw_syscall`,
  B : `@nom` via libc, C : freestanding `HEAVEN_NO_LIBC=1`).
- **D14** : IO en Heaven. 5 magics fins (`string_ptr`, `raw_alloc`,
  `raw_free`, `target_os`, `raw_syscall`). `io_open`/`io_read`/`io_close`
  dans `core/io_stream.hvn`.
- **D16** : serveur HTTP 100% Heaven. `core/http.hvn` repond sur 8080
  avec `Hello from Heaven`.

### Laziness, streams, BigInt (D12, D17)

- **D12** : laziness (`Tag.thunk` + `delay` / `force` + memoization).
  Streams paresseux dans `core/stream.hvn` (`stream_nats_from`,
  `stream_map`, `stream_filter`, etc.).
- **D17** : BigInt v0 en Heaven pur. `badd`, `bsub`, `bcmp`,
  `from_int`/`from_string`. Preuve : `10^26 + 1 > 10^26`.

### Syntaxe (D15, D18)

- **D15** : `let` magic symbol S-expr `(let name val body)`.
- **D18** : style Haskell multi-ligne. Loader par indentation +
  conversion `let x = v in body` -> `(let x v body)`. Le code devient
  lisible :

      http_serve_once unit =
        let sock = raw_syscall6 41 2 1 0 0 0 0 in
        ...

### Bugs resolus

- Multi-clauses (`parseBodySmart`).
- `force` dangling (`getPtr` apres `evaluate`).
- 3 sites `getPtr + evaluate` (actor, process, module alias).
- Panic `depth -= 1` sur `)` orpheline.
- `evalCmp` sur strings.

### Tests

- `test_stream_lazy.hvn` (8), `test_io_stream.hvn` (4),
  `test_bigint.hvn` (14), smoke 16.

## 2026-10-05

- Documentation mise à jour pour le pipeline HIR des déclarations `data` génériques.
- Ajout de la distinction entre types paramétrés (`List<a>`) et types dépendants (`Vec (n : Nat)`).
- Documentation du nouveau champ HIR `DataDecl.params`.

# Changelog du langage

## 2026-10-02 (après-midi)

### Ordre supérieur complet + compréhensions phase A (`f8e9535`)

Trois bugs racines :
1. **Symbole-fonction = valeur** : `evaluate(.sym)` rejettait
   tout symbole désignant une fonction user (UnboundVariable) --
   le bug « application partielle » du 28/09. `filter isBig ...`
   vivant. test_stream : 28 → 33/37.
2. **`defer env.delete` prématuré (3 sites)** : le corps d'une
   λ peut rendre une valeur différée qui résout le paramètre
   après la sortie -- le delete tuait le binding avant
   résolution. `filter (λx. (big x))` : suspension → résultat
   exact.
3. **Compréhensions phase A** : `(for (x <- xs) [(when p)] e)`
   désucré en texte vers `map`/`filter` du stdlib Stream.
   La forme carrée `[e | x <- xs, p]` et les générateurs
   multiples : phase B/C (tranchages ROADMAP).

Reste ouvert : le parseur de TEST (`parseOrDispatch`) ne
connaît pas λ S-expr -- 2 tests comprehension sur 12.

## 2026-10-02

### Cross-compilation QBE (--target)

- `compile-qbe <src> -o <out> [--target <name>]` : emet l'assembleur
  pour la cible demandee (QBE IL natif). Cibles : `amd64_sysv`,
  `amd64_apple`, `arm64`, `arm64_apple`, `rv64`.
- Sans `--target`, comportement natif inchange (QBE + cc + binaire).
- Verifie : assembleur correct produit pour les 5 cibles.
- Le binaire final pour cible etrangere necessite un cross-cc (non
  gere dans cette version).

### TCO mutuelle etendue - SCC 3+

- `fuseTailSCCs` generalise `fuseTailPairs` : tout SCC (2+ fonctions
  mutuellement recursives en tail) devient une fonction `$scc_N` avec
  tag dispatch a N branches. `findTailSCCs` utilise une fermeture
  transitive (Floyd-Warshall booleen).
- `f 1000000 = 200` sur un cycle `f -> g -> h -> f` (QBE + WASM).
- Non couvert : SCC avec arites differentes, trampolines generaux.
- Non-regression : 2-cycle (`isEven 100000000 = 1`), `fib`, `count_down`,
  `arith`.

### TCO mutuelle (QBE + WASM)

- WASM : `return_call` natif (proposal tail-call, wasmtime 49).
  `isEven 100000000 = 1` sur WASM, sans flag de pile.
- QBE : QBE 1.2 n'a pas de tail-call natif ; la recursion mutuelle
  est traitee par fusion SCC au niveau MIR. Une paire mutuellement
  recursive (a, b) devient une fonction `$scc_N` avec tag dispatch,
  les appels intra-SCC deviennent des appels a `$scc_N` avec tag
  constant. `isEven 100000000 = 1` sur QBE.
- Detection : `MirFunction.findTailPairs()`, dump debug via
  `HEAVEN_SCC_DUMP=1`.
- Non couvert : cycles de 3+ fonctions, trampolines generaux.
- Spec : `docs/spec/_tco_mutual.md`.
- Non-regression : `fib 25 = 75025`, `count_down 100000 = 100000`,
  `arith = 333338333350000` sur QBE et WASM.

### rewriteViaPipeline : convergence structurelle (a0a8485)

La détection de point fixe comparait les Ids -- or le pipeline
ré-alloue de nouveaux Ids à chaque passage, arbres identiques
compris. Break jamais pris : 10 rounds par côté, 20 saturations
e-graph. Fix : structuralEql aux 4 points de convergence.
**t_distrib : 1416ms -> 66ms (21x)**. Saturations : 20 -> 1.

Historique des fonctionnalités du langage. Les entrées sont en ordre
antéchronologique.

## 2026-10-01 (soir)

### Gardes en forme alignee -- continuation de clause (`89ead1f`, fix `b26eb9f`)

- Une ligne top-level commencant par `|` continue la derniere
  equation : memes nom/patterns, nouvelle garde. Pur sucre sur
  les clauses gardees (867ec43).
- Fix bisectione : use-after-free dans setLastEqLhs (hook en tete
  d'evalEquation liberait le LHS pendant que la continuation le
  lisait -- corruption tas, assert double-mapping DebugAllocator).
  867ec43 sain / 89ead1f crash -> memorisation deplacee en fin de
  parcours. Lecon : 28/28 sur la feature ne detecte pas un UAF ;
  la suite complete (convention #6) l'a attrape.
- tests/guards.hvn : 28/28.

## 2026-10-01

### Fix RAPL persistant (scripts/setup-rapl.sh)

- Nouveau script `scripts/setup-rapl.sh` qui detecte la plateforme
  et propose la bonne methode pour rendre lisible
  `/sys/class/powercap/intel-rapl/*/energy_uj` sans sudo (depuis la
  CVE-2020-8694, le kernel restreint la lecture au root).
- Guix System : snippet `/etc/config.scm` a coller, puis
  `guix system reconfigure`.
- NixOS : snippet `configuration.nix`, puis `nixos-rebuild switch`.
- Distro classique (lance en root) : installe
  `/etc/udev/rules.d/99-rapl-readable.rules`.
- `docs/spec/_bench.md` : la section RAPL renvoie vers le script.
- Resout la piste #4 du PROMPT_CONTINUITE.

### Knowledge / RDF / RDFS - POC

- Ajout de `src/knowledge/` : ressources URI/blank/literal, triples,
  assertions, provenance et `KnowledgeStore`.
- `KnowledgeId` reste distinct de `Expr.Id`.
- Ajout d'un reasoner RDFS minimal pour la fermeture transitive de
  `rdfs:subClassOf`.
- La fermeture est non destructive et produit des assertions
  `inferred`.
- Decision architecturale : Knowledge n'est pas un second IR ; tout
  passage vers le calcul Heaven passe par un lowering explicite vers
  `Expr`.
- Le POC ne couvre pas encore Turtle, SPARQL, OWL ou les autres regles
  RDFS.


### Guards sur clauses - `f p | cond = body` (`867ec43`)

- `FunctionClause.guard (?Id)` + `setLastGuard` : aucune signature
  existante modifiee. Extraction `|` a profondeur 0 du LHS,
  evaluation dans l'env des captures, refus -> nettoyage bindings,
  clause suivante (ordre lineaire preserve). `otherwise` = alias
  vers `true`. tests/guards.hvn : 17/17.
- Six bugs de suture corriges au passage : tokenizer LHS decalle
  apres extraction (preuve : les `__curry` comptaient les clauses
  `| otherwise`), split `=` face a `==`/`!=`/`<=`/`>=`, s-expr
  `==` non evaluable par evalMagic (normalisation de tete),
  `std.mem.replace` in-place = corruption de tas (SIGSEGV
  differe, diagnostique au gdb - buffer separe desormais).
- Conventions : #17 `std.mem.replace` exige src != dest ;
  #18 ASCII seul dans commands/patches/commits.
- Tranchages comprehensions poses dans ROADMAP (5 decisions,
  `7be1b81`).

### Tail Call Optimization (QBE + WASM)

- **Self-tail-calls** detectes et transformes en boucle dans les
  deux backends (`mir_qbe.zig`, `mir_wat.zig`). Un bloc est TCO si
  sa derniere instruction est un `call_user` vers la fonction
  courante et que le terminator est soit `ret(dest)`, soit un
  `jump` vers un bloc join pur (`phi+ret`).
- **QBE** : phi nodes d'entree pour les parametres (SSA strict),
  copies via temporaires. `count_down 10000000` compile et tourne.
- **WASM** : `local.set` directs (locals mutables). `count_down
  10000000` tourne **sans** le flag `-W max-wasm-stack=67108864`,
  qui n'est plus requis.
- Non-regression verifiee : `fib(25) = 75025`,
  `arith = 333338333350000`, `loop = 1000000` sur les deux backends.
- Limite : seuls les self-tail-calls sont couverts. La recursion
  mutuelle et les trampolines multi-fonctions restent a faire.

### Fix import readkey (45021e9)

- `interactive.zig` importait `platform/readkey.zig` depuis
  `src/runtime/shell/`, chemin qui ne resout pas. Fix :
  `../../platform/readkey.zig`.

### Ontologie - separation catalogue / semantique (Phases 1-2)

- **Renommage** : `src/core/ontology.zig` -> `src/core/algo_catalog.zig`.
  Le fichier est un catalogue d'algorithmes avec metadonnees de
  complexite, pas une ontologie au sens OWL/DL. Le nom `ontology` est
  libere pour un niveau semantique distinct (`c651fa9`).
- **Nettoyage** du catalogue : import `expr` mort supprime, ownership
  de `Concept.name` documente, `errdefer` ajoute, 3 tests
  (subsomption transitive, choix contextuel, classes d'equivalence)
  (`8c44091`).
- **Creation** de `src/core/ontology.zig` : squelette minimal avec
  `TrustLevel` (asserted/derived/certified), `Provenance`
  (source/source_id/timestamp), `Concept`, `Relation` (5 kinds),
  API `addConcept`/`addRelation`/`isA`/`filterByTrust`, 3 tests.
  Non branche dans `build.zig` - testable isolement via
  `zig test src/core/ontology.zig`.
- **Documentation** : `docs/spec/_ontology.md` passe de 5 questions
  ouvertes a 5 decisions actees.
- **Phases 3 et 4** planifiees : emission SMT-LIB + oracle Z3/cvc5,
  puis alimentation des labels MPST depuis l'ontologie.

### Tests

3 tests Zig ajoutes, executes isolement via `zig test`.

## 2026-09-30

### Compilation native QBE (jalon M3)
- Migration QBE 2021 (miroir figé) vers **v1.2** (release
  officielle c9x.me). Le miroir `andrewchambers/qbe` est abandonné.
- `heaven compile-qbe <src.hvn> -o <bin>` : parse -> MIR ->
  `emitQbe` -> qbe -> cc -> binaire natif.
- `heaven bench-qbe <src> [N] [--loop M]` : wall / cpu / energy
  RAPL / temperature / RSS.
- Compilation des fonctions utilisateur récursives (fib, choose) :
  fix en 3 bugs chaînés (`parseSExpr` pour `<`, `lowerRec`
  uniforme, `precompileUserFns` en 2 passes).
- **Intégré dans** : STATUS, BACKENDS, `_bench.md`.

### Compilation WASM via wasmtime (jalon M2b)
- `heaven compile-wasm <src.hvn> -o <bin.wat>` : MIR -> `emitWat`,
  exécution via `wasmtime run --invoke main`.
- `heaven bench-wasm <src> [N] [--loop M]`.
- `emitWatLoop` pour amortir le bootstrap wasmtime (~5 ms).
- Flag `-W max-wasm-stack=67108864` requis pour la récursion
  profonde (TCO WASM pas encore implémenté).
- **Intégré dans** : STATUS, BACKENDS, `_bench.md`.

### Benchmarking — 3 backends symétriques
- `heaven bench-interp` (in-process), `bench-qbe`, `bench-wasm`.
- Métriques : wall, cpu (RUSAGE_CHILDREN), energy (RAPL),
  temperature (thermal_zone), RSS.
- `bench/run.sh` : compare les 3 backends.
- `bench/progs/{count_down,arith,loop,fib}.hvn`.
- **Intégré dans** : `docs/spec/_bench.md` (méthodologie et
  résultats).

### Résultats marquants
- `count_down 100000` : QBE **0.06 ms** vs interprète 3500 ms
  (~59 000×).
- `fib 25` = 75025 : QBE **1.15 ms** vs interprète 29 824 ms
  (~26 000×).
- WASM (wasmtime) : ~2× plus lent que QBE, plus portable.

## 2026-09-29

### Scoped effects — `bracket` / `local` / `catch`
- Trois magic symbols synchrones : gestion de ressources, shadowing
  local, rattrapage d'erreur.
- `bracket(setup, body, teardown)`, `local(name, val, body)`,
  `catch(body, default)`. Synchrone, pas de continuations.
- 5 tests dans `test_suite.hvn`.
- **Intégré dans** : `docs/spec/_effects.md`, STATUS.

### Concurrence — décisions C1-C5 tranchées
- C1 : hybride sémantique-unifiée (coopératif garanti, préemption
  best-effort native).
- C2 : Option D (lazy closure copy) pour la distribution.
- C3 : reduction budget + safepoints.
- C4 : structured concurrency (scopes).
- **C3 V0+ (2026-10-14)** : safepoint + `@budget_left` (coopération) +
  `TaskState.preempted` (retriable). Tests : scheduler 3/3,
  preemptive 12/12, coop 4/4, split 3/3.
- C5 : sous-scheduler logique dédié.
- **Intégré dans** : `docs/spec/_concurrency.md`.

### Prototypes concurrence
- Prototype 1 : `spawn`/`tell`/`recv` (3 tests).
- Prototype 2-lite : `spawn(fn, init)` + `run(pid)` (2 tests).
- Prototype 3 : différé, nécessite décision continuations
  (`_continuations.md`).

### Migration `Store.applyArgs`
- Helper `Store.applyArgs(node)` + 7 sites migrés.
- Guard informatif `[apply DUP]` dans `store.apply`.
- **Intégré dans** : `docs/spec/_store_invariants.md`.

## 2026-09-25

### Windows — console UTF-8 + tab-completion + raw mode
- `x86_64_windows.zig::initConsole()` : `SetConsoleOutputCP(65001)`
  + `ENABLE_VIRTUAL_TERMINAL_PROCESSING`. Corrige l'affichage
  des caractères accentués (`op├®...` → `opérationnel`) et les
  couleurs ANSI.
- `enableRawMode` / `disableRawMode` (Windows) : `SetConsoleMode`
  sans `LINE_INPUT` / `ECHO_INPUT` / `PROCESSED_INPUT`.
  Tab-completion et flèches historiques fonctionnent.
- Raw mode **encapsulé dans `src/platform`** : `ConsoleRawMode` +
  `enableRawMode`/`disableRawMode` dans `x86_64_windows.zig` et
  `x86_64_linux.zig`. `interactive.zig` n'a plus de `#if OS`
  pour le raw mode (règle : tout le spécifique OS vit dans
  `src/platform/`).



### Type-dep v2e — fix bug silencieux v2d + `holesToEvars`
- **Bug découvert** : `_` est parsé en `Tag.hole`, et
  `unify_proof.unify` ne lie que les `Tag.evar`. Résultat :
  `subst_v2d` restait **toujours vide** entre v2d et v2e
  (`body_used == body`, no-op silencieux non détecté par les
  tests v2d car le pattern matching engine liait les variables
  de pattern indépendamment).
- **Fix** : `Heaven.holesToEvars` remplace les holes par des
  evars frais avant `unify`. Message de succès expose
  `(subst: N)` quand N > 0.
- **Portée honnête** : le mécanisme tourne, mais aucun body
  réaliste n'est affecté aujourd'hui (le body est parsé
  depuis une string utilisateur, jamais d'evar dedans). v2e est
  préparatoire à **v2f** (unification vraie `Vec (n + m)`
  modulo arithmétique).
- 2 tests : `subst:` présent sur type paramétré, absent sur
  type non paramétré.
- **Intégré dans** : `03-syntax-in-functions.md`, STATUS.

### Logic — `fact` / `query` en langage (étape 1)
- `Heaven.kanren` : instance de `kanren_expr.Kanren` (Store-based,
  pas `logic/kanren.zig` qui est `Term`-based).
- `fact name arg1 arg2 ...` : assert un fait dans le KB kanren.
- `query name arg1 ...` : pattern matching simple, `_` = hole,
  retourne le nombre de solutions.
- Utilisables dans un `.hvn` (pas seulement au shell).
- **Note (2026-10-06)** : `?-` Prolog, `:p-fact` et `:p-rule` sont
  désormais exposés au REPL (voir `12-knowledge.md`).
- **Intégré dans** : STATUS.md, ce changelog.

### Architecture — RFC-0001 5/5 (complet)
- Extraction de `import.zig` : `ImportState`, `resolveImportPath`,
  `evalImport` (~270 lignes retirées de `heaven_expr.zig`).
- Cycle `HeavenError` brisé : `ImportError = error{OutOfMemory}`
  local, wrapper dans `heaven_expr.zig`.
- Pattern `heaven: anytype` (déjà utilisé pour `std_loader`).
- `heaven_expr.zig` : 4367 → 4101 lignes.
- Découpage RFC-0001 terminé : `io_handler`, `expr_parser`,
  `hole_runtime`, `unify_proof`, `std_loader`, `import`.
- **Intégré dans** : `10-under-the-hood.md` (enrichi),
  STATUS.md.

## 2026-09-24

### Type-dep v2d — unification d'indexes dépendants
- `Heaven.ctor_results` : ctor → forme canonique du résultat
  (`Nil → "Vec zero"`, `Cons → "Vec (succ _)"`), peuplé dans
  `evalDataDecl`.
- `evalEquation` : unification best-effort via `unify_proof.unify`
  entre `ctor_results[ctor]` et le domaine déclaré ; instanciation
  du RHS sous la substitution avant `registerClause`.
- Tests : `ctor_results` peuplé, acceptation `Cons`, rejet v2c
  (`Nil` vs step), no-op types non paramétrés, end-to-end
  `head (Cons 42 Nil) → 42`.
- **Note** : infrastructure en place ; aucun test actuel ne prouve
  que la substitution **change** un résultat (à valider en v2e avec
  `Vec (n + m)`).
- **Intégré dans** : `03-syntax-in-functions.md`, STATUS.

### Architecture — RFC-0001 4/5
- Nouveaux modules extraits de `heaven_expr.zig` :
  `unify_proof.zig` (API proof/tactics : Ctx, Subst, unify,
  instantiate, rewriteIn), `std_loader.zig` (chargement boot-time
  io.hvn + std/*.hvn).
- Pattern : `heaven: anytype` pour éviter le cycle
  `heaven_expr ↔ std_loader`.
- **Intégré dans** : `10-under-the-hood.md` (à enrichir).

## 2026-09-23

### Types dépendants (surface) — chantier #type-dep
- `data Vec (n : Nat) = Nil | Cons a (Vec n)` : parsing + registre.
- `sig head : (n : Nat) -> Vec (succ n) -> a` : vérification qu'une
  signature Π est bien formée (règle CIC).
- Vérification structurelle des patterns : arité ctor, kind, et
  compatibilité base/step (`head _ Nil` rejeté, `head _ (Cons x _)` OK).
- **Intégré dans** : `03-syntax-in-functions.md`, `A-syntaxe.md`.

### Modules et imports — chantier #module
- `module M` ouvre un namespace.
- `import "path.hvn" [as Name]` charge un fichier et l'alias sous `Name.x`.
- `import Name` cherche `core/std/<nom>.hvn` puis `core/<nom>.hvn`.
- `export foo` : contrôle des alias sous `Name.x`.
- Détection de cycles, `HEAVEN_PATH`.
- `strict on/off` : mode opt-in qui n'enregistre les définitions que
  sous `M.x`.
- **Intégré dans** : `11-modules.md`, `A-syntaxe.md`.

### Tactics — chantier #tactics v1 → v4
- `prove t by { simplify; induction x; rewrite IH }` : bloc composable.
- Tactiques : `simplify`, `reflexivity`, `assumption`, `auto`,
  `cases x`, `induction x`, `rewrite H`, `apply H`, `exact h`,
  `seq`, `try`, `repeat`.
- REPL interactif : `prove t by {` ouvre un prompt `>` avec affichage
  `Goal N/N`.
- Unification simple via `Tag.evar` (métavariables internes).
- **Intégré dans** : `08-proofs.md`, `A-syntaxe.md`, `C-glossaire.md`.

### Stdlib
- Chargés au boot (`core/std/*.hvn`) : `Bool`, `List`, `Option`,
  `Pair`, `Result`.
- **Intégré dans** : STATUS, `01-starting-out.md` (indirectement,
  les exemples marchent).

### Noyau
- `Tag.evar` — métavariables internes (distinctes de `Tag.hole`).
- `Store.pi` — fix d'un bug historique (`payload` = Sym, pas Id).
- Pattern matching : `_` traité comme wildcard (tag `.hole`).
- **Intégré dans** : `10-under-the-hood.md` (à enrichir).

### Architecture
- Découpage RFC-0001 en cours : `io_handler.zig`, `expr_parser.zig`,
  `hole_runtime.zig` extraits de `heaven_expr.zig` (197 → 166 Ko).
- **Intégré dans** : `10-under-the-hood.md` (à enrichir).

### Documentation
- `docs/COMMANDS.md` : carte langage vs shell.
- `docs/capabilities.md` : design capabilities (WASI / Cap'n Proto).
- `docs/ROADMAP.md` : #units, #codegen-targets, #egraph-viz.

## 2026-09-22 et avant

Voir `git log` pour l'historique détaillé. Les features suivantes
sont déjà intégrées dans les chapitres :

- Holes v1 (`_`, `:hole`, `:refine`) — `08-proofs.md`.
- IO par effets (`print`, `readFile`, `writeFile`, `readLine`) —
  `06-effects.md`, `09-real-world.md`.
- QTT (`let linear/erased/many x = ... in ...`) — mention dans le
  book, à enrichir.

## Notes non publiées — hors chronologie des livraisons

### 2026-12-17

### Réseau et cycle de vie
- Contrat de propriété explicite pour les payloads des files réseau :
  copie à la publication, transfert à la réception, libération à
  l'éviction et à la destruction.
- Nettoyage des files de commandes et des messages restants à l'arrêt.
- Durcissement des chemins de fermeture et de synchronisation.
- Pont WebRTC : callback de réception, validation de l'enveloppe,
  copie du payload avant publication.

### Limites documentées
- Le backend WebRTC natif sélectionné reste un stub ; libdatachannel
  n'est pas revendiqué comme intégré.
- La documentation distingue le décodage du protocole et le transport.

### Documentation
- Ajout de `docs/spec/_network_ownership.md`.
- Mise à jour des chapitres réseau v1 et v2.
- Ajout d'une illustration du transfert de propriété des messages.
- Validation native : `zig build` ; tests : 542 réussis, 1 ignoré.

### 2026-12-03

### Ajouté
- Annexes H — Limitations connues (Gardes et Récursivité)
- Annexes I — Spécifications MIR (Motifs imbriqués)
- Test 43 — Fonction multi-clauses avec signature explicite et paramètre nommé
- Liaison des paramètres nommés dans le bloc optimisé MIR (`desugarClauses`)

### Résolu
- ✅ Gardes dans les clauses — paramètres nommés visibles dans le bloc optimisé
- ✅ Fonctions multi-clauses avec signature explicite : paramètres maintenant liés dans tout le bloc
- Test 22-guards réactivé (plus de fichier .skip)

### Documentation
- SUMMARY.md : ajout des annexes H et I


## 2026-12-26 — Durcissement des substituteurs et correction E-graph

- Les substituteurs de patterns et de bêta-réduction E-graph snapshotent les arguments avant toute récursion sur le callee ; les tests forcent une croissance du pool.
- Le substituteur E-graph n'inclut plus `span_a[0]` dans les arguments passés à `Store.apply`, qui préfixe déjà le callee. La fonction n'est donc plus dupliquée dans l'application reconstruite.
- Une régression couvre aussi la lambda liée à l'environnement dont l'argument fait croître le Store avant l'évaluation du corps.
- L'audit S0 global reste ouvert.

## 2026-12-26 — Pliage littéral sans débordement signé

- `SimplifyEngine.evaluateLiteral` utilise les opérations arithmétiques vérifiées pour `+`, `-` et `*` ; le dépassement laisse l'expression non réduite.
- La division rejette zéro et le cas `minInt(i64) / -1` avant `@divTrunc`.
- Les tests couvrent les débordements positifs/négatifs et une addition ordinaire.


## 2026-12-26 — Substitutions sûres dans le TypeChecker dépendant

- `TypeChecker.substituteVariable` et `TypeChecker.substVar` snapshotent les arguments/enfants avant toute récursion qui peut reconstruire le Store.
- `TypeChecker.typesEqual` snapshotte les arguments des applications et conserve les codomaines `Pi` sous forme d'IDs scalaires avant la substitution alpha-équivalente.
- Trois régressions forcent la croissance du pool pendant les substitutions d'applications, de binds et la comparaison de types dépendants.
- L'audit S0 global reste ouvert.


## 2026-12-26 — Cohérence du callee après abaissement

- `Store.lowerRec` met à jour `Node.payload` lorsqu'un callee `.apply` non primitif est abaissé ; `payload` et `span_a[0]` restent synchronisés.
- Un test couvre l'abaissement d'un callee `.tuple` sous une application parent.

## 2026-12-28 — Opérations d'intersection d'intervalles exacts

- `ExactBoundedQuantity.contains` teste l'appartenance avec des bornes rationnelles exactes et inclusives.
- `intersects` et `intersection` respectent les dimensions physiques ; les intervalles fermés qui se touchent ont une intersection ponctuelle, les intervalles disjoints renvoient `null`.
- Tests pour bornes partagées, disjonction et incompatibilité dimensionnelle.


## 2026-12-28 — Appartenance d'intervalle avec conversion d'unité

- `contains` explicite désormais que sa valeur est déjà en unités SI canoniques.
- Ajout de `containsIn(value, unit)` : conversion rationnelle exacte et rejet des dimensions incompatibles.
- Tests avec kilomètres/mètres, valeur hors intervalle et dimension temps incompatible.

## 2026-12-28 — MPST : rejet des cycles dans les protocoles linéaires

- `GlobalProtocol.project` vérifie l'acyclicité avant de parcourir ou projeter le protocole ; un cycle accidentel retourne `CyclicProtocol`.
- `GlobalProtocol.deinit` coupe les cycles éventuels et libère le suffixe possédé de manière itérative, sans récursion non bornée ni double destruction de la racine.
- Test adversarial d'un cycle construit par pointeurs, suivi d'un nettoyage idempotent.
- Les cycles ne sont pas interprétés comme une récursion MPST ; `mu/var` reste une extension explicite future.


## 2026-12-28 — MPST : libération itérative des SessionType

- `SessionType.deinit` libère maintenant les continuations de manière itérative, sans récursion proportionnelle à la profondeur du protocole.
- Les cycles de pointeurs malformés sont coupés avant destruction ; la racine empruntée n'est jamais libérée.
- Tests adversariaux sur 10 000 étapes et sur une continuation cyclique.
- La projection récursive et `isDual` restent des limites distinctes ; aucun support de récursion MPST n'est revendiqué.


## 2026-12-28 — MPST : budget de profondeur de projection

- La projection du prototype linéaire refuse explicitement les chaînes de plus de 512 étapes avec `ProtocolTooDeep`, plutôt que de risquer une récursion de pile non bornée.
- Test adversarial sur une chaîne au-delà du budget.
- Cette borne protège la projection uniquement ; `SessionType.isDual` reste récursive et n'est pas encore adaptée à des graphes non fiables.


## 2026-12-28 — MPST : dualité itérative

- `SessionType.isDual` compare les continuations en boucle, sans récursion de pile.
- Les cycles de pointeurs malformés sont refusés ; les protocoles récursifs explicites restent hors périmètre.
- Tests sur 10 000 interactions duales et sur des continuations cycliques.


## 2026-12-28 — MPST : projection itérative

- Remplacement de la projection récursive par une collecte et construction itératives.
- `project` conserve un budget par défaut de 512 interactions ; `projectBounded` expose un budget explicite.
- Test sur un protocole de 10 001 interactions avec projection d'un rôle qui n'intervient que dans la première étape.


## 2026-12-28 — MPST : contrat de durée de vie des sessions

- La documentation et les commentaires de type précisent que les nœuds de continuation sont possédés par la session projetée.
- Les slices d'endpoints/labels et les identifiants Core restent empruntés au protocole source et au Store ; leurs durées de vie doivent couvrir celle de la session.
- La libération utilise le même allocateur que la projection.

## 2026-12-28 — Contrôle des permissions GitHub Actions par job

- Le contrôle CI inspecte les permissions globales et celles de chaque job.
- Les permissions d'écriture sont refusées hors du seul job Pages `deploy`, limité à `pages: write` et `id-token: write`.
- Ajout de tests adversariaux pour `contents: write`, `write-all` et les permissions Pages déplacées.

## 2026-12-28 — Parseur de permissions CI isolé et fail-closed

- Extraction de la politique des permissions GitHub Actions dans un module importable sans exécuter le vérificateur global des workflows.
- Les blocs vides et les valeurs `read-all` au niveau d'une permission nommée sont rejetés ; seuls `read` et `none` sont admis pour les permissions de portée.
- Les tests couvrent les formes invalides et évitent tout effet de bord d'import du vérificateur.


## 2026-12-28 — Refus des permissions CI `write-all` même dans le job de déploiement

- Le contrôle n'autorise désormais que les valeurs exactes `pages: write` et `id-token: write` dans le job `deploy` de `deploy.yml`.
- Ajout de tests adversariaux empêchant `pages: write-all` et `id-token: write-all` de bénéficier de l'exception réservée aux permissions minimales.


## 2026-12-28 — Parseur de permissions strictement fermé

- Les entrées non reconnues, mal indentées ou imbriquées dans un bloc `permissions` ne sont plus ignorées silencieusement : elles provoquent un rejet.
- Les commentaires et lignes vides restent admis ; les permissions doivent respecter le mapping scalaire explicitement couvert par les tests.
- Ajout de fixtures négatives pour une permission imbriquée et une entrée mal formée.
Emprunts Store dans l'inférence HM

- Snapshotte les arguments avant les récursions de `resolveDeep`, `substituteSchemeType`, `substInType` et `inferApply`, y compris le callee imbriqué.
- Copie les IDs des opérandes arithmétiques, les enfants et le symbole du `bind` avant les opérations d'inférence susceptibles de faire croître `Store.pool` ou `Store.nodes`.
- Ajoute des régressions qui réduisent la capacité et forcent la croissance dans les chemins HM imbriqués.
- Maintient l'audit S0 #38 ouvert jusqu'à classification complète des emprunts.

## 2026-12-28 — Sécurisation des entrées Vessel et WebRTC

- Lie les messages iframe à l'origine et à la fenêtre source attendues, sans cible `postMessage('*')`.
- Borne les trames RTC, les messages en attente, les buffers DataChannel et les octets conservés par la file.
- Sépare explicitement le PeerId historique (chaîne hexadécimale NUL-terminée) du PeerId natif (16 octets binaires), avec deux callbacks et validations distincts.
- Ajoute des contrats CI et des tests de régression sur les frontières d'entrée.

## 2026-12-28 — Libération sûre des continuations River

- Ajoute `releaseContinuation` avec callback destructeur pour les handles runtime capturés.
- Un échec de destruction conserve le lease et l'état préempté ; une destruction réussie libère le handle avant annulation/terminaison.
- Ajoute une régression couvrant échec de destruction, conservation du lease et annulation après libération.

## 2026-12-28 — Dualité et transformations bidirectionnelles

- Distingue les transformations aller-retour des dualités de rôles définies par une règle sémantique.
- Précise les obligations de fidélité, provenance, ownership, effets, erreurs et pertes.
- Documente les limites des tests round-trip et les obligations de projection des protocoles.

## 2026-12-28 — Contrat du Hab Web Target

- Ajout du manifeste versionné Hab Web Target, de son schéma JSON Schema et d'un exemple.
- Ajout d'un test de contrat CI pour les champs requis, les références d'assets et les politiques de déploiement.
- Clarification : Hab Web Target est une cible/application web construite avec le framework Hab, pas une redéfinition du framework ni l'IDE Web Heaven.

## 2026-12-28 — Gates de maturité HoTT, OTP et MPST

- Ajout de critères H0–H4 pour le noyau HoTT/Cubical, R0–R2 pour River/OTP et P0–P3 pour MPST.
- Distinction explicite entre jalons techniques, versions de l'écosystème et garanties réellement démontrées.
- Précision des exigences de preuve, de supervision, de projection des sessions et de comportement sous panne.

## 2026-12-28 — Contrats Hab FRP et backends cibles

- Ajout des spécifications Hab FRP et audit de préparation à la production, avec distinction entre MVU/Behavior/Event existants et FRP complète.
- Ajout des contrats prospectifs des backends JavaScript, JVM et BEAM, sans revendiquer leur implémentation depuis la MIR.
- Index documentaire synchronisé.

## 2026-12-28 — Vérifications de bornes du codec réseau

- Les sérialiseurs et désérialiseurs vérifient les longueurs par soustraction après validation de l'offset, sans addition susceptible de déborder.
- Les offsets corrompus et les longueurs hostiles sont rejetés avant tout accès mémoire ; tests de régression avec `maxInt(usize)`.

## 2026-12-28 — Architecture convergente HoTT, QTT, MPST, River et OTP

- Port propre du document de convergence : contrats de frontière, ordre de construction du noyau, limites MPST/OTP/River, statuts de preuve et trajectoire de compilation WASI auto-hébergée. Le document distingue explicitement propositions, code existant et garanties démontrées.

## 2026-12-28 — Correction du statut réel des capacités


- Correction de la matrice des contrats : `cap_acquire` n'est pas un no-op et le kind universel `any` a été retiré.
- La limite de sécurité restante est l'acquisition self-service sans politique de grants fournie par l'hôte ; ce mécanisme ne constitue donc pas un sandbox.
- Les contrats sur les effets et capacités restent hors périmètre tant que l'autorité d'acquisition n'est pas imposée par l'hôte.

## 2026-12-28 — Audit des continuations et conformité WASI

- Clarification des garanties réellement offertes par le prototype symbolique de capture/restauration : ni one-shot sûr ni multi-shot sûr, et aucune preuve de transfert d'ownership QTT.
- Ajout de gates explicites avant intégration au scheduler : consommation/invalidation ou clonage `ω` typé, tests de double reprise, abandon/libération et transfert d'ownership.
- Distinction des niveaux de conformité WASI : WIT parsé, bindings générés, composant émis, composant exécuté et sémantique de frontière testée.

## 2026-12-28 — REPL type-driven et état réel de l'inférence

- Ajout d'une spécification de première classe pour le REPL type-driven : exploration, contexte, holes, preuves, évaluation sûre et intégration HDE.
- Mise à jour du chapitre 3 pour distinguer la reconnaissance de littéraux, l'inférence partielle `Infer.typeOf`, le stub distinct `TypeEnv.infer` et les stubs de `DependentChecker`.
- Retrait des exemples qui présentaient l'occurs-check et la généralisation polymorphe comme des garanties déjà acquises.
- Les jalons du REPL exigent désormais un checker effectif, des diagnostics structurés et des tests négatifs avant d'afficher « vérifié ».

## 2026-12-27 — Lawcheck : lois algébriques et round-trips bidirectionnels

- Ajout de combinateurs Heaven-native pour propriétés unaires/binaires, commutativité, associativité et involutions.
- Ajout de `check_roundtrip`, qui distingue explicitement les deux directions d'une transformation inverse.
- Tests ajoutés ; ces campagnes restent des vérifications par échantillonnage, pas des preuves universelles.

## 2026-12-27 — Première tranche MIR M0 : liaison des signatures

- Index stable des signatures déclarées dans le Store ; aucune conservation de pointeur invalide après réallocation.
- Métadonnées de liaison explicites sur les définitions MIR : absent, arité incompatible, paramètres incompatibles ou attachée.
- Préservation testée des types déclarés et des cinq quantités `erased/zero/one/omega/linear` au CoreLowerer.
- Limite : pas encore de table complète par registre, ni de vérificateur MIR typé/SSA/QTT.

## 2026-12-27 — Traversée des choix MPST polarisés

- Les choix polarisés sont isolés dans `stdlib/mpst.hvn` (`STSelect` / `STOffer`) pour préserver sans changement l'algèbre historique `stdlib/mpst.hvn`.
- `labels` et `project_side` traversent désormais les deux branches de `STSelect` et `STOffer`.
- Tests ajoutés pour les labels et les projections directionnelles.
- `MTChoice` multipartite reste explicitement non polarisé : pas de fausse revendication de projection globale correcte.

## 2026-12-27 — HCF : première tranche CIDv1

- Ajout du parsing strict CIDv1 (base32 minuscule, sans padding), des codecs raw/DAG-CBOR et des multihash SHA2-256/BLAKE3-256.
- Vérification du contenu par digest, décodage canonique des varints et refus explicite des formats/algorithmes non supportés.
- Encodage sans allocation implicite avec buffers fournis par l'appelant ; limites documentées de 36 octets binaires et 59 caractères base32.
- Ajout de `Cid.verifyBounded` : contrôle de taille avant hachage, sans allocation, avec erreurs distinctes pour quota, version et digest.
- Tests de vecteurs connus, aller-retour, corruption, troncature, débordement, canonicalité et capacité des buffers.
- Cette tranche ne fournit pas encore DAG-CBOR, CAR, ContentStore, transport réseau ni confiance éditeur.
- Ajout du contrat de conception `_hcf_store.md` : quotas obligatoires, vérification avant admission, staging non visible, publication atomique et rollback ; aucune implémentation persistante n'est revendiquée.



## 2026-12-27 — QuickCheck v2 : rapports et shrinking borné

- Conservation de l'API `check` v1 et ajout de `check_seed` pour contrôler la reproductibilité.
- Ajout de `check_report` : index du premier échec, seed et contre-exemple.
- Shrinking générique piloté par un shrinker Heaven pur, avec budget total de candidats pour garantir la terminaison.
- Le résultat est minimal relativement au shrinker et au budget, pas globalement.
- Tests ajoutés ; validation CI sur le HEAD rebasé en attente.

## 2026-12-27 — Premier émetteur SMT-LIB QF_LIA

- Ajout d'un sérialiseur pur, déterministe et borné pour un sous-ensemble Bool/Int QF_LIA.
- Validation des sorts, identifiants de symboles et racines d'assertions ; rejet des symboles dupliqués et nœuds invalides.
- Tests golden/déterminisme et cas de refus.
- Aucun adaptateur Z3/cvc5, connexion typechecker ou certification ProofCore n'est revendiqué.
## 2026-12-27 — Audit de l'intégration runtime WebRTC

- Précision documentaire : le backend C++ libdatachannel et l'ABI moderne sont présents et liables, mais le runtime appelle encore le shim historique dont l'envoi est inerte.
- `NativeWebRTC` n'est pas encore raccordé au bridge, à la signalisation TCP ni à la file applicative ; aucun P2P entre deux processus Heaven n'est revendiqué.
- La suite requise est le raccordement du cycle SDP/ICE/DataChannel, puis un test bidirectionnel multi-processus incluant fermeture et reconnexion.

## 2026-12-27 — Première tranche du comparateur GREEN & FAST

- Ajout d'un harness natif configurable Heaven/C/Rust/Zig et de deux workloads communs (sum-of-squares CPU et buffer mémoire 8 MiB) avec vérification exacte du résultat avant mesure.
- Compilation mesurée séparément ; warmup exclu ; répétitions, médianes, données brutes, versions, options, commit et empreintes des sources conservés en JSON.
- Mesures optionnelles de durée murale, CPU, RSS et énergie package RAPL ; compteurs absents conservés comme indisponibles.
- Front de Pareto séparé sur durée, RSS et énergie ; tests unitaires du parseur RAPL, du Pareto et des statuts d'exécution.
- Limites explicites : RSS échantillonné, énergie package sensible au bruit système, allocations et octets copiés pas encore instrumentés ; un workload ne constitue pas un classement universel.

## 2026-12-27 — Allocation des positions source sans perte silencieuse

- `Bridge.recordPos` propage désormais les erreurs d'allocation des tables de positions au lieu de les ignorer.
- Le contrôle strict s'interrompt si une plage source ne peut pas être conservée, évitant les diagnostics trompeurs en `0:0`.
- Les contrats et livres v1/v2 précisent cette exigence de correction.

## 2026-12-27 — Références non définies structurées

- Le contrôle strict des noms émet désormais le code `E1001` avec plage source et aide de correction.
- Les positions des identifiants sont conservées depuis Tree-sitter jusqu'au collecteur commun de diagnostics et au LSP.
- La vérification stricte reste opt-in et ses limites de portée sont explicitées ; aucune correction automatique n'est appliquée.

## 2026-12-27 — Compilation Target-Native First

- Ajout du contrat de sélection Reuse/Adapt/Lower/Implement selon la compatibilité sémantique des capacités natives.
- Documentation des profils JVM/JDK 25 et BEAM/OTP 29 comme recherches prospectives, sans revendiquer de backend implémenté.
- Formalisation de la compilation bidirectionnelle, des classes de fidélité Exact/Normalized/Partial/Lossy et des tests de round-trip.
- Chapitre 44, interlude v2, schémas SVG et index des spécifications synchronisés.

## 2026-12-27 — Diagnostics structurés et actionnables (première tranche)

- Ajout des codes stables, des plages source, des aides optionnelles et du signalement explicite d'une collecte incomplète.
- Les erreurs de syntaxe `E0001` et d'arité `E1002` donnent désormais une localisation et une piste de correction.
- Le LSP transporte le code et l'aide, avec échappement JSON correct des chaînes.
- Le contrat complet est défini dans `docs/spec/_diagnostics_contract.md` ; les diagnostics QTT, MIR, capacités, concurrence et runtime restent à raccorder.

## 2026-12-27 — Admission MCP par schéma du registre

- Les appels `tools/call` sont validés avant dispatch contre le `inputSchema` provenant du registre Heaven.
- Les arguments obligatoires absents, les objets d'arguments mal formés et les types incompatibles sont rejetés.
- Le validateur implémente explicitement le sous-ensemble object/properties/required/types primitifs, pas tout JSON Schema.

## 2026-12-27 — Contrat d'interopérabilité SMT-LIB

- Spécification du futur émetteur SMT-LIB depuis des contraintes Heaven déjà typées, avec fragment initial volontairement limité et refus explicite des opérations non prises en charge.
- Z3/cvc5 sont définis comme oracles : `sat` produit un témoin candidat, `unsat` reste une affirmation externe, `unknown` ne conclut rien.
- Provenance, budgets, supervision des processus et vérification indépendante par ProofCore sont des exigences ; aucun émetteur ni adaptateur n'est revendiqué comme implémenté.

## 2026-12-27 — Politique de versionnement de l'écosystème

- Distinction entre jalons produit (`0.1`–`1.0`), incréments techniques (MIR M*, River R*, Hab H*, preuve P*, interop I*) et versions SemVer réellement publiées.
- Versions indépendantes pour Heaven, River, Hab, bibliothèques, ABI, formats et protocoles ; matrice de compatibilité requise pour les bundles.
- Les numéros de roadmap ne sont ni des tags Git ni des déclarations de stabilité. Voir `docs/spec/_versioning_policy.md`.

## 2026-12-26 — Orchestration bornée des moteurs de raisonnement

- Ajout d'un registre d'adaptateurs possédant ses métadonnées et d'un collecteur copiant les preuves et les identifiants de rapport.
- Branchement des moteurs natifs RDFS, Prolog et miniKanren avec budgets d'exécution explicites et rollback des résultats partiels.
- Plafond de confiance contrôlé par l'hôte : `untrusted` par défaut, `inferred` pour le seul adaptateur RDFS intégré ; aucun moteur ne peut s'auto-certifier.
- Extension des identités de provenance aux solveurs SMT, Lean et Rocq ; les connecteurs externes restent à construire.

## 2026-12-26 — Capabilities TLS par opération

- `@tls_connect/read/write/close` exigent désormais des capabilities distinctes ; la connexion vérifie le scope hostname.
- Les exemples HTTPS et Wikidata acquièrent explicitement les quatre droits TLS et conservent `net:close` pour fermer le handle TCP opaque après `@tls_close`.
- Les scopes TLS read/write/close restent globaux dans ce V0 ; l'acquisition des capabilities reste self-service.

## 2026-12-26 — Enforcement des opérations TCP

- Chaque primitive TCP `accept/read/write/close` vérifie maintenant son kind dédié avant l'appel système ; le serveur HTTP Hab acquiert les droits séparément.
- `@net_http_respond`, primitive agrégée qui contournait les contrôles, échoue fermé avec `NotSupported`.
- Tests unitaires ajoutés pour le rejet des kinds croisés et des scopes incompatibles.
- La provenance capability/fd, l'acquisition self-service et l'héritage des droits TLS restent des limites explicites ; aucun sandbox complet n'est revendiqué.

# Changelog du langage

## 2026-12-26 — Durées de vie Store dans Math et TypeChecker

- `Math.integrateExpr` et `Math.simplifyMath` snapshotent leurs IDs frères avant la récursion, qui peut réallouer `Store.pool`.
- `TypeChecker.inferApply` copie domaine/codomaine et argument avant `checkType`, qui peut allouer dans le Store.
- Ajout de trois régressions avec croissance forcée du pool pour l'intégration, la simplification et l'inférence de types.
- L'audit S0 #38 reste ouvert : ces corrections ne couvrent pas tous les consommateurs de slices.


## 2026-12-26 — Bêta-réduction des lambdas de premier ordre

- Le corps d'une lambda de premier ordre est snapshoté avant l'évaluation de son argument, qui peut reconstruire une application et réallouer le pool du Store.
- Ajout d'une régression qui déclenche une seconde application, force la croissance du pool et vérifie le résultat substitué.
- Cette couverture complète le test des lambdas liées à l'environnement ; l'audit S0 #38 reste ouvert.


## 2026-12-26 — Pont mailbox / scheduler par acteur

- Scheduler.wakeActor(actor_id) réveille une tâche bloquée unique après admission d'un message ; les associations absentes, non bloquées ou ambiguës sont rejetées sans mutation.
- Actor.makeTask() reflète le cycle de vie et la disponibilité de la mailbox ; Actor.send() refuse les acteurs terminés.
- Le coordinateur doit encore appeler explicitement le scheduler. Ce jalon n'intègre pas encore Engine.Process et ne constitue pas un runtime préemptif complet.


## 2026-12-26 — Etat d'exécution MIR persistant

- `Commands` alloue paresseusement un `RuntimeState` de 16 Mio au premier `run-mir` ; deux mutex protègent l'initialisation paresseuse concurrente et sérialisent les Machines natives qui le partagent (sans opération sur WASM mono-thread) (verrou sans opération sur WASM mono-thread).
- Les globals i64 et la région guest bornée survivent à la destruction d'une `Machine` ; le fallback `Env` reste mis en cache par Machine pour refléter les mutations ultérieures.
- Une régression écrit un global avec une première Machine et le relit avec une seconde, en vérifiant aussi la continuité de la mémoire guest.
- La persistance est limitée à la durée de vie de `Commands` et au `Store` associé ; aucune persistance disque ni valeur Heaven structurée n'est revendiquée.

## 2026-12-26 — Validation MIR du chemin compile-c

- Le builder direct `compile-c` marque sa fonction racine, vide les lambdas liftées avant exposition et valide le MIR racine ainsi que chaque fonction liftée.
- Le test de régression couvre une closure locale, le lambda-lifting et la validation structurelle de toutes les fonctions produites.

## 2026-12-26 — Formalisation auto-hébergée et interopérabilité Erlang/Pony

- Ajout du contrat de spécification formelle écrite en Heaven et d'un inventaire descriptif du noyau Peano.
- Ajout d'un modèle exécutable de shift/substitution De Bruijn avec 16 cas de régression ; il n'est pas présenté comme une preuve du noyau Zig.
- Définition des frontières d'interopérabilité River avec Erlang/OTP et Pony : messages, acteurs et mobilité sont des niveaux distincts.
- Les passerelles, codecs ETF, adapters Pony et migrations de processus restent à implémenter.



### 2026-12-26 — Intégrité des benchmarks

- Le harness `bench/representation/measure.py` utilise désormais la médiane des répétitions et publie min/max.
- Les codes de sortie, la stabilité des sorties, les résultats attendus et l'accord natif/MIR sont des conditions bloquantes.
- La documentation précise que ces mesures ne constituent pas encore une comparaison compilée Heaven/Zig.
- Aucun résultat de performance n'est revendiqué par ce changement ; la CI valide le script, pas une campagne de mesures sur matériel dédié.


> Les entrées publiées sont classées par date d'événement, de la plus récente à la plus ancienne. Les notes explicitement non publiées sont séparées à la fin et ne doivent pas être lues comme des livraisons intégrées.

## 2026-12-26 — Transfert explicite de payload mailbox

- Ajout de `Mailbox.sendOwned()` : transfert d'un buffer déjà possédé sans copie, avec contrat d'ownership explicite.
- `send()` reste l'API de commodité avec copie ; il délègue désormais à `sendOwned()` et libère son buffer si l'admission échoue.
- Tests : identité du pointeur conservée à travers enqueue/receive et propriété caller conservée en cas de rejet.
- Optimisation locale : aucune revendication d'absence d'allocation globale ni de transfert sans copie entre toutes les couches.

## 2026-12-26 — Convergence Heaven / River / Hab

- Ajout du contrat d'intégration reliant les artefacts conversationnels, le compilateur, River et Hab sans créer de second magasin ni de moteur parallèle.
- PR #105 fusionnée : contrats d'intégrité épistémique et de développement conversationnel, avec distinction explicite entre preuves formelles, observations, hypothèses et propositions.
- Le premier parcours conversationnel reste limité au raccordement CLI Agent → CAS ; l'intégration complète dans Hab n'est pas revendiquée.

## 2026-12-26 — File FIFO de mailbox à dequeue amorti

- `Mailbox.receive()` avance désormais un index de tête au lieu de décaler tous les messages à chaque lecture.
- Compactage linéaire occasionnel du préfixe consommé ; remise à zéro sans copie lorsque la file est entièrement drainée.
- Les limites en nombre de messages et en octets, le FIFO, le transfert d'ownership des payloads et la comptabilité `queuedBytes()` sont conservés.
- Ajout d'un test FIFO avec 192 messages traversant plusieurs seuils de compactage, ainsi que d'un test de `clear()` après lecture partielle.
- Optimisation algorithmique ciblée : aucun gain chiffré n'est revendiqué avant mesure comparative.

## 2026-12-11 — Motifs imbriqués récursifs en MIR

- ✅ `desugarClauses` accepte les motifs de constructeurs imbriqués récursivement, jusqu'à 8 niveaux.
- ✅ Vérification ordonnée des motifs : pointeur propriétaire, tag du constructeur, puis champs imbriqués.
- ✅ Liaison récursive des variables extraites des champs de constructeurs, pour les gardes et les corps.
- ✅ Précompilation des fonctions à une seule clause comportant un motif non-variable.
- ✅ Test différentiel `65-deep-nested-pattern.hvn` ; régression `38-nested-ctor3`.
- ✅ Validation différentielle : 70/70 sur QBE, MIR et WASM/Wasmtime ; aucun échec de l'interpréteur AST.
- ✅ Plusieurs branches de dispatch évaluent désormais via `Engine.eval()` plutôt que d'appeler directement l'évaluateur récursif.

## 2026-12-07

- ✅ Syntaxe `nom pattern -> Type = corps` : annotation de type de retour par clause
- ✅ Syntaxe `nom pattern | garde -> Type = corps` : type retour + garde
- ✅ Parsing et stockage du type de retour dans chaque clause MIR
- ✅ Test : 33-return-type-syntax.hvn — validation des deux formes de syntaxe

## 2026-12-04

- ✅ Liaison des paramètres nommés accessible dans les gardes et corps de fonctions multi-clauses
- ✅ Refacto : liaison des paramètres déplacée dans chaque clause individuellement
- ✅ Amélioration : sortie de test plus propre — masquer `UnsupportedCall` en mode test
- ✅ Vérification précoce : détecter une arité différente entre les clauses d'une fonction
- ✅ Nouveau test : paramètres nommés dans gardes (`even`/`odd` avec garde `n < 0`)


### Modules std
- lib/std/result.hvn : Result a = Ok a | Err Str (4 tests)
- lib/std/io.hvn : count_lines, first_line (7 tests)
- lib/std/stream.hvn : Stream a + map/filter/take (16 tests)
- lib/std/channel.hvn : Channel borné, type L local (14 tests)

### Bug [Int] diagnostiqué
- data C = C [Int] : UnboundVariable
- [1,2,3] top-level : UnboundVariable
- (cons 1 []) top-level : UnboundVariable
- Contournement : type L = LNil | LCons Int L

### Tests
- 176 tests .hvn verts (vs 171 avant)

---

## 2026-11-06 (vendredi, suite) — 5 modules std (41 tests)

## 2026-11-06 (vendredi) — Selfhost : read_file fixé + TCO

### Selfhost runtime
- read_file : raw_alloc+io_read cassé (string vide) → perform "ReadFile" (6/6 tests)
- TCO parse_file (parse_file_go + es_rev) : head -17 passe
- TCO parse_arglist + parse_one_go : head -18 passe
- data multi-ctor : 3 tests régression
- AST head-19 : cyclique (bug data_ctors sur Int/Str)

### 4 faux diagnostics levés
- QTT « 7 sessions » → déjà fait (expr_parser.zig:774, 7/7)
- Curry → fonctionne (5/6)
- Thunks → workarounds ne marchent pas, fix 9a301c7
- read_file « bug parser » → raw_alloc+io_read, pas parser

### Docs
- _existant.md (520 l., anti-faux diagnostics)
- _runtime_gaps.md (1257 l.)
- PROMPT_CONTINUITE.md (351 l.)

---

## 2026-11-05 (jeudi) — LIVRE V2 BOUCLÉ + PUBLIÉ · P1c bouclé

### Livre v2 — 31 chapitres, ~11 100 l., **publié**
- **Partie III bouclée** : `17-handlers`, `23-reseau`, `24-hab` (3 ch., ~840 l.)
- **Partie IV ouverte + bouclée** : `25-outils` (178 l.), `26-selfhost` (187 l.),
  `27-eval` (222 l.), `28-memoire` (248 l.), `29-conclusion` (182 l.)
- **`SUMMARY.md`** navigable, **`G-pieges.md`** v2 (639 l.), 49 SVG (0 manquant)
- **`book.toml`** v2 + `mdbook build` → **publié** sous `/heaven/v2/`
  (`https://aziz-abouchi.github.io/heaven/v2/`)
- **Bandeau `⚠ BÊTA`** dans `01-pourquoi-heaven.md`

### P1c runtime — **bouclé** (4 chantiers)
- **`heaven check` syntax** : exit 1 sur diag, ERROR tree-sitter via `is_error`
  strict (pas `has_error` qui flagge les MISSING cosmétiques). CI-verrouillé §7b.
- **`heaven check` arity** : `app_expr` routé vers `buildCall`, `simple_expr`
  déballé, `msg_pool` dans Typer. `arity mismatch: 'add' attend 2, reçu 1` sort
  correctement. CI-verrouillé.
- **Curryfication** : **confirmée fonctionnelle** (5ᵉ faux diagnostic levé).
  Edge case `(((f a) b) c)` documenté.
- **Thunks top-level** : **fix** `engine_expr.zig` case `.sym` l. 981-990
  (eval clause 0-pattern). `xyz = 3; xyz == 3` passe. 7/7 tests régression.

### 6 faux diagnostics levés par test empirique
1. `fn f(x,y) = ...` **n'est pas** Heaven (tree-sitter refuse `fn`)
2. `add 1` = `app_expr`, pas `call` (tree-sitter)
3. `simple_expr` enveloppe l'identifiant (`buildCall` prenait le wrapper)
4. `payload==0` confond lambdas nommées et 0-arity
5. Curry **fonctionne** (le prompt affirmait le contraire)
6. Workarounds thunks (`f _ = ...`, `(f 0)`) **ne marchent pas**

### CI + tests
- `build.sh` : `mkdir -p site/repl` (fix CI — dossier non versionné)
- `check_all.sh` §7b : 3 tests `check` (clean/arity/syntax-error)
- `tests/hvn-check/` + `tests/hvn-check/thunks.hvn` (7/7)
- `scripts/test_all_hvn.py` : **168 tests .hvn verts** (vs 167)

### Docs
- `docs/spec/_cli.md` (68 l., 15 commandes documentées)
- `docs/spec/_runtime_gaps.md` : §check + §arity + §curry + §3bis thunks + selfhost
  + plan renommage (941 l.)
- `README` + `STATUS` + `status.json` regen (5 nov)
- `PROMPT_CONTINUITE.md` : resync 7×, P1c bouclé, URL live notée
- `deploy.yml` : build + publication v2 sous `/v2/`

### Décisions reportées (documentées)
- Renommage `16-effects` → `17-effects` + cascade : 45 min, 40+ réf. ambiguës,
  plan dans `_runtime_gaps.md`.
- QTT enforced (brancher `LinearChecker` sur `elab`) : ~7 sessions.
- Selfhost complet : ~10 sessions.

---

## 2026-11-04 (mercredi) — P0.5 bouclée + MPST V2a

### CI audit — P0.5 (matin)
- `check_all` couvre **165 tests .hvn** (vs 3 avant).
- **Perf** : 5m42 → 55s (×6.2) — `test_all_hvn.py` parallèle (28s), skip `zig build test` si `.zig` inchangé, retire section 6 redondante.
- D20 whitelisté (bug contextuel, `_bigint_d20_stack.md`).
- Fixtures `tests/imports/cyc_a/b` + `exp_util` documentés (fixtures Zig, `heaven_expr.zig:5316, :5815`).

### MPST V2a
- `stdlib/mpst.hvn` : `STMulti` (MTStep/MTSeq/MTChoice/MTEnd) + `project_mult` (multipartite → binaire).
- 3-party (A→B→C→A) + compat 2-party. 10 tests (`tests/test_mpst_multipartite.hvn`).

---

## 2026-11-03 (mardi) — Propagators V1.2 + Prolog V1 + formalisation + audit CI

### Propagators
- **V1.2** (`e71851b`) : `union_list` + `watch`. 27/27 tests.
- **V1.1** (`bea2b3f`) : `cell_merge_with` + `min_int`/`or_bool`. 21/21.
- Migration infixe complète (`5a2b81f`) : propagator + tests.

### Prolog
- **V1 wildcard** (`77da824`) : `_` → `Q0`/`Q1` via `hole_counter`. 15/15.

### Formalisation
- **Ch. 41 squelette** (`f3d837b`) : `41-semantique-formelle.md` (8 sections).
- **`_core_syntax.md` v0.1** (`747d4f3`) : 3 couches (kernel CIC / runtime / HoTT cible).

### Audit CI — P0
- **`scripts/test_all_hvn.sh`** (`55f96c7`) : 165 tests .hvn (contre 3 avant),
  whitelist 4 documentés.
- Reclassement `cyc_a/b`/`exp_util` : rollback `c3f54b3` (fixtures Zig
  `heaven_expr.zig:5316, :5815`), whitelistés.
- Régression rollbackée : `heaven_eval` (541044f) + `heaven_parse` (f218117)
  — bug `needs_parens`, voir G.43.

### Livre
- `G-pieges.md` : **G.42** (`git add` silencieux) + **G.43** (`needs_parens`).

### P0.5 — suivants
- Fix bigint D20 (itératif ou whitelist permanente).
- Reclassement négatif propre (fixtures Zig à adapter).
- Intégration `test_all_hvn.sh` dans `check_all.sh`.

---

## 2026-11-02 (lundi) — Resync + [32] + G.37/G.39 fermés

### Resync (dette de crédibilité)
- `docs/status.json` : `updated` 2026-10-20 → 2026-11-02, section
  « Progrès récents » complétée (selfhost, OTP, heaven_eval)
- `docs/STATUS.md` : régénéré (`scripts/status_gen.py`)
- `README.md` : `docgen.py` fixé (somme des `Total:` au lieu du
  dernier → `1228/1228` au lieu de `3/3`), chiffres honnêtes

### Fix runtime : `[32]`
- `engine_expr.zig` : `FunctionClause` `[16]`→`[32]`,
  `num_clauses >= 16` → `>= 32`. Les clauses 17-19 de
  `eval_apply2` (`VClosure`, `VRecClosure`, catch-all) étaient
  silencieusement droppées.
- **+14 tests** : `test_eval` 13/13, `test_meta_if` 7/7
- Tag `fix-clauses-32`

### Pièges parser
- **G.37 RESOLU** : `parse_top (TCons (TSymTok name) TNil)`
  → `parse_one` au lieu de `top_named`. `nil`/`true`/`false`
  bare fonctionnent. Tag `g37-resolved`.
- **G.39 RESOLU** : `λ`/`fn` marchent maintenant (était `[16]`,
  pas le host parser).
- **G.38 isolé** : trigger = `"let "` (let+espace) dans string,
  bug host eval pipeline (`heaven_expr.zig`), fix ~1 session.

### Tests disabled (documentés)
- `test_bigint_d20.hvn` : segfault au parse (stack overflow),
  spec `_bigint_d20_stack.md`
- `test_web_ontology.hvn` : panic `net:close`, `_runtime_gaps.md`

### Dette pré-existante
- `zig build test` FAIL + 7 leaks (test_mir_qbe, contrat §6),
  non lié à `[32]`. Session Zig dédiée.

## 2026-10-30 (nuit) — heaven_eval v0.4 + WASM selfhost

### heaven_eval.hvn (71 → 96 lignes)
- v0.2 : `cons/head/tail/nil`, `pair/fst/snd`, `true/false`
  (11 → 16 primitives + VListNil/VListCons/VPrim1V)
- v0.3 : `string_concat` (17 primitives)
- v0.4 : `λ`/`fn` via VLam1 (AST hardcodé, G.39)
- `tests/eval/run.hvn` : harness (8 cas)

### WASM selfhost (tag `selfhost-wasm-v0`)
- mir_wat.zig (G.35) : `call_user` unresolved → stub `i64.const 0`
- wasm_cmd.zig (G.36) : `main = EXPR` port de qbe_cmd
- `main = 42` → `42` exécutable (wat2wasm + node)
- `main = (+ 1 2)` → `3` exécutable

### Pièges (G.35 → G.39)
G.35 call_user WASM, G.36 main= WASM, G.37 1 token → ENil,
G.38 HP let/lambda, G.39 λ/fn string host

### Tags
`selfhost-wasm-v0`, `heaven-eval-v0.2`, `heaven-eval-v0.3`,
`heaven-eval-v0.4`

## 2026-10-30 (soir) — Session selfhost : de Zig à Heaven

### Jalon : selfhost natif (9 tags)
`bin/heaven.hvn` -> ELF x86_64 produit par QBE, exécuté nativement,
affiche du texte via glibc puts, lit argv[1] via ABI SysV, dispatch
CLI via `@strcmp`. **Zéro Zig au runtime.**

### Backend QBE
- `main = EXPR` compilé
- `const_str` + `data $str_N` (strings littérales)
- `@puts`, `@printf`, `@getenv`, `@strcmp` via `extern_call` glibc
- `@argv N` natif (wrapper `l $main(l argc, l argv)`)
- Wrapper `ret %r` (exit code = valeur)

### Parser + WASI
- G.30 fix : strings avec espaces
- G.28 fix : string bindings inlinés
- `armPreemptTimer` stub -> build `-Dtarget=wasm32-wasi` débloqué

### Pièges (G.25 -> G.34)
G.25 multi-clauses, G.26 wrapper void, G.27 eval pollue,
G.28 string binding, G.29 @ parse, G.30 strings+espaces,
G.31 str_pool fn_defs, G.32 @argv ABI, G.32-bis @strcmp,
G.33 @argv fn user, G.34 @strcmp fn user

### Tags
`qbe-main-fix`, `selfhost-v0`, `selfhost-v0.1`, `selfhost-str-v0`,
`selfhost-puts-v0.1`, `selfhost-strings-space-v0`, `selfhost-argv-v0`,
`selfhost-dispatch-v0`, `wasm-wasi-v1`

## 2026-10-30 — Session QBE/WASM/Hab

### Tooling
- `@runtime_stats` : remplace le stub par un compteur réel
  `processes` + `process_mem`. Toutes les mesures précédentes étaient
  fausses.
- Découverte : `range` n'existe pas → benchmarks acteurs invalides.

### Backend QBE (4/5 natif)
- 6 builtins heap : pair, fst, snd, cons, head, tail.
- 3 opcodes Instr : alloc, load_at, store_at.
- Compile `(fst (pair 1 2))`, `(choose 1)`, `(check (pair 1 99))`,
  `(sign -5)` natif.
- phi3 (sign imbriqué) reste UnsupportedOp.

### Backend WASM (v0.1-partial)
- mir_wat.zig émet WAT pour arith/if/fns user.
- Heap → unreachable trap.
- Entry _start WASI absente (3-4 sessions).

### Hab Render (W1, 9/9)
- html_render = cata sur Tree.
- Tests : basic (4/4) + quickcheck (3/3) + smocker (2/2).

### Hab Router (W2, 8/8)
- Lens(RouteState, Child).
- Foncteur Path → A : route_lookup.
- HKT ∀h : router_mk strat.
- Tests : basic (5/5) + quickcheck (2/2) + smocker (1/1).

### Fix
- setrlimit(.STACK, 64 MB) → bigint SIGSEGV fixé, 142/142 verts.

### Pièges
- 22 pièges dans l'annexe G.
- Référence : docs/spec/_runtime_gaps.md (25 sections).

## 2026-10-29 — Session OTP/Hab/Optics/Build (14 tags)

### Perf (3 sessions)
- **Binaire** : 24 MB → 9.2 MB (`.strip = true` dans `build.zig`).
- **Cache Zig réparé** : `std.time.timestamp()` invalidait `options.zig`
  chaque seconde → 1m55s → 0.235s par rebuild (600×). Fix constant.
- **Batch tests** : `runTestDir` spawn 8 workers parallèles (39.6s → 12-19s).
- **Mesure baseline** : `_perf_baseline.md`.

### Bugs runtime majeurs fixés
- **`apply-chain-in-returned-lambda`** (tag `fix-apply-chain`) : `((fst (pair fst snd)) s)` ne réduisait pas. Fix 4 (`apply(X, [])` → X) + Fix 5 (réduire fnode `.apply` avant application). Débloque compose_lens, iso, traversal, lens_mvu_over.
- **`runTestDir` sémantique inversée** (tag `fix-test-dir-semantics`) : `!any_failed` causait exit 0 sur échec. Signal 11 (bigint) invisible. Fix + `.Signal => CRASHED` visible.
- **Parser `lambda x y. body`** (tag `fix-lambda-dot`) : `.` manquait aux séparateurs. Toutes formes marchent (`lambda`, `\`, `λ` × `.`, `->`).

### OTP (30 tests, tags otp-o1 → otp-o2.4, otp-o3)
- GenServer drain-coopératif (cast/call/run).
- link/trap_exit/is_alive/exit (DFS, trap court-circuite).
- 3 stratégies superviseurs (one_for_one, one_for_all, rest_for_one) en dispatch HKT.
- Event-driven trap_exit passif (sup reçoit EXIT dans mailbox).
- **MPST runtime** (tag `otp-o3`) : check_dual, check_protocol, check_no_trace.

### TDD (12 tests, tags tdd-v1, tdd-v1.1)
- `@hole` sentinelle -1, `@is_hole`, `@assert_no_hole`, `refine_tdd`.
- `match1/2/3/list` (contourne `case` grammar-only).

### Hab MVU (13 tests, tags hab-o4.1, hab-o4.2, hab-o4.3)
- **O4.1** : lens MVU (`lens_mvu_get/set/over`), `dispatch_from`, `dispatch_list`.
- **O4.2** : superviseur n enfants (`sup_tick_all`, `sup_tick_at`).
- **O4.3** : app complète (`app_mk`, `app_tick_all`, `app_count`, `app_child_model`). Imports unprefixed (bug `import as X`).

### Optics v1 (tags optics-v1, optics-v1c, fix-apply-chain)
- `view`/`set_via`/`over`, `lens_fst`/`lens_snd`/`lens_pp_fst`.
- **`compose_lens`** (via Fix 5), `compose_getter`, `iso`, `traversal`.

### `heaven build` (tag heaven-build-v1)
- Bundler multi-fichiers : scan récursif + résolution `import` topologique + concat.
- `heaven build <dir|file> -o <out.hvn>`.
- Test : bundle de `hab/` → `heaven test` 60/60.

### Check v1 (tag check-v1)
- Arity mismatch + literal-as-function + partial-lambda dans `evalAssertionNative`.
- Faux positifs lambdas corrigés (`num_patterns > 0` requis).

### Book
- Chapitres 28 (OTP), 29 (MPST), 30 (TDD), 31 (Hab MVU), 32 (Hab app), 33 (heaven build).
- 2 SVG : `otp-supervisor.svg`, `tdd-refine.svg`.

### Dettes documentées (`docs/spec/_runtime_gaps.md`, 10 pièges)
1. `module X` casse les imports qualifiés.
2. `import as X` casse les fonctions 2-args (thunk).
3. `lambda x y. body` dot (fixé, garder `->` par défaut).
4. `fst-in-lambda` : `(fst param)` dans closure (fixé via Fix 5).
5. `apply-chain` : `(fst o) s` non réduit (fixé).
6. `zig build` inutile pour `.hvn` (readFileAlloc runtime).
7. `compile-qbe` : 0 builtin dans codegen MIR (chantier 2-3 sessions).
8. `run` multi-message perd des messages (mailbox, chantier 2 sessions).
9. `test_bigint_d20` SIGSEGV (1 session).
10. `check_parens.py` : N lets + body = N+1 closes.

### Découverte `.hvn` runtime
- `std_loader.zig:57` utilise `readFileAlloc` (PAS `@embedFile`).
- Modifier un `.hvn` → 0 rebuild Zig. Gain 30 min/session × 20 sessions.

## 2026-10-27 — proto2 corrigé

- `core/test_suite.hvn` : `proto2_run_drains` et
  `proto2_two_procs_run` **passent** (98/98). Cause racine : `run()`
  construisait `new_env` (state/msg) mais évaluait le body du handler
  avec `engine.env` (global) → `UnboundVariable` masqué par
  `catch id` dans `interpForAssert`. Fix : swap `engine.env` autour
  de `evalWithBudget`. Commit `8c64a31`.

## 2026-10-26 (session préemption + selfparse)

### Préemption WASI (Option A)
- `wasi_main.zig` : `--eval-file <path>`, `--fuel <n>`.
  Point d'entrée WASI réel (`wasm_entry.zig` = freestanding).
- `(@arm_preempt 0)` + `count 100000` → `SuspendRequested` sous wasmtime.
  Mécanisme : fallback horloge (`hasClock()` = true pour `wasm32-wasi`).

### test_selfparse.hvn (Option C.1)
- 3/3 actifs. Ajout `equation simple` (`foo x = x` → `EBind`).
  `pattern imbrique` `-- SKIPPED` (`B-v1` : patterns imbriqués non
  supportés par `heaven_parse.hvn`).

### Scheduler abort-relaunch (Option B)
- A-3a validé : `current_state` préservé sur préemption
  (`.suspended` sans `pending_capture` → `.preempted` sans reset).
- `tests/test_abort_relaunch.hvn` (5 cas dont T4 discriminant).
- Limitation : stall si calcul > budget par itération (reprise
  exacte = A-3b, cf. `_capture_eval.md`).

### @disarm_preempt (bonus)
- Magic symétrique de `@arm_preempt`. Reset `preempt_armed` et
  `last_preempt_ms`.

## 0.6 — 2026-10-24

**Emancipation : parseur infixe en `.hvn` (E1.1).**

- `lib/parse/infix.hvn` : parseur infixe minimal (`+ - *`, parens,
  precedence). 12 tests. Pipeline `.hvn infixe -> HP.lex -> AST S-Expr
  -> heaven_eval`.
- `lib/qtt/linear.hvn` : facade QTT (0/1/omega), 8 tests.
- `lib/hott/path.hvn` : facade Path rank-1 (refl/sym/trans/ap), 14 tests.
- Grammar tree-sitter : `path_constructor` (HIT HoTT).
- `lib/syscall/linux_x86_64.hvn` : constantes litterales, `write_str`.
- `docs/spec/_emancipation_roadmap.md` : 10 phases E1->E10.
- Decision : surface = infixe uniquement, S-Expr = interne.
- E1.2 (`if/then/else`) bloque (cycle `parse_atom`/`parse_if`).
- `lib/heaven_eval.hvn` : +primitives `== != > <= >=` via table plate
  (`prim_ops` + `in_list`). 16 tests (`test_heaven_eval_prims`).
- `docs/spec/_cascade_if_bug.md` : cascade `if` > 5-6 niveaux crash
  le parser (3 cas : `eval_sym`, `is_cmp`, cycle E1.2).
- Nettoyage : 8 `.bak` supprimes, `/tmp` vide.

## 2026-10-24 (emancipation + E1.1)

### Livre
- `lib/parse/infix.hvn` (E1.1) : parseur infixe minimal, 12 tests.
- `lib/qtt/linear.hvn` : facade QTT (0/1/w), 8 tests.
- `lib/hott/path.hvn` : facade Path rank-1, 14 tests.
- Grammar tree-sitter : `path_constructor` (HIT HoTT).
- `lib/syscall/linux_x86_64.hvn` : constantes litterales, `write_str`.

### Decision
- Surface = infixe uniquement, S-Expr = interne.
- Pipeline : .hvn infixe -> HP.lex -> AST S-Expr -> heaven_eval.
- `docs/spec/_emancipation_roadmap.md` : 10 phases (E1->E10).

### Bloque
- E1.2 (if/then/else) : cycle parse_atom/parse_if. Audit 8 blocs.

## 0.5 — 2026-10-21

**Écosystème `.hvn` fonctionnel** :
- `lib/syscall/linux_x86_64.hvn` : getrandom, read, write, openat via `raw_syscall`
- `lib/time.hvn` (7/7), `lib/random.hvn` (8/8)
- `lib/json_rpc.hvn` (13/13), `lib/lsp/` (4 modules, initialize E2E)
- `lib/mcp/` (5 tools E2E : echo, time_now, time_ms, fs_read, count_chars)
- `lib/web/ontology.hvn` : DBpedia Lookup live (13/13)

**Fixes `.zig`** :
- P0 parser multi-S-expr même ligne (`(print "A")(print "B")`)
- `+` sur strings (`"a" + "b"` = `"ab"`)
- `evalCmp` bytes-strings (pas Sym IDs)
- `base.hvn` reformaté (std_loader charge propre)

**Bugs documentés (pas fixés)** :
- `let + recursion` = ExecutionFailed (5 discriminants, `_qtt_runtime_bug.md`)
- `let-chain > 5-6` casse dispatch (web_lookup 6e tool, loop MCP)
- `target_os` sans parens = symbole bare

**Livre** :
- Restructuré en 4 parties (Découverte, Pratique, Théorie, Sous le capot)
- 66 illustrations (0 orpheline)
- `SUMMARY.md` avec table des versions

---

# Changements récents

## 2026-10-21 (session OS Phase 1B + diagnostics Zig)

### Modules `lib/` livrés
- `lib/os/scheduler.hvn` : +`drop_id`, +`run_n` (5/5 tests).
- `lib/os/kernel.hvn` : +`KernelQ`, `kernel_q_tick`/`_current`/`_disk_size`
  (6/6 tests). Régression Kernel 1A intacte (12/12).

### Diagnostics Zig (sessions dédiées à venir)
- **`let-in-if`** : SEGV parser dès qu'un `let` est en `then` ou `else`
  (non-récursif confirmé). Helper hoisté = OK. Règle documentée.
- **Runner** : SEGV ~23 statements, `heaven.eval` sans reset arena.
  `test_parser.hvn.skip` documente, `splitTopLevelEq` innocenté.
- **MCP loop** : `read_stdin 0` → `@intCast` sur errno négatif ;
  `F.parse_body ""` → assert sur EOF. `serve_once` = 1 frame.
- **MCP `web_lookup`** : incompatible `precalc+pick` (I/O réseau x7).

### Baseline
- 10/10 fichiers `tests/*.hvn` verts (éval, meta, parser lit,
  selfparse, mcp, mcp_tools, scheduler, kernel 1A, kernel Q).
- 5 commits : `c1294e1`, `7df7a01`, `0552fde`, `fb2098d`, `8a97df9`.

## 2026-10-20 (soir) -- TLS, DNS, open data, effects

### TLS (OpenSSL FFI)

- `src/platform/tls.zig` : SSL_CTX_new, SSL_new, SSL_set_fd,
  SSL_connect, SSL_read, SSL_write, SSL_shutdown. SNI via SSL_ctrl.
- 4 magics : `@tls_connect fd host`, `@tls_write h data`,
  `@tls_read h`, `@tls_close h`.
- `@tls_read` buffer dynamique (cap 16MB, chunks 16KB).
- `src/platform/tls_stub.zig` pour wasm (error.Unsupported).
- Test : `wikidata_live.hvn` retourne `HTTP/1.1 200 OK` (Wikidata).

### DNS parametre

- `dns_qname(host)` : encode generique (string_split + @char_string).
- `dns_resolve_a_com(host, server)` : serveur explicite.
- 6/6 tests offline (`test_dns_qname.hvn`).

### Stdlib

- `stdlib/effects.hvn` : `resume k v = (k v)` (alias .hvn).
- `stdlib/ontology.hvn` : RDF/KB en .hvn pur. 14/14 tests + Socrate.
- `stdlib/net/urlencode.hvn` : RFC 3986. 9/9 tests.
- `@char_string`, `@store_*` (5 magics).

### Book

- ch. 6 §11 `resume` explicite.
- ch. 11 §7 ontology .hvn, §8 open data, §9 ontologie live.
- B-erreurs : magics non reexportes par import.

### Baseline

Debug=0, TEST=0, RF=0, wasm_freestanding=0, wasm_wasi=0.
`test_bigint_d20` isolé KO (pre-existant, memoire 175 Mo).

## 2026-10-20 (matin) -- REPL, VFS, serveur HTTP pur, Fantasy Land, closure fix

### Book / REPL web

- **site-url="/heaven/"** : 404.html avec chemins absolus corrects
- **iframe REPL** pointe vers `/repl/index.html` explicite
- **VFS** : `/repl/core|stdlib|lib|tests/*.hvn` servis depuis leur vrai
  chemin (pas depuis `public/`). 0 fichier manquant au chargement.
- **cache-buster** : `extractHttpPath` strip `?` et `#` (`/repl/heaven.wasm?t=123` marche)

### Serveur HTTP en Heaven pur

- **`http_server.hvn` v1** : routing infixe (`if (string_ends_with p ".css") then ...`),
  4 routes statiques (`/`, `/common.css`, `/repl.html`, `/heaven.wasm`) — 200 OK.
- **`go.sh`** : `HEAVEN_NO_LEAK_CHECK=1` par défaut (threads démons).
- **`HEAVEN_NO_REPL=1`** : mode serveur-only sans SIGTTOU.

### Parser

- **`parsePostfix .str`** : `if (fn arg "str") then` marche (P0 résolu).
- **`string_ends_with`** retourne Bool (pas Int 0/1).

### Stdlib (`.hvn` pur, HKT V1b)

- **`fantasy_land.hvn`** : 10 classes Fantasy Land (McKenna) — Setoid, Ord,
  Semigroup, Monoid, Functor, Apply, Applicative, Chain, Monad, Foldable.
  13/13 tests.
- **`optics.hvn`** : Lens/Prism/Iso (Kmett simplifié) — 12/12.
- **`free.hvn`** : Free monad tag-encoded (Lonsdorf) — 6/6.
- **`transformers.hvn`** : MaybeT (Wilson) — 6/6.
- **`profunctor.hvn`** : partiel (dimap/lmap/rmap/pcompose).

### Runtime (Zig)

- **Capture de closure** : `mk_adder n _ = (lambda x -> (+ x n))` capture `n=3`.
  Fix `bound_syms` dans `evalFunction`. 8/8, 4/4, 2/2, 3/3, 8/8 sur 5 tests.
  Cas résiduel (ctor pattern 2-arg + ctor body) SIGSEGV, tracé.

### Baseline

ReleaseFast `--run-tests` = 0 fail. Debug = 0. wasm×2 = 0.

## 2026-10-19 (cloture) -- is_command, js_ollama_query, http_server.hvn v0

### Fix parser / evaluateur

- **`is_command`** (commit `51bf59a`) : les prefixes `help`, `stats`,
  `theorems`, `rules` (minuscule, sans espace) etaient traites comme
  commandes REPL. `helper _ = 42` silencieusement skippe. Toute une
  classe de noms de fonction mangee. Fix : match exact ou prefixe
  avec espace.
- **`js_ollama_query`** (commit `d8a33e8`) : le wasm freestanding
  importait `env.f` (nom de l'identifiant Zig) au lieu de
  `env.js_ollama_query` (nom du host JS). LinkError dans le REPL
  web. Fix : renommer l'extern dans les deux branches.

### Serveur HTTP en Heaven pur

- **`http_server.hvn` v0** (commit `2c35724`) : serveur multi-client
  en `.hvn`, 30 l. `@net_listen` + loop recursive + `@net_accept` +
  `@net_read` + `@net_write` + `@net_close`. Repond `hi`.
  Test : `curl http://127.0.0.1:8080/` -> `hi`.
- **`string_ends_with`** ajoute a `stdlib/string.hvn` (5/5 tests),
  avec warning documente (SIGSEGV en condition d'`if`).

### HKT V1b (pas 3)

- `@resolve_instance` et `@dispatch_instance` acceptent `.sym` en
  plus de `.lit.str` : `fmap List f xs` (commit `4841c6b`, 3 tests).
  V1b total 11 tests verts.

### Contraintes parser identifiees

- `string_eq` en condition d'`if` dans helper local -> SIGSEGV.
  `==` infixe OK. Voir `_syntax_gaps.md` section 2026-10-19.
- let-chain >= 3 niveaux dans helper -> valeur fausse.
- Forward ref de helpers -> mauvaise branche.

### Refutations

- **B3** entierement refute : le "3 bugs let-chain" venait de
  `is_command` qui mangeait `helper*`. Vrai fix : `normalizeLetChain`
  (`66f0b32`) pour le top-level run.
- **B2** entierement refute : les heredocs bash un-escapent `\n`
  avant ecriture. `printf` preserve. `\n`/`\r\n` marchent.

### Baseline

- ReleaseFast `--run-tests` = 0 fail (Debug = 3 crashes connus :
  test_parser, test_hashmap, test_bigint_d20).
- wasm32-freestanding = 0, wasm32-wasi = 0.

## 2026-10-19 (fin de session) -- HKT V1b 1+2, E5, B3 cutoff

### HKT V1b (matching structurel)

- **`@resolve_instance C T op`** -> `op_T` ou "". Table `instance_pairs`
  de V1a. Pas d'inference. 4 tests.
- **`@dispatch_instance C T op args...`** -> `op_T(args...)`. Type T
  passe en argument string (`fmap "List" f xs`). 4 tests (empty/
  one/multi + resolve intact).
- Décision : option A (matching structurel) retenue, cf. D-HKT1.

### E5 (partiel)

- **`bridge.zig`** : retire `matrix`/`fab` fields, imports
  `matrix_lib`/`autofab`. `startVesselServer(heaven, port, exiting)`.
  `main.zig` wrapper allégé.
- **E5-bis** : `main.zig` porte encore `Matrix.init`/`bob_loop`/
  `syncMatrixWithFile`. Extraction `bob_loop` = session suivante.

### B3 (let-chain) -- cutoff

- **FIXÉ** : `normalizeLetChain` top-level `heaven.eval` (`66f0b32`).
  `heaven run script.hvn` avec let-chain 2/3 niveaux OK.
- **KO** : let-chain helper `f _ = (let ... in let ... in body)`,
  `parseBodySmart`/`convertLetIn` non couvert.
- **NOUVEAU BUG** : `helper _ = 42` + `(helper 0)` en `heaven run`
  -> `ArityMismatch`. Probablement `splitStatements`/`runEvalFile`.
  Bloque E4b.
- **Tuto** : `docs/tutorials/no_let_chain.md` (workaround `fn`/`seq`).

### Baseline

- Debug=0, `zig build test`=0, ReleaseFast `--run-tests`=0 fail,
  wasm32-freestanding=0, wasm32-wasi=0.

## 2026-10-19 -- HTTP fullstack E3, JSON objects, baseline ReleaseFast

### Vessel / HTTP

- **E3a** : `serveTelemetry` délègue à `telemetry_store.render`.
  `WebBridge.store: *expr.Store`.
- **E3b** : `didSave` lit le fichier, split en statements,
  évalue via `Heaven.eval`. `WebBridge.heaven: *Heaven`.
  `syncMatrixWithFile` (stub) n'est plus appelé.
- **E3c** : dédup `heaven_expr`/`heaven_expr_mod`, retire
  `main_mod` orphelin de `bridge.zig`.

### JSON

- **H1/H2 clos** : le "bug" objects était un artefact de
  construction de string dans les tests (`\"` reste littéral en
  Heaven, 2 octets). Discriminants `test_disc2/3a/3b/5` : pattern
  OK, import qualifié OK, parser OK, lookup OK.
- Tests objects réels (`test_json_v1.hvn::mk_obj` via `poke_byte`),
  12/12.

### CI / baseline

- **3 crashes runner Debug-only** identifiés (`test_parser`,
  `test_hashmap`, `test_bigint_d20`, SIGSEGV). ReleaseFast = 0
  fail. Tracés dans `_runner_crashes_2026-10.md`. Priorité basse.
- Baseline 2026-10-19 : Debug build = 0, `zig build test` = 0,
  ReleaseFast `--run-tests` = 0 fail, wasm32-freestanding = 0,
  wasm32-wasi = 0.

## 2026-10-16 — Session marathon

Voir `docs/CHANGELOG_SESSION_2026-10-16.md` pour le détail complet
(10 chantiers, dettes tracées).

## 2026-10-15 (soir) -- Self-hosting : TCP, UDP, bitstrings P3

### Decisions
- **D-SH4** : pas de Zig std dans le code portable.
  `raw_syscall` ou `std.os.linux.syscall` uniquement.
- **D-SH1/2/3** : TLS via OpenSSL FFI, persistance Bitcask-like,
  IA via ONNX FFI.

### Livre
- **N1** : TCP client (@net_socket, @net_connect). Tests 5/5.
- **N1bis** : listen/accept/read/write raw syscalls. HTTP 13/13.
- **P3 bitstrings** : non aligne + /little + rest:bits. 74/74.
- **N2** : UDP socket (@net_socket_udp, @net_sendto, @net_recvfrom).
  DNS pur Heaven en cours (bloque par escape \x).

### Specs
- _selfhosting_roadmap.md : plan 9 etapes.
- _magic_0arg_gap.md : magics 0-arg strippes en RHS de let.
- _string_escape_gap.md : escapes \x non supportes.

### Book
- Chapitre 24 : Reseau.

## 2026-10-15 -- VFS, WASM 8 apps, book, fix type

### WASM / Web

- **wasm32-freestanding** : build exit=0 (contenu reel de wasm.zig
  restaure, `js_env` par alias).
- **8 apps Vessel** exposees : REPL, IDE, Dashboard, Docs, Tests,
  E-Graph, Process, Debugger.
- **GitHub Pages** : workflow `deploy.yml` (book + apps).
- **VFS** : 85 fichiers `.hvn` charges via fetch + manifest.
  `js_vfs_read_file` / `js_vfs_copy_buffer`.
- **`:load`** dans le REPL web : lit un fichier via le VFS et
  evalue chaque ligne.

### Book

- **Chapitres 19-23** : Algebres (Fantasy Land), HKT, CAS & E-Graph,
  HoTT, Validation.
- **5 SVG** : 19-algebras-chain, 20-hkt-functor,
  21-egraph-saturation, 22-hott-vs-cic, 23-validation-vs-result.

### Fix

- **`type true/"hello"/3.14`** retournaient `?`. Pre-reconnaissance
  directe des litteraux dans `typeOf`.
- **Separateur cmd/args** dans `repl.html::dispatch` (le wasm
  concatenait `"loadcore/std/list.hvn"`).
- **`File.content` + `Dir.openFile`** branches sur le VFS.

## 2026-10-14 -- C3 preemptif (D31), A-3a

### C3 -- Scheduler preemptif

- **Safepoint + budget de reductions** : `engine.reductions`
  decremente a chaque pas d'evaluation. A 0 -> `SuspendRequested`.
- **Fix livelock** : `schedule` avec budget insuffisant provoquait
  un freeze systeme. Fix A (garde budget==0) + Fix B
  (`.preempted` au lieu de `.blocked`).
- **`@budget_left`** : magic de cooperation budget-aware.
- **A-2** : hook capture conditionnel (`engine.capturing`) dans
  `evaluate`. Inerte en usage normal.
- **A-3a** : `TaskState.preempted` -- tache retriable au prochain
  `schedule`.

### Docs

- D31 + 3 addendums (`DECISIONS.md`).
- Specs : `_preemptive.md`, `_capture_eval.md`,
  `_cooperative_budget.md`, `_let_syntax.md`.
- Book : chapitre 13 (Concurrence) nuance.
- CI : `HEAVEN_NO_LEAK_CHECK=1` (aligne sur build.sh).

### Tests

- scheduler 3/3, preemptive 12/12, coop 4/4, split 3/3.

## 2026-10-09 (soir) -- Série Kmett + first-class + hex

### Série Kmett -- 4 chapitres, 3 modules

- **Ch14 -- Schémas de récursion** : `core/std/recursion.hvn`.
  `cata` (consommer), `ana` (générer), `hylo` (les deux), `para`
  (accès à la sous-structure). 22/22 tests.
- **Ch15 -- Optiques** : `core/std/lens.hvn`. Une lens est un couple
  `(getter, setter)`. `view`, `set_via`, `over`. 12/12 tests.
- **Ch16 -- Free monads** : `core/std/free.hvn`. AST d'opérations
  interprétable. Deux interpréteurs : `run_stack` (évaluation sur
  pile) et `run_trace` (collecte des logs). 14/14 tests.
- **Ch17 -- Catégories** : conceptuel. Foncteurs, monades,
  adjonctions, Yoneda. Documente pourquoi Heaven v0 ne peut pas
  (HKT, classes, quantification).

### Fix runtime -- fonctions first-class (`2810cc7`)

`((fst (pair g h)) 5)` échouait alors que `(let f (fst (pair g h))
(f 5))` marchait. Cause : dans `evaluate(.apply)`, la reconstruction
d'un `apply` gardait `span_a` avec l'opérateur original. 9 lignes.
Débloque les optiques, free monads, DSLs.

### Fix parser -- littéraux hex + parens triviales

- `0xFF` était tokenisé en `0` + `xFF` (deux tokens), produisant
  `(0 xFF)`.
- `parseFloat` acceptait `0x1` comme hex float C99 → `.float=1`.
- `(1) == 1` échouait (parens autour d'un atome produisaient un
  `apply` fantôme).

Corrigé dans `6fe55ec` + `0881c93`. `tests/test_parser_literals.hvn`
(23/23). Deux bugs préexistants débusqués au passage.

### RFC-0002 -- Bitstrings

- 4 magics bitwise (`band`, `bor`, `shl`, `shr`).
- P1 destructuration `<<x:4, y:8>>` -- 15/15.
- P2 construction `<<4:4, 5:4>>` -- 28/28 cumulés.
- P0 partiel : EBNF dans `GRAMMAR.md`. Tree-sitter différé (conflit
  GLR irréductible).

### Serveur HTTP statique (v2)

`core/http.hvn` remplace le hello-world par un vrai serveur de
fichiers statiques (~80 lignes) :

- Lit la requête (`io_read` + `string_of_bytes`).
- Extrait le path (`string_index_of` sur l'espace).
- Normalise : path terminant par `/` → `index.html`.
- Sert `src/vessel/public<path>` (`io_open` + `io_read`).
- 404 si absent, boucle infinie via `http_serve_loop` (TCO).
- Entrée : `http_serve unit`.

Usage : `./zig-out/bin/heaven run serve.hvn` puis
`curl http://localhost:8080/egraph-viz/`.

Permet de voir la viz egraph-viz (Qwen) en local, 100% Heaven.

### Book -- réorganisation

- Changelog avant les annexes (pas en préambule).
- Under the Hood en dernier chapitre (18).
- 8 transitions narratives ajoutées entre chapitres.

## 2026-10-09 — Chantier D21 : Unification du Lowering (100% complété)

### Pont Tree-sitter → Expr.Store
- **Statut** : ✅ COMPLÉTÉ
- **Nœuds supportés** : identifier, int, binary, call, pattern, simple_expr, var_decl, lambda
- **Commits** : `440a002` (let ... in), commit lambda
- **Impact** : Le pipeline principal peut désormais utiliser exclusivement le pont Tree-sitter pour toutes les primitives de base

### Lambdas
- Support du style classique : `\x. body`
- Curryfication automatique pour multi-paramètres
- Intégré dans : `03-syntax-in-functions.md` (à enrichir)

## 2026-10-08 (suite)

### Jalon 2 -- Structures de donnees en Heaven

- `core/std/array.hvn` : array mutable via raw_alloc. Push auto-resize.
- `core/std/string.hvn` : substring, index_of, starts_with. 15 tests.
- Magic `string_of_bytes(ptr, len)` pour construire une string depuis
  un buffer.

### Garde anti-shadowing

Les magics (`if`, `let`, `perform`, ...) ne peuvent plus etre
enregistres comme fonctions utilisateur. Message clair au lieu de
shadowing silencieux.

### Limites parser infix

- `if` prefixe sans parens casse.
- `if` multi-ligne avec `let-in` necessite des helpers nommes.
- Documente dans `docs/spec/_syntax_gaps.md`.

## 2026-10-08 — D8 3a-3-c-b : Scheduler coopératif

- 4 magics : `add_task`, `schedule`, `yield`, `task_state`.
- Scheduler round-robin avec budget par tâche.
- Modèle redémarrable (pas de reprise exacte, cf Voie B).
- 3 tests dans `test_scheduler.hvn`.
- Nouveau chapitre `14-concurrency.md`.

## 2026-10-07

Session fondatrice : **8 decisions structurantes**, ~42 tests nouveaux.

### Syscalls, IO, serveur (D10, D14, D16)

- **D10** : trois chemins d'acces systeme opt-in (A : `raw_syscall`,
  B : `@nom` via libc, C : freestanding `HEAVEN_NO_LIBC=1`).
- **D14** : IO en Heaven. 5 magics fins (`string_ptr`, `raw_alloc`,
  `raw_free`, `target_os`, `raw_syscall`). `io_open`/`io_read`/`io_close`
  dans `core/io_stream.hvn`.
- **D16** : serveur HTTP 100% Heaven. `core/http.hvn` repond sur 8080
  avec `Hello from Heaven`.

### Laziness, streams, BigInt (D12, D17)

- **D12** : laziness (`Tag.thunk` + `delay` / `force` + memoization).
  Streams paresseux dans `core/stream.hvn` (`stream_nats_from`,
  `stream_map`, `stream_filter`, etc.).
- **D17** : BigInt v0 en Heaven pur. `badd`, `bsub`, `bcmp`,
  `from_int`/`from_string`. Preuve : `10^26 + 1 > 10^26`.

### Syntaxe (D15, D18)

- **D15** : `let` magic symbol S-expr `(let name val body)`.
- **D18** : style Haskell multi-ligne. Loader par indentation +
  conversion `let x = v in body` -> `(let x v body)`. Le code devient
  lisible :

      http_serve_once unit =
        let sock = raw_syscall6 41 2 1 0 0 0 0 in
        ...

### Bugs resolus

- Multi-clauses (`parseBodySmart`).
- `force` dangling (`getPtr` apres `evaluate`).
- 3 sites `getPtr + evaluate` (actor, process, module alias).
- Panic `depth -= 1` sur `)` orpheline.
- `evalCmp` sur strings.

### Tests

- `test_stream_lazy.hvn` (8), `test_io_stream.hvn` (4),
  `test_bigint.hvn` (14), smoke 16.

## 2026-10-05

- Documentation mise à jour pour le pipeline HIR des déclarations `data` génériques.
- Ajout de la distinction entre types paramétrés (`List<a>`) et types dépendants (`Vec (n : Nat)`).
- Documentation du nouveau champ HIR `DataDecl.params`.

# Changelog du langage

## 2026-10-02 (après-midi)

### Ordre supérieur complet + compréhensions phase A (`f8e9535`)

Trois bugs racines :
1. **Symbole-fonction = valeur** : `evaluate(.sym)` rejettait
   tout symbole désignant une fonction user (UnboundVariable) --
   le bug « application partielle » du 28/09. `filter isBig ...`
   vivant. test_stream : 28 → 33/37.
2. **`defer env.delete` prématuré (3 sites)** : le corps d'une
   λ peut rendre une valeur différée qui résout le paramètre
   après la sortie -- le delete tuait le binding avant
   résolution. `filter (λx. (big x))` : suspension → résultat
   exact.
3. **Compréhensions phase A** : `(for (x <- xs) [(when p)] e)`
   désucré en texte vers `map`/`filter` du stdlib Stream.
   La forme carrée `[e | x <- xs, p]` et les générateurs
   multiples : phase B/C (tranchages ROADMAP).

Reste ouvert : le parseur de TEST (`parseOrDispatch`) ne
connaît pas λ S-expr -- 2 tests comprehension sur 12.

## 2026-10-02

### Cross-compilation QBE (--target)

- `compile-qbe <src> -o <out> [--target <name>]` : emet l'assembleur
  pour la cible demandee (QBE IL natif). Cibles : `amd64_sysv`,
  `amd64_apple`, `arm64`, `arm64_apple`, `rv64`.
- Sans `--target`, comportement natif inchange (QBE + cc + binaire).
- Verifie : assembleur correct produit pour les 5 cibles.
- Le binaire final pour cible etrangere necessite un cross-cc (non
  gere dans cette version).

### TCO mutuelle etendue - SCC 3+

- `fuseTailSCCs` generalise `fuseTailPairs` : tout SCC (2+ fonctions
  mutuellement recursives en tail) devient une fonction `$scc_N` avec
  tag dispatch a N branches. `findTailSCCs` utilise une fermeture
  transitive (Floyd-Warshall booleen).
- `f 1000000 = 200` sur un cycle `f -> g -> h -> f` (QBE + WASM).
- Non couvert : SCC avec arites differentes, trampolines generaux.
- Non-regression : 2-cycle (`isEven 100000000 = 1`), `fib`, `count_down`,
  `arith`.

### TCO mutuelle (QBE + WASM)

- WASM : `return_call` natif (proposal tail-call, wasmtime 49).
  `isEven 100000000 = 1` sur WASM, sans flag de pile.
- QBE : QBE 1.2 n'a pas de tail-call natif ; la recursion mutuelle
  est traitee par fusion SCC au niveau MIR. Une paire mutuellement
  recursive (a, b) devient une fonction `$scc_N` avec tag dispatch,
  les appels intra-SCC deviennent des appels a `$scc_N` avec tag
  constant. `isEven 100000000 = 1` sur QBE.
- Detection : `MirFunction.findTailPairs()`, dump debug via
  `HEAVEN_SCC_DUMP=1`.
- Non couvert : cycles de 3+ fonctions, trampolines generaux.
- Spec : `docs/spec/_tco_mutual.md`.
- Non-regression : `fib 25 = 75025`, `count_down 100000 = 100000`,
  `arith = 333338333350000` sur QBE et WASM.

### rewriteViaPipeline : convergence structurelle (a0a8485)

La détection de point fixe comparait les Ids -- or le pipeline
ré-alloue de nouveaux Ids à chaque passage, arbres identiques
compris. Break jamais pris : 10 rounds par côté, 20 saturations
e-graph. Fix : structuralEql aux 4 points de convergence.
**t_distrib : 1416ms -> 66ms (21x)**. Saturations : 20 -> 1.

Historique des fonctionnalités du langage. Les entrées sont en ordre
antéchronologique.

## 2026-10-01 (soir)

### Gardes en forme alignee -- continuation de clause (`89ead1f`, fix `b26eb9f`)

- Une ligne top-level commencant par `|` continue la derniere
  equation : memes nom/patterns, nouvelle garde. Pur sucre sur
  les clauses gardees (867ec43).
- Fix bisectione : use-after-free dans setLastEqLhs (hook en tete
  d'evalEquation liberait le LHS pendant que la continuation le
  lisait -- corruption tas, assert double-mapping DebugAllocator).
  867ec43 sain / 89ead1f crash -> memorisation deplacee en fin de
  parcours. Lecon : 28/28 sur la feature ne detecte pas un UAF ;
  la suite complete (convention #6) l'a attrape.
- tests/guards.hvn : 28/28.

## 2026-10-01

### Fix RAPL persistant (scripts/setup-rapl.sh)

- Nouveau script `scripts/setup-rapl.sh` qui detecte la plateforme
  et propose la bonne methode pour rendre lisible
  `/sys/class/powercap/intel-rapl/*/energy_uj` sans sudo (depuis la
  CVE-2020-8694, le kernel restreint la lecture au root).
- Guix System : snippet `/etc/config.scm` a coller, puis
  `guix system reconfigure`.
- NixOS : snippet `configuration.nix`, puis `nixos-rebuild switch`.
- Distro classique (lance en root) : installe
  `/etc/udev/rules.d/99-rapl-readable.rules`.
- `docs/spec/_bench.md` : la section RAPL renvoie vers le script.
- Resout la piste #4 du PROMPT_CONTINUITE.

### Knowledge / RDF / RDFS - POC

- Ajout de `src/knowledge/` : ressources URI/blank/literal, triples,
  assertions, provenance et `KnowledgeStore`.
- `KnowledgeId` reste distinct de `Expr.Id`.
- Ajout d'un reasoner RDFS minimal pour la fermeture transitive de
  `rdfs:subClassOf`.
- La fermeture est non destructive et produit des assertions
  `inferred`.
- Decision architecturale : Knowledge n'est pas un second IR ; tout
  passage vers le calcul Heaven passe par un lowering explicite vers
  `Expr`.
- Le POC ne couvre pas encore Turtle, SPARQL, OWL ou les autres regles
  RDFS.


### Guards sur clauses - `f p | cond = body` (`867ec43`)

- `FunctionClause.guard (?Id)` + `setLastGuard` : aucune signature
  existante modifiee. Extraction `|` a profondeur 0 du LHS,
  evaluation dans l'env des captures, refus -> nettoyage bindings,
  clause suivante (ordre lineaire preserve). `otherwise` = alias
  vers `true`. tests/guards.hvn : 17/17.
- Six bugs de suture corriges au passage : tokenizer LHS decalle
  apres extraction (preuve : les `__curry` comptaient les clauses
  `| otherwise`), split `=` face a `==`/`!=`/`<=`/`>=`, s-expr
  `==` non evaluable par evalMagic (normalisation de tete),
  `std.mem.replace` in-place = corruption de tas (SIGSEGV
  differe, diagnostique au gdb - buffer separe desormais).
- Conventions : #17 `std.mem.replace` exige src != dest ;
  #18 ASCII seul dans commands/patches/commits.
- Tranchages comprehensions poses dans ROADMAP (5 decisions,
  `7be1b81`).

### Tail Call Optimization (QBE + WASM)

- **Self-tail-calls** detectes et transformes en boucle dans les
  deux backends (`mir_qbe.zig`, `mir_wat.zig`). Un bloc est TCO si
  sa derniere instruction est un `call_user` vers la fonction
  courante et que le terminator est soit `ret(dest)`, soit un
  `jump` vers un bloc join pur (`phi+ret`).
- **QBE** : phi nodes d'entree pour les parametres (SSA strict),
  copies via temporaires. `count_down 10000000` compile et tourne.
- **WASM** : `local.set` directs (locals mutables). `count_down
  10000000` tourne **sans** le flag `-W max-wasm-stack=67108864`,
  qui n'est plus requis.
- Non-regression verifiee : `fib(25) = 75025`,
  `arith = 333338333350000`, `loop = 1000000` sur les deux backends.
- Limite : seuls les self-tail-calls sont couverts. La recursion
  mutuelle et les trampolines multi-fonctions restent a faire.

### Fix import readkey (45021e9)

- `interactive.zig` importait `platform/readkey.zig` depuis
  `src/runtime/shell/`, chemin qui ne resout pas. Fix :
  `../../platform/readkey.zig`.

### Ontologie - separation catalogue / semantique (Phases 1-2)

- **Renommage** : `src/core/ontology.zig` -> `src/core/algo_catalog.zig`.
  Le fichier est un catalogue d'algorithmes avec metadonnees de
  complexite, pas une ontologie au sens OWL/DL. Le nom `ontology` est
  libere pour un niveau semantique distinct (`c651fa9`).
- **Nettoyage** du catalogue : import `expr` mort supprime, ownership
  de `Concept.name` documente, `errdefer` ajoute, 3 tests
  (subsomption transitive, choix contextuel, classes d'equivalence)
  (`8c44091`).
- **Creation** de `src/core/ontology.zig` : squelette minimal avec
  `TrustLevel` (asserted/derived/certified), `Provenance`
  (source/source_id/timestamp), `Concept`, `Relation` (5 kinds),
  API `addConcept`/`addRelation`/`isA`/`filterByTrust`, 3 tests.
  Non branche dans `build.zig` - testable isolement via
  `zig test src/core/ontology.zig`.
- **Documentation** : `docs/spec/_ontology.md` passe de 5 questions
  ouvertes a 5 decisions actees.
- **Phases 3 et 4** planifiees : emission SMT-LIB + oracle Z3/cvc5,
  puis alimentation des labels MPST depuis l'ontologie.

### Tests

3 tests Zig ajoutes, executes isolement via `zig test`.

## 2026-09-30

### Compilation native QBE (jalon M3)
- Migration QBE 2021 (miroir figé) vers **v1.2** (release
  officielle c9x.me). Le miroir `andrewchambers/qbe` est abandonné.
- `heaven compile-qbe <src.hvn> -o <bin>` : parse -> MIR ->
  `emitQbe` -> qbe -> cc -> binaire natif.
- `heaven bench-qbe <src> [N] [--loop M]` : wall / cpu / energy
  RAPL / temperature / RSS.
- Compilation des fonctions utilisateur récursives (fib, choose) :
  fix en 3 bugs chaînés (`parseSExpr` pour `<`, `lowerRec`
  uniforme, `precompileUserFns` en 2 passes).
- **Intégré dans** : STATUS, BACKENDS, `_bench.md`.

### Compilation WASM via wasmtime (jalon M2b)
- `heaven compile-wasm <src.hvn> -o <bin.wat>` : MIR -> `emitWat`,
  exécution via `wasmtime run --invoke main`.
- `heaven bench-wasm <src> [N] [--loop M]`.
- `emitWatLoop` pour amortir le bootstrap wasmtime (~5 ms).
- Flag `-W max-wasm-stack=67108864` requis pour la récursion
  profonde (TCO WASM pas encore implémenté).
- **Intégré dans** : STATUS, BACKENDS, `_bench.md`.

### Benchmarking — 3 backends symétriques
- `heaven bench-interp` (in-process), `bench-qbe`, `bench-wasm`.
- Métriques : wall, cpu (RUSAGE_CHILDREN), energy (RAPL),
  temperature (thermal_zone), RSS.
- `bench/run.sh` : compare les 3 backends.
- `bench/progs/{count_down,arith,loop,fib}.hvn`.
- **Intégré dans** : `docs/spec/_bench.md` (méthodologie et
  résultats).

### Résultats marquants
- `count_down 100000` : QBE **0.06 ms** vs interprète 3500 ms
  (~59 000×).
- `fib 25` = 75025 : QBE **1.15 ms** vs interprète 29 824 ms
  (~26 000×).
- WASM (wasmtime) : ~2× plus lent que QBE, plus portable.

## 2026-09-29

### Scoped effects — `bracket` / `local` / `catch`
- Trois magic symbols synchrones : gestion de ressources, shadowing
  local, rattrapage d'erreur.
- `bracket(setup, body, teardown)`, `local(name, val, body)`,
  `catch(body, default)`. Synchrone, pas de continuations.
- 5 tests dans `test_suite.hvn`.
- **Intégré dans** : `docs/spec/_effects.md`, STATUS.

### Concurrence — décisions C1-C5 tranchées
- C1 : hybride sémantique-unifiée (coopératif garanti, préemption
  best-effort native).
- C2 : Option D (lazy closure copy) pour la distribution.
- C3 : reduction budget + safepoints.
- C4 : structured concurrency (scopes).
- **C3 V0+ (2026-10-14)** : safepoint + `@budget_left` (coopération) +
  `TaskState.preempted` (retriable). Tests : scheduler 3/3,
  preemptive 12/12, coop 4/4, split 3/3.
- C5 : sous-scheduler logique dédié.
- **Intégré dans** : `docs/spec/_concurrency.md`.

### Prototypes concurrence
- Prototype 1 : `spawn`/`tell`/`recv` (3 tests).
- Prototype 2-lite : `spawn(fn, init)` + `run(pid)` (2 tests).
- Prototype 3 : différé, nécessite décision continuations
  (`_continuations.md`).

### Migration `Store.applyArgs`
- Helper `Store.applyArgs(node)` + 7 sites migrés.
- Guard informatif `[apply DUP]` dans `store.apply`.
- **Intégré dans** : `docs/spec/_store_invariants.md`.

## 2026-09-25

### Windows — console UTF-8 + tab-completion + raw mode
- `x86_64_windows.zig::initConsole()` : `SetConsoleOutputCP(65001)`
  + `ENABLE_VIRTUAL_TERMINAL_PROCESSING`. Corrige l'affichage
  des caractères accentués (`op├®...` → `opérationnel`) et les
  couleurs ANSI.
- `enableRawMode` / `disableRawMode` (Windows) : `SetConsoleMode`
  sans `LINE_INPUT` / `ECHO_INPUT` / `PROCESSED_INPUT`.
  Tab-completion et flèches historiques fonctionnent.
- Raw mode **encapsulé dans `src/platform`** : `ConsoleRawMode` +
  `enableRawMode`/`disableRawMode` dans `x86_64_windows.zig` et
  `x86_64_linux.zig`. `interactive.zig` n'a plus de `#if OS`
  pour le raw mode (règle : tout le spécifique OS vit dans
  `src/platform/`).



### Type-dep v2e — fix bug silencieux v2d + `holesToEvars`
- **Bug découvert** : `_` est parsé en `Tag.hole`, et
  `unify_proof.unify` ne lie que les `Tag.evar`. Résultat :
  `subst_v2d` restait **toujours vide** entre v2d et v2e
  (`body_used == body`, no-op silencieux non détecté par les
  tests v2d car le pattern matching engine liait les variables
  de pattern indépendamment).
- **Fix** : `Heaven.holesToEvars` remplace les holes par des
  evars frais avant `unify`. Message de succès expose
  `(subst: N)` quand N > 0.
- **Portée honnête** : le mécanisme tourne, mais aucun body
  réaliste n'est affecté aujourd'hui (le body est parsé
  depuis une string utilisateur, jamais d'evar dedans). v2e est
  préparatoire à **v2f** (unification vraie `Vec (n + m)`
  modulo arithmétique).
- 2 tests : `subst:` présent sur type paramétré, absent sur
  type non paramétré.
- **Intégré dans** : `03-syntax-in-functions.md`, STATUS.

### Logic — `fact` / `query` en langage (étape 1)
- `Heaven.kanren` : instance de `kanren_expr.Kanren` (Store-based,
  pas `logic/kanren.zig` qui est `Term`-based).
- `fact name arg1 arg2 ...` : assert un fait dans le KB kanren.
- `query name arg1 ...` : pattern matching simple, `_` = hole,
  retourne le nombre de solutions.
- Utilisables dans un `.hvn` (pas seulement au shell).
- **Note (2026-10-06)** : `?-` Prolog, `:p-fact` et `:p-rule` sont
  désormais exposés au REPL (voir `12-knowledge.md`).
- **Intégré dans** : STATUS.md, ce changelog.

### Architecture — RFC-0001 5/5 (complet)
- Extraction de `import.zig` : `ImportState`, `resolveImportPath`,
  `evalImport` (~270 lignes retirées de `heaven_expr.zig`).
- Cycle `HeavenError` brisé : `ImportError = error{OutOfMemory}`
  local, wrapper dans `heaven_expr.zig`.
- Pattern `heaven: anytype` (déjà utilisé pour `std_loader`).
- `heaven_expr.zig` : 4367 → 4101 lignes.
- Découpage RFC-0001 terminé : `io_handler`, `expr_parser`,
  `hole_runtime`, `unify_proof`, `std_loader`, `import`.
- **Intégré dans** : `10-under-the-hood.md` (enrichi),
  STATUS.md.

## 2026-09-24

### Type-dep v2d — unification d'indexes dépendants
- `Heaven.ctor_results` : ctor → forme canonique du résultat
  (`Nil → "Vec zero"`, `Cons → "Vec (succ _)"`), peuplé dans
  `evalDataDecl`.
- `evalEquation` : unification best-effort via `unify_proof.unify`
  entre `ctor_results[ctor]` et le domaine déclaré ; instanciation
  du RHS sous la substitution avant `registerClause`.
- Tests : `ctor_results` peuplé, acceptation `Cons`, rejet v2c
  (`Nil` vs step), no-op types non paramétrés, end-to-end
  `head (Cons 42 Nil) → 42`.
- **Note** : infrastructure en place ; aucun test actuel ne prouve
  que la substitution **change** un résultat (à valider en v2e avec
  `Vec (n + m)`).
- **Intégré dans** : `03-syntax-in-functions.md`, STATUS.

### Architecture — RFC-0001 4/5
- Nouveaux modules extraits de `heaven_expr.zig` :
  `unify_proof.zig` (API proof/tactics : Ctx, Subst, unify,
  instantiate, rewriteIn), `std_loader.zig` (chargement boot-time
  io.hvn + std/*.hvn).
- Pattern : `heaven: anytype` pour éviter le cycle
  `heaven_expr ↔ std_loader`.
- **Intégré dans** : `10-under-the-hood.md` (à enrichir).

## 2026-09-23

### Types dépendants (surface) — chantier #type-dep
- `data Vec (n : Nat) = Nil | Cons a (Vec n)` : parsing + registre.
- `sig head : (n : Nat) -> Vec (succ n) -> a` : vérification qu'une
  signature Π est bien formée (règle CIC).
- Vérification structurelle des patterns : arité ctor, kind, et
  compatibilité base/step (`head _ Nil` rejeté, `head _ (Cons x _)` OK).
- **Intégré dans** : `03-syntax-in-functions.md`, `A-syntaxe.md`.

### Modules et imports — chantier #module
- `module M` ouvre un namespace.
- `import "path.hvn" [as Name]` charge un fichier et l'alias sous `Name.x`.
- `import Name` cherche `core/std/<nom>.hvn` puis `core/<nom>.hvn`.
- `export foo` : contrôle des alias sous `Name.x`.
- Détection de cycles, `HEAVEN_PATH`.
- `strict on/off` : mode opt-in qui n'enregistre les définitions que
  sous `M.x`.
- **Intégré dans** : `11-modules.md`, `A-syntaxe.md`.

### Tactics — chantier #tactics v1 → v4
- `prove t by { simplify; induction x; rewrite IH }` : bloc composable.
- Tactiques : `simplify`, `reflexivity`, `assumption`, `auto`,
  `cases x`, `induction x`, `rewrite H`, `apply H`, `exact h`,
  `seq`, `try`, `repeat`.
- REPL interactif : `prove t by {` ouvre un prompt `>` avec affichage
  `Goal N/N`.
- Unification simple via `Tag.evar` (métavariables internes).
- **Intégré dans** : `08-proofs.md`, `A-syntaxe.md`, `C-glossaire.md`.

### Stdlib
- Chargés au boot (`core/std/*.hvn`) : `Bool`, `List`, `Option`,
  `Pair`, `Result`.
- **Intégré dans** : STATUS, `01-starting-out.md` (indirectement,
  les exemples marchent).

### Noyau
- `Tag.evar` — métavariables internes (distinctes de `Tag.hole`).
- `Store.pi` — fix d'un bug historique (`payload` = Sym, pas Id).
- Pattern matching : `_` traité comme wildcard (tag `.hole`).
- **Intégré dans** : `10-under-the-hood.md` (à enrichir).

### Architecture
- Découpage RFC-0001 en cours : `io_handler.zig`, `expr_parser.zig`,
  `hole_runtime.zig` extraits de `heaven_expr.zig` (197 → 166 Ko).
- **Intégré dans** : `10-under-the-hood.md` (à enrichir).

### Documentation
- `docs/COMMANDS.md` : carte langage vs shell.
- `docs/capabilities.md` : design capabilities (WASI / Cap'n Proto).
- `docs/ROADMAP.md` : #units, #codegen-targets, #egraph-viz.

## 2026-09-22 et avant

Voir `git log` pour l'historique détaillé. Les features suivantes
sont déjà intégrées dans les chapitres :

- Holes v1 (`_`, `:hole`, `:refine`) — `08-proofs.md`.
- IO par effets (`print`, `readFile`, `writeFile`, `readLine`) —
  `06-effects.md`, `09-real-world.md`.
- QTT (`let linear/erased/many x = ... in ...`) — mention dans le
  book, à enrichir.

## Notes non publiées — hors chronologie des livraisons

### 2026-12-17

### Réseau et cycle de vie
- Contrat de propriété explicite pour les payloads des files réseau :
  copie à la publication, transfert à la réception, libération à
  l'éviction et à la destruction.
- Nettoyage des files de commandes et des messages restants à l'arrêt.
- Durcissement des chemins de fermeture et de synchronisation.
- Pont WebRTC : callback de réception, validation de l'enveloppe,
  copie du payload avant publication.

### Limites documentées
- Le backend WebRTC natif sélectionné reste un stub ; libdatachannel
  n'est pas revendiqué comme intégré.
- La documentation distingue le décodage du protocole et le transport.

### Documentation
- Ajout de `docs/spec/_network_ownership.md`.
- Mise à jour des chapitres réseau v1 et v2.
- Ajout d'une illustration du transfert de propriété des messages.
- Validation native : `zig build` ; tests : 542 réussis, 1 ignoré.

### 2026-12-03

### Ajouté
- Annexes H — Limitations connues (Gardes et Récursivité)
- Annexes I — Spécifications MIR (Motifs imbriqués)
- Test 43 — Fonction multi-clauses avec signature explicite et paramètre nommé
- Liaison des paramètres nommés dans le bloc optimisé MIR (`desugarClauses`)

### Résolu
- ✅ Gardes dans les clauses — paramètres nommés visibles dans le bloc optimisé
- ✅ Fonctions multi-clauses avec signature explicite : paramètres maintenant liés dans tout le bloc
- Test 22-guards réactivé (plus de fichier .skip)

### Documentation
- SUMMARY.md : ajout des annexes H et I


## 2026-12-26 — Durcissement des substituteurs et correction E-graph

- Les substituteurs de patterns et de bêta-réduction E-graph snapshotent les arguments avant toute récursion sur le callee ; les tests forcent une croissance du pool.
- Le substituteur E-graph n'inclut plus `span_a[0]` dans les arguments passés à `Store.apply`, qui préfixe déjà le callee. La fonction n'est donc plus dupliquée dans l'application reconstruite.
- Une régression couvre aussi la lambda liée à l'environnement dont l'argument fait croître le Store avant l'évaluation du corps.
- L'audit S0 global reste ouvert.

## 2026-12-26 — Pliage littéral sans débordement signé

- `SimplifyEngine.evaluateLiteral` utilise les opérations arithmétiques vérifiées pour `+`, `-` et `*` ; le dépassement laisse l'expression non réduite.
- La division rejette zéro et le cas `minInt(i64) / -1` avant `@divTrunc`.
- Les tests couvrent les débordements positifs/négatifs et une addition ordinaire.


## 2026-12-26 — Substitutions sûres dans le TypeChecker dépendant

- `TypeChecker.substituteVariable` et `TypeChecker.substVar` snapshotent les arguments/enfants avant toute récursion qui peut reconstruire le Store.
- `TypeChecker.typesEqual` snapshotte les arguments des applications et conserve les codomaines `Pi` sous forme d'IDs scalaires avant la substitution alpha-équivalente.
- Trois régressions forcent la croissance du pool pendant les substitutions d'applications, de binds et la comparaison de types dépendants.
- L'audit S0 global reste ouvert.


## 2026-12-26 — Cohérence du callee après abaissement

- `Store.lowerRec` met à jour `Node.payload` lorsqu'un callee `.apply` non primitif est abaissé ; `payload` et `span_a[0]` restent synchronisés.
- Un test couvre l'abaissement d'un callee `.tuple` sous une application parent.

## 2026-12-28 — Opérations d'intersection d'intervalles exacts

- `ExactBoundedQuantity.contains` teste l'appartenance avec des bornes rationnelles exactes et inclusives.
- `intersects` et `intersection` respectent les dimensions physiques ; les intervalles fermés qui se touchent ont une intersection ponctuelle, les intervalles disjoints renvoient `null`.
- Tests pour bornes partagées, disjonction et incompatibilité dimensionnelle.


## 2026-12-28 — Appartenance d'intervalle avec conversion d'unité

- `contains` explicite désormais que sa valeur est déjà en unités SI canoniques.
- Ajout de `containsIn(value, unit)` : conversion rationnelle exacte et rejet des dimensions incompatibles.
- Tests avec kilomètres/mètres, valeur hors intervalle et dimension temps incompatible.

## 2026-12-28 — MPST : rejet des cycles dans les protocoles linéaires

- `GlobalProtocol.project` vérifie l'acyclicité avant de parcourir ou projeter le protocole ; un cycle accidentel retourne `CyclicProtocol`.
- `GlobalProtocol.deinit` coupe les cycles éventuels et libère le suffixe possédé de manière itérative, sans récursion non bornée ni double destruction de la racine.
- Test adversarial d'un cycle construit par pointeurs, suivi d'un nettoyage idempotent.
- Les cycles ne sont pas interprétés comme une récursion MPST ; `mu/var` reste une extension explicite future.


## 2026-12-28 — MPST : libération itérative des SessionType

- `SessionType.deinit` libère maintenant les continuations de manière itérative, sans récursion proportionnelle à la profondeur du protocole.
- Les cycles de pointeurs malformés sont coupés avant destruction ; la racine empruntée n'est jamais libérée.
- Tests adversariaux sur 10 000 étapes et sur une continuation cyclique.
- La projection récursive et `isDual` restent des limites distinctes ; aucun support de récursion MPST n'est revendiqué.


## 2026-12-28 — MPST : budget de profondeur de projection

- La projection du prototype linéaire refuse explicitement les chaînes de plus de 512 étapes avec `ProtocolTooDeep`, plutôt que de risquer une récursion de pile non bornée.
- Test adversarial sur une chaîne au-delà du budget.
- Cette borne protège la projection uniquement ; `SessionType.isDual` reste récursive et n'est pas encore adaptée à des graphes non fiables.


## 2026-12-28 — MPST : dualité itérative

- `SessionType.isDual` compare les continuations en boucle, sans récursion de pile.
- Les cycles de pointeurs malformés sont refusés ; les protocoles récursifs explicites restent hors périmètre.
- Tests sur 10 000 interactions duales et sur des continuations cycliques.


## 2026-12-28 — MPST : projection itérative

- Remplacement de la projection récursive par une collecte et construction itératives.
- `project` conserve un budget par défaut de 512 interactions ; `projectBounded` expose un budget explicite.
- Test sur un protocole de 10 001 interactions avec projection d'un rôle qui n'intervient que dans la première étape.


## 2026-12-28 — MPST : contrat de durée de vie des sessions

- La documentation et les commentaires de type précisent que les nœuds de continuation sont possédés par la session projetée.
- Les slices d'endpoints/labels et les identifiants Core restent empruntés au protocole source et au Store ; leurs durées de vie doivent couvrir celle de la session.
- La libération utilise le même allocateur que la projection.

## 2026-12-28 — Contrôle des permissions GitHub Actions par job

- Le contrôle CI inspecte les permissions globales et celles de chaque job.
- Les permissions d'écriture sont refusées hors du seul job Pages `deploy`, limité à `pages: write` et `id-token: write`.
- Ajout de tests adversariaux pour `contents: write`, `write-all` et les permissions Pages déplacées.

## 2026-12-28 — Parseur de permissions CI isolé et fail-closed

- Extraction de la politique des permissions GitHub Actions dans un module importable sans exécuter le vérificateur global des workflows.
- Les blocs vides et les valeurs `read-all` au niveau d'une permission nommée sont rejetés ; seuls `read` et `none` sont admis pour les permissions de portée.
- Les tests couvrent les formes invalides et évitent tout effet de bord d'import du vérificateur.


## 2026-12-28 — Refus des permissions CI `write-all` même dans le job de déploiement

- Le contrôle n'autorise désormais que les valeurs exactes `pages: write` et `id-token: write` dans le job `deploy` de `deploy.yml`.
- Ajout de tests adversariaux empêchant `pages: write-all` et `id-token: write-all` de bénéficier de l'exception réservée aux permissions minimales.


## 2026-12-28 — Parseur de permissions strictement fermé

- Les entrées non reconnues, mal indentées ou imbriquées dans un bloc `permissions` ne sont plus ignorées silencieusement : elles provoquent un rejet.
- Les commentaires et lignes vides restent admis ; les permissions doivent respecter le mapping scalaire explicitement couvert par les tests.
- Ajout de fixtures négatives pour une permission imbriquée et une entrée mal formée.
Rapport JSON du doctor natif

- Ajout d'une sortie JSON structurée pour les 12 entrées contrôlées par le doctor natif.
- Émet les fragments JSON directement dans l'ordre, sans arbre récursif de concaténations ; les labels et chemins sont des constantes maîtrisées.
- CI vérifie unicité des contrôles, forme du rapport et statut de chaque entrée.
- Limites documentées : inventaire de présence uniquement, pas un audit complet de l'environnement ni une preuve de sécurité.

## 2026-12-28 — Sécurisation des entrées Vessel et WebRTC

- Lie les messages iframe à l'origine et à la fenêtre source attendues, sans cible `postMessage('*')`.
- Borne les trames RTC, les messages en attente, les buffers DataChannel et les octets conservés par la file.
- Sépare explicitement le PeerId historique (chaîne hexadécimale NUL-terminée) du PeerId natif (16 octets binaires), avec deux callbacks et validations distincts.
- Ajoute des contrats CI et des tests de régression sur les frontières d'entrée.

## 2026-12-28 — Libération sûre des continuations River

- Ajoute `releaseContinuation` avec callback destructeur pour les handles runtime capturés.
- Un échec de destruction conserve le lease et l'état préempté ; une destruction réussie libère le handle avant annulation/terminaison.
- Ajoute une régression couvrant échec de destruction, conservation du lease et annulation après libération.

## 2026-12-28 — Dualité et transformations bidirectionnelles

- Distingue les transformations aller-retour des dualités de rôles définies par une règle sémantique.
- Précise les obligations de fidélité, provenance, ownership, effets, erreurs et pertes.
- Documente les limites des tests round-trip et les obligations de projection des protocoles.

## 2026-12-28 — Contrat du Hab Web Target

- Ajout du manifeste versionné Hab Web Target, de son schéma JSON Schema et d'un exemple.
- Ajout d'un test de contrat CI pour les champs requis, les références d'assets et les politiques de déploiement.
- Clarification : Hab Web Target est une cible/application web construite avec le framework Hab, pas une redéfinition du framework ni l'IDE Web Heaven.

## 2026-12-28 — Gates de maturité HoTT, OTP et MPST

- Ajout de critères H0–H4 pour le noyau HoTT/Cubical, R0–R2 pour River/OTP et P0–P3 pour MPST.
- Distinction explicite entre jalons techniques, versions de l'écosystème et garanties réellement démontrées.
- Précision des exigences de preuve, de supervision, de projection des sessions et de comportement sous panne.

## 2026-12-28 — Contrats Hab FRP et backends cibles

- Ajout des spécifications Hab FRP et audit de préparation à la production, avec distinction entre MVU/Behavior/Event existants et FRP complète.
- Ajout des contrats prospectifs des backends JavaScript, JVM et BEAM, sans revendiquer leur implémentation depuis la MIR.
- Index documentaire synchronisé.

## 2026-12-28 — Vérifications de bornes du codec réseau

- Les sérialiseurs et désérialiseurs vérifient les longueurs par soustraction après validation de l'offset, sans addition susceptible de déborder.
- Les offsets corrompus et les longueurs hostiles sont rejetés avant tout accès mémoire ; tests de régression avec `maxInt(usize)`.

## 2026-12-28 — Architecture convergente HoTT, QTT, MPST, River et OTP

- Port propre du document de convergence : contrats de frontière, ordre de construction du noyau, limites MPST/OTP/River, statuts de preuve et trajectoire de compilation WASI auto-hébergée. Le document distingue explicitement propositions, code existant et garanties démontrées.

## 2026-12-28 — Correction du statut réel des capacités


- Correction de la matrice des contrats : `cap_acquire` n'est pas un no-op et le kind universel `any` a été retiré.
- La limite de sécurité restante est l'acquisition self-service sans politique de grants fournie par l'hôte ; ce mécanisme ne constitue donc pas un sandbox.
- Les contrats sur les effets et capacités restent hors périmètre tant que l'autorité d'acquisition n'est pas imposée par l'hôte.

## 2026-12-28 — Audit des continuations et conformité WASI

- Clarification des garanties réellement offertes par le prototype symbolique de capture/restauration : ni one-shot sûr ni multi-shot sûr, et aucune preuve de transfert d'ownership QTT.
- Ajout de gates explicites avant intégration au scheduler : consommation/invalidation ou clonage `ω` typé, tests de double reprise, abandon/libération et transfert d'ownership.
- Distinction des niveaux de conformité WASI : WIT parsé, bindings générés, composant émis, composant exécuté et sémantique de frontière testée.

## 2026-12-28 — REPL type-driven et état réel de l'inférence

- Ajout d'une spécification de première classe pour le REPL type-driven : exploration, contexte, holes, preuves, évaluation sûre et intégration HDE.
- Mise à jour du chapitre 3 pour distinguer la reconnaissance de littéraux, l'inférence partielle `Infer.typeOf`, le stub distinct `TypeEnv.infer` et les stubs de `DependentChecker`.
- Retrait des exemples qui présentaient l'occurs-check et la généralisation polymorphe comme des garanties déjà acquises.
- Les jalons du REPL exigent désormais un checker effectif, des diagnostics structurés et des tests négatifs avant d'afficher « vérifié ».

## 2026-12-27 — Lawcheck : lois algébriques et round-trips bidirectionnels

- Ajout de combinateurs Heaven-native pour propriétés unaires/binaires, commutativité, associativité et involutions.
- Ajout de `check_roundtrip`, qui distingue explicitement les deux directions d'une transformation inverse.
- Tests ajoutés ; ces campagnes restent des vérifications par échantillonnage, pas des preuves universelles.

## 2026-12-27 — Première tranche MIR M0 : liaison des signatures

- Index stable des signatures déclarées dans le Store ; aucune conservation de pointeur invalide après réallocation.
- Métadonnées de liaison explicites sur les définitions MIR : absent, arité incompatible, paramètres incompatibles ou attachée.
- Préservation testée des types déclarés et des cinq quantités `erased/zero/one/omega/linear` au CoreLowerer.
- Limite : pas encore de table complète par registre, ni de vérificateur MIR typé/SSA/QTT.

## 2026-12-27 — Traversée des choix MPST polarisés

- Les choix polarisés sont isolés dans `stdlib/mpst.hvn` (`STSelect` / `STOffer`) pour préserver sans changement l'algèbre historique `stdlib/mpst.hvn`.
- `labels` et `project_side` traversent désormais les deux branches de `STSelect` et `STOffer`.
- Tests ajoutés pour les labels et les projections directionnelles.
- `MTChoice` multipartite reste explicitement non polarisé : pas de fausse revendication de projection globale correcte.

## 2026-12-27 — HCF : première tranche CIDv1

- Ajout du parsing strict CIDv1 (base32 minuscule, sans padding), des codecs raw/DAG-CBOR et des multihash SHA2-256/BLAKE3-256.
- Vérification du contenu par digest, décodage canonique des varints et refus explicite des formats/algorithmes non supportés.
- Encodage sans allocation implicite avec buffers fournis par l'appelant ; limites documentées de 36 octets binaires et 59 caractères base32.
- Ajout de `Cid.verifyBounded` : contrôle de taille avant hachage, sans allocation, avec erreurs distinctes pour quota, version et digest.
- Tests de vecteurs connus, aller-retour, corruption, troncature, débordement, canonicalité et capacité des buffers.
- Cette tranche ne fournit pas encore DAG-CBOR, CAR, ContentStore, transport réseau ni confiance éditeur.
- Ajout du contrat de conception `_hcf_store.md` : quotas obligatoires, vérification avant admission, staging non visible, publication atomique et rollback ; aucune implémentation persistante n'est revendiquée.



## 2026-12-27 — QuickCheck v2 : rapports et shrinking borné

- Conservation de l'API `check` v1 et ajout de `check_seed` pour contrôler la reproductibilité.
- Ajout de `check_report` : index du premier échec, seed et contre-exemple.
- Shrinking générique piloté par un shrinker Heaven pur, avec budget total de candidats pour garantir la terminaison.
- Le résultat est minimal relativement au shrinker et au budget, pas globalement.
- Tests ajoutés ; validation CI sur le HEAD rebasé en attente.

## 2026-12-27 — Premier émetteur SMT-LIB QF_LIA

- Ajout d'un sérialiseur pur, déterministe et borné pour un sous-ensemble Bool/Int QF_LIA.
- Validation des sorts, identifiants de symboles et racines d'assertions ; rejet des symboles dupliqués et nœuds invalides.
- Tests golden/déterminisme et cas de refus.
- Aucun adaptateur Z3/cvc5, connexion typechecker ou certification ProofCore n'est revendiqué.
## 2026-12-27 — Audit de l'intégration runtime WebRTC

- Précision documentaire : le backend C++ libdatachannel et l'ABI moderne sont présents et liables, mais le runtime appelle encore le shim historique dont l'envoi est inerte.
- `NativeWebRTC` n'est pas encore raccordé au bridge, à la signalisation TCP ni à la file applicative ; aucun P2P entre deux processus Heaven n'est revendiqué.
- La suite requise est le raccordement du cycle SDP/ICE/DataChannel, puis un test bidirectionnel multi-processus incluant fermeture et reconnexion.

## 2026-12-27 — Première tranche du comparateur GREEN & FAST

- Ajout d'un harness natif configurable Heaven/C/Rust/Zig et de deux workloads communs (sum-of-squares CPU et buffer mémoire 8 MiB) avec vérification exacte du résultat avant mesure.
- Compilation mesurée séparément ; warmup exclu ; répétitions, médianes, données brutes, versions, options, commit et empreintes des sources conservés en JSON.
- Mesures optionnelles de durée murale, CPU, RSS et énergie package RAPL ; compteurs absents conservés comme indisponibles.
- Front de Pareto séparé sur durée, RSS et énergie ; tests unitaires du parseur RAPL, du Pareto et des statuts d'exécution.
- Limites explicites : RSS échantillonné, énergie package sensible au bruit système, allocations et octets copiés pas encore instrumentés ; un workload ne constitue pas un classement universel.

## 2026-12-27 — Allocation des positions source sans perte silencieuse

- `Bridge.recordPos` propage désormais les erreurs d'allocation des tables de positions au lieu de les ignorer.
- Le contrôle strict s'interrompt si une plage source ne peut pas être conservée, évitant les diagnostics trompeurs en `0:0`.
- Les contrats et livres v1/v2 précisent cette exigence de correction.

## 2026-12-27 — Références non définies structurées

- Le contrôle strict des noms émet désormais le code `E1001` avec plage source et aide de correction.
- Les positions des identifiants sont conservées depuis Tree-sitter jusqu'au collecteur commun de diagnostics et au LSP.
- La vérification stricte reste opt-in et ses limites de portée sont explicitées ; aucune correction automatique n'est appliquée.

## 2026-12-27 — Compilation Target-Native First

- Ajout du contrat de sélection Reuse/Adapt/Lower/Implement selon la compatibilité sémantique des capacités natives.
- Documentation des profils JVM/JDK 25 et BEAM/OTP 29 comme recherches prospectives, sans revendiquer de backend implémenté.
- Formalisation de la compilation bidirectionnelle, des classes de fidélité Exact/Normalized/Partial/Lossy et des tests de round-trip.
- Chapitre 44, interlude v2, schémas SVG et index des spécifications synchronisés.

## 2026-12-27 — Diagnostics structurés et actionnables (première tranche)

- Ajout des codes stables, des plages source, des aides optionnelles et du signalement explicite d'une collecte incomplète.
- Les erreurs de syntaxe `E0001` et d'arité `E1002` donnent désormais une localisation et une piste de correction.
- Le LSP transporte le code et l'aide, avec échappement JSON correct des chaînes.
- Le contrat complet est défini dans `docs/spec/_diagnostics_contract.md` ; les diagnostics QTT, MIR, capacités, concurrence et runtime restent à raccorder.

## 2026-12-27 — Admission MCP par schéma du registre

- Les appels `tools/call` sont validés avant dispatch contre le `inputSchema` provenant du registre Heaven.
- Les arguments obligatoires absents, les objets d'arguments mal formés et les types incompatibles sont rejetés.
- Le validateur implémente explicitement le sous-ensemble object/properties/required/types primitifs, pas tout JSON Schema.

## 2026-12-27 — Contrat d'interopérabilité SMT-LIB

- Spécification du futur émetteur SMT-LIB depuis des contraintes Heaven déjà typées, avec fragment initial volontairement limité et refus explicite des opérations non prises en charge.
- Z3/cvc5 sont définis comme oracles : `sat` produit un témoin candidat, `unsat` reste une affirmation externe, `unknown` ne conclut rien.
- Provenance, budgets, supervision des processus et vérification indépendante par ProofCore sont des exigences ; aucun émetteur ni adaptateur n'est revendiqué comme implémenté.

## 2026-12-27 — Politique de versionnement de l'écosystème

- Distinction entre jalons produit (`0.1`–`1.0`), incréments techniques (MIR M*, River R*, Hab H*, preuve P*, interop I*) et versions SemVer réellement publiées.
- Versions indépendantes pour Heaven, River, Hab, bibliothèques, ABI, formats et protocoles ; matrice de compatibilité requise pour les bundles.
- Les numéros de roadmap ne sont ni des tags Git ni des déclarations de stabilité. Voir `docs/spec/_versioning_policy.md`.

## 2026-12-26 — Orchestration bornée des moteurs de raisonnement

- Ajout d'un registre d'adaptateurs possédant ses métadonnées et d'un collecteur copiant les preuves et les identifiants de rapport.
- Branchement des moteurs natifs RDFS, Prolog et miniKanren avec budgets d'exécution explicites et rollback des résultats partiels.
- Plafond de confiance contrôlé par l'hôte : `untrusted` par défaut, `inferred` pour le seul adaptateur RDFS intégré ; aucun moteur ne peut s'auto-certifier.
- Extension des identités de provenance aux solveurs SMT, Lean et Rocq ; les connecteurs externes restent à construire.

## 2026-12-26 — Capabilities TLS par opération

- `@tls_connect/read/write/close` exigent désormais des capabilities distinctes ; la connexion vérifie le scope hostname.
- Les exemples HTTPS et Wikidata acquièrent explicitement les quatre droits TLS et conservent `net:close` pour fermer le handle TCP opaque après `@tls_close`.
- Les scopes TLS read/write/close restent globaux dans ce V0 ; l'acquisition des capabilities reste self-service.

## 2026-12-26 — Enforcement des opérations TCP

- Chaque primitive TCP `accept/read/write/close` vérifie maintenant son kind dédié avant l'appel système ; le serveur HTTP Hab acquiert les droits séparément.
- `@net_http_respond`, primitive agrégée qui contournait les contrôles, échoue fermé avec `NotSupported`.
- Tests unitaires ajoutés pour le rejet des kinds croisés et des scopes incompatibles.
- La provenance capability/fd, l'acquisition self-service et l'héritage des droits TLS restent des limites explicites ; aucun sandbox complet n'est revendiqué.

# Changelog du langage

## 2026-12-26 — Durées de vie Store dans Math et TypeChecker

- `Math.integrateExpr` et `Math.simplifyMath` snapshotent leurs IDs frères avant la récursion, qui peut réallouer `Store.pool`.
- `TypeChecker.inferApply` copie domaine/codomaine et argument avant `checkType`, qui peut allouer dans le Store.
- Ajout de trois régressions avec croissance forcée du pool pour l'intégration, la simplification et l'inférence de types.
- L'audit S0 #38 reste ouvert : ces corrections ne couvrent pas tous les consommateurs de slices.


## 2026-12-26 — Bêta-réduction des lambdas de premier ordre

- Le corps d'une lambda de premier ordre est snapshoté avant l'évaluation de son argument, qui peut reconstruire une application et réallouer le pool du Store.
- Ajout d'une régression qui déclenche une seconde application, force la croissance du pool et vérifie le résultat substitué.
- Cette couverture complète le test des lambdas liées à l'environnement ; l'audit S0 #38 reste ouvert.


## 2026-12-26 — Pont mailbox / scheduler par acteur

- Scheduler.wakeActor(actor_id) réveille une tâche bloquée unique après admission d'un message ; les associations absentes, non bloquées ou ambiguës sont rejetées sans mutation.
- Actor.makeTask() reflète le cycle de vie et la disponibilité de la mailbox ; Actor.send() refuse les acteurs terminés.
- Le coordinateur doit encore appeler explicitement le scheduler. Ce jalon n'intègre pas encore Engine.Process et ne constitue pas un runtime préemptif complet.


## 2026-12-26 — Etat d'exécution MIR persistant

- `Commands` alloue paresseusement un `RuntimeState` de 16 Mio au premier `run-mir` ; deux mutex protègent l'initialisation paresseuse concurrente et sérialisent les Machines natives qui le partagent (sans opération sur WASM mono-thread) (verrou sans opération sur WASM mono-thread).
- Les globals i64 et la région guest bornée survivent à la destruction d'une `Machine` ; le fallback `Env` reste mis en cache par Machine pour refléter les mutations ultérieures.
- Une régression écrit un global avec une première Machine et le relit avec une seconde, en vérifiant aussi la continuité de la mémoire guest.
- La persistance est limitée à la durée de vie de `Commands` et au `Store` associé ; aucune persistance disque ni valeur Heaven structurée n'est revendiquée.

## 2026-12-26 — Validation MIR du chemin compile-c

- Le builder direct `compile-c` marque sa fonction racine, vide les lambdas liftées avant exposition et valide le MIR racine ainsi que chaque fonction liftée.
- Le test de régression couvre une closure locale, le lambda-lifting et la validation structurelle de toutes les fonctions produites.

## 2026-12-26 — Formalisation auto-hébergée et interopérabilité Erlang/Pony

- Ajout du contrat de spécification formelle écrite en Heaven et d'un inventaire descriptif du noyau Peano.
- Ajout d'un modèle exécutable de shift/substitution De Bruijn avec 16 cas de régression ; il n'est pas présenté comme une preuve du noyau Zig.
- Définition des frontières d'interopérabilité River avec Erlang/OTP et Pony : messages, acteurs et mobilité sont des niveaux distincts.
- Les passerelles, codecs ETF, adapters Pony et migrations de processus restent à implémenter.



### 2026-12-26 — Intégrité des benchmarks

- Le harness `bench/representation/measure.py` utilise désormais la médiane des répétitions et publie min/max.
- Les codes de sortie, la stabilité des sorties, les résultats attendus et l'accord natif/MIR sont des conditions bloquantes.
- La documentation précise que ces mesures ne constituent pas encore une comparaison compilée Heaven/Zig.
- Aucun résultat de performance n'est revendiqué par ce changement ; la CI valide le script, pas une campagne de mesures sur matériel dédié.


> Les entrées publiées sont classées par date d'événement, de la plus récente à la plus ancienne. Les notes explicitement non publiées sont séparées à la fin et ne doivent pas être lues comme des livraisons intégrées.

## 2026-12-26 — Transfert explicite de payload mailbox

- Ajout de `Mailbox.sendOwned()` : transfert d'un buffer déjà possédé sans copie, avec contrat d'ownership explicite.
- `send()` reste l'API de commodité avec copie ; il délègue désormais à `sendOwned()` et libère son buffer si l'admission échoue.
- Tests : identité du pointeur conservée à travers enqueue/receive et propriété caller conservée en cas de rejet.
- Optimisation locale : aucune revendication d'absence d'allocation globale ni de transfert sans copie entre toutes les couches.

## 2026-12-26 — Convergence Heaven / River / Hab

- Ajout du contrat d'intégration reliant les artefacts conversationnels, le compilateur, River et Hab sans créer de second magasin ni de moteur parallèle.
- PR #105 fusionnée : contrats d'intégrité épistémique et de développement conversationnel, avec distinction explicite entre preuves formelles, observations, hypothèses et propositions.
- Le premier parcours conversationnel reste limité au raccordement CLI Agent → CAS ; l'intégration complète dans Hab n'est pas revendiquée.

## 2026-12-26 — File FIFO de mailbox à dequeue amorti

- `Mailbox.receive()` avance désormais un index de tête au lieu de décaler tous les messages à chaque lecture.
- Compactage linéaire occasionnel du préfixe consommé ; remise à zéro sans copie lorsque la file est entièrement drainée.
- Les limites en nombre de messages et en octets, le FIFO, le transfert d'ownership des payloads et la comptabilité `queuedBytes()` sont conservés.
- Ajout d'un test FIFO avec 192 messages traversant plusieurs seuils de compactage, ainsi que d'un test de `clear()` après lecture partielle.
- Optimisation algorithmique ciblée : aucun gain chiffré n'est revendiqué avant mesure comparative.

## 2026-12-11 — Motifs imbriqués récursifs en MIR

- ✅ `desugarClauses` accepte les motifs de constructeurs imbriqués récursivement, jusqu'à 8 niveaux.
- ✅ Vérification ordonnée des motifs : pointeur propriétaire, tag du constructeur, puis champs imbriqués.
- ✅ Liaison récursive des variables extraites des champs de constructeurs, pour les gardes et les corps.
- ✅ Précompilation des fonctions à une seule clause comportant un motif non-variable.
- ✅ Test différentiel `65-deep-nested-pattern.hvn` ; régression `38-nested-ctor3`.
- ✅ Validation différentielle : 70/70 sur QBE, MIR et WASM/Wasmtime ; aucun échec de l'interpréteur AST.
- ✅ Plusieurs branches de dispatch évaluent désormais via `Engine.eval()` plutôt que d'appeler directement l'évaluateur récursif.

## 2026-12-07

- ✅ Syntaxe `nom pattern -> Type = corps` : annotation de type de retour par clause
- ✅ Syntaxe `nom pattern | garde -> Type = corps` : type retour + garde
- ✅ Parsing et stockage du type de retour dans chaque clause MIR
- ✅ Test : 33-return-type-syntax.hvn — validation des deux formes de syntaxe

## 2026-12-04

- ✅ Liaison des paramètres nommés accessible dans les gardes et corps de fonctions multi-clauses
- ✅ Refacto : liaison des paramètres déplacée dans chaque clause individuellement
- ✅ Amélioration : sortie de test plus propre — masquer `UnsupportedCall` en mode test
- ✅ Vérification précoce : détecter une arité différente entre les clauses d'une fonction
- ✅ Nouveau test : paramètres nommés dans gardes (`even`/`odd` avec garde `n < 0`)


### Modules std
- lib/std/result.hvn : Result a = Ok a | Err Str (4 tests)
- lib/std/io.hvn : count_lines, first_line (7 tests)
- lib/std/stream.hvn : Stream a + map/filter/take (16 tests)
- lib/std/channel.hvn : Channel borné, type L local (14 tests)

### Bug [Int] diagnostiqué
- data C = C [Int] : UnboundVariable
- [1,2,3] top-level : UnboundVariable
- (cons 1 []) top-level : UnboundVariable
- Contournement : type L = LNil | LCons Int L

### Tests
- 176 tests .hvn verts (vs 171 avant)

---

## 2026-11-06 (vendredi, suite) — 5 modules std (41 tests)

## 2026-11-06 (vendredi) — Selfhost : read_file fixé + TCO

### Selfhost runtime
- read_file : raw_alloc+io_read cassé (string vide) → perform "ReadFile" (6/6 tests)
- TCO parse_file (parse_file_go + es_rev) : head -17 passe
- TCO parse_arglist + parse_one_go : head -18 passe
- data multi-ctor : 3 tests régression
- AST head-19 : cyclique (bug data_ctors sur Int/Str)

### 4 faux diagnostics levés
- QTT « 7 sessions » → déjà fait (expr_parser.zig:774, 7/7)
- Curry → fonctionne (5/6)
- Thunks → workarounds ne marchent pas, fix 9a301c7
- read_file « bug parser » → raw_alloc+io_read, pas parser

### Docs
- _existant.md (520 l., anti-faux diagnostics)
- _runtime_gaps.md (1257 l.)
- PROMPT_CONTINUITE.md (351 l.)

---

## 2026-11-05 (jeudi) — LIVRE V2 BOUCLÉ + PUBLIÉ · P1c bouclé

### Livre v2 — 31 chapitres, ~11 100 l., **publié**
- **Partie III bouclée** : `17-handlers`, `23-reseau`, `24-hab` (3 ch., ~840 l.)
- **Partie IV ouverte + bouclée** : `25-outils` (178 l.), `26-selfhost` (187 l.),
  `27-eval` (222 l.), `28-memoire` (248 l.), `29-conclusion` (182 l.)
- **`SUMMARY.md`** navigable, **`G-pieges.md`** v2 (639 l.), 49 SVG (0 manquant)
- **`book.toml`** v2 + `mdbook build` → **publié** sous `/heaven/v2/`
  (`https://aziz-abouchi.github.io/heaven/v2/`)
- **Bandeau `⚠ BÊTA`** dans `01-pourquoi-heaven.md`

### P1c runtime — **bouclé** (4 chantiers)
- **`heaven check` syntax** : exit 1 sur diag, ERROR tree-sitter via `is_error`
  strict (pas `has_error` qui flagge les MISSING cosmétiques). CI-verrouillé §7b.
- **`heaven check` arity** : `app_expr` routé vers `buildCall`, `simple_expr`
  déballé, `msg_pool` dans Typer. `arity mismatch: 'add' attend 2, reçu 1` sort
  correctement. CI-verrouillé.
- **Curryfication** : **confirmée fonctionnelle** (5ᵉ faux diagnostic levé).
  Edge case `(((f a) b) c)` documenté.
- **Thunks top-level** : **fix** `engine_expr.zig` case `.sym` l. 981-990
  (eval clause 0-pattern). `xyz = 3; xyz == 3` passe. 7/7 tests régression.

### 6 faux diagnostics levés par test empirique
1. `fn f(x,y) = ...` **n'est pas** Heaven (tree-sitter refuse `fn`)
2. `add 1` = `app_expr`, pas `call` (tree-sitter)
3. `simple_expr` enveloppe l'identifiant (`buildCall` prenait le wrapper)
4. `payload==0` confond lambdas nommées et 0-arity
5. Curry **fonctionne** (le prompt affirmait le contraire)
6. Workarounds thunks (`f _ = ...`, `(f 0)`) **ne marchent pas**

### CI + tests
- `build.sh` : `mkdir -p site/repl` (fix CI — dossier non versionné)
- `check_all.sh` §7b : 3 tests `check` (clean/arity/syntax-error)
- `tests/hvn-check/` + `tests/hvn-check/thunks.hvn` (7/7)
- `scripts/test_all_hvn.py` : **168 tests .hvn verts** (vs 167)

### Docs
- `docs/spec/_cli.md` (68 l., 15 commandes documentées)
- `docs/spec/_runtime_gaps.md` : §check + §arity + §curry + §3bis thunks + selfhost
  + plan renommage (941 l.)
- `README` + `STATUS` + `status.json` regen (5 nov)
- `PROMPT_CONTINUITE.md` : resync 7×, P1c bouclé, URL live notée
- `deploy.yml` : build + publication v2 sous `/v2/`

### Décisions reportées (documentées)
- Renommage `16-effects` → `17-effects` + cascade : 45 min, 40+ réf. ambiguës,
  plan dans `_runtime_gaps.md`.
- QTT enforced (brancher `LinearChecker` sur `elab`) : ~7 sessions.
- Selfhost complet : ~10 sessions.

---

## 2026-11-04 (mercredi) — P0.5 bouclée + MPST V2a

### CI audit — P0.5 (matin)
- `check_all` couvre **165 tests .hvn** (vs 3 avant).
- **Perf** : 5m42 → 55s (×6.2) — `test_all_hvn.py` parallèle (28s), skip `zig build test` si `.zig` inchangé, retire section 6 redondante.
- D20 whitelisté (bug contextuel, `_bigint_d20_stack.md`).
- Fixtures `tests/imports/cyc_a/b` + `exp_util` documentés (fixtures Zig, `heaven_expr.zig:5316, :5815`).

### MPST V2a
- `stdlib/mpst.hvn` : `STMulti` (MTStep/MTSeq/MTChoice/MTEnd) + `project_mult` (multipartite → binaire).
- 3-party (A→B→C→A) + compat 2-party. 10 tests (`tests/test_mpst_multipartite.hvn`).

---

## 2026-11-03 (mardi) — Propagators V1.2 + Prolog V1 + formalisation + audit CI

### Propagators
- **V1.2** (`e71851b`) : `union_list` + `watch`. 27/27 tests.
- **V1.1** (`bea2b3f`) : `cell_merge_with` + `min_int`/`or_bool`. 21/21.
- Migration infixe complète (`5a2b81f`) : propagator + tests.

### Prolog
- **V1 wildcard** (`77da824`) : `_` → `Q0`/`Q1` via `hole_counter`. 15/15.

### Formalisation
- **Ch. 41 squelette** (`f3d837b`) : `41-semantique-formelle.md` (8 sections).
- **`_core_syntax.md` v0.1** (`747d4f3`) : 3 couches (kernel CIC / runtime / HoTT cible).

### Audit CI — P0
- **`scripts/test_all_hvn.sh`** (`55f96c7`) : 165 tests .hvn (contre 3 avant),
  whitelist 4 documentés.
- Reclassement `cyc_a/b`/`exp_util` : rollback `c3f54b3` (fixtures Zig
  `heaven_expr.zig:5316, :5815`), whitelistés.
- Régression rollbackée : `heaven_eval` (541044f) + `heaven_parse` (f218117)
  — bug `needs_parens`, voir G.43.

### Livre
- `G-pieges.md` : **G.42** (`git add` silencieux) + **G.43** (`needs_parens`).

### P0.5 — suivants
- Fix bigint D20 (itératif ou whitelist permanente).
- Reclassement négatif propre (fixtures Zig à adapter).
- Intégration `test_all_hvn.sh` dans `check_all.sh`.

---

## 2026-11-02 (lundi) — Resync + [32] + G.37/G.39 fermés

### Resync (dette de crédibilité)
- `docs/status.json` : `updated` 2026-10-20 → 2026-11-02, section
  « Progrès récents » complétée (selfhost, OTP, heaven_eval)
- `docs/STATUS.md` : régénéré (`scripts/status_gen.py`)
- `README.md` : `docgen.py` fixé (somme des `Total:` au lieu du
  dernier → `1228/1228` au lieu de `3/3`), chiffres honnêtes

### Fix runtime : `[32]`
- `engine_expr.zig` : `FunctionClause` `[16]`→`[32]`,
  `num_clauses >= 16` → `>= 32`. Les clauses 17-19 de
  `eval_apply2` (`VClosure`, `VRecClosure`, catch-all) étaient
  silencieusement droppées.
- **+14 tests** : `test_eval` 13/13, `test_meta_if` 7/7
- Tag `fix-clauses-32`

### Pièges parser
- **G.37 RESOLU** : `parse_top (TCons (TSymTok name) TNil)`
  → `parse_one` au lieu de `top_named`. `nil`/`true`/`false`
  bare fonctionnent. Tag `g37-resolved`.
- **G.39 RESOLU** : `λ`/`fn` marchent maintenant (était `[16]`,
  pas le host parser).
- **G.38 isolé** : trigger = `"let "` (let+espace) dans string,
  bug host eval pipeline (`heaven_expr.zig`), fix ~1 session.

### Tests disabled (documentés)
- `test_bigint_d20.hvn` : segfault au parse (stack overflow),
  spec `_bigint_d20_stack.md`
- `test_web_ontology.hvn` : panic `net:close`, `_runtime_gaps.md`

### Dette pré-existante
- `zig build test` FAIL + 7 leaks (test_mir_qbe, contrat §6),
  non lié à `[32]`. Session Zig dédiée.

## 2026-10-30 (nuit) — heaven_eval v0.4 + WASM selfhost

### heaven_eval.hvn (71 → 96 lignes)
- v0.2 : `cons/head/tail/nil`, `pair/fst/snd`, `true/false`
  (11 → 16 primitives + VListNil/VListCons/VPrim1V)
- v0.3 : `string_concat` (17 primitives)
- v0.4 : `λ`/`fn` via VLam1 (AST hardcodé, G.39)
- `tests/eval/run.hvn` : harness (8 cas)

### WASM selfhost (tag `selfhost-wasm-v0`)
- mir_wat.zig (G.35) : `call_user` unresolved → stub `i64.const 0`
- wasm_cmd.zig (G.36) : `main = EXPR` port de qbe_cmd
- `main = 42` → `42` exécutable (wat2wasm + node)
- `main = (+ 1 2)` → `3` exécutable

### Pièges (G.35 → G.39)
G.35 call_user WASM, G.36 main= WASM, G.37 1 token → ENil,
G.38 HP let/lambda, G.39 λ/fn string host

### Tags
`selfhost-wasm-v0`, `heaven-eval-v0.2`, `heaven-eval-v0.3`,
`heaven-eval-v0.4`

## 2026-10-30 (soir) — Session selfhost : de Zig à Heaven

### Jalon : selfhost natif (9 tags)
`bin/heaven.hvn` -> ELF x86_64 produit par QBE, exécuté nativement,
affiche du texte via glibc puts, lit argv[1] via ABI SysV, dispatch
CLI via `@strcmp`. **Zéro Zig au runtime.**

### Backend QBE
- `main = EXPR` compilé
- `const_str` + `data $str_N` (strings littérales)
- `@puts`, `@printf`, `@getenv`, `@strcmp` via `extern_call` glibc
- `@argv N` natif (wrapper `l $main(l argc, l argv)`)
- Wrapper `ret %r` (exit code = valeur)

### Parser + WASI
- G.30 fix : strings avec espaces
- G.28 fix : string bindings inlinés
- `armPreemptTimer` stub -> build `-Dtarget=wasm32-wasi` débloqué

### Pièges (G.25 -> G.34)
G.25 multi-clauses, G.26 wrapper void, G.27 eval pollue,
G.28 string binding, G.29 @ parse, G.30 strings+espaces,
G.31 str_pool fn_defs, G.32 @argv ABI, G.32-bis @strcmp,
G.33 @argv fn user, G.34 @strcmp fn user

### Tags
`qbe-main-fix`, `selfhost-v0`, `selfhost-v0.1`, `selfhost-str-v0`,
`selfhost-puts-v0.1`, `selfhost-strings-space-v0`, `selfhost-argv-v0`,
`selfhost-dispatch-v0`, `wasm-wasi-v1`

## 2026-10-30 — Session QBE/WASM/Hab

### Tooling
- `@runtime_stats` : remplace le stub par un compteur réel
  `processes` + `process_mem`. Toutes les mesures précédentes étaient
  fausses.
- Découverte : `range` n'existe pas → benchmarks acteurs invalides.

### Backend QBE (4/5 natif)
- 6 builtins heap : pair, fst, snd, cons, head, tail.
- 3 opcodes Instr : alloc, load_at, store_at.
- Compile `(fst (pair 1 2))`, `(choose 1)`, `(check (pair 1 99))`,
  `(sign -5)` natif.
- phi3 (sign imbriqué) reste UnsupportedOp.

### Backend WASM (v0.1-partial)
- mir_wat.zig émet WAT pour arith/if/fns user.
- Heap → unreachable trap.
- Entry _start WASI absente (3-4 sessions).

### Hab Render (W1, 9/9)
- html_render = cata sur Tree.
- Tests : basic (4/4) + quickcheck (3/3) + smocker (2/2).

### Hab Router (W2, 8/8)
- Lens(RouteState, Child).
- Foncteur Path → A : route_lookup.
- HKT ∀h : router_mk strat.
- Tests : basic (5/5) + quickcheck (2/2) + smocker (1/1).

### Fix
- setrlimit(.STACK, 64 MB) → bigint SIGSEGV fixé, 142/142 verts.

### Pièges
- 22 pièges dans l'annexe G.
- Référence : docs/spec/_runtime_gaps.md (25 sections).

## 2026-10-29 — Session OTP/Hab/Optics/Build (14 tags)

### Perf (3 sessions)
- **Binaire** : 24 MB → 9.2 MB (`.strip = true` dans `build.zig`).
- **Cache Zig réparé** : `std.time.timestamp()` invalidait `options.zig`
  chaque seconde → 1m55s → 0.235s par rebuild (600×). Fix constant.
- **Batch tests** : `runTestDir` spawn 8 workers parallèles (39.6s → 12-19s).
- **Mesure baseline** : `_perf_baseline.md`.

### Bugs runtime majeurs fixés
- **`apply-chain-in-returned-lambda`** (tag `fix-apply-chain`) : `((fst (pair fst snd)) s)` ne réduisait pas. Fix 4 (`apply(X, [])` → X) + Fix 5 (réduire fnode `.apply` avant application). Débloque compose_lens, iso, traversal, lens_mvu_over.
- **`runTestDir` sémantique inversée** (tag `fix-test-dir-semantics`) : `!any_failed` causait exit 0 sur échec. Signal 11 (bigint) invisible. Fix + `.Signal => CRASHED` visible.
- **Parser `lambda x y. body`** (tag `fix-lambda-dot`) : `.` manquait aux séparateurs. Toutes formes marchent (`lambda`, `\`, `λ` × `.`, `->`).

### OTP (30 tests, tags otp-o1 → otp-o2.4, otp-o3)
- GenServer drain-coopératif (cast/call/run).
- link/trap_exit/is_alive/exit (DFS, trap court-circuite).
- 3 stratégies superviseurs (one_for_one, one_for_all, rest_for_one) en dispatch HKT.
- Event-driven trap_exit passif (sup reçoit EXIT dans mailbox).
- **MPST runtime** (tag `otp-o3`) : check_dual, check_protocol, check_no_trace.

### TDD (12 tests, tags tdd-v1, tdd-v1.1)
- `@hole` sentinelle -1, `@is_hole`, `@assert_no_hole`, `refine_tdd`.
- `match1/2/3/list` (contourne `case` grammar-only).

### Hab MVU (13 tests, tags hab-o4.1, hab-o4.2, hab-o4.3)
- **O4.1** : lens MVU (`lens_mvu_get/set/over`), `dispatch_from`, `dispatch_list`.
- **O4.2** : superviseur n enfants (`sup_tick_all`, `sup_tick_at`).
- **O4.3** : app complète (`app_mk`, `app_tick_all`, `app_count`, `app_child_model`). Imports unprefixed (bug `import as X`).

### Optics v1 (tags optics-v1, optics-v1c, fix-apply-chain)
- `view`/`set_via`/`over`, `lens_fst`/`lens_snd`/`lens_pp_fst`.
- **`compose_lens`** (via Fix 5), `compose_getter`, `iso`, `traversal`.

### `heaven build` (tag heaven-build-v1)
- Bundler multi-fichiers : scan récursif + résolution `import` topologique + concat.
- `heaven build <dir|file> -o <out.hvn>`.
- Test : bundle de `hab/` → `heaven test` 60/60.

### Check v1 (tag check-v1)
- Arity mismatch + literal-as-function + partial-lambda dans `evalAssertionNative`.
- Faux positifs lambdas corrigés (`num_patterns > 0` requis).

### Book
- Chapitres 28 (OTP), 29 (MPST), 30 (TDD), 31 (Hab MVU), 32 (Hab app), 33 (heaven build).
- 2 SVG : `otp-supervisor.svg`, `tdd-refine.svg`.

### Dettes documentées (`docs/spec/_runtime_gaps.md`, 10 pièges)
1. `module X` casse les imports qualifiés.
2. `import as X` casse les fonctions 2-args (thunk).
3. `lambda x y. body` dot (fixé, garder `->` par défaut).
4. `fst-in-lambda` : `(fst param)` dans closure (fixé via Fix 5).
5. `apply-chain` : `(fst o) s` non réduit (fixé).
6. `zig build` inutile pour `.hvn` (readFileAlloc runtime).
7. `compile-qbe` : 0 builtin dans codegen MIR (chantier 2-3 sessions).
8. `run` multi-message perd des messages (mailbox, chantier 2 sessions).
9. `test_bigint_d20` SIGSEGV (1 session).
10. `check_parens.py` : N lets + body = N+1 closes.

### Découverte `.hvn` runtime
- `std_loader.zig:57` utilise `readFileAlloc` (PAS `@embedFile`).
- Modifier un `.hvn` → 0 rebuild Zig. Gain 30 min/session × 20 sessions.

## 2026-10-27 — proto2 corrigé

- `core/test_suite.hvn` : `proto2_run_drains` et
  `proto2_two_procs_run` **passent** (98/98). Cause racine : `run()`
  construisait `new_env` (state/msg) mais évaluait le body du handler
  avec `engine.env` (global) → `UnboundVariable` masqué par
  `catch id` dans `interpForAssert`. Fix : swap `engine.env` autour
  de `evalWithBudget`. Commit `8c64a31`.

## 2026-10-26 (session préemption + selfparse)

### Préemption WASI (Option A)
- `wasi_main.zig` : `--eval-file <path>`, `--fuel <n>`.
  Point d'entrée WASI réel (`wasm_entry.zig` = freestanding).
- `(@arm_preempt 0)` + `count 100000` → `SuspendRequested` sous wasmtime.
  Mécanisme : fallback horloge (`hasClock()` = true pour `wasm32-wasi`).

### test_selfparse.hvn (Option C.1)
- 3/3 actifs. Ajout `equation simple` (`foo x = x` → `EBind`).
  `pattern imbrique` `-- SKIPPED` (`B-v1` : patterns imbriqués non
  supportés par `heaven_parse.hvn`).

### Scheduler abort-relaunch (Option B)
- A-3a validé : `current_state` préservé sur préemption
  (`.suspended` sans `pending_capture` → `.preempted` sans reset).
- `tests/test_abort_relaunch.hvn` (5 cas dont T4 discriminant).
- Limitation : stall si calcul > budget par itération (reprise
  exacte = A-3b, cf. `_capture_eval.md`).

### @disarm_preempt (bonus)
- Magic symétrique de `@arm_preempt`. Reset `preempt_armed` et
  `last_preempt_ms`.

## 0.6 — 2026-10-24

**Emancipation : parseur infixe en `.hvn` (E1.1).**

- `lib/parse/infix.hvn` : parseur infixe minimal (`+ - *`, parens,
  precedence). 12 tests. Pipeline `.hvn infixe -> HP.lex -> AST S-Expr
  -> heaven_eval`.
- `lib/qtt/linear.hvn` : facade QTT (0/1/omega), 8 tests.
- `lib/hott/path.hvn` : facade Path rank-1 (refl/sym/trans/ap), 14 tests.
- Grammar tree-sitter : `path_constructor` (HIT HoTT).
- `lib/syscall/linux_x86_64.hvn` : constantes litterales, `write_str`.
- `docs/spec/_emancipation_roadmap.md` : 10 phases E1->E10.
- Decision : surface = infixe uniquement, S-Expr = interne.
- E1.2 (`if/then/else`) bloque (cycle `parse_atom`/`parse_if`).
- `lib/heaven_eval.hvn` : +primitives `== != > <= >=` via table plate
  (`prim_ops` + `in_list`). 16 tests (`test_heaven_eval_prims`).
- `docs/spec/_cascade_if_bug.md` : cascade `if` > 5-6 niveaux crash
  le parser (3 cas : `eval_sym`, `is_cmp`, cycle E1.2).
- Nettoyage : 8 `.bak` supprimes, `/tmp` vide.

## 2026-10-24 (emancipation + E1.1)

### Livre
- `lib/parse/infix.hvn` (E1.1) : parseur infixe minimal, 12 tests.
- `lib/qtt/linear.hvn` : facade QTT (0/1/w), 8 tests.
- `lib/hott/path.hvn` : facade Path rank-1, 14 tests.
- Grammar tree-sitter : `path_constructor` (HIT HoTT).
- `lib/syscall/linux_x86_64.hvn` : constantes litterales, `write_str`.

### Decision
- Surface = infixe uniquement, S-Expr = interne.
- Pipeline : .hvn infixe -> HP.lex -> AST S-Expr -> heaven_eval.
- `docs/spec/_emancipation_roadmap.md` : 10 phases (E1->E10).

### Bloque
- E1.2 (if/then/else) : cycle parse_atom/parse_if. Audit 8 blocs.

## 0.5 — 2026-10-21

**Écosystème `.hvn` fonctionnel** :
- `lib/syscall/linux_x86_64.hvn` : getrandom, read, write, openat via `raw_syscall`
- `lib/time.hvn` (7/7), `lib/random.hvn` (8/8)
- `lib/json_rpc.hvn` (13/13), `lib/lsp/` (4 modules, initialize E2E)
- `lib/mcp/` (5 tools E2E : echo, time_now, time_ms, fs_read, count_chars)
- `lib/web/ontology.hvn` : DBpedia Lookup live (13/13)

**Fixes `.zig`** :
- P0 parser multi-S-expr même ligne (`(print "A")(print "B")`)
- `+` sur strings (`"a" + "b"` = `"ab"`)
- `evalCmp` bytes-strings (pas Sym IDs)
- `base.hvn` reformaté (std_loader charge propre)

**Bugs documentés (pas fixés)** :
- `let + recursion` = ExecutionFailed (5 discriminants, `_qtt_runtime_bug.md`)
- `let-chain > 5-6` casse dispatch (web_lookup 6e tool, loop MCP)
- `target_os` sans parens = symbole bare

**Livre** :
- Restructuré en 4 parties (Découverte, Pratique, Théorie, Sous le capot)
- 66 illustrations (0 orpheline)
- `SUMMARY.md` avec table des versions

---

# Changements récents

## 2026-10-21 (session OS Phase 1B + diagnostics Zig)

### Modules `lib/` livrés
- `lib/os/scheduler.hvn` : +`drop_id`, +`run_n` (5/5 tests).
- `lib/os/kernel.hvn` : +`KernelQ`, `kernel_q_tick`/`_current`/`_disk_size`
  (6/6 tests). Régression Kernel 1A intacte (12/12).

### Diagnostics Zig (sessions dédiées à venir)
- **`let-in-if`** : SEGV parser dès qu'un `let` est en `then` ou `else`
  (non-récursif confirmé). Helper hoisté = OK. Règle documentée.
- **Runner** : SEGV ~23 statements, `heaven.eval` sans reset arena.
  `test_parser.hvn.skip` documente, `splitTopLevelEq` innocenté.
- **MCP loop** : `read_stdin 0` → `@intCast` sur errno négatif ;
  `F.parse_body ""` → assert sur EOF. `serve_once` = 1 frame.
- **MCP `web_lookup`** : incompatible `precalc+pick` (I/O réseau x7).

### Baseline
- 10/10 fichiers `tests/*.hvn` verts (éval, meta, parser lit,
  selfparse, mcp, mcp_tools, scheduler, kernel 1A, kernel Q).
- 5 commits : `c1294e1`, `7df7a01`, `0552fde`, `fb2098d`, `8a97df9`.

## 2026-10-20 (soir) -- TLS, DNS, open data, effects

### TLS (OpenSSL FFI)

- `src/platform/tls.zig` : SSL_CTX_new, SSL_new, SSL_set_fd,
  SSL_connect, SSL_read, SSL_write, SSL_shutdown. SNI via SSL_ctrl.
- 4 magics : `@tls_connect fd host`, `@tls_write h data`,
  `@tls_read h`, `@tls_close h`.
- `@tls_read` buffer dynamique (cap 16MB, chunks 16KB).
- `src/platform/tls_stub.zig` pour wasm (error.Unsupported).
- Test : `wikidata_live.hvn` retourne `HTTP/1.1 200 OK` (Wikidata).

### DNS parametre

- `dns_qname(host)` : encode generique (string_split + @char_string).
- `dns_resolve_a_com(host, server)` : serveur explicite.
- 6/6 tests offline (`test_dns_qname.hvn`).

### Stdlib

- `stdlib/effects.hvn` : `resume k v = (k v)` (alias .hvn).
- `stdlib/ontology.hvn` : RDF/KB en .hvn pur. 14/14 tests + Socrate.
- `stdlib/net/urlencode.hvn` : RFC 3986. 9/9 tests.
- `@char_string`, `@store_*` (5 magics).

### Book

- ch. 6 §11 `resume` explicite.
- ch. 11 §7 ontology .hvn, §8 open data, §9 ontologie live.
- B-erreurs : magics non reexportes par import.

### Baseline

Debug=0, TEST=0, RF=0, wasm_freestanding=0, wasm_wasi=0.
`test_bigint_d20` isolé KO (pre-existant, memoire 175 Mo).

## 2026-10-20 (matin) -- REPL, VFS, serveur HTTP pur, Fantasy Land, closure fix

### Book / REPL web

- **site-url="/heaven/"** : 404.html avec chemins absolus corrects
- **iframe REPL** pointe vers `/repl/index.html` explicite
- **VFS** : `/repl/core|stdlib|lib|tests/*.hvn` servis depuis leur vrai
  chemin (pas depuis `public/`). 0 fichier manquant au chargement.
- **cache-buster** : `extractHttpPath` strip `?` et `#` (`/repl/heaven.wasm?t=123` marche)

### Serveur HTTP en Heaven pur

- **`http_server.hvn` v1** : routing infixe (`if (string_ends_with p ".css") then ...`),
  4 routes statiques (`/`, `/common.css`, `/repl.html`, `/heaven.wasm`) — 200 OK.
- **`go.sh`** : `HEAVEN_NO_LEAK_CHECK=1` par défaut (threads démons).
- **`HEAVEN_NO_REPL=1`** : mode serveur-only sans SIGTTOU.

### Parser

- **`parsePostfix .str`** : `if (fn arg "str") then` marche (P0 résolu).
- **`string_ends_with`** retourne Bool (pas Int 0/1).

### Stdlib (`.hvn` pur, HKT V1b)

- **`fantasy_land.hvn`** : 10 classes Fantasy Land (McKenna) — Setoid, Ord,
  Semigroup, Monoid, Functor, Apply, Applicative, Chain, Monad, Foldable.
  13/13 tests.
- **`optics.hvn`** : Lens/Prism/Iso (Kmett simplifié) — 12/12.
- **`free.hvn`** : Free monad tag-encoded (Lonsdorf) — 6/6.
- **`transformers.hvn`** : MaybeT (Wilson) — 6/6.
- **`profunctor.hvn`** : partiel (dimap/lmap/rmap/pcompose).

### Runtime (Zig)

- **Capture de closure** : `mk_adder n _ = (lambda x -> (+ x n))` capture `n=3`.
  Fix `bound_syms` dans `evalFunction`. 8/8, 4/4, 2/2, 3/3, 8/8 sur 5 tests.
  Cas résiduel (ctor pattern 2-arg + ctor body) SIGSEGV, tracé.

### Baseline

ReleaseFast `--run-tests` = 0 fail. Debug = 0. wasm×2 = 0.

## 2026-10-19 (cloture) -- is_command, js_ollama_query, http_server.hvn v0

### Fix parser / evaluateur

- **`is_command`** (commit `51bf59a`) : les prefixes `help`, `stats`,
  `theorems`, `rules` (minuscule, sans espace) etaient traites comme
  commandes REPL. `helper _ = 42` silencieusement skippe. Toute une
  classe de noms de fonction mangee. Fix : match exact ou prefixe
  avec espace.
- **`js_ollama_query`** (commit `d8a33e8`) : le wasm freestanding
  importait `env.f` (nom de l'identifiant Zig) au lieu de
  `env.js_ollama_query` (nom du host JS). LinkError dans le REPL
  web. Fix : renommer l'extern dans les deux branches.

### Serveur HTTP en Heaven pur

- **`http_server.hvn` v0** (commit `2c35724`) : serveur multi-client
  en `.hvn`, 30 l. `@net_listen` + loop recursive + `@net_accept` +
  `@net_read` + `@net_write` + `@net_close`. Repond `hi`.
  Test : `curl http://127.0.0.1:8080/` -> `hi`.
- **`string_ends_with`** ajoute a `stdlib/string.hvn` (5/5 tests),
  avec warning documente (SIGSEGV en condition d'`if`).

### HKT V1b (pas 3)

- `@resolve_instance` et `@dispatch_instance` acceptent `.sym` en
  plus de `.lit.str` : `fmap List f xs` (commit `4841c6b`, 3 tests).
  V1b total 11 tests verts.

### Contraintes parser identifiees

- `string_eq` en condition d'`if` dans helper local -> SIGSEGV.
  `==` infixe OK. Voir `_syntax_gaps.md` section 2026-10-19.
- let-chain >= 3 niveaux dans helper -> valeur fausse.
- Forward ref de helpers -> mauvaise branche.

### Refutations

- **B3** entierement refute : le "3 bugs let-chain" venait de
  `is_command` qui mangeait `helper*`. Vrai fix : `normalizeLetChain`
  (`66f0b32`) pour le top-level run.
- **B2** entierement refute : les heredocs bash un-escapent `\n`
  avant ecriture. `printf` preserve. `\n`/`\r\n` marchent.

### Baseline

- ReleaseFast `--run-tests` = 0 fail (Debug = 3 crashes connus :
  test_parser, test_hashmap, test_bigint_d20).
- wasm32-freestanding = 0, wasm32-wasi = 0.

## 2026-10-19 (fin de session) -- HKT V1b 1+2, E5, B3 cutoff

### HKT V1b (matching structurel)

- **`@resolve_instance C T op`** -> `op_T` ou "". Table `instance_pairs`
  de V1a. Pas d'inference. 4 tests.
- **`@dispatch_instance C T op args...`** -> `op_T(args...)`. Type T
  passe en argument string (`fmap "List" f xs`). 4 tests (empty/
  one/multi + resolve intact).
- Décision : option A (matching structurel) retenue, cf. D-HKT1.

### E5 (partiel)

- **`bridge.zig`** : retire `matrix`/`fab` fields, imports
  `matrix_lib`/`autofab`. `startVesselServer(heaven, port, exiting)`.
  `main.zig` wrapper allégé.
- **E5-bis** : `main.zig` porte encore `Matrix.init`/`bob_loop`/
  `syncMatrixWithFile`. Extraction `bob_loop` = session suivante.

### B3 (let-chain) -- cutoff

- **FIXÉ** : `normalizeLetChain` top-level `heaven.eval` (`66f0b32`).
  `heaven run script.hvn` avec let-chain 2/3 niveaux OK.
- **KO** : let-chain helper `f _ = (let ... in let ... in body)`,
  `parseBodySmart`/`convertLetIn` non couvert.
- **NOUVEAU BUG** : `helper _ = 42` + `(helper 0)` en `heaven run`
  -> `ArityMismatch`. Probablement `splitStatements`/`runEvalFile`.
  Bloque E4b.
- **Tuto** : `docs/tutorials/no_let_chain.md` (workaround `fn`/`seq`).

### Baseline

- Debug=0, `zig build test`=0, ReleaseFast `--run-tests`=0 fail,
  wasm32-freestanding=0, wasm32-wasi=0.

## 2026-10-19 -- HTTP fullstack E3, JSON objects, baseline ReleaseFast

### Vessel / HTTP

- **E3a** : `serveTelemetry` délègue à `telemetry_store.render`.
  `WebBridge.store: *expr.Store`.
- **E3b** : `didSave` lit le fichier, split en statements,
  évalue via `Heaven.eval`. `WebBridge.heaven: *Heaven`.
  `syncMatrixWithFile` (stub) n'est plus appelé.
- **E3c** : dédup `heaven_expr`/`heaven_expr_mod`, retire
  `main_mod` orphelin de `bridge.zig`.

### JSON

- **H1/H2 clos** : le "bug" objects était un artefact de
  construction de string dans les tests (`\"` reste littéral en
  Heaven, 2 octets). Discriminants `test_disc2/3a/3b/5` : pattern
  OK, import qualifié OK, parser OK, lookup OK.
- Tests objects réels (`test_json_v1.hvn::mk_obj` via `poke_byte`),
  12/12.

### CI / baseline

- **3 crashes runner Debug-only** identifiés (`test_parser`,
  `test_hashmap`, `test_bigint_d20`, SIGSEGV). ReleaseFast = 0
  fail. Tracés dans `_runner_crashes_2026-10.md`. Priorité basse.
- Baseline 2026-10-19 : Debug build = 0, `zig build test` = 0,
  ReleaseFast `--run-tests` = 0 fail, wasm32-freestanding = 0,
  wasm32-wasi = 0.

## 2026-10-16 — Session marathon

Voir `docs/CHANGELOG_SESSION_2026-10-16.md` pour le détail complet
(10 chantiers, dettes tracées).

## 2026-10-15 (soir) -- Self-hosting : TCP, UDP, bitstrings P3

### Decisions
- **D-SH4** : pas de Zig std dans le code portable.
  `raw_syscall` ou `std.os.linux.syscall` uniquement.
- **D-SH1/2/3** : TLS via OpenSSL FFI, persistance Bitcask-like,
  IA via ONNX FFI.

### Livre
- **N1** : TCP client (@net_socket, @net_connect). Tests 5/5.
- **N1bis** : listen/accept/read/write raw syscalls. HTTP 13/13.
- **P3 bitstrings** : non aligne + /little + rest:bits. 74/74.
- **N2** : UDP socket (@net_socket_udp, @net_sendto, @net_recvfrom).
  DNS pur Heaven en cours (bloque par escape \x).

### Specs
- _selfhosting_roadmap.md : plan 9 etapes.
- _magic_0arg_gap.md : magics 0-arg strippes en RHS de let.
- _string_escape_gap.md : escapes \x non supportes.

### Book
- Chapitre 24 : Reseau.

## 2026-10-15 -- VFS, WASM 8 apps, book, fix type

### WASM / Web

- **wasm32-freestanding** : build exit=0 (contenu reel de wasm.zig
  restaure, `js_env` par alias).
- **8 apps Vessel** exposees : REPL, IDE, Dashboard, Docs, Tests,
  E-Graph, Process, Debugger.
- **GitHub Pages** : workflow `deploy.yml` (book + apps).
- **VFS** : 85 fichiers `.hvn` charges via fetch + manifest.
  `js_vfs_read_file` / `js_vfs_copy_buffer`.
- **`:load`** dans le REPL web : lit un fichier via le VFS et
  evalue chaque ligne.

### Book

- **Chapitres 19-23** : Algebres (Fantasy Land), HKT, CAS & E-Graph,
  HoTT, Validation.
- **5 SVG** : 19-algebras-chain, 20-hkt-functor,
  21-egraph-saturation, 22-hott-vs-cic, 23-validation-vs-result.

### Fix

- **`type true/"hello"/3.14`** retournaient `?`. Pre-reconnaissance
  directe des litteraux dans `typeOf`.
- **Separateur cmd/args** dans `repl.html::dispatch` (le wasm
  concatenait `"loadcore/std/list.hvn"`).
- **`File.content` + `Dir.openFile`** branches sur le VFS.

## 2026-10-14 -- C3 preemptif (D31), A-3a

### C3 -- Scheduler preemptif

- **Safepoint + budget de reductions** : `engine.reductions`
  decremente a chaque pas d'evaluation. A 0 -> `SuspendRequested`.
- **Fix livelock** : `schedule` avec budget insuffisant provoquait
  un freeze systeme. Fix A (garde budget==0) + Fix B
  (`.preempted` au lieu de `.blocked`).
- **`@budget_left`** : magic de cooperation budget-aware.
- **A-2** : hook capture conditionnel (`engine.capturing`) dans
  `evaluate`. Inerte en usage normal.
- **A-3a** : `TaskState.preempted` -- tache retriable au prochain
  `schedule`.

### Docs

- D31 + 3 addendums (`DECISIONS.md`).
- Specs : `_preemptive.md`, `_capture_eval.md`,
  `_cooperative_budget.md`, `_let_syntax.md`.
- Book : chapitre 13 (Concurrence) nuance.
- CI : `HEAVEN_NO_LEAK_CHECK=1` (aligne sur build.sh).

### Tests

- scheduler 3/3, preemptive 12/12, coop 4/4, split 3/3.

## 2026-10-09 (soir) -- Série Kmett + first-class + hex

### Série Kmett -- 4 chapitres, 3 modules

- **Ch14 -- Schémas de récursion** : `core/std/recursion.hvn`.
  `cata` (consommer), `ana` (générer), `hylo` (les deux), `para`
  (accès à la sous-structure). 22/22 tests.
- **Ch15 -- Optiques** : `core/std/lens.hvn`. Une lens est un couple
  `(getter, setter)`. `view`, `set_via`, `over`. 12/12 tests.
- **Ch16 -- Free monads** : `core/std/free.hvn`. AST d'opérations
  interprétable. Deux interpréteurs : `run_stack` (évaluation sur
  pile) et `run_trace` (collecte des logs). 14/14 tests.
- **Ch17 -- Catégories** : conceptuel. Foncteurs, monades,
  adjonctions, Yoneda. Documente pourquoi Heaven v0 ne peut pas
  (HKT, classes, quantification).

### Fix runtime -- fonctions first-class (`2810cc7`)

`((fst (pair g h)) 5)` échouait alors que `(let f (fst (pair g h))
(f 5))` marchait. Cause : dans `evaluate(.apply)`, la reconstruction
d'un `apply` gardait `span_a` avec l'opérateur original. 9 lignes.
Débloque les optiques, free monads, DSLs.

### Fix parser -- littéraux hex + parens triviales

- `0xFF` était tokenisé en `0` + `xFF` (deux tokens), produisant
  `(0 xFF)`.
- `parseFloat` acceptait `0x1` comme hex float C99 → `.float=1`.
- `(1) == 1` échouait (parens autour d'un atome produisaient un
  `apply` fantôme).

Corrigé dans `6fe55ec` + `0881c93`. `tests/test_parser_literals.hvn`
(23/23). Deux bugs préexistants débusqués au passage.

### RFC-0002 -- Bitstrings

- 4 magics bitwise (`band`, `bor`, `shl`, `shr`).
- P1 destructuration `<<x:4, y:8>>` -- 15/15.
- P2 construction `<<4:4, 5:4>>` -- 28/28 cumulés.
- P0 partiel : EBNF dans `GRAMMAR.md`. Tree-sitter différé (conflit
  GLR irréductible).

### Serveur HTTP statique (v2)

`core/http.hvn` remplace le hello-world par un vrai serveur de
fichiers statiques (~80 lignes) :

- Lit la requête (`io_read` + `string_of_bytes`).
- Extrait le path (`string_index_of` sur l'espace).
- Normalise : path terminant par `/` → `index.html`.
- Sert `src/vessel/public<path>` (`io_open` + `io_read`).
- 404 si absent, boucle infinie via `http_serve_loop` (TCO).
- Entrée : `http_serve unit`.

Usage : `./zig-out/bin/heaven run serve.hvn` puis
`curl http://localhost:8080/egraph-viz/`.

Permet de voir la viz egraph-viz (Qwen) en local, 100% Heaven.

### Book -- réorganisation

- Changelog avant les annexes (pas en préambule).
- Under the Hood en dernier chapitre (18).
- 8 transitions narratives ajoutées entre chapitres.

## 2026-10-09 — Chantier D21 : Unification du Lowering (100% complété)

### Pont Tree-sitter → Expr.Store
- **Statut** : ✅ COMPLÉTÉ
- **Nœuds supportés** : identifier, int, binary, call, pattern, simple_expr, var_decl, lambda
- **Commits** : `440a002` (let ... in), commit lambda
- **Impact** : Le pipeline principal peut désormais utiliser exclusivement le pont Tree-sitter pour toutes les primitives de base

### Lambdas
- Support du style classique : `\x. body`
- Curryfication automatique pour multi-paramètres
- Intégré dans : `03-syntax-in-functions.md` (à enrichir)

## 2026-10-08 (suite)

### Jalon 2 -- Structures de donnees en Heaven

- `core/std/array.hvn` : array mutable via raw_alloc. Push auto-resize.
- `core/std/string.hvn` : substring, index_of, starts_with. 15 tests.
- Magic `string_of_bytes(ptr, len)` pour construire une string depuis
  un buffer.

### Garde anti-shadowing

Les magics (`if`, `let`, `perform`, ...) ne peuvent plus etre
enregistres comme fonctions utilisateur. Message clair au lieu de
shadowing silencieux.

### Limites parser infix

- `if` prefixe sans parens casse.
- `if` multi-ligne avec `let-in` necessite des helpers nommes.
- Documente dans `docs/spec/_syntax_gaps.md`.

## 2026-10-08 — D8 3a-3-c-b : Scheduler coopératif

- 4 magics : `add_task`, `schedule`, `yield`, `task_state`.
- Scheduler round-robin avec budget par tâche.
- Modèle redémarrable (pas de reprise exacte, cf Voie B).
- 3 tests dans `test_scheduler.hvn`.
- Nouveau chapitre `14-concurrency.md`.

## 2026-10-07

Session fondatrice : **8 decisions structurantes**, ~42 tests nouveaux.

### Syscalls, IO, serveur (D10, D14, D16)

- **D10** : trois chemins d'acces systeme opt-in (A : `raw_syscall`,
  B : `@nom` via libc, C : freestanding `HEAVEN_NO_LIBC=1`).
- **D14** : IO en Heaven. 5 magics fins (`string_ptr`, `raw_alloc`,
  `raw_free`, `target_os`, `raw_syscall`). `io_open`/`io_read`/`io_close`
  dans `core/io_stream.hvn`.
- **D16** : serveur HTTP 100% Heaven. `core/http.hvn` repond sur 8080
  avec `Hello from Heaven`.

### Laziness, streams, BigInt (D12, D17)

- **D12** : laziness (`Tag.thunk` + `delay` / `force` + memoization).
  Streams paresseux dans `core/stream.hvn` (`stream_nats_from`,
  `stream_map`, `stream_filter`, etc.).
- **D17** : BigInt v0 en Heaven pur. `badd`, `bsub`, `bcmp`,
  `from_int`/`from_string`. Preuve : `10^26 + 1 > 10^26`.

### Syntaxe (D15, D18)

- **D15** : `let` magic symbol S-expr `(let name val body)`.
- **D18** : style Haskell multi-ligne. Loader par indentation +
  conversion `let x = v in body` -> `(let x v body)`. Le code devient
  lisible :

      http_serve_once unit =
        let sock = raw_syscall6 41 2 1 0 0 0 0 in
        ...

### Bugs resolus

- Multi-clauses (`parseBodySmart`).
- `force` dangling (`getPtr` apres `evaluate`).
- 3 sites `getPtr + evaluate` (actor, process, module alias).
- Panic `depth -= 1` sur `)` orpheline.
- `evalCmp` sur strings.

### Tests

- `test_stream_lazy.hvn` (8), `test_io_stream.hvn` (4),
  `test_bigint.hvn` (14), smoke 16.

## 2026-10-05

- Documentation mise à jour pour le pipeline HIR des déclarations `data` génériques.
- Ajout de la distinction entre types paramétrés (`List<a>`) et types dépendants (`Vec (n : Nat)`).
- Documentation du nouveau champ HIR `DataDecl.params`.

# Changelog du langage

## 2026-10-02 (après-midi)

### Ordre supérieur complet + compréhensions phase A (`f8e9535`)

Trois bugs racines :
1. **Symbole-fonction = valeur** : `evaluate(.sym)` rejettait
   tout symbole désignant une fonction user (UnboundVariable) --
   le bug « application partielle » du 28/09. `filter isBig ...`
   vivant. test_stream : 28 → 33/37.
2. **`defer env.delete` prématuré (3 sites)** : le corps d'une
   λ peut rendre une valeur différée qui résout le paramètre
   après la sortie -- le delete tuait le binding avant
   résolution. `filter (λx. (big x))` : suspension → résultat
   exact.
3. **Compréhensions phase A** : `(for (x <- xs) [(when p)] e)`
   désucré en texte vers `map`/`filter` du stdlib Stream.
   La forme carrée `[e | x <- xs, p]` et les générateurs
   multiples : phase B/C (tranchages ROADMAP).

Reste ouvert : le parseur de TEST (`parseOrDispatch`) ne
connaît pas λ S-expr -- 2 tests comprehension sur 12.

## 2026-10-02

### Cross-compilation QBE (--target)

- `compile-qbe <src> -o <out> [--target <name>]` : emet l'assembleur
  pour la cible demandee (QBE IL natif). Cibles : `amd64_sysv`,
  `amd64_apple`, `arm64`, `arm64_apple`, `rv64`.
- Sans `--target`, comportement natif inchange (QBE + cc + binaire).
- Verifie : assembleur correct produit pour les 5 cibles.
- Le binaire final pour cible etrangere necessite un cross-cc (non
  gere dans cette version).

### TCO mutuelle etendue - SCC 3+

- `fuseTailSCCs` generalise `fuseTailPairs` : tout SCC (2+ fonctions
  mutuellement recursives en tail) devient une fonction `$scc_N` avec
  tag dispatch a N branches. `findTailSCCs` utilise une fermeture
  transitive (Floyd-Warshall booleen).
- `f 1000000 = 200` sur un cycle `f -> g -> h -> f` (QBE + WASM).
- Non couvert : SCC avec arites differentes, trampolines generaux.
- Non-regression : 2-cycle (`isEven 100000000 = 1`), `fib`, `count_down`,
  `arith`.

### TCO mutuelle (QBE + WASM)

- WASM : `return_call` natif (proposal tail-call, wasmtime 49).
  `isEven 100000000 = 1` sur WASM, sans flag de pile.
- QBE : QBE 1.2 n'a pas de tail-call natif ; la recursion mutuelle
  est traitee par fusion SCC au niveau MIR. Une paire mutuellement
  recursive (a, b) devient une fonction `$scc_N` avec tag dispatch,
  les appels intra-SCC deviennent des appels a `$scc_N` avec tag
  constant. `isEven 100000000 = 1` sur QBE.
- Detection : `MirFunction.findTailPairs()`, dump debug via
  `HEAVEN_SCC_DUMP=1`.
- Non couvert : cycles de 3+ fonctions, trampolines generaux.
- Spec : `docs/spec/_tco_mutual.md`.
- Non-regression : `fib 25 = 75025`, `count_down 100000 = 100000`,
  `arith = 333338333350000` sur QBE et WASM.

### rewriteViaPipeline : convergence structurelle (a0a8485)

La détection de point fixe comparait les Ids -- or le pipeline
ré-alloue de nouveaux Ids à chaque passage, arbres identiques
compris. Break jamais pris : 10 rounds par côté, 20 saturations
e-graph. Fix : structuralEql aux 4 points de convergence.
**t_distrib : 1416ms -> 66ms (21x)**. Saturations : 20 -> 1.

Historique des fonctionnalités du langage. Les entrées sont en ordre
antéchronologique.

## 2026-10-01 (soir)

### Gardes en forme alignee -- continuation de clause (`89ead1f`, fix `b26eb9f`)

- Une ligne top-level commencant par `|` continue la derniere
  equation : memes nom/patterns, nouvelle garde. Pur sucre sur
  les clauses gardees (867ec43).
- Fix bisectione : use-after-free dans setLastEqLhs (hook en tete
  d'evalEquation liberait le LHS pendant que la continuation le
  lisait -- corruption tas, assert double-mapping DebugAllocator).
  867ec43 sain / 89ead1f crash -> memorisation deplacee en fin de
  parcours. Lecon : 28/28 sur la feature ne detecte pas un UAF ;
  la suite complete (convention #6) l'a attrape.
- tests/guards.hvn : 28/28.

## 2026-10-01

### Fix RAPL persistant (scripts/setup-rapl.sh)

- Nouveau script `scripts/setup-rapl.sh` qui detecte la plateforme
  et propose la bonne methode pour rendre lisible
  `/sys/class/powercap/intel-rapl/*/energy_uj` sans sudo (depuis la
  CVE-2020-8694, le kernel restreint la lecture au root).
- Guix System : snippet `/etc/config.scm` a coller, puis
  `guix system reconfigure`.
- NixOS : snippet `configuration.nix`, puis `nixos-rebuild switch`.
- Distro classique (lance en root) : installe
  `/etc/udev/rules.d/99-rapl-readable.rules`.
- `docs/spec/_bench.md` : la section RAPL renvoie vers le script.
- Resout la piste #4 du PROMPT_CONTINUITE.

### Knowledge / RDF / RDFS - POC

- Ajout de `src/knowledge/` : ressources URI/blank/literal, triples,
  assertions, provenance et `KnowledgeStore`.
- `KnowledgeId` reste distinct de `Expr.Id`.
- Ajout d'un reasoner RDFS minimal pour la fermeture transitive de
  `rdfs:subClassOf`.
- La fermeture est non destructive et produit des assertions
  `inferred`.
- Decision architecturale : Knowledge n'est pas un second IR ; tout
  passage vers le calcul Heaven passe par un lowering explicite vers
  `Expr`.
- Le POC ne couvre pas encore Turtle, SPARQL, OWL ou les autres regles
  RDFS.


### Guards sur clauses - `f p | cond = body` (`867ec43`)

- `FunctionClause.guard (?Id)` + `setLastGuard` : aucune signature
  existante modifiee. Extraction `|` a profondeur 0 du LHS,
  evaluation dans l'env des captures, refus -> nettoyage bindings,
  clause suivante (ordre lineaire preserve). `otherwise` = alias
  vers `true`. tests/guards.hvn : 17/17.
- Six bugs de suture corriges au passage : tokenizer LHS decalle
  apres extraction (preuve : les `__curry` comptaient les clauses
  `| otherwise`), split `=` face a `==`/`!=`/`<=`/`>=`, s-expr
  `==` non evaluable par evalMagic (normalisation de tete),
  `std.mem.replace` in-place = corruption de tas (SIGSEGV
  differe, diagnostique au gdb - buffer separe desormais).
- Conventions : #17 `std.mem.replace` exige src != dest ;
  #18 ASCII seul dans commands/patches/commits.
- Tranchages comprehensions poses dans ROADMAP (5 decisions,
  `7be1b81`).

### Tail Call Optimization (QBE + WASM)

- **Self-tail-calls** detectes et transformes en boucle dans les
  deux backends (`mir_qbe.zig`, `mir_wat.zig`). Un bloc est TCO si
  sa derniere instruction est un `call_user` vers la fonction
  courante et que le terminator est soit `ret(dest)`, soit un
  `jump` vers un bloc join pur (`phi+ret`).
- **QBE** : phi nodes d'entree pour les parametres (SSA strict),
  copies via temporaires. `count_down 10000000` compile et tourne.
- **WASM** : `local.set` directs (locals mutables). `count_down
  10000000` tourne **sans** le flag `-W max-wasm-stack=67108864`,
  qui n'est plus requis.
- Non-regression verifiee : `fib(25) = 75025`,
  `arith = 333338333350000`, `loop = 1000000` sur les deux backends.
- Limite : seuls les self-tail-calls sont couverts. La recursion
  mutuelle et les trampolines multi-fonctions restent a faire.

### Fix import readkey (45021e9)

- `interactive.zig` importait `platform/readkey.zig` depuis
  `src/runtime/shell/`, chemin qui ne resout pas. Fix :
  `../../platform/readkey.zig`.

### Ontologie - separation catalogue / semantique (Phases 1-2)

- **Renommage** : `src/core/ontology.zig` -> `src/core/algo_catalog.zig`.
  Le fichier est un catalogue d'algorithmes avec metadonnees de
  complexite, pas une ontologie au sens OWL/DL. Le nom `ontology` est
  libere pour un niveau semantique distinct (`c651fa9`).
- **Nettoyage** du catalogue : import `expr` mort supprime, ownership
  de `Concept.name` documente, `errdefer` ajoute, 3 tests
  (subsomption transitive, choix contextuel, classes d'equivalence)
  (`8c44091`).
- **Creation** de `src/core/ontology.zig` : squelette minimal avec
  `TrustLevel` (asserted/derived/certified), `Provenance`
  (source/source_id/timestamp), `Concept`, `Relation` (5 kinds),
  API `addConcept`/`addRelation`/`isA`/`filterByTrust`, 3 tests.
  Non branche dans `build.zig` - testable isolement via
  `zig test src/core/ontology.zig`.
- **Documentation** : `docs/spec/_ontology.md` passe de 5 questions
  ouvertes a 5 decisions actees.
- **Phases 3 et 4** planifiees : emission SMT-LIB + oracle Z3/cvc5,
  puis alimentation des labels MPST depuis l'ontologie.

### Tests

3 tests Zig ajoutes, executes isolement via `zig test`.

## 2026-09-30

### Compilation native QBE (jalon M3)
- Migration QBE 2021 (miroir figé) vers **v1.2** (release
  officielle c9x.me). Le miroir `andrewchambers/qbe` est abandonné.
- `heaven compile-qbe <src.hvn> -o <bin>` : parse -> MIR ->
  `emitQbe` -> qbe -> cc -> binaire natif.
- `heaven bench-qbe <src> [N] [--loop M]` : wall / cpu / energy
  RAPL / temperature / RSS.
- Compilation des fonctions utilisateur récursives (fib, choose) :
  fix en 3 bugs chaînés (`parseSExpr` pour `<`, `lowerRec`
  uniforme, `precompileUserFns` en 2 passes).
- **Intégré dans** : STATUS, BACKENDS, `_bench.md`.

### Compilation WASM via wasmtime (jalon M2b)
- `heaven compile-wasm <src.hvn> -o <bin.wat>` : MIR -> `emitWat`,
  exécution via `wasmtime run --invoke main`.
- `heaven bench-wasm <src> [N] [--loop M]`.
- `emitWatLoop` pour amortir le bootstrap wasmtime (~5 ms).
- Flag `-W max-wasm-stack=67108864` requis pour la récursion
  profonde (TCO WASM pas encore implémenté).
- **Intégré dans** : STATUS, BACKENDS, `_bench.md`.

### Benchmarking — 3 backends symétriques
- `heaven bench-interp` (in-process), `bench-qbe`, `bench-wasm`.
- Métriques : wall, cpu (RUSAGE_CHILDREN), energy (RAPL),
  temperature (thermal_zone), RSS.
- `bench/run.sh` : compare les 3 backends.
- `bench/progs/{count_down,arith,loop,fib}.hvn`.
- **Intégré dans** : `docs/spec/_bench.md` (méthodologie et
  résultats).

### Résultats marquants
- `count_down 100000` : QBE **0.06 ms** vs interprète 3500 ms
  (~59 000×).
- `fib 25` = 75025 : QBE **1.15 ms** vs interprète 29 824 ms
  (~26 000×).
- WASM (wasmtime) : ~2× plus lent que QBE, plus portable.

## 2026-09-29

### Scoped effects — `bracket` / `local` / `catch`
- Trois magic symbols synchrones : gestion de ressources, shadowing
  local, rattrapage d'erreur.
- `bracket(setup, body, teardown)`, `local(name, val, body)`,
  `catch(body, default)`. Synchrone, pas de continuations.
- 5 tests dans `test_suite.hvn`.
- **Intégré dans** : `docs/spec/_effects.md`, STATUS.

### Concurrence — décisions C1-C5 tranchées
- C1 : hybride sémantique-unifiée (coopératif garanti, préemption
  best-effort native).
- C2 : Option D (lazy closure copy) pour la distribution.
- C3 : reduction budget + safepoints.
- C4 : structured concurrency (scopes).
- **C3 V0+ (2026-10-14)** : safepoint + `@budget_left` (coopération) +
  `TaskState.preempted` (retriable). Tests : scheduler 3/3,
  preemptive 12/12, coop 4/4, split 3/3.
- C5 : sous-scheduler logique dédié.
- **Intégré dans** : `docs/spec/_concurrency.md`.

### Prototypes concurrence
- Prototype 1 : `spawn`/`tell`/`recv` (3 tests).
- Prototype 2-lite : `spawn(fn, init)` + `run(pid)` (2 tests).
- Prototype 3 : différé, nécessite décision continuations
  (`_continuations.md`).

### Migration `Store.applyArgs`
- Helper `Store.applyArgs(node)` + 7 sites migrés.
- Guard informatif `[apply DUP]` dans `store.apply`.
- **Intégré dans** : `docs/spec/_store_invariants.md`.

## 2026-09-25

### Windows — console UTF-8 + tab-completion + raw mode
- `x86_64_windows.zig::initConsole()` : `SetConsoleOutputCP(65001)`
  + `ENABLE_VIRTUAL_TERMINAL_PROCESSING`. Corrige l'affichage
  des caractères accentués (`op├®...` → `opérationnel`) et les
  couleurs ANSI.
- `enableRawMode` / `disableRawMode` (Windows) : `SetConsoleMode`
  sans `LINE_INPUT` / `ECHO_INPUT` / `PROCESSED_INPUT`.
  Tab-completion et flèches historiques fonctionnent.
- Raw mode **encapsulé dans `src/platform`** : `ConsoleRawMode` +
  `enableRawMode`/`disableRawMode` dans `x86_64_windows.zig` et
  `x86_64_linux.zig`. `interactive.zig` n'a plus de `#if OS`
  pour le raw mode (règle : tout le spécifique OS vit dans
  `src/platform/`).



### Type-dep v2e — fix bug silencieux v2d + `holesToEvars`
- **Bug découvert** : `_` est parsé en `Tag.hole`, et
  `unify_proof.unify` ne lie que les `Tag.evar`. Résultat :
  `subst_v2d` restait **toujours vide** entre v2d et v2e
  (`body_used == body`, no-op silencieux non détecté par les
  tests v2d car le pattern matching engine liait les variables
  de pattern indépendamment).
- **Fix** : `Heaven.holesToEvars` remplace les holes par des
  evars frais avant `unify`. Message de succès expose
  `(subst: N)` quand N > 0.
- **Portée honnête** : le mécanisme tourne, mais aucun body
  réaliste n'est affecté aujourd'hui (le body est parsé
  depuis une string utilisateur, jamais d'evar dedans). v2e est
  préparatoire à **v2f** (unification vraie `Vec (n + m)`
  modulo arithmétique).
- 2 tests : `subst:` présent sur type paramétré, absent sur
  type non paramétré.
- **Intégré dans** : `03-syntax-in-functions.md`, STATUS.

### Logic — `fact` / `query` en langage (étape 1)
- `Heaven.kanren` : instance de `kanren_expr.Kanren` (Store-based,
  pas `logic/kanren.zig` qui est `Term`-based).
- `fact name arg1 arg2 ...` : assert un fait dans le KB kanren.
- `query name arg1 ...` : pattern matching simple, `_` = hole,
  retourne le nombre de solutions.
- Utilisables dans un `.hvn` (pas seulement au shell).
- **Note (2026-10-06)** : `?-` Prolog, `:p-fact` et `:p-rule` sont
  désormais exposés au REPL (voir `12-knowledge.md`).
- **Intégré dans** : STATUS.md, ce changelog.

### Architecture — RFC-0001 5/5 (complet)
- Extraction de `import.zig` : `ImportState`, `resolveImportPath`,
  `evalImport` (~270 lignes retirées de `heaven_expr.zig`).
- Cycle `HeavenError` brisé : `ImportError = error{OutOfMemory}`
  local, wrapper dans `heaven_expr.zig`.
- Pattern `heaven: anytype` (déjà utilisé pour `std_loader`).
- `heaven_expr.zig` : 4367 → 4101 lignes.
- Découpage RFC-0001 terminé : `io_handler`, `expr_parser`,
  `hole_runtime`, `unify_proof`, `std_loader`, `import`.
- **Intégré dans** : `10-under-the-hood.md` (enrichi),
  STATUS.md.

## 2026-09-24

### Type-dep v2d — unification d'indexes dépendants
- `Heaven.ctor_results` : ctor → forme canonique du résultat
  (`Nil → "Vec zero"`, `Cons → "Vec (succ _)"`), peuplé dans
  `evalDataDecl`.
- `evalEquation` : unification best-effort via `unify_proof.unify`
  entre `ctor_results[ctor]` et le domaine déclaré ; instanciation
  du RHS sous la substitution avant `registerClause`.
- Tests : `ctor_results` peuplé, acceptation `Cons`, rejet v2c
  (`Nil` vs step), no-op types non paramétrés, end-to-end
  `head (Cons 42 Nil) → 42`.
- **Note** : infrastructure en place ; aucun test actuel ne prouve
  que la substitution **change** un résultat (à valider en v2e avec
  `Vec (n + m)`).
- **Intégré dans** : `03-syntax-in-functions.md`, STATUS.

### Architecture — RFC-0001 4/5
- Nouveaux modules extraits de `heaven_expr.zig` :
  `unify_proof.zig` (API proof/tactics : Ctx, Subst, unify,
  instantiate, rewriteIn), `std_loader.zig` (chargement boot-time
  io.hvn + std/*.hvn).
- Pattern : `heaven: anytype` pour éviter le cycle
  `heaven_expr ↔ std_loader`.
- **Intégré dans** : `10-under-the-hood.md` (à enrichir).

## 2026-09-23

### Types dépendants (surface) — chantier #type-dep
- `data Vec (n : Nat) = Nil | Cons a (Vec n)` : parsing + registre.
- `sig head : (n : Nat) -> Vec (succ n) -> a` : vérification qu'une
  signature Π est bien formée (règle CIC).
- Vérification structurelle des patterns : arité ctor, kind, et
  compatibilité base/step (`head _ Nil` rejeté, `head _ (Cons x _)` OK).
- **Intégré dans** : `03-syntax-in-functions.md`, `A-syntaxe.md`.

### Modules et imports — chantier #module
- `module M` ouvre un namespace.
- `import "path.hvn" [as Name]` charge un fichier et l'alias sous `Name.x`.
- `import Name` cherche `core/std/<nom>.hvn` puis `core/<nom>.hvn`.
- `export foo` : contrôle des alias sous `Name.x`.
- Détection de cycles, `HEAVEN_PATH`.
- `strict on/off` : mode opt-in qui n'enregistre les définitions que
  sous `M.x`.
- **Intégré dans** : `11-modules.md`, `A-syntaxe.md`.

### Tactics — chantier #tactics v1 → v4
- `prove t by { simplify; induction x; rewrite IH }` : bloc composable.
- Tactiques : `simplify`, `reflexivity`, `assumption`, `auto`,
  `cases x`, `induction x`, `rewrite H`, `apply H`, `exact h`,
  `seq`, `try`, `repeat`.
- REPL interactif : `prove t by {` ouvre un prompt `>` avec affichage
  `Goal N/N`.
- Unification simple via `Tag.evar` (métavariables internes).
- **Intégré dans** : `08-proofs.md`, `A-syntaxe.md`, `C-glossaire.md`.

### Stdlib
- Chargés au boot (`core/std/*.hvn`) : `Bool`, `List`, `Option`,
  `Pair`, `Result`.
- **Intégré dans** : STATUS, `01-starting-out.md` (indirectement,
  les exemples marchent).

### Noyau
- `Tag.evar` — métavariables internes (distinctes de `Tag.hole`).
- `Store.pi` — fix d'un bug historique (`payload` = Sym, pas Id).
- Pattern matching : `_` traité comme wildcard (tag `.hole`).
- **Intégré dans** : `10-under-the-hood.md` (à enrichir).

### Architecture
- Découpage RFC-0001 en cours : `io_handler.zig`, `expr_parser.zig`,
  `hole_runtime.zig` extraits de `heaven_expr.zig` (197 → 166 Ko).
- **Intégré dans** : `10-under-the-hood.md` (à enrichir).

### Documentation
- `docs/COMMANDS.md` : carte langage vs shell.
- `docs/capabilities.md` : design capabilities (WASI / Cap'n Proto).
- `docs/ROADMAP.md` : #units, #codegen-targets, #egraph-viz.

## 2026-09-22 et avant

Voir `git log` pour l'historique détaillé. Les features suivantes
sont déjà intégrées dans les chapitres :

- Holes v1 (`_`, `:hole`, `:refine`) — `08-proofs.md`.
- IO par effets (`print`, `readFile`, `writeFile`, `readLine`) —
  `06-effects.md`, `09-real-world.md`.
- QTT (`let linear/erased/many x = ... in ...`) — mention dans le
  book, à enrichir.

## Notes non publiées — hors chronologie des livraisons

### 2026-12-17

### Réseau et cycle de vie
- Contrat de propriété explicite pour les payloads des files réseau :
  copie à la publication, transfert à la réception, libération à
  l'éviction et à la destruction.
- Nettoyage des files de commandes et des messages restants à l'arrêt.
- Durcissement des chemins de fermeture et de synchronisation.
- Pont WebRTC : callback de réception, validation de l'enveloppe,
  copie du payload avant publication.

### Limites documentées
- Le backend WebRTC natif sélectionné reste un stub ; libdatachannel
  n'est pas revendiqué comme intégré.
- La documentation distingue le décodage du protocole et le transport.

### Documentation
- Ajout de `docs/spec/_network_ownership.md`.
- Mise à jour des chapitres réseau v1 et v2.
- Ajout d'une illustration du transfert de propriété des messages.
- Validation native : `zig build` ; tests : 542 réussis, 1 ignoré.

### 2026-12-03

### Ajouté
- Annexes H — Limitations connues (Gardes et Récursivité)
- Annexes I — Spécifications MIR (Motifs imbriqués)
- Test 43 — Fonction multi-clauses avec signature explicite et paramètre nommé
- Liaison des paramètres nommés dans le bloc optimisé MIR (`desugarClauses`)

### Résolu
- ✅ Gardes dans les clauses — paramètres nommés visibles dans le bloc optimisé
- ✅ Fonctions multi-clauses avec signature explicite : paramètres maintenant liés dans tout le bloc
- Test 22-guards réactivé (plus de fichier .skip)

### Documentation
- SUMMARY.md : ajout des annexes H et I


## 2026-12-26 — Durcissement des substituteurs et correction E-graph

- Les substituteurs de patterns et de bêta-réduction E-graph snapshotent les arguments avant toute récursion sur le callee ; les tests forcent une croissance du pool.
- Le substituteur E-graph n'inclut plus `span_a[0]` dans les arguments passés à `Store.apply`, qui préfixe déjà le callee. La fonction n'est donc plus dupliquée dans l'application reconstruite.
- Une régression couvre aussi la lambda liée à l'environnement dont l'argument fait croître le Store avant l'évaluation du corps.
- L'audit S0 global reste ouvert.

## 2026-12-26 — Pliage littéral sans débordement signé

- `SimplifyEngine.evaluateLiteral` utilise les opérations arithmétiques vérifiées pour `+`, `-` et `*` ; le dépassement laisse l'expression non réduite.
- La division rejette zéro et le cas `minInt(i64) / -1` avant `@divTrunc`.
- Les tests couvrent les débordements positifs/négatifs et une addition ordinaire.


## 2026-12-26 — Substitutions sûres dans le TypeChecker dépendant

- `TypeChecker.substituteVariable` et `TypeChecker.substVar` snapshotent les arguments/enfants avant toute récursion qui peut reconstruire le Store.
- `TypeChecker.typesEqual` snapshotte les arguments des applications et conserve les codomaines `Pi` sous forme d'IDs scalaires avant la substitution alpha-équivalente.
- Trois régressions forcent la croissance du pool pendant les substitutions d'applications, de binds et la comparaison de types dépendants.
- L'audit S0 global reste ouvert.


## 2026-12-26 — Cohérence du callee après abaissement

- `Store.lowerRec` met à jour `Node.payload` lorsqu'un callee `.apply` non primitif est abaissé ; `payload` et `span_a[0]` restent synchronisés.
- Un test couvre l'abaissement d'un callee `.tuple` sous une application parent.

## 2026-12-28 — Opérations d'intersection d'intervalles exacts

- `ExactBoundedQuantity.contains` teste l'appartenance avec des bornes rationnelles exactes et inclusives.
- `intersects` et `intersection` respectent les dimensions physiques ; les intervalles fermés qui se touchent ont une intersection ponctuelle, les intervalles disjoints renvoient `null`.
- Tests pour bornes partagées, disjonction et incompatibilité dimensionnelle.


## 2026-12-28 — Appartenance d'intervalle avec conversion d'unité

- `contains` explicite désormais que sa valeur est déjà en unités SI canoniques.
- Ajout de `containsIn(value, unit)` : conversion rationnelle exacte et rejet des dimensions incompatibles.
- Tests avec kilomètres/mètres, valeur hors intervalle et dimension temps incompatible.

## 2026-12-28 — MPST : rejet des cycles dans les protocoles linéaires

- `GlobalProtocol.project` vérifie l'acyclicité avant de parcourir ou projeter le protocole ; un cycle accidentel retourne `CyclicProtocol`.
- `GlobalProtocol.deinit` coupe les cycles éventuels et libère le suffixe possédé de manière itérative, sans récursion non bornée ni double destruction de la racine.
- Test adversarial d'un cycle construit par pointeurs, suivi d'un nettoyage idempotent.
- Les cycles ne sont pas interprétés comme une récursion MPST ; `mu/var` reste une extension explicite future.


## 2026-12-28 — MPST : libération itérative des SessionType

- `SessionType.deinit` libère maintenant les continuations de manière itérative, sans récursion proportionnelle à la profondeur du protocole.
- Les cycles de pointeurs malformés sont coupés avant destruction ; la racine empruntée n'est jamais libérée.
- Tests adversariaux sur 10 000 étapes et sur une continuation cyclique.
- La projection récursive et `isDual` restent des limites distinctes ; aucun support de récursion MPST n'est revendiqué.


## 2026-12-28 — MPST : budget de profondeur de projection

- La projection du prototype linéaire refuse explicitement les chaînes de plus de 512 étapes avec `ProtocolTooDeep`, plutôt que de risquer une récursion de pile non bornée.
- Test adversarial sur une chaîne au-delà du budget.
- Cette borne protège la projection uniquement ; `SessionType.isDual` reste récursive et n'est pas encore adaptée à des graphes non fiables.


## 2026-12-28 — MPST : dualité itérative

- `SessionType.isDual` compare les continuations en boucle, sans récursion de pile.
- Les cycles de pointeurs malformés sont refusés ; les protocoles récursifs explicites restent hors périmètre.
- Tests sur 10 000 interactions duales et sur des continuations cycliques.


## 2026-12-28 — MPST : projection itérative

- Remplacement de la projection récursive par une collecte et construction itératives.
- `project` conserve un budget par défaut de 512 interactions ; `projectBounded` expose un budget explicite.
- Test sur un protocole de 10 001 interactions avec projection d'un rôle qui n'intervient que dans la première étape.


## 2026-12-28 — MPST : contrat de durée de vie des sessions

- La documentation et les commentaires de type précisent que les nœuds de continuation sont possédés par la session projetée.
- Les slices d'endpoints/labels et les identifiants Core restent empruntés au protocole source et au Store ; leurs durées de vie doivent couvrir celle de la session.
- La libération utilise le même allocateur que la projection.

## 2026-12-28 — Contrôle des permissions GitHub Actions par job

- Le contrôle CI inspecte les permissions globales et celles de chaque job.
- Les permissions d'écriture sont refusées hors du seul job Pages `deploy`, limité à `pages: write` et `id-token: write`.
- Ajout de tests adversariaux pour `contents: write`, `write-all` et les permissions Pages déplacées.

## 2026-12-28 — Parseur de permissions CI isolé et fail-closed

- Extraction de la politique des permissions GitHub Actions dans un module importable sans exécuter le vérificateur global des workflows.
- Les blocs vides et les valeurs `read-all` au niveau d'une permission nommée sont rejetés ; seuls `read` et `none` sont admis pour les permissions de portée.
- Les tests couvrent les formes invalides et évitent tout effet de bord d'import du vérificateur.


## 2026-12-28 — Refus des permissions CI `write-all` même dans le job de déploiement

- Le contrôle n'autorise désormais que les valeurs exactes `pages: write` et `id-token: write` dans le job `deploy` de `deploy.yml`.
- Ajout de tests adversariaux empêchant `pages: write-all` et `id-token: write-all` de bénéficier de l'exception réservée aux permissions minimales.


## 2026-12-28 — Parseur de permissions strictement fermé

- Les entrées non reconnues, mal indentées ou imbriquées dans un bloc `permissions` ne sont plus ignorées silencieusement : elles provoquent un rejet.
- Les commentaires et lignes vides restent admis ; les permissions doivent respecter le mapping scalaire explicitement couvert par les tests.
- Ajout de fixtures négatives pour une permission imbriquée et une entrée mal formée.
