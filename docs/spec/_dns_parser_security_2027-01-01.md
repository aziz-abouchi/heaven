# Durcissement du parseur DNS — 2027-01-01

## Défaut traité

Le parseur DNS V1 lisait directement les offsets issus du paquet : QNAME
récursif sans borne, lecture du nom de la réponse, puis extraction de quatre
octets sans vérifier au préalable la longueur du message. Une réponse
tronquée ou malformée pouvait donc conduire à des lectures hors limites et à
une consommation de récursion non bornée par la taille maximale d'un nom DNS.

## Contrat ajouté

Le parseur pur `stdlib/net/dns_parse.hvn` vérifie maintenant, avant toute
lecture de champ correspondante :

- longueur minimale de l'en-tête ;
- identifiant de transaction fourni par l'appelant ;
- bit QR, opcode nul, absence de troncature, bit Z réservé nul et RCODE nul (AD/CD restent distincts) ;
- exactement une question et au moins une réponse ;
- QNAME non compressé, labels de 1 à 63 octets, longueur encodée totale
  plafonnée à 255 octets et offsets contenus dans le message ;
- QTYPE A et QCLASS IN dans la question ;
- nom propriétaire de la première réponse, avec pointeur de compression
  limité à un pointeur de compression exact vers l'offset 12, début du QNAME
  de la question, afin que le propriétaire de la réponse corresponde exactement
  au nom demandé ; les noms propriétaires non compressés, les pointeurs vers
  un suffixe différent et les pointeurs au milieu d'un label sont rejetés ;
- TYPE A, CLASS IN, RDLENGTH égal à 4 et quatre octets de RDATA disponibles.

Les entrées invalides retournent `-1`. L'API
`dns_first_a_ip_for response expected_id` permet au consommateur de fournir
l'identifiant attendu. Le wrapper `dns_first_a_ip` conserve l'identifiant
historique 4660 pour les fixtures hors ligne ; les appels réseau doivent
utiliser l'API explicite.

## Tests

La fixture valide conserve l'adresse attendue. Des cas négatifs couvrent
l'en-tête trop court, un QNAME tronqué, les limites de longueur wire de 255/257 octets, une
question non-A, une réponse non-A, une longueur RDATA incorrecte, un pointeur de compression vers l'avant, un pointeur vers l'intérieur d'un
label, le bit Z réservé et un identifiant de transaction incorrect.

## Limites de sécurité restantes

Ce patch protège les lectures du parseur et vérifie la cohérence structurelle
du premier RR A. Il ne rend pas le résolveur DNS sûr contre l'usurpation :

- la requête actuelle utilise encore l'identifiant constant 4660 ; il n'y a
  pas de génération imprévisible d'identifiant ;
- le chemin UDP actuel ne lie pas encore la réponse à une identité de serveur
  authentifiée ;
- le parseur V1 accepte uniquement un pointeur de propriétaire complet vers le
  QNAME demandé ; les noms propriétaires non compressés et les autres formes
  de compression sont volontairement rejetés plutôt que normalisés ;
- seuls le premier RR A et le format classique sont traités ; CNAME, AAAA,
  plusieurs réponses, EDNS et validation DNSSEC ne sont pas couverts ;
- la résolution et la connexion TCP ne sont pas liées atomiquement à une
  adresse validée, donc le contrôle anti-rebinding reste à implémenter.

La correction ne doit donc pas être présentée comme une protection complète
contre le DNS spoofing ou le DNS rebinding.

## Statut épistémique

Implémenté sur une branche dédiée, non encore exécuté par CI au moment de la
rédaction. Les tests ajoutés sont des tests de régression source ; la
compilation et l'exécution effectives restent à confirmer par la CI sur le
HEAD exact. Aucun gain de performance n'est revendiqué.
