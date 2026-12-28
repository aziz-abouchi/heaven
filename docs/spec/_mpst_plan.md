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


## Projection globale polarisée — incrément 2026-12-28

La première projection multipartite conservait un défaut dangereux : `MTChoice`
ne portait pas l'identité du décideur, les rôles absents étaient projetés en
`STEnd`, et les messages projetés perdaient l'identité de leur pair. Ces
comportements pouvaient faire passer une projection invalide pour une session
vide ou une branche localement cohérente.

L'incrément ajoute :

- `MTSelect chooser left right` : choix global avec rôle décideur explicite ;
- `STSelect` / `STOffer` dans le type local `ST` ;
- `STSendTo from to label rest` / `STRecvFrom from to label rest` : les deux
  identités de rôle sont conservées, ce qui rend la dualité locale vérifiable ;
- `STInvalid` : échec explicite de projection, distinct de `STEnd` ;
- `role_in` : vérification d'appartenance du rôle ;
- `select_local` : rejet si l'une des branches du décideur ne se projette pas ;
- `merge_local` : merge conservateur ; projections identiques acceptées,
  choix externes acceptés lorsque les branches commencent par une réception
  du même pair, autres divergences rejetées ;
- rejet de `MTChoice` non polarisé : aucun rôle décideur n'est disponible.

Les tests ajoutés couvrent la projection du décideur, l'offre du destinataire,
le rejet d'un rôle absent, le rejet d'un choix non polarisé et la dualité des
deux endpoints d'un protocole global simple.

### Limites restantes

Ce merge est volontairement conservateur. Il ne couvre pas toute l'algèbre
de merge MPST, les choix externes multi-branches généraux, les messages
typés, la récursion, les sessions imbriquées, la délégation, la progression,
ni les interactions runtime avec River. Le checker de traces reste un modèle
post-hoc. Ces capacités ne doivent pas être annoncées comme livrées.


### Traces multipartites role-aware

L'incrément ajoute `TComm from to label rest` aux traces. Le checker
des endpoints `STSendTo` et `STRecvFrom` exige désormais une trace
qui conserve l'émetteur, le destinataire et le label. Une trace historique
`TCons label` ne peut pas valider un endpoint multipartite : elle ne
contient pas assez d'information pour vérifier l'identité des pairs.

Les traces `TCons` restent supportées pour le checker binaire historique.
Les tests négatifs vérifient le rejet d'un émetteur erroné, d'un destinataire
erroné, d'un label erroné, d'une trace legacy insuffisamment informative et
d'un événement supplémentaire après la fin de session.

Cette extension ne transforme pas le checker post-hoc en instrumenteur runtime.
La provenance des événements, leur ordre réel et leur atomicité devront être
garantis par l'intégration River avant toute revendication de fidélité runtime.


### Forme canonique des séquences projetées

`MTStep` représente une action suivie de sa continuation : sa projection produit donc directement `STSendTo` ou `STRecvFrom` avec le reste du protocole dans le champ de continuation. `MTSeq` représente au contraire une composition séquentielle explicite et se projette en `STSeq`. Les tests distinguent désormais ces deux formes. Il ne faut pas normaliser toutes les chaînes `MTStep` en `STSeq`, car cela effacerait la distinction entre continuation d'une action et composition explicite.


### Merge récursif des préfixes de réception communs

Le merge externe accepte désormais deux projections qui commencent par une réception du même émetteur vers le même destinataire avec le même label. Il conserve cette réception commune et fusionne récursivement les continuations. Si la fusion d'une continuation échoue, l'ensemble est rejeté (`STInvalid`) au lieu de conserver un préfixe qui masquerait une divergence non mergeable. Lorsque les labels initiaux diffèrent mais que le pair est identique, le merge produit un `STOffer`.

Cette règle améliore la couverture des choix externes imbriqués sans prétendre implémenter l'algorithme général de merge MPST. Les choix restent limités aux branches dont les premières actions observables permettent d'identifier le même pair ; les choix récursifs, payloads typés, contraintes de progression et sémantique d'échec distribuée restent distincts.


## Runtime local endpoints — tranche P1 (2026-12-28)

`stdlib/mpst_runtime.hvn` ajoute une façade d'endpoint local au-dessus des
mailboxes d'acteurs :

- `Endpoint` associe un PID local, un protocole local `STT` et un rôle ;
- `ep_send` n'accepte que `STTSend`, envoie le label avec le payload et
  retourne l'endpoint à l'état suivant ;
- `ep_recv` n'accepte que `STTRecv`, vérifie désormais le label reçu et
  rejette les messages mal formés ou portant un autre label ;
- `ep_close` n'accepte que `STTEnd`.

Les noms de types de payload dans `STTSend` et `STTRecv` restent des
métadonnées : aucune vérification runtime du type de payload n'est revendiquée
(P2). Cette tranche ne démontre ni progression globale, ni absence de deadlock,
ni transport inter-processus. La discipline linéaire dépend encore de
l'utilisation des bindings `linear` par l'appelant ; elle n'est pas une
garantie de propriété réseau ou de sécurité d'isolation.

Les tests couvrent l'envoi basique, le rejet d'un envoi sur un état de réception,
la fermeture prématurée, l'acceptation d'un label attendu et le rejet d'un label
incorrect ou d'un message mal formé.
