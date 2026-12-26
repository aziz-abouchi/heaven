# Validation SSA du MIR — contrat V1

**Date :** 2026-12-26  
**Statut :** spécification technique proposée. Aucun validateur SSA V1 n'est déclaré implémenté.  
**Dépendances :** `src/core/mir/validate.zig` (V0), `src/core/mir/types.zig`, `src/core/mir.zig`, `docs/MIR_CONTRACT.md`, `_mir_typed_values.md`.

## 1. Objet et frontière de confiance

Le validateur V0 vérifie des invariants structurels : indices, blocs, définitions uniques, placement des `phi` et provenance des prédécesseurs. Il ne prouve ni l'absence d'usage avant définition, ni la dominance SSA. V1 ajoute uniquement les invariants de portée et de dominance des registres.

V1 ne prouve toujours pas :
- la correction des types logiques ou des classes de représentation ;
- la validité des arités et signatures des appels ;
- la sûreté des accès mémoire, des offsets ou des pointeurs ;
- la sémantique des instructions, l'équivalence AST/MIR/backend ou la préservation des optimisations ;
- la correction du noyau cubique ou des preuves transportées.

Ne pas qualifier V1 de vérificateur de sûreté mémoire ou de compilation certifiée.

## 2. Contrat d'entrée

Le validateur doit recevoir explicitement les registres de paramètres de la fonction, par exemple via une vue de fonction contenant `param_regs`. Il ne doit pas inférer les paramètres depuis les registres non définis.

Constat de code : `MirFunction` ne porte pas actuellement la liste de ses paramètres ; `FnDef` porte `param_regs` à côté de `fn_mir`. La racine MIR et les fonctions imbriquées doivent donc converger vers une même vue de validation, sans ajouter un second registre de métadonnées divergent.

Préconditions :
1. le bloc d'entrée est explicitement identifié ; à défaut, le contrat historique doit confirmer que le bloc 0 est toujours l'entrée ;
2. aucune fonction complète ne conserve un terminateur `fallthrough` non résolu ;
3. les paramètres sont des définitions de fonction, dans la plage `0..next_value`, sans doublon ;
4. chaque bloc et chaque terminateur sont structurellement valides selon V0 ;
5. la relation de successeur CFG est définie pour chaque terminateur. V1 ne doit pas inventer une arête implicite.

La validation échoue explicitement si ces informations ne sont pas disponibles. Elle ne transforme pas une absence de métadonnées en autorisation générale d'utiliser un registre.

Constat important sur `fallthrough` : les consommateurs actuels ne lui donnent pas une sémantique cohérente. L'interpréteur MIR retourne `NoReturn`, tandis que les émetteurs QBE et WAT émettent un retour de zéro. Les finaliseurs de fonction normalisent plusieurs blocs terminaux en `ret`, mais `compilePow` laisse explicitement un bloc de sortie en `fallthrough`. Le validateur V0 laisse donc passer une forme encore produite par le compilateur. V1 strict doit rejeter cette forme tant que sa sémantique n'est pas définie et alignée entre interpréteur, QBE et WAT. Ce point est un défaut de cohérence du MIR existant, pas une invitation à inventer une arête vers le bloc suivant.

## 3. Graphe de flot de contrôle

Construire les prédécesseurs et successeurs à partir des terminateurs validés :
- `jump` : une arête vers la cible ;
- `branch` : une arête vers chacune des deux cibles, en dédupliquant le cas où elles sont identiques ;
- `ret` : aucune arête sortante ;
- `fallthrough` : aucun successeur CFG n'est défini. Le mode strict V1 rejette cette forme dans une fonction complète ; il ne faut surtout pas l'interpréter comme un saut implicite vers le bloc suivant. Les producteurs doivent la normaliser en `ret` ou en terminateur explicite avant validation.

Le premier bloc (ou l'identifiant d'entrée explicite) est l'entrée. Un parcours DFS calcule l'ensemble atteignable et l'ordre postérieur inversé (RPO). Les blocs inatteignables sont signalés par un diagnostic distinct. La politique initiale recommandée est de les rejeter en mode strict : les conserver rend la dominance non définie pour leurs chemins sans entrée. Un mode d'inspection non bloquant pourra les rapporter sans prétendre les valider.

## 4. Calcul des dominatrices

Éviter une matrice complète de bits de taille B × B : son coût mémoire quadratique est inutile pour le validateur courant.

Calculer l'arbre des dominatrices par l'algorithme itératif de Cooper-Harvey-Kennedy sur l'ordre RPO :
1. `idom(entry) = entry` ;
2. parcourir les autres blocs dans l'ordre RPO ;
3. pour chaque bloc, intersecter les prédécesseurs dont `idom` est déjà connu ;
4. répéter jusqu'à stabilisation ;
5. rejeter un bloc atteignable sans prédécesseur exploitable ou sans `idom` stabilisé.

L'intersection suit les rangs RPO et remonte les liens `idom`. Conserver cette implémentation simple et auditable ; mesurer temps et allocations sur les corpus MIR réels avant d'envisager Lengauer-Tarjan.

Pour vérifier si A domine B, remonter de B dans l'arbre `idom` jusqu'à A ou jusqu'à l'entrée. Une table d'intervalles DFS sur l'arbre des dominatrices peut accélérer les requêtes si les mesures le justifient.

## 5. Règles d'usage des registres

Collecter pour chaque registre sa définition : paramètre, ou instruction avec bloc et position. V0 continue d'assurer l'unicité.

