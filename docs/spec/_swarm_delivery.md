# Swarm — livraison des résultats

**Date** : 2026-12-25  
**Statut** : implémentation présente dans la branche de travail ; validation CI en attente. Livraison de bout en bout non garantie.

## Contrat actuel

- Les tâches et résultats utilisent le codec versionné HWSM v1. Les structures Zig ne sont jamais envoyées sous forme d'octets bruts.
- Un worker calcule le résultat et tente de l'envoyer au port d'origine connu.
- Si aucun pair correspondant n'est routable, ou si l'envoi échoue localement, le résultat inline-owned est conservé dans une file de sortie et réessayé par la boucle worker.
- La tâche source n'est retirée qu'après envoi local réussi, insertion réussie dans cette file, ou conservation du résultat dans un slot inline de débordement appartenant au worker.
- La file est bornée à 1 024 résultats. Un slot inline supplémentaire conserve un résultat déjà calculé si l'allocation de la file échoue. Tant que ce slot est occupé, le worker n'évalue pas de nouvelle tâche. Lorsqu'une place se libère, il transfère le résultat vers la file ou le livre directement. Si la file est pleine, les tâches non traitées restent en attente.

## État du câblage runtime

Les primitives ci-dessus sont présentes dans cette branche, mais le chemin de service complet n'est pas encore activé :

- `swarmWorkerLoop` est défini, mais aucun site de démarrage du worker n'est actuellement identifié dans `src/main.zig`.
- `global_inbox` et `global_results` restent des pointeurs optionnels ; aucun site d'initialisation n'a été identifié. Le handler réseau ne dépose donc rien lorsque ces pointeurs sont nuls.
- Les listes partagées entre handler réseau et worker ne disposent pas encore d'un contrat de synchronisation visible. Il serait incorrect d'activer simplement le worker avant de définir ownership et synchronisation (SPSC/MPSC ou verrou explicite).
- Par conséquent, la file de retry est une primitive testable et intégrable, pas une garantie de livraison distribuée actuellement active. Le chemin réception → exécution distante → retour résultat n'est pas encore opérationnel de bout en bout.

Le prochain lot doit câbler un service possédé avec files bornées et synchronisées, démarrage/arrêt explicites, puis tests d'intégration multi-nœuds. Ne pas annoncer une exécution distribuée fonctionnelle avant ces tests.

## Limites de fiabilité

Un retour positif de l'envoi UDP signifie seulement que le datagramme a été remis à la couche réseau locale. Il ne prouve pas que le pair l'a reçu, décodé ou enregistré. La file de retry est volatile et disparaît à l'arrêt du processus.

La garantie actuelle est donc limitée : **pas de perte silencieuse sur un échec d'envoi local observé**, tant que le processus et le worker restent vivants ; le slot inline couvre un échec d'allocation isolé, mais les buffers restent volatils. Elle ne constitue ni une livraison durable ni une livraison exactement-une-fois.

Les étapes nécessaires pour une fiabilité distribuée complète restent :

1. accusé de réception applicatif lié à task_id et à l'identité du nœud ;
2. déduplication idempotente côté destinataire ;
3. politique de retry avec temporisation et limite explicite ;
4. persistance éventuelle de l'outbox et restauration après redémarrage ;
5. authentification de l'origine et protection contre le rejeu.

Ne pas présenter la file locale comme une migration d'acteur, un consensus, ou une garantie de livraison réseau.

## Tests attendus

- insertion et conservation d'un résultat inline-owned ;
- conservation après absence de route ;
- retrait après envoi réussi ;
- refus au-delà de la capacité maximale ;
- conservation inline d'un résultat si la croissance de l'outbox échoue ;
- absence de recalcul pendant que le slot de débordement est occupé ;
- absence de fuite à la destruction du runtime ;
- test d'intégration avec perte de paquets et accusés de réception lorsque le protocole fiable sera implémenté.
