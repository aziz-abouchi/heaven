# Parallélisme Heaven — roadmap v2

**Statut :** architecture cible et plan de réalisation. Ce document ne constitue pas une déclaration d'implémentation.
**Périmètre :** exécution multi-cœur, compilation parallèle, parallélisme de données et validation CI.

## 1. État réel : concurrence et parallélisme

La concurrence et le parallélisme sont deux propriétés distinctes :

| Propriété | Sens | État vérifiable dans le dépôt |
|---|---|---|
| Concurrence | Plusieurs tâches peuvent progresser par entrelacement | Scheduler mono-coordonnateur et primitives de tâches présents ; intégration de l'exécution à qualifier par backend |
| Préemption sûre | Une tâche CPU-bound peut être suspendue et reprise sans rejouer d'effets | Non garantie ; la capture symbolique actuelle ne constitue pas une continuation d'évaluateur sûre |
| Parallélisme CPU | Plusieurs tâches Heaven s'exécutent simultanément sur plusieurs workers OS | Non implémenté dans le scheduler |
| Parallélisme de compilation | Des unités indépendantes sont compilées simultanément | Pas de DAG incrémental général établi |
| Parallélisme CI | Des validations indépendantes s'exécutent en jobs séparés | Partiellement présent : contrats statiques et build/test sont des jobs distincts |

Ne pas appeler « parallélisme » le simple entrelacement de tâches sur un seul thread. Ne pas appeler « préemption » une suspension par budget qui ne conserve pas un état de reprise réel.

Le document `_preemptive_continuations_qtt.md` est la référence pour la sûreté des continuations. Ses critères P1 à P4 sont des prérequis au transfert concurrent de continuations entre workers.

## 2. Modèle unifié

Les modèles de programmation ne doivent pas créer des runtimes concurrents indépendants :

```text
actors / tasks / futures / streams / data-parallel / search
                         |
             effects + typed protocols
                         |
          tasks + continuations + ownership
                         |
       scheduler + worker-local run queues
                         |
       OS threads / CPU / GPU / remote nodes
```

Le scheduler est le mécanisme d'exécution commun. Les acteurs, tâches structurées, pipelines et opérations de données parallèles sont des abstractions au-dessus de ce socle.

### Invariants transverses

1. **Isolation :** un worker ne modifie pas directement l'état mutable privé d'un autre acteur.
2. **Ownership :** tout transfert inter-worker d'une continuation ou d'une donnée respecte la propriété QTT ; les références partagées mutables exigent un protocole explicite.
3. **Pas de perte ni duplication :** une tâche prête est exécutée au plus une fois à la fois ; une continuation one-shot est consommée au plus une fois.
4. **Pas de réveil perdu :** l'enregistrement d'une attente et l'armement de sa source suivent une transition atomique ou un protocole équivalent.
5. **Équité déclarée :** FIFO, priorité et EDF ont des garanties documentées ; une politique ne doit pas prétendre garantir l'équité si elle autorise la famine.
6. **Budgets distincts :** CPU/fuel, temps mural, mémoire et énergie sont des budgets d'exécution, pas des multiplicités QTT.
7. **Déterminisme observable :** les résultats et traces contractuellement déterministes restent identiques quel que soit l'ordonnancement ; les ordres concurrents non déterministes doivent être explicitement autorisés.

## 3. Chantier A — exécution CPU multi-worker

### A0 — prérequis de sûreté

- Finaliser une continuation détenue par l'évaluateur, one-shot, avec transfert de propriété et reprise exacte.
- Empêcher la réévaluation d'opérandes ayant produit des effets.
- Définir les règles de cancellation et destruction des ressources linéaires.
- Stabiliser les handles Store/Env : génération, pin/retain ou segments immobiles.
- Définir une frontière de safepoint commune MIR/interpréteur/QBE/WASM.

**Gate :** ne pas déplacer une continuation entre workers tant que les tests de double reprise, double destruction, use-after-transfer, cancellation et traces différentielles ne passent pas.

