# MIR → QBE : matrice de couverture exhaustive

> État de référence : branche `chore/dismantle-vessel-phase3-2026-12-31`, dernière relecture source au HEAD `b3af7a0f77ffd397353855d9a4b102de6d4f3072` (31 décembre 2026). Les statuts d'exécution et de CI doivent être vérifiés séparément sur ce HEAD.
> Cette matrice décrit les variantes de `src/core/mir/types.zig` et les responsabilités de `src/backend/mir_qbe.zig`. Une capacité n'est « couverte » que si le pont la transporte sans perte, Heaven l'émet, QBE la valide et un test différentiel vérifie son comportement.

## Inventaire MIR

| Famille | Variantes MIR | Obligations de l'émetteur Heaven |
|---|---|---|
| Constantes | `const_int`, `const_str` | Valeurs i64 exactes ; index de pool de chaînes et octets NUL-terminés |
| Arithmétique | `add`, `sub`, `mul`, `div`, `rem` | Opérations i64, sémantique de division/reste et cas limites |
| Bits | `band`, `bor`, `shl`, `shr` | AND/OR, shift gauche, shift arithmétique droit ; domaine du compte de shift |
| Comparaisons | `cmp_lt`, `cmp_eq` | Comparaisons signées i64 et normalisation booléenne |
| Mémoire globale | `load`, `store` | Collecte des symboles, définition des globals, accès i64 |
| Heap | `alloc`, `load_at`, `store_at` | Allocation alignée, offsets exacts, arithmétique d'adresse sans débordement |
| Appels | `call_user`, `extern_call` | Arity/ABI, symboles résolus, appels externes et valeurs de retour |
| Fonctions indirectes | `fn_ref`, `call_indirect` | Table globale déterministe, validation des références, appel indirect et arguments |
| SSA | `phi` | Entrées par prédécesseur, ordre/validité CFG, cas de blocs orphelins |
| Terminators | `jump`, `branch`, `ret`, `fallthrough` | Labels, branchement, retour ; rejet explicite d'un fallthrough non résolu |

## Capacités transverses du backend à préserver

- Fonctions MIR multiples (`fn_defs`), noms de symboles et paramètres.
- Table de fonctions indirectes triée et stable (`collectFtab`).
- Détection et émission TCO/SCC uniquement lorsque les conditions sémantiques sont satisfaites.
- Globals et chaînes littérales, y compris les références présentes dans les fonctions.
- Entrée `$heaven_main`, wrapper `$main`, résultats et arguments de programme.
- Profils libc et freestanding, sans référence interdite à libc/syscall dans le profil freestanding.
- Runtime QBE : allocation, accès mémoire, chaînes, conversions, syscall et helpers réellement requis par le MIR.
- Rejets explicites : appel non résolu, référence de fonction absente, fallthrough, store/runtime manquant, symbole externe invalide.
- Déterminisme de sortie, erreurs propagées, absence de fallback silencieux.

## État comparatif constaté

- **Zig** : `emitInstr` contient des branches d'émission pour les instructions non-terminatrices recensées, et `emitTerm` traite les quatre terminators. Cela ne constitue pas une preuve d'exhaustivité sémantique : la validation des indices CFG/phi, les contrats ABI/externes, les pools et les chemins de runtime restent à tester. En particulier, le backend contient actuellement des exclusions de fonctions décrites ci-dessous.
- **Heaven** : `mir_extended_v4.hvn` ne représente actuellement qu'un sous-ensemble expérimental (constante, binop Add/Sub/Mul/Div, jump, ret, call à deux arguments, if, alloc/store/load et closures expérimentales). Il ne représente pas encore le MIR complet, ses blocs structurés, ses listes d'arguments de longueur arbitraire, ses entrées phi, ses fonctions multiples, ses pools de chaînes, ses profils ni le runtime complet.
- Le Thin Bridge E2E construit maintenant le même petit programme de référence (constantes i64 40 et 2, addition, retour 42) et vérifie les formes QBE émises par Heaven. Il valide désormais le parseur QBE réel, mais pas encore l'édition de liens, l'exécution ni une comparaison native croisée Zig/Heaven. Les tests Zig `test_mir_qbe.zig` valident séparément l'exécution native contre `MirFunction.execute` ; le corpus n'est pas encore consommé par les deux émetteurs.
- Les expansions de closure actuelles ne sont pas équivalentes au contrat de `fn_ref`/`call_indirect` du MIR : elles ne doivent pas être considérées comme une implémentation valide.



## Résultats de l'audit source au HEAD 1bd3f42d

L'inspection directe de `src/backend/mir_qbe.zig` a révélé des lacunes concrètes qui empêchent de qualifier le backend Zig d'oracle exhaustif :

1. **Fonctions secondaires avec pool de chaînes ignorées.** Dans `emitQbeLoop`, les `fn_defs` dont `fn_mir.str_pool.items.len > 0` sont exclues de `fn_names` : leur définition QBE n'est donc pas émise. Le commentaire G.31 documente ce contournement historique, mais il contredit le contrat de fonctions MIR multiples.
2. **Globals de ces fonctions également ignorés.** La même condition saute `collectGlobals` pour ces fonctions. Un accès global contenu dans une telle fonction ne reçoit donc pas nécessairement son segment `data $gN`.
3. **Table indirecte potentiellement incohérente.** `collectFtab` est appelé avant le filtrage des fonctions. Une entrée de `$__ftab` peut donc référencer `$fN` alors que la définition correspondante a été omise par le filtre de pool.
4. **Pools de chaînes non qualifiés par fonction.** Les seules données `$str_N` émises proviennent de `root.str_pool`. Or `const_str` émet directement `$str_{sym}` depuis n'importe quel corps. Sans règle d'interning global ou relocation des indices de pools locaux, deux fonctions peuvent référencer des données absentes ou ambiguës.
5. **État global thread-local de l'émetteur.** `qbe_ftab` est un `threadlocal var` modifié pendant `emitQbeLoop`. Il faut tester la réentrance, les appels imbriqués et les exécutions concurrentes sur le même thread ; le nettoyage defer ne suffit pas à prouver l'isolation d'un appel imbriqué.
6. **Validation CFG à renforcer.** L'émission de `phi` indexe `tco[in.block]` et la détection TCO indexe les blocs cibles. Les MIR mal formés avec indices hors plage doivent être rejetés avant toute émission, sans panic ni accès hors limites. Les valeurs `phi`, leurs prédécesseurs et les terminators doivent être validés ensemble.
7. **ABI externe non générique.** `extern_call` traite explicitement `strcmp` comme retour 32 bits signé et toutes les autres fonctions comme retour i64 ; cela ne couvre pas un ABI externe typé arbitraire. Le contrat de types, arités, conventions d'appel et symboles autorisés doit être explicite ou rejeté.

