# Document historique — ancien cadrage du Workbench Hab

Ce document mélangeait le framework Hab et les applications d'outillage Heaven. Cette frontière était incorrecte.

Décision corrigée :
- Hab est le framework web généraliste de l'écosystème, utilisable pour des applications sans rapport avec le développement Heaven.
- Heaven Web IDE est une application distincte construite avec Hab.
- Debugger, Process Manager, Resources Manager, Profiler et les outils de qualité sont des applications/outils distincts, intégrables entre eux sans être absorbés par Hab.

Les spécifications actives sont désormais :
- [Heaven Web IDE](./_heaven_web_ide.md)
- [Heaven Development Environment](./_heaven_development_environment.md)

Les documents techniques du runtime réactif Hab, des cellules/propagateurs et des Web Components restent des spécifications du framework et ne sont pas annulés par cette correction.
