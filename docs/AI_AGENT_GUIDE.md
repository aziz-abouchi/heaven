# Heaven: interface de développement pour agents IA

**Statut : guide d'intégration, pas spécification normative du langage.**  
Heaven est expérimental. Les capacités décrites ici doivent être vérifiées sur le commit et le binaire utilisés.

## Objectif

Permettre à un agent IA de découvrir Heaven, de produire un programme dans le sous-ensemble réellement disponible, de l'exécuter, d'interpréter les diagnostics et de vérifier ses corrections. Le guide vise les agents de code, assistants conversationnels, outils d'orchestration et systèmes de génération de code.

Le principe est *documentation courte + métadonnées lisibles par machine + boucle de validation outillée*. Ne pas demander à un modèle de mémoriser tout le dépôt.

## Entrée rapide

1. Lire [README.md](../README.md) pour le statut et les limites.
2. Lire [GETTING_STARTED.md](GETTING_STARTED.md) pour construire et exécuter.
3. Lire [HEAVEN_LANGUAGE.md](HEAVEN_LANGUAGE.md) pour la progression pédagogique.
4. Lire [BACKENDS.md](BACKENDS.md) et [MIR_CONTRACT.md](MIR_CONTRACT.md) avant de cibler une compilation.
5. Lire [TOOLING.md](TOOLING.md) pour les diagnostics et les outils.
6. Consulter [STATUS.md](STATUS.md), puis les tests du sous-système, pour vérifier toute capacité annoncée.

Pour une intégration dans un agent, le fichier `../llms.txt` fournit un index compact des ressources.

## Contrat minimal de génération

Un agent qui génère du Heaven doit :

- produire des fichiers `.hvn`, pas du pseudo-Heaven ni du code d'un autre langage renommé ;
- privilégier la syntaxe infixe pour les opérateurs et les équations ordonnées pour le pattern matching ;
- ne pas inventer de fonctions de bibliothèque, imports, primitives, annotations ou commandes CLI ;
- inspecter les exemples et les définitions réellement présents avant de les utiliser ;
- distinguer la syntaxe acceptée par le parseur, l'exécution AST, l'exécution MIR et les sous-ensembles acceptés par chaque backend ;
- préférer un rejet explicite à une approximation sémantique silencieuse ;
- ne pas présenter un test réussi comme une preuve formelle ;
- annoncer explicitement les hypothèses, les limites et les validations effectuées.

### Style de départ

```heaven
fib 0 = 0
fib 1 = 1
fib n = fib (n - 1) + fib (n - 2)

fib 25
```

Les clauses sont ordonnées. Cet exemple est un point de départ pour le parcours AST/MIR, pas une affirmation de compatibilité universelle des backends.

## Boucle de travail recommandée

Depuis la racine du dépôt, après avoir suivi les prérequis du guide de démarrage :

```sh
./zig-out/bin/heaven run path/to/program.hvn
./zig-out/bin/heaven run-mir path/to/program.hvn
bash tests/diff/run.sh
```

Pour un programme compatible avec le sous-ensemble QBE documenté :

```sh
./zig-out/bin/heaven compile-qbe path/to/program.hvn -o ./program
./program
```

Ne pas supposer que les trois moteurs acceptent le même programme. Le backend QBE est partiel ; consulter son contrat avant de choisir une construction. Le build actuel dépend de Zig 0.15.2 et de dépendances épinglées préparées par `build.sh`. Le self-hosting complet n'est pas atteint.

## Connecter un agent via MCP

Le dépôt fournit déjà un serveur MCP stdio lancé par la commande `heaven mcp`.
Après compilation, un client MCP compatible peut le démarrer avec le chemin
absolu du binaire :

```json
{
  "mcpServers": {
    "heaven": {
      "command": "/absolute/path/to/heaven",
      "args": ["mcp"]
    }
  }
}
```

Le client découvre les outils par `tools/list` et les invoque par
`tools/call`. Le registre distingue les outils `stable`, `experimental`
et `disabled`. Un outil expérimental reste provisoire ; un outil désactivé
ne doit pas être proposé. Le champ `validated` des métadonnées MCP indique
uniquement qu'un discriminateur bloquant existe en CI, pas une preuve formelle.

