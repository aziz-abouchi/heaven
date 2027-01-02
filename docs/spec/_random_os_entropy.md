# Contrat de l'entropie système Linux

**Statut :** correction Heaven-native candidate, tests d'intégration à exécuter en CI.
Ce document ne certifie ni la qualité de l'entropie du noyau ni l'usage cryptographique
de toutes les valeurs retournées.

## Défaut corrigé

L'ancienne fonction `rand_os_linux` allouait 8 octets, appelait
`getrandom(2)`, ignorait le résultat système, puis lisait systématiquement
les 8 octets. En cas d'erreur ou de retour partiel, une partie du buffer
pouvait ne pas avoir été initialisée par le noyau. La valeur construite
n'était donc pas une sortie complète de `getrandom`.

## Nouveau contrat

`rand_os_linux _` retourne un type somme :

- `OsRandomOk(value)` si le syscall a retourné exactement 8 ;
- `OsRandomError(raw_result)` dans tous les autres cas.

Le buffer n'est lu que dans la branche `n == 8`. Il est libéré avant
de retourner le résultat. Il n'existe aucun fallback vers le LCG
déterministe. L'appelant doit propager `OsRandomError` et ne jamais
l'interpréter comme une valeur aléatoire.

Le contrat accepte volontairement une politique stricte : les retours
partiels, interruptions et erreurs sont remontés au lieu d'être réessayés.
Une future version pourra ajouter une boucle bornée pour `EINTR` et les
retours partiels, à condition de vérifier les additions de pointeurs,
le budget de tentatives et la sémantique du syscall.

## Limites

- Linux x86_64 uniquement : numéro de syscall 318.
- La fonction fournit 64 bits bruts, interprétés comme un entier signé.
- Elle ne définit pas de protocole de dérivation de clés, de DRBG ou de
  génération de nonce.
- Elle ne constitue pas à elle seule une API cryptographique de haut niveau.
- Le comportement des syscalls doit être testé sur les cibles prises en charge.
- Le LCG demeure explicitement non cryptographique.

## Validation

Tests d'intégration attendus :
- résultat `OsRandomOk` lorsque le noyau remplit la demande ;
- absence de lecture du buffer dans la branche d'erreur ;
- propagation exacte du résultat système dans `OsRandomError` ;
- absence de fallback silencieux vers le LCG.

La suite actuelle exerce le chemin nominal réel sous Linux. Elle ne simule
pas encore les retours partiels et erreurs du syscall : ces cas nécessitent
une frontière injectable ou un adaptateur de syscall testable. Aucun test
unitaire de ces cas négatifs n'est revendiqué à ce stade.
