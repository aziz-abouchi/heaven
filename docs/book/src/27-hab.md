# Chapitre 27 — Hab : Heaven Web natif

> **Hab** est le framework Web natif de Heaven. Son noyau MVU et ses
> composants sont écrits en Heaven ; le navigateur est aujourd'hui
> raccordé par un runtime JavaScript/WASM encore partiel. L'objectif
> est un Workbench composable, mais le rendu DOM générique, le debugger
> interactif et la supervision distribuée ne sont pas encore intégrés
> de bout en bout.

## 1. Pourquoi un framework Web ?

Des langages comme Elm ont montré la voie : un langage fonctionnel peut
remplacer React sans Virtual DOM, en compilant le *Model-View-Update*
(MVU) d'Elm directement vers des mises à jour ciblées. Hab applique
la même idée à Heaven, avec trois avantages supplémentaires :

1. **Effets algébriques** (`perform`/`handle`) au lieu de callbacks.
2. **QTT + zéro-GC** pour les composants UI.
3. **Acteurs distribués** (Swarm) : un composant peut migrer du
   serveur au navigateur sans changer une ligne.

## 2. Architecture MVU

Un composant Hab est un triplet pur :

    component = (init, update, view)

- `init : unit -> state`     — état initial
- `update : state -> msg -> state` — transition
- `view : state -> tree`     — arbre de rendu

Le **noyau ne touche jamais au DOM**. Il produit un `tree`
(`(node tag children)` ou `(leaf text)`) que le runtime consomme.
Conséquence : le même composant tourne en test (sans navigateur) et
en production (dans le navigateur).

## 3. Le premier composant — counter

    -- hab/apps/counter.hvn
    import "hab/component.hvn" as H

    counter_init _ = 0

    counter_update state msg =
      (if (msg == "inc")
        (state + 1)
        (if (msg == "dec")
          (state - 1)
          state))

    counter_view state = (H.node "button" (cons (H.leaf (int_to_string state)) nil))

    counter _ = (H.mk_component counter_init counter_update counter_view)

    -- hab/component.hvn
    mk_component init update view = (pair init (pair update view))
    apply_one comp state msg = ((component_update comp) state msg)
    tree_tag (pair t _) = t
    node tag children = (pair tag children)
    leaf text = (pair "leaf" text)

En test :

    test "counter_init": (counter_init 0) == 0
    test "counter_inc":  (apply_one (counter unit) 0 "inc") == 1
    test "counter_view": (tree_tag (counter_view 0)) == "button"

En navigateur :

    http://127.0.0.1:18080/hab/runtime/index.html
    → bouton 0 qui s'incrémente au clic

## 4. Runtime navigateur

Le wasm freestanding n'a **pas de FS** : les `import "..."` du `.hvn`
échouent silencieusement. Le runtime inline donc le prelude (21
clauses) côté JS, puis charge le wasm et appelle `heavenEvalRaw` :

    // hab/runtime/hab_runtime.js (extrait)
    const PRELUDE = [
      'data Pair a b = pair a b',
      'data List a = nil | cons a (List a)',
      'mk_component init update view = (pair init (pair update view))',
      // ... 18 autres clauses
    ];

    async function loadWasm() {
      const bytes = await (await fetch('/heaven.wasm')).arrayBuffer();
      const { instance } = await WebAssembly.instantiate(bytes, { env: ... });
      wasm = instance.exports;
      wasm.init();
    }

    function defineH(name, value) {
      const line = name + " = " + value;
      writeInput(line);
      wasm.heavenEvalRaw(line.length);   // h.eval, pas cmds.eval
      return readOutput();
    }

    function evalH(src) {
      writeInput(src);
      wasm.heavenEvalRaw(src.length);
      return readOutput();
    }

`heavenEvalRaw` (dans `src/vessel/wasm_entry.zig`) fait `h.eval(line)`
directement, comme `--eval-file`. À l'inverse `heavenEval` route via
`cmds.eval`, qui refuse les patterns user-defined
(`counter_view state = ...` → ArityMismatch).

## 5. Cinq outils de test, tous en Heaven pur

| Outil | Rôle | Tests |
|---|---|---|
| `mocker.hvn` | DI minimale (`fixed v`) | 4 |
| `smocker.hvn` | Vrai spy (record + verify + seq) | 6 |
| `quickcheck.hvn` | Property testing (points) | 6 |
| `fuzzer.hvn` | Fuzz (trajectoires de msgs) | 4 |
| `loadtest.hvn` | Charge in-process (max 50) | 4 |

Tous en Heaven pur, zéro Zig. Utilisés par `hab/tests/*.hvn` (24
tests sur counter : MVU pur, smocker, quickcheck, fuzzer, loadtest).

## 6. Contraintes connues

**TCO partiel** — `let` et `seq` cassent le TCO. `loadtest` max 50
iters, `fuzzer.fuzz_run` remplacé par `Q.check`. Dette Phase 7
(étendre la détection TCO).

**Pas d'import wasm** — les `data Pair`/`List` sont inlinés dans le
prelude JS. Le vrai fix (résolution de modules dans le parser
wasm) viendra en W2.

