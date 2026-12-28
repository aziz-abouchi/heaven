# Heaven Web IDE — application construite avec Hab

**Statut :** feuille de route et critères d'acceptation. Ce document décrit une application distincte qui consomme le framework Hab. Il ne définit pas Hab et ne prétend pas que l'IDE ou le self-hosting complet sont déjà implémentés.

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

## 4. Jalons H0–H4

### H0 — Protocoles partagés et fiables

- Stabiliser le protocole JSON-RPC/LSP et le service de compilation, versionnés et indépendants de l'interface.
- Parser JSON correctement avec limites de taille, profondeur, durée et nombre de requêtes.
- Gérer URI, versions de documents, changements incrémentaux, fermeture et annulation.
- Convertir correctement les offsets en positions LSP UTF-16 ; couvrir Unicode et frontières invalides.
- Fournir des diagnostics structurés : code stable, sévérité, plage source, cause et aide concrète.
- Tester les entrées malformées, frames tronquées/surdimensionnées, versions obsolètes, requêtes inconnues et annulations.

**Sortie :** client de test capable d'ouvrir plusieurs documents, les modifier indépendamment, demander diagnostics/hover/symboles/complétion, les fermer et récupérer après des requêtes invalides.

 
**État du serveur LSP actuel (2026-12-28) :** le parseur accepte les enveloppes JSON-RPC 2.0, les identifiants entiers ou textuels, les notifications sans identifiant et des trames `Content-Length` bornées à 16 MiB. Les documents ouverts sont conservés indépendamment par URI dans un `DocumentStore` ; les ouvertures dupliquées, versions non croissantes et modifications de documents inconnus sont rejetées sans remplacer le texte courant. `didOpen`, `didChange` et `didClose` sont pris en charge. Les notifications `publishDiagnostics` émises après `didOpen` et `didChange` portent la version exacte du document analysé ; la notification de vidage après `didClose` omet la version puisque le document n'est plus ouvert. Le transport lit stdin par blocs de 4 Kio et conserve les octets excédentaires entre trames, y compris lorsque plusieurs messages arrivent dans une même lecture. Les écritures sont complétées malgré les écritures courtes ; toute absence de progrès ou erreur interrompt l'émission. Une fermeture propre entre deux trames est distinguée d'un en-tête ou corps tronqué ; les longueurs absentes, dupliquées, invalides ou hors budget produisent une erreur de transport explicite. Le `DocumentStore` borne également les ressources : 256 documents ouverts, URI de 4 096 octets maximum, 8 MiB par document et 32 MiB cumulés de texte. Chaque notification `didChange` est limitée à 4 096 entrées `contentChanges`, afin de borner aussi le coût CPU/allocation d'un lot de modifications. Le coût cumulé des copies intermédiaires est également borné à 64 MiB par lot ; un lot dépassant ce budget est rejeté sans modifier le texte ni la version du document. Les ouvertures initiales et éditions incrémentales mettent à jour un compteur agrégé ; un dépassement est rejeté avant validation de la mutation, et les lots restent atomiques. La synchronisation annoncée est incrémentale : le serveur traite chaque entrée de `contentChanges` dans l'ordre, avec édition complète ou par plage UTF-16. Un lot est appliqué transactionnellement et ne modifie ni le texte ni la version si une édition ultérieure échoue. Les positions de hover sont converties de UTF-16 vers les colonnes UTF-8 attendues par Tree-sitter. Les requêtes adressées à une méthode inconnue reçoivent une erreur JSON-RPC `MethodNotFound` (-32601). Les requêtes hover, completion et documentSymbol dont les paramètres obligatoires sont absents ou mal typés reçoivent `InvalidParams` (-32602) ; toutes les méthodes LSP qui adressent un document (didOpen, didChange, didClose, hover, completion et documentSymbol) partagent un validateur de `textDocument.uri` non vide et bornée à 4 096 octets ; hover et completion valident également des coordonnées UTF-16 entières non négatives ; une URI valide mais non ouverte renvoie `null` pour hover et `[]` pour documentSymbol, conformément aux formes de résultat LSP. Les enveloppes JSON mal formées produisent maintenant `ParseError` (-32700) ; les objets qui ne respectent pas la structure JSON-RPC 2.0, les versions incorrectes, les méthodes absentes et les identifiants explicitement invalides produisent `InvalidRequest` (-32600), avec `id: null`. La sortie des trames utilise maintenant une boucle d'écriture complète qui traite les écritures partielles et interrompt proprement la trame en cas d'erreur ou de progression nulle. Le serveur applique maintenant une machine à états explicite : `uninitialized` → `awaiting_initialized` → `initialized` → `shutdown` → `exited`. Une seconde initialisation, les opérations documentaires avant `initialized` et les requêtes hors séquence sont rejetées ; les notifications invalides restent silencieuses. Les méthodes définies comme requêtes (`initialize`, `shutdown`, `hover`, `completion`, `documentSymbol`) ne sont pas exécutées lorsqu'elles arrivent sans identifiant JSON-RPC : elles ne peuvent donc ni déclencher de travail coûteux ni modifier l'état du cycle de vie. `exit` est accepté dans tout état vivant, mais termine avec `ServerExitedWithoutShutdown` s'il arrive avant `shutdown`. La transition vers `shutdown` n'est validée qu'après écriture complète de la réponse. L'annulation LSP, la gestion de `$/progress`, les tests de bout en bout du cycle multi-document et la validation CI sur le HEAD final restent à faire ; ce jalon ne satisfait donc pas encore la sortie H0.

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
