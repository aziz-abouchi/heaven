# Thin Bridge MIR → Heaven → QBE

> **Statut au 2026-12-31 — PR #1068 ouverte, non fusionnée.** Cette page décrit le contrat visé et l'état observé sur la branche de travail. Elle ne transforme pas un test en échec en capacité livrée sur `main`.

## Objectif architectural

Le backend QBE doit progressivement devenir un consommateur d'un MIR construit et transformé par Heaven, et non rester une chaîne de génération dont la logique principale est écrite en Zig.

Le Thin Bridge est une frontière minimale :
1. le compilateur hôte fournit au moteur Heaven une représentation MIR fidèle ;
2. Heaven évalue son émetteur écrit en `.hvn` ;
3. l'émetteur produit du QBE IL ;
4. le validateur et les tests indépendants contrôlent la structure, les résultats et les rejets.

La présence d'un pont Zig n'est pas, à elle seule, une rupture d'autonomie : à ce stade il sert d'adaptateur d'AST et d'amorçage. La cible est de réduire ce code hôte jusqu'à ce que le pipeline de compilation puisse être amorcé puis reconstruit par Heaven.

## Responsabilités et invariants

| Couche | Responsabilité | Invariant |
|---|---|---|
| MIR | Représentation intermédiaire source de vérité | Instructions, blocs, terminators, registres et constantes conservent leur sens |
| Thin Bridge | Construire les valeurs/ADT Heaven correspondant au MIR | Aucun changement de sémantique, d'ordre ou d'arité |
| Émetteur Heaven | Transformer MIR en QBE IL | La logique d'émission appartient au code Heaven |
| QBE | Abaisser QBE IL vers l'assembleur cible | QBE n'est pas présenté comme le compilateur Heaven |
| Linker/ABI | Produire l'exécutable et résoudre les symboles externes | ABI, symboles et dépendances explicitement documentés |
| Validation | Comparer les résultats et vérifier les rejets | Aucun fallback silencieux ni affaiblissement des contrôles |

### Fidélité des constructeurs ADT

Chaque constructeur utilisé par le pont doit respecter exactement son arité déclarée. Un écart doit produire un diagnostic qui nomme le constructeur, l'arité attendue et l'arité reçue. Il ne faut ni tronquer les arguments, ni compléter avec des valeurs par défaut, ni contourner le contrôle.

Les tests du pont doivent vérifier :
- la forme et l'arité des nœuds construits ;
- l'égalité structurelle des AST, indépendamment des identifiants internes ;
- le traitement des listes récursives et des constructeurs imbriqués ;
- les erreurs d'arité et les noms de constructeurs dans les diagnostics ;
- la sortie QBE sur des fonctions représentatives (constantes, allocation, opérations, branches, appels et retour).

## État observé de la PR #1068

Branche : `chore/dismantle-vessel-phase3-2026-12-31`.

- L'émetteur Heaven est ajouté dans `src/selfhost/compiler/mir_extended_v4.hvn`.
- L'adaptateur et les constructeurs MIR sont dans `src/selfhost/compiler/mir_to_heaven.zig`.
- Le test E2E `Thin Bridge E2E: MIR to QBE via Heaven emitter` charge les définitions, construit un MIR via le Store, appelle `emit_fn` et attend du QBE.
- Le chargement ignore désormais les déclarations `test` internes du fichier de définitions.
- Le test E2E a révélé `error.ArityMismatch`. L'inspection du pont a identifié `mkMirFn` : l'ADT `MirFn` attend trois champs (`String`, `StrList`, `InstrList`), mais l'ancien helper ne lui passait qu'un seul argument. Les champs `String` étaient également construits comme symboles. Le commit `eb817da3` corrige l'arité, utilise des littéraux String et compare les AST via `expr.structuralEql`. Ce correctif reste à exécuter ; le contrôle d'arité demeure strict.
- Le diagnostic a été enrichi pour afficher le nom du constructeur. L'instrumentation doit rester compilable sur les cibles freestanding.

**Validation CI :** le run #6588 associé au commit `1661ecaae60715526de05828964340a5c9b4d091` échoue encore pendant la compilation `wasm32-freestanding`, avant les tests. Les traces montrent des références à `std.Thread` et `std.posix` issues du chemin de journalisation. Un correctif ultérieur rend les références à `platform.debug.print` conditionnelles dans un bloc `comptime` non-freestanding (commit `b12d77d5116ac13ca86e292e2c44e5c6cbf21532`). **Ce correctif n'est pas encore validé par un run CI dans cette photographie.** Le résultat E2E reste donc non validé.

