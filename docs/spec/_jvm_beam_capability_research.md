# Profils de capacités JVM et BEAM — recherche versionnée

**Date de relevé :** 2026-12-26  
**Statut :** analyse documentaire sourcée, pas encore un profil de build validé ni un backend implémenté.  
**Contrat parent :** [Target-Native First Compilation](./_target_native_compilation.md).

## 1. JVM — profil de référence JDK 25

Sources officielles consultées le 2026-12-26 :
- Oracle, *Virtual Threads*, Java SE 25 : https://docs.oracle.com/en/java/javase/25/core/virtual-threads.html
- Oracle, *Thread*, Java SE 25 : https://docs.oracle.com/en/java/javase/25/docs/api/java.base/java/lang/Thread.html
- Oracle, *Structured Concurrency*, Java SE 25 : https://docs.oracle.com/en/java/javase/25/core/structured-concurrency.html
- Oracle, *StructuredTaskScope*, Java SE 25 : https://docs.oracle.com/en/java/javase/25/docs/api/java.base/java/util/concurrent/StructuredTaskScope.html
- Oracle, *Significant Changes in JDK 25* : https://docs.oracle.com/en/java/javase/25/migrate/significant-changes-jdk-25.html

### Capacités observées

| Capacité | Disponibilité JDK 25 | Compatibilité Heaven | Stratégie candidate |
|---|---|---|---|
| Bytecode JVM, vérification, class loading | Native | Bonne pour exécution et vérification de classes ; ne prouve pas les invariants de types Heaven | Reuse |
| Primitives numériques JVM | Native | À confirmer selon largeur, overflow, conversions et représentation | Reuse / Lower |
| JIT et optimisations runtime | Native | Bénéfice probable pour code chaud ; coûts de warmup et profilage à mesurer | Reuse |
| Heap et GC | Native | Incompatible avec un profil Heaven exigeant zéro GC implicite sans adaptation de représentation | Adapt / Implement / Reject selon profil |
| Platform threads | Native | Pas équivalent à une tâche River légère | Adapt |
| Virtual threads | Standard depuis JDK 21 ; disponibles en JDK 25 | Suspension utile pour opérations bloquantes, pas une préemption générale du calcul CPU | Reuse / Adapt |
| Structured concurrency | Preview en JDK 25 (JEP 505) | Bon modèle de portée/join/cancellation, mais statut preview et sémantique à mapper | Adapt optionnel, version-gated |
| Scoped values | Standard en JDK 25 (JEP 506) | Contexte immuable hérité, pas une mémoire QTT | Reuse conditionnel |
| FFM API | Vérifier le statut exact de la version cible avant usage | Frontière ABI native explicite, ownership/pinning à contractualiser | Adapt |

### Conséquences de compilation

1. **Ne pas confondre virtual thread et continuation River.** La JVM suspend/reprend les virtual threads dans des situations prises en charge, notamment les opérations bloquantes ; elle ne fournit pas un point de préemption arbitraire et portable pour tout code CPU.
2. **Ne pas confondre virtual thread et acteur.** L'isolation, la mailbox, les règles de transfert de messages, la supervision et la politique de redémarrage doivent être définies séparément.
3. **Ne pas utiliser StructuredTaskScope comme socle stable par défaut en JDK 25.** C'est une API preview, donc le profil doit l'activer explicitement et enregistrer le risque de version.
4. **Ne pas annoncer zéro GC sur le heap JVM.** Un profil sans GC doit sélectionner une représentation off-heap/native appropriée, ou rejeter la cible pour ce contrat.
5. Les valeurs primitives, appels directs et spécialisations doivent être préférés aux chemins boxés/réflexifs dans les hot paths, sous réserve d'inspection du bytecode et de mesures.

## 2. BEAM — profil de référence Erlang/OTP 29

Sources officielles consultées le 2026-12-26 :
- Erlang/OTP 29.2, *Processes* : https://www.erlang.org/doc/system/ref_man_processes.html
- Erlang/OTP 29.2, *Efficiency Guide: Processes* : https://www.erlang.org/doc/system/eff_guide_processes.html
- Erlang/OTP, *Design Principles* : https://www.erlang.org/doc/system/design_principles.html
- Erlang/OTP 26, *Garbage Collection* (description du modèle ERTS ; à revalider sur la version build) : https://www.erlang.org/docs/26/apps/erts/GarbageCollection.html

### Capacités observées

| Capacité | Disponibilité BEAM/OTP | Compatibilité Heaven | Stratégie candidate |
|---|---|---|---|
| Processus légers isolés | Native | Très bonne base pour acteurs, si contrat de messages adapté | Reuse / Adapt |
| Scheduler runtime | Native | Ne fournit pas à lui seul la préemption River ni les budgets Heaven | Reuse pour tâches compatibles |
| Mailbox et receive sélectif | Native | Diffère d'une FIFO stricte ; ordre de sélection observable | Adapt ou Implement |
| Links et monitors | Native | Sémantique de signaux, liens et DOWN à mapper explicitement | Reuse / Adapt |
| OTP behaviours et supervision trees | Native | Réutilisation privilégiée si stratégie restart/shutdown compatible | Reuse / Adapt |
| Distribution Erlang et ETF | Native | Excellent point d'interop ; validation de schéma, version et sécurité nécessaires | Reuse / Adapt |
| Heap par processus et GC | Native | Pas de propriété linéaire QTT ; transferts et copies dépendent des termes | Adapt / Implement / Reject |
| NIF et ports | Native interfaces | Frontière à risque : blocage scheduler, crash, ownership mémoire | Adapt contrôlé |

