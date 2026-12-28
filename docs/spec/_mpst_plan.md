<!-- HEAVEN:mpst-plan -->
# MPST — Multiparty Session Types (plan)

## V0 livré (2026-10-19, commit à venir)

`stdlib/mpst.hvn` (52 l.) : algèbre + checker, sans runtime.

| Élément | Sémantique |
|---|---|
| `STEnd` | fin de session |
| `STSend l rest` | émission du label `l` |
| `STRecv l rest` | réception du label `l` |
| `STSeq a b` | séquence |
| `STChoice a b` | choix (une des deux branches) |
| `dual st` | duale binaire (send↔recv) |
| `check st trace` | trace conforme au protocole ? |

Tests : `tests/test_mpst.hvn` (10 cas : dualité, involution,
check ok/bad/truncated, end, choice).

## V0 — limites

- **Binaire seulement** (2 parties). Pas de multipartite (>2).
- **Pas de récursion** (pas de `μX. ... X`).
- **Pas de runtime mailbox** : `send`/`recv` ne sont pas des primitives
  du scheduler (qui n'a que `add_task`/`yield`/`state` partagé).
  Le checker valide une trace post-hoc, pas en ligne.

## V1 — nécessite un runtime mailbox

1. **Ajouter `send`/`recv`** au scheduler (mailbox par acteur).
2. **Instrumenter `send`/`recv`** pour produire une trace au runtime.
3. **Checker en ligne** : `check` appelé à chaque étape (fail-fast).
4. **Multipartite** : `STSendTo role label`, `STRecvFrom role label`,
   projection `project(P, role)`.
5. **Récursion** : `STMu`, `STVar`, `check` avec environnement.

Effort V1 : 2-3 sessions (mailbox + multipartite + recursion).

## Lien avec `_concurrency.md`

`_concurrency.md` mentionne MPST sans l'implémenter (sections
"protocole", "session"). Ce module est la **fondation algébrique**
avant que le scheduler ne fournisse le runtime.

## Cas d'usage

- Vérifier qu'un client HTTP respecte `!Req.?Resp.end`.
- Vérifier qu'un serveur respecte le dual.
- Base pour WebRTC (handshake SDP = protocole de session).
- Base pour Diameter (protocole multi-étapes).

## Polarité des choix — tranche de correction

Le constructeur historique `STChoice` ne distingue pas le choix interne (`select`) du choix externe (`offer`). Conserver le même constructeur lors de `dual` ne permet donc pas d'exprimer la dualité MPST des choix.

`stdlib/mpst.hvn` conserve volontairement l'algèbre historique `ST` à cinq constructeurs afin de ne pas casser les consommateurs existants. La nouvelle algèbre `STPolarized` de `stdlib/mpst.hvn` ajoute les enveloppes `STSelect` et `STOffer` autour de sous-protocoles `ST`. `dual` échange ces enveloppes et dualise récursivement chaque sous-protocole. La polarité demeure une propriété du rôle local et ne peut pas être déduite d'une trace seule.

Cette première tranche permet des choix polarisés binaires dont chaque branche est un sous-protocole `ST` historique ; elle ne permet pas encore d'imbriquer un autre choix polarisé dans une branche. `STChoice` reste disponible dans l'algèbre historique pour compatibilité. Les tests couvrent les deux branches, les deux directions de dualisation et l'involution.


### Dualité des projections binaires

Pour une interaction binaire isolée, la projection locale de l'émetteur et celle du destinataire doivent être duelles : `dual(project(P, A)) = project(P, B)`. Les tests `proj_2_endpoints_are_dual` et son inverse vérifient cette loi. Cette propriété ne s'étend pas naïvement à la totalité des projections multipartites lorsque chaque rôle observe des interactions avec plusieurs partenaires ; la cohérence globale exige une vérification par interaction et une projection MPST bien définie.


### Couverture des utilitaires de parcours

Les fonctions auxiliaires `labels` et `project_side` de `stdlib/mpst.hvn` traversent les deux branches de `STSelect` et `STOffer`, sans modifier les fonctions historiques de `stdlib/mpst.hvn`. Elles agrègent les labels possibles des branches sans effacer la polarité du protocole lui-même. Cette agrégation est un inventaire de labels, pas une trace exécutable ni une preuve de compatibilité globale.

La projection multipartite conserve encore `MTChoice` non polarisé : sans identité explicite du rôle qui décide et sans merge des projections des autres rôles, elle ne peut pas produire un `STSelect`/`STOffer` globalement correct. Le support de choix globaux polarisés est donc explicitement hors de cette tranche.


## MPST Core Zig — garde-fous de projection et ownership (2026-12-28)

Le module `src/core/mpst.zig` contient une représentation distincte
`GlobalProtocol` / `SessionType`, plus limitée que l'algèbre .hvn : une
chaîne linéaire de messages typés, sans choix ni récursion.

