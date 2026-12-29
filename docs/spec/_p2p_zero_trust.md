# Sécurité Zero Trust des domaines P2P Heaven

**Statut :** architecture de sécurité et audit initial du code au 2026-12-29. Les exigences ci-dessous ne signifient pas que l'authentification cryptographique de production est déjà implémentée.

## 1. Modèle de menace

Un domaine P2P doit considérer qu'un pair connecté peut être :

- inconnu, mal configuré ou appartenir à un autre domaine ;
- compromis après son enrôlement ;
- malveillant dès l'origine ;
- rejoué, usurpé ou utilisé via un relais ;
- indisponible, lent, partitionné ou saturé ;
- honnête mais exécutant une version incompatible ou défectueuse.

Le rendez-vous/signaling, le transport chiffré et la connaissance d'un PeerId ne sont pas des preuves de légitimité.

## 2. Cinq dimensions indépendantes

1. **Identité** : quelle clé contrôle ce pair ?
2. **Adhésion** : quelle autorité du domaine l'a enrôlé, avec quelle durée et quel statut ?
3. **Autorisation** : quelles opérations précises sont permises ?
4. **Confiance / preuve** : quelles sorties ont été validées indépendamment ?
5. **Disponibilité** : quelles ressources peut-il consommer et comment survivre à sa défaillance ?

Aucune dimension ne doit être déduite automatiquement d'une autre. Une identité valide n'est pas une autorisation globale ; un pair autorisé n'est pas nécessairement fiable pour ses résultats.

## 3. Identité cryptographique

- Générer une identité à partir d'une clé privée créée par un fournisseur cryptographique éprouvé.
- Dériver un identifiant stable de l'empreinte de la clé publique selon une règle canonique versionnée.
- Prouver la possession de la clé privée par signature d'un challenge frais et du transcript complet.
- Lier le challenge au domaine, aux deux identités, aux nonces, versions, capacités négociées et contexte de session.
- Refuser les nonces réutilisés, les signatures invalides, les algorithmes inconnus et les downgrades.
- Séparer clé d'identité du nœud, clés d'autorité de domaine et secrets de session.
- Prévoir rotation, révocation, expiration, récupération et audit sans journaliser les secrets.

Aucune cryptographie maison. L'API Heaven doit isoler le fournisseur (random sécurisé, génération/import de clés, signature/vérification, fingerprint, comparaison constante et effacement best-effort). TLS chiffre le transport ; il ne remplace pas l'identité applicative.

Les cibles sans fournisseur disponible doivent échouer explicitement ou annoncer la capacité absente. Aucun secret factice, signature no-op ou fallback silencieux en production. Le navigateur WASM ne doit pas recevoir la clé privée d'administration du domaine.

## 4. Adhésion à un domaine

Le domaine possède une ou plusieurs racines de confiance explicites : propriétaire, administrateurs, ou autorités fédérées selon une politique documentée. Le pair présente un credential signé qui contient au minimum :

- identifiant de domaine et identité/empreinte du nœud ;
- version du credential et algorithme ;
- rôles et capacités autorisés ;
- date d'émission et expiration ;
- identifiant de révocation ou numéro de série ;
- contraintes éventuelles de cible, version et environnement.

La politique d'enrôlement doit gérer invitations, approbation, refus, suspension, révocation, rotation et renouvellement. Le signaling n'est pas une autorité de membership.

## 5. Handshake et transport

Avant toute publication dans la découverte :

1. négocier une version commune sans downgrade ;
2. échanger les identités et credentials ;
3. émettre et vérifier des challenges frais ;
4. vérifier la signature du transcript et la possession de clé ;
5. vérifier l'adhésion, l'expiration, la révocation et les capacités ;
6. établir une session liée à l'identité authentifiée ;
7. seulement ensuite publier le pair et ses capacités.

Le fingerprint DTLS/WebRTC doit être lié à l'identité applicative vérifiée. Un serveur de signaling ou un relais peut acheminer des messages sans devenir l'identité de l'émetteur. Une reconnexion ne peut pas évincer une session existante sur la seule présentation d'un PeerId ; le remplacement exige un nouvel handshake valide et une politique anti-takeover.

## 6. Autorisation par capacités

Appliquer le moindre privilège, par exemple :

