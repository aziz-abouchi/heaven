# WASI Component Model : WASI 0.3.2 stable et préparation 0.3.3

**Date de référence** : 2026-12-30  
**Version stable vérifiée** : WASI 0.3.2. WASI 0.3.3 apparaît dans le registre d'adoption des fonctionnalités du Component Model, mais la page officielle des releases ne le présente pas encore comme version stable publiée.  
**Statut Heaven** : décision d'architecture et plan d'intégration. Le backend WASI actuel reste un module Preview 1 ; il ne produit pas encore de composants WASI 0.3.

## 1. Décision : WASI est un backend, jamais le centre de Heaven

Heaven adopte **le Component Model avec WASI 0.3.2 comme baseline stable de compatibilité et prépare 0.3.3 comme profil d'évolution**, sans le déclarer stable avant publication officielle. Ce choix n'en fait ni une architecture système universelle ni une dépendance du langage. WASI est une cible parmi d'autres. Le compilateur doit d'abord détecter et réutiliser les mécanismes natifs de chaque cible lorsqu'ils satisfont le contrat demandé ; il doit s'effacer devant eux plutôt que les émuler dans Heaven.

WASI est aussi une source d'inspiration : interfaces typées, composition de composants, ressources, async natif, futures et streams. Ces mécanismes peuvent informer les abstractions neutres de Heaven, mais leurs détails ne deviennent pas automatiquement la sémantique de Heaven.

Le support doit être progressif et explicite :

| Profil | Rôle | Statut |
|---|---|---|
| WASI Preview 1 / module | Compatibilité avec l'exécutable historique `wasm32-wasi` | Implémentation existante, couverture limitée |
| WASI 0.2 / Component Model | Compatibilité intermédiaire et écosystème existant | À intégrer |
| WASI 0.3.2 / Component Model | Baseline stable du backend WebAssembly : async natif, streams et futures | Backend optionnel à intégrer |
| WASI 0.3.3 / Component Model | Profil de préparation : fonctionnalités supplémentaires adoptées ou annoncées pour cette version, notamment le threading coopératif | À activer uniquement après publication stable et validation toolchain/runtime |
| WASI ultérieur | Évolution suivie par version stable | Ne devient la cible par défaut qu'après audit de compatibilité |

La version de spécification, la version du Canonical ABI, les fonctionnalités adoptées du Component Model, les bindings WIT et la version du runtime hôte doivent être enregistrées séparément dans les artefacts de build. La sélection du backend doit rester explicite, reproductible et remplaçable. Voir [`_backend_interoperability.md`](./_backend_interoperability.md).

## 2. Fonctionnalités pertinentes par version

- **0.3.0** : fonctions `async`, `future<T>` et `stream<T>` deviennent des primitives du Canonical ABI. Le paquet `wasi:io` est retiré ; la readiness asynchrone traverse les frontières de composants.
- **0.3.1** : adoption de `map<K,V>`, `implements` et `external-id` dans le Component Model et les interfaces WASI.
- **0.3.2** : version corrective de la série.
- **0.3.3 (préparation)** : le registre des fonctionnalités du Component Model associe le threading coopératif à cette version. Plusieurs threads coopératifs peuvent être exécutés dans une instance, mais un seul s'exécute à la fois ; le spawning parallèle n'est pas inclus. Cette adoption ne suffit pas à prouver que la version WASI 0.3.3 est publiée ni que le runtime choisi l'implémente.

Ne pas confondre ces threads coopératifs avec la préemption River, les threads OS parallèles ou une garantie de progrès concurrent.

## 3. Correspondance avec Heaven et River

| WASI / Component Model | Abstraction Heaven / River | Contrat |
|---|---|---|
| `async func` | fonction à effet suspendable / opération River | Suspension et reprise explicites ; aucun replay implicite |
| `future<T>` | continuation one-shot produisant `T` | Résultat, erreur et annulation distincts |
| `stream<T>` | stream typé avec backpressure | Débit, fin, erreur et propriété des buffers définis |
| coopérative threading | tâche coopérative d'une instance | Adaptateur facultatif ; ne remplace pas le scheduler River |
| WIT `resource` | handle typé / capability | Pas d'autorité ambiante ; durée de vie et droits contrôlés |
| `map<K,V>` | dictionnaire typé | Conversion explicite et déterministe |
| `implements` / `external-id` | identité d'interface et liaison de composants | Préserver l'identité externe et la provenance |

