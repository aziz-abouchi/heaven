# Backend JavaScript depuis la MIR : contrat et trajectoire

**Date :** 2026-12-27  
**Statut :** audit du dépôt et spécification de travail. Aucun backend MIR vers JavaScript n'est revendiqué comme implémenté par ce document.

## 1. Décision

Le backend JavaScript de Heaven doit être un backend de compilation à part entière, et non un simple mode de sortie de codegen_expr_js.

Le dépôt contient actuellement :
- src/codegen/expr_js.zig : génération JavaScript à partir de représentations d'expressions ;
- src/backend/mir_qbe.zig : émission QBE depuis MirFunction ;
- src/backend/mir_wat.zig : émission WAT depuis MirFunction ;
- src/core/mir/types.zig et src/core/mir.zig : MIR registre/CFG et structure MirFunction.

L'inventaire de src/backend sur la baseline consultée ne contient pas mir_js.zig. Les usages de codegen_expr_js dans build.zig ne démontrent donc pas une projection MIR vers JavaScript.

**Autre constat bloquant : la MIR actuelle n'est pas encore une MIR SSA pleinement typée.** Le contrat retenu dans docs/spec/_mir_typed_values.md est une décision d'architecture, pas une implémentation terminée. Les registres sont des Reg u32, mais les instructions n'embarquent pas de type logique par registre ; MirFunction conserve notamment une table values d'i64, et reg_kinds ne couvre que des cas locaux de champs de constructeurs. Le type de retour des fonctions et les quantités ne traversent pas encore tout le pipeline MIR.

Le futur backend ne doit donc pas être qualifié de backend « typed MIR » tant que M0-M2 du contrat MIR typé ne sont pas atteints. JS-0 doit d'abord établir quelles informations de type sont réellement disponibles, lesquelles sont perdues, et quels programmes doivent être refusés. Un émetteur provisoire sur le MIR actuel devra porter explicitement ce statut et ne pourra pas inférer un type manquant à partir de la seule forme du code.

**Nom du backend générique :** javascript.  
**Cible produit web :** hab_web, qui réutilisera à terme l'émetteur générique et lui ajoutera packaging, manifeste, graphe d'assets, bindings Hab et métadonnées navigateur. hab_web ne doit pas être une dépendance du backend javascript.

## 2. Architecture cible

    Heaven Core / expression elaboration
                  |
                  v
             MIR + validation
                  |
                  v
         JS backend capability gate
                  |
                  v
          MIR -> JS module emitter
                  |
             +----+----+
             |         |
             v         v
        generic JS   hab_web
        runtime/ABI  package + manifest
             |         |
             v         v
          JS host   browser + Hab runtime

Le backend consomme une MIR validée et ne réinterprète pas l'AST. Il ne modifie ni le graphe MIR ni les valeurs du programme. Une instruction non prise en charge produit un diagnostic structuré avec fonction, bloc, registre et opcode ; aucun repli silencieux vers l'interpréteur.

Le capability gate est exécuté avant l'émission. Il distingue :
1. capacité sémantique du programme Heaven ;
2. support technique du backend ;
3. autorisation réellement accordée par l'hôte ;
4. fidélité du mapping (Exact, Normalized, Partial, Lossy).

Un backend ne peut pas transformer une permission absente en permission acquise.

## 3. Inventaire de la MIR actuelle

Le type Instr de src/core/mir/types.zig expose les familles suivantes. La liste est un inventaire de code, pas une déclaration de support JavaScript.

| Famille | Instructions | Question de sémantique à figer |
|---|---|---|
| Constantes | const_int, const_str | représentation exacte des i64 et encodage des chaînes |
| Arithmétique | add, sub, mul, div, rem | overflow, division par zéro, troncature et cas limites |
| Bits | band, bor, shl, shr | opérations i64 ; compte de décalage masqué sur six bits (`rhs mod 64`), `shr` arithmétique |
| Comparaisons | cmp_lt, cmp_eq | domaine numérique, égalité et représentation booléenne |
| CFG | jump, branch, ret | ordre des blocs, terminaison et valeur de retour |
| SSA | phi | sélection par prédécesseur, y compris boucles et branches critiques |
| Variables | load, store | espace de noms, mutabilité et portée |
| Mémoire | alloc, load_at, store_at | layout, alignement, bornes et propriété QTT |
| Appels | call_user, extern_call | ABI, symboles, erreurs et capacités hôtes |
| Fonctions | fn_ref, call_indirect | identité, table, signature et contrôle des appels indirects |

Les terminateurs de BasicBlock sont stockés séparément des instructions : jump, branch, ret, fallthrough. Le backend doit valider les cibles de blocs et ne pas supposer que chaque bloc est déjà linéairement ordonné.

### Point critique : les entiers

JavaScript Number ne représente pas exactement tous les entiers signés 64 bits. Le backend ne doit donc jamais convertir silencieusement les registres i64 en Number.

