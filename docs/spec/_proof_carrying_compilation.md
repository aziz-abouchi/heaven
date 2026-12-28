# Proof-carrying compilation pour Heaven

**Statut : proposition d'architecture, non implémentée.**  
**Périmètre :** validation indépendante des transformations Core → MIR → backend, puis extension progressive à la traduction inter-langages.

> Un compilateur ne certifie jamais lui-même la correction de sa propre sortie. Chaque transformation produit un artefact qu'un validateur distinct peut accepter ou rejeter.

## 1. État de départ vérifié

Les briques existantes sont un point d'ancrage, mais pas encore un système de compilation certifiée :

- expr.Store possède six primitives Core, le hash-consing, structuralEql et assertCoreExpr.
- src/core/mir/ définit un MIR à registres et CFG explicite. docs/MIR_CONTRACT.md décrit sa sémantique actuelle, notamment le modèle i64, les terminators, les appels et les divergences documentées.
- run-mir, QBE et WASM sont comparés à l'interpréteur AST dans tests/diff. Le corpus documenté a été validé sur 68 fixtures. C'est une validation différentielle finie, pas une preuve générale.
- src/core/transform.zig appelle son historique TraceStep un certificate, mais celui-ci enregistre surtout provenance, moteur, opération et horodatage. Il ne contient pas une dérivation vérifiable indépendamment.
- docs/spec/_contracts.md propose des niveaux de contrat (testé, observé, différentiel, prouvé). Une postcondition de fonction et une preuve de préservation d'une transformation sont deux obligations différentes.

Conséquence : ne pas présenter TraceStep, une suite verte, un hash ou un résultat de fuzzing comme une preuve de préservation sémantique.

## 2. Modèle : une chaîne d'obligations locales

Le pipeline est une suite de transitions explicites :

~~~text
Source --frontend--> Core --lowering--> MIR --backend--> Target
~~~

Pour chaque passe Pi, le compilateur produit (input, output, certificate). Un validateur indépendant vérifie :

~~~text
check(input, output, certificate, semantic_profile) = accept | reject
~~~

La sortie acceptée d'une étape est exactement l'entrée engagée par la suivante. Un certificat ne peut pas être réutilisé pour un autre input, une autre version de passe ou un autre profil sémantique.

### 2.1 Identité des artefacts

Chaque artefact reçoit une empreinte déterministe calculée sur une représentation canonique versionnée, jamais sur les IDs internes de hash-consing ou l'ordre accidentel des allocations.

Le manifeste minimal contient :

- version du format de certificat ;
- identifiant et version de la passe ;
- hash de l'IR d'entrée et de sortie ;
- identifiant du profil sémantique ;
- cible, ABI et options qui affectent la sémantique ;
- liste des obligations et résultats de validation ;
- références aux témoins ou sous-certificats.

Le hash lie les pièces entre elles ; **il ne prouve pas** que la transformation est correcte. L'algorithme de hash et la sérialisation doivent être fixés par le format ; les collisions cryptographiques restent une hypothèse explicite.

### 2.2 Certificat et validateur

Le certificat est une donnée non exécutable. Il décrit les faits nécessaires à la vérification, pas une procédure arbitraire fournie par le compilateur.

Le validateur :
1. vérifie les hashes et versions ;
2. vérifie le bon typage et les invariants de l'IR d'entrée et de sortie ;
3. vérifie chaque règle locale de transformation et ses préconditions ;
4. refuse toute règle, opcode, effet ou annotation inconnus ;
5. produit un rapport structuré avec les obligations acceptées et refusées.

Le validateur ne doit pas importer le code de réécriture de la passe contrôlée. Il peut partager les définitions de données et la spécification sémantique, mais pas déléguer sa décision à la fonction de transformation.

## 3. Trois classes de garanties

