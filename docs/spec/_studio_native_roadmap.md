# Studio natif Heaven — architecture et plan de livraison

> État vérifié le 2026-12-31 sur `refactor/remove-vessel-runtime`. Ce document distingue les capacités présentes, les prototypes et les travaux à venir. Une page visible n'est pas la preuve qu'un service fonctionne.

## 1. Frontières

- **Heaven** fournit le langage, le compilateur, les types, le runtime et les preuves.
- **Hab** est le framework Web généraliste qui héberge les applications.
- **Studio** est une application Hab native dédiée au développement Heaven.
- **HDE** regroupe les services/outils de développement : LSP, MCP, debugger, gestionnaire de processus et de ressources, profiler.
- Le navigateur ne reçoit jamais une autorité de lancement de processus ou un accès filesystem privilégié. Les opérations sensibles passent par des services natifs qui vérifient les capacités.

## 2. État présent

| Surface | État observé | Limite explicite |
|---|---|---|
| `/hab`, `/hab/ide` | Servies par `core/http_server.hvn` | IDE = éditeur scratch ; pas de projet persistant |
| Éditeur | Coloration Heaven, scroll vertical et horizontal synchronisé, raccourcis Ctrl/Cmd+O (import local) et Ctrl/Cmd+S (export scratch), position curseur ligne/colonne, état de modification local recalculé par rapport au dernier import/export (retour au contenu de référence = état propre), import/export local UTF-8 strict (1 Mio max), imports asynchrones protégés contre les fins de lecture hors ordre (la dernière sélection gagne) | Pas encore de DocumentStore/workspace ; les fichiers importés/exportés restent sous le contrôle explicite du navigateur |
| `/hab/repl` | Page native de présentation | Pas encore de session REPL persistante |
| `/hab/dashboard` | Page native de présentation | Pas de métriques synthétiques ni de backend de monitoring |
| `/hab/docs` | Route de documentation | Ne vaut pas intégration LSP |
| HTTP | Serveur natif `heaven --http-serve` | Durcissement framing/limites et cycle de vie à compléter |
| VESSEL | Aucun chemin `vessel` dans l'arbre de la branche | PR #1014 doit encore passer la CI et être intégrée à `main` |

Les routes, les réponses 404, l'asset CSS explicitement allowlisté et les tentatives de traversal ont des tests HTTP ; le smoke Playwright couvre le parcours Studio, l'import UTF-8, le rejet des entrées invalides/surdimensionnées et l'export. Les workflows de la PR doivent être verts sur le HEAD exact avant fusion.

### I/O local provisoire de l'éditeur

`Import local` et `Export scratch` sont des opérations du navigateur uniquement : sélection explicite d'un fichier texte, décodage UTF-8 fatal, plafond de 1 Mio vérifié avant et après lecture, puis téléchargement de `scratch.hvn`. Aucun octet n'est envoyé au serveur et aucune persistance implicite n'est promise. Ces commandes ne remplacent ni Open/Save natifs, ni un workspace Heaven ; elles restent séparées de ces actions et ne créent aucune capacité serveur.

## 3. Architecture cible

```text
Browser (untrusted UI)
    | HTTP / JSON, bounded and validated
Hab native HTTP server
    | authenticated session + opaque capabilities
Studio application services
    +-- Workspace / DocumentStore
    +-- Job service (build, test, run, proof)
    +-- REPL session manager
    +-- Diagnostics / LSP
    +-- HDE adapters (MCP, debugger, process/resource manager, profiler)
    |
Heaven compiler / MIR / runtime / proof engine
```

Le navigateur exprime une intention ; le service natif décide si l'opération est autorisée. Les capacités sont créées et détenues côté hôte, opaques pour le client, limitées à une session, une racine et un ensemble d'opérations. Une chaîne de chemin fournie par le navigateur ne constitue jamais une autorisation.

## 4. Séquence de livraison et critères de sortie

### S0 — Retrait VESSEL et source Web unique
- Retirer le démarrage legacy, le bridge, les routes/assets/pages et les tests devenus sans objet.
- Garder les références d'archive uniquement dans les documents explicitement historiques.
- N'avoir qu'un serveur Web actif : `core/http_server.hvn` via `heaven --http-serve`.
- Gate : aucun fichier ni symbole exécutable VESSEL dans l'arbre ; recherche de références actives nettoyée ; tests HTTP/browser et CI verts ; PR intégrée à `main`.

