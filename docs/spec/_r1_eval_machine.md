# R1 — Machine d'évaluation explicite

**Date** : 2026-12-25  
**Statut** : prototype R1.1 intégré au module de l'évaluateur ; R1.2 partiel (comparaisons et conditionnelles) ; migration du chemin principal non commencée.  
**Portée** : remplacer progressivement les activations récursives Zig de `Engine.evaluate` par un état d'exécution possédé, suspendable et reprenable.

Ce document complète `_runtime_execution_audit.md`. Il remplace les anciennes hypothèses de reprise par simple capture de pile décrites dans `_capture_eval.md` et `_a3b_resume_strategy.md`.

## 1. Invariant fondamental

Une continuation n'est pas une copie de la pile logique. C'est un état suffisant pour calculer le prochain pas sémantique sans réexécuter un pas déjà validé.

La capture de `CaptureStack` actuelle ne satisfait pas cet invariant :

- `Frame` mémorise `id`, `env`, `kind`, `args_done_len` et `args_left` ;
- elle ne mémorise pas les valeurs des arguments déjà évalués ;
- `evaluate` reste récursif : après propagation de `SuspendRequested`, les activations Zig qui auraient consommé le résultat ont disparu ;
- restaurer ces frames ne restaure donc pas les continuations de retour de ces activations ;
- `engine.capturing` reste désactivé par défaut et n'a pas de site d'activation dans le chemin courant.

Les frames symboliques restent utiles pour l'introspection et l'analyse. Elles ne doivent pas être présentées comme une continuation exécutable.

## 2. Contrat de la machine

Le futur moteur possède explicitement :

- le `Store` et l'`Engine` associés à l'évaluation ;
- une pile de frames de contrôle ;
- un emplacement de résultat (la valeur du dernier pas terminé) ;
- l'environnement courant, conservé par ownership/refcount ;
- le prompt et le contexte de handlers applicables ;
- l'état des ressources et des opérations à nettoyer ;
- le statut de l'évaluation.

Le contrat observable est :

```zig
pub const StepOutcome = union(enum) {
    running,
    completed: expr.Id,
    suspended: Suspension,
    failed: EvalError,
    cancelled: CancelReason,
};
```

Ce fragment est un contrat conceptuel, pas du code compilable à intégrer tel quel. Une suspension doit porter l'état de machine possédé ; elle ne doit pas exposer une adresse de pile native.

Une frame n'est dépilée qu'après validation de son résultat. Un résultat enfant est remis à la frame parent par l'emplacement de résultat, puis la frame parent avance sa phase. Aucun argument ni effet déjà validé ne peut être rejoué.

## 3. Frames de contrôle V1

La première migration couvre l'application et ses arguments. Les variantes suivantes sont nécessaires pour converger vers l'évaluateur complet :

| Frame | État persistant minimal |
|---|---|
| `apply` | opérateur résolu, liste d'arguments, index du prochain argument, valeurs déjà calculées, environnement, phase de dispatch |
| `if` | condition terminée, branche sélectionnée, expression de branche restante |
| `let` / liaison | valeur terminée, environnement enfant possédé, corps restant |
| appel de fonction | fonction, clause retenue, arguments liés, progression des gardes, corps |
| constructeur / tuple | constructeur, index, valeurs déjà calculées |
| séquence | index de l'expression courante et résultat précédent |
| handler d'effet | prompt, handler, opération, continuation de retour et état du handler |
| bracket / local / catch | ressource acquise, phase, action de sortie, chemin de nettoyage |

Les expressions et les `Id` du Store peuvent être conservés comme indices tant que le Store reste le même et que ces indices restent valides. Une continuation détachée du Store devra ultérieurement posséder ou référencer explicitement le Store ; elle ne pourra pas supposer que l'indice suffit.

## 4. Architecture d'exécution

La machine avance par petits pas :

1. Lire la frame au sommet.
2. Effectuer une seule transition locale qui ne perd pas d'état.
3. Si une sous-expression est nécessaire, empiler sa frame.
4. Si une valeur est produite, la déposer dans le slot de résultat.
5. Au prochain pas, la frame parent consomme ce résultat et avance son état.
6. Renvoyer `completed` lorsque la racine est terminée, ou `suspended` en conservant la machine intacte.

La machine ne doit pas appeler récursivement le même évaluateur pour les sous-expressions qu'elle prétend rendre reprenables. Sinon la pile native reste le véritable stockage de la continuation.

