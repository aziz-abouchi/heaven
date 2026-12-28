# Contrat des diagnostics Heaven

Les diagnostics sont des données stables, indépendantes du terminal, de l'éditeur et du backend. Le CLI, le LSP, les tests, les outils de preuve et les backends doivent converger vers le schéma `diagnostic.schema.json`.

## Identité et stabilité

- `code` est stable, versionnable et documenté. Le texte de `message` peut évoluer ; les intégrations doivent s'appuyer sur le code.
- `severity` décrit l'action attendue, sans encoder le statut de preuve.
- `source` identifie le sous-système producteur (`parser`, `elaborator`, `kernel`, `qtt`, `mir`, `qbe`, `runtime`, `lsp`, `tooling`).
- `range` utilise des positions LSP UTF-16, lignes et caractères indexés à partir de zéro.
- `related` permet de relier une cause à une déclaration, une contrainte ou une autre occurrence.

## Statut de preuve

`proof_status` est orthogonal à `severity` et ne doit jamais être inféré d'un succès de compilation :

| Valeur | Sens |
|---|---|
| `not_applicable` | Aucune prétention de preuve associée. |
| `tested` | Tests exécutés, sans preuve générale. |
| `differentially_validated` | Résultat comparé entre chemins indépendants dans le domaine testé. |
| `trusted` | Accepté par la base de confiance déclarée, sans nécessairement être prouvé par le noyau. |
| `proved` | Certificat vérifié par le noyau de preuve identifié. |

Une valeur `proved` doit être accompagnée, dans `data`, de l'identifiant du noyau, de sa version et du certificat ou de son empreinte. Un diagnostic ne peut pas élever lui-même son statut.

## Mapping LSP

- `error`, `warning`, `info`, `hint` se projettent respectivement sur les sévérités LSP 1 à 4.
- `code`, `source`, `related` et `help` sont conservés dans les champs LSP correspondants ou dans `data` si le client ne sait pas les afficher.
- Les plages sont calculées sur le texte source d'origine, jamais sur une chaîne déséchappée ou un buffer temporaire.

## Règles de sûreté

1. Pas de diagnostic sans code stable.
2. Pas de position hors limites du document.
3. Pas de conversion implicite entre octets UTF-8 et unités UTF-16.
4. Pas de confusion entre erreur de parse, erreur de typage, refus QTT et échec backend.
5. Pas de statut `proved` sans vérification de certificat par le noyau.
