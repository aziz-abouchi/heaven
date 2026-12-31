# Chapitre 27 — Hab : Heaven Web natif

> **Hab** est le framework Web natif de Heaven, en cours de construction.
> Son modèle MVU et ses composants sont écrits en Heaven ; le navigateur
> dispose toutefois encore d'un runtime WASM expérimental et d'un renderer
> limité. Hab vise une intégration DOM sûre et composable, mais ne possède
> pas encore un renderer générique ni une migration transparente des acteurs.

## 1. Pourquoi un framework Web ?

Des langages comme Elm ont montré la voie : un langage fonctionnel peut
remplacer React sans Virtual DOM, en compilant le *Model-View-Update*
(MVU) d'Elm directement vers des mises à jour ciblées. Hab applique
la même idée à Heaven. Les propriétés suivantes sont des objectifs de conception,
pas toutes des capacités déjà livrées :

1. **Effets algébriques** (`perform`/`handle`) au lieu de callbacks.
2. **QTT + zéro-GC** pour les composants UI.
3. **Acteurs distribués** (Swarm) : à terme, un composant pourra être
   déplacé entre serveur et navigateur si son état, ses capacités et ses
   effets satisfont le contrat de migration. Cette migration n'est pas
   encore implémentée.

## 2. Architecture MVU

Un composant Hab est un triplet pur :

    component = (init, update, view)

- `init : unit -> state`     — état initial
- `update : state -> msg -> state` — transition
- `view : state -> tree`     — arbre de rendu

Le **noyau ne touche jamais directement au DOM**. Il produit un `tree`
(`(node tag children)` ou `(leaf text)`) que le runtime doit consommer.
Le modèle pur peut être testé sans navigateur ; en revanche, le runtime
navigateur actuel ne rend pas encore l'ensemble des arbres Hab. La
portabilité identique entre test et production reste un objectif, pas une
garantie du prototype.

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

`heavenEvalRaw` (dans `src/wasm/browser_entry.zig`) fait `h.eval(line)`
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

**Renderer navigateur partiel** — `hab_runtime.js` ne rend qu'un
sous-ensemble très restreint de l'arbre Hab. Le renderer HTML récursif
de `hab/render/html.hvn` existe, mais sa sortie n'est pas échappée
contextuellement et le runtime navigateur ne l'utilise pas. Ne pas
brancher cette sortie sur `innerHTML`. Voir
`docs/spec/_hab_workbench.md` pour l'état et les critères H1/H2.

**Observabilité fidèle** — le panneau processus affiche `—` tant qu'une
mesure n'a pas été reçue et validée. Les compteurs du canal navigateur sont
validés comme nombres finis non négatifs ; le nombre de pairs reste inconnu,
car le flux actuel ne publie pas cette mesure. L'interface ne doit jamais
transformer une absence de télémétrie en zéro.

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


## 9. Parcours conversationnel et convergence

Le Workbench cible relie la conversation aux mêmes artefacts que le compilateur, les tests et le runtime : intention, exigence, décision, changement proposé, vérifications et revue. L'enveloppe `Artifact` existante porte l'identité de contenu, l'origine, la provenance et le statut épistémique ; elle n'est pas un stockage conversationnel autonome.

Un premier raccordement CLI existe déjà : `ask` reconnaît un sous-ensemble déterministe de demandes de simplification, construit et valide un artefact proposé, consulte la capacité `cas.simplify.v1`, puis appelle le CAS existant. Ce chemin est étroit et ne constitue pas encore une session conversationnelle Hab.

Le prochain jalon consiste à rendre ce parcours observable dans Hab : afficher l'intention et sa provenance, présenter le résultat et les diagnostics, puis relier les décisions et révisions. Les modifications du dépôt, créations de branches et fusions restent soumises à des permissions distinctes. L'agent actuel ne comprend pas le langage humain de manière générale et aucune commande arbitraire issue du LLM ne doit être exécutée.

La cible d'architecture et ses critères d'acceptation sont décrits dans `docs/spec/_integration_contracts.md`. Ce parcours n'est pas encore implémenté de bout en bout.


## 10. Heaven OTP : atelier des comportements

Heaven OTP est le modèle de comportements réutilisables inspiré d'OTP. Il relie les contrats du langage à l'exécution River et aux outils Hab sans introduire un runtime parallèle.

Les HKT servent à abstraire les constructeurs utilisés par les services, flux, effets et protocoles. Les HIT, lorsqu'ils seront disponibles dans le noyau cubique, pourront exprimer des états, chemins et invariants de protocoles. Ces deux capacités ont des rôles distincts et ne sont pas encore des fonctionnalités intégrées du compilateur.

Les outils Hab visés sont :

- **Type Studio** : kinds, constructeurs HKT, contraintes et spécialisations.
- **Protocol Studio** : états, transitions, protocoles multipartenaires et preuves vérifiées.
- **Supervisor Studio** : arbres de supervision, dépendances, politiques de reprise et scénarios de défaillance.
- **Runtime Observatory** : acteurs, tâches, mailboxes, continuations, événements et ressources.

Ces vues réutilisent les événements et snapshots versionnés des services Heaven/River, les artefacts communs et les quatre surfaces du Workbench. Une simulation de défaillance doit être identifiée comme simulation ; elle ne doit jamais être confondue avec une observation réelle.

Les premiers comportements ciblés sont Service (inspiré de `gen_server`), StateMachine (inspiré de `gen_statem`), Supervisor, Application et EventStream. Les contrats doivent couvrir les messages, transitions, erreurs, délais, arrêt, annulation, ownership, budgets et backpressure.

La spécification et le séquencement sont décrits dans `docs/spec/_heaven_otp_hkt_hit.md`. À ce stade, Heaven OTP reste une architecture proposée : les prototypes River existants ne forment pas encore une implémentation intégrée.
