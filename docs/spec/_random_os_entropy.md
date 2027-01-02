# Contrat de l'entropie système Linux

**Statut :** correction candidate, soumise à CI. Ne certifie ni la qualité de l'entropie du noyau ni l'usage cryptographique des valeurs.

## Défaut corrigé

L'ancienne fonction ignorait le résultat de `getrandom(2)` puis lisait systématiquement 8 octets. En cas d'erreur ou de retour partiel, une partie du buffer pouvait ne pas avoir été initialisée par le noyau.

## Contrat

- `OsRandomOk(value)` uniquement si le syscall retourne exactement 8.
- `OsRandomError(raw_result)` dans tous les autres cas.
- Le buffer n'est lu que dans la branche de succès.
- Le buffer est libéré avant le retour.
- Aucun fallback vers le LCG déterministe.
- Les retours partiels et interruptions sont remontés, pas réessayés.

## Limites

- Linux x86_64 uniquement : numéro de syscall 318.
- Valeur brute de 64 bits interprétée comme entier signé.
- Pas de DRBG, de dérivation de clé ni de protocole de nonce.
- Le LCG reste explicitement non cryptographique.
- Une frontière syscall injectable reste nécessaire pour tester le comportement réel en erreur et les retours partiels.

## Validation

Le prédicat pur `os_random_complete` teste le succès exact, les retours partiels, zéro et les erreurs négatives. Le test d'intégration couvre le chemin nominal réel sous Linux. Ces tests ne simulent pas encore les défaillances du noyau.
