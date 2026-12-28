# Contrat commun des résultats de raisonnement

**Statut :** contrat de représentation implémenté ; l'orchestration native RDFS/Prolog/miniKanren est décrite dans [_reasoning_orchestrator.md](./_reasoning_orchestrator.md).

## Objectif

miniKanren, Prolog et le moteur d'ontologie doivent pouvoir contribuer à l'assistance au développement sans fusionner leurs algorithmes ni perdre l'origine des résultats. Le contrat `src/knowledge/reasoning.zig` fournit une représentation commune minimale des éléments de preuve et une vue en lecture seule du `KnowledgeStore`.

## Distinctions obligatoires

- **Source assertion** : fait fourni ou importé ; sa provenance est conservée.
- **Conséquence logique** : résultat dérivé par une règle ou un solveur.
- **Inférence ontologique** : résultat de règles RDF/RDFS/OWL.
- **Certificat externe déclaré** : assertion provenant d'un outil externe ; ce statut ne vaut pas vérification locale.
- **Preuve vérifiée localement** : statut réservé à un parcours effectif par un vérificateur de confiance.

Le statut historique `Assertion.Status.certified` est donc importé comme `externally_claimed`, jamais comme `kernel_checked`. Les valeurs du contrat sont des données descriptives, pas un mécanisme d'authentification : un consommateur ne doit jamais faire confiance à un champ reçu d'un pair ou d'un solveur sans passer par le vérificateur. Le plafond de confiance est une politique du code hôte, non une valeur choisie par l'adaptateur.

## Préservation de provenance

Une preuve dérivée doit conserver :
- l'identifiant versionné de la règle ;
- les références des prémisses et le snapshot source ;
- l'identité du moteur lorsqu'elle est connue ;
- le type de résultat et son niveau de confiance.

Le contrat ne devine pas le moteur d'origine : une assertion générique du KnowledgeStore reste attribuée au KnowledgeStore. Les sources explicitement RDFS/OWL, SMT, Lean, Rocq ou LLM reçoivent respectivement les identités ontologie, solveur SMT, Lean, Rocq ou LLM. Cette attribution décrit la provenance déclarée ; elle ne certifie pas le résultat.

## Périmètre actuel

Implémenté :
- types `Engine`, `Outcome`, `Trust` et `Evidence` ;
- identités distinctes pour moteurs SMT et Lean/Mathlib ;
- conversion conservatrice d'une assertion en evidence ;
- vue read-only du KnowledgeStore ;
- consommation par l'orchestrateur natif avec copie des prémisses et provenance du moteur imposée par le registre ;
- plafond de confiance contrôlé par l'hôte, `untrusted` par défaut et `inferred` uniquement pour l'adaptateur RDFS intégré ;
- tests distinguant faits importés, inférences et certificats externes.

Non implémenté :
- adaptateurs de services externes (SMT-LIB/Z3/cvc5, Mathlib/Lean, LLM et recherche sémantique) ;
- exécution concurrente, délais et annulation ;
- preuve complète des dérivations et vérification kernel ;
- liaison aux holes, tactiques, TypeRegistry et E-Graphs ;
- protocole d'échange et vérification des résultats via WebRTC.

Les moteurs gardent leurs modèles et stratégies propres. Le contrat commun normalise uniquement la description, la provenance et le statut des résultats.


## Évidence d'amélioration, correction et optimisation

Le moteur d'amélioration réutilise le contrat de provenance sans assimiler ses différents résultats :

- **Défaut observé** : écart reproductible à une spécification, invariant ou propriété déclarée.
- **Hypothèse causale** : explication candidate, avec éléments favorables et contradictoires ; elle reste non prouvée.
- **Correction candidate** : transformation visant la conformité à la spécification.
- **Optimisation candidate** : transformation devant préserver le comportement observable et démontrer un gain mesuré.
- **Évidence de vérification** : reçu typé, tests, différentiel, audit de sécurité, kernel ou benchmark, chacun avec son vérificateur et son périmètre.
- **Résultat accepté** : candidat dont toutes les gates exigées par son objectif et sa politique ont été satisfaites.
- **Régression** : échec post-acceptation relié au changement qui l'a introduite.

Chaque événement doit référencer le snapshot source, le digest du candidat, l'origine du code, l'objectif du changement, la version de la règle ou du contrat, les artefacts de reproduction et les reçus correspondants. Les liens causaux sont explicites : un diagnostic peut avoir plusieurs hypothèses ; une hypothèse peut produire plusieurs candidats ; un candidat peut recevoir plusieurs résultats de vérification ; un rollback ne supprime pas l'historique.

Une mesure de performance n'est pas une preuve de correction. Une correction qui modifie le comportement doit être jugée contre la spécification, pas contre le comportement défectueux de la baseline. Une optimisation doit préserver le comportement observable et fournir une comparaison mesurée. Les résultats statistiques, le corpus, l'environnement, les paramètres et le harness devront être conservés comme artefacts vérifiables.

Les faits observés, hypothèses, décisions de politique, mesures, résultats de tests et preuves formelles restent des catégories ontologiques distinctes. Aucun résultat produit par le modèle interne, Prolog ou miniKanren ne peut devenir automatiquement une assertion fiable ou une preuve.


## Explicabilité des décisions de transformation

Toute correction, optimisation ou refactorisation doit publier une explication structurée, reliée au digest du candidat et au digest de son dossier d'évidence. Le contrat sépare le problème/objectif, les faits observés, les inférences, les hypothèses, les garanties formelles, la justification, les alternatives rejetées, les effets attendus, les risques et le plan de validation. Ces catégories ont des statuts épistémiques distincts : une hypothèse ne devient pas un fait par répétition, et une explication n'est pas un certificat.

Le digest de décision protège l'intégrité de l'explication liée à une autorisation ; il ne certifie pas sa véracité. Les artefacts référencés doivent être conservés séparément et vérifiés par leurs consommateurs. L'historique causal doit permettre de remonter d'un changement à son diagnostic, à ses hypothèses, aux éléments qui les soutiennent ou les contredisent, aux alternatives et aux résultats de validation.


Le dossier d'évidence d'une transformation peut exposer des références typées bornées : fait observé, support d'inférence ou d'hypothèse, certificat formel, résultat de test, différentiel, benchmark, source, analyse d'alternative ou de risque. Chaque référence lie le digest de l'affirmation au digest de l'artefact. Le scellement de l'explication protège ces liens contre les modifications ultérieures ; il ne remplace pas la résolution de l'artefact, l'authentification de sa provenance ni la vérification de son contenu.