### A1 — worker pool mono-processus

- Un worker OS par unité de parallélisme configurée, avec limite explicite et défaut basé sur le quota CPU disponible, pas seulement sur le nombre de CPU hôte.
- Une file locale bornée par worker.
- Injection queue pour les tâches externes.
- Work-stealing par lots, avec victim selection pseudo-aléatoire déterministe sous seed de test.
- Backoff borné et parking des workers lorsqu'aucun travail n'est disponible.
- Réveil sans lost wakeup, arrêt coordonné et drainage des tâches.
- Pas de verrou global dans le chemin chaud de chaque exécution si une structure locale suffit.

### A2 — scheduling et charge

- Commencer par FIFO local et vol de travail, puis introduire priorité/EDF avec règles de famine.
- Voler des lots plutôt qu'une tâche à la fois pour amortir la synchronisation.
- Ne pas migrer une tâche qui détient des ressources worker-affines sans protocole explicite.
- Mesurer queue depth, steals réussis/échoués, temps d'attente, migrations, context switches, utilisation par worker et latence p50/p95/p99.
- Prévoir un mode à un worker strictement équivalent pour tests déterministes et environnements contraints.

### A3 — acceptance

- Plusieurs tâches CPU-bound indépendantes démontrent une exécution simultanée sur au moins deux workers.
- Une tâche bloquée ne monopolise pas un worker.
- Aucun doublon, perte, corruption de mailbox ni violation d'ownership.
- Arrêt et cancellation terminent sans fuite de ressource.
- Comparaison 1 worker / N workers, avec speedup, efficacité parallèle, consommation mémoire et énergie mesurées.
- Le résultat de benchmark inclut l'affinité, le quota CPU, la charge hôte et les versions.

## 4. Chantier B — compilation parallèle et incrémentale

Construire un DAG de tâches à partir des dépendances réelles, pas un parallélisme forcé entre étapes qui se dépendent.

### Graphe cible

1. Lecture/validation des manifestes et découverte des unités.
2. Lexing/parsing incrémentaux des unités indépendantes.
3. Construction des interfaces et signatures exportées.
4. Élaboration/type-check des unités dont les dépendances sont disponibles.
5. Vérification des obligations de preuve indépendantes.
6. Lowering Core/MIR par unité.
7. Optimisations locales parallèles, puis passes globales explicitement synchronisées.
8. Génération d'objets par cible et édition de liens finale.

### Règles

- Clé de cache content-addressed incluant source, dépendances, interface/types, version du compilateur, cible, options et backend.
- Publication atomique : une unité incomplète ne devient jamais une entrée de cache valide.
- Invalidation par dépendance sémantique, pas uniquement par timestamp.
- Déduplication des tâches identiques en vol.
- Bornes sur mémoire, tâches en attente et objets en vol ; backpressure lorsque les consommateurs ralentissent.
- Les erreurs sont rapportées dès qu'elles sont disponibles, mais l'ordre de sortie reste stable lorsque le contrat CLI le demande.
- Les preuves sont attachées aux artefacts transformés et vérifiées avant publication.
- Le parallélisme ne doit pas modifier l'ordre des effets ni rendre les diagnostics non reproductibles sans déclaration.

### Acceptance

- Tests de builds froids, chauds et incrémentaux.
- Modification d'une unité invalide exactement les dépendants nécessaires.
- Builds parallèles répétés produisent les mêmes hashes d'artefacts lorsque le mode déterministe est activé.
- Mesure séparée du temps jusqu'au premier diagnostic, première unité typée, premier objet et binaire final.
- Mesure du pic mémoire et du nombre de tâches concurrentes.

## 5. Chantier C — parallélisme de données

Fournir des abstractions dérivées du scheduler :

