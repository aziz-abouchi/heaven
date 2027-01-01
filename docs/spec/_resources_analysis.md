# Analyse de ressources — Big O et MTBF

**Date** : 2026-12-14
**Statut** : **proposition de spécification, à valider par l'auteur.** Rien n'est implémenté.
**But** : que Heaven sache raconter, prouver ou mesurer ce qu'un programme
coûte (temps, mémoire, énergie) et avec quelle fiabilité un système de
processus le fait, avec la même rigueur que pour la correction.

## 0. Ce qui existe déjà (point de départ)

Vérifié dans le dépôt au 2026-12-14 :

| Brique | Où | Utilité pour ce chantier |
|---|---|---|
| MIR à registres, i64 uniforme, CFG explicite | `src/core/mir/types.zig`, `docs/MIR_CONTRACT.md` | Niveau où l'on peut **compter** sans ambiguïté |
| Compteur de réductions et carburant (`engine.reductions`, `engine.fuel`) | `src/core/heaven_expr.zig`, `docs/spec/_cooperative_budget.md` | Mesure de coût dynamique de l'interpréteur |
| `@budget_left` | `_cooperative_budget.md` | Budget coopératif observable par le programme |
| `LinearChecker` | `src/core/types.zig` | Précédent de contrainte de ressource vérifiée (QTT) |
| Mesures CPU, énergie (RAPL), température, RSS | `bench/`, `src/core/profiler.zig`, `docs/spec/_bench.md` | Données empiriques pour calibrer et valider |
| Superviseurs, redémarrage | `hab/supervisor.hvn`, `tests/otp2_v2_restart.hvn`, `tests/o4_sup_two_second.hvn` | Base de la partie fiabilité |
| Noyau de preuve, 6 primitives | `src/core/proof_core.zig`, `kernel.hvn` | Cible pour **prouver** une borne |

Absent : toute notion de coût statique, de borne, de taux de panne ou de
MTBF. Les mots n'apparaissent que dans de la documentation.

## 1. Principes

1. **Trois statuts, jamais confondus.** Chaque résultat porte son statut :
   - `mesuré` : observé sur une machine donnée, avec ses conditions ;
   - `déduit` : calculé par analyse statique sous des hypothèses listées ;
   - `prouvé` : dérivé dans le noyau de preuve à partir d'axiomes de coût.
   Un `mesuré` ne devient jamais un `prouvé`.
2. **Coût abstrait d'abord, coût physique ensuite.** On prouve des bornes
   sur un modèle de coût abstrait (instructions MIR, mots alloués). La
   traduction en nanosecondes ou en joules est une calibration `mesurée`
   par machine, explicitement séparée.
3. **Aucune borne inventée.** Où l'analyse ne sait pas conclure, elle
   répond `inconnu` avec la raison. Elle ne devine pas.
4. **Le MIR est la source de vérité du coût.** C'est cohérent avec
   l'exigence « MIR chemin d'exécution unique » : une seule sémantique
   exécutable, donc un seul endroit où définir ce que « coûter » veut dire.
5. **La fiabilité est une propriété d'un système, pas d'une fonction.**
   MTBF et disponibilité s'attachent à des arbres de supervision et à des
   hypothèses de panne déclarées (§6).

## 2. Modèle de coût abstrait

### 2.1 Ressources suivies

| Ressource | Symbole | Unité abstraite |
|---|---|---|
| Temps | `T` | nombre d'instructions MIR exécutées |
| Mémoire allouée (cumul) | `A` | mots de 8 octets demandés par `alloc` |
| Pic de mémoire vive | `S` | mots de 8 octets simultanément vivants |
| Profondeur de pile | `D` | trames `call_user` simultanées |
| Énergie (calibrée) | `E` | joules, via `E ≈ Σ c_i · n_i` (§5) |

### 2.2 Coût par instruction MIR

Le tableau est un **paramètre du modèle**, pas une vérité du langage.
Valeur par défaut proposée (tout à 1, modèle « RAM unitaire ») :

