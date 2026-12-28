# Green & Fast — principes de conception

**Date** : 2026-12-24  
**Statut** : principes directeurs ; objectifs, non garanties globales.

## Intention

Heaven doit viser simultanément une empreinte sobre et une exécution rapide.
« Green » signifie réduire les ressources consommées : énergie, CPU, mémoire,
allocations, copies, I/O et réseau. « Fast » signifie réduire la durée réelle
d'exécution du programme, sa latence et augmenter son débit. Le démarrage et
la compilation sont suivis séparément comme métriques d'ingénierie ; ils ne
redéfinissent pas FAST.

Ces objectifs ne prévalent jamais sur la correction sémantique, la sûreté des
ressources ou la fidélité aux profils sémantiques des langages importés.

## Principes vérifiables

1. **Mesurer avant d'optimiser.** Toute affirmation comparative doit nommer
   le corpus, la machine, le mode de build, les versions, les paramètres et
   la méthode de mesure.
2. **Séparer les coûts.** Suivre au minimum le temps de build, le temps de
   compilation à froid et incrémentale, le temps d'exécution, le CPU, le pic
   RSS, le nombre et le volume des allocations, ainsi que la taille du binaire.
   L'énergie et la température nécessitent une mesure instrumentée et un
   protocole matériel explicite.
3. **Éviter le travail inutile.** Favoriser les passes fusionnées lorsque
   leur sémantique est préservée, le cache explicite et invalidable, les
   représentations compactes et les parcours linéaires.
4. **Rendre les ressources explicites.** Préférer propriété, durée de vie,
   arènes et réutilisation déterministe aux allocations opaques. QTT et
   Perceus/FBIP sont des pistes structurantes, mais ne doivent être déclarés
   effectifs que là où le vérificateur et le backend les appliquent réellement.
5. **Limiter la complexité du chemin critique.** Le parseur, l'élaboration,
   le lowering et les backends doivent éviter les conversions redondantes,
   les copies de grands arbres et les dépendances qui ne servent pas le
   programme courant.
6. **Préserver une compilation rapide.** Les tests complets restent
   indispensables en CI, mais les boucles de développement doivent disposer
   de tests ciblés, de caches corrects et de diagnostics rapides.
7. **Optimiser les abstractions sans coût caché.** Une abstraction est
   « zero-cost » seulement si le code généré et les mesures le démontrent
   pour le profil concerné.

## Règles d'arbitrage

- La correction et la préservation sémantique passent avant la vitesse.
- Préférer une optimisation locale, mesurée et réversible à une complexité
  globale spéculative.
- Ne pas introduire de GC à balayage comme mécanisme implicite par défaut ;
  tout mécanisme de gestion mémoire doit avoir un contrat documenté.
- Ne pas promettre « zéro allocation », « zéro coût », « plus rapide » ou
  « plus écologique » sans preuve adaptée au périmètre revendiqué.
- Une régression de performance doit être évaluée sur un corpus représentatif,
  pas sur un microbenchmark isolé.
- Les optimisations doivent conserver les tests différentiels et les
  rejets explicites des constructions non prises en charge.

## Interaction avec l'infixe

L'infixe est une priorité de syntaxe de surface, indépendante des choix de
représentation interne. Les expressions Heaven doivent être agréables à lire
et à écrire ; le Core peut conserver des nœuds applicatifs, des tags ou des
formes canoniques préfixées si cela simplifie le compilateur ou l'interchange.
La syntaxe de surface ne doit pas être déformée pour refléter les détails du
backend.

## État de réalisation

Ce document fixe des critères de décision. Il ne prétend pas que Heaven
dispose déjà d'un allocateur sans fragmentation, d'une analyse QTT complète,
d'une compilation incrémentale optimale, d'un runtime sans GC sur toutes les
cibles ou de mesures énergétiques fiables. Chaque capacité doit être évaluée
dans son propre périmètre, avec du code et des tests à l'appui.


## Optimisations concrètes — 2026-12-25

- `Store.apply` : en ReleaseFast, une slice d'arguments externe au pool est copiée directement après réservation ; le snapshot intermédiaire est réservé aux slices qui aliasent le pool. Le mode debug garde son snapshot de validation. Voir la PR #71 et `src/core/expr.zig`.
- `Env.clone` : la capacité de la table est réservée une seule fois avant la copie des bindings, au lieu de laisser les insertions successives provoquer des croissances/rehash intermédiaires. Le test vérifie l'indépendance du snapshot.
- Frames tuple R1 : enfants et résultats partagent une seule allocation contiguë. Voir la PR #72.

Ces changements réduisent des coûts structurels identifiés ; ils ne constituent pas encore un benchmark comparatif. Le gain doit être quantifié sur les corpus représentatifs avant toute affirmation chiffrée.


## Abstractions à coût nul