Ces points sont des constats de lecture du code, pas des résultats de tests d'exécution. Ils doivent devenir des tests de régression avant toute correction déclarée certifiée.

## Matrice de preuve : statut requis

Pour chaque variante, suivre séparément les colonnes : représentation MIR, conversion Heaven, émission QBE, parse QBE, édition de liens, exécution native Zig, exécution native Heaven, égalité différentielle, tests négatifs et mesures FAST/GREEN. Le statut « branche d'émission présente » ne doit jamais être confondu avec « variante validée ».

| Variante | Branche Zig observée | Preuve différentielle actuelle |
|---|---|---|
| `const_int`, `add`, `ret` | Oui | C01 seulement ; Heaven parse QBE, sans link/run |
| Autres instructions arithmétiques et bits | Oui | Non démontrée |
| `const_str` / pools | Oui, données root seulement | Non ; pools de fonctions secondaires exclus |
| `cmp_lt`, `cmp_eq` | Oui | Non démontrée exhaustivement |
| `load`, `store`, `alloc`, `load_at`, `store_at` | Oui | Non démontrée exhaustivement |
| `call_user`, `extern_call` | Oui | Non démontrée exhaustivement ; ABI externe partiel |
| `fn_ref`, `call_indirect` | Oui ; garde QBE de borne + arité ajoutée (`82f07d75`) | Test de génération ajouté ; parse QBE, link/run et parité native non démontrés |
| `phi`, terminators et TCO | Oui | Non démontrée sur CFG adversariaux |


## Premier corpus commun (C01)

Fixture partagée : `tests/backend/mir_qbe_common.tsv`.

| Cas | Programme | Zig | Heaven |
|---|---|---|---|
| C01 | `x = 40; y = 2; result = x + y; ret result` | Construit le MIR depuis la fixture, vérifie `MirFunction.execute`, puis compile et exécute le QBE natif. | Construit les ADT Heaven depuis la même fixture, vérifie les formes i64 et fait valider l'IL par le parseur QBE réel. |

**Limite actuelle :** le côté Heaven n'est pas encore lié ni exécuté. Les deux tests consomment bien la même fixture, mais l'égalité du résultat natif entre émetteurs reste à démontrer. Pas de mesure FAST/GREEN avant cette validation fonctionnelle.

## Conditions de couverture totale

Chaque ligne de l'inventaire doit avoir :
1. un constructeur Heaven et un encodage de pont testés structurellement ;
2. une émission QBE et un test unitaire positif ;
3. des tests négatifs pour les entrées invalides pertinentes ;
4. une validation indépendante par QBE, puis exécution native ;
5. un test différentiel contre Zig sur le même MIR, comparant résultats, sorties observables et erreurs (pas seulement le texte formaté) ;
6. une mesure FAST/GREEN sur corpus identique, séparant coût de construction du MIR, coût du pont, coût d'émission et coût QBE.

La couverture n'est complète que lorsque toutes les variantes et capacités transverses sont vertes sur le même HEAD. Une instruction « supportée » dans un ADT ou un test de chaîne ne suffit pas.

## Ordre de réalisation

1. Définir un schéma Heaven fidèle au MIR : fonctions, blocs, terminators, instructions, listes n-aires, phi, pools et métadonnées nécessaires.
2. Remplacer le pont ad hoc par une conversion exhaustive de `MirFunction` ; toute nouvelle variante Zig doit faire échouer explicitement le contrôle de couverture jusqu'à son ajout.
3. Construire l'émetteur Heaven par étapes, d'abord instructions pures, puis CFG/SSA, appels et mémoire, ensuite globals/runtime/ABI/profils.
4. Ajouter validation QBE + exécution + corpus différentiel, puis fuzzing des MIR valides et invalides.
5. Mesurer FAST/GREEN ; conserver Zig comme oracle et fallback jusqu'à parité totale démontrée.



## Correctif CFG : validation des références de blocs

Au commit `3a812335`, `emitQbeLoop` valide désormais les références de blocs de la fonction racine et de chaque `fn_def` avant la collecte des fonctions, l'analyse TCO ou l'émission. Les cibles de `jump`, les deux cibles de `branch` et les prédécesseurs de `phi` sont contrôlés contre le nombre de blocs ; une référence hors plage renvoie `error.InvalidBlockReference` au lieu de permettre un index hors limites.

Deux tests négatifs couvrent les cibles de terminator et les prédécesseurs phi invalides. **Ils sont ajoutés au code mais leur exécution n'est pas encore confirmée** : aucun workflow/check CI n'est publié sur le HEAD audité. Cette validation ne prouve pas encore la cohérence complète des prédécesseurs phi (appartenance réelle au CFG), ni la validité des registres.


## Correctif des fonctions secondaires et de leurs pools de chaînes

Au commit `a386ee15`, le backend n'exclut plus les `fn_defs` qui possèdent un pool de chaînes : leurs globals sont collectés et leurs corps sont émis. Les chaînes de la racine conservent les symboles `$str_N`; celles des fonctions secondaires utilisent un espace qualifié `$str_f{function_symbol}_{index}`, ce qui évite les collisions entre pools locaux. L'émission de `const_str` choisit le namespace du corps courant.

Au commit `dde26c76`, l'émetteur rejette aussi explicitement tout index `const_str` hors du pool de sa fonction avec `error.InvalidStringPoolReference`. Un test négatif couvre cette validation. Le commit `88c6438a` ajoute un test de forme vérifiant qu'une fonction secondaire avec une chaîne est émise et référence bien son pool qualifié.

**Limite de validation :** ces tests sont présents dans le dépôt, mais leur compilation/exécution n'a pas encore été confirmée par un runner CI sur ce HEAD. Le correctif ne prouve pas encore la parité native de ces fonctions avec Heaven.


## Validation des arêtes phi et risques d'appels indirects

Au commit `e8d6f80f`, le backend QBE vérifie maintenant que chaque entrée non vide d'un `phi` :
- référence un bloc existant ;
- provient d'un véritable prédécesseur du bloc contenant le `phi` ;
- n'est pas dupliquée pour un même prédécesseur.

Deux tests négatifs couvrent les entrées provenant d'un bloc non prédécesseur et les doublons. Les `phi` sans entrée restent provisoirement acceptés pour préserver le cas historique des blocs de fusion orphelins, que l'émetteur abaisse actuellement en `copy 0`. Cette exception n'est pas une preuve SSA : il reste à établir si ces blocs sont réellement inaccessibles et si cette valeur par défaut préserve la sémantique. La complétude des entrées `phi` pour tous les prédécesseurs n'est donc pas encore certifiée.

### Appels indirects : garde dynamique ajoutée, provenance mémoire encore à auditer

