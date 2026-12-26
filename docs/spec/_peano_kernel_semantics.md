# Sémantique du noyau Peano actuellement exposé

**Statut :** transcription descriptive du code de src/kernel/peano.zig, vérifiée par lecture le 2026-12-26. Ce document n'est ni une preuve de soundness ni une spécification déjà mécanisée. Toute divergence avec le code doit être résolue par un changement explicite de code ou de document.

## 1. Périmètre et représentation

La façade src/kernel/kernel.zig expose TermPool, initNatAxioms et verify depuis peano.zig. Les prototypes CIC ast.zig / typechecker.zig sont distincts et ne sont pas la façade d'acceptation des certificats.

La représentation des termes est :

\[
\begin{aligned}
t ::= {}& \mathrm{Var}(i) \mid \mathrm{App}(t,t) \mid \mathrm{Lam}(A,t) \mid \mathrm{Pi}(A,B)\\
&\mid \mathrm{Type}(i) \mid \mathrm{Ref}(s) \mid 0 \mid \mathrm{Succ}(t)\\
&\mid \mathrm{Eq}(t,t) \mid \mathrm{Refl}(t)
\end{aligned}
\]

Les variables sont des indices de De Bruijn, zéro désignant le binder le plus interne. Les noms des binders ne font pas partie de la représentation. Eq stocke les deux termes comparés ; leur type commun est inféré.

Le pool est un DAG acyclique : chaque enfant d'un nœud doit avoir un indice inférieur à celui du parent. validatePool contrôle les indices, profondeurs, symboles, axiomes et associations de règles de réduction avant la vérification publique.

## 2. Jugements de référence

On note \(\Gamma \vdash t : A\) l'inférence de type et \(t \simeq u\) la convertibilité calculée par réduction puis comparaison structurelle. Ces notations décrivent l'algorithme actuel, pas un calcul des constructions complet.

### Univers

\[
\frac{}{\,\Gamma \vdash \mathrm{Type}_i : \mathrm{Type}_{i+1}\,}
\]

Le niveau maximal accepté est borné par MAX_UNIVERSE_LEVEL. Le code courant ne fournit pas une hiérarchie universelle cubique.

### Variables et références

\[
\frac{\Gamma(i)=A}{\Gamma \vdash \mathrm{Var}(i):\uparrow^{i+1}A}
\qquad
\frac{\Sigma(s)=A}{\Gamma \vdash \mathrm{Ref}(s):A}
\]

La notation \(\uparrow\) représente le décalage De Bruijn appliqué par le checker. Une référence absente de la signature est rejetée. Les axiomes ne sont pas ajoutés implicitement lors de la résolution d'un symbole.

### Produit dépendant et abstraction

\[
\frac{\Gamma\vdash A:\mathrm{Type}_i \quad \Gamma,x:A\vdash B:\mathrm{Type}_j}
{\Gamma\vdash \Pi(x:A).B:\mathrm{Type}_{\max(i,j)}}
\]

\[
\frac{\Gamma\vdash A:\mathrm{Type}_i \quad \Gamma,x:A\vdash b:B}
{\Gamma\vdash \lambda(x:A).b:\Pi(x:A).B}
\]

Les niveaux \(i,j\) sont ceux des types inférés pour les domaines et codomaines. Le code calcule leur maximum. Il n'y a pas de Sigma dans ce fragment.

### Application

\[
\frac{\Gamma\vdash f:\Pi(x:A).B \quad \Gamma\vdash a:A}
{\Gamma\vdash f\,a:B[x:=a]}
\]

La substitution remplace l'indice lié, décale les variables libres et traverse les binders en augmentant la cible et en décalant le terme substitué.

### Naturels

\[
\frac{}{\Gamma\vdash 0:\mathrm{Nat}}
\qquad
\frac{\Gamma\vdash n:\mathrm{Nat}}{\Gamma\vdash \mathrm{Succ}(n):\mathrm{Nat}}
\]

### Égalité et réflexivité

\[
\frac{\Gamma\vdash a:A \quad \Gamma\vdash b:B \quad A\simeq B}
{\Gamma\vdash \mathrm{Eq}(a,b):\mathrm{Type}_{\mathrm{level}(A)}}
\qquad
\frac{\Gamma\vdash a:A}
{\Gamma\vdash \mathrm{Refl}(a):\mathrm{Eq}(a,a)}
\]

Le calcul de level(A) est celui de infer : il infère le type de a, vérifie que celui de b est convertible, puis détermine le sort du type commun. Cette règle doit être détaillée davantage dans la mécanisation, notamment pour les univers.

### Vérification dirigée

\[
\frac{\Gamma\vdash A:\mathrm{Type}_i \quad \Gamma\vdash t:B \quad B\simeq A}
{\Gamma\vdash t\Leftarrow A}
\]

verify(pool, proof, target) valide d'abord le pool, revalide les types des axiomes installés, puis applique cette vérification dans le contexte vide. Les erreurs ordinaires de type donnent false ; les erreurs de budget et d'allocation sont propagées.

