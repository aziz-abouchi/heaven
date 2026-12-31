# Manifeste de capacités pour agents

Le manifeste d'agent est une vue machine-readable du registre d'outils réellement
exposé par le binaire Heaven en cours d'exécution. Il ne maintient pas une seconde
liste de fonctions, de schémas ou de niveaux de maturité.

## Génération

Après compilation de Heaven :

```sh
python3 scripts/agent_capabilities.py ./zig-out/bin/heaven
```

La commande envoie une requête MCP `tools/list` au binaire indiqué, valide la
réponse et écrit un document JSON sur stdout. Les erreurs et diagnostics restent
sur stderr. Le processus est borné par un timeout (30 secondes par défaut).

Le manifeste inclut :

- `schemaVersion` : version du format de manifeste ;
- `server` : nom, version et version de protocole annoncés par le serveur MCP ;
- `source` : protocole, méthode et registre source ;
- `summary` : nombre d'outils et décompte des niveaux de cycle de vie ;
- `tools` : définitions et JSON Schemas exacts retournés par le registre actif.

## Sémantique de confiance

- `stable` est une classification de maturité du registre, pas une preuve formelle.
- `experimental` signifie que l'outil reste exposé mais doit être traité comme
  provisoire.
- `validated` indique uniquement qu'un discriminateur MCP bloquant existe dans
  CI. Ce champ ne certifie ni la correction générale ni une preuve mathématique.
- Les outils désactivés et non appelables ne doivent pas apparaître dans
  `tools/list`. Le générateur échoue fermé s'il en reçoit un.
- L'absence de métadonnée de cycle de vie est signalée comme `unspecified`, pas
  promue en `stable`.

## Source de vérité et limites

Le registre autoritaire est `lib/tool_registry.hvn`. Le transport MCP expose
sa projection via `tools/list`. Le script ne prétend pas décrire toute la
grammaire, le typage, les backends ou les primitives du langage : il décrit
uniquement les outils accessibles par le registre MCP.

Le format est indépendant du fournisseur de modèle. Son schéma JSON versionné
est [`agent-capability-manifest.schema.json`](agent-capability-manifest.schema.json).
Un agent qui ne parle pas MCP peut exécuter le script et consommer le JSON. Les
agents MCP natifs peuvent interroger directement le serveur et n'ont pas besoin
du script.

## Tests

```sh
python3 -m unittest tests/mcp/test_agent_capabilities.py
bash tests/mcp/registry_lifecycle.sh ./zig-out/bin/heaven
```

Les tests unitaires couvrent la projection, les doublons, les schémas absents,
les états désactivés, les erreurs de protocole et l'appel du binaire. Le test
de cycle de vie MCP reste la vérification end-to-end du registre.
