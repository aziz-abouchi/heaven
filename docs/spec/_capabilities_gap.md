# Capabilities : état réel et dette restante (C5)

**État vérifié** : 2026-12-25

## Implémentation présente

- `cap_acquire(scope)` parse un `kind[:resource]`, crée un identifiant
  dans `Engine.capabilities` et met en cache le couple kind/ressource.
  Une acquisition identique dans le même Engine renvoie le même ID.
- `checkCap(engine, id, kind, resource)` rejette les ID inconnus, les
  types incompatibles et les ressources hors du préfixe autorisé.
- Plusieurs magics réseau et fichiers vérifient ce handle avant l'effet.
- Le chemin `@egraph_snapshot` n'est pas encore relié à `checkCap` :
  il renvoie encore un JSON codé en dur et ne fait qu'évaluer son argument.
  Le branchement au vrai snapshot et au contrôle `egraph_snapshot` reste
  à livrer dans le chantier Workbench.

## Limites de sécurité restantes

Ce mécanisme est une vérification de handles typés, pas encore une
frontière d'autorisation/sandbox :

1. **Acquisition self-service** : tout programme Heaven peut appeler
   `cap_acquire` pour tout scope reconnu ; aucune politique de grants
   externe n'autorise ou ne refuse l'acquisition.
2. **Scope universel** : `cap_acquire "any"` crée un handle accepté par
   tous les types dans `checkCap`. Il ne doit pas être exposé à du code
   non fiable.
3. **Pas de linéarité** : les handles ne sont pas consommés après usage.
4. **Pas de révocation/expiration** : les entrées vivent avec l'Engine.
5. **Couverture incomplète** : `@fs_read` évalue actuellement son premier
   argument puis le jette ; il ne vérifie ni le handle ni la ressource avec
   `checkCap`. `@net_socket` n'appelle pas non plus `checkCap`. L'audit
   doit être exhaustif. Voir l'issue [#100](https://github.com/aziz-abouchi/heaven/issues/100).
6. **Ressources par préfixe** : le contrôle autorise volontairement un
   préfixe de ressource (ex. IP couvrant IP:port) ; les frontières
   d'autorité doivent être documentées par API.

## Conséquence

Un handle erroné ou d'un autre type est rejeté sur les chemins vérifiés,
mais un programme peut s'auto-acquérir les droits connus. Ne pas présenter
ce mécanisme comme un sandbox hostile ni comme une sécurité de processus.
La vérification explicite reste utile pour typer les effets et préparer
une politique d'autorisation réelle.

## Suite nécessaire

- Politique d'acquisition fournie par l'hôte/runtime, distincte du code
  Heaven qui demande le handle.
- Refuser le scope `any` hors tests privilégiés.
- Linéarité QTT ou révocation explicite.
- Couvrir toutes les magics réseau, fichiers et snapshots.
- Tests négatifs par kind, ressource, révocation et expiration.

Voir D31 et C5 dans `DECISIONS.md`.