River conserve la maîtrise de ses continuations, de la préemption aux safepoints, de la supervision, des budgets et de la distribution. Un composant WASI ne peut pas imposer ses hypothèses d'ordonnancement au runtime. Inversement, lorsque le contrat d'une cible native offre déjà l'opération requise, River/Heaven ne doit pas interposer un ordonnanceur, une boucle d'événements ou une copie mémoire supplémentaire sans nécessité sémantique.

## 4. Capabilities et sécurité

WASI 0.3 exprime certaines autorisations via les imports du world plutôt que par une ressource réseau ambiante passée à chaque appel. C'est un mécanisme propre au backend WASI, pas un modèle de capability universel. Heaven doit donc maintenir deux niveaux distincts :

1. les capabilities Heaven, typées et vérifiées avant l'appel ;
2. les imports WIT effectivement accordés par l'hôte au composant.

Le générateur de world doit dériver les imports autorisés du manifeste de capabilities, et le runtime doit refuser tout import non déclaré. La présence d'un import WASI ne prouve pas à elle seule que le scope Heaven est respecté. Les handles, chemins, destinations, ports, limites de flux et annulations doivent être contrôlés côté Heaven. Pour les autres backends, le même contrat Heaven est projeté sur les mécanismes natifs (descripteurs, handles, permissions, sandbox, API hôte) sans forcer une couche WASI intermédiaire.

## 5. Compilation et interopérabilité bidirectionnelles

Pour le backend WASI uniquement, une chaîne possible est :

`Heaven Core → MIR typé → représentation Component Model → WIT + Canonical ABI → composant WASM`

Les autres backends suivent leurs propres ABI et formats. Le MIR et les contrats de provenance restent communs ; le Component Model n'est pas le format pivot obligatoire.

Le chemin inverse doit importer les composants existants en conservant :

- interfaces WIT, versions de packages et identifiants externes ;
- types, ressources, erreurs, async/futures/streams ;
- provenance des déclarations et des adaptations ;
- éléments inconnus sous forme de nœuds opaques typés, sans les supprimer.

Chaque transformation reçoit un statut de fidélité : `Exact`, `Normalized`, `Partial` ou `Lossy`. Les lois de round-trip sont testées lorsque le format le permet. Un binaire sans métadonnées source ne permet pas de reconstruire le texte original ; Hab doit afficher les pertes et les hypothèses.

Les composants étrangers restent composables sans prétendre que leur code source a été récupéré. Les conversions de `map`, ressources et flux doivent avoir des règles explicites de propriété, d'allocation et de coût.

## 6. Plan d'intégration

### W0 — Contrat et inventaire

- Épingler WASI 0.3.2 comme baseline stable du backend Component Model ; préparer un profil 0.3.3 séparé, activé après confirmation de publication et de support runtime/toolchain.
- Maintenir Preview 1 comme compatibilité historique, sans le présenter comme Component Model.
- Ajouter un manifeste de cible contenant versions WASI, WIT, Canonical ABI, features adoptées, runtime et toolchain.
- Établir une matrice de support par runtime et toolchain, avec preuves de tests.

### W1 — Outils et validation Component Model

- Le générateur ABI neutre est contrôlé par `wit-bindgen-cli` épinglé : parsing WIT, génération des bindings C et de l'objet de métadonnées du world, vérification syntaxique du C généré. Cela valide le contrat WIT, pas encore un composant binaire.
- Ajouter un chemin de build composant séparé du build module Preview 1.
- Épingler les versions des outils WIT, wasm-tools et du runtime dans la CI.
- Valider les packages WIT, worlds, imports/exports, métadonnées et Canonical ABI.
- Ajouter un test minimal round-trip WIT et un composant consommateur/fournisseur.

### W2 — ABI Heaven

- Définir les mappings Core/MIR pour `async func`, `future<T>` et `stream<T>`.
- Formaliser ownership, cancellation, erreurs, backpressure et transfert de buffers.
- Ajouter les adaptateurs de ressources et capabilities.
- Ne pas mapper une suspension en blocage du thread OS.

