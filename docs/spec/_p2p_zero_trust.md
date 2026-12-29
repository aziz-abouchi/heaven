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