### Extension du corpus partagé C03

Le corpus `tests/backend/mir_qbe_common.tsv` est désormais commun aux deux
chemins et couvre une séquence arithmétique et binaire avec constantes, division,
multiplication, reste, soustraction, AND, OR, décalage gauche et décalage
arithmétique à droite :

```text
const_int|x|100
const_int|y|2
const_int|z|3
div|tmp|x|y
mul|tmp2|tmp|y
rem|tmp3|x|z
sub|result|tmp2|tmp3
band|tmp3|result|z
bor|tmp2|tmp3|y
shl|tmp|tmp2|y
shr|result|tmp|y
ret|result
expected|3
```

Le test Zig construit le MIR, l'exécute avec l'interpréteur, émet QBE, puis
compare l'exécution native au résultat attendu. Le test Thin Bridge lit le
même fichier, construit les instructions Heaven et vérifie la sortie QBE
émise par Heaven. Les parseurs du corpus ont été étendus pour `div`, `mul`, `rem`, `sub`,
`band`, `bor`, `shl` et `shr`. Le décalage droit est abaissé en `sar`,
conformément au contrat MIR (décalage arithmétique). Cette extension augmente la couverture de génération, mais ne prouve
pas encore l'équivalence native du binaire Heaven : le test Thin Bridge valide
le QBE avec le parseur QBE réel et compare les instructions attendues ; la
parité native Zig/Heaven reste à implémenter.

**État d'exécution :** C03 est ajouté au code et au corpus, mais n'a pas encore
été exécuté dans cette session. Il ne doit pas être marqué comme passant.

## Conditions d'acceptation avant fusion

- [ ] La compilation native et `wasm32-freestanding` passe.
- [ ] Le test Thin Bridge E2E passe et vérifie une sortie QBE non vide et structurellement valide.
- [ ] Les tests de fidélité AST et les contrôles d'arité passent.
- [ ] Les tests MIR soundness, les tests QBE et le corpus différentiel passent.
- [ ] Aucun diagnostic de test n'est masqué et aucun rejet n'est remplacé par un succès permissif.
- [ ] Les checks CI requis sont tous terminés et verts sur le HEAD exact de la PR.
- [ ] Les livres et les documents de statut distinguent clairement la capacité sur la branche de ce qui est livré sur `main`.

## Trajectoire d'autonomie

1. **B3.3 — Thin Bridge E2E :** MIR réel → AST Heaven → émetteur Heaven → QBE IL.
2. **Durcissement :** couverture des instructions MIR, diagnostics, fuzzing différentiel et validation indépendante.
3. **Réduction du code hôte :** déplacer les transformations restantes vers Heaven sans multiplier les chemins concurrents.
4. **Bootstrap reproductible :** Stage 0 construit Stage 1, puis Stage 1 reconstruit Stage 2 avec comparaison déterministe des artefacts.
5. **CI indépendante de Zig :** compiler, tester et publier Heaven depuis le bootstrap Heaven ; conserver Zig uniquement comme outil de transition jusqu'à fermeture démontrée des dépendances.
6. **Optimisation autonome :** toute transformation du compilateur/runtime suit mesurer → proposer → vérifier la sémantique → mesurer FAST/GREEN → accepter ou revenir en arrière.

Le jalon n'est pas « Heaven peut émettre une chaîne QBE ». Le jalon est « la chaîne de compilation peut être reconstruite par Heaven, avec des résultats reproductibles et des garanties vérifiées ».

## Couverture MIR exhaustive

La matrice exhaustive des variantes MIR, des capacités transverses et des critères de validation est maintenue dans [Matrice de couverture MIR → QBE](_mir_qbe_coverage.md). Elle prévaut sur les exemples ponctuels de cette page : aucune couverture n'est acquise sans pont fidèle, validation QBE, exécution et test différentiel.

## Sources de vérité

- Code : `src/selfhost/compiler/mir_to_heaven.zig`, `src/selfhost/compiler/mir_extended_v4.hvn`.
- Contrat MIR : [MIR_CONTRACT.md](../MIR_CONTRACT.md).
- Feuille de route d'indépendance Zig : [_zig_independence_roadmap.md](_zig_independence_roadmap.md).
- Registre des affirmations : [_claims_vs_reality.md](_claims_vs_reality.md).
- PR : https://github.com/aziz-abouchi/heaven/pull/1068


### Corpus C04 — comparaisons