### Conséquences de compilation

1. Le backend BEAM doit cibler en priorité les processus et comportements OTP natifs, au lieu de réimplémenter un second scheduler acteur.
2. Une mailbox Heaven FIFO ne peut pas être remplacée silencieusement par un `receive` sélectif : la sélection d'un message ultérieur peut changer l'observation du programme.
3. Links, monitors et supervision ne sont réutilisables que si les politiques de propagation de panne, redémarrage, arrêt et temporisation correspondent.
4. ETF/distribution sont des frontières d'interopérabilité, pas un format interne universel de valeurs Heaven. Les schémas, versions, tailles et types doivent être contrôlés.
5. Le GC par processus et l'isolation du heap BEAM sont des choix runtime natifs ; ils ne réalisent pas les garanties de propriété QTT. Les profils Heaven doivent choisir explicitement entre accepter ce modèle, adapter les représentations ou refuser la compilation.
6. Les NIF ne doivent pas exécuter de longues opérations bloquantes sur un scheduler normal. Les ports ou mécanismes adaptés doivent être évalués pour les opérations à latence longue ou non sûres.

## 3. Comparaison de sémantique, pas de slogans

| Contrat Heaven | JVM | BEAM | Décision backend |
|---|---|---|---|
| Acteur isolé | Pas natif au sens OTP | Processus natif | BEAM Reuse/Adapt ; JVM Implement/Adapt |
| Tâche bloquante à grand nombre | Virtual threads | Processus BEAM | Reuse selon API et contrat |
| Calcul CPU préemptible à safepoints Heaven | Pas garanti par virtual threads | Scheduler à réductions, mais points et sémantique différents | Adapt/Implement, jamais équivalence supposée |
| Supervision et restart policy OTP | Bibliothèques tierces ou implémentation | OTP natif | BEAM Reuse si compatible |
| Mailbox FIFO stricte | À construire ou bibliothèque | Receive sélectif, non équivalent | Adapt/Implement |
| Ownership linéaire QTT | Non natif | Non natif | Vérification compile-time et représentation adaptée |
| Distribution d'acteurs | Bibliothèques/protocoles JVM | Distribution Erlang native | BEAM Reuse ; JVM Adapt |

## 4. Première vertical slice proposée

### JVM : fonction pure et appel direct

- Source Heaven : fonction arithmétique pure à paramètres et retour entiers.
- Lowering : MIR générique validé → MIR-JVM minimal → bytecode.
- Contrôles : signature/descripteur, vérificateur JVM, appels directs, absence de boxing sur le chemin chaud.
- Oracle : résultat de `run-mir` et version Java de référence.
- Mesures : temps de compilation, taille bytecode, warmup séparé, throughput après warmup, allocations/opérations.

### BEAM : acteur et message

- Source Heaven : acteur avec état typé, message immuable et contrat d'ordre explicite.
- Lowering : acteur Heaven → processus BEAM, protocole de message versionné, supervision OTP si politique compatible.
- Contrôles : FIFO vs selective receive, ordre des messages, arrêt, crash/restart, monitoring, validation ETF.
- Oracle : modèle River de référence et module Erlang OTP natif.
- Mesures : création de processus, mémoire/processus, latence send/receive, débit, copies/GC, coût de l'adaptateur.

Ces slices sont des propositions de test, pas des backends existants.

## 5. Questions bloquantes avant un profil exécutable

- Quelle version JDK exacte sera supportée en première cible (JDK 21 LTS, JDK 25 LTS ou matrice) ?
- Quelle version OTP/ERTS sera épinglée et quelle matrice de compatibilité sera maintenue ?
- Le profil JVM accepte-t-il le GC du heap JVM, ou cible-t-il uniquement des valeurs off-heap pour les modules Heaven sans GC ?
- Quelle politique de mailbox River est requise : FIFO stricte, selective receive déclaratif, ou deux types distincts ?
- Quel contrat de préemption CPU Heaven peut être garanti sur chaque cible, sans prétendre que le scheduler natif a la même sémantique ?

Ces décisions doivent être encodées dans les profils et les tests, pas déduites d'un nom de fonctionnalité.

## 6. Statut épistémique

- Les capacités citées ci-dessus sont des faits documentés par les sources officielles indiquées, dans les versions précises mentionnées.
- Les stratégies Reuse/Adapt/Lower/Implement sont des décisions candidates, pas des mappings validés.
- Aucun MIR-JVM, MIR-BEAM, émetteur bytecode JVM ou module BEAM généré n'est déclaré implémenté.
- Aucun benchmark Heaven/JVM/BEAM n'a été exécuté dans ce travail.
