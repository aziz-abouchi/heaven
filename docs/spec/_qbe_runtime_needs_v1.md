# Analyse des besoins runtime QBE en Heaven

**Statut :** première tranche pure et abstraite. Elle n'est pas encore connectée au parcours MIR ni à l'émetteur QBE de production.

## Contrat

- L'analyse reçoit une liste d'usages collectés sur la fonction racine et toutes les définitions de fonctions qui peuvent être émises.
- Le résultat est un ensemble compact de booléens typés, sans recherche de noms dans le texte QBE.
- Les helpers indépendants restent indépendants.
- Les helpers qui allouent impliquent l'arène commune.
- Un usage externe inconnu active le mode conservateur et conserve tous les helpers.
- Les dépendances et la politique d'exclusion des appels système en mode freestanding doivent être validées avant l'intégration.

## Limites actuelles

Le module `src/selfhost/compiler/qbe_runtime_needs_v1.hvn` expose le vocabulaire d'usages et leur agrégation pure. Il ne parcourt pas encore `MirFunction`, `fn_defs`, les appels externes, les appels indirects ou les instructions `alloc`. Il ne modifie donc pas la sortie de `mir_qbe.zig` et ne produit aucun gain de taille ou de temps revendiqué.

## Intégration requise

1. Construire la liste d'usages depuis le MIR racine et toutes les fonctions effectivement émises.
2. Inclure les corps de fonctions atteignables par appels directs et traiter les appels indirects de manière conservatrice.
3. Classifier chaque `extern_call` par nom et arité validés, sans interpolation textuelle.
4. Refuser avant émission les usages incompatibles avec le profil freestanding.
5. Conserver l'émetteur Zig comme oracle et comparer le résultat d'exécution, les rejets et les symboles QBE.
6. Mesurer taille IL, sections BSS/data, taille binaire, temps de compilation, RSS et runtime avant/après.

Aucune suppression de helper ne doit être activée avant validation différentielle et revue de la fermeture des dépendances.
