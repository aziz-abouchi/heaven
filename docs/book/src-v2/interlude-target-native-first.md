# Interlude — Target-Native First

**Statut :** politique de sélection et contrat d'intégration. JVM et BEAM sont des cibles prospectives ; ce chapitre ne revendique aucun backend opérationnel.

## Réutiliser avant de réimplémenter

Un compilateur multi-cible ne doit pas reconstruire une capacité que le runtime fournit déjà correctement. Pour chaque capacité, Heaven analyse le profil de la cible, vérifie les garanties et choisit :

- **Reuse** : la capacité native satisfait directement le contrat ;
- **Adapt** : un wrapper ajoute la discipline ou le protocole manquant ;
- **Lower** : le Core/MIR est abaissé vers des primitives cibles compatibles ;
- **Implement** : la capacité est implémentée lorsqu'aucune primitive native ne convient.

![Target-Native First et compilation bidirectionnelle](images/target-native-first.svg)

## Ne pas confondre les sémantiques

JVM et BEAM ont des capacités précieuses, mais elles ne sont pas automatiquement équivalentes à Heaven :

- virtual threads JVM ne signifient pas préemption CPU Heaven ;
- receive sélectif BEAM n'est pas une mailbox FIFO stricte ;
- les processus BEAM ne sont pas des références River ;
- un GC natif ne fournit pas les garanties QTT ou ownership attendues ;
- une ABI ou un layout cible ne doit pas fuiter dans le Core générique.

Le MIR actuel est principalement i64 et sa validation structurelle ne prouve ni typage universel ni dominance SSA. MIR-JVM et MIR-BEAM sont des couches futures, pas des implémentations présentes.

## Contrat bidirectionnel

Chaque format ou backend supporté doit définir un chemin Heaven → cible et un chemin cible → Heaven. La réversibilité est classée **Exact**, **Normalized**, **Partial** ou **Lossy**. Les métadonnées, la provenance, les constructions étrangères et les pertes doivent rester explicites. Cela ne promet pas la reconstruction exacte d'un binaire arbitraire.

Les profils JVM/JDK 25 et BEAM/OTP 29 sont des recherches documentées, non des toolchains validées. Les vertical slices doivent commencer par un sous-ensemble étroit, être comparées à une baseline native équivalente et passer des tests différentiels et de round-trip.

Références : `docs/spec/_target_native_compilation.md`, `docs/spec/_backend_strategy.md`, `docs/spec/_jvm_beam_capability_research.md`, `docs/BACKENDS.md` et `docs/MIR_CONTRACT.md`.


### Première liaison de signature M0

Les fonctions utilisateur précompilées conservent désormais un index stable vers leur signature déclarée, avec des états explicites en cas d'absence, d'arité incompatible ou de noms de paramètres incompatibles. Les quantités `erased`, `zero`, `one`, `omega` et `linear` sont testées au passage CoreLowerer → Store.

Cela reste une préservation de signature, pas encore une MIR typée : aucune table complète `Reg → TypeId/Quantity` ni validation des opérations n'est revendiquée.


## Bidirectionnalité et dualité

Deux chemins aller-retour ne sont pas nécessairement inverses. Deux rôles duaux ne sont pas deux copies symétriques : dans un protocole session-typé, le dual échange émission et réception selon les règles de session types. La composition des rôles doit respecter traces, progression, erreurs et ownership. Cette distinction vaut aussi pour les streams, interfaces, réactivité et frontières Heaven/River/Hab. Référence : `docs/spec/_bidirectional_duality.md`.
