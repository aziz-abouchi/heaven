# Interopérabilité et sélection des backends

**Date** : 2026-12-26  
**Statut** : décision d'architecture. Le contrat est proposé ; la sélection automatique complète et les adaptateurs multi-cibles ne sont pas encore implémentés.

## 1. Principe directeur

Heaven est un langage et un environnement portables, pas une couche d'abstraction qui doit réimplémenter chaque service du système. **Le backend s'efface devant la plateforme lorsqu'elle fournit déjà une capacité conforme.**

L'objectif est l'interopérabilité entre Heaven et les écosystèmes existants, pas l'uniformisation forcée de tous les systèmes autour de WASI ou de River. WASI est un backend parmi d'autres. Ses mécanismes peuvent inspirer des contrats neutres, mais ils ne deviennent pas des dépendances du langage.

## 2. Sélection Target-Native First

Pour chaque opération ou capacité, le compilateur examine les possibilités de la cible et choisit explicitement l'une de ces stratégies :

| Stratégie | Quand | Transformation |
|---|---|---|
| `Reuse` | La cible expose déjà le même contrat sémantique et des garanties suffisantes | Appel direct, liaison ABI ou réutilisation de la bibliothèque native |
| `Adapt` | La cible est équivalente après une adaptation limitée et démontrable | Wrapper mince, traduction de types/erreurs/ownership |
| `Lower` | Le concept Heaven n'existe pas directement mais peut être représenté sans perte sémantique inacceptable | Abaissement explicite vers primitives de la cible |
| `Implement` | Aucune capacité native adéquate n'existe | Implémentation Heaven/River ou bibliothèque portable |

L'ordre est une préférence, pas une obligation aveugle : si la cible native ne satisfait pas le contrat, le compilateur doit refuser, adapter ou implémenter au lieu de choisir silencieusement une approximation.

## 3. Descripteur de capacité

Chaque capacité compilable doit avoir un contrat neutre décrivant au minimum :

- signature et types d'entrée/sortie, y compris types dépendants lorsque représentables ;
- effets, suspension, reprise, annulation et ordre d'observation ;
- propriété, aliasing, durée de vie, transfert et libération des ressources ;
- erreurs, exceptions, codes de retour et garanties de progression ;
- exigences de sécurité et autorité requise ;
- contraintes de déterminisme, budgets, latence et allocation ;
- version, disponibilité et limites de la capacité native.

Le backend fournit un adaptateur enregistré pour une cible et une version. Le compilateur compare le contrat demandé au contrat offert ; il ne déduit pas l'équivalence à partir du seul nom d'une fonction ou d'une interface.

## 4. Exemples de projection par cible

| Contrat neutre | Cible | Préférence |
|---|---|---|
| Fichier, processus, horloge, sockets | POSIX/Linux, Windows, macOS | API/ABI native et permissions hôte |
| Fichier, HTTP, streams, async composable | WASI Component Model 0.3.x | WIT + Canonical ABI, si le composant est la frontière utile |
| Processus légers, supervision, distribution | Erlang/BEAM | Réutiliser processus, liens, monitors, OTP ; ne pas les émuler par défaut |
| Acteurs et isolation mémoire | Pony | Réutiliser les garanties/capacités natives lorsqu'elles correspondent |
| Async et flux | JavaScript/TypeScript | Promise, AsyncIterator, Streams et API hôte |
| Threads et bibliothèques JVM | JVM | Threads/virtual threads, futures et bibliothèques natives de la JVM |
| Code natif spécialisé | C, Zig, Rust, Fortran, etc. | ABI, symboles et bibliothèques existants |

Cette table est illustrative. Chaque liaison doit être vérifiée pour la version et la plateforme ciblées.

## 5. Ce que Heaven peut apprendre de WASI sans dépendre de WASI

Le Component Model fournit des idées utiles à généraliser :

