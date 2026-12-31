# QBE lowering des intrinsics mémoire i64 indexés

## Contrat

Les appels internes suivants peuvent être abaissés directement en IL QBE :

- `__peek_int64(base, index)` : lit un entier 64 bits à l'adresse `base + index * 8`.
- `__poke_int64(base, index, value)` : écrit un entier 64 bits à cette adresse et retourne la valeur unité nulle attendue par le contrat courant.

L'abaissement est activé uniquement lorsque le nom résolu correspond exactement à l'intrinsic et que l'arité est correcte. Les appels de même nom avec une arité inattendue restent sur le chemin générique. Les arguments ont déjà été évalués par MIR avant l'émission de l'instruction externe ; l'abaissement ne change donc pas leur ordre d'évaluation.

## Implémentation

- Multiplication de l'index par 8 en IL QBE.
- Addition à la base pour former l'adresse.
- `loadl` pour la lecture et `storel` pour l'écriture.
- Réservation de deux temporaires QBE par accès.
- Aucun appel de helper n'est émis pour les formes reconnues.

## Validation

Les tests unitaires vérifient les instructions QBE exactes, l'absence d'appel helper pour les formes reconnues et le maintien du chemin générique en cas d'arité invalide. La validation différentielle interpréteur/MIR/QBE/WASM reste obligatoire sur le HEAD exact.

## Limites et statut

Cette transformation est implémentée dans la PR #1088. Elle n'est pas encore fusionnée ni validée par la CI complète. Les tests de génération ne démontrent pas à eux seuls un gain d'exécution. Aucun gain de performance, de mémoire ou d'énergie n'est revendiqué avant une campagne A/B appariée, avec vérification des résultats et inspection du code émis.