Le profil initial doit utiliser BigInt pour les opérations entières exactes, ou rejeter explicitement une opération tant que sa sémantique n'est pas définie. Les opérateurs binaires JavaScript sur Number sont limités à 32 bits ; ils ne sont pas un remplacement de l'algèbre bit-à-bit 64 bits de Heaven. Le coût éventuel de BigInt doit être mesuré, pas masqué.

Le contrat MIR courant masque les comptes de `shl` et `shr` sur six bits, y compris pour les comptes négatifs, et définit `shr` comme un décalage arithmétique. Le backend JS devra appliquer explicitement ce masque avant les opérateurs BigInt ; la sémantique BigInt native d'un décalage négatif ne doit pas être laissée modifier la direction. Les règles de débordement, division et reste doivent également suivre le profil MIR et être couvertes par des tests différentiels.

## 4. Lowering du CFG et de phi

Le premier émetteur doit produire du JavaScript structuré et déterministe :
- une fonction JS par fonction MIR ;
- un état de bloc explicite pour les graphes qui ne se réduisent pas proprement en structured control flow ;
- un dispatch de blocs déterministe, sans eval ni Function ;
- une affectation de phi basée sur le bloc prédécesseur ;
- des variables de registres locales à la fonction ;
- une vérification statique que chaque registre lu a été défini sur tous les chemins admissibles.

Pour le premier jalon, un dispatch while/switch sur un identifiant de bloc est acceptable : sa priorité est la fidélité sémantique et la simplicité de validation. Une restructuration du CFG pourra être une optimisation ultérieure, prouvée équivalente et mesurée.

## 5. ABI et frontières hôtes

L'ABI générique JavaScript doit distinguer :
- valeurs Heaven internes ;
- arguments et résultats exportés ;
- imports hôtes déclarés ;
- erreurs et traps ;
- références de fonctions ;
- mémoire linéaire éventuelle.

Les imports externes doivent être déclarés dans une configuration d'hôte explicite, typés et soumis à une capability policy. Pas de résolution globale implicite, d'accès arbitraire à globalThis, de chargement distant caché ni de conversion silencieuse de valeurs.

La cible navigateur peut adapter cette ABI, mais les capacités DOM, Fetch, stockage, workers et cryptographie restent des capacités du profil web, pas des propriétés automatiques du backend générique.

## 6. Sécurité

- pas de eval, new Function ou génération de code exécutée dynamiquement ;
- pas d'injection HTML par concaténation ;
- imports externes explicitement listés et versionnés ;
- échappement correct des chaînes et identifiants ;
- source maps et provenance reliées aux identifiants MIR ;
- CSP compatible sans unsafe-eval ;
- aucune permission navigateur présumée ;
- diagnostics qui conservent l'opcode et le contexte d'origine.

## 7. Jalons d'implémentation

| Jalon | Sortie | Critère de sortie |
|---|---|---|
| JS-0 | audit de sémantique et de typage MIR | chaque opcode a une règle, un test ou un rejet explicite ; les types/logical representations manquants sont identifiés, sans les inventer |
| JS-1 | émetteur scalaire minimal | constantes, arithmétique définie, comparaisons, CFG, phi, ret ; tests de parité avec l'interpréteur |
| JS-2 | chaînes et mémoire | layout documenté, bornes, traps et tests mémoire différentiels |
| JS-3 | fonctions et ABI | appels directs, imports déclarés, références et appels indirects typés |
| JS-4 | intégration compilateur | sélection backend, diagnostics, CLI et artefact reproductible |
| JS-5 | produit web | hab_web consomme l'émetteur générique et ajoute manifeste/assets/runtime Hab |

JS-1 ne doit pas accepter les instructions non implémentées : elles sont refusées avant émission. Le périmètre minimal peut être réduit à un sous-ensemble explicitement versionné.

## 8. Vérification requise

Chaque programme du corpus doit être exécuté par :
1. l'interpréteur MIR de référence ;
2. le backend QBE lorsque le sous-ensemble est commun ;
3. le backend WAT/Wasmtime lorsque le sous-ensemble est commun ;
4. le backend JavaScript dès JS-1.

Comparer les valeurs, traps, erreurs, ordre des effets et comportements de frontière, pas seulement le code généré. Ajouter tests de propriétés, fuzz différentiel, shrinking reproductible et tests de round-trip lorsque la transformation le permet.

Les résultats portent un statut distinct : specified, implemented, tested, differentially_validated, formally_proven. La CI verte n'est pas une preuve formelle.

## 9. Mesures Green & Fast

Mesurer séparément :
- temps d'émission et taille du module ;
- temps de démarrage et temps d'exécution ;
- mémoire résidente et allocations ;
- coût des opérations BigInt ;
- coût du dispatch CFG ;
- coût des imports et appels hôtes.

