# NetCap : frontière de labels DNS dans la restriction

Date : 2026-12-31  
Statut : correction implémentée, validation CI requise.

## Problème observé

Dans `src/platform/abi/capability.zig`, `NetCap.restrict` acceptait une destination candidate `nd` dès que `nd` se terminait par la chaîne autorisée `d` (`std.mem.endsWith`). Cette comparaison ne vérifie pas une frontière de label DNS.

Exemple : une capability limitée à `example.com` pouvait accepter `evil-example.com`, car le suffixe textuel est identique alors que le nom n'est ni le domaine autorisé ni un sous-domaine de celui-ci.

Cette fonction dérive une capability. Une erreur de sous-ensemble peut donc élargir le pouvoir accordé à un acteur enfant.

## Correction

- Compare les noms DNS sans distinction de casse ASCII.
- Ignore un point terminal DNS pour la comparaison.
- Accepte le domaine exact ou un sous-domaine séparé par un point.
- Refuse les suffixes sans frontière de label.
- Traite les chaînes de type IPv4, IPv6 et CIDR en égalité exacte seulement. Aucun calcul de sous-réseau n'est prétendu.

## Tests ajoutés

- `api.example.com` est accepté sous `example.com`.
- `evil-example.com` est refusé sous `example.com`.
- La casse ASCII et le point terminal ne modifient pas le résultat DNS.
- Une adresse IPv4 n'est pas interprétée comme suffixe DNS ; l'égalité exacte reste acceptée.

## Alternatives

1. Garder `endsWith` : rejeté, car cela ne respecte pas les frontières de labels.
2. Ajouter immédiatement un parseur IP/CIDR : reporté, car cela élargit le périmètre et nécessite une représentation réseau canonique, des tests IPv4/IPv6 et une définition claire des sous-réseaux.
3. Accepter les domaines exacts et sous-domaines avec frontière de label, et limiter IP/CIDR à l'égalité exacte : retenu comme correction conservatrice.

## Limites et risques

- Cette correction porte sur la dérivation de `NetCap`, pas sur la validation complète des destinations au point d'exécution des opérations réseau.
- La structure reste une valeur publique ; cette correction ne prouve ni l'opacité ni la non-forgeabilité des capabilities.
- Les chaînes DNS internationales/IDNA ne sont pas normalisées ici. La politique de canonicalisation doit être fixée à la frontière de parsing.
- Les notations CIDR ne sont pas interprétées. Leur restriction par sous-réseau reste non implémentée.
- Aucun test n'est déclaré exécuté localement ou en CI dans cette tranche ; le résultat CI sur le HEAD exact est requis.
- Aucun gain de performance n'est revendiqué.

## Suite

Auditer la validation des destinations dans chaque backend réseau et l'accès aux constructeurs racine. En parallèle, auditer `FileCap` contre les chemins contenant `..`, les séparateurs alternatifs, les liens symboliques et les courses TOCTOU. Une comparaison lexicale de préfixes ne suffit pas à garantir une frontière de système de fichiers.


## Complément : validation de la syntaxe DNS

L'audit du helper a révélé un second angle : retirer tous les points terminaux acceptait des formes malformées comme `example.com..`, et la comparaison de suffixe seule ne rejetait pas les labels vides ou certains labels invalides.

Le helper rejette maintenant ces formes avant la comparaison. Il valide les labels ASCII (longueur 1 à 63, caractères alphanumériques et tirets internes, sans tiret initial/final), la longueur totale et au plus un point terminal. Les tokens IP/CIDR restent en égalité textuelle exacte.

**Limites restantes :** aucune conversion IDNA, aucune résolution DNS, aucune validation binaire des adresses IP et aucun parsing CIDR. Cette fonction ne prouve toujours pas l'application de la capability au moment de l'ouverture d'une socket.