## 5. Migration incrémentale

### R1.0 — contrat et instrumentation

- Garder l'évaluateur récursif existant comme oracle différentiel.
- Définir les transitions et la propriété des frames.
- Inventorier les chemins de dispatch réellement utilisés, sans réécrire les magics en bloc.
- Ne pas activer `Engine.capturing` comme substitut à la machine.

### R1.1 — vertical slice `apply`

- Implémenter une frame d'application et le slot de résultat.
- Évaluer opérateur puis arguments dans le même ordre que le moteur existant.
- Stocker chaque valeur avant de passer à l'argument suivant.
- Autoriser une suspension entre deux arguments.
- Reprendre au prochain argument sans rejouer les précédents.
- Comparer le résultat final à l'évaluateur historique.

### R1.2 — contrôle et appels

- `if` et comparaisons pures : prototype partiel déjà présent, avec évaluation de la seule branche sélectionnée.
- `seq` et `block` : frame explicite commune pour les séquences n-aires non vides. Les expressions sont évaluées strictement de gauche à droite ; chaque résultat intermédiaire est abandonné et le dernier devient le résultat. Les enfants sont copiés dans une tranche possédée par la frame, indépendante de la croissance de `Store.pool`. La reprise conserve l'index courant et ne rejoue pas les expressions déjà terminées.
- `let` (forme S-expression) et `.bind` (forme Core) : une frame explicite évalue la valeur dans l'environnement parent, clone l'environnement, installe le binding dans le clone, puis évalue le corps. La frame conserve parent et enfant ; la sortie restaure le parent et libère l'enfant. Les symboles liés sont résolus depuis l'environnement courant. Les scopes imbriqués masquant le même symbole sont testés. La forme S-expression exige un binder symbole et trois arguments ; les holes restent non pris en charge. Les bindings Core sans corps renvoient la valeur sans modifier l'environnement.
- `tuple` : frame n-aire possédant ses enfants et ses valeurs déjà évaluées ; construction seulement après évaluation de tous les éléments, dans l'ordre gauche-droite. La reprise ne rejoue pas les éléments précédents. Cela couvre le tuple builtin, pas les constructeurs ADT utilisateur.
- Les constructeurs ADT utilisateur et appels de fonctions/clauses restent à migrer.

### R1.3 — effets et nettoyage

Intégrer prompts, `perform`, `resume`, `bracket`, `local` et `catch`. Vérifier les prompts imbriqués, le one-shot, l'annulation et le nettoyage exactement une fois.

### R1.4 — convergence

Une fois les formes nécessaires migrées, raccorder `evalWithBudget` et le scheduler au contrat de suspension. `yield state` reste un mécanisme distinct jusqu'à ce qu'une conversion explicite vers la même machine soit testée.

## 5.1 — Contraintes vérifiées dans l'implémentation actuelle

Inspection de `src/core/expr.zig` et `src/core/engine_expr.zig` sur `main` (2026-12-25).

### Store et durée de vie des données

- `Store.nodes`, `Store.pool`, `Store.lits` et l'interner sont des buffers append-only pendant l'évaluation normale, mais leurs allocations peuvent être déplacées lors d'une croissance.
- Un `Id` reste l'identifiant logique d'un nœud ; un pointeur vers un `Node`, une slice de `pool.items` ou un pointeur vers un buffer ne constitue pas un état de continuation stable.
- `Store.applyArgs` et `spanSliceConst` renvoient des vues sur `pool.items`. La machine doit copier les enfants d'une expression dans une frame possédée avant toute transition susceptible d'ajouter des nœuds ou des spans.
- Les `Id` seuls ne suffisent pas à rendre une continuation autonome : elle reste liée à la durée de vie du `Store` et de son interner. R1 est local à un Store vivant ; le détachement et la migration inter-Store sont hors périmètre.

### Environnements

- `Env.ref/unref` est un comptage de références non atomique ; `Env.put/delete` modifie directement la table partagée.
- Le comptage de références garantit la durée de vie, pas l'immuabilité ni l'isolation logique.
- Le chemin `.bind` évalue la valeur, modifie l'environnement courant, évalue le corps, puis restaure l'ancien binding avec un `defer`. Une suspension entre la mutation et la restauration ne peut pas laisser cet environnement partagé dans cet état.
- Une frame reprenable doit donc posséder un environnement isolé pour les scopes mutables. Pour le premier sous-ensemble pur, on peut conserver une référence à l'environnement sans le modifier ; dès que `.bind` entre dans le périmètre, il faut une frontière d'environnement clonée ou persistante, avec restauration explicite portée par la machine.

