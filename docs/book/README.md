# Learn You Some Heaven — édition v1

Édition publiée et conservée comme référence historique pendant que le livre v2 évolue.

## Navigation

- [Audit de cohérence documentaire (2026-12-31)](../architecture/DOCUMENTATION_AUDIT_2026-12-31.md) — état des deux éditions, des spécifications et des illustrations.

La table des matières canonique est [src/SUMMARY.md](src/SUMMARY.md). Elle répertorie les chapitres, annexes, guides et interludes. Cette page ne maintient volontairement pas une seconde liste manuelle des chapitres, afin d'éviter les divergences.

- [Livre v1 publié](https://aziz-abouchi.github.io/heaven/)
- [Livre v2 bêta](https://aziz-abouchi.github.io/heaven/v2/)
- [Sommaire source du livre v2](src-v2/SUMMARY.md)
- [Guide de démarrage du compilateur](../GETTING_STARTED.md)
- [État des fonctionnalités](../STATUS.md)

## Construire localement

Depuis la racine du dépôt :

```sh
cd docs/book
mdbook build
```

Le livre v1 utilise `src/`. Le livre v2 possède sa propre configuration dans `docs/book-v2/` et utilise `../book/src-v2/`.

## Convention éditoriale

Les statuts d'implémentation ne sont pas déduits du texte pédagogique : ils doivent être vérifiés dans `docs/STATUS.md`, les spécifications et les tests. Les dates d'un changelog indiquent la date de l'événement documenté, pas la date de dernière modification du fichier.