Le registre callee n'est pas nécessairement un `fn_ref` direct : `compileIndirectCall` charge l'index depuis le champ 0 de l'objet closure (`load_at`). Une preuve de provenance statique limitée à `fn_ref` serait donc incorrecte.

Au commit `82f07d75`, l'émetteur QBE ajoute deux contrôles avant tout chargement de pointeur :
- indice signé non négatif et strictement inférieur à `ftab.len` ;
- arité déclarée de la cible (`FnDef.param_regs.len`) égale au nombre d'arguments de `call_indirect`.

Une table parallèle `$__fmeta`, alignée sur l'ordre déterministe de `$__ftab`, porte les arités. Tout échec déclenche `hlt` avant le chargement du pointeur de fonction. Le cas d'une table vide est également rejeté par la garde de borne. Un test de génération vérifie la présence des gardes et de la métadonnée.

Au commit `80012b22` (complété par `99a7343b`), le backend identifie désormais la closure portée en premier argument de `call_indirect` et émet, avant son premier `load_at`, une garde sur l'adresse : elle doit appartenir à la région allouée par `$__bump` (`$__heaven_data` jusqu'à `$__heaven_data_top`) et contenir au moins les 24 octets de l'en-tête closure. Les closures sans argument explicite sont rejetées par `InvalidIndirectCall`. Les tests de génération vérifient la présence de cette garde, son ordre avant le premier chargement de la closure, les contrôles d'indice et d'arité, ainsi que le rejet d'un appel sans argument closure.

**Limites restantes :** les tests présents ne sont que des tests de génération, pas une validation par le parseur QBE ni une exécution native. Il faut confirmer que le QBE utilisé accepte exactement les labels, comparaisons, chargements et traps émis, puis tester pointeurs nuls, hors heap, fin de heap, indices négatifs, indice égal à la taille, arités divergentes et appels valides. La garde suppose que la closure est allouée par le même `$__bump` ; elle ne constitue pas un handle opaque ni une preuve de provenance du contenu. Le contrat de signature QBE reste également limité au modèle actuel où les paramètres MIR sont émis en `long`.

### Appels externes : ABI partiellement spécifiée

Le backend spécialise `strcmp` comme retour C `int` signé 32 bits ; tous les autres `extern_call` sont émis comme retours QBE `long`. Le MIR ne porte pas actuellement de signature ABI complète (types/largeurs de paramètres et résultat, conventions, attributs). Ce comportement n'est pas suffisant pour certifier les appels externes arbitraires. Ils doivent être associés à un contrat de signature explicite ou rejetés quand la signature ne peut pas être déterminée sans supposition.

**Validation CI :** le commit `e8d6f80f` ajoute les contrôles et tests, mais leur compilation et exécution restent à confirmer par CI sur le HEAD exact.


## Correction de propriété des pools de chaînes après lifting

L'audit de `src/core/mir/compile.zig` a révélé que le compilateur migre explicitement les littéraux des fonctions levées vers `root.str_pool`, remappe leurs indices, puis vide `fn_mir.str_pool`. Le backend ne pouvait donc pas supposer que chaque fonction secondaire possédait son propre pool : cette hypothèse rendait invalides les références migrées et pouvait émettre un symbole de données inexistant.

Au commit `5fa04db9`, la validation et l'émission distinguent désormais les deux états :
- pool local non vide : namespace propre à la fonction (`$str_f{sym}_{index}`) ;
- pool local vide : pool partagé de la racine (`$str_{index}`).

Un test couvre explicitement une fonction secondaire dont le littéral a déjà été migré dans le pool racine. Le test précédent couvre toujours le pool local autonome.

Cette correction est un correctif de cohérence structurelle ; son exécution reste à confirmer par CI.


## Émission QBE réentrante : suppression de l'état thread-local

Les commits `7341a6bd` et `3f2e7f3d` retirent la variable `threadlocal qbe_ftab`. La table des fonctions référencées est désormais passée explicitement de `emitQbeLoop` à `emitBody`, puis à chaque appel de `emitInstr`.

Cela supprime un état implicite partagé entre invocations sur un même thread et évite qu'une émission imbriquée/réentrante remplace la table utilisée par l'émission en cours. Cela améliore aussi l'isolation entre threads, sous réserve que les objets MIR fournis soient eux-mêmes immuables pendant l'émission. La table est triée et dédupliquée par `collectFtab`, puis utilisée pour encoder les indices de `fn_ref`.

Le contrôle dynamique de l'adresse de closure (minimum 24 octets dans le heap Heaven), de la borne de table et de l'arité est désormais émis par QBE. La validation par le parseur QBE et l'exécution native restent à démontrer.


## Audit complémentaire des contrats de types et de l'ABI (audit confirmé au HEAD 9586623c)

La relecture de `src/core/mir/types.zig`, `src/core/mir/typed.zig`, `src/core/mir.zig` et `src/backend/mir_qbe.zig` établit une distinction importante :

- `FnDef.signature` est une liaison vers une signature Core stockée dans `Store.function_signatures`. Elle décrit notamment les paramètres, leurs quantités QTT et leurs types logiques.
- `ValueMetadata` transporte un type logique, une quantité et des champs optionnels de représentation, layout et provenance. Le module typed précise que cette migration est additive et que le profil MIR historique reste i64 tant que les producteurs, transformations, validateurs et backends n'ont pas migré ensemble.
- Ces informations ne constituent donc pas encore un contrat ABI cible complet : aucun mapping validé vers les classes QBE/C (`w`, `l`, `s`, `d`), les attributs d'extension, les pointeurs, le résultat void, la convention d'appel ou les règles d'alignement n'est établi par les seules liaisons Core observées.
- Le backend QBE émet actuellement les paramètres de fonctions utilisateur en `long`. Pour `extern_call`, il traite spécialement `strcmp` comme résultat C `int` signé étendu, puis émet les autres retours comme `long`. Les arguments sont tous émis en `long`. Ce traitement par nom n'est pas une ABI générique et ne doit pas être étendu par heuristique.
- `call_indirect` vérifie actuellement l'index de table et compare le nombre d'arguments avec `FnDef.param_regs.len`. Cette vérification d'arité ne valide ni les types des arguments, ni le type de retour, ni une convention d'appel. Le commentaire de la table `$__fmeta` ne doit pas être interprété comme une métadonnée de signature complète.
- Les tests actuels de métadonnées MIR vérifient surtout les contrats Core des appels directs et le transport des types/QTT. Ils ne démontrent pas la sélection d'une représentation machine ni la conformité ABI.

### Décision d'architecture

Ne pas inférer une ABI depuis le seul nom du symbole externe, depuis le nombre d'arguments, ni depuis un type logique Core non résolu. La prochaine évolution doit introduire un contrat d'appel explicite et target-independent, puis une passe de lowering ABI vérifiable :

