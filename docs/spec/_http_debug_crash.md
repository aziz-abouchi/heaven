# Crash HTTP en Debug (2026-10-27, réévalué le 2026-12-24)

## Symptôme historique

Serveur HTTP Heaven natif (`core/http_server.hvn` + `http_serve`).

- ReleaseFast : réponses 200 OK sur `/repl.html` et `/heaven.wasm`.
- Debug : après plusieurs requêtes, panic dans
  `std.heap.debug_allocator.alloc` :
  `assert(!gop.found_existing); // This would mean the kernel double-mapped pages.`

## Diagnostic et niveau de preuve

Ce panic n'est pas, à lui seul, une preuve de fuite, de heap overflow,
de double-free ou de use-after-free. Il indique que le DebugAllocator
a détecté une incohérence dans ses métadonnées de pages. La première
analyse avait attribué cela à une possible corruption mémoire, mais
cette hypothèse n'a pas été démontrée comme cause racine.

### Expérience contrôlée du 2026-11-25

Sur le reproducer `compile-qbe tests/diff/02-fib.hvn`, 20 lancers
donnaient 13 à 17 échecs avec `retain_metadata=true`, contre 0/20
avec `retain_metadata=false`, y compris sans ASLR.

Le code courant conserve `retain_metadata=false`. C'est une
mitigation expérimentale ciblant l'assertion observée. Elle ne prouve
pas l'absence de tous les défauts mémoire possibles. Le GPA conserve
le contrôle des fuites ; seul le diagnostic de rétention des gros
blocs libérés est réduit.

## Surfaces d'audit mémoire

Les composants suivants restent des surfaces pertinentes à examiner,
mais aucun n'a été établi comme origine de ce panic :

- `store.pool` growable (`std.ArrayListUnmanaged`) et durée de vie
  des slices `span_a` / `spanSliceConst` ;
- `tco_spine_buf`, `tco_args_buf`, `capture_stack` ;
- interner long-vivant et buffers temporaires d'évaluation.

Ils doivent être couverts par tests de propriété, fuzzing, invariants
de durée de vie et outils mémoire indépendants.

## Options architecturales

### Niveau 1 — Arena par requête HTTP

Une arène pour les allocations éphémères d'une requête peut réduire
la durée de vie et le nombre de libérations individuelles. Elle ne
corrige pas une slice dangling qui s'échappe de son arène.

### Niveau 2 — Arena par évaluation

Une arène par évaluation peut simplifier le nettoyage des temporaires.
Elle n'est sûre que si aucune référence vers ces temporaires ne
survit à l'évaluation.

### Niveau 3 — Propriété vérifiée et QTT

Un checker QTT réellement implémenté pourrait imposer des règles de
transfert et de consommation des ressources. Cela renforcerait les
garanties de durée de vie, mais ne constitue pas un correctif démontré
pour l'assertion DebugAllocator décrite ici. Le checker dépendant
actuel ne permet pas encore de revendiquer ces garanties.

## État du contrôle mémoire au 2026-12-24

- `retain_metadata=false` est le paramètre qui a supprimé le panic
  dans l'expérience ciblée.
- `HEAVEN_NO_LEAK_CHECK=1` sélectionne `page_allocator` et désactive
  le contrôle de fuite GPA pour les processus CLI concernés.
- Le code interprétait historiquement toute présence de la variable,
  y compris la valeur `0`, comme une désactivation du GPA. PR #31
  corrige cette sémantique et ajoute des tests.
- `tests/leak_guard.sh` est étendu pour vérifier les valeurs `0` et
  `1`, puis répéter 20 fois le reproducer `compile-qbe` avec GPA actif.
- Les workflows/build scripts utilisent encore le mode rapide par
  défaut. Le contrôle complet doit être exécuté sur une campagne
  dédiée avant de changer ce défaut global.

## Prochaines vérifications

1. Faire passer les 20 reproductions `compile-qbe` avec GPA actif.
2. Ajouter un scénario de requêtes HTTP répétées sous GPA, sans
   confondre ce test avec la reproduction CLI.
3. Exécuter ASan/Valgrind ou un outil mémoire équivalent sur une
   reproduction minimale et conserver le rapport.
4. Si une corruption mémoire est observée, minimiser le cas puis
   isoler l'invariant de propriété fautif avant de proposer une arène.
5. Garder la vérification QTT comme chantier de garanties à long terme,
   pas comme explication rétroactive du panic.

Ne pas qualifier ce problème de double-free/UAF tant qu'une preuve
indépendante ne l'établit pas.
