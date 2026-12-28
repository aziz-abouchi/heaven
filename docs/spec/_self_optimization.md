# Auto-optimisation de Heaven

**Statut :** architecture cible et chantier ouvert (#407). Ce document ne revendique pas l'existence d'un optimiseur auto-hébergé complet.

## Principe

Heaven doit optimiser les programmes utilisateurs et sa propre implémentation avec un même pipeline, des contrats de transformation communs et des contrôles de correction identiques. Les cibles internes comprennent le compilateur, les représentations AST/IR/MIR, les backends, le runtime, les bibliothèques et les services de l'écosystème.

L'auto-optimisation n'est ni une auto-modification opaque ni une adaptation silencieuse en production. Une transformation est proposée, justifiée, mesurée, vérifiée, enregistrée et réversible.

## Pipeline cible

1. **Mesurer** un état de référence reproductible et conserver sa provenance.
2. **Analyser** les types, effets, alias, ownership, durée de vie, coûts et invariants pertinents.
3. **Planifier** une ou plusieurs passes avec préconditions explicites et ordre déterministe.
4. **Transformer** une représentation isolée ; le mode dry-run ne modifie jamais l'entrée.
5. **Vérifier** les invariants et la préservation sémantique par preuve, certificat de réécriture vérifié ou validation différentielle précisément bornée.
6. **Mesurer à nouveau** les coûts sur le même corpus et le même environnement.
7. **Décider** en appliquant des seuils indépendants ; rejeter toute régression de correction.
8. **Tracer et conserver** l'artefact, les passes, leurs versions, les preuves, les mesures et la possibilité de rollback.

## Trois axes non fusionnables

- **Correctness** est une contrainte dure : compilation, tests, soundness MIR, vérification, tests adversariaux et comportement différentiel.
- **FAST** mesure séparément la durée de compilation, le démarrage, la latence, le débit et les distributions de temps.
- **GREEN** mesure séparément CPU, RSS, allocations et octets alloués, copies, I/O, réseau et énergie lorsque celle-ci est réellement mesurable.

Aucun score agrégé ne peut masquer une régression sur un axe. Une métrique indisponible est marquée indisponible, jamais estimée.

## Contrat des passes

Chaque passe doit déclarer un identifiant/version stable, les versions IR/MIR acceptées, les analyses requises, ses préconditions, postconditions, effets/capabilities, contraintes d'aliasing et d'ownership, budgets, analyses invalidées, justificatif sémantique, comportement en échec et mesures attendues.

Une précondition inconnue entraîne un refus d'application. Un échec de vérification conserve la représentation précédente. Les passes non fiables ne peuvent pas exécuter automatiquement du code généré et doivent rester sous isolation et budgets de ressources.

## Auto-optimisation du compilateur

Le compilateur et le runtime Heaven deviennent des cibles versionnées du corpus d'optimisation. Les builds bootstrap et les comparaisons entre générations doivent identifier précisément le compilateur hôte, le toolchain, les flags, le commit source et les artefacts. La reproductibilité binaire et l'équivalence sémantique sont deux propriétés distinctes.

Les backends interpreter, QBE et WASM servent à la validation différentielle sur les fragments où leurs contrats sont comparables. Les contre-exemples sont minimisés et conservés comme régressions.

## Déploiement progressif

- Inventorier les optimisations existantes et leurs garanties.
- Stabiliser le corpus et les rapports FAST/GREEN (#408).
- Formaliser le contrat de passe et son validateur (#411).
- Ajouter le corpus adversarial et le bootstrap différentiel (#412).
- Activer d'abord en dry-run, puis sur corpus contrôlé, puis opt-in ; l'activation par défaut exige des preuves et seuils établis.
- Étendre aux bibliothèques et services River/Hab uniquement lorsque les contrats d'effets, d'ownership et de compatibilité sont explicités.

## Critères d'acceptation

- Toute passe activée dispose d'un contrat et de tests de préservation sémantique.
- Les rapports sont reproductibles et affichent provenance, FAST et GREEN séparément.
- Heaven lui-même et les programmes utilisateurs passent par le même pipeline.
- Les régressions de correction bloquent le déploiement ; les régressions FAST/GREEN suivent des seuils distincts.
- Une transformation peut être désactivée et annulée sans perdre l'artefact de référence.