1. Distinguer les signatures de fonctions Heaven, les déclarations externes importées et les signatures de pointeurs/fonctions indirectes.
2. Représenter explicitement convention d'appel, types et attributs de chaque paramètre, type de résultat (y compris void), variadicité et contraintes de sécurité pertinentes.
3. Résoudre chaque type logique vers une représentation machine/layout cible avant émission ; rejeter les types incomplets ou non représentables.
4. Transporter ces contrats à travers lifting, fusion SCC, clonage, sérialisation et pont MIR → Heaven sans perte.
5. Émettre les classes QBE à partir du contrat abaissé, et non à partir de cas particuliers de noms.
6. Ajouter des tests positifs et négatifs pour retours entiers de largeur différente, void, pointeurs/chaînes, plusieurs paramètres, flottants si pris en charge, variadiques si pris en charge, symbole non autorisé, signature absente et incompatibilité entre callee et callsite.
7. Garder temporairement le cas historique `strcmp` explicitement isolé et documenté ; ne pas le présenter comme couverture générale de l'ABI C.

**État : audit source uniquement.** Aucun changement de code ABI ni aucune preuve de parse/link/run n'est revendiqué par cette section. La prochaine modification doit commencer par la définition du contrat partagé et l'inventaire de tous les producteurs/consommateurs de `extern_call` et `call_indirect`.


### Précision sur les closures et les externes multi-cibles

Le contrat de `docs/MIR_CONTRACT.md §6bis` précise que `ftab` contient des trampolines `__clo_<F>(env, p…)`, et que `args[0]` est l'environnement. La lowering de `compileIndirectCall` construit effectivement cette liste avec la closure en premier, puis les arguments utilisateur. Ainsi, la comparaison QBE entre `c.args.len` et `FnDef.param_regs.len` est une comparaison d'arité du trampoline (environnement inclus), et non une comparaison directe de l'arité source. Cette convention doit être portée explicitement par le futur contrat de fonction indirecte, au lieu de dépendre d'une convention implicite de lowering.

L'audit des consommateurs de `extern_call` confirme également une divergence cible :
- QBE : tous les arguments sont transmis en `long`; seul `strcmp` bénéficie d'un retour C `int` étendu en signé. Les autres résultats sont lus comme `long`.
- WAT : `strcmp` et quelques helpers connus sont traités spécialement ; les autres externes sont rejetés/trappés en attendant les imports WASI.
- Le producteur Core compile le préfixe `@nom` en `extern_call` sans exiger une déclaration ABI externe complète.

Les symboles comme `puts` et `printf` ont un résultat C `int`, tandis que `getenv` retourne un pointeur. Leur émission actuelle par la règle QBE générique `long` ne constitue pas une garantie de conformité ABI. Les arguments de `write` et d'autres fonctions ne peuvent pas non plus être considérés comme universellement des `long` sans un contrat explicite. Ce constat est un défaut de spécification et de lowering à corriger ; il ne signifie pas que chaque appel existant échoue sur chaque ABI.

**Règle provisoire de sûreté :** tant que le contrat externe explicite n'est pas implémenté, la couverture ABI de `extern_call` reste PARTIELLE. Ne pas ajouter de nouvelles exceptions fondées sur le nom du symbole. Les fonctions externes sans contrat connu doivent être rejetées dans le profil strict à venir ; le profil historique doit rester clairement identifié comme compatibilité non certifiée.


### Vérification de la représentation MIR des appels

La lecture de la définition effective de `Instr` dans `src/core/mir/types.zig` affine le constat précédent :

- `extern_call` ne transporte que `dest`, `name` et `args`. Il n'existe dans cette variante aucune référence vers une déclaration ABI, aucun type de résultat et aucun attribut de paramètre.
- `call_indirect` transporte `dest`, `callee` et `args`, mais aucune signature attendue au callsite. La table de fonctions ne suffit donc pas à prouver la compatibilité des types.
- `FnDef.signature` est une liaison de déclaration Core locale à une définition Heaven. `SignatureParameterBinding` expose le registre, la quantité et le type logique du paramètre ; cette structure ne fournit pas de contrat ABI pour un symbole externe et ne porte pas le résultat de fonction.
- Les helpers de transformation `shiftInstr` et les chemins de fusion recopient actuellement ces variantes d'instructions sans métadonnée d'appel supplémentaire. L'ajout d'un contrat devra donc couvrir ces transformations, ainsi que les clones, le lifting et le pont MIR → Heaven ; une simple annotation au point d'émission serait perdue ou incomplète.

**Conséquence :** le MIR actuel ne peut pas représenter sans perte une signature ABI externe ou indirecte complète. Le correctif ne doit pas consister à enrichir seulement `emitInstr` ni à réutiliser `FnDef.signature` comme si elle couvrait les externes. Il faut introduire des types de contrat explicites au niveau MIR, puis rendre leur propagation exhaustive dans chaque constructeur, copie et transformation. Jusqu'à cette migration, le backend strict doit refuser les appels dont le contrat machine ne peut pas être établi.

Cette vérification est une inspection statique des sources. Elle n'ajoute pas encore le nouveau contrat au code et ne constitue pas une validation de compilation, parse QBE, linkage ou exécution native.


## Audit de divergence avec main (HEAD de la branche 778d701f)

La comparaison GitHub entre `main` et la branche de cette PR montre une divergence réelle : 71 commits propres à la branche et 23 commits propres à `main`, depuis la base commune `88b85db00cc57ff7756e5ef2ce07ce356c590c70`. La PR est signalée `mergeable=false`, état `dirty`.

Les changements de `main` ne sont pas tous documentaires. Ils touchent notamment :
- `src/backend/mir_qbe.zig` : la version de `main` conserve un état `threadlocal qbe_ftab` et les anciens callsites `emitBody/emitInstr`, tandis que la branche porte la table de fonctions explicite, la validation CFG et des pools, ainsi que les gardes d'appels indirects.
- `src/core/mir/compile.zig` : différences de portabilité de lecture des variables d'environnement.
- `src/core/mir_lower.zig` : différences de lecture des flags et de validation SSA optionnelle.
- `src/core/engine_expr.zig` et `src/core/expr_parser.zig` : différences de portabilité et de diagnostics.

Les commits propres à `main` incluent aussi des corrections WASM/VFS, JSON, WASI, build Z0, métriques plateforme et CI SVG. Ils ne doivent pas être perdus lors de la réconciliation.

### Décision de réconciliation

Ne pas déplacer le pointeur de la branche, ne pas forcer une mise à jour et ne pas fusionner automatiquement `main` dans cette branche avec les seuls outils de modification de fichiers : les fichiers critiques se recouvrent et un remplacement par le contenu d'un côté écraserait les changements de l'autre. La réconciliation doit être un merge/rebase Git réel avec résolution des conflits, suivi des tests complets.

