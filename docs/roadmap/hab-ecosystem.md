# Hab : environnement, paquets, studios et workflows

## Objectif
Faire de Hab l'environnement cohérent de développement, de distribution et d'exploitation de Heaven.

## Composants
- CLI/projets, manifests, lockfiles, dépendances et store content-addressed.
- Build reproductible, cache vérifiable, provenance, SBOM, signatures et attestations.
- LSP, formatter, diagnostics, debugger, profiler, inspection Core/MIR et tests.
- Studios spécialisés : Type, Protocol, Supervisor, Proof & Cost, Reasoning/Science.
- Workflows de publication, déploiement, migration et rollback.

## Étapes
1. Inventorier les capacités CLI/Studio existantes et leurs frontières.
2. Stabiliser manifeste et dérivation reproductible (#476).
3. Relier Studio aux services natifs/LSP/MCP avec permissions explicites (#677, #704).
4. Ajouter expériences intégrées holes/tactiques/tests/profils.
5. Construire paquets versionnés et workflows signés (#701).
6. Migrer progressivement les outils vers Heaven.

## Critères
Un workflow Hab doit être exécutable et testable de bout en bout. L'interface web ne devient jamais une autorité implicite sur les fichiers ou processus natifs.
