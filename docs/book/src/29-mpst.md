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
Heaven choisit le runtime — cohérent avec QTT, effects, préemption
runtime. Moins fort qu'Agda, plus direct.

Voir docs/spec/_mpst_plan.md et _mpst_v2_plan.md.


## Choix interne et externe

La dualité des choix doit être polarisée : `select` (le rôle choisit une branche) est dual de `offer` (le rôle reçoit le choix). Pour préserver l'algèbre historique `ST`, Heaven isole les enveloppes `STSelect` et `STOffer` dans `stdlib/mpst_polarized.hvn` ; `dual` échange ces constructeurs et dualise leurs sous-protocoles `ST`. Cette première tranche n'imbrique pas encore des choix polarisés dans les branches.

Le checker valide qu'une trace correspond à l'une des branches ; il ne prouve pas à lui seul la cohérence globale multipartite ni la progression. Ces garanties nécessitent la projection et le contrôle de compatibilité des rôles.


La projection d'une interaction binaire fournit un test de dualité concret : pour `A -> B : Ping; B -> A : Pong`, les endpoints locaux projetés doivent être duels dans les deux sens. Les tests multipartites vérifient cette propriété sans prétendre que des projections globales de rôles différents sont toujours des duaux binaires.


Les utilitaires d'inspection de `stdlib/mpst_polarized.hvn` couvrent eux aussi les deux branches de `STSelect` et `STOffer`. L'agrégation des labels possibles ne signifie pas que les deux branches sont exécutées successivement. Le choix multipartite global reste non polarisé tant que le rôle décideur et le merge des projections ne sont pas représentés explicitement.
