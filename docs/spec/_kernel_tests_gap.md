<!-- HEAVEN:kernel-tests-gap -->
# Tests du noyau : état corrigé

**Mise à jour : 2026-12-24.** Le constat historique du 2026-10-19 est
périmé. Les quatre cibles kernel sont maintenant déclarées dans build.zig
et rattachées à test_step :

- src/kernel/test_pi.zig → test_kernel_pi ;
- src/kernel/test_proof_irrelevance.zig → test_kernel_proof_irrelevance ;
- src/kernel/test_quotient.zig → test_kernel_quotient ;
- src/kernel/test_transform.zig → test_kernel_transform.

La cible src/core/proof_status.zig est également construite et exécutée par
zig build test.

La CI exécute zig build -Dnetwork=false test. Par conséquent, ces tests
sont inclus dans le job de tests unitaires standard. Il ne faut plus
affirmer que test_proof_irrelevance est hors CI.

## Ce que cela établit et n'établit pas

- Un test câblé et vert établit que son cas de test passe sur le commit testé.
- Il ne prouve pas la correction générale du typechecker, de la conversion,
  du noyau Peano ni des règles axiomatiques.
- Les tests du sous-système CIC (ast.zig, typechecker.zig, conversion.zig)
  ne signifient pas que ce sous-système est relié au chemin de preuve .hvn.
- Les tests du noyau Peano ne certifient pas le frontend, les backends,
  QBE, WASM ou MIR.

Voir docs/spec/_trust_base.md pour le périmètre exact et les hypothèses du
Trusted Computing Base.