### Sémantiques d'application observées

- L'application d'une lambda non symbolique évalue l'opérateur, puis l'argument, substitue le paramètre dans le corps et peut reconstruire une application pour les arguments excédentaires.
- Les fonctions utilisateur passent par `Engine.evalFunction`, qui évalue ses arguments avant de créer son environnement de clause ; gardes, patterns et TCO sont ensuite traités dans cette fonction.
- `if` n'évalue que la condition et la branche choisie ; `seq/block` évaluent séquentiellement ; `tuple` construit un résultat après évaluation de chaque élément.
- Les magics sont hétérogènes : certaines évaluent leurs arguments elles-mêmes, certaines mutent Engine/Store ou interagissent avec le système. Leur simple présence sous un nœud `.apply` ne permet pas de les traiter comme une application stricte ordinaire.

### Première tranche retenue

R1.1 commence par un interpréteur de transitions privé, sans changer le chemin par défaut :

1. Expressions feuilles littérales.
2. Applications dont l'opérateur est un symbole reconnu comme opérateur arithmétique pur.
3. Arguments limités au même sous-ensemble, évalués strictement de gauche à droite.
4. Résultat calculé avec les primitives arithmétiques existantes, sans reproduire leurs règles de calcul.
5. Suspension autorisée uniquement entre deux arguments ; les valeurs déjà produites sont stockées dans la frame.
6. Tout nœud hors sous-ensemble retourne un résultat explicite « non pris en charge » afin que le pilote de test puisse utiliser l'évaluateur historique depuis le début. Aucun fallback récursif ne doit être présenté comme une continuation.

Cette première tranche n'est pas encore une continuation universelle. Elle sert à valider le cycle frame → résultat enfant → progression → suspension → reprise, avec un cas observable et sans effet externe. Les tests différentiels doivent comparer les deux évaluateurs sur les mêmes expressions prises en charge. Le test de non-rejeu utilisera ensuite un opérateur de test instrumenté, avant d'autoriser des magics à effets.

### Préconditions avant extension

- Un contrat d'isolation des environnements, testé sur allocation échouée et annulation.
- Un stockage possédé des listes d'enfants, sans alias de `pool.items`.
- Une séparation entre opération pure et opération à effets, avec point de commit explicite pour chaque effet.
- Une politique explicite de fallback : une évaluation non prise en charge recommence uniquement avant le premier effet observable ; après un effet, le fallback est interdit.

## 5.2 — Premier prototype exécutable R1.1

Branche de travail : `r1/arithmetic-step-machine`.

Le prototype `R1StepMachine` dans `src/core/engine_expr.zig` matérialise le contrat de petits pas sur un sous-ensemble volontairement restreint :

- littéraux ;
- applications binaires imbriquées des opérateurs `+`, `-`, `*`, `/` (et leurs noms Core `add/sub/mul/div`) ;
- conditionnelles `if` encodées comme `apply(sym("if"), [condition, then, else])`, avec condition booléenne ;
- évaluation stricte de gauche à droite pour les arguments arithmétiques ; seule la branche sélectionnée d'un `if` est évaluée ;
- pile de frames possédées, chaque frame stockant les deux `Id`, les valeurs calculées et l'indice du prochain argument ;
- aucun appel à `evaluate()` depuis la machine ;
- états terminaux explicites `completed`, `unsupported` ou `failed` ; une erreur de `evalBinary` est mémorisée et toute reprise ultérieure retourne `failed` sans retenter le calcul.

Le pilote contrôle le quantum en appelant `step()` autant de fois qu'autorisé, puis conserve la machine pour la reprise. La valeur d'un argument déjà terminé reste dans la frame parente ; la reprise passe au prochain argument au lieu de recommencer l'expression.

Six tests sont présents dans le même module :
1. suspension volontaire après l'évaluation du premier littéral d'une expression arithmétique imbriquée, puis reprise jusqu'au résultat 6 ;
2. rejet explicite d'une application non arithmétique, sans fallback vers l'évaluateur récursif ;
3. comparaison différentielle entre la machine et `Engine.eval` sur une expression imbriquée ;
4. échec terminal sur division par zéro, conservation de l'erreur et appels répétés à `step()` sans nouvelle transition ;
5. comptage des feuilles consommées : le compteur vaut 1 au point de suspension puis 3 à la fin, ce qui détecte un rejeu du premier littéral ;
6. conditionnelle dont la branche non sélectionnée contient volontairement une opération non prise en charge : le résultat termine correctement et le compteur confirme que seule la condition et la branche sélectionnée ont été évaluées.