### W3 — Runtime River

- Implémenter l'adaptateur async WASI vers continuations River.
- Tester suspension/reprise exacte, annulation, erreurs, starvation et budgets.
- Traiter le threading coopératif WASI 0.3.3 comme une capacité hôte optionnelle.
- Préserver la préemption River indépendamment des garanties du composant.

### W4 — Interopérabilité et Hab

- Importer/exporter WIT et composants avec provenance.
- Composer des composants Heaven et étrangers.
- Visualiser dans Hab les interfaces, dépendances, droits, coûts, pertes et reconstructions.
- Ajouter des tests différentiels et des tests de round-trip sur les interfaces.

## 7. Critères d'acceptation

- Un module Preview 1 existant continue de compiler et de s'exécuter dans son profil historique.
- Un composant 0.3.3 minimal est produit, validé et exécuté sur un runtime déclaré compatible.
- Les fonctionnalités 0.3.1 et 0.3.3 utilisées sont explicitement détectées ; une toolchain incomplète échoue avec un diagnostic précis.
- Les imports hôte sont comparés au manifeste de capabilities.
- `future` et `stream` traversent au moins deux frontières de composants sans conversion en polling applicatif ni blocage.
- Les erreurs, annulations, fins de flux et transferts de propriété ont des tests.
- Les tests round-trip rapportent la fidélité réelle et n'affirment pas une réversibilité impossible.

## 8. État réel et limites

Au 2026-12-30, le dépôt utilise Zig 0.15.2 et possède un chemin `wasm32-wasi` fondé sur Preview 1 (`wasi_snapshot_preview1`), avec un backend WAT à sous-ensemble limité. Cela ne constitue ni un backend Component Model, ni une prise en charge WASI 0.3.3.

Le passage à WASI 0.3.3 nécessite un backend composant et des outils qui prennent en charge le Canonical ABI et les fonctionnalités adoptées. Il ne faut pas simplement remplacer une chaîne de version ou renommer la cible Zig. La disponibilité des bindings Zig 0.15.2 doit être vérifiée avant de choisir entre bindings natifs, génération WIT externe ou un petit adaptateur hôte transitoire.

## 9. Références normatives et opérationnelles

- [WASI releases](https://wasi.dev/releases)
- [WASI roadmap](https://wasi.dev/roadmap)
- [Component Model feature adoption](https://github.com/WebAssembly/WASI/blob/main/docs/ComponentModelFeatures.md)
- [WASI release schedule](https://github.com/WebAssembly/WASI/blob/main/docs/Release.md)
- [WASI 0.3 release documentation](https://wasi.dev/)
- [Component Model FAQ](https://component-model.bytecodealliance.org/reference/faq.html)
- [Wasmtime](https://wasmtime.dev/)



## 10. Garde de conformité de la chaîne d'outillage

Le test actuel `tests/wit_bindgen_c.sh` vérifie uniquement que la CLI `wit-bindgen` épinglée parse le package WIT, génère les bindings C et les métadonnées de type de composant, puis que le C généré passe un contrôle syntaxique. Il ne produit pas un composant WASM, ne valide pas le Canonical ABI d'un artefact final et n'exécute aucun world sous Wasmtime.

Les rapports CI doivent donc distinguer les niveaux suivants :

1. **WIT parsed** : syntaxe et résolution des interfaces/packages acceptées par la version épinglée de `wit-bindgen`.
2. **Bindings generated** : bindings de langage et métadonnées produites ; cela ne prouve pas l'existence d'un composant.
3. **Component emitted** : un artefact `.wasm` composant est effectivement produit par un outil compatible et son format est validé.
4. **Component executed** : le runtime épinglé instancie le world et exécute les exports/imports testés.
5. **Boundary semantics tested** : tests de ressources, erreurs, async, futures, streams, annulation et backpressure à travers une frontière de composant.

Aucun niveau ne doit être inféré du niveau précédent. Le jalon de sortie du profil 0.3.3 exige au minimum les niveaux 3 et 4 ; le jalon async exige également le niveau 5. Les métadonnées générées par `wit-bindgen` restent un contrôle de génération, pas une preuve d'exécution ni une preuve de conformité complète du Canonical ABI.