- `cluster:join`, `cluster:discover` ;
- `artifact:fetch`, `artifact:publish` ;
- `job:submit`, `job:execute` ;
- `egraph:read`, `egraph:rewrite` ;
- `proof:submit`, `proof:verify`.

Chaque opération vérifie domaine, identité, capacité, ressource, budget, expiration et contexte. Une capacité de lecture ne donne pas droit à exécuter un job. Les droits d'administration restent séparés et révocables.

## 7. Pairs malveillants ou compromis

Tout contenu reçu est non fiable : messages, SDP/ICE, artifacts, traces, snapshots, faits ontologiques, termes logiques, E-Graphs, résultats de calcul et certificats.

- Parsers incrémentaux bornés, tailles maximales et validation canonique.
- Quotas par connexion, IP avant authentification, identité après authentification, domaine et type de ressource.
- Limites CPU/mémoire/temps, profondeur, cardinalité, débit, files et taille des sorties.
- Annulation, backpressure, circuit breakers, isolation des workers et fermeture propre.
- Artifacts signés/hachés et vérifiés avant publication/consommation.
- Proofs vérifiées localement par un checker de confiance ; ne jamais faire confiance à un champ `certified` envoyé par un pair.
- E-Graph et CAS distants traités comme propositions de réécriture, jamais comme preuve formelle par eux-mêmes.
- Jobs distants isolés et explicitement soumis ; résultat associé au job, au binaire, à l'entrée, à l'environnement et à la version du nœud.

Majorité, réputation ou consensus de pairs ne remplacent pas une preuve de correction.

## 8. Transport, fédération, jobs et OTP

Ces couches ont des contrats distincts :

| Couche | Promesse possible | Ce qu'elle ne promet pas |
|---|---|---|
| Transport P2P | canal entre pairs authentifiés | confiance globale ou exécution distribuée |
| Fédération | adhésion et politique de domaine | partage implicite de toutes les ressources |
| Jobs distants | soumission explicite, isolation, résultat corrélé et vérifié | transparence d'appel local |
| Distribution OTP | acteurs/adresses, supervision, livraison et panne distribuées | disponible avant conception et implémentation dédiées |

La décision D15 reporte OTP complet et distribution après auto-hébergement. Ne pas exposer d'adresses d'acteurs distants, de mailboxes globales ou d'exactly-once avant une sémantique complète de partition, retry, doublons, ordre, idempotence, leases, cancellation et résultats partiels.

## 9. Observabilité et réponse aux incidents

Le Studio/HDE doit rendre visibles :

- identité et empreinte publique, domaine, credential et expiration ;
- état handshake, transport, version négociée et fingerprint lié ;
- capacités accordées/refusées et origine de la politique ;
- quotas, saturation, erreurs, révocations et alertes ;
- jobs distants, provenance des artifacts et statut de vérification ;
- historique d'audit sans secrets.

Les états doivent distinguer non authentifié, authentifié, membre, autorisé, suspendu, révoqué, limité, suspect et indisponible. Ne pas utiliser un badge « trusted » qui masquerait ces dimensions.

## 10. Audit initial du code (commit 0e0c79b)

Les fichiers actifs examinés incluaient :

- `src/runtime/signaling/protocol.zig` : l'inscription accepte un PeerId de 32 caractères hexadécimaux, sans clé publique, signature ou challenge.
- `src/runtime/signaling/session_handler.zig` : l'inscription mène directement à `registered` et à la liste des pairs.
- `src/runtime/signaling/server.zig` / `registry.zig` : une nouvelle session portant le même PeerId peut remplacer l'ancienne.
- `src/runtime/signaling/tcp_server.zig` : boucle d'acceptation sans plafond global explicite de workers/connexions dans le chemin audité.
- `src/platform/tls.zig` : opérations TLS connect/read/write/close, pas d'API d'identité, de signature ou de vérification de credential.
- Stubs cryptographiques/plateformes : les capacités varient ; aucune identité factice ne doit être introduite pour masquer une cible non supportée.

Cet audit est un instantané au SHA indiqué ; chaque correction doit mettre à jour cette section et les tests.

## 11. Tests d'acceptation adversariaux

