# Interopérabilité SMT-LIB : émission sûre et oracles externes

> Statut : **contrat d'architecture / émetteur QF_LIA expérimental**.
> L'émetteur pur existe dans `src/knowledge/smtlib.zig`, mais il n'est pas encore
> connecté à une IR de contraintes produite par le typechecker, ni à Z3/cvc5.
> Aucun adaptateur externe ni certification locale n'est revendiqué.

## 1. Objectif et frontière de confiance

Heaven doit pouvoir déléguer certaines obligations de contraintes à des solveurs
externes compatibles SMT-LIB (notamment Z3 et cvc5), sans leur déléguer la
sémantique du langage ni la certification des preuves.

Le flux cible est :

```text
Heaven source / Core
        |
        v
typed constraint IR + source provenance
        |
        v
SMT-LIB emitter ----> .smt2
        |                 |
        |                 v
        |             Z3 / cvc5
        |                 |
        |                 v
        +<---- sat / unsat / unknown + model
        |
        v
candidate evidence + obligation record
        |
        v
Heaven ProofCore (independent checker)
```

Le pont est un **pont d'oracles, pas un pont sémantique**. Le solveur aide à
explorer ou à trouver un contre-exemple. Il ne devient ni typechecker, ni noyau
de preuve Heaven.

## 2. Source d'émission : contraintes typées uniquement

L'émetteur ne doit pas sérialiser arbitrairement `Expr.Store` ni parser du
texte Heaven. Il consomme une représentation de contraintes déjà élaborée,
typée et associée à des identifiants d'obligations.

Chaque terme émis porte un sort SMT explicite. Le premier fragment doit rester
volontairement petit :

- booléens : constantes, égalité, `not`, `and`, `or`, implication ;
- entiers : constantes, addition, soustraction, multiplication par constante,
  égalité et comparaisons ;
- variables libres déclarées explicitement avec leur sort.

La première tranche est quantifier-free et utilise la logique SMT-LIB
`QF_LIA` (arithmétique linéaire entière quantifier-free). Les quantificateurs,
même si leur portée est représentée explicitement dans une future IR, sont
reportés à une extension dédiée.

Les multiplications entre deux variables, divisions, réels, flottants IEEE,
chaînes, tableaux, fonctions d'ordre supérieur, types dépendants, effets,
capacités, ressources QTT et protocoles ne sont **pas** encodés implicitement
dans cette première tranche.
Une extension exige une décision sémantique et des tests de fidélité propres.

Aucune coercition silencieuse n'est permise. Une opération dont le sort ne
correspond pas à la signature attendue est rejetée avant émission.

## 3. Contrat du sérialiseur

Le sérialiseur doit :

1. produire un script SMT-LIB déterministe pour un même ensemble de contraintes ;
2. déclarer chaque symbole une seule fois, avec un nom échappé et sans collision ;
3. émettre `(set-logic QF_LIA)` puis les sorts et signatures explicitement ;
4. associer chaque assertion à un identifiant d'obligation et à sa provenance ;
5. terminer avec `check-sat` ; n'émettre `get-model` qu'à la demande du client
   après une réponse `sat` ;
6. rejeter explicitement les nœuds inconnus, les identifiants invalides,
   les cycles, les dépassements de budget et les constructions hors fragment ;
7. borner la taille du script, le nombre de déclarations, la profondeur des
   termes et le nombre d'assertions.

L'émetteur ne doit jamais concaténer du texte fourni par l'utilisateur comme
identifiant SMT brut. Les noms sont générés depuis des IDs internes stables ;
les éventuels noms source restent des annotations, pas des tokens de code.

## 4. Interprétation des réponses

- `sat` : le modèle est un **contre-exemple candidat** ou un témoin à réévaluer
  dans la sémantique Heaven. Il ne prouve pas à lui seul que le programme source
  est exécutable ou bien typé.
- `unsat` : indique l'absence de modèle pour le problème encodé, sous les
  hypothèses et la fidélité de l'encodage. Sans certificat vérifié localement,
  ce résultat reste une affirmation externe.