| Classe | Exemple | Ce qu'elle établit | Ce qu'elle n'établit pas |
|---|---|---|---|
| **Preuve locale vérifiée** | constant folding, substitution, réécriture CFG | La règle appliquée respecte sa sémantique formalisée sous ses préconditions | La correction du frontend, des autres passes ou du backend |
| **Validation de traduction** | relier le code cible à la sémantique MIR | L'artefact vérifié satisfait l'obligation encodée, dans le périmètre du vérificateur | Une équivalence universelle si le vérificateur est partiel |
| **Évidence empirique** | tests différentiels, fuzzing, benchmarks | Aucun contre-exemple n'a été trouvé dans les cas exécutés | Une preuve pour tous les programmes |

Les statuts doivent être non ambigus : unverified, locally-checked, translation-validated, differentially-tested(n, seed), rejected. Le mot proved est réservé à une obligation acceptée par un noyau ou un validateur formel dont le périmètre est documenté.

## 4. Certifier les passes Core → MIR

Chaque passe déclare un contrat machine-lisible : formes d'entrée autorisées, invariants requis, formes de sortie, effets observables, obligations et règles de rejet.

Premières règles candidates :

1. **Constant folding** : recalculer l'expression avec la sémantique entière exacte du profil, puis comparer le résultat au littéral produit.
2. **Beta-réduction** : vérifier capture-évitation, substitution et arité ; les variables libres doivent être conservées.
3. **Lowering de fonctions et closures** : vérifier environnement capturé, ordre des paramètres, arité, layout mémoire et convention d'appel.
4. **CFG simplification** : vérifier terminators, cibles de blocs, prédécesseurs des phi et conservation des chemins.
5. **Tail-call/SCC fusion** : vérifier la bijection entre états de fonctions, le tag de dispatch, l'ordre des paramètres et la condition de terminaison.

Un certificat local peut être un petit arbre de dérivation. Exemple :

~~~text
Entrée : add(const 2, const 3)
Sortie : const 5
Règle  : fold.add.i64
Hypothèse : profil MIR i64 modulo 2^64, sans trap d'overflow
Preuve : le validateur recalcule 2 + 3 = 5
~~~

Cet exemple ne généralise pas la règle à une sémantique entière arbitraire. Le profil MIR courant définit add/sub/mul modulo 2^64 ; une source où le dépassement déclenche un trap exige une règle distincte ou un rejet. Les divisions, NaN, exceptions, effets, allocations et appels externes exigent également des règles propres ou un rejet.

## 5. Ne pas aplatir les sémantiques des langages sources

L'ambition de transpileur universel impose une séparation stricte :

- **Core.Expr.Store** : structure partagée et hash-consée des expressions ;
- **profil sémantique source** : entiers, overflow, flottants, ordre d'évaluation, exceptions, mutabilité, aliasing, effets, modèle mémoire, closures, ABI ;
- **annotations d'élaboration** : types, quantités, régions, capacités, provenance et informations nécessaires à la préservation ;
- **MIR** : contrat explicite du sous-ensemble représentable et des comportements rejetés.

Un arbre commun ne rend pas Python, C, Rust et Heaven sémantiquement interchangeables. Une transformation n'est certifiable que relativement à un profil précis. Si une propriété source ne peut pas être représentée dans le MIR cible, le compilateur doit soit fournir une représentation conservatrice, soit émettre un diagnostic de non-support ; il ne doit pas l'effacer silencieusement.

Le profil sémantique fait partie du hash et du certificat. Deux compilations de même arbre sous des profils différents ne partagent pas automatiquement leurs certificats.

## 6. Frontière MIR → QBE / WASM

La validation du backend est plus difficile qu'une réécriture locale : il faut relier le code cible à l'exécution MIR.

Progression recommandée :

