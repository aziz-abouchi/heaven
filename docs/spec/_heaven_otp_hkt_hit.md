# Heaven OTP — HKT, HIT et comportements de développement

**Date :** 2026-12-26  
**Statut :** proposition d'architecture et plan de réalisation. Aucun comportement décrit ici n'est déclaré implémenté par sa seule présence dans ce document.

## 1. Décision

Les HKT (*higher-kinded types*) et les HIT (*higher inductive types*) doivent être des capacités quotidiennes de l'écosystème, et non des mécanismes réservés aux auteurs du noyau.

Nous retenons un modèle inspiré d'OTP :

- Heaven définit les types, les contrats, les effets, les protocoles et les invariants.
- River fournit l'exécution des acteurs, tâches, continuations, supervision et transports.
- Hab fournit les outils de conception, de navigation, de diagnostic, de visualisation, de test et d'observation.
- Les bibliothèques et comportements réutilisables rendent ces capacités directement accessibles aux développeurs.

Le nom **Heaven OTP** désigne cet ensemble de conventions, contrats, bibliothèques et outils. Il ne désigne ni un second runtime, ni une réimplémentation concurrente de River, ni une compatibilité OTP déjà livrée.

## 2. Séparer précisément les rôles

### 2.1 HKT : abstraction sur les constructeurs

Les HKT permettent de quantifier et de composer des constructeurs de types. Ils servent notamment à exprimer des interfaces génériques pour :

- les contextes de calcul et leurs opérations ;
- les effets et leurs interprétations ;
- les flux, collections, arbres et structures de données ;
- les services et leurs environnements d'exécution ;
- les protocoles et les transports ;
- les politiques de supervision et de reprise.

Les HKT ne sont pas synonymes de types dépendants, de polymorphisme de rang supérieur, de typeclasses ou de monades. Heaven doit définir séparément la grammaire des sortes/kinds, le polymorphisme de constructeurs, la résolution des contraintes, les lois et la relation avec Π/Σ et l'élaboration dépendante.

La surface syntaxique reste à décider. Les exemples ci-dessous sont schématiques et ne constituent pas une grammaire acceptée :

```haskell
Functor : (Type -> Type) -> Type
map : (a -> b) -> F a -> F b

Service : (Type -> Type) -> Type -> Type -> Type
Stream : (Type -> Type) -> Type -> Type
```

Le choix d'une abstraction HKT ne doit pas introduire automatiquement un dictionnaire dynamique, une allocation ou une indirection runtime. Lorsque le constructeur et l'instance sont statiquement connus, l'élaboration et la spécialisation doivent permettre une implémentation directe. Le dispatch dynamique, s'il est requis, doit être explicite et mesurable.

### 2.2 HIT : types définis par points et chemins

Les HIT sont des déclarations du noyau cubique : leurs constructeurs peuvent introduire des points, des chemins et des identifications de dimensions supérieures. Ils ne sont pas simplement des structures de données avec un champ « égalité ».

Le noyau doit contrôler :

- formation, positivité et admissibilité du schéma ;
- constructeurs de points et constructeurs de chemins ;
- éliminateurs dépendants et leurs méthodes/cohérences ;
- règles de calcul computationnelles, y compris les règles de chemins ;
- substitution dimensionnelle, contraintes de faces et stabilité sous conversion ;
- interaction avec univers, inductifs ordinaires, Glue et composition de Kan.

Les premiers cas de référence sont le cercle, puis le tore et des quotients HIT. Ils ne doivent être exposés comme natifs qu'après implémentation et vérification de leurs éliminateurs et règles de calcul. Une représentation d'e-graph ou un quotient du CAS n'est pas automatiquement un HIT.

### 2.3 Complémentarité

HKT et HIT répondent à des questions différentes :

| Capacité | Question |
|---|---|
| HKT | Sur quelle famille de constructeurs une abstraction fonctionne-t-elle ? |
| HIT | Quels points, chemins et identifications définissent ce type ? |
| HoTT cubique | Comment chemins, transport, composition et univalence calculent-ils ? |
| QTT | Combien de fois les ressources et valeurs peuvent-elles être utilisées ? |
| River | Comment le calcul est-il planifié, suspendu, repris et distribué ? |

Aucune couche ne doit usurper le rôle d'une autre. Un contrat de protocole peut employer des types dépendants et des chemins, mais le scheduler ne devient pas un vérificateur de preuves.

## 3. Heaven OTP : comportements de première classe

Les comportements doivent être des contrats typés, documentés, testables et accompagnés d'outils de génération. Le tableau est une correspondance de conception, pas une promesse de compatibilité binaire ou sémantique avec OTP.

