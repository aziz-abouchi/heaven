# Interopérabilité d'acteurs River avec Erlang/OTP et Pony

**Statut : spécification proposée, non implémentée.**

## 1. Objectif et niveaux

River doit permettre à Heaven, Erlang/OTP et Pony de coopérer dans un cluster hétérogène. Trois niveaux restent distincts :

1. **Message interop** : codec, enveloppes, identité des nœuds, authentification et échange de données.
2. **Actor interop** : requêtes/réponses, supervision, surveillance et protocoles explicites.
3. **Process mobility** : checkpoint et reprise coopératifs d'un acteur dont l'état et les ressources sont sérialisables.

Aucun niveau n'est acquis par la seule existence d'un adaptateur réseau.

## 2. Modèles sources à préserver

### Erlang/OTP

Processus légers, heaps/stacks isolés, mailbox et PID ; distribution et External Term Format (ETF) ; réception sélective ; links, monitors, exits et supervision. La réception sélective n'est pas équivalente à une mailbox FIFO. PID, références, ports, closures et ressources locales ne sont pas des identifiants River portables.

### Pony

Acteurs isolés communiquant par messages asynchrones. Les reference capabilities iso, trn, ref, val, box et tag expriment droits d'accès et garanties d'aliasing. La sendability et le transfert de données sont encadrés par le système de capacités Pony. Ces garanties ne se réduisent pas à une annotation immuable ni à un type de message. Les références d'acteurs restent locales au runtime sauf contrat explicite.

### River / Heaven

Les contrats d'acteurs, ownership QTT, effets et supervision sont définis côté Heaven/River. Une mailbox FIFO River ne prétend pas reproduire la réception sélective Erlang. Un message externe ne reçoit pas automatiquement une garantie de propriété QTT.

### Mapping prudent des capabilities Pony

| Capability Pony | Sens côté Pony | Traitement à la frontière River |
|---|---|---|
| iso | référence isolée, transférable | sérialiser ou transférer selon un contrat de propriété explicite ; jamais partager le pointeur |
| trn | référence temporairement mutable avec contrôle d'aliasing | convertir uniquement après fermeture/consommation conforme au contrat de transfert |
| val | valeur immuable et partageable | candidate à un payload immuable, mais schéma et sérialisation restent nécessaires |
| ref | référence mutable locale | non exportable directement ; exposer une API d'acteur/proxy |
| box | lecture seule avec garanties d'aliasing Pony | ne devient pas automatiquement un type Heaven immuable ou une capacité distante |
| tag | identité d'acteur / capacité d'envoi | encoder comme handle distant opaque, limité par autorisation |

Ce tableau est un mapping de frontière, pas une équivalence de types. Les capacités Pony protègent aussi les alias et les transitions de propriété à l'intérieur du runtime Pony. River ne doit jamais élargir ces droits en important une valeur dans son propre modèle.

## 3. Enveloppe commune minimale

Le protocole transporte une enveloppe versionnée indépendante de l'AST et du layout mémoire de chaque runtime :

- protocol_version et schema_id ;
- message_id et clé de déduplication optionnelle ;
- source_node, source_runtime, source_actor ;
- destination_node, destination_runtime, destination_actor ;
- payload_encoding et payload borné ;
- corrélation requête/réponse ;
- deadline et budget déclarés ;
- contexte de trace et provenance ;
- identité/authentification et capacités autorisées.

Les handles distants sont opaques, jamais des PID ou pointeurs locaux réinterprétés.

## 4. Passerelles et codecs

**Gateway Erlang/OTP :** un service Erlang/Elixir côté cluster expose une API de passerelle et convertit les messages OTP vers l'enveloppe River. Il utilise d'abord les mécanismes de distribution officiellement supportés par OTP, sans réimplémenter immédiatement le protocole natif.

**Gateway Pony :** un adaptateur utilise les interfaces d'acteurs et les types/capacités Pony pour construire des messages explicitement sérialisables. Il refuse tout payload qui ne satisfait pas le contrat de transfert.

