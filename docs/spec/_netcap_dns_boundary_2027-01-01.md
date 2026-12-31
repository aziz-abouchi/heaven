# NetCap : comparaison des destinations DNS

## Problème

Une comparaison de suffixe brute permettait à une destination comme
`evil-example.com` de correspondre à une autorisation `example.com`.
Une frontière de label DNS est nécessaire : un sous-domaine doit être séparé
du suffixe autorisé par un point.

## Contrat implémenté

- Un nom DNS autorisé couvre le nom exact et ses sous-domaines sur une
  frontière de label.
- La comparaison DNS est insensible à la casse ASCII.
- Un point terminal unique est normalisé ; plusieurs points terminaux ou
  des labels vides sont refusés.
- Les labels doivent faire entre 1 et 63 octets, commencer et finir par un
  caractère alphanumérique et ne contenir que des caractères alphanumériques
  ou des tirets internes.
- La longueur maximale d'un nom est de 253 octets.
- Les tokens de type IP/CIDR ne sont pas interprétés comme des plages réseau :
  ils ne sont acceptés que par égalité, avec comparaison ASCII insensible à la
  casse. Aucun calcul de sous-réseau n'est effectué.

## Limites

- La conversion IDNA et les noms Unicode ne sont pas pris en charge dans cette
  couche.
- Les préfixes CIDR ne sont pas analysés ; une adresse dans un préfixe n'est
  pas implicitement autorisée.
- Les chaînes ressemblant à des IP/CIDR sont traitées comme des tokens opaques.
- La validation DNS ne remplace pas la résolution DNS ni les contrôles
  anti-rebinding au moment d'établir une connexion.

## Tests

La suite couvre les sous-domaines valides, les faux suffixes sans frontière,
la casse, le point terminal, les labels vides, les labels mal formés, les
labels trop longs, l'égalité exacte des adresses IPv4, des tokens CIDR et des adresses IPv6 (sans calcul de préfixe).

## Statut épistémique

Implémenté dans la PR #1089. Non fusionné tant que la CI complète sur le HEAD
exact n'est pas verte. Cette correction établit la relation de sous-ensemble
pour les chaînes de destination ; elle ne constitue pas un parseur IP/CIDR ni
une garantie de sécurité DNS de bout en bout.