| Inspiration OTP | Comportement Heaven visé | Contrat principal |
|---|---|---|
| `gen_server` | `Service` | requêtes, réponses, état, cycle de vie |
| `gen_statem` | `StateMachine` | états typés, transitions et événements autorisés |
| `supervisor` | `Supervisor` | arbre, stratégie, intensité et fenêtre de reprise |
| `application` | `Application` | démarrage/arrêt ordonnés et dépendances |
| `gen_event` | `EventStream` | événements typés, ordre et backpressure |
| `proc_lib` | `ProcessBootstrap` | création, initialisation et rattachement supervision |
| Erlang Distribution | `NodeLink` / `RemoteActor` | identité, sérialisation, authentification et transport |

Les contrats communs doivent inclure les erreurs, délais, annulation, arrêt, idempotence éventuelle, ownership des messages et ressources, et observabilité. Les opérations de cycle de vie ne doivent pas être cachées dans des callbacks arbitraires.

## 4. Contrat de service et machine à états

Un service est décrit par un état, un protocole de messages, des commandes/événements et un comportement de terminaison. Le pattern matching par clauses équationnelles est la forme de branchement privilégiée. L'exhaustivité doit être vérifiée lorsque le domaine de messages est fermé ; les messages externes inconnus doivent avoir une politique explicite.

Exemple conceptuel uniquement :

```haskell
account : Service Balance AccountCommand

account initial =
  receive
    Deposit amount ->
      account (initial + amount)

    Withdraw amount
      when amount <= initial ->
        account (initial - amount)

    Withdraw amount ->
      reject InsufficientFunds
```

Ce fragment illustre l'intention. Il ne décrit pas une syntaxe ni une primitive River actuellement disponible. En particulier, la réception, les gardes, les effets et la conservation de l'état devront être définis dans la sémantique du langage.

Les HIT peuvent exprimer les états légaux et les chemins de transition d'un protocole lorsque le noyau dispose des règles requises. Une machine d'état ordinaire doit rester possible sans HIT, pour ne pas imposer de coût ou de complexité formelle à chaque service.

## 5. Supervision, reprise et défaillance

La supervision doit être déclarative et vérifiable. Elle définit au minimum :

- enfants permanents, temporaires ou transitoires ;
- ordre et dépendances de démarrage ;
- stratégies de reprise (un enfant, tous, groupe) ;
- intensité maximale et fenêtre temporelle ;
- propagation des arrêts et délais ;
- limites de ressources et politique de surcharge ;
- comportement lorsque la reprise échoue.

Les invariants décrivent ce qui doit rester vrai après une reprise, pas seulement la présence d'un redémarrage. Une reprise ne garantit pas la restauration d'un état perdu. La persistance, la compensation et la livraison au moins/au plus/exactement une fois sont des contrats séparés.

La première cible est locale et déterministe. La supervision distribuée vient ensuite, après définition des partitions, détections de suspicion, fencing, ownership et cohérence des identités.

## 6. Messages, ownership et interopérabilité

Les messages River doivent avoir une frontière explicite entre valeurs locales et valeurs transportables.

- Le transfert d'une valeur possédée peut éviter une copie locale lorsque l'allocateur, la région et le contrat d'ownership sont compatibles.
- Le partage exige une représentation immuable ou un protocole de synchronisation explicite.
- La distribution nécessite une sérialisation versionnée et validée ; les pointeurs et heaps natifs ne traversent jamais la frontière.
- Les capacités Pony et les processus Erlang gardent leurs propres règles de sendability, liens, monitors et réception sélective.
- La réception FIFO River ne doit pas être présentée comme équivalente à la réception sélective Erlang.
- Une migration de processus exige un snapshot logique de continuation et de ressources ; elle n'est pas équivalente au transfert d'un PID BEAM.

L'interface OTP de Heaven doit réutiliser les contrats d'interopérabilité existants et la frontière Zig/Heaven-native. Elle ne doit pas créer un deuxième format de message ou une deuxième couche de transport.

## 7. Intégration dans Hab

Hab expose les comportements et leurs états à travers les quatre surfaces existantes. Il ne crée pas de nouveaux moteurs ou magasins de données.

### Type Studio

- exploration des kinds et constructeurs HKT ;
- navigation des contraintes et instances ;
- visualisation de la spécialisation produite ;
- inspection des allocations, indirections et dispatch résiduels.

### Protocol Studio

- graphe des états et transitions ;
- visualisation des protocoles multipartenaires ;
- chemins et preuves associés, lorsqu'ils sont vérifiés par le noyau ;
- comparaison entre protocole spécifié et traces observées.

### Supervisor Studio