**Limites connues du prototype :**
- ce n'est pas encore le chemin par défaut de `Engine.eval` ;
- seuls les littéraux, les applications arithmétiques binaires et les conditionnelles à condition booléenne sont pris en charge ;
- la division conserve la sémantique de `evalBinary` ;
- l'état reste attaché à la durée de vie du `Store` ;
- le compteur de feuilles est une instrumentation interne au prototype : il prouve l'absence de rejeu de feuilles dans ce parcours arithmétique pur, pas l'absence de rejeu d'un effet externe ;
- les comparaisons pures sont prises en charge dans les conditions (R1.2 partiel), mais les appels, variables, gardes, effets et constructeurs généraux ne sont pas encore migrés ;
- ni préemption automatique, ni scheduler, ni capture de continuation utilisateur ne sont branchés.

Le prototype doit rester séparé de `Engine.eval` tant que le sous-ensemble n'est pas étendu et que les tests différentiels ne couvrent pas les nouvelles formes. La CI verte du commit qui l'introduit valide le prototype, pas son intégration au chemin principal.


## 5.3 — Comparaisons pures dans les conditions (R1.2 partiel)

La machine sait maintenant évaluer les six opérateurs de comparaison déjà définis par l'évaluateur (=, !=, <, >, <=, >=, ainsi que leurs alias nommés), avec des frames distinctes des opérations arithmétiques. Le résultat booléen peut alimenter une frame if, qui ne lance que la branche sélectionnée.

Le test de progression utilise une condition 1 < 2, sélectionne la valeur 7 et place volontairement @spawn dans la branche non sélectionnée. La machine termine, produit 7 et ne consomme que les trois feuilles attendues (1, 2 et 7).

**Limites :** les comparaisons ne rendent pas les appels, variables, gardes, effets ou constructeurs généraux reprenables. Les opérandes doivent eux-mêmes appartenir au sous-ensemble de la machine. Les comparaisons délèguent à evalCmp pour conserver les règles existantes ; aucun nouveau moteur de comparaison n'est introduit.

## 6. Tests bloquants

- Différentiel : même résultat et même erreur que l'évaluateur historique sur le corpus.
- Effet non idempotent dans le premier argument : une suspension dans le deuxième argument ne rejoue jamais le premier.
- Plusieurs arguments : suspension à chaque frontière possible, reprise jusqu'à completion.
- Ordre d'évaluation conservé.
- Allocation échouée pendant empilement : machine et ownership cohérents.
- Annulation : libération de chaque environnement/ressource exactement une fois.
- Prompts imbriqués : une capture ne traverse pas le prompt extérieur.
- One-shot : une continuation consommée ne peut pas être reprise une deuxième fois.

## 7. Décisions et non-objectifs

- **Frames explicites, pas CPS intégral** : préserver les appels directs hors du chemin migré, limiter les changements et mesurer le coût.
- **Pas de scheduler préemptif dans ce lot** : le scheduler ne doit recevoir qu'une suspension possédant un état réellement reprenable.
- **Pas de distribution** : une machine locale dépend encore du Store et des ressources du processus.
- **Pas de promesse de sûreté QTT** : l'ownership runtime doit être démontré indépendamment du checker dépendant encore incomplet.
- **Pas de réévaluation d'arguments impurs** : la pureté supposée n'est pas une stratégie de reprise.

## 8. Critère de sortie R1

R1 n'est terminé que lorsque l'application, les formes de contrôle nécessaires, les appels et les effets traversés par le chemin supporté peuvent suspendre puis reprendre avec leurs tests de non-rejeu verts. La simple existence d'une pile de frames, d'un `Continuation` copié ou d'un flag `capturing` ne satisfait pas ce critère.


## 5.4 — Environnements lexicaux possédés (R1.2 partiel)

Le prototype accepte maintenant les nœuds Core `.bind`, la forme S-expression `let` et les symboles liés, uniquement lorsqu'il est initialisé avec `R1StepMachine.initWithEnv`.