Deux défauts de frontière sont corrigés dans l'incrément associé :

- `GlobalProtocol.project` vérifie maintenant que le rôle apparaît dans le
  protocole complet. Un rôle absent produit `RoleNotInProtocol`, au lieu
  d'être silencieusement ramené à `SessionType.end`.
- La projection parcourt la chaîne entière sans récursion et collecte
  uniquement les interactions du rôle. Un rôle présent uniquement dans une
  étape antérieure reste donc projetable lorsque les étapes suivantes ne le
  concernent pas.
- `SessionType.deinit` libère les nœuds alloués par projection de manière itérative et cycle-safe.
- Si l'allocation d'un nœud de projection échoue après la construction de son
  suffixe, le suffixe est libéré via `errdefer`.

Tests ajoutés : rejet d'un rôle absent et conservation de la projection d'un
rôle qui n'apparaît pas dans les étapes suivantes.

Cette tranche ne rend pas encore le GlobalProtocol Zig multiparti avec choix :
il reste linéaire et sans branchement. Elle ne constitue pas un runtime MPST
et ne prouve ni progression ni absence de deadlock. L'exécution des tests
Zig doit être confirmée par CI.

### Nettoyage idempotent du protocole global

`GlobalProtocol.deinit` coupe les cycles malformés, détache le suffixe et le libère itérativement. Un second appel ne peut donc pas suivre un pointeur déjà libéré. Un test avec `std.testing.allocator` appelle deux fois la libération et vérifie que le lien reste nul.


### Refus des protocoles cycliques mal formés

La chaîne `GlobalProtocol` doit être acyclique dans cette représentation
linéaire. La projection détecte un cycle et retourne `CyclicProtocol`
plutôt que de boucler ou de récursiver indéfiniment. Le nettoyage coupe
également un cycle accidentel, libère le suffixe possédé de manière
itérative et reste idempotent. Ce garde-fou ne constitue pas un support
de récursion MPST : les protocoles récursifs typés nécessitent une
représentation explicite `mu/var` avec règles de garde et de dualité.


### Nettoyage des continuations SessionType borné en pile

Le nettoyage de `SessionType` est désormais itératif : une projection
longue ne consomme plus une profondeur de pile proportionnelle au nombre
d'étapes lors de sa libération. Un cycle malformé dans les pointeurs de
continuation est détecté et coupé avant la destruction des nœuds possédés.
La racine passée par valeur empruntée n'est jamais détruite. Des tests
adversariaux couvrent une chaîne de 10 000 nœuds et un cycle construit
manuellement. La projection est également bornée à 512 étapes ; la vérification de
la dualité est itérative. La limite de profondeur est une protection de
ressources, non une sémantique de récursion MPST.


### Budget explicite de projection

La projection du prototype linéaire est désormais itérative. `project`
applique un budget par défaut de 512 interactions ; `projectBounded` permet
au demandeur de fixer un budget explicite plus élevé. Au-delà,
`ProtocolTooDeep` est retournée avant une consommation de mémoire non bornée.
Cette limite est une protection de ressources, pas une limite de la
sémantique MPST. La vérification de dualité `isDual` est également itérative et rejette
les continuations cycliques malformées. Elle ne reconnaît pas de récursion
MPST explicite : celle-ci exige toujours une représentation `mu/var`.


### Dualité sans récursion de pile

`SessionType.isDual` parcourt maintenant les deux continuations de manière
itérative et rejette les cycles malformés avant comparaison. Les tests
couvrent 10 000 interactions et une paire de continuations cycliques.
La fonction conserve son paramètre `Store` pour compatibilité d'API,
mais la comparaison structurelle n'en dépend pas. Aucun raisonnement
coinductif sur des protocoles récursifs n'est introduit.


### Projection itérative et budget contrôlé par l'appelant

La projection ne consomme plus de pile proportionnelle à la longueur du
protocole. Elle collecte les interactions pertinentes, puis construit la
continuation en ordre inverse. `project` conserve un budget prudent de
512 interactions ; `projectBounded` permet un budget explicite adapté au
contexte. Un test projette un protocole de 10 001 interactions dans le
budget choisi, sans récursion. Les allocations de sortie restent
proportionnelles au nombre d'interactions concernant le rôle.


### Contrat de durée de vie des sessions projetées

Une session projetée possède ses nœuds de continuation, libérés avec
l'allocateur fourni à `project` ou `projectBounded`. En revanche, les
slices des endpoints et labels sont empruntées au protocole global et les
`Id` de types appartiennent au `Store` Core. Les chaînes sources et le
`Store` doivent donc rester vivants tant que la session est utilisée.
`SessionType.deinit` ne libère que les nœuds qu'elle possède.