### 5.1 Instructions ordinaires et terminateurs

Pour chaque opérande :
- si sa définition est un paramètre, il est disponible dans tous les blocs atteignables ;
- si sa définition est dans le bloc courant, elle doit précéder strictement l'usage ;
- sinon, le bloc de définition doit dominer le bloc d'usage.

Les conditions de `branch`, valeurs de `ret`, opérandes des instructions et arguments d'appels sont des usages ordinaires situés au point du terminateur ou de l'instruction correspondant.

### 5.2 Entrées de phi

Une entrée `phi(value, predecessor)` est un usage sur l'arête sortant du bloc prédécesseur, et non un usage dans le bloc qui contient le `phi`.

Donc :
- le prédécesseur déclaré doit réellement être un prédécesseur du bloc courant ;
- si `value` est défini dans ce prédécesseur, sa définition doit précéder son terminateur ;
- sinon son bloc de définition doit dominer le prédécesseur ;
- un paramètre est disponible sur toute arête atteignable.

Ne pas vérifier la dominance de `value` contre le bloc contenant le `phi` : cela rejetterait les valeurs de retour de boucle pourtant valides.

### 5.3 Complétude des phi

V0 accepte les `phi` à zéro ou une entrée, car le compilateur produit actuellement des formes dégénérées. V1 conserve cette compatibilité : il vérifie la provenance et la dominance de chaque entrée présente, mais ne réclame pas encore une entrée pour chaque prédécesseur.

La complétude, les types homogènes des entrées et la normalisation des `phi` dégénérés relèvent d'une étape ultérieure, après inventaire des producteurs et consommateurs réels. Ne pas imposer cette règle sans corpus de migration.

## 6. Erreurs diagnostiques

Ajouter des erreurs stables et testables, au minimum :
- `MissingParameterMetadata` ;
- `DuplicateParameter` ;
- `UnreachableBlock` (mode strict) ;
- `InvalidFallthrough` si la sémantique CFG ne permet pas de résoudre la cible ;
- `UseBeforeDefinition` ;
- `DefinitionDoesNotDominateUse` ;
- `PhiValueDoesNotDominatePredecessor`.

Les diagnostics doivent inclure, dans la couche de rapport si possible, le registre, le bloc, l'instruction ou terminateur, et le prédécesseur de l'arête `phi`. L'API de validation peut conserver des erreurs compactes, mais Hab doit pouvoir retrouver le contexte sans reparcourir des indices ambigus.

## 7. Corpus d'acceptation

Tests positifs :
1. registre paramètre utilisé dans plusieurs blocs ;
2. définition locale utilisée plus tard dans le même bloc ;
3. définition d'un bloc dominant utilisée dans un bloc enfant ;
4. `phi` dont chaque valeur est définie dans le prédécesseur correspondant ;
5. `phi` de boucle dont la valeur de retour est définie dans le bloc de backedge ;
6. branche dont les deux cibles sont identiques ;
7. CFG avec plusieurs chemins convergents et dominatrice commune ;
8. fonction imbriquée validée avec ses propres `param_regs`.

Tests négatifs :
1. registre arbitraire non défini et non paramètre ;
2. usage avant définition dans le même bloc ;
3. définition située dans une branche qui ne domine pas l'usage après convergence ;
4. définition située dans un bloc frère ;
5. valeur de `phi` définie dans le bloc cible mais pas disponible sur le prédécesseur ;
6. valeur de `phi` définie après le terminateur conceptuel du prédécesseur ;
7. paramètre dupliqué ou hors plage ;
8. bloc inatteignable en mode strict ;
9. `fallthrough` dont la cible ne peut être déterminée par le contrat ;
10. régression : `phi` dégénéré existant toujours accepté si ses entrées présentes sont valides.

Chaque fixture doit être exécutée directement contre le validateur. Le corpus de compilation réel doit ensuite être validé en mode rapport avant activation bloquante.

## 8. Intégration progressive et coût

- **V1a** : formaliser l'entrée, les paramètres et la sémantique de `fallthrough` ; adapter les vues de fonctions sans duplication de données.
- **V1b** : calcul CFG/RPO/dominatrices et vérification des usages ; tests positifs/négatifs.
- **V1c** : exécuter en mode rapport sur tout le corpus et les fonctions levées ; classer chaque écart.
- **V1d** : activer en CI bloquante pour les producteurs dont le corpus est propre ; ne pas rendre le validateur obligatoire sur les chemins historiques non couverts.
- **V2** : complétude `phi`, vérification de types, arités/signatures, puis invariants de représentation et mémoire dans des passes distinctes.

Green & Fast :
- stockage O(B + E + R) hors structures temporaires de parcours ;
- pas de matrice de dominance quadratique ;
- pas de coût runtime : validation compile-time/test-time uniquement ;
- mesurer temps, allocations et nombre de blocs/arêtes sur corpus représentatif ;
- aucun registre dynamique, allocation ou branchement ajouté au programme généré.

## 9. Critères de maturité

| Niveau | Critère |
|---|---|
| Spécifié | présent document relu et sémantique CFG fixée |
| Prototype | algorithme et API exécutables |
| Testé | corpus positif/négatif et corpus réel sans faux rejet inexpliqué |
| Intégré | appelé par les producteurs/pipelines désignés |
| Démontré | preuves différentielles et mesures reproductibles pour le périmètre |
| Prouvé | théorème formel indépendant sur l'algorithme et ses hypothèses |

Une CI verte seule ne fait passer aucun composant au niveau « prouvé ».
