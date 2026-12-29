# Base de confiance Heaven

> Contrat d'audit. Version initiale : 2026-12-24. Révision : 2026-12-29.
> Ce document distingue les propriétés observées, les vérifications exécutées
> et les garanties formelles. Il ne transforme pas une présence de code ou un
> test vert en preuve mathématique.

## 1. Règle de lecture

Une affirmation de confiance doit préciser quatre choses :

1. **Objet** : quel artefact est couvert (terme, fichier, compilation, binaire).
2. **Hypothèses** : axiomes, profils, environnement et outils supposés corrects.
3. **Vérificateur** : code exact qui accepte ou rejette l'affirmation.
4. **Évidence** : tests, CI, comparaison différentielle ou preuve formelle.

Les mots suivants ne sont pas interchangeables :

| Étiquette | Sens |
|---|---|
| testé | Un test identifié s'exécute et passe. Cela ne démontre pas l'absence de défaut. |
| validé par différentiel | Plusieurs chemins donnent le même résultat sur un corpus donné. Cela ne prouve pas leur équivalence générale. |
| résolu | Une tactique ou un calcul a atteint son critère opérationnel. Aucun statut de preuve n'en découle automatiquement. |
| axiome | Hypothèse admise sans preuve dans le système considéré. |
| kernel_certified | Un terme de preuve est accepté par le vérificateur du noyau pour un type précis, sous les axiomes et hypothèses explicités. |
| cru | Une hypothèse de confiance est documentée, mais pas vérifiée indépendamment. |

Un test du noyau ne prouve pas la correction du noyau. Un certificat accepté
par un noyau non formellement vérifié reste conditionnel à la correction de
son implémentation et de son compilateur hôte.

## 2. Périmètre réel du chemin de preuve

### 2.1 Noyau Peano

Le vérificateur Peano est dans src/kernel/peano.zig, exposé par
src/kernel/kernel.zig. Son API verify(pool, proof_term, theorem_type)
appelle check, qui infère le type du terme et le compare au type attendu
par conversion.

Le langage de termes comprend notamment variables De Bruijn, application,
lambda, produit dépendant, univers, références, naturels Peano, égalité et
réflexivité. La formation de `Eq A x y` et `refl` est universe-polymorphe ; l'élimination
par `eq_rect_nat` reste actuellement restreinte au fragment `Nat`. Il ne
s'agit pas d'un éliminateur général pour tous les types. `check`
vérifie aussi que le type attendu est lui-même bien formé. Ce n'est pas un CIC
complet, ni un noyau HoTT cubique.

La signature installée par initNatAxioms admet explicitement :

- Nat, zero, succ, add, mul ;
- nat_ind, l'éliminateur de naturels ;
- eq_rect_nat, l'éliminateur d'égalité restreint à Nat.

Ces constantes et leurs types font partie de la base de confiance. Les règles
de réduction de add et mul sont également du code de confiance. `TermPool` est maintenant un type Zig opaque ; `init` alloue l'état interne et renvoie un handle `*TermPool`. Les appelants ne peuvent ni construire un faux pool par littéral, ni modifier directement la signature ou les règles de réduction. `declareAxiom`
valide désormais que le type déclaré est lui-même bien formé avant d'ajouter
l'entrée à la signature ; les types mal formés et les redéclarations
conflictuelles sont rejetés. `verify` revalide les types de la signature et
les liaisons des règles de réduction avant d'accepter un terme. Pour add,
seules les règles récursives sur le premier argument sont définitionnelles :
add(0, n) -> n et add(succ(k), n) -> succ(add(k, n)). La règle
add(n, 0) -> n a été retirée le 2026-12-24 : elle est un théorème à dériver,
pas une règle de calcul. De même, mul(n, 0) -> 0 n'est pas une règle
primitive de réduction : elle doit être dérivée à partir de la récursion de
mul et de add. Les constructeurs `mkAddZeroRightProof` et `mkMulZeroRightProof` produisent
maintenant des candidats par `nat_ind` et `eq_rect_nat`/les règles récursives,
avec des tests directs sur des termes concrets. Ces tests établissent le
comportement du code sur ces cas, pas la correction formelle de l'implémentation
du noyau.

### 2.2 Pont Core vers Peano

src/core/kernel_bridge.zig traduit un sous-ensemble de Store :

- entiers non négatifs ;
- symboles ;
- applications, dont les opérateurs arithmétiques pris en charge.

Les autres formes sont rejetées. Les symboles sont traduits en références
nommées, mais ne sont pas déclarés implicitement comme axiomes. Une référence
absente de la signature explicite doit être rejetée par le noyau.

