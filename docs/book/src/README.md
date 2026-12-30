# Heaven

> **Édition v1 — archive historique.** Cette édition est conservée pour
> retracer les choix pédagogiques et techniques antérieurs. Elle n'est pas
> la référence de l'état courant : utiliser le [livre v2](../src-v2/SUMMARY.md),
> le [registre des chantiers](../../spec/_workstreams.md) et les sources de
> vérité datées avant de déduire qu'une fonctionnalité est disponible.

**Livre de référence du langage Heaven**

Ce livre est organisé comme un parcours progressif, puis comme une
référence approfondie. Il décrit l'état réel du dépôt et signale les
fonctionnalités partielles, expérimentales ou prévues.

## Parcours conseillé

1. [Pourquoi Heaven ?](00-pourquoi-heaven.md)
2. [Essayer le REPL](00b-repl.md)
3. [Premier programme](01-starting-out.md)
4. [Types et erreurs](02-believe-the-type.md)
5. [Fonctions, équations et récursion](03-syntax-in-functions.md)
6. [Fonctions d'ordre supérieur](05-higher-order.md)
7. [Effets et flux](06-effects.md)
8. [Preuves et limites du noyau](08-proofs.md)

Pour une carte détaillée des prérequis, des chapitres avancés et des
lignées de recherche, lire le [guide pédagogique](LEARNING_GUIDE.md).
Le [sommaire complet](SUMMARY.md) donne accès aux parties architecture,
runtime, types avancés, backends et annexes.

## Vérifier l'état réel

Les statuts et limitations évoluent plus vite que le livre. Avant de
s'appuyer sur une garantie, consulter :

- [Statut des fonctionnalités](../../STATUS.md)
- [Écart entre les affirmations et la réalité](../../spec/_claims_vs_reality.md)
- [Spécifications](../../spec/)

Les exemples historiques peuvent rester utiles pour comprendre une
décision de conception, mais ne constituent pas automatiquement une
preuve que la fonctionnalité est disponible aujourd'hui.

## Contribuer

Les exemples doivent être reproductibles, associés à une version et
à un test lorsque c'est possible. Une validation par test, une
observation expérimentale et une preuve formelle sont trois statuts
distincts.
