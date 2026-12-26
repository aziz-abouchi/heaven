# Interlude — cycle de vie des outils MCP

Cet interlude complète le chapitre 38, consacré au tooling runtime. Il
décrit le contrat actuel du serveur MCP Zig et du registre Heaven.

## Quatre propriétés, pas un seul booléen

- **Déclaré** : le nom et le schéma figurent dans lib/tool_registry.hvn.
- **Exposé** : l'outil apparaît dans tools/list.
- **Appelable** : le registre autorise tools/call et le serveur dispose d'un dispatch.
- **Validé** : un smoke test MCP bloquant exerce le schéma et le dispatch ; ce n'est pas une validation sémantique.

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

Deux outils sur 14 sont actuellement marqués validated=true : mlcpd_equiv et heaven_prove disposent d'un smoke test bloquant dédié pour leur schéma et leur dispatch. echo reste non validé (issue #116). Le scénario de cycle de vie exerce séparément
les schémas et chemins de dispatch des 14 outils exposés. Pour les autres
outils, false signifie qu'aucun smoke test dédié n'est enregistré, pas que
chaque résultat est incorrect. heaven_prove possède en plus un
 discriminateur de soundness dédié.

## Limites assumées

À chaque appel, le serveur valide les champs requis et les types primitifs
de inputSchema avant le dispatch. Le scénario de cycle de vie exerce les
14 outils exposés, leurs schémas, les appels valides, les arguments manquants
et les types incorrects, ainsi que plusieurs erreurs d'exécution. Les
sous-schémas JSON imbriqués et l'exactitude sémantique des résultats ne sont
pas validés exhaustivement. Le champ kind du registre choisit la famille
Heaven ou Zig ; la sélection du handler natif concret reste une table fermée.

La suite du chantier doit rapprocher schémas et parseurs, étendre les
tests de bout en bout, puis remplacer progressivement le dispatch par
une table d'implémentations contrôlée par le registre.


Le smoke test dédié `mlcpd_equiv` est exécuté par
`tests/mcp/tool_interface_smoke.py` dans la CI bloquante. Ils vérifient
le schéma annoncé et un appel MCP réel ; ils ne constituent pas une
validation sémantique générale.


**Limite de sécurité :** `@fs_read` vérifie le handle, le kind et le scope,
et refuse les segments `..` ainsi que les octets NUL. Les scopes sont exacts
par défaut, avec wildcard final `*` pour un préfixe explicite. La canonicalisation
des liens symboliques et les courses TOCTOU restent à traiter ; `cap_acquire`
est self-service. Le serveur MCP doit donc rester dans un processus de confiance,
avec confinement et grants hôte adaptés. Voir l'issue
[#100](https://github.com/aziz-abouchi/heaven/issues/100).