### S1 — Transport HTTP sûr
- Lire les requêtes avec une limite totale et un délai d'inactivité ; rejeter les lignes/header malformés, versions non supportées, doublons ambigus de Content-Length et combinaisons Transfer-Encoding/Content-Length ambiguës.
- Définir les méthodes, tailles d'en-têtes/corps, nombre de headers, fermeture et erreurs de façon déterministe.
- Ne pas parser le corps à partir d'une lecture TCP supposée complète : gérer lectures partielles et EOF.
- Gate : tests unitaires parser/framing, tests socket adversariaux (troncature, fragmentation, surlongueur, ambiguïté), absence de fuite et réponse 4xx/close prévisible.

### S2 — Workspace en lecture, confiné par capacités
- Définir une racine workspace accordée par l'hôte ; aucun chemin arbitraire du client.
- Résoudre les chemins sans suivre de symlink hors racine ; traiter les courses TOCTOU au niveau des primitives hôte, pas avec un simple préfixe de chaîne.
- Borne stricte des fichiers et réponses ; erreurs typées ; révocation et propriété de session.
- Gate : traversal encodé, séparateurs alternatifs, symlinks, liens cassés, fichiers spéciaux, course et révocation testés.

### S3 — Édition et persistance
- DocumentStore versionné, identifiants opaques, lecture/écriture atomique, version attendue obligatoire pour éviter l'écrasement silencieux.
- Sauvegarde temporaire + remplacement atomique ; quotas, taille, encodage et journal d'audit.
- Gate : tests concurrence/stale-write, crash-safety, limites et absence d'accès inter-workspace.

### S4 — Jobs Build/Test/Run/Proof
- Un service natif partagé par Studio, CLI et CI ; file bornée, limites CPU/mémoire/temps, sortie bornée et séquencée.
- Annulation uniquement si le processus et ses descendants peuvent être arrêtés et récoltés proprement.
- Gate : isolation, saturation, reconnexion/resynchronisation, annulation, nettoyage des processus et correspondance aux résultats CLI.

### S5 — REPL type-driven
- Sessions isolées et persistantes, alimentées par le même noyau Heaven ; commandes, valeurs, types, holes et diagnostics structurés.
- Séparer suggestion, évaluation et preuve vérifiée ; aucune preuve affichée comme valide avant vérification du noyau.
- Gate : tests de sessions concurrentes, reset, quotas, capacités et cohérence CLI/Studio.

### S6 — LSP et HDE progressifs
- LSP : JSON-RPC borné, DocumentStore partagé, diagnostics avec plages, codes, cause, explication et correction.
- MCP : registre d'outils explicite, schémas validés, autorisations minimales et audit ; démarrage à la demande.
- Debugger, Process Manager, Resources Manager et Profiler ne s'activent qu'avec des sources de données et contrôles natifs réels.
- Gate : contrats d'API, permissions par outil, tests d'intégration et E2E ; aucun faux état ou métrique inventée.

### S7 — Qualité produit
- Navigation clavier, accessibilité, CSP, protection XSS/CSRF, gestion de session, erreurs actionnables et budgets de ressources.
- Tests navigateur reproductibles sur parcours réels ; documentation et illustrations générées depuis des contrats vérifiés.

## 5. Règles non négociables

1. **Pas de capability = pas d'accès.** Ne pas déduire une autorisation d'un chemin, d'un identifiant client ou d'une URL.
2. **Pas de faux backend.** Un bouton reste absent/désactivé tant que son endpoint, son autorisation et son E2E ne sont pas livrés.
3. **Pas de double serveur.** Le runtime VESSEL ne doit pas être réintroduit comme fallback.
4. **Pas de promesse non mesurée.** Mémoire, CPU, énergie, latence et limites sont mesurés ; les objectifs ne sont pas des résultats.
5. **Un contrat, plusieurs clients.** CLI, CI et Studio partagent les mêmes services et sémantiques.
6. **Docs synchronisées.** Chaque changement d'API met à jour spec, tests, guide utilisateur et schéma/illustration concernés.

## 6. Risques à traiter avant workspace public

- `fs_read_public` et les scopes de capacités existants ne prouvent pas à eux seuls un confinement filesystem contre symlinks et TOCTOU.
- Le parseur HTTP actuel est minimal ; les headers ne sont pas encore un contrat complet de framing.
- Le serveur ne doit pas supposer qu'un seul `net_read` retourne une requête entière.
- Les sessions, quotas, limites de corps, timeouts, logs et arrêt des jobs doivent être définis avant d'exposer des opérations d'écriture ou d'exécution.

## 7. Références de suivi

- [PR #1014 — retrait VESSEL et consolidation du serveur natif](https://github.com/aziz-abouchi/heaven/pull/1014)
- [Plan HTTP fullstack historique](./_http_fullstack_plan.md) — archive de transition, ne pas reprendre ses étapes supersédées.
- [Architecture de la suite Web](./_web_suite_architecture.md)
- [Contrat de diagnostics](./_diagnostics_contract.md)
