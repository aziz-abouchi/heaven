# SemVer et qualité de livraison — Heaven / River / Hab

**Statut :** politique proposée pour les releases et les gates d'intégration.
**Date :** 2026-12-27.

La convention de version publique est **Semantic Versioning 2.0.0 (SemVer)**. Elle s'applique à chaque artefact distribué. La roadmap utilise directement les versions SemVer visées ; les noms M/R/H/P/I ne sont que des identifiants internes de lots et ne constituent jamais une version.

## 1. Une convention publique : SemVer

Tout artefact distribué porte une version `MAJOR.MINOR.PATCH`, éventuellement suivie d'un suffixe de préversion et de métadonnées de build :

`MAJOR.MINOR.PATCH[-PRERELEASE][+BUILD]`

- **MAJOR** : rupture incompatible d'une API publique, ABI, sémantique observable, format ou protocole stable.
- **MINOR** : capacité nouvelle rétrocompatible.
- **PATCH** : correction rétrocompatible.
- **Préversions** : `alpha.N`, `beta.N`, `rc.N`. Elles sont explicitement instables et ne précèdent pas la release stable correspondante.
- Les métadonnées `+BUILD` n'affectent pas l'ordre SemVer.

Avant la première stabilité publique, chaque artefact reste en `0.y.z`. La compatibilité peut évoluer, mais chaque rupture doit être signalée dans les notes de version et les migrations. Ne jamais prétendre à une compatibilité stable implicite en `0.x`.

Le tag Git et les métadonnées de release utilisent le préfixe `v` par convention (par exemple `v0.3.0`) ; la valeur SemVer reste `0.3.0`. Un tag ne doit être créé qu'après validation du commit exact et des artefacts correspondants.

## 2. Versions de release de la roadmap

La roadmap produit se lit comme une suite de releases SemVer candidates :

| Release visée | Résultat principal | Condition |
|---|---|---|
| `0.1.0` | Foundation | build reproductible, CLI, diagnostics et tests de référence |
| `0.2.0` | Language Alpha | corpus langage, Core, types, effets et stdlib cohérents |
| `0.3.0` | River Runtime | exécution locale supervisée, scheduler et garanties mesurées |
| `0.4.0` | Interop | premiers imports/exports bidirectionnels et fidélité déclarée |
| `0.5.0` | Verified | vérificateur indépendant et premières transformations certifiées |
| `0.6.0` | Federation | communication multi-nœuds et modèle de panne/sécurité testé |
| `1.0.0` | Écosystème cohérent | contrats publics stables, compatibilité, migration et usage externe validés |

Ce sont des cibles de release, pas des versions déjà publiées ni un calendrier. Une release est décalée plutôt que déclarée si ses critères ne sont pas atteints. Les préversions correspondantes peuvent être publiées, par exemple `0.3.0-alpha.1`, après validation de leur provenance et de leur état.

Les lots internes peuvent conserver des identifiants comme MIR M1, River R2 ou Hab H1 dans les issues/PRs. Ils n'ont aucune sémantique SemVer et ne sont jamais présentés comme une version utilisateur.

## 3. Versions indépendantes par artefact

SemVer s'applique indépendamment à chaque artefact qui possède une surface de compatibilité propre :
- compilateur et CLI Heaven ;
- runtime / SDK River ;
- framework et runtime navigateur Hab ;
- bibliothèque standard et paquets ;
- ABI et interfaces hôtes ;
- format Artifact, schémas de diagnostics/événements et protocoles réseau.

Une distribution intégrée peut avoir une version de bundle ; son manifeste référence les versions exactes des composants. Le bundle ne remplace pas les versions indépendantes.

Un format ou protocole possède sa propre version de schéma/contrat, distincte du numéro du logiciel. Chaque frontière d'interopérabilité publie : version, plage producteur-consommateur supportée, capacités, fidélité (Exact, Normalized, Partial, Lossy), règles de négociation, migrations et comportement de rejet. Les numéros ne garantissent pas à eux seuls l'équivalence sémantique.

## 4. Correctness : gate de correction indépendante