Le pont possède des tests isolés. Il n'est pas actuellement la preuve que
chaque théorème source passé au noyau correspond au type vérifié par celui-ci.

### 2.3 Orchestration des preuves

Les chemins de preuve doivent rester séparés :

- verifyBySimplify et verifyByRewrite produisent une décision de
  convergence/canonicalisation, pas une certification du noyau ;
- verifyByInduction est un prototype qui vérifie des cas de base et des
  étapes par réécriture symbolique ;
- le prototype d'induction construisait un terme Peano fixe pour
  add_comm, indépendamment de thm.lhs et thm.rhs. Le résultat du
  noyau ne certifiait donc pas nécessairement le théorème demandé.

**Décision de sécurité logique du 2026-12-24 :** tant que le terme de preuve
n'est pas construit à partir du théorème source et lié à son type exact,
verifyByInduction ne peut pas attribuer kernel_certified. Le chemin est
désormais inerte et fermé par défaut : il réinitialise un ancien statut
opérationnel vers proposed tout en préservant les états axiomatiques/trusted,
ne modifie pas l'environnement d'évaluation et ne retourne aucune réussite.
La réactivation exige un test positif, un test négatif et une liaison
explicite source -> terme -> type vérifié.

### 2.4 Prototype de typage dépendant (hors chemin de certification Peano)

Le module `src/kernel/typechecker.zig` définit un prototype séparé de
vérification de termes dépendants, avec variables de De Bruijn, produits
Π, abstractions et applications. La PR #458 a ajouté l'élimination Π
dépendante : après vérification de l'argument, le codomaine est instancié
par substitution de cet argument. Le contrôle de conversion utilisé par
l'application reste une égalité structurelle conservative, et non la
conversion définitionnelle générale du calcul.

Ce module n'est pas le vérificateur Peano décrit en 2.1, n'est pas relié
de bout en bout au statut `kernel_certified`, et ne constitue pas un
noyau CIC/HoTT complet. Les tests de #458 couvrent des cas ciblés ; #482
ajoute des propriétés bornées sur l'arithmétique des indices, mais sa CI
doit être consultée avant d'en déclarer les tests validés. La durée de vie
des termes construits et les allocations partielles en cas d'échec restent
à auditer dans #466. Aucun résultat de ce prototype ne doit être affiché
comme [PROVED].

## 3. Statuts et affichage

Le type unique est src/core/proof_status.zig :

| Statut | Interprétation | Affichage |
|---|---|---|
| proposed | pas de preuve acceptée | [ ] |
| solved | tactique/calcul terminé sans certification du noyau | [SOLVED] |
| axiom | postulat admis | [AXIOM] |
| canonically_equivalent | égalité reconnue par le chemin canonique | [EQ] |
| trusted | confiance externe explicite | [TRUSTED] |
| kernel_certified | terme accepté par le noyau pour le type associé | [PROVED] |
| legacy_unclassified | ancien verified:true sans statut exploitable | [LEGACY] |

Invariants :

- seul kernel_certified donne [PROVED] ;
- depuis la fermeture de verifyByInduction, aucun chemin public de preuve ne
  produit actuellement un nouveau kernel_certified ; le noyau Peano reste
  appelable et testable directement, mais son résultat n'est pas encore lié
  de bout en bout à un théorème .hvn ;
- isCertified et isProved sont vrais uniquement pour kernel_certified ;
- un axiome n'est pas une preuve ;
- une équivalence canonique n'est pas une certification indépendante ;
- une ancienne valeur verified:true sans statut est migrée vers
  legacy_unclassified, jamais vers kernel_certified.
- les statuts positifs relus depuis .heaven_session.json sont rétrogradés à
  legacy_unclassified, car la session ne stocke aucun certificat à revérifier ;
  seul proposed est restauré comme état neutre. Un statut écrit dans un fichier
  modifiable ne peut pas créer une preuve.

Le champ JSON historique verified est une projection de compatibilité,
pas une source d'autorité. Le statut explicite fait foi.

## 4. Carte de confiance des composants

