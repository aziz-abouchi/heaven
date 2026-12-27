# HCF-CID v1 — identifiants de contenu et intégrité des blocs

**Statut :** première tranche de code en revue ; sous-ensemble CIDv1 volontairement limité.  
**Portée :** représentation, parsing, sérialisation et vérification locale des blocs. Aucun réseau ni stockage persistant.

## Contrat

Un CID n'est pas un nom de package et ne prouve pas l'identité de son éditeur. Il identifie une représentation de contenu selon un codec et un multihash. La confiance dans une release reste portée par un manifeste signé et une politique de clés distincts.

Le module `src/core/hcf_cid.zig` fournit :

- CID version 1 uniquement ;
- multibase base32 minuscule avec préfixe `b`, sans padding ;
- codec `raw` (0x55) et `dag-cbor` (0x71) ;
- multihash SHA2-256 (0x12) et BLAKE3-256 (0x1e) ;
- parsing de varints avec rejet des séquences tronquées, débordantes et non canoniques ;
- encodage binaire et textuel sans allocation implicite ;
- tailles maximales exactes du sous-ensemble actuel : 36 octets binaires et 59 caractères base32 (préfixe inclus) ; les buffers fournis par l'appelant peuvent donc être dimensionnés sans surallocation ;
- vérification locale des octets contre le digest déclaré.

Les codecs et hash non pris en charge sont refusés explicitement. Les ajouter exige des vecteurs de conformité et des tests de vérification correspondants. Le module n'interprète pas encore IPLD, ne décode pas les blocs DAG-CBOR et ne lit/écrit pas les archives CAR.

## Séparation des identités

| Identifiant | Usage |
|---|---|
| `Artifact.ContentId` (Wyhash 128 bits) | déduplication locale existante uniquement |
| `package.Manifest.digest` (BLAKE3 canonique) | identité du manifeste Heaven v1 |
| CID HCF | adresse cryptographique de blocs et interopérabilité IPFS |

Aucune conversion implicite n'est permise. Un digest BLAKE3 de manifeste n'est pas automatiquement un CID : il faut un codec, un multihash, une version et un encodage explicites.

## Validation

Les tests embarqués couvrent un vecteur CIDv1 raw/SHA2-256 connu pour le bloc vide, le round-trip base32, BLAKE3, la détection d'altération, le rejet d'une version non prise en charge même sur une valeur construite en mémoire, les multibases invalides, les codecs/hash non pris en charge, les longueurs incorrectes et les varints malformés.

L'intégration à `zig build test` est ajoutée. Tant que la CI n'a pas terminé sur le commit exact, cette tranche reste **en attente de validation**. Aucun résultat de performance ou de conformité complète IPFS n'est revendiqué.

## Frontières de ressources et déni de service
Le module expose aussi `Cid.verifyBounded(bytes, max_bytes)` : il refuse un bloc trop grand **avant** de lancer le hachage, distingue dépassement de quota, version non prise en charge et digest incorrect, et n'alloue pas. Les appels à `fromBytes`/ `verify` non bornés restent des primitives bas niveau : une frontière de confiance doit préférer l'API bornée et fournir son budget explicite.


Le parseur CID est borné par construction (36 octets binaires, 59 caractères textuels) et n'alloue pas. En revanche, le calcul d'un multihash est proportionnel au nombre d'octets fournis : `Cid.fromBytes` et `Cid.verify` ne constituent pas une politique de quota.

Tout appel provenant d'une entrée externe doit donc vérifier **avant le hachage** une limite de taille définie par le profil appelant. Les futures couches CAR/ContentStore/réseau devront aussi borner le nombre de blocs, la taille cumulée, la profondeur DAG, le temps CPU et la concurrence. Un CID valide ne doit jamais autoriser à lui seul un téléchargement ou une allocation non bornés. Ces limites devront être testées avec des cas adversariaux et des budgets épuisés.

## Suite nécessaire

1. Vecteurs croisés Helia/Kubo pour CID et multihash.
2. Décodage/encodage des codecs réellement nécessaires et validation canonique IPLD.
3. CAR v1 (puis v2 si besoin), limites de taille, profondeur et nombre de blocs.
4. ContentStore unique, atomique et vérifiant avant admission.
5. Tests différentiels natif / WASM / navigateur.
6. Seulement ensuite, résolveurs, transports et partage P2P.

Le profil navigateur doit traiter IndexedDB comme un cache persistant best-effort, jamais comme une garantie de pinning durable. Les nœuds natifs/hébergés porteront la conservation longue durée.
