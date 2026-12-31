# Interlude — cycle de vie des outils MCP

Cet interlude complète le chapitre 38, consacré au tooling runtime. Il
décrit le registre Heaven et son transport MCP. Le transport et une partie
des adaptateurs restent implémentés en Zig ; les outils Heaven-native sont
exécutés via le runtime Heaven.

## Quatre propriétés, pas un seul booléen

- **Déclaré** : le nom et le schéma figurent dans lib/tool_registry.hvn.
- **Exposé** : l'outil apparaît dans tools/list.
- **Appelable** : le registre autorise tools/call et le serveur dispose d'un dispatch.
- **Validé** : un discriminateur MCP bloquant existe pour le comportement concerné.

![Cycle de vie des outils MCP](images/mcp-registry-lifecycle.svg)

| État | Déclaré | Exposé | Appelable |
|---|---:|---:|---:|
| stable | oui | oui | oui |
| experimental | oui | oui | oui |
| disabled | oui | non | non |

Le cycle de vie est transporté dans le champ namespacé
_meta["io.heaven/tool-lifecycle"] : lifecycle, dispatchable, validated.
Les outils expérimentaux restent utilisables, mais leur statut est
visible par les clients. Les outils désactivés restent dans le registre
pour conserver leur historique et leur schéma, mais ne sont pas
annoncés et leurs appels sont refusés.

## Matrice actuelle

| État | Outils |
|---|---|
| stable | echo, time_now, time_ms, fs_read, count_chars, heaven_eval, heaven_derive, heaven_simplify, heaven_theorems |
| experimental | heaven_integrate, heaven_solve, heaven_prove, mlcpd_parse, mlcpd_equiv |
| disabled | heaven_expand, egraph_query |

Seul heaven_prove est actuellement marqué validated=true, car son
discriminateur MCP est exécuté par la CI. Pour les autres outils,
validated=false signifie que la couverture de test MCP bloquante est
insuffisante, et non que leur résultat est nécessairement incorrect.

## Limites assumées

Le registre Heaven est la source de vérité des 16 outils déclarés ; les
oùtils désactivés ne sont pas exposés. Le transport MCP reste Zig, mais
l'ancien catalogue statique du serveur a été retiré : le serveur sérialise
le registre et appelle les outils Heaven-native via `TT.run_tool`.

Le sous-dispatch de `lib/mcp/tools.hvn` pour les cinq outils Heaven-native
historiques est désormais paresseux : seul le handler sélectionné est
évalué. Cela évite notamment d'exécuter `fs_read` pour une requête qui
appelle un autre outil. Il conserve des wrappers locaux à cause d'un
problème connu d'appel qualifié dans une branche conditionnelle.

Cette évolution ne signifie pas que tout le transport, les adaptateurs
natifs et les seize outils sont implémentés en Heaven, ni que les schémas
couvrent l'intégralité de JSON Schema. La couverture de bout en bout reste
incomplète et `validated=true` ne concerne que le discriminateur MCP
bloquant effectivement présent. Aucune preuve formelle d'absence d'effets
de bord ni mesure FAST/GREEN n'est revendiquée.


## Validation des arguments avant dispatch

Le serveur valide désormais les arguments de chaque appel contre le `inputSchema` du registre avant tout dispatch. Les champs obligatoires doivent être présents et les valeurs fournies doivent correspondre à leur type déclaré. La validation porte sur le sous-ensemble JSON Schema effectivement consommé ici (objet, propriétés, required et types primitifs) ; elle ne prétend pas implémenter l'intégralité de JSON Schema.