ETF peut servir d'encodage de transport de la passerelle Erlang, mais n'est pas le modèle mémoire canonique River. Pony nécessite un codec de schéma explicite ou un encodage partagé ; ETF ne représente pas ses capabilities ni ses références d'acteurs.

Les deux passerelles convergent vers la même enveloppe versionnée, mais gardent des codecs et adaptateurs sémantiques spécifiques.

## 5. Contrat sémantique

Chaque adaptateur déclare pour chaque type de message : encodage/décodage et erreurs possibles ; taille maximale, profondeur et arité ; politique des champs inconnus ; ordre garanti ; livraison (au plus une fois, au moins une fois ou best effort) ; déduplication/idempotence ; erreurs, timeouts, annulation et backpressure ; mapping des links/monitors/supervision ; pertes et incompatibilités.

Pas de promesse exactly-once sans protocole transactionnel et persistance couvrant les défaillances. Un ACK réseau ne signifie pas que le traitement métier est durable.

## 6. Sécurité

- Authentification mutuelle des nœuds et chiffrement du transport.
- Autorisation par capacités ; l'identité distante ne donne pas implicitement accès à toutes les opérations.
- Décodage sûr : whitelist des atomes/noms symboliques Erlang, rejet des termes non supportés et références non transportables.
- Limites strictes de taille, profondeur, nombre d'éléments et temps de décodage.
- Validation de schéma avant admission en mailbox.
- Isolation des adaptateurs et journalisation des rejets.
- Le cookie Erlang n'est pas une politique d'autorisation River et ne doit pas devenir un secret universel.
- Aucun chargement ou exécution de code depuis un payload distant.

## 7. Mobilité : coopération obligatoire

Un processus BEAM ou acteur Pony arbitraire ne peut pas être déplacé en copiant un PID ou un bloc mémoire. Stacks, heaps, pointeurs, closures, timers, ports, NIFs, références, capabilities et ressources OS sont propres au runtime et au nœud.

La mobilité n'est envisageable que pour des acteurs explicitement coopératifs, conçus autour de checkpoints. Un manifeste de snapshot inventorie l'identité/version du code, l'état logique sérialisable, la mailbox et sa politique d'ordre, l'état de protocole et de supervision, les ressources détenues, effets en cours, opérations idempotentes, version de schéma et compatibilité de restauration.

La migration suspend l'acteur, établit un snapshot cohérent, transfère et valide les ressources, restaure sur la cible puis réconcilie l'ancienne instance. Toute incertitude sur un effet externe ou une ressource non migrable impose un refus ou une compensation explicite. Le protocole doit prévenir double traitement et split-brain.

## 8. Roadmap

| Lot | Livrable | État |
|---|---|---|
| I0 | Matrice sémantique Erlang/Pony/River et enveloppe versionnée | specified |
| E1 | Gateway OTP et codec ETF borné | planned |
| E2 | Requêtes/réponses bidirectionnelles et schémas | planned |
| E3 | Identités distantes, monitors et supervision mappés | planned |
| P1 | Gateway Pony et contrat de sendability | planned |
| P2 | Tests de conformité des capacités et payloads Pony | planned |
| I4 | Protocoles communs MPST et mapping des erreurs | planned |
| M1 | Checkpoint volontaire d'acteurs River | planned |
| M2 | Checkpoint coopératif d'acteurs externes si leurs runtimes l'exposent | research |
| M3 | Cluster hétérogène avec restauration et réconciliation | research |

## 9. Conformité

Corpus commun de fixtures et tests négatifs ; compatibilité des versions/schémas ; tests d'ordre, doublons, perte, timeout, saturation et reconnexion ; tests d'autorisation et payload malformé ; vérification que les garanties de capacités Pony ne sont jamais élargies ; vérification que la réception sélective Erlang n'est pas silencieusement convertie en FIFO ; tests de reprise et non-double-exécution avant toute revendication de mobilité.

La première implémentation est une passerelle, pas un protocole de distribution universel. River conserve sa sémantique et documente les pertes de chaque frontière.