- PeerId arbitraire, usurpation, signature invalide, challenge expiré/réutilisé.
- Credential d'un autre domaine, expiré, révoqué, rôle excessif, downgrade.
- Tentative de takeover d'une session active et reconnexion concurrente.
- Fingerprint DTLS non lié à l'identité ; relais/signaling malveillant.
- Traversal de parser, tailles excessives, floods de connexions et saturation workers.
- RNG, stockage de clé et fournisseur cryptographique indisponibles.
- Résultat de job/artifact modifié, preuve fausse, E-Graph malformé.
- Révocation pendant une session, rotation de clé et récupération.
- Build/tests cross-target avec capacités déclarées exactement.

## 12. Suivi

- #706 : Zero Trust, identité, membership, autorisation et pairs compromis.
- #707 : handshake signaling et admission bornée.
- #708 : frontière fournisseur cryptographique.
- #709 : transport, fédération, jobs distants et distribution OTP.
- #710 : exposition du service HTTP Studio, distincte de l'identité P2P.
- #705 : architecture native/WASM et contrats de transport.

## 13. Documents associés

- [Architecture de la suite Web](./_web_suite_architecture.md)
- [Décisions architecturales](./_decisions.md)
- [Sécurité du workspace Studio](./_heaven_web_ide.md)
- [Contrat d'évidence de raisonnement](./_reasoning_evidence.md)


## 14. Modèle opérationnel des rôles et capacités

Les rôles sont des ensembles de politiques, pas des niveaux de confiance. Ils n'accordent aucun droit implicite par leur nom. La politique effective reste une intersection entre rôle, capacité, domaine, ressource, opération, budget, durée et contexte.

| Rôle | Droits typiques | Interdictions par défaut |
|---|---|---|
| Owner / root authority | bootstrap du domaine, récupération et rotation des racines | clé en ligne permanente ; exécution de jobs ordinaires |
| Security administrator | enrôlement, suspension, révocation, rotation des identités de nœuds | exécution arbitraire ; modification silencieuse des preuves |
| Operator | santé, audit opérationnel, drain et gestion de capacité | émission de credentials ; modification des racines de confiance |
| Worker | exécution d'un job explicitement attribué, sur ressources et durée bornées | découverte globale, publication arbitraire, administration, accès filesystem hors sandbox |
| Relay / rendezvous | acheminement de discovery et paquets autorisés | admission, modification d'identité d'origine, lecture du contenu protégé de bout en bout |
| Artifact publisher | publication dans un namespace et format autorisés | exécution automatique, marquage trusted/certified, écrasement d'artefacts immuables |
| Verifier | exécution d'un checker identifié sur entrée figée | auto-certification, émission de credentials, modification de la preuve soumise |
| Observer / auditor | lecture de métadonnées et journaux explicitement autorisés | mutation, exécution, accès aux secrets et clés privées |

Les rôles peuvent être composés uniquement par une politique explicite. Les actions à fort impact (rotation d'une racine, révocation massive, réduction des contrôles, délégation d'autorité) doivent prévoir séparation des tâches ou double approbation lorsque le domaine le permet. Le mécanisme de récupération d'urgence est distinct, temporaire, fortement audité et ne devient jamais un rôle permanent.

### 14.1 Autorisation effective

Chaque message de commande est autorisé côté destinataire : identité authentifiée, credential valide, domaine, capability exacte, cible, ressource, version de politique, budget et échéance. Une validation UI ou une déclaration du pair émetteur ne suffit pas. Les jobs longs sont réévalués au renouvellement du lease et avant publication du résultat. La révocation bloque les nouvelles opérations et déclenche l'annulation ou le drain des opérations actives selon une borne documentée.

## 15. Enveloppe des messages et anti-rejeu

Tout message P2P applicatif utilise une enveloppe canonique versionnée. Le contrat devra lier cryptographiquement, selon le type de message :

- domaine et version du protocole / schéma ;
- identité émetteur, audience destinataire et session authentifiée ;
- numéro de série du credential et epoch de politique ;
- type de message, identifiants de corrélation requête/job ;
- séquence monotone, nonce frais, échéance et taille maximale ;
- digest du payload canonique et, si nécessaire, signature d'origine.

Le format canonique et la séparation de domaines doivent être définis avant de signer ou hacher. Ne pas signer une sérialisation JSON ambiguë. Le transport chiffré protège le canal ; les messages persistés, relayés ou vérifiables indépendamment peuvent nécessiter une signature d'origine en plus du MAC de session. Cette exigence dépend du type de message et doit être explicite. Les clés d'identité, d'autorité de domaine et de session restent séparées. Les algorithmes concrets dépendent de la revue du fournisseur #708 : aucune cryptographie maison, aucun downgrade silencieux, aucune négociation non bornée.

## 16. Menaces réseau et confinement

Le modèle adversarial doit inclure Sybil, eclipse/isolation de découverte, empoisonnement du routage, substitution de relais, équivocation, rejeu, downgrade, vol de credentials, pair membre malveillant, worker compromis, substitution d'artefact, faux résultat, déni de service, partition et dérive d'horloge. Les limites s'appliquent avant authentification (IP, connexions, workers globaux) et après authentification (identité, rôle, domaine, type d'opération). Aucun pair ne doit monopoliser les slots de workers, la découverte, le stockage ou les vérificateurs. Les deadlines utilisent une horloge monotone locale ; l'horloge distante est une donnée non fiable. En cas d'incertitude sur la fraîcheur de révocation/politique, les mutations sensibles échouent fermées ; un mode dégradé read-only doit être explicite.