- arbre de supervision et dépendances ;
- historique des redémarrages et causes de terminaison ;
- budgets, backpressure et ressources ;
- simulation déterministe de scénarios de défaillance, explicitement séparée des observations réelles.

### Runtime Observatory

- acteurs, tâches, mailboxes, continuations et nœuds ;
- corrélation des événements et snapshots versionnés ;
- distinction entre mesures, estimations et données indisponibles ;
- navigation depuis un diagnostic vers le code, le protocole et la trace.

Les outils de génération Hab créent des squelettes conformes aux comportements, tests et fichiers de documentation. Ils ne doivent pas générer des garanties qu'aucun vérificateur n'a établies.

## 8. Green & Fast : règles non négociables

1. Les HKT doivent s'effacer ou se spécialiser lorsque leur abstraction est statiquement résolue.
2. Les preuves et chemins de quantité zéro doivent être effaçables si la règle QTT correspondante est vérifiée.
3. Les HIT ne doivent pas imposer une représentation runtime universelle à des preuves effaçables.
4. Les messages, continuations et superviseurs exposent leurs allocations et transferts de propriété.
5. Les abstractions dynamiques sont explicites, mesurées et comparées à une version spécialisée.
6. Les benchmarks distinguent coût de compilation, coût d'exécution, allocations, copies, latence et mémoire retenue.
7. Aucun gain « zéro coût » n'est déclaré sans inspection du code généré et mesure reproductible.

## 9. Séquencement par dépendances

| Lot | Livrable | Dépendance / critère de sortie |
|---|---|---|
| O0 | Contrats de comportements et modèle d'événements | aligné sur Artifact, River et l'interop existante |
| O1 | Kinds et polymorphisme HKT minimal | règles de formation, élaboration, résolution et tests négatifs |
| O2 | Spécialisation HKT | Core/MIR/backend, preuve d'absence de coût dans les cas statiques et benchmarks |
| O3 | Service et StateMachine locaux | messages typés, transitions, arrêt, annulation et tests déterministes |
| O4 | Supervision locale | politiques de reprise, limites et scénarios de défaillance testés |
| O5 | HIT cubiques de référence | dépend du calcul cubique, éliminateurs et règles de calcul vérifiés |
| O6 | Protocoles et MPST | dépend de O1/O3/O5, avec vérification de conformité |
| O7 | Distribution et interop OTP/Pony | sérialisation, identité, sécurité, backpressure et limites de migration |
| O8 | Studios et générateurs Hab | événements/snapshots réels et parcours vertical de bout en bout |

Les lots peuvent progresser en parallèle lorsque leurs contrats sont stables : documentation et maquettes Hab, étude des kinds HKT, tests de référence cubiques et audit des comportements River. Les lots dépendants ne doivent pas être déclarés terminés avant leurs prérequis.

## 10. Tests et critères d'acceptation

- **HKT** : kinds mal formés rejetés ; application de constructeur arité incorrecte rejetée ; contraintes ambiguës diagnostiquées ; spécialisation préserve les résultats.
- **HIT** : schémas non strictement positifs rejetés selon le profil retenu ; éliminateurs et règles de chemins testés ; substitution dimensionnelle et frontières testées.
- **Service** : messages inconnus, erreurs, délais, arrêt, annulation et ownership testés.
- **StateMachine** : transitions interdites rejetées ou traitées selon un cas explicite ; exhaustivité des domaines fermés contrôlée.
- **Supervisor** : pas de double enfant, pas de fuite après arrêt, limite de reprise respectée, ressources nettoyées.
- **Distribution** : versions incompatibles et termes malformés rejetés ; authentification et autorisations testées ; pertes/duplications modélisées.
- **Hab** : chaque vue distingue état simulé, événement observé et mesure indisponible ; navigation vers artefacts sources.
- **Performance** : baselines natives et WASM séparées, résultats reproductibles, allocations et copies comptabilisées.

## 11. État de maturité

À la date de cette décision :

- la cible HoTT cubique computationnelle est décidée, mais aucun calcul cubique natif n'est revendiqué ;
- des prototypes d'acteurs, mailbox, continuations et outils Hab existent, mais le modèle OTP intégré n'est pas livré ;
- l'existence de syntaxe ou d'annotations de types ne prouve pas l'implémentation des HKT ;
- les façades Path existantes ne prouvent pas la présence de HIT natifs ;
- les studios décrits sont des cibles de travail, pas des interfaces complètes.

Le statut de chaque lot doit rester l'un de : `planned`, `prototype`, `partial`, `implemented`, `tested`, `demonstrated`, `formally_proven`. Un niveau ne se déduit jamais automatiquement du précédent.