- interfaces déclaratives typées plutôt que conventions ABI ad hoc ;
- ressources dont le cycle de vie est explicite ;
- futures et streams qui traversent des frontières de composants ;
- composition de composants et chaînage de services sans détour réseau obligatoire ;
- imports déclarés permettant à l'hôte de contrôler les capacités accordées ;
- identifiants externes et annotations d'implémentation pour préserver l'identité des contrats.

Les concepts Heaven correspondants doivent rester neutres. Un backend peut les projeter vers WIT, un autre vers une ABI C, des traits Rust, des interfaces JVM, des modules BEAM ou des API JavaScript.

## 6. Sémantique et fidélité

Aucun backend ne peut affaiblir silencieusement le contrat Heaven. Chaque projection indique :

- **Exact** : mêmes observations et garanties pour le domaine considéré ;
- **Normalized** : forme source normalisée, sémantique conservée ;
- **Partial** : sous-ensemble pris en charge, limites déclarées ;
- **Lossy** : informations ou garanties perdues, explicitement signalées.

Les fonctions async ne sont pas interchangeables par leur seule forme : il faut comparer annulation, propagation d'erreur, ordonnancement, fairness et backpressure. Les handles ne sont pas interchangeables sans contrat de propriété et de sécurité. Les abstractions QTT/ownership doivent être traduites vers les garanties réelles de la cible, ou annotées comme non préservées.

Les constructions étrangères inconnues sont conservées comme nœuds opaques typés avec provenance, au lieu d'être supprimées ou réécrites en approximations.

## 7. Manifeste de backend

Chaque artefact compilé doit enregistrer un manifeste vérifiable :

- cible et ABI ;
- backend sélectionné par capacité (`Reuse`, `Adapt`, `Lower`, `Implement`) ;
- versions de toolchain, runtime, interfaces et bibliothèques ;
- capacités importées/exportées et droits accordés ;
- hypothèses de propriété, d'async, de threads et de mémoire ;
- fidélité et pertes éventuelles ;
- empreintes des interfaces et de leurs dépendances.

Hab doit pouvoir afficher ce manifeste, expliquer les décisions, visualiser les dépendances et signaler les coûts d'adaptation.

## 8. Critères d'acceptation

1. Un même contrat Heaven peut être projeté vers au moins deux backends différents sans changer la sémantique déclarée.
2. Si une cible expose une capacité native équivalente, le test démontre que le chemin `Reuse` évite l'implémentation Heaven superflue.
3. Chaque adaptateur dispose de tests différentiels contre le contrat de référence.
4. Les cas non équivalents sont refusés ou explicitement classés `Partial` / `Lossy`.
5. Les importations et exportations conservent types, identités, versions et provenance disponibles.
6. Les benchmarks distinguent coût natif, coût ABI, coût d'adaptation et coût d'implémentation portable.
7. Aucun résultat de performance n'est revendiqué sans mesure reproductible sur la cible nommée.

## 9. État d'implémentation

La stratégie Target-Native First est une décision d'architecture. Le dépôt possède plusieurs backends partiels et des liaisons existantes, mais ne dispose pas encore d'un moteur général de découverte de capacités, de comparaison de contrats et de sélection automatique. Les tables ci-dessus ne signifient donc pas que chaque liaison est implémentée.


## Relation avec la BCE

Target-Native First définit la politique de sélection entre réutilisation native, adaptation, lowering et implémentation. La BCE ajoute un mécanisme d'acquisition : un provider issu d'un écosystème peut rendre une capacité disponible sur une autre cible. Elle ne remplace ni les profils sémantiques ni les règles de fidélité de ce document.

La sélection doit conserver deux coordonnées indépendantes : (1) le mode de fourniture (`Native`, `Adapted`, `Synthesized`, `Emulated`) et (2) la fidélité (`Exact`, `Normalized`, `Partial`, `Lossy`). Une capacité non satisfaite reste `Unsupported`. Le planner ne peut promouvoir une adaptation en équivalence exacte sur la seule base d'une signature ou d'un nom d'API.

Voir [`_backend_capability_equalization.md`](./_backend_capability_equalization.md) pour le contrat BCE et son état d'implémentation.