C04 conserve C03 et ajoute `cmp_lt` puis `cmp_eq`. L'emission Heaven utilise les opcodes QBE `csltl` et `ceql` (comparaison i64 signee / egalite), qui produisent un resultat `w`; elle l'etend ensuite en `l` avec `extsw` pour respecter la representation des registres MIR. Le temporaire QBE est derive du registre destination afin d'eviter les collisions entre comparaisons dans une fonction.

Le scenario est SSA : chaque instruction définit un registre distinct. Il choisit `-3 < 2` (vrai), puis `2 == 2` (vrai), et combine les deux résultats par `band` avant de retourner `1`. Le résultat attendu dépend ainsi des deux comparaisons, au lieu de ne vérifier que la dernière. Le test vérifie aussi les noms QBE distincts de chaque destination, afin d'éviter les redéfinitions de valeurs. Le test Zig construit les variantes MIR `cmp_lt` et `cmp_eq`; le Thin Bridge construit les ADT `CmpInstr` / `MkCmp` et verifie les deux sequences QBE. Cette couverture reste une preuve de construction/emission attendue, pas une preuve d'execution native Heaven. Les cas limites signes et les comparaisons dans un CFG multi-blocs restent a couvrir. Aucun test C04 n'a ete execute dans cette session.


## CFG/SSA — représentation Heaven explicite (étape de modélisation)

Le prototype Heaven introduit maintenant un modèle séparé du flux linéaire historique :
- `BlockId` et `CfgBlock` conservent les identifiants de blocs ;
- `TermJump`, `TermBranch` et `TermRet` représentent les terminators ;
- `PhiIncoming` conserve le couple exact `(block, value)` ;
- `CfgPhi` est distinct des instructions ordinaires ;
- l'émetteur dédié produit les labels `@bN`, les cibles de branche et les listes `phi @bN %value`.

Des snapshots Heaven couvrent les cibles de branche, les sauts, les retours et l'identité des prédécesseurs de phi. Cette étape ne constitue PAS encore l'adaptateur exhaustif : le parseur du corpus partagé et `mir_to_heaven.zig` construisent toujours le sous-ensemble linéaire C04 ; ils ne transportent pas encore des `BasicBlock` Zig complets vers `CfgMirFn`. La validation des prédécesseurs, des arités phi, du dominance/SSA et l'exécution native d'un CFG multi-blocs restent à faire. Aucune validation de compilation/exécution de ces nouveaux snapshots n'est revendiquée à ce stade.


### CFG C05 — branch/phi multi-blocs (tests ajoutés, validation en attente)

Le test Zig construit un vrai MIR à quatre blocs : bloc d'entrée avec branche conditionnelle, deux prédécesseurs qui produisent chacun une valeur, puis bloc de fusion avec un `phi` à deux entrées. Il exécute les deux chemins (condition vraie et fausse) dans l'interpréteur MIR et dans le binaire natif produit via QBE. Le test Heaven construit le même graphe sous forme de `CfgMirFn`, émet les labels/terminators/phi, puis soumet la sortie au parseur QBE lorsqu'il est disponible.

Ces tests sont ajoutés mais n'ont pas encore été exécutés dans cette session. La parité sémantique Heaven ↔ Zig n'est donc pas certifiée : le test Heaven valide actuellement la structure et la syntaxe QBE, tandis que le test Zig valide l'exécution des deux chemins. La prochaine étape est un adaptateur commun de vrais blocs MIR vers `CfgMirFn`, puis l'exécution native des deux sorties sur les mêmes entrées.


### Validation SSA renforcée — complétude des entrées phi

Le backend Zig refuse désormais aussi un `phi` qui omet un prédécesseur réel (`MissingPhiInput`). Chaque prédécesseur CFG distinct doit apparaître exactement une fois ; les références non-prédécesseurs et les doublons restent rejetés. Un `phi` vide n'est conservé que pour le cas historique de bloc de fusion sans aucun prédécesseur, abaissé en zéro. Un test négatif couvre le `phi` incomplet. Les tests ajoutés n'ont pas encore été exécutés ; la compatibilité avec tous les producteurs MIR, notamment `compileIf` et `compileWhile`, reste à vérifier.


### Audit des producteurs CFG — correctif condition imbriquée (2027-01-01)