Une abstraction est *zero-cost* relativement à une implémentation directe de
référence si, après compilation, elle n'ajoute ni allocation, ni indirection,
ni branchement, ni copie, ni travail observable supplémentaire dans le profil
considéré. « Zéro coût » ne signifie pas que l'opération sous-jacente est
gratuite : cela signifie que l'abstraction n'ajoute pas de surcoût.

Règles de conception du langage et du compilateur :

1. Résoudre statiquement les abstractions lorsque types, quantités et
   capacités sont connus à la compilation.
2. Préférer le dispatch statique et les représentations spécialisées sur le
   chemin chaud ; le dispatch dynamique doit être explicite ou justifié par
   un profil sémantique et son coût doit être visible.
3. Les génériques, interfaces, traits, effets et contraintes de capacités ne
   doivent pas imposer un objet boîte, une table virtuelle, une allocation ou
   une copie par défaut. Monomorphisation, effacement de types ou lowering
   direct sont choisis selon le coût total du programme et du compilateur.
4. Les abstractions de ressources doivent se réduire à des transferts de
   propriété, compteurs ou instructions de durée de vie lorsque c'est possible.
   QTT/Perceus ne sont des preuves de coût nul que si le checker et le backend
   appliquent effectivement ces règles.
5. Si un coût ne peut pas être éliminé, l'API doit l'exposer : allocation,
   partage, synchronisation, boxing, suspension, dispatch dynamique ou copie.
6. Vérifier l'absence de surcoût dans le code généré et sur un benchmark
   représentatif. Une annotation `inline`, un type abstrait ou une preuve
   logique ne suffit pas à elle seule.

Cette politique s'applique au langage, aux bibliothèques, au runtime, aux
backends et aux outils de développement. Elle n'autorise jamais à supprimer
une vérification nécessaire à la sûreté ou à la correction.

## Comparaison externe et objectifs mesurables — 2026-12-26

La charte [`_performance_charter.md`](./_performance_charter.md) rend ces principes opérationnels : corpus reproductible, comparaisons Heaven/C/Rust/Zig, axes GREEN (ressources) et FAST (durée d'exécution) séparés, budgets de coût et validation du code généré. L'ambition de dépasser ces références est un objectif, pas un résultat établi.

## Runtime réactif et orienté flux — 2026-12-26

Green & Fast s'applique aussi aux programmes asynchrones et continus : files bornées, backpressure de bout en bout, suspension non bloquante, annulation structurée, fusion des opérateurs purs, allocations liées aux durées de vie et métriques attribuées à leur véritable portée. Mesure, budget, admission et enforcement restent distincts. Voir [`_resource_aware_streams.md`](./_resource_aware_streams.md).

## Comparaison native inter-langages — 2026-12-27

Le premier banc exécutable Heaven/C/Rust/Zig est dans
`bench/compare/`. Il compile les quatre implémentations en natif optimisé,
vérifie leur résultat avant mesure et conserve les commandes, versions,
options, empreintes et données brutes. Il mesure séparément durée d'exécution,
CPU, RSS et énergie package RAPL lorsque disponible. Les allocations et
copies restent non mesurées tant qu'un compteur fiable n'est pas branché.

Cette première tranche est un smoke benchmark comparatif, pas encore un
classement représentatif : les prochains workloads doivent couvrir allocations,
structures de données, chaînes, parsing, I/O et concurrence. L'ambition est de
dépasser C, Rust et Zig sur des workloads publiés et reproductibles, sans
revendiquer de gain avant mesure.


## Benchmark multidimensionnel et streaming — 2026-12-28

Le protocole exécutable de `bench/compare/` étend la comparaison au-delà du temps
et du RSS : CPU, énergie package RAPL, nombre maximal de threads observé, RSS
du groupe de processus échantillonné, lectures/écritures disque, trafic réseau
hôte RX/TX et températures des zones thermiques Linux. Les mesures de
compilation et d'exécution sont séparées. Les compteurs réseau et thermiques
sont explicitement host-wide et ne sont pas attribués au processus. Le nombre
d'allocations et les octets copiés restent indisponibles tant qu'un compteur
fiable n'est pas branché. Les échantillons procfs sont best-effort et peuvent
manquer les pics très courts.

Le chemin `compile-qbe` lit désormais le source par chunks fixes de 16 KiB,
reconstitue seulement la ligne/instruction courante, puis l'envoie au parser
et au lowering. Le fichier source complet n'est plus conservé en mémoire.
Le parseur d'expressions et le texte SSA QBE restent toutefois matérialisés ;
le streaming de ces étapes, le chargement paresseux du code, les flux runtime
et les mesures de latence au premier résultat restent des chantiers distincts.
Le contrat complet est dans [`_green_fast_streaming.md`](./_green_fast_streaming.md).

Cette première instrumentation ne constitue pas encore une mesure thermique
ou réseau isolée au niveau processus. Les comparaisons de ces axes doivent
être réalisées sur runner dédié ou avec compteurs cgroup/perf/hardware adaptés.
