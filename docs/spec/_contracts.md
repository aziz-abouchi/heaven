# Contrats — `requires` / `ensures` / `cost`, du test à la preuve

**Date** : 2026-12-22
**Statut** : **proposition, à valider par l'auteur.** Aucun changement de code dans ce document.
**But** : une seule syntaxe pour dire ce qu'une fonction promet, vérifiable d'abord par
l'exécution (quickcheck), puis promouvable en preuve noyau sans réécrire l'annotation.
**Liens** : `_quickcheck.md`, `_proof.md`, `_proof_soundness.md`, `_resources_analysis.md`
(cost, statuts `proposé / déduit / mesuré / prouvé`), `_mir_typed_values.md`,
`_differential_fuzzing.md`, `_effects.md`, `_capabilities_gap.md`.

Chaque affirmation porte un statut : **lu** (dans le code ou un document du dépôt),
**proposé** (ce document), **non mesuré**.

## 0. Ce qui existe déjà

| Élément | Où | Statut réel | Statut |
|---|---|---|---|
| `theorem nom : énoncé` | `core/prelude.hvn` | `verifyBySimplify` / `verifyByRewrite` classent une convergence canonique ; `verifyByInduction` est désactivé fail-closed ; aucun chemin public ne lie actuellement un théorème `.hvn` à un terme Peano certifié | lu, voir `_trust_base.md` |
| Noyau Peano | `src/kernel/peano.zig` | vérifie `proof_term : theorem_type` dans son fragment, sous les axiomes et règles de réduction déclarés ; `kernel_bridge` est un adaptateur partiel non relié de bout en bout au chemin `.hvn` | lu, voir `_trust_base.md` |
| Statuts de preuve | `_proof_soundness.md`, `_trust_base.md` | 7 statuts (`proposed`, `solved`, `axiom`, `canonically_equivalent`, `trusted`, `kernel_certified`, `legacy_unclassified`) ; seul `kernel_certified` autorise `[PROVED]` ; `isProved` est strict | lu, contrôlé par trust_check.sh |
| `core/std/quickcheck.hvn` | stdlib | `next`, `gen_int`, `gen_bool`, `gen_range lo hi seed`, `check prop gen n` ; graine fixe 1 ; **pas de réduction, pas de valeur fautive rapportée** | lu |
| Annotations `cost` | `_resources_analysis.md` §3 | proposition (`cost T <= …`), `cost-run` mesure T, A, D | lu |
| Type de retour déclaré | `FunctionClause.return_type` | conservé par le moteur, non exploité par le MIR | lu |
| Effets `perform` / `handle` | `_effects.md` | expérimental, sans capture de continuation | lu |
| Capacités | `_capabilities_gap.md` | `cap_acquire` crée un handle Engine ; `checkCap` vérifie strictement kind et ressource sur les magics raccordées. Le kind universel `any` est retiré, mais l'acquisition reste self-service ; absence de grants hôte, linéarité et révocation, ainsi que couverture incomplète, empêchent d'en faire une frontière de sécurité | lu |
| `requires` / `ensures` | — | **n'existe pas** dans le dépôt | lu (recherche textuelle) |

## 1. Principes

1. **Un contrat, plusieurs niveaux de preuve.** L'annotation ne change pas quand on passe du test
   à la preuve ; seul son **statut** change.
2. **Le statut est affiché, jamais implicite.** Un contrat vérifié sur 1 000 exemples n'est pas un
   contrat prouvé, et la sortie le dit (§4). Même discipline que `_proof_soundness.md`.
3. **Un contrat est une propriété exécutable** dans le langage lui-même : un booléen sur les
   arguments et le résultat. Pas de logique séparée au départ.
4. **Pas de preuve sans noyau.** Le seul chemin vers `prouvé` passe par `kernel_certified`.
5. **Un contrat faux doit se voir.** Si le contrat est faux, la première exécution de
   `heaven contract-check` doit le trouver et rapporter **la valeur fautive** (§6, C0).

## 2. Syntaxe proposée

Une clause par ligne, après les équations de la fonction, rattachée par le nom :

    contract sum_list
      requires  (>= (length xs) 0)
      ensures   (= result (fold_add xs))
      cost      T <= 3 * |xs| + 2

    contract insertion_sort
      ensures   (sorted result)
      ensures   (permutation xs result)
      cost      T <= |xs|^2 + 4 * |xs|

- `requires` : booléen sur les paramètres, **vérifié par l'appelant** (obligation à chaque appel).
- `ensures` : booléen sur les paramètres et sur `result`, **vérifié par la fonction**.
- `cost` : repris tel quel de `_resources_analysis.md` §3.2 (même syntaxe, même statuts).
- Plusieurs `ensures` : conjonction, chacun avec son propre statut.
- Les prédicats (`sorted`, `permutation`) sont des fonctions Heaven ordinaires.

La syntaxe exacte est la décision **K1** : le contenu ne dépend pas d'elle.

## 3. Sémantique et trois modes d'exécution

