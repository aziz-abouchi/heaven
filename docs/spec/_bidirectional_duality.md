# Bidirectionnalité et dualité dans Heaven

**Date :** 2026-12-27  
**Statut :** contrat architectural transversal proposé ; les mécanismes ci-dessous ont des niveaux d'implémentation distincts. Ce document ne prétend pas qu'une dualité générale est déjà mécanisée.

## 1. Principe

Heaven ne doit pas être conçu comme une chaîne de transformations à sens unique. Ses représentations, interfaces et protocoles doivent expliciter les correspondances dans les deux sens, et les rôles duals lorsqu'une notion possède une dualité sémantique définie.

Deux notions doivent rester distinctes :

- **Bidirectionnalité** : deux transformations ou opérations relient deux représentations ou deux participants. Elles doivent déclarer leurs lois de cohérence, leur fidélité et leurs pertes.
- **Dualité** : une opération ou un rôle est transformé en son dual selon une règle sémantique explicite. Le dual n'est pas nécessairement un inverse, un complément logique, une négation ou une implémentation interchangeable.

Aucune relation de dualité ne doit être inférée à partir d'une simple symétrie de nommage.

## 2. Axes transversaux

| Domaine | Direction / rôle A | Direction / rôle B | Contrat à préserver |
|---|---|---|---|
| Compilation | Heaven → cible | cible → Heaven | sémantique, provenance, fidélité, pertes |
| Interfaces | export / fournisseur | import / consommateur | identité, types, versions, capacités |
| Protocoles | émission / réception | réception / émission | dualité des traces et progression |
| Streams | producteur | consommateur | ownership, ordre, backpressure, fin/erreur |
| Réactivité | source / dépendants | observation / invalidation | cohérence, propagation et absence de boucle non bornée |
| Données et requêtes | écriture / mutation | lecture / observation | isolation, identité et cohérence transactionnelle |
| Preuves | proposition / preuve candidate | vérification / jugement | le vérificateur local reste l'autorité |
| Connaissances | assertion / import | interrogation / révision | provenance, contradiction, incertitude |

Ce tableau fixe des obligations d'analyse, pas des équivalences automatiques. En particulier, réfuter une proposition n'est pas le dual général de la prouver ; une lecture n'est pas toujours l'inverse d'une écriture ; et un consommateur ne peut pas toujours reconstruire le producteur.

## 3. Lois des transformations bidirectionnelles

Chaque paire de transformations doit documenter :

1. les domaines et codomaines exacts ;
2. les préconditions, effets, capacités et ressources ;
3. les métadonnées conservées hors de la représentation cible ;
4. les classes de fidélité `Exact`, `Normalized`, `Partial` ou `Lossy` ;
5. les pertes, nœuds opaques et diagnostics de reconstruction ;
6. les lois de round-trip applicables et les tests correspondants.

Pour un aller-retour source/target, tester séparément :

- `reverse(forward(source)) ≈ normalize(source)` sur le sous-ensemble déclaré ;
- `forward(reverse(target)) ≈ normalize_target(target)` lorsque la reconstruction est définie ;
- la stabilité des régions non modifiées lors d'une édition dans la représentation cible ;
- l'équivalence comportementale sous un modèle d'observation explicite.

Le symbole `≈` doit être défini par domaine : égalité structurelle, équivalence typée, équivalence contextuelle ou équivalence de traces. Il ne signifie jamais égalité octet à octet par défaut.

Les transformations de type lens peuvent utiliser des lois telles que Get-Put, Put-Get et Put-Put uniquement lorsque leurs hypothèses (source de vérité, complément, conflits et mises à jour concurrentes) sont satisfaites. Une transformation partielle ou avec pertes doit exposer ces limites au lieu de prétendre satisfaire des lois impossibles.

## 4. Dualité des protocoles et des effets

Pour un protocole session-typé, le dual d'un endpoint échange les rôles d'émission et de réception, dualise récursivement les continuations et conserve les choix/branches selon les règles du formalisme retenu. La composition n'est valide que si les deux endpoints sont duals et si les traces respectent les invariants de progression.

