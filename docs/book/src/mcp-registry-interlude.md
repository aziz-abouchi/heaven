# Interlude — cycle de vie des outils MCP

Cet interlude complète le chapitre 38, consacré au tooling runtime. Il
décrit le contrat actuel du serveur MCP Zig et du registre Heaven.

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

Cette étape ne valide pas encore exhaustivement chaque inputSchema
contre son parseur d'arguments réel. Elle ne couvre pas non plus tous
les chemins de succès et d'échec des quatorze outils exposés. Le
dispatch d'implémentation demeure une cascade Zig ; le registre contrôle
l'admission, mais ne génère pas encore la table de dispatch.

La suite du chantier doit rapprocher schémas et parseurs, étendre les
tests de bout en bout, puis remplacer progressivement le dispatch par
une table d'implémentations contrôlée par le registre.


## Validation des arguments avant dispatch

Le serveur valide désormais les arguments de chaque appel contre le `inputSchema` du registre avant tout dispatch. Les champs obligatoires doivent être présents et les valeurs fournies doivent correspondre à leur type déclaré. La validation porte sur le sous-ensemble JSON Schema effectivement consommé ici (objet, propriétés, required et types primitifs) ; elle ne prétend pas implémenter l'intégralité de JSON Schema.