| Instruction | `T` | `A` | Remarque |
|---|---|---|---|
| `const_int`, `const_str`, `fn_ref` | 1 | 0 | |
| `add`, `sub`, `mul`, `div`, `cmp_*` | 1 | 0 | `mul`/`div` à 1 par défaut ; modèle alternatif possible |
| `load`, `store`, `load_at`, `store_at` | 1 | 0 | |
| `alloc size` | 1 | `size/8` | |
| `phi`, `jump`, `branch`, `ret` | 1 | 0 | `phi` à 0 dans le modèle « SSA idéal » |
| `call_user` | 1 + coût du corps | 0 | trame empilée, `D += 1` |
| `call_indirect` | 1 + coût du corps cible | 0 | cible inconnue → borne sur l'ensemble des cibles possibles de `ftab` |
| `extern_call` | `c_ext(nom)` | `a_ext(nom)` | **contrat déclaré** par extern ; sinon `inconnu` |

Un appel terminal (TCO, déjà fait dans `mir_qbe.zig` et `mir_wat.zig`) ne
coûte pas de profondeur : `D` ne croît pas. Le modèle le reflète pour que
la borne prouvée corresponde au comportement réel des backends.

### 2.3 Valeurs de coût

Un coût est une expression sur les tailles d'entrée :

    Cost ::= n | Cost + Cost | Cost · Cost | max(Cost, Cost)
           | log₂ Cost | Cost^k | 2^Cost | ∞ | ?

