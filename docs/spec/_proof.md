# Système de preuve — architecture et responsabilités

**Date** : 2026-09-28
**Statut** : audit descriptif. D3 du `docs/DECISIONS.md`.

## Constat

Il n'y a **PAS de double CIC** dans Heaven. Les modules de preuve
occupent **trois couches distinctes** :

| Couche | Module | Rôle |
|---|---|---|
| **Frontend** | `core/elab.zig` (1678 l.) | Élabore `.hvn` → Core Store. Vérifie Π bien formé, `Eq<lhs,rhs>`. N'utilise pas le kernel. |
| **Store** | `core/proof.zig` (181 l.) | Axiomes Peano niveau Store : `rewritePeano`, `proveByInduction`. |
| **Pont** | `core/kernel_bridge.zig` (143 l.) | Traduit `Id` (Store) ↔ `u32` (TermPool). |
| **Orchestration** | `core/proof_core.zig` | Gère les statuts et méthodes ; eval/simplify restent canoniques, seule une preuve exacte acceptée par le kernel peut devenir `kernel_certified`. |
| **Helpers** | `core/proof_helpers.zig` (170 l.) | Extraction `Eq<lhs,rhs>` d'un statement, copie entre Stores. |
| **État tactique** | `core/proof_state.zig` (134 l.) | `ProofState`, `Goal`. Isolé, ne dépend que de `expr`. |
| **Kernel** | `kernel/peano.zig` (853 l.) | CIC minimaliste : `TermPool`, `eval`, `infer`, `check`, `verify`. |
| **Façade** | `kernel/kernel.zig` (41 l.) | Ré-exports. |

## Pipeline d'une preuve

    .hvn "theorem t : x + 0 = x"
       │
       ▼
    elab.elaborateSource()  ──  Store (Core)
       │
       ▼
    proof_core choisit une méthode et renvoie un statut explicite
       │
       ├── eval / simplify ── canonically_equivalent (non certifié)
       │
       ├── induction ── rejeté dans la route monolithique
       │                 (verifyByInduction désactivé)
       │
       └── terme exact produit pour le but exact
            └── kernel_bridge → peano.verify → kernel_certified

## Points d'attention

1. **`elab` et `kernel` ne se parlent pas.** `elab` produit du Core
   (Store), `kernel` consomme du Term (TermPool). La traduction passe
   exclusivement par `kernel_bridge`.

2. **Deux niveaux d'axiomes Peano** :
   - `core/proof.zig::PeanoAxiom` : réécriture sur le Store
   - `kernel/peano.zig::initNatAxioms` : axiomes CIC

   Ce sont deux mécanismes distincts, utilisés à des niveaux différents.
   À documenter dans chaque module pour éviter la confusion.

3. **`kernel_bridge` périmètre** : uniquement `lit(int)`, `sym`,
   `apply` binop arithmétique. `bind`/`lambda`/`relation` → erreur
   explicite. Conséquence : les théorèmes contenant lambdas/relations
   ne peuvent pas être vérifiés par le kernel CIC (ils passent par
   `verifyBySimplify` au niveau Store).

## Décision D3

**Aucun refactor.** L'architecture actuelle est cohérente :
- Séparation nette entre frontend (élaboration) et kernel (vérification)
- Pont isolé dans `kernel_bridge.zig`
- Pas de duplication

**Seule action** : ce document (`_proof.md`), pour figer les rôles
et éviter que de futurs contributeurs tentent de « fusionner elab
et kernel » (ce qui n'aurait pas de sens).

D3 fermée.


## État des vérificateurs (2026-09-28)

| Méthode | État | Notes |
|---|---|---|
| `simplify` | ✅ | Pipeline EGraph + canon |
| `rewrite` | ✅ | Débloqué par fix `canonEqStr` (4cae058) |
| `eval` | ✅ | Utilise engine_expr |
| `induction` | ⚠️ partiel / désactivé | Le tactiqueur peut découper des sous-buts, mais `verifyByInduction` monolithique est désactivé ; aucun certificat kernel n'est produit. |

### État actuel : verifyByInduction

La route monolithique `verifyByInduction` est désactivée par défaut :
elle construisait auparavant un terme fixe pour `add_comm`, sans le
dériver du théorème soumis. La tactique composable `induction` sait
encore créer les sous-buts base/step, mais `ProofSession.finish`
marque seulement une session `.solved` ; cela ne constitue pas une
certification du noyau. Le vérificateur WASM qui échantillonne les
valeurs 0..10 reste un test borné, jamais une preuve mathématique.

Réactivation seulement après construction d'un terme pour le but exact,
puis acceptation de ce terme par `kernel.peano.verify`.


## Rectification au 2026-12-24

Le schéma historique ci-dessus ne décrit pas entièrement le chemin exécuté.
kernel_bridge.zig est un pont partiel et ses tests isolés ne prouvent pas
que chaque énoncé source est lié au type soumis au noyau. verifyByInduction
construisait un proof term fixe pour add_comm, indépendamment du théorème
courant. Ce chemin a été fermé par défaut : il ne peut plus attribuer
kernel_certified ni retourner une réussite certifiée. Voir
_trust_base.md pour le périmètre, les axiomes admis et les conditions de
réactivation.


## Rectification d'architecture — 2026-12-30

Le tableau historique du 2026-09-28 ci-dessus emploie encore l'expression
« CIC minimaliste » pour `kernel/peano.zig`. Cette formulation est trop
large et doit être lue comme une description historique, pas comme l'état
actuel du noyau.

L'architecture vérifiée sur `main` est la suivante :

- `src/kernel/kernel.zig` expose `TermPool`, `initNatAxioms` et
  `verify` depuis `peano.zig`. C'est le vérificateur de confiance actuel,
  spécialisé par sa signature explicite Nat/Eq et par l'éliminateur
  `eq_rect_nat` limité aux naturels.
- `src/kernel/ast.zig`, `typechecker.zig` et `conversion.zig` forment
  une deuxième représentation expérimentale. Elle contient des formes
  dépendantes, mais ne constitue pas un vérificateur CIC complet :
  l'application dépendante repose encore sur l'égalité structurelle des
  types et la conversion n'effectue pas la réduction bêta d'une application.
- `kernel_bridge.zig` ne relie qu'un sous-ensemble de Core/Store au
  vérificateur Peano. Aucun chemin complet et actif ne transforme un
  théorème .hvn arbitraire en certificat lié à son type exact puis revérifié.
- `lib/hott/path.hvn` reste une façade symbolique ; elle n'ajoute pas de
  termes Path/PathP ni de règles cubiques au noyau Zig.

Le statut à annoncer est donc : **vérificateur Peano spécialisé testable ;
prototype CIC dépendant incomplet ; HoTT cubique non implémentée dans le
noyau ; certification source-to-kernel non intégrée**. Les statuts
`solved`, `canonically_equivalent`, `axiom`, `trusted` et
`kernel_certified` restent distincts ; les deux premiers ne sont pas des
preuves acceptées par le noyau.

Chantiers de mise en œuvre : #819 (liaison des certificats), #887 (programme
cubique), #930 (noyau dépendant et conversion bêta), #932 (TCB et registre
d'évidence), #493 (ownership des termes), #469 (propriétés de substitution).
