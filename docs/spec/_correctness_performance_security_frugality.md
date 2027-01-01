# Décision : garanties conjointes de correction, performance, sécurité et frugalité

**Date** : 2027-01-01  
**Statut** : décision d'architecture ; exigences normatives pour les évolutions du runtime et des backends.

## 1. Intention

Le but de Heaven n'est pas simplement d'être portable ou rapide. Il doit pouvoir fournir une exécution élégante dont la correction, la sécurité, les performances et la frugalité sont établies par des arguments vérifiables.

Ces propriétés sont conjointes. Une optimisation qui affaiblit la correction ou la sécurité est rejetée. Une garantie de sécurité qui rend le système inutilisable ou disproportionné doit être réévaluée, sans affaiblir silencieusement le modèle de menace. Une implémentation plus courte n'est pas réputée plus frugale sans mesure.

« Garantie » ne signifie pas une promesse absolue indépendante de l'environnement. Chaque garantie doit préciser son périmètre, ses hypothèses, ses dépendances et son niveau de preuve.

Heaven est conçu comme une suite homogène pour construire des systèmes robustes et performants : langage, Core, compilateur, IR/MIR, runtime, mémoire, réseau, capacités, outils, diagnostics et vérification. Cette cohérence ne signifie pas que tous les composants doivent être fusionnés dans un monolithe. Elle signifie qu'ils partagent des contrats compatibles, une représentation explicite des erreurs et des ressources, des règles de provenance et des critères de validation communs.

Un parcours de bout en bout doit préserver au minimum :
- la sémantique et les informations de types à travers les transformations ;
- l'ownership, les durées de vie et les budgets à travers les appels runtime/FFI ;
- l'autorité des capabilities à travers les adaptateurs et les transferts ;
- l'identité, l'annulation et les échéances des opérations asynchrones ;
- la provenance des diagnostics, mesures et certificats ;
- la distinction entre propriété prouvée, testée, mesurée et non instrumentée.

Une couche ne peut pas déclarer une garantie que la couche suivante ne sait pas préserver ou vérifier. Les adaptateurs spécialisés restent remplaçables derrière des contrats stables.

## 1.1. La suite Heaven : composants distincts, contrats communs

La suite regroupe plusieurs surfaces qui doivent rester cohérentes sans être artificiellement confondues :

| Composant | Responsabilité | Contrat transversal |
|---|---|---|
| **Heaven** | Langage, types, effets, Core et compilation | Sémantique, provenance des diagnostics et fidélité des transformations |
| **River** | Runtime, processus légers, continuations, supervision et I/O | Ownership, identité des tâches, annulation, deadlines, budgets et erreurs |
| **Hab** | Framework applicatif et modèle de composants | Isolation des composants, transitions déterministes, capacités et cycle de vie |
| **Studio** | Édition, navigation, diagnostics et workflows de développement | Cohérence des diagnostics, validation des projets, absence d'accès implicite non autorisé |
| **Outils et distribution** | CLI, tests, benchmarks, packaging, manifests et déploiement | Reproductibilité, provenance, intégrité des artefacts et compatibilité déclarée |

Ces responsabilités sont des frontières d'architecture. Leur présence dans le tableau ne signifie pas que chaque fonction est déjà implémentée ou stable. Le statut livré doit être établi par le code, les tests et les spécifications propres à chaque composant.

Les contrats communs à imposer aux échanges entre composants sont :

- **Identité** : identifiants de processus, requêtes, composants et artefacts non ambigus, avec portée et durée de vie explicites.
- **Ownership** : transfert ou emprunt explicite des buffers, messages, handles et ressources ; aucun transfert implicite de propriété à travers FFI ou RPC.
- **Annulation et échéances** : propagation structurée des cancellation tokens et deadlines, avec résultat explicite lorsque l'opération ne peut pas être interrompue.
- **Autorité** : capacités minimales, non élargies par un adaptateur, vérifiées au point d'utilisation.
- **Erreurs** : représentation structurée commune distinguant au minimum invalidité, refus, indisponibilité, expiration, annulation et défaillance interne.
- **Budgets** : limites de mémoire, CPU, temps, tâches, I/O et réseau transportées ou vérifiées aux frontières pertinentes.
- **Provenance** : chaque diagnostic, résultat de test, mesure et certificat doit identifier son origine et la version de l'artefact concerné.
- **Compatibilité** : versions de contrats et capacités négociées explicitement ; une fonctionnalité absente ne doit jamais être simulée comme disponible.

