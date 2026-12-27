# IR de cible et profils d'hôte

**Date :** 2026-12-27  
**Statut :** décision d'architecture. Les contrats et profils ci-dessous ne signifient pas que tous les lowerings sont implémentés.

## 1. Décision de vocabulaire

Éviter `MIR_JS`, `MIR_JVM` et `MIR_BEAM` comme noms de trois MIR sémantiques concurrentes.

Heaven possède une **MIR typée commune**, indépendante des cibles. Elle porte le contrôle, les valeurs, les types logiques, les quantités QTT, les effets, l'ownership, les provenances et les invariants vérifiables.

Après cette MIR, chaque backend peut disposer de son propre **IR de lowering cible** :

- `JSIR` : opérations ECMAScript et modèle de modules ;
- `WasmIR` : instructions, types, mémoire, tables et imports/exports WASM ;
- `JVMIR` : opérations compatibles avec le modèle de vérification et le bytecode JVM ;
- `BEAMIR` : opérations et conventions compatibles avec le modèle de processus et le bytecode BEAM ;
- `QBEIR`, `LLVMIR`, etc. pour les autres cibles.

Ces IR sont des représentations de backend, pas des langages sources concurrents ni des remplacements de la MIR typée. Le terme générique est **Target IR** ou **IR de cible**.

## 2. Pipeline normatif

```text
Heaven source
    -> typed Core / elaborated program
    -> common typed MIR
    -> target legality + capability analysis
    -> target-specific lowering IR
    -> host ABI / runtime adapter
    -> artifact
    -> host runtime
```

Le lowering doit préserver les invariants de la MIR ou produire un diagnostic explicite. Une transformation qui ne peut pas représenter un effet, une quantité, une continuation ou une capacité doit être classée selon sa fidélité et son mode de livraison BCE ; elle ne doit pas les effacer silencieusement.

La validation se fait à chaque frontière : Core/MIR, MIR/Target IR, Target IR/ABI, puis tests d'exécution différentiels. Les certificats doivent identifier les versions de MIR, du lowering, du profil d'hôte et de l'ABI.

## 3. Backend et profil d'hôte sont deux axes différents

Un backend identifie une famille de code généré et son modèle d'exécution. Un profil d'hôte décrit les APIs, imports, permissions et conventions disponibles à l'exécution.

Un profil n'exige pas nécessairement un nouvel IR. Il sélectionne les capacités et adaptateurs autorisés autour du même backend.

### JavaScript

Le backend canonique reste `javascript`, sans supposer la présence d'un navigateur.

| Profil | APIs disponibles par défaut | Nature |
|---|---|---|
| `js-standalone` | aucune API DOM ; bibliothèque/runtime explicitement embarqué ou fourni | exécutable ECMAScript autonome dans un moteur JS |
| `js-browser` | DOM, Web Components, Fetch, Web Crypto selon permissions et capacités | application navigateur |
| `js-node` | APIs Node explicitement déclarées | application/service Node |
| `js-deno` | APIs Deno selon permissions | application Deno |
| `js-bun` | APIs Bun disponibles dans le profil déclaré | application Bun |

`standalone` ne signifie pas « sans runtime ECMAScript » : le moteur JS reste nécessaire. Cela signifie **sans dépendance au navigateur et sans API hôte implicite**. Un bundle autonome peut embarquer le runtime Heaven requis et ses bibliothèques, mais les capacités système restent déclarées.

Le nom `mir_js` est donc trompeur pour le backend complet : il confondrait la représentation intermédiaire et un profil d'exécution. Employer `javascript` pour le backend, `JSIR` pour son IR de lowering, et un identifiant de profil séparé.

### WebAssembly

Le backend reste `wasm`, avec des profils distincts :

- `wasm-freestanding` : pas de contrat WASI implicite ; seuls les imports explicitement déclarés sont accessibles ;
- `wasm-wasi-preview1` : ABI Preview 1 ;
- `wasm-wasi-component` : Component Model, WIT et Canonical ABI ;
- profils spécialisés futurs : WASI versions ultérieures, environnements embarqués ou hôtes personnalisés.

