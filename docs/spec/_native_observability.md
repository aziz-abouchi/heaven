# Observabilité et optimisation natives de Heaven

**Statut :** architecture cible et contrat de conception. Les primitives et outils décrits ici ne sont pas tous implémentés. L'état livré est indiqué séparément.

## Décision

Le modèle de profil, l'analyse, les diagnostics, les commandes, les visualisations et le moteur d'optimisation doivent appartenir à Heaven. Les interfaces OS peuvent rester des adaptateurs bas niveau, mais elles ne définissent ni la sémantique du profil ni la logique d'analyse.

Zig est un outil de bootstrap transitoire. Python et les utilitaires externes peuvent servir à collecter des données ou à vérifier les résultats pendant le bootstrap ; ils ne sont pas la cible de l'architecture.

## État observé

Le module `src/core/profiler.zig` expose des mesures de temps mural, temps CPU du processus, pic RSS et énergie optionnelle. Les champs cycles et instructions sont présents dans le modèle mais ne sont pas encore alimentés.

Dans `src/platform/profiler_linux.zig`, `measureCPU` est une esquisse inachevée de `perf_event_open` : la configuration, la lecture et la fermeture du descripteur ne sont pas réalisées. La lecture RAPL de cet adaptateur ne transporte pas encore le domaine ni `max_energy_range_uj`, donc ne suffit pas à valider un wrap de compteur.

Le wrapper `bench/compare/profile_perf.py` est un diagnostic Linux de bootstrap. Il ne constitue pas l'API native Heaven.

## Architecture en couches

### 1. Surface du langage

La surface doit permettre de composer des scopes et expériences typés, sans imposer un mot-clé avant d'avoir défini sa sémantique. Forme conceptuelle, non grammaire normative :

```heaven
profile "parse-large-json" with [wall, cpu, memory, allocations] do
    parse input
```

Les annotations peuvent exprimer :
- le scope (expression, fonction, acteur, processus, nœud) ;
- les métriques demandées et leur budget de collecte ;
- les conditions de warmup et de répétition ;
- les budgets CPU, mémoire, énergie, latence et réseau ;
- la provenance de l'entrée et les conditions de reproductibilité.

Le résultat est une valeur Heaven typée, inspectable et sérialisable. Une métrique non disponible reste absente/indéfinie selon le type explicite, jamais assimilée à zéro.

### 2. Modèle Core

Chaque observation doit porter :
- identifiant de métrique et version de schéma ;
- valeur, unité et type de mesure ;
- scope : thread, processus, cgroup, package ou hôte ;
- méthode et backend de collecte ;
- horodatage monotone, durée et résolution ;
- provenance : commit, binaire, build ID, workload, configuration ;
- qualité : exact, échantillonné, multiplexé, estimé, indisponible ou invalide ;
- overhead connu ou borne d'overhead ;
- statut et cause d'absence.

Distinguer explicitement :
- compteurs monotones (cycles, instructions, octets) ;
- jauges (mémoire courante, température) ;
- maxima (peak RSS) ;
- histogrammes et quantiles (latence) ;
- spans et événements horodatés ;
- agrégats calculés, avec formule et provenance.

Les valeurs brutes ne sont jamais remplacées par une moyenne ou un agrégat sans conservation des échantillons d'origine.

### 3. Backends de plateforme

Les backends collectent uniquement ce que la plateforme permet :
- Linux : perf_event, procfs, cgroup, RAPL/powercap ;
- Windows : ETW, QueryProcessCycleTime et compteurs de processus ;
- macOS : interfaces système disponibles et outils de diagnostic compatibles ;
- WASI : capacités exposées par le runtime, avec absence explicite des compteurs non exposés.

Les permissions, événements refusés, compteurs multiplexés, lectures manquantes et changements de domaine doivent être visibles. Aucun fallback silencieux vers une valeur nulle.

### 4. Corrélation source et code généré

Le compilateur doit conserver des identifiants stables et une provenance entre source, AST, Core, MIR, IR de backend, symboles et code machine.

Une attribution à une fonction ou ligne source n'est permise que si le mapping est disponible et suffisamment précis. Les échantillons sans symbole résolu restent attribués à un symbole brut ou à une région inconnue.

Pour les profils échantillonnés, les pourcentages sont des estimations statistiques dépendantes de la fréquence d'échantillonnage, du biais et des symboles disponibles. Un flamegraph n'est pas une preuve causale.

### 5. Analyse et moteur d'optimisation