| Composant | Statut d'évidence | Ce que l'évidence couvre | Ce qu'elle ne couvre pas |
|---|---|---|---|
| Parser, élaboration, Core | testé | suites de tests et chemins d'exécution présents en CI | absence de bugs, préservation générale de la sémantique |
| Noyau Peano | testé | tests unitaires du vérificateur et de ses règles | soundness démontrée mathématiquement ou vérification du code Zig |
| Prototype TypeChecker dépendant | expérimental / testé sur cas ciblés | Π-application dépendante et substitution De Bruijn structurelle ; voir #458 et #482 | conversion définitionnelle générale, ownership/OOM complet, soundness formelle ou certification HoTT |
| Pont Core → Peano | testé sur un sous-ensemble | cas isolés lit/sym/apply et rejets explicites | traduction de tout programme ou liaison de chaque énoncé à son type noyau |
| Orchestration simplify/rewrite | testé | discriminateurs positifs/négatifs sur les cas de la suite | certification par le noyau |
| Orchestration induction | prototype désactivé | aucun succès revendiqué ; chemin fermé par défaut | induction générique |
| AST/MIR/QBE/WASM | validé par différentiel sur corpus | accord des moteurs sur les fixtures exécutées | équivalence sémantique générale ou preuve de préservation |
| QTT, budgets, capacités | cru / incomplet | décisions et prototypes partiels documentés | contrôle complet des ressources, coûts ou autorisations |
| Compilation certifiée | spécification | architecture proposée et exigences de certificats | validation indépendante opérationnelle des passes et backends |

Aucun composant ne reçoit ici le statut « prouvé » au sens d'une preuve
formelle de sa propre correction. Le seul statut de théorème [PROVED] est
réservé à un terme accepté par le noyau pour son type exact, sous ses axiomes.

Le chemin WASM historique `heavenProof` ne vérifie pas de terme Peano :
`eval` compare des résultats dans l'environnement courant, `simplify`
compare des formes normalisées, et le mode `induction` échantillonne onze
valeurs. Il ne constitue pas une preuve par induction. La branche de travail
remplace les libellés « proved » par des états `solved`/`canonically_equivalent`,
retire le raccourci textuel de commutativité (qui pouvait traiter la
soustraction comme commutative) et affiche explicitement la limite des onze
échantillons.

## 5. Garanties revendicables aujourd'hui

| Garantie | État | Périmètre réel |
|---|---|---|
| G1. Un terme Peano bien formé est accepté seulement si son type est vérifié | Conditionnelle / fragmentaire | Pour les termes fournis directement au vérificateur, relativement à la signature et aux règles de réduction de initNatAxioms. Ce n'est pas une garantie générale sur tout théorème .hvn. |
| G2. Un programme natif calcule comme son programme source | Non prouvée | Tests différentiels AST/MIR/QBE/WASM sur corpus ; aucune équivalence générale ni certificat backend. |
| G3. Une borne de coût annoncée est respectée | Non implémentée comme garantie générale | Le vérificateur Peano a un plafond local de 1 000 000 pas ; cela ne prouve pas la complexité d'un programme et ne fournit pas de budgets globaux CPU/mémoire/énergie. |
| G4. Les capacités et ressources sont confinées | Non implémentée comme garantie générale | Aucun modèle complet de capacités vérifiées et d'isolation des programmes natifs non fiables. |

Le noyau ne certifie pas QBE, WASM, MIR, le frontend, l'élaboration, le
compilateur Zig ni le binaire final. Les tests différentiels n'étendent pas
le périmètre du noyau.

## 6. État des contrôles automatisés

- `zig build -Dnetwork=false test` inclut les cibles de tests du noyau :
  `test_pi.zig`, `test_proof_irrelevance.zig`, `test_quotient.zig`,
  `test_transform.zig`, `src/kernel/peano.zig`,
  `src/core/kernel_bridge.zig` et `src/core/proof_status.zig`.
- tests/proofs/false_theorems.sh exerce des cas positifs et négatifs du
  chemin simplify. Il ne constitue pas une preuve de soundness du noyau
  et ne couvre pas à lui seul l'induction.
- tests/proofs/mcp_soundness.sh contrôle les réponses MCP et interdit
  qu'elles se présentent comme certifiées par le noyau ; il ne valide pas
  le noyau lui-même.
- tests/trust_check.sh contrôle la cohérence structurelle des fichiers,
  statuts et points de branchement décrits ici. Il ne démontre pas que les
  jugements de ce document sont mathématiquement vrais.

La CI doit exécuter ces tests et le contrôle de cohérence. Un résultat vert
atteste seulement que les contrôles déclarés ont réussi sur ce commit.

## 7. Éléments du TCB

Le Trusted Computing Base actuel comprend au minimum :

1. l'implémentation de peano.zig et ses règles de réduction ;
2. les axiomes et types injectés par initNatAxioms ;
3. la construction du terme et du type vérifiés ;
4. les éventuels ponts et conventions de typage ;
5. le compilateur Zig, la chaîne de build et l'environnement d'exécution.

