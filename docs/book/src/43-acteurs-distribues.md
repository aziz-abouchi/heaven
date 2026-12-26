# Chapitre 43 — Acteurs distribués : Erlang/OTP, Pony et River

**Statut :** guide d'architecture. Les passerelles et la mobilité sont des objectifs, pas des fonctionnalités livrées.

## Trois modèles, pas un modèle unique

Erlang/OTP, Pony et River partagent l'isolation de l'état et la communication par messages, mais leurs garanties ne sont pas interchangeables.

- **Erlang/OTP** : processus légers, mailboxes, réception sélective, links, monitors et supervision.
- **Pony** : acteurs isolés et reference capabilities qui encadrent aliasing, mutation et transfert de données.
- **River** : runtime d'acteurs dont les contrats sont définis par Heaven : ownership/QTT, effets, protocoles et supervision.

Un message portable ne rend pas les processus portables. La réception sélective Erlang n'est pas une FIFO. Les capabilities Pony ne sont pas de simples annotations. Les handles distants ne sont pas des PID, pointeurs ou références locales.

## Trois paliers

1. **Messages** : codecs, enveloppes versionnées, schémas, identité des nœuds et transport authentifié.
2. **Acteurs** : requêtes/réponses, surveillance, supervision et mapping des erreurs.
3. **Mobilité** : checkpoints volontaires d'acteurs conçus pour être restaurables.

Une passerelle OTP permet d'utiliser la distribution Erlang et ETF sans prétendre que River possède déjà un codec ou une implémentation complète du protocole. Une passerelle Pony vérifie les contraintes de sendability et sérialise uniquement les valeurs autorisées par un schéma explicite.

![Frontière d'interopérabilité des acteurs](images/43-actor-interop-boundary.svg)

Les deux adaptateurs convergent vers une enveloppe River versionnée, mais conservent leurs codecs et mappings propres. Côté Pony, iso/trn/val/ref/box/tag ne sont pas des synonymes de ownership QTT : un payload distant doit respecter le contrat de sendability d'origine, puis être sérialisé sous un schéma explicite. Une référence ref/box locale ne devient pas un droit distant ; tag est encodé comme handle opaque soumis à autorisation. Le transport authentifie les nœuds, chiffre les échanges, applique des capacités et borne le décodage.

## La mobilité est un problème différent

Un processus contient un état d'exécution propre à son runtime : pile, heap, pointeur d'instruction, références, timers, ressources OS et opérations externes. Le copier n'est pas le migrer.

La mobilité visée est coopérative : checkpoint explicite, état logique sérialisable, manifeste des ressources, restauration, puis réconciliation avant reprise. Un processus arbitraire BEAM ou Pony n'est pas migrable par défaut.

Voir docs/spec/_actor_interop_otp_pony.md pour le contrat et les critères de conformité.
