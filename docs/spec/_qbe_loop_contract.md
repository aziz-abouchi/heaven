# Contrat du wrapper QBE et de `loop_count`

**Statut :** contrat descriptif du backend QBE actuel. Il ne constitue pas une garantie formelle du compilateur.

## Comportement observé

`emitQbeLoop(allocator, root, loop_count)` génère un wrapper `$main` autour de `$heaven_main`.

- `loop_count == 0` : une exécution, par compatibilité avec les appelants qui utilisent zéro comme valeur par défaut.
- `loop_count == 1` : une exécution directe, sans boucle générée.
- En mode libc, `loop_count > 1` : boucle QBE bornée, exactement `loop_count` appels à `$heaven_main`.
- En mode libc, seul le dernier résultat est imprimé par `printf`.
- Le wrapper retourne `0` pour indiquer le succès du processus. La valeur Heaven est écrite sur stdout et ne constitue pas le code de sortie du processus.
- En mode `HEAVEN_NO_LIBC`, `loop_count` 0 ou 1 exécute une fois. Une valeur supérieure à 1 est rejetée explicitement avec `NoLibcLoopCountUnsupported` : le wrapper freestanding n'implémente pas encore la boucle répétée. Il ne faut jamais ignorer silencieusement le multiplicateur.

## Conséquences pour les benchmarks

Chaque mesure doit enregistrer le **nombre effectif d'exécutions**, et non seulement la valeur d'argument fournie. Pour le backend QBE libc :

`effective_loop_count = max(1, requested_loop_count)`.

Les workloads doivent comparer des nombres de calculs identiques. Le temps total du wrapper ne doit pas être présenté comme le temps d'une seule exécution Heaven lorsque le compte effectif est supérieur à un.

## Validation

Tests structurels attendus :

- compte 0 et 1 : appel direct, sans bloc `@loop` ;
- comptes 2, 17 et 1000 en mode libc : borne exacte émise, dernier résultat conservé et imprimé ;
- mode no-libc : 0/1 acceptés comme une exécution, 2/1000 rejetés avant génération ;
- test natif conditionnel : stdout exact et code de sortie 0, si QBE et le linker sont disponibles.

Un test de forme du QBE ne démontre ni son acceptation par QBE, ni l'équivalence sémantique de toutes les exécutions. Les tests natifs et différentiels restent nécessaires.

## Traçabilité

- Fait observé : branche `loop_count <= 1` appelle une fois `$heaven_main`.
- Fait observé : la commande CLI normalise déjà zéro à un.
- Décision : conserver ce comportement de compatibilité tant que les appels historiques dépendent de la normalisation 0 → 1.
- Risque : un benchmark qui traite zéro comme zéro exécution ou oublie le multiplicateur peut produire une comparaison incorrecte.
- Changement lié : PR #643.

- Fait observé avant correction : le mode no-libc appelait `$heaven_main` une seule fois quel que soit `loop_count`.
- Décision : conserver le comportement 0/1, rejeter `loop_count > 1` tant que le wrapper freestanding ne possède pas de boucle équivalente.
- Garantie testée : validation pure de la politique avant génération ; l'intégration complète du wrapper freestanding reste à tester.