La branche reste volontairement non fusionnée. L'audit comparatif est statique ; aucun résultat de build ou de CI n'est déduit de cette comparaison.


## Réconciliation main / PR #1068 — audit détaillé du 2026-12-31

Références : base commune `88b85db00cc57ff7756e5ef2ce07ce356c590c70`,
main contrôlé au moment de l'audit, branche PR HEAD
`e5451d2bb784fc66e95a7ed820f5719b408c69a4`.

La comparaison GitHub confirme 23 commits propres à main et 72 propres à la
branche (historique divergent), avec 72 chemins modifiés côté main et 19 dans
la PR. L'intersection exacte des fichiers modifiés est de cinq fichiers :

| Fichier | Changement main à conserver | Changement PR à conserver |
|---|---|---|
| `build.zig` | Modifications de build apportées après la base commune | Ajout du test `mir_to_heaven.zig` au graphe `zig build test` et macros POSIX pour les stubs C |
| `docs/spec/_claims_vs_reality.md` | Référence et état de main les plus récents | État non fusionné B3.1c/B3.2/B3.3, explicitement séparé de main |
| `src/backend/mir_qbe.zig` | Adaptation de l'accès aux variables d'environnement à l'API plateforme récente | Validation CFG, pools de chaînes secondaires, table d'arités et garde closure, suppression de l'état thread-local |
| `src/core/engine_expr.zig` | Contrôle de présence via `platform.hasEnvVar` | No-op freestanding par branche comptime et diagnostic d'arité plus explicite |
| `src/core/expr_parser.zig` | Contrôle de présence via `platform.hasEnvVar` | Correction de parsing de fin de ligne |

### Compatibilité de la couche plateforme

Main a fait évoluer `io_console` et les adaptateurs de plateformes :
`getenvOwned`, `hasEnvVar`, `getenvEquals` et
`getenvFlagEnabled` remplacent progressivement l'ancien accès `getenv`.
Les adaptateurs Linux, macOS, Windows, WASI et freestanding sont concernés.

La branche PR est encore fondée sur l'ancienne interface dans ses adaptateurs
et certains callsites. La réconciliation des deux fichiers
`engine_expr.zig` et `expr_parser.zig` doit donc utiliser
`platform.hasEnvVar` tout en conservant les protections comptime du chemin
freestanding et les diagnostics ajoutés par la PR. Le lowering MIR non modifié
par la PR doit recevoir les versions main de ses callsites et de l'API plateforme.
Ne pas faire un remplacement global aveugle : les usages qui lisent la valeur
d'une variable doivent adopter une API propriétaire/libérable, tandis que les
simples tests de présence doivent utiliser `hasEnvVar`.

### Décision de réconciliation

- Préserver les cinq changements PR et les changements main indépendants.
- Résoudre explicitement les cinq intersections, sans choisir globalement une
  version de fichier.
- Porter ensemble les adaptateurs plateforme et leurs callsites ; vérifier
  toutes les cibles native, Windows, macOS, WASI et freestanding.
- Après merge/rebase réel, exécuter au minimum build natif et WASM,
  `zig build test`, tests MIR soundness, QBE et Thin Bridge E2E.
- Aucun test n'est déclaré exécuté par cet audit statique. Au contrôle du
  HEAD `e5451d2b`, GitHub ne renvoyait aucun workflow ni status ; la PR était
  ouverte et non mergeable. Ne pas fusionner avant CI verte sur le HEAD exact.


### Correctif FAST/GREEN — sondes d'environnement du backend QBE

Commit `3b39879766c7fe0cdf7e6a7e44f364345ebfc976` : les deux sondes
`HEAVEN_NO_LIBC` et `HEAVEN_SCC_DUMP` de `mir_qbe.zig` n'utilisent
plus `std.process.getEnvVarOwned(std.heap.page_allocator, ...)`. Elles passent
par un test de présence sans transfert de propriété :

- POSIX : `std.posix.getenv(key) != null`, vue empruntée sans allocation ;
- Windows : `std.process.hasEnvVar` avec `stackFallback`, allocation de
  secours bornée et libérée à la sortie ;
- WASI/freestanding : résultat `false`, sans dépendance POSIX.

Cela supprime une allocation à durée de vie processus à chaque émission QBE
pour ces deux sondes et aligne leur sémantique sur le contrôle de présence
adopté dans la couche plateforme de main. C'est une correction de consommation
mémoire attendue, pas encore un gain mesuré : aucune mesure FAST/GREEN ni
compilation croisée n'a été exécutée dans cet environnement.


### API plateforme — sondes de présence sans allocation

Commits de suivi après l'audit de divergence :

- `io_console.hasEnvVar` fournit le contrat natif : vue POSIX empruntée,
  et `std.process.hasEnvVar` avec `stackFallback` sur Windows ;
- les adaptateurs Linux, macOS et Windows exportent cette API ;
- WASI et freestanding renvoient explicitement `false` ;
- `mir_qbe.zig`, `engine_expr.zig` et `expr_parser.zig` utilisent maintenant
  cette API pour les contrôles de présence (HEAVEN_NO_LIBC, SCC_DUMP et
  drapeaux de diagnostic) au lieu de demander une valeur allouée.

Cette migration réduit les copies de variables d'environnement et évite de
faire dépendre les chemins freestanding d'une API POSIX. Elle ne remplace pas
encore l'ensemble de la réconciliation de la couche plateforme de main :
les accès qui ont besoin de la valeur elle-même doivent migrer séparément vers
un contrat explicite de propriété/allocateur. Compilation et tests croisés
restent à exécuter ; ce changement n'est pas certifié par CI à ce stade.


## Réconciliation effective de l'API plateforme (2026-12-31)

La migration ne se limite plus à `hasEnvVar`. Les fichiers plateforme et les
callsites non modifiés par la PR ont été portés depuis `main` afin de récupérer
le contrat complet :

- `getenvOwned(allocator, key) !?[]u8` pour une valeur dont l'appelant possède
  explicitement la mémoire ;
- `hasEnvVar(key) bool` pour les tests de présence ;
- `getenvEquals(key, expected) !bool` pour les comparaisons sans exposer de
  tampon temporaire ;
- `getenvFlagEnabled(key) !bool` pour les drapeaux booléens.

Les adaptateurs macOS, Linux et Windows exportent les quatre opérations ; les
adaptateurs WASI et freestanding fournissent des stubs cohérents. Les callsites
de `src/core/mir/compile.zig` et `src/core/mir_lower.zig` ont été alignés sur
l'API de main. Les callsites de debug de `engine_expr.zig` et
`expr_parser.zig` conservent les protections freestanding et les corrections
propres à la branche, tout en utilisant `hasEnvVar`.