## 17. Réponse aux incidents

Les runbooks doivent couvrir au minimum : nœud compromis, clé d'identité volée, clé d'autorité compromise, relais malveillant, artefact corrompu, faux résultat de job, flood de connexions et exposition accidentelle de politique. Séquence de référence : préserver les éléments d'audit ; isoler/quarantainer la session et le nœud ; révoquer credential et capacités ; renouveler les clés de session et, si nécessaire, les clés du domaine ; arrêter ou drainer leases/jobs ; invalider les artefacts et résultats concernés ; restaurer depuis un snapshot vérifié ; ré-enrôler par un chemin de confiance ; documenter l'impact et la remédiation. La récupération ne doit jamais s'appuyer uniquement sur la réputation ou un vote majoritaire. Le mode break-glass est limité dans le temps, approuvé et audité.

## 18. Contrat de visibilité Studio/HDE

Pour chaque pair, présenter séparément identité/empreinte, adhésion, rôle, capacités effectives, expiration et fraîcheur de révocation, session/transport lié, epoch de politique, quotas, jobs/leases, état de vérification, refus récents et provenance d'audit. Distinguer non authentifié, authentifié, membre, autorisé, limité, suspect, quarantainé, révoqué et indisponible. Ne jamais agréger ces états dans un booléen « trusted » et ne jamais exposer de clé privée ou secret.

Voir #713 pour la matrice détaillée, les tests adversariaux et les procédures opérationnelles.


## 19. Exposition du signaling TCP : audit complémentaire

Un audit complémentaire de `main` au 2026-12-29 a relevé un risque distinct de l'authentification applicative des pairs :

- `src/runtime/signaling/tcp_server.zig` construit actuellement son listener sur `0.0.0.0`, donc toutes les interfaces IPv4 ; aucun choix explicite loopback/LAN/public n'apparaît dans ce chemin.
- Les sockets acceptés sont traités par `src/runtime/signaling/connection_worker.zig` avec le lecteur/écrivain TCP standard.
- `src/platform/tls.zig` expose le chemin TLS client audité, pas un listener TLS serveur/accept avec certificat.

Ce constat ne prouve pas l'absence de toute protection au niveau réseau de l'environnement de déploiement, mais le code audité ne fournit pas lui-même un transport signaling serveur chiffré et authentifié. Il faut donc distinguer : (a) TLS client↔serveur de rendez-vous, (b) identité/membership du pair Heaven, (c) sécurité de bout en bout entre pairs. Aucun de ces niveaux ne remplace les autres.

Exigences : loopback par défaut ; exposition LAN/publique sur adresse choisie et opt-in explicite ; transport serveur authentifié et chiffré ou tunnel sécurisé documenté ; refus d'exposition distante en plaintext ; rotation/permissions des certificats ; diagnostics de portée réseau sans secrets. Les plateformes sans transport sûr doivent échouer fermées pour l'exposition distante. Voir #714, distinct de la politique HTTP Studio #710.


## 20. Ressources pré-authentification et clients lents

L'audit du chemin actif de signaling révèle aussi un risque DoS avant admission :