La revue de `compileWhile` a confirmé un défaut : la condition était compilée avec un curseur `b_cond`, mais le terminator et la valeur de sortie normale étaient attachés à `cond_block`. Une condition qui crée son propre CFG (par exemple un `if`) pouvait donc faire perdre le bloc final, écraser son flux et référencer une valeur hors de son chemin de dominance. Le correctif attache désormais le branchement et le registre de sortie normale à `b_cond`, et utilise ce même bloc comme prédécesseur du phi de sortie ; le corps reboucle toujours sur `cond_block` pour réévaluer la condition.

Un test de régression compile un `while` dont la condition est un `if`, vérifie que le bloc contenant le phi porte aussi le branchement de boucle, puis appelle le validateur SSA. Correctif et test sont poussés dans les commits `f22167e` et `a42b9f5`. **Ils ne sont pas exécutés à ce stade** : la CI sur le HEAD exact reste absente. L'audit de `compileIf`, des breaks imbriqués, de `compilePow` et des fonctions précompilées reste ouvert ; ce correctif ne certifie pas tous les producteurs.


### Audit complémentaire — `compilePow` avec opérande à CFG (2027-01-01)

La revue de `compilePow` a trouvé le même défaut de curseur de bloc que dans l'ancien `compileWhile` : les opérandes sont compilés en faisant avancer `b_entry`, mais l'initialisation de l'accumulateur, le saut vers l'en-tête et les deux entrées initiales des phi utilisaient encore `entry_block`. Si la base ou l'exposant produit un CFG (par exemple un `if`), le bloc final n'était pas correctement relié à l'en-tête et les phi nommaient un mauvais prédécesseur.

Le correctif utilise maintenant `b_entry` pour l'initialisation, le terminator et les deux incoming initiaux. Un test compile une puissance dont la base est un `if`, puis appelle le validateur SSA. Commits : `d352662` (correctif), `88d303f` (test), `16278c5` (nettoyage du test). **Aucune exécution/build/CI n'est revendiquée** ; le test et la compatibilité des autres cas de puissance restent à vérifier.


### Régression CFG restante identifiée — `if` dont toutes les branches terminent (2027-01-01)

La revue de `compileIf` et de `compileWhile` révèle un cas non résolu : `compileIf` alloue toujours un `merge_block`. Si les deux branches terminent le contrôle (par exemple deux `break` dans le corps d'un `while`), aucun incoming n'est ajouté au merge et le compilateur y place un `const_int 0` de secours. `compileIf` retourne pourtant ce bloc comme continuation. `compileWhile` voit alors son terminator `fallthrough` et ajoute un saut de retour vers la condition. Le bloc reste structurellement inaccessible depuis l'entrée, mais contient désormais une arête de boucle fictive ; `validateSsa` doit le rejeter comme `UnreachableBlock`. Ce scénario est un défaut de propagation du statut « contrôle terminé », pas un problème que l'on doit contourner en affaiblissant le validateur.

La correction correcte nécessite de propager explicitement l'absence de continuation (par exemple un résultat de compilation avec état de flux, ou un terminator `unreachable` pris en charge de bout en bout). Aucun correctif partiel n'est appliqué ici : transformer ce chemin en `ret` serait sémantiquement faux, et supprimer le merge sans changer le contrat de `compileIf` laisserait des consommateurs avec un bloc invalide. Ajouter une régression exécutable après avoir défini ce contrat. État : **défaut identifié, correction ouverte, non validé par test**.

Le test de `compilePow` a été renforcé pour inspecter précisément le phi correspondant au registre retourné et vérifier que son incoming initial vient du bloc final de l'opérande `if`, puis saute vers le bloc phi. Ce test n'a pas été exécuté.


### Portabilité WASM — corrections en attente de CI (2027-01-01)

Sur cette branche, les accès d'environnement de mir_lower, heaven_expr et import ont été migrés vers les API de plateforme (getenvFlagEnabled, getenvOwned, hasEnvVar) afin de supprimer les appels à l'ancienne API platform.getenv absente de la cible freestanding. Les valeurs copiées sont libérées dans leur portée.

Les diagnostics du backend QBE passent désormais par platform.debug.print plutôt que std.debug.print, et le module QBE reçoit explicitement la dépendance platform. Les chemins de diagnostic de heaven_expr sont également placés dans une branche de compilation conditionnelle native.

Ces modifications visent les erreurs WASM observées sur le HEAD précédent, mais ne sont pas validées : aucun workflow ni statut de contrôle n'est remonté pour le HEAD courant. Les erreurs std.Thread/std.posix du run précédent doivent être considérées comme non résolues jusqu'à une nouvelle compilation freestanding. Ne pas fusionner sur la base de cette intention de correction.
