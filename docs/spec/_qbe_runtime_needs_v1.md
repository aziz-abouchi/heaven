# Analyse des besoins runtime QBE en Heaven

**Statut :** analyse pure et Heaven-native, maintenant consommée par le scanner du modèle MIR V0. Elle n'est pas encore connectée au MIR de production ni à l'émetteur QBE.

## Contrat

- L'analyse reçoit les usages collectés sur la fonction racine et toutes les définitions de fonctions fournies.
- Le résultat est un ensemble compact de booléens typés, sans recherche de noms dans le texte QBE.
- Les helpers indépendants restent indépendants.
- Les helpers qui allouent impliquent l'arène commune.
- Un usage externe inconnu active le mode conservateur et conserve tous les helpers.
- Les références et appels indirects demandent une table de fonctions, mais ne sélectionnent pas à eux seuls les helpers runtime.
- Les accès `__peek_int64/2` et `__poke_int64/3` sont inline dans l'émetteur actuel ; une arité inattendue sélectionne le helper générique.
- Les dépendances et la politique d'exclusion des appels système en mode freestanding doivent être validées avant l'intégration.

## Limites actuelles

Le module `src/selfhost/compiler/qbe_runtime_needs_v1.hvn` expose le vocabulaire d'usages et leur agrégation pure. Le scanner `qbe_runtime_scan_v1.hvn` le consomme à partir du modèle typé `mir_model_v0.hvn`. Le modèle n'est pas encore alimenté par le `MirFunction` de production. Il ne modifie donc pas la sortie de `mir_qbe.zig` et aucun gain de taille ou de temps n'est revendiqué.

## Intégration requise

1. Construire un adaptateur exhaustif entre `MirFunction` / `FnDef` et le modèle MIR Heaven.
2. Inclure les corps de fonctions effectivement émises et définir la fermeture des appels directs et indirects.
3. Classifier chaque `extern_call` par nom et arité validés, sans interpolation textuelle.
4. Refuser avant émission les usages incompatibles avec le profil freestanding.
5. Conserver l'émetteur Zig comme oracle et comparer le résultat d'exécution, les rejets et les symboles QBE.
6. Mesurer taille IL, sections BSS/data, taille binaire, temps de compilation, RSS et runtime avant/après.

Aucune suppression de helper ne doit être activée avant validation différentielle et revue de la fermeture des dépendances.
