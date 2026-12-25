# Green & Fast — principes de conception

**Date** : 2026-12-24  
**Statut** : principes directeurs ; objectifs, non garanties globales.

## Intention

Heaven doit viser simultanément une empreinte sobre et une exécution rapide.
« Green » ne signifie pas seulement consommer moins d'énergie : cela commence
par éviter le travail inutile, les allocations et copies superflues, les
dépendances coûteuses et les processus qui tournent sans nécessité. « Fast »
concerne le temps de démarrage, le temps de compilation et l'exécution des
programmes.

Ces objectifs ne prévalent jamais sur la correction sémantique, la sûreté des
ressources ou la fidélité aux profils sémantiques des langages importés.

## Principes vérifiables

1. **Mesurer avant d'optimiser.** Toute affirmation comparative doit nommer
   le corpus, la machine, le mode de build, les versions, les paramètres et
   la méthode de mesure.
2. **Séparer les coûts.** Suivre au minimum le temps de build, le temps de
   compilation à froid et incrémentale, le temps d'exécution, le CPU, le pic
   RSS, le nombre et le volume des allocations, ainsi que la taille du binaire.
   L'énergie et la température nécessitent une mesure instrumentée et un
   protocole matériel explicite.
3. **Éviter le travail inutile.** Favoriser les passes fusionnées lorsque
   leur sémantique est préservée, le cache explicite et invalidable, les
   représentations compactes et les parcours linéaires.
4. **Rendre les ressources explicites.** Préférer propriété, durée de vie,
   arènes et réutilisation déterministe aux allocations opaques. QTT et
   Perceus/FBIP sont des pistes structurantes, mais ne doivent être déclarés
   effectifs que là où le vérificateur et le backend les appliquent réellement.
5. **Limiter la complexité du chemin critique.** Le parseur, l'élaboration,
   le lowering et les backends doivent éviter les conversions redondantes,
   les copies de grands arbres et les dépendances qui ne servent pas le
   programme courant.
6. **Préserver une compilation rapide.** Les tests complets restent
   indispensables en CI, mais les boucles de développement doivent disposer
   de tests ciblés, de caches corrects et de diagnostics rapides.
7. **Optimiser les abstractions sans coût caché.** Une abstraction est
   « zero-cost » seulement si le code généré et les mesures le démontrent
   pour le profil concerné.

## Règles d'arbitrage

- La correction et la préservation sémantique passent avant la vitesse.
- Préférer une optimisation locale, mesurée et réversible à une complexité
  globale spéculative.
- Ne pas introduire de GC à balayage comme mécanisme implicite par défaut ;
  tout mécanisme de gestion mémoire doit avoir un contrat documenté.
- Ne pas promettre « zéro allocation », « zéro coût », « plus rapide » ou
  « plus écologique » sans preuve adaptée au périmètre revendiqué.
- Une régression de performance doit être évaluée sur un corpus représentatif,
  pas sur un microbenchmark isolé.
- Les optimisations doivent conserver les tests différentiels et les
  rejets explicites des constructions non prises en charge.

## Interaction avec l'infixe

L'infixe est une priorité de syntaxe de surface, indépendante des choix de
représentation interne. Les expressions Heaven doivent être agréables à lire
et à écrire ; le Core peut conserver des nœuds applicatifs, des tags ou des
formes canoniques préfixées si cela simplifie le compilateur ou l'interchange.
La syntaxe de surface ne doit pas être déformée pour refléter les détails du
backend.

## État de réalisation

Ce document fixe des critères de décision. Il ne prétend pas que Heaven
dispose déjà d'un allocateur sans fragmentation, d'une analyse QTT complète,
d'une compilation incrémentale optimale, d'un runtime sans GC sur toutes les
cibles ou de mesures énergétiques fiables. Chaque capacité doit être évaluée
dans son propre périmètre, avec du code et des tests à l'appui.


## Optimisations concrètes — 2026-12-25

- `Store.apply` : en ReleaseFast, une slice d'arguments externe au pool est copiée directement après réservation ; le snapshot intermédiaire est réservé aux slices qui aliasent le pool. Le mode debug garde son snapshot de validation. Voir la PR #71 et `src/core/expr.zig`.
- `Env.clone` : la capacité de la table est réservée une seule fois avant la copie des bindings, au lieu de laisser les insertions successives provoquer des croissances/rehash intermédiaires. Le test vérifie l'indépendance du snapshot.
- Frames tuple R1 : enfants et résultats partagent une seule allocation contiguë. Voir la PR #72.

Ces changements réduisent des coûts structurels identifiés ; ils ne constituent pas encore un benchmark comparatif. Le gain doit être quantifié sur les corpus représentatifs avant toute affirmation chiffrée.