| Mode | Ce que fait le contrat | Commande (proposée) | Statut obtenu |
|---|---|---|---|
| **run** | ignoré (zéro coût) | commande publique cible : `heaven run-mir` | — |
| **check** | généré, évalué, rapporté | `heaven contract-check f.hvn` | `testé(n)` |
| **assert** | évalué à chaque appel, abandon à la violation | ancienne route AST `heaven run --contracts` ; intégration MIR non validée | `observé` |
| **prove** | obligation envoyée au noyau | `heaven prove f.hvn` | `prouvé` ou `non prouvé` |

### 3.1 Mode check (cœur de C0)

Pour `contract f`, `contract-check` :

1. dérive un générateur par paramètre depuis le type déclaré (`Int` : `gen_range` borné ; `Bool` :
   `gen_bool` ; `data` : générateur récursif à profondeur bornée, construit depuis la déclaration) ;
2. **rejette** (ne compte pas) les entrées qui violent `requires` ; si plus de la moitié sont
   rejetées, l'état est `précondition trop stricte pour le générateur`, jamais un succès ;
3. évalue `f`, puis chaque `ensures` ;
4. à la première violation, **réduit** l'entrée (sous-arbre, entier vers 0) et rapporte
   `f(<entrée minimale>) = <résultat>` violant `<ensures>`.

C'est exactement la différence avec `quickcheck.hvn` aujourd'hui (graine fixe, résultat booléen,
rien sur l'échec). Les étapes de réduction et de rapport sont les parties neuves ; la machine à
graines existe. Le fuzzer différentiel (`tests/fuzz/difffuzz.py`) a déjà un réducteur d'arbres
qui sert de modèle de comportement.

### 3.2 Mode assert

Évaluer `requires` à l'entrée et `ensures` à la sortie. Coût d'exécution non nul : réservé au
développement. Les tests de contrat de `tests/` s'exécutent avec `--contracts`.

### 3.3 Mode prove

L'obligation générée pour `ensures E` de `f x = body` est
`∀ x. requires(x) → E[result := body](x)`. Pour la récursion structurelle, l'obligation
visée utilise une induction sur l'argument de décroissance. Cette stratégie reste une cible :
`verifyByInduction` est désactivé et ne certifie pas ces contrats. Le noyau ne sait aujourd'hui vérifier que des égalités de Peano
(`_proof.md`) : **tant que cela reste vrai, seuls les contrats de la forme `result = <terme>`
sur `Nat` sont prouvables**. Tous les autres restent `testé`. Étendre le noyau est hors périmètre
de cette spec (§10).

## 4. Statuts affichés

Un contrat, ou chacune de ses clauses, porte un statut, du plus faible au plus fort :

| Statut | Signification | Qui l'attribue |
|---|---|---|
| `déclaré` | annotation écrite, rien exécuté | l'analyse syntaxique |
| `testé(n)` | `n` entrées valides, aucune violation (avec la graine) | `contract-check` |
| `observé` | aucune violation sur les exécutions réelles (mode assert) | `run --contracts` |
| `validé-différentiel` | `ensures` vrai sur AST, MIR et QBE pour les entrées testées | `contract-check --diff` (C3) |
| `prouvé` | obligation certifiée par le noyau (`kernel_certified`) | `heaven prove` |
| `réfuté` | contre-exemple concret conservé | `contract-check` |

Règles : (a) seul `prouvé` s'affiche comme preuve ; (b) un contrat jamais exécuté reste
`déclaré` ; (c) `réfuté` l'emporte toujours ; (d) un contrat dont une dépendance (fonction
appelée) est `déclaré` ou `réfuté` ne peut pas être `prouvé`.

## 5. Obligations sur le MIR (garantie de correspondance)

Un contrat prouvé sur l'AST ne dit rien du code compilé. Deux garde-fous, hérités de
`_resources_analysis.md` §7 et du fuzzer :

1. **Validation de traduction, pas compilateur vérifié.** Pour chaque contrat, le mode
   `--diff` rejoue les entrées sur AST, MIR et QBE : une divergence est un bug du compilateur,
   pas un contrat faux. Coût : une exécution de plus par entrée ; faisable dès maintenant.
2. **Pas de statut au-delà de `testé` pour une fonction que le MIR refuse.** Aujourd'hui, une
   part importante du code est refusée (544 AGREE contre 182 UNSUP sur `diff-mir`, d'après les
   mesures de la session du 2026-12-21). Les contrats de ces fonctions ne sont vérifiables que
   sur l'AST ; le rapport l'écrit.

Dépendance directe de `_mir_typed_values.md` : tant que `=` entre deux valeurs de nature
inconnue est refusé, un `ensures (= result (tv TC))` rejette la fonction sur le MIR. M1 de cette
spec (nature de retour des fonctions utilisateur) est donc un **prérequis pratique** de C3.

## 6. Plan