Une intégration entre deux composants est acceptée seulement si ses conversions préservent ces propriétés ou déclarent précisément les pertes et restrictions. Les adaptateurs navigateur, natifs, WASM et distribués doivent respecter la même sémantique observable ou annoncer leur profil de capacité.

## 2. Principe directeur : sémantique Heaven, mécanismes spécialisés

Heaven définit :
- la sémantique du langage et les effets ;
- le modèle mémoire, ownership, QTT et durées de vie ;
- les processus légers, continuations, supervision et budgets ;
- les capabilities, politiques d'autorisation et contrats d'erreur ;
- les exigences de correction et les obligations de preuve.

La plateforme fournit les mécanismes spécialisés :
- threads/cores et préemption matérielle ;
- primitives atomiques et synchronisation ;
- mémoire virtuelle et protection ;
- I/O, réseau, horloges, entropie et stockage ;
- sandbox et isolation du processus.

Les mécanismes peuvent être natifs, émulés ou restreints. La sémantique observable de Heaven ne doit pas varier sans déclaration explicite de capacité. libc est facultative au niveau architectural et reste un adaptateur possible ; elle n'est ni une spécification de sémantique ni une dépendance obligatoire du Core.

## 3. Correction : obligations avant optimisation

Chaque composant critique doit avoir :
1. un contrat pré/post-condition et invariants ;
2. une description des états et transitions ;
3. une preuve formelle lorsque le modèle et les outils le permettent ;
4. des tests unitaires, propriétés et tests adversariaux ;
5. un oracle indépendant ou une validation différentielle lorsque possible ;
6. une analyse des erreurs, annulations, courses, débordements et épuisement de ressources.

Les transformations compiler/MIR/backend doivent préserver la sémantique. Les passes optimisantes doivent être comparées à une référence indépendante ; les certificats de transformation sont privilégiés lorsqu'ils peuvent être vérifiés à coût raisonnable.

Ne jamais assimiler :
- compilation réussie à correction ;
- test réussi à preuve ;
- test différentiel à preuve universelle ;
- commentaire ou invariant supposé à garantie ;
- résultat de fuzz fini à absence de défaut.

## 4. Sécurité : politique explicite et défense en profondeur

- Les capabilities Heaven expriment l'autorité ; les handles hôtes sont opaques et non forgeables par l'API sûre.
- L'autorisation est vérifiée au point d'utilisation, après transfert et à chaque frontière de confiance pertinente.
- Les adaptateurs ne peuvent pas élargir une autorité reçue.
- Les erreurs « Denied », « Invalid » et « Unavailable » restent distinctes. Un fallback ne peut pas transformer un refus en autorisation.
- Les appels FFI sont des frontières non sûres avec contrats de mémoire, taille, durée de vie, réentrance et threads.
- Les appels bloquants, non annulables ou à durée non bornée sont isolés du scheduler général ou refusés dans les contextes à délai garanti.
- Le sandbox OS/Browser complète les contrôles Heaven ; il ne les remplace pas. Les capabilities Heaven ne remplacent pas l'isolation hôte.

Chaque garantie de sécurité documente le modèle de menace, les hypothèses hôte, les attaques hors périmètre et les limites de la plateforme.

## 5. Performances : budget et preuve expérimentale

Chaque optimisation doit indiquer :
- le coût ciblé et le chemin critique ;
- la baseline et les alternatives ;
- les workloads et plateformes ;
- les versions, options, environnement et répétitions ;
- les résultats bruts, médiane, p95 et dispersion ;
- les régressions et compromis.

Mesures à distinguer : temps CPU, temps mural, latence, débit, allocations, octets demandés, mémoire vivante/pic, RSS, copies, contention, changements de contexte et énergie. Les métriques indisponibles sont « not_collected » ou « not_instrumented », jamais zéro.