**Rendu hardcodé** — `hab_runtime.js` ne sait rendre que `button`
(1 child leaf). `serialize_tree` en `.hvn` (W1c) généralisera à
tout arbre.

## 7. Lancer

    cd ~/Desktop/Dev/langage/boot
    zig build
    HEAVEN_NO_LEAK_CHECK=1 ./zig-out/bin/heaven --http-serve 18080
    # → http://127.0.0.1:18080/hab/runtime/index.html
    # → http://127.0.0.1:18080/hab/runtime/debug.html (12 expressions testées)

Tests :

    ./zig-out/bin/heaven --run-test hab/tests/test_component.hvn   # 24/24
    ./zig-out/bin/heaven --run-test hab/tests/test_fuzzer.hvn       # 9/9
    ./zig-out/bin/heaven --run-test hab/tests/test_loadtest.hvn     # 9/9

## 8. Vision : Heaven Web natif complet

Hab est la première brique. À terme :

- **Effets algébriques UI** : `perform DOM.click`, `handle` au
  runtime (W2).
- **Acteurs composables** : un composant = un `@spawn`, capable de
  migrer serveur ↔ navigateur (W4).
- **Preuves d'invariants UI** : `theorem ui_valid : (panier == Nil)
  -> (ecran_paiement == False)` (W5).
- **Zero Virtual DOM** : mises à jour ciblées par signaux (W3).

C'est la vision d'un runtime UI *universel*, formellement vérifié,
distribué, minimal. Heaven ne fait pas que le Web — il le **prouve**.


## État réel du Workbench (2026-12-25)

Le dépôt contient une suite web utilisable, mais ses surfaces n'ont pas
toutes le même niveau de maturité :

- **IDE** : `/hab/ide` compose éditeur, REPL WASM, console Debug et Observatory ;
  intégration LSP, diagnostics structurés et composition sans iframes restent à faire.
- **Runtime Hab navigateur** : `hab/runtime/hab_runtime.js` et `index.html` constituent une démo séparée du renderer DOM sûr (allowlist, nœuds texte, compteur événementiel) ; elle n'est pas encore le renderer de l'IDE intégré.
- **E-Graph** : le REPL WASM arme la capture à l'abonnement puis appelle `@egraph_arm`. Le handle `cap_acquire` est vérifié par `checkCap`, mais l'acquisition self-service et le scope `any` empêchent d'en faire une frontière de sécurité.
  avant chaque commande ; `@egraph_snapshot` est en lecture seule ; il diffuse le dernier snapshot via
  `BroadcastChannel('heaven-egraph')`. Les exports WASM `getEGraphSnapshotPtr/Len`
  lisent les octets directement dans la mémoire linéaire, sans le buffer texte de 8 KiB.
  `/api/egraph` reste le fallback natif. L'Observatory rend maintenant
  un graphe biparti classes ↔ nœuds membres, avec filtre, sélection d'une
  classe et liste des preuves de fusion associées ; le rendu est borné à
  60 classes et 120 nœuds membres, 100 membres et 40 preuves dans le détail. Le schéma n'expose pas encore les arêtes
  d'opérandes ni les noms/provenances formelles des règles.
  Le statut `waiting` précède la première saturation ; le seuil de 2 MiB
  borne chaque snapshot après sérialisation, pas le buffer temporaire ;
  chaque capture ajoute un littéral au Store append-only, sans récupération
  des anciens snapshots pour le moment.
- **Process model WASM** : le REPL publie `Engine.formatRuntimeStats` via les exports WASM statiques à l'abonnement et
  après chaque commande, sans ajouter de nœud au Store. L'Observatory affiche le nombre d'`Engine.Process`
  et une estimation de la capacité des mailboxes/traces/liens et les compteurs/capacités du Core Store ; les octets de buffers sont exacts mais excluent les HashMap et métadonnées d'allocateur. Ce n'est ni un RSS réel ni une mesure CPU, et ce n'est pas rafraîchi sur le heartbeat.

![Vue Observatory du graphe E-Graph et des statistiques runtime](images/27-hab-observatory.svg)

- **Store** : le endpoint historique Vessel `/telemetry` expose les
  statistiques du Store Core ; il n'est pas encore versionné.
- **Debug** : le panneau est une console de journaux réels. Le faux
  pas-à-pas a été retiré ; aucun breakpoint ou inspecteur de variables
  n'est encore connecté au moteur d'évaluation.
- **Profilage** : `src/core/profiler.zig` mesure partiellement le
  processus natif, mais ces métriques ne sont pas encore exposées par
  une API Hab unifiée.
- **Runtime navigateur** : `hab/runtime/hab_runtime.js` parcourt récursivement
  le sous-ensemble Hab pris en charge et construit le DOM sans `innerHTML`.
  Les tags sont allowlistés et les feuilles deviennent des nœuds texte ;
  les attributs et événements déclaratifs restent à implémenter.

![Pipeline du renderer DOM sûr Hab](images/27-hab-dom-render.svg)

Ce renderer reste une démo navigateur distincte de l'IDE intégré.

Voir `docs/spec/_hab_workbench.md` pour la matrice des capacités,
les sources de données et les lots d'intégration. Les métriques
indisponibles doivent rester absentes, jamais remplacées par zéro.