où `?` est l'inconnu et `∞` la non-terminaison possible. Les tailles
(`|xs|`, `n`, profondeur d'un arbre) sont des **mesures** attachées aux
types (§3).

## 3. Annotations dans le langage

Deux niveaux, du plus léger au plus strict.

### 3.1 Mesure de taille

Une fonction déclare comment mesurer ses arguments :

    size List a  = length
    size Tree a  = nodes
    size Nat     = value

La mesure par défaut d'un type algébrique récursif est le nombre de
constructeurs.

### 3.2 Borne déclarée

    fn sum_list xs : List Int -> Int  cost T <= 3 * |xs| + 2
    fn insertion_sort xs              cost T <= |xs|^2 + 4 * |xs|, A <= |xs|
    fn fib n                          cost T <= 2^n

La syntaxe exacte reste à fixer (§9, question 1) ; le contenu ne dépend
pas d'elle. Une borne déclarée est une **obligation de preuve** : tant
qu'elle n'est ni vérifiée par l'analyse (§4) ni prouvée (§4.3), elle est
marquée `déclaré, non vérifié` et la commande de rapport l'affiche.

### 3.3 Lien avec QTT

La multiplicité QTT (`0`, `1`, `ω`) dit **combien de fois** une variable
est utilisée. Le coût dit **combien d'étapes** coûte une expression.
Proposition : traiter le coût comme un **indice** dans un semi-anneau
`(Cost, +, ·, 0, 1)`, au même titre que les multiplicités, de sorte que
la composition séquentielle additionne, la boucle multiplie et la branche
prend le max. Le `LinearChecker` existant est le précédent d'implémentation ;
il n'est pas à réécrire.

## 4. Analyse

### 4.1 Niveau L0 — comptage dynamique (peu de travail)

Ajouter au MIR interpréteur un compteur par classe d'instruction et par
fonction. Sorties : `T`, `A`, pic `S`, pic `D` pour une exécution
donnée. Statut : `mesuré`.

Commande proposée :

    heaven cost-run <src.hvn>        # exécute et rapporte T, A, S, D par fonction

Intérêt immédiat : donne les données pour deviner les ordres de
croissance (L1) et pour calibrer l'énergie (§5). Remplace avantageusement
la lecture de `engine.reductions`, qui compte des réductions AST et non
des instructions MIR.

### 4.2 Niveau L1 — inférence par récurrence (statut `déduit`)

Sur le MIR d'une fonction, pour un appel récursif :

1. construire le graphe d'appels et repérer les composantes fortement
   connexes (récursion mutuelle) ;
2. pour chaque composante, extraire la **récurrence** `T(n) = coût local
   + Σ T(taille des arguments récursifs)`, en suivant la mesure de taille
   des arguments (§3.1) ;
3. résoudre par table de cas :

| Forme | Solution |
|---|---|
| `T(n) = T(n-1) + c` | `O(n)` |
| `T(n) = T(n-1) + O(n)` | `O(n²)` |
| `T(n) = 2·T(n/2) + O(n)` | `O(n log n)` (théorème maître) |
| `T(n) = T(n/2) + c` | `O(log n)` |
| `T(n) = T(n-1) + T(n-2) + c` | `O(φⁿ)`, borne `O(2ⁿ)` |
| autre | `?` |

L'analyse **s'arrête à `?`** plutôt que de deviner. Hypothèses à signaler
dans le rapport : taille décroissante vérifiée, absence de `call_indirect`
non résolu, contrats d'externs présents.

Limite théorique à garder en tête : déterminer le coût de n'importe quel
programme est indécidable. L1 est donc volontairement incomplet.

### 4.3 Niveau L2 — borne prouvée (statut `prouvé`)

Une borne déclarée devient un théorème du noyau :

    theorem sum_list_cost : forall xs. T(sum_list xs) <= 3 * |xs| + 2

La preuve se fait par induction sur la mesure, avec comme axiomes les
règles de coût de §2.2. Cela réutilise le moteur de preuve existant
(`proof_core`, tactiques, induction) sans le modifier : le coût est
juste une fonction de plus définie par équations sur les mêmes 6
primitives. Condition de fiabilité : **les règles de coût sont des
axiomes à auditer**, à relier au MIR réellement exécuté par un test
de concordance (§7).

### 4.4 Mémoire et pile

- `A` : même mécanique que `T` avec le coût `alloc`.
- `S` : demande de savoir quand une valeur meurt. Sans ramasse-miettes ni
  comptage dans le MIR actuel, une borne de `S` n'est possible que par
  l'usage linéaire (QTT, multiplicité `1`) : une valeur consommée est
  libérée. Tant que ce lien n'existe pas, on ne publie que `A` (cumul),
  jamais `S`.
- `D` : profondeur de pile, bornable par la profondeur du graphe d'appels
  non terminaux.

## 5. Énergie et temps physiques

Relier le coût abstrait au monde réel par une **calibration** :

    E_machine ≈ Σ_classe c_classe · n_classe        (n_classe : compteurs de §4.1)

Les coefficients `c_classe` se règrent par régression sur les mesures de
`bench/` (RAPL, déjà intégré au profileur). Règles :

- la calibration est **propre à une machine** (CPU, OS, version de wasmtime
  ou de QBE) et porte ces métadonnées ;
- elle est `mesurée`, avec incertitude (écart-type) ;
- elle ne sert **jamais** à une preuve ; elle sert à convertir une borne
  prouvée en ordre de grandeur physique.

Exemple de rapport : `sum_list : T ≤ 3|xs|+2 [prouvé] → ≈ 9 ns/élément ± 15 %
sur <machine> [mesuré]`.

## 6. Fiabilité et MTBF

### 6.1 Ce que MTBF veut dire ici

MTBF (temps moyen entre pannes) n'est pas une propriété du code. C'est la
moyenne d'une loi de défaillance d'un **composant**. Pour un système,
il se **compose** à partir de composants et d'une architecture. On ne le
prouve donc pas à partir du code seul : on le **calcule sous hypothèses
déclarées** (`déduit`) ou on l'**estime** depuis des traces (`mesuré`).

### 6.2 Modèle de base

Hypothèse par défaut, à rendre explicite : défaillances **indépendantes**,
loi **exponentielle** de taux constant `λ` (donc `MTBF = 1/λ`). Alternatives
possibles (Weibull) en extension ; pas dans la première version.

Grandeurs :

| Symbole | Sens |
|---|---|
| `λ` | taux de panne d'un composant (pannes par heure) |
| `MTBF = 1/λ` | moyenne entre deux pannes |
| `MTTR` | durée moyenne de réparation ou de redémarrage |
| `A = MTBF / (MTBF + MTTR)` | disponibilité en régime permanent |
| `R(t) = e^{-λt}` | probabilité de ne pas tomber en panne avant `t` |

### 6.3 Composition

| Architecture | Fiabilité |
|---|---|
| Série (tous nécessaires) | `R = Π Rᵢ`, `λ = Σ λᵢ` |
| Parallèle (un suffit) | `R = 1 − Π (1 − Rᵢ)` |
| `k` parmi `n` | somme binomiale sur `Rᵢ` |
| Superviseur avec redémarrage | une panne enfant devient une indisponibilité de durée `MTTR`, sauf escalade (§6.4) |

### 6.4 Lien avec le modèle d'acteurs

C'est ici que Heaven a un avantage structurel : les superviseurs existent
déjà (`hab/supervisor.hvn`). On les lit comme une description
d'architecture de fiabilité :

- un enfant `permanent` avec redémarrage borné (`max_restarts` sur une
  fenêtre) → disponibilité `A` avec `MTTR` = délai de redémarrage ;
- si le seuil de redémarrages est dépassé, la panne **monte** au
  superviseur parent : c'est une panne série au niveau supérieur ;
- stratégie `one_for_one` / `one_for_all` change la composition (un
  enfant seul, ou le groupe entier indisponible).

Déclaration proposée :

    component db_pool   mtbf 4000 h  mttr 2 s
    component web       mtbf 1200 h  mttr 500 ms
    system app = supervise one_for_one [db_pool, web]
                 max_restarts 3 within 60 s

Rapport : `app : A = 0,99999 [déduit sous indépendance, loi exponentielle]`.

### 6.5 Sources des taux

Trois sources, toujours étiquetées :

1. **déclaré** par l'auteur (données constructeur, SLA) ;
2. **mesuré** : estimation par maximum de vraisemblance depuis les
   traces de redémarrage du superviseur (`λ̂ = pannes / heures observées`),
   avec intervalle de confiance, et alerte si l'échantillon est trop petit ;
3. **hérité** d'un composant externe documenté.

### 6.6 Ce qui n'est pas prouvable

Les hypothèses (indépendance, taux constant) sont des **axiomes du modèle**
et non des théorèmes. Elles sont écrites dans le rapport. Un bug
déterministe, une panne en cascade ou une panne corrélée (même disque,
même alimentation) violent l'indépendance ; le rapport le rappelle et
propose un facteur de cause commune (`β`) en option, plutôt que de le
passer sous silence.

## 7. Garantie de correspondance (soundness)

Le risque principal : une borne prouvée sur un modèle de coût qui ne
colle pas à l'exécution réelle. Garde-fous :

1. **Test de concordance** : pour chaque borne prouvée, une exécution
   `cost-run` sur des entrées échantillonnées doit vérifier
   `T_mesuré ≤ T_borne`. Un dépassement est un échec de CI : soit le
   modèle, soit la preuve est faux.
2. **Un seul modèle de coût**, défini dans un fichier unique, importé par
   l'analyse statique et par le compteur dynamique.
3. **Différentiel de backends** : QBE, WASM et interpréteur MIR doivent
   exécuter le même nombre d'instructions MIR sur les cas de
   `tests/diff/` (au TCO près, documenté). Sinon la borne n'est vraie que
   pour l'un d'eux.
4. **Pas de borne publiée pour une fonction que le MIR ne compile pas.**
   Aujourd'hui cela exclut une grande part du code (la couverture MIR des
   tests est d'environ un tiers) ; c'est la raison d'ordonnancer ce
   chantier **après** l'élargissement du MIR.

## 8. Plan par étapes

| Étape | Livrable | Critère de sortie |
|---|---|---|
| **R0** | Fichier de modèle de coût unique + `cost-run` (compteurs T, A, D par fonction) | Sur `tests/diff/`, T identique entre interpréteur MIR et au moins un backend (hors TCO documenté) |
| **R1** | Mesures de taille et déclaration `cost` parsées, bornes `déclaré, non vérifié` listées par `heaven cost-report` | Parseur et rapport ; aucune vérification encore |
| **R2** | Inférence L1 par récurrences sur les formes du §4.2 | Retrouve les ordres connus de `sum_list`, `fib`, tri par insertion, tri fusion ; répond `?` ailleurs sans erreur |
| **R3** | Calibration énergie par machine (régression sur `bench/`) | Erreur relative documentée sur 5 programmes de `bench/progs/` |
| **R4** | Bornes prouvées L2 dans le noyau, test de concordance en CI | Au moins `sum_list`, `length`, `append` prouvés ; échec CI si dépassement |
| **R5** | Modèle de fiabilité : `component`, `system`, composition §6.3 | Disponibilité d'un petit arbre calculée, validée contre une simulation Monte-Carlo en Heaven |
| **R6** | Estimation de `λ` depuis les traces de supervision | Intervalle de confiance affiché ; refus sous un seuil d'observations |

Chaque étape est indépendante de la suivante et livrable seule.
**R0 ne dépend de rien** et apporte déjà de la valeur (mesure fiable du
coût, meilleure que `engine.reductions`).

## 9. Décisions à prendre par l'auteur

1. **Syntaxe** des annotations de coût (`cost T <= …` après la signature,
   attribut, ou ligne séparée `cost f : …`).
2. **Modèle de coût par défaut** : tout à 1, ou coût distinct pour
   `mul`/`div`/`alloc`.
3. **Portée de la v1** : récursion structurelle seulement (R2 limité aux
   formes du tableau §4.2), ou aussi les fonctions d'ordre supérieur
   (coût dépendant du coût de l'argument fonctionnel).
4. **Mémoire** : se limiter à `A` (cumul) tant qu'il n'y a pas de
   libération vérifiée, ou lier `S` à QTT dès maintenant.
5. **Où vit le modèle de fiabilité** : dans le noyau comme théories, ou
   en bibliothèque (`stdlib/reliability.hvn`) sans valeur de preuve.
   Recommandation : bibliothèque, le noyau ne gagnant rien à porter des
   probabilités.
6. **Ordonnancement** par rapport au chantier MIR : recommandation de
   faire R0 et R1 maintenant, R2 et suivantes après une couverture MIR
   supérieure à 90 %.

## 10. Hors périmètre

- Analyse du coût amorti et du pire cas probabiliste (reportés).
- Temps réel dur (WCET sur matériel réel) : demande un modèle de
  micro-architecture.
- Analyse de la consommation du réseau et du disque.
- Prédiction de pannes à partir de traces par apprentissage.


## 11. État d'implémentation du modèle abstrait — audit source (2027-01-01)

Lecture croisée de `src/core/mir/cost_model.zig` et `src/core/mir/interp.zig` sur la branche de travail :

- Le compteur dynamique de l'interpréteur appelle bien `onInstr` pour chaque instruction exécutée, `onPhis` à l'entrée d'un bloc contenant des phis, `onTerminator` avant le traitement du terminator et `onCall` lors de l'entrée dans une fonction.
- Le modèle T est volontairement unitaire : une instruction ordinaire, un phi et un terminator valent chacun 1. Les instructions `jump`, `branch` et `ret` sont à 0 dans `instrT` car elles sont comptées via `onTerminator`.
- Un `extern_call` vaut également 1 dans T, mais son nombre est compté séparément dans `externs` ; le coût réel de l'externe est inconnu et n'est pas modélisé.
- A compte les mots de 8 octets demandés par les instructions `alloc`, en cumul, sans soustraire les libérations et sans représenter le pic mémoire résident.
- D représente la profondeur maximale de pile de trames observée. Ce n'est ni la taille en octets de pile native ni une mesure de RSS.

**Conséquence importante :** ces compteurs sont des métriques d'exécution MIR abstraites utiles à l'analyse et à la comparaison du même modèle. Ils ne sont pas des nanosecondes, des octets physiques, une consommation énergétique, ni une preuve que QBE/WASM exécutent un coût équivalent. Ils ne suffisent donc pas à établir une supériorité FAST/GREEN face à C, Rust ou Zig.

Avant de publier une borne, il faut encore vérifier la concordance sur le corpus différentiel, documenter l'effet du TCO et des appels externes, et séparer explicitement les mesures physiques (temps, RSS/pic, allocations réelles, énergie) des compteurs abstraits T/A/D. Les sources consultées confirment l'instrumentation de l'interpréteur ; elles ne démontrent pas à elles seules la concordance avec tous les backends.

**Validation :** audit statique du code ; aucun build, test ou benchmark n'est déclaré exécuté dans cette mise à jour.