Contrôle textuel post-migration : aucun appel `platform.getenv(...)` ne reste
dans les fichiers contrôlés (`mir_qbe`, `mir/compile`, `mir_lower`,
`engine_expr`, `expr_parser`, `mir/interp`). Ce contrôle n'est pas une compilation : les
cibles Zig native, Windows, macOS, WASI et freestanding doivent encore être
construites et testées.

La frontière ABI reste un gap bloquant distinct : `extern_call` ne porte que
nom, destination et registres d'arguments ; QBE traite encore les arguments
comme des mots machine et spécialise seulement `strcmp` en retour C `int`.
Les signatures externes et la signature attendue de `call_indirect` doivent
être ajoutées au modèle MIR et propagées à travers clone, lifting, fusion,
validation, interprète et tous les backends avant de prétendre à une parité
complète. Aucun type ABI ne doit être deviné dans l'émetteur QBE.


## Corpus partagé C02 et audit des callsites (2026-12-31)

Le corpus commun `tests/backend/mir_qbe_common.tsv` couvre maintenant une
séquence `const_int`, `div`, `mul`, `rem`, `sub`, `ret` avec résultat attendu `99`.
Le test Zig construit le MIR, exécute l'interpréteur, émet QBE et exécute le
résultat natif. Le test Thin Bridge consomme le même corpus, construit les
ADT Heaven, appelle l'émetteur Heaven et vérifie le QBE avec le parseur QBE
réel ainsi que les opérations attendues. Il ne lance pas encore le binaire
natif produit par le QBE Heaven : la comparaison d'exécution croisée reste
incomplète. L'adaptateur Thin Bridge et le test Zig traitent maintenant `rem` en plus de `div`, `mul` et `sub`. Les tests ajoutés n'ont pas encore été exécutés/confirmés par CI.

L'audit des producteurs de `extern_call` dans `src/core/mir/compile.zig`
confirme deux chemins : `emitExternCall` (helpers internes tels que `strlen`
et `abort`) et la syntaxe générique `@nom`, qui compile les arguments puis
ajoute une instruction sans exiger une déclaration ABI. Les closures
produisent `call_indirect` dans `compileIndirectCall` et dans le chemin de
force des thunks ; l'environnement est le premier argument machine du
trampoline. `shiftInstr` et `cloneFunction` copient les instructions et
leurs listes d'arguments, mais aucun contrat ABI n'existe encore à préserver.

L'interpréteur MIR utilise un dispatch fermé dans `Machine.externCall` :
`strlen`, `strcmp`, `__streq`, `__strcat`, conversions chaîne, primitives
mémoire et `__raw_syscall6` ont des arités contrôlées ; tout autre symbole
retourne `UnsupportedExtern`. QBE émet les externes en mots `long`, sauf
`strcmp` traité comme `int` signé. WAT traite explicitement `strcmp`,
`strlen` et une liste de primitives ; les autres externes sont rejetés.
Cette divergence confirme que le nom et l'arité ne suffisent pas à établir
une ABI portable. Ne pas élargir les exceptions sans contrat typé explicite.

Le callsite de trace de `src/core/mir/interp.zig` a également été migré de
l'ancienne lecture `platform.getenv` à `platform.hasEnvVar` : il s'agit d'une
sonde de présence, sans besoin de posséder la valeur.


## Corpus partage C03 — operations binaires

Le corpus partage `tests/backend/mir_qbe_common.tsv` conserve les operations arithmetiques C02 et ajoute `band`, `bor`, `shl` et `shr` dans une fonction MIR sequentielle. Le cas choisi utilise des valeurs positives : le resultat attendu est `3`. Le backend Zig emet respectivement QBE `and`, `or`, `shl` et `sar`; l'emetteur Heaven expose les memes operations ADT et le meme mapping, avec `Shr` explicitement arithmetique.

| Variante MIR | Zig QBE | Emetteur Heaven | Corpus partage |
|---|---|---|---|
| `band` | `and` | `And` -> `and` | C03 |
| `bor` | `or` | `Or` -> `or` | C03 |
| `shl` | `shl` | `Shl` -> `shl` | C03 |
| `shr` | `sar` | `Shr` -> `sar` | C03 |

**Limites de preuve inchangées :** C03 ajoute une couverture de generation commune et un cas positif, mais ne couvre pas les valeurs negatives, les comptes de decalage hors plage, ni les comparaisons `cmp_lt` / `cmp_eq`. Il ne prouve pas l'execution native du QBE emis par Heaven. Le corpus C03 et les modifications de parseurs n'ont pas encore ete executes dans cette session ; aucune ligne de la matrice ne doit donc etre requalifiee comme test passant.


## Corpus partage C04 — comparaisons

Le corpus C04 ajoute `cmp_lt` et `cmp_eq` a C03. Le backend Zig emet `csltl` et `ceql` dans un temporaire QBE de classe `w`, puis `extsw` vers le registre MIR de classe `l`. Le Thin Bridge expose `CmpOp = Lt | Eq`, `CmpInstr` et `MkCmp`; les temporaires sont uniques par registre destination (`t_cmp_<dest>`), afin de ne pas redefinir un meme nom temporaire entre comparaisons distinctes.

| Variante MIR | QBE | Extension vers registre MIR | Corpus |
|---|---|---|---|
| `cmp_lt` | `csltl` | `extsw` | C04 |
| `cmp_eq` | `ceql` | `extsw` | C04 |

Le scenario est maintenant SSA : chaque instruction définit un registre distinct (`v_div`, `v_mul`, `v_rem`, `v_sub`, `v_and`, `v_or`, `v_shl`, `v_shr`, `v_lt`, `v_eq`, `result`). Il compare `-3 < 2` et `2 == 2`, puis combine explicitement les deux résultats avec `band` avant le retour. Le résultat attendu `1` dépend donc des deux comparaisons ; aucune des deux ne peut être supprimée sans changer le résultat. Cette correction évite les redéfinitions de registres qui invalideraient un vrai graphe SSA. Les cas signes negatifs, limites i64, comparaisons dans CFG/phi, et execution native du QBE Heaven restent a valider. L'ajout C04 n'a pas ete execute dans cette session et ne constitue pas une certification.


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


## Relecture au HEAD de travail — 2027-01-01

Cette section prévaut sur les descriptions historiques ci-dessus lorsqu'elles se contredisent. Elle est fondée sur une lecture des sources de la branche, pas sur une exécution.

### État exact du pont Heaven

