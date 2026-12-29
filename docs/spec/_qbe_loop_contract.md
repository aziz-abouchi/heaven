# Contrat du wrapper QBE et de `loop_count`

**Statut :** contrat descriptif du backend QBE actuel. Il ne constitue pas une garantie formelle du compilateur.

## Comportement observé

`emitQbeLoop(allocator, root, loop_count)` génère un wrapper `$main` autour de `$heaven_main`.

- `loop_count == 0` : une exécution, par compatibilité avec les appelants qui utilisent zéro comme valeur par défaut.
- `loop_count == 1` : une exécution directe, sans boucle générée.
- `loop_count > 1` : boucle QBE bornée, exactement `loop_count` appels à `$heaven_main`.
- En mode libc, seul le dernier résultat est imprimé par `printf`.
- Le wrapper retourne `0` pour indiquer le succès du processus. La valeur Heaven est écrite sur stdout et ne constitue pas le code de sortie du processus.
- En mode `HEAVEN_NO_LIBC`, le wrapper utilise le chemin freestanding ; le paramètre de boucle n'est pas appliqué par le chemin actuel. Les mesures comparatives doivent exclure ce mode ou le signaler explicitement.

## Conséquences pour les benchmarks

Chaque mesure doit enregistrer le **nombre effectif d'exécutions**, et non seulement la valeur d'argument fournie. Pour le backend QBE libc :

`effective_loop_count = max(1, requested_loop_count)`.

Les workloads doivent comparer des nombres de calculs identiques. Le temps total du wrapper ne doit pas être présenté comme le temps d'une seule exécution Heaven lorsque le compte effectif est supérieur à un.

## Validation

Tests structurels attendus :

- compte 0 et 1 : appel direct, sans bloc `@loop` ;
- comptes 2, 17 et 1000 : borne exacte émise, dernier résultat conservé et imprimé ;
- test natif conditionnel : stdout exact et code de sortie 0, si QBE et le linker sont disponibles.

Un test de forme du QBE ne démontre ni son acceptation par QBE, ni l'équivalence sémantique de toutes les exécutions. Les tests natifs et différentiels restent nécessaires.

## Traçabilité

- Fait observé : branche `loop_count <= 1` appelle une fois `$heaven_main`.
- Fait observé : la commande CLI normalise déjà zéro à un.
- Hypothèse : ce comportement de compatibilité est intentionnel et doit rester stable.
- Risque : un benchmark qui traite zéro comme zéro exécution ou oublie le multiplicateur peut produire une comparaison incorrecte.
- Changement lié : PR #643.
