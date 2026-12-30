# Standard library module inventory

> Inventory snapshot: 2026-12-30. This is a **file-level inventory**, not a complete API reference and not a stability certification. Every non-legacy module remains `audit-pending` until its exported functions, signatures, effects/capabilities, errors, tests, complexity and examples have been checked against the current source.
>
> Scope: all 56 Heaven library source files under `stdlib/**/*.hvn`, `core/std/**/*.hvn`, and `lib/std/**/*.hvn`. The three roots are kept distinct because they have different roles; their names do not imply that every export is public or stable. Full acceptance criteria: [issue #935](https://github.com/aziz-abouchi/heaven/issues/935).

- Modules in scope: **56**
- Explicit legacy modules: **5**
- Modules awaiting API audit: **51**

| Module | Family | Inventory status | Audit focus |
|---|---|---|---|
| `core/std/array.hvn` | collections | audit-pending | Array mutable via raw allocation ; vérifier ownership, bounds, resize et libération. |
| `core/std/base.hvn` | core | audit-pending | Primitives et définitions de base ; identifier les exports réellement publics. |
| `core/std/bool.hvn` | core | audit-pending | Opérations booléennes ; vérifier conventions et lois. |
| `core/std/eq.hvn` | core | audit-pending | Égalité ; vérifier cohérence avec types et représentations. |
| `core/std/free.hvn` | abstractions | audit-pending | Encodage Free ; vérifier paramétrisation, interprétation et limites. |
| `core/std/fuzzer.hvn` | testing | audit-pending | Fuzzing de trajectoires ; vérifier génération, bornes et reproductibilité. |
| `core/std/hashmap.hvn` | collections | audit-pending | HashMap mutable Int→Int ; vérifier tombstones, resize, ownership et sentinelles. |
| `core/std/lawcheck.hvn` | testing | audit-pending | Vérification de lois ; documenter les propriétés réellement exercées. |
| `core/std/lens.hvn` | abstractions | audit-pending | Optiques Lens ; vérifier lois et encodage. |
| `core/std/list.hvn` | collections | audit-pending | Type List et algorithmes ; vérifier conventions Peano/littéraux, complexité et pile. |
| `core/std/loadtest.hvn` | testing | audit-pending | Tests de charge in-process ; vérifier mesures et limites. |
| `core/std/match.hvn` | patterns | audit-pending | Helpers de pattern matching ; vérifier comportement et erreurs. |
| `core/std/memory.hvn` | memory | audit-pending | Primitives mémoire ; documenter capacités, ownership, tailles et risques. |
| `core/std/mocker.hvn` | testing | audit-pending | Mocks simples ; vérifier état et sémantique. |
| `core/std/option.hvn` | data | audit-pending | Option polymorphe ; vérifier conversions et conventions none/some. |
| `core/std/ord.hvn` | core | audit-pending | Ordre ; vérifier comparaison et lois. |
| `core/std/otp/gen_server.hvn` | concurrency | audit-pending | Helpers GenServer ; vérifier appels synchrones, lifecycle et intégration scheduler. |
| `core/std/otp/protocol.hvn` | concurrency | audit-pending | Helpers de vérification de traces MPST ; distinguer post-hoc et en-ligne. |
| `core/std/otp/supervisor.hvn` | concurrency | audit-pending | Supervision ; vérifier restart, links, trap_exit et cycle de vie. |
| `core/std/pair.hvn` | core | audit-pending | Paires et accesseurs ; vérifier conventions de représentation. |
| `core/std/quickcheck.hvn` | testing | audit-pending | Property testing ; vérifier générateurs, seeds, shrinking et budgets. |
| `core/std/recursion.hvn` | abstractions | audit-pending | Schémas de récursion ; vérifier signatures et lois. |
| `core/std/result.hvn` | data | audit-pending | Result polymorphe ; vérifier erreurs, map/bind et conversions. |
| `core/std/smocker.hvn` | testing | audit-pending | Spies et vérification d'appels ; vérifier ordre et état. |
| `core/std/stdio.hvn` | io | audit-pending | Entrées/sorties standard ; vérifier permissions et erreurs. |
| `core/std/string.hvn` | strings | audit-pending | Helpers chaînes bas niveau ; vérifier indexation, UTF-8 et allocations. |
| `core/std/tdd.hvn` | development | audit-pending | Helpers de développement piloté par les types ; vérifier statut et contrats. |
| `lib/std/channel.hvn` | concurrency | audit-pending | Canaux ; vérifier blocage, capacité, fermeture et scheduler. |
| `lib/std/io.hvn` | io | audit-pending | Abstractions I/O ; vérifier effets, capabilities et erreurs. |
| `lib/std/log.hvn` | observability | audit-pending | Journalisation ; vérifier niveaux, format et coût. |
| `lib/std/result.hvn` | data | audit-pending | Result de la couche lib ; vérifier relation avec core/std et stdlib. |
| `lib/std/stream.hvn` | streams | audit-pending | Streams ; vérifier paresse, backpressure et ressources. |
| `stdlib/effects.hvn` | effects | audit-pending | Facade des primitives d'effets ; vérifier signatures, capture et sémantique actuelle. |
| `stdlib/fantasy_land.hvn` | abstractions | audit-pending | Dispatch explicite Fantasy Land ; vérifier instances, lois et limites HKT. |
| `stdlib/fs.hvn` | filesystem | audit-pending | Wrappers filesystem capability-gated ; vérifier kinds, scopes et confinement. |
| `stdlib/http_body.hvn` | http | audit-pending | Parseur de corps form-urlencoded ; vérifier encodage, valeurs vides et limites. |
| `stdlib/json/parse.hvn` | json | audit-pending | Parseur JSON ; vérifier grammaire, valeurs supportées, erreurs et tests. |
| `stdlib/legacy/build.hvn` | legacy | legacy | Construction JSON historique ; vérifier consommateurs avant suppression. |
| `stdlib/legacy/free.hvn` | legacy | legacy | Encodage Free historique et limité par le dispatch explicite. |
| `stdlib/legacy/optics.hvn` | legacy | legacy | Encodage d'optiques historique ; limites HKT/profunctor documentées dans le source. |
| `stdlib/legacy/profunctor.hvn` | legacy | legacy | Profunctor partiel historique ; restrictions de closures documentées dans le source. |
| `stdlib/legacy/transformers.hvn` | legacy | legacy | Transformers encodés par tags ; compatibilité et consommateurs à auditer. |
| `stdlib/mpst.hvn` | protocols | audit-pending | Algèbre de sessions, projection et checker ; distinguer validation post-hoc et preuve. |
| `stdlib/mpst_runtime.hvn` | protocols | audit-pending | Métadonnées d'endpoints et sessions typées ; vérifier les garanties réellement runtime. |
| `stdlib/net/dns.hvn` | network | audit-pending | Client DNS sur UDP ; vérifier configuration réseau, erreurs et tests. |
| `stdlib/net/dns_parse.hvn` | network | audit-pending | Parseur DNS pur ; vérifier bornes, compression et types de réponses. |
| `stdlib/net/http.hvn` | http | audit-pending | Helpers HTTP côté serveur ; vérifier parsing, framing et sécurité. |
| `stdlib/net/http_client.hvn` | http | audit-pending | Client HTTP ; vérifier méthodes, framing, timeouts, redirects et TLS. |
| `stdlib/net/https.hvn` | http | audit-pending | Helpers HTTPS via TLS natif ; vérifier résolution, certificats et limites plateforme. |
| `stdlib/net/ip.hvn` | network | audit-pending | Utilitaires IPv4 ; vérifier conversion et domaines d'entrée. |
| `stdlib/net/tcp.hvn` | network | audit-pending | Wrappers TCP avec capabilities et handles opaques ; vérifier cycle de vie. |
| `stdlib/net/udp.hvn` | network | audit-pending | Wrappers UDP capability-gated ; vérifier tailles, timeouts et erreurs. |
| `stdlib/net/urlencode.hvn` | network | audit-pending | Encodage URL ; vérifier conformité RFC 3986 et absence de confusion avec decode. |
| `stdlib/ontology.hvn` | ontology | audit-pending | RDF/KB en Heaven pur ; vérifier modèle, requêtes et couverture de tests. |
| `stdlib/option.hvn` | data | audit-pending | Maybe et helpers ; vérifier payload non paramétrique et conventions. |
| `stdlib/string.hvn` | strings | audit-pending | Helpers chaînes ; vérifier indexation, octets, allocations et UTF-8. |

## Rules

1. A path is included only when the file exists under one of the three roots on the audited revision.
2. `legacy` is a directory-level classification, not a guarantee that the module is unused; consumers must be checked before removal.
3. `audit-pending` does not mean broken or unstable; it means no current stability claim is made by this inventory.
4. Do not copy function signatures or test counts from the historical [`docs/STDLIB.md`](../STDLIB.md) without revalidating them.
5. The inventory checker compares the manifest to the repository tree and checks that every listed module appears here. It does not certify API completeness; that requires the per-function reference and executable doctests tracked by #935.