- La machine retient une référence à l'environnement racine pendant toute sa durée de vie.
- À l'entrée d'un `.bind` avec corps, la valeur est évaluée dans l'environnement parent. Après validation de cette valeur, un clone indépendant est créé et le binding est installé dans ce clone.
- Le corps s'exécute avec le clone comme environnement courant. La frame conserve les pointeurs parent/enfant ; à la sortie, le parent est restauré avant que la référence de l'enfant soit libérée.
- Les frames imbriquées suivent le même protocole. Un binding interne peut masquer un nom sans modifier le binding du scope externe.
- Un `.bind` sans corps (un enfant) retourne sa valeur et ne crée pas de scope observable ; un `.bind` avec corps (deux enfants) ouvre le scope. Toute autre arité est rejetée comme `unsupported`, sans ignorer d'enfants.
- La forme S-expression `let` réutilise la même frame et clone l'environnement avant de poser le nom. Elle préserve donc un éventuel binding homonyme du caller, contrairement au handler historique qui supprimait le nom à la sortie. Le sous-ensemble actuel refuse les binders qui ne sont pas des symboles.
- Si l'environnement est absent ou si une forme dépasse le sous-ensemble supporté, la machine retourne `unsupported`. Une erreur d'allocation est terminale et ne laisse pas de binding partiellement installé.
- Les tests de régression couvrent les scopes Core imbriqués avec shadowing et suspension, le rejet des arités `.bind` non prises en charge, ainsi que `let` S-expression sur un nom déjà présent dans l'environnement racine. Ils vérifient les résultats et l'absence de mutation de l'environnement caller.

**Limites :** `Env.clone` copie la table de bindings, pas les objets référencés par les `Id`. La machine reste liée au Store et au même allocator ; les références d'environnement ne sont pas atomiques et ne peuvent pas encore être partagées entre workers. Les tableaux d'arguments et de valeurs des frames tuple partagent désormais une seule allocation contiguë. Cette tranche ne rend pas les closures générales, `letrec`, les appels utilisateur, les effets ou la mutation arbitraire reprenables. Elle établit seulement l'isolation et la durée de vie nécessaires à la prochaine tranche.


## 5.5 — Construction de tuples reprenable (R1.2 partiel)

Le builtin `tuple` possède maintenant une frame n-aire dédiée. Elle réserve un unique bloc contigu pour les `Id` des éléments et les valeurs calculées, puis avance strictement de gauche à droite. Le nœud tuple final n'est construit qu'une fois tous les éléments terminés. La suspension conserve l'index et les valeurs déjà produites ; `deinit` et `popFrame` libèrent les deux tableaux possédés. Le test suspend après le premier élément (lui-même une addition), reprend, vérifie le résultat et confirme que les quatre feuilles attendues n'ont été consommées qu'une fois.

Cette frame ne traite pas encore les constructeurs ADT déclarés par `data`, leurs tags runtime, ni les appels de clauses. Elle ne modifie pas `Engine.eval`.

## 9.1 — Premier transfert one-shot R1 (prototype local)

`R1Continuation` fournit maintenant une première enveloppe de propriété autour de l'état exact de `R1StepMachine` :

