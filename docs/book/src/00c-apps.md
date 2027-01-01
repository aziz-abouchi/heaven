# Applications en ligne

Les applications publiées dans ce livre n'ont pas toutes le même mode d'exécution :
certaines tournent en WebAssembly dans le navigateur, d'autres sont des pages
statiques ou des clients de services natifs. Les prérequis sont indiqués dans
la description de chaque application.

| Application | Description |
|---|---|
| **[REPL](/heaven/repl/)** | Évaluez du code Heaven |
| **[IDE](/heaven/ide/)** | Éditeur historique avec REPL WebAssembly |
| **[Studio](/heaven/studio/)** | Éditeur scratch navigateur avec import/export local |
| **[Dashboard](/heaven/dashboard/)** | Métriques, swarm, E-Graph |
| **[Tests](/heaven/test/)** | Suite de tests navigateur |
| **E-Graph** | Visualiseur de graphes, non publié dans cette édition |
| **[Process](/heaven/process/)** | Manager d'acteurs |
| **[Debugger](/heaven/debugger/)** | Débogueur de session |
| **[Docs API](/heaven/docs/)** | Documentation technique |

## Studio statique et Studio natif

Le Studio publié sur GitHub Pages est un éditeur scratch local : il sait importer
un fichier UTF-8 (1 Mio maximum) et exporter le buffer. Il ne dispose pas d'un
backend natif, et ne prétend donc pas ouvrir des fichiers serveur, compiler,
tester, exécuter ou prouver du code.

Pour les services natifs Hab (workspace, compilation, tests, exécution,
diagnostics et preuves), démarrez le serveur Heaven dans votre environnement
et utilisez sa route `/hab/ide`. Cette route est distincte de l'éditeur statique
GitHub Pages.

## REPL inline

Vous pouvez essayer Heaven directement dans ce livre via
le [chapitre REPL](00b-repl.md).

<!-- (iframe REPL déplacé vers le chapitre REPL, 2026-11-04) -->