Freestanding et WASI sont principalement des profils d'ABI/hôte et de capacités. Ils peuvent partager une grande partie de `WasmIR` et de l'émetteur, sans être confondus au niveau des imports, des droits et des artefacts.

### JVM

Le backend `jvm` dispose d'un `JVMIR` dédié. Il doit respecter les contraintes de vérification des bytecodes, les conventions d'appel, les layouts de classes, les exceptions, la gestion des références et l'interop Java.

Le profil distingue au minimum la version de classfile, le JDK minimal, les bibliothèques disponibles et les capacités hôte. Une cible JVM ne se réduit pas à émettre du Java source.

### BEAM

Le backend `beam` dispose d'un `BEAMIR` dédié. Il doit prendre en compte le modèle de processus, les messages, les exceptions, les continuations/yields, les conventions d'appels et les limites du bytecode BEAM.

Le profil distingue la version de la VM et la version OTP, les modules/behaviours disponibles et les capacités de distribution. OTP n'est pas un synonyme de BEAMIR : c'est un environnement de runtime et de bibliothèques construit autour de la VM.

## 4. Contrat de séparation

| Axe | Exemple | Responsabilité |
|---|---|---|
| Source/Core | Heaven Core | sémantique du programme |
| Common MIR | MIR typée SSA | invariants indépendants de la cible |
| Target IR | JSIR/JVMIR/BEAMIR/WasmIR | opérations et contraintes de la cible |
| Backend | `javascript`, `jvm`, `beam`, `wasm` | lowering et émission |
| Host profile | `js-standalone`, `wasm-wasi-component` | ABI, imports, APIs, permissions |
| Runtime | moteur JS, JVM, BEAM, WASI host | exécution effective |

La sélection du profil ne peut pas transformer une capacité interdite en capacité disponible. Elle ne contourne jamais les permissions réelles de l'hôte.

## 5. Capacités, fidélité et BCE

Chaque capability demandée est analysée séparément selon :

1. sémantique Heaven requise ;
2. support du Target IR ;
3. disponibilité dans le profil d'hôte ;
4. permission réellement accordée par l'hôte ;
5. stratégie BCE : `Native`, `Adapted`, `Synthesized`, `Emulated`, `Unsupported` ;
6. fidélité : `Exact`, `Normalized`, `Partial`, `Lossy`.

Exemple : un programme peut être compilable en JavaScript standalone, mais une opération filesystem doit rester indisponible tant qu'aucun adaptateur explicite n'est fourni par l'hôte. La génération JS réussie ne prouve pas l'accès filesystem.

## 6. Interopérabilité bidirectionnelle

Chaque backend expose deux directions :

- Heaven -> Target IR / artefact ;
- Target IR / représentation source cible -> Heaven Core, lorsque l'information est récupérable.

Chaque paire documente les lois de round-trip, les types non représentables, les métadonnées résiduelles, les pertes, la provenance et le niveau de fidélité. Le reverse lowering n'est pas présumé exact.

Les imports/exports JS, JVM et BEAM doivent préserver autant que possible les signatures, les types, les effets et les quantités. Une frontière non typée ou dynamique est explicitement marquée.

## 7. Critères d'acceptation

- Le backend JavaScript ne dépend pas du DOM par défaut.
- Les profils JS standalone et browser sont testés séparément.
- WASM freestanding et WASI ont des manifests ABI distincts et vérifiés contre l'artefact.
- JVMIR et BEAMIR sont distincts et chacun a des tests de vérification/lowering propres.
- Les profils de runtime ne sont pas confondus avec les IR.
- Aucun backend n'efface silencieusement les effets, quantités, ownership ou capacités.
- Les tests différentiels comparent la sémantique de la MIR commune avec chaque backend sur un sous-ensemble déclaré.
- Les statuts d'implémentation distinguent contrat, prototype, génération d'artefact, exécution et validation sémantique.