- Capture autorisée uniquement à une frontière où la machine est `running`. Elle transfère le buffer `frames` et ses allocations internes sans clone, ainsi que `current`, `result`, les compteurs et les références d'environnement.
- La machine source devient `suspended` et ne détient plus le buffer ni la référence racine. Son `deinit` reste sûr après transfert.
- `resume` consomme le handle et reconstruit une machine exécutable. Un second `resume` retourne `InvalidContinuation`.
- `deinit` sur un handle non consommé abandonne l'état et libère les frames, les allocations de séquence/tuple, les environnements enfants et la référence racine par le chemin de destruction existant.
- Le test de transfert vérifie l'identité du buffer, le non-rejeu des feuilles, le résultat final et le rejet du double-resume.
- Un test complémentaire capture la machine alors qu'un binding imbriqué est actif : l'environnement lexical enfant et les trois frames (deux bindings et l'application englobante) traversent le transfert one-shot, la reprise termine avec le même résultat sans rejouer les feuilles, et l'environnement parent reste inchangé.

**Périmètre et limites :** ce handle est encore privé au module d'évaluation. Il ne retient pas le `Store` : celui-ci reste emprunté et doit survivre au handle et à la machine reprise. Le transfert n'est pas encore raccordé à `continuation.Continuation`, au scheduler, au quantum CPU, aux acteurs ou au réseau. Il n'existe pas encore de protocole d'effet capturable. La capture n'alloue pas et ne peut donc pas échouer après le contrôle d'état ; l'OOM de la reprise n'est pas applicable à cette opération de transfert. Il s'agit d'une première primitive testée, pas encore d'une continuation portable entre processus.

## 9. Convergence avec les continuations runtime (prochaine tranche)

Le prototype R1 et `src/core/continuation.zig` ne représentent pas encore le même objet :

- `R1StepMachine` contient un état exécutable local : expression courante, slot de résultat, phase de chaque frame, enfants possédés, valeurs déjà calculées et environnements retenus.
- `continuation.Frame` / `CaptureStack` contiennent des frames symboliques (position, identifiant d'expression, environnement, compteurs). Le modèle historique documente explicitement que certains arguments peuvent être réévalués au resume.
- Une frame symbolique ne doit donc pas être convertie artificiellement en frame R1, ni être annoncée comme une continuation exécutable.

### Transfert de propriété requis

La première continuation R1 doit être une enveloppe one-shot autour de l'état exact de `R1StepMachine` :

1. **Capture** : transférer la propriété du buffer `frames` (sans recopier ni reconstruire les frames), puis enregistrer `current`, `result`, `state`, `current_env` et les compteurs nécessaires.
2. **Environnements** : conserver la référence racine ; les références des environnements enfants restent détenues par les frames binding. Le transfert ne doit ni ajouter une référence par alias ni libérer un environnement encore référencé.
3. **Store** : la continuation reste liée au `Store` propriétaire tant qu'aucun handle stable inter-Store n'existe. Le `Store` doit donc rester vivant et ne peut pas être réinitialisé pendant qu'une continuation le référence.
4. **Resume** : consommer le handle one-shot et transférer le buffer et les références vers une nouvelle machine R1. Un deuxième resume doit échouer sans toucher à l'état déjà transféré.
5. **Drop/cancel** : libérer exactement une fois les allocations `sequence_args` / `tuple_storage`, les environnements enfants, la référence racine et le buffer de frames.
6. **Échec de capture** : préserver la machine source si la réservation ou la préparation du transfert échoue ; ne jamais laisser un demi-transfert.

### Safepoints et effets

Le quantum CPU/fuel doit être vérifié entre transitions R1, pas au milieu d'une mutation de frame. Une suspension à la frontière d'une transition conserve le prochain pas à exécuter. Les effets ne peuvent être intégrés qu'après définition d'un protocole d'opération : effet non encore exécuté, effet terminé avec résultat conservé, ou effet en attente avec identifiant de requête. Une reprise ne doit jamais réémettre un effet déjà acquitté.

### Critères bloquants

- capture puis resume donne le même résultat et la même trace observable qu'une exécution sans suspension ;
- aucune feuille, aucun argument et aucun effet antérieur au safepoint n'est rejoué ;
- double-resume, double-drop, abandon après capture et OOM sont testés avec allocateur comptable ;
- la durée de vie du Store et des Env est vérifiée sous capture, reprise, annulation et erreur ;
- les frames sont transférées, pas clonées sur le chemin chaud ;
- le scheduler ne met une tâche en `.preempted` qu'après obtention d'une continuation R1 possédée.

La convergence complète n'est pas encore implémentée. Le premier transfert local one-shot est décrit en section 9.1 ; il reste à le raccorder au protocole de continuation runtime, à définir la durée de vie du Store, puis à intégrer scheduler et effets. La validation de R1.2 (frames lexicales et tuples) reste le prérequis.

### Règle opérationnelle des emprunts du Store

Toute slice issue de `spanSlice`, `spanSliceConst` ou `applyArgs` est empruntée et liée à l'adresse courante de `pool.items`. Avant un appel susceptible d'ajouter un span, d'évaluer récursivement ou d'abaisser des enfants, le code doit copier les `Id` nécessaires dans une allocation possédée. Cette règle vaut pour l'évaluateur principal, les évaluateurs d'assertion, les transformations symboliques et les lowerers ; une capacité préallouée ne la remplace.

### Contrat de capacité du Store

`Store.init` construit un Store vide sans réservation cachée.
`Store.initWithCapacity` est explicitement fallible et réserve les
buffers `nodes`, `pool` et `lits` avec propagation des erreurs.
Le runtime long-lived utilise cette API et propage `OutOfMemory` ;
aucun `catch {}` de préallocation ne masque désormais une capacité
partiellement réservée. Les append et réservations ultérieurs restent
fallibles : aucune capacité préallouée ne sert de garantie de durée
de vie pour une slice empruntée.
