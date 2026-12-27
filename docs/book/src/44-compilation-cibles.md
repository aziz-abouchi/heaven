# Chapitre 44 — Compilation Target-Native First et intégrations bidirectionnelles

**Statut :** politique d'architecture et contrat de conception. JVM et BEAM sont des cibles prospectives ; aucun backend Heaven JVM/BEAM opérationnel n'est revendiqué.

## Le principe

Heaven ne doit pas réimplémenter mécaniquement toutes les capacités d'un runtime cible. Il doit analyser ce que le runtime fournit déjà, vérifier si ses garanties correspondent à la sémantique Heaven, puis choisir la transformation la moins coûteuse qui préserve le contrat.

Le pipeline reste commun :

`source Heaven → frontend → Core → MIR générique → couche cible → runtime`

Les adaptations d'ABI, de mémoire, d'exceptions, d'ordonnancement ou de bibliothèques restent dans des couches ciblées. Le Core ne doit pas être contaminé par des détails JVM ou BEAM.

![Target-Native First et compilation bidirectionnelle](images/44-target-native-first.svg)

## Quatre stratégies, capacité par capacité

| Stratégie | Quand l'utiliser | Exemple de principe |
|---|---|---|
| **Reuse** | La capacité native satisfait déjà le contrat Heaven. | Réutiliser une bibliothèque de parsing sans changer sa sémantique. |
| **Adapt** | La capacité existe, mais demande un wrapper ou une discipline supplémentaire. | Adapter un pool de threads à une API de tâches coopératives. |
| **Lower** | Le Core/MIR peut être traduit vers des primitives cibles sans perte de garantie. | Abaisser un calcul entier vers les instructions JVM ou BEAM admissibles. |
| **Implement** | Aucune capacité native compatible n'existe. | Implémenter une primitive Heaven dans le runtime cible. |

La décision se prend par capacité, pas par langage entier. Une cible peut fournir nativement les acteurs, mais pas les multiplicités QTT ; elle peut fournir un heap, mais pas les régions ou l'ownership exigés par un programme.

## JVM et BEAM : réutiliser sans confondre

- **JVM** : heap, JIT, bibliothèques et concurrence native peuvent être réutilisés si le contrat le permet. Les virtual threads du JDK 25 visent surtout les opérations bloquantes ; ils ne constituent pas une préemption CPU Heaven. Structured Concurrency reste une API preview dans ce profil de recherche.
- **BEAM / OTP** : processus légers, scheduler, links, monitors et supervision sont des capacités natives utiles. La réception sélective BEAM n'est pas une mailbox FIFO stricte ; le GC BEAM ne remplace pas QTT ; un PID n'est pas une identité d'acteur River portable.

Les profils JDK 25 et OTP 29 sont des recherches documentées, pas des toolchains validées ni des backends livrés. Les contrats et les sources sont dans `docs/spec/_jvm_beam_capability_research.md`.

## État réel du MIR

Le MIR présent dans le dépôt est un pseudo-SSA principalement i64. Ses validations structurelles ne prouvent pas la dominance SSA, le typage universel, la sûreté mémoire ou la préservation sémantique. MIR-JVM et MIR-BEAM sont des couches cibles prospectives. Le contrat actuel est décrit dans `docs/MIR_CONTRACT.md`.

Zig reste un bootstrap et un adaptateur hôte transitoire. La trajectoire reste de déplacer progressivement les responsabilités dans Heaven, pas de déclarer dès maintenant le compilateur auto-hébergé.

## Compilation et reconstruction dans les deux sens

Une intégration cible spécifie deux chemins :

1. **Forward** : Heaven vers le format ou runtime cible.
2. **Reverse** : import ou reconstruction de la cible vers une représentation Heaven.

Les transformations ne sont pas supposées inverses. Chaque paire déclare sa fidélité :

- **Exact** : round-trip qui conserve les informations pertinentes.
- **Normalized** : retour équivalent après normalisation documentée.
- **Partial** : sous-ensemble récupérable, le reste étant explicitement opaque.
- **Lossy** : informations perdues, listées et signalées.

La provenance, les versions de métadonnées, les constructions étrangères, les informations effacées et les lois de round-trip font partie du contrat. Un binaire arbitraire dépouillé de ses symboles n'est pas promis réversible.

## Validation avant vertical slices

Chaque capacité doit avoir :
- un profil cible versionné et sourcé ;
- une analyse de compatibilité sémantique ;
- un choix Reuse/Adapt/Lower/Implement justifié ;
- des tests différentiels et des round-trips ;
- une mesure comparée à une baseline native équivalente ;
- une déclaration explicite des pertes et des garanties absentes.

Les premières vertical slices JVM/BEAM devront commencer par des programmes étroits et testables (arithmétique, collections, erreurs, puis concurrence et I/O). Aucun benchmark n'est revendiqué par la seule présence de cette spécification.

## Références normatives

- `docs/spec/_target_native_compilation.md`
- `docs/spec/_backend_strategy.md`
- `docs/spec/_jvm_beam_capability_research.md`
- `docs/BACKENDS.md`
- `docs/MIR_CONTRACT.md`


## Préserver les signatures déclarées jusqu'à la MIR

La première tranche M0 relie une fonction MIR à sa signature déclarée du Store au moyen d'un index stable, jamais d'un pointeur vers une liste susceptible de se réallouer. La liaison expose explicitement les états `absent`, `arity_mismatch`, `parameter_mismatch` et `attached`. Pour les paramètres désucrés en variables MIR synthétiques, l'association repose sur l'arité et l'ordre positionnel, et non sur la comparaison de noms source et synthétiques.

Cette tranche ne type pas encore chaque registre, chaque instruction ou chaque phi. Elle ne prouve pas non plus que le corps respecte la signature. Le contrat et l'audit M0 sont dans `docs/spec/_mir_typed_m0_audit.md`.


## Dualité et transformations à deux sens

La compilation bidirectionnelle ne suffit pas à définir la dualité. Deux rôles sont duaux lorsqu'une règle sémantique précise échange leurs responsabilités — par exemple émission/réception dans un protocole session-typé. Ce n'est ni une négation ni une inversion automatique. Les contrats des deux directions doivent rendre explicites types, effets, ownership, erreurs, capacités, provenance, métadonnées et pertes. Référence : `docs/spec/_bidirectional_duality.md`.
