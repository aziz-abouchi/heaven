# Chapitre 46 — Developer Experience : de l'intention au changement vérifié

L'expérience développeur de Heaven ne doit pas se réduire à une interface agréable posée sur le compilateur. Elle doit raccourcir et fiabiliser la boucle complète : comprendre, modifier, diagnostiquer, vérifier, mesurer et intégrer.

## La boucle de travail

![Boucle de développement vérifiable](images/48-developer-experience-loop.svg)

1. **Intent et édition** : l'utilisateur choisit une tâche et travaille dans un workspace explicite.
2. **Diagnostics** : le parser, le typer et le LSP produisent des résultats associés à la version exacte du document.
3. **Impact** : Heaven identifie les symboles, tests, preuves et interfaces potentiellement affectés, en exposant les zones inconnues.
4. **Validation** : les tests, preuves, builds et exécutions sont ordonnés par une recette versionnée.
5. **Mesure** : les benchmarks ne sont lancés que lorsque leur provenance et leurs entrées sont déterminées.
6. **Review et intégration** : les patches sont visibles, les résultats vérifiables et les mutations approuvées.

## Une seule provenance, plusieurs résultats

Un diagnostic, une preuve et un benchmark ne sont pas le même type de résultat. Ils partagent néanmoins un contrat : révision, empreinte de l'arbre, cible, toolchain, entrées, statut et artefacts.

Le statut `pass` décrit un contrôle exécuté. `proved` décrit un énoncé établi par un système de preuve. `measured` décrit une observation expérimentale. `cached` décrit une réutilisation dont les entrées doivent correspondre exactement. Ces catégories ne doivent pas être fusionnées dans une pastille verte indifférenciée.

## Les outils à construire

La palette de commandes doit être clavier-first et ne présenter que des commandes enregistrées et autorisées. Les recipes décrivent des DAG reproductibles. Les failure capsules rendent un défaut rejouable. Les scratch workspaces isolent les essais. Le semantic diff relie les changements aux usages et aux preuves, sans prétendre à une exhaustivité non démontrée.

Les corrections assistées restent des propositions de patch : aperçu, tests attendus, risques et rollback sont obligatoires. Aucun outil ne peut s'auto-certifier.

## Mesurer sans inventer

Les indicateurs utiles sont les latences p50/p95 de feedback, les durées froides et chaudes des phases, les invalidations de cache, la reproductibilité des capsules et la précision des rapports d'impact. Toute mesure doit conserver son protocole et ses artefacts. Une impression de fluidité ne remplace pas une mesure, et une mesure de latence ne suffit pas à démontrer une hausse de productivité.

## État

Ce chapitre expose une direction d'architecture proposée. Les capacités restent à implémenter et à valider suivant la spécification [Developer Experience](../../spec/_developer_experience.md) et le suivi [issue #877](https://github.com/aziz-abouchi/heaven/issues/877).
