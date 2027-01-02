# Contrat du doctor Heaven-native

**Statut :** première tranche exécutée par le binaire bootstrap ; diagnostic de présence, pas audit complet de l'environnement.

## Contrat

- Chaque entrée requise produit exactement un résultat lisible `ok` ou `absent`.
- Tous les contrôles sont exécutés, même après un premier échec, afin de fournir un diagnostic complet en un passage.
- Le résultat agrégé distingue « toutes les entrées présentes » de « au moins une entrée manquante ».
- Les chemins sont des constantes internes au doctor dans cette tranche ; aucune entrée utilisateur n'est interpolée dans une commande système.
- La lecture reste bornée par les primitives de fichier et leurs limites d'hôte.

## Limites explicites

Cette tranche vérifie seulement l'existence/lisibilité de fichiers. Elle ne vérifie pas :
- les versions de Zig, QBE, Git ou du système ;
- l'intégrité cryptographique des fichiers ;
- la validité des schémas ou la cohérence du graphe de dépendances ;
- la configuration réseau, les permissions effectives ou l'état des services ;
- l'exécution des tests ni la sécurité du binaire produit.

Le message final ne doit donc pas être interprété comme « environnement sain » ou « dépôt certifié ».

## Migration

Le doctor Python/Zig historique reste l'oracle jusqu'à ce que le doctor Heaven couvre les mêmes entrées et produise un résultat différentiel équivalent. Les contrôles de version et de processus nécessitent des primitives hôtes à capacités explicites ; ils seront ajoutés sans shell interpolation, avec timeouts et budgets. Le bootstrap sera retiré seulement après intégration du doctor Heaven dans le chemin de production et validation différentielle.

## Vérification

La CI doit vérifier :
- la présence de toutes les lignes `ok` attendues sur un checkout normal ;
- le signalement de chaque chemin absent dans un fixture isolé ;
- l'agrégation qui continue après le premier échec ;
- l'absence de revendication sur les contrôles OS/outils non implémentés.
