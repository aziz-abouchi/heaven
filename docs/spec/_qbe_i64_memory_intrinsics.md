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

## Sémantique mémoire et limites de sûreté

L'adresse est calculée par arithmétique machine `index * 8` puis addition à `base`. Cette transformation ne réalise ni contrôle de bornes, ni validation de provenance du pointeur, ni détection de débordement d'adresse. Elle conserve le contrat bas niveau des intrinsics existantes ; elle ne transforme pas ces accès en indexation mémoire sûre. Les appels doivent donc rester dans un périmètre où la validité de l'adresse est établie par le code appelant et les capacités applicables. Un contrôle de bornes ne peut être ajouté ici sans définir et préserver une sémantique commune avec l'interpréteur, WASM et les helpers existants.

L'index et la base sont des valeurs MIR 64 bits. L'abaissement QBE n'ajoute pas de garde contre les valeurs négatives ou les calculs qui débordent. Les tests de génération ne démontrent pas la sûreté d'un accès mémoire arbitraire.

## Validation

Les tests unitaires vérifient les instructions QBE exactes, l'absence d'appel helper pour les formes reconnues et le maintien du chemin générique en cas d'arité invalide. La validation différentielle interpréteur/MIR/QBE/WASM reste obligatoire sur le HEAD exact.

## Limites et statut

Cette transformation a été fusionnée via la PR #1088 dans le commit `8cd1a91dbed977e4b945fcc4311b7f3f7dddab34`. Le workflow PR du HEAD exact examiné `7e4eae92c3e4549be374dea6398526b580c2c603` s'est terminé avec succès (run `53062568672`). Le workflow build-and-test post-merge de `main` était encore en cours au moment de cette mise à jour. Les tests de génération et la CI réussie valident le lowering implémenté, pas un gain d'exécution. Aucun gain de performance, de mémoire ou d'énergie n'est revendiqué avant une campagne A/B appariée, avec vérification des résultats et inspection du code émis.
