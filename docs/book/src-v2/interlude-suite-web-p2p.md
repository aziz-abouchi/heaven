# Interlude — Suite Web, HDE et confiance distribuée

Heaven ne doit pas devenir un serveur opaque auquel on colle une interface. Sa suite Web doit rendre ses capacités natives visibles, pilotables et vérifiables, tout en gardant une frontière nette entre le navigateur, le framework Hab et le runtime natif.

Cet interlude présente le modèle architectural et les garanties recherchées. Les éléments marqués comme objectifs ou chantiers ne sont pas nécessairement livrés.

## 1. Trois rôles, une suite

- **Heaven** détient l'autorité sur le compilateur, les exécutions, les processus OS, les ressources, les sessions et les outils natifs.
- **Hab** est le framework Web généraliste : il fournit les abstractions d'interface réutilisables, pas la logique métier de l'IDE.
- **Heaven Studio** est une application construite avec Hab. Elle assemble édition, build, tests, exécution, Git, diagnostics, raisonnement et observabilité.

Le navigateur fournit les APIs de présentation et de stockage local. Le module Heaven WASM peut exécuter des calculs locaux compatibles, mais ne peut pas prétendre posséder un PID natif, un processus distant ou un état de workspace qu'il n'a pas reçu du service.

Cette distinction permet à Studio de fonctionner en mode mono-nœud, sans cluster ni distribution OTP.

## 2. Qui fait quoi ?

```text
Navigateur
  Hab UI ── Studio
     ├── APIs Web
     └── Heaven WASM (calcul local)
              │
              │ HTTP(S) + événements WSS
              ▼
Runtime natif Heaven
  ├── Workspaces / Git
  ├── Build / tests / Run / Debug
  ├── Processus OS / acteurs / tâches
  ├── LSP / MCP internes
  ├── HDE (snapshots, deltas, métriques)
  └── moteurs de raisonnement
```

Le navigateur affiche des états confirmés. Une requête envoyée n'est pas une opération réussie : le service doit rapporter son acceptation, son exécution et son résultat.

## 3. Contrats avant transports

Les contrats sont versionnés et indépendants du transport. Une commande possède un identifiant de requête, un workspace et une session lorsqu'ils sont applicables. Un travail long reçoit un identifiant de job. Les événements possèdent une séquence monotone et des références de corrélation.

HTTP(S) convient aux commandes, snapshots et artefacts. WSS est le premier choix pour les diagnostics, journaux et événements HDE. WebTransport reste une option à mesurer ; WebRTC sert aux échanges P2P spécialisés. Aucun de ces transports n'est une preuve d'identité.

Un client qui détecte un trou dans la séquence d'événements recharge un snapshot cohérent, puis reprend les deltas depuis son curseur. Il ne reconstitue pas l'état par supposition.

## 4. Voir le runtime réel

HDE doit relier Workspace, Build, Run, Process, PID OS, Actor, Task, DebugSession et Trace. Les identifiants ne sont pas interchangeables : un PID n'est pas un ActorId, un Expr.Id n'est pas un KnowledgeId.

Les métriques indiquent toujours leur unité, leur périmètre, leur source et leur méthode. « Non disponible » n'est jamais égal à zéro. Un processus qui a terminé avant le prochain échantillon doit pouvoir fournir des mesures de fin d'exécution lorsque la plateforme le permet.

## 5. Les outils internes comme premier terrain d'intégration

Avant d'ajouter des services externes, Studio doit consommer les propres serveurs LSP et MCP de Heaven. C'est du dogfooding : un même workspace, de vraies sessions, des diagnostics réels, des outils soumis à des capacités, et des tests hermétiques.

LSP et MCP conservent leurs protocoles respectifs. Le transport navigateur ne doit pas contourner les permissions définies par le service natif.

## 6. Raisonnement symbolique et IA

La suite doit rendre inspectables les forces natives de Heaven :

- Ontologie et KnowledgeStore ;
- CAS et E-Graph ;
- miniKanren ;
- Prolog ;
- orchestrateur et provenance des résultats.

Ces moteurs gardent leurs sémantiques propres. Une équivalence dans un E-Graph n'est pas automatiquement une preuve vérifiée. Un résultat Prolog ou miniKanren reste borné par les capacités réellement implémentées. Un certificat externe déclaré ne devient pas une preuve locale.

L'assistant LLM ne remplace pas ces moteurs : il propose et orchestre. Les moteurs déterministes raisonnent ; un vérificateur indépendant décide de ce qui est effectivement démontré. La décision D10 maintient l'orchestration dans Heaven et l'inférence derrière une FFI initiale, après le jalon prévu.

## 7. P2P : connexion ne signifie pas confiance

Un PeerId est un identifiant, pas un certificat. Le signaling permet de trouver et joindre un pair, mais ne prouve ni son identité ni son adhésion au domaine.

Un domaine P2P doit séparer :

1. identité cryptographique et preuve de possession de clé ;
2. credential d'adhésion signé par une racine de confiance ;
3. autorisation par capacités ;
4. confiance dans les résultats, avec vérification indépendante ;
5. disponibilité, quotas et isolation des pairs défaillants.

Le fingerprint du canal WebRTC doit être lié à l'identité authentifiée. Les artifacts, preuves et E-Graphs reçus restent non fiables jusqu'à validation. Les limites CPU, mémoire, taille, temps et débit s'appliquent même aux pairs membres.

## 8. Quatre couches distribuées à ne pas confondre

| Couche | Fonction |
|---|---|
| Transport P2P | Établir un canal entre pairs |
| Fédération | Gérer membership, racines de confiance et politiques |
| Jobs distants | Soumettre explicitement un calcul et vérifier son résultat |
| Distribution OTP | Définir adresses d'acteurs, supervision et sémantique de livraison |

La distribution OTP est différée par D15. Un transport P2P ne fournit pas à lui seul des mailboxes globales, de la mémoire partagée ou une livraison exactly-once.

## 9. Sécurité du serveur Web

Loopback reste le défaut. Toute exposition LAN ou distante est explicite et exige authentification, autorisation par workspace/session, contrôle Host/Origin, limites et audit. Les assets et fichiers sont confinés à une racine canonique, sans se fier à un simple préfixe de chaîne.

## 10. Comment lire l'état du projet

Les spécifications, issues, audits et implémentations sont des choses différentes. Pour chaque fonctionnalité, demander :

- Existe-t-elle dans le code actif ?
- Est-elle testée sur le chemin réel ?
- Est-elle supportée sur la cible considérée ?
- La sécurité et les limites sont-elles vérifiées ?
- La documentation indique-t-elle ses limites ?

La roadmap peut être ambitieuse ; les affirmations de disponibilité doivent rester vérifiables.

### Pour aller plus loin

- [Spécification complète de la suite Web](../../spec/_web_suite_architecture.md)
- [Sécurité Zero Trust P2P](../../spec/_p2p_zero_trust.md)
- [Hab et Heaven Web](25-hab.md)
- [Réseau](24-reseau.md)
- [Knowledge et ontologie](../../spec/_ontology.md)
- [CAS et E-Graph](../../transform.md) et [moteurs logiques](../../spec/_logic.md)
- [Décisions architecturales](../../spec/_decisions.md)