Cette définition ne doit pas être confondue avec la compilation bidirectionnelle. Un protocole peut être dual sans que ses implémentations soient inverses. Inversement, deux convertisseurs peuvent être bidirectionnels sans former des rôles protocolaires duaux.

Les effets et capacités doivent suivre le même principe de contrat : une opération d'envoi et son opération de réception ne sont pas substituables, mais leur composition doit respecter le protocole, l'ownership du message, les erreurs, les annulations et les budgets.

## 5. Contrats de frontière

Chaque frontière entre composants Heaven, River, Hab ou systèmes externes doit préciser :

- qui initie et qui répond ;
- qui possède chaque ressource avant, pendant et après l'échange ;
- si le transfert est emprunté, copié, partagé ou déplacé ;
- comment les erreurs, annulations, timeouts et fins de flux se propagent dans les deux sens ;
- comment les versions et identités sont négociées ;
- comment les données non fiables sont validées localement ;
- ce qui est observable et ce qui demeure inconnu.

Un transport bidirectionnel ne garantit ni livraison, ni ordre applicatif, ni acquittement. WebRTC doit donc tester séparément émission/réception, fermeture, reconnexion, pertes et échanges entre processus indépendants.

## 6. Applications immédiates

### Compilation et interopérabilité

La spécification normative `_target_native_compilation.md` définit déjà les transformations forward/reverse, leurs métadonnées, fidélités et lois de round-trip. Ce document ajoute la distinction explicite entre bidirectionnalité et dualité ; il ne remplace pas le contrat de compilation.

### WebRTC et réseau

Le contrat commun doit s'appliquer indépendamment du transport : WebRTC DataChannel, TCP signaling, WebTransport/QUIC ou WebSocket. La validation doit couvrir les deux directions avec des identifiants de message, des bornes, des erreurs et des preuves de livraison applicative distinctes de l'acceptation locale par le transport.

### Hab réactif et River

Une source réactive et ses dépendants forment une relation de propagation, pas nécessairement une paire inverse. Les mises à jour et observations doivent être cohérentes, versionnées et testées contre les cycles, les invalidations perdues et les effets de bord. River doit préserver suspension/reprise, annulation et ownership dans les deux sens d'une interaction.

### Types, QTT et preuves

Les informations de type, quantités, effets et provenance doivent survivre aux transformations tant que la représentation cible peut les porter. Lorsqu'elles sont effacées, elles doivent être conservées comme métadonnées vérifiables ou déclarées perdues. Une preuve externe ou un résultat de solveur reste une revendication jusqu'à vérification par le noyau Heaven.

## 7. Plan de réalisation parallèle

1. **Fondation** : attacher types et quantités aux registres MIR ; valider les transformations et leurs invariants.
2. **Langage** : formaliser les règles de dualité des protocoles et les diagnostics d'incompatibilité.
3. **Interopérabilité** : rendre les imports/exports symétriques sur les sous-ensembles déclarés, avec fixtures dans les deux sens.
4. **Réseau** : relier le NativeWebRTC moderne au runtime et valider deux processus Heaven bidirectionnels.
5. **River/Hab** : tester les flux d'événements, les mises à jour réactives, l'annulation et les observations versionnées.
6. **Knowledge/proofs** : relier assertions, requêtes, provenance et vérification sans confondre résultat externe et preuve locale.

Chaque tranche livre code, tests, spécification et documentation pédagogique ensemble. Les tests de round-trip et différentiels sont nécessaires, mais ne remplacent pas les preuves formelles lorsque celles-ci sont requises.

## 8. État et limites

- La compilation bidirectionnelle est déjà une exigence normative documentée dans `_target_native_compilation.md`.
- Le WIT scalaire dispose d'un import/export et de tests round-trip sur son sous-ensemble limité.
- La dualité MPST send/receive est un précédent précis ; elle ne constitue pas encore une dualité générale mécanisée dans Heaven.
- Le codec de signalisation WebRTC est une brique ; l'intégration du NativeWebRTC moderne au runtime et le test multi-processus restent à réaliser.
- Les couches réactives Hab/River et les contrats de type MIR progressent par tranches ; leur cohérence bidirectionnelle complète n'est pas revendiquée.

La règle de sûreté est simple : **aucune direction, aucun dual, aucune perte et aucune équivalence ne sont implicites.**