La correction est un gate obligatoire, distinct des objectifs GREEN et FAST. Une PR n'est intégrable que si, sur son HEAD exact :
- toutes les checks CI requises sont terminées et vertes ;
- build, tests unitaires/intégration, tests différentiels, tests négatifs et suites de régression applicables passent ;
- les cibles précédemment garanties restent compilables et testées ;
- les tests de sécurité, fuzzing déterministe et conformité des contrats concernés passent ;
- les diagnostics et erreurs nouvelles restent localisables, causales, auto-documentées et accompagnées d'une correction suggérée lorsqu'elle est connue.

Une CI verte signifie seulement que les contrôles exécutés ont réussi. Elle ne signifie ni faible consommation de ressources, ni rapidité, ni preuve formelle. Une CI verte est nécessaire, jamais suffisante pour revendiquer une preuve ou une compatibilité non testée. Les tests ignorés, désactivés ou flaky sont visibles et justifiés ; ils ne sont pas masqués pour obtenir du vert.

Aucune fusion ne contourne une check requise. Une urgence ne peut passer que par une procédure documentée, une approbation explicite, un rollback préparé et un correctif prioritaire.

## 5. GREEN & FAST : deux objectifs de performance mesurés séparément

**GREEN** et **FAST** sont les objectifs d'efficacité du programme exécuté. Ils ne désignent pas l'état de la CI et ne sont pas interchangeables.

### 5.1 GREEN — sobriété des ressources

Objectif : accomplir le même travail utile en consommant le moins de ressources possible, sans dégrader la correction ni masquer un coût déplacé.

Mesures à suivre selon la cible et la disponibilité des compteurs :
- énergie consommée en joules, idéalement CPU et mémoire séparés lorsque le matériel l'expose ;
- temps CPU utilisateur/système, cycles et instructions ;
- mémoire résidente (RSS) au pic et en régime stable, mémoire maximale et empreinte par processus ;
- allocations, octets alloués/libérés, copies et déplacements mémoire ;
- entrées/sorties, octets lus/écrits, trafic réseau et nombre de messages ;
- puissance moyenne et de pointe, avec température/fréquence lorsque disponibles.

Les mesures sont rapportées à la fois en **total** et par **unité de travail utile** : par compilation, programme exécuté, requête, transaction, message ou autre unité explicitement définie. Les valeurs absolues et normalisées restent visibles ; un ratio par opération ne doit pas cacher une hausse du coût total. L'énergie estimée, les compteurs matériels et les mesures directes sont identifiés séparément. Une mesure indisponible est marquée indisponible, jamais remplacée par zéro.

### 5.2 FAST — durée d'exécution

Objectif : accomplir le même travail utile dans le temps écoulé le plus court.

Mesures principales :
- durée murale totale et temps de démarrage ;
- latences p50/p95/p99 pour les workloads interactifs ou concurrents ;
- débit (opérations, requêtes, transactions ou messages par seconde) ;
- temps CPU, présenté comme mesure de coût et non comme substitut à la durée murale.

La durée de compilation (cold, warm, incrémentale et par phase) est suivie séparément comme **métrique d'ingénierie du compilateur** ; elle ne redéfinit pas FAST, qui concerne la durée d'exécution du programme.

### 5.3 Protocole de comparaison

Une comparaison n'est recevable que si les implémentations effectuent le même travail et produisent des résultats équivalents, avec les mêmes garanties observables. Elle documente au minimum : source et commit, matériel, système, versions de compilateur/outils, options, workload et données d'entrée, cible, répétitions, variance, état froid/chaud et méthode de mesure.

Les références incluent C, Rust et Zig, puis d'autres langages pertinents. Les versions, options et bibliothèques sont épinglées ; les comparaisons sont exécutées sur la même machine et avec des conditions équivalentes. Les profils natif, WASM, navigateur, serveur et embarqué sont comparés séparément. Les benchmarks synthétiques sont complétés par des workloads Heaven réels : compilateur, MIR/backends, allocations, collections, acteurs River, réseau et applications Hab.

### 5.4 Arbitrage et critères de progrès

GREEN et FAST restent deux axes distincts : aucun score composite ne doit les fusionner ni masquer une régression. Publier les mesures brutes, les valeurs par unité utile, les budgets par cible/workload et le front de Pareto. Toute amélioration de vitesse obtenue au prix d'une hausse de mémoire ou d'énergie — ou l'inverse — doit rendre ce compromis explicite.

