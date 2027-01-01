# Heaven Web IDE — application construite avec Hab

**Statut :** feuille de route et critères d'acceptation. Ce document décrit une application distincte qui consomme le framework Hab. Il ne définit pas Hab et ne prétend pas que l'IDE ou le self-hosting complet sont déjà implémentés.

**Spécification fonctionnelle détaillée :** [Heaven Studio — spécification fonctionnelle](./_heaven_studio_functional_spec.md). Elle définit les écrans, interactions, services, capacités, tests, audit de l'interface actuelle et chantiers parallèles. Ce document reste la référence pour la frontière architecturale et les jalons H0–H4.


## 1. Frontière architecturale

- **Heaven** fournit le langage, le compilateur, le runtime, les bibliothèques et les protocoles/outils de base.
- **Hab** est le framework web généraliste de l'écosystème. Il sert à construire des applications web variées, dont l'IDE et les applications d'outillage Heaven. Son cœur ne dépend pas de l'éditeur, du LSP, du terminal, de Git ou du pipeline de compilation.
- **Heaven Web IDE** est une application construite avec Hab. Elle consomme les API et protocoles Heaven pour éditer, compiler, tester et explorer des projets.
- **Debugger, Process Manager, Resources Manager, Profiler et outils de qualité** sont des outils/applications distincts. Ils peuvent être intégrés à l'expérience de développement et partager les mêmes contrats de données, sans devenir des composants obligatoires du framework Hab.

Cette séparation est une exigence d'architecture et de revue : une fonctionnalité propre à l'IDE ou à un outil ne doit pas être déplacée dans Hab simplement parce que l'interface est construite avec Hab.

## 2. Parcours produit

Le Web IDE doit permettre progressivement de :

1. ouvrir un workspace Heaven et explorer modules, dépendances et graphe de build ;
2. éditer les fichiers .hvn avec diagnostics, navigation et refactorings effectivement pris en charge ;
3. lancer compilation et tests via les mêmes services versionnés que CLI/CI ;
4. ouvrir les outils spécialisés (debugger, profiler, gestion des processus et ressources) sur le même projet et les mêmes identifiants d'exécution ;
5. inspecter Core/MIR, preuves/certificats, traces et rapports GREEN/FAST ;
6. contribuer au compilateur Heaven depuis son propre workspace ;
7. à terme, construire le compilateur et les outils nécessaires avec la toolchain Heaven-native, sans Zig.

Le Web IDE ne doit pas réimplémenter la sémantique du compilateur. Il est un client des services de compilation, de langage et d'exécution partagés.

## 3. État de référence et prudence

Le serveur LSP, les prototypes du runtime Hab, les pages IDE existantes, le bootstrap Zig, les outils de tests et le profiler ont des niveaux de maturité différents. Leur présence ne signifie pas que le parcours intégré fonctionne de bout en bout.

Avant chaque jalon, relever les chemins de code et tests sur le commit concerné. Ne jamais présenter :
- un éditeur ou une page statique comme un IDE fonctionnel ;
- un visualiseur de logs comme un debugger ;
- des compteurs partiels comme un Process Manager ou un Resources Manager ;
- des mesures partielles comme un profiler complet ;
- une compilation Heaven pilotée par Zig comme une compilation Heaven-native.

## 4. Incrément effectivement présent — Studio scratch (PR #1053)

Cette section distingue le premier écran Studio utilisable du jalon H1 complet. Elle décrit le contenu de la branche `feat/studio-editor-browser-ux-2026-12-31` au commit `929603e3`; la validation CI de ce commit doit être consultée avant de considérer cet incrément comme livré.

- La route native `/hab/ide` sert une page Studio sans iframe de l'ancien shell.
- L'éditeur est un `textarea` natif superposé à un calque de coloration lexicale. La coloration reconnaît un ensemble explicite de mots-clés, builtins, chaînes, nombres et commentaires ; elle n'est **ni un parseur Heaven, ni une analyse sémantique, ni du LSP**.
- La zone d'édition est redimensionnable verticalement, avec une hauteur minimale et une limite relative au viewport. Le défilement du texte et du calque est synchronisé.
- La position du curseur (ligne/colonne) et le nombre de caractères sont affichés. Ces coordonnées sont locales à l'éditeur et ne constituent pas encore des plages de diagnostic LSP.
- Import local et export du scratch sont des actions explicites du navigateur. L'import exige un UTF-8 valide et limite le fichier à 1 MiB ; les erreurs conservent le contenu courant. Les raccourcis Ctrl/Cmd+O et Ctrl/Cmd+S déclenchent ces mêmes actions.
- Le tampon est local à la page : aucun workspace serveur, stockage persistant, accès implicite au système de fichiers ou upload n'est fourni. L'export télécharge `scratch.hvn`.
- Open, Save, Build, Test, Run et Proof restent désactivés tant que les services natifs correspondants et leurs capacités ne sont pas raccordés. Les panneaux workspace, diagnostics/preuves et runtime affichent explicitement leur indisponibilité.

Le script expose un marqueur `data-studio-ready` après l'initialisation effective de l'éditeur ; le test Chromium attend ce marqueur avant toute interaction, afin d'éviter une course entre la navigation et l'installation des écouteurs. Le smoke test HTTP vérifie les marqueurs de la route et lance le smoke test Playwright Chromium. Celui-ci couvre le rendu, la coloration lexicale, le curseur, le défilement, l'import/export, les fichiers invalides/surdimensionnés, les imports concurrents, les raccourcis et les contrôles désactivés. **Un test source ou HTTP ne remplace pas le résultat Chromium ; le jalon n'est acceptable qu'après réussite du job complet sur le HEAD exact.**