- `src/selfhost/compiler/mir_to_heaven.zig` expose des helpers qui construisent des ADT Heaven à partir de noms de registres et de valeurs fournis manuellement par les tests. Il ne contient pas de conversion exhaustive depuis un `MirFunction` réel.
- Le test C04 lit `tests/backend/mir_qbe_common.tsv`, construit les instructions Heaven une par une et vérifie l'IL QBE produit. Il construit séparément un CFG Heaven manuel à quatre blocs avec un phi. Il ne dérive pas ce CFG du MIR Zig.
- `CfgMirFn` contient quatre champs ; l'émetteur actuel ignore explicitement le deuxième champ. Son rôle doit être fixé dans le contrat avant toute conversion fidèle (pool de chaînes, métadonnées ou champ réservé).
- Le modèle Heaven reste incomplet : les appels ont une arité fixe de deux dans `CallInstr`, les closures sont développées en opérations mémoire simplifiées, et les fonctions multiples, pools, globals, ABI et l'ensemble des instructions MIR ne sont pas représentés fidèlement.
- Le corpus C04 couvre constantes entières, opérations arithmétiques/binaires, comparaisons et retour. Il ne couvre pas les chaînes, globals, heap, appels, closures, fonctions multiples ni les terminators/phi issus du compilateur Zig.

**Conclusion : le pont n'est pas encore un adaptateur MIR réel. Aucune parité MIR→QBE complète n'est démontrée.**

### Régression de flux de contrôle à résoudre

La revue de `compileIf` montre qu'il crée toujours un bloc de fusion et retourne ce bloc comme continuation. Lorsque les deux branches terminent le contrôle (par exemple deux `break` dans le corps d'un `while`), il n'y a aucun incoming vers le merge ; le compilateur y place néanmoins un zéro de secours. `compileWhile` peut ensuite transformer ce bloc inaccessible en source d'une arête de retour vers la condition. Le validateur SSA détecte alors le bloc inaccessible. Le correctif exige un résultat de compilation qui représente explicitement la terminaison du flot, ou un terminator `unreachable` propagé et pris en charge dans toutes les passes ; ne pas masquer ce cas en relâchant le validateur.

Les correctifs précédents de `compileWhile` (condition avec CFG imbriqué) et `compilePow` (opérandes avec CFG imbriqué) ont des tests de régression dans `src/core/test_mir_soundness.zig`. Le test `compilePow` vérifie maintenant le phi retourné et son prédécesseur initial exact. **Ces tests ne sont pas confirmés exécutés.**

### CI et preuve

Au contrôle du HEAD `57433aa9439c0b10428dbb8c244d1e8b8a066e92`, aucun workflow run ni status n'est retourné pour le commit. La branche est divergente de `main` (171 commits en avance, 27 en retard) et la PR #1068 reste non fusionnable. Ne pas considérer les tests présents comme verts, ne pas merger et ne pas annoncer une certification.


### Précision après relecture de `compileIf` et du type MIR (2027-01-01)

Le type `BasicBlock.terminator` dans `src/core/mir/types.zig` ne représente que `jump`, `branch`, `ret` et `fallthrough`. Le contrat de `compileExpr` retourne uniquement un registre et fait évoluer un `BlockId` par pointeur ; il ne peut donc pas signaler directement « cette expression n'a pas de continuation ». Dans `compileIf`, quand aucune branche ne rejoint le merge, le code écrit un `const_int 0` dans le merge puis retourne ce registre et le merge comme continuation. Si les deux branches sont terminales (ex. deux `break`), le merge n'a aucun prédécesseur réel. Le consommateur englobant peut néanmoins le traiter comme un fallthrough.

La correction durable doit définir un résultat de compilation explicite (valeur + bloc de continuation optionnel/état de flot) ou introduire un état terminal explicite dans le MIR et le propager à tous les consommateurs, validateurs, interpréteurs et backends. Avant de choisir, inventorier tous les usages de `BasicBlock.terminator`, les passes de fusion/TCO, l'interpréteur, QBE, WASM et les outils d'inspection. Un terminator `unreachable` isolé, sans migration exhaustive, serait une nouvelle source d'incohérence.

Cas de test à couvrir une fois le contrat décidé : les deux branches `break`, les deux branches `ret`, une branche terminale et l'autre normale, un `if` terminal imbriqué dans la condition de boucle, et un `if` terminal dans une expression de puissance. Vérifier la validité SSA, l'absence d'arêtes depuis un bloc sans continuation et le comportement natif.


### Traçage des consommateurs du terminator (2027-01-01)

L'inventaire initial confirme que le contrat de flot est transversal :

- `src/core/mir/types.zig` déclare exactement `jump`, `branch`, `ret`, `fallthrough` dans `BasicBlock.terminator`.
- `src/core/mir/validate.zig` rejette `fallthrough` non résolu et considère `ret/fallthrough` sans successeur dans `cfgHasEdge`.
- `src/core/mir/interp.zig` traite `fallthrough` comme `NoReturn` à l'exécution.
- `src/backend/mir_qbe.zig` possède son propre calcul de prédécesseurs/edges pour valider les phi, puis valide les références de blocs avant émission.
- `src/core/mir/compile.zig` contient des consommateurs directs dans `compileIf`, `compileWhile`, `compilePow`, `compileBreak`, et de nombreux appels récursifs à `compileExpr`. Une modification de signature devra donc être migrée à tous les appels, pas uniquement aux quatre helpers de contrôle.

Cet inventaire n'est pas encore exhaustif : les transformations (fusion SCC/TCO), autres backends et outils qui lisent ou réécrivent les terminators doivent être recherchés avant de figer le nouveau type. Le prochain changement de code doit commencer par ce recensement complet et une matrice de tests, pas par l'ajout isolé d'un nouveau tag.


### Complément d'inventaire — consommateurs MIR confirmés (2027-01-01)

Une relecture ciblée des sources de la branche a confirmé des consommateurs supplémentaires du terminator. Cet inventaire est une photographie du code consulté, pas une preuve d'exhaustivité ni de parité backend.

| Fichier | Consommation observée | Conséquence pour une évolution du flot |
|---|---|---|
| `src/core/mir/types.zig` | `copyBlocksForFusion` et `copyBlocksForFusionN` recopient les terminators en décalant registres et blocs. | Tout nouvel état terminal doit être copié explicitement ; les transformations SCC doivent préserver le sens du contrôle. |
| `src/core/mir.zig` | `hasTailCallTo` reconnaît les retours directs et les sauts vers un bloc phi-only terminé par `ret`; l'interpréteur et le dump MIR commutent sur les quatre tags. | Le TCO dépend de la forme des terminators ; le dump et l'interpréteur doivent être migrés et testés. |
| `src/backend/mir_wat.zig` | L'émetteur WAT inspecte les terminators pour le TCO, les transferts de phi et l'émission jump/branch/ret/fallthrough. | Ajouter un tag sans lowering WAT explicite n'est pas compatible. |
| `src/backend/mir_qbe.zig` | Validation CFG/phi puis émission des terminators ; `fallthrough` est rejeté. | Conserver le rejet strict des états non résolus. |
| `src/core/mir/validate.zig` | Validation structurelle/SSA et calcul des prédécesseurs à partir des terminators. | Le contrat de reachability et les règles de prédécesseurs doivent être définis avant migration. |
| `src/core/mir/interp.zig` | Exécute jump/branch/ret ; `fallthrough` donne `NoReturn`. | L'interpréteur est un oracle de comportement seulement après alignement de ses erreurs et transitions. |
| `src/core/x86_64.zig` | Émet jump/branch/ret/fallthrough, mais le lowering des instructions est rudimentaire et ne constitue pas une preuve de backend natif complet. | Ne pas compter ce fichier comme backend paritaire sans audit sémantique et tests différentiels. |
| `src/commands/mir_lower.zig`, `src/commands/compile_c_cmd.zig` | Appellent `compileExpr`, puis posent `ret` si le bloc courant reste en `fallthrough`. | Ces wrappers devront consommer le résultat de flot optionnel au lieu de supposer qu'un registre existe toujours. |
| `src/core/mir.zig` (clonage) | `cloneFunction` copie directement le terminator ; d'autres chemins de construction créent des blocs en `fallthrough`. | Clonage, fusion, sérialisation/dump et builders doivent être inclus dans la matrice. |