La cible stratégique est de dépasser C, Rust et Zig sur les dimensions pertinentes, et pas seulement sur une moyenne globale. Cela constitue un objectif de recherche et d'ingénierie, pas une performance déjà acquise. Les résultats sont revendiqués benchmark par benchmark, puis sur des corpus représentatifs.

Les budgets et seuils de régression sont calibrés par benchmark à partir du bruit et de la variance observés ; aucun seuil universel arbitraire ne s'applique à tous les workloads. Une régression significative au-delà du budget bloque par défaut ou exige une acceptation explicite documentée (cause, portée, justification, issue de suivi et date de réévaluation). Les tests de correction restent un gate indépendant : une excellente mesure GREEN/FAST ne compense jamais un échec de correction.

Les optimisations doivent préserver sémantique, sûreté, déterminisme et diagnostics. Les gains micro-benchmarks ne justifient pas une régression de bout en bout.
 
## 6. Reproductibilité et provenance

Chaque release doit fournir :
- commit source exact et tag protégé/signé si possible ;
- versions d'outils, dépendances, options et environnements de build ;
- artefacts et provenance ; reproductibilité vérifiée selon la cible ;
- notes de version, changements incompatibles, migrations et limites ;
- matrice de compatibilité Heaven/River/Hab/stdlib/formats/protocoles ;
- résultats CI et benchmarks liés au commit exact ;
- procédure de rollback pour les changements de déploiement ou de format.

## 7. Transition et historique

Les tags, releases et mentions historiques (`0.1.0`, `v0.x`, versions de bibliothèques/outils) doivent être inventoriés avant de choisir le prochain numéro réel. Ne pas réattribuer rétroactivement une version à un artefact sans vérifier son contenu et sa provenance.

Ordre de préparation de la première release :
1. inventorier tags, releases et artefacts existants ;
2. associer chaque artefact à son SemVer réel ;
3. établir les versions indépendantes de formats et protocoles ;
4. produire la matrice de compatibilité ;
5. exécuter les gates Green & Fast sur le commit candidat ;
6. publier uniquement si tous les critères de la release sont démontrés.

## 8. Règle de gouvernance

Une version est un contrat vérifiable. Aucun jalon, nombre de commits, build local isolé ou CI partielle ne constitue une release. Les versions, les preuves, la compatibilité et les performances doivent toutes être rattachées à un commit et à des artefacts identifiables.


## 9. Inventaire des composants et SBOM

Chaque artefact distribué doit pouvoir être identifié indépendamment et accompagné d'un inventaire logiciel correspondant à son contenu réel.

### 9.1 Commandes utilisateur

Le contrat CLI cible est :

```sh
heaven version
heaven version --json
heaven sbom
heaven sbom --format spdx
heaven sbom --format cyclonedx
heaven sbom --output <path>
heaven sbom --verify <path>
heaven sbom --check
```

`heaven version` expose les versions des composants intégrés et leur provenance. `heaven sbom` décrit les composants réellement présents dans un artefact donné. Ces commandes sont complémentaires ; elles ne doivent pas reconstruire chacune leur propre inventaire.

### 9.2 Fidélité et provenance

- Un SBOM est lié à un artefact précis par un digest cryptographique, une cible, une configuration et un identifiant de build.
- Il distingue composants embarqués, dépendances dynamiques, options/plugins et outils de build. Une dépendance de développement non livrée n'est pas déclarée comme dépendance runtime.
- Les versions ou licences inconnues restent explicitement inconnues ; aucune valeur n'est devinée.
- La génération locale est déterministe et fonctionne hors ligne. Les enrichissements CVE/licences sont explicites, datés et indiquent leur source et leur fraîcheur.
- SPDX et CycloneDX sont produits selon des versions de spécification déclarées et validés contre leurs schémas.
- La signature du SBOM, l'attestation de provenance et la signature de l'artefact sont trois assertions distinctes ; chacune doit être vérifiée séparément.
- Les SBOM de release sont archivés avec les artefacts et comparables entre versions. Un résultat « sans vulnérabilité connue » n'est jamais annoncé si la base n'a pas été consultée ou est périmée.

Le contrat d'implémentation et ses tests sont suivis par #740 (identité/version CLI) et #790 (SBOM reproductible).
