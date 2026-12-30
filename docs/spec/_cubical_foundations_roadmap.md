# Fondations formelles de Heaven — trajectoire CIC vers Cubical HoTT

> **Statut : proposition d'architecture, non implémentée.**
> Cette note fixe une direction de long terme pour le noyau de preuve.
> Elle ne requalifie aucune fonctionnalité actuelle comme vérifiée.

## Décision proposée

Le noyau de Heaven doit évoluer d'un noyau de calcul des constructions
inductives (CIC) vers une **théorie des types dépendants cubique**, capable
d'exprimer la HoTT univalente et les types inductifs supérieurs (HITs),
avec des règles de calcul effectives.

Le CIC reste une étape de construction utile, mais il ne doit pas imposer
au futur noyau les principes qui bloqueraient cette évolution. En particulier :

- ne pas postuler UIP/K (unicité des preuves d'identité) comme règle générale ;
- ne pas identifier l'égalité propositionnelle actuelle à un type de chemins
  cubique déjà opérationnel ;
- ne pas ajouter l'univalence comme simple axiome si la cible est une
  théorie computationnelle ;
- ne pas faire de `Path`, `transp` ou `hcomp` de simples symboles du
  frontend : ils doivent avoir une sémantique et des règles de calcul dans
  le noyau ;
- ne pas confondre le noyau de preuve, le langage général, le MIR et le
  runtime River.

La cible de conception est une famille de théories cubiques de type CCHM /
Cartesian cubical type theory, en prenant Cubical Agda comme référence
expérimentale et pédagogique. Le choix exact du calcul cubique, de ses
dimensions et de son treillis de faces reste à spécifier avant codage.

## Décision de trajectoire — 2026-12-26

**Choix retenu : HoTT cubique computationnelle comme cible du noyau.**
Heaven ne vise pas un CIC classique complet comme jalon produit autonome.
Le CIC minimal reste un socle technique obligatoire, mais chaque règle et
représentation nouvelle doit être évaluée à l'aune de sa compatibilité avec
le calcul cubique retenu. Il ne faut ni implémenter d'abord toutes les
extensions classiques puis refondre le noyau, ni introduire des axiomes
classiques (notamment UIP/K) qui compromettraient la cible homotopique.

Conséquences immédiates :

- conserver et assainir le noyau Peano uniquement comme référence de
  comportement historique et corpus de régression ; ne pas le faire évoluer
  en parallèle comme second noyau logique ;
- ne pas considérer `ast.zig` / `typechecker.zig` comme une base fiable à
  étendre sans correction préalable ; leur représentation peut inspirer
  l'élaboration, pas définir la confiance ;
- construire un unique noyau cubique canonique, d'abord minimal et petit,
  avec une représentation explicite des substitutions, dimensions et faces ;
- traiter `Π`, `Σ`, univers, inductifs et conversion comme le socle
  nécessaire au calcul cubique, pas comme un objectif CIC séparé ;
- n'introduire ni UIP/K ni univalence axiomatique dans le profil cubique ;
- intégrer QTT dans les jugements de typage et les règles de substitution
  dès le premier prototype canonique : les quantités 0/1/ω ne sont pas une
  passe décorative ajoutée après HoTT ;
- définir conjointement l'interaction entre quantités, variables de dimension,
  contraintes de faces, preuves, substitutions, transport, composition et
  effacement ; aucune opération cubique ne doit dupliquer ou effacer une
  ressource linéaire sans règle explicitement vérifiée ;
- conserver la séparation entre quantité logique, usage computationnel et
  représentation machine ; l'effacement n'est permis qu'après validation du
  contrat QTT correspondant ;
- ne qualifier aucune capacité de HoTT, cubique ou univalente avant
  l'existence de règles de calcul, d'un vérificateur raccordé et de tests
  positifs et négatifs.

Le choix entre variantes CCHM et Cartesian cubical reste une décision
technique à prendre après un prototype comparatif de dimensions, contraintes
de faces, composition et substitution. Cubical Agda est la référence
comportementale, pas une spécification à recopier aveuglément.

## Vocabulaire et périmètre de « Full HoTT »

Dans cette feuille de route, **Full HoTT** désigne un objectif de langage
de types dépendants doté au minimum de :

1. une hiérarchie d'univers prédicative et cohérente ;
2. des types dépendants `Π` et `Σ`, inductifs et éliminateurs ;
3. des types d'identité interprétés comme chemins, sans UIP imposé ;
4. des chemins dépendants et leurs opérations d'algèbre ;
5. transport et composition cubique avec règles de calcul ;
6. équivalences et univalence computationnelle ;
7. HITs avec constructeurs de points, chemins et dimensions supérieures ;
8. les principes usuels de HoTT (notamment troncations et quotients HIT)
   développés et justifiés dans la bibliothèque, selon le calcul retenu.

Ce terme ne signifie pas que toutes les extensions possibles de la littérature
HoTT sont déjà choisies. Les modalités, resizing, univers impredicatifs,
higher inductive-inductive types, principes de choix et extensions
non constructives devront faire l'objet de décisions séparées. Aucun de ces
éléments ne doit être glissé dans le noyau sans spécification.

## État initial vérifié dans le dépôt

L'état du code impose de ne pas confondre vision et implémentation :

| Élément | État observé |
|---|---|
| `src/kernel/` | noyau de preuve existant, mais formalisation et couverture à auditer |
| `src/kernel/ast.zig` | AST de termes avec univers, `Π`, `Eq`, `refl` et autres constructions à inventorier précisément |
| `src/core/types.zig` | inférence HM côté Store ; `DependentChecker` est un stub, ses constructeurs retournent des valeurs factices |
| `lib/hott/path.hvn` | façade rank-1 avec witness entier, non typecheckée par un checker dépendant |
| grammaire des path constructors | parse partiellement les constructeurs de chemins ; ne fournit pas un HIT natif vérifié |
| Cubical Agda | référence externe et support pédagogique ; aucune implémentation cubique native Heaven n'est revendiquée |

Les descriptions historiques du dépôt ne sont pas toutes synchronisées.
Avant tout travail de noyau, faire un audit source par source de `src/kernel/`,
du bridge, du typechecker, de la conversion et des chemins de vérification.
Le document `_core_syntax.md` est lui-même un draft et contient des points
marqués à vérifier.

## Architecture cible

### 1. Noyau de preuve autonome

Le kernel reçoit un terme déjà élaboré et un contexte explicite. Il vérifie
un jugement de typage et la conversion définitionnelle. Il ne dépend ni du
runtime général, ni du Store non typé, ni du backend.

Frontière souhaitée :

```
surface Heaven
    |
elaboration + metas + implicits
    |
typed core / explicit substitutions
    |
small trusted kernel
    |-- formation / introduction / elimination
    |-- universes and cumulativity
    |-- cubical dimensions and face constraints
    |-- conversion / computation
    |
verified judgment
```

Le kernel ne doit pas faire confiance aux annotations `verified`, aux
certificats produits par le compilateur, aux tactiques ou aux solveurs.
Ceux-ci construisent des candidats ; le kernel recontrôle le terme final.

### 2. Séparer égalité, conversion et chemins

Trois relations doivent être définies sans ambiguïté :

- **conversion définitionnelle** `t ≡ u` : relation décidée par le kernel,
  générée par les règles computationnelles retenues ;
- **identité typée** : type des chemins entre deux termes d'un même type ;
- **équivalence** : structure mathématique construite à partir de fonctions
  et de données d'inversibilité, distincte de l'égalité définitionnelle.

En Cubical Type Theory, `Path` et les opérations cubiques participent à
la computation. Ils ne remplacent pas la conversion par une égalité
extérieure et ne doivent pas être réduits à une relation booléenne du Store.

### 3. Sémantique cubique explicite

Le modèle retenu devra spécifier au minimum :

- dimensions et variables de dimension ;
- intervalle et extrémités ;
- opérations de De Morgan nécessaires au calcul choisi ;
- contraintes de faces et systèmes partiels ;
- `Path` et `PathP` ;
- `transp` et composition (`hcomp` ou forme équivalente) ;
- `Glue` et les règles qui rendent l'univalence computationnelle ;
- règles de calcul, substitution et stabilité sous contextes.

La représentation interne des dimensions et des faces doit être canonique,
décidable et testée. Elle ne doit pas reposer sur des chaînes ou des entiers
témoins arbitraires.

## Phases de réalisation

### F0 — Audit et contrat formel

- inventorier tous les constructeurs du terme kernel ;
- inventorier les règles de formation, typage, conversion et réduction ;
- cartographier les frontières Store / elaborator / bridge / kernel / tactics ;
- mesurer les usages réels du kernel et identifier les chemins qui contournent
  la vérification ;
- établir une suite de termes acceptés et rejetés ;
- écrire les définitions de « vérifié », « calculé », « admis » et « oracle ».

**Sortie :** spécification de l'état réel et registre des dettes. Aucune
nouvelle fonctionnalité HoTT n'est requise.

### F1 — CIC dépendant minimal et auditable

- remplacer les stubs du checker dépendant par des jugements réels ;
- stabiliser variables liées, substitutions, `Π`, `Σ`, applications et
  univers ;
- formaliser conversion et réduction avec règles explicites ;
- préciser positivité stricte, formation des inductifs et éliminateurs ;
- séparer clairement termes de preuve et métadonnées de l'elaborator ;
- mécaniser la spécification et les métathéorèmes de base dans un assistant
  externe.

**Sortie :** noyau minimal réellement utilisable, avec tests négatifs,
spécification et preuve ou argument de soundness correspondant à son périmètre.

Cette phase ne doit pas ajouter un principe K/UIP qui serait ensuite
structurellement incompatible avec la cible HoTT.

### F2 — Identité et chemins sans UIP forcé

- définir l'identité comme une famille de types de chemins ;
- spécifier `refl`, chemins dépendants, symétrie, composition et congruence ;
- distinguer les règles d'identité héritées du calcul retenu des règles cubiques ;
- ajouter des exemples où des chemins ne sont pas ramenés à une preuve unique ;
- vérifier qu'aucune règle de conversion ou élimination ne réintroduit UIP
  implicitement.

**Sortie :** chemins typés dans le noyau et comportement non-UIP préservé.
Une façade `.hvn` n'est pas suffisante.

### F3 — Calcul cubique et Kan

- implémenter la syntaxe des dimensions et les contraintes de faces ;
- implémenter les systèmes partiels et leur décision ;
- implémenter `Path` / `PathP`, `transp` et composition ;
- définir les règles de calcul et leurs interactions avec substitution,
  univers, inductifs et conversion ;
- formaliser la correction des opérations cubiques dans Cubical Agda ou un
  modèle de référence adapté.

**Sortie :** calcul cubique exécutable et vérifié sur un corpus de référence,
pas seulement parseable.

### F4 — Glue et univalence computationnelle

- définir équivalences dans la bibliothèque de base ;
- introduire `Glue` et ses règles de formation, introduction, élimination ;
- démontrer la construction du chemin entre types induit par une équivalence ;
- vérifier le calcul de transport le long de ce chemin ;
- tester les règles aux frontières et les cas dégénérés.

**Sortie :** univalence obtenue par le calcul et non par un postulat opaque.

### F5 — HITs et structure homotopique

- spécifier les schémas de HIT acceptés et les contraintes de positivité ;
- générer / vérifier les éliminateurs dépendants et leurs règles de calcul ;
- prendre le cercle et le tore comme premiers cas de référence ;
- ajouter les chemins de chemins et les cohérences dimensionnelles nécessaires ;
- étudier quotients HIT, suspensions, truncations et autres familles usuelles.

**Sortie :** une première bibliothèque de HITs avec éliminateurs et calcul
vérifiés. Toute extension non couverte reste explicitement hors périmètre.

### F6 — Intégration Heaven et QTT

- raccorder l'elaborator Heaven au kernel cubique sans agrandir le TCB ;
- préciser l'interaction entre quantités QTT (0/1/ω), variables de dimension,
  chemins et substitutions ;
- prouver que l'effacement des termes de quantité zéro préserve les jugements ;
- définir le traitement des preuves linéaires et des ressources dans les
  contextes dépendants ;
- exposer les diagnostics, holes et tactiques sans déléguer la vérité aux outils.

**Sortie :** programmes Heaven combinant types dépendants, chemins cubiques
et quantités, avec vérification par le kernel.

### F7 — Bibliothèque HoTT et stabilité

- équivalences, propositions, ensembles, troncations ;
- quotients et HITs courants ;
- théorèmes d'algèbre, catégories et mathématiques formalisées ;
- compatibilité de version du kernel et des certificats ;
- corpus de régression et mécanisation entretenus.

**Sortie :** environnement HoTT utile au-delà des démonstrations du noyau.

## QTT : axe orthogonal, intégré dès le premier noyau

QTT et Cubical HoTT répondent à deux questions différentes, mais leur
interaction appartient au calcul central de Heaven :

- Cubical HoTT décrit les types, les chemins et leur comportement mathématique.
- QTT décrit combien de fois une ressource ou une variable peut être utilisée.

Le premier noyau canonique doit donc porter les quantités dans ses jugements
de typage, ses contextes et ses règles de substitution. Les quantités 0, 1
et ω (avec les profils linéaire et effacé définis par Heaven) doivent être
préservées par l'élaboration, la réduction, le transport et la composition.

Les opérations cubiques ne peuvent ni copier, ni abandonner, ni capturer une
ressource linéaire implicitement. Les variables de dimension ont leur propre
discipline : elles ne sont pas des valeurs ordinaires et ne doivent pas être
confondues avec les ressources QTT. Les preuves effaçables, les dimensions,
les ressources computationnelles et les témoins nécessaires à l'exécution
doivent rester distincts.

Cette intégration initiale ne signifie pas que toutes les règles sont déjà
spécifiées. Elle impose que chaque prototype cubique soit conçu avec les
contraintes QTT présentes, puis validé par des règles et des tests propres
à chaque constructeur. Aucun backend ne peut décider seul d'un effacement
ou d'une duplication qui n'est pas autorisé par le jugement du noyau.

## Formalisation et stratégie de validation

Cubical Agda est notre environnement de référence pour enseigner et explorer
les constructions cubiques. Il peut aussi servir à mécaniser des parties de la
spécification, mais un fichier Agda qui modélise Heaven ne prouve pas
automatiquement que le binaire Zig implémente cette spécification.

Trois niveaux doivent rester distincts :

1. **Preuve du modèle / métathéorie** : propriétés mathématiques de la
   spécification formelle.
2. **Conformité de l'implémentation** : preuve ou validation indépendante
   que le kernel Zig réalise la spécification.
3. **Tests** : régressions, fuzzing, tests différentiels et corpus de référence,
   utiles mais non substituts aux preuves.

Le TCB visé doit rester réduit : parser non fiable, elaborator non fiable,
tactiques non fiables, certificat non fiable ; seul le kernel vérificateur
et ses dépendances minimales décident du jugement final.

## Critères d'acceptation transversaux

- aucune règle non documentée dans le kernel ;
- tests positifs et négatifs pour chaque constructeur et règle ;
- conversion déterministe, bornée et sans boucle non contrôlée ;
- substitution stable sous binders, dimensions et contraintes de faces ;
- absence d'axiomes cachés d'UIP ou d'univalence ;
- exemples Cubical Agda épinglés et compilés dans leur CI ;
- métathéorie liée à une version de spécification identifiable ;
- état d'implémentation mis à jour dans `docs/STATUS.md` et
  `docs/spec/_claims_vs_reality.md` à chaque jalon ;
- aucune mention « Full HoTT » dans les annonces de version avant F7.

## Décisions ouvertes avant F1/F2

1. Calcul cubique exact : CCHM original, Cartesian cubical, ou autre variante
   avec conversion et propriétés démontrées.
2. Univers : hiérarchie prédicative, cumulativity, éventuels univers de
   propositions et règles de resizing.
3. Encodage des dimensions et du treillis des faces.
4. Stratégie de normalisation : réduction syntaxique, NBE, ou combinaison.
5. Positivité et forme des HITs admis.
6. Interaction complète avec QTT et règles d'effacement.
7. Périmètre exact des théorèmes de soundness et mécanisation.

Aucune de ces décisions ne doit être prise par simple analogie avec Agda :
il faut comparer les variantes, leur métathéorie, leurs coûts d'implémentation
et leur adéquation avec un noyau Zig petit et vérifiable.


## Audit initial du code — 2026-12-26

L'audit source du prototype AST et du noyau Peano est consigné dans
[`_kernel_cubical_audit_2026-12-26.md`](./_kernel_cubical_audit_2026-12-26.md).
Il confirme que le checker AST ne vérifie pas le domaine d'une application
et ne substitue pas l'argument dans le codomaine ; sa conversion ne réalise
pas une réduction β générale et son traitement de l'égalité des preuves
n'est pas adapté à une identité HoTT. Le noyau Peano vérifie mieux les
applications de son fragment, mais reste limité à des constructeurs fermés,
avec `nat_ind` et `eq_rect_nat` comme déclarations axiomatiques typées,
sans dimensions ni calcul cubique.

Conséquence : ne pas faire évoluer les deux implémentations comme deux
noyaux concurrents. La phase F0 doit d'abord fixer un inventaire exhaustif
et un plan de convergence vers un unique noyau cubique canonique.


## Audit de l'implémentation — 2026-12-30

Cette section complète l'état initial de la feuille de route à partir du code actuellement présent. Elle ne constitue pas un jalon d'implémentation.

### Éléments confirmés dans les sources

- `src/kernel/ast.zig` représente `Sort`, variables de De Bruijn, `Pi`, `lambda`, `app`, quotients (`quot`, `class`, `lift`), égalité propositionnelle `Eq` et `refl`. Aucun constructeur d'intervalle/dimension, contrainte de face, `PathP`, `transp`, `hcomp`, `Glue` ou éliminateur HIT n'y est présent.
- `src/kernel/typechecker.zig` contient un prototype de formation de `Pi`, d'inférence de lambda et d'application dépendante par substitution. L'application compare actuellement le type de l'argument et le domaine par égalité structurelle conservatrice ; ce n'est pas une conversion définitionnelle complète.
- `src/kernel/conversion.zig` compare structurellement les formes prises en charge. Malgré le nom historique `alphaBetaEqual`, le chemin observé ne réduit pas une application de lambda par β et ne fournit aucune règle cubique.
- `lib/hott/path.hvn` reste une façade symbolique rank-1 avec témoins entiers. Son `transport` applique la famille à l'extrémité droite ; ce n'est pas le transport dépendant du calcul cubique.
- `src/core/proof.zig` contient également des stubs (`ProofEnv.addTheorem`, `lookupTheorem`, `verifyByEval`, `verifyBySimplify`, `verifyByInduction`) et une preuve d'induction Peano explicitement simplifiée qui accepte une lambda de forme correcte. Ces fonctions ne doivent pas être confondues avec une vérification par le noyau.
- `docs/book/src-v2/37-hott-cubical-agda.md` décrit correctement Cubical Agda comme référence externe et indique l'absence des primitives cubiques Heaven.

### Conséquence sur l'avancement

Le projet a progressé sur la **clarification de l'architecture et du périmètre**, pas encore sur l'implémentation HoTT elle-même. Le socle dépendant contient des prototypes utiles (Π, lambda, application et substitution), mais il n'est pas encore un noyau dépendant complet et soundness-audité. Aucun calcul cubique natif, aucune univalence computationnelle et aucun HIT vérifié ne sont revendiqués.

La prochaine tranche n'est donc pas d'ajouter un symbole `Path` ou de commencer `Glue` isolément. Elle consiste à stabiliser le noyau dépendant, la conversion, la propriété/durée de vie des termes générés et les tests de substitution. Les issues #887, #469 et #493 suivent ces gates. Ensuite seulement, comparer CCHM et Cartesian cubical sur des prototypes minimaux avant de figer les règles.

### Statuts à conserver dans les outils et le livre

Distinguer au minimum : parsed, elaborated, typechecked, converted, computed, kernel-verified, externally-proved. Une construction parsée ou présente dans une façade n'est pas pour autant typée ; une preuve acceptée par simplification Store n'est pas une preuve kernel-verified ; un test de régression ne constitue pas une preuve mathématique de soundness.