Le contrat actuel de `compileExpr` reste `MirError!Reg` avec un `*BlockId` mutable. Le choix de migration recommandé reste un résultat explicite, par exemple `CompileResult{ value: ?Reg, continuation: ?BlockId }`, mais ce type n'est qu'une proposition : il faut vérifier les expressions sans valeur, les `break` avec valeur, les retours, les closures levées et les effets avant de le figer. Une union de flot typée peut être préférable si elle rend impossible l'état incohérent « valeur absente mais continuation présente ».

**Tests de migration obligatoires :** chaque constructeur de terminator, chaque transformateur de blocs, chaque consommateur d'exécution et chaque backend doit avoir au moins un test de comportement ou un test de rejet explicite. Pour le cas `if` à deux branches terminales, vérifier en particulier qu'aucun bloc merge artificiel ne devient source d'une arête, que le phi n'invente aucune valeur, et que l'interpréteur, QBE et WAT s'accordent. Les sources listées ci-dessus ont été inspectées statiquement ; aucun build ni test n'est revendiqué par cette mise à jour documentaire.


### Complément — propagation des expressions terminales dans les producteurs (2027-01-01)

La relecture de `compileWhile` et `compilePow` montre un risque plus large que le merge sans prédécesseur de `compileIf` :

- `compileWhile` installe `loop_exit_block` avant de compiler la condition. Si cette condition produit elle-même un flot terminal (par exemple un `if` dont toutes les branches font `break`), le code reprend néanmoins avec le `b_cond` retourné par adresse, ajoute une constante de sortie et remplace son terminator par un `branch`. Le fait que `compileExpr` retourne un registre ne prouve pas que le bloc reste ouvert.
- `compileWhile` compile également le corps puis ajoute un saut vers l'en-tête uniquement si le terminator courant vaut `fallthrough`. Ce garde-fou est utile, mais il ne compense pas l'absence d'un résultat de compilation indiquant explicitement si une continuation existe.
- `compilePow` compile la base et l'exposant dans `b_entry` puis ajoute l'initialisation de l'accumulateur et un saut vers l'en-tête sans vérifier que le bloc final est encore `fallthrough`. Une sous-expression terminale peut donc être suivie d'une émission dans un bloc déjà terminé ou d'un remplacement de terminator.
- `compileIf` traite une branche terminale et une branche normale en conservant un incoming unique, ce qui peut être valide. Lorsque les deux branches sont terminales, il matérialise encore un merge sans prédécesseur et une valeur zéro synthétique, qui ne représentent pas le flot source.

Ces constats sont issus d'une lecture statique du code sur la branche. Ils ne constituent pas une preuve qu'un programme utilisateur précis déclenche déjà chaque cas, et aucun test d'exécution n'est revendiqué.

**Règle de correction :** chaque appel récursif de compilation doit rendre explicite la continuation. Un résultat typé doit distinguer au minimum « valeur avec bloc de continuation » de « flot terminal » ; les consommateurs (`bind`, application, condition, boucle, puissance, wrappers de fonctions et commandes) ne doivent émettre aucune instruction après un résultat terminal. Les constructions de contrôle doivent relier uniquement des prédécesseurs réellement terminés par l'arête attendue. Il faut préserver les valeurs de `break` et leur bloc source pour les phi de sortie, sans créer de continuation factice.

**Tests de régression à ajouter avant certification :**
1. `while` dont la condition contient un `if` terminal sur les deux branches ;
2. `while` dont le corps contient un `if` terminal sur les deux branches ;
3. `pow` dont la base, puis séparément l'exposant, est une expression terminale ;
4. `if` avec une branche terminale et une branche normale, puis deux branches terminales ;
5. `bind` et application dont une sous-expression termine le flot ;
6. vérification que chaque bloc ne reçoit jamais d'instruction après un terminator, que chaque phi correspond exactement aux prédécesseurs CFG, puis validation SSA et exécution différentielle interpréteur/QBE/WAT lorsque ces chemins sont supportés.

Ne pas contourner ces cas en insérant `ret 0`, en réouvrant un bloc terminé ou en assouplissant le validateur. Le contrat de flot doit être corrigé à la frontière `compileExpr` et propagé de façon cohérente.


## Relecture des conditions terminales (2027-01-01, HEAD audite)

La lecture des corps exacts de `compileIf` (lignes 1888-1935) et `compileWhile` (lignes 1935-2000) confirme un cas supplémentaire à traiter dans la migration du flot :

- `compileIf` compile `cond_id` dans `b_entry`, puis affecte sans vérifier son état un terminator `.branch` à `self.blocks[b_entry]`. Si la compilation de la condition a déjà terminé ce bloc ou a produit un flot terminal, le terminator est remplacé. Le type de retour `MirError!Id` ne permet pas de distinguer ce cas d'une condition normale.
- `compileWhile` effectue le même type de reprise après compilation de `cond_id` : il ajoute `normal_exit_reg` puis affecte un `.branch` à `b_cond` sans exiger une continuation ouverte. Le correctif antérieur qui utilise le bloc final `b_cond` résout le cas d'une condition qui crée des blocs et revient normalement ; il ne résout pas une condition terminale.
- Le cas n'est pas corrigé en vérifiant seulement `terminator == .fallthrough` après compilation : il faut propager un résultat « terminal » jusqu'au parent et ne pas créer les branches aval dans ce cas.

Cette observation est une revue statique du code présent sur la branche au moment de l'audit. Elle ne prétend pas qu'un test reproduisant ce scénario a été exécuté. Elle renforce le contrat de migration : le résultat de compilation doit transporter ensemble la valeur et la continuation éventuelle, et toute écriture de terminator doit être conditionnée par l'existence d'une continuation valide.