1. Vérificateur structurel du MIR : registres définis avant usage, CFG valide, phi cohérents, arités et appels résolus.
2. Vérificateur de sous-ensemble backend : chaque instruction MIR émise possède une traduction définie ; les autres sont rejetées avant émission.
3. Validation de traduction sur un sous-ensemble fini : interpréter le code cible ou le traduire vers une représentation de vérification indépendante, puis comparer avec la sémantique MIR.
4. Certificats de simulation pour les instructions simples : état MIR relié à l'état machine/WASM par une relation d'encodage.
5. Extension progressive aux appels, closures, mémoire et effets.

Une preuve de simulation doit préciser ses hypothèses : absence de comportement indéfini, validité de l'ABI, contrat des fonctions externes, modèle d'allocation, limites mémoire et comportement des traps. Tant que ces hypothèses ne sont pas prouvées ou garanties par l'environnement, elles sont listées comme hypothèses.

## 7. Exemple : constant folding certifié

Entrée MIR :

~~~text
r2 = const 2
r3 = const 3
r4 = add r2, r3
ret r4
~~~

Sortie :

~~~text
r4 = const 5
ret r4
~~~

Le certificat référence les deux hashes, l'instruction supprimée, l'instruction produite, la règle et le profil arithmétique. Le validateur relit l'instruction d'entrée, confirme que les deux opérandes sont constantes, calcule la somme avec la sémantique du profil, puis vérifie la sortie.

**Garantie réelle :** cette transformation locale est correcte si le validateur accepte et si les hypothèses du profil sont satisfaites.  
**Pas garanti :** le programme source a été correctement parsé, les autres passes sont correctes, le backend exécute la sortie conformément au MIR, ou le programme entier termine.

## 8. Architecture de modules proposée

- src/cert/format.zig : format versionné, empreintes et manifeste ;
- src/cert/ir_hash.zig : hash canonique des IR, indépendant des IDs de Store ;
- src/cert/rules.zig : identifiants stables et préconditions des règles ;
- src/cert/check_core.zig : vérification des certificats Core ;
- src/cert/check_mir.zig : vérification des invariants et transformations MIR ;
- src/cert/report.zig : statuts et diagnostics ;
- CLI proposée : heaven certify, heaven verify-cert, heaven inspect-cert.

Les modules sont proposés, pas présents. Le premier validateur doit être petit, déterministe, sans réseau, sans accès aux plugins et sans chargement de code depuis le certificat.

## 9. Plan d'implémentation incrémental

| Phase | Livrable | Critère de sortie |
|---|---|---|
| PCC-0 | Inventaire des passes et de leurs préconditions | Chaque passe du chemin Core/MIR a un contrat, même si non certifiable |
| PCC-1 | Hash canonique Core/MIR et manifeste versionné | Même IR logique → même hash, indépendamment des IDs d'allocation |
| PCC-2 | Vérificateur MIR structurel | Rejette CFG mal formés, phi incohérents, registres invalides et appels non résolus |
| PCC-3 | Certificat de constant folding | Accepte les transformations valides, rejette les sorties falsifiées |
| PCC-4 | Certificats beta-réduction, substitution et simplification CFG | Tests positifs et négatifs par règle |
| PCC-5 | Vérificateur de traduction d'un sous-ensemble MIR → QBE | Rapport borné au sous-ensemble et aux hypothèses effectivement vérifiés |
| PCC-6 | WASM, closures, mémoire et effets | Extension par contrat, sans élargir implicitement le périmètre |

Chaque phase ajoute des tests de mutation : altérer un hash, une règle, une valeur, une arité, une cible de bloc ou une hypothèse doit faire rejeter le certificat. Les tests différentiels et le fuzzing restent exécutés en parallèle ; ils servent à découvrir les erreurs du compilateur et du validateur.

## 10. Limites et TCB

Le noyau de confiance initial comprend au minimum :
- le parseur et l'élaborateur, si la garantie commence au programme source ;
- la définition normative du profil sémantique ;
- le validateur et ses règles ;
- la sérialisation canonique et le hash ;
- le chargeur/runtime et les hypothèses de l'ABI ;
- le compilateur Zig et les bibliothèques système, selon le niveau de garantie revendiqué.