- `pmap` : application indépendante par élément ;
- `preduce` : réduction avec arbre de combinaison défini ;
- `chunked` : partition bornée et équilibrée ;
- pipelines parallèles avec nombre de workers et buffers configurables.

Les opérations doivent déclarer leurs propriétés : pureté, associativité, commutativité, ordre requis, duplication permise et budget de ressources. Une réduction non associative ne peut pas être réordonnée silencieusement. Pour les effets, l'ordre de commit doit être défini.

## 6. Chantier D — validation et CI parallèle

### État et cible

La CI a déjà des jobs indépendants, notamment les contrats statiques et le build/test principal. Le build complet demeure en grande partie séquentiel. Les caches Zig, vendor, Wasmtime et wit-bindgen existent déjà ; le chantier n'est donc pas « ajouter un cache ».

Étapes recommandées :

1. Garder les validations statiques indépendantes en parallèle du build natif.
2. Produire un artefact de build identifié par commit, configuration, target et hash de dépendances.
3. Faire consommer cet artefact par les suites différentielles, intégration, benchmark et documentation qui en dépendent.
4. Séparer les suites réellement indépendantes en jobs, sans reconstruire Heaven dans chaque job.
5. Conserver des gates séparés pour sécurité CI, intégrité des preuves, tests différentiels et scorecard.
6. Publier rapports bruts, métadonnées et résumés comme artefacts immuables.
7. Réutiliser les preuves de test uniquement si leur identité commit/configuration et leurs logs sont vérifiés.

Ne pas paralléliser deux écritures vers le même cache ou répertoire de build. Utiliser des répertoires isolés ou un artefact de build immuable. Ne pas réduire le nombre de tests pour gagner du temps.

### Mesures

- durée totale et durée critique du DAG ;
- temps de queue et temps d'exécution par job ;
- CPU/mémoire consommés par job ;
- cache hit/miss et volume téléchargé ;
- temps de build, tests et transfert d'artefacts ;
- taux de retries et taux d'échec par cause.

## 7. Chantier E — pipeline et distribution

- Les pipelines Producer/Transform/Consumer utilisent des buffers bornés, crédits et backpressure.
- Chaque étage expose débit, queue depth, attente, bytes in flight et stalls.
- La distribution intervient après la stabilisation des continuations, des protocoles et de l'ownership local.
- MPST vérifie les séquences de messages ; les identifiants de nœuds et de processus incluent génération et provenance.
- Les messages et continuations migrés ne transportent que la clôture accessible nécessaire, pas le Store entier.

## 8. Plan de livraison

| Étape | Livrable | Gate |
|---|---|---|
| P0 | Continuation réellement reprenable et ownership stable | Tests one-shot, cancellation, traces différentielles |
| P1 | Worker pool + queues locales + work-stealing | Exécution simultanée et tests de race |
| P2 | Parallélisme de données | Équivalence séquentiel/parallèle |
| P3 | DAG de compilation incrémental | Déterminisme et invalidation exacte |
| P4 | CI build-artifact + jobs consommateurs | Pas de recompilation redondante, preuves conservées |
| P5 | Pipelines et distribution | Backpressure, MPST, migration sûre |

Les étapes P1/P2 peuvent être développées sur des branches de recherche indépendantes, mais P1 ne peut pas contourner P0 pour les continuations migrables. P3 et P4 peuvent progresser en parallèle de P0/P1.

## 9. Mesure et claims

Ne pas annoncer de speedup sur la base du seul temps mural d'une exécution. Publier :
- speedup (S_p = T_1/T_p) ;
- efficacité (E_p = S_p/p) ;
- médiane, p95 et intervalles ;
- CPU, mémoire, énergie et charge hôte avec provenance et scope ;
- résultats et hashes de sortie ;
- nombre de workers réellement actifs.

Un résultat avec un seul worker est une mesure séquentielle. Un test de concurrence ne prouve pas le parallélisme multi-cœur. Une accélération de CI par plusieurs processus ne prouve pas que le runtime Heaven est parallèle.

