# Pilotage des chantiers Heaven — cinq rails

**Date de synchronisation :** 2026-12-27
**Baseline :** `main` après les fusions #285 (ExactQuantity) et #286 (Hab Behavior/Event), commit `971c5e5e5fb5d1cfc32d3b04a46cba077dc711e3` (2026-12-27).
**Règle :** avancer en parallèle avec des lots indépendants, des contrats stables et des niveaux de garantie explicites.

## Rails

| Rail | Périmètre | Critère de passage |
|---|---|---|
| **A — Fondation** | Core, MIR, représentations typées, backends, différentiel, compilation vérifiée et noyau cubique | CI de référence verte ; chaque forme MIR est testée ou explicitement rejetée ; noyau limité et auditable |
| **B — Langage** | syntaxe infixe, clauses équationnelles, élaboration, HKT, QTT, stdlib, preuves et HIT | règles de formation/élaboration explicites ; exemples exécutables ou rejets précis ; spécialisation et exhaustivité testées |
| **C — River / Hab** | continuations, effets, scheduler, acteurs, Heaven OTP, supervision, préemption, distribution, observabilité et Workbench | parcours local de bout en bout avec ownership, annulation, budgets, traces et mesures fidèles |
| **D — Recherche fondamentale** | HoTT cubique, CAT, mécanisation, sémantique, calcul différentiel et preuves | spécification ou prototype isolé ; aucune modification implicite du chemin stable |
| **E — Sciences et ingénierie** | métrologie, unités, incertitude, causalité, provenance, modèles disciplinaires, simulation et validation empirique | objets sémantiques typés, hypothèses et limites explicites, corpus reproductibles, provenance et mesures ; aucune prétention de preuve sans mécanisation |

## Convergence

- **Heaven** porte la syntaxe, les types, les effets, les invariants de propriété, les représentations sémantiques et les preuves.
- **River** porte l'exécution : tâches, continuations, ordonnanceur, acteurs, supervision, ressources et transport.
- **Hab** porte l'atelier : édition, dialogue, projets, compilation, tests, revue, visualisation et observabilité.
- **Artifact** (`src/core/artifact.zig`) est l'enveloppe d'échange versionnée. Pas de second registre d'artefacts.
- **KnowledgeStore** et les moteurs existants restent propriétaires de leurs données. Pas de second CAS, e-graph, ontologie ou magasin conversationnel.
- **Zig** est un bootstrap/adaptateur transitoire. Chaque composant Zig doit avoir une trajectoire Heaven-native ou une justification de primitive hôte.
- Les événements et mesures Hab sont versionnés, horodatés, sourcés et marquent leur disponibilité/précision. Une donnée absente n'est jamais un zéro.
- Le philosophe/agent propose ; il ne modifie pas seul le dépôt, ne fusionne pas, ne déploie pas et ne change jamais la base de confiance.

Voir `_integration_contracts.md`, `_runtime_execution_audit.md` et `_heaven_otp_hkt_hit.md` pour les contrats détaillés.

## Contrat transversal Green & Fast / dualité / preuves

Le contrat détaillé est dans `_green_fast_bidirectional_proof_contract.md`. Il s'applique aux cinq rails sans créer un sixième compilateur ni un second magasin d'artefacts.

- Le chemin d'exécution reste compact et ne lance pas de recherche de preuve.
- Le chemin de certification vérifie des certificats locaux, versionnés et liés aux profils sémantiques.
- Le chemin de recherche (SMT, SAT, CAS, e-graphs, induction) produit des témoins, jamais une certification par autorité propre.
- Les traductions déclarent leur classe : exacte, modulo normalisation, partielle ou avec perte.
- Les dualités déclarent leurs objets, morphismes, lois, domaines et preuves.
- Le mode rapide ne peut pas produire un statut `[PROVED]`. Les artefacts de production soumis à une exigence formelle doivent passer le mode certifié.

