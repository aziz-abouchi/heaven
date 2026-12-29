# Self-hosting et disparition progressive de Zig

## Objectif
Migrer tout l'outillage propre à Heaven vers Heaven, en conservant Zig uniquement comme bootstrap transitoire et dépendance explicitement bornée.

## Périmètre
CLI, formatter, parser/outils syntaxiques, LSP, tests, diagnostics, inspection Core/MIR/backends, outils de preuve, gestion de projets, runtime/distribution et Hab.

## Stratégie
1. Inventorier chaque composant, son langage, ses dépendances et son statut.
2. Définir le sous-ensemble Heaven minimal capable de compiler et tester les modules suivants.
3. Self-host Core, puis MIR et émission QBE, en gardant le parser Zig provisoire.
4. Compiler le compilateur Heaven par lui-même et comparer les artefacts/résultats.
5. Migrer outils et runtime par tranches verticales, avec fallback bootstrap.
6. Réduire puis supprimer les dépendances Zig du chemin de release.

## Gates
Bootstrap reproductible à N étapes, builds indépendants, hashes et provenance, tests différentiels, corpus adversarial (#412), et procédure de récupération si le compilateur auto-hébergé échoue. Le statut self-hosted doit être attribué par composant, pas globalement.
