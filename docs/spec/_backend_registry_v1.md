# Backend registry v1: état réel et admission des cibles

**Statut :** première implémentation Heaven-native du registre des backends et des profils d'hôte. Ce registre ne constitue pas un émetteur de code ni une preuve de couverture MIR.

## Problème

Le dépôt mélangeait plusieurs niveaux sous le terme « backend » :

- QBE et WAT consomment la MIR et émettent une représentation cible ;
- C et JavaScript disposent de générateurs depuis des expressions, pas d'un lowering MIR ;
- x86-64, ARM64 et RISC-V sont des cibles d'assemblage QBE, pas trois émetteurs indépendants ;
- LLVM est un vestige de recherche, pas un backend utilisable ;
- JVM et BEAM sont des cibles d'architecture sans émetteur ;
- LaTeX est un export de représentation, pas une cible d'exécution.

Sans registre commun, une sélection CLI ou un manifeste peut annoncer une cible qui ne possède aucun chemin d'émission effectif.

## Implémentation

Le module lib/backend/registry.hvn fournit une source de vérité Heaven-native pour :

- l'identité stable de chaque cible ;
- la nature du chemin existant (MIRBackend, ExprExporter, QBEArchitectureTarget, PlannedBackend, ResearchBackend, RenderExporter) ;
- le niveau de maturité observable ;
- la présence d'un émetteur MIR ;
- la distinction backend / profil d'hôte ;
- l'admission fail-closed des couples backend/profil actuellement reconnus.

Le fichier tests/test_backend_registry.hvn couvre les classifications, les identifiants stables et les refus de profils non pris en charge.

## Matrice initiale

| Cible | Chemin actuel | Maturité déclarée | Étape nécessaire |
|---|---|---|---|
| QBE | src/backend/mir_qbe.zig | émetteur MIR, couverture partielle | migrer l'émetteur vers Heaven, élargir les opcodes, conserver oracle différentiel |
| WASM | src/backend/mir_wat.zig | émetteur MIR/WAT, couverture partielle | migrer vers Heaven, séparer freestanding / Preview 1 / Component Model |
| C | src/codegen/expr_c.zig | export depuis Expr | créer C-IR ou un lowering MIR explicite, ABI et tests différentiels |
| JavaScript | src/codegen/expr_js.zig | export depuis Expr | JSIR, BigInt i64 exact, CFG/phi, imports déclarés et profils d'hôte |
| LLVM | src/legacy/vessel/llvm_gen.zig | recherche/legacy | décision dédiée, IR versionnée, toolchain épinglée et validation |
| JVM | aucun émetteur | planifié | JVMIR, vérification bytecode, classfile/ABI et tests sur JVM épinglée |
| BEAM | aucun émetteur | planifié | BEAMIR, sémantique processus/messages/yield, OTP et tests sur BEAM épinglée |
| x86-64 / ARM64 / RISC-V | cibles QBE | cible d'architecture seulement | distinguer sortie assembleur QBE et éventuel backend natif Heaven |
| LaTeX | src/codegen/expr_latex.zig | export non exécutable | conserver hors de la matrice des backends exécutables |

Les états sont intentionnellement conservateurs. « Émetteur MIR » ne signifie pas couverture complète des instructions, des fonctions, des types, des effets ou des capacités. « Profil accepté » ne signifie pas que l'hôte a accordé les permissions requises.

## Architecture cible

Tous les backends doivent consommer une MIR commune validée, puis utiliser leur Target IR dédié lorsque les contraintes de la cible l'exigent :

    Heaven source
      -> typed Core
      -> common MIR + validator
      -> target legality / capability gate
      -> Target IR (QBEIR, WasmIR, JSIR, JVMIR, BEAMIR, ...)
      -> ABI / host profile
      -> artifact
      -> independent validation and differential execution

Le backend ne peut pas effacer silencieusement les types, effets, ownership, quantités QTT, continuations ou capabilities. Une instruction non prise en charge doit produire un diagnostic précis avant émission.

## Ordre d'implémentation

1. Stabiliser le contrat commun MIR, ses types, ses terminateurs, les effets et l'ownership.
2. Migrer QBE et WASM existants vers des émetteurs Heaven-native, en gardant Zig comme oracle temporaire.
3. Implémenter JSIR et son backend JavaScript, puis C comme cible d'interopérabilité/portabilité.
4. Ajouter JVMIR et BEAMIR comme deux backends distincts, sans confondre JVM threads et acteurs River ni BEAM processes et threads.
5. Décider LLVM seulement après comparaison mesurée avec QBE et les cibles natives.
6. Traiter x86-64/ARM64/RISC-V comme profils d'architecture ou backends natifs séparés selon les résultats, pas comme doublons de QBE.
7. Ajouter reverse lowering/import et fidélité Exact, Normalized, Partial ou Lossy pour chaque cible.

## Sécurité et frugalité

- L'admission de cible est fail-closed.
- Les profils d'hôte ne confèrent aucune permission.
- Les imports et capabilities sont déclarés, typés et vérifiés.
- Aucun fallback vers l'interpréteur n'est permis après un échec d'émission.
- Les versions d'ABI, runtime, toolchain et Target IR sont verrouillées dans les artefacts.
- Les coûts de lowering, émission, runtime, allocations, copies, taille et énergie sont mesurés séparément.
- Les chemins natifs conformes sont préférés aux émulations, sans sacrifier correction ni sécurité.

## Limites de cette tranche

Cette tranche ajoute un registre et ses tests en Heaven. Elle ne migre pas encore les émetteurs Zig, ne crée pas JSIR/JVMIR/BEAMIR et ne rend pas les cibles planifiées opérationnelles. La CI exacte de la PR doit confirmer la compilation et les tests. Aucun gain de performance, de mémoire ou d'énergie n'est revendiqué.
