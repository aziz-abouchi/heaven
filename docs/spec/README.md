# Spécifications et audits du langage Heaven

Index des documents descriptifs, historiques, des spécifications et des décisions d'architecture. Leur présence ne signifie pas que toutes les fonctionnalités décrites sont implémentées.

## Pilotage et pédagogie

- _workstreams.md : pilotage des rails parallèles et critères de passage.
- ../PRODUCT_ROADMAP.md : jalons produit Heaven / River.
- ../LEARNING_GUIDE.md : lignées pédagogiques et protocole de comparaison.

## Réactivité, cellules et propagateurs

- _reactive_cells_propagators.md : modèle commun Heaven de cellules, calculs incrémentaux, domaines d'information, transactions et propagateurs.
- _propagators.md : état réel de la bibliothèque monotone heaven_propagator.hvn.
- _hab_reactive_engine.md : runtime finement réactif Hab et intégration DOM sans Virtual DOM.
- _reactive_compiler_lowering.md : extraction statique et proposition de Reactive Graph IR.
- _river_reactive_scheduling.md : epochs, ordonnanceur, annulation, backpressure et distribution River.

## Fondations et syntaxe

- _green_fast.md : sobriété mémoire/CPU et garde-fous de performance.
- _style_infix.md : politique infixe par défaut.
- _cubical_foundations_roadmap.md : HoTT cubique, univalence computationnelle et HIT.
- _heaven_otp_hkt_hit.md : HKT, HIT et comportements Heaven OTP.

## Interopérabilité et backends

- _backend_interoperability.md : contrats d'interopérabilité multi-cibles.
- _interop_codegen.md : projections WIT et C.
- _wasi_component_model.md : intégration WASI Component Model.

## Bootstrap et auto-hébergement

- _zig_bootstrap_boundary.md : frontière transitoire Zig/Heaven-native.
- _selfhosting_roadmap.md : trajectoire d'auto-hébergement.

## Qualité, preuves et sécurité

- _epistemic_integrity.md : distinction assertions, observations, hypothèses et preuves.
- _trust_base.md : base de confiance et garanties revendicables.
- _performance_charter.md : protocole de mesure et budgets.
