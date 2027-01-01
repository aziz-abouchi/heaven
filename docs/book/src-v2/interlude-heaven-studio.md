# Interlude — Concevoir Heaven Studio

Heaven Studio n'est pas un éditeur auquel on ajoute progressivement des boutons. C'est l'atelier dans lequel le développeur peut suivre une idée jusqu'à son exécution, sa preuve, sa mesure et sa livraison.

La spécification fonctionnelle complète est maintenue dans [Heaven Studio — spécification fonctionnelle](../../spec/_heaven_studio_functional_spec.md). Cet interlude en présente les principes et le parcours.

## 1. Une application, plusieurs outils autonomes

Heaven Studio est une application construite avec Hab. Hab reste un framework Web généraliste ; il ne devient pas un IDE. Le Heaven Development Environment (HDE) regroupe les outils qui peuvent être composés dans Studio : éditeur, REPL, preuves, build, debugger, gestion des processus et ressources, profiler, qualité, sécurité et outils réseau.

Les outils doivent rester testables et utilisables indépendamment de l'interface. Studio partage leur contexte et leurs contrats, mais ne réimplémente pas leurs moteurs.

## 2. Le parcours du développeur

Un parcours cohérent ressemble à ceci :

1. ouvrir un workspace et comprendre sa santé ;
2. explorer les modules et leurs dépendances ;
3. éditer avec diagnostics sémantiques ;
4. expérimenter dans le REPL et explorer les types ;
5. remplir les trous et vérifier les preuves ;
6. construire et tester sur une cible donnée ;
7. exécuter puis inspecter les processus, acteurs et événements ;
8. profiler et comparer les dimensions FAST et GREEN ;
9. examiner les capacités, les permissions et la provenance ;
10. réviser puis livrer une modification reproductible.

Le contexte ne doit pas se perdre entre ces étapes : un diagnostic, un résultat de preuve, un profil ou un événement doit retrouver le fichier, le commit, le build et la session qui l'ont produit.

## 3. Cinq zones d'interface

- La barre supérieure identifie le workspace, la révision, la cible et l'état des services.
- La navigation principale ouvre les domaines Code, REPL, Proofs, Build, Debug, Runtime, Network, Profiler, Security, Tests, Hab, LSP/MCP, Git/CI et Docs.
- L'explorateur latéral montre fichiers, modules, symboles et dépendances.
- La zone centrale accueille l'éditeur et les outils.
- Le panneau inférieur rassemble REPL, terminal, tests, preuves, diagnostics, événements et logs.

La disposition est personnalisable, mais le contexte reste partagé. Les panneaux ne doivent pas devenir des iframes isolées qui échangent des messages ad hoc.

## 4. Le navigateur n'est pas l'autorité du système

Le navigateur héberge l'interface Hab et peut exécuter Heaven WASM pour les opérations locales compatibles. Le service natif reste responsable des workspaces natifs, builds, processus OS, ressources hôte, LSP/MCP privilégiés et commandes système.

HTTP(S) transporte les commandes et snapshots ; WSS fournit le flux interactif initial. WebRTC sert aux échanges pair-à-pair spécialisés et WebTransport reste une évolution à mesurer. Les contrats et permissions sont indépendants du transport.

## 5. Voir la réalité, pas une simulation

Un panneau Debugger qui ne reçoit que des logs n'est pas un debugger. Un compteur WASM n'est pas le Process Manager natif. Un bouton PROVE ne démontre rien sans résultat corrélé du checker. Une connexion MCP ne rend pas tous les outils autorisés.

Chaque vue distingue disponible, dégradé, déconnecté, non pris en charge et indisponible. Les mesures indiquent leur portée et leur qualité ; l'absence de mesure n'est jamais affichée comme zéro.

## 6. FAST, GREEN et correction

Le profiler sépare durée/latence (FAST) et consommation de ressources (GREEN). Une optimisation doit être proposée, justifiée, validée sémantiquement, testée et mesurée avant/après. Elle doit être traçable et réversible.

La correction et la sécurité priment sur un gain non reproductible. L'assistant peut expliquer et proposer ; les tests, les preuves et les politiques déterminent ce qui est accepté.

## 7. Livraison progressive

Le shell, le REPL, les preuves, LSP/MCP, build/test, runtime, profiler, sécurité, Hab/River et raisonnement peuvent progresser en parallèle. Ils convergent via des contrats versionnés de workspace, session, job, événement, snapshot et capacité.

La première tranche utile est un parcours vertical réel : ouvrir un projet, éditer, obtenir des diagnostics, construire, tester, exécuter et voir le résultat confirmé. Les outils plus avancés se branchent ensuite sans simuler leur disponibilité.

Consulter la spécification fonctionnelle pour les écrans, contrats, capacités, tests, critères d'acceptation et dépendances détaillés.