**Critère commun :** aucun composant ne peut être promu `formally_proven` sur la seule base de tests, de fuzzing, de hashes ou d'une CI verte.

## Chantiers parallèles actifs

| Chantier | Rail | État vérifié au 2026-12-27 | Prochaine sortie |
|---|---|---|---|
| Noyau cubique / HoTT | A/D | fondation et audit cubiques documentés ; aucun noyau HoTT complet ni univalence computationnelle prouvée revendiqués | mécaniser une règle de calcul cubique dans un noyau indépendant |
| HKT / HIT / Heaven OTP | A/B/C/D | contrats d'architecture existants ; intégration native complète non établie | kind system minimal, HIT admissibles, comportements et supervision vérifiables |
| River | C | scheduler possède un jeton de continuation opaque, génération et reprise one-shot dans la PR #291 ; capture/restauration machine non intégrée | relier le handle à l'objet Continuation et à son propriétaire runtime |
| Hab | C | runtime réactif fusionné (#269), Behavior/Event fusionné (#286) ; IDE, renderer et debugger restent incomplets | composants, SSR, routage et observabilité sur les événements réels |
| Bootstrap / self-hosting | A/C | frontière Zig transitoire documentée ; compilation Core/MIR/QBE entièrement auto-hébergée non atteinte | inventaire de migration par composant et première tranche Heaven-native |
| BCE / providers | A/E | profils d'hôte et planification atomique fusionnés (#277) ; résolution multi-provider et exécution dynamique non implémentées | connecter les exigences de capacités au MIR/backend |
| Target-Native First | A | profils JVM/BEAM/JS documentés dans la consolidation #291 ; backends JVM/BEAM non opérationnels | vertical slice JVM ou BEAM avec sémantique et round-trip mesurés |
| Compilation certifiée | A/D | vérificateur indépendant d'une réécriture locale MIR candidat dans #291 ; aucune préservation globale démontrée | lier le témoin au bloc/fonction, à la dominance et aux artefacts canoniques |
| Sciences / métrologie | E | `Rational` et `ExactQuantity` fusionnés (#285) ; intervalles rationnels exacts candidats dans #292 | propriétés, unités composées et provenance des mesures |
| Pattern dispatch | B | cascade ordonnée existante ; exhaustivité et inaccessibilité des clauses à étendre | tests exhaustivité, clauses inaccessibles, gardes et effets |
| QTT / mémoire | A/B/C | signatures et prototypes existants ; enforcement complet non établi | multiplicités MIR, ownership et régions de bout en bout |

## État des PR synchronisées

| PR | État vérifié au 2026-12-27 | Suite |
|---|---|---|
| #264 — contrat Green & Fast / dualité | fusionnée | appliquer aux implémentations et aux profils sémantiques |
| #265 — fondations scientifiques | fusionnée | étendre quantités, incertitude et provenance |
| #266 — validateur MIR SSA V1 | fusionnée | brancher progressivement les contrôles sur les frontières de certification |
| #269 — runtime réactif Hab | fusionnée | poursuivre composants et intégration serveur |
| #277 — BCE profils + batch planning | fusionnée | connecter le planner au choix effectif des backends |
| #285 — rationnels et ExactQuantity | fusionnée (`878e492`) | compléter les intervalles exacts |
| #286 — Hab Behavior/Event | fusionnée (`7a0c860`) | ajouter composition temporelle et scheduling River |
| #291 — architecture, certificat MIR et leases River | ouverte ; CI en cours sur le HEAD `08ce5df` | valider la CI complète puis fusionner |
| #292 — ExactBoundedQuantity | ouverte ; CI en cours sur le HEAD `741cd4f` | valider la CI complète puis fusionner |

Les PR #287/#288/#289 sont remplacées par #291 ; #290 est fermée comme doublon. Les SHA et runs GitHub sont l'autorité en cas de divergence. Une CI verte ne prouve pas la correction sémantique ; un test différentiel n'est pas un théorème.

## Règles anti-interférence

1. La baseline Core/MIR/différentielle est bloquante pour toute fusion qui la touche.
2. Chaque lot modifie ensemble le code, les tests et la documentation de son niveau.
3. Une capacité est marquée `planned`, `prototype`, `partial`, `implemented`, `tested`, `demonstrated` ou `formally_proven`. Une spécification ne vaut pas implémentation.
4. Le rail D ne modifie pas le comportement par défaut du compilateur/runtime sans preuve, tests et décision explicite.
5. Les prototypes River progressent indépendamment, mais leur intégration passe par les contrats de tâches, effets, propriété et ressources.
6. Les benchmarks distinguent les mesures, calculs et estimations. Une amélioration algorithmique n'est pas un gain mesuré.
7. Après une fusion, les branches dépendantes sont resynchronisées et leurs contrôles CI relancés.
8. Ne pas annoncer de travail en arrière-plan : une opération n'est faite qu'après confirmation de son résultat.

## Politique de travail

- Garder au plus deux lots réellement actifs par rail ; le backlog reste libre.
- Préférer des PR indépendantes, de taille cohérente, avec HEAD et CI identifiables.
- Ne pas merger une PR draft avant revue, CI verte sur le HEAD exact et vérification de la mergeabilité.
- Après une fusion, resynchroniser les branches dépendantes et vérifier les changements de base.
- Ne pas prétendre à du travail en arrière-plan : une opération n'est annoncée comme faite qu'après confirmation du résultat.

## Exigence transversale : compilation/transpilation bidirectionnelle

Toute intégration cible doit spécifier le chemin Heaven → cible et le chemin cible → Heaven. Les transformations ne sont pas présumées inverses : chaque paire déclare sa fidélité (Exact, Normalized, Partial, Lossy), ses lois de round-trip, sa provenance, ses métadonnées résiduelles, ses pertes et ses tests sémantiques. Le contrat normatif est `docs/spec/_target_native_compilation.md`. Cette exigence s'applique à toutes les cibles et tous les formats, y compris QBE et WASM.

## Typed MIR M0 — état au 2026-12-27

| PR | Rail | État vérifié | Prochaine sortie |
|---|---|---|---|
| #256 — Typed MIR M0 sur main courant | A/B | index stable des signatures Core, liaison vérifiée à `FnDef`, projection `signatureParameter(store, index)` vers le registre canonique avec quantité QTT et type-expression Core ; tests de conservation CoreLowerer et intégration ajoutés ; CI du HEAD à suivre | table `Reg -> ValueInfo` pour résultats d'instructions, appels et phi ; propagation dans les transformations ; validation SSA typée |

Cette tranche ne revendique pas une MIR entièrement typée : seuls les paramètres de fonctions utilisateur ayant une signature déclarée sont projetables. Les valeurs de résultat et les jonctions de contrôle restent à couvrir. Le contrat d'architecture est décrit dans `_mir_typed_values.md` et l'audit d'implémentation dans `_mir_typed_m0_audit.md`.




## Versionnement de l'écosystème — 2026-12-27

La convention publique est SemVer 2.0.0. Les versions candidates de la roadmap sont des objectifs de release, jamais des tags ou déclarations de stabilité automatiques. La politique normative est `_versioning_policy.md`.

Heaven, River, Hab, la stdlib, les ABI, les formats d'artefacts et les protocoles possèdent des versions indépendantes. Un bundle distribué doit déclarer sa matrice de compatibilité. Les incréments techniques M*/R*/H*/P*/I*/BCE sont des identifiants de lots, pas des versions publiques.

**Baseline de cette mise à jour :** main après fusion du socle scientifique, commit `201946c848d25b4ec13fe34512cc84bb05229e23`. Les branches de travail doivent être resynchronisées après chaque fusion ; les SHA et runs CI sur le HEAD exact sont l'autorité.