Ce premier incrément rend la surface d'édition testable, mais ne satisfait pas encore la sortie H1 : workspace multi-fichier, diagnostics LSP, navigation, build/test depuis le navigateur et équivalence CLI/CI restent à réaliser.

## 5. Jalons H0–H4

### H0 — Protocoles partagés et fiables

- Stabiliser le protocole JSON-RPC/LSP et le service de compilation, versionnés et indépendants de l'interface.
- Parser JSON correctement avec limites de taille, profondeur, durée et nombre de requêtes.
- Gérer URI, versions de documents, changements incrémentaux, fermeture et annulation.
- Convertir correctement les offsets en positions LSP UTF-16 ; couvrir Unicode et frontières invalides.
- Fournir des diagnostics structurés : code stable, sévérité, plage source, cause et aide concrète.
- Tester les entrées malformées, frames tronquées/surdimensionnées, versions obsolètes, requêtes inconnues et annulations.

**Sortie :** client de test capable d'ouvrir plusieurs documents, les modifier indépendamment, demander diagnostics/hover/symboles/complétion, les fermer et récupérer après des requêtes invalides.

### H1 — Première application Web IDE sur Hab

- Construire le workspace explorer et l'éditeur comme application Hab.
- Connecter l'éditeur au service H0 par une frontière à privilèges limités.
- Fournir diagnostics, navigation, références, symboles et complétion selon les capacités réellement implémentées.
- Exposer build/test via les mêmes services que CLI/CI.
- Présenter les résultats et relier les erreurs à leur emplacement source.
- Gérer annulation, sortie bornée, isolation des processus et permissions explicites du workspace.

**Sortie :** créer, éditer, compiler et tester depuis le navigateur un petit projet Heaven multi-module, avec résultats équivalents aux commandes CLI/CI.

### H2 — Intégration de l'environnement d'outils

- Intégrer le lancement contextuel des applications Debugger, Process Manager, Resources Manager et Profiler.
- Partager les identifiants de projet, build, processus, tâche, acteur et session d'exécution.
- Ajouter documentation, dépendances, graphe de build et vues Core/MIR.
- Brancher QuickCheck, Lawcheck, fuzzing et load testing avec seeds reproductibles et budgets bornés.
- Afficher les rapports GREEN et FAST séparément, avec échantillons bruts et métadonnées d'environnement.
- Présenter provenance, changements de dépendances et preuves de tests avant acceptation d'un patch généré.

**Sortie :** workflow cohérent edit → build → test → debug/profile/inspect → review, sans fusionner les outils spécialisés dans le cœur Hab.

### H3 — Développer Heaven depuis le Web IDE

- Importer le dépôt Heaven et ses profils de build.
- Rendre les étapes de bootstrap et provenance Stage 0/1/2 visibles.
- Utiliser le bootstrap Zig existant comme backend transitoire, explicite et mesuré.
- Faire progresser en parallèle la reconstruction des modules Heaven, le MIR et les backends Heaven-owned avec tests différentiels.
- Lancer depuis l'IDE les suites de régression, propriété, fuzzing et comparaison avec budgets de ressources.
- Relier tout échec au fichier, test, étage du compilateur et reproducer minimisé.

**Sortie :** le Web IDE construit et teste une nouvelle révision du compilateur Heaven depuis ses sources. Zig peut encore être nécessaire au bootstrap à ce stade.

### H4 — Chaîne Heaven-native sans Zig

- Le compilateur Stage 1 construit Stage 2 depuis le même ensemble de sources.
- Vérifier les comparaisons déterministes ou normalisées du fixed point Stage 1/2.
- Exécuter le service de langage, le build driver et les outils requis sur la toolchain Heaven-native.
- Tester une release dans un environnement propre où Zig est absent.
- Garder explicites les adaptateurs OS/ABI et dépendances externes : ne pas les masquer sous une revendication d'indépendance du compilateur.

**Sortie :** éditer Heaven dans le Web IDE, compiler/tester Heaven avec Heaven et reconstruire le compilateur ainsi que les composants nécessaires sans Zig.

## 5. Sécurité et ressources

- Un workspace, ses fichiers, dépendances, logs, diagnostics et patches générés sont des entrées non fiables.
- Ouvrir/indexer un projet ne doit jamais exécuter son code.
- Jobs isolés avec moindre privilège, limites CPU/mémoire/temps/sortie, répertoires temporaires dédiés et politique réseau explicite.
- Actions mutantes et publication soumises à autorisation ; confirmation distincte pour les opérations destructrices.
- Dépendances vérifiées et content-addressed ; signature = provenance, pas preuve d'innocuité.
- Chaque exécution conserve commit, version du compilateur, cible, options, seed, limites, statut et identifiants de corrélation.
- Les états verts de l'interface ne remplacent ni les tests, ni les preuves, ni la validation indépendante.

## 6. Développement en parallèle

La construction du Web IDE ne suspend aucun chantier du langage, du compilateur, du runtime, de River, de Hab ou de la sécurité. Les jalons H0–H4 avancent par lots indépendants et s'intègrent progressivement aux composants disponibles.

Le service de langage/protocole est une interface partagée ; le chemin self-hosting du compilateur est un chantier distinct ; l'application Web IDE est un consommateur Hab. Ils peuvent avancer en parallèle avec des contrats versionnés et des tests de compatibilité. Un blocage dans l'un ne doit pas arrêter les autres.

## 7. Discipline de statut

Rapporter H0–H4 séparément avec commit exact, tests réellement exécutés et limites restantes. Aucun jalon n'est considéré terminé sur la seule base d'une maquette, d'une capture d'écran ou d'une CI qui n'a pas tourné sur le HEAD concerné.
