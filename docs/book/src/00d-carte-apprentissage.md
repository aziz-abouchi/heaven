# Carte d'apprentissage : du premier calcul aux systèmes

Cette carte indique un ordre de lecture, pas un ordre d'implémentation.
Les statuts des fonctionnalités peuvent différer selon le backend et la
version du dépôt. Vérifier `docs/STATUS.md` avant de transformer un
exemple en dépendance de projet.

## Le parcours

```mermaid
flowchart TD
    A["Découvrir Heaven"] --> B["REPL et premier programme"]
    B --> C["Expressions et syntaxe infixe"]
    C --> D["Fonctions, équations et motifs"]
    D --> E["Types et données"]
    E --> F["Récursion et fonctions d'ordre supérieur"]
    F --> G["Effets et flux"]
    G --> H["Modules et applications"]
    E --> I["Preuves et types dépendants"]
    I --> J["QTT : usages et ownership"]
    G --> K["Concurrence et acteurs"]
    K --> L["Supervision et protocoles"]
    F --> M["Core, MIR et backends"]
    M --> N["Compilation, validation et benchmarks"]
    J --> O["Fondements avancés : HoTT et HIT"]
    L --> P["Distribution et systèmes"]
```

## Étapes et prérequis

| Étape | Objectif | À lire ensuite |
|---|---|---|
| 1. Découvrir | Comprendre expression, fonction, résultat et REPL | [Pourquoi Heaven](00-pourquoi-heaven.md), [REPL](00b-repl.md) |
| 2. Écrire | Lire et écrire des expressions infixes | [Démarrer](01-starting-out.md), [Syntaxe](03-syntax-in-functions.md) |
| 3. Structurer | Définir des fonctions par équations et motifs | [Récursion](04-recursion.md), [Types](02-believe-the-type.md) |
| 4. Composer | Réutiliser fonctions, effets et flux | [Fonctions d'ordre supérieur](05-higher-order.md), [Effets](06-effects.md), [Streams](07-streams.md) |
| 5. Construire | Organiser des modules et applications | [Modules](10-modules.md), [Real World](09-real-world.md) |
| 6. Comprendre les garanties | Séparer calcul, vérification, preuve et confiance | [Preuves](08-proofs.md), [Sémantique formelle](41-semantique-formelle.md) |
| 7. Explorer le runtime | Comprendre coopération, acteurs et supervision | [Concurrence](13-concurrency.md), [OTP](28-otp.md), [MPST](29-mpst.md) |
| 8. Comprendre le compilateur | Suivre source, Core, MIR et cibles | [Under the Hood](18-under-the-hood.md), [QBE](34-backend-qbe.md), [WASM](35-backend-wasm.md) |
| 9. Approfondir | Étudier QTT, HKT, HoTT et CAS | [QTT](26-qtt.md), [HKT](20-hkt.md), [HoTT](22-hott.md), [CAS](21-cas.md) |

## Comment travailler chaque chapitre

1. Lire le problème et l'exemple avant la théorie.
2. Exécuter l'exemple avec la version de Heaven indiquée.
3. Modifier une seule chose et prédire le résultat.
4. Comparer la prédiction au résultat et lire le diagnostic.
5. Faire l'exercice sans recopier la solution.
6. Consulter la spécification pour comprendre la règle exacte.
7. Vérifier le statut : test, mesure et preuve ne sont pas interchangeables.

## Lire les statuts correctement

- **Disponible** : le chemin indiqué existe dans le dépôt.
- **Partiel** : seules certaines formes ou cibles sont prises en charge.
- **Expérimental** : comportement en cours d'exploration, susceptible d'évoluer.
- **Prévu** : décrit une intention, pas une fonctionnalité livrée.
- **Testé** : un test a été exécuté avec le résultat attendu.
- **Prouvé** : le noyau de confiance a accepté une preuve formelle pour
  l'énoncé précis. Un test ou un benchmark ne suffit pas.

Les chapitres avancés ne supposent pas que toutes les fonctionnalités
présentées soient déjà implémentées. Ils doivent annoncer explicitement
les prérequis et le statut des exemples.
