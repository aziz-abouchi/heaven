# Vision stratégique (2026-10-26)

Ce document grave les orientations stratégiques discutées pendant
la session de conception. Il ne décrit pas des chantiers ouverts
(voir `_decisions.md`), il décrit **ce que Heaven cherche à être**
et **ce qu'il ne cherche pas à être**.

## Positionnement

**Créneau étroit et défendable** :

> Le seul langage où un protocole distribué peut être **prouvé**,
> **compilé** et **déployé** comme un seul objet.

**Ce que Heaven ne vise pas** :
- Reconstruire le calcul symbolique de Mathematica (utiliser SymPy,
  Sage, Lean via FFI)
- Reconstruire la base de connaissances de Wolfram (utiliser
  Wikidata, DBpedia)
- Reconstruire les notebooks et visualisations (utiliser Jupyter,
  Observable)
- Battre Zig sur les boucles numériques (LLVM reste la référence)

**Comparaison** :
- Wolfram : calcule, ne prouve pas (heuristiques)
- Lean/Coq : prouvent, ne compilent pas distribué
- TLA+/Alloy : prouvent des modèles, pas des programmes exécutables
- Rust : compile + distribue, ne prouve pas (kani/creusot limités)
- Heaven : vise les quatre (cible, pas état actuel)

## Premier utilisateur

**Question ouverte** : quel est le premier utilisateur de Heaven
qui n'est pas le mainteneur ?

Trois réponses possibles, très différentes :
- **Niche** : théoriciens des types distribués (~10 000 personnes
  dans le monde). Livre devient "pour spécialistes".
- **Large** : besoin concret grand public (smart contracts
  vérifiables ? protocoles blockchain ? systèmes embarqués
  critiques ?).
- **Interne** : Heaven pour Heaven (auto-hébergement, LLM-verify).
  Pas d'utilisateur externe avant 2028.

**Décision reportée**. À trancher avant d'ouvrir les chantiers
DB/LLM/P2P.

## Premier vertical slice

**Réaliste** (pas HoTT) : un protocole MPST client/serveur.
- Écrit avec `lib/os/ipc.hvn` (existe, 9/9 tests)
- Exécuté localement via `KernelQ` (existe, 6/6 tests)
- Vérifié par MPST trace (`stdlib/mpst.hvn` existe)
- Distribué via fork+execve (partiel : `wait4` cassé)

Ce slice prouve une **conformité de protocole réelle**, exécute
en local, pointe vers la distribution. Ce n'est pas HoTT. C'est
la première marche.

## Heaven DB (vision 2026-2028)

**Option A (actée D9)** : composant interne. 4 couches
(Store / DB / Knowledge / LLM-storage). 1 modèle logique,
N représentations physiques. Expr IR = représentation commune,
pas IR unique de stockage.

**Ce qu'on ne fait pas** : produit externe avec utilisateurs
avant 2028. Transactions ACID complètes, récupération après
crash, benchmarks vs SQLite ne sont pas prioritaires.

## LLM interne (vision 2026-2030)

**Orchestration en Heaven, inférence FFI** (acté D10).
- Prompts, tool-call, vérification, provenance → Heaven
- Inférence → llama.cpp / candle (FFI C)
- "LLM écrit en Heaven" = 10 ans (SIMD, GPU, bande passante)

**Le vrai joyau** : boucle "LLM propose, outils vérifient".
Faisable **maintenant** avec LLM externe + CLI Heaven existant.
1 session après P5. C'est la contribution différenciante.

## HoTT (acté D0)

**Cubical HoTT** (CCHM 2018), pas HOTT (Altenkirch-Kaposi-
Shulman). Refonte complète du noyau (~12+ mois). Tension
QTT/Cubical = problème de recherche ouvert.

**Décision reportée** : Cubical vs OTT vs CIC+facade après P5.
Pas avant (pas de noyau à remplacer aujourd'hui :
`DependentChecker` stub).

## Performance — ambition Heaven-first (D12)

**Ambition de long terme :**
> À algorithme, sémantique et conditions de mesure équivalents,
> le code Heaven compilé doit atteindre les performances du code
> Zig compilé, et les dépasser sur les charges où les garanties
> et optimisations propres à Heaven apportent un avantage.

Cette ambition concerne le code compilé, pas une comparaison
entre l'interpréteur Heaven et un binaire Zig.

**Conséquences :**
- Le code de référence des bibliothèques et des applications doit
  rester en Heaven dès que le langage permet de l'exprimer.
- Zig construit le compilateur, les backends et le runtime bas niveau ;
  il ne doit pas devenir le lieu où l'on réécrit la logique métier
  pour compenser les limites du compilateur.
- QTT, FBIP, spécialisation, inlining, élimination des allocations,
  fusion et optimisation interprocédurale sont des leviers possibles,
  à implémenter et mesurer.
- Aucune catégorie de charge, y compris les boucles numériques,
  n'est déclarée perdue par principe. Zig/LLVM reste une référence
  de comparaison exigeante.
- Les primitives natives doivent correspondre à un besoin bas niveau
  réel ou à une limite identifiée, et non remplacer par défaut
  les implémentations Heaven.

**Discipline expérimentale :**
- Comparer Heaven compilé à Zig compilé, avec optimisation release.
- Comparer des algorithmes et sémantiques équivalents.
- Séparer compilation, démarrage, exécution et mémoire.
- Publier les commandes, versions, résultats et limites.
- Ne jamais transformer une ambition en affirmation de performance
  sans résultats reproductibles.

**État actuel :** cette ambition n'est pas démontrée globalement.
Les résultats existants entre interpréteur, QBE et WASM ne constituent
pas une comparaison Heaven compilé contre Zig compilé.
Voir `_bench.md` et `_decisions.md` (D12).

## Sécurité (voir `_security_methodology.md`)

**Réponse structurelle** : capabilities (niveau 0) + mémoire
(niveau 1.5). Pas de "détection" de code malveillant — on
contrôle ce que le code **peut faire**, pas ce qu'il **fait**.

## Ce qu'on ne promet pas dans le livre

- LLM en Heaven natif (10 ans)
- Base de données avec utilisateurs externes (pas avant 2028)
- Kernel de preuves fonctionnel (stub aujourd'hui)
- QTT enforced (façade)
- Distribution P2P (pas d'implémentation)
- Cubical HoTT opérationnel (12+ mois)
- "Plus rapide que Zig" sans mesure

## Voir aussi

- `_decisions.md` : D0 (Cubical), D9 (DB), D10 (LLM), D12 (perf),
  D15-D18 (backends)
- `_security_methodology.md` : 6 niveaux
- `_backend_strategy.md` : QBE/Cranelift/LLVM/BEAM/JVM
- `_emancipation_roadmap.md` : E1-E10
- `_claims_vs_reality.md` : 14 entrées vérifiées
