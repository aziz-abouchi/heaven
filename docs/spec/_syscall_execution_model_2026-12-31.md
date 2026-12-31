# Modèle d'exécution des appels système Heaven

Date : 2026-12-31

## Réponse architecturale

Un programme Heaven interprété peut effectuer des appels système sans être compilé en Zig. Il ne peut toutefois pas faire disparaître le code hôte qui réalise effectivement la transition vers le noyau : dans l'architecture actuelle, l'interpréteur Zig fournit cet adaptateur via `platform.intrinsics.rawSyscall`.

Le code appelant, ses valeurs et sa sémantique restent Heaven. Zig est ici le moteur d'exécution transitoire, pas le langage dans lequel le programme utilisateur doit être écrit.

## Chemin actuellement observé

1. Le parseur et le Core représentent `raw_syscall` ou `raw_syscall6` comme applications de primitives.
2. `src/core/engine_expr.zig` évalue les arguments Heaven et vérifie qu'ils sont des entiers.
3. Sur Linux, l'interpréteur appelle `platform.intrinsics.rawSyscall`.
4. `src/platform/intrinsics.zig` convertit le numéro en `std.os.linux.SYS` de façon contrôlée, puis appelle le syscall Linux correspondant.
5. Un numéro absent de l'enum connue retourne `-ENOSYS` (-38) au lieu de provoquer une panique Zig.

Le chemin est Linux-only. Le garde de l'interpréteur retourne `UnknownSymbol` sur les autres OS. La primitive n'est donc pas une abstraction portable des services système.

## Différences entre les modes d'exécution

| Mode | Adaptateur observé | Limite |
|---|---|---|
| Interpréteur principal | `platform.intrinsics.rawSyscall` | Implémentation hôte Zig, Linux uniquement |
| Interpréteur MIR | Même primitive de plateforme | Linux uniquement |
| QBE avec libc | helper `__raw_syscall6` via `syscall(2)` | Traduction de `errno` nécessaire pour retrouver `-errno` |
| WASM freestanding | Aucun syscall OS natif | Doit passer par des imports/hôtes explicitement autorisés |

Un module WASI ou un runtime WebAssembly peut offrir des imports de capacités (fichiers, horloge, sockets selon l'hôte), mais ce n'est pas un syscall Linux brut. Le contrat doit rester explicite.

## Ce que « sans support Zig » signifie réellement

Trois situations doivent être distinguées :

- **Programme Heaven interprété** : aucun code source utilisateur en Zig n'est nécessaire ; l'interpréteur Zig fournit encore le pont natif.
- **Programme Heaven compilé** : le backend génère l'appel natif ou l'import hôte. Zig n'est pas requis à l'exécution si le binaire généré est autonome vis-à-vis du compilateur.
- **Heaven auto-hébergé** : l'interpréteur/runtime et son adaptateur système doivent eux-mêmes être du code Heaven compilé, avec une petite frontière ABI/OS explicitement définie. C'est l'objectif final, pas l'état actuel.

## Sécurité et contrat à stabiliser

`raw_syscall` est une primitive bas niveau, non une API sûre. Elle expose un numéro de syscall et des mots machine sans vérifier la validité des pointeurs, la taille des buffers, les droits sur les descripteurs ou la sémantique des structures propres à chaque syscall. Elle peut aussi contourner les abstractions de capacités plus haut niveau si elle est accessible sans politique.

Avant de l'autoriser dans du code non fiable, il faut définir :
- une politique d'autorisation par capability et par numéro/opération ;
- la validation des pointeurs et plages mémoire accessibles ;
- les conventions d'erreur, de largeur et d'ABI par architecture ;
- la distinction entre Linux syscall, POSIX API et imports WASI ;
- un mode strict où les appels bruts sont refusés par défaut.

## Trajectoire de migration

1. Conserver les primitives actuelles comme bootstrap et spécifier précisément leurs contrats.
2. Introduire des opérations système Heaven de niveau supérieur, typées et capability-gated (fichiers, sockets, horloge, processus).
3. Définir un ABI minimal de plateforme et les imports hôtes nécessaires aux cibles freestanding.
4. Implémenter l'adaptateur en Heaven, puis le compiler en code natif/WASM.
5. Vérifier l'équivalence par tests différentiels entre interpréteur, MIR, QBE et WASM lorsque la cible dispose de l'import correspondant.
6. Réduire la frontière Zig à l'amorçage et au minimum de liaison OS, puis l'éliminer de l'exécution Heaven ordinaire.

## Statut des garanties

- **Observé dans le code** : l'interpréteur principal possède déjà `raw_syscall` et `raw_syscall6` sur Linux via `platform.intrinsics.rawSyscall`.
- **Observé dans la documentation/tests existants** : les tests différentiels couvrent notamment `ENOSYS`, un appel `write` de longueur nulle et plusieurs modes d'exécution.
- **Non garanti** : portabilité universelle, sûreté des pointeurs, isolation des programmes non fiables, ou absence de Zig dans l'interpréteur actuel.
- **Non mesuré** : coût de transition, latence, énergie et surcoût comparatif entre interpréteur et code compilé.
