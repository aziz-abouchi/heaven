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
- Les adresses IPv4/IPv6 et les notations CIDR sont syntaxiquement validées
  avant d'être conservées par égalité exacte, avec comparaison ASCII
  insensible à la casse. Les préfixes CIDR ne sont pas interprétés comme des
  plages réseau : aucun calcul de sous-réseau n'est effectué.
- Toute forme contenant `/` ou `:` qui n'est pas une adresse IP/CIDR valide
  est rejetée. Les chaînes numériques pointées invalides sont également
  rejetées au lieu de retomber dans la grammaire des noms DNS.

## Limites

- La conversion IDNA et les noms Unicode ne sont pas pris en charge dans cette
  couche.
- Les longueurs de préfixe CIDR sont validées syntaxiquement, mais aucune
  relation de containment n'est calculée ; une adresse dans un préfixe n'est
  pas implicitement autorisée.
- Les IP/CIDR valides sont exactes uniquement ; leur containment n'est pas implémenté.
- La validation DNS ne remplace pas la résolution DNS ni les contrôles
  anti-rebinding au moment d'établir une connexion.

## Tests

La suite couvre les sous-domaines valides, les faux suffixes sans frontière,
la casse, le point terminal, les labels vides, les labels mal formés, les
labels trop longs, les adresses IPv4/IPv6 valides, les CIDR valides en égalité
exacte, et le rejet des adresses/prefixes mal formés, chemins et tokens à deux-points non-IP.

## Statut épistémique

Implémenté dans la PR #1089. Non fusionné tant que la CI complète sur le HEAD
exact n'est pas verte. Cette correction établit la relation de sous-ensemble
pour les chaînes de destination et valide la syntaxe des tokens IP/CIDR ; elle
n'implémente pas le containment CIDR, la résolution DNS ni les défenses
anti-rebinding de bout en bout.