Pour G2, le TCB s'étend au frontend, à l'élaboration, au Store/Core, au MIR,
aux transformations, aux backends, à l'ABI et au runtime. Aucun certificat
indépendant ne réduit encore ce périmètre.

## 8. Risques TCB à auditer avant d'accepter des certificats non fiables

Le code actuel fait apparaître plusieurs points qui doivent être traités avant
d'exposer directement le noyau à des termes ou certificats fournis par un
tiers :

- les références d'axiomes utilisent des identifiants de symboles internés
  par égalité exacte des noms ; les hashes ne déterminent plus l'identité
  logique. Les identifiants et la table de symboles sont validés avant
  vérification ;
- `TermPool.get`, `eval`, `infer` et les primitives de conversion sont des
  opérations internes non exposées par la façade publique. L'unique entrée
  d'acceptation est `verify`, qui valide l'ensemble du pool, ses références,
  la signature et les règles de réduction avant le contrôle de type ;
- les réductions, substitutions, conversions et inférences consomment un
  budget partagé de 1 000 000 pas par vérification. L'épuisement du fuel est
  un rejet contrôlé, comme le dépassement de profondeur ;
- verify rejette les graphes de termes de profondeur supérieure à 512, les
  références enfants qui ne pointent pas vers un nœud antérieur, les termes
  `Type(u)` dont le successeur dépasserait 1024 et les indices De Bruijn
  au-delà de 512 et les décalages qui produiraient un indice négatif. Ces
  limites réduisent le déni de service, sans constituer
  une preuve formelle de complexité bornée pour toute entrée ;
- les erreurs de validation doivent rester des rejets contrôlés, jamais des
  panics ou des accès mémoire hors limites.

Ces constats sont des points d'audit identifiés dans le code, pas l'affirmation
qu'une exploitation distante existe aujourd'hui. Le noyau n'est pas encore
une frontière d'exécution sécurisée pour certificats arbitraires.

## 9. Conditions de progression

Avant d'étendre [PROVED] :

1. construire un terme de preuve à partir du théorème réellement demandé ;
2. traduire le type source vers le type du noyau et vérifier leur liaison ;
3. rendre la signature axiomatique explicite et versionnée ;
4. ajouter des tests négatifs adversariaux (énoncé faux, type différent,
   variable libre mal typée, preuve d'un autre théorème) ;
5. vérifier les certificats avec un validateur indépendant minimal ;
6. documenter les limites et le TCB pour chaque nouveau fragment.

Avant de revendiquer G2, définir une sémantique source/Core/MIR et des
certificats de préservation par transformation. Les tests différentiels
restent nécessaires, mais ne remplacent pas ces certificats.

## 10. Règle éditoriale

Les livres, le README, les spécifications et les pages de statut doivent
reprendre les mêmes distinctions. Toute nouvelle capacité de preuve doit
indiquer le statut, le chemin de code, le test exécuté, les axiomes admis et
le périmètre non couvert. Aucun document de vision ne peut promouvoir seul
une capacité au rang de garantie.

## Dette mémoire connue : Store/Core (priorité S0)

`Store.init` construit désormais un Store vide sans préallocation cachée.
Les append et réservations restent fallibles ; `initWithCapacity` réserve
explicitement `nodes`, `pool` et `lits` avec propagation des erreurs et
nettoyage des réservations partielles. Cette correction supprime l'ancien
échec masqué de préallocation, mais ne stabilise pas les adresses des buffers.

`spanSliceConst` et `applyArgs` renvoient toujours des vues empruntées sur
`pool.items`. Les tranches déjà livrées utilisent `snapshotArgs` pour copier
les identifiants avant plusieurs chemins récursifs (évaluation, dérivation,
lowering, substitutions, TypeChecker et E-graph) et ajoutent des tests de
croissance forcée. L'audit S0 #38 reste
ouvert : tous les emprunts et effets transitifs ne sont pas encore classés ;
aucune garantie globale de sûreté mémoire du Store n'est revendiquée.

Le pont Core décrit ci-dessus copie les nœuds par valeur, vérifie les indices
et ne conserve pas de slice Store pendant une mutation. Cela ne corrige pas les
autres consommateurs de Store. Décision : traiter l'audit des emprunts/slices
Store comme un bloqueur S0 séparé, rendre l'initialisation et les capacités
explicites, puis ajouter des tests de croissance aux frontières de capacité.
Aucune garantie générale d'absence de UAF n'est revendiquée avant cet audit. Le suivi d'implémentation est ouvert dans [l'issue #38](https://github.com/aziz-abouchi/heaven/issues/38).
