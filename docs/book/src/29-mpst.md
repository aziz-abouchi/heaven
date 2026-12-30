# MPST — Session types runtime

> Vérification comportementale des protocoles d'acteurs.

## Deux couches coexistent

- stdlib/mpst.hvn : algèbre binaire (STSend, STRecv, dual, check).
  9 tests verts. Prédécesseur (Honda 1993).
- core/std/otp/protocol.hvn : helpers OTP-spécifiques sur
  mpst_trace(pid) — check_no_trace, check_has_trace,
  check_protocol, check_dual.

## Mécanisme

![Dualité client/serveur : !Req.?Resp vs ?Req.!Resp](images/29-mpst-duality.svg)


Chaque tell/recv accumule les labels (chaînes) dans proc.trace.
mpst_trace(pid) retourne "Req,Resp". Comparaison à une spec.

    check_protocol pid expected = (mpst_trace pid) == expected
    check_no_trace pid          = (mpst_trace pid) == ""
    check_has_trace pid         = (string_length (mpst_trace pid)) > 0
    check_dual c s c_exp s_exp  = (and ((mpst_trace c) == c_exp)
                                       ((mpst_trace s) == s_exp))

## Exemple

    test "proto_req":
      (let many p = (spawn step 0) in
       (let many _ = (tell p "Req") in
        (check_has_trace p))) == true

## Dualité

Pas d'inversion automatique (la trace est syntaxique, la dualité est
sémantique). On déclare les deux specs :

    check_dual client server "!Req,?Resp" "?Req,!Resp"

## Pourquoi runtime ?

Un typechecker MPST statique (Scribble, FuSe) est un projet à part.
Heaven dispose actuellement d'un contrôle runtime de traces sur un sous-ensemble. Il ne prouve ni progression, ni absence de deadlock, ni dualité multipartite globale. Ce contrôle n'est pas une préemption du scheduler et ne démontre pas l'intégration de QTT ou des effects au système de types.

Voir docs/spec/_mpst_plan.md et _mpst_v2_plan.md.


## Choix interne et externe

La dualité des choix doit être polarisée : `select` (le rôle choisit une branche) est dual de `offer` (le rôle reçoit le choix). Pour préserver l'algèbre historique `ST`, Heaven isole les enveloppes `STSelect` et `STOffer` dans `stdlib/mpst.hvn` ; `dual` échange ces constructeurs et dualise leurs sous-protocoles `ST`. Cette première tranche n'imbrique pas encore des choix polarisés dans les branches.

Le checker valide qu'une trace correspond à l'une des branches ; il ne prouve pas à lui seul la cohérence globale multipartite ni la progression. Ces garanties nécessitent la projection et le contrôle de compatibilité des rôles.


La projection d'une interaction binaire fournit un test de dualité concret : pour `A -> B : Ping; B -> A : Pong`, les endpoints locaux projetés doivent être duels dans les deux sens. Les tests multipartites vérifient cette propriété sans prétendre que des projections globales de rôles différents sont toujours des duaux binaires.


Les utilitaires d'inspection de `stdlib/mpst.hvn` couvrent eux aussi les deux branches de `STSelect` et `STOffer`. L'agrégation des labels possibles ne signifie pas que les deux branches sont exécutées successivement. Le choix multipartite global reste non polarisé tant que le rôle décideur et le merge des projections ne sont pas représentés explicitement.


## État d'implémentation au 2026-12-30

Les tests présents valident des traces observées et certaines propriétés de dualité/projection sur un sous-ensemble. Ils ne constituent pas encore un checker MPST statique complet ni une preuve de progression. Le contrôle de trace n'est pas automatiquement intégré à chaque send/receive du runtime distribué. Les garanties de progression, merge des projections multipartites, cancellation, timeouts, failure et reconnexion restent à spécifier et tester. Ne pas déduire une garantie de sécurité réseau du seul fait qu'une trace locale correspond à une chaîne attendue.

Les session types sont distincts de QTT : MPST contraint les séquences de communication ; QTT contraint l'usage/ownership des ressources. Leur composition dans les contextes, continuations et migrations reste un chantier.
