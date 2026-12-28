# Certificat local de constant folding MIR — V1

**Statut :** vérificateur indépendant implémenté et tests enregistrés dans le build ; liaison au pipeline de transformation non implémentée.

## But

Cette tranche vérifie un témoin local de réécriture MIR : deux définitions `const_int`, une instruction binaire et son remplacement `const_int`. Le vérificateur lie l'opcode, les trois identités de registre et les valeurs des constantes, puis recalcule l'opération avec le profil i64 modulo 2^64. Les opérations arithmétiques binaires add/sub/mul suivent donc le wrapping modulo 2^64, sans trap de dépassement. La division par zéro et le cas `minInt / -1` sont rejetés ; le reste `minInt % -1` vaut zéro. Les comptes de décalage sont masqués sur six bits (`rhs mod 64`), conformément à la sémantique de l'interpréteur MIR.

## Couverture

- addition, soustraction et multiplication i64 modulo 2^64, sans détection de dépassement ;
- division tronquée, avec rejet du diviseur nul et du cas `minInt / -1` ;
- reste, avec rejet du diviseur nul et résultat zéro pour `minInt % -1` ;
- AND, OR, décalage gauche et décalage arithmétique droit avec compte masqué sur six bits ;
- comparaisons strictement inférieure et égalité, encodées en 0/1.

## Frontière de confiance

Le module `src/core/mir/constant_fold_certificate.zig` ne dépend pas du code du compilateur qui aurait produit le résultat. `verifyMirRewrite` lie le témoin aux instructions MIR fournies, mais ne prouve pas encore que ces instructions appartiennent au même bloc ou à la même fonction. Il constitue un vérificateur de règle locale, pas une preuve complète de compilation :

1. il ne prouve pas que le compilateur a identifié les bons opérandes dans l'IR ;
2. il ne lie pas encore le certificat aux hashes canoniques des fonctions MIR d'entrée et de sortie ;
3. il ne prouve pas la préservation des effets, des chemins CFG, de l'ownership ou des autres instructions ;
4. il ne couvre pas encore les transformations QTT, mémoire, appels ou backends.

La prochaine étape consiste à ajouter un binding vérifiable entre le témoin, les instructions MIR réelles et les artefacts versionnés, puis à intégrer le contrôle dans une passe sans coût sur le chemin d'exécution. Le hash lie les artefacts mais ne remplace jamais la vérification sémantique.

## Performance

Le contrôle local est O(1), sans allocation et hors du chemin d'exécution normal. Il ne doit être invoqué que dans le chemin de certification ou les tests. Les benchmarks et mesures du pipeline complet restent à réaliser.