Ne pas exposer un serveur MCP à un réseau non fiable sans authentification,
isolation et politique d'autorisation adaptées. Le transport stdio local ne
constitue pas, à lui seul, un bac à sable pour le code évalué.

## Gestion des erreurs

Lorsqu'une commande échoue :

1. conserver la commande exacte, le code de sortie et le diagnostic complet ;
2. identifier la phase concernée : parsing, élaboration/Core, MIR, backend, édition de liens ou exécution ;
3. réduire le cas à un exemple minimal reproductible ;
4. consulter le contrat et les tests de cette phase ;
5. corriger la cause, puis relancer le test ciblé et les validations différentielles pertinentes ;
6. ne pas transformer un rejet de backend en succès simulé.

Ne pas contourner un diagnostic de type ou de preuve en supprimant silencieusement les annotations, en remplaçant une expression par une constante ou en changeant de moteur sans le signaler.

## Contexte de dépôt pour agents de programmation

Pour contribuer au compilateur lui-même :

- examiner `AGENTS.md` et les instructions locales applicables avant modification ;
- identifier les invariants de la phase et les consommateurs aval ;
- inspecter l'implémentation et les tests existants avant de proposer une nouvelle abstraction ;
- ajouter des cas positifs et négatifs, ainsi que des tests différentiels lorsque plusieurs moteurs sont concernés ;
- documenter problème observé, hypothèses, alternatives, justification, effets attendus, risques et résultats de validation ;
- ne jamais déclarer une amélioration de vitesse, mémoire, allocations, copies ou énergie sans mesure reproductible ;
- conserver la distinction entre `tested`, `differentially validated`, `trusted` et `proved`.

## Arbre de décision pour choisir une ressource

| Besoin | Ressource |
|---|---|
| Apprendre la syntaxe | [HEAVEN_LANGUAGE.md](HEAVEN_LANGUAGE.md), [LEARNING_GUIDE](https://aziz-abouchi.github.io/heaven/LEARNING_GUIDE.html) |
| Installer et exécuter | [GETTING_STARTED.md](GETTING_STARTED.md) |
| Connaître l'état réel | [STATUS.md](STATUS.md), [status.json](../docs/status.json) |
| Comprendre les diagnostics | [TOOLING.md](TOOLING.md), [diagnostic contract](spec/_diagnostic_contract.md) |
| Comprendre Core/MIR/QBE/WASM | [BACKENDS.md](BACKENDS.md), [MIR_CONTRACT.md](MIR_CONTRACT.md) |
| Comprendre la grammaire | [Tree-sitter grammar](../vendor/tree-sitter-heaven/grammar.js), puis les contrats du parser Heaven |
| Contribuer | [CONTRIBUTING.md](../CONTRIBUTING.md), [ROADMAP.md](ROADMAP.md) |

## Sécurité et confiance

Ne jamais exécuter du code généré ou fourni par un tiers dans un environnement contenant des secrets ou des droits non nécessaires. Heaven n'est pas actuellement un bac à sable de sécurité. Isoler les exécutions au niveau du système hôte, limiter les capacités et budgets, et examiner les dépendances.

Les documents de vision, les issues, les roadmaps et les commentaires ne prouvent pas qu'une capacité est livrée. La source de vérité opérationnelle est le code du commit testé, ses contrats, les tests et les résultats CI correspondants.

## Évolution de cette interface

Toute nouvelle capacité destinée aux agents devrait être exposée à travers :

1. une description courte et stable ;
2. un exemple exécutable et un contre-exemple ;
3. une commande ou une API découvrable ;
4. des diagnostics structurés et documentés ;
5. un test automatique de l'intégration ;
6. une indication explicite de maturité et de compatibilité.

À terme, l'interface doit devenir une surface Heaven-native : commandes, introspection, documentation embarquée et protocoles d'outillage écrits et compilés en Heaven. Les adaptateurs MCP, LSP ou autres protocoles peuvent être des frontières d'intégration, pas le lieu où réside la sémantique du langage.