- `unknown` : résultat indéterminé ; il ne doit jamais être converti en succès.
- erreur, timeout, arrêt, sortie mal formée ou dépassement de budget :
  résultat échoué, sans réutilisation d'une réponse partielle comme preuve.

Les modèles sont analysés comme données structurées bornées. Ils ne sont jamais
exécutés ni évalués comme du code Heaven.

## 5. Provenance et certification

Chaque invocation conserve au minimum :

- moteur et version du solveur ;
- empreinte du script exact envoyé ;
- identifiants des contraintes et des obligations sources ;
- hypothèses, sorts et options de logique SMT ;
- statut brut (`sat`, `unsat`, `unknown`, erreur, timeout) ;
- budgets et durée ;
- modèle ou certificat, avec taille maximale et statut de parsing.

Le résultat rejoint le contrat `knowledge.reasoning.Evidence` comme candidat
externe (`externally_claimed` au plus, selon le plafond fixé par l'hôte).
L'adaptateur ne peut pas déclarer `kernel_checked` ni `locally_verified`.

La certification exige une obligation reformulée dans le langage de preuve
Heaven et acceptée par ProofCore. Le noyau doit vérifier indépendamment le terme
de preuve ou le certificat supporté ; la simple chaîne `unsat` ne suffit pas.
Les axiomes, hypothèses, bornes et choix de logique restent explicites.

## 6. Exécution du processus externe

L'adaptateur Z3/cvc5 sera un adaptateur de processus isolé, non un appel bloquant
sans limite dans le moteur principal. Le contrat devra prévoir :

- chemin d'exécutable configuré par l'hôte, jamais depuis la requête ;
- arguments sans shell et environnement minimal ;
- limites de temps, mémoire, sortie et taille d'entrée ;
- annulation et terminaison du processus ;
- capture séparée de stdout/stderr ;
- parsing strict du protocole et distinction des codes de sortie ;
- absence de réseau par défaut ;
- aucun privilège ou droit d'accès implicite aux fichiers Heaven.

L'orchestrateur synchrone actuel ne fournit pas encore ces garanties. L'adaptateur
processus ne doit donc pas être branché avant l'ajout de cette frontière
d'exécution.

## 7. Tests d'acceptation

La tranche émetteur doit inclure :

- tests unitaires par constructeur et par sort ;
- golden tests déterministes des scripts ;
- noms hostiles, collisions, chaînes Unicode et échappement ;
- refus de toutes les opérations hors fragment ;
- limites de profondeur, volume, nombre de symboles et assertions ;
- tests différentiels de petits problèmes connus avec Z3 et cvc5 si présents ;
- tests de parsing de `sat`, `unsat`, `unknown`, modèle mal formé,
  timeout et sortie tronquée ;
- tests garantissant qu'aucune réponse externe ne devient une preuve locale.

## 8. Lots de réalisation

1. **S0 — IR de contraintes** : identifier la représentation typée réellement
   produite par Heaven ; ne pas inventer un second langage de contraintes.
2. **S1 — émetteur pur** : sérialisation déterministe, bornée et testée, sans
   processus externe. Une première bibliothèque expérimentale `src/knowledge/smtlib.zig`
   couvre un AST de contraintes QF_LIA explicite (Bool/Int, variables, logique
   booléenne, égalité, arithmétique linéaire et comparaisons), avec limites de
   volume/profondeur et validation des sorts. Elle n'est pas encore branchée au
   typechecker ni à ProofCore.
3. **S2 — adaptateur de processus** : supervision, timeout, budgets, parsing,
   annulation et provenance.
4. **S3 — contre-modèles** : réévaluation dans Heaven et diagnostics source.
5. **S4 — obligations vérifiables** : traduction vers ProofCore, seulement pour
   les fragments dont la fidélité et le vérificateur sont établis.

L'intégration de Mathlib/Lean, OWL/RDF/SPARQL, recherche sémantique et LLM reste
distincte. Ces sources peuvent alimenter Knowledge et l'orchestrateur, mais ne
partagent pas automatiquement la sémantique SMT ni le statut de confiance.
