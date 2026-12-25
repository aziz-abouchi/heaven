# Audit identité et provenance des messages Swarm

Date : 2026-12-25  
Base auditée : `main` à `c5c2a2bff9eedc60e9490b8bbeaf250c30b288b0`

## Faits observés

- `src/scut/network.zig::listen` reçoit le datagramme UDP avec une adresse source et retourne `IncomingWithAddr { data, sender, len }`.
- `src/runtime/bob_loop.zig` transmet bien `incoming.sender` à `network.handleIncoming` pour le chemin UDP.
- `handleIncoming` reçoit donc `src_addr`, mais le cas HWSM décode la tâche puis ajoute uniquement `SwarmTask` à `swarm_runtime.global_inbox`. La provenance réseau est perdue à cette frontière.
- `SwarmRuntime.broadcastTask` et le worker historique utilisent `origin_port` comme information de routage. Un port n'est pas une identité de nœud : plusieurs hôtes peuvent employer le même port.
- La recherche/mise à jour de `known_peers` dans `handleIncoming` compare également le port seul, ce qui ne distingue pas deux adresses IP utilisant le même port.
- Le chemin de messages de la `MessageQueue` dans `bob_loop` construit une adresse nulle `0.0.0.0:0` au lieu de transporter une adresse source. Ce chemin ne doit pas être confondu avec le chemin UDP qui conserve `IncomingWithAddr.sender`.

## Conséquence

Le codec HWSM v1 garantit la représentation portable du payload, mais ne garantit ni l'identité de l'émetteur ni le routage fiable de la réponse. Le champ `origin_port` ne suffit pas pour corréler une tâche avec un pair dans un réseau multi-hôte.

## Contrat D1 recommandé

Séparer trois concepts :

1. **Identité logique du nœud** : identifiant stable, attribué/validé par le protocole de membership et lié à une session/époque.
2. **Adresse de transport** : adresse source observée par UDP, conservée comme métadonnée d'ingress et non utilisée comme identité durable.
3. **Corrélation de tâche** : identifiant de tâche unique dans un espace de noms de nœud, avec époque/génération afin de rejeter les réponses tardives ou provenant d'une ancienne incarnation.

À court terme, l'ingress doit produire une enveloppe interne possédée, par exemple `ReceivedTask { task, sender_address }`, sans modifier le payload HWSM. Le worker répond à l'adresse observée associée à cette tâche, sous réserve d'une politique anti-spoofing et d'un contrôle de membership. À moyen terme, le protocole doit router par `NodeId` authentifié et résoudre ce NodeId vers une adresse de session active.

Les tâches et résultats doivent transporter une corrélation non ambiguë. Une réponse ne doit jamais être acceptée uniquement parce qu'un port correspond.

## Synchronisation et propriété

La provenance n'est qu'une partie de D1. L'activation du worker reste interdite tant que les files partagées n'ont pas :
- un propriétaire clairement désigné ;
- un contrat SPSC/MPSC explicite ou un verrou ;
- une discipline de transfert/libération des buffers ;
- un cycle de vie start/stop/join ;
- des tests de concurrence, de duplication, de perte et de réponse tardive.

Le démarrage du thread seul ne résout aucun de ces points.

## Tests bloquants

- Deux pairs avec la même valeur de port mais des adresses IP différentes restent distincts.
- L'adresse source UDP est conservée jusqu'au traitement de la tâche et au routage de sa réponse.
- Une réponse d'une mauvaise identité ou d'une ancienne époque est rejetée.
- Une tâche dupliquée n'est pas exécutée deux fois.
- Les buffers sont libérés exactement une fois en succès, erreur et arrêt.
- Tests loopback et deux processus couvrent tâche → exécution → réponse.

## Portée de cet audit

Ce document ne modifie pas HWSM v1 et n'active pas le worker. Il précise les préconditions d'identité, de provenance et de concurrence pour D1. Aucune exécution distribuée bout-en-bout n'est revendiquée.