Les optimisations sont acceptées si elles préservent les obligations de correction et de sécurité et démontrent un bénéfice pertinent ou une réduction de complexité/coût clairement justifiée. Une micro-optimisation sans preuve de bénéfice ne justifie pas une complexité ou une surface d'attaque supplémentaire.

## 6. Frugalité : minimiser les ressources sans masquer les coûts

Le budget de frugalité couvre :
- mémoire réservée, demandée, vivante et maximale ;
- allocations et copies ;
- threads/workers, réveils et changements de contexte ;
- syscalls/imports hôte ;
- temps CPU et temps mural ;
- énergie, uniquement si mesurée par un compteur fiable ;
- taille des binaires, dépendances et coût de bootstrap.

Le runtime vise un nombre borné de workers et des processus légers Heaven. Il ne crée pas un thread OS par processus par défaut. Les continuations doivent permettre de suspendre et reprendre aux points sûrs ; aucune préemption arbitraire d'une instruction native étrangère n'est promise.

## 7. Portabilité : contrat commun, backends explicites

Cibles à traiter séparément :
- Linux ;
- Windows/Win32 ;
- macOS/Darwin ;
- WASI (version et extensions explicites) ;
- Browser/WebAssembly ;
- freestanding/bare metal.

Pour chaque capacité, publier « native », « emulated », « restricted », « unsupported » ou « unknown », avec preuve et version de plateforme. « unknown » n'est jamais interprété comme supporté. Les différences hôtes sont confinées aux adaptateurs et exposées au programme par des capacités typées.

## 8. Processus de changement obligatoire

Tout patch substantiel inclut :
1. problème et objectif ;
2. faits observés, hypothèses et modèle de menace ;
3. alternatives considérées ;
4. justification ;
5. contrat et invariants ;
6. risques et limites ;
7. tests et preuves ;
8. mesures reproductibles ;
9. statut exact : « testé », « validé par différentiel », « prouvé », « cru », « non mesuré », « non instrumenté ».

Un changement n'est pas déclaré terminé parce qu'il compile. Les validations pertinentes doivent être vertes sur le HEAD exact. Les cibles indisponibles restent explicitement non validées.

## 9. Architecture cible et trajectoire d'autonomie

La chaîne cible est :

Heaven Core → Heaven IR/MIR → runtime Heaven → Platform ABI → backend natif ou host ABI

Le Core, le scheduler logique, les processus légers, les continuations, les contrats de sécurité, les outils de vérification et l'outillage propre au langage doivent migrer vers Heaven. Zig, C, Python et shell restent des moyens de bootstrap transitoires avec trajectoire de remplacement et tests d'équivalence.

Les backends OS peuvent conserver du code minimal spécifique à la plateforme lorsque cela est nécessaire pour accéder aux mécanismes privilégiés. Cette exception ne doit pas contaminer la sémantique du langage ni devenir une dépendance d'exécution générale non justifiée.

## 10. Critères d'acceptation transversaux

- [ ] Le contrat sémantique est explicite et testable.
- [ ] Les invariants mémoire, concurrence et sécurité sont identifiés.
- [ ] Les frontières hôtes et FFI sont documentées.
- [ ] Les capacités sont testées sur les cibles annoncées.
- [ ] Les transformations compiler/backend sont validées par oracle indépendant lorsque possible.
- [ ] Les tests de concurrence couvrent annulation, starvation, fairness et épuisement.
- [ ] Les benchmarks sont reproductibles et n'inventent pas les métriques absentes.
- [ ] Les régressions sont évaluées en même temps que les gains.
- [ ] Les limites et niveaux de preuve sont visibles dans la documentation.
- [ ] Aucun statut « prouvé » n'est attribué à une propriété seulement testée.

## Relations

- _os_boundary.md
- _platform_target_matrix.md
- _runtime_observability_contract.md
- _optimization_decisions_2026-12-30.md
- Issue #1099

Cette décision est normative pour les travaux futurs ; elle ne prétend pas que toutes les garanties sont déjà implémentées ou prouvées.