Le moteur analyse les profils pour détecter :
- hotspots CPU, instructions et branches ;
- défauts de cache et localité mémoire ;
- allocations, copies, durée de vie et pression mémoire ;
- contention, changements de contexte et migrations ;
- latence, queues, backpressure et starvation ;
- coûts réseau et sérialisation ;
- énergie et consommation au niveau du domaine effectivement mesuré.

Une optimisation suit une transaction :

1. observer et figer le contexte de mesure ;
2. diagnostiquer et distinguer faits, inférences et hypothèses ;
3. générer plusieurs candidats avec alternatives explicites ;
4. vérifier les préconditions et budgets ;
5. appliquer un candidat dans un espace réversible ;
6. vérifier les sorties, types, propriétés et comportement différentiel ;
7. mesurer avant/après dans un protocole comparable ;
8. accepter ou rollback ;
9. archiver patch, métriques brutes, explication et statut de preuve.

Correction, optimisation et refactorisation partagent ce moteur, mais pas les mêmes critères d'acceptation. Une optimisation doit améliorer une métrique ciblée sans dégrader les contraintes et préserver la sémantique observable. Les tests ne sont pas une preuve formelle ; un candidat mesuré n'est pas automatiquement prouvé.

## Contrat de vérité des métriques

| Mesure | Ce qu'elle signifie | Ce qu'elle ne signifie pas |
|---|---|---|
| Wall time | Durée écoulée du scope | Temps CPU |
| Process CPU | Temps CPU imputé au processus | CPU hôte total |
| Cycles/instructions | Compteurs matériels dans le scope déclaré | Attribution source exacte sans mapping |
| Peak RSS | Maximum de mémoire résidente observé par le mécanisme | Total des allocations |
| Allocations | Événements de l'allocateur instrumenté | RSS |
| RAPL package | Énergie du domaine matériel | Énergie propre au processus |
| Température | Lecture d'une sonde à un instant donné | Puissance thermique dissipée |
| Network bytes | Octets du scope instrumenté | Octets réseau globaux si la portée est process |

Une valeur non mesurée est `null` ou un statut d'indisponibilité typé. Elle n'est jamais remplacée par zéro. Les mesures package ne deviennent pas des mesures par processus par simple soustraction. Une estimation amortie par requête doit être étiquetée comme telle et documenter sa baseline idle.

## Mesurer le profiler lui-même

Chaque campagne doit inclure une paire de contrôles :
- instrumentation désactivée ;
- instrumentation activée.

Publier l'écart de temps, CPU, mémoire et énergie avec les mêmes entrées et le même protocole. Pour les profils échantillonnés, publier fréquence, durée, pertes d'échantillons et paramètres. Le coût du profiler fait partie du résultat.

## Parcours pédagogique

L'apprentissage doit suivre une progression naturelle :
1. mesurer le temps d'une expression ;
2. profiler une fonction et lire un rapport simple ;
3. distinguer wall time, CPU et mémoire ;
4. comparer deux implémentations sur un workload identique ;
5. repérer un hotspot et formuler une hypothèse ;
6. appliquer une optimisation locale ;
7. vérifier la sémantique puis mesurer de nouveau ;
8. examiner un profil d'appels et les correspondances MIR/QBE ;
9. travailler sur acteurs, streams et réseau ;
10. automatiser une expérience reproductible et interpréter ses limites.

Chaque exemple du livre doit préciser son statut (exécutable, conceptuel ou futur), les commandes exactes et les résultats effectivement observés.

## Trajectoire d'implémentation

- P0 : rendre le socle actuel exact sur les unités, domaines, plages, wraps et erreurs.
- P1 : compléter les compteurs Linux avec gestion sûre des descripteurs et tests des permissions/événements.
- P2 : introduire un modèle de spans/événements versionné et export JSON.
- P3 : relier les symboles et profils à source/Core/MIR/QBE.
- P4 : exposer API, CLI, rapports et visualisations en Heaven.
- P5 : porter analyse et moteur d'optimisation en Heaven.
- P6 : retirer les outils de bootstrap devenus redondants.

Les jalons sont indépendants des objectifs de benchmark : une API peut être livrée sans revendiquer une couverture de métriques que le backend ne collecte pas.

## Liens de travail

- #638 : optimisation guidée par profils.
- #719 : workloads runtime, acteurs, mailboxes et streams.
- #721 : coûts de compilation et premier diagnostic.
- #731 : call graphs échantillonnés et mapping source.
- #732 : observabilité et optimisation comme capacités natives de Heaven.
- `bench/compare/README.md` : runner comparatif et protocole actuel.
