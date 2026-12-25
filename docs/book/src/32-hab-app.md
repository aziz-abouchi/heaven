# Hab — App complète

> N composants MVU supervisés, state-threading pur.

## Structure

![App : parent → n enfants supervisés](images/32-hab-app.svg)


Une app Hab est une liste de couples (update_fn, mvu_state).
Le superviseur sup_tick_all applique un message à tous les enfants.

## API

    import "hab/app.hvn"

    app_mk children        -- children : liste de child_mk
    app_tick_all app msg   -- dispatch le msg à tous les enfants
    app_tick_at app i msg  -- dispatch au i-ème enfant seulement
    app_tick_list app msgs -- dispatch séquentiellement N msgs
    app_child_model app i  -- lit l'état du i-ème enfant
    app_count app          -- nombre d'enfants

## Exemple

    inc s m = (s + m)

    test "2 children":
      (let many c1 = (child_mk inc 0) in
       (let many c2 = (child_mk inc 10) in
        (let many app = (app_mk (cons c1 (cons c2 nil))) in
         (let many app2 = (app_tick_all app 5) in
          (app_count app2))))) == 2

## Imports unprefixed

ATTENTION : le qualifié (SV.foo) casse les fonctions 2-args (thunk).
On importe sans as X, tout unprefixed. Voir _runtime_gaps.md.

## Limites

- Le mailbox runtime et la supervision ne sont pas encore reliés à tous les composants Hab ; `component_actor_spawn` reste partiel.
- La composition des optiques reste limitée par des gaps du runtime.
- Le renderer pur existe dans `hab/render/html.hvn`, mais l'application complète n'intègre pas encore le rendu DOM générique : le V existe comme bibliothèque, pas comme pipeline navigateur achevé.