- `tcp_server.zig` accepte puis crée un Worker sans plafond global configuré visible dans le chemin audité.
- `connection_worker.zig` crée une session logique et démarre un thread writer par socket avant toute authentification/inscription.
- `tcp_reader.zig` répète `WouldBlock` avec une courte pause, sans deadline d'inactivité, d'authentification ou de complétion de trame visible.
- La limite de 1 MiB par trame ne borne pas la consommation agrégée si les connexions sont illimitées.

Exigences : plafond global avant allocation de Worker/Session/file/thread ; pool borné ou comptabilisation de tous les threads ; budgets séparés pré-authentifié/authentifié ; deadlines d'inscription, d'inactivité et de trame partielle ; seuil de progression ; quotas mémoire/parser/files/handshakes agrégés ; limitation source avant identité et quotas identité/domaine/rôle après ; fermeture déterministe en surcharge ; annulation et drainage à l'arrêt. Un pair non authentifié ne doit déclencher ni fanout de peer list ni routage.

Tests adversariaux : connexions au-delà du plafond, clients silencieux, headers/payloads lents, trames incomplètes, clients qui ne lisent pas, floods concurrents, panne d'allocateur, arrêt sous charge, récupération complète des ressources et équité des pairs légitimes. Voir #715 ; #707 conserve la responsabilité du handshake et de l'admission authentifiée.

## 21. Audit des chemins actifs et limites

Au 2026-12-29, les sources actives examinées montrent que le serveur vérifie déjà qu'un message routé annonce le PeerId associé à sa session (`SenderMismatch`), et que les trames et files possèdent des plafonds individuels. Ces protections sont utiles, mais ne compensent ni l'inscription sans authentification, ni l'absence de limite globale pré-authentification, ni le listener ouvert à toutes les interfaces, ni le transport serveur TLS absent du wrapper audité. Les tests existants de remplacement de session valident le comportement fonctionnel actuel, pas sa sûreté : le takeover doit devenir conditionné à un handshake frais et valide (#707).


## 22. Laboratoire adversarial déterministe

Les scénarios de sécurité multi-nœuds ne doivent pas dépendre de pairs publics ni de sleeps réels fragiles. Le laboratoire #716 prévoit des nœuds virtuels isolés, un scheduler déterministe, une horloge monotone virtuelle, des liens simulant latence/perte/duplication/réordonnancement/partition/reconnexion, des pairs adversariaux configurables, la capture et minimisation de traces, et des rapports CI reproductibles. Il réutilisera QuickCheck/Fuzzer/Loadtest Heaven lorsque cela convient.

Les oracles vérifient les invariants (aucune admission non authentifiée, aucune escalade de rôle, anti-rejeu, révocation, budgets globaux, intégrité des preuves) plutôt que la simple présence de réponses attendues. Les rapports distinguent passé, échoué, non supporté, non testé et budget épuisé. Un test simulé réussi n'est jamais présenté comme une preuve de sécurité cryptographique.


### Mitigation initiale proposée

La PR #717 propose un plafond global initial de 128 workers actifs, vérifié immédiatement après accept et avant allocation du Worker, de la Session logique, de la file sortante et des threads reader/writer. Les sockets excédentaires sont fermés sans atteindre le handler. Cette mesure borne le nombre de connexions concurrentes dans l'architecture actuelle ; elle ne remplace ni les deadlines, ni les quotas par source, ni les budgets agrégés, ni un pool borné. Le plafond devra être calibré par mesures et tests adversariaux. Tant que la PR n'est pas validée et intégrée, ce contrôle reste une correction proposée, pas une protection présente sur main.


### Budget mémoire agrégé du signaling

L'audit du code relève une limite sortante de 4 Mio **par session** et un accumulateur entrant pouvant atteindre environ 1 Mio **par worker**. Avec le plafond de 128 workers proposé dans #717, les seules files sortantes peuvent théoriquement représenter 512 Mio, avant buffers entrants, allocations temporaires, overhead et piles de threads. Une limite par connexion multipliée par un plafond de connexions n'est donc pas un budget global suffisamment strict.

Le chantier #720 exige un gestionnaire global de ressources, des réservations atomiques/leases, la comptabilité de chaque chemin de libération, des budgets de réception et une admission multi-ressources. Les valeurs devront être configurables et mesurées FAST/GREEN. Le plafond #717 reste une mitigation de concurrence, et ne doit pas être présenté comme une garantie mémoire.
