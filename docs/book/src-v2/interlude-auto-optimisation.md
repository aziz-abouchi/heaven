# Interlude — Heaven s'optimise lui-même

> **Statut : architecture cible.** Les capacités décrites ici sont un programme de conception et d'implémentation, pas l'affirmation qu'un optimiseur récursif complet existe déjà.

Un compilateur optimise le programme qu'on lui confie. Heaven vise une étape supplémentaire : employer ses propres outils pour analyser et améliorer le compilateur, le runtime, les backends et les bibliothèques qui réalisent cette optimisation. La même chaîne doit servir au code utilisateur et au code de Heaven.

Cela ne signifie pas que Heaven réécrit librement ses fichiers ou remplace son binaire en production. L'optimisation est une transaction contrôlée : on part d'une référence, on propose une transformation, on vérifie qu'elle conserve le sens, on mesure son effet, puis on accepte ou on rejette.

## Le cycle d'une optimisation

```mermaid
flowchart TD
  A[Programme utilisateur ou composant Heaven] --> B[Mesure de référence]
  B --> C[Analyse des types, effets et coûts]
  C --> D[Plan déterministe de passes]
  D --> E[Transformation isolée]
  E --> F{Préservation sémantique vérifiée ?}
  F -- Non --> R[Rejet et conservation de la référence]
  F -- Oui --> G[Mesures FAST et GREEN]
  G --> H{Budgets et seuils respectés ?}
  H -- Non --> R
  H -- Oui --> I[Artefact accepté et rapport traçable]
  I --> J[Référence pour la génération suivante]
```

Le cycle est identique pour un petit programme et pour un composant du compilateur. Seules les limites de confiance, les corpus et les budgets peuvent différer ; ils doivent être déclarés.

## Trois questions différentes

1. **Le programme est-il encore correct ?** C'est une condition obligatoire, jamais une métrique à compenser.
2. **Est-il plus rapide ?** FAST observe compilation, démarrage, latence et débit.
3. **Consomme-t-il moins ?** GREEN observe CPU, mémoire, allocations, copies, I/O, réseau et énergie lorsqu'un compteur fiable existe.

Un programme peut être plus rapide mais consommer davantage de mémoire. Un score moyen unique cacherait ce compromis ; Heaven doit montrer les deux résultats et appliquer des budgets distincts.

## Pourquoi un contrat pour chaque passe ?

Une transformation doit dire sur quelles représentations elle travaille, quelles analyses elle exige, quelles préconditions elle vérifie, quels effets et alias elle respecte et quelles analyses deviennent invalides après son passage. Elle doit aussi fournir une justification de préservation : preuve vérifiée lorsque disponible, certificat de réécriture ou tests différentiels dont le périmètre est clairement indiqué.

Si la passe ne sait pas établir ses préconditions, elle s'abstient. Si le vérificateur rejette le résultat, l'ancienne représentation reste intacte. Le mode dry-run permet d'inspecter un plan sans mutation.

## Heaven comme cible de son propre compilateur

Le compilateur et le runtime deviennent des éléments du corpus. Les générations successives peuvent être comparées par bootstrap, tests différentiels interpreter/QBE/WASM et mesures reproductibles. Un binaire identique d'un build à l'autre est une propriété de reproductibilité ; il ne prouve pas à lui seul l'équivalence sémantique. Inversement, des sorties différentes peuvent rester sémantiquement équivalentes.

Le projet avance donc par étapes : d'abord mesurer, ensuite spécifier les passes, puis valider les transformations sur un corpus adversarial, enfin élargir progressivement l'auto-optimisation. Cette discipline permet à Heaven de s'améliorer sans transformer l'optimiseur en nouvelle boîte noire de confiance.

Voir aussi : [spécification de l'auto-optimisation](../../spec/_self_optimization.md), [#407](https://github.com/aziz-abouchi/heaven/issues/407), [benchmarks FAST/GREEN #408](https://github.com/aziz-abouchi/heaven/issues/408), [contrat des passes #411](https://github.com/aziz-abouchi/heaven/issues/411) et [corpus bootstrap #412](https://github.com/aziz-abouchi/heaven/issues/412).