| Étape | Livrable | À démontrer avant d'y entrer | Mesure de sortie |
|---|---|---|---|
| **C0** | `contract` parsé ; `heaven contract-check` (mode check §3.1) avec générateurs dérivés, `requires` filtré, réduction, rapport de la valeur fautive | décision K1 (syntaxe) | 5 contrats sur la stdlib (`length`, `append`, `reverse`, `sum_list`, tri) : 4 `testé`, 1 volontairement faux **réfuté** avec entrée minimale |
| **C1** | `--contracts` (mode assert), statuts affichés dans un rapport | C0 | un `ensures` faux fait échouer l'ancienne route AST `heaven run --contracts` avec la clause citée ; le portage vers `run-mir` reste à faire et à tester |
| **C2** | `cost` : lecture des bornes, vérification par `cost-run` sur entrées échantillonnées (`T_mesuré ≤ T_borne`) | R0 de `_resources_analysis.md` livré | une borne fausse fait échouer la CI |
| **C3** | `--diff` : contrat rejoué sur AST, MIR, QBE | C0 ; M1 de `_mir_typed_values.md` | contrats de C0 : 0 DIVERGE ; couverture MIR affichée |
| **C4** | `prove` : obligations `result = terme` sur `Nat` envoyées au noyau, statut `prouvé` seulement via `kernel_certified` | phase 3 de `_proof_soundness.md` (enum de statuts) | `add_zero`-like : un contrat de stdlib passe de `testé` à `prouvé` |
| **C5** | Effets et capacités dans le contrat (`uses net`, `pure`) | `_effects.md` et `_capabilities_gap.md` sortis de l'état expérimental | hors périmètre aujourd'hui |

Chaque étape est livrable seule. **C0 ne dépend de rien** et apporte déjà une valeur : trouver des
contrats faux avec le contre-exemple minimal.

## 7. Lien avec les autres chantiers

- **`_resources_analysis.md`** : `cost` est une clause de contrat ; ses statuts `proposé / déduit /
  mesuré / prouvé` s'alignent sur le tableau du §4 (`déclaré / testé / observé / prouvé`).
  Décision K4 : unifier les deux vocabulaires.
- **`_proof_soundness.md`** : le statut `prouvé` d'un contrat est le `kernel_certified` de la
  phase 3 ; rien ici ne contourne cette règle.
- **Fuzzer différentiel** : le même réducteur sert aux contrats (§3.1) ; un contrat réfuté sur
  un moteur seulement est un bug de ce moteur.
- **Mocker / Smocker** (`_smocker.md`) : pour les fonctions à effets, un contrat peut être
  vérifié contre un effet simulé avant que C5 existe ; non étudié ici.

## 8. Référence externe : Rattle

D'après la description communiquée par l'auteur (publication annoncée le 2026-12-17, **non relue à
la source**) : langage à types dépendants proche de Rust, assistant de preuve AnTT, contrats
`requires` / `ensures` traités comme obligations de preuve sur un MIR, rétro-ends vérifiés, modèle
formel x86/Linux, limites de confiance énoncées. Ce que cette spec emprunte : la **forme** (contrats
comme obligations sur le MIR) et la **discipline** (limites de confiance explicites,
`_trust_base.md`). Ce qu'elle n'emprunte pas : types dépendants complets, modèle formel de
l'architecture, rétro-ends vérifiés. Toute citation chiffrée de Rattle doit être revérifiée à la
source avant d'entrer dans un document du dépôt.

## 9. Décisions à prendre par l'auteur

| # | Décision | Options |
|---|---|---|
| **K1** | Syntaxe | bloc `contract f …` (proposé) / clauses après la signature / attribut |
| **K2** | `requires` : vérifié par l'appelant (proposé) ou par la fonction ? | appelant, avec obligation par site / fonction |
| **K3** | Générateurs : dérivés des types déclarés (proposé) ou écrits à la main | dérivés + surcharge manuelle / manuel seulement |
| **K4** | Vocabulaire de statuts unique avec `_resources_analysis.md` ? | oui (proposé) / non |
| **K5** | Premier périmètre : stdlib pure (`list`, `string`, `bigint`) seulement ? | oui (proposé) / aussi acteurs et réseau |

## 10. Hors périmètre

- Étendre le noyau au-delà des égalités de Peano (listes, ordre, quantificateurs).
- Contrats d'ordre supérieur, contrats sur les acteurs et les messages.
- Types dépendants complets ; un langage de spécification séparé du langage d'exécution.
- Contrats sur les effets et capacités (C5) tant que l'acquisition des capacités reste self-service et qu'aucune politique de grants hôte ne contrôle les droits accordés.

## 11. Limites de cette spec

- Aucun code écrit : les cibles du tableau §6 sont des critères de sortie, pas des résultats.
- L'état de `quickcheck.hvn` et du noyau est celui lu dans la base `47482a7`.
- La cible « 5 contrats de la stdlib » suppose que ces fonctions sont compilables en AST ; le
  nombre exact de fonctions de la stdlib qui le sont n'a pas été compté.