## 3. Conversion et réduction

convertible appelle structuralEq. Cette dernière réduit les deux termes via eval, puis compare récursivement les tags et les enfants. Les indices de De Bruijn donnent l'alpha-équivalence sans comparer les noms des binders.

L'évaluation actuelle est une réduction faible en tête des applications, avec normalisation structurelle de certains enfants :

- Type, Var, Ref, 0, Refl sont déjà en forme faible en tête ;
- Succ(n) réduit son enfant ;
- Eq(a,b) réduit ses deux côtés ;
- Pi(A,B) réduit domaine et codomaine ;
- les lambdas ne sont pas réduites sous leur corps ;
- une application réduit sa fonction ; si elle devient une lambda, une β-réduction par substitution est effectuée ;
- les schémas enregistrés add et mul définissent les réductions arithmétiques sur leur premier argument.

Pour add :

\[
\mathrm{add}(0,n)\to n
\qquad
\mathrm{add}(\mathrm{Succ}(k),n)\to \mathrm{Succ}(\mathrm{add}(k,n))
\]

Pour mul :

\[
\mathrm{mul}(0,n)\to 0
\qquad
\mathrm{mul}(\mathrm{Succ}(k),n)\to \mathrm{add}(n,\mathrm{mul}(k,n))
\]

Il n'existe pas de raccourci définitionnel add(n,0) → n ni mul(n,0) → 0 : ces propriétés doivent être dérivées. nat_ind et eq_rect_nat sont des références axiomatiques typées, pas des réducteurs iota dans eval.

## 4. Signature admise et TCB

initNatAxioms installe explicitement :

| Référence | Type / rôle | Statut |
|---|---|---|
| Nat | Type(0) | axiome de signature |
| zero | Nat | axiome de signature |
| succ | Nat → Nat | axiome de signature |
| add | Nat → Nat → Nat | axiome avec schéma δ récursif |
| mul | Nat → Nat → Nat | axiome avec schéma δ récursif |
| nat_ind | élimination dépendante de Nat | axiome typé |
| eq_rect_nat | transport dépendant le long de Eq sur Nat | axiome typé |

La correction de l'implémentation du checker, de eval, de subst, de shift, des validateurs et des constructeurs reste dans le TCB. Les axiomes et schémas de réduction font partie du modèle mathématique admis. Le fait qu'ils soient validés par code ne les transforme pas en théorèmes dérivés.

## 5. Bornes opérationnelles

Les constantes actuelles incluent :

- MAX_TERM_COUNT = 100_000 ;
- MAX_SYMBOL_NAME_BYTES = 256 ;
- MAX_VERIFICATION_FUEL = 1_000_000 ;
- MAX_TERM_DEPTH = 512 ;
- MAX_UNIVERSE_LEVEL = 1024.

Ces bornes empêchent certaines entrées excessives ; elles ne constituent pas une preuve de terminaison générale. Une exhaustion du fuel est une erreur de vérification, jamais une acceptation.

## 6. Hors périmètre explicite

Ce fragment ne fournit pas : un CIC complet, Prop imprédicatif, Sigma, inductifs généraux, élimination générale de l'égalité, Path cubique, transport cubique, composition, Glue, univalence computationnelle, HITs, QTT ou certification de compilation.

Le pont src/core/kernel_bridge.zig est partiel. Il ne prouve pas encore que les théorèmes déclarés dans les fichiers .hvn sont exactement ceux dont verify vérifie les termes.

## 7. Modèle exécutable Heaven

Le fichier tests/formal_peano_debruijn.hvn contient une première représentation Heaven des constructeurs de termes Peano ainsi que des fonctions shift et subst. Seize tests vérifient des cas de base, notamment la préservation des variables liées et l'absence de capture lors d'une substitution sous binder.

Ce modèle est volontairement qualifié d'exécutable et testé, pas de preuve formelle : il n'est pas encore vérifié par un kernel Heaven, et il ne certifie pas l'implémentation Zig. Les tests doivent rester différentiels avec les règles de src/kernel/peano.zig. Les cas non couverts ne sont pas réputés corrects. Il ne reproduit pas encore les erreurs de décalage invalide, les limites de profondeur/fuel, la validation globale du pool ni l'algorithme de conversion ; ses tests portent uniquement sur les transformations de termes bien formées.

## 8. Obligations de mécanisation

1. Formaliser la représentation, les contextes et les opérations De Bruijn.
2. Formaliser les règles d'inférence et l'algorithme de conversion.
3. Définir les axiomes et schémas de réduction comme paramètres explicites.
4. Prouver les invariants de pool et la correction des opérations de substitution.
5. Énoncer puis démontrer préservation et propriétés de progression pour le calcul retenu, sous les hypothèses exactes.
6. Comparer un corpus de termes acceptés et rejetés avec le checker Zig.
7. Étendre le périmètre uniquement par des règles et des preuves versionnées.

Un résultat de comparaison différentielle est une évidence empirique, pas une preuve de soundness.