Une preuve Core → MIR ne prouve pas la correction du frontend. Une preuve MIR → QBE ne prouve pas la correction du chargeur ELF ou du processeur. La réduction du TCB est un objectif progressif, pas une propriété obtenue en ajoutant un champ verified: true.

Les certificats ne doivent jamais être confondus avec une signature de provenance. Une signature atteste qui a produit un artefact ; elle ne démontre pas sa correction.

## 11. Décisions à prendre avant le code

1. **Point de départ :** certifier Core → MIR avant de viser le binaire natif.
2. **Format :** commencer par une représentation canonique versionnée et documentée ; ne pas figer prématurément un format binaire public.
3. **Sémantique :** les profils sémantiques sont des entrées explicites de la validation, jamais des propriétés inférées depuis le seul arbre.
4. **Vocabulaire :** TraceStep reste une trace de provenance ; Certificate désigne exclusivement une preuve consommable par un validateur indépendant.
5. **Échec :** une passe sans règle vérifiable est marquée unverified ou rejetée en mode strict. Pas de fallback silencieux.

**Décision proposée :** commencer PCC-0 et PCC-1 en parallèle de la stabilisation du pipeline self-host. Ne pas retarder B1/B2 pour construire un vérificateur général ; certifier d'abord les transformations MIR les plus simples et les plus stables.


## BCE : obligations propres aux providers

Le planner BCE ne certifie pas les providers qu'il sélectionne. Il vérifie uniquement des contraintes déclaratives (cible, capacité, fidélité maximale et primitives requises). Chaque provider devra ensuite être soumis à des obligations distinctes :

1. conformité au contrat de capacité Heaven ;
2. validation des conversions de types, effets, erreurs, ownership QTT et annulation ;
3. tests différentiels contre une implémentation de référence ;
4. vérification des scopes de capabilities et des frontières de confiance ;
5. conservation de la provenance du provider, de sa version et de ses artefacts.

Un provider sélectionné par le planner reste donc `declared`, pas `verified`. Les statuts de preuve de ce document s'appliquent aux adaptateurs BCE sans raccourci : un test différentiel n'est pas une preuve formelle et une déclaration du fournisseur n'est pas une validation indépendante.


## 10. Première règle locale vérifiée : constant folding MIR

Le prototype `src/core/mir/constant_fold_certificate.zig` vérifie maintenant un témoin liant deux définitions `const_int`, une instruction binaire et son remplacement `const_int`. Il contrôle les identités de registres, l'opcode et le résultat recalculé indépendamment.

La sémantique suit le contrat MIR : arithmétique i64 modulo 2^64, division tronquée vers zéro, opérations bitwise et comparaisons 0/1. La division par zéro et `minInt / -1` sont rejetés ; le reste `minInt % -1` vaut zéro. Les comptes de décalage sont masqués sur six bits, conformément à l'interpréteur MIR.

**Portée exacte :** le vérificateur établit la validité locale de cette réécriture sur les quatre instructions fournies. Il ne prouve pas encore qu'elles appartiennent au même bloc/fonction, qu'elles ont été sélectionnées par une passe correcte, ni que les usages, effets, chemins CFG ou propriétés QTT du programme sont préservés. Il ne reçoit pas encore de hash canonique d'artefact.

Le contrôle est O(1), sans allocation, et destiné au chemin de certification/tests. Il ne doit pas être inséré dans le chemin d'exécution normal. Cette tranche est une première obligation locale vérifiable, pas une compilation certifiée de bout en bout et pas encore un statut `kernel_certified`.

Étapes suivantes : lier le témoin à un bloc et une fonction MIR identifiés, vérifier la dominance et l'absence d'alias d'identité, puis généraliser le format aux transformations CFG et aux opérations typées/QTT.
