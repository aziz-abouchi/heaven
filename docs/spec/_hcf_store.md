# HCF ContentStore — contrat d'admission v0

**Statut :** spécification de conception ; aucune implémentation persistante n'est revendiquée.  
**Dépendances :** HCF-CID v1 ; futur lecteur CAR ; politique de confiance des manifests séparée.

## Invariants

1. Un bloc externe n'est jamais admis sur la seule foi de son CID, de son nom ou de son fournisseur.
2. La taille et les quotas sont vérifiés avant tout hachage, allocation proportionnelle, décompression ou écriture.
3. Le contenu est vérifié contre le CID attendu avant de devenir visible dans le store.
4. Une admission est atomique : un échec ne laisse ni bloc partiel visible, ni référence de manifeste publiée.
5. Le même identifiant de contenu désigne des octets identiques ; une collision ou divergence doit être traitée comme erreur d'intégrité, jamais comme écrasement silencieux.
6. La déduplication n'accorde aucun droit de publication, d'exécution ou de confiance à l'éditeur.

## Politique obligatoire

Chaque opération d'admission reçoit une politique explicite, issue du profil d'exécution et non d'une valeur implicite permissive :

- taille maximale d'un bloc ;
- taille cumulée maximale d'une transaction/import ;
- nombre maximal de blocs ;
- profondeur maximale d'un DAG ;
- nombre maximal de références/edges examinés ;
- concurrence maximale et budget de travail/temps fourni par le scheduler ;
- quota de stockage et quota de staging temporaires.

Une limite absente n'est pas interprétée comme « illimitée » à une frontière réseau/import : l'opération est refusée avec un diagnostic de configuration. Les valeurs concrètes relèvent des profils Browser, Native et Hosted, à mesurer et publier séparément. Les limites de bloc sont contrôlées avant `Cid.verifyBounded`; les limites globales sont contrôlées pendant la transaction, avant toute nouvelle réservation.

## Cycle d'admission

1. Valider la forme du CID et le codec/hash autorisés par le profil.
2. Réserver atomiquement les quotas de transaction (taille, nombre de blocs, staging, concurrence).
3. Refuser immédiatement un bloc au-dessus de `max_block_bytes`, avant calcul de digest ou copie.
4. Vérifier `Cid.verifyBounded(bytes, max_block_bytes)`.
5. Écrire dans un objet temporaire non publiable, avec création exclusive et chemins dérivés uniquement d'identifiants validés (jamais d'un chemin fourni par l'archive).
6. Synchroniser/valider le contenu selon les garanties du backend, puis publier atomiquement l'entrée indexée.
7. Libérer les réservations et supprimer le staging sur tout chemin d'erreur ; un nettoyage de récupération traite les temporaires orphelins au redémarrage.

Le commit d'un ensemble multi-blocs doit publier l'ensemble ou aucun de ses éléments. Les lecteurs ne voient jamais un état intermédiaire.

## Concurrence et intégrité

- Deux écritures concurrentes du même CID doivent converger vers une seule entrée vérifiée ; aucune écriture ne remplace un contenu déjà validé sans comparaison.
- La réservation de quotas, le test d'existence et la publication doivent être sérialisés par clé ou transaction afin d'éviter les dépassements par course.
- Les erreurs d'E/S, arrêt, annulation et épuisement de budget déclenchent un rollback observable et idempotent.
- Les hash sont recalculés à l'entrée de la frontière de confiance ; un cache de résultat ne peut être réutilisé qu'avec une preuve que les octets et l'algorithme sont immuables.
- Le store ne décompresse pas et n'interprète pas les codecs inconnus. La validation DAG-CBOR/IPLD sera une couche explicite et bornée.

## Profils

- **Browser** : IndexedDB est un cache best-effort ; quotas navigateur et éviction sont attendus. Pas de promesse de pinning durable.
- **Native** : conservation locale contrôlée par quota et politiques de rétention.
- **Hosted** : quotas opérateur, limites par identité/capacité, protection contre abus et coûts partagés.

Les profils ne changent pas les invariants de vérification et d'atomicité. Ils ne sont pas interchangeables pour les promesses de disponibilité.

## Diagnostics et tests adversariaux requis

Chaque refus doit préciser la ressource et la limite atteinte, sans divulguer de secrets : bloc trop grand, quota transactionnel épuisé, trop de blocs, profondeur excessive, staging indisponible, digest incorrect, collision/divergence, concurrence saturée ou annulation.

La suite devra tester au minimum : limite exacte et dépassement d'un octet ; budgets épuisés à chaque étape ; deux admissions concurrentes du même CID ; deux contenus divergents ; panne/arrêt entre staging et publication ; temporaires orphelins ; chemins d'archive traversants ; compteurs proches des bornes entières ; DAG cyclique et profondeur excessive ; répétition idempotente après rollback.

Aucun protocole réseau, format CAR, pinning distribué ou mécanisme de confiance éditeur n'est inclus dans cette tranche.