Comparer sur le même corpus, avec la même sémantique et les mêmes options, au backend WAT/QBE et à des références JavaScript natives. Aucune affirmation de performance avant mesures reproductibles.

## 10. Relation avec Hab et WASI

javascript est une cible d'exécution JS générique. hab_web est un produit web construit autour de cet émetteur. Le backend WASI reste une autre cible : il ne doit pas être forcé dans le pipeline navigateur, et le pipeline navigateur ne doit pas devenir une dépendance WASI.

WASI Component Model/WIT peut inspirer les contrats d'interface, de ressources et de provenance. Le backend JavaScript doit néanmoins conserver ses propres règles ABI et capacités, avec des conversions documentées et bidirectionnelles lorsque cela est représentable.

## 11. Sources du dépôt

- src/core/mir/types.zig : définition des instructions et des terminateurs.
- [`_mir_typed_values.md`](./_mir_typed_values.md) : décision de migration vers un MIR SSA typé, non encore réalisée de bout en bout.
- src/core/mir.zig : structure MirFunction, fonctions et données associées.
- src/core/mir/validate.zig : validation MIR à auditer et réutiliser.
- src/core/mir/interp.zig : référence sémantique de l'interpréteur.
- src/backend/mir_qbe.zig : backend MIR existant.
- src/backend/mir_wat.zig : backend MIR existant.
- src/codegen/expr_js.zig : générateur JS d'expressions, non backend MIR.
- docs/spec/_hab_web_backend.md : produit web Hab, manifeste et packaging.
- docs/spec/_backend_interoperability.md : sélection de backend, fidélité et interopérabilité.

## Conclusion

Le premier travail n'est pas d'émettre rapidement du JavaScript, mais d'établir la sémantique exacte du sous-ensemble MIR que l'on peut émettre. JS-0 est un audit de contrat ; JS-1 sera un émetteur limité, sans fallback silencieux. Cette séquence fournit à hab_web une base réutilisable et testable.


## 12. Profils d'exécution JavaScript

Le backend `javascript` désigne le langage et le format de sortie, pas un environnement d'exécution unique. Le profil est un contrat séparé, sélectionné explicitement lors du build et vérifié lors du chargement.

| Profil | Hôte attendu | Capacités disponibles par déclaration | Exclusions par défaut |
|---|---|---|---|
| `standalone` | Runtime ECMAScript conforme | primitives ECMAScript, imports ABI explicitement fournis | DOM, filesystem, réseau, processus |
| `browser` | navigateur | DOM, Fetch, workers, stockage, crypto selon permissions et APIs disponibles | accès Node, filesystem arbitraire |
| `node` | Node.js | modules Node, filesystem, réseau, processus selon policy | DOM sauf environnement explicitement simulé |
| `deno` | Deno | APIs Deno et imports compatibles, selon permissions | accès implicite non autorisé |
| `bun` | Bun | APIs Bun et compatibilité Node effectivement disponible | supposer une équivalence totale Node/Bun |

Ces profils ne sont pas des backends ni des MIR séparés. Ils partagent l'émetteur JavaScript et déclarent chacun un identifiant/version, une matrice d'APIs et de capacités, un manifeste d'imports externes et leurs signatures, une politique d'autorisation hôte, les représentations ABI des valeurs/erreurs/ressources/callbacks, les garanties de fidélité et les exigences minimales de runtime.

Le profil `standalone` est le socle le plus strict : un programme ne peut utiliser que les primitives du langage et les imports explicitement fournis par son hôte. Il peut être exécuté par un moteur ECMAScript embarqué ou autonome sans DOM. Il ne doit pas être confondu avec Node.js.

Le profil `browser` n'accorde aucune permission par le seul fait de compiler pour navigateur. Une API disponible peut encore être refusée par le navigateur, la politique CSP, le contexte sécurisé, la politique de permissions ou le sandbox.

Node.js, Deno et Bun sont des environnements distincts. Leurs API communes peuvent être regroupées dans une couche de compatibilité seulement si la sémantique et les garanties sont documentées ; les extensions propres à chaque runtime restent des capacités spécifiques.

### Relation avec Hab

`hab_web` est une cible produit au-dessus du profil JavaScript `browser`. Elle ajoute le runtime Hab, les métadonnées des composants, les assets, le manifeste d'application et les contrats Web Components. Elle ne doit pas absorber le profil browser générique, ni empêcher la compilation JavaScript browser sans Hab.

### Tests de conformité des profils

Chaque profil doit fournir des tests de chargement et résolution des imports, des tests positifs et négatifs de capabilities, des tests ABI sur valeurs/erreurs/callbacks/ressources, un test de refus des APIs absentes et des tests différentiels du même corpus Heaven quand la sémantique commune le permet. Aucun profil n'est « supporté » sur la seule base d'une génération syntaxiquement valide.
